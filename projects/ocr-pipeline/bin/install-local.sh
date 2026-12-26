#!/usr/bin/env bash
#
# install-local.sh — подготовка окружения для OCR-конвейера без root.
# Создаёт рабочие каталоги и проверяет зависимости.

set -uo pipefail

BASE="$(cd "$(dirname "$0")/.." && pwd)"
ROOT="${HOME}/OCR"

echo "== Каталоги =="
for d in "$ROOT/inbox/PDF" "$ROOT/inbox/TEXT" "$ROOT/inbox/CSV" "$ROOT/done" "$ROOT/failed"; do
  mkdir -p "$d" && echo "  ok: $d"
done

echo "== Зависимости =="
miss=0
for c in tesseract pdffonts pdftotext convert ocrmypdf; do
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

echo "== Права на скрипты =="
chmod +x "$BASE/pmocr/pmocr.sh" "$BASE/pmocr/pmocr-srv" "$BASE/bin/ocrmypdf-batch.sh" 2>/dev/null && echo "  ok"

echo "== Проверка pmOCR (быстрый импорт конфига) =="
if bash -n "$BASE/pmocr/pmocr.sh"; then echo "  ok: pmocr.sh синтаксис"; fi

if [ "$miss" -ne 0 ]; then
  echo
  echo "Не все зависимости на месте. Ubuntu/Debian (нужен root):"
  echo "  sudo apt install tesseract-ocr tesseract-ocr-rus tesseract-ocr-osd poppler-utils imagemagick ghostscript"
  echo "  python3 -m pip install --user ocrmypdf"
  exit 1
fi

cat <<EOF

Готово. Примеры запуска:

  # pmOCR (Tesseract), PDF с текстовым слоем:
  $BASE/pmocr/pmocr.sh --config=$BASE/pmocr/conf/pmocr.rus.conf --batch --target=pdf ~/OCR/inbox/PDF

  # pmOCR, только текст:
  $BASE/pmocr/pmocr.sh --config=$BASE/pmocr/conf/pmocr.rus.conf --batch --target=txt ~/OCR/inbox/PDF

  # OCRmyPDF, пакетно (PDF/A — добавьте --output-type pdfa):
  $BASE/bin/ocrmypdf-batch.sh ~/OCR/inbox/PDF

  # OCRmyPDF, наблюдение за каталогом:
  $BASE/bin/ocrmypdf-batch.sh --watch ~/OCR/inbox/PDF
EOF
