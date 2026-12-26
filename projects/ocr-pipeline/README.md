# OCR-конвейер: ocr-pipeline (OCRmyPDF + Tesseract) + форк pmOCR

Рабочая папка: `/home/oleg/projects/ocr-pipeline`.
Статус: **МВП работает и проверен на реальных исходниках** (прогон архива идёт в `OCR_OUT`, см. ниже).

- **ТЗ и развитие:** [`ocr-mvp-tz.md`](ocr-mvp-tz.md)
- **Приёмочный тест:** `./tests/acceptance.sh`
- **Форк pmOCR:** https://github.com/convergentaru/pmOCR (submodule `pmocr/`)
- История изменений: коммиты в `convergentaru/systemrescue-docs-i18n`

## Быстрый старт

```bash
cd /home/oleg/projects/ocr-pipeline
./bin/install-local.sh                       # каталоги ~/OCR/* и проверка зависимостей

# пакетно: файл или каталог (рекурсивно), результаты в ~/OCR/out
./bin/ocr-pipeline ~/OCR/inbox/PDF

# свой OUT-каталог и 2 параллельных воркера (для множества фото):
./bin/ocr-pipeline --out /путь/out --workers 2 ~/сканы

# служба наблюдения за каталогом (systemd --user):
cp examples/ocr-pipeline-watch.service ~/.config/systemd/user/
systemctl --user daemon-reload && systemctl --user enable --now ocr-pipeline-watch.service
journalctl --user -u ocr-pipeline-watch.service -f
```

## Что делает `bin/ocr-pipeline`

| Что | Как |
|---|---|
| Вход | PDF, PNG, JPEG, TIFF, BMP; каталоги — рекурсивно (без `done/ failed/ review/` и скрытых) |
| Выход | **отдельный OUT-каталог** (по умолчанию `~/OCR/out`): `<имя>_OCR.pdf` + `<имя>_OCR.txt` + `<имя>_OCR.json` |
| PDF/A | **по умолчанию PDF/A-2b** (`--output-type pdfa`); при сбое автоматически откат на обычный поисковый PDF с пометкой в `warnings`. Нужен простой PDF — `--output-type pdf` |
| Текст | sidecar `.txt` (OCRmyPDF) + извлекается из PDF; `--no-sidecar` отключает |
| Исходники | **не изменяются** (`--mode keep` по умолчанию); `--mode move` / `delete` — только явно |
| Языки | `-l rus+eng` по умолчанию |
| Предобработка | `--rotate-pages --deskew` по умолчанию; `--no-rotate`, `--no-deskew` |
| Повторы | SQLite-состояние `~/OCR/state/ocr.db` по SHA-256: то же содержимое повторно не обрабатывается (`--force` — заново). PDF с готовым текстовым слоем пропускаются |
| Оценка качества | `chars` (символов), `words`, `cyrillic_share`, `known_share` по словарям hunspell `ru_RU` + `en_US`; пороги: пустой текст; < 80 симв./стр.; known_share < 0.60 (при ≥ 15 слов); кириллица < 0.20 |
| Сомнительные | `~/OCR/review/<имя>_OCR/` — `pdf`, `txt`, `manifest.json`, **`REVIEW.md`** (причины + что делать) + `review/index.tsv` |
| Ошибки | `~/OCR/failed/<имя>_OCR/` — `error.log`, `manifest.json` + `failed/index.tsv`; конвейер не падает на одном файле |
| Реквизиты | извлекаются даты, суммы, ИНН/ОГРН/ОГРНИП/КПП/СНИЛС/БИК; ИНН/ОГРН/СНИЛС проверяются по контрольным суммам, несошедшиеся — в `warnings` |
| Журнал | `out/index.tsv` (status, confidence, known_share, chars, pages, время, source, output), `review/index.tsv`, `failed/index.tsv` |
| Наблюдение | `--watch DIR`: `inotifywait`, если установлен, иначе опрос (`--poll-interval 30`), файлы моложе 10 с откладываются |
| Многопоточность | `--workers N` (файлов параллельно) и `-j N` (ядер на файл; 0 = все) |

Коды возврата: 0 — без ошибок (done/review/skip), 1 — были ошибки, 2 — неверный вызов.

Манифест `*_OCR.json`:

```json
{
  "schema": "ocr-pipeline/manifest/v1",
  "source": "/путь/к/исходнику.pdf", "source_sha256": "…", "pages": 1,
  "lang": "rus+eng", "output_type": "pdfa", "duration_ms": 8123,
  "status": "done | review",
  "chars": 285, "words": 30, "cyrillic_share": 0.985, "known_share": 0.733,
  "confidence": 0.733,
  "review_reasons": [],
  "entities": {"dates": ["01.12.2026"], "amounts": ["12 345,67 руб"], "inn": [], "…": []},
  "warnings": [],
  "outputs": {"pdf": "…", "txt": "…", "manifest": "…"}
}
```

## Прогон архива реальных исходников

Исходники дела (сканы и фото) лежат в
`/home/oleg/projects/electronic-lawyer/01_case_originals/zhukovka_mkd14/`:

- `original_pdfs/` — 8 PDF (2 130 страниц, ~7 ГБ): `ЗАВ паспорт новый_0001.pdf` и
  `Том 1..7 (Воровского 8 Жук Мальцева 14).pdf` — все без текстового слоя;
- `source_mirror/` — 566 фото документов (~4 ГБ).

**Важно:** на корневом разделе свободно ~2 ГБ, поэтому OUT для архива вынесен на
внешний диск: **`/run/media/oleg/Ventoy1/OCR_OUT`** (396 ГБ свободно). `TMPDIR` при этом
остаётся на `/tmp/ocr-archive-tmp` (tmpfs): Ventoy1 — exFAT, а OCRmyPDF делает симлинк
на исходник в temp-каталоге, и на exFAT падает с `PermissionError` (код 15). Для одного
тома нужно ~1–2 ГБ temp. Исходники не изменяются.

Запуск (systemd --user, переживает закрытие сессии/чата):

```bash
mkdir -p ~/.config/systemd/user
cp examples/ocr-archive.service ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user start ocr-archive.service
# прогресс/итог:
tail -f /run/media/oleg/Ventoy1/OCR_OUT/archive.log
# сводка:
column -t -s $'\t' /run/media/oleg/Ventoy1/OCR_OUT/index.tsv | tail -20
```

Или вручную: `./bin/ocr-archive.sh` (переменные `ARCHIVE_SRC`, `ARCHIVE_OUT`,
`ARCHIVE_STATE`). Порядок: сначала тома PDF (`-j 3`), потом фото (`--workers 2 -j 1`).
Если конкретный том не осилит PDF/A — автоматический откат на обычный PDF с
предупреждением `pdfa_fallback` в манифесте.

## pmOCR (форк) — второй вариант

`pmocr/` — git submodule на наш форк https://github.com/convergentaru/pmOCR
(pmOCR 1.8.2, BSD-3-Clause; upstream `deajan/pmOCR` заморожен 06.01.2024).
В форке (`master`, коммит `a993bea`):

- `conf/pmocr.rus.conf` — конфиг Tesseract `rus+eng`, препроцессор ImageMagick,
  каталоги `~/OCR/inbox/*`, поллер вместо inotifywait, почта отключена;
- `default.conf`: `TESSERACT_OPTIONAL_ARGS` пуст (в Ubuntu traineddata только LSTM,
  `--oem 0` падает);
- `pmocr.sh`: исправлено затирание результата — при `FILENAME_ADDITION=''` исходник
  переименовывался в `<имя>_OCR.pdf` и затирал распознанный файл (теперь при
  совпадении имён к исходнику добавляется метка времени).

```bash
./pmocr/pmocr.sh --config=pmocr/conf/pmocr.rus.conf --batch --target=pdf ~/OCR/inbox/PDF
./pmocr/pmocr.sh --config=pmocr/conf/pmocr.rus.conf --batch --target=txt ~/OCR/inbox/PDF
./pmocr/pmocr.sh --config=pmocr/conf/pmocr.rus.conf --service
```

Особенности pmOCR: один `--target` за прогон (после первого исходник переименован),
результат кладётся рядом с исходником (в OUT не умеет), служба — юнит
`examples/pmocr-srv.service`. Для OUT/PDF/A/review/манифестов используйте
`bin/ocr-pipeline`.

## Окружение (проверено)

- Ubuntu 26.04, tesseract 5.5.0 (rus, eng, osd), poppler-utils, ImageMagick 7.1.2,
  ghostscript, OCRmyPDF 17.16.0 (`~/.local/bin/ocrmypdf`), Python 3.14; словари
  hunspell ru_RU + en_US в `/usr/share/hunspell`.
- Нет `inotifywait`, `unpaper`, `pngquant`, `jbig2`, `rapidocr` — опционально на P2.
- Root не нужен: всё в домашнем каталоге (и на внешнем диске для архива).

## Тесты

- `tests/acceptance.sh` — приёмочный тест МВП (хороший скан → out + PDF/A + sidecar +
  manifest; повтор → пропуск по state DB; пустой скан → review; битый → failed;
  pmOCR-форк).
- `tests/sample_scan.pdf|png` — синтетический русский «скан» 300 dpi.

## ABBYY

ABBYY FineReader Engine 11 CLI не используется: свободно скачать негде
(`ocr4linux.com` захвачен), нужен серийный номер; актуальная линейка — FineReader
Engine 12 по договору с ABBYY.

## Лицензии

- `pmocr/` — deajan/pmOCR 1.8.2, BSD-3-Clause (`pmocr/LICENCE.TXT`).
- `bin/`, `examples/`, `tests/`, `ocr-mvp-tz.md`, `README.md` — наши материалы.
