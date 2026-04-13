# docsWorker.nim
# Высокоуровневый API для индексации и поиска через Xapian (1.4.x).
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

import std/[strutils, os, tables, sequtils, times, json,
            algorithm, hashes, terminal, options, strformat, sets, unicode]
import libXapian

# =============================================================================
# 🔀 МОСТ ИСКЛЮЧЕНИЙ C++ → Nim
#
# Xapian бросает C++ исключения (Xapian::Error и наследники).
# При «nim cpp» каждый .nim компилируется в отдельную единицу трансляции;
# стандартный Nim except НЕ перехватывает C++ исключения — при попытке
# reraise Nim падает с ReraiseDefect.
#
# Решение: определяем C++ функции с настоящим try/catch прямо здесь
# (в той же единице трансляции, где они используются), сохраняем
# результат в thread_local буфер, а Nim после каждого опасного вызова
# проверяет флаг через raiseIfXapianError() и бросает обычный
# CatchableError (XapianCppError), перехватываемый стандартным except.
# =============================================================================
{.emit: """
#include <xapian.h>
#include <string>

static thread_local bool        _xap_exc_pending = false;
static thread_local std::string _xap_exc_msg;

extern "C" {
  bool        xapian_check_exception()     { return _xap_exc_pending; }
  const char* xapian_last_exc_msg()        { return _xap_exc_msg.c_str(); }
  void        xapian_clear_exception()     { _xap_exc_pending = false; _xap_exc_msg.clear(); }

  /* Обёртка index_text — ловит Xapian::Error */
  void xapian_index_text_safe(Xapian::TermGenerator* tg,
                               const char* text,
                               unsigned wdfinc,
                               const char* prefix) {
    _xap_exc_pending = false;
    try   { tg->index_text(std::string(text), wdfinc, std::string(prefix)); }
    catch (const Xapian::Error& e) {
      _xap_exc_pending = true;
      _xap_exc_msg = e.get_description();
    }
  }

  /* Обёртка replace_document — ловит Xapian::Error.
     Принимает Document по значению: Nim передаёт value-тип, не указатель. */
  unsigned xapian_replace_doc_safe(Xapian::WritableDatabase* db,
                                    const char* unique_term,
                                    Xapian::Document doc) {
    _xap_exc_pending = false;
    try   { return db->replace_document(std::string(unique_term), doc); }
    catch (const Xapian::Error& e) {
      _xap_exc_pending = true;
      _xap_exc_msg = e.get_description();
      return 0;
    }
  }

  /* MSet::snippet() без стеммера.
     Возвращает указатель на thread_local буфер — действителен до следующего
     вызова этой функции в том же потоке. */
  const char* xapian_mset_snippet(const Xapian::MSet* mset,
                                   const char* text,
                                   size_t length,
                                   unsigned flags,
                                   const char* hi_start,
                                   const char* hi_end,
                                   const char* omit) {
    static thread_local std::string _snip_buf;
    _snip_buf = mset->snippet(std::string(text), length, Xapian::Stem(),
                               flags, std::string(hi_start),
                               std::string(hi_end), std::string(omit));
    return _snip_buf.c_str();
  }

  /* MSet::snippet() с явным стеммером (передаётся по значению). */
  const char* xapian_mset_snippet_stem(const Xapian::MSet* mset,
                                        const char* text,
                                        Xapian::Stem stem,
                                        size_t length,
                                        unsigned flags,
                                        const char* hi_start,
                                        const char* hi_end,
                                        const char* omit) {
    static thread_local std::string _snip_buf;
    _snip_buf = mset->snippet(std::string(text), length, stem,
                               flags, std::string(hi_start),
                               std::string(hi_end), std::string(omit));
    return _snip_buf.c_str();
  }
}
""".}

{.emit: """
#include <xapian.h>
#include <string>
#include <sstream>

// Строит AND-запрос по стеммированным формам слов text (разделены пробелами).
// STEM_ALL не пишет Z-префикс, поэтому ищем по голым стеммированным формам.
Xapian::Query build_exact_query(Xapian::Stem& stem, const char* text) {
    std::istringstream ss(text);
    std::string word;
    std::vector<Xapian::Query> parts;
    while (ss >> word) {
        // Xapian Stem::operator() принимает std::string
        std::string stemmed = stem(word);
        if (!stemmed.empty())
            parts.push_back(Xapian::Query(stemmed));
    }
    if (parts.empty())   return Xapian::Query();
    if (parts.size()==1) return parts[0];
    return Xapian::Query(Xapian::Query::OP_AND, parts.begin(), parts.end());
}
""".}

# -----------------------------------------------------------------------------
# Объявления Nim для C-функций моста исключений, определённых в {.emit.} выше.
# {.importc.} связывает Nim-имя с символом из extern "C" блока;
# {.nodecl.} подавляет повторное forward-объявление (символ уже есть из emit).
# Без этих строк компилятор Nim не знает об этих именах — отсюда и была ошибка
# «undeclared identifier: 'xapianCheckException'».
# -----------------------------------------------------------------------------
proc xapianCheckException(): bool
  {.importc: "xapian_check_exception", nodecl.}

proc xapianLastExcMsg(): cstring
  {.importc: "xapian_last_exc_msg", nodecl.}

proc xapianClearException()
  {.importc: "xapian_clear_exception", nodecl.}

# {.importcpp.} для свободной C++-функции: Nim передаёт var T как T& напрямую,
# поэтому шаблон «build_exact_query(#, #)» — без разыменования — корректен.
proc buildExactQuery(stem: var XapianStem, text: cstring): XapianQuery
  {.importcpp: "build_exact_query(#, #)", nodecl.}

proc indexTextSafe(tg: var XapianTermGenerator, text: cstring,
                   wdfinc: XapianTermCount, prefix: cstring)
  {.importc: "xapian_index_text_safe", nodecl.}

proc replaceDocumentSafe(db: var XapianWritableDatabase,
                          uniqueTerm: cstring,
                          doc: XapianDocument): XapianDocId
  {.importc: "xapian_replace_doc_safe", nodecl.}

# MSet::snippet() мосты — реализованы в {.emit.} выше как extern "C".
# Nim передаёт XapianMSet по значению; функции принимают его по указателю,
# поэтому вызов идёт через addr чтобы не копировать объект.
proc msetSnippetC(mset: ptr XapianMSet, text: cstring,
                  length: csize_t, flags: cuint,
                  hiStart, hiEnd, omit: cstring): cstring
  {.importc: "xapian_mset_snippet", nodecl.}

proc msetSnippetStemC(mset: ptr XapianMSet, text: cstring,
                      stem: XapianStem, length: csize_t, flags: cuint,
                      hiStart, hiEnd, omit: cstring): cstring
  {.importc: "xapian_mset_snippet_stem", nodecl.}

type XapianCppError* = object of CatchableError

proc raiseIfXapianError*() {.inline.} =
  ## Вызывается после каждого indexTextSafe / replaceDocumentSafe.
  ## Если C++ поймал Xapian::Error — превращает его в Nim CatchableError.
  if xapianCheckException():
    let msg = $xapianLastExcMsg()
    xapianClearException()
    raise newException(XapianCppError, msg)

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

  SearchWorker* = ref object
    ## Только чтение; можно открывать несколько параллельно.
    dbPath*:  string
    db*:      XapianDatabase
    opts*:    IndexOptions
    stem*:    XapianStem
    qparser*: XapianQueryParser

type
  DocMeta = object
    path, title, mtime, lang, fileType, hash: string
    size: int64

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

proc setupQueryParser(qp: var XapianQueryParser, db: XapianDatabase,
                      stem: XapianStem) =
  setDatabase(qp, db)
  setStemmer(qp, stem)
  setStemStrategy(qp, STEM_ALL)  # FIX: STEM_SOME применяет стемминг только к
                                  # lowercase-латинице; для кириллицы нужен STEM_ALL
  setDefaultOp(qp, QUERY_OP_AND)
  addBooleanPrefix(qp, "path", PREFIX_PATH.cstring)
  addBooleanPrefix(qp, "ext",  PREFIX_EXT.cstring)
  addBooleanPrefix(qp, "lang", PREFIX_LANG.cstring)
  addBooleanPrefix(qp, "type", PREFIX_TYPE.cstring)
  addPrefix(qp, "title", PREFIX_TITLE.cstring)

proc setupQueryParserW(qp: var XapianQueryParser,
                       stem: XapianStem) =
  setStemmer(qp, stem)
  setStemStrategy(qp, STEM_ALL)  # FIX: аналогично
  setDefaultOp(qp, QUERY_OP_AND)
  addBooleanPrefix(qp, "path", PREFIX_PATH.cstring)
  addBooleanPrefix(qp, "ext",  PREFIX_EXT.cstring)
  addBooleanPrefix(qp, "lang", PREFIX_LANG.cstring)
  addBooleanPrefix(qp, "type", PREFIX_TYPE.cstring)
  addPrefix(qp, "title", PREFIX_TITLE.cstring)

proc newIndexWorker*(path: string,
                     opts: IndexOptions = defaultIndexOptions()): IndexWorker =
  result = IndexWorker(dbPath: path, opts: opts)
  result.db      = newWritableDatabase(path.cstring, DB_CREATE_OR_OPEN)
  result.stem    = newStem(opts.stemLang.cstring)
  result.tgen    = newTermGenerator()
  result.qparser = newQueryParser()
  setStemmer(result.tgen, result.stem)
  setStemStrategy(result.tgen, STEM_ALL)  # FIX: STEM_ALL для корректной индексации кириллицы
  setDatabase(result.tgen, result.db)
  setupQueryParserW(result.qparser, result.stem)

proc newSearchWorker*(path: string,
                      stemLang: string = "russian"): SearchWorker =
  result = SearchWorker(dbPath: path)
  result.opts = defaultIndexOptions()
  result.opts.stemLang = stemLang
  result.db      = newDatabase(path.cstring)
  result.stem    = newStem(stemLang.cstring)
  result.qparser = newQueryParser()
  setupQueryParser(result.qparser, result.db, result.stem)

proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker =
  ## In-memory база — для тестов и временных задач.
  result = IndexWorker(dbPath: ":memory:", opts: opts)
  result.db      = newInMemoryDatabase()
  result.stem    = newStem(opts.stemLang.cstring)
  result.tgen    = newTermGenerator()
  result.qparser = newQueryParser()
  setStemmer(result.tgen, result.stem)
  setStemStrategy(result.tgen, STEM_ALL)  # FIX: STEM_ALL для корректной индексации кириллицы
  setDatabase(result.tgen, result.db)
  setupQueryParserW(result.qparser, result.stem)

proc close*(w: IndexWorker) =
  commit(w.db)
  close(w.db)

proc close*(w: SearchWorker) =
  close(w.db)

proc getDocCount*(w: IndexWorker): uint64 = getDoccount(w.db).uint64
proc getDocCount*(w: SearchWorker): uint64 = getDoccount(w.db).uint64
proc getAverageLength*(w: SearchWorker): float = getAvlength(w.db)
proc getLastDocId*(w: IndexWorker): uint64 = getLastdocid(w.db).uint64

proc getMetadata*(w: IndexWorker, key: string): string =
  $getMetadata(w.db, key.cstring)
proc setMetadata*(w: IndexWorker, key: string, value: string) =
  setMetadata(w.db, key.cstring, value.cstring)

proc termExists*(w: SearchWorker, term: string): bool =
  termExists(w.db, term.cstring)
proc getTermFreq*(w: SearchWorker, term: string): uint64 =
  getTermfreq(w.db, term.cstring).uint64

proc getSpellingSuggestion*(w: SearchWorker, word: string): string =
  ## Исправление орфографии (get_spelling_suggestion в Xapian 1.4.x).
  $getSpellingSuggestion(w.db, word.cstring)

# =============================================================================
# 2. ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ — ФАЙЛЫ
# =============================================================================

proc getFileDocMeta(filePath: string): DocMeta =
  result.path     = filePath
  result.fileType = splitFile(filePath).ext.toLowerAscii
  result.title    = splitFile(filePath).name
  try:
    let info    = getFileInfo(filePath)
    result.size  = info.size
    result.mtime = format(info.lastWriteTime, "yyyyMMddHHmmss")
    result.hash  = toHex(hash(filePath) and 0x7FFFFFFF)
  except CatchableError:
    result.mtime = "00000000000000"
    result.hash  = "00000000"

proc shouldSkip*(filePath: string, opts: IndexOptions): bool =
  let (dir, name, _) = splitFile(filePath)
  if opts.ignoreHidden and name.startsWith("."): return true
  for ign in opts.ignoreDirs:
    if ign in dir.split({DirSep, AltSep}): return true
  if opts.minFileSize > 0 or opts.maxFileSize > 0:
    try:
      let sz = getFileSize(filePath)
      if opts.minFileSize > 0 and sz < opts.minFileSize: return true
      if opts.maxFileSize > 0 and sz > opts.maxFileSize: return true
    except CatchableError: discard
  return false

proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string] =
  if exts.len == 0: return files
  let allowed = exts.mapIt("." & it.toLowerAscii)
  files.filterIt(splitFile(it).ext.toLowerAscii in allowed)

proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string] =
  result = @[]
  if fileExists(path): return @[path]
  if not dirExists(path): return result
  for entry in walkDir(path, relative = false):
    if shouldSkip(entry.path, opts): continue
    case entry.kind
    of pcDir:
      if recursive: result.add scanFiles(entry.path, true, opts)
    of pcFile:
      result.add entry.path
    of pcLinkToFile:
      if opts.followSymlinks: result.add entry.path
    of pcLinkToDir:
      if opts.followSymlinks and recursive:
        result.add scanFiles(expandSymlink(entry.path), true, opts)

proc extractText*(filePath: string): string =
  let ext = splitFile(filePath).ext.toLowerAscii
  var raw = ""
  try: raw = readFile(filePath)
  except CatchableError: return ""
  case ext
  of ".html", ".htm", ".xml":
    var inTag = false
    var res = newStringOfCap(raw.len)
    for ch in raw:
      if   ch == '<': inTag = true
      elif ch == '>': inTag = false; res.add(' ')
      elif not inTag: res.add(ch)
    return res.strip.multiReplace([("\n", " "), ("\r", " "), ("  ", " ")])
  of ".json":
    var res = newStringOfCap(raw.len)
    var inStr = false
    for ch in raw:
      if ch == '"': inStr = not inStr
      elif inStr and ch notin {'{', '}', '[', ']', ':', ','}: res.add(ch)
    return res.strip
  else:
    return raw

# =============================================================================
# 3. ИНДЕКСАЦИЯ ДОКУМЕНТОВ
# =============================================================================

proc buildDocument(w: IndexWorker, meta: DocMeta,
                   content: string): XapianDocument =
  var doc = newDocument()
  let stored = content[0 .. min(content.len - 1, 65535)]
  setData(doc, stored.cstring)
  addValue(doc, SLOT_PATH,  meta.path.cstring)
  addValue(doc, SLOT_MTIME, meta.mtime.cstring)
  addValue(doc, SLOT_SIZE,  sortableSerialise(meta.size.cdouble))
  addValue(doc, SLOT_TITLE, meta.title.cstring)
  addValue(doc, SLOT_LANG,  meta.lang.cstring)
  addValue(doc, SLOT_TYPE,  meta.fileType.cstring)
  # Путь хранится в SLOT_PATH (value-слот) — он поддерживает произвольные
  # байты. Boolean-терм PREFIX_PATH намеренно опущен: Xapian ограничивает
  # длину терма 245 байтами, а percent-encoded кириллический путь легко
  # превышает этот лимит. Уникальность документа обеспечивает PREFIX_HASH.
  addBooleanTerm(doc, (PREFIX_EXT   & meta.fileType).cstring)
  addBooleanTerm(doc, (PREFIX_HASH  & meta.hash).cstring)
  addBooleanTerm(doc, (PREFIX_LANG  & meta.lang).cstring)
  # FIX: используем безопасные обёртки — они ловят C++ Xapian::Error
  # и сохраняют в thread_local буфер; raiseIfXapianError() переводит
  # их в обычный Nim CatchableError (XapianCppError).
  setDocument(w.tgen, doc)
  indexTextSafe(w.tgen, meta.title.cstring, 10, PREFIX_TITLE.cstring)
  raiseIfXapianError()
  increaseTermpos(w.tgen, 100)
  if content.len > 0:
    indexTextSafe(w.tgen, content.cstring, 1, "")
    raiseIfXapianError()
  return doc

proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "",
                    lang: string = ""): XapianDocId {.discardable.} =
  ## Индексирует произвольный документ (uri, content).
  ## Если документ с данным путём существует — заменяет его.
  var meta = DocMeta(
    path:     path,
    title:    if title.len > 0: title else: splitFile(path).name,
    fileType: splitFile(path).ext.toLowerAscii,
    lang:     if lang.len > 0: lang else: w.opts.stemLang,
    mtime:    format(now(), "yyyyMMddHHmmss"),
    hash:     toHex(hash(path) and 0x7FFFFFFF)
  )
  # Уникальный терм через хеш — ASCII-безопасно при кириллических путях
  let doc = buildDocument(w, meta, content)
  result = replaceDocumentSafe(w.db, (PREFIX_HASH & meta.hash).cstring, doc)
  raiseIfXapianError()

proc indexFile*(w: IndexWorker, filePath: string): bool =
  ## Индексирует один файл с диска. Возвращает true при успехе.
  if shouldSkip(filePath, w.opts) or not fileExists(filePath): return false
  let meta    = getFileDocMeta(filePath)
  let content = extractText(filePath)
  if content.len < 2: return false
  # Уникальный терм для replace_document формируем через хеш пути —
  # это гарантирует ASCII-совместимость терма при любых символах в пути
  # (кириллица, пробелы, спецсимволы). Сырой путь с кириллицей вызывал
  # Xapian::InvalidArgumentError внутри replace_document.
  # Полный путь по-прежнему хранится в SLOT_PATH и булевом термине P.
  let uniqueTerm = PREFIX_HASH & meta.hash
  try:
    let doc = buildDocument(w, meta, content)
    discard replaceDocumentSafe(w.db, uniqueTerm.cstring, doc)
    raiseIfXapianError()
  except CatchableError:
    # XapianCppError (от raiseIfXapianError) и любые другие Nim-ошибки —
    # пропускаем файл, продолжаем индексацию.
    return false
  return true

proc indexDirectory*(w: IndexWorker, dirPath: string,
                     recursive: bool = true): int =
  ## Индексирует все подходящие файлы в директории.
  ## Возвращает количество успешно проиндексированных файлов.
  let files    = scanFiles(dirPath, recursive, w.opts)
  let filtered = filterByExtension(files, w.opts.extensions)
  result = 0
  for f in filtered:
    if indexFile(w, f): inc result
  commit(w.db)

proc indexDirectoryProgress*(w: IndexWorker, dirPath: string,
                              recursive: bool = true,
                              onProgress: proc(done, total: int,
                                               path: string)): int =
  ## Индексирует директорию с вызовом onProgress после каждого файла.
  ## onProgress вызывается для каждого файла независимо от результата
  ## индексации; result содержит число успешно проиндексированных файлов.
  let files    = scanFiles(dirPath, recursive, w.opts)
  let filtered = filterByExtension(files, w.opts.extensions)
  result = 0
  for i, f in filtered:
    if indexFile(w, f): inc result
    onProgress(i + 1, filtered.len, f)
  commit(w.db)

proc indexStrings*(w: IndexWorker, docs: seq[(string, string)]) =
  ## Индексирует последовательность (uri, content).
  for (uri, content) in docs:
    discard indexDocument(w, uri, content)
  commit(w.db)

proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.} =
  ## Удаляет документ по пути. Возвращает true если документ существовал.
  ## Поиск по PREFIX_HASH & hash(path) — стабильный ASCII-терм,
  ## не зависящий от длины пути или наличия кириллики.
  # Уникальный терм = PREFIX_HASH & hash(path) — та же формула что в
  # getFileDocMeta/indexDocument. Хеш стабилен (только от пути).
  let term = (PREFIX_HASH & toHex(hash(path) and 0x7FFFFFFF)).cstring
  result = termExists(w.db, term)
  if result:
    deleteDocument(w.db, term)
    commit(w.db)

proc deleteDocumentById*(w: IndexWorker, docId: uint64) =
  ## Удаляет документ по числовому id.
  deleteDocument(w.db, XapianDocId(docId))
  commit(w.db)

proc getDocCountFresh*(w: IndexWorker): uint64 =
  ## Возвращает актуальное число документов, читая через отдельный
  ## XapianDatabase. В отличие от getDocCount, не зависит от кэша
  ## WritableDatabase и корректно отражает результат сразу после удаления.
  ## Недоступно для in-memory баз (dbPath == ":memory:").
  if w.dbPath == ":memory:": return getDoccount(w.db).uint64
  var roDB = newDatabase(w.dbPath.cstring)
  result = getDoccount(roDB).uint64
  close(roDB)

proc clearIndex*(w: IndexWorker) =
  ## Полностью пересоздаёт базу.
  commit(w.db)
  close(w.db)
  removeDir(w.dbPath)
  w.db = newWritableDatabase(w.dbPath.cstring, DB_CREATE_OR_OPEN)
  setupQueryParserW(w.qparser, w.stem)

proc commitIndex*(w: IndexWorker) = commit(w.db)

proc addSpelling*(w: IndexWorker, word: string, freq: int = 1) =
  addSpelling(w.db, word.cstring, XapianTermCount(freq))

proc addSynonym*(w: IndexWorker, term: string, synonym: string) =
  addSynonym(w.db, term.cstring, synonym.cstring)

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

proc buildXapianQuery(qp: var XapianQueryParser, stem: var XapianStem,
                      text: string, mode: SearchMode): XapianQuery =
  case mode
  of smExact:
    # Построение через C++ helper — избегает проблем с копированием XapianQuery в Nim
    buildExactQuery(stem, text.cstring)
  of smBoolean:
    parseQuery(qp, text.cstring,
               cuint(FLAG_BOOLEAN or FLAG_BOOLEAN_ANY_CASE or FLAG_LOVEHATE))
  of smPhrase:
    parseQuery(qp, text.cstring, cuint(FLAG_PHRASE or FLAG_STEMMING))
  of smFuzzy:
    parseQuery(qp, text.cstring,
               cuint(FLAG_PARTIAL or FLAG_WILDCARD or FLAG_STEMMING or
                     FLAG_SPELLING_CORRECTION))
  of smNear:
    parseQuery(qp, text.cstring, cuint(FLAG_STEMMING))

proc buildFieldQuery*(qp: var XapianQueryParser, field, value: string): XapianQuery =
  parseQuery(qp, (field & ":" & value).cstring, cuint(FLAG_DEFAULT))

proc buildValueRangeQuery*(slot: XapianSlot, lo, hi: string): XapianQuery =
  newQueryValueRange(slot, lo.cstring, hi.cstring)

proc buildValueGeQuery*(slot: XapianSlot, value: string): XapianQuery =
  newQueryValueGe(slot, value.cstring)

proc buildValueLeQuery*(slot: XapianSlot, value: string): XapianQuery =
  newQueryValueLe(slot, value.cstring)

proc buildDateRangeQuery*(after, before: string): XapianQuery =
  ## Поиск по диапазону дат; формат "yyyyMMddHHmmss".
  buildValueRangeQuery(SLOT_MTIME, after, before)

proc buildSizeRangeQuery*(minBytes, maxBytes: int64): XapianQuery =
  newQueryValueRange(SLOT_SIZE,
    sortableSerialise(minBytes.cdouble),
    sortableSerialise(maxBytes.cdouble))

proc buildExtensionQuery*(ext: string): XapianQuery =
  let e = if ext.startsWith("."): ext else: "." & ext
  newQuery((PREFIX_EXT & e).cstring)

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
                    enq: ptr XapianEnquire = nil): seq[SearchResult] =
  result = @[]
  var it    = msetBegin(mset)
  let eIt   = msetEnd(mset)
  var count = 0
  while it != eIt and (limit <= 0 or count < limit):
    var r  = SearchResult()
    let doc = getDocument(it)
    r.docId   = getDocId(doc).uint64
    r.score   = getWeight(it)
    r.percent = getPercent(it)
    r.rank    = getRank(it).uint64
    # FIX: getValue использует thread_local буфер (см. libXapian.nim) — каждый
    # вызов перезаписывает один и тот же буфер. Конвертируем в Nim string ($)
    # сразу после каждого вызова, строго по одному, иначе предыдущий результат
    # будет затёрт следующим вызовом getValue/getData.
    let slotPath  = getValue(doc, SLOT_PATH);  r.path     = $slotPath
    let slotMtime = getValue(doc, SLOT_MTIME); r.modified = $slotMtime
    let slotTitle = getValue(doc, SLOT_TITLE); r.title    = $slotTitle
    let slotLang  = getValue(doc, SLOT_LANG);  r.lang     = $slotLang
    let slotType  = getValue(doc, SLOT_TYPE);  r.fileType = $slotType
    let rawData   = getData(doc)
    let data      = $rawData
    if useNativeSnippet and data.len > 0:
      # MSet::snippet() использует позиционную информацию из индекса
      # и стемминг для точного совпадения с запросом; поддерживает HTML-разметку.
      # Вызываем через C-мост (extern "C"), передавая MSet по указателю.
      r.snippet = $msetSnippetStemC(addr mset, data.cstring, stem,
                                    csize_t(snippetLength),
                                    cuint(SNIPPET_BACKGROUND_MODEL or SNIPPET_EXHAUSTIVE),
                                    "<b>", "</b>", "...")
    else:
      r.snippet  = generateSnippet(data, "", 200)
    let sizeStr = $getValue(doc, SLOT_SIZE)
    if sizeStr.len > 0:
      try: r.fileSize = sortableUnserialise(sizeStr.cstring).int64
      except CatchableError: discard
    # Совпавшие термы запроса (только если запрошено и Enquire доступен)
    if withTerms and enq != nil:
      r.matchingTerms = @[]
      var tit = getMatchingTermsBegin(enq[], it)
      let te  = getMatchingTermsEnd(enq[], it)
      while tit != te:
        r.matchingTerms.add $getTerm(tit)
        inc(tit)
    result.add r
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
                  geoKeyMaker: ptr XapianLatLongDistanceKeyMaker = nil
                 ): (seq[SearchResult], SearchStats) =
  ## Низкоуровневый поиск с готовым запросом.
  ## geoKeyMaker: если задан, сортировка smGeoProximity переключается на него.
  var enq = newEnquire(db)
  setQuery(enq, query)
  applyWeightScheme(enq, scheme)
  case sortMode
  of smRelevance:    setDocidOrder(enq, DOCID_ORDER_DONT_CARE)
  of smDateDesc:     setSortByValueThenRelevance(enq, SLOT_MTIME, false)
  of smDateAsc:      setSortByValueThenRelevance(enq, SLOT_MTIME, true)
  of smSizeDesc:     setSortByValueThenRelevance(enq, SLOT_SIZE, false)
  of smSizeAsc:      setSortByValueThenRelevance(enq, SLOT_SIZE, true)
  of smAlphaAsc:     setSort(enq, SLOT_PATH, true)
  of smAlphaDesc:    setSort(enq, SLOT_PATH, false)
  of smGeoProximity:
    if geoKeyMaker != nil:
      setSortByKey(enq, cast[ptr XapianKeyMaker](geoKeyMaker), true)
    else:
      setDocidOrder(enq, DOCID_ORDER_DONT_CARE)
  let t0   = cpuTime()
  var mset = getMSet(enq, XapianDbCount(first), XapianDbCount(maxItems),
                     XapianDbCount(max(checkAtLeast, maxItems * 3)))
  let elapsed = (cpuTime() - t0) * 1000.0
  let results = collectResults(mset, maxItems, stem, useNativeSnippet,
                               snippetLength, withTerms,
                               if withTerms: addr enq else: nil)
  let stats = SearchStats(
    totalLower:     getMatchesLowerBound(mset).uint64,
    totalEstimated: getMatchesEstimated(mset).uint64,
    totalUpper:     getMatchesUpperBound(mset).uint64,
    returnedCount:  results.len,
    queryTimeMs:    elapsed,
    maxWeight:      getMaxAttained(mset)
  )
  (results, stats)

proc search*(w: SearchWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance,
             withTerms: bool = false
            ): (seq[SearchResult], SearchStats) =
  ## Главная функция поиска для SearchWorker.
  let lim   = if limit > 0: limit else: w.opts.maxResults
  let query = buildXapianQuery(w.qparser, w.stem, queryStr, mode)
  var (results, stats) = searchQuery(w.db, query, w.stem, first, lim,
                                     sortMode = sortMode,
                                     scheme = w.opts.weightScheme,
                                     useNativeSnippet = w.opts.useNativeSnippet,
                                     snippetLength = w.opts.snippetLength,
                                     withTerms = withTerms)
  # FIX: getSpellingSuggestion — правильное имя для Xapian 1.4.x
  stats.correctedQuery = $getSpellingSuggestion(w.db, queryStr.cstring)
  (results, stats)

proc search*(w: IndexWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance,
             withTerms: bool = false
            ): (seq[SearchResult], SearchStats) =
  let lim   = if limit > 0: limit else: w.opts.maxResults
  var roDB  = newDatabase(w.dbPath.cstring)
  var tmpQP = newQueryParser()
  setupQueryParser(tmpQP, roDB, w.stem)
  let query = buildXapianQuery(tmpQP, w.stem, queryStr, mode)
  var (results, stats) = searchQuery(roDB, query, w.stem, first, lim,
                                     sortMode = sortMode,
                                     scheme = w.opts.weightScheme,
                                     useNativeSnippet = w.opts.useNativeSnippet,
                                     snippetLength = w.opts.snippetLength,
                                     withTerms = withTerms)
  stats.correctedQuery = $getSpellingSuggestion(roDB, queryStr.cstring)
  (results, stats)

proc searchByField*(w: SearchWorker, field, value: string,
                    limit: int = -1): (seq[SearchResult], SearchStats) =
  let lim = if limit > 0: limit else: w.opts.maxResults
  let q   = buildFieldQuery(w.qparser, field, value)
  searchQuery(w.db, q, w.stem, 0, lim)

proc searchByPath*(w: SearchWorker,
                   pathPattern: string): (seq[SearchResult], SearchStats) =
  ## Поиск по SLOT_PATH через ValueGE — работает с любыми символами в пути.
  let q = newQueryValueGe(SLOT_PATH, pathPattern.cstring)
  searchQuery(w.db, q, w.stem, 0, w.opts.maxResults)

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
  if ext.len > 0:
    q = filterQuery(q, buildExtensionQuery(ext))
  if dateAfter.len > 0 or dateBefore.len > 0:
    let da = if dateAfter.len  > 0: dateAfter  else: "00000000000000"
    let db = if dateBefore.len > 0: dateBefore else: "99991231235959"
    q = filterQuery(q, buildDateRangeQuery(da, db))
  searchQuery(w.db, q, w.stem, 0, lim)

proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult] =
  try:
    let doc = getDocument(w.db, XapianDocId(docId))
    # FIX: thread_local буфер — один вызов за раз, сразу конвертируем в string
    let sPath  = $getValue(doc, SLOT_PATH)
    let sTitle = $getValue(doc, SLOT_TITLE)
    let sMtime = $getValue(doc, SLOT_MTIME)
    let sLang  = $getValue(doc, SLOT_LANG)
    let sType  = $getValue(doc, SLOT_TYPE)
    let sData  = $getData(doc)
    some SearchResult(
      docId:    docId,
      path:     sPath,
      title:    sTitle,
      modified: sMtime,
      lang:     sLang,
      fileType: sType,
      snippet:  sData
    )
  except CatchableError:
    none SearchResult

proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string] =
  result = @[]
  var it = if prefix.len > 0: alltermsBegin(w.db, prefix.cstring)
           else:               alltermsBegin(w.db)
  let e  = alltermsEnd(w.db)
  while it != e:
    result.add $getTerm(it)
    inc(it)

proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string] =
  result = @[]
  var it = termlistBegin(w.db, XapianDocId(docId))
  let e  = termlistEnd(w.db, XapianDocId(docId))
  while it != e:
    result.add $getTerm(it)
    inc(it)

proc expandQuery*(w: SearchWorker, query: XapianQuery,
                  relevantDocIds: seq[uint64],
                  maxTerms: int = 10): seq[string] =
  ## Расширение запроса через ESet (псевдорелевантная обратная связь).
  ## Булевы термы (PREFIX_PATH "P", PREFIX_EXT "E", PREFIX_LANG "L",
  ## PREFIX_TYPE "T", PREFIX_HASH "H", PREFIX_TITLE "S") отфильтровываются:
  ## они засоряли вывод служебными строками вроде "Swiki", "Lrussian", "E".
  const boolPrefixes = ['P', 'E', 'L', 'T', 'H', 'S']
  var rset = newRSet()
  for id in relevantDocIds:
    addDocument(rset, XapianDocId(id))
  var enq = newEnquire(w.db)
  setQuery(enq, query)
  let eset = getESet(enq, XapianDbCount(maxTerms * 3), rset)
  result = @[]
  var it = esetBegin(eset)
  let e  = esetEnd(eset)
  while it != e and result.len < maxTerms:
    let t = $getTerm(it)
    # Пропускаем пустые строки и термы с булевым префиксом
    if t.len > 0 and t[0] notin boolPrefixes:
      result.add t
    inc(it)

proc getMatchingTerms*(w: SearchWorker, query: XapianQuery,
                       docId: uint64): seq[string] =
  ## Возвращает список термов из query, которые встретились в документе docId.
  ## Требует наличия таблицы термлистов (не совместимо с DB_NO_TERMLIST).
  var enq = newEnquire(w.db)
  setQuery(enq, query)
  # getMSet нужен перед get_matching_terms: Enquire должен выполнить поиск.
  # Ищем только один документ чтобы минимизировать накладные расходы.
  discard getMSet(enq, XapianDbCount(0), XapianDbCount(1))
  result = @[]
  var it = getMatchingTermsBegin(enq, XapianDocId(docId))
  let e  = getMatchingTermsEnd(enq, XapianDocId(docId))
  while it != e:
    result.add $getTerm(it)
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
  let baseQuery = buildXapianQuery(w.qparser, w.stem, queryStr, mode)
  let (firstResults, _) = searchQuery(w.db, baseQuery, w.stem,
                                       0, firstPassLimit,
                                       scheme = w.opts.weightScheme)
  if firstResults.len == 0:
    return (firstResults, SearchStats())
  # Расширение: берём id первых результатов как relevance set
  let topIds = firstResults.mapIt(it.docId)
  let expanded = expandQuery(w, baseQuery, topIds, maxTerms = 5)
  if expanded.len == 0:
    return searchQuery(w.db, baseQuery, w.stem, 0, lim,
                       scheme = w.opts.weightScheme,
                       useNativeSnippet = w.opts.useNativeSnippet,
                       snippetLength = w.opts.snippetLength)
  # Строим расширенный запрос: OR оригинального и новых термов
  var expandedQuery = baseQuery
  for term in expanded:
    expandedQuery = queryOr(expandedQuery, newQuery(term.cstring))
  var (results, stats) = searchQuery(w.db, expandedQuery, w.stem, 0, lim,
                                      scheme = w.opts.weightScheme,
                                      useNativeSnippet = w.opts.useNativeSnippet,
                                      snippetLength = w.opts.snippetLength)
  stats.correctedQuery = $getSpellingSuggestion(w.db, queryStr.cstring)
  (results, stats)

# =============================================================================
# 5б. ГЕОПРОСТРАНСТВЕННЫЙ ПОИСК
# =============================================================================

proc addGeoValue*(doc: var XapianDocument, lat, lon: float,
                  slot: XapianSlot = SLOT_GEO) =
  ## Записывает координаты точки в слот документа в формате LatLongCoords.
  ## Вызывайте перед indexDocument/replaceDocument для геопоиска.
  ## Пример: addGeoValue(doc, 55.7558, 37.6176)  # Москва
  var coord  = newLatLongCoord(lat.cdouble, lon.cdouble)
  var coords = newLatLongCoords(coord)
  # serialise() возвращает std::string; .c_str() даёт указатель на него.
  # addValue копирует байты немедленно — dangling pointer не возникает.
  addValue(doc, slot, serialise(coords))

proc indexDocumentWithGeo*(w: IndexWorker, path: string, content: string,
                            lat, lon: float,
                            title: string = "",
                            lang: string = ""): XapianDocId {.discardable.} =
  ## Индексирует документ с географической координатой.
  ## Координата сохраняется в SLOT_GEO и доступна для searchByGeo().
  var meta = DocMeta(
    path:     path,
    title:    if title.len > 0: title else: splitFile(path).name,
    fileType: splitFile(path).ext.toLowerAscii,
    lang:     if lang.len > 0: lang else: w.opts.stemLang,
    mtime:    format(now(), "yyyyMMddHHmmss"),
    hash:     toHex(hash(path) and 0x7FFFFFFF)
  )
  var doc = buildDocument(w, meta, content)
  addGeoValue(doc, lat, lon)
  result = replaceDocumentSafe(w.db, (PREFIX_HASH & meta.hash).cstring, doc)
  raiseIfXapianError()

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
  var center = newLatLongCoords(newLatLongCoord(lat.cdouble, lon.cdouble))
  var metric = newGreatCircleMetric()

  # LatLongDistancePostingSource ограничивает выдачу документами в радиусе
  # и присваивает вес обратно пропорциональный расстоянию.
  # Объект должен жить всё время работы Enquire — держим его на стеке.
  var geoSource = newLatLongDistancePostingSource(
    SLOT_GEO, center, metric, radiusMetres.cdouble)
  # Xapian::Query принимает PostingSource* — используем reinterpret_cast
  let geoQuery = newQueryFromPostingSource(addr geoSource)

  # Если задан текстовый запрос — фильтруем гео-результаты через AND
  let finalQuery =
    if textQuery.len > 0:
      queryAnd(buildXapianQuery(w.qparser, w.stem, textQuery, mode), geoQuery)
    else:
      geoQuery

  var enq = newEnquire(w.db)
  setQuery(enq, finalQuery)
  applyWeightScheme(enq, w.opts.weightScheme)

  # Сортировка по расстоянию через KeyMaker (независимо от веса)
  var keyMaker = newLatLongDistanceKeyMaker(SLOT_GEO, center, metric)
  if sortByDistance:
    setSortByKey(enq, cast[ptr XapianKeyMaker](addr keyMaker), true)

  let t0   = cpuTime()
  var mset = getMSet(enq, XapianDbCount(0), XapianDbCount(lim),
                     XapianDbCount(lim * 3))
  let elapsed = (cpuTime() - t0) * 1000.0
  var stem = w.stem
  let results = collectResults(mset, lim, stem,
                               w.opts.useNativeSnippet, w.opts.snippetLength)
  let stats = SearchStats(
    totalLower:     getMatchesLowerBound(mset).uint64,
    totalEstimated: getMatchesEstimated(mset).uint64,
    totalUpper:     getMatchesUpperBound(mset).uint64,
    returnedCount:  results.len,
    queryTimeMs:    elapsed,
    maxWeight:      getMaxAttained(mset)
  )
  (results, stats)

# =============================================================================
# 6. СНИПЕТЫ И ПОДСВЕТКА
# =============================================================================

proc runeLen(s: string): int =
  ## Длина строки в Unicode-символах (рунах).
  result = 0
  var i = 0
  while i < s.len:
    inc i, runeLenAt(s, i)
    inc result

proc truncateRunes(s: string, maxRunes: int): string =
  ## Обрезает строку по кол-ву символов (не байт), безопасно для UTF-8.
  var count = 0
  var i = 0
  while i < s.len:
    if count >= maxRunes: return s[0 ..< i]
    inc i, runeLenAt(s, i)
    inc count
  s

proc safeSliceRunes(s: string, startByte, maxRunes: int): string =
  ## Берёт срез начиная с startByte, длиной не более maxRunes символов.
  var count = 0
  var i = startByte
  while i < s.len:
    if count >= maxRunes: return s[startByte ..< i]
    inc i, runeLenAt(s, i)
    inc count
  s[startByte .. ^1]

proc generateSnippet*(content: string, query: string = "",
                      maxLen: int = 200): string =
  ## maxLen — максимальное число Unicode-символов в снипете.
  if content.len == 0: return ""
  if query.len > 0:
    let lower = content.toLowerAscii
    for w in strutils.splitWhitespace(query.toLowerAscii):
      let idx = lower.find(w)
      if idx >= 0:
        # Откатываемся на начало руны для startByte
        var s = max(0, idx - 50)
        while s > 0 and (content[s].ord and 0xC0) == 0x80: dec s
        let snipRaw = safeSliceRunes(content, s, maxLen)
        var snip = snipRaw.strip
        if s > 0:               snip = "…" & snip
        if s + snipRaw.len < content.len: snip = snip & "…"
        return snip
  if runeLen(content) <= maxLen: return content
  truncateRunes(content, maxLen) & "…"

proc highlightTerms*(text: string, terms: seq[string],
                     color: ForegroundColor = fgYellow): string =
  result = text
  for t in terms:
    result = result.replace(t, ansiForegroundColorCode(color) & t & ansiResetCode)

proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string =
  if text.len <= maxLen: return text
  text[0 ..< maxLen] & ellipsis

# =============================================================================
# 7. ФОРМАТИРОВАНИЕ РЕЗУЛЬТАТОВ
# =============================================================================

proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string =
  case fmt
  of ofPlain:
    var sb = ""
    for r in results:
      sb &= &"[{r.rank+1}] {r.path} ({r.percent}%)\n"
      if r.snippet.len > 0: sb &= &"    {r.snippet}\n"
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
      j.add %*{"docId": r.docId, "rank": r.rank, "path": r.path,
                "title": r.title, "score": r.score, "percent": r.percent,
                "snippet": r.snippet, "modified": r.modified, "size": r.fileSize}
    pretty(j)

  of ofCsv:
    var sb = "rank,percent,path,title,score,snippet\n"
    for r in results:
      let snip = r.snippet.replace("\"", "\"\"")
      sb &= &"{r.rank+1},{r.percent},\"{r.path}\",\"{r.title}\",{r.score:.4f},\"{snip}\"\n"
    sb

  of ofHtml:
    var sb = "<ol class=\"xapian-results\">\n"
    for r in results:
      sb &= &"  <li>\n    <a href=\"{r.path}\">{r.title}</a> ({r.percent}%)\n"
      sb &= &"    <p>{r.snippet}</p>\n  </li>\n"
    sb &= "</ol>"
    sb

  of ofMarkdown:
    var sb = ""
    for r in results:
      sb &= &"### [{r.rank+1}] {r.title} `{r.percent}%`\n"
      sb &= &"**Path:** `{r.path}`  \n"
      sb &= &"> {r.snippet}\n\n"
    sb

proc printResults*(results: seq[SearchResult],
                   fmt: OutputFormat = ofTable) =
  echo formatResults(results, fmt)

proc displayResults*(results: seq[SearchResult], stats: SearchStats,
                     hiTerms: seq[string] = @[]) =
  echo ""
  echo &"🔍 Найдено: ~{stats.totalEstimated} | " &
       &"Показано: {results.len} | " &
       &"Время: {stats.queryTimeMs:.1f}мс"
  if stats.correctedQuery.len > 0:
    echo &"📝 Возможно, вы искали: \"{stats.correctedQuery}\""
  echo repeat("─", 78)
  for r in results:
    let snip = if hiTerms.len > 0: highlightTerms(r.snippet, hiTerms)
               else: r.snippet
    echo &"  [{r.rank+1}] {r.path} ({r.percent}%)"
    if snip.len > 0: echo &"       {snip}"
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
      of "modified":    r.modified[0..7]
      else:             r.metadata.getOrDefault(field, "unknown")
    discard result.hasKeyOrPut(key, @[])
    result[key].add r

proc countByField*(results: seq[SearchResult],
                   field: string): Table[string, int] =
  result = initTable[string, int]()
  for r in results:
    let key = case field
      of "ext", "type": r.fileType
      of "lang":        r.lang
      else:             r.metadata.getOrDefault(field, "unknown")
    result[key] = result.getOrDefault(key, 0) + 1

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
  results.filterIt(it.percent >= minPercent and it.score >= minScore)

proc paginateResults*(results: seq[SearchResult],
                      page: int, perPage: int): seq[SearchResult] =
  let s = max(0, (page - 1) * perPage)
  let e = min(results.len, s + perPage)
  if s >= results.len: return @[]
  results[s ..< e]

proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult] =
  var seen: HashSet[string]
  result = @[]
  for r in results:
    if seen.containsOrIncl(r.path): continue
    result.add r

proc topN*(results: seq[SearchResult], n: int): seq[SearchResult] =
  results[0 ..< min(n, results.len)]

# =============================================================================
# 9. УТИЛИТЫ
# =============================================================================

proc stemWord*(w: IndexWorker, word: string): string =
  $stemWord(w.stem, word.cstring)

proc stemWord*(w: SearchWorker, word: string): string =
  $stemWord(w.stem, word.cstring)

proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float,
                                            terms: int64] =
  ## Возвращает статистику индекса. Поле docs читается через WritableDatabase
  ## (кэш); для актуального значения сразу после удаления используйте
  ## getDocCountFresh(w).
  result.docs   = getDoccount(w.db).uint64
  result.avgLen = getAvlength(w.db)
  var count: int64 = 0
  var it = alltermsBegin(w.db)
  let e  = alltermsEnd(w.db)
  while it != e:
    inc count
    inc(it)
  result.terms = count

proc printIndexStats*(w: IndexWorker) =
  let (docs, avgLen, terms) = getIndexStats(w)
  let totalLen = getTotalLength(w.db).uint64
  echo &"📊 Индекс: {docs} документов | {terms} термов | Средняя длина: {avgLen:.1f} | Суммарная длина: {totalLen}"

proc getDatabaseInfo*(w: SearchWorker): tuple[
    docs: uint64, avgLen: float, totalLength: uint64,
    uuid: string, hasPositions: bool] =
  ## Возвращает сводную информацию о базе (только чтение).
  result.docs         = getDoccount(w.db).uint64
  result.avgLen       = getAvlength(w.db)
  result.totalLength  = getTotalLength(w.db).uint64
  result.uuid         = $getUUID(w.db)
  result.hasPositions = hasPositions(w.db)

proc validateIndex*(w: IndexWorker): bool = getDoccount(w.db) > 0
proc validateIndex*(w: SearchWorker): bool = getDoccount(w.db) > 0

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
  var enq = newEnquire(w.db)
  setQuery(enq, query)
  var mset = getMSet(enq, XapianDbCount(0), XapianDbCount(w.opts.maxResults))
  var it = getTermsBegin(w.qparser)
  let e  = getTermsEnd(w.qparser)
  while it != e:
    let t = $getTerm(it)
    let freq   = getMSetTermFreq(mset, t.cstring).uint64
    let weight = getMSetTermWeight(mset, t.cstring)
    result[t] = (freq: freq, weight: weight)
    inc(it)

proc iterateMetadataKeys*(w: SearchWorker,
                           prefix: string = ""): seq[string] =
  ## Перечисляет все ключи пользовательских метаданных базы.
  result = @[]
  var it = if prefix.len > 0: metadataKeysBegin(w.db, prefix.cstring)
           else:               metadataKeysBegin(w.db)
  let e  = metadataKeysEnd(w.db)
  while it != e:
    result.add $getTerm(it)
    inc(it)

proc iterateMetadataKeys*(w: IndexWorker,
                           prefix: string = ""): seq[string] =
  ## Перечисляет все ключи пользовательских метаданных базы (writable).
  result = @[]
  var it = if prefix.len > 0: metadataKeysBegin(w.db, prefix.cstring)
           else:               metadataKeysBegin(w.db)
  let e  = metadataKeysEnd(w.db)
  while it != e:
    result.add $getTerm(it)
    inc(it)

proc iterateSynonymKeys*(w: SearchWorker,
                          prefix: string = ""): seq[string] =
  ## Перечисляет все термы, для которых заданы синонимы.
  result = @[]
  var it = if prefix.len > 0: synonymKeysBegin(w.db, prefix.cstring)
           else:               synonymKeysBegin(w.db)
  let e  = synonymKeysEnd(w.db)
  while it != e:
    result.add $getTerm(it)
    inc(it)

proc getSynonyms*(w: SearchWorker, term: string): seq[string] =
  ## Возвращает список синонимов для заданного терма.
  result = @[]
  var it = synonymsBegin(w.db, term.cstring)
  let e  = synonymsEnd(w.db, term.cstring)
  while it != e:
    result.add $getTerm(it)
    inc(it)

proc getDocumentUniqueTermCount*(w: SearchWorker, docId: uint64): uint64 =
  ## Число уникальных термов в документе.
  getUniqueTerms(w.db, XapianDocId(docId)).uint64

proc getDocumentLength*(w: SearchWorker, docId: uint64): uint64 =
  ## Суммарная длина документа (wdf всех термов).
  getDocLength(w.db, XapianDocId(docId)).uint64

# =============================================================================
# Реэкспорт часто нужных функций libXapian
# =============================================================================

proc xapianVersion*(): string =
  ## Возвращает версию Xapian в виде строки Nim (напр. "1.4.30").
  $xapianVersionString()

proc xapianVersionTuple*(): tuple[major, minor, rev: int] =
  ## Возвращает версию Xapian как кортеж (major, minor, revision).
  (xapianMajorVersion().int, xapianMinorVersion().int, xapianRevision().int)
