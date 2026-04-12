# docsWorker.nim — Справочник

Высокоуровневый API для индексации и полнотекстового поиска через Xapian 1.4.x.  
Компиляция: `nim cpp -d:release` — флаги `-lxapian` подключаются автоматически через `libXapian.nim`.

---

## Архитектура

```
docsWorker.nim
├── Мост исключений C++ → Nim   (raiseIfXapianError, XapianCppError)
├── IndexWorker                 (запись + поиск через WritableDatabase)
├── SearchWorker                (только чтение, параллельный)
├── IndexOptions                (настройки индексации)
├── SearchResult / SearchStats  (результаты поиска)
└── Утилиты                     (форматирование, сортировка, пагинация)
```

---

## Слоты значений документа

| Константа | Номер | Содержимое |
|---|---|---|
| `SLOT_PATH` | 0 | Путь / URI документа |
| `SLOT_MTIME` | 1 | Время изменения `"yyyyMMddHHmmss"` |
| `SLOT_SIZE` | 2 | Размер файла (sortable-encoded double) |
| `SLOT_TITLE` | 3 | Заголовок / имя файла без расширения |
| `SLOT_LANG` | 4 | Язык (ISO, напр. `"russian"`) |
| `SLOT_TYPE` | 5 | Расширение / MIME-тип (напр. `".md"`) |

## Булевы префиксы термов

| Константа | Префикс | Назначение |
|---|---|---|
| `PREFIX_EXT` | `"E"` | Расширение файла |
| `PREFIX_LANG` | `"L"` | Язык |
| `PREFIX_TYPE` | `"T"` | Тип |
| `PREFIX_HASH` | `"H"` | Хеш пути (уникальный ключ документа) |
| `PREFIX_TITLE` | `"S"` | Заголовок (Subject, как в Omega) |

> `PREFIX_PATH` (`"P"`) намеренно **не используется** как Boolean-терм: кириллические и длинные пути превышают лимит Xapian в 245 байт. Путь хранится в `SLOT_PATH` (value-слот). Уникальность документа обеспечивает `PREFIX_HASH`.

---

## Мост исключений C++ → Nim

Xapian бросает C++ исключения, которые не перехватываются стандартным Nim `except`. Мост реализован через `{.emit.}` блок с `thread_local` буфером:

```nim
type XapianCppError* = object of CatchableError
  ## Nim-обёртка над Xapian::Error. Перехватывается обычным except.

proc raiseIfXapianError*() {.inline.}
  ## Вызывается после indexTextSafe / replaceDocumentSafe.
  ## Если C++ поймал ошибку — бросает XapianCppError с текстом описания.
```

**Паттерн использования:**
```nim
indexTextSafe(tg, text, 1, "")
raiseIfXapianError()
```

---

## Перечисления

### SearchMode

| Значение | Описание |
|---|---|
| `smExact` | AND по стеммированным формам всех слов запроса |
| `smPhrase` | Точная фраза (слова подряд) |
| `smBoolean` | Булев синтаксис: `AND`, `OR`, `NOT`, `+`, `-` |
| `smFuzzy` | Wildcard `*`, частичное совпадение, орфокоррекция |
| `smNear` | Слова рядом (NEAR) |

### SortMode

| Значение | Описание |
|---|---|
| `smRelevance` | По убыванию веса BM25 (по умолчанию) |
| `smDateAsc` | По дате изменения, сначала старые |
| `smDateDesc` | По дате изменения, сначала новые |
| `smSizeAsc` | По размеру файла, сначала меньшие |
| `smSizeDesc` | По размеру файла, сначала большие |
| `smAlphaAsc` | По пути A→Z |
| `smAlphaDesc` | По пути Z→A |

### OutputFormat

| Значение | Описание |
|---|---|
| `ofTable` | Таблица с выравниванием для терминала |
| `ofJson` | JSON-массив объектов |
| `ofCsv` | CSV с заголовком |
| `ofHtml` | HTML `<ol>` список |
| `ofMarkdown` | Markdown `###` заголовки |
| `ofPlain` | Простой текст |

### WeightScheme

| Значение | Описание |
|---|---|
| `wsBM25` | BM25 — рекомендуется по умолчанию |
| `wsBM25Plus` | BM25+ — лучше для длинных документов |
| `wsTfIdf` | TF-IDF |
| `wsBool` | Булев (все совпавшие = вес 1) |
| `wsTrad` | Традиционный Okapi |
| `wsDLH` | DLH |
| `wsDPH` | DPH |

---

## Типы данных

### IndexOptions

Настройки индексации. Создавайте через `defaultIndexOptions()` и меняйте нужные поля.

```nim
IndexOptions* = object
  stemLang*:       string    # Язык стеммера: "russian", "english" и др.
  maxResults*:     int       # Максимум результатов поиска по умолчанию
  chunkSize*:      int       # Размер чанка при чтении файлов (байт)
  ignoreHidden*:   bool      # Пропускать скрытые файлы/директории (начинаются с ".")
  followSymlinks*: bool      # Следовать символическим ссылкам
  extensions*:     seq[string]  # Белый список расширений (без точки: "txt", "md")
  ignoreDirs*:     seq[string]  # Имена директорий для пропуска
  minFileSize*:    int64     # Минимальный размер файла (0 = без ограничения)
  maxFileSize*:    int64     # Максимальный размер файла (0 = без ограничения)
  weightScheme*:   WeightScheme  # Весовая схема
  indexPositions*: bool      # Индексировать позиции термов (нужно для smPhrase)
```

**Расширения по умолчанию:** `txt md rst org html htm xml json yaml yml toml csv tsv nim py js ts go rs c cpp h hpp java kt cs rb php swift lua sh bash zsh fish sql r`

**Игнорируемые директории по умолчанию:** `.git .hg .svn node_modules .venv venv __pycache__ .idea .vscode build dist _build`

### SearchResult

```nim
SearchResult* = object
  docId*:    uint64              # Числовой ID документа в базе Xapian
  path*:     string              # Путь / URI (из SLOT_PATH)
  title*:    string              # Заголовок (из SLOT_TITLE)
  snippet*:  string              # Фрагмент текста (до 200 символов Unicode)
  score*:    float               # Вес BM25
  percent*:  int                 # Процент релевантности [0..100]
  rank*:     uint64              # Позиция в результатах (с 0)
  fileSize*: int64               # Размер файла в байтах
  modified*: string              # Дата изменения "yyyyMMddHHmmss"
  lang*:     string              # Язык (из SLOT_LANG)
  fileType*: string              # Расширение (из SLOT_TYPE)
  metadata*: Table[string, string]  # Дополнительные метаданные
```

### SearchStats

```nim
SearchStats* = object
  totalLower*:     uint64   # Нижняя оценка числа совпадений
  totalEstimated*: uint64   # Оценочное число совпадений
  totalUpper*:     uint64   # Верхняя оценка числа совпадений
  returnedCount*:  int      # Фактически возвращено результатов
  queryTimeMs*:    float    # Время запроса в миллисекундах
  correctedQuery*: string   # Исправленный запрос (орфокоррекция)
  maxWeight*:      float    # Максимальный вес в выборке
```

### IndexWorker

```nim
IndexWorker* = ref object
  dbPath*:   string                # Путь к директории базы
  db*:       XapianWritableDatabase
  opts*:     IndexOptions
  stem*:     XapianStem
  tgen*:     XapianTermGenerator
  qparser*:  XapianQueryParser
  sortMode*: SortMode
```

Открывает `WritableDatabase` — только один экземпляр на одну базу одновременно.

### SearchWorker

```nim
SearchWorker* = ref object
  dbPath*:  string
  db*:      XapianDatabase         # Read-only
  opts*:    IndexOptions
  stem*:    XapianStem
  qparser*: XapianQueryParser
```

Открывает `Database` (read-only) — можно открывать несколько параллельно.

---

## Инициализация

### Опции по умолчанию

```nim
proc defaultIndexOptions*(): IndexOptions
  ## Возвращает IndexOptions с разумными значениями по умолчанию.
```

### Создание воркеров

```nim
proc newIndexWorker*(path: string,
                     opts: IndexOptions = defaultIndexOptions()): IndexWorker
  ## Открывает или создаёт базу Xapian для записи.
  ## path — директория базы (DB_CREATE_OR_OPEN).

proc newSearchWorker*(path: string, stemLang: string = "russian"): SearchWorker
  ## Открывает базу только для чтения.

proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker
  ## In-memory база — для тестов. dbPath = ":memory:".
  ## getDocCountFresh недоступен для in-memory баз.

proc close*(w: IndexWorker)
  ## commit + close WritableDatabase.

proc close*(w: SearchWorker)
  ## Закрывает Database.
```

**Пример:**
```nim
var opts = defaultIndexOptions()
opts.stemLang     = "russian"
opts.weightScheme = wsBM25

let w = newIndexWorker("my_index", opts)
defer: w.close()
```

---

## Статистика и метаданные

```nim
proc getDocCount*(w: IndexWorker): uint64
  ## Счётчик из WritableDatabase — кэшируется. После удаления может быть устаревшим.

proc getDocCount*(w: SearchWorker): uint64

proc getDocCountFresh*(w: IndexWorker): uint64
  ## Актуальный счётчик — открывает отдельный XapianDatabase с диска.
  ## Используйте после deleteDocument для корректного значения.
  ## Недоступно для in-memory баз.

proc getAverageLength*(w: SearchWorker): float
proc getLastDocId*(w: IndexWorker): uint64

proc getMetadata*(w: IndexWorker, key: string): string
proc setMetadata*(w: IndexWorker, key: string, value: string)

proc termExists*(w: SearchWorker, term: string): bool
proc getTermFreq*(w: SearchWorker, term: string): uint64

proc getSpellingSuggestion*(w: SearchWorker, word: string): string
  ## Орфографическое исправление (Xapian 1.4.x: get_spelling_suggestion).

proc validateIndex*(w: IndexWorker): bool
proc validateIndex*(w: SearchWorker): bool
  ## true если база содержит хотя бы один документ.

proc commitIndex*(w: IndexWorker)
  ## Явный commit без закрытия базы.
```

---

## Индексация файлов

### Сканирование файловой системы

```nim
proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string]
  ## Возвращает список файлов с учётом opts.ignoreHidden, opts.ignoreDirs,
  ## opts.followSymlinks, opts.minFileSize, opts.maxFileSize.

proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string]
  ## Фильтрует по расширениям (без точки, case-insensitive).

proc shouldSkip*(filePath: string, opts: IndexOptions): bool
  ## true если файл должен быть пропущен по правилам opts.

proc extractText*(filePath: string): string
  ## Извлекает текст из файла. HTML/XML: удаляет теги.
  ## JSON: извлекает строковые значения. Прочие: возвращает сырое содержимое.
```

### Индексация одного файла

```nim
proc indexFile*(w: IndexWorker, filePath: string): bool
  ## Индексирует один файл с диска.
  ## false если файл пропущен по shouldSkip, не существует,
  ## содержит < 2 байт текста или произошла ошибка Xapian.
  ## Уникальность обеспечивается через PREFIX_HASH & hash(filePath).
```

### Индексация директорий

```nim
proc indexDirectory*(w: IndexWorker, dirPath: string,
                     recursive: bool = true): int
  ## Индексирует все подходящие файлы. Возвращает число успешно
  ## проиндексированных. Автоматически вызывает commit в конце.

proc indexDirectoryProgress*(w: IndexWorker, dirPath: string,
                              recursive: bool = true,
                              onProgress: proc(done, total: int,
                                               path: string)): int
  ## То же, но вызывает onProgress после каждого файла.
  ## onProgress вызывается независимо от результата indexFile.
```

**Пример с прогрессом:**
```nim
let count = w.indexDirectoryProgress("/home/user/docs", recursive = true,
  proc(done, total: int, path: string) =
    stdout.write &"\r{done}/{total} {splitFile(path).name}"
    stdout.flushFile())
echo ""
```

### Индексация произвольного контента

```nim
proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "", lang: string = ""): XapianDocId {.discardable.}
  ## Индексирует произвольный документ (URI + текст).
  ## path используется как URI и ключ уникальности (через hash(path)).
  ## Если документ с таким path уже существует — заменяет его.

proc indexStrings*(w: IndexWorker, docs: seq[(string, string)])
  ## Индексирует набор (uri, content). commit в конце.
```

**Пример:**
```nim
w.indexStrings(@[
  ("wiki:xapian", "Xapian — поисковая библиотека с открытым исходным кодом"),
  ("doc:readme",  "# README\n\nОписание проекта..."),
])
```

---

## Удаление документов

```nim
proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.}
  ## Удаляет документ по пути/URI. true если документ существовал.
  ## Поиск по PREFIX_HASH & hash(path) — стабильный ASCII-терм,
  ## независимый от длины пути и кириллики.
  ## После вызова используйте getDocCountFresh для актуального счётчика.

proc deleteDocumentById*(w: IndexWorker, docId: uint64)
  ## Удаляет документ по числовому ID. Автоматически вызывает commit.

proc clearIndex*(w: IndexWorker)
  ## Полностью пересоздаёт базу: commit → close → removeDir → create.
```

---

## Поиск

### Основные функции поиска

```nim
proc search*(w: SearchWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance
            ): (seq[SearchResult], SearchStats)
  ## Главная функция поиска для SearchWorker.
  ## limit = -1 → использует opts.maxResults.

proc search*(w: IndexWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance
            ): (seq[SearchResult], SearchStats)
  ## Поиск через IndexWorker (открывает временный read-only Database).
```

**Пример:**
```nim
let (results, stats) = sw.search("поиск библиотека", smBoolean, limit = 10)
echo &"Найдено: ~{stats.totalEstimated}"
for r in results:
  echo &"[{r.rank+1}] {r.path} ({r.percent}%)"
```

### Специализированный поиск

```nim
proc searchByField*(w: SearchWorker, field, value: string,
                    limit: int = -1): (seq[SearchResult], SearchStats)
  ## Поиск по полю QueryParser: field:value.
  ## Поддерживаемые поля: "path", "ext", "lang", "type", "title".

proc searchByPath*(w: SearchWorker,
                   pathPattern: string): (seq[SearchResult], SearchStats)
  ## Поиск по SLOT_PATH через newQueryValueGe.

proc searchByExtension*(w: SearchWorker, ext: string,
                        limit: int = -1): (seq[SearchResult], SearchStats)
  ## Поиск по расширению (с точкой или без: ".md" или "md").

proc searchByDateRange*(w: SearchWorker,
                        after, before: string): (seq[SearchResult], SearchStats)
  ## Поиск по диапазону дат. Формат: "yyyyMMddHHmmss".

proc searchBySize*(w: SearchWorker,
                   minBytes, maxBytes: int64): (seq[SearchResult], SearchStats)
  ## Поиск по диапазону размеров файлов.

proc searchCombined*(w: SearchWorker, textQuery: string,
                     ext: string = "", dateAfter: string = "",
                     dateBefore: string = "",
                     mode: SearchMode = smExact,
                     limit: int = -1): (seq[SearchResult], SearchStats)
  ## Текстовый запрос + опциональные фильтры расширения и диапазона дат.
```

### Низкоуровневый поиск

```nim
proc searchQuery*(db: XapianDatabase, query: XapianQuery,
                  first: int = 0, maxItems: int = 50,
                  checkAtLeast: int = 0,
                  sortMode: SortMode = smRelevance,
                  sortSlot: XapianSlot = SLOT_MTIME,
                  scheme: WeightScheme = wsBM25
                 ): (seq[SearchResult], SearchStats)
  ## Поиск с готовым XapianQuery объектом.
```

### Построение запросов

```nim
proc andQuery*(a, b: XapianQuery): XapianQuery
proc orQuery*(a, b: XapianQuery): XapianQuery
proc andNotQuery*(a, b: XapianQuery): XapianQuery
proc filterQuery*(main, filter: XapianQuery): XapianQuery

proc buildValueRangeQuery*(slot: XapianSlot, lo, hi: string): XapianQuery
proc buildValueGeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildValueLeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildDateRangeQuery*(after, before: string): XapianQuery
proc buildSizeRangeQuery*(minBytes, maxBytes: int64): XapianQuery
proc buildExtensionQuery*(ext: string): XapianQuery
proc buildFieldQuery*(qp: var XapianQueryParser, field, value: string): XapianQuery

proc parseQueryString*(w: SearchWorker, raw: string,
                       mode: SearchMode = smBoolean): XapianQuery
  ## Парсит строку запроса через QueryParser воркера.
```

### Доступ к отдельным документам

```nim
proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult]
  ## Возвращает документ по ID или none если не найден.

proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string]
  ## Все термы в индексе, опционально с фильтрацией по префиксу.
  ## Пример: getAllTerms("E") → все расширения файлов.

proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string]
  ## Все термы конкретного документа.
```

---

## Расширение запроса (ESet / псевдорелевантная обратная связь)

```nim
proc expandQuery*(w: SearchWorker, query: XapianQuery,
                  relevantDocIds: seq[uint64],
                  maxTerms: int = 10): seq[string]
  ## Возвращает термы для расширения запроса на основе ESet.
  ## relevantDocIds — docId документов, которые считаются релевантными.
  ## Булевы термы (E, L, T, H, S) автоматически фильтруются.
  ## Запрашивает maxTerms*3 кандидатов, возвращает maxTerms чистых слов.
```

**Пример:**
```nim
let (results, _) = sw.search("поиск", smExact, limit = 3)
let docIds = results.mapIt(it.docId)
let baseQ  = sw.parseQueryString("поиск", smExact)
let terms  = sw.expandQuery(baseQ, docIds, maxTerms = 8)
# terms = @["библиотека", "индекс", "терм", ...]
```

---

## Орфография и стемминг

```nim
proc addSpelling*(w: IndexWorker, word: string, freq: int = 1)
  ## Добавляет слово в орфографическую базу.

proc addSynonym*(w: IndexWorker, term: string, synonym: string)
  ## Добавляет синоним.

proc stemWord*(w: IndexWorker, word: string): string
proc stemWord*(w: SearchWorker, word: string): string
  ## Стеммирует слово через стеммер воркера.

proc getStemLanguages*(): string
  ## Список поддерживаемых языков стеммера через пробел.
```

---

## Снипеты и подсветка

```nim
proc generateSnippet*(content: string, query: string = "",
                      maxLen: int = 200): string
  ## Генерирует сниппет из текста. Если задан query — пытается найти
  ## вхождение поисковых слов и вернуть контекст вокруг них.
  ## maxLen — в символах Unicode (не байтах).

proc highlightTerms*(text: string, terms: seq[string],
                     color: ForegroundColor = fgYellow): string
  ## Подсвечивает термы в тексте через ANSI escape-коды.

proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string
  ## Обрезает строку до maxLen байт с суффиксом.
```

---

## Вспомогательные функции

```nim
proc pathToAscii*(path: string): string
  ## Кодирует путь в ASCII-совместимую форму через percent-encoding.
  ## Байты вне 0x21..0x7E заменяются на %XX.
  ## Используется внутри при добавлении Boolean-термов.

proc xapianVersion*(): string
  ## Версия Xapian в виде строки "1.4.30".

proc xapianVersionTuple*(): tuple[major, minor, rev: int]
  ## Версия Xapian как кортеж.

proc getSupportedExtensions*(): seq[string]
  ## Список расширений из defaultIndexOptions().

proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float, terms: int64]
  ## Статистика индекса: число документов, средняя длина, число уникальных термов.
  ## docs читается из WritableDatabase (кэш).

proc printIndexStats*(w: IndexWorker)
  ## Печатает статистику в stdout.
```

---

## Форматирование результатов

```nim
proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string
  ## Форматирует результаты в выбранный формат.

proc printResults*(results: seq[SearchResult], fmt: OutputFormat = ofTable)
  ## Печатает результаты в stdout.

proc displayResults*(results: seq[SearchResult], stats: SearchStats,
                     hiTerms: seq[string] = @[])
  ## Выводит результаты с заголовком статистики и подсветкой термов.

proc exportResults*(results: seq[SearchResult], filePath: string,
                    fmt: OutputFormat = ofJson)
  ## Сохраняет результаты в файл.

proc saveReport*(results: seq[SearchResult], stats: SearchStats,
                 filePath: string)
  ## Сохраняет JSON-отчёт с результатами и статистикой.
```

---

## Сортировка, пагинация, фильтрация

```nim
proc sortResults*(results: var seq[SearchResult], mode: SortMode)
  ## Сортирует результаты in-place по выбранному режиму.

proc filterByScore*(results: seq[SearchResult],
                    minPercent: int = 0,
                    minScore: float = 0.0): seq[SearchResult]
  ## Фильтрует по минимальному проценту и/или весу.

proc paginateResults*(results: seq[SearchResult],
                      page: int, perPage: int): seq[SearchResult]
  ## Возвращает срез результатов для страницы page (с 1).

proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult]
  ## Убирает дубли по полю path.

proc topN*(results: seq[SearchResult], n: int): seq[SearchResult]
  ## Первые N результатов.
```

---

## Агрегация

```nim
proc groupByField*(results: seq[SearchResult],
                   field: string): Table[string, seq[SearchResult]]
  ## Группирует по полю. Поддерживаемые поля: "ext"/"type", "lang", "modified".

proc countByField*(results: seq[SearchResult],
                   field: string): Table[string, int]
  ## Считает документы по полю.
```

---

## Полный пример

```nim
import docsWorker

# Инициализация
var opts = defaultIndexOptions()
opts.stemLang     = "russian"
opts.weightScheme = wsBM25Plus

let w = newIndexWorker("my_index", opts)
defer: w.close()

# Очистка перед первой индексацией
w.clearIndex()

# Индексация директории
let count = w.indexDirectory("/home/user/docs", recursive = true)
echo &"Проиндексировано: {count} файлов"

# Добавление документов вручную
w.indexStrings(@[
  ("note:intro", "Введение в полнотекстовый поиск"),
])

# Поиск
let sw = newSearchWorker("my_index")
defer: sw.close()

let (results, stats) = sw.search("поиск", smBoolean, limit = 5)
echo &"Найдено: ~{stats.totalEstimated} | Время: {stats.queryTimeMs:.1f}мс"
displayResults(results, stats)

# Удаление
discard w.deleteDocument("/home/user/docs/old.txt")
echo &"Документов: {w.getDocCountFresh()}"

# Форматирование
let json = formatResults(results, ofJson)
saveReport(results, stats, "report.json")
```

---

## Важные ограничения и особенности

### Хеш как уникальный ключ

Документы идентифицируются по `PREFIX_HASH & toHex(hash(path) and 0x7FFFFFFF)`. Хеш вычисляется **только от пути** (без mtime) — это обеспечивает стабильность между запусками. `deleteDocument(path)` воспроизводит тот же хеш и находит документ через `termExists`.

### Кириллика в путях

Boolean-термы Xapian ограничены 245 байтами и требуют ASCII-совместимого содержимого. Кириллические пути нарушают это ограничение. Решение: путь хранится в `SLOT_PATH` (value-слот, без ограничений), а для уникальности используется хеш.

### getDocCount vs getDocCountFresh

`getDocCount(w: IndexWorker)` возвращает кэшированное значение из `WritableDatabase`. После `deleteDocument` (который вызывает `commit`) кэш ещё не обновлён. Используйте `getDocCountFresh(w)`, который открывает отдельный read-only `XapianDatabase` и читает актуальный счётчик с диска.

### smExact для кириллицы

`smExact` строит AND-запрос по стеммированным формам через C++-вспомогательную функцию `build_exact_query`. Требует `STEM_ALL` как при индексации, так и при поиске — только тогда стеммированные формы совпадают. При `STEM_SOME` (стемминг только строчной латиницы) кириллические запросы в `smExact` не дадут результатов.

### IndexWorker для параллельной работы

`IndexWorker` использует `WritableDatabase` с эксклюзивной блокировкой на Glass-бэкенде — только один экземпляр на одну базу. `SearchWorker` использует `Database` (read-only) — можно открывать несколько одновременно.
