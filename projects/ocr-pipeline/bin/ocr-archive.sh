#!/usr/bin/env bash
# Пакетный прогон архива исходников через OCR-конвейер.
# Исходники не изменяются (--mode keep). OUT выносится на диск со свободным местом,
# потому что корень часто заполнен.
#
# Переменные:
#   ARCHIVE_SRC  — каталог исходников (по умолчанию дело zhukovka_mkd14)
#   ARCHIVE_OUT  — каталог результатов (по умолчанию /run/media/oleg/Ventoy1/OCR_OUT)
#   ARCHIVE_STATE — SQLite состояния (по умолчанию ~/OCR/state/ocr.db)

set -uo pipefail

# systemd --user не наследует PATH интерактивной оболочки: добавляем ~/.local/bin (ocrmypdf)
export PATH="$HOME/.local/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

BASE="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${ARCHIVE_SRC:-/home/oleg/projects/electronic-lawyer/01_case_originals/zhukovka_mkd14}"
OUT="${ARCHIVE_OUT:-/run/media/oleg/Ventoy1/OCR_OUT}"
STATE="${ARCHIVE_STATE:-$HOME/OCR/state/ocr.db}"

export OCR_OUT="$OUT"
export OCR_REVIEW="$OUT/review"
export OCR_FAILED="$OUT/failed"
export OCR_STATE="$STATE"
# ВАЖНО: TMPDIR не на exFAT (Ventoy1): OCRmyPDF делает симлинк на исходник и падает
# с PermissionError. /tmp (tmpfs) или другой ext4-каталог с местом подходит.
export TMPDIR="${ARCHIVE_TMP:-/tmp/ocr-archive-tmp}"

mkdir -p "$OUT" "$OCR_REVIEW" "$OCR_FAILED" "$TMPDIR" "$(dirname "$STATE")"

LOG="$OUT/archive.log"
exec > >(tee -a "$LOG") 2>&1
echo "=== OCR-архив $(date '+%Y-%m-%d %H:%M:%S') ==="
echo "SRC=$SRC OUT=$OUT STATE=$STATE TMPDIR=$TMPDIR"

rc_total=0

if [ -d "$SRC/original_pdfs" ]; then
  echo "--- Тома PDF (последовательно, -j 3) ---"
  "$BASE/bin/ocr-pipeline" -j 3 "$SRC/original_pdfs"
  rc=$?
  echo "PDF: код $rc"
  [ "$rc" -ne 0 ] && rc_total=1
fi

if [ -d "$SRC/source_mirror" ]; then
  echo "--- Фото (2 воркера, -j 1) ---"
  "$BASE/bin/ocr-pipeline" --workers 2 -j 1 "$SRC/source_mirror"
  rc=$?
  echo "ФОТО: код $rc"
  [ "$rc" -ne 0 ] && rc_total=1
fi

echo "=== Готово $(date '+%Y-%m-%d %H:%M:%S'), итог: $rc_total ==="
exit "$rc_total"
