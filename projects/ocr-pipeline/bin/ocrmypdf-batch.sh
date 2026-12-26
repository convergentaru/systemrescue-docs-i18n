#!/usr/bin/env bash
#
# ocrmypdf-batch.sh — пакетная обработка сканов и PDF через OCRmyPDF
# (замена/дополнение к pmOCR; проект pmOCR заморожен, автор советует OCRmyPDF).
#
# Возможности:
#   * рекурсивная пакетная обработка каталога или одного файла;
#   * поисковый PDF (текстовый слой поверх картинки) или PDF/A;
#   * русский + английский по умолчанию;
#   * пропуск PDF, где уже есть текстовый слой (и по имени *_OCR.*);
#   * после успеха: перенести исходник в done/ (по умолчанию), удалить или оставить;
#   * режим наблюдения за каталогом: inotifywait, если установлен, иначе опрос;
#   * опциональный .txt (sidecar) рядом с PDF.
#
# Использование:
#   ocrmypdf-batch.sh [опции] ПУТЬ [ПУТЬ ...]
#   ocrmypdf-batch.sh --watch /путь/входящих
#
# Коды возврата: 0 — всё обработано/пропущено, 1 — были ошибки.

set -uo pipefail

PROG="$(basename "$0")"

LANG_OPT="rus+eng"
OUTPUT_TYPE="pdf"          # pdf | pdfa | auto
SUFFIX="_OCR"
ACTION="move"              # move | delete | keep
DONE_DIR=""                # по умолчанию <каталог файла>/done
WATCH=0
POLL_INTERVAL=30
MIN_AGE=""
FORCE=0
JOBS=0
ROTATE=1
DESKEW=1
SIDECAR=0
IMAGE_DPI=""
EXTRA_ARGS=()
VERBOSE=0

ERRORS=0
PROCESSED=0
SKIPPED=0

log()  { printf '%s [%s] %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$PROG" "$*" >&2; }
vlog() { [ "$VERBOSE" -eq 1 ] && log "$*"; return 0; }

usage() {
  cat <<EOF
$PROG — пакетный OCR через OCRmyPDF

  $PROG [опции] ПУТЬ [ПУТЬ ...]
  $PROG --watch КАТАЛОГ

Опции:
  -l, --lang LANG        языки tesseract (по умолчанию rus+eng)
  --output-type TYPE     pdf (по умолчанию), pdfa, auto
  --suffix SUFFIX        суффикс результата (по умолчанию _OCR)
  --mode MODE            что делать с исходником после успеха:
                         move (по умолчанию) | delete | keep
  --done-dir DIR         куда переносить исходники (по умолчанию <каталог>/done)
  --sidecar              создать рядом .txt с распознанным текстом
  --image-dpi N          DPI для входных картинок без DPI-метаданных
  --force                обрабатывать PDF даже с готовым текстовым слоем
  --no-rotate            не определять поворот страниц (--rotate-pages)
  --no-deskew            не выравнивать перекос (--deskew)
  -j, --jobs N           ядер для OCR (0 = все)
  --watch                не выходить, следить за каталогом
  --poll-interval SEC    интервал опроса без inotifywait (по умолчанию 30)
  --min-age SEC          не брать файлы моложе SEC секунд (по умолчанию 10 в --watch,
                         0 в пакетном режиме)
  -v, --verbose          подробный вывод
  -h, --help             эта справка

Переменная окружения EXTRA_ARGS — дополнительные аргументы OCRmyPDF, например:
  EXTRA_ARGS="--remove-background --clean" $PROG ~/OCR/inbox
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    -l|--lang)         LANG_OPT="$2"; shift 2 ;;
    --output-type)     OUTPUT_TYPE="$2"; shift 2 ;;
    --suffix)          SUFFIX="$2"; shift 2 ;;
    --mode)            ACTION="$2"; shift 2 ;;
    --done-dir)        DONE_DIR="$2"; shift 2 ;;
    --sidecar)         SIDECAR=1; shift ;;
    --image-dpi)       IMAGE_DPI="$2"; shift 2 ;;
    --force)           FORCE=1; shift ;;
    --no-rotate)       ROTATE=0; shift ;;
    --no-deskew)       DESKEW=0; shift ;;
    -j|--jobs)         JOBS="$2"; shift 2 ;;
    --watch)           WATCH=1; shift ;;
    --poll-interval)   POLL_INTERVAL="$2"; shift 2 ;;
    --min-age)         MIN_AGE="$2"; shift 2 ;;
    -v|--verbose)      VERBOSE=1; shift ;;
    -h|--help)         usage; exit 0 ;;
    --)                shift; break ;;
    -*)                log "Неизвестная опция: $1"; usage >&2; exit 2 ;;
    *)                 break ;;
  esac
done

if [ -n "${EXTRA_ARGS:-}" ]; then
  read -r -a EXTRA_ARGS <<< "$EXTRA_ARGS"
fi

if ! command -v ocrmypdf >/dev/null 2>&1; then
  log "Не найден ocrmypdf в PATH"
  exit 1
fi

is_candidate() {
  local f="$1" name
  name="$(basename "$f")"
  case "${name,,}" in
    *.pdf|*.png|*.jpg|*.jpeg|*.tif|*.tiff|*.bmp) ;;
    *) return 1 ;;
  esac
  if [ "$SUFFIX" != "" ] && [[ "$name" == *"$SUFFIX".* ]]; then
    return 1
  fi
  if [[ "$f" == *"/done/"* || "$f" == *"/failed/"* ]]; then
    return 1
  fi
  return 0
}

has_text_layer() {
  local f="$1"
  [ -f "$f" ] || return 1
  case "${f,,}" in
    *.pdf)
      [ "$(pdffonts "$f" 2>/dev/null | wc -l)" -ge 3 ] && return 0
      [ -n "$(pdftotext "$f" - 2>/dev/null | tr -d '[:space:]')" ] && return 0
      return 1
      ;;
    *) return 1 ;;
  esac
}

process_file() {
  local f="$1"
  [ -f "$f" ] || return 0
  is_candidate "$f" || return 0

  local dir base name out_dir out done_dir ts
  dir="$(dirname "$f")"
  name="$(basename "$f")"
  base="${name%.*}"

  if [ "$FORCE" -eq 0 ] && has_text_layer "$f"; then
    log "Пропуск (уже есть текст): $f"
    SKIPPED=$((SKIPPED + 1))
    return 0
  fi

  out_dir="$dir"
  out="$out_dir/${base}${SUFFIX}.pdf"
  if [ -e "$out" ]; then
    ts="$(date '+%Y%m%d-%H%M%S')"
    out="$out_dir/${base}${SUFFIX}.${ts}.pdf"
  fi

  local -a args=( -l "$LANG_OPT" --output-type "$OUTPUT_TYPE" --skip-text )
  [ "$JOBS" -gt 0 ] && args+=( -j "$JOBS" )
  [ "$ROTATE" -eq 1 ] && args+=( --rotate-pages )
  [ "$DESKEW" -eq 1 ] && args+=( --deskew )
  [ -n "$IMAGE_DPI" ] && args+=( --image-dpi "$IMAGE_DPI" )
  [ "$SIDECAR" -eq 1 ] && args+=( --sidecar "${out%.pdf}.txt" )
  [ "${#EXTRA_ARGS[@]}" -gt 0 ] && args+=( "${EXTRA_ARGS[@]}" )

  log "OCR: $f -> $out"
  local rc=0
  if [ "$VERBOSE" -eq 1 ]; then
    ocrmypdf "${args[@]}" "$f" "$out"
    rc=$?
  else
    ocrmypdf -q "${args[@]}" "$f" "$out"
    rc=$?
  fi

  if [ "$rc" -eq 0 ]; then
    PROCESSED=$((PROCESSED + 1))
    log "Готово: $out"
    case "$ACTION" in
      delete)
        rm -f -- "$f" && vlog "Исходник удалён: $f"
        ;;
      move)
        done_dir="${DONE_DIR:-$dir/done}"
        mkdir -p "$done_dir" || { log "Не удалось создать $done_dir"; ERRORS=$((ERRORS + 1)); return 1; }
        if [ -e "$done_dir/$name" ]; then
          mv -- "$f" "$done_dir/${base}.$(date '+%Y%m%d-%H%M%S')${name#"$base"}"
        else
          mv -- "$f" "$done_dir/$name"
        fi
        vlog "Исходник перенесён в $done_dir"
        ;;
      keep|*)
        ;;
    esac
    return 0
  elif [ "$rc" -eq 6 ]; then
    # OCRmyPDF: файл уже содержит текст (SkipFileException)
    log "Пропуск (OCRmyPDF: текст уже есть): $f"
    SKIPPED=$((SKIPPED + 1))
    rm -f -- "$out" 2>/dev/null
    return 0
  else
    log "ОШИБКА (код $rc): $f"
    rm -f -- "$out" 2>/dev/null
    ERRORS=$((ERRORS + 1))
    return 1
  fi
}

process_path() {
  local p="$1"
  if [ -f "$p" ]; then
    process_file "$p"
  elif [ -d "$p" ]; then
    local -a files=()
    mapfile -d '' -t files < <(find "$p" -type f \
      \( -iname '*.pdf' -o -iname '*.png' -o -iname '*.jpg' -o -iname '*.jpeg' \
         -o -iname '*.tif' -o -iname '*.tiff' -o -iname '*.bmp' \) -print0 | sort -z)
    local f
    for f in "${files[@]}"; do
      is_candidate "$f" || continue
      if [ "$MIN_AGE" -gt 0 ]; then
        local age
        age=$(( $(date +%s) - $(stat -c %Y -- "$f" 2>/dev/null || echo 0) ))
        if [ "$age" -lt "$MIN_AGE" ]; then
          vlog "Файл ещё свежий ($age с), откладываю: $f"
          continue
        fi
      fi
      process_file "$f"
    done
  else
    log "Нет такого пути: $p"
    ERRORS=$((ERRORS + 1))
  fi
}

if [ -z "$MIN_AGE" ]; then
  if [ "$WATCH" -eq 1 ]; then MIN_AGE=10; else MIN_AGE=0; fi
fi

if [ "$WATCH" -eq 1 ]; then
  if [ $# -lt 1 ]; then
    log "Для --watch нужен каталог"
    exit 2
  fi
  WATCH_DIR="$1"
  [ -d "$WATCH_DIR" ] || { log "Нет каталога: $WATCH_DIR"; exit 1; }

  log "Наблюдаю за $WATCH_DIR (языки: $LANG_OPT, результат: *${SUFFIX}.pdf)"
  # добираем то, что уже лежит в каталоге
  process_path "$WATCH_DIR"

  if command -v inotifywait >/dev/null 2>&1; then
    log "Режим: inotifywait"
    # файл считается готовым после close_write или перемещения в каталог
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      process_file "$f"
    done < <(inotifywait -m -r -q -e close_write -e moved_to --format '%w%f' "$WATCH_DIR")
  else
    log "inotifywait не установлен — режим опроса каждые ${POLL_INTERVAL} с"
    while true; do
      sleep "$POLL_INTERVAL"
      process_path "$WATCH_DIR"
    done
  fi
  exit 0
fi

if [ $# -lt 1 ]; then
  usage >&2
  exit 2
fi

for p in "$@"; do
  process_path "$p"
done

log "Итог: обработано $PROCESSED, пропущено $SKIPPED, ошибок $ERRORS"
[ "$ERRORS" -eq 0 ]
