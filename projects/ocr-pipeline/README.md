# OCR-конвейер: pmOCR (Tesseract) + OCRmyPDF

Рабочая папка: `/home/oleg/projects/ocr-pipeline`. Настроены оба варианта распознавания
русских сканов и проверены на тестовом документе.

- **ТЗ на МВП и развитие:** [`ocr-mvp-tz.md`](ocr-mvp-tz.md) — архитектура, алгоритмы,
  этапы P0–P3, критерии приёмки, бэклог и что нужно от владельца документов.
- **Приёмочный тест:** `./tests/acceptance.sh` (проверено 26.12.2026: все проверки пройдены).

## Состав

```
ocr-pipeline/
├── pmocr/                      submodule: наш форк https://github.com/convergentaru/pmOCR
│                              (pmOCR 1.8.2, BSD-3-Clause; upstream deajan/pmOCR заморожен 06.01.2024)
│   └── conf/pmocr.rus.conf     наш конфиг pmOCR: tesseract, rus+eng, без почты, каталоги ~/OCR
├── bin/ocrmypdf-batch.sh       пакетная обёртка над OCRmyPDF + режим наблюдения
├── bin/install-local.sh        создаёт каталоги ~/OCR и проверяет зависимости (без root)
├── examples/ocrmypdf-watch.service  systemd --user unit для наблюдения
├── examples/pmocr-srv.service       systemd --user unit для службы pmOCR
├── tests/sample_scan.pdf|png   тестовый «скан» (русский текст, 300 dpi)
├── tests/acceptance.sh         приёмочный тест MVP (пакет, sidecar, пропуск, ошибки, pmOCR)
├── ocr-mvp-tz.md                ТЗ: архитектура, алгоритмы, этапы, критерии приёмки
└── README.md
```

## Окружение (проверено)

- Ubuntu 26.04, tesseract 5.5.0, языки `rus`, `eng`, `osd` (LSTM).
- poppler-utils (`pdffonts`, `pdftotext`), ImageMagick 7.1.2 (`convert`), ghostscript.
- OCRmyPDF 17.16.0 (`~/.local/bin/ocrmypdf`).
- `inotifywait` не установлен → в pmOCR используется встроенный поллер, в обёртке — опрос.
- Root/sudo не нужны: всё работает из домашнего каталога.

## Быстрый старт

```bash
cd /home/oleg/projects/ocr-pipeline
./bin/install-local.sh          # каталоги ~/OCR + проверка зависимостей

# 1) OCRmyPDF — пакетно по каталогу (результат <имя>_OCR.pdf, исходник уедет в done/)
./bin/ocrmypdf-batch.sh ~/OCR/inbox/PDF

#    поисковый PDF/A-2b:
./bin/ocrmypdf-batch.sh --output-type pdfa ~/OCR/inbox/PDF

#    следить за каталогом:
./bin/ocrmypdf-batch.sh --watch ~/OCR/inbox/PDF

# 2) pmOCR — пакетно (один целевой формат за прогон!):
./pmocr/pmocr.sh --config=pmocr/conf/pmocr.rus.conf --batch --target=pdf ~/OCR/inbox/PDF
./pmocr/pmocr.sh --config=pmocr/conf/pmocr.rus.conf --batch --target=txt ~/OCR/inbox/PDF

#    служба (мониторинг ~/OCR/inbox/{PDF,TEXT,CSV}):
./pmocr/pmocr.sh --config=pmocr/conf/pmocr.rus.conf --service
```

Оба инструмента по умолчанию кладут результаты рядом с исходниками (`*_OCR.pdf`) и
переносят исходники в `done/` внутри обрабатываемого каталога (у pmOCR — в `~/OCR/done`).

## pmOCR: что настроено и грабли

`pmocr/conf/pmocr.rus.conf` (в форке) отличается от upstream `default.conf`:

| Параметр | Значение | Зачем |
|---|---|---|
| `OCR_ENGINE` | `tesseract` | без ABBYY |
| `TESSERACT_OCR_ENGINE_INPUT_ARG` | `-l rus+eng` | русский + английский |
| `TESSERACT_OPTIONAL_ARGS` | пусто | **`--oem 0` из исходного конфига не работает**: в Ubuntu traineddata только LSTM, tesseract 5 падает с `components are not present` |
| `RESOLUTION` | `300` | 600 слишком тяжёл; для плохих сканов можно поднять |
| `OCR_PREPROCESSOR_EXEC` | `convert` | штатный препроцессор ImageMagick: снятие рамки, deskew, sharpen |
| `DESTINATION_MAILS` | пусто | не настроен SMTP |
| `INOTIFYWAIT_SUPPORT` | `false` | inotifywait не установлен → поллер |
| `MOVE_ORIGINAL_ON_SUCCESS` | `~/OCR/done` | см. ниже |
| `FILENAME_ADDITION` | пусто | чистые имена `*_OCR.pdf` |
| `FILE_PERMISSIONS` | `644` | по умолчанию umask 0077 даёт `600` |
| `CHECK_PDF` | `true` | пропуск PDF с готовым текстовым слоем |

**Важная грабля №1 — затирание результата (исправлено в нашем форке).** При
`FILENAME_ADDITION=''` upstream-pmOCR после успеха переименовывает исходник в
`<имя>_OCR.pdf` — то же имя, что у результата OCR, и исходник затирает распознанный
файл (получается копия скана без текста). В форке `convergentaru/pmOCR` это исправлено
(при совпадении имён исходник получает метку времени), а в нашем конфиге дополнительно
включён `MOVE_ORIGINAL_ON_SUCCESS`, поэтому исходник уезжает в `~/OCR/done/`.

**Грабля №2 — несколько `--target` за один запуск.** pmOCR обрабатывает цели
последовательно, и после первой исходник уже переименован/перенесён → `--target=pdf
--target=txt` даст только PDF. Запускайте отдельно на копиях или берите OCRmyPDF
с `--sidecar` (даёт и PDF, и .txt за один проход).

**Грабля №3 — служба.** `pmocr-srv` из upstream рассчитан на `/etc/pmocr` и
`/usr/local/bin` (нужен root). Без root запускайте `pmocr.sh --service --config=...`
(пример systemd --user unit — в `examples/pmocr-srv.service`). Каталог CSV у
Tesseract — эвристика (пробелы → `;`), для таблиц лучше OCRmyPDF + отдельный парсер.

Лог pmOCR: `~/pmocr.OCR-RU.log` (и `~/pmocr.log`).

## OCRmyPDF-обёртка

`bin/ocrmypdf-batch.sh` — один файл, без зависимостей кроме самого OCRmyPDF:

- рекурсивный обход каталога или одиночный файл (PDF, PNG, JPEG, TIFF, BMP);
- языки `rus+eng` (`-l`), `--skip-text`, по умолчанию `--rotate-pages --deskew`;
- пропуск PDF с уже имеющимся текстом (проверка по `pdffonts`/`pdftotext`, плюс
  обработка кода 6 OCRmyPDF) и файлов с суффиксом `_OCR`;
- имя результата `<имя>_OCR.pdf` (при конфликте добавляется метка времени);
- исходник после успеха: `move` (в `<каталог>/done/`, по умолчанию), `delete`, `keep`;
- `--sidecar` — .txt рядом с PDF; `--output-type pdfa` — архивный PDF/A;
- `--watch DIR` — наблюдение: через `inotifywait`, если он есть, иначе опрос каждые 30 с
  (`--poll-interval`), файлы моложе 10 с откладываются (`--min-age`);
- `EXTRA_ARGS="--clean --remove-background"` — дополнительные ключи OCRmyPDF.

## Результаты теста (26.12.2026, тестовый «скан» A4 300 dpi, русский текст)

| | pmOCR (tesseract) | OCRmyPDF 17.16 |
|---|---|---|
| PDF → PDF с текстом | да, 36–44 с/стр. | да, 8–9 с/стр. |
| Время всего прогона | 44 с (PDF), 35 с (TXT) | 8 с (PDF), 9 с (PNG) |
| Размер результата | 97,8 КБ (из 223 КБ) | 124,9 КБ (из 223 КБ) |
| Точность текста | 100 % строк, «№» распознан | 100 % строк, «№» → «No» |
| PDF/A | нет | да (`--output-type pdfa`) |
| Предобработка | ImageMagick (встроено в конфиг) | `--deskew`, `--rotate-pages`, `--clean` |
| Наблюдение за каталогом | поллер + система целей | `--watch` (inotify или опрос) |
| Исходник | `done/` (в конфиге) | `done/` (по умолчанию) |

Вывод: по этому образцу качество текста фактически одинаковое (единственное отличие —
символ `№`), OCRmyPDF в 4–5 раз быстрее и умеет PDF/A и sidecar .txt, зато pmOCR даёт
раскладку целей PDF/TXT/CSV и препроцессор «из коробки». Для потока документов лучше
OCRmyPDF; pmOCR полезен, если нужны именно его цели или привычный конфиг.

## ABBYY FineReader Engine 11 CLI — почему не настроен

Коммерческий SDK, свободно скачать негде: сайт распространения `ocr4linux.com` больше не
принадлежит ABBYY (сейчас на домене посторонний сайт), установка требует валидного
серийного номера и активации. Актуальная линейка — FineReader Engine 12 (через ABBYY,
по договору). Поэтому оба настроенных варианта работают на Tesseract.

## Лицензии

- `pmocr/` — код deajan/pmOCR 1.8.2, лицензия BSD-3-Clause (`pmocr/LICENCE.TXT`).
- `pmocr/` — submodule на форк https://github.com/convergentaru/pmOCR: upstream + наш конфиг
  `conf/pmocr.rus.conf`, исправление затирания результата и выключенный по умолчанию `--oem 0`.
- `bin/`, `examples/`, `README.md` — наши скрипты, юниты и документация.
