#!/usr/bin/env bash
# Приёмочный тест OCR-MVP (п. 8 ТЗ): прогоняет тестовый скан через конвейер
# и проверяет результат. Не трогает ~/OCR: работает во временном каталоге.

set -uo pipefail

BASE="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/ocr-accept.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

IN="$TMP/inbox"
mkdir -p "$IN"
cp -p "$BASE/tests/sample_scan.pdf" "$IN/scan.pdf"
touch -d '2 minutes ago' "$IN/scan.pdf"

fail=0
ok()   { echo "  PASS: $*"; }
bad()  { echo "  FAIL: $*"; fail=1; }

echo "1) Пакетный прогон OCRmyPDF-обёртки (PDF + sidecar)"
"$BASE/bin/ocrmypdf-batch.sh" --sidecar --mode move "$IN" || bad "обёртка вернула ошибку"

OUT="$IN/scan_OCR.pdf"
TXT="$IN/scan_OCR.txt"

[ -s "$OUT" ] && ok "создан $OUT" || bad "нет результата $OUT"
[ -s "$TXT" ] && ok "создан sidecar $TXT" || bad "нет sidecar $TXT"

if [ -s "$OUT" ]; then
  if pdftotext "$OUT" - 2>/dev/null | grep -q "Тестовый документ"; then
    ok "текст извлекается из PDF"
  else
    bad "текст не извлекается из PDF"
  fi
  if pdffonts "$OUT" 2>/dev/null | tail -n +3 | grep -q .; then
    ok "в PDF встроен шрифт (текстовый слой есть)"
  else
    bad "в PDF нет встроенного шрифта"
  fi
fi

[ -f "$IN/done/scan.pdf" ] && ok "исходник перенесён в done/" || bad "исходник не в done/"
[ ! -f "$IN/scan.pdf" ] && ok "исходника нет в inbox" || bad "исходник остался в inbox"

echo "2) Повторный запуск: уже распознанный PDF должен быть пропущен"
"$BASE/bin/ocrmypdf-batch.sh" "$IN" >/dev/null 2>"$TMP/err.log"
rc=$?
if [ "$rc" -eq 0 ] && ! grep -q "OCR:" "$TMP/err.log" 2>/dev/null; then
  ok "повторный прогон ничего не обработал (пропуск)"
else
  bad "повторный прогон повёл себя неожиданно (rc=$rc): $(cat "$TMP/err.log")"
fi

echo "3) Битый файл должен уйти в ошибки, а не ронять остальные"
mkdir -p "$TMP/bad"
printf 'not a pdf' > "$TMP/bad/broken.pdf"
touch -d '2 minutes ago' "$TMP/bad/broken.pdf"
"$BASE/bin/ocrmypdf-batch.sh" "$TMP/bad" >/dev/null 2>"$TMP/bad.log"
rc=$?
if [ "$rc" -ne 0 ] && [ ! -f "$TMP/bad/broken_OCR.pdf" ]; then
  ok "битый файл дал ошибку (код $rc), результата нет"
else
  bad "битый файл обработан неправильно (rc=$rc)"
fi

echo "4) pmOCR (форк) пакетно: PDF с текстовым слоем"
mkdir -p "$TMP/pmocr-in"
cp -p "$BASE/tests/sample_scan.pdf" "$TMP/pmocr-in/p.pdf"
touch -d '2 minutes ago' "$TMP/pmocr-in/p.pdf"
"$BASE/pmocr/pmocr.sh" --config="$BASE/pmocr/conf/pmocr.rus.conf" --batch --target=pdf "$TMP/pmocr-in" >/dev/null 2>&1
if [ -s "$TMP/pmocr-in/p_OCR.pdf" ] && pdftotext "$TMP/pmocr-in/p_OCR.pdf" - 2>/dev/null | grep -q "Тестовый документ"; then
  ok "pmOCR: результат с текстом на месте"
else
  bad "pmOCR: результата/текста нет"
fi

echo
if [ "$fail" -eq 0 ]; then
  echo "ИТОГ: ВСЕ ПРОВЕРКИ ПРОЙДЕНЫ"
  exit 0
else
  echo "ИТОГ: ЕСТЬ ОШИБКИ"
  exit 1
fi
