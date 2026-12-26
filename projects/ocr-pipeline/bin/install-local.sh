#!/usr/bin/env bash
#
# install-local.sh — подготовка окружения для OCR-конвейера без root.
# Создаёт рабочие каталоги и проверяет зависимости.

set -uo pipefail

BASE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="${HOME}/OCR"

echo "== Каталоги =="
for d in "$ROOT/inbox/PDF" "$ROOT/inbox/TEXT" "$ROOT/inbox/CSV" \
         "$ROOT/out" "$ROOT/review" "$ROOT/failed" "$ROOT/state" "$ROOT/done"; do
  mkdir -p "$d" && echo "  ok: $d"
done

echo "== Зависимости =="
miss=0
for c in tesseract pdffonts pdftotext pdfinfo convert ocrmypdf python3; do
  if command -v "$c" >/dev/null 2>&1; then
    printf '  ok: %-14s %s\n' "$c" "$(command -v "$c")"
  else
    printf '  НЕТ: %-14s\n' "$c"; miss=1
  fi
done

echo "== Языки Tesseract =="
if command -v tesseract >/dev/null 2>&1; then
  langs="$(tesseract --list-langs 2>&1)"
  for l in rus eng osd; do
    if echo "$langs" | grep -qx "$l"; then echo "  ok: $l"; else echo "  НЕТ: $l (нужен пакет tesseract-ocr-$l)"; miss=1; fi
  done
fi

echo "== Словарь русского языка (для оценки качества) =="
if [ -f /usr/share/hunspell/ru_RU.dic ]; then
  echo "  ok: /usr/share/hunspell/ru_RU.dic"
else
  echo "  нет ru_RU.dic — known_share будет отключён (review работает по остальным критериям)"
fi

echo "== Права на скрипты =="
chmod +x "$BASE/pmocr/pmocr.sh" "$BASE/pmocr/pmocr-srv" "$BASE/bin/ocr-pipeline" \
         "$BASE/tests/acceptance.sh" 2>/dev/null && echo "  ok"

echo "== Проверка синтаксиса =="
if bash -n "$BASE/pmocr/pmocr.sh"; then echo "  ok: pmocr.sh"; fi
if python3 -m py_compile "$BASE/bin/ocr-pipeline" 2>/dev/null; then echo "  ok: ocr-pipeline"; fi

if [ "$miss" -ne 0 ]; then
  echo
  echo "Не все зависимости на месте. Ubuntu/Debian (нужен root):"
  echo "  sudo apt install tesseract-ocr tesseract-ocr-rus tesseract-ocr-osd poppler-utils imagemagick ghostscript"
  echo "  python3 -m pip install --user ocrmypdf"
  exit 1
fi

cat <<EOF

Готово. Основная команда (результаты в ~/OCR/out, исходники не трогаются):

  # один файл или каталог, рекурсивно, PDF/A + .txt + manifest.json:
  $BASE/bin/ocr-pipeline ~/OCR/inbox/PDF

  # свой OUT-каталог и 2 воркера (для множества картинок):
  $BASE/bin/ocr-pipeline --out /path/out --workers 2 ~/сканы

  # наблюдение за каталогом:
  $BASE/bin/ocr-pipeline --watch ~/OCR/inbox/PDF

  # совместимость: pmOCR (форк, Tesseract), пакетно:
  $BASE/pmocr/pmocr.sh --config=$BASE/pmocr/conf/pmocr.rus.conf --batch --target=pdf ~/OCR/inbox/PDF

  # приёмочный тест:
  $BASE/tests/acceptance.sh
EOF
