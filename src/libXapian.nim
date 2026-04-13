# libXapian.nim
# Полная FFI-обёртка над C++ API Xapian (xapian-core 1.4.x)
#
# Компиляция: nim cpp -d:release main.nim
# (флаги -lxapian и заголовок xapian.h подключаются автоматически)
#
# ВАЖНО:
#   - Все типы Xapian — value-типы (object), не ref.
#   - std::string возвращается через .c_str() во всех геттерах-строках.
#   - sortableSerialise / sortableUnserialise работают через std::string
#     вспомогательным приёмом (proc с возвратом через буфер).
#   - matchAll / matchNothing — статические объекты Query, а не функции.
#   - get_spelling_suggestion — правильное имя в 1.4.x (не _correction).

{.passL: "-lxapian".}

# Типы XapianCppError и raiseIfXapianError определены в docsWorker.nim,
# который содержит {.emit.} блок с C++ мостом исключений.

{.push header: "xapian.h".}

# =============================================================================
# 📐 БАЗОВЫЕ ТИПЫ
# =============================================================================
type
  XapianDocId*       = cuint         ## Xapian::docid
  XapianTermCount*   = cuint         ## Xapian::termcount
  XapianDocLength*   = cuint         ## Xapian::doclength
  XapianPercent*     = cint          ## процент релевантности [0..100]
  XapianSlot*        = cuint         ## Xapian::valueno
  XapianDbCount*     = cuint         ## Xapian::doccount
  XapianPos*         = cuint         ## Xapian::termpos
  XapianWeightVal*   = cdouble       ## double

# =============================================================================
# 🔢 КОНСТАНТЫ — Database flags
# =============================================================================
const
  DB_CREATE_OR_OPEN*      = 0x00  ## Открыть или создать (по умолчанию)
  DB_CREATE_OR_OVERWRITE* = 0x01  ## Создать или перезаписать существующую
  DB_CREATE*              = 0x02  ## Только создать; ошибка если уже есть
  DB_OPEN*                = 0x03  ## Только открыть; ошибка если нет
  DB_NO_SYNC*             = 0x04  ## Не вызывать fdatasync/fsync при commit
  DB_FULL_SYNC*           = 0x08  ## Попытаться обеспечить реальную запись на диск
  DB_DANGEROUS*           = 0x10  ## In-place update (быстрее, без snapshot)
  DB_NO_TERMLIST*         = 0x20  ## Не создавать таблицу термлистов
  DB_RETRY_LOCK*          = 0x40  ## Ждать снятия блокировки записи (>= 1.4.2)
  DB_BACKEND_GLASS*       = 0x100 ## Использовать glass backend
  DB_BACKEND_CHERT*       = 0x200 ## Использовать chert backend (устарело в 1.4)
  DB_BACKEND_STUB*        = 0x300 ## Открывать только stub-базы
  DB_BACKEND_INMEMORY*    = 0x400 ## In-memory база (только WritableDatabase)

# =============================================================================
# 🔢 КОНСТАНТЫ — Query operators
# =============================================================================
const
  QUERY_OP_AND*          = 0
  QUERY_OP_OR*           = 1
  QUERY_OP_AND_NOT*      = 2
  QUERY_OP_XOR*          = 3
  QUERY_OP_AND_MAYBE*    = 4
  QUERY_OP_FILTER*       = 5
  QUERY_OP_NEAR*         = 6
  QUERY_OP_PHRASE*       = 7
  QUERY_OP_VALUE_RANGE*  = 8
  QUERY_OP_SCALE_WEIGHT* = 9
  QUERY_OP_ELITE_SET*    = 10
  QUERY_OP_VALUE_GE*     = 11
  QUERY_OP_VALUE_LE*     = 12
  QUERY_OP_SYNONYM*      = 13
  QUERY_OP_MAX*          = 14
  QUERY_OP_WILDCARD*     = 15
  QUERY_OP_INVALID*      = 99

# =============================================================================
# 🔢 КОНСТАНТЫ — QueryParser flags
# =============================================================================
const
  FLAG_DEFAULT*                 = 7      ## FLAG_PHRASE|FLAG_BOOLEAN|FLAG_LOVEHATE
  FLAG_BOOLEAN*                 = 1
  FLAG_PHRASE*                  = 2
  FLAG_LOVEHATE*                = 4
  FLAG_BOOLEAN_ANY_CASE*        = 8
  FLAG_WILDCARD*                = 16
  FLAG_PURE_NOT*                = 32
  FLAG_PARTIAL*                 = 64
  FLAG_SPELLING_CORRECTION*     = 128
  FLAG_SYNONYM*                 = 256
  FLAG_AUTO_SYNONYMS*           = 512
  FLAG_AUTO_MULTIWORD_SYNONYMS* = 1024
  FLAG_CJK_NGRAM*               = 2048
  FLAG_NGRAMS*                  = 2048   ## Псевдоним FLAG_CJK_NGRAM (>= 1.4.23)
  FLAG_ACCUMULATE*              = 65536  ## >= 1.4.18: накапливать флаги между вызовами parse_query
  FLAG_NO_POSITIONS*            = 0x20000 ## >= 1.4.23: не генерировать позиционную информацию
  FLAG_STEMMING*                = 262144 ## Явный стемминг при поиске (QueryParser::FLAG_STEMMING)

# =============================================================================
# 🔢 КОНСТАНТЫ — Stemming strategy
# =============================================================================
const
  STEM_NONE*          = 0
  STEM_SOME*          = 1
  STEM_ALL*           = 2
  STEM_ALL_Z*         = 3
  STEM_SOME_FULL_POS* = 4  ## >= 1.4.22

# =============================================================================
# 🔢 КОНСТАНТЫ — DocId order
# =============================================================================
const
  DOCID_ORDER_ASCENDING*  = 0
  DOCID_ORDER_DESCENDING* = 1
  DOCID_ORDER_DONT_CARE*  = 2

# =============================================================================
# 🔢 КОНСТАНТЫ — MSet snippet flags
# =============================================================================
const
  SNIPPET_BACKGROUND_MODEL*    = 1    ## Учитывать вес не-запросных термов
  SNIPPET_EXHAUSTIVE*          = 2    ## Перебирать все кандидаты (точнее, медленнее)
  SNIPPET_EMPTY_WITHOUT_MATCH* = 4    ## Вернуть "", если ни один терм не найден
  SNIPPET_NGRAMS*              = 2048 ## CJK/ngram режим (>= 1.4.23)
  SNIPPET_CJK_NGRAM*           = 2048 ## Псевдоним SNIPPET_NGRAMS

# =============================================================================
# 🔢 КОНСТАНТЫ — ESet flags
# =============================================================================
const
  ESET_INCLUDE_QUERY_TERMS* = 1
  ESET_USE_EXACT_TERMFREQ*  = 2

# =============================================================================
# 🔢 КОНСТАНТЫ — Compactor flags
# =============================================================================
const
  COMPACT_NO_RENUMBER* = 1
  COMPACT_MULTIPASS*   = 2
  COMPACT_SINGLE_FILE* = 4   ## >= 1.4.x glass only

# =============================================================================
# 🔢 КОНСТАНТЫ — TermGenerator flags
# =============================================================================
const
  TERMGEN_SPELLING* = 128
  TERMGEN_SYNONYM*  = 256
  TERMGEN_NGRAMS*   = 2048

# =============================================================================
# 🗄 ТИПЫ — Иерархия ошибок
# =============================================================================
type
  XapianError*                 {.importcpp: "Xapian::Error",                 nodecl.} = object of RootObj
  XapianLogicError*            {.importcpp: "Xapian::LogicError",            nodecl.} = object of XapianError
  XapianAssertionError*        {.importcpp: "Xapian::AssertionError",        nodecl.} = object of XapianLogicError
  XapianInvalidArgumentError*  {.importcpp: "Xapian::InvalidArgumentError",  nodecl.} = object of XapianLogicError
  XapianInvalidOperationError* {.importcpp: "Xapian::InvalidOperationError", nodecl.} = object of XapianLogicError
  XapianUnimplementedError*    {.importcpp: "Xapian::UnimplementedError",    nodecl.} = object of XapianLogicError
  XapianTypeError*             {.importcpp: "Xapian::TypeError",             nodecl.} = object of XapianLogicError
  XapianRangeError*            {.importcpp: "Xapian::RangeError",            nodecl.} = object of XapianLogicError
  XapianRuntimeError*          {.importcpp: "Xapian::RuntimeError",          nodecl.} = object of XapianError
  XapianDatabaseError*         {.importcpp: "Xapian::DatabaseError",         nodecl.} = object of XapianRuntimeError
  XapianDatabaseClosedError*   {.importcpp: "Xapian::DatabaseClosedError",   nodecl.} = object of XapianDatabaseError
  XapianDatabaseCorruptError*  {.importcpp: "Xapian::DatabaseCorruptError",  nodecl.} = object of XapianDatabaseError
  XapianDatabaseCreateError*   {.importcpp: "Xapian::DatabaseCreateError",   nodecl.} = object of XapianDatabaseError
  XapianDatabaseLockError*     {.importcpp: "Xapian::DatabaseLockError",     nodecl.} = object of XapianDatabaseError
  XapianDatabaseModifiedError* {.importcpp: "Xapian::DatabaseModifiedError", nodecl.} = object of XapianDatabaseError
  XapianDatabaseNotFoundError* {.importcpp: "Xapian::DatabaseNotFoundError", nodecl.} = object of XapianDatabaseError
  XapianDatabaseOpeningError*  {.importcpp: "Xapian::DatabaseOpeningError",  nodecl.} = object of XapianDatabaseError
  XapianDatabaseVersionError*  {.importcpp: "Xapian::DatabaseVersionError",  nodecl.} = object of XapianDatabaseError
  XapianDocNotFoundError*      {.importcpp: "Xapian::DocNotFoundError",      nodecl.} = object of XapianRuntimeError
  XapianFeatureUnavailableError* {.importcpp: "Xapian::FeatureUnavailableError", nodecl.} = object of XapianRuntimeError
  XapianInternalError*         {.importcpp: "Xapian::InternalError",         nodecl.} = object of XapianRuntimeError
  XapianNetworkError*          {.importcpp: "Xapian::NetworkError",          nodecl.} = object of XapianRuntimeError
  XapianNetworkTimeoutError*   {.importcpp: "Xapian::NetworkTimeoutError",   nodecl.} = object of XapianNetworkError
  XapianQueryParserError*      {.importcpp: "Xapian::QueryParserError",      nodecl.} = object of XapianRuntimeError
  XapianSerialisationError*    {.importcpp: "Xapian::SerialisationError",    nodecl.} = object of XapianRuntimeError

# =============================================================================
# 🗄 ТИПЫ — Основные объекты Xapian
# =============================================================================
type
  XapianDatabase*        {.importcpp: "Xapian::Database",        nodecl.} = object
  XapianWritableDatabase* {.importcpp: "Xapian::WritableDatabase", nodecl.} = object
  XapianDocument*        {.importcpp: "Xapian::Document",        nodecl.} = object
  XapianStem*            {.importcpp: "Xapian::Stem",            nodecl.} = object
  XapianQuery*           {.importcpp: "Xapian::Query",           nodecl.} = object
  XapianQueryParser*     {.importcpp: "Xapian::QueryParser",     nodecl.} = object
  XapianTermGenerator*   {.importcpp: "Xapian::TermGenerator",   nodecl.} = object
  XapianEnquire*         {.importcpp: "Xapian::Enquire",         nodecl.} = object
  XapianMSet*            {.importcpp: "Xapian::MSet",            nodecl.} = object
  XapianESet*            {.importcpp: "Xapian::ESet",            nodecl.} = object
  XapianRSet*            {.importcpp: "Xapian::RSet",            nodecl.} = object

# =============================================================================
# 🗄 ТИПЫ — Итераторы
# =============================================================================
type
  XapianTermIterator*     {.importcpp: "Xapian::TermIterator",     nodecl.} = object
  XapianPostingIterator*  {.importcpp: "Xapian::PostingIterator",  nodecl.} = object
  XapianValueIterator*    {.importcpp: "Xapian::ValueIterator",    nodecl.} = object
  XapianPositionIterator* {.importcpp: "Xapian::PositionIterator", nodecl.} = object
  XapianMSetIterator*     {.importcpp: "Xapian::MSetIterator",     nodecl.} = object
  XapianESetIterator*     {.importcpp: "Xapian::ESetIterator",     nodecl.} = object

# =============================================================================
# 🗄 ТИПЫ — Весовые схемы
# =============================================================================
type
  XapianWeight*          {.importcpp: "Xapian::Weight",          nodecl.} = object
  XapianBM25Weight*      {.importcpp: "Xapian::BM25Weight",      nodecl.} = object
  XapianBM25PlusWeight*  {.importcpp: "Xapian::BM25PlusWeight",  nodecl.} = object
  XapianBoolWeight*      {.importcpp: "Xapian::BoolWeight",      nodecl.} = object
  XapianTradWeight*      {.importcpp: "Xapian::TradWeight",      nodecl.} = object
  XapianCoordWeight*     {.importcpp: "Xapian::CoordWeight",     nodecl.} = object
  XapianLMWeight*        {.importcpp: "Xapian::LMWeight",        nodecl.} = object
  XapianTfIdfWeight*     {.importcpp: "Xapian::TfIdfWeight",     nodecl.} = object
  XapianInL2Weight*      {.importcpp: "Xapian::InL2Weight",      nodecl.} = object
  XapianIfB2Weight*      {.importcpp: "Xapian::IfB2Weight",      nodecl.} = object
  XapianIneB2Weight*     {.importcpp: "Xapian::IneB2Weight",     nodecl.} = object
  XapianBB2Weight*       {.importcpp: "Xapian::BB2Weight",       nodecl.} = object
  XapianPL2Weight*       {.importcpp: "Xapian::PL2Weight",       nodecl.} = object
  XapianPL2PlusWeight*   {.importcpp: "Xapian::PL2PlusWeight",   nodecl.} = object
  XapianDLHWeight*       {.importcpp: "Xapian::DLHWeight",       nodecl.} = object
  XapianDPHWeight*       {.importcpp: "Xapian::DPHWeight",       nodecl.} = object

# =============================================================================
# 🗄 ТИПЫ — MatchDecider / ExpandDecider
# =============================================================================
type
  XapianMatchDecider*              {.importcpp: "Xapian::MatchDecider",              nodecl.} = object
  XapianExpandDecider*             {.importcpp: "Xapian::ExpandDecider",             nodecl.} = object
  XapianExpandDeciderAnd*          {.importcpp: "Xapian::ExpandDeciderAnd",          nodecl.} = object
  XapianExpandDeciderFilterTerms*  {.importcpp: "Xapian::ExpandDeciderFilterTerms",  nodecl.} = object

# =============================================================================
# 🗄 ТИПЫ — Posting sources
# =============================================================================
type
  XapianPostingSource*                        {.importcpp: "Xapian::PostingSource",                        nodecl.} = object
  XapianValuePostingSource*                   {.importcpp: "Xapian::ValuePostingSource",                   nodecl.} = object
  XapianValueWeightPostingSource*             {.importcpp: "Xapian::ValueWeightPostingSource",             nodecl.} = object
  XapianValueMapPostingSource*                {.importcpp: "Xapian::ValueMapPostingSource",                nodecl.} = object
  XapianFixedWeightPostingSource*             {.importcpp: "Xapian::FixedWeightPostingSource",             nodecl.} = object
  XapianDecreasingValueWeightPostingSource*   {.importcpp: "Xapian::DecreasingValueWeightPostingSource",   nodecl.} = object

# =============================================================================
# 🗄 ТИПЫ — Процессоры полей и диапазонов
# =============================================================================
type
  XapianFieldProcessor*              {.importcpp: "Xapian::FieldProcessor",              nodecl.} = object
  XapianValueRangeProcessor*         {.importcpp: "Xapian::ValueRangeProcessor",         nodecl.} = object
  XapianStringValueRangeProcessor*   {.importcpp: "Xapian::StringValueRangeProcessor",   nodecl.} = object
  XapianDateValueRangeProcessor*     {.importcpp: "Xapian::DateValueRangeProcessor",     nodecl.} = object
  XapianNumberValueRangeProcessor*   {.importcpp: "Xapian::NumberValueRangeProcessor",   nodecl.} = object
  XapianRangeProcessor*              {.importcpp: "Xapian::RangeProcessor",              nodecl.} = object
  XapianDateRangeProcessor*          {.importcpp: "Xapian::DateRangeProcessor",          nodecl.} = object
  XapianNumberRangeProcessor*        {.importcpp: "Xapian::NumberRangeProcessor",        nodecl.} = object

# =============================================================================
# 🗄 ТИПЫ — Stoppers / KeyMaker / MatchSpy / Registry / Compactor
# =============================================================================
type
  XapianStopper*             {.importcpp: "Xapian::Stopper",             nodecl.} = object
  XapianSimpleStopper*       {.importcpp: "Xapian::SimpleStopper",       nodecl.} = object
  XapianKeyMaker*            {.importcpp: "Xapian::KeyMaker",            nodecl.} = object
  XapianMultiValueKeyMaker*  {.importcpp: "Xapian::MultiValueKeyMaker",  nodecl.} = object
  XapianMatchSpy*            {.importcpp: "Xapian::MatchSpy",            nodecl.} = object
  XapianValueCountMatchSpy*  {.importcpp: "Xapian::ValueCountMatchSpy",  nodecl.} = object
  XapianRegistry*            {.importcpp: "Xapian::Registry",            nodecl.} = object
  XapianCompactor*           {.importcpp: "Xapian::Compactor",           nodecl.} = object

# =============================================================================
# 🛑 МЕТОДЫ ОШИБОК
# =============================================================================
proc getMsg*(e: XapianError): cstring          {.importcpp: "#.get_msg()".}
proc getType*(e: XapianError): cstring         {.importcpp: "#.get_type()".}
proc getContext*(e: XapianError): cstring      {.importcpp: "#.get_context()".}
proc getDescription*(e: XapianError): cstring  {.importcpp: "#.get_description()".}
proc getErrorString*(e: XapianError): cstring  {.importcpp: "#.get_error_string()".}
proc getErrno*(e: XapianError): cint           {.importcpp: "#.get_errno()".}

# =============================================================================
# 🌍 ВЕРСИЯ
# =============================================================================
proc xapianVersionString*(): cstring {.importcpp: "Xapian::version_string()".}
proc xapianMajorVersion*(): cint     {.importcpp: "Xapian::major_version()".}
proc xapianMinorVersion*(): cint     {.importcpp: "Xapian::minor_version()".}
proc xapianRevision*(): cint         {.importcpp: "Xapian::revision()".}

# =============================================================================
# 🔢 УТИЛИТЫ ЧИСЛОВОГО КОДИРОВАНИЯ
# Xapian::sortable_serialise возвращает std::string — извлекаем через .c_str().
# Для передачи в addValue() это корректно, т.к. addValue принимает std::string.
# =============================================================================
proc sortableSerialise*(value: cdouble): cstring
    {.importcpp: "(Xapian::sortable_serialise(@)).c_str()".}
  ## Кодирует double в строку с правильным лексикографическим порядком.
  ## Результат предназначен ТОЛЬКО для немедленного использования —
  ## указатель действителен до конца выражения.

proc sortableUnserialise*(serialised: cstring): cdouble
    {.importcpp: "Xapian::sortable_unserialise(std::string(@))".}
  ## Декодирует строку обратно в double.

# =============================================================================
# 🗄 DATABASE — Конструкторы
# =============================================================================
proc newDatabase*(): XapianDatabase
    {.importcpp: "Xapian::Database()", constructor.}
proc newDatabase*(path: cstring): XapianDatabase
    {.importcpp: "Xapian::Database(@)", constructor.}
proc newDatabase*(path: cstring, flags: cint): XapianDatabase
    {.importcpp: "Xapian::Database(@)", constructor.}
proc newWritableDatabase*(): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase()", constructor.}
proc newWritableDatabase*(path: cstring, flags: cint): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase(@)", constructor.}
proc newInMemoryDatabase*(): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase(\"\", Xapian::DB_BACKEND_INMEMORY)", constructor.}

# =============================================================================
# 🗄 DATABASE — Методы чтения
# =============================================================================
proc addDatabase*(db: var XapianDatabase, other: XapianDatabase)
    {.importcpp: "#.add_database(@)".}
proc getDoccount*(db: XapianDatabase): XapianDbCount
    {.importcpp: "#.get_doccount()".}
proc getLastdocid*(db: XapianDatabase): XapianDocId
    {.importcpp: "#.get_lastdocid()".}
proc getAvlength*(db: XapianDatabase): XapianWeightVal
    {.importcpp: "#.get_avlength()".}
proc getAveragelength*(db: XapianDatabase): XapianWeightVal
    {.importcpp: "#.get_average_length()".}
proc getTermfreq*(db: XapianDatabase, term: cstring): XapianDbCount
    {.importcpp: "#.get_termfreq(@)".}
proc termExists*(db: XapianDatabase, term: cstring): bool
    {.importcpp: "#.term_exists(@)".}
proc getCollectionFreq*(db: XapianDatabase, term: cstring): XapianTermCount
    {.importcpp: "#.get_collection_freq(@)".}
proc getValueFreq*(db: XapianDatabase, slot: XapianSlot): XapianDbCount
    {.importcpp: "#.get_value_freq(@)".}
proc getValueLowerBound*(db: XapianDatabase, slot: XapianSlot): cstring
    {.importcpp: "(#.get_value_lower_bound(@)).c_str()".}
proc getValueUpperBound*(db: XapianDatabase, slot: XapianSlot): cstring
    {.importcpp: "(#.get_value_upper_bound(@)).c_str()".}
proc getDocumentLengthLowerBound*(db: XapianDatabase): XapianDocLength
    {.importcpp: "#.get_doclength_lower_bound()".}
proc getDocumentLengthUpperBound*(db: XapianDatabase): XapianDocLength
    {.importcpp: "#.get_doclength_upper_bound()".}
proc getWdfUpperBound*(db: XapianDatabase, term: cstring): XapianTermCount
    {.importcpp: "#.get_wdf_upper_bound(@)".}
proc getDocument*(db: XapianDatabase, docid: XapianDocId): XapianDocument
    {.importcpp: "#.get_document(@)".}
proc getDocument*(db: XapianDatabase, docid: XapianDocId,
                  flags: cuint): XapianDocument
    {.importcpp: "#.get_document(@)".}
  ## flags: передайте DOC_ASSUME_VALID чтобы пропустить проверку существования.
proc getTotalLength*(db: XapianDatabase): culonglong
    {.importcpp: "#.get_total_length()".}
  ## Суммарная длина всех документов в базе (добавлено в Xapian 1.4.5).
proc getUniqueTerms*(db: XapianDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_unique_terms(@)".}
  ## Число уникальных термов в документе.
proc getDocLength*(db: XapianDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_doclength(@)".}
  ## Длина документа (суммарный wdf всех термов).
proc isLocked*(db: XapianDatabase): bool
    {.importcpp: "#.locked()".}
  ## Проверяет, заблокирована ли база для записи.

# FIX: get_spelling_suggestion — правильное имя в Xapian 1.4.x
proc getSpellingSuggestion*(db: XapianDatabase, word: cstring): cstring
    {.importcpp: "(#.get_spelling_suggestion(@)).c_str()".}
  ## Возвращает предложение по исправлению орфографии (Xapian 1.4.x).

proc getMetadata*(db: XapianDatabase, key: cstring): cstring
    {.importcpp: "(#.get_metadata(@)).c_str()".}
proc getUUID*(db: XapianDatabase): cstring
    {.importcpp: "(#.get_uuid()).c_str()".}
proc getDescription*(db: XapianDatabase): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc hasPositions*(db: XapianDatabase): bool
    {.importcpp: "#.has_positions()".}
proc keepAlive*(db: XapianDatabase)
    {.importcpp: "#.keep_alive()".}
proc reopen*(db: var XapianDatabase): bool
    {.importcpp: "#.reopen()".}
proc close*(db: var XapianDatabase)
    {.importcpp: "#.close()".}

# --- Итераторы базы ---
proc alltermsBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.allterms_begin()".}
proc alltermsEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.allterms_end()".}
proc alltermsBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.allterms_begin(@)".}
proc postlistBegin*(db: XapianDatabase, term: cstring): XapianPostingIterator
    {.importcpp: "#.postlist_begin(@)".}
proc postlistEnd*(db: XapianDatabase, term: cstring): XapianPostingIterator
    {.importcpp: "#.postlist_end(@)".}
proc termlistBegin*(db: XapianDatabase, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.termlist_begin(@)".}
proc termlistEnd*(db: XapianDatabase, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.termlist_end(@)".}
proc valuestreamBegin*(db: XapianDatabase, slot: XapianSlot): XapianValueIterator
    {.importcpp: "#.valuestream_begin(@)".}
proc valuestreamEnd*(db: XapianDatabase, slot: XapianSlot): XapianValueIterator
    {.importcpp: "#.valuestream_end(@)".}
proc spellingBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.spellings_begin()".}
proc spellingEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.spellings_end()".}
proc synonymsBegin*(db: XapianDatabase, term: cstring): XapianTermIterator
    {.importcpp: "#.synonyms_begin(@)".}
proc synonymsEnd*(db: XapianDatabase, term: cstring): XapianTermIterator
    {.importcpp: "#.synonyms_end(@)".}
proc synonymKeysBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.synonym_keys_begin()".}
proc synonymKeysBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.synonym_keys_begin(@)".}
proc synonymKeysEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.synonym_keys_end()".}
proc metadataKeysBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.metadata_keys_begin()".}
proc metadataKeysBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.metadata_keys_begin(@)".}
proc metadataKeysEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.metadata_keys_end()".}

# =============================================================================
# ✏️ WRITABLEDATABASE — Методы записи
# =============================================================================
proc addDocument*(db: var XapianWritableDatabase, doc: XapianDocument): XapianDocId
    {.importcpp: "#.add_document(@)".}
proc deleteDocument*(db: var XapianWritableDatabase, docid: XapianDocId)
    {.importcpp: "#.delete_document(@)".}
proc deleteDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring)
    {.importcpp: "#.delete_document(@)".}
proc replaceDocument*(db: var XapianWritableDatabase, docid: XapianDocId,
                      doc: XapianDocument)
    {.importcpp: "#.replace_document(@)".}
proc replaceDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring,
                      doc: XapianDocument): XapianDocId
    {.importcpp: "#.replace_document(@)".}
proc commit*(db: var XapianWritableDatabase)
    {.importcpp: "#.commit()".}
proc cancel*(db: var XapianWritableDatabase)
    {.importcpp: "#.cancel()".}
proc beginTransaction*(db: var XapianWritableDatabase, flushed: bool = true)
    {.importcpp: "#.begin_transaction(@)".}
proc commitTransaction*(db: var XapianWritableDatabase)
    {.importcpp: "#.commit_transaction()".}
proc cancelTransaction*(db: var XapianWritableDatabase)
    {.importcpp: "#.cancel_transaction()".}
proc addSpelling*(db: var XapianWritableDatabase, word: cstring,
                  freqinc: XapianTermCount = 1)
    {.importcpp: "#.add_spelling(@)".}
proc removeSpelling*(db: var XapianWritableDatabase, word: cstring,
                     freqdec: XapianTermCount = 1)
    {.importcpp: "#.remove_spelling(@)".}
proc addSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
    {.importcpp: "#.add_synonym(@)".}
proc removeSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
    {.importcpp: "#.remove_synonym(@)".}
proc clearSynonyms*(db: var XapianWritableDatabase, term: cstring)
    {.importcpp: "#.clear_synonyms(@)".}
proc setMetadata*(db: var XapianWritableDatabase, key: cstring, value: cstring)
    {.importcpp: "#.set_metadata(@)".}
proc compact*(db: XapianWritableDatabase, output: cstring, flags: cint = 0)
    {.importcpp: "#.compact(@)".}
proc getDescription*(db: XapianWritableDatabase): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# Чтение через WritableDatabase (методы наследуются от Database)
proc getDoccount*(db: XapianWritableDatabase): XapianDbCount
    {.importcpp: "#.get_doccount()".}
proc getLastdocid*(db: XapianWritableDatabase): XapianDocId
    {.importcpp: "#.get_lastdocid()".}
proc getAvlength*(db: XapianWritableDatabase): XapianWeightVal
    {.importcpp: "#.get_avlength()".}
proc getTotalLength*(db: XapianWritableDatabase): culonglong
    {.importcpp: "#.get_total_length()".}
proc getUniqueTerms*(db: XapianWritableDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_unique_terms(@)".}
proc getDocLength*(db: XapianWritableDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_doclength(@)".}
proc isLocked*(db: XapianWritableDatabase): bool
    {.importcpp: "#.locked()".}
proc getTermfreq*(db: XapianWritableDatabase, term: cstring): XapianDbCount
    {.importcpp: "#.get_termfreq(@)".}
proc termExists*(db: XapianWritableDatabase, term: cstring): bool
    {.importcpp: "#.term_exists(@)".}
proc getMetadata*(db: XapianWritableDatabase, key: cstring): cstring
    {.importcpp: "(#.get_metadata(@)).c_str()".}
proc getDocument*(db: XapianWritableDatabase, docid: XapianDocId): XapianDocument
    {.importcpp: "#.get_document(@)".}
proc getSpellingSuggestion*(db: XapianWritableDatabase, word: cstring): cstring
    {.importcpp: "(#.get_spelling_suggestion(@)).c_str()".}
proc alltermsBegin*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.allterms_begin()".}
proc alltermsEnd*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.allterms_end()".}
proc alltermsBegin*(db: XapianWritableDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.allterms_begin(@)".}
proc postlistBegin*(db: XapianWritableDatabase, term: cstring): XapianPostingIterator
    {.importcpp: "#.postlist_begin(@)".}
proc postlistEnd*(db: XapianWritableDatabase, term: cstring): XapianPostingIterator
    {.importcpp: "#.postlist_end(@)".}
proc termlistBegin*(db: XapianWritableDatabase, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.termlist_begin(@)".}
proc termlistEnd*(db: XapianWritableDatabase, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.termlist_end(@)".}
proc synonymsBegin*(db: XapianWritableDatabase, term: cstring): XapianTermIterator
    {.importcpp: "#.synonyms_begin(@)".}
proc synonymsEnd*(db: XapianWritableDatabase, term: cstring): XapianTermIterator
    {.importcpp: "#.synonyms_end(@)".}
proc synonymKeysBegin*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.synonym_keys_begin()".}
proc synonymKeysBegin*(db: XapianWritableDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.synonym_keys_begin(@)".}
proc synonymKeysEnd*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.synonym_keys_end()".}
proc metadataKeysBegin*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.metadata_keys_begin()".}
proc metadataKeysBegin*(db: XapianWritableDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.metadata_keys_begin(@)".}
proc metadataKeysEnd*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.metadata_keys_end()".}
proc getAveragelength*(db: XapianWritableDatabase): XapianWeightVal
    {.importcpp: "#.get_average_length()".}
proc getCollectionFreq*(db: XapianWritableDatabase, term: cstring): XapianTermCount
    {.importcpp: "#.get_collection_freq(@)".}
proc getValueFreq*(db: XapianWritableDatabase, slot: XapianSlot): XapianDbCount
    {.importcpp: "#.get_value_freq(@)".}
proc getValueLowerBound*(db: XapianWritableDatabase, slot: XapianSlot): cstring
    {.importcpp: "(#.get_value_lower_bound(@)).c_str()".}
proc getValueUpperBound*(db: XapianWritableDatabase, slot: XapianSlot): cstring
    {.importcpp: "(#.get_value_upper_bound(@)).c_str()".}
proc getDocumentLengthLowerBound*(db: XapianWritableDatabase): XapianDocLength
    {.importcpp: "#.get_doclength_lower_bound()".}
proc getDocumentLengthUpperBound*(db: XapianWritableDatabase): XapianDocLength
    {.importcpp: "#.get_doclength_upper_bound()".}
proc getWdfUpperBound*(db: XapianWritableDatabase, term: cstring): XapianTermCount
    {.importcpp: "#.get_wdf_upper_bound(@)".}
proc hasPositions*(db: XapianWritableDatabase): bool
    {.importcpp: "#.has_positions()".}
proc keepAlive*(db: XapianWritableDatabase)
    {.importcpp: "#.keep_alive()".}
proc getUUID*(db: XapianWritableDatabase): cstring
    {.importcpp: "(#.get_uuid()).c_str()".}
proc spellingBegin*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.spellings_begin()".}
proc spellingEnd*(db: XapianWritableDatabase): XapianTermIterator
    {.importcpp: "#.spellings_end()".}
proc valuestreamBegin*(db: XapianWritableDatabase, slot: XapianSlot): XapianValueIterator
    {.importcpp: "#.valuestream_begin(@)".}
proc valuestreamEnd*(db: XapianWritableDatabase, slot: XapianSlot): XapianValueIterator
    {.importcpp: "#.valuestream_end(@)".}
proc reopen*(db: var XapianWritableDatabase): bool
    {.importcpp: "#.reopen()".}
proc close*(db: var XapianWritableDatabase)
    {.importcpp: "#.close()".}

# =============================================================================
# 📄 DOCUMENT
# =============================================================================
proc newDocument*(): XapianDocument
    {.importcpp: "Xapian::Document()", constructor.}
# FIX: get_data() и get_value() возвращают std::string.
# Вызов .c_str() на временном объекте даёт dangling pointer —
# результат недействителен уже в следующей инструкции.
# Решение: копируем std::string в thread_local буфер и отдаём его .c_str().
# thread_local гарантирует корректность в многопоточном коде и отсутствие
# гонок при последовательных вызовах в одном потоке.
proc getData*(doc: XapianDocument): cstring
    {.importcpp: """([&]() -> const char* {
        thread_local std::string _buf;
        _buf = #.get_data();
        return _buf.c_str();
    }())""".}
proc setData*(doc: var XapianDocument, data: cstring)
    {.importcpp: "#.set_data(@)".}
proc getValue*(doc: XapianDocument, slot: XapianSlot): cstring
    {.importcpp: """([&]() -> const char* {
        thread_local std::string _buf;
        _buf = #.get_value(@);
        return _buf.c_str();
    }())""".}
proc addValue*(doc: var XapianDocument, slot: XapianSlot, value: cstring)
    {.importcpp: "#.add_value(@)".}
proc removeValue*(doc: var XapianDocument, slot: XapianSlot)
    {.importcpp: "#.remove_value(@)".}
proc clearValues*(doc: var XapianDocument)
    {.importcpp: "#.clear_values()".}
proc addTerm*(doc: var XapianDocument, tname: cstring,
              wdfinc: XapianTermCount = 1)
    {.importcpp: "#.add_term(@)".}
proc addPosting*(doc: var XapianDocument, tname: cstring,
                 tpos: XapianPos, wdfinc: XapianTermCount = 1)
    {.importcpp: "#.add_posting(@)".}
proc addBooleanTerm*(doc: var XapianDocument, term: cstring)
    {.importcpp: "#.add_boolean_term(@)".}
proc removeTerm*(doc: var XapianDocument, tname: cstring)
    {.importcpp: "#.remove_term(@)".}
proc removePosting*(doc: var XapianDocument, tname: cstring,
                    tpos: XapianPos, wdfdec: XapianTermCount = 1)
    {.importcpp: "#.remove_posting(@)".}
proc removePostings*(doc: var XapianDocument, tname: cstring,
                     termPosFirst, termPosLast: XapianPos,
                     wdfdec: XapianTermCount = 1): XapianTermCount
    {.importcpp: "#.remove_postings(@)".}
proc clearTerms*(doc: var XapianDocument)
    {.importcpp: "#.clear_terms()".}
proc termlistCount*(doc: XapianDocument): XapianTermCount
    {.importcpp: "#.termlist_count()".}
proc termlistBegin*(doc: XapianDocument): XapianTermIterator
    {.importcpp: "#.termlist_begin()".}
proc termlistEnd*(doc: XapianDocument): XapianTermIterator
    {.importcpp: "#.termlist_end()".}
proc valuesBegin*(doc: XapianDocument): XapianValueIterator
    {.importcpp: "#.values_begin()".}
proc valuesEnd*(doc: XapianDocument): XapianValueIterator
    {.importcpp: "#.values_end()".}
proc getDocId*(doc: XapianDocument): XapianDocId
    {.importcpp: "#.get_docid()".}
proc getDescription*(doc: XapianDocument): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc serialise*(doc: XapianDocument): cstring
    {.importcpp: "(#.serialise()).c_str()".}

proc unserialiseDocument*(serialised: cstring): XapianDocument
    {.importcpp: "Xapian::Document::unserialise(std::string(@))".}

# =============================================================================
# 🌿 STEM
# =============================================================================
proc newStem*(): XapianStem
    {.importcpp: "Xapian::Stem()", constructor.}
proc newStem*(language: cstring): XapianStem
    {.importcpp: "Xapian::Stem(@)", constructor.}
proc stemWord*(s: XapianStem, word: cstring): cstring
    {.importcpp: """([&]() -> const char* {
        thread_local std::string _buf;
        _buf = #(@);
        return _buf.c_str();
    }())""".}
  ## Стеммирует одно слово через operator(); результат в thread_local буфере.
proc getDescription*(s: XapianStem): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc isNoop*(s: XapianStem): bool
    {.importcpp: "#.is_noop()".}
proc getAvailableLanguages*(): cstring
    {.importcpp: """([]() -> const char* {
        thread_local std::string _buf;
        _buf = Xapian::Stem::get_available_languages();
        return _buf.c_str();
    }())""".}

# =============================================================================
# 🛑 STOPPER
# =============================================================================
proc newSimpleStopper*(): XapianSimpleStopper
    {.importcpp: "Xapian::SimpleStopper()", constructor.}
proc addStopWord*(s: var XapianSimpleStopper, word: cstring)
    {.importcpp: "#.add(@)".}
proc isStopWord*(s: XapianSimpleStopper, term: cstring): bool
    {.importcpp: "#(@)".}
proc getDescription*(s: XapianSimpleStopper): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# ✍️ TERMGENERATOR
# =============================================================================
proc newTermGenerator*(): XapianTermGenerator
    {.importcpp: "Xapian::TermGenerator()", constructor.}
proc setDocument*(tg: var XapianTermGenerator, doc: var XapianDocument)
    {.importcpp: "#.set_document(@)".}
proc getDocument*(tg: XapianTermGenerator): XapianDocument
    {.importcpp: "#.get_document()".}
proc setDatabase*(tg: var XapianTermGenerator, db: var XapianWritableDatabase)
    {.importcpp: "#.set_database(@)".}
proc setStemmer*(tg: var XapianTermGenerator, stemmer: XapianStem)
    {.importcpp: "#.set_stemmer(@)".}
proc setStemStrategy*(tg: var XapianTermGenerator, strategy: cint)
    {.importcpp: "#.set_stemming_strategy(@)".}
proc setStopper*(tg: var XapianTermGenerator, stop: ptr XapianStopper)
    {.importcpp: "#.set_stopper(@)".}
proc setStopperCaseSensitivity*(tg: var XapianTermGenerator, b: bool)
    {.importcpp: "#.set_stopper_is_case_sensitive(@)".}
proc setMaxWordLength*(tg: var XapianTermGenerator, maxLen: cuint)
    {.importcpp: "#.set_max_word_length(@)".}
proc setFlags*(tg: var XapianTermGenerator, toggle: cint, mask: cint = 0)
    {.importcpp: "#.set_flags(@)".}
proc indexText*(tg: var XapianTermGenerator, text: cstring,
                wdfinc: XapianTermCount = 1, prefix: cstring = "")
    {.importcpp: "#.index_text(@)".}
proc indexTextWithoutPositions*(tg: var XapianTermGenerator, text: cstring,
                                 wdfinc: XapianTermCount = 1, prefix: cstring = "")
    {.importcpp: "#.index_text_without_positions(@)".}
proc increaseTermpos*(tg: var XapianTermGenerator, delta: XapianPos = 100)
    {.importcpp: "#.increase_termpos(@)".}
proc getTermpos*(tg: XapianTermGenerator): XapianPos
    {.importcpp: "#.get_termpos()".}
proc setTermpos*(tg: var XapianTermGenerator, termpos: XapianPos)
    {.importcpp: "#.set_termpos(@)".}
proc getDescription*(tg: XapianTermGenerator): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 🔍 QUERY
# =============================================================================
proc newQuery*(): XapianQuery
    {.importcpp: "Xapian::Query()", constructor.}
  ## Пустой запрос (MatchNothing)
proc newQuery*(tname: cstring): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
  ## Запрос по одному терму
proc newQuery*(tname: cstring, wqf: XapianTermCount, pos: XapianPos): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
proc newQuery*(op: cint, left, right: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
proc newQuery*(op: cint, left, right: XapianQuery,
               window: XapianTermCount): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
proc newQueryScaleWeight*(factor: cdouble, q: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_SCALE_WEIGHT, @)", constructor.}
# FIX: Xapian::Query принимает std::string, не char*.
# Передаём slot как есть (#1), value оборачиваем в std::string.
proc newQueryValueRange*(slot: XapianSlot, lo, hi: cstring): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_RANGE, #, std::string(#), std::string(#))", constructor.}
proc newQueryValueGe*(slot: XapianSlot, value: cstring): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_GE, #, std::string(#))", constructor.}
proc newQueryValueLe*(slot: XapianSlot, value: cstring): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_LE, #, std::string(#))", constructor.}

# FIX: MatchAll/MatchNothing — статические объекты, не функции.
# Используем inline-выражения, которые копируют объект при конструировании.
proc queryMatchAll*(): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::MatchAll)", constructor.}
  ## Соответствует всем документам
proc queryMatchNothing*(): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::MatchNothing)", constructor.}
  ## Не соответствует ничему

proc getOp*(q: XapianQuery): cint          {.importcpp: "#.get_type()".}
proc getLength*(q: XapianQuery): XapianTermCount {.importcpp: "#.get_length()".}
proc getNumSubqueries*(q: XapianQuery): cint {.importcpp: "#.get_num_subqueries()".}
proc getSubquery*(q: XapianQuery, n: cint): XapianQuery {.importcpp: "#.get_subquery(@)".}
proc empty*(q: XapianQuery): bool          {.importcpp: "#.empty()".}
proc getDescription*(q: XapianQuery): cstring {.importcpp: "(#.get_description()).c_str()".}
proc serialise*(q: XapianQuery): cstring   {.importcpp: "(#.serialise()).c_str()".}

proc unserialiseQuery*(s: cstring): XapianQuery
    {.importcpp: "Xapian::Query::unserialise(std::string(@))".}
proc unserialiseQuery*(s: cstring, r: XapianRegistry): XapianQuery
    {.importcpp: "Xapian::Query::unserialise(std::string(@), @)".}

# Операторы над запросами
proc queryAnd*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_AND, @)", constructor.}
proc queryOr*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_OR, @)", constructor.}
proc queryAndNot*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_AND_NOT, @)", constructor.}
proc queryXor*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_XOR, @)", constructor.}
proc queryAndMaybe*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_AND_MAYBE, @)", constructor.}
proc queryFilter*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_FILTER, @)", constructor.}
proc querySynonym*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_SYNONYM, @)", constructor.}
proc queryMax*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_MAX, @)", constructor.}
proc queryEliteSet*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_ELITE_SET, @)", constructor.}

# =============================================================================
# 🧠 QUERYPARSER
# =============================================================================
proc newQueryParser*(): XapianQueryParser
    {.importcpp: "Xapian::QueryParser()", constructor.}
proc setDatabase*(qp: var XapianQueryParser, db: XapianDatabase)
    {.importcpp: "#.set_database(@)".}
proc setStemmer*(qp: var XapianQueryParser, stemmer: XapianStem)
    {.importcpp: "#.set_stemmer(@)".}
proc setStemStrategy*(qp: var XapianQueryParser, strategy: cint)
    {.importcpp: "#.set_stemming_strategy(@)".}
proc setStopper*(qp: var XapianQueryParser, stop: ptr XapianStopper)
    {.importcpp: "#.set_stopper(@)".}
proc setDefaultOp*(qp: var XapianQueryParser, op: cint)
    {.importcpp: "#.set_default_op(@)".}
proc getDefaultOp*(qp: XapianQueryParser): cint
    {.importcpp: "#.get_default_op()".}
proc setMaxExpansion*(qp: var XapianQueryParser, limit: cint,
                      docFreqPercent: cint = 0,
                      op: cint = QUERY_OP_SYNONYM)
    {.importcpp: "#.set_max_expansion(@)".}
proc addPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
    {.importcpp: "#.add_prefix(@)".}
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
    {.importcpp: "#.add_boolean_prefix(@)".}
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring,
                       exclusive: ptr bool)
    {.importcpp: "#.add_boolean_prefix(@)".}
proc addValueRangeProcessor*(qp: var XapianQueryParser,
                              vrp: ptr XapianValueRangeProcessor)
    {.importcpp: "#.add_valuerangeprocessor(@)".}
proc addRangeProcessor*(qp: var XapianQueryParser, rp: ptr XapianRangeProcessor)
    {.importcpp: "#.add_rangeprocessor(@)".}
proc addFieldProcessor*(qp: var XapianQueryParser, field: cstring,
                        fp: ptr XapianFieldProcessor)
    {.importcpp: "#.add_fieldprocessor(@)".}
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring): XapianQuery
    {.importcpp: "#.parse_query(@)".}
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring,
                 flags: cuint): XapianQuery
    {.importcpp: "#.parse_query(@)".}
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring,
                 flags: cuint, defaultPrefix: cstring): XapianQuery
    {.importcpp: "#.parse_query(@)".}
proc getCorrection*(qp: XapianQueryParser): cstring
    {.importcpp: "(#.get_corrected_query_string()).c_str()".}
proc unstemBegin*(qp: XapianQueryParser, term: cstring): XapianTermIterator
    {.importcpp: "#.unstem_begin(@)".}
proc unstemEnd*(qp: XapianQueryParser, term: cstring): XapianTermIterator
    {.importcpp: "#.unstem_end(@)".}
proc getTermsBegin*(qp: XapianQueryParser): XapianTermIterator
    {.importcpp: "#.get_terms_begin()".}
proc getTermsEnd*(qp: XapianQueryParser): XapianTermIterator
    {.importcpp: "#.get_terms_end()".}
proc getDescription*(qp: XapianQueryParser): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 🔎 ENQUIRE
# =============================================================================
proc newEnquire*(db: XapianDatabase): XapianEnquire
    {.importcpp: "Xapian::Enquire(@)", constructor.}
proc newEnquire*(db: XapianWritableDatabase): XapianEnquire
    {.importcpp: "Xapian::Enquire(@)", constructor.}
proc setQuery*(e: var XapianEnquire, query: XapianQuery)
    {.importcpp: "#.set_query(@)".}
proc setQuery*(e: var XapianEnquire, query: XapianQuery, qlen: XapianTermCount)
    {.importcpp: "#.set_query(@)".}
proc getQuery*(e: XapianEnquire): XapianQuery
    {.importcpp: "#.get_query()".}

# Весовые схемы
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25Weight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25PlusWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBoolWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianTradWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianTfIdfWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianLMWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianCoordWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianDLHWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianDPHWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianInL2Weight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianIfB2Weight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianIneB2Weight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBB2Weight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianPL2Weight)
    {.importcpp: "#.set_weighting_scheme(@)".}
proc setWeightingScheme*(e: var XapianEnquire, w: XapianPL2PlusWeight)
    {.importcpp: "#.set_weighting_scheme(@)".}

proc setCollapse*(e: var XapianEnquire, slot: XapianSlot, limit: cint = 1)
    {.importcpp: "#.set_collapse_key(@)".}
proc setDocidOrder*(e: var XapianEnquire, order: cint)
    {.importcpp: "#.set_docid_order(@)".}
proc setSort*(e: var XapianEnquire, slot: XapianSlot, reverse: bool)
    {.importcpp: "#.set_sort_by_value(@)".}
proc setSortByRelevanceThenValue*(e: var XapianEnquire, slot: XapianSlot, reverse: bool)
    {.importcpp: "#.set_sort_by_relevance_then_value(@)".}
proc setSortByValueThenRelevance*(e: var XapianEnquire, slot: XapianSlot, reverse: bool)
    {.importcpp: "#.set_sort_by_value_then_relevance(@)".}
proc setSortByKey*(e: var XapianEnquire, sorter: ptr XapianKeyMaker, reverse: bool)
    {.importcpp: "#.set_sort_by_key(@)".}
proc setSortByRelevanceThenKey*(e: var XapianEnquire,
                                 sorter: ptr XapianKeyMaker, reverse: bool)
    {.importcpp: "#.set_sort_by_relevance_then_key(@)".}
proc setSortByKeyThenRelevance*(e: var XapianEnquire,
                                 sorter: ptr XapianKeyMaker, reverse: bool)
    {.importcpp: "#.set_sort_by_key_then_relevance(@)".}
proc setTimeLimit*(e: var XapianEnquire, timeLimit: cdouble)
    {.importcpp: "#.set_time_limit(@)".}
proc getMSet*(e: var XapianEnquire, first, maxitems: XapianDbCount): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getMSet*(e: var XapianEnquire, first, maxitems,
              checkatleast: XapianDbCount): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet, matchdecider: ptr XapianMatchDecider): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount,
              rset: XapianRSet): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount,
              rset: XapianRSet, flags: cint): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount,
              rset: XapianRSet, flags: cint,
              decider: ptr XapianExpandDecider): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getMatchingTermsBegin*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.get_matching_terms_begin(@)".}
proc getMatchingTermsEnd*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.get_matching_terms_end(@)".}
proc getMatchingTermsBegin*(e: XapianEnquire,
                             it: XapianMSetIterator): XapianTermIterator
    {.importcpp: "#.get_matching_terms_begin(@)".}
proc getMatchingTermsEnd*(e: XapianEnquire,
                           it: XapianMSetIterator): XapianTermIterator
    {.importcpp: "#.get_matching_terms_end(@)".}
proc addMatchSpy*(e: var XapianEnquire, spy: ptr XapianMatchSpy)
    {.importcpp: "#.add_matchspy(@)".}
proc clearMatchSpies*(e: var XapianEnquire)
    {.importcpp: "#.clear_matchspies()".}
proc getDescription*(e: XapianEnquire): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc setExpansionScheme*(e: var XapianEnquire, name: cstring,
                          k: cdouble = 1.0)
    {.importcpp: "#.set_expansion_scheme(@)".}
  ## Задаёт схему взвешивания расширения запроса.
  ## name: "bo1" (Bose-Einstein 1) или "prob"/"trad" (вероятностная, >= 1.4.26).

# =============================================================================
# 📊 MSET
# =============================================================================
proc getMatchesLowerBound*(m: XapianMSet): XapianDbCount
    {.importcpp: "#.get_matches_lower_bound()".}
proc getMatchesEstimated*(m: XapianMSet): XapianDbCount
    {.importcpp: "#.get_matches_estimated()".}
proc getMatchesUpperBound*(m: XapianMSet): XapianDbCount
    {.importcpp: "#.get_matches_upper_bound()".}
proc getUncollapsedMatchesLowerBound*(m: XapianMSet): XapianDbCount
    {.importcpp: "#.get_uncollapsed_matches_lower_bound()".}
proc getUncollapsedMatchesEstimated*(m: XapianMSet): XapianDbCount
    {.importcpp: "#.get_uncollapsed_matches_estimated()".}
proc getUncollapsedMatchesUpperBound*(m: XapianMSet): XapianDbCount
    {.importcpp: "#.get_uncollapsed_matches_upper_bound()".}
proc getMaxPossible*(m: XapianMSet): XapianWeightVal
    {.importcpp: "#.get_max_possible()".}
proc getMaxAttained*(m: XapianMSet): XapianWeightVal
    {.importcpp: "#.get_max_attained()".}
proc size*(m: XapianMSet): cint             {.importcpp: "#.size()".}
proc empty*(m: XapianMSet): bool            {.importcpp: "#.empty()".}
proc msetBegin*(m: XapianMSet): XapianMSetIterator {.importcpp: "#.begin()".}
proc msetEnd*(m: XapianMSet): XapianMSetIterator   {.importcpp: "#.end()".}
proc msetBack*(m: XapianMSet): XapianMSetIterator  {.importcpp: "#.back()".}
proc msetAt*(m: XapianMSet, i: XapianDbCount): XapianMSetIterator
    {.importcpp: "#[#]".}
proc convertToPercent*(m: XapianMSet, wt: XapianWeightVal): cint
    {.importcpp: "#.convert_to_percent(@)".}
proc convertToPercent*(m: XapianMSet, it: XapianMSetIterator): cint
    {.importcpp: "#.convert_to_percent(@)".}
proc fetch*(m: XapianMSet, b, e: XapianMSetIterator)
    {.importcpp: "#.fetch(@)".}
proc fetch*(m: XapianMSet, item: XapianMSetIterator)
    {.importcpp: "#.fetch(@)".}
  ## Prefetch-подсказка для одного элемента (удалённые/disk-based базы).
proc fetch*(m: XapianMSet)
    {.importcpp: "#.fetch()".}
proc getMSetTermFreq*(m: XapianMSet, term: cstring): XapianDbCount
    {.importcpp: "#.get_termfreq(@)".}
  ## Частота термa среди документов в выдаче (не в базе целиком).
proc getMSetTermWeight*(m: XapianMSet, term: cstring): XapianWeightVal
    {.importcpp: "#.get_termweight(@)".}
  ## Вес терма в запросе, использованный при формировании выдачи.
proc snippet*(m: XapianMSet, text: cstring,
              length: csize_t,
              flags: cuint,
              hiStart: cstring,
              hiEnd: cstring,
              omit: cstring): cstring
    {.importc: "xapian_mset_snippet", nodecl.}
  ## Нативная генерация снипета через Xapian MSet::snippet() без стеммера.
  ## Реализована в docsWorker.nim через {.emit.}.
  ## flags: комбинация SNIPPET_BACKGROUND_MODEL | SNIPPET_EXHAUSTIVE и др.
  ## Требует, чтобы в базе были сохранены позиции (indexPositions = true).
proc snippetWithStem*(m: XapianMSet, text: cstring, stem: XapianStem,
                      length: csize_t,
                      flags: cuint,
                      hiStart: cstring,
                      hiEnd: cstring,
                      omit: cstring): cstring
    {.importc: "xapian_mset_snippet_stem", nodecl.}
  ## Вариант snippet() с явным стеммером — для корректной работы с кириллицей.
  ## Реализована в docsWorker.nim через {.emit.}.
proc getDescription*(m: XapianMSet): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 📌 MSETITERATOR
# =============================================================================
proc getDocument*(it: XapianMSetIterator): XapianDocument
    {.importcpp: "#.get_document()".}
proc getWeight*(it: XapianMSetIterator): XapianWeightVal
    {.importcpp: "#.get_weight()".}
proc getPercent*(it: XapianMSetIterator): cint
    {.importcpp: "#.get_percent()".}
proc getRank*(it: XapianMSetIterator): XapianDbCount
    {.importcpp: "#.get_rank()".}
proc getCollapseKey*(it: XapianMSetIterator): cstring
    {.importcpp: "(#.get_collapse_key()).c_str()".}
proc getCollapseCount*(it: XapianMSetIterator): XapianDocId
    {.importcpp: "#.get_collapse_count()".}
proc getSortKey*(it: XapianMSetIterator): cstring
    {.importcpp: """([&]() -> const char* {
        thread_local std::string _buf;
        _buf = #.get_sort_key();
        return _buf.c_str();
    }())""".}
  ## Ключ сортировки для текущей позиции (если задана сортировка по значению/ключу).
proc getDocId*(it: XapianMSetIterator): XapianDocId
    {.importcpp: "*#".}
  ## Разыменование MSetIterator возвращает docid
proc getDescription*(it: XapianMSetIterator): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc inc*(it: var XapianMSetIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianMSetIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianMSetIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianMSetIterator): bool {.importcpp: "# != @".}

# =============================================================================
# 📋 RSET
# =============================================================================
proc newRSet*(): XapianRSet
    {.importcpp: "Xapian::RSet()", constructor.}
proc addDocument*(r: var XapianRSet, docid: XapianDocId)
    {.importcpp: "#.add_document(@)".}
proc removeDocument*(r: var XapianRSet, docid: XapianDocId)
    {.importcpp: "#.remove_document(@)".}
proc containsDocument*(r: XapianRSet, docid: XapianDocId): bool
    {.importcpp: "#.contains(@)".}
proc empty*(r: XapianRSet): bool       {.importcpp: "#.empty()".}
proc size*(r: XapianRSet): XapianDbCount {.importcpp: "#.size()".}
proc getDescription*(r: XapianRSet): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 📋 ESET & ESETITERATOR
# =============================================================================
proc size*(e: XapianESet): cint         {.importcpp: "#.size()".}
proc empty*(e: XapianESet): bool        {.importcpp: "#.empty()".}
proc getESetUpperBound*(e: XapianESet): XapianWeightVal
    {.importcpp: "#.get_ebound()".}
proc esetBegin*(e: XapianESet): XapianESetIterator {.importcpp: "#.begin()".}
proc esetEnd*(e: XapianESet): XapianESetIterator   {.importcpp: "#.end()".}
proc getDescription*(e: XapianESet): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc getTerm*(it: XapianESetIterator): cstring
    {.importcpp: """([&]() -> const char* {
        thread_local std::string _buf;
        _buf = *#;
        return _buf.c_str();
    }())""".}
  ## FIX: thread_local буфер — (*it).c_str() давал dangling pointer.
proc getWeight*(it: XapianESetIterator): XapianWeightVal
    {.importcpp: "#.get_weight()".}
proc inc*(it: var XapianESetIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianESetIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianESetIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianESetIterator): bool {.importcpp: "# != @".}

# =============================================================================
# 🔄 TERMITERATOR
# =============================================================================
proc getTerm*(it: XapianTermIterator): cstring
    {.importcpp: """([&]() -> const char* {
        thread_local std::string _buf;
        _buf = *#;
        return _buf.c_str();
    }())""".}
  ## FIX: thread_local буфер — (*it).c_str() давал dangling pointer.
proc getTermFreq*(it: XapianTermIterator): XapianDbCount
    {.importcpp: "#.get_termfreq()".}
proc getWdf*(it: XapianTermIterator): XapianTermCount
    {.importcpp: "#.get_wdf()".}
proc poslistBegin*(it: XapianTermIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_begin()".}
proc poslistEnd*(it: XapianTermIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_end()".}
proc skipTo*(it: var XapianTermIterator, tname: cstring)
    {.importcpp: "#.skip_to(@)".}
proc getDescription*(it: XapianTermIterator): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc inc*(it: var XapianTermIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianTermIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianTermIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianTermIterator): bool {.importcpp: "# != @".}

# =============================================================================
# 🔄 POSTINGITERATOR
# =============================================================================
proc getDocId*(it: XapianPostingIterator): XapianDocId
    {.importcpp: "*#".}
  ## Разыменование PostingIterator возвращает docid
proc getDocumentLength*(it: XapianPostingIterator): XapianDocLength
    {.importcpp: "#.get_doclength()".}
proc getWdf*(it: XapianPostingIterator): XapianTermCount
    {.importcpp: "#.get_wdf()".}
proc poslistBegin*(it: XapianPostingIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_begin()".}
proc poslistEnd*(it: XapianPostingIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_end()".}
proc skipTo*(it: var XapianPostingIterator, docid: XapianDocId)
    {.importcpp: "#.skip_to(@)".}
proc getDescription*(it: XapianPostingIterator): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc inc*(it: var XapianPostingIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianPostingIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianPostingIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianPostingIterator): bool {.importcpp: "# != @".}

# =============================================================================
# 🔄 VALUEITERATOR
# =============================================================================
proc getSlot*(it: XapianValueIterator): XapianSlot
    {.importcpp: "#.get_valueno()".}
proc getValue*(it: XapianValueIterator): cstring
    {.importcpp: "(*#).c_str()".}
  ## Разыменование ValueIterator возвращает std::string
proc getDocid*(it: XapianValueIterator): XapianDocId
    {.importcpp: "#.get_docid()".}
proc skipTo*(it: var XapianValueIterator, docid: XapianDocId)
    {.importcpp: "#.skip_to(@)".}
proc checkDocid*(it: var XapianValueIterator, docid: XapianDocId): bool
    {.importcpp: "#.check(@)".}
proc getDescription*(it: XapianValueIterator): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc inc*(it: var XapianValueIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianValueIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianValueIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianValueIterator): bool {.importcpp: "# != @".}

# =============================================================================
# 🔄 POSITIONITERATOR
# =============================================================================
proc getPosition*(it: XapianPositionIterator): XapianPos
    {.importcpp: "*#".}
  ## Разыменование PositionIterator возвращает termpos
proc skipTo*(it: var XapianPositionIterator, pos: XapianPos)
    {.importcpp: "#.skip_to(@)".}
proc getDescription*(it: XapianPositionIterator): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc inc*(it: var XapianPositionIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianPositionIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianPositionIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianPositionIterator): bool {.importcpp: "# != @".}

# =============================================================================
# ⚖️ ВЕСОВЫЕ СХЕМЫ — конструкторы
# =============================================================================
proc newBM25Weight*(): XapianBM25Weight
    {.importcpp: "Xapian::BM25Weight()", constructor.}
proc newBM25Weight*(k1, k2, k3, b, minNormLen: cdouble): XapianBM25Weight
    {.importcpp: "Xapian::BM25Weight(@)", constructor.}
proc newBM25PlusWeight*(): XapianBM25PlusWeight
    {.importcpp: "Xapian::BM25PlusWeight()", constructor.}
proc newBM25PlusWeight*(k1, k2, k3, b, minNormLen, delta: cdouble): XapianBM25PlusWeight
    {.importcpp: "Xapian::BM25PlusWeight(@)", constructor.}
proc newBoolWeight*(): XapianBoolWeight
    {.importcpp: "Xapian::BoolWeight()", constructor.}
proc newTradWeight*(k: cdouble = 1.0): XapianTradWeight
    {.importcpp: "Xapian::TradWeight(@)", constructor.}
proc newCoordWeight*(): XapianCoordWeight
    {.importcpp: "Xapian::CoordWeight()", constructor.}
proc newTfIdfWeight*(): XapianTfIdfWeight
    {.importcpp: "Xapian::TfIdfWeight()", constructor.}
proc newTfIdfWeight*(normalizations: cstring): XapianTfIdfWeight
    {.importcpp: "Xapian::TfIdfWeight(@)", constructor.}
proc newLMWeight*(): XapianLMWeight
    {.importcpp: "Xapian::LMWeight()", constructor.}
proc newInL2Weight*(): XapianInL2Weight
    {.importcpp: "Xapian::InL2Weight()", constructor.}
proc newInL2Weight*(c: cdouble): XapianInL2Weight
    {.importcpp: "Xapian::InL2Weight(@)", constructor.}
proc newIfB2Weight*(): XapianIfB2Weight
    {.importcpp: "Xapian::IfB2Weight()", constructor.}
proc newIfB2Weight*(c: cdouble): XapianIfB2Weight
    {.importcpp: "Xapian::IfB2Weight(@)", constructor.}
proc newIneB2Weight*(): XapianIneB2Weight
    {.importcpp: "Xapian::IneB2Weight()", constructor.}
proc newIneB2Weight*(c: cdouble): XapianIneB2Weight
    {.importcpp: "Xapian::IneB2Weight(@)", constructor.}
proc newBB2Weight*(): XapianBB2Weight
    {.importcpp: "Xapian::BB2Weight()", constructor.}
proc newBB2Weight*(c: cdouble): XapianBB2Weight
    {.importcpp: "Xapian::BB2Weight(@)", constructor.}
proc newPL2Weight*(): XapianPL2Weight
    {.importcpp: "Xapian::PL2Weight()", constructor.}
proc newPL2Weight*(c: cdouble): XapianPL2Weight
    {.importcpp: "Xapian::PL2Weight(@)", constructor.}
proc newPL2PlusWeight*(): XapianPL2PlusWeight
    {.importcpp: "Xapian::PL2PlusWeight()", constructor.}
proc newPL2PlusWeight*(c, delta: cdouble): XapianPL2PlusWeight
    {.importcpp: "Xapian::PL2PlusWeight(@)", constructor.}
proc newDLHWeight*(): XapianDLHWeight
    {.importcpp: "Xapian::DLHWeight()", constructor.}
proc newDPHWeight*(): XapianDPHWeight
    {.importcpp: "Xapian::DPHWeight()", constructor.}

# =============================================================================
# 🕵️ MATCHSPY
# =============================================================================
proc newValueCountMatchSpy*(slot: XapianSlot): XapianValueCountMatchSpy
    {.importcpp: "Xapian::ValueCountMatchSpy(@)", constructor.}
proc getTotal*(spy: XapianValueCountMatchSpy): XapianDbCount
    {.importcpp: "#.get_total()".}
proc valuesBegin*(spy: XapianValueCountMatchSpy): XapianTermIterator
    {.importcpp: "#.values_begin()".}
proc valuesEnd*(spy: XapianValueCountMatchSpy): XapianTermIterator
    {.importcpp: "#.values_end()".}
proc topValuesBegin*(spy: XapianValueCountMatchSpy, maxvalues: cint): XapianTermIterator
    {.importcpp: "#.top_values_begin(@)".}
proc topValuesEnd*(spy: XapianValueCountMatchSpy, maxvalues: cint): XapianTermIterator
    {.importcpp: "#.top_values_end(@)".}
proc getDescription*(spy: XapianValueCountMatchSpy): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 🔑 KEYMAKER
# =============================================================================
proc newMultiValueKeyMaker*(): XapianMultiValueKeyMaker
    {.importcpp: "Xapian::MultiValueKeyMaker()", constructor.}
proc addValue*(km: var XapianMultiValueKeyMaker, slot: XapianSlot,
               reverse: bool = false)
    {.importcpp: "#.add_value(@)".}

# =============================================================================
# 🗜 COMPACTOR
# =============================================================================
proc newCompactor*(): XapianCompactor
    {.importcpp: "Xapian::Compactor()", constructor.}
proc setBlockSize*(c: var XapianCompactor, blockSize: cuint)
    {.importcpp: "#.set_block_size(@)".}
proc setRenumber*(c: var XapianCompactor, renumber: bool)
    {.importcpp: "#.set_renumber(@)".}
proc setMultipass*(c: var XapianCompactor, multipass: bool)
    {.importcpp: "#.set_multipass(@)".}
proc addSource*(c: var XapianCompactor, srcdir: cstring)
    {.importcpp: "#.add_source(@)".}
proc compact*(c: var XapianCompactor, destdir: cstring)
    {.importcpp: "#.compact(@)".}
proc getDescription*(c: XapianCompactor): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 📦 REGISTRY
# =============================================================================
proc newRegistry*(): XapianRegistry
    {.importcpp: "Xapian::Registry()", constructor.}
proc registerWeightScheme*(r: var XapianRegistry, wt: XapianWeight)
    {.importcpp: "#.register_weighting_scheme(@)".}
proc registerPostingSource*(r: var XapianRegistry, src: XapianPostingSource)
    {.importcpp: "#.register_posting_source(@)".}
proc registerMatchSpy*(r: var XapianRegistry, spy: XapianMatchSpy)
    {.importcpp: "#.register_match_spy(@)".}

# =============================================================================
# 🔗 ПРОЦЕССОРЫ ДИАПАЗОНОВ
# =============================================================================
proc newStringValueRangeProcessor*(slot: XapianSlot): XapianStringValueRangeProcessor
    {.importcpp: "Xapian::StringValueRangeProcessor(@)", constructor.}
proc newStringValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                    prefix: bool = true): XapianStringValueRangeProcessor
    {.importcpp: "Xapian::StringValueRangeProcessor(@)", constructor.}
proc newDateValueRangeProcessor*(slot: XapianSlot): XapianDateValueRangeProcessor
    {.importcpp: "Xapian::DateValueRangeProcessor(@)", constructor.}
proc newDateValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                  prefix: bool = true): XapianDateValueRangeProcessor
    {.importcpp: "Xapian::DateValueRangeProcessor(@)", constructor.}
proc newNumberValueRangeProcessor*(slot: XapianSlot): XapianNumberValueRangeProcessor
    {.importcpp: "Xapian::NumberValueRangeProcessor(@)", constructor.}
proc newNumberValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                    prefix: bool = true): XapianNumberValueRangeProcessor
    {.importcpp: "Xapian::NumberValueRangeProcessor(@)", constructor.}
proc newRangeProcessor*(slot: XapianSlot): XapianRangeProcessor
    {.importcpp: "Xapian::RangeProcessor(@)", constructor.}
proc newRangeProcessor*(slot: XapianSlot, str: cstring,
                         flags: cuint = 0): XapianRangeProcessor
    {.importcpp: "Xapian::RangeProcessor(@)", constructor.}
proc newNumberRangeProcessor*(slot: XapianSlot): XapianNumberRangeProcessor
    {.importcpp: "Xapian::NumberRangeProcessor(@)", constructor.}
proc newNumberRangeProcessor*(slot: XapianSlot, str: cstring,
                               flags: cuint = 0): XapianNumberRangeProcessor
    {.importcpp: "Xapian::NumberRangeProcessor(@)", constructor.}
proc newDateRangeProcessor*(slot: XapianSlot): XapianDateRangeProcessor
    {.importcpp: "Xapian::DateRangeProcessor(@)", constructor.}
proc newDateRangeProcessor*(slot: XapianSlot, str: cstring,
                             flags: cuint = 0): XapianDateRangeProcessor
    {.importcpp: "Xapian::DateRangeProcessor(@)", constructor.}

# =============================================================================
# 📡 POSTING SOURCE
# =============================================================================
proc newValueWeightPostingSource*(slot: XapianSlot): XapianValueWeightPostingSource
    {.importcpp: "Xapian::ValueWeightPostingSource(@)", constructor.}
proc newFixedWeightPostingSource*(wt: XapianWeightVal): XapianFixedWeightPostingSource
    {.importcpp: "Xapian::FixedWeightPostingSource(@)", constructor.}
proc getTermfreqMin*(ps: XapianPostingSource): XapianDbCount
    {.importcpp: "#.get_termfreq_min()".}
proc getTermfreqEst*(ps: XapianPostingSource): XapianDbCount
    {.importcpp: "#.get_termfreq_est()".}
proc getTermfreqMax*(ps: XapianPostingSource): XapianDbCount
    {.importcpp: "#.get_termfreq_max()".}
proc getMaxWeight*(ps: XapianPostingSource): XapianWeightVal
    {.importcpp: "#.get_maxweight()".}
proc getDocid*(ps: XapianPostingSource): XapianDocId
    {.importcpp: "#.get_docid()".}
proc getWeight*(ps: XapianPostingSource): XapianWeightVal
    {.importcpp: "#.get_weight()".}
proc atEnd*(ps: XapianPostingSource): bool
    {.importcpp: "#.at_end()".}
proc getDescription*(ps: XapianPostingSource): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# =============================================================================
# 🌍 ГЕОПРОСТРАНСТВЕННЫЙ ПОИСК (xapian/geospatial.h)
# =============================================================================
type
  XapianLatLongCoord*             {.importcpp: "Xapian::LatLongCoord",             nodecl.} = object
  XapianLatLongCoords*            {.importcpp: "Xapian::LatLongCoords",            nodecl.} = object
  XapianLatLongCoordsIterator*    {.importcpp: "Xapian::LatLongCoordsIterator",    nodecl.} = object
  XapianLatLongMetric*            {.importcpp: "Xapian::LatLongMetric",            nodecl.} = object
  XapianGreatCircleMetric*        {.importcpp: "Xapian::GreatCircleMetric",        nodecl.} = object
  XapianLatLongDistancePostingSource* {.importcpp: "Xapian::LatLongDistancePostingSource", nodecl.} = object
  XapianLatLongDistanceKeyMaker*  {.importcpp: "Xapian::LatLongDistanceKeyMaker",  nodecl.} = object

# --- Утилиты конвертации ---
proc milesToMetres*(miles: cdouble): cdouble
    {.importcpp: "Xapian::miles_to_metres(@)".}
  ## Конвертирует мили в метры.
proc metresToMiles*(metres: cdouble): cdouble
    {.importcpp: "Xapian::metres_to_miles(@)".}
  ## Конвертирует метры в мили.

# --- LatLongCoord ---
proc newLatLongCoord*(): XapianLatLongCoord
    {.importcpp: "Xapian::LatLongCoord()", constructor.}
proc newLatLongCoord*(latitude, longitude: cdouble): XapianLatLongCoord
    {.importcpp: "Xapian::LatLongCoord(@)", constructor.}
proc serialise*(c: XapianLatLongCoord): cstring
    {.importcpp: "(#.serialise()).c_str()".}
proc getDescription*(c: XapianLatLongCoord): cstring
    {.importcpp: "(#.get_description()).c_str()".}

# --- LatLongCoords (коллекция координат) ---
proc newLatLongCoords*(): XapianLatLongCoords
    {.importcpp: "Xapian::LatLongCoords()", constructor.}
proc newLatLongCoords*(coord: XapianLatLongCoord): XapianLatLongCoords
    {.importcpp: "Xapian::LatLongCoords(@)", constructor.}
proc append*(coords: var XapianLatLongCoords, coord: XapianLatLongCoord)
    {.importcpp: "#.append(@)".}
proc empty*(coords: XapianLatLongCoords): bool
    {.importcpp: "#.empty()".}
proc serialise*(coords: XapianLatLongCoords): cstring
    {.importcpp: "(#.serialise()).c_str()".}
proc getDescription*(coords: XapianLatLongCoords): cstring
    {.importcpp: "(#.get_description()).c_str()".}
proc coordsBegin*(coords: XapianLatLongCoords): XapianLatLongCoordsIterator
    {.importcpp: "#.begin()".}
proc coordsEnd*(coords: XapianLatLongCoords): XapianLatLongCoordsIterator
    {.importcpp: "#.end()".}

# --- LatLongCoordsIterator ---
proc `==`*(a, b: XapianLatLongCoordsIterator): bool {.importcpp: "# == @".}
proc `!=`*(a, b: XapianLatLongCoordsIterator): bool {.importcpp: "# != @".}
proc inc*(it: var XapianLatLongCoordsIterator) {.importcpp: "++#".}

# --- GreatCircleMetric (расстояние по большому кругу) ---
proc newGreatCircleMetric*(): XapianGreatCircleMetric
    {.importcpp: "Xapian::GreatCircleMetric()", constructor.}
proc newGreatCircleMetric*(earthRadiusMetres: cdouble): XapianGreatCircleMetric
    {.importcpp: "Xapian::GreatCircleMetric(@)", constructor.}

# --- LatLongDistancePostingSource ---
## Posting source для ранжирования по расстоянию от заданной точки.
## Документы должны иметь сериализованный LatLongCoords в слоте slot.
## Используйте serialise(coords).c_str() для записи в addValue().
proc newLatLongDistancePostingSource*(slot: XapianSlot,
    coords: XapianLatLongCoords, maxRange: cdouble = 0.0): XapianLatLongDistancePostingSource
    {.importcpp: "Xapian::LatLongDistancePostingSource(@)", constructor.}
proc newLatLongDistancePostingSource*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianGreatCircleMetric,
    maxRange: cdouble = 0.0): XapianLatLongDistancePostingSource
    {.importcpp: "Xapian::LatLongDistancePostingSource(@)", constructor.}

# --- LatLongDistanceKeyMaker ---
## KeyMaker для сортировки результатов по возрастанию расстояния от точки.
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords): XapianLatLongDistanceKeyMaker
    {.importcpp: "Xapian::LatLongDistanceKeyMaker(@)", constructor.}
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords,
    metric: XapianGreatCircleMetric): XapianLatLongDistanceKeyMaker
    {.importcpp: "Xapian::LatLongDistanceKeyMaker(@)", constructor.}
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianGreatCircleMetric,
    defDist: cdouble): XapianLatLongDistanceKeyMaker
    {.importcpp: "Xapian::LatLongDistanceKeyMaker(@)", constructor.}

proc newQueryFromPostingSource*(ps: ptr XapianLatLongDistancePostingSource): XapianQuery
    {.importcpp: "Xapian::Query(reinterpret_cast<Xapian::PostingSource*>(#))", constructor.}
  ## Оборачивает LatLongDistancePostingSource в Query для геопоиска.
  ## ps должен оставаться живым всё время жизни созданного Query и Enquire:
  ## держите его на стеке в той же proc, что вызывает getMSet().

# =============================================================================
# 🔢 КОНСТАНТЫ — Document flags
# =============================================================================
const
  DOC_ASSUME_VALID* = 1
    ## Передаётся в get_document(did, flags) для пропуска проверки
    ## существования документа — небольшое ускорение когда docid заведомо верен.

{.pop.}














