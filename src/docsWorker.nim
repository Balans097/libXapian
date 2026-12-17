# docsWorker.nim
# Высокоуровневый API для индексации и поиска через Xapian (2.x) поверх libXapian.nim.
#
# Компиляция: nim cpp -d:release main.nim
# (флаг -lxapian передаётся автоматически через libXapian.nim)
#
# СЛОТЫ ЗНАЧЕНИЙ:
#   SLOT_PATH  = 0   путь / URI
#   SLOT_MTIME = 1   mtime в формате "yyyyMMddHHmmss"
#   SLOT_SIZE  = 2   размер файла (sortable-encoded double)
#   SLOT_TITLE = 3   заголовок
#   SLOT_LANG  = 4   язык (ISO)
#   SLOT_TYPE  = 5   расширение / MIME-тип
#
# БУЛЕВЫ ПРЕФИКСЫ ТЕРМИНОВ:
#   "P"  путь    "E"  расширение    "L"  язык
#   "T"  тип     "H"  хэш           "S"  заголовок (Subject, как в Omega)
#
# ПОЛЯ ЗАПРОСА (smBoolean):  title:  path:  ext:  type:  lang:
#   ext:txt и ext:.txt эквивалентны; type: — синоним ext:.
#   path: ищет по точному пути (для путей до 240 байт, проиндексированных
#   этой версией); для префикса пути используйте searchByPath().



import strutils except splitWhitespace, toLower
import os, tables, sequtils, times, json, algorithm, terminal, options, strformat, sets, unicode
import libXapian



# =============================================================================
# ПЕРЕВОД ИСКЛЮЧЕНИЙ Xapian → Nim
#
# libXapian.nim объявляет иерархию Xapian::Error как импортированные C++ типы,
# поэтому исключения Xapian ловятся напрямую (`except XapianError`) — прежний
# мост на {.emit.} (try/catch в C++ + флаг в thread_local) больше не нужен.
#
# Публичный API по-прежнему бросает XapianCppError (CatchableError), чтобы
# вызывающему коду хватало обычного `except CatchableError` / `except
# XapianCppError`. Перевод делает шаблон translateXapian.
# =============================================================================
type
  XapianCppError* = object of CatchableError
    ## Ошибка Xapian, переведённая в обычное Nim-исключение.
    ## Сообщение — Xapian::Error::get_description() (тип + текст).

template translateXapian(body: untyped) =
  ## Выполняет body; Xapian::Error превращает в XapianCppError.
  try:
    body
  except XapianError as xapErr:
    raise newException(XapianCppError, $getDescription(xapErr))

# =============================================================================
# КОНСТАНТЫ СЛОТОВ
# =============================================================================
const
  SLOT_PATH*  = XapianSlot(0)
  SLOT_MTIME* = XapianSlot(1)
  SLOT_SIZE*  = XapianSlot(2)
  SLOT_TITLE* = XapianSlot(3)
  SLOT_LANG*  = XapianSlot(4)
  SLOT_TYPE*  = XapianSlot(5)
  SLOT_GEO*   = XapianSlot(6)
    ## Слот для хранения сериализованного LatLongCoords.
    ## Заполняется через addGeoValue(); используется searchByGeo().

const
  PREFIX_PATH*  = "P"
  PREFIX_EXT*   = "E"
  PREFIX_LANG*  = "L"
  PREFIX_TYPE*  = "T"
  PREFIX_HASH*  = "H"
  PREFIX_TITLE* = "S"

# =============================================================================
# ПУБЛИЧНЫЕ ТИПЫ
# =============================================================================
type
  SearchMode* = enum
    smExact      ## Точное совпадение слов
    smPhrase     ## Поиск фразы (слова подряд)
    smBoolean    ## Булев синтаксис AND/OR/NOT/+/-
    smFuzzy      ## Частичное / wildcard
    smNear       ## Слова рядом

  SortMode* = enum
    smRelevance   ## По убыванию веса (по умолчанию)
    smDateAsc     ## По дате, сначала старые
    smDateDesc    ## По дате, сначала новые
    smSizeAsc     ## По размеру, сначала маленькие
    smSizeDesc    ## По размеру, сначала большие
    smAlphaAsc    ## Путь A→Z
    smAlphaDesc   ## Путь Z→A
    smGeoProximity ## По расстоянию от заданной точки (требует KeyMaker)

  OutputFormat* = enum
    ofTable     ## Таблица для терминала
    ofJson      ## JSON
    ofCsv       ## CSV
    ofHtml      ## HTML-список
    ofMarkdown  ## Markdown
    ofPlain     ## Простой текст

  WeightScheme* = enum
    wsBM25      ## BM25 (рекомендуется по умолчанию)
    wsBM25Plus  ## BM25+ (лучше для длинных документов)
    wsTfIdf     ## TF-IDF
    wsBool      ## Булев (без взвешивания)
    wsTrad      ## Традиционный Okapi
    wsDLH       ## DLH
    wsDPH       ## DPH
    wsCoord     ## Координационное соответствие (число совпавших термов)
    wsDice      ## Коэффициент Дайса
    wsInL2      ## InL2 (DFR)
    wsPL2       ## PL2 (DFR)
    wsLMDirichlet ## Языковая модель со сглаживанием Дирихле

  IndexOptions* = object
    stemLang*:         string
    maxResults*:       int
    chunkSize*:        int
    ignoreHidden*:     bool
    followSymlinks*:   bool
    extensions*:       seq[string]
    ignoreDirs*:       seq[string]
    minFileSize*:      int64
    maxFileSize*:      int64
    weightScheme*:     WeightScheme
    indexPositions*:   bool
    useNativeSnippet*: bool
      ## Если true — использовать MSet::snippet() вместо ручного generateSnippet().
      ## Требует indexPositions = true; даёт более точные снипеты с подсветкой.
    snippetLength*:    int
      ## Максимальная длина снипета в байтах при useNativeSnippet = true (по умолчанию 300).
    fallbackCp1251*:   bool
      ## Если файл не является корректным UTF-8 — считать его windows-1251.

  SearchResult* = object
    docId*:         uint64
    path*:          string
    title*:         string
    snippet*:       string
    score*:         float
    percent*:       int
    rank*:          uint64
    fileSize*:      int64
    modified*:      string
    lang*:          string
    fileType*:      string
    metadata*:      Table[string, string]
    matchingTerms*: seq[string]
      ## Список совпавших термов запроса (заполняется при collectResults с withTerms=true).
    snippetIsHtml*: bool
      ## true — snippet получен из MSet::snippet() и уже содержит HTML-разметку
      ## (экранированный текст и теги <b>).
    geoDistance*:   float
      ## Расстояние в метрах от точки запроса (заполняется searchByGeo).

  SearchStats* = object
    totalLower*:     uint64
    totalEstimated*: uint64
    totalUpper*:     uint64
    returnedCount*:  int
    queryTimeMs*:    float
    correctedQuery*: string
    maxWeight*:      float

  IndexWorker* = ref object
    ## Индексация + поиск. Использует WritableDatabase.
    dbPath*:   string
    db*:       XapianWritableDatabase
    opts*:     IndexOptions
    stem*:     XapianStem
    tgen*:     XapianTermGenerator
    qparser*:  XapianQueryParser
    sortMode*: SortMode
    closed*:   bool

  SearchWorker* = ref object
    ## Только чтение; можно открывать несколько параллельно.
    dbPath*:  string
    db*:      XapianDatabase
    opts*:    IndexOptions
    stem*:    XapianStem
    qparser*: XapianQueryParser
    closed*:  bool

type
  DocMeta = object
    path, title, mtime, lang, fileType, hash: string
    size: int64

# =============================================================================
# 64-БИТНЫЙ ХЭШ ПУТИ
#
# Терм PREFIX_HASH & pathHash(path) однозначно определяет документ в
# replaceDocument / deleteDocument, поэтому коллизия двух разных путей
# привела бы к тому, что один документ молча затирает другой. Прежняя схема
# оставляла 31 значащий бит (hash(path) and 0x7FFFFFFF): при ~65 тыс.
# документов вероятность хотя бы одной коллизии уже около 63 %.
#
# Здесь FNV-1a на 64 бита: 2^64 значений (при миллионе документов вероятность
# коллизии порядка 3e-8), а результат не зависит от версии Nim, платформы и
# разрядности int — в отличие от hash() из std/hashes, чьё значение нельзя
# сохранять на диск.
# =============================================================================
const
  FNV64_OFFSET = 0xCBF29CE484222325'u64
  FNV64_PRIME  = 0x00000100000001B3'u64
  HASH_HEX_LEN = 16
    ## Длина hex-представления 64-битного хэша (терм = 1 + 16 байт, лимит Xapian 245).

proc hash64*(text: string): uint64 =
  ## Стабильный 64-битный хэш FNV-1a по байтам строки.
  result = FNV64_OFFSET
  for ch in text:
    result = (result xor uint64(ord(ch))) * FNV64_PRIME

proc pathHash*(path: string): string =
  ## 16 hex-символов хэша пути — ASCII-безопасно при любых символах в пути.
  toHex(hash64(path), HASH_HEX_LEN)

# =============================================================================
# 0. ЗНАЧЕНИЯ ПО УМОЛЧАНИЮ
# =============================================================================
proc defaultIndexOptions*(): IndexOptions =
  IndexOptions(
    stemLang:         "russian",
    maxResults:       50,
    chunkSize:        65_536,
    ignoreHidden:     true,
    followSymlinks:   false,
    weightScheme:     wsBM25,
    indexPositions:   true,
    useNativeSnippet: false,
    snippetLength:    300,
    minFileSize:    1,
    maxFileSize:    0,
    fallbackCp1251: true,
    extensions: @[
      "txt", "md", "rst", "org",
      "html", "htm", "xml",
      "json", "yaml", "yml", "toml",
      "csv", "tsv",
      "nim", "py", "js", "ts", "go", "rs", "c", "cpp", "h", "hpp",
      "java", "kt", "cs", "rb", "php", "swift", "lua",
      "sh", "bash", "zsh", "fish",
      "sql", "r"
    ],
    ignoreDirs: @[
      ".git", ".hg", ".svn",
      "node_modules", ".venv", "venv", "__pycache__",
      ".idea", ".vscode", "build", "dist", "_build"
    ]
  )

# Forward-declaration
proc generateSnippet*(content: string, query: string = "",
                      maxLen: int = 200): string

# =============================================================================
# 1. ИНИЦИАЛИЗАЦИЯ
# =============================================================================

proc newStemSafe*(lang: string): XapianStem =
  ## Стеммер по имени языка. "" и "none" — без стемминга. Неизвестный язык
  ## превращается в XapianCppError (а не в аварийное завершение процесса).
  translateXapian:
    if len(lang) == 0 or toLowerAscii(lang) == "none":
      result = newStem()
    else:
      result = newStem(cstring(lang))

proc addQueryFields(qp: var XapianQueryParser) =
  addBooleanPrefix(qp, "path", cstring(PREFIX_PATH))
  addBooleanPrefix(qp, "ext",  cstring(PREFIX_EXT))
  addBooleanPrefix(qp, "lang", cstring(PREFIX_LANG))
  # Отдельный терм PREFIX_TYPE никогда не индексировался: расширение лежит
  # в PREFIX_EXT, поэтому type: — его синоним (раньше type: ничего не находил).
  addBooleanPrefix(qp, "type", cstring(PREFIX_EXT))
  addPrefix(qp, "title", cstring(PREFIX_TITLE))

proc setupQueryParser(qp: var XapianQueryParser, db: XapianDatabase,
                      stem: XapianStem) =
  setDatabase(qp, db)
  setStemmer(qp, stem)
  setStemStrategy(qp, STEM_ALL)  # STEM_SOME применяет стемминг только к
                                  # lowercase-латинице; для кириллицы нужен STEM_ALL
  setDefaultOp(qp, QUERY_OP_AND)
  addQueryFields(qp)

proc setupQueryParserW(qp: var XapianQueryParser,
                       stem: XapianStem) =
  setStemmer(qp, stem)
  setStemStrategy(qp, STEM_ALL)
  setDefaultOp(qp, QUERY_OP_AND)
  addQueryFields(qp)

proc setupTermGenerator(w: IndexWorker) =
  setStemmer(w.tgen, w.stem)
  setStemStrategy(w.tgen, STEM_ALL)  # STEM_ALL для корректной индексации кириллицы
  setDatabase(w.tgen, w.db)
  # Словарь для исправления опечаток. In-memory бэкенд его не поддерживает
  # (Xapian бросает UnimplementedError на первом же index_text).
  if w.dbPath != ":memory:":
    setFlags(w.tgen, TERMGEN_SPELLING)

proc newIndexWorker*(path: string,
                     opts: IndexOptions = defaultIndexOptions()): IndexWorker =
  result = IndexWorker(dbPath: path, opts: opts)
  result.stem    = newStemSafe(opts.stemLang)
  translateXapian:
    result.db      = newWritableDatabase(cstring(path), DB_CREATE_OR_OPEN)
    result.tgen    = newTermGenerator()
    result.qparser = newQueryParser()
    setupTermGenerator(result)
    setupQueryParserW(result.qparser, result.stem)

proc newSearchWorker*(path: string,
                      stemLang: string = "russian"): SearchWorker =
  result = SearchWorker(dbPath: path)
  result.opts = defaultIndexOptions()
  result.opts.stemLang = stemLang
  result.stem = newStemSafe(stemLang)
  translateXapian:
    result.db      = newDatabase(cstring(path))
    result.qparser = newQueryParser()
    setupQueryParser(result.qparser, result.db, result.stem)

proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker =
  ## In-memory база — для тестов и временных задач.
  result = IndexWorker(dbPath: ":memory:", opts: opts)
  result.stem = newStemSafe(opts.stemLang)
  translateXapian:
    result.db      = newInMemoryDatabase()
    result.tgen    = newTermGenerator()
    result.qparser = newQueryParser()
    setupTermGenerator(result)
    setupQueryParserW(result.qparser, result.stem)

proc isOpen*(w: IndexWorker): bool = not w.closed
proc isOpen*(w: SearchWorker): bool = not w.closed

proc close*(w: IndexWorker) =
  ## Фиксирует изменения и закрывает базу. Повторный вызов безопасен.
  if w.closed: return
  translateXapian:
    commit(w.db)
    close(w.db)
  w.closed = true

proc asSearchWorker*(w: IndexWorker): SearchWorker =
  ## SearchWorker поверх базы IndexWorker (общий хэндл, ничего не копируется
  ## на диск). Нужен для in-memory баз и для поиска по свежим данным:
  ## XapianWritableDatabase наследует XapianDatabase, а запросы к нему
  ## видят и незакоммиченные изменения.
  result = SearchWorker(dbPath: w.dbPath, opts: w.opts, stem: w.stem)
  translateXapian:
    result.db      = XapianDatabase(w.db)
    result.qparser = newQueryParser()
    setupQueryParser(result.qparser, result.db, result.stem)

proc close*(w: SearchWorker) =
  if w.closed: return
  translateXapian:
    close(w.db)
  w.closed = true

proc reopen*(w: SearchWorker): bool =
  ## Подхватывает изменения, сделанные в базе другим процессом.
  ## Возвращает true, если появилась новая ревизия.
  translateXapian:
    result = reopen(w.db)

proc getDocCount*(w: IndexWorker): uint64 =
  translateXapian:
    result = uint64(getDoccount(w.db))
proc getDocCount*(w: SearchWorker): uint64 =
  translateXapian:
    result = uint64(getDoccount(w.db))
proc getAverageLength*(w: SearchWorker): float =
  translateXapian:
    result = getAvlength(w.db)
proc getAverageLength*(w: IndexWorker): float =
  translateXapian:
    result = getAvlength(w.db)
proc getLastDocId*(w: IndexWorker): uint64 =
  translateXapian:
    result = uint64(getLastdocid(w.db))
proc getLastDocId*(w: SearchWorker): uint64 =
  translateXapian:
    result = uint64(getLastdocid(w.db))

proc getMetadata*(w: IndexWorker, key: string): string =
  translateXapian:
    result = $getMetadata(w.db, cstring(key))
proc getMetadata*(w: SearchWorker, key: string): string =
  translateXapian:
    result = $getMetadata(w.db, cstring(key))
proc setMetadata*(w: IndexWorker, key: string, value: string) =
  translateXapian:
    setMetadata(w.db, cstring(key), cstring(value))

proc termExists*(w: SearchWorker, term: string): bool =
  translateXapian:
    result = termExists(w.db, cstring(term))
proc getTermFreq*(w: SearchWorker, term: string): uint64 =
  translateXapian:
    result = uint64(getTermfreq(w.db, cstring(term)))

proc getSpellingSuggestion*(w: SearchWorker, word: string): string =
  ## Исправление орфографии (Database::get_spelling_suggestion).
  ## Для in-memory баз и баз без словаря возвращает "".
  try:
    result = $getSpellingSuggestion(w.db, cstring(word))
  except XapianError:
    result = ""

# =============================================================================
# 1б. ТОКЕНИЗАЦИЯ ЗАПРОСОВ И ИСПРАВЛЕНИЕ ОПЕЧАТОК
# =============================================================================

proc analyzeText(stem: XapianStem, text: string): seq[string] =
  ## Разбирает text тем же TermGenerator-ом, каким индексируется документ
  ## (границы слов, регистр, стемминг STEM_ALL), и возвращает термы в порядке
  ## позиций. Прежняя реализация делила строку по пробелам: «кошки, собаки»
  ## превращалось в термы «кошки,» и «собаки», которых нет в индексе.
  result = @[]
  if len(text) == 0: return
  translateXapian:
    var
      doc = newDocument()
      tg  = newTermGenerator()
      st  = stem
      pairs: seq[(int, string)] = @[]
    setStemmer(tg, st)
    setStemStrategy(tg, STEM_ALL)
    setDocument(tg, doc)
    indexText(tg, cstring(text))
    var ti = termlistBegin(doc)
    let te = termlistEnd(doc)
    while ti != te:
      let term = $getTerm(ti)
      var pi = poslistBegin(ti)
      let pe = poslistEnd(ti)
      while pi != pe:
        add(pairs, (int(getPosition(pi)), term))
        inc(pi)
      inc(ti)
    sort(pairs)
    for (_, term) in pairs:
      add(result, term)

const
  QUERY_OPERATOR_WORDS = ["and", "or", "not", "xor", "near", "adj"]

proc plainQueryWords(raw: string): seq[string] =
  ## Слова запроса без операторов, префиксов полей (title:, ext: ...) и
  ## служебных символов — для подсветки и выбора фрагмента снипета.
  result = @[]
  for tok in splitWhitespace(raw):
    var t = strip(tok, chars = {'+', '-', '(', ')', '"', '\''})
    let colon = rfind(t, ':')
    if colon >= 0: t = t[colon + 1 .. ^1]
    if len(t) == 0 or toLowerAscii(t) in QUERY_OPERATOR_WORDS: continue
    add(result, t)

proc snippetTerms(stem: XapianStem, raw: string): string =
  ## Основы слов запроса через пробел. Основа русского слова обычно является
  ## префиксом любой его формы, поэтому по ней можно искать в тексте.
  let words = analyzeText(stem, join(plainQueryWords(raw), " "))
  join(words, " ")

proc wordsOf(text: string): seq[string] =
  ## Слова текста (последовательности символов-«букв» Unicode) в нижнем регистре.
  result = @[]
  var cur = ""
  for r in runes(text):
    if unicodeIsWordchar(cuint(ord(r))):
      add(cur, toUTF8(r))
    elif len(cur) > 0:
      add(result, toLower(cur))
      cur = ""
  if len(cur) > 0: add(result, toLower(cur))

proc correctQuery(db: XapianDatabase, text: string): string =
  ## Исправляет каждое слово запроса по словарю базы. Возвращает "" если
  ## исправлять нечего (или база не умеет подсказывать орфографию).
  result = ""
  var
    changed = false
    parts: seq[string] = @[]
  try:
    for word in wordsOf(text):
      let sug = $getSpellingSuggestion(db, cstring(word))
      if len(sug) > 0 and sug != word:
        add(parts, sug)
        changed = true
      else:
        add(parts, word)
  except XapianError:
    return ""
  if changed: result = join(parts, " ")

# =============================================================================
# 2. ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ — ФАЙЛЫ
# =============================================================================

proc getFileDocMeta(filePath: string): DocMeta =
  result.path     = filePath
  result.fileType = toLowerAscii(splitFile(filePath).ext)
  result.title    = splitFile(filePath).name
  # Хэш считается всегда, до обращения к диску: раньше при ошибке
  # getFileInfo все такие файлы получали один и тот же хэш \"00000000\" и
  # затирали друг друга в replaceDocument.
  result.hash     = pathHash(filePath)
  try:
    let info    = getFileInfo(filePath)
    result.size  = info.size
    result.mtime = format(info.lastWriteTime, "yyyyMMddHHmmss")
  except CatchableError:
    result.mtime = "00000000000000"

proc shouldSkip*(filePath: string, opts: IndexOptions): bool =
  ## Фильтр по имени файла и размеру. Каталоги (ignoreDirs, скрытые) отсекает
  ## обход в scanFiles через shouldSkipDir. Раньше здесь проверялись ВСЕ
  ## компоненты абсолютного пути, и любой корень вида /home/u/build/src
  ## (или /tmp/dist/...) приводил к пропуску всех файлов.
  let name = splitFile(filePath).name
  if opts.ignoreHidden and startsWith(name, "."): return true
  if opts.minFileSize > 0 or opts.maxFileSize > 0:
    try:
      let sz = getFileSize(filePath)
      if opts.minFileSize > 0 and sz < opts.minFileSize: return true
      if opts.maxFileSize > 0 and sz > opts.maxFileSize: return true
    except CatchableError: discard
  return false

proc shouldSkipDir*(dirPath: string, opts: IndexOptions): bool =
  ## Каталог пропускается целиком: скрытый или входит в ignoreDirs.
  ## Размерные фильтры к каталогам не применяются.
  let name = splitFile(dirPath).name & splitFile(dirPath).ext
  if opts.ignoreHidden and startsWith(name, "."): return true
  return name in opts.ignoreDirs

proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string] =
  if len(exts) == 0: return files
  let allowed = mapIt(exts, "." & toLowerAscii(strip(it, chars = {'.'})))
  filterIt(files, toLowerAscii(splitFile(it).ext) in allowed)

proc scanFilesImpl(path: string, recursive: bool, opts: IndexOptions,
                   visited: var HashSet[string]): seq[string] =
  result = @[]
  var real = path
  try: real = expandFilename(path)
  except CatchableError: discard
  # Защита от циклов символических ссылок.
  if containsOrIncl(visited, real): return
  for entry in walkDir(path, relative = false):
    case entry.kind
    of pcDir:
      if recursive and not shouldSkipDir(entry.path, opts):
        add(result, scanFilesImpl(entry.path, true, opts, visited))
    of pcFile:
      if not shouldSkip(entry.path, opts): add(result, entry.path)
    of pcLinkToFile:
      if opts.followSymlinks and not shouldSkip(entry.path, opts):
        add(result, entry.path)
    of pcLinkToDir:
      # expandSymlink возвращает цель относительно каталога ссылки, а не
      # текущего: для обхода нужен полный путь — expandFilename.
      if opts.followSymlinks and recursive and not shouldSkipDir(entry.path, opts):
        var target = entry.path
        try: target = expandFilename(entry.path)
        except CatchableError: continue
        add(result, scanFilesImpl(target, true, opts, visited))

proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string] =
  result = @[]
  if fileExists(path): return @[path]
  if not dirExists(path): return result
  var visited = initHashSet[string]()
  result = scanFilesImpl(path, recursive, opts, visited)

proc hasAt(s, sub: string, i: int): bool =
  ## true, если sub встречается в s ровно с позиции i.
  if i < 0 or i + len(sub) > len(s): return false
  for k in 0 ..< len(sub):
    if s[i + k] != sub[k]: return false
  return true

# --- Декодирование содержимого ------------------------------------------------

const
  CP1251_HIGH: array[64, int] = [
    # 0x80..0xBF; 0 — символ без представления (заменяется пробелом)
    0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021,
    0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F,
    0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
    0,      0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F,
    0x0020, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7,
    0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x0020, 0x00AE, 0x0407,
    0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
    0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457]

proc cp1251ToUtf8*(raw: string): string =
  ## windows-1251 → UTF-8 без зависимости от iconv.
  result = newStringOfCap(len(raw) * 2)
  for ch in raw:
    let b = ord(ch)
    if b < 0x80: add(result, ch)
    elif b >= 0xC0: add(result, toUTF8(Rune(0x0410 + b - 0xC0)))
    else:
      let cp = CP1251_HIGH[b - 0x80]
      add(result, if cp == 0: " " else: toUTF8(Rune(cp)))

proc utf16ToUtf8*(raw: string, bigEndian: bool): string =
  ## UTF-16 (без BOM) → UTF-8, включая суррогатные пары.
  result = newStringOfCap(len(raw))
  var i = 0
  proc unit(i: int): int =
    if bigEndian: (ord(raw[i]) shl 8) or ord(raw[i + 1])
    else:         (ord(raw[i + 1]) shl 8) or ord(raw[i])
  while i + 1 < len(raw):
    var cp = unit(i)
    inc i, 2
    if cp >= 0xD800 and cp < 0xDC00 and i + 1 < len(raw):
      let lo = unit(i)
      if lo >= 0xDC00 and lo < 0xE000:
        cp = 0x10000 + ((cp - 0xD800) shl 10) + (lo - 0xDC00)
        inc i, 2
    if cp != 0xFEFF: add(result, toUTF8(Rune(cp)))

proc decodeText*(raw: string, fallbackCp1251: bool = true): string =
  ## Приводит содержимое файла к UTF-8: снимает BOM, декодирует UTF-16,
  ## windows-1251 (если не UTF-8 и fallbackCp1251). Бинарные данные (нулевые
  ## байты в начале) дают "" — cstring-API Xapian обрезал бы их на первом \0.
  if len(raw) >= 2 and raw[0] == '\xFF' and raw[1] == '\xFE':
    return utf16ToUtf8(raw[2 .. ^1], false)
  if len(raw) >= 2 and raw[0] == '\xFE' and raw[1] == '\xFF':
    return utf16ToUtf8(raw[2 .. ^1], true)
  var text = raw
  if len(text) >= 3 and text[0] == '\xEF' and text[1] == '\xBB' and text[2] == '\xBF':
    text = text[3 .. ^1]
  if find(text, '\0', 0, min(len(text), 8192) - 1) >= 0: return ""
  if fallbackCp1251 and validateUtf8(text) >= 0:
    return cp1251ToUtf8(text)
  text

# --- HTML / JSON ------------------------------------------------------------------

proc decodeEntities*(text: string): string =
  ## Базовые HTML-сущности: &amp; &lt; &gt; &quot; &apos; &nbsp; &#N; &#xH;
  result = newStringOfCap(len(text))
  var i = 0
  while i < len(text):
    if text[i] == '&':
      let semi = find(text, ';', i + 1, min(len(text) - 1, i + 10))
      if semi > i:
        let ent = text[i + 1 ..< semi]
        var cp = -1
        case ent
        of "amp": cp = ord('&')
        of "lt": cp = ord('<')
        of "gt": cp = ord('>')
        of "quot": cp = ord('"')
        of "apos": cp = ord('\'')
        of "nbsp": cp = ord(' ')
        else:
          try:
            if len(ent) > 2 and ent[0] == '#' and ent[1] in {'x', 'X'}:
              cp = parseHexInt(ent[2 .. ^1])
            elif len(ent) > 1 and ent[0] == '#':
              cp = parseInt(ent[1 .. ^1])
          except ValueError: cp = -1
        if cp >= 0 and cp <= 0x10FFFF:
          add(result, toUTF8(Rune(cp)))
          i = semi + 1
          continue
    add(result, text[i])
    inc i

proc stripMarkup(raw: string): string =
  ## Удаляет теги, комментарии, содержимое <script>/<style>; декодирует
  ## сущности; схлопывает пробелы.
  var
    res = newStringOfCap(len(raw))
    i = 0
  let low = toLowerAscii(raw)
  while i < len(raw):
    if raw[i] == '<':
      if hasAt(low, "<!--", i):
        let e = find(low, "-->", i + 4)
        i = if e < 0: len(raw) else: e + 3
        add(res, ' ')
        continue
      var skipTag = ""
      for tag in ["script", "style"]:
        if hasAt(low, "<" & tag, i): skipTag = tag
      if len(skipTag) > 0:
        let
          e = find(low, "</" & skipTag, i)
          g = if e < 0: -1 else: find(low, '>', e)
        i = if g < 0: len(raw) else: g + 1
        add(res, ' ')
        continue
      let g = find(raw, '>', i)
      i = if g < 0: len(raw) else: g + 1
      add(res, ' ')
    else:
      add(res, raw[i])
      inc i
  join(splitWhitespace(decodeEntities(res)), " ")

proc collectJsonStrings(node: JsonNode, acc: var seq[string]) =
  case node.kind
  of JString: add(acc, node.str)
  of JObject:
    for k, v in pairs(node):
      add(acc, k)
      collectJsonStrings(v, acc)
  of JArray:
    for v in items(node): collectJsonStrings(v, acc)
  else: discard

proc extractText*(filePath: string, fallbackCp1251: bool = true): string =
  let ext = toLowerAscii(splitFile(filePath).ext)
  var raw = ""
  try: raw = readFile(filePath)
  except CatchableError: return ""
  let text = decodeText(raw, fallbackCp1251)
  case ext
  of ".html", ".htm", ".xml", ".xhtml":
    return stripMarkup(text)
  of ".json":
    # Берём только строки (ключи и значения). Разбор настоящим парсером:
    # прежний посимвольный разбор ломался на экранированных кавычках \".
    try:
      var acc: seq[string] = @[]
      collectJsonStrings(parseJson(text), acc)
      return join(acc, " ")
    except CatchableError:
      return text
  else:
    return text

# =============================================================================
# 3. ИНДЕКСАЦИЯ ДОКУМЕНТОВ
# =============================================================================

proc cutAtRuneBoundary(text: string, maxBytes: int): string =
  ## Берёт не более maxBytes байт, не разрезая UTF-8 символ посередине.
  if len(text) <= maxBytes: return text
  var cut = maxBytes
  while cut > 0 and (ord(text[cut]) and 0xC0) == 0x80:
    dec cut
  result = text[0 ..< cut]

const
  MAX_TERM_BYTES = 240
    ## Xapian ограничивает длину терма 245 байтами; PREFIX_PATH-терм с более
    ## длинным путём не создаётся (путь всё равно лежит в SLOT_PATH).

proc buildDocument(w: IndexWorker, meta: DocMeta,
                   content: string): XapianDocument =
  var doc = newDocument()
  # Хранимый фрагмент — до 64 КиБ, без разрезания UTF-8 символа.
  # setData принимает XapianBytes: данные не обрезаются по нулевому байту.
  let stored = cutAtRuneBoundary(content, 65535)
  setData(doc, toBytes(stored))
  addValue(doc, SLOT_PATH,  cstring(meta.path))
  addValue(doc, SLOT_MTIME, cstring(meta.mtime))
  addValue(doc, SLOT_SIZE,  sortableSerialiseBytes(cdouble(meta.size)))
  addValue(doc, SLOT_TITLE, cstring(meta.title))
  addValue(doc, SLOT_LANG,  cstring(meta.lang))
  addValue(doc, SLOT_TYPE,  cstring(meta.fileType))
  # Уникальность документа обеспечивает PREFIX_HASH (ASCII, 17 байт).
  addBooleanTerm(doc, cstring(PREFIX_EXT  & meta.fileType))
  addBooleanTerm(doc, cstring(PREFIX_HASH & meta.hash))
  addBooleanTerm(doc, cstring(PREFIX_LANG & meta.lang))
  # Булев терм пути — для запросов path:... Только если укладывается в лимит
  # длины терма; для более длинных путей работает searchByPath (SLOT_PATH).
  if len(PREFIX_PATH & meta.path) <= MAX_TERM_BYTES:
    addBooleanTerm(doc, cstring(PREFIX_PATH & meta.path))
  setDocument(w.tgen, doc)
  if w.opts.indexPositions:
    # Заголовок индексируется дважды: с префиксом S (поле title:) и без
    # префикса — иначе слова из заголовка не находились обычным поиском.
    indexText(w.tgen, cstring(meta.title), 10, cstring(PREFIX_TITLE))
    indexText(w.tgen, cstring(meta.title), 2, "")
    increaseTermpos(w.tgen, 100)
    if len(content) > 0:
      indexText(w.tgen, cstring(content), 1, "")
  else:
    # Без позиций фразовый поиск и MSet::snippet недоступны, зато индекс меньше.
    indexTextWithoutPositions(w.tgen, cstring(meta.title), 10, cstring(PREFIX_TITLE))
    indexTextWithoutPositions(w.tgen, cstring(meta.title), 2, "")
    if len(content) > 0:
      indexTextWithoutPositions(w.tgen, cstring(content), 1, "")
  return doc

proc makeMeta(w: IndexWorker, path, content, title, lang: string): DocMeta =
  DocMeta(
    path:     path,
    title:    if len(title) > 0: title else: splitFile(path).name,
    fileType: toLowerAscii(splitFile(path).ext),
    lang:     if len(lang) > 0: lang else: w.opts.stemLang,
    mtime:    format(now(), "yyyyMMddHHmmss"),
    hash:     pathHash(path),
    size:     int64(len(content))
  )

proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "",
                    lang: string = ""): XapianDocId {.discardable.} =
  ## Индексирует произвольный документ (uri, content).
  ## Если документ с данным путём существует — заменяет его.
  ## Размер документа (SLOT_SIZE) = длина content в байтах (раньше был 0).
  let meta = makeMeta(w, path, content, title, lang)
  translateXapian:
    let doc = buildDocument(w, meta, content)
    result = replaceDocument(w.db, cstring(PREFIX_HASH & meta.hash), doc)

proc indexFile*(w: IndexWorker, filePath: string): bool =
  ## Индексирует один файл с диска. Возвращает true при успехе.
  if shouldSkip(filePath, w.opts) or not fileExists(filePath): return false
  let
    meta    = getFileDocMeta(filePath)
    content = extractText(filePath, w.opts.fallbackCp1251)
  if len(content) < 2: return false
  # Уникальный терм — хэш пути: ASCII при любых символах в пути.
  let uniqueTerm = PREFIX_HASH & meta.hash
  try:
    let doc = buildDocument(w, meta, content)
    discard replaceDocument(w.db, cstring(uniqueTerm), doc)
  except XapianError:
    # Ошибка Xapian на одном файле не должна останавливать индексацию.
    return false
  except CatchableError:
    return false
  return true

proc indexDirectory*(w: IndexWorker, dirPath: string,
                     recursive: bool = true): int =
  ## Индексирует все подходящие файлы в директории.
  ## Возвращает количество успешно проиндексированных файлов.
  let
    files    = scanFiles(dirPath, recursive, w.opts)
    filtered = filterByExtension(files, w.opts.extensions)
  result = 0
  for f in filtered:
    if indexFile(w, f): inc result
  translateXapian:
    commit(w.db)

proc indexDirectoryProgress*(w: IndexWorker, dirPath: string,
                              recursive: bool = true,
                              onProgress: proc(done, total: int,
                                               path: string)): int =
  ## Индексирует директорию с вызовом onProgress после каждого файла.
  ## onProgress вызывается для каждого файла независимо от результата
  ## индексации; result содержит число успешно проиндексированных файлов.
  let
    files    = scanFiles(dirPath, recursive, w.opts)
    filtered = filterByExtension(files, w.opts.extensions)
  result = 0
  for i, f in filtered:
    if indexFile(w, f): inc result
    if onProgress != nil: onProgress(i + 1, len(filtered), f)
  translateXapian:
    commit(w.db)

proc indexStrings*(w: IndexWorker, docs: seq[(string, string)]) =
  ## Индексирует последовательность (uri, content).
  for (uri, content) in docs:
    discard indexDocument(w, uri, content)
  translateXapian:
    commit(w.db)

proc findDocIdByPath*(w: IndexWorker, path: string): uint64 =
  ## docid документа с данным путём или 0, если такого нет.
  let term = cstring(PREFIX_HASH & pathHash(path))
  translateXapian:
    var it = postlistBegin(w.db, term)
    if it != postlistEnd(w.db, term):
      result = uint64(getDocId(it))

proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.} =
  ## Удаляет документ по пути. Возвращает true если документ существовал.
  ## Поиск по PREFIX_HASH & pathHash(path) — стабильный ASCII-терм.
  let term = cstring(PREFIX_HASH & pathHash(path))
  translateXapian:
    result = termExists(w.db, term)
    if result:
      deleteDocument(w.db, term)
      commit(w.db)

proc deleteDocumentById*(w: IndexWorker, docId: uint64) =
  ## Удаляет документ по числовому id (DocNotFound → XapianCppError).
  translateXapian:
    deleteDocument(w.db, XapianDocId(docId))
    commit(w.db)

proc getIndexedPaths*(w: IndexWorker): seq[(uint64, string)] =
  ## Все (docid, путь) проиндексированных документов. Читает закоммиченное
  ## состояние, поэтому перед вызовом выполняется commit.
  result = @[]
  translateXapian:
    commit(w.db)
    var it = valuestreamBegin(w.db, SLOT_PATH)
    let e  = valuestreamEnd(w.db, SLOT_PATH)
    while it != e:
      add(result, (uint64(getDocid(it)), $getValue(it)))
      inc(it)

proc deleteByPathPrefix*(w: IndexWorker, prefix: string): int =
  ## Удаляет все документы, путь которых начинается с prefix.
  ## Возвращает число удалённых документов.
  result = 0
  let items = getIndexedPaths(w)
  translateXapian:
    for (id, path) in items:
      if startsWith(path, prefix):
        deleteDocument(w.db, XapianDocId(id))
        inc result
    commit(w.db)

proc getDocCountFresh*(w: IndexWorker): uint64 =
  ## Актуальное число документов, читая через отдельный XapianDatabase.
  ## Для in-memory баз (dbPath == ":memory:") читает хэндл записи.
  if w.dbPath == ":memory:": return uint64(getDoccount(w.db))
  translateXapian:
    var roDB = newDatabase(cstring(w.dbPath))
    result = uint64(getDoccount(roDB))
    close(roDB)

proc clearIndex*(w: IndexWorker) =
  ## Полностью пересоздаёт базу.
  translateXapian:
    commit(w.db)
    close(w.db)
    if w.dbPath == ":memory:":
      # Раньше здесь вызывался newWritableDatabase(":memory:"), который
      # создавал на диске каталог с таким именем.
      w.db = newInMemoryDatabase()
    else:
      removeDir(w.dbPath)
      w.db = newWritableDatabase(cstring(w.dbPath), DB_CREATE_OR_OPEN)
    # TermGenerator держит ссылку на базу: привязываем заново.
    setDatabase(w.tgen, w.db)
  w.closed = false

proc compactIndex*(w: IndexWorker, outputPath: string,
                   noRenumber: bool = false) =
  ## Компактизация базы в новый каталог outputPath (Database::compact).
  ## noRenumber = true сохраняет docid документов.
  translateXapian:
    commit(w.db)
    let flags = if noRenumber: cuint(DBCOMPACT_NO_RENUMBER) else: cuint(0)
    compact(w.db, cstring(outputPath), flags)

proc checkIndex*(path: string, fix: bool = false): int =
  ## Проверка целостности базы (Database::check). Возвращает число найденных
  ## проблем; 0 — база в порядке. fix = true пытается исправить.
  let opts = if fix: DBCHECK_FIX else: DBCHECK_SHORT_TREE
  translateXapian:
    result = int(checkDatabase(cstring(path), cint(opts)))

proc commitIndex*(w: IndexWorker) =
  translateXapian:
    commit(w.db)

proc addSpelling*(w: IndexWorker, word: string, freq: int = 1) =
  translateXapian:
    addSpelling(w.db, cstring(word), XapianTermCount(freq))

proc removeSpelling*(w: IndexWorker, word: string, freq: int = 1) =
  translateXapian:
    removeSpelling(w.db, cstring(word), XapianTermCount(freq))

proc addSynonym*(w: IndexWorker, term: string, synonym: string) =
  translateXapian:
    addSynonym(w.db, cstring(term), cstring(synonym))

proc removeSynonym*(w: IndexWorker, term: string, synonym: string) =
  translateXapian:
    removeSynonym(w.db, cstring(term), cstring(synonym))

proc clearSynonyms*(w: IndexWorker, term: string) =
  translateXapian:
    clearSynonyms(w.db, cstring(term))

type
  SyncReport* = object
    ## Итог indexDirectoryIncremental.
    added*, updated*, skipped*, removed*, failed*: int

proc indexDirectoryIncremental*(w: IndexWorker, dirPath: string,
                                recursive: bool = true,
                                removeMissing: bool = true,
                                onProgress: proc(done, total: int,
                                                 path: string) = nil
                               ): SyncReport =
  ## Инкрементальное обновление индекса каталога: новые файлы добавляются,
  ## изменённые (другой mtime или размер) переиндексируются, неизменённые
  ## пропускаются, а документы удалённых/исключённых из выборки файлов этого
  ## каталога удаляются (если removeMissing).
  let
    files    = scanFiles(dirPath, recursive, w.opts)
    filtered = filterByExtension(files, w.opts.extensions)
  var present = initHashSet[string]()
  for i, f in filtered:
    incl(present, f)
    let
      meta  = getFileDocMeta(f)
      docId = findDocIdByPath(w, f)
    var fresh = false
    if docId != 0:
      try:
        let
          doc    = getDocument(w.db, XapianDocId(docId))
          oldTime = $getValue(doc, SLOT_MTIME)
          oldSize = getValueBytes(doc, SLOT_SIZE)
        fresh = oldTime == meta.mtime and len(oldSize) > 0 and
                int64(sortableUnserialise(oldSize)) == meta.size
      except XapianError: fresh = false
    if fresh:
      inc result.skipped
    elif indexFile(w, f):
      if docId == 0: inc result.added else: inc result.updated
    else:
      inc result.failed
    if onProgress != nil: onProgress(i + 1, len(filtered), f)
  if removeMissing:
    var prefix = dirPath
    if len(prefix) > 0 and prefix[^1] notin {DirSep, AltSep}: add(prefix, DirSep)
    translateXapian:
      for (id, path) in getIndexedPaths(w):
        if startsWith(path, prefix) and path notin present:
          deleteDocument(w.db, XapianDocId(id))
          inc result.removed
  translateXapian:
    commit(w.db)

# =============================================================================
# 4. ПОСТРОЕНИЕ ЗАПРОСОВ
# =============================================================================

proc applyWeightScheme(enq: var XapianEnquire, scheme: WeightScheme) =
  case scheme
  of wsBM25:     setWeightingScheme(enq, newBM25Weight())
  of wsBM25Plus: setWeightingScheme(enq, newBM25PlusWeight())
  of wsTfIdf:    setWeightingScheme(enq, newTfIdfWeight())
  of wsBool:     setWeightingScheme(enq, newBoolWeight())
  of wsTrad:     setWeightingScheme(enq, newTradWeight())
  of wsDLH:      setWeightingScheme(enq, newDLHWeight())
  of wsDPH:      setWeightingScheme(enq, newDPHWeight())
  of wsCoord:    setWeightingScheme(enq, newCoordWeight())
  of wsDice:     setWeightingScheme(enq, newDiceWeight())
  of wsInL2:     setWeightingScheme(enq, newInL2Weight())
  of wsPL2:      setWeightingScheme(enq, newPL2Weight())
  of wsLMDirichlet: setWeightingScheme(enq, newLMDirichletWeight())

proc stemmedWords(stem: XapianStem, text: string): seq[string] =
  ## Термы текста так, как они лежат в индексе (см. analyzeText).
  analyzeText(stem, text)

proc buildStemQuery(stem: XapianStem, text: string, op: cint,
                    window: int): XapianQuery =
  ## Запрос из стеммированных слов text, объединённых оператором op
  ## (AND / PHRASE / NEAR). window — ширина окна для PHRASE/NEAR.
  let words = stemmedWords(stem, text)
  if len(words) == 0:
    return newQuery()
  if len(words) == 1:
    return newQuery(cstring(words[0]))
  var parts = newQueryList()
  for word in words:
    add(parts, newQuery(cstring(word)))
  result = newQuery(op, parts, XapianTermCount(window))

const
  NEAR_MIN_WINDOW = 10
    ## Минимальная ширина окна для smNear (в позициях термов).

proc normalizeExtValue(v: string): string =
  ## "TXT" / "txt" / ".txt" -> ".txt" (так расширение лежит в индексе).
  let t = toLowerAscii(strip(v, chars = {'"', '(', ')', '.'}))
  if len(t) == 0: v else: "." & t

proc normalizeFieldValues(text: string): string =
  ## В булевом запросе ext:txt приводится к ext:.txt (аналогично type:).
  var parts: seq[string] = @[]
  for tok in split(text, ' '):
    var done = false
    for field in ["ext:", "type:"]:
      let body = tok
      # допускаем ведущие + / - / ( перед именем поля
      var lead = 0
      while lead < len(body) and body[lead] in {'+', '-', '('}: inc lead
      if hasAt(toLowerAscii(body), field, lead):
        let
          valStart = lead + len(field)
          value    = body[valStart .. ^1]
        var
          tail = ""
          core = value
        while len(core) > 0 and core[^1] == ')':
          tail = ")" & tail
          core = core[0 ..< len(core) - 1]
        add(parts, body[0 ..< lead] & field & normalizeExtValue(core) & tail)
        done = true
        break
    if not done: add(parts, tok)
  join(parts, " ")

proc buildXapianQuery(qp: var XapianQueryParser, stem: var XapianStem,
                      text: string, mode: SearchMode): XapianQuery =
  translateXapian:
    case mode
    of smExact:
      # Все слова обязаны встретиться (AND) — по стеммированным формам.
      result = buildStemQuery(stem, text, QUERY_OP_AND, 0)
    of smBoolean:
      # FLAG_PHRASE: "точная фраза" в кавычках; FLAG_WILDCARD: слово*.
      result = parseQuery(qp, cstring(normalizeFieldValues(text)),
                 cuint(FLAG_BOOLEAN or FLAG_BOOLEAN_ANY_CASE or FLAG_LOVEHATE or
                       FLAG_PHRASE or FLAG_WILDCARD))
    of smPhrase:
      # Слова строго подряд. Раньше использовался parseQuery с FLAG_PHRASE,
      # но он создаёт фразу только для текста в кавычках.
      let count = len(stemmedWords(stem, text))
      result = buildStemQuery(stem, text, QUERY_OP_PHRASE, count)
    of smFuzzy:
      result = parseQuery(qp, cstring(text),
                 cuint(FLAG_PARTIAL or FLAG_WILDCARD or FLAG_SPELLING_CORRECTION))
    of smNear:
      # Слова рядом (в пределах окна), порядок не важен.
      let count = len(stemmedWords(stem, text))
      result = buildStemQuery(stem, text, QUERY_OP_NEAR,
                              max(NEAR_MIN_WINDOW, count + 5))

proc buildFieldQuery*(qp: var XapianQueryParser, field, value: string): XapianQuery =
  translateXapian:
    result = parseQuery(qp, cstring(normalizeFieldValues(field & ":" & value)),
                        cuint(FLAG_DEFAULT))

proc buildValueRangeQuery*(slot: XapianSlot, lo, hi: string): XapianQuery =
  newQueryValueRange(slot, cstring(lo), cstring(hi))

proc buildValueGeQuery*(slot: XapianSlot, value: string): XapianQuery =
  newQueryValueGe(slot, cstring(value))

proc buildValueLeQuery*(slot: XapianSlot, value: string): XapianQuery =
  newQueryValueLe(slot, cstring(value))

proc padDateBound(d: string, fill: char): string =
  ## Оставляет цифры и дополняет до 14 знаков: "2024-05" как нижняя граница
  ## — 20240500000000, как верхняя — 20240599999999 (включительно).
  result = ""
  for ch in d:
    if ch in {'0' .. '9'}: add(result, ch)
  if len(result) > 14: result = result[0 ..< 14]
  while len(result) < 14: add(result, fill)

proc buildDateRangeQuery*(after, before: string): XapianQuery =
  ## Поиск по диапазону дат; формат "yyyyMMddHHmmss". Короткие формы
  ## ("2024", "2024-05-01") дополняются автоматически.
  buildValueRangeQuery(SLOT_MTIME, padDateBound(after, '0'),
                       padDateBound(before, '9'))

proc buildSizeRangeQuery*(minBytes, maxBytes: int64): XapianQuery =
  newQueryValueRange(SLOT_SIZE,
    sortableSerialise(cdouble(minBytes)),
    sortableSerialise(cdouble(maxBytes)))

proc buildExtensionQuery*(ext: string): XapianQuery =
  newQuery(cstring(PREFIX_EXT & normalizeExtValue(ext)))

proc andQuery*(a, b: XapianQuery): XapianQuery   = queryAnd(a, b)
proc orQuery*(a, b: XapianQuery): XapianQuery    = queryOr(a, b)
proc andNotQuery*(a, b: XapianQuery): XapianQuery = queryAndNot(a, b)
proc filterQuery*(main, filter: XapianQuery): XapianQuery = queryFilter(main, filter)

# =============================================================================
# 5. ВЫПОЛНЕНИЕ ПОИСКА
# =============================================================================

proc collectResults(mset: var XapianMSet, limit: int,
                    stem: var XapianStem,
                    useNativeSnippet: bool = false,
                    snippetLength: int = 300,
                    withTerms: bool = false,
                    enq: ptr XapianEnquire = nil,
                    snippetQuery: string = ""): seq[SearchResult] =
  result = @[]
  var
    it    = msetBegin(mset)
    count = 0
  let eIt = msetEnd(mset)
  while it != eIt and (limit <= 0 or count < limit):
    var r  = SearchResult()
    let doc = getDocument(it)
    r.docId   = uint64(getDocId(doc))
    r.score   = getWeight(it)
    r.percent = getPercent(it)
    r.rank    = uint64(getRank(it))
    # cstring-геттеры libXapian указывают на thread_local буфер места вызова:
    # результат копируется в Nim string ($) сразу же.
    r.path     = $getValue(doc, SLOT_PATH)
    r.modified = $getValue(doc, SLOT_MTIME)
    r.title    = $getValue(doc, SLOT_TITLE)
    r.lang     = $getValue(doc, SLOT_LANG)
    r.fileType = $getValue(doc, SLOT_TYPE)
    # Данные и размер читаются как XapianBytes: нулевые байты не обрезают значение.
    let
      data      = $getDataBytes(doc)
      sizeBytes = getValueBytes(doc, SLOT_SIZE)
    if useNativeSnippet and len(data) > 0:
      # MSet::snippet() использует позиционную информацию из индекса
      # и стемминг для точного совпадения с запросом; поддерживает HTML-разметку.
      r.snippet = $snippetWithStem(mset, cstring(data), stem,
                                   csize_t(snippetLength),
                                   cuint(SNIPPET_BACKGROUND_MODEL or SNIPPET_EXHAUSTIVE),
                                   "<b>", "</b>", "...")
      r.snippetIsHtml = true
    else:
      r.snippet  = generateSnippet(data, snippetQuery, 200)
    if len(sizeBytes) > 0:
      r.fileSize = int64(sortableUnserialise(sizeBytes))
    # Совпавшие термы запроса (только если запрошено и Enquire доступен)
    if withTerms and enq != nil:
      r.matchingTerms = @[]
      var tit = getMatchingTermsBegin(enq[], it)
      let te  = getMatchingTermsEnd(enq[], it)
      while tit != te:
        add(r.matchingTerms, $getTerm(tit))
        inc(tit)
    add(result, r)
    inc(it)
    inc count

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
                  geoKeyMaker: ptr XapianLatLongDistanceKeyMaker = nil,
                  snippetQuery: string = ""
                 ): (seq[SearchResult], SearchStats) =
  ## Низкоуровневый поиск с готовым запросом.
  ## geoKeyMaker: если задан, сортировка smGeoProximity переключается на него.
  ## snippetQuery: основы слов запроса для выбора фрагмента ручного снипета.
  translateXapian:
    var
      enq = newEnquire(db)
      effective = query
    if useNativeSnippet and len(snippetQuery) > 0:
      # MSet::snippet() сопоставляет слово текста с термом запроса либо как
      # есть, либо как "Z"+основа. Индекс же хранит основы без "Z" (STEM_ALL),
      # поэтому подсветка не срабатывала. Добавляем в запрос Z-термы: в
      # индексе их нет, на выдачу и вес они не влияют, но Xapian видит их
      # среди термов запроса и подсвечивает все формы слова.
      for word in splitWhitespace(snippetQuery):
        effective = queryOr(effective, newQuery(cstring("Z" & word)))
    setQuery(enq, effective)
    applyWeightScheme(enq, scheme)
    case sortMode
    of smRelevance:    setDocidOrder(enq, DOCID_ORDER_DONT_CARE)
    # Xapian: reverse = false — по ВОЗРАСТАНИЮ значения, reverse = true — по
    # убыванию (проверено на реальных данных).
    of smDateDesc:     setSortByValueThenRelevance(enq, SLOT_MTIME, true)
    of smDateAsc:      setSortByValueThenRelevance(enq, SLOT_MTIME, false)
    of smSizeDesc:     setSortByValueThenRelevance(enq, SLOT_SIZE, true)
    of smSizeAsc:      setSortByValueThenRelevance(enq, SLOT_SIZE, false)
    of smAlphaAsc:     setSort(enq, SLOT_PATH, false)
    of smAlphaDesc:    setSort(enq, SLOT_PATH, true)
    of smGeoProximity:
      if geoKeyMaker != nil:
        setSortByKey(enq, geoKeyMaker, false)  # по возрастанию расстояния
      else:
        setDocidOrder(enq, DOCID_ORDER_DONT_CARE)
    let t0   = cpuTime()
    var mset = getMSet(enq, XapianDbCount(first), XapianDbCount(maxItems),
                       XapianDbCount(max(checkAtLeast, maxItems * 3)))
    let
      elapsed = (cpuTime() - t0) * 1000.0
      results = collectResults(mset, maxItems, stem, useNativeSnippet,
                              snippetLength, withTerms,
                              if withTerms: addr enq else: nil,
                              snippetQuery)
      stats = SearchStats(
        totalLower:     uint64(getMatchesLowerBound(mset)),
        totalEstimated: uint64(getMatchesEstimated(mset)),
        totalUpper:     uint64(getMatchesUpperBound(mset)),
        returnedCount:  len(results),
        queryTimeMs:    elapsed,
        maxWeight:      getMaxAttained(mset)
      )
    return (results, stats)

proc search*(w: SearchWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance,
             withTerms: bool = false
            ): (seq[SearchResult], SearchStats) =
  ## Главная функция поиска для SearchWorker.
  let
    lim   = if limit > 0: limit else: w.opts.maxResults
    query = buildXapianQuery(w.qparser, w.stem, queryStr, mode)
  var (results, stats) = searchQuery(w.db, query, w.stem, first, lim,
                                     sortMode = sortMode,
                                     scheme = w.opts.weightScheme,
                                     useNativeSnippet = w.opts.useNativeSnippet,
                                     snippetLength = w.opts.snippetLength,
                                     withTerms = withTerms,
                                     snippetQuery = snippetTerms(w.stem, queryStr))
  if mode != smBoolean: stats.correctedQuery = correctQuery(w.db, queryStr)
  (results, stats)

proc search*(w: IndexWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance,
             withTerms: bool = false
            ): (seq[SearchResult], SearchStats) =
  let lim   = if limit > 0: limit else: w.opts.maxResults
  # Поиск идёт по отдельному read-only хэндлу: он видит только закоммиченное.
  # In-memory база не открывается по пути — для неё используем w.db
  # (XapianWritableDatabase наследует XapianDatabase).
  var roDB: XapianDatabase
  translateXapian:
    roDB = if w.dbPath == ":memory:": XapianDatabase(w.db)
           else: newDatabase(cstring(w.dbPath))
  defer:
    if w.dbPath != ":memory:":
      try: close(roDB)
      except XapianError: discard
  var tmpQP = newQueryParser()
  setupQueryParser(tmpQP, roDB, w.stem)
  let query = buildXapianQuery(tmpQP, w.stem, queryStr, mode)
  var (results, stats) = searchQuery(roDB, query, w.stem, first, lim,
                                     sortMode = sortMode,
                                     scheme = w.opts.weightScheme,
                                     useNativeSnippet = w.opts.useNativeSnippet,
                                     snippetLength = w.opts.snippetLength,
                                     withTerms = withTerms,
                                     snippetQuery = snippetTerms(w.stem, queryStr))
  if mode != smBoolean: stats.correctedQuery = correctQuery(roDB, queryStr)
  (results, stats)

proc searchByField*(w: SearchWorker, field, value: string,
                    limit: int = -1): (seq[SearchResult], SearchStats) =
  let
    lim = if limit > 0: limit else: w.opts.maxResults
    q   = buildFieldQuery(w.qparser, field, value)
  searchQuery(w.db, q, w.stem, 0, lim)

proc searchByPath*(w: SearchWorker,
                   pathPattern: string): (seq[SearchResult], SearchStats) =
  ## Документы, путь которых НАЧИНАЕТСЯ с pathPattern (SLOT_PATH, любые
  ## символы и длина пути). Раньше использовался ValueGE и возвращались все
  ## пути, большие по алфавиту, а не только с данным префиксом.
  ## Байт 0xFF не встречается в UTF-8, поэтому prefix & \xFF — верхняя граница.
  let q = newQueryValueRange(SLOT_PATH, cstring(pathPattern),
                             cstring(pathPattern & "\xFF"))
  searchQuery(w.db, q, w.stem, 0, w.opts.maxResults)

proc searchByLang*(w: SearchWorker, lang: string,
                   limit: int = -1): (seq[SearchResult], SearchStats) =
  let lim = if limit > 0: limit else: w.opts.maxResults
  searchQuery(w.db, newQuery(cstring(PREFIX_LANG & lang)), w.stem, 0, lim)

proc searchByExtension*(w: SearchWorker, ext: string,
                        limit: int = -1): (seq[SearchResult], SearchStats) =
  let lim = if limit > 0: limit else: w.opts.maxResults
  searchQuery(w.db, buildExtensionQuery(ext), w.stem, 0, lim)

proc searchByDateRange*(w: SearchWorker,
                        after, before: string): (seq[SearchResult], SearchStats) =
  ## Формат: "yyyyMMddHHmmss"
  searchQuery(w.db, buildDateRangeQuery(after, before), w.stem, 0, w.opts.maxResults)

proc searchBySize*(w: SearchWorker,
                   minBytes, maxBytes: int64): (seq[SearchResult], SearchStats) =
  searchQuery(w.db, buildSizeRangeQuery(minBytes, maxBytes), w.stem, 0, w.opts.maxResults)

proc searchCombined*(w: SearchWorker, textQuery: string,
                     ext: string = "", dateAfter: string = "",
                     dateBefore: string = "",
                     mode: SearchMode = smExact,
                     limit: int = -1): (seq[SearchResult], SearchStats) =
  ## Текст + опциональные фильтры по расширению и диапазону дат.
  let lim = if limit > 0: limit else: w.opts.maxResults
  var q   = buildXapianQuery(w.qparser, w.stem, textQuery, mode)
  if len(ext) > 0:
    q = filterQuery(q, buildExtensionQuery(ext))
  if len(dateAfter) > 0 or len(dateBefore) > 0:
    let
      da = if len(dateAfter)  > 0: dateAfter  else: "00000000000000"
      db = if len(dateBefore) > 0: dateBefore else: "99991231235959"
    q = filterQuery(q, buildDateRangeQuery(da, db))
  searchQuery(w.db, q, w.stem, 0, lim)

proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult] =
  try:
    let doc = getDocument(w.db, XapianDocId(docId))
    # cstring-геттеры возвращают thread_local буфер — сразу копируем в string.
    let
      sPath  = $getValue(doc, SLOT_PATH)
      sTitle = $getValue(doc, SLOT_TITLE)
      sMtime = $getValue(doc, SLOT_MTIME)
      sLang  = $getValue(doc, SLOT_LANG)
      sType  = $getValue(doc, SLOT_TYPE)
      sData  = $getDataBytes(doc)
      sSize  = getValueBytes(doc, SLOT_SIZE)
    some SearchResult(
      docId:    docId,
      path:     sPath,
      title:    sTitle,
      modified: sMtime,
      lang:     sLang,
      fileType: sType,
      fileSize: (if len(sSize) > 0: int64(sortableUnserialise(sSize)) else: 0'i64),
      snippet:  sData
    )
  except XapianError:
    # DocNotFoundError и прочие ошибки Xapian — документа нет.
    none SearchResult
  except CatchableError:
    none SearchResult

proc getDocumentByPath*(w: SearchWorker, path: string): Option[SearchResult] =
  ## Документ по пути (через уникальный терм-хэш).
  let term = cstring(PREFIX_HASH & pathHash(path))
  try:
    var it = postlistBegin(w.db, term)
    if it == postlistEnd(w.db, term): return none SearchResult
    return getDocument(w, uint64(getDocId(it)))
  except XapianError:
    return none SearchResult

proc getDocumentData*(w: SearchWorker, docId: uint64): string =
  ## Сохранённый текст документа (до 64 КиБ) или "" если документа нет.
  let d = getDocument(w, docId)
  if isSome(d): result = get(d).snippet

proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string] =
  result = @[]
  translateXapian:
    var it = if len(prefix) > 0: alltermsBegin(w.db, cstring(prefix))
             else:               alltermsBegin(w.db)
    let e  = alltermsEnd(w.db)
    while it != e:
      add(result, $getTerm(it))
      inc(it)

proc autocomplete*(w: SearchWorker, prefix: string, limit: int = 10): seq[string] =
  ## Подсказки для ввода: термы индекса, начинающиеся с prefix (основы слов,
  ## без служебных префиксов), по алфавиту.
  result = @[]
  let p = toLower(prefix)
  if len(p) == 0: return
  translateXapian:
    var it = alltermsBegin(w.db, cstring(p))
    let e  = alltermsEnd(w.db)
    while it != e and len(result) < limit:
      add(result, $getTerm(it))
      inc(it)

proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string] =
  ## Термы документа; для несуществующего docId — XapianCppError.
  result = @[]
  translateXapian:
    var it = termlistBegin(w.db, XapianDocId(docId))
    let e  = termlistEnd(w.db, XapianDocId(docId))
    while it != e:
      add(result, $getTerm(it))
      inc(it)

proc expandQuery*(w: SearchWorker, query: XapianQuery,
                  relevantDocIds: seq[uint64],
                  maxTerms: int = 10): seq[string] =
  ## Расширение запроса через ESet (псевдорелевантная обратная связь).
  ## Булевы термы (PREFIX_PATH "P", PREFIX_EXT "E", PREFIX_LANG "L",
  ## PREFIX_TYPE "T", PREFIX_HASH "H", PREFIX_TITLE "S") отфильтровываются.
  const boolPrefixes = ['P', 'E', 'L', 'T', 'H', 'S']
  result = @[]
  translateXapian:
    var rset = newRSet()
    for id in relevantDocIds:
      addDocument(rset, XapianDocId(id))
    var enq = newEnquire(w.db)
    setQuery(enq, query)
    let eset = getESet(enq, XapianDbCount(maxTerms * 3), rset)
    var it = esetBegin(eset)
    let e  = esetEnd(eset)
    while it != e and len(result) < maxTerms:
      let t = $getTerm(it)
      if len(t) > 0 and t[0] notin boolPrefixes:
        add(result, t)
      inc(it)

proc getMatchingTerms*(w: SearchWorker, query: XapianQuery,
                       docId: uint64): seq[string] =
  ## Возвращает список термов из query, которые встретились в документе docId.
  ## Требует наличия таблицы термлистов (не совместимо с DB_NO_TERMLIST).
  result = @[]
  translateXapian:
    var enq = newEnquire(w.db)
    setQuery(enq, query)
    # getMSet нужен перед get_matching_terms: Enquire должен выполнить поиск.
    discard getMSet(enq, XapianDbCount(0), XapianDbCount(1))
    var it = getMatchingTermsBegin(enq, XapianDocId(docId))
    let e  = getMatchingTermsEnd(enq, XapianDocId(docId))
    while it != e:
      add(result, $getTerm(it))
      inc(it)

proc searchWithExpansion*(w: SearchWorker, queryStr: string,
                          mode: SearchMode = smExact,
                          firstPassLimit: int = 10,
                          finalLimit: int = -1
                         ): (seq[SearchResult], SearchStats) =
  ## Двухпроходной поиск с автоматическим расширением запроса (PRF).
  ## 1-й проход: получить top-N результатов.
  ## 2-й проход: расширить запрос через ESet и повторить поиск.
  let lim = if finalLimit > 0: finalLimit else: w.opts.maxResults
  # Первый проход
  let
    baseQuery = buildXapianQuery(w.qparser, w.stem, queryStr, mode)
    (firstResults, _) = searchQuery(w.db, baseQuery, w.stem,
                                    0, firstPassLimit,
                                    scheme = w.opts.weightScheme)
  if len(firstResults) == 0:
    return (firstResults, SearchStats())
  # Расширение: берём id первых результатов как relevance set
  let
    topIds = mapIt(firstResults, it.docId)
    expanded = expandQuery(w, baseQuery, topIds, maxTerms = 5)
  if len(expanded) == 0:
    return searchQuery(w.db, baseQuery, w.stem, 0, lim,
                       scheme = w.opts.weightScheme,
                       useNativeSnippet = w.opts.useNativeSnippet,
                       snippetLength = w.opts.snippetLength)
  # Строим расширенный запрос: OR оригинального и новых термов
  var expandedQuery = baseQuery
  for term in expanded:
    expandedQuery = queryOr(expandedQuery, newQuery(cstring(term)))
  var (results, stats) = searchQuery(w.db, expandedQuery, w.stem, 0, lim,
                                      scheme = w.opts.weightScheme,
                                      useNativeSnippet = w.opts.useNativeSnippet,
                                      snippetLength = w.opts.snippetLength,
                                      snippetQuery = snippetTerms(w.stem, queryStr))
  if mode != smBoolean: stats.correctedQuery = correctQuery(w.db, queryStr)
  (results, stats)

# =============================================================================
# 5б. ГЕОПРОСТРАНСТВЕННЫЙ ПОИСК
# =============================================================================

proc addGeoValue*(doc: var XapianDocument, lat, lon: float,
                  slot: XapianSlot = SLOT_GEO) =
  ## Записывает координаты точки в слот документа в формате LatLongCoords.
  ## Вызывайте перед indexDocument/replaceDocument для геопоиска.
  ## Пример: addGeoValue(doc, 55.7558, 37.6176)  # Москва
  var
    coord  = newLatLongCoord(cdouble(lat), cdouble(lon))
    coords = newLatLongCoords(coord)
  # serialise() возвращает XapianBytes (std::string): сериализованные
  # координаты содержат нулевые байты, поэтому cstring-путь их бы обрезал.
  addValue(doc, slot, serialise(coords))

proc indexDocumentWithGeo*(w: IndexWorker, path: string, content: string,
                            lat, lon: float,
                            title: string = "",
                            lang: string = ""): XapianDocId {.discardable.} =
  ## Индексирует документ с географической координатой.
  ## Координата сохраняется в SLOT_GEO и доступна для searchByGeo().
  let meta = makeMeta(w, path, content, title, lang)
  translateXapian:
    var doc = buildDocument(w, meta, content)
    addGeoValue(doc, lat, lon)
    result = replaceDocument(w.db, cstring(PREFIX_HASH & meta.hash), doc)

proc searchByGeo*(w: SearchWorker, lat, lon: float,
                  radiusMetres: float,
                  textQuery: string = "",
                  mode: SearchMode = smExact,
                  limit: int = -1,
                  sortByDistance: bool = true
                 ): (seq[SearchResult], SearchStats) =
  ## Поиск документов в радиусе radiusMetres метров от точки (lat, lon).
  ## Опционально комбинируется с текстовым запросом textQuery.
  ## sortByDistance = true: сортировка по возрастанию расстояния.
  ##
  ## Требует: документы проиндексированы с addGeoValue() / indexDocumentWithGeo().
  let lim = if limit > 0: limit else: w.opts.maxResults
  translateXapian:
    var
      center = newLatLongCoords(newLatLongCoord(cdouble(lat), cdouble(lon)))
      metric = newGreatCircleMetric()
    # LatLongDistancePostingSource ограничивает выдачу документами в радиусе
    # и присваивает вес обратно пропорциональный расстоянию. Объект должен
    # жить всё время работы Enquire — держим его на стеке.
    var geoSource = newLatLongDistancePostingSource(
      SLOT_GEO, center, metric, cdouble(radiusMetres))
    let geoQuery = newQueryFromPostingSource(addr geoSource)
    # Если задан текстовый запрос — фильтруем гео-результаты через AND
    let finalQuery =
      if len(textQuery) > 0:
        queryAnd(buildXapianQuery(w.qparser, w.stem, textQuery, mode), geoQuery)
      else:
        geoQuery
    var enq = newEnquire(w.db)
    setQuery(enq, finalQuery)
    applyWeightScheme(enq, w.opts.weightScheme)
    # Сортировка по расстоянию через KeyMaker (независимо от веса)
    var keyMaker = newLatLongDistanceKeyMaker(SLOT_GEO, center, metric)
    if sortByDistance:
      setSortByKey(enq, addr keyMaker, false)  # ближайшие первыми
    let t0   = cpuTime()
    var mset = getMSet(enq, XapianDbCount(0), XapianDbCount(lim),
                       XapianDbCount(lim * 3))
    let elapsed = (cpuTime() - t0) * 1000.0
    var
      stem = w.stem
      results = collectResults(mset, lim, stem,
                              w.opts.useNativeSnippet, w.opts.snippetLength,
                              snippetQuery = snippetTerms(w.stem, textQuery))
    # Расстояние от центра до документа (метры) — по координатам из SLOT_GEO.
    for r in mitems(results):
      let rawCoords = getValueBytes(getDocument(w.db, XapianDocId(r.docId)), SLOT_GEO)
      if len(rawCoords) > 0:
        var docCoords = newLatLongCoords()
        unserialise(docCoords, rawCoords)
        r.geoDistance = float(distance(metric, center, docCoords))
    let stats = SearchStats(
      totalLower:     uint64(getMatchesLowerBound(mset)),
      totalEstimated: uint64(getMatchesEstimated(mset)),
      totalUpper:     uint64(getMatchesUpperBound(mset)),
      returnedCount:  len(results),
      queryTimeMs:    elapsed,
      maxWeight:      getMaxAttained(mset)
    )
    return (results, stats)

# =============================================================================
# 6. СНИПЕТЫ И ПОДСВЕТКА
# =============================================================================

proc runeLen(s: string): int =
  ## Длина строки в Unicode-символах (рунах).
  result = 0
  var i = 0
  while i < len(s):
    inc i, runeLenAt(s, i)
    inc result

proc truncateRunes(s: string, maxRunes: int): string =
  ## Обрезает строку по кол-ву символов (не байт), безопасно для UTF-8.
  var
    count = 0
    i = 0
  while i < len(s):
    if count >= maxRunes: return s[0 ..< i]
    inc i, runeLenAt(s, i)
    inc count
  s

proc safeSliceRunes(s: string, startByte, maxRunes: int): string =
  ## Берёт срез начиная с startByte, длиной не более maxRunes символов.
  var
    count = 0
    i = startByte
  while i < len(s):
    if count >= maxRunes: return s[startByte ..< i]
    inc i, runeLenAt(s, i)
    inc count
  s[startByte .. ^1]

proc generateSnippet*(content: string, query: string = "",
                      maxLen: int = 200): string =
  ## maxLen — максимальное число Unicode-символов в снипете.
  if len(content) == 0: return ""
  if len(query) > 0:
    # Unicode-приведение к нижнему регистру (toLowerAscii не трогает кириллицу).
    # Индексы байтов переносимы на content только если длина не изменилась.
    var lower = toLower(content)
    if len(lower) != len(content): lower = toLowerAscii(content)
    for w in splitWhitespace(toLower(query)):
      let idx = find(lower, w)
      if idx >= 0:
        # Откатываемся на начало руны для startByte
        var s = max(0, idx - 50)
        while s > 0 and (ord(content[s]) and 0xC0) == 0x80: dec s
        let snipRaw = safeSliceRunes(content, s, maxLen)
        var snip = strip(snipRaw)
        if s > 0:               snip = "…" & snip
        if s + len(snipRaw) < len(content): snip = snip & "…"
        return snip
  if runeLen(content) <= maxLen: return content
  truncateRunes(content, maxLen) & "…"

proc highlightTerms*(text: string, terms: seq[string],
                     color: ForegroundColor = fgYellow): string =
  ## Подсвечивает вхождения terms (без учёта регистра, в т.ч. кириллицы) в
  ## один проход. Прежняя версия делала replace по уже изменённому тексту:
  ## короткие термы ("1", "m") портили вставленные ANSI-последовательности.
  if len(text) == 0 or len(terms) == 0: return text
  var low = toLower(text)
  if len(low) != len(text): low = toLowerAscii(text)
  var ranges: seq[(int, int)] = @[]
  for t in terms:
    var needle = toLower(t)
    if len(needle) == 0: continue
    var pos = find(low, needle)
    while pos >= 0:
      add(ranges, (pos, pos + len(needle)))
      pos = find(low, needle, pos + len(needle))
  if len(ranges) == 0: return text
  sort(ranges)
  let
    openCode  = ansiForegroundColorCode(color)
    closeCode = ansiResetCode
  var
    last = 0
    curStart = ranges[0][0]
    curEnd   = ranges[0][1]
  result = ""
  proc flush(r: var string, a, b: int) =
    add(r, text[last ..< a])
    add(r, openCode & text[a ..< b] & closeCode)
  for i in 1 ..< len(ranges):
    let (s0, e0) = ranges[i]
    if s0 <= curEnd:
      curEnd = max(curEnd, e0)
    else:
      flush(result, curStart, curEnd)
      last = curEnd
      curStart = s0
      curEnd = e0
  flush(result, curStart, curEnd)
  add(result, text[curEnd .. ^1])

proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string =
  ## Обрезает по числу символов (рун), а не байт: посреди кириллической буквы
  ## строка больше не рвётся.
  if runeLen(text) <= maxLen: return text
  truncateRunes(text, maxLen) & ellipsis

# =============================================================================
# 7. ФОРМАТИРОВАНИЕ РЕЗУЛЬТАТОВ
# =============================================================================

proc escapeHtml*(text: string): string =
  result = newStringOfCap(len(text))
  for ch in text:
    case ch
    of '&': add(result, "&amp;")
    of '<': add(result, "&lt;")
    of '>': add(result, "&gt;")
    of '"': add(result, "&quot;")
    else: add(result, ch)

proc csvQuote(text: string): string =
  "\"" & replace(text, "\"", "\"\"") & "\""

proc plainSnippet(r: SearchResult): string =
  ## Снипет без HTML-разметки (для текстовых форматов вывода).
  if not r.snippetIsHtml: return r.snippet
  var
    res = ""
    inTag = false
  for ch in r.snippet:
    if ch == '<': inTag = true
    elif ch == '>' and inTag: inTag = false
    elif not inTag: add(res, ch)
  decodeEntities(res)

proc htmlSnippet(r: SearchResult, hiTerms: seq[string]): string =
  ## Безопасный HTML-снипет: готовый от Xapian — как есть, иначе экранируется
  ## (и, если заданы hiTerms, термы оборачиваются в <mark>).
  if r.snippetIsHtml: return r.snippet
  let safe = escapeHtml(r.snippet)
  if len(hiTerms) == 0: return safe
  var low = toLower(safe)
  if len(low) != len(safe): return safe
  var ranges: seq[(int, int)] = @[]
  for t in hiTerms:
    let needle = toLower(escapeHtml(t))
    if len(needle) == 0: continue
    var pos = find(low, needle)
    while pos >= 0:
      add(ranges, (pos, pos + len(needle)))
      pos = find(low, needle, pos + len(needle))
  sort(ranges)
  var last = 0
  for (a, b) in ranges:
    if a < last: continue
    add(result, safe[last ..< a])
    add(result, "<mark>" & safe[a ..< b] & "</mark>")
    last = b
  add(result, safe[last .. ^1])

proc singleLine(text: string): string =
  join(splitWhitespace(text), " ")

proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string =
  ## hiTerms: в ofHtml — оборачиваются в <mark>, в ofMarkdown — в **жирный**.
  case fmt
  of ofPlain:
    var sb = ""
    for r in results:
      sb &= &"[{r.rank+1}] {r.path} ({r.percent}%)\n"
      if len(r.snippet) > 0: sb &= &"    {plainSnippet(r)}\n"
      sb &= "---\n"
    sb

  of ofTable:
    var sb = "#    %     Path                                               Title                         \n"
    sb &= repeat("─", 92) & "\n"
    for r in results:
      sb &= &"{r.rank+1:<4} {r.percent:<5} {truncate(r.path,48):<50} {truncate(r.title,28):<30}\n"
    sb

  of ofJson:
    let j = newJArray()
    for r in results:
      add(j, %*{"docId": r.docId, "rank": r.rank, "path": r.path,
                "title": r.title, "score": r.score, "percent": r.percent,
                "snippet": plainSnippet(r), "modified": r.modified,
                "size": r.fileSize, "lang": r.lang, "type": r.fileType,
                "geoDistance": r.geoDistance, "matchingTerms": r.matchingTerms})
    pretty(j)

  of ofCsv:
    var sb = "rank,percent,path,title,score,snippet\n"
    for r in results:
      sb &= &"{r.rank+1},{r.percent},{csvQuote(r.path)},{csvQuote(r.title)},{r.score:.4f},{csvQuote(plainSnippet(r))}\n"
    sb

  of ofHtml:
    var sb = "<ol class=\"xapian-results\">\n"
    for r in results:
      sb &= &"  <li>\n    <a href=\"{escapeHtml(r.path)}\">{escapeHtml(r.title)}</a> ({r.percent}%)\n"
      sb &= &"    <p>{htmlSnippet(r, hiTerms)}</p>\n  </li>\n"
    sb &= "</ol>"
    sb

  of ofMarkdown:
    var sb = ""
    for r in results:
      var snip = singleLine(plainSnippet(r))
      for t in hiTerms:
        if len(t) > 0: snip = replace(snip, t, "**" & t & "**")
      sb &= &"### [{r.rank+1}] {singleLine(r.title)} `{r.percent}%`\n"
      sb &= &"**Path:** `{r.path}`  \n"
      sb &= &"> {snip}\n\n"
    sb

proc printResults*(results: seq[SearchResult],
                   fmt: OutputFormat = ofTable) =
  echo formatResults(results, fmt)

proc displayResults*(results: seq[SearchResult], stats: SearchStats,
                     hiTerms: seq[string] = @[]) =
  echo ""
  echo &"🔍 Найдено: ~{stats.totalEstimated} | " &
       &"Показано: {len(results)} | " &
       &"Время: {stats.queryTimeMs:.1f}мс"
  if len(stats.correctedQuery) > 0:
    echo &"📝 Возможно, вы искали: \"{stats.correctedQuery}\""
  echo repeat("─", 78)
  for r in results:
    let
      plain = plainSnippet(r)
      snip  = if len(hiTerms) > 0: highlightTerms(plain, hiTerms)
                else: plain
    echo &"  [{r.rank+1}] {r.path} ({r.percent}%)"
    if len(snip) > 0: echo &"       {snip}"
  echo repeat("─", 78)

proc exportResults*(results: seq[SearchResult], filePath: string,
                    fmt: OutputFormat = ofJson) =
  writeFile(filePath, formatResults(results, fmt))

proc saveReport*(results: seq[SearchResult], stats: SearchStats,
                 filePath: string) =
  let report = %*{
    "stats": {
      "totalEstimated": stats.totalEstimated,
      "returnedCount":  stats.returnedCount,
      "queryTimeMs":    stats.queryTimeMs,
      "correctedQuery": stats.correctedQuery,
      "totalLower":     stats.totalLower,
      "totalUpper":     stats.totalUpper,
      "maxWeight":      stats.maxWeight
    },
    "results": parseJson(formatResults(results, ofJson))
  }
  writeFile(filePath, pretty(report))

# =============================================================================
# 8. АГРЕГАЦИЯ И ГРУППИРОВКА
# =============================================================================

proc groupByField*(results: seq[SearchResult],
                   field: string): Table[string, seq[SearchResult]] =
  result = initTable[string, seq[SearchResult]]()
  for r in results:
    let key = case field
      of "ext", "type": r.fileType
      of "lang":        r.lang
      of "modified":    r.modified[0 ..< min(8, len(r.modified))]
      else:             getOrDefault(r.metadata, field, "unknown")
    discard hasKeyOrPut(result, key, @[])
    add(result[key], r)

proc countByField*(results: seq[SearchResult],
                   field: string): Table[string, int] =
  result = initTable[string, int]()
  for r in results:
    let key = case field
      of "ext", "type": r.fileType
      of "lang":        r.lang
      of "modified":    r.modified[0 ..< min(8, len(r.modified))]
      else:             getOrDefault(r.metadata, field, "unknown")
    result[key] = getOrDefault(result, key, 0) + 1

proc sortResults*(results: var seq[SearchResult], mode: SortMode) =
  case mode
  of smRelevance:    sort(results, proc(a, b: SearchResult): int = cmp(b.score, a.score))
  of smAlphaAsc:     sort(results, proc(a, b: SearchResult): int = cmp(a.path, b.path))
  of smAlphaDesc:    sort(results, proc(a, b: SearchResult): int = cmp(b.path, a.path))
  of smDateDesc:     sort(results, proc(a, b: SearchResult): int = cmp(b.modified, a.modified))
  of smDateAsc:      sort(results, proc(a, b: SearchResult): int = cmp(a.modified, b.modified))
  of smSizeDesc:     sort(results, proc(a, b: SearchResult): int = cmp(b.fileSize, a.fileSize))
  of smSizeAsc:      sort(results, proc(a, b: SearchResult): int = cmp(a.fileSize, b.fileSize))
  of smGeoProximity: sort(results, proc(a, b: SearchResult): int = cmp(a.geoDistance, b.geoDistance))

proc filterByScore*(results: seq[SearchResult],
                    minPercent: int = 0,
                    minScore: float = 0.0): seq[SearchResult] =
  filterIt(results, it.percent >= minPercent and it.score >= minScore)

proc paginateResults*(results: seq[SearchResult],
                      page: int, perPage: int): seq[SearchResult] =
  let
    s = max(0, (page - 1) * perPage)
    e = min(len(results), s + perPage)
  if s >= len(results): return @[]
  results[s ..< e]

proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult] =
  var seen: HashSet[string]
  result = @[]
  for r in results:
    if containsOrIncl(seen, r.path): continue
    add(result, r)

proc topN*(results: seq[SearchResult], n: int): seq[SearchResult] =
  results[0 ..< min(n, len(results))]

# =============================================================================
# 9. УТИЛИТЫ
# =============================================================================

proc stemWord*(w: IndexWorker, word: string): string =
  translateXapian:
    result = $stemWord(w.stem, cstring(word))

proc stemWord*(w: SearchWorker, word: string): string =
  translateXapian:
    result = $stemWord(w.stem, cstring(word))

proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float,
                                            terms: int64] =
  ## Возвращает статистику индекса. Поле docs читается через WritableDatabase
  ## (кэш); для актуального значения сразу после удаления используйте
  ## getDocCountFresh(w). Подсчёт термов — полный проход по словарю (O(N)).
  translateXapian:
    result.docs   = uint64(getDoccount(w.db))
    result.avgLen = getAvlength(w.db)
    var
      count: int64 = 0
      it = alltermsBegin(w.db)
    let e  = alltermsEnd(w.db)
    while it != e:
      inc count
      inc(it)
    result.terms = count

proc printIndexStats*(w: IndexWorker) =
  let
    (docs, avgLen, terms) = getIndexStats(w)
    totalLen = uint64(getTotalLength(w.db))
  echo &"📊 Индекс: {docs} документов | {terms} термов | Средняя длина: {avgLen:.1f} | Суммарная длина: {totalLen}"

proc getDatabaseInfo*(w: SearchWorker): tuple[
    docs: uint64, avgLen: float, totalLength: uint64,
    uuid: string, hasPositions: bool] =
  ## Возвращает сводную информацию о базе (только чтение).
  translateXapian:
    result.docs         = uint64(getDoccount(w.db))
    result.avgLen       = getAvlength(w.db)
    result.totalLength  = uint64(getTotalLength(w.db))
    result.hasPositions = hasPositions(w.db)
  # In-memory база не имеет UUID (UnimplementedError).
  try: result.uuid = $getUUID(w.db)
  except XapianError: result.uuid = ""

proc validateIndex*(w: IndexWorker): bool = getDocCount(w) > 0
proc validateIndex*(w: SearchWorker): bool = getDocCount(w) > 0

proc getSupportedExtensions*(): seq[string] =
  defaultIndexOptions().extensions

proc parseQueryString*(w: SearchWorker, raw: string,
                       mode: SearchMode = smBoolean): XapianQuery =
  buildXapianQuery(w.qparser, w.stem, raw, mode)

proc getStemLanguages*(): string =
  $getAvailableLanguages()

proc getMSetTermInfo*(w: SearchWorker, queryStr: string,
                      mode: SearchMode = smExact
                     ): Table[string, tuple[freq: uint64, weight: float]] =
  ## Возвращает частоту и вес каждого терма запроса в последней выдаче.
  ## Полезно для отладки весовой функции и анализа релевантности.
  result = initTable[string, tuple[freq: uint64, weight: float]]()
  let query = buildXapianQuery(w.qparser, w.stem, queryStr, mode)
  translateXapian:
    var enq = newEnquire(w.db)
    setQuery(enq, query)
    var mset = getMSet(enq, XapianDbCount(0), XapianDbCount(w.opts.maxResults))
    # Термы берём у самого Query (у QueryParser такого метода в Xapian нет).
    var it = getUniqueTermsBegin(query)
    let e  = getUniqueTermsEnd(query)
    while it != e:
      let
        t = $getTerm(it)
        freq   = uint64(getMSetTermFreq(mset, cstring(t)))
        weight = getMSetTermWeight(mset, cstring(t))
      result[t] = (freq: freq, weight: weight)
      inc(it)

template metadataKeysOf(dbExpr: untyped, prefix: string): seq[string] =
  var keys: seq[string] = @[]
  translateXapian:
    var it = if len(prefix) > 0: metadataKeysBegin(dbExpr, cstring(prefix))
             else:               metadataKeysBegin(dbExpr)
    let e  = metadataKeysEnd(dbExpr)
    while it != e:
      add(keys, $getTerm(it))
      inc(it)
  keys

proc iterateMetadataKeys*(w: SearchWorker,
                           prefix: string = ""): seq[string] =
  ## Перечисляет все ключи пользовательских метаданных базы.
  metadataKeysOf(w.db, prefix)

proc iterateMetadataKeys*(w: IndexWorker,
                           prefix: string = ""): seq[string] =
  ## Перечисляет все ключи пользовательских метаданных базы (writable).
  metadataKeysOf(w.db, prefix)

proc iterateSynonymKeys*(w: SearchWorker,
                          prefix: string = ""): seq[string] =
  ## Перечисляет все термы, для которых заданы синонимы.
  result = @[]
  try:
    var it = if len(prefix) > 0: synonymKeysBegin(w.db, cstring(prefix))
             else:               synonymKeysBegin(w.db)
    let e  = synonymKeysEnd(w.db)
    while it != e:
      add(result, $getTerm(it))
      inc(it)
  except XapianError:
    discard  # backend без синонимов (in-memory)

proc getSynonyms*(w: SearchWorker, term: string): seq[string] =
  ## Возвращает список синонимов для заданного терма.
  result = @[]
  try:
    var it = synonymsBegin(w.db, cstring(term))
    let e  = synonymsEnd(w.db, cstring(term))
    while it != e:
      add(result, $getTerm(it))
      inc(it)
  except XapianError:
    discard

proc getDocumentUniqueTermCount*(w: SearchWorker, docId: uint64): uint64 =
  ## Число уникальных термов в документе.
  translateXapian:
    result = uint64(getUniqueTerms(w.db, XapianDocId(docId)))

proc getDocumentLength*(w: SearchWorker, docId: uint64): uint64 =
  ## Суммарная длина документа (wdf всех термов).
  translateXapian:
    result = uint64(getDocLength(w.db, XapianDocId(docId)))

# =============================================================================
# Реэкспорт часто нужных функций libXapian
# =============================================================================

proc xapianVersion*(): string =
  ## Возвращает версию Xapian в виде строки Nim (напр. "2.2.1").
  $xapianVersionString()

proc xapianVersionTuple*(): tuple[major, minor, rev: int] =
  ## Возвращает версию Xapian как кортеж (major, minor, revision).
  (int(xapianMajorVersion()), int(xapianMinorVersion()), int(xapianRevision()))





