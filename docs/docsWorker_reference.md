# docsWorker.nim — Справочник API

Высокоуровневый API для индексации и поиска через Xapian (1.4.x).


**Зависимость:** `libXapian.nim` (подключает `-lxapian` автоматически)

---

## Содержание

1. [Слоты значений и булевы префиксы](#слоты-значений-и-булевы-префиксы)
2. [Типы данных](#типы-данных)
3. [IndexOptions — настройки](#indexoptions--настройки)
4. [SearchResult — результат поиска](#searchresult--результат-поиска)
5. [SearchStats — статистика поиска](#searchstats--статистика-поиска)
6. [IndexWorker — индексация](#indexworker--индексация)
7. [SearchWorker — поиск](#searchworker--поиск)
8. [Построение запросов](#построение-запросов)
9. [Поиск — низкоуровневый API](#поиск--низкоуровневый-api)
10. [Геопространственный поиск](#геопространственный-поиск)
11. [Снипеты и подсветка](#снипеты-и-подсветка)
12. [Форматирование результатов](#форматирование-результатов)
13. [Агрегация и постобработка](#агрегация-и-постобработка)
14. [Утилиты и статистика](#утилиты-и-статистика)
15. [Обработка ошибок](#обработка-ошибок)
16. [Версия Xapian](#версия-xapian)

---

## Слоты значений и булевы префиксы

### Value-слоты

| Константа | Слот | Содержимое |
|---|---|---|
| `SLOT_PATH` | 0 | Путь / URI документа |
| `SLOT_MTIME` | 1 | Время модификации: `"yyyyMMddHHmmss"` |
| `SLOT_SIZE` | 2 | Размер файла (sortable-encoded double) |
| `SLOT_TITLE` | 3 | Заголовок документа |
| `SLOT_LANG` | 4 | Язык (ISO-код, напр. `"russian"`) |
| `SLOT_TYPE` | 5 | Расширение / MIME-тип (напр. `".md"`) |
| `SLOT_GEO` | 6 | Сериализованный `LatLongCoords` для геопоиска |

### Булевы префиксы термов

| Константа | Префикс | Назначение |
|---|---|---|
| `PREFIX_PATH` | `"P"` | Путь к файлу |
| `PREFIX_EXT` | `"E"` | Расширение файла |
| `PREFIX_LANG` | `"L"` | Язык |
| `PREFIX_TYPE` | `"T"` | Тип |
| `PREFIX_HASH` | `"H"` | Хеш пути (уникальный терм) |
| `PREFIX_TITLE` | `"S"` | Заголовок |

> ⚠️ `PREFIX_PATH` намеренно **не используется** как boolean-терм при индексации — кириллические пути легко превышают лимит 245 байт на терм. Уникальность документа обеспечивает `PREFIX_HASH`.

---

## Типы данных

### SearchMode — режим поиска

```nim
type SearchMode* = enum
  smExact      # Точное совпадение слов (стемминг ALL)
  smPhrase     # Поиск фразы (слова подряд)
  smBoolean    # Булев синтаксис: AND, OR, NOT, +, -
  smFuzzy      # Частичное совпадение / wildcard *
  smNear       # Слова рядом (NEAR оператор)
```

### SortMode — режим сортировки

```nim
type SortMode* = enum
  smRelevance    # По убыванию веса (по умолчанию)
  smDateAsc      # По дате, сначала старые
  smDateDesc     # По дате, сначала новые
  smSizeAsc      # По размеру, сначала маленькие
  smSizeDesc     # По размеру, сначала большие
  smAlphaAsc     # По пути A→Z
  smAlphaDesc    # По пути Z→A
  smGeoProximity # По расстоянию от точки (требует KeyMaker)
```

### OutputFormat — формат вывода

```nim
type OutputFormat* = enum
  ofTable     # Таблица для терминала
  ofJson      # JSON-массив
  ofCsv       # CSV с заголовком
  ofHtml      # HTML-список <ol>
  ofMarkdown  # Markdown с заголовками ###
  ofPlain     # Простой текст
```

### WeightScheme — весовая схема

```nim
type WeightScheme* = enum
  wsBM25      # BM25 (рекомендуется по умолчанию)
  wsBM25Plus  # BM25+ (лучше для длинных документов)
  wsTfIdf     # TF-IDF
  wsBool      # Булев (без взвешивания)
  wsTrad      # Традиционный Okapi TF-IDF
  wsDLH       # DLH
  wsDPH       # DPH
```

---

## IndexOptions — настройки

```nim
type IndexOptions* = object
  stemLang*:         string    # Язык стеммера (по умолчанию "russian")
  maxResults*:       int       # Максимум результатов (50)
  chunkSize*:        int       # Размер чанка чтения файлов, байт (65536)
  ignoreHidden*:     bool      # Пропускать скрытые файлы/папки (true)
  followSymlinks*:   bool      # Следовать символическим ссылкам (false)
  extensions*:       seq[string] # Список расширений для индексации
  ignoreDirs*:       seq[string] # Директории, которые нужно пропускать
  minFileSize*:      int64     # Минимальный размер файла в байтах (1)
  maxFileSize*:      int64     # Максимальный размер файла (0 = без ограничений)
  weightScheme*:     WeightScheme # Весовая схема (wsBM25)
  indexPositions*:   bool      # Индексировать позиции термов (true)
  useNativeSnippet*: bool      # Использовать MSet::snippet() (false)
  snippetLength*:    int       # Максимальная длина снипета в байтах (300)
```

### Получение настроек по умолчанию

```nim
proc defaultIndexOptions*(): IndexOptions
```

**Расширения по умолчанию:** txt, md, rst, org, html, htm, xml, json, yaml, yml, toml, csv, tsv, nim, py, js, ts, go, rs, c, cpp, h, hpp, java, kt, cs, rb, php, swift, lua, sh, bash, zsh, fish, sql, r.

**Игнорируемые директории:** .git, .hg, .svn, node_modules, .venv, venv, \_\_pycache\_\_, .idea, .vscode, build, dist, \_build.

---

## SearchResult — результат поиска

```nim
type SearchResult* = object
  docId*:         uint64              # Xapian docid
  path*:          string              # Путь / URI документа
  title*:         string              # Заголовок
  snippet*:       string              # Фрагмент контента
  score*:         float               # Вес документа
  percent*:       int                 # Релевантность [0..100]
  rank*:          uint64              # Позиция в выдаче (0-based)
  fileSize*:      int64               # Размер файла в байтах
  modified*:      string              # Дата изменения "yyyyMMddHHmmss"
  lang*:          string              # Язык документа
  fileType*:      string              # Расширение файла
  metadata*:      Table[string, string] # Произвольные метаданные
  matchingTerms*: seq[string]         # Совпавшие термы (withTerms=true)
  geoDistance*:   float               # Расстояние в метрах (searchByGeo)
```

---

## SearchStats — статистика поиска

```nim
type SearchStats* = object
  totalLower*:     uint64   # Нижняя граница числа совпадений
  totalEstimated*: uint64   # Оценочное число совпадений
  totalUpper*:     uint64   # Верхняя граница числа совпадений
  returnedCount*:  int      # Фактически возвращено документов
  queryTimeMs*:    float    # Время выполнения запроса, мс
  correctedQuery*: string   # Исправленный запрос (орфография)
  maxWeight*:      float    # Максимальный вес в выдаче
```

---

## IndexWorker — индексация

`IndexWorker` использует `XapianWritableDatabase`. Безопасен для **одного потока**.

### Создание

```nim
proc newIndexWorker*(path: string,
                     opts: IndexOptions = defaultIndexOptions()): IndexWorker
```
Открывает или создаёт базу в `path` с флагом `DB_CREATE_OR_OPEN`.

```nim
proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker
```
In-memory база — для тестов и временных задач.

### Жизненный цикл

```nim
proc close*(w: IndexWorker)       # commit + close
proc commitIndex*(w: IndexWorker) # Принудительный commit без закрытия
proc clearIndex*(w: IndexWorker)  # Пересоздать базу с нуля
```

### Индексация

```nim
proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "",
                    lang: string = ""): XapianDocId {.discardable.}
```
Индексирует произвольный документ (URI + контент). Если документ с данным путём уже существует — заменяет его (по хешу пути).

```nim
proc indexFile*(w: IndexWorker, filePath: string): bool
```
Индексирует один файл с диска. Автоматически определяет тип и извлекает текст. Возвращает `true` при успехе.

```nim
proc indexDirectory*(w: IndexWorker, dirPath: string,
                     recursive: bool = true): int
```
Индексирует все подходящие файлы в директории. Возвращает число успешно проиндексированных файлов. Вызывает `commit` в конце.

```nim
proc indexDirectoryProgress*(w: IndexWorker, dirPath: string,
                              recursive: bool = true,
                              onProgress: proc(done, total: int, path: string)): int
```
Индексация с колбэком прогресса. `onProgress` вызывается для каждого файла.

```nim
proc indexStrings*(w: IndexWorker, docs: seq[(string, string)])
```
Пакетная индексация пар `(uri, content)`. Вызывает `commit` в конце.

### Удаление

```nim
proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.}
```
Удаляет документ по пути. Возвращает `true` если документ существовал.

```nim
proc deleteDocumentById*(w: IndexWorker, docId: uint64)
```
Удаляет документ по числовому docid.

### Метаданные индекса

```nim
proc getMetadata*(w: IndexWorker, key: string): string
proc setMetadata*(w: IndexWorker, key: string, value: string)
proc addSpelling*(w: IndexWorker, word: string, freq: int = 1)
proc addSynonym*(w: IndexWorker, term: string, synonym: string)
```

### Статистика

```nim
proc getDocCount*(w: IndexWorker): uint64
proc getDocCountFresh*(w: IndexWorker): uint64  # Актуальное значение (отдельный читатель)
proc getLastDocId*(w: IndexWorker): uint64
proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float, terms: int64]
proc printIndexStats*(w: IndexWorker)           # Выводит статистику в stdout
proc validateIndex*(w: IndexWorker): bool       # true если база непустая
```

### Поиск через IndexWorker

```nim
proc search*(w: IndexWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance,
             withTerms: bool = false
            ): (seq[SearchResult], SearchStats)
```
Открывает временный `XapianDatabase` для безопасного поиска параллельно с индексацией. Недоступно для in-memory баз.

---

## SearchWorker — поиск

`SearchWorker` использует `XapianDatabase` (только чтение). Можно открывать несколько экземпляров параллельно.

### Создание

```nim
proc newSearchWorker*(path: string,
                      stemLang: string = "russian"): SearchWorker
```

### Жизненный цикл

```nim
proc close*(w: SearchWorker)
```

### Базовый поиск

```nim
proc search*(w: SearchWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance,
             withTerms: bool = false
            ): (seq[SearchResult], SearchStats)
```

| Параметр | Описание |
|---|---|
| `queryStr` | Строка запроса |
| `mode` | Режим разбора запроса |
| `first` | Смещение (для пагинации) |
| `limit` | Максимум результатов (`-1` = из `opts.maxResults`) |
| `sortMode` | Режим сортировки |
| `withTerms` | Заполнять `matchingTerms` в результатах |

### Специализированный поиск

```nim
proc searchByField*(w: SearchWorker, field, value: string,
                    limit: int = -1): (seq[SearchResult], SearchStats)
```
Поиск по полю QueryParser (например, `"title"`, `"ext"`, `"lang"`).

```nim
proc searchByPath*(w: SearchWorker, pathPattern: string): (seq[SearchResult], SearchStats)
```
Поиск документов, у которых `SLOT_PATH >= pathPattern` (prefix-match через ValueGE).

```nim
proc searchByExtension*(w: SearchWorker, ext: string,
                        limit: int = -1): (seq[SearchResult], SearchStats)
```
Поиск по расширению файла. `ext` может быть как `".md"`, так и `"md"`.

```nim
proc searchByDateRange*(w: SearchWorker,
                        after, before: string): (seq[SearchResult], SearchStats)
```
Поиск по диапазону дат. Формат: `"yyyyMMddHHmmss"`.

```nim
proc searchBySize*(w: SearchWorker,
                   minBytes, maxBytes: int64): (seq[SearchResult], SearchStats)
```
Поиск по диапазону размеров файла.

```nim
proc searchCombined*(w: SearchWorker, textQuery: string,
                     ext: string = "", dateAfter: string = "",
                     dateBefore: string = "",
                     mode: SearchMode = smExact,
                     limit: int = -1): (seq[SearchResult], SearchStats)
```
Текстовый запрос + опциональные фильтры по расширению и диапазону дат.

```nim
proc searchWithExpansion*(w: SearchWorker, queryStr: string,
                          mode: SearchMode = smExact,
                          firstPassLimit: int = 10,
                          finalLimit: int = -1
                         ): (seq[SearchResult], SearchStats)
```
Двухпроходной поиск с автоматическим PRF-расширением через ESet. Первый проход берёт top-N результатов, расширяет запрос через `getESet` и выполняет повторный поиск.

### Получение документа

```nim
proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult]
```
Получает документ по docid. Возвращает `none` если документ не найден.

### Работа с термами

```nim
proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string]
proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string]
proc expandQuery*(w: SearchWorker, query: XapianQuery,
                  relevantDocIds: seq[uint64],
                  maxTerms: int = 10): seq[string]
proc getMatchingTerms*(w: SearchWorker, query: XapianQuery,
                       docId: uint64): seq[string]
```
`expandQuery` возвращает термы для расширения запроса (ESet), исключая булевы префиксы (`P`, `E`, `L`, `T`, `H`, `S`).

### Статистика и метаданные

```nim
proc getDocCount*(w: SearchWorker): uint64
proc getAverageLength*(w: SearchWorker): float
proc termExists*(w: SearchWorker, term: string): bool
proc getTermFreq*(w: SearchWorker, term: string): uint64
proc getSpellingSuggestion*(w: SearchWorker, word: string): string
proc validateIndex*(w: SearchWorker): bool
proc getDatabaseInfo*(w: SearchWorker): tuple[
    docs: uint64, avgLen: float, totalLength: uint64,
    uuid: string, hasPositions: bool]
proc iterateMetadataKeys*(w: SearchWorker, prefix: string = ""): seq[string]
proc iterateSynonymKeys*(w: SearchWorker, prefix: string = ""): seq[string]
proc getSynonyms*(w: SearchWorker, term: string): seq[string]
proc getDocumentUniqueTermCount*(w: SearchWorker, docId: uint64): uint64
proc getDocumentLength*(w: SearchWorker, docId: uint64): uint64
proc getMSetTermInfo*(w: SearchWorker, queryStr: string,
                      mode: SearchMode = smExact
                     ): Table[string, tuple[freq: uint64, weight: float]]
```

---

## Построение запросов

### Вспомогательные функции

```nim
proc buildFieldQuery*(qp: var XapianQueryParser, field, value: string): XapianQuery
proc buildValueRangeQuery*(slot: XapianSlot, lo, hi: string): XapianQuery
proc buildValueGeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildValueLeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildDateRangeQuery*(after, before: string): XapianQuery
proc buildSizeRangeQuery*(minBytes, maxBytes: int64): XapianQuery
proc buildExtensionQuery*(ext: string): XapianQuery
```

### Комбинирование запросов

```nim
proc andQuery*(a, b: XapianQuery): XapianQuery
proc orQuery*(a, b: XapianQuery): XapianQuery
proc andNotQuery*(a, b: XapianQuery): XapianQuery
proc filterQuery*(main, filter: XapianQuery): XapianQuery
```

### Парсинг строки запроса

```nim
proc parseQueryString*(w: SearchWorker, raw: string,
                       mode: SearchMode = smBoolean): XapianQuery
```

---

## Поиск — низкоуровневый API

```nim
proc searchQuery*(db: XapianDatabase, query: XapianQuery,
                  stem: var XapianStem,
                  first: int = 0, maxItems: int = 50,
                  checkAtLeast: int = 0,
                  sortMode: SortMode = smRelevance,
                  sortSlot: XapianSlot = SLOT_MTIME,
                  scheme: WeightScheme = wsBM25,
                  useNativeSnippet: bool = false,
                  snippetLength: int = 300,
                  withTerms: bool = false,
                  geoKeyMaker: ptr XapianLatLongDistanceKeyMaker = nil
                 ): (seq[SearchResult], SearchStats)
```

Прямой поиск с готовым `XapianQuery`. Используется всеми высокоуровневыми поисковыми функциями.

| Параметр | Описание |
|---|---|
| `checkAtLeast` | Минимальное число документов для проверки (влияет на точность статистики) |
| `useNativeSnippet` | Использовать `MSet::snippet()` с позиционной информацией |
| `snippetLength` | Длина снипета в байтах при `useNativeSnippet = true` |
| `withTerms` | Заполнять `matchingTerms` в каждом результате |
| `geoKeyMaker` | KeyMaker для сортировки `smGeoProximity` |

---

## Геопространственный поиск

### Запись координат при индексации

```nim
proc addGeoValue*(doc: var XapianDocument, lat, lon: float,
                  slot: XapianSlot = SLOT_GEO)
```
Записывает координату в слот документа. Вызывайте перед `replaceDocument`.

```nim
proc indexDocumentWithGeo*(w: IndexWorker, path: string, content: string,
                            lat, lon: float,
                            title: string = "",
                            lang: string = ""): XapianDocId {.discardable.}
```
Индексирует документ с географической координатой в `SLOT_GEO`.

### Поиск по радиусу

```nim
proc searchByGeo*(w: SearchWorker, lat, lon: float,
                  radiusMetres: float,
                  textQuery: string = "",
                  mode: SearchMode = smExact,
                  limit: int = -1,
                  sortByDistance: bool = true
                 ): (seq[SearchResult], SearchStats)
```

| Параметр | Описание |
|---|---|
| `lat`, `lon` | Центр поиска (градусы) |
| `radiusMetres` | Радиус в метрах (`0.0` = без ограничения) |
| `textQuery` | Опциональный текстовый фильтр |
| `sortByDistance` | Сортировать по возрастанию расстояния |

**Пример:**
```nim
# Индексация
var doc = newDocument()
doc.addGeoValue(55.7558, 37.6176)  # Москва
w.indexDocumentWithGeo("place:moscow", "Москва — столица России", 55.7558, 37.6176)

# Поиск в радиусе 50 км от Москвы
let (results, stats) = sw.searchByGeo(55.7558, 37.6176, 50_000.0)
```

---

## Снипеты и подсветка

### Ручная генерация снипета

```nim
proc generateSnippet*(content: string, query: string = "",
                      maxLen: int = 200): string
```
Находит фрагмент текста, содержащий слова запроса. `maxLen` — в Unicode-символах. Добавляет `…` при обрезке. Безопасен для кириллицы.

### Подсветка термов

```nim
proc highlightTerms*(text: string, terms: seq[string],
                     color: ForegroundColor = fgYellow): string
```
Оборачивает совпадения ANSI-кодами цвета для вывода в терминал.

### Обрезка текста

```nim
proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string
```

### Нативные снипеты через MSet::snippet()

Устанавливается через `opts.useNativeSnippet = true` в `IndexOptions`. Использует позиционную информацию из индекса (`indexPositions = true` обязательно). Результат содержит HTML-теги `<b>...</b>` вокруг совпадений.

---

## Форматирование результатов

```nim
proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string
```
Форматирует результаты в выбранный формат. `hiTerms` — термы для подсветки (применяется для `ofTable`, `ofPlain`).

```nim
proc printResults*(results: seq[SearchResult],
                   fmt: OutputFormat = ofTable)
```
Вывод в `stdout`.

```nim
proc displayResults*(results: seq[SearchResult], stats: SearchStats,
                     hiTerms: seq[string] = @[])
```
Красивый вывод в терминал со статистикой и исправлением запроса.

```nim
proc exportResults*(results: seq[SearchResult], filePath: string,
                    fmt: OutputFormat = ofJson)
```
Сохранение результатов в файл.

```nim
proc saveReport*(results: seq[SearchResult], stats: SearchStats,
                 filePath: string)
```
Сохраняет JSON-отчёт со статистикой и результатами.

### Форматы вывода

| Формат | Описание |
|---|---|
| `ofTable` | ASCII-таблица: ранг, %, путь, заголовок |
| `ofJson` | JSON-массив объектов |
| `ofCsv` | CSV с полями rank, percent, path, title, score, snippet |
| `ofHtml` | `<ol class="xapian-results">` со ссылками |
| `ofMarkdown` | Секции `###` с путём и снипетом |
| `ofPlain` | Текст: ранг, путь, %, снипет |

---

## Агрегация и постобработка

```nim
proc groupByField*(results: seq[SearchResult],
                   field: string): Table[string, seq[SearchResult]]
```
Группирует результаты по полю: `"ext"`, `"type"`, `"lang"`, `"modified"` (по дате, первые 8 символов).

```nim
proc countByField*(results: seq[SearchResult],
                   field: string): Table[string, int]
```
Подсчёт документов по значению поля.

```nim
proc sortResults*(results: var seq[SearchResult], mode: SortMode)
```
Сортировка результатов в памяти. `smGeoProximity` сортирует по `geoDistance`.

```nim
proc filterByScore*(results: seq[SearchResult],
                    minPercent: int = 0,
                    minScore: float = 0.0): seq[SearchResult]
```

```nim
proc paginateResults*(results: seq[SearchResult],
                      page: int, perPage: int): seq[SearchResult]
```
`page` начинается с 1.

```nim
proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult]
```
Удаляет дубликаты по `path`, сохраняя первое вхождение.

```nim
proc topN*(results: seq[SearchResult], n: int): seq[SearchResult]
```

---

## Утилиты и статистика

### Стемминг

```nim
proc stemWord*(w: IndexWorker, word: string): string
proc stemWord*(w: SearchWorker, word: string): string
proc getStemLanguages*(): string    # Список через пробел
```

### Работа с файлами

```nim
proc shouldSkip*(filePath: string, opts: IndexOptions): bool
```
Проверяет, нужно ли пропустить файл согласно настройкам (`ignoreHidden`, `ignoreDirs`, `minFileSize`, `maxFileSize`).

```nim
proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string]
```
Фильтрует список файлов по расширениям.

```nim
proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string]
```
Рекурсивно собирает файлы из директории с учётом настроек.

```nim
proc extractText*(filePath: string): string
```
Извлекает текст из файла. Поддерживает HTML/HTM/XML (удаление тегов), JSON (только строковые значения), все остальные форматы читаются как plain text.

### Статистика индекса

```nim
proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float, terms: int64]
proc printIndexStats*(w: IndexWorker)
proc getDatabaseInfo*(w: SearchWorker): tuple[
    docs: uint64, avgLen: float, totalLength: uint64, uuid: string, hasPositions: bool]
```

### Расширенная аналитика

```nim
proc getMSetTermInfo*(w: SearchWorker, queryStr: string,
                      mode: SearchMode = smExact
                     ): Table[string, tuple[freq: uint64, weight: float]]
```
Возвращает таблицу `{терм → (частота в выдаче, вес в запросе)}`. Полезно для отладки весовой функции.

```nim
proc iterateMetadataKeys*(w: SearchWorker, prefix: string = ""): seq[string]
proc iterateMetadataKeys*(w: IndexWorker, prefix: string = ""): seq[string]
proc iterateSynonymKeys*(w: SearchWorker, prefix: string = ""): seq[string]
proc getSynonyms*(w: SearchWorker, term: string): seq[string]
proc getDocumentUniqueTermCount*(w: SearchWorker, docId: uint64): uint64
proc getDocumentLength*(w: SearchWorker, docId: uint64): uint64
```

### Прочие утилиты

```nim
proc getSupportedExtensions*(): seq[string]
```
Возвращает список расширений из `defaultIndexOptions()`.

---

## Обработка ошибок

### Тип ошибки

```nim
type XapianCppError* = object of CatchableError
```
Nim-обёртка над C++ исключениями Xapian. Перехватывается стандартным `except`.

### Функция проверки

```nim
proc raiseIfXapianError*()
```
Вызывается после каждого `indexTextSafe` / `replaceDocumentSafe`. Если C++ поймал `Xapian::Error` — выбрасывает `XapianCppError`.

> **Почему это нужно:** C++ исключения Xapian не перехватываются стандартным Nim `except`. Вместо этого опасные вызовы обёрнуты в `extern "C"` функции с `try/catch`, которые сохраняют ошибку в `thread_local` буфере. `raiseIfXapianError()` проверяет этот буфер и конвертирует ошибку в нормальный Nim `CatchableError`.

**Пример:**
```nim
try:
  let docId = w.indexDocument("doc:1", "Текст документа")
except XapianCppError as e:
  echo "Ошибка Xapian: ", e.msg
except CatchableError as e:
  echo "Другая ошибка: ", e.msg
```

### C-мосты (внутренние)

| Функция | Описание |
|---|---|
| `indexTextSafe` | Безопасная обёртка `TermGenerator::index_text` |
| `replaceDocumentSafe` | Безопасная обёртка `WritableDatabase::replace_document` |
| `msetSnippetC` | `MSet::snippet()` без стеммера |
| `msetSnippetStemC` | `MSet::snippet()` с явным стеммером |

---

## Версия Xapian

```nim
proc xapianVersion*(): string
proc xapianVersionTuple*(): tuple[major, minor, rev: int]
```

---

## Примеры использования

### Создание индекса и индексация

```nim
var opts = defaultIndexOptions()
opts.stemLang = "russian"
opts.weightScheme = wsBM25

let w = newIndexWorker("/path/to/index", opts)
defer: w.close()

# Индексация директории
let count = w.indexDirectory("/path/to/docs")
echo "Проиндексировано: ", count

# Индексация строки
discard w.indexDocument("wiki:nim", "Nim — компилируемый язык")

# Индексация с прогрессом
discard w.indexDirectoryProgress("/path/to/docs", recursive = true,
  proc(done, total: int, path: string) =
    echo done, "/", total, " ", path)
```

### Поиск

```nim
let sw = newSearchWorker("/path/to/index", "russian")
defer: sw.close()

# Базовый поиск
let (results, stats) = sw.search("поиск документов", smExact, limit = 10)
echo "Найдено: ~", stats.totalEstimated
for r in results:
  echo r.rank + 1, ". ", r.path, " (", r.percent, "%)"
  echo "   ", r.snippet

# Комбинированный поиск
let (r2, _) = sw.searchCombined("xapian",
  ext = ".nim",
  dateAfter = "20240101000000")

# Поиск по диапазону дат
let (r3, _) = sw.searchByDateRange("20240101000000", "20241231235959")

# Поиск по расширению
let (r4, _) = sw.searchByExtension(".md", limit = 20)
```

### Форматирование и экспорт

```nim
let (results, stats) = sw.search("xapian", limit = 5)

echo formatResults(results, ofTable)
echo formatResults(results, ofMarkdown)

exportResults(results, "output.json", ofJson)
saveReport(results, stats, "report.json")

displayResults(results, stats, hiTerms = @["xapian"])
```

### Пагинация

```nim
let (all, _) = sw.search("документ", limit = 100)
let page1 = paginateResults(all, page = 1, perPage = 10)
let page2 = paginateResults(all, page = 2, perPage = 10)
```

### Расширение запроса

```nim
let (results, _) = sw.search("поиск", limit = 5)
let query = sw.parseQueryString("поиск", smBoolean)
let expanded = sw.expandQuery(query, results.mapIt(it.docId), maxTerms = 5)
echo "Термы для расширения: ", expanded

# Автоматический двухпроходной поиск
let (results2, _) = sw.searchWithExpansion("поиск", firstPassLimit = 5)
```

### Геопоиск

```nim
# Индексация с координатой
w.indexDocumentWithGeo("place:moscow", "Москва — столица России",
                        55.7558, 37.6176)

# Поиск в радиусе 100 км
let (geo, _) = sw.searchByGeo(55.7558, 37.6176,
                                radiusMetres = 100_000.0,
                                sortByDistance = true)
```
