#!/usr/bin/env bash
# Приёмочный тест OCR-MVP (ТЗ, п. 8): прогоняет конвейер bin/ocr-pipeline на временных
# каталогах и проверяет результат. Не трогает ~/OCR.

set -uo pipefail

BASE="$(cd "$(dirname "$0")/.." && pwd)"
TMP="$(mktemp -d /tmp/ocr-accept.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

IN="$TMP/in"
OUT="$TMP/out"
REV="$TMP/review"
FAIL="$TMP/failed"
STATE="$TMP/state/ocr.db"
mkdir -p "$IN"
cp -p "$BASE/tests/sample_scan.pdf" "$IN/scan.pdf"

fail=0
ok()  { echo "  PASS: $*"; }
bad() { echo "  FAIL: $*"; fail=1; }

run() {
  "$BASE/bin/ocr-pipeline" --out "$OUT" --review "$REV" --failed "$FAIL" --state "$STATE" "$@"
}

echo "1) Пакетный прогон: хороший скан PDF"
run "$IN" >/dev/null 2>"$TMP/run1.log"
rc=$?
[ "$rc" -eq 0 ] && ok "код возврата 0" || { bad "код возврата $rc: $(tail -3 "$TMP/run1.log")"; }

OUTPDF="$OUT/scan_OCR.pdf"
OUTTXT="$OUT/scan_OCR.txt"
OUTJSON="$OUT/scan_OCR.json"
[ -s "$OUTPDF" ] && ok "создан $OUTPDF" || bad "нет результата $OUTPDF"
[ -s "$OUTTXT" ] && ok "создан sidecar $OUTTXT" || bad "нет sidecar $OUTTXT"
[ -s "$OUTJSON" ] && ok "создан manifest $OUTJSON" || bad "нет manifest"
[ -f "$IN/scan.pdf" ] && ok "исходник не тронут (лежит на месте)" || bad "исходник исчез"

if [ -s "$OUTPDF" ]; then
  if pdftotext "$OUTPDF" - 2>/dev/null | grep -q "Тестовый документ"; then
    ok "текст извлекается из PDF"
  else
    bad "текст не извлекается из PDF"
  fi
  if pdffonts "$OUTPDF" 2>/dev/null | tail -n +3 | grep -q .; then
    ok "в PDF встроен шрифт (текстовый слой)"
  else
    bad "в PDF нет встроенного шрифта"
  fi
  if strings "$OUTPDF" 2>/dev/null | grep -q "pdfaid:part>2" && strings "$OUTPDF" 2>/dev/null | grep -q "pdfaid:conformance>B"; then
    ok "PDF/A: метка XMP pdfaid part=2 conformance=B (PDF/A-2b)"
  elif pdfinfo "$OUTPDF" 2>/dev/null | grep -qi "PDF/A"; then
    ok "PDF/A по pdfinfo"
  else
    bad "PDF не помечен как PDF/A"
  fi
fi
if [ -s "$OUTJSON" ] && python3 -c "import json,sys; m=json.load(open('$OUTJSON')); sys.exit(0 if m['status']=='done' and m['chars']>100 and m['pages']==1 else 1)" 2>/dev/null; then
  ok "manifest: status=done, chars>100, pages=1"
else
  bad "manifest неверный: $(head -c 300 "$OUTJSON" 2>/dev/null)"
fi

echo "2) Повторный запуск: по state DB должен быть пропуск"
run "$IN" >/dev/null 2>"$TMP/run2.log"
rc=$?
if [ "$rc" -eq 0 ] && grep -q "Пропуск" "$TMP/run2.log" && [ ! -e "$OUT/scan_OCR.1.pdf" ]; then
  ok "повторный прогон пропустил файл (SHA-256 в state DB)"
else
  bad "повторный прогон не пропустил: $(cat "$TMP/run2.log")"
fi

echo "3) Пустой (белый) скан → должен уйти в review/"
python3 - "$IN/blank.png" <<'PY'
import sys
from PIL import Image
Image.new("L", (1240, 1754), "white").save(sys.argv[1], dpi=(150, 150))
PY
run "$IN" >/dev/null 2>"$TMP/run3.log"
if [ -d "$REV/blank_OCR" ] && [ -s "$REV/blank_OCR/REVIEW.md" ] && [ -s "$REV/blank_OCR/manifest.json" ]; then
  ok "пустой скан попал в review/blank_OCR с REVIEW.md и manifest.json"
else
  bad "пустой скан не попал в review: $(cat "$TMP/run3.log")"
fi
grep -q "пустой текст" "$REV/blank_OCR/REVIEW.md" 2>/dev/null && ok "причина ревью указана" || bad "причина ревью не указана"

echo "4) Битый файл → failed/, остальное не ломается"
mkdir -p "$TMP/bad"
printf 'not a pdf' > "$TMP/bad/broken.pdf"
run "$TMP/bad" >/dev/null 2>"$TMP/run4.log"
rc=$?
if [ "$rc" -ne 0 ] && [ -s "$FAIL/broken_OCR/manifest.json" ] && [ -s "$FAIL/broken_OCR/error.log" ]; then
  ok "битый файл попал в failed/broken_OCR (код возврата $rc)"
else
  bad "битый файл обработан неправильно (rc=$rc, $(cat "$TMP/run4.log"))"
fi

echo "5) pmOCR (форк) пакетно: PDF с текстовым слоем"
mkdir -p "$TMP/pmocr-in"
cp -p "$BASE/tests/sample_scan.pdf" "$TMP/pmocr-in/p.pdf"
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
