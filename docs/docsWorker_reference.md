# docsWorker.nim — полный справочник

> Высокоуровневый API индексации и полнотекстового поиска поверх `libXapian.nim` (Xapian 2.x).
> Описание составлено по исходному тексту модуля (≈ 2130 строк) и охватывает все экспортируемые
> символы (`*`), а также внутренние процедуры, без понимания которых поведение API не объяснить.
> Все примеры оформлены по принятым правилам: префиксные вызовы (`len(A)`, `close(w)`), точка — только
> для полей, `echo "текст"` без скобок, группы объявлений — блоком, импорты — одной строкой.

---

## Оглавление

1. Назначение и архитектура
2. Установка и компиляция
3. Быстрый старт
4. Модель данных индекса (слоты, префиксы, хэш, хранимые данные)
5. Типы и параметры (`IndexOptions`, `SearchResult`, режимы и схемы)
6. Обработка ошибок
7. Жизненный цикл воркеров, видимость данных, многопроцессность
8. Файловый слой: сканирование, фильтры, декодирование, извлечение текста
9. Индексация и обслуживание индекса
10. Построение запросов и синтаксис
11. Выполнение поиска
12. Специализированные поиски (поля, путь, дата, размер, комбинированный)
13. Доступ к документам, термам, подсказки, расширение запроса
14. Геопространственный поиск
15. Снипеты, подсветка, усечение строк
16. Форматирование и экспорт результатов
17. Агрегация, сортировка и пагинация на стороне клиента
18. Утилиты и информация о базе
19. Рецепты
20. Сводная таблица граничных случаев
21. Наблюдения о коде (для сопровождающего)
22. Алфавитный указатель API

---

## 1. Назначение и архитектура

`docsWorker.nim` скрывает низкоуровневый FFI-слой `libXapian.nim` за двумя объектами:

| Объект         | Роль                                   | Доступ к базе                     |
|----------------|----------------------------------------|-----------------------------------|
| `IndexWorker`  | индексация, удаление, обслуживание; плюс поиск по закоммиченным данным | `WritableDatabase` (один писатель на базу) |
| `SearchWorker` | только поиск и чтение документов       | `Database` (читателей может быть много) |

### 1.1. Слои

```
┌───────────────────────────────────────────────────────────────┐
│ Ваш код                                                       │
├───────────────────────────────────────────────────────────────┤
│ docsWorker.nim                                                │
│   файлы ─► декодирование ─► извлечение текста ─► DocMeta      │
│   DocMeta ─► buildDocument ─► replaceDocument (по H-терму)    │
│   строка запроса ─► buildXapianQuery (режим) ─► Enquire       │
│   MSet ─► collectResults ─► SearchResult/SearchStats          │
│   результаты ─► снипеты / форматирование / экспорт            │
├───────────────────────────────────────────────────────────────┤
│ libXapian.nim  (импортированные C++-типы Xapian::*)           │
├───────────────────────────────────────────────────────────────┤
│ libxapian (C++17, Xapian >= 2.0)                              │
└───────────────────────────────────────────────────────────────┘
```

### 1.2. Конвейер индексации одного файла (`indexFile`)

1. `shouldSkip` — отсев по имени (скрытый файл) и размеру (`minFileSize`/`maxFileSize`).
2. `fileExists` — файл должен существовать.
3. `getFileDocMeta` — путь, расширение, заголовок (имя файла без расширения), хэш пути, mtime, размер.
4. `extractText` → `decodeText` (BOM, UTF-16, windows-1251) → для `.html/.htm/.xml/.xhtml` — `stripMarkup`, для `.json` — сбор строк.
5. Содержимое короче 2 байт — файл отвергается.
6. `buildDocument` — значения (слоты), булевы термы, текстовые термы (`TermGenerator`), сохранение текста.
7. `replaceDocument(H + pathHash)` — вставка или замена документа с тем же хэшем пути.
8. Фиксация (`commit`) выполняется **не** в `indexFile`, а на уровне вызывающей функции (`indexDirectory` и др.) или вами через `commitIndex`.

### 1.3. Конвейер поиска

1. Режим (`SearchMode`) определяет, как строка превращается в `XapianQuery`.
2. `Enquire` получает запрос, схему весов и порядок сортировки.
3. `getMSet(first, maxItems, checkAtLeast)` выдаёт окно результатов.
4. `collectResults` читает слоты и данные документа, строит снипет, при необходимости — совпавшие термы.
5. Возвращается пара `(seq[SearchResult], SearchStats)`.

---

## 2. Установка и компиляция

### 2.1. Требования

* Nim (проверялось с 2.2.x), бэкенд **C++**: `nim cpp`.
* Заголовки и библиотека Xapian **не ниже 2.0** (модуль содержит `static_assert(XAPIAN_AT_LEAST(2, 0, 0))`; на Fedora — пакет `xapian-core-devel`, название может отличаться в других дистрибутивах).
* Компилятор C++17: флаги `-std=c++17` и `-lxapian` добавляются автоматически директивами `{.passC.}` / `{.passL.}` в `libXapian.nim`.
* Файлы `libXapian.nim` и `docsWorker.nim` лежат рядом (либо в пути поиска модулей).

### 2.2. Команда сборки

```bash
nim cpp -d:release main.nim
```

### 2.3. Что импортировать

`docsWorker` **не реэкспортирует** `libXapian`. Для работы только через высокоуровневые функции достаточно:

```nim
import docsWorker
```

Если вам нужны типы Xapian (`XapianQuery`, `XapianDocId`, `XapianSlot`, `XapianDocument`, `XapianLatLongDistanceKeyMaker`) — например, для `searchQuery`, `parseQueryString`, `andQuery`, `addGeoValue` — подключайте обе библиотеки:

```nim
import libXapian, docsWorker
```

> Часть имён (`close`, `getDocument`, `deleteDocument`, `search`, `truncate`, `getMetadata`, `stemWord`) перегружена и в `libXapian`, и в `docsWorker`; Nim различает их по типам аргументов. Конфликтов не будет, пока типы аргументов различимы.

---

## 3. Быстрый старт

### 3.1. Индексация каталога и поиск

```nim
import docsWorker

const
  IndexDir = "/var/lib/myindex"      # каталог базы Xapian
  DocsDir  = "/home/maria/docs"      # что индексируем

# Создаём (или открываем) базу для записи.
let idx = newIndexWorker(IndexDir)
defer: close(idx)                    # close делает commit и закрывает базу

# Индексируем все подходящие файлы рекурсивно; в конце функция делает commit.
let indexed = indexDirectory(idx, DocsDir)
echo "Проиндексировано файлов: " & $indexed

# Открываем базу на чтение и ищем.
let sw = newSearchWorker(IndexDir)
defer: close(sw)

let (results, stats) = search(sw, "охрана труда на стройплощадке")
displayResults(results, stats)
```

Замечание об `defer` на уровне модуля: он выполняется при завершении программы, в обратном порядке регистрации. Для долгоживущих процессов закрывайте воркеры явно.

### 3.2. База в памяти (тесты)

```nim
import docsWorker

let mem = newInMemoryWorker()
indexDocument(mem, "note://1", "Кошки и собаки — домашние животные", title = "Животные")
indexDocument(mem, "note://2", "Стройплощадка: правила охраны труда", title = "ОТ")

# Для in-memory базы поиск по IndexWorker читает ту же базу (commit не нужен).
let (res, _) = search(mem, "собаки")
for r in res:
  echo r.path & "  " & $r.percent & "%"
# → note://1  (процент зависит от корпуса)
```

### 3.3. Поиск с фильтром по расширению и датам

```nim
let (res, stats) = searchCombined(sw, "протокол совещания",
                                  ext = "txt",           # допустимо также ".TXT" и "txt"; см. раздел 12.4
                                  dateAfter = "2026-01",
                                  dateBefore = "2026-12-31")
```

---

## 4. Модель данных индекса

Каждому проиндексированному объекту (файлу или произвольной паре «uri + текст») соответствует один документ Xapian со следующими частями.

### 4.1. Слоты значений (values)

| Константа     | № | Содержимое                                    | Формат                                      | Используется для                          |
|---------------|---|-----------------------------------------------|---------------------------------------------|-------------------------------------------|
| `SLOT_PATH`   | 0 | путь или URI                                  | строка как есть                             | сортировка `smAlpha*`, `searchByPath`, `getIndexedPaths`, чтение результата |
| `SLOT_MTIME`  | 1 | время изменения                               | `yyyyMMddHHmmss`, **локальное время**       | сортировка по дате, диапазоны дат, инкрементальная проверка |
| `SLOT_SIZE`   | 2 | размер                                        | `sortableSerialise(double)` (бинарная строка) | сортировка по размеру, диапазоны размеров |
| `SLOT_TITLE`  | 3 | заголовок                                     | строка                                      | вывод                                     |
| `SLOT_LANG`   | 4 | метка языка                                   | строка (по умолчанию — `stemLang` воркера)  | вывод                                     |
| `SLOT_TYPE`   | 5 | расширение в нижнем регистре, с точкой        | строка (`.txt`)                             | вывод                                     |
| `SLOT_GEO`    | 6 | координаты точки                              | сериализованный `LatLongCoords` (бинарный)  | `searchByGeo`                             |

Особенности:

* **Размер** для файлов — размер на диске (`getFileInfo(...).size`); для `indexDocument` — длина `content` в байтах. Для одного и того же пути значения из этих двух источников различаются, если на диске лежит иная версия.
* **Время** для `indexFile` — mtime файла; для `indexDocument` — момент вызова (`now()`).
* Xapian не хранит пустые значения: если, например, у документа пустое расширение (путь `README`), слот `SLOT_TYPE` отсутствует. Для `getIndexedPaths` это означает, что документ с пустым путём в список **не попадёт**.
* В заголовке модуля в комментарии слот `SLOT_GEO` не перечислен, но константа определена (`6`).
* Значения сравниваются Xapian побайтово: сортировка по `SLOT_PATH` идёт в порядке байтов UTF-8, а не по языковому алфавиту (прописные перед строчными, кириллица после латиницы).

### 4.2. Префиксы термов

| Константа       | Префикс | Что хранит                         | Индексируется? | Запрос                    |
|-----------------|---------|------------------------------------|----------------|---------------------------|
| `PREFIX_PATH`   | `P`     | путь целиком (булев терм)          | да, если `1 + длина пути ≤ 240` байт | `path:`  |
| `PREFIX_EXT`    | `E`     | расширение с точкой (`E.txt`)      | да             | `ext:`, `type:`           |
| `PREFIX_LANG`   | `L`     | метка языка                        | да             | `lang:`                   |
| `PREFIX_TYPE`   | `T`     | —                                  | **нет** (резерв) | `type:` — синоним `ext:` |
| `PREFIX_HASH`   | `H`     | `pathHash(path)`, 16 hex-символов  | да (уникальный ключ документа) | служебный |
| `PREFIX_TITLE`  | `S`     | слова заголовка (по Omega: Subject) | да             | `title:`                  |

Слова без префикса — **основы слов** (результат стемминга `STEM_ALL`, без префикса `Z`), в нижнем регистре.

Пример термов документа, добавленного вызовом
`indexDocument(w, "/a/b.txt", "Кошки и собаки", title = "Заметка")`:

```
H<16 hex символов>     — уникальный ключ
E.txt                  — расширение
Lrussian               — язык
P/a/b.txt              — путь
Sзаметк                — заголовок с префиксом S
заметк                 — заголовок без префикса
кошк, и, собак         — слова содержимого (основы; стоп-слова не удаляются)
```

(Конкретный вид основ определяет стеммер Snowball для выбранного языка.)

### 4.3. Идентичность документа: `hash64` и `pathHash`

```nim
proc hash64*(text: string): uint64      # FNV-1a, 64 бита, по байтам строки
proc pathHash*(path: string): string    # 16 символов hex (верхний регистр)
```

* Документ однозначно определяется термом `"H" & pathHash(path)`. Именно по нему работают `replaceDocument`, `deleteDocument`, `findDocIdByPath`, `getDocumentByPath`.
* Хэш стабилен между запусками, платформами и версиями Nim (в отличие от `hash()` из `std/hashes`).
* Вероятность коллизии при миллионе документов — порядка 3·10⁻⁸ (см. комментарий в исходнике).

Примеры значений:

| `path`                    | `pathHash(path)`   |
|---------------------------|--------------------|
| `/home/maria/docs/a.txt`  | `F01BA8C8C4517CB4` |
| `a.txt`                   | `7ED582B5571BBD5A` |
| `./a.txt`                 | `82CDA0E669DE44C7` |
| `/data/отчёт.md`          | `6D398A157BBAEA76` |
| `` (пустая строка)        | `CBF29CE484222325` |

**Следствие — путь не нормализуется.** `a.txt`, `./a.txt` и `/home/maria/docs/a.txt` — три разных документа, даже если файл один. Практическое правило: всегда передавайте в индексацию **абсолютные** пути (`absolutePath(...)` / `expandFilename(...)`) и одинаково записанные корни каталогов. Различие регистра в путях также даёт разные документы.

### 4.4. Хранимые данные документа

`setData` получает не более **65 535 байт** извлечённого (уже декодированного и очищенного от разметки) текста, обрезанных по границе UTF-8 символа (`cutAtRuneBoundary`). Именно этот текст:

* возвращают `getDocument`, `getDocumentByPath`, `getDocumentData` (в поле `snippet`);
* используют ручной и нативный снипеты.

Индекс строится по **полному** тексту, а не по сохранённому фрагменту. Поэтому слово из «хвоста» файла (за пределами 64 КиБ) документ найдёт, но снипет не сможет показать контекст — он начнётся с начала сохранённого текста.

### 4.5. Что и как индексируется

| Часть               | Вес (`wdf_inc`) | Префикс | Позиции                          |
|---------------------|-----------------|---------|----------------------------------|
| заголовок           | 10              | `S`     | да (если `indexPositions`)       |
| заголовок           | 2               | —       | да                               |
| содержимое          | 1               | —       | да                               |

* Между заголовком и содержимым делается разрыв позиций `increaseTermpos(100)`: фраза не может «перетечь» из заголовка в тело.
* Если `indexPositions = false`, используется `indexTextWithoutPositions`: индекс меньше, но **не работают** `smPhrase`, `smNear`, фразы в кавычках в `smBoolean`, нативный снипет.
* Заголовок для файлов — имя файла без расширения (`отчёт.2026.docx` → `отчёт.2026`), для `indexDocument` — параметр `title` или, если он пуст, имя из пути.
* Стемминг: `STEM_ALL`. Индекс хранит основы **без** префикса `Z`; запросы тоже строятся по основам. Смена языка стеммера требует **полной переиндексации**.

### 4.6. Лимиты

| Лимит                               | Значение          | Источник                                   |
|-------------------------------------|-------------------|--------------------------------------------|
| длина терма в Xapian                | 245 байт          | Xapian                                     |
| длина `P`-терма                     | ≤ 240 байт (с префиксом) | `MAX_TERM_BYTES`                    |
| хранимый текст                      | 65 535 байт       | `buildDocument`                            |
| длина `H`-терма                     | 17 байт           | `1 + HASH_HEX_LEN`                         |
| ширина окна `smNear` (минимум)      | 10 позиций        | `NEAR_MIN_WINDOW`                          |

Путь длиннее 240 байт индексируется нормально (хранится в `SLOT_PATH`, идентифицируется по `H`), но **не находится** запросом `path:` — используйте `searchByPath` (раздел 12.2).

---

## 5. Типы и параметры

### 5.1. `SearchMode` — режим интерпретации строки запроса

| Значение     | Как строится запрос                                                                 | Операторы/синтаксис | Требует позиций |
|--------------|--------------------------------------------------------------------------------------|---------------------|-----------------|
| `smExact`    | слова текста разбираются тем же `TermGenerator`, что и документы; соединяются `AND`   | нет (знаки препинания игнорируются) | нет |
| `smPhrase`   | те же основы, `OP_PHRASE`, окно = число слов: слова **подряд, в заданном порядке**   | нет                 | **да** |
| `smBoolean`  | `QueryParser` с флагами `BOOLEAN, BOOLEAN_ANY_CASE, LOVEHATE, PHRASE, WILDCARD`       | `AND OR NOT XOR NEAR ADJ`, `+ -`, `"фраза"`, `слово*`, поля `title: path: ext: type: lang:`, скобки | для фраз — да |
| `smFuzzy`    | `QueryParser` с флагами `PARTIAL, WILDCARD, SPELLING_CORRECTION`                      | `слово*`; последнее слово — как префикс | нет |
| `smNear`     | те же основы, `OP_NEAR`, окно `max(10, число слов + 5)`: слова **рядом, порядок неважен** | нет             | **да** |

Подробности и граничные случаи — раздел 10.

### 5.2. `SortMode`

| Значение         | Реализация в `searchQuery`                                  | Порядок                                   |
|------------------|--------------------------------------------------------------|-------------------------------------------|
| `smRelevance`    | `setDocidOrder(DONT_CARE)`                                   | по убыванию веса                          |
| `smDateAsc`      | `setSortByValueThenRelevance(SLOT_MTIME, false)`             | старые → новые, при равенстве — по весу   |
| `smDateDesc`     | то же, `true`                                                | новые → старые                            |
| `smSizeAsc`      | по `SLOT_SIZE`, `false`                                      | малые → большие                           |
| `smSizeDesc`     | по `SLOT_SIZE`, `true`                                       | большие → малые                           |
| `smAlphaAsc`     | `setSort(SLOT_PATH, false)`                                  | путь A → Я (порядок байтов)               |
| `smAlphaDesc`    | `setSort(SLOT_PATH, true)`                                   | путь Я → A                                |
| `smGeoProximity` | `setSortByKey(geoKeyMaker, false)`, если `geoKeyMaker != nil`; иначе — как `smRelevance` | по возрастанию расстояния |

Граничные случаи:

* В `search(...)` (обе перегрузки) `geoKeyMaker` не передаётся, поэтому `smGeoProximity` там **молча** ведёт себя как `smRelevance`. Для сортировки по расстоянию используйте `searchByGeo`.
* Документы, у которых слот сортировки пуст, считаются наименьшими.
* `SortMode` в `search` влияет на порядок **во всей выборке** (Xapian сортирует до отбора окна); `sortResults` из раздела 17 переупорядочивает только уже полученное окно.

### 5.3. `OutputFormat`

`ofTable`, `ofJson`, `ofCsv`, `ofHtml`, `ofMarkdown`, `ofPlain` — см. раздел 16.

### 5.4. `WeightScheme`

| Значение         | Схема                         | Замечания |
|------------------|-------------------------------|-----------|
| `wsBM25`         | BM25                          | по умолчанию, рекомендуется |
| `wsBM25Plus`     | BM25+                         | по комментарию — лучше для длинных документов |
| `wsTfIdf`        | TF-IDF                        | |
| `wsBool`         | булева (вес 0)                | `score` бессмыслен, `smRelevance` не упорядочивает; не используйте `filterByScore` |
| `wsTrad`         | традиционная Okapi            | |
| `wsDLH`, `wsDPH` | DLH, DPH (DFR, без параметров)| |
| `wsCoord`        | координационное соответствие  | вес = число совпавших термов |
| `wsDice`         | коэффициент Дайса             | |
| `wsInL2`, `wsPL2`| DFR-схемы                     | |
| `wsLMDirichlet`  | языковая модель, сглаживание Дирихле | |

Схема берётся из `opts.weightScheme` воркера, **но** применяется не везде (см. 21.3): учитывают её `search`, `searchWithExpansion`, `searchByGeo`; специализированные `searchBy*` и `searchCombined` всегда работают с `wsBM25`.

### 5.5. `IndexOptions`

| Поле               | Тип           | По умолчанию | Назначение и граничные случаи |
|--------------------|---------------|--------------|-------------------------------|
| `stemLang`         | `string`      | `"russian"`  | язык стеммера; `""` или `"none"` — без стемминга; неизвестный язык → `XapianCppError`. Применяется **при создании** воркера: последующее изменение поля стеммер не меняет. Также служит меткой `lang` документов по умолчанию |
| `maxResults`       | `int`         | `50`         | размер окна выдачи, если `limit ≤ 0` |
| `chunkSize`        | `int`         | `65_536`     | **не используется** в текущей реализации (резерв) |
| `ignoreHidden`     | `bool`        | `true`       | пропускать файлы и каталоги с именем, начинающимся с `.`; к корню обхода не применяется |
| `followSymlinks`   | `bool`        | `false`      | следовать за символическими ссылками на файлы и каталоги |
| `extensions`       | `seq[string]` | см. ниже     | белый список расширений для каталогов; пустой список — **любые** файлы, включая без расширения |
| `ignoreDirs`       | `seq[string]` | см. ниже     | имена каталогов, пропускаемых целиком (точное совпадение, с учётом регистра, на любой глубине) |
| `minFileSize`      | `int64`       | `1`          | нижняя граница размера; значение `0` отключает проверку (пустые файлы всё равно отвергнет `indexFile`) |
| `maxFileSize`      | `int64`       | `0`          | верхняя граница; `0` — без ограничения |
| `weightScheme`     | `WeightScheme`| `wsBM25`     | см. 5.4 |
| `indexPositions`   | `bool`        | `true`       | хранить позиции термов; без них нет фраз, `NEAR` и нативных снипетов |
| `useNativeSnippet` | `bool`        | `false`      | использовать `MSet::snippet()` (HTML со вставками `<b>`) |
| `snippetLength`    | `int`         | `300`        | длина нативного снипета **в байтах**; ручной снипет всегда 200 символов |
| `fallbackCp1251`   | `bool`        | `true`       | считать файл с невалидным UTF-8 текстом в windows-1251 |

Расширения по умолчанию (`extensions`):

```
txt md rst org html htm xml json yaml yml toml csv tsv
nim py js ts go rs c cpp h hpp java kt cs rb php swift lua
sh bash zsh fish sql r
```

Каталоги по умолчанию (`ignoreDirs`):

```
.git .hg .svn node_modules .venv venv __pycache__ .idea .vscode build dist _build
```

Пример настройки (поля изменяются как у обычного объекта):

```nim
var opts = defaultIndexOptions()
opts.stemLang = "english"
opts.extensions = @["md", "txt"]
opts.maxFileSize = 5_000_000          # пропускать файлы > ~5 МБ
opts.followSymlinks = true
let idx = newIndexWorker("/var/lib/en-index", opts)
```

Изменение опций уже созданного воркера (`ref object`) допустимо для «лёгких» полей, читаемых на каждом вызове:

```nim
sw.opts.useNativeSnippet = true       # включить нативные снипеты
sw.opts.weightScheme = wsBM25Plus     # сменить схему весов (для функций, учитывающих её)
sw.opts.maxResults = 20
```

Поля `stemLang` и `indexPositions` после создания воркера и индексации менять нельзя (нарушится согласованность индекса, см. 7.5).

### 5.6. `SearchResult`

| Поле            | Заполняется            | Описание |
|-----------------|------------------------|----------|
| `docId`         | всегда                 | номер документа в базе; **нестабилен** после `compactIndex` без `noRenumber` — храните путь, а не `docId` |
| `path`          | всегда                 | значение `SLOT_PATH` |
| `title`         | всегда                 | значение `SLOT_TITLE` |
| `snippet`       | всегда                 | фрагмент (при поиске) или весь сохранённый текст (`getDocument`) |
| `score`         | при поиске             | вес Xapian (`0` у `getDocument`) |
| `percent`       | при поиске             | процент от максимально достижимого веса для запроса, 0–100 |
| `rank`          | при поиске             | **абсолютная** позиция в выдаче с нуля (учитывает `first`); в форматировании выводится `rank + 1` |
| `fileSize`      | если слот задан        | размер |
| `modified`      | если слот задан        | `yyyyMMddHHmmss` |
| `lang`, `fileType` | если слоты заданы   | метка языка и расширение |
| `metadata`      | **никогда** модулем    | пустая таблица; предназначена для вашего кода (используется `groupByField`) |
| `matchingTerms` | `withTerms = true` в `search` | совпавшие термы запроса документа (это основы, а не слова текста) |
| `snippetIsHtml` | нативный снипет        | `true` — в `snippet` готовый HTML |
| `geoDistance`   | `searchByGeo`          | расстояние в метрах; иначе `0.0` |

### 5.7. `SearchStats`

| Поле             | Описание |
|------------------|----------|
| `totalLower`, `totalEstimated`, `totalUpper` | нижняя/ожидаемая/верхняя оценки числа совпадений. Точными они становятся лишь когда Xapian проверил все совпадения; `search` запрашивает проверку не менее `3 × limit` документов |
| `returnedCount`  | число элементов в выдаче |
| `queryTimeMs`    | **процессорное** время `getMSet` (`cpuTime`), без построения снипетов и без ожидания диска/потоков |
| `correctedQuery` | исправленный по словарю запрос (только `search`/`searchWithExpansion`, не для `smBoolean`); `""` — исправлять нечего |
| `maxWeight`      | максимальный достигнутый вес |

### 5.8. Воркеры и `SyncReport`

```nim
IndexWorker  = ref object   # dbPath, db, opts, stem, tgen, qparser, sortMode, closed
SearchWorker = ref object   # dbPath, db, opts, stem, qparser, closed
SyncReport   = object       # added, updated, skipped, removed, failed: int
```

Поля `IndexWorker.sortMode` и `IndexWorker.qparser` публичны, но модулем в рабочих сценариях не используются (поиск по `IndexWorker` строит временный парсер на каждый вызов).

---

## 6. Обработка ошибок

### 6.1. Единый тип ошибки

```nim
type XapianCppError* = object of CatchableError
```

Шаблон `translateXapian` оборачивает тело в `try ... except XapianError` и поднимает `XapianCppError`, сообщение которого — `Xapian::Error::get_description()`: имя класса Xapian и текст.

```nim
try:
  let sw = newSearchWorker("/no/such/index")
  close(sw)
except XapianCppError as e:
  echo "Ошибка Xapian: " & e.msg
  # Пример вывода (текст зависит от версии Xapian):
  # Ошибка Xapian: DatabaseOpeningError: Couldn't stat '/no/such/index' ...
```

### 6.2. Типовые ситуации

| Ситуация | Что произойдёт |
|----------|----------------|
| `newSearchWorker` на несуществующем каталоге | `XapianCppError` (`DatabaseOpeningError`) |
| Второй `newIndexWorker` на ту же базу | `XapianCppError` (`DatabaseLockError`) — писатель один |
| Родительский каталог базы не существует | `XapianCppError` при создании |
| Неизвестный язык стеммера | `XapianCppError` (в `newStemSafe`) |
| Синтаксическая ошибка в `smBoolean` (например, висящий оператор) | `XapianCppError` (`QueryParserError`) |
| Читатель отстал более чем на ревизию от писателя | `XapianCppError` (`DatabaseModifiedError`) — вызовите `reopen` и повторите |
| `deleteDocumentById` с несуществующим id | `XapianCppError` (`DocNotFoundError`) |
| `getDocumentTerms` для несуществующего id | `XapianCppError` |
| Пустой ключ в `setMetadata` | `XapianCppError` (`InvalidArgumentError`, по правилам Xapian) |
| Недопустимые координаты (широта вне [−90; 90] или долгота вне [−180; 180]) в `indexDocumentWithGeo` | `XapianCppError` (`InvalidArgumentError`) |
| Операции на закрытой базе (`close` уже вызван) | `XapianCppError`; проверка `w.closed` в методах не выполняется, пользуйтесь `isOpen` |
| Пустой или состоящий из знаков препинания запрос | **не ошибка** — пустая выдача |

### 6.3. Функции, которые ошибки «глотают»

| Функция | Поведение при ошибке |
|---------|----------------------|
| `indexFile` | возвращает `false` (и `XapianError`, и `CatchableError`) |
| `getSpellingSuggestion` | возвращает `""` |
| `correctQuery` (внутренняя) | возвращает `""` |
| `getDocument`, `getDocumentByPath`, `getDocumentData` | `none` / `""` |
| `iterateSynonymKeys`, `getSynonyms` | пустой список (бэкенд без синонимов) |
| `getDatabaseInfo` (поле `uuid`) | `""` для in-memory базы |
| `search(IndexWorker)` при закрытии временного хэндла | игнорируется |

### 6.4. Функции без перевода исключений

Конструкторы запросов `buildValueRangeQuery`, `buildValueGeQuery`, `buildValueLeQuery`, `buildDateRangeQuery`, `buildSizeRangeQuery`, `buildExtensionQuery`, `andQuery`, `orQuery`, `andNotQuery`, `filterQuery`, а также `addGeoValue` не обёрнуты в `translateXapian`. Ошибки там маловероятны (некорректные аргументы), но если произойдут, то это «сырое» `XapianError`, **которое не ловится** `except CatchableError` (иерархия Xapian в `libXapian.nim` объявлена без `RootObj`). Для надёжности ловите их так:

```nim
try:
  discard buildExtensionQuery("txt")
except XapianError:
  echo "ошибка конструктора запроса"
```

Внутри `indexDocumentWithGeo` вызов `addGeoValue` защищён, поэтому недопустимые координаты приведут к обычному `XapianCppError`.

---

## 7. Жизненный цикл воркеров, видимость данных, многопроцессность

### 7.1. Создание

```nim
proc newStemSafe*(lang: string): XapianStem
proc newIndexWorker*(path: string, opts: IndexOptions = defaultIndexOptions()): IndexWorker
proc newSearchWorker*(path: string, stemLang: string = "russian"): SearchWorker
proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker
proc defaultIndexOptions*(): IndexOptions
```

**`newStemSafe(lang)`** — стеммер по имени языка. `""` и `"none"` (в любом регистре) дают «пустой» стеммер. Названия — английские по классификации Snowball (`"russian"`, `"english"`, `"german"`, ...); список даёт `getStemLanguages()`.

Граничные случаи:

* Русский стеммер **не изменяет** латинские слова: в смешанном русско-английском корпусе английские слова индексируются без стемминга, и запрос «documents» не найдёт «document».
* Метка языка документа (`lang` в `indexDocument`) **не влияет** на стемминг: основы всегда строятся стеммером воркера.

**`newIndexWorker(path, opts)`** — открывает или создаёт базу (`DB_CREATE_OR_OPEN`) для записи.

* Каталог базы создаётся, если его родитель существует; при отсутствии родителя — ошибка.
* Подключается словарь орфографии (`TERMGEN_SPELLING`) — для дисковых баз.
* **Не передавайте `":memory:"`**: функция создаст на диске каталог с таким именем, а часть внутренней логики (в том числе пропуск словаря орфографии, поиск по `w.db`) будет считать базу in-memory. Для базы в памяти используйте `newInMemoryWorker`.
* Блокировка: одновременно возможен один писатель на каталог.

**`newSearchWorker(path, stemLang)`** — открывает базу на чтение. Создаёт собственный набор `opts` по умолчанию (`maxResults = 50` и т. д.) с указанным `stemLang`.

* Язык стеммера **обязан совпадать** с языком, использованным при индексации (по умолчанию в обоих случаях `"russian"`); иначе запросы будут строиться по другим основам и находить меньше документов.
* Базы, созданные Xapian 1.4 в устаревших бэкендах, могут не открываться (в 2.x удалены `chert` и др.).

**`newInMemoryWorker(opts)`** — база в памяти (`dbPath == ":memory:"`).

* Нет словаря орфографии: `getSpellingSuggestion` возвращает `""`, `correctedQuery` пуст.
* Нет `UUID`, синонимов (функции чтения синонимов вернут пустые списки).
* При `close` или завершении процесса данные теряются.
* `search(IndexWorker)` для неё читает ту же базу и видит **незакоммиченные** изменения.

### 7.2. Закрытие и состояние

```nim
proc isOpen*(w: IndexWorker): bool
proc isOpen*(w: SearchWorker): bool
proc close*(w: IndexWorker)
proc close*(w: SearchWorker)
```

* `close(IndexWorker)` выполняет `commit`, затем `close` и ставит `closed = true`. Повторный вызов безопасен.
* `close(SearchWorker)` закрывает хэндл чтения.
* После `close` любые другие операции на воркере приведут к `XapianCppError`; проверку `closed` процедуры не делают.
* **Опасность:** `SearchWorker`, полученный из `asSearchWorker(idx)`, делит базу с `IndexWorker`. По семантике `Xapian::Database` хэндлы разделяют внутреннее состояние, поэтому закрывать такой `SearchWorker` не следует, пока нужен `IndexWorker`. Закрывайте только `IndexWorker`.

### 7.3. `asSearchWorker` и `reopen`

```nim
proc asSearchWorker*(w: IndexWorker): SearchWorker
proc reopen*(w: SearchWorker): bool
```

`asSearchWorker` — `SearchWorker` поверх той же базы, что и `IndexWorker` (ничего не копируется). Его запросы видят **и незакоммиченные** изменения. Используйте для in-memory баз и для «живого» поиска во время индексации. После `clearIndex(idx)` или `close(idx)` созданный ранее `asSearchWorker` недействителен — создайте новый.

`reopen` подхватывает ревизии, зафиксированные другим процессом; возвращает `true`, если появилась новая ревизия.

Типичный паттерн «читатель при активном писателе»:

```nim
proc safeSearch(sw: SearchWorker, q: string): (seq[SearchResult], SearchStats) =
  # Если писатель успел сделать несколько коммитов, Xapian бросает
  # DatabaseModifiedError: переоткрываем базу и повторяем запрос один раз.
  try:
    result = search(sw, q)
  except XapianCppError:
    discard reopen(sw)
    result = search(sw, q)
```

### 7.4. Таблица видимости данных

| Операция | Какие изменения писателя видит |
|----------|-------------------------------|
| `search(IndexWorker, ...)` — дисковая база | только **закоммиченные** (каждый вызов открывает новый read-only хэндл) |
| `search(IndexWorker, ...)` — in-memory | все |
| `SearchWorker` из `newSearchWorker` | снимок на момент открытия/`reopen` |
| `SearchWorker` из `asSearchWorker` | все, включая незакоммиченные |
| `getDocCount(IndexWorker)`, `getIndexStats` | через хэндл записи (по комментарию в коде — «кэш»; для точности после удалений используйте `getDocCountFresh`) |
| `getDocCountFresh` | только закоммиченные (отдельный read-only хэндл) |
| `findDocIdByPath`, внутренние проверки инкрементальной индексации | через хэндл записи (видят незакоммиченное) |
| `getIndexedPaths` | вызывает `commit`, затем читает |

Что делает фиксацию (`commit`):

| Функция | Делает `commit`? |
|---------|------------------|
| `indexDocument`, `indexDocumentWithGeo`, `indexFile` | **нет** |
| `indexDirectory`, `indexDirectoryProgress`, `indexStrings`, `indexDirectoryIncremental` | да, один раз в конце |
| `deleteDocument`, `deleteDocumentById` | да, после каждого вызова (медленно для массовых удалений) |
| `deleteByPathPrefix`, `getIndexedPaths`, `compactIndex`, `clearIndex`, `close` | да |
| `commitIndex` | да (явная фиксация) |

Xapian сам сбрасывает накопленные изменения при превышении внутреннего порога (по умолчанию порядка 10 000 изменений), но полагаться на это нельзя. После серии `indexDocument` вызывайте `commitIndex`.

### 7.5. Согласованность параметров индекса и поиска

| Параметр | Требование |
|----------|------------|
| `stemLang` | одинаков при индексации и поиске; при смене — переиндексация (`clearIndex` + повторная индексация) |
| `indexPositions` | постоянен для базы; смешанная база даёт разные результаты фразового поиска для старых и новых документов |
| набор префиксов | менять нельзя (поля запросов жёстко заданы) |

### 7.6. Потоки и процессы

* Воркеры **не потокобезопасны**; на каждый поток — свой `SearchWorker`.
* `cstring`-геттеры `libXapian` используют `thread_local` буфер места вызова — результат нужно копировать (`$x`) сразу; все функции модуля это делают.
* Один писатель на базу; читатели могут работать одновременно (в том числе из других процессов) и подхватывают изменения через `reopen`.

### 7.7. Метаданные и счётчики

```nim
proc getDocCount*(w: IndexWorker | SearchWorker): uint64
proc getAverageLength*(w: IndexWorker | SearchWorker): float
proc getLastDocId*(w: IndexWorker | SearchWorker): uint64
proc getMetadata*(w: IndexWorker | SearchWorker, key: string): string
proc setMetadata*(w: IndexWorker, key: string, value: string)
proc termExists*(w: SearchWorker, term: string): bool
proc getTermFreq*(w: SearchWorker, term: string): uint64
proc getSpellingSuggestion*(w: SearchWorker, word: string): string
```

(Для краткости перегрузки показаны через `|`; в исходнике это отдельные процедуры.)

* `getLastDocId` — наибольший использованный `docid`; **не** равен числу документов (после удалений меньше `getLastDocId`).
* `getMetadata` для несуществующего ключа возвращает `""`. `setMetadata` с пустым значением удаляет ключ (семантика Xapian); с пустым **ключом** — ошибка. Изменение видно читателям после `commit`.
* `getTermFreq` — число документов, содержащих терм. Терм надо задавать в «индексной» форме: основа в нижнем регистре или с префиксом, например `"Lrussian"`, `"E.txt"`, `"кошк"`.
* `getSpellingSuggestion` — исправление слова по словарю; для in-memory и баз без словаря — `""`; если слово «правильное» (в словаре и часто встречается) — тоже `""`.

```nim
setMetadata(idx, "owner", "ZS Africa Solutions")
commitIndex(idx)
echo getMetadata(sw, "owner")       # после reopen(sw) у читателя
echo getTermFreq(sw, "E.md")        # сколько .md-документов в базе
```

---

## 8. Файловый слой: сканирование, фильтры, декодирование, извлечение текста

### 8.1. Фильтры

```nim
proc shouldSkip*(filePath: string, opts: IndexOptions): bool
proc shouldSkipDir*(dirPath: string, opts: IndexOptions): bool
proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string]
```

**`shouldSkip`** проверяет только имя файла и размер:

* `ignoreHidden` и имя начинается с `.` → пропустить;
* `minFileSize > 0` и размер меньше → пропустить; `maxFileSize > 0` и размер больше → пропустить;
* если размер определить нельзя (ошибка `getFileSize`) — размерные проверки **не** отсекают файл.

Компоненты пути выше имени файла **не проверяются** (раньше проверка всех компонентов приводила к пропуску всего при корне вида `/home/u/build/src`).

**`shouldSkipDir`** — каталог пропускается, если он скрытый (при `ignoreHidden`) или его имя входит в `ignoreDirs`. Имя берётся как `name & ext`, поэтому каталог `foo.d` сравнивается как `foo.d`.

**`filterByExtension`**:

* пустой `exts` → возвращает список без изменений (любые файлы, включая без расширения);
* расширения нормализуются: `"TXT"`, `".txt"`, `"txt"` равнозначны;
* сравнивается только **последнее** расширение: у `archive.tar.gz` это `.gz`;
* файл без расширения при непустом списке всегда отсеивается.

```nim
let opts = defaultIndexOptions()
echo shouldSkip("/home/maria/.bashrc", opts)            # true  (скрытый)
echo shouldSkipDir("/home/maria/project/node_modules", opts)   # true
echo shouldSkipDir("/home/maria/build/src", opts)       # false (src), «build» — выше по пути
echo filterByExtension(@["a.TXT", "b.md", "c", "d.tar.gz"], @["txt", ".gz"])
# → @["a.TXT", "d.tar.gz"]
```

### 8.2. `scanFiles`

```nim
proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string]
```

Правила обхода:

| Ситуация | Результат |
|----------|-----------|
| `path` — файл | `@[path]` без каких-либо фильтров (в т. ч. скрытый, любой размер, любое расширение) |
| `path` не существует | пустой список, **без ошибки** |
| обычный файл | включается, если `shouldSkip = false` |
| символическая ссылка на файл | включается только при `followSymlinks` и `shouldSkip = false` |
| символическая ссылка на каталог | обход только при `followSymlinks` и `recursive`; путь разворачивается через `expandFilename` |
| каталог | обход при `recursive` и `shouldSkipDir = false` |
| цикл ссылок | защита множеством `visited` (по реальному пути каталога): повторно каталог не обходится |
| нечитаемый подкаталог | как правило молча пропускается (`walkDir` без `checkDir`) |

Граничные случаи:

* Корневой `path` не проверяется на `ignoreHidden`/`ignoreDirs`: каталог `~/.config/app` можно индексировать явно, хотя вложенные скрытые каталоги будут пропущены.
* Порядок результатов определяется файловой системой и **не отсортирован**; следовательно, `docid` при повторной индексации с нуля могут получиться другими.
* Битая ссылка на файл при `followSymlinks = true` попадёт в список (размер не определить), но затем `indexFile` вернёт `false`.
* Файл, доступный по двум путям (оригинал и ссылка), будет проиндексирован как **два** документа.
* Расширения здесь **не** фильтруются; фильтр применяют `indexDirectory` и родственные функции.

### 8.3. Декодирование содержимого

```nim
proc cp1251ToUtf8*(raw: string): string
proc utf16ToUtf8*(raw: string, bigEndian: bool): string
proc decodeText*(raw: string, fallbackCp1251: bool = true): string
```

**`decodeText`** по порядку:

1. BOM `FF FE` → UTF-16 LE; `FE FF` → UTF-16 BE (BOM снимается).
2. BOM UTF-8 (`EF BB BF`) снимается.
3. Нулевой байт в первых 8192 байтах → «бинарные данные», результат `""`.
4. Если `fallbackCp1251` и `validateUtf8(text) >= 0` (невалидный UTF-8) → `cp1251ToUtf8`.
5. Иначе текст возвращается как есть.

Граничные случаи:

| Вход | Результат |
|------|-----------|
| UTF-16 **без BOM** | содержит нули → считается бинарным → `""` (файл не индексируется) |
| пустая строка | `""` |
| невалидный UTF-8 при `fallbackCp1251 = false` | текст как есть (некорректные байты попадут в Xapian) |
| текст в KOI8-R / cp866 / ISO-8859-x | не определяется: будет «декодирован» как windows-1251 (получится мусор) |
| корректный UTF-8 | не меняется; редкий windows-1251-текст, случайно являющийся валидным UTF-8, не распознаётся |
| нулевой байт позже 8192-го байта | проверка не сработает; `cstring`-API при индексации оборвёт текст на нём — остальное **не будет проиндексировано** |

**`cp1251ToUtf8`**: байты `0x00–0x7F` без изменений; `0xC0–0xFF` → `U+0410…U+044F`; диапазон `0x80–0xBF` — по таблице; неопределённый байт `0x98` заменяется пробелом.

```nim
echo cp1251ToUtf8("\xCF\xF0\xE8\xE2\xE5\xF2")        # Привет
echo cp1251ToUtf8("\x98")                            # " " (пробел)
```

**`utf16ToUtf8`**: BOM (`U+FEFF`) внутри данных отбрасывается; суррогатные пары собираются; нечётный завершающий байт отбрасывается; «одинокий» суррогат кодируется как есть (получится невалидная последовательность UTF-8).

```nim
echo utf16ToUtf8("\x1F\x04\x40\x04\x38\x04\x32\x04\x35\x04\x42\x04", false)   # Привет
```

### 8.4. HTML/XML

```nim
proc decodeEntities*(text: string): string
```

Поддерживаются `&amp; &lt; &gt; &quot; &apos; &nbsp;` (последняя даёт обычный пробел), десятичные `&#1055;` и шестнадцатеричные `&#x41F;` числовые ссылки. Окно поиска `;` — не более 9 символов после `&`.

| Вход | Результат |
|------|-----------|
| `&mdash;`, `&laquo;`, `&copy;` | **не** декодируются (остаются буквально) |
| `AT&T` (без `;` рядом) | без изменений |
| `&#x110000;` (больше `0x10FFFF`) | без изменений |
| `&#xZZ;` | без изменений (ошибка разбора подавляется) |
| `&#0;` | вставляется нулевой символ; последующая индексация по `cstring` обрежет текст — крайне редкий случай |

Внутренняя `stripMarkup` (применяется к `.html .htm .xml .xhtml`):

* удаляет комментарии `<!-- -->` (незакрытый — до конца файла);
* удаляет **содержимое** `<script>` и `<style>` целиком;
* каждый тег заменяется пробелом, затем декодируются сущности и схлопываются пробелы.

Ограничения:

* Слово, разорванное тегом (`<b>П</b>ривет`), превращается в два слова («П ривет»).
* Одиночный символ `<` в тексте (формулы, «a < b») «съедает» всё до ближайшего `>`; при отсутствии `>` — до конца файла.
* `>` внутри значения атрибута завершает тег досрочно.
* Секции `<![CDATA[ ... ]]>` специальным образом не обрабатываются (текст внутри, содержащий `>`, будет искажён).
* Сущности декодируются **после** удаления тегов, поэтому экранированный `&lt;b&gt;` останется в тексте как литерал `<b>`.

### 8.5. `extractText`

```nim
proc extractText*(filePath: string, fallbackCp1251: bool = true): string
```

| Расширение (в нижнем регистре) | Поведение |
|--------------------------------|-----------|
| `.html .htm .xml .xhtml` | `stripMarkup` |
| `.json` | собираются **строки**: ключи и строковые значения (числа, `true/false/null` отбрасываются), через пробел; при ошибке разбора (в т. ч. JSON Lines, комментарии) — исходный текст |
| любое другое | декодированный текст без изменений |

Граничные случаи:

* Нечитаемый файл (нет прав, исчез) → `""` (без исключения).
* Файл читается **целиком** в память (`readFile`); `chunkSize` не используется. Для очень больших файлов задайте `maxFileSize`.
* `.xhtml` обрабатывается, но в списке расширений по умолчанию его нет — добавьте в `extensions`.
* Содержимое `.csv`, `.yaml`, `.md` и т. п. не разбирается: индексируется как обычный текст (запятые и разметка отсекаются `TermGenerator`).
* Вложенность JSON обрабатывается рекурсивно; патологически глубокий JSON теоретически способен исчерпать стек.

```nim
echo extractText("/tmp/config.json")
# {"title":"Отчёт","tags":["hse","kinshasa"],"n":5}  →  title Отчёт tags hse kinshasa
```

---

## 9. Индексация и обслуживание индекса

### 9.1. `indexDocument`

```nim
proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "", lang: string = ""): XapianDocId {.discardable.}
```

Индексирует произвольную пару «идентификатор + текст»: путь может быть URI, а текст — откуда угодно. Если документ с тем же `path` уже есть — **заменяется** (`replaceDocument`).

Метаданные: заголовок — `title` или имя из пути; расширение — из пути; язык — `lang` или `stemLang`; время — текущее; размер — `len(content)`.

Граничные случаи:

| Ситуация | Поведение |
|----------|-----------|
| `content = ""` | документ создаётся (индексируется только заголовок и служебные термы) |
| `title = ""` и путь вида `wiki://Кошка` | заголовок — результат `splitFile(path).name` (`Кошка`); у путей без слеша — весь путь без «расширения» после последней точки |
| путь без точки (`README`) | расширение пустое: терм `E` без значения, слот `SLOT_TYPE` пуст; находится `searchByExtension(sw, "")` |
| путь длиннее 240 байт | нет терма `P`, `path:` не работает; поиск — `searchByPath` |
| `content` с нулевым байтом | текст обрезается на нём (индексирование через `cstring`) |
| `content` > 64 КиБ | индексируется полностью, хранится 65 535 байт |
| `lang = "english"` при `stemLang = "russian"` | меняется только метка и терм `Lenglish`, стемминг остаётся русским |
| повторный вызов с тем же `path` | перезапись, возвращается `docid` (обычно прежний) |
| нет `commit` | изменения не видны читателям, пока не будет `commitIndex`/`close` |

Пример:

```nim
indexDocument(idx, "wiki://Кошка", "Кошки — домашние хищные млекопитающие.",
              title = "Кошка", lang = "russian")
indexDocument(idx, "wiki://Кошка", "Обновлённый текст статьи про кошек.",
              title = "Кошка")                      # заменит предыдущий документ
commitIndex(idx)
```

### 9.2. `indexFile`

```nim
proc indexFile*(w: IndexWorker, filePath: string): bool
```

Возвращает `true` только при успешной записи. Возвращает `false`, если:

* файл скрыт при `ignoreHidden` или не проходит размерный фильтр (`shouldSkip`);
* файл не существует (`fileExists = false`, в том числе битая ссылка);
* извлечённый текст короче **2 байт** (пустой, бинарный, одна буква);
* любая ошибка Xapian или `CatchableError` (подавляется, индексация остальных файлов не прерывается).

Важные следствия:

* **Расширение `indexFile` не проверяет** — список `opts.extensions` работает только в функциях для каталогов. `indexFile(idx, "/tmp/data.bin")` проиндексирует `.bin`, если в нём окажется текст.
* Если файл ранее был проиндексирован, а затем стал пустым/бинарным, `indexFile` вернёт `false` и **не удалит** устаревший документ. Удаляйте вручную (`deleteDocument`) или используйте `indexDirectoryIncremental` с `removeMissing` для исчезнувших файлов (но не для «испортившихся»).
* Заголовок файла — его имя без расширения, заголовок из содержимого не извлекается.
* Время — mtime в **локальном часовом поясе**; при смене пояса/перехода на летнее время строки не совпадают, и инкрементальная индексация сочтёт файлы изменёнными.
* Фиксации нет: вызовите `commitIndex`.

```nim
if indexFile(idx, "/home/maria/docs/протокол.md"):
  commitIndex(idx)
else:
  echo "Файл не проиндексирован (скрыт, пуст, бинарен или недоступен)"
```

### 9.3. `indexDirectory`, `indexDirectoryProgress`, `indexStrings`

```nim
proc indexDirectory*(w: IndexWorker, dirPath: string, recursive: bool = true): int
proc indexDirectoryProgress*(w: IndexWorker, dirPath: string, recursive: bool = true,
                             onProgress: proc(done, total: int, path: string)): int
proc indexStrings*(w: IndexWorker, docs: seq[(string, string)])
```

* Конвейер: `scanFiles` → `filterByExtension(opts.extensions)` → `indexFile` по каждому → `commit`.
* Результат — **число успешно проиндексированных** файлов.
* Несуществующий каталог → `0`, без ошибки. Если `dirPath` — файл, он индексируется, **только** если его расширение входит в `extensions` (в отличие от прямого `indexFile`).
* `indexDirectoryProgress` вызывает `onProgress(i + 1, total, path)` после **каждого** файла, включая отвергнутые; `total` — число файлов после фильтрации расширений. Допускается `nil`. Исключение, брошенное в колбэке, прерывает работу **без** финального `commit` (накопленные изменения останутся незафиксированными, пока вы не вызовете `commitIndex`/`close`).
* `indexStrings` принимает `(uri, content)`; вызывает `indexDocument` для каждой пары и делает один `commit`.

```nim
proc report(done, total: int, path: string) =
  if done mod 100 == 0 or done == total:
    echo "[" & $done & "/" & $total & "] " & path

let ok = indexDirectoryProgress(idx, "/home/maria/docs", true, report)
echo "Успешно: " & $ok

indexStrings(idx, @[("note://1", "Первый документ"), ("note://2", "Второй документ")])
```

### 9.4. `indexDirectoryIncremental`

```nim
proc indexDirectoryIncremental*(w: IndexWorker, dirPath: string,
                                recursive: bool = true,
                                removeMissing: bool = true,
                                onProgress: proc(done, total: int, path: string) = nil
                               ): SyncReport
```

Алгоритм: для каждого отфильтрованного файла берётся `(mtime, size)` с диска и сравнивается с сохранёнными в документе.

| Состояние | Действие | Счётчик |
|-----------|----------|---------|
| документа нет, `indexFile` успешен | добавить | `added` |
| есть, mtime и размер совпали | пропустить | `skipped` |
| есть, отличаются, `indexFile` успешен | переиндексировать | `updated` |
| `indexFile` вернул `false` | ничего | `failed` |

Затем, если `removeMissing`, удаляются документы, чьи пути **начинаются с `dirPath` + разделитель** и не вошли в текущий набор файлов. В конце — `commit`.

Граничные случаи (важны!):

* **Каталог недоступен или не существует** → набор файлов пуст → при `removeMissing = true` из индекса будут удалены **все** документы этого префикса. Перед запуском проверяйте `dirExists(dirPath)` или передавайте `removeMissing = false`, особенно для сетевых/съёмных носителей.
* Файлы, исключённые из набора фильтрами (сузили `extensions`, добавили в `ignoreDirs`, стали скрытыми, превысили `maxFileSize`), считаются «отсутствующими» и **удаляются** из индекса.
* Разделитель добавляется к префиксу, поэтому `/data` не затрагивает `/data2/...`. Но пути в индексе должны быть записаны **так же**, как строит обход: смешивать относительные и абсолютные корни нельзя.
* Если `dirPath` — файл, удаление не выполняется (префикс `файл/` ничего не совпадает).
* Файлы, которые `indexFile` стабильно отвергает (пустые, бинарные), при каждом запуске заново читаются и попадают в `failed`.
* Совпадение проверяется по mtime с точностью до секунды и по размеру: правка в ту же секунду без изменения размера не будет замечена.
* Операция не атомарна: единственный `commit` в конце; при аварийном завершении часть изменений может быть сброшена автоматически, часть потеряна.
* Документы, добавленные `indexDocument` с путями внутри `dirPath` (не файлами диска), удаляются как «отсутствующие».

```nim
let rep = indexDirectoryIncremental(idx, "/home/maria/docs")
echo "Добавлено: " & $rep.added & ", обновлено: " & $rep.updated &
     ", без изменений: " & $rep.skipped & ", удалено: " & $rep.removed &
     ", ошибок: " & $rep.failed

# Безопасный запуск для сетевого каталога:
if dirExists("/mnt/share/docs"):
  discard indexDirectoryIncremental(idx, "/mnt/share/docs")
else:
  echo "Каталог недоступен — синхронизация пропущена"
```

### 9.5. Поиск и удаление документов

```nim
proc findDocIdByPath*(w: IndexWorker, path: string): uint64
proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.}
proc deleteDocumentById*(w: IndexWorker, docId: uint64)
proc getIndexedPaths*(w: IndexWorker): seq[(uint64, string)]
proc deleteByPathPrefix*(w: IndexWorker, prefix: string): int
```

| Функция | Поведение | Граничные случаи |
|---------|-----------|------------------|
| `findDocIdByPath` | `docid` по `H`-терму; `0`, если нет | видит незакоммиченное; путь должен совпадать с проиндексированным **посимвольно** |
| `deleteDocument(path)` | удаляет и **делает `commit`**; `true`, если существовал | при массовом удалении очень медленно — используйте `deleteByPathPrefix` или `indexDirectoryIncremental` |
| `deleteDocumentById` | удаляет по `docid`, затем `commit` | несуществующий id → `XapianCppError` |
| `getIndexedPaths` | **сначала `commit`**, затем все `(docid, путь)` по слоту 0 | документы без пути (пустое значение слота) не возвращаются |
| `deleteByPathPrefix` | удаляет все документы, путь которых `startsWith(prefix)`; число удалённых | см. ниже |

Предостережения для `deleteByPathPrefix`:

* **Пустой префикс удаляет все документы.**
* Префикс не учитывает границы каталогов: `/data` удалит и `/data2/...`; для каталога передавайте путь с завершающим разделителем: `"/data/"`.
* Регистр учитывается.

```nim
let removed = deleteByPathPrefix(idx, "/home/maria/docs/archive/")
echo "Удалено: " & $removed

if deleteDocument(idx, "/home/maria/docs/old.txt"):
  echo "Документ удалён"
```

### 9.6. Счётчики, очистка, компактизация, проверка

```nim
proc getDocCountFresh*(w: IndexWorker): uint64
proc clearIndex*(w: IndexWorker)
proc compactIndex*(w: IndexWorker, outputPath: string, noRenumber: bool = false)
proc checkIndex*(path: string, fix: bool = false): int
proc commitIndex*(w: IndexWorker)
```

**`getDocCountFresh`** — число документов через отдельный read-only хэндл (только закоммиченные); для in-memory читает хэндл записи.

**`clearIndex`** — полное пересоздание базы:

* дисковая база: `commit`, `close`, **`removeDir(dbPath)`**, создание новой базы; in-memory: новая пустая база;
* `TermGenerator` привязывается к новой базе, `closed = false`;
* **деструктивно**: удаляется **весь каталог** `dbPath` со всем содержимым. Убедитесь, что в нём нет ничего, кроме базы;
* ранее полученные `asSearchWorker` и открытые читатели (`SearchWorker`) становятся недействительными (читателю после пересоздания требуется новое открытие);
* метаданные (`setMetadata`), синонимы и словарь орфографии удаляются вместе с базой.

**`compactIndex`** — копирует базу в новый каталог `outputPath` с оптимизацией (`Database::compact`) после `commit`.

* `noRenumber = true` сохраняет `docid`; по умолчанию документы перенумеровываются (подряд, без «дыр»).
* Выходной каталог должен отличаться от исходного; если он существует, поведение определяет Xapian (возможна ошибка).
* Исходная база не изменяется; подменять каталог нужно самостоятельно после закрытия писателя и читателей.
* Для in-memory баз операция, вероятно, не поддерживается (ошибка Xapian).

**`checkIndex`** — статическая проверка целостности по пути (не требует воркера): возвращает число найденных проблем, `0` — порядок. `fix = true` включает `DBCHECK_FIX`, иначе — краткая проверка дерева. Проверку лучше выполнять, когда базу никто не пишет. Несуществующий путь → `XapianCppError`.

```nim
# Плановое обслуживание
let problems = checkIndex("/var/lib/myindex")
if problems == 0:
  compactIndex(idx, "/var/lib/myindex.compact", noRenumber = true)
  close(idx)
  # затем: переместить /var/lib/myindex.compact на место /var/lib/myindex
else:
  echo "Найдено проблем: " & $problems
```

### 9.7. Орфография и синонимы

```nim
proc addSpelling*(w: IndexWorker, word: string, freq: int = 1)
proc removeSpelling*(w: IndexWorker, word: string, freq: int = 1)
proc addSynonym*(w: IndexWorker, term: string, synonym: string)
proc removeSynonym*(w: IndexWorker, term: string, synonym: string)
proc clearSynonyms*(w: IndexWorker, term: string)
```

* Словарь орфографии пополняется автоматически при индексации дисковой базы (`TERMGEN_SPELLING`); `addSpelling` добавляет слова вручную (специальные термины).
* Синонимы хранятся в базе и читаются `getSynonyms` / `iterateSynonymKeys`, но **штатные режимы поиска их не применяют** (флаги `FLAG_SYNONYM`/`FLAG_AUTO_SYNONYMS` не включены). Для расширения запроса синонимами делайте это в своём коде (пример ниже).
* In-memory база не поддерживает словарь орфографии и синонимы (ошибка Xapian или пустой результат).
* Термы синонимов указываются в индексной форме (основа в нижнем регистре).

```nim
addSynonym(idx, "стройплощадка", "объект")
commitIndex(idx)

# Ручное расширение запроса синонимами:
discard reopen(sw)
var parts = @["стройплощадка"]
for syn in getSynonyms(sw, "стройплощадка"):
  add(parts, syn)
let (res, _) = search(sw, join(parts, " OR "), smBoolean)
```

(Для `join` нужен `import strutils`.)

---

## 10. Построение запросов и синтаксис

### 10.1. Разбор текста: `analyzeText` (внутренняя)

Режимы `smExact`, `smPhrase`, `smNear` (и расчёт снипетов) используют одну процедуру: текст разбирается **тем же `TermGenerator`**, каким индексируется документ (границы слов, регистр, стемминг `STEM_ALL`); термы выстраиваются по позициям.

Следствия:

* Пунктуация не мешает: «кошки, собаки» → термы `кошк`, `собак` (прежняя реализация делила по пробелам и искала `кошки,`).
* Регистр не важен (`КОШКИ` = `кошки`).
* Повторы сохраняются: «кот кот» даёт два терма (для фразы это два слова подряд).
* Стоп-слова **не удаляются**: предлоги и союзы участвуют в `smExact` как обязательные (`AND`) и в фразах.
* Для текста без слов (`""`, `"!!!"`, `"  "`) получается пустой запрос → **пустая выдача**.
* Латинские слова при русском стеммере не стеммируются (см. 7.1).

### 10.2. Режимы

#### `smExact`

Все слова запроса должны присутствовать в документе (в заголовке или тексте, в любом порядке и месте). Один терм — одиночный запрос, несколько — `AND`.

```nim
let (res, _) = search(sw, "охрана труда")          # документы, где есть оба слова
```

#### `smPhrase`

Слова подряд и в заданном порядке; окно равно числу слов. Требует позиций (`indexPositions = true`). Для одного слова эквивалентен `smExact`.

```nim
let (res, _) = search(sw, "охрана труда", smPhrase)
# найдёт «...по охране труда...», но не «труда охраны» и не «охрана, а затем труд»
```

Граничные случаи: фраза не пересекает границу «заголовок/тело» (разрыв 100 позиций); стоп-слова внутри фразы обязательны (`"охрана и труда"` не найдёт «охрана труда»); в базе без позиций выдача **всегда пуста** (ошибки нет).

#### `smNear`

Слова в пределах окна `max(10, число слов + 5)` позиций, порядок не важен. Позиции обязательны. Для одного слова — как `smExact`.

```nim
let (res, _) = search(sw, "охрана труда стройплощадка", smNear)
```

#### `smBoolean`

Разбор `QueryParser` с флагами `FLAG_BOOLEAN | FLAG_BOOLEAN_ANY_CASE | FLAG_LOVEHATE | FLAG_PHRASE | FLAG_WILDCARD`. Оператор по умолчанию между словами — `AND`.

| Конструкция | Значение | Пример |
|-------------|----------|--------|
| `a b` | `a AND b` | `охрана труда` |
| `a AND b`, `a and b` | И (регистр оператора не важен) | `охрана AND труда` |
| `a OR b` | ИЛИ | `кошки OR собаки` |
| `a NOT b` | а, но не b | `труд NOT охрана` |
| `a XOR b` | либо одно, либо другое | |
| `a NEAR b`, `a ADJ b` | рядом / подряд | `охрана NEAR труда` |
| `+a -b` | обязательно a, исключить b | `+охрана -отчёт` |
| `"фраза из слов"` | точная фраза (нужны позиции) | `"охрана труда"` |
| `слов*` | подстановка по **термам индекса** | `библиот*` |
| `( ... )` | группировка | `(кошки OR собаки) AND дом` |
| `title:слово` | поиск в заголовке | `title:протокол` |
| `ext:txt` / `type:txt` | расширение (регистр и точка не важны) | `ext:md` |
| `lang:russian` | метка языка (точное значение, регистр важен) | |
| `path:/точный/путь` | точный путь; пробелы — в кавычках | `path:"/home/maria/мои документы/a.txt"` |

Граничные случаи `smBoolean`:

* **Слова `and`, `or`, `not`, `xor`, `near`, `adj` в любом регистре — операторы.** Английский запрос «to be or not to be» будет разобран как выражение и, вероятно, даст ошибку или неожиданный результат. Для обычного текста используйте `smExact`.
* Оператор «висит» (`кошки AND`, `OR собаки`) → `XapianCppError` (`QueryParserError`). Если запрос вводит пользователь — оборачивайте вызов в `try`.
* Запрос из одних исключений (`-слово`) не поддерживается (`FLAG_PURE_NOT` не включён).
* Названия полей — строчные (`title:`); `TITLE:` не распознаётся как поле и превращается в обычные слова (исключение — `ext:`/`type:`, которые модуль нормализует сам).
* Значение булева поля (`path:`, `lang:`, `ext:`) не стеммируется и не приводится к нижнему регистру (кроме нормализации расширения).
* Подстановка `слов*` сопоставляется с **основами** в индексе: `книги*` ничего не найдёт, если в индексе основа `книг` — задавайте префикс не длиннее основы (`кни*`, `книг*`).
* Булевы поля работают как фильтры: вес не вносят.
* `normalizeFieldValues` разбирает запрос по **одиночному пробелу**; поле, написанное после табуляции или перевода строки, не получит нормализации расширения.
* Пустой запрос — пустая выдача.

```nim
let (r1, _) = search(sw, "title:протокол AND ext:md", smBoolean)
let (r2, _) = search(sw, "(охрана OR безопасность) AND труд* -черновик", smBoolean)
let (r3, _) = search(sw, "path:\"/home/maria/docs/протокол №1.md\"", smBoolean)
```

#### `smFuzzy`

`QueryParser` с `FLAG_PARTIAL | FLAG_WILDCARD | FLAG_SPELLING_CORRECTION`; оператор по умолчанию `AND`.

* Последнее слово трактуется как **префикс** (пригодно для «поиска по мере набора»): запрос `охран тру` найдёт «охрана труда».
* Подстановка `*` допустима.
* `FLAG_SPELLING_CORRECTION` сам запрос **не изменяет**: Xapian лишь вычисляет исправленную строку. Исправление для пользователя поставляет `SearchStats.correctedQuery` (по отдельному словарному проходу).
* Булевы операторы не включены: `OR` будет обычным словом.

### 10.3. Конструкторы запросов

```nim
proc buildFieldQuery*(qp: var XapianQueryParser, field, value: string): XapianQuery
proc buildValueRangeQuery*(slot: XapianSlot, lo, hi: string): XapianQuery
proc buildValueGeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildValueLeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildDateRangeQuery*(after, before: string): XapianQuery
proc buildSizeRangeQuery*(minBytes, maxBytes: int64): XapianQuery
proc buildExtensionQuery*(ext: string): XapianQuery
proc andQuery*(a, b: XapianQuery): XapianQuery
proc orQuery*(a, b: XapianQuery): XapianQuery
proc andNotQuery*(a, b: XapianQuery): XapianQuery
proc filterQuery*(main, filter: XapianQuery): XapianQuery
proc parseQueryString*(w: SearchWorker, raw: string, mode: SearchMode = smBoolean): XapianQuery
```

* `buildFieldQuery(qp, "title", "протокол")` разбирает `field:value` с `FLAG_DEFAULT` (`BOOLEAN | PHRASE | LOVEHATE`). Значение с пробелами нужно заключать в кавычки (`"\"охрана труда\""`), иначе в поле попадёт только первое слово, остальное станет обычными словами. Неизвестное поле превращается в обычные слова `поле` и `значение`.
* `buildValueRangeQuery` — диапазон значений слота, **обе границы включительно**, сравнение побайтовое. Для дат и путей границы — строки; для размеров — результат `sortableSerialise` (используйте `buildSizeRangeQuery`).
* `buildDateRangeQuery(after, before)` — строки формата `yyyyMMddHHmmss`; из аргументов берутся **только цифры**, остальное выбрасывается, затем нижняя граница дополняется нулями, верхняя — девятками до 14 знаков (длиннее 14 — обрезается):

| Вызов | Нижняя | Верхняя |
|-------|--------|---------|
| `("2024", "2024")` | `20240000000000` | `20249999999999` (весь 2024; 2025 не входит) |
| `("2024-05", "2024-05")` | `20240500000000` | `20240599999999` (весь май) |
| `("2024-05-01", "2024-05-01")` | `20240501000000` | `20240501999999` (весь день) |
| `("", "")` | `00000000000000` | `99999999999999` (всё, где задан mtime) |
| `("abc", "")` | как пустая строка | |

  Если `after > before` — пустая выдача. Время — локальное.
* `buildSizeRangeQuery(min, max)` — включительно; `min > max` — пусто.
* `buildExtensionQuery(ext)` — терм `E` + нормализованное расширение (см. 12.4).
* `andQuery`, `orQuery`, `andNotQuery`, `filterQuery` — комбинаторы. `filterQuery(main, f)` — `f` отбирает документы, но **не влияет** на вес.
* `parseQueryString(sw, raw, mode)` — построить `XapianQuery` из строки (по умолчанию `smBoolean`); затем его можно комбинировать и выполнять через `searchQuery`.

```nim
import libXapian, docsWorker

let
  base   = parseQueryString(sw, "охрана труда", smExact)
  onlyMd = buildExtensionQuery("md")
  recent = buildDateRangeQuery("2026-01", "2026-12")
  q      = filterQuery(filterQuery(base, onlyMd), recent)

var stem = sw.stem
let (res, stats) = searchQuery(sw.db, q, stem, 0, 20)
```

(Блок `let` из нескольких объявлений — по принятому оформлению; `sw.stem` копируется в переменную, потому что `searchQuery` принимает `var`-параметр.)

---

## 11. Выполнение поиска

### 11.1. `searchQuery` — низкоуровневый поиск

```nim
proc searchQuery*(db: XapianDatabase, query: XapianQuery, stem: var XapianStem,
                  first: int = 0, maxItems: int = 50, checkAtLeast: int = 0,
                  sortMode: SortMode = smRelevance, sortSlot: XapianSlot = SLOT_MTIME,
                  scheme: WeightScheme = wsBM25, useNativeSnippet: bool = false,
                  snippetLength: int = 300, withTerms: bool = false,
                  geoKeyMaker: ptr XapianLatLongDistanceKeyMaker = nil,
                  snippetQuery: string = ""): (seq[SearchResult], SearchStats)
```

| Параметр | Описание и граничные случаи |
|----------|-----------------------------|
| `first` | смещение окна (с нуля). Если `first` ≥ числа совпадений — пустой список, статистика всё равно заполнена |
| `maxItems` | размер окна и предел `collectResults`; `≤ 0` приведёт к пустому окну — пользуйтесь функциями `search*`, где `limit ≤ 0` заменяется на `maxResults` |
| `checkAtLeast` | минимум проверяемых совпадений; фактически `max(checkAtLeast, maxItems × 3)`. Чем больше, тем точнее `totalLower/Estimated/Upper`; чтобы получить **точное** число совпадений, передайте заведомо большое значение |
| `sortMode` | см. 5.2; `sortSlot` в текущей реализации не используется |
| `scheme` | вес; по умолчанию `wsBM25` независимо от опций воркера |
| `useNativeSnippet`, `snippetLength` | нативные снипеты (см. 15.2) |
| `withTerms` | заполнить `matchingTerms` |
| `geoKeyMaker` | нужен для `smGeoProximity` |
| `snippetQuery` | основы слов запроса для выбора фрагмента снипета и подсветки |

Если `useNativeSnippet` и задан `snippetQuery`, в запрос добавляются `Z`-термы (`"Z" & основа`): в индексе их нет, ни на вес, ни на выдачу они не влияют, но Xapian видит их среди термов запроса и подсвечивает все формы слова.

### 11.2. `search`

```nim
proc search*(w: SearchWorker, queryStr: string, mode: SearchMode = smExact,
             first: int = 0, limit: int = -1, sortMode: SortMode = smRelevance,
             withTerms: bool = false): (seq[SearchResult], SearchStats)
proc search*(w: IndexWorker, ...)   # те же параметры
```

Что делает:

1. `lim = limit` если `limit > 0`, иначе `opts.maxResults` (значение `0` или отрицательное — «по умолчанию»; запросить ноль результатов нельзя).
2. Строит запрос по режиму, применяет `opts.weightScheme`, нативный снипет по `opts`.
3. Вычисляет `snippetTerms` — основы слов запроса для снипета.
4. Для режимов, кроме `smBoolean`, заполняет `stats.correctedQuery`.

Особенности `search(IndexWorker)`:

* для дисковой базы **на каждый вызов** открывается новый read-only хэндл и закрывается по завершении — видны только **закоммиченные** документы, а накладные расходы заметны при частых запросах. Для горячего пути используйте отдельный `SearchWorker` (и `reopen`) либо `asSearchWorker`;
* для in-memory базы используется `w.db` напрямую.

Пагинация:

```nim
proc page(sw: SearchWorker, q: string, pageNo, perPage: int) =
  let
    first = (pageNo - 1) * perPage
    (res, st) = search(sw, q, smExact, first = first, limit = perPage)
  echo "Страница " & $pageNo & ", ориентировочно найдено: " & $st.totalEstimated
  for r in res:
    echo $(r.rank + 1) & ". " & r.path        # rank абсолютный: на 3-й странице начнётся с 41
```

Граничные случаи:

* `totalEstimated` — оценка; для точной общей суммы пользуйтесь `searchQuery` с большим `checkAtLeast`.
* `queryTimeMs` — процессорное время, а не календарное.
* Исправленный запрос: слова приводятся к нижнему регистру, операторы и знаки препинания теряются; «исправление» применяется к каждому слову отдельно и может заменить верное, но редкое слово на похожее частое.
* При `withTerms = true` в `matchingTerms` лежат основы, а не слова из документа.

```nim
let (res, stats) = search(sw, "охрна труда", smExact, withTerms = true)
if len(res) == 0 and len(stats.correctedQuery) > 0:
  echo "Возможно, вы искали: " & stats.correctedQuery      # «охрана труда»
```

---

## 12. Специализированные поиски

Общие замечания: функции работают только на `SearchWorker`; используют `opts.maxResults` (если есть `limit` — его); **всегда** применяют `wsBM25` и ручные снипеты (без подсветки по запросу: фрагмент берётся с начала текста); не заполняют `correctedQuery`; не принимают `first` (только первое окно).

### 12.1. `searchByField`

```nim
proc searchByField*(w: SearchWorker, field, value: string, limit: int = -1)
```

Эквивалент запроса `field:value` через `FLAG_DEFAULT`. Поля: `title`, `path`, `ext`, `type`, `lang`.

```nim
let (res, _) = searchByField(sw, "title", "протокол")
let (res2, _) = searchByField(sw, "title", "\"совещание подрядчиков\"")   # значение с пробелом — в кавычках
```

### 12.2. `searchByPath`

```nim
proc searchByPath*(w: SearchWorker, pathPattern: string)
```

Документы, чей путь **начинается** с `pathPattern` (диапазон `[pathPattern, pathPattern & "\xFF"]` по `SLOT_PATH`; байт `0xFF` не встречается в UTF-8). Работает для любых символов и длины пути; порядок результатов не определён (запрос булев); окно — `opts.maxResults`, листать нельзя.

* Пустой шаблон — все документы.
* Шаблон — просто префикс строки, не маска и не регулярное выражение: `/data` захватит и `/data2/...`; для каталога указывайте `"/data/"`.

```nim
let (res, st) = searchByPath(sw, "/home/maria/docs/2026/")
echo "В каталоге 2026 найдено: " & $st.totalEstimated
```

### 12.3. `searchByLang`

```nim
proc searchByLang*(w: SearchWorker, lang: string, limit: int = -1)
```

Документы с меткой `lang` (терм `L<lang>`, регистр важен). Метка по умолчанию — `stemLang` на момент индексации (`"russian"`).

### 12.4. `searchByExtension`

```nim
proc searchByExtension*(w: SearchWorker, ext: string, limit: int = -1)
```

Расширение нормализуется: `"txt"`, `".txt"`, `"TXT"`, `".TXT"` → `.txt`. Пустая строка → терм `E` — **документы без расширения**.

### 12.5. `searchByDateRange`, `searchBySize`

```nim
proc searchByDateRange*(w: SearchWorker, after, before: string)
proc searchBySize*(w: SearchWorker, minBytes, maxBytes: int64)
```

Формат дат и дополнение коротких форм — см. 10.3. Все диапазоны включительны.

```nim
let (inMay, _)  = searchByDateRange(sw, "2026-05", "2026-05")        # весь май 2026
let (big, _)    = searchBySize(sw, 1_000_000, high(int64))          # крупнее 1 МБ
```

Граничные случаи: размер документа — размер **файла** (или длина строки для `indexDocument`); нулевые и отрицательные границы допустимы; диапазон по дате охватывает только документы, у которых задан mtime.

### 12.6. `searchCombined`

```nim
proc searchCombined*(w: SearchWorker, textQuery: string, ext: string = "",
                     dateAfter: string = "", dateBefore: string = "",
                     mode: SearchMode = smExact, limit: int = -1)
```

Текстовый запрос в заданном режиме + необязательные фильтры (`filterQuery`: на вес не влияют).

* Если задан только `dateAfter` — верхняя граница `99991231235959`; если только `dateBefore` — нижняя `00000000000000`.
* **Пустой `textQuery`** даёт пустой подзапрос: не рассчитывайте, что вернутся «все документы по фильтрам». Для чистых фильтров используйте `searchByExtension`, `searchByDateRange` или комбинируйте конструкторы из 10.3 через `searchQuery`.

```nim
let (res, st) = searchCombined(sw, "протокол совещания", ext = "md",
                               dateAfter = "2026-06", mode = smPhrase, limit = 20)
```

---

## 13. Документы, термы, подсказки, расширение запроса

### 13.1. Чтение документов

```nim
proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult]
proc getDocumentByPath*(w: SearchWorker, path: string): Option[SearchResult]
proc getDocumentData*(w: SearchWorker, docId: uint64): string
```

* `getDocument` возвращает `some` с заполненными `path`, `title`, `modified`, `lang`, `fileType`, `fileSize`; в `snippet` кладётся **весь сохранённый текст** (до 64 КиБ) — это не снипет. `score`, `percent`, `rank` равны нулю. Несуществующий `docId` или любая ошибка → `none`.
* `getDocumentByPath` ищет по `H`-терму и вызывает `getDocument`; нет документа → `none`.
* `getDocumentData` — сохранённый текст или `""`.
* Сохранённый текст — **извлечённый**, а не оригинальный: для HTML — без тегов, для JSON — только строки, для windows-1251 — уже в UTF-8.

```nim
let doc = getDocumentByPath(sw, "/home/maria/docs/протокол.md")
if isSome(doc):
  let d = get(doc)
  echo d.title & " (" & $d.fileSize & " байт, изм. " & d.modified & ")"
else:
  echo "Документ не найден"
```

### 13.2. Термы

```nim
proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string]
proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string]
proc getDocumentUniqueTermCount*(w: SearchWorker, docId: uint64): uint64
proc getDocumentLength*(w: SearchWorker, docId: uint64): uint64
```

* `getAllTerms` без префикса возвращает **весь** словарь, включая служебные термы (`H…`, `P…`, `E…`, `L…`, `S…`) — на больших базах это очень много; всегда ограничивайте `prefix`. `getAllTerms(sw, "E")` — все расширения, `getAllTerms(sw, "L")` — все языки.
* `getDocumentTerms` — термы конкретного документа (включая служебные); несуществующий `docId` → `XapianCppError`.
* `getDocumentUniqueTermCount` — число уникальных термов; `getDocumentLength` — сумма `wdf` (включая усиление заголовка ×10 и ×2).

### 13.3. `autocomplete`

```nim
proc autocomplete*(w: SearchWorker, prefix: string, limit: int = 10): seq[string]
```

Термы индекса, начинающиеся с `prefix` (в нижнем регистре, по алфавиту), без служебных префиксов (они начинаются с заглавных букв).

Граничные случаи:

* Результаты — **основы**, а не словоформы: `кни` → `книг`, но `книги` не вернёт ничего (префикс длиннее основы).
* Пустой префикс → пустой список; `limit ≤ 0` → пустой список.
* Подсказывает по всей базе, без учёта фильтров.

```nim
echo autocomplete(sw, "охр", 5)       # @["охран", "охотник", ...] (зависит от корпуса)
```

### 13.4. Совпавшие термы, обратная связь, расширение

```nim
proc getMatchingTerms*(w: SearchWorker, query: XapianQuery, docId: uint64): seq[string]
proc expandQuery*(w: SearchWorker, query: XapianQuery, relevantDocIds: seq[uint64],
                  maxTerms: int = 10): seq[string]
proc searchWithExpansion*(w: SearchWorker, queryStr: string, mode: SearchMode = smExact,
                          firstPassLimit: int = 10, finalLimit: int = -1
                         ): (seq[SearchResult], SearchStats)
proc getMSetTermInfo*(w: SearchWorker, queryStr: string, mode: SearchMode = smExact
                     ): Table[string, tuple[freq: uint64, weight: float]]
```

* `getMatchingTerms` — термы запроса, присутствующие в документе (предварительно выполняется поиск; нужна таблица termlist, несовместимо с `DB_NO_TERMLIST`).
* `expandQuery` — термы из `ESet` (псевдорелевантная обратная связь) по набору «релевантных» документов; служебные термы (начинающиеся с `P E L T H S`) отфильтрованы. Пустой набор документов даёт пустой или близкий к пустому результат.
* `searchWithExpansion` — два прохода: первые `firstPassLimit` результатов считаются релевантными; из них берутся до 5 термов-расширителей; итоговый запрос — `OR` исходного и новых термов (то есть **расширяет** выдачу).
  * Нет результатов первого прохода → возвращается `(пусто, SearchStats())` с нулевой статистикой.
  * Нет подходящих термов расширения → итог по исходному запросу (без `snippetQuery`, снипет с начала текста).
  * Не принимает `first` и `sortMode`.
* `getMSetTermInfo` — отладка весов: для каждого терма запроса — частота и вес в выдаче (окно `maxResults`). Ключи — термы в индексной форме.

```nim
let (res, st) = searchWithExpansion(sw, "охрана труда", smExact, firstPassLimit = 5, finalLimit = 30)
echo "После расширения найдено примерно: " & $st.totalEstimated

for term, info in getMSetTermInfo(sw, "охрана труда"):
  echo term & ": freq=" & $info.freq & " weight=" & $info.weight
```

---

## 14. Геопространственный поиск

### 14.1. Запись координат

```nim
proc addGeoValue*(doc: var XapianDocument, lat, lon: float, slot: XapianSlot = SLOT_GEO)
proc indexDocumentWithGeo*(w: IndexWorker, path: string, content: string,
                           lat, lon: float, title: string = "", lang: string = ""): XapianDocId {.discardable.}
```

`indexDocumentWithGeo` — то же, что `indexDocument`, плюс координата в `SLOT_GEO`. Границы: широта `[-90; 90]`, долгота `[-180; 180]`; иначе `XapianCppError`. Одна точка на документ; повторный вызов с тем же путём заменяет документ (в том числе его координату).

### 14.2. `searchByGeo`

```nim
proc searchByGeo*(w: SearchWorker, lat, lon: float, radiusMetres: float,
                  textQuery: string = "", mode: SearchMode = smExact,
                  limit: int = -1, sortByDistance: bool = true
                 ): (seq[SearchResult], SearchStats)
```

* Документы в радиусе `radiusMetres` метров по большому кругу (`GreatCircleMetric`); в `geoDistance` — расстояние в метрах.
* `textQuery` (необязательный) комбинируется через `AND`.
* `sortByDistance = true` — сортировка по возрастанию расстояния (текстовая релевантность на порядок не влияет); `false` — по весу (вес источника обратно пропорционален расстоянию).
* Документы без `SLOT_GEO` не находятся.
* По документации Xapian нулевой максимальный радиус в `LatLongDistancePostingSource` означает «без ограничения»: `radiusMetres = 0` не «только эта точка», а «все документы с координатой». Отрицательные значения не используйте.
* Использует `opts.weightScheme` и опции снипетов воркера.

```nim
import docsWorker, strformat

indexDocumentWithGeo(idx, "poi://gombe-site", "Площадка Gombe, склад материалов", -4.3047, 15.2878,
                     title = "Склад Gombe")
indexDocumentWithGeo(idx, "poi://limete-site", "Площадка Limete, бетонный узел", -4.3830, 15.3560,
                     title = "Бетонный узел Limete")
commitIndex(idx)

let (res, _) = searchByGeo(asSearchWorker(idx), -4.3100, 15.2900, 10_000.0, "площадка")
for r in res:
  echo &"{r.title}: {r.geoDistance:.0f} м"
```

(Если читателя открывают отдельно после `commitIndex`, используйте `newSearchWorker`; `asSearchWorker` показан для краткости и не должен закрываться отдельно от писателя.)

---

## 15. Снипеты, подсветка, усечение строк

### 15.1. Ручной снипет: `generateSnippet`

```nim
proc generateSnippet*(content: string, query: string = "", maxLen: int = 200): string
```

* `maxLen` — максимум **символов** (рун), не байт.
* Если `query` задан: ищется первое (в порядке слов запроса) слово, найденное в тексте без учёта регистра (Unicode); окно начинается за 50 байт до совпадения (с откатом на границу символа), к началу добавляется `…`, если текст обрезан слева, к концу — `…`, если обрезан справа.
* Если ничего не найдено или `query` пуст: текст целиком (если не длиннее `maxLen`) либо первые `maxLen` символов + `…`.
* Пустой `content` → `""`.
* В `search*` вместо `query` передаются **основы** слов запроса (`snippetTerms`). Для регулярных русских слов основа — префикс словоформы, и поиск работает; для супплетивных форм (`человек` / `люди`) совпадения не будет, и снипет начнётся с начала текста.
* Если Unicode-приведение к нижнему регистру меняет длину строки (редкие символы вроде `İ`), используется ASCII-приведение — тогда регистронезависимость для кириллицы теряется.
* Длина ручного снипета в `search*` фиксирована — **200 символов**; `opts.snippetLength` относится только к нативным.
* Переводы строк внутри снипета сохраняются.

```nim
echo generateSnippet("Правила охраны труда на строительной площадке…", "охран", 40)
echo generateSnippet("", "что-то")                      # пустая строка
echo generateSnippet("короткий текст", "")              # текст целиком
```

### 15.2. Нативные снипеты (`useNativeSnippet`)

Включаются `opts.useNativeSnippet = true` и требуют `indexPositions = true`. Вызывается `MSet::snippet()` со стеммером, флагами `SNIPPET_BACKGROUND_MODEL | SNIPPET_EXHAUSTIVE`, подсветкой `<b>…</b>` и многоточием `...` (три точки). Длина — `opts.snippetLength` **байт**.

* Результат — HTML (текст экранирован Xapian), `snippetIsHtml = true`. Текстовые форматы (`ofPlain`, `ofCsv`, `ofJson`, `ofMarkdown`, `displayResults`) удаляют теги и декодируют сущности (`plainSnippet`); `ofHtml` вставляет HTML как есть и **игнорирует** `hiTerms`.
* Нативный снипет работает по сохранённым 64 КиБ текста.
* Только `search`, `searchWithExpansion` и `searchByGeo` передают основы запроса для подсветки; в `searchBy*` и `searchCombined` нативные снипеты не включаются вообще.
* При пустом сохранённом тексте используется ручной путь (результат пуст).

### 15.3. `highlightTerms`

```nim
proc highlightTerms*(text: string, terms: seq[string], color: ForegroundColor = fgYellow): string
```

Подсвечивает ANSI-цветом (`std/terminal`) вхождения слов `terms` без учёта регистра (в том числе кириллицы) за один проход.

* Пересекающиеся и соседние совпадения объединяются; повреждения вставленных управляющих последовательностей короткими термами (`"1"`, `"m"`) исключены.
* Пустой текст или пустой список → текст без изменений. Пустые термы игнорируются.
* Подсвечиваются вхождения **подстроки**: терм `кни` подсветит начало в `книга`, `книги`, а также в середине слов.
* При смене длины после приведения регистра используется ASCII-приведение (см. 15.1).
* Передавайте слова (или основы, как префиксы), но не операторы.

```nim
echo highlightTerms("Правила охраны труда", @["охран", "труд"], fgGreen)
```

### 15.4. `truncate`

```nim
proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string
```

Усечение по числу **символов**; текст не длиннее `maxLen` возвращается как есть. `maxLen = 0` → только `ellipsis` (для непустого текста). Кириллица не рвётся посреди символа.

---

## 16. Форматирование и экспорт результатов

### 16.1. `formatResults`

```nim
proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string
```

| Формат | Содержимое | Особенности и граничные случаи |
|--------|------------|--------------------------------|
| `ofPlain` | `[N] путь (P%)`, строка со снипетом, `---` | `N = rank + 1`; снипет без тегов; переводы строк в снипете сохраняются; `hiTerms` не используются |
| `ofTable` | заголовок и строки `№ % путь заголовок` | путь усекается до 48, заголовок до 28 символов; **снипет не выводится** |
| `ofJson` | `pretty`-массив объектов | поля: `docId, rank, path, title, score, percent, snippet, modified, size, lang, type, geoDistance, matchingTerms`; **`rank` — с нуля** (в других форматах `rank + 1`); пустая выдача → `[]` |
| `ofCsv` | заголовок `rank,percent,path,title,score,snippet` | поля `path`, `title`, `snippet` берутся в кавычки (`"` удваиваются); переводы строк в снипете остаются внутри кавычек (допустимо по RFC 4180, но простые построчные парсеры сломаются); `score` — 4 знака |
| `ofHtml` | `<ol class="xapian-results">` со списком `<li>` | `path` и `title` экранируются; снипет — готовый HTML или экранированный текст с `<mark>` вокруг `hiTerms`; пустая выдача → пустой `<ol>` |
| `ofMarkdown` | заголовок третьего уровня `[N] заголовок` с процентом, строка `**Path:**`, цитата `>` | снипет сводится к одной строке; `hiTerms` оборачиваются в `**…**` |

Граничные случаи:

* `href` в `ofHtml` — это значение `path` после экранирования, но **не URL-кодирование и не проверка схемы**. Если в `path` попадут недоверенные URI (`javascript:...`, из `indexDocument`), страница станет уязвимой. Фильтруйте схемы на своей стороне.
* `ofHtml` и `hiTerms`: подсветка работает на экранированном тексте; при изменении длины строки после приведения регистра подсветка пропускается; частично пересекающиеся диапазоны — вторая часть отбрасывается.
* `ofMarkdown`: подстановка `replace(snip, t, "**" & t & "**")` регистрозависима и последовательна — если один терм содержит другой, получатся вложенные `****`. Заголовок и путь не экранируются: обратная кавычка в пути сломает `` `…` ``.
* Пустой `results` для `ofPlain`/`ofTable` даёт пустую строку (для `ofTable` — только шапка).

```nim
let (res, stats) = search(sw, "охрана труда")
echo formatResults(res, ofPlain)
```

Пример вывода `ofPlain`:

```
[1] /home/maria/docs/hse-plan.md (100%)
    …Правила охраны труда на строительной площадке…
---
[2] /home/maria/docs/протокол.md (74%)
    …обсуждались вопросы охраны труда…
---
```

### 16.2. `printResults`, `displayResults`

```nim
proc printResults*(results: seq[SearchResult], fmt: OutputFormat = ofTable)
proc displayResults*(results: seq[SearchResult], stats: SearchStats, hiTerms: seq[string] = @[])
```

* `printResults` — `echo formatResults(...)`.
* `displayResults` — сводка для терминала: `🔍 Найдено: ~N | Показано: K | Время: X.Xмс`, при наличии — строка `📝 Возможно, вы искали: "…"`, затем разделитель, результаты (`[номер] путь (процент%)` и снипет с ANSI-подсветкой `hiTerms`) и разделитель. Рассчитана на терминал с UTF-8 и поддержкой эмодзи.

```nim
let (res, st) = search(sw, "охрана труда")
displayResults(res, st, @["охран", "труд"])
```

### 16.3. Экспорт

```nim
proc exportResults*(results: seq[SearchResult], filePath: string, fmt: OutputFormat = ofJson)
proc saveReport*(results: seq[SearchResult], stats: SearchStats, filePath: string)
```

* `exportResults` записывает `formatResults` в файл (**перезаписывая**); ошибки ввода-вывода (`IOError`) не переводятся в `XapianCppError`.
* `saveReport` пишет JSON: объект `stats` (оценки, время, исправленный запрос, максимальный вес) и массив `results` в формате `ofJson`.

```nim
exportResults(res, "/tmp/results.csv", ofCsv)
saveReport(res, st, "/tmp/report.json")
```

### 16.4. `escapeHtml`

```nim
proc escapeHtml*(text: string): string
```

Экранирует `& < > "`; апостроф **не** экранируется. Подходит для текста и значений атрибутов в двойных кавычках.

---

## 17. Агрегация, сортировка и пагинация на стороне клиента

Все функции работают над **уже полученным** `seq[SearchResult]` (обычно одним окном выдачи).

```nim
proc groupByField*(results: seq[SearchResult], field: string): Table[string, seq[SearchResult]]
proc countByField*(results: seq[SearchResult], field: string): Table[string, int]
proc sortResults*(results: var seq[SearchResult], mode: SortMode)
proc filterByScore*(results: seq[SearchResult], minPercent: int = 0, minScore: float = 0.0): seq[SearchResult]
proc paginateResults*(results: seq[SearchResult], page: int, perPage: int): seq[SearchResult]
proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult]
proc topN*(results: seq[SearchResult], n: int): seq[SearchResult]
```

| Функция | Поведение и граничные случаи |
|---------|------------------------------|
| `groupByField` / `countByField` | поле: `"ext"`/`"type"` → `fileType`; `"lang"` → `lang`; `"modified"` → `yyyyMMdd` (первые 8 символов даты); любое другое → значение `r.metadata[field]` или `"unknown"` (поскольку `metadata` модулем не заполняется, это всегда `"unknown"`, если вы не заполнили её сами). Ключ — пустая строка, если у документа пустое значение |
| `sortResults` | локальная **устойчивая** сортировка окна: `smRelevance` — по `score` по убыванию; `smAlpha*` — по пути; `smDate*` — по `modified` (строки); `smSize*` — по `fileSize`; `smGeoProximity` — по `geoDistance` (при отсутствии гео все нули, порядок сохраняется) |
| `filterByScore` | оставляет результаты с `percent ≥ minPercent` и `score ≥ minScore`; при `wsBool` и других вырожденных схемах отсечёт всё, что ненулевое |
| `paginateResults` | страницы с **1**; `page < 1` трактуется как первая; выход за пределы → `@[]`; `perPage` должен быть > 0 |
| `deduplicateByPath` | оставляет первое вхождение каждого пути (полезно после объединения выдач) |
| `topN` | первые `n` (или все, если их меньше); `n` должен быть ≥ 0 |

Принципиальное отличие от серверной сортировки: `sortResults` не меняет, **какие** документы попали в окно. Если нужна сортировка по дате всей выборки, задавайте `sortMode` в `search`.

```nim
var (res, _) = search(sw, "протокол", limit = 100)
let byExt = countByField(res, "ext")
for ext, n in byExt:
  echo ext & ": " & $n

sortResults(res, smDateDesc)
let top = topN(deduplicateByPath(res), 10)
let page2 = paginateResults(res, 2, 20)
```

---

## 18. Утилиты и информация о базе

```nim
proc stemWord*(w: IndexWorker | SearchWorker, word: string): string
proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float, terms: int64]
proc printIndexStats*(w: IndexWorker)
proc getDatabaseInfo*(w: SearchWorker): tuple[docs: uint64, avgLen: float, totalLength: uint64, uuid: string, hasPositions: bool]
proc validateIndex*(w: IndexWorker | SearchWorker): bool
proc getSupportedExtensions*(): seq[string]
proc getStemLanguages*(): string
proc iterateMetadataKeys*(w: IndexWorker | SearchWorker, prefix: string = ""): seq[string]
proc iterateSynonymKeys*(w: SearchWorker, prefix: string = ""): seq[string]
proc getSynonyms*(w: SearchWorker, term: string): seq[string]
proc xapianVersion*(): string
proc xapianVersionTuple*(): tuple[major, minor, rev: int]
```

| Функция | Замечания |
|---------|-----------|
| `stemWord` | основа слова стеммером воркера; удобно проверить, как слово лежит в индексе: `stemWord(sw, "кошки")` → `кошк` |
| `getIndexStats` | `terms` считается **полным проходом по словарю** (O(N)) — дорого на больших базах; `docs` — через хэндл записи (для точного числа после удалений — `getDocCountFresh`) |
| `printIndexStats` | выводит документы, термы, среднюю и суммарную длину |
| `getDatabaseInfo` | `uuid` — `""` для in-memory; `hasPositions` — хранит ли база позиции (по базе в целом) |
| `validateIndex` | `true`, если документов больше нуля; это **не** проверка целостности (для неё — `checkIndex`) |
| `getSupportedExtensions` | расширения по умолчанию (без точки) |
| `getStemLanguages` | строка с языками, доступными в Xapian (разделитель задаёт Xapian) |
| `iterateMetadataKeys` | ключи пользовательских метаданных с префиксом |
| `iterateSynonymKeys`, `getSynonyms` | в базе без поддержки синонимов (in-memory) — пустые списки |
| `xapianVersion`, `xapianVersionTuple` | `"2.2.1"` и `(2, 2, 1)` |

```nim
echo "Xapian " & xapianVersion()
echo stemWord(sw, "строительство")
let info = getDatabaseInfo(sw)
echo "Документов: " & $info.docs & ", UUID: " & info.uuid
```

---

## 19. Рецепты

### 19.1. Служба: периодическая синхронизация + живой поиск

```nim
import docsWorker, os

const
  IndexDir = "/var/lib/myindex"
  DocsDir  = "/home/maria/docs"

let
  idx = newIndexWorker(IndexDir)
  sw  = newSearchWorker(IndexDir)

proc syncOnce() =
  if not dirExists(DocsDir):
    echo "Каталог недоступен, синхронизация пропущена"
    return
  let rep = indexDirectoryIncremental(idx, DocsDir)
  echo "+" & $rep.added & " ~" & $rep.updated & " -" & $rep.removed
  discard reopen(sw)                     # читатель подхватывает новую ревизию

proc ask(q: string) =
  try:
    let (res, st) = search(sw, q)
    displayResults(res, st)
  except XapianCppError:
    discard reopen(sw)                   # DatabaseModifiedError → одна повторная попытка
    let (res, st) = search(sw, q)
    displayResults(res, st)

syncOnce()
ask("охрана труда")
close(sw)
close(idx)
```

### 19.2. Смена языка стеммера

Основы хранятся в индексе, поэтому смена `stemLang` требует переиндексации:

```nim
var opts = defaultIndexOptions()
opts.stemLang = "french"
let idx = newIndexWorker("/var/lib/myindex", opts)
clearIndex(idx)                          # ВНИМАНИЕ: удаляет каталог базы целиком
discard indexDirectory(idx, "/home/maria/docs")
close(idx)
```

Читатели после этого открывайте с тем же языком: `newSearchWorker(path, "french")`.

### 19.3. Поиск по мере набора

```nim
proc suggest(sw: SearchWorker, typed: string): seq[SearchResult] =
  # Последнее слово — как префикс, слова до него — обязательные.
  let (res, _) = search(sw, typed, smFuzzy, limit = 10)
  result = res

echo autocomplete(sw, "охр", 8)          # варианты завершения слова (основы)
let r = suggest(sw, "правила охран")
```

### 19.4. Поиск только по заголовкам определённого типа

```nim
let (res, _) = search(sw, "title:протокол AND ext:md AND NOT черновик", smBoolean, sortMode = smDateDesc)
```

### 19.5. HTML-страница результатов

```nim
sw.opts.useNativeSnippet = true          # снипеты с <b>…</b>, уже экранированные
let (res, _) = search(sw, "охрана труда")
writeFile("/tmp/results.html",
          "<!doctype html><meta charset=\"utf-8\">" & formatResults(res, ofHtml))
```

Если путь может содержать недоверенные URI, предварительно отфильтруйте результаты (см. замечание к `ofHtml`).

### 19.6. Индексация без позиций для экономии места

```nim
var opts = defaultIndexOptions()
opts.indexPositions = false              # база меньше; фразы/NEAR/нативные снипеты недоступны
let idx = newIndexWorker("/var/lib/small-index", opts)
```

Помните: `smPhrase`, `smNear` и фразы в кавычках вернут **пустую выдачу** без ошибки.

### 19.7. Проверка идентичности документов

```nim
let p = "/home/maria/docs/a.txt"
echo pathHash(p)                         # F01BA8C8C4517CB4
echo findDocIdByPath(idx, p)             # 0, если не проиндексирован
```

---

## 20. Сводная таблица граничных случаев

| № | Ситуация | Результат |
|---|----------|-----------|
| 1 | Пустой/«беззнаковый» запрос (`""`, `"!!!"`) | пустая выдача, не ошибка |
| 2 | Висящий оператор в `smBoolean` | `XapianCppError` |
| 3 | `smPhrase`/`smNear` на базе без позиций | пустая выдача |
| 4 | Запрос в `smBoolean` с английскими `or/and/not` как словами | воспринимаются как операторы |
| 5 | `limit = 0` или отрицательный | заменяется на `maxResults` |
| 6 | `first` больше числа совпадений | пустой список, статистика заполнена |
| 7 | Разные написания пути (`a.txt`, `./a.txt`, абсолютный) | разные документы |
| 8 | Путь > 240 байт | индексируется, но `path:` не находит; `searchByPath` находит |
| 9 | Файл < 2 байт, бинарный, пустой | `indexFile` → `false` |
| 10 | Файл стал пустым после индексации | старый документ остаётся |
| 11 | `indexFile` на файле с «чужим» расширением | индексируется (список расширений не проверяется) |
| 12 | `indexDirectory` на несуществующем каталоге | `0`, без ошибки |
| 13 | `indexDirectoryIncremental` на недоступном каталоге при `removeMissing` | удаляются все документы префикса |
| 14 | `deleteByPathPrefix("")` | удаляет всё |
| 15 | `deleteByPathPrefix("/data")` | затрагивает и `/data2/...` |
| 16 | `clearIndex` | удаляется весь каталог базы |
| 17 | `newIndexWorker(":memory:")` | создаётся каталог `:memory:`; используйте `newInMemoryWorker` |
| 18 | Второй писатель на ту же базу | `XapianCppError` (блокировка) |
| 19 | Читатель отстал от писателя | `XapianCppError` → `reopen` и повтор |
| 20 | Язык стеммера поиска ≠ индексации | находится меньше; нужна переиндексация/правильный язык |
| 21 | Файл не в UTF-8 (cp1251) | декодируется (`fallbackCp1251`); KOI8-R/cp866 — мусор |
| 22 | UTF-16 без BOM | считается бинарным, пропускается |
| 23 | Нулевые байты после 8192-го байта | индексация обрывается на первом нуле |
| 24 | `&mdash;`, `&laquo;` в HTML | остаются буквально |
| 25 | Одиночный `<` в HTML/XML | съедает текст до ближайшего `>` |
| 26 | Короткие формы дат (`"2024"`, `"2024-05"`) | дополняются автоматически, верхняя граница включительна |
| 27 | `searchByExtension("")` | документы без расширения |
| 28 | `searchCombined` с пустым `textQuery` | не возвращает «всё по фильтрам» |
| 29 | `searchByGeo` с радиусом `0` | без ограничения радиуса (по документации Xapian) |
| 30 | `smGeoProximity` в `search` | молча = релевантность |
| 31 | Нативный снипет + `ofHtml` | HTML вставляется как есть, `hiTerms` игнорируются |
| 32 | `path` с URI-схемой `javascript:` в `ofHtml` | риск XSS: нужна фильтрация |
| 33 | `getDocument` на несуществующем id | `none` |
| 34 | `deleteDocumentById` на несуществующем id | `XapianCppError` |
| 35 | `getAllTerms` без префикса на большой базе | огромный результат |
| 36 | `autocomplete` с префиксом длиннее основы | пусто |
| 37 | Синонимы заданы, но поиск их «не видит» | режимы не включают `FLAG_SYNONYM` |
| 38 | `wsBool`/`wsCoord` и сортировка по релевантности | вырожденные оценки |
| 39 | Закрытый воркер | `XapianCppError` на любой операции |
| 40 | `close` на `asSearchWorker`-читателе | может закрыть общую базу |
| 41 | `compactIndex` без `noRenumber` | `docId` меняются |
| 42 | Смена часового пояса/перевод часов | инкрементальная индексация переиндексирует файлы |
| 43 | Две правки файла в одну секунду без смены размера | не замечается инкрементальной индексацией |
| 44 | Одно слово в `smPhrase`/`smNear` | как `smExact` |
| 45 | Стоп-слова в запросе `smExact` | обязательны (не отбрасываются) |
| 46 | Английские слова при русском стеммере | не стеммируются |
| 47 | Слово за пределами первых 64 КиБ файла | находится, но не отображается в снипете |
| 48 | `ofJson.rank` | с нуля (в остальных форматах `rank + 1`) |
| 49 | `queryTimeMs` | процессорное время `getMSet` |
| 50 | `chunkSize`, `sortSlot` | не используются |

---

## 21. Наблюдения о коде (для сопровождающего)

Раздел не относится к API, а фиксирует то, что обнаруживается при внимательном чтении и пригодится при доработке.

### 21.1. Неиспользуемые элементы

* `IndexOptions.chunkSize`, параметр `sortSlot` в `searchQuery`, поля `IndexWorker.sortMode` и `IndexWorker.qparser` (у `IndexWorker` парсер строится заново на каждый запрос) — в логике не участвуют.
* `PREFIX_TYPE` не индексируется; `type:` — синоним `ext:`.
* `SearchResult.metadata` никогда не заполняется модулем (используется только `groupByField`/`countByField` как запасной вариант).
* `setupQueryParserW` (парсер без привязки к базе) нужен только для `IndexWorker.qparser`.

### 21.2. Расхождения в применении `opts`

* `opts.weightScheme` учитывают `search`, `searchWithExpansion`, `searchByGeo`; не учитывают `searchByField`, `searchByLang`, `searchByExtension`, `searchByDateRange`, `searchBySize`, `searchCombined`, `searchByPath` (всегда `wsBM25`), а также `getMSetTermInfo`.
* Нативные снипеты включаются по `opts` только в `search`, `searchWithExpansion`, `searchByGeo`.

### 21.3. Функциональные пробелы

* Синонимы и исправление орфографии не влияют на сам запрос: нужны флаги `FLAG_SYNONYM`/`FLAG_AUTO_SYNONYMS` (синонимы) и применение `correctedQuery` в вызывающем коде.
* `searchCombined` при пустом `textQuery` не работает как «только фильтры».
* `indexFile` не удаляет устаревший документ, если файл стал непригоден для индексации.
* `smGeoProximity` в `search` недостижим без `geoKeyMaker`.
* `ofHtml`: нет проверки URI-схемы в `href`; `ofMarkdown`: нет экранирования.
* `deleteByPathPrefix`: нет защиты от пустого префикса и от пересечения границ каталогов.
* `indexDirectoryIncremental`: нет защиты от массового удаления при недоступном каталоге.
* Исключения конструкторов запросов не переводятся в `XapianCppError`.
* `stripMarkup`: простой разбор тегов (одиночный `<`, `>` в атрибутах, CDATA).

### 21.4. Идеи улучшений

1. Нормализовать путь (`absolutePath` + `normalizedPath`) в одном месте перед вычислением хэша.
2. Добавить параметр `first`/`sortMode`/`scheme` в `searchBy*` или построить их на общем `searchQueryEx`.
3. Включить `FLAG_SYNONYM` в режимах `smBoolean`/`smFuzzy` по опции.
4. Блокировка «массового удаления»: порог доли удаляемых документов в `indexDirectoryIncremental`.
5. Явная проверка `w.closed` в публичных процедурах с понятным сообщением об ошибке.

---

## 22. Алфавитный указатель API

| Имя | Раздел |
|-----|--------|
| `addGeoValue` | 14.1 |
| `addQueryFields (внутр.)` | 4.2 |
| `addSpelling` | 9.7 |
| `addSynonym` | 9.7 |
| `analyzeText (внутр.)` | 10.1 |
| `andNotQuery` | 10.3 |
| `andQuery` | 10.3 |
| `asSearchWorker` | 7.3 |
| `autocomplete` | 13.3 |
| `buildDateRangeQuery` | 10.3 |
| `buildExtensionQuery` | 10.3 |
| `buildFieldQuery` | 10.3 |
| `buildSizeRangeQuery` | 10.3 |
| `buildValueGeQuery` | 10.3 |
| `buildValueLeQuery` | 10.3 |
| `buildValueRangeQuery` | 10.3 |
| `checkIndex` | 9.6 |
| `clearIndex` | 9.6 |
| `clearSynonyms` | 9.7 |
| `close` | 7.2 |
| `commitIndex` | 9.6 |
| `compactIndex` | 9.6 |
| `countByField` | 17 |
| `cp1251ToUtf8` | 8.3 |
| `decodeEntities` | 8.4 |
| `decodeText` | 8.3 |
| `deduplicateByPath` | 17 |
| `defaultIndexOptions` | 5.5, 7.1 |
| `deleteByPathPrefix` | 9.5 |
| `deleteDocument` | 9.5 |
| `deleteDocumentById` | 9.5 |
| `displayResults` | 16.2 |
| `escapeHtml` | 16.4 |
| `expandQuery` | 13.4 |
| `exportResults` | 16.3 |
| `extractText` | 8.5 |
| `filterByExtension` | 8.1 |
| `filterByScore` | 17 |
| `filterQuery` | 10.3 |
| `findDocIdByPath` | 9.5 |
| `formatResults` | 16.1 |
| `generateSnippet` | 15.1 |
| `getAllTerms` | 13.2 |
| `getAverageLength` | 7.7 |
| `getDatabaseInfo` | 18 |
| `getDocCount` | 7.7 |
| `getDocCountFresh` | 9.6 |
| `getDocument` | 13.1 |
| `getDocumentByPath` | 13.1 |
| `getDocumentData` | 13.1 |
| `getDocumentLength` | 13.2 |
| `getDocumentTerms` | 13.2 |
| `getDocumentUniqueTermCount` | 13.2 |
| `getIndexedPaths` | 9.5 |
| `getIndexStats` | 18 |
| `getLastDocId` | 7.7 |
| `getMatchingTerms` | 13.4 |
| `getMetadata` | 7.7 |
| `getMSetTermInfo` | 13.4 |
| `getSpellingSuggestion` | 7.7 |
| `getStemLanguages` | 18 |
| `getSupportedExtensions` | 18 |
| `getSynonyms` | 18 |
| `getTermFreq` | 7.7 |
| `groupByField` | 17 |
| `hash64` | 4.3 |
| `highlightTerms` | 15.3 |
| `indexDirectory` | 9.3 |
| `indexDirectoryIncremental` | 9.4 |
| `indexDirectoryProgress` | 9.3 |
| `indexDocument` | 9.1 |
| `indexDocumentWithGeo` | 14.1 |
| `indexFile` | 9.2 |
| `IndexOptions` | 5.5 |
| `indexStrings` | 9.3 |
| `IndexWorker` | 5.8 |
| `isOpen` | 7.2 |
| `iterateMetadataKeys` | 18 |
| `iterateSynonymKeys` | 18 |
| `newIndexWorker` | 7.1 |
| `newInMemoryWorker` | 7.1 |
| `newSearchWorker` | 7.1 |
| `newStemSafe` | 7.1 |
| `orQuery` | 10.3 |
| `OutputFormat` | 5.3 |
| `paginateResults` | 17 |
| `parseQueryString` | 10.3 |
| `pathHash` | 4.3 |
| `printIndexStats` | 18 |
| `printResults` | 16.2 |
| `removeSpelling` | 9.7 |
| `removeSynonym` | 9.7 |
| `reopen` | 7.3 |
| `saveReport` | 16.3 |
| `scanFiles` | 8.2 |
| `search` | 11.2 |
| `searchByDateRange` | 12.5 |
| `searchByExtension` | 12.4 |
| `searchByField` | 12.1 |
| `searchByGeo` | 14.2 |
| `searchByLang` | 12.3 |
| `searchByPath` | 12.2 |
| `searchBySize` | 12.5 |
| `searchCombined` | 12.6 |
| `SearchMode` | 5.1 |
| `searchQuery` | 11.1 |
| `SearchResult` | 5.6 |
| `SearchStats` | 5.7 |
| `searchWithExpansion` | 13.4 |
| `SearchWorker` | 5.8 |
| `setMetadata` | 7.7 |
| `shouldSkip` | 8.1 |
| `shouldSkipDir` | 8.1 |
| `SLOT_* / PREFIX_* (константы)` | 4.1, 4.2 |
| `SortMode` | 5.2 |
| `sortResults` | 17 |
| `stemWord` | 18 |
| `stripMarkup (внутр.)` | 8.4 |
| `SyncReport` | 5.8 |
| `termExists` | 7.7 |
| `topN` | 17 |
| `translateXapian (шаблон)` | 6.1 |
| `truncate` | 15.4 |
| `utf16ToUtf8` | 8.3 |
| `validateIndex` | 18 |
| `WeightScheme` | 5.4 |
| `XapianCppError` | 6.1 |
| `xapianVersion` | 18 |
| `xapianVersionTuple` | 18 |

---

*Конец справочника.*
