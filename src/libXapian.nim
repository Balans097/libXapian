# libXapian.nim
# Монолитная FFI-обёртка над C++ API Xapian 2.x (проверено по xapian-core 2.2.1).
#
# Компиляция:  nim cpp -d:release main.nim
#   Требуется C++17 (Xapian 2.x использует std::string_view) — флаг
#   -std=c++17 добавляется автоматически через {.passC.} ниже.
#   Линковка с -lxapian тоже подключается автоматически.
#
# ЧТО ИЗМЕНЕНО ОТНОСИТЕЛЬНО ВЕРСИИ ДЛЯ 1.4.x (кратко):
#   - Иерархия классов Xapian повторена через `object of` (наследование C++),
#     поэтому процедуры Database принимают и WritableDatabase без дублей,
#     а Weight/KeyMaker/Stopper/PostingSource/MatchSpy передаются как база.
#   - Все функции, возвращающие cstring из временного std::string, переведены
#     на thread_local буфер (раньше (...).c_str() давал висячий указатель).
#   - Бинарные данные (serialise, значения со нулевыми байтами) идут через
#     тип XapianBytes и не обрезаются по первому \0.
#   - Целочисленные параметры, которые C++ принимает как enum, приводятся
#     через static_cast в шаблонах — код не зависит от флага -fpermissive.
#   - Удалено то, чего нет в 2.x (ValueRangeProcessor и потомки, LMWeight,
#     DB_BACKEND_CHERT, WritableDatabase::cancel, Compactor-методы и т.д.).
#   - Исправлены неверные константы (DOCID_ORDER_*, COMPACT_*).
#   - Добавлены функции из xapian-core 2.2.1 (positionlist, lock/unlock,
#     check, reconstruct_text, диверсификация MSet, edit-distance запросы,
#     LMJM/LMDirichlet/LMAbsDiscount/LM2Stage/Dice, Unicode-утилиты и др.).
#
# ВАЖНО ПРО ВРЕМЯ ЖИЗНИ:
#   - cstring, возвращаемые геттерами, указывают на thread_local буфер
#     конкретного места вызова: копируйте результат (`$x`) сразу.
#   - Stopper, KeyMaker, MatchSpy, PostingSource и т.п. нельзя копировать;
#     объект должен жить, пока жив использующий его QueryParser/Enquire.
#   - Исключения Xapian (Xapian::Error и потомки) ловятся обычным
#     `except XapianDatabaseOpeningError as e:` — иерархия объявлена как
#     импортированные C++ типы без RootObj.
#   - Типы Xapian с нетривиальным конструктором не объявляйте глобальными
#     переменными верхнего уровня (там Nim использует присваивание).

{.passL: "-lxapian".}
{.passC: "-std=c++17".}

# Проверка версии заголовков на этапе компиляции C++.
{.emit: """/*TYPESECTION*/
#include <xapian.h>
static_assert(XAPIAN_AT_LEAST(2, 0, 0),
              "libXapian.nim рассчитана на Xapian >= 2.0");
""".}

# =============================================================================
# ШАБЛОНЫ БЕЗОПАСНОГО ВОЗВРАТА cstring ИЗ std::string
# Выражение, возвращающее std::string, копируется в thread_local буфер
# конкретного места вызова; указатель действителен до следующего вызова
# того же места в том же потоке. Копируйте результат сразу: `$x`.
# =============================================================================
func csOf(expr: static string): string =
  "([&]() -> char* { thread_local std::string b_; b_ = " & expr &
  "; return const_cast<char*>(b_.c_str()); }())"

{.push header: "xapian.h".}

# =============================================================================
# БАЗОВЫЕ ТИПЫ (typedef-ы из xapian/types.h)
# =============================================================================
type
  XapianDocId*     = cuint     ## Xapian::docid
  XapianTermCount* = cuint     ## Xapian::termcount
  XapianDocLength* = cuint     ## длина документа (termcount)
  XapianPercent*   = cint      ## процент релевантности [0..100]
  XapianSlot*      = cuint     ## Xapian::valueno
  XapianDbCount*   = cuint     ## Xapian::doccount
  XapianPos*       = cuint     ## Xapian::termpos
  XapianWeightVal* = cdouble   ## double

const
  BAD_VALUENO* = 0xffffffff'u32  ## Xapian::BAD_VALUENO — «нет слота»

# =============================================================================
# КОНСТАНТЫ — флаги базы данных (xapian/constants.h)
# =============================================================================
const
  DB_CREATE_OR_OPEN*      = 0x00  ## Открыть или создать (по умолчанию)
  DB_CREATE_OR_OVERWRITE* = 0x01  ## Создать или перезаписать
  DB_CREATE*              = 0x02  ## Только создать; ошибка, если есть
  DB_OPEN*                = 0x03  ## Только открыть; ошибка, если нет
  DB_NO_SYNC*             = 0x04  ## Не вызывать fsync при commit
  DB_FULL_SYNC*           = 0x08  ## Принудительная запись на диск
  DB_DANGEROUS*           = 0x10  ## Обновление «на месте» (без снимка)
  DB_NO_TERMLIST*         = 0x20  ## Не создавать таблицу термлистов
  DB_RETRY_LOCK*          = 0x40  ## Ждать снятия блокировки записи
  DB_BACKEND_GLASS*       = 0x100 ## Glass backend
  DB_BACKEND_STUB*        = 0x300 ## Stub-базы (список шардов в файле)
  DB_BACKEND_INMEMORY*    = 0x400 ## In-memory база
  DB_BACKEND_HONEY*       = 0x500 ## Honey backend (только чтение, 2.x)

const
  DBCHECK_SHORT_TREE*   = 1   ## Database::check: краткая проверка дерева
  DBCHECK_FULL_TREE*    = 2   ## полная проверка дерева
  DBCHECK_SHOW_FREELIST* = 4  ## показать список свободных блоков
  DBCHECK_SHOW_STATS*   = 8   ## показать статистику
  DBCHECK_FIX*          = 16  ## попытаться исправить

const
  DBCOMPACT_NO_RENUMBER* = 4   ## Не перенумеровывать docid при compact
  DBCOMPACT_MULTIPASS*   = 8   ## Многопроходная компактация
  DBCOMPACT_SINGLE_FILE* = 16  ## Результат — один файл (glass)
  # Прежние имена обёртки (значения были неверны: 1/2/4):
  COMPACT_NO_RENUMBER*   = DBCOMPACT_NO_RENUMBER
  COMPACT_MULTIPASS*     = DBCOMPACT_MULTIPASS
  COMPACT_SINGLE_FILE*   = DBCOMPACT_SINGLE_FILE

const
  DOC_ASSUME_VALID* = 1  ## get_document(): не проверять существование docid

# =============================================================================
# КОНСТАНТЫ — операторы Query::op
# =============================================================================
const
  QUERY_OP_AND*           = 0
  QUERY_OP_OR*            = 1
  QUERY_OP_AND_NOT*       = 2
  QUERY_OP_XOR*           = 3
  QUERY_OP_AND_MAYBE*     = 4
  QUERY_OP_FILTER*        = 5
  QUERY_OP_NEAR*          = 6
  QUERY_OP_PHRASE*        = 7
  QUERY_OP_VALUE_RANGE*   = 8
  QUERY_OP_SCALE_WEIGHT*  = 9
  QUERY_OP_ELITE_SET*     = 10
  QUERY_OP_VALUE_GE*      = 11
  QUERY_OP_VALUE_LE*      = 12
  QUERY_OP_SYNONYM*       = 13
  QUERY_OP_MAX*           = 14
  QUERY_OP_WILDCARD*      = 15
  QUERY_OP_EDIT_DISTANCE* = 16  ## 2.x: нечёткий поиск по расстоянию правок
  QUERY_OP_INVALID*       = 99
  QUERY_LEAF_TERM*            = 100
  QUERY_LEAF_POSTING_SOURCE*  = 101
  QUERY_LEAF_MATCH_ALL*       = 102
  QUERY_LEAF_MATCH_NOTHING*   = 103

const
  WILDCARD_LIMIT_ERROR*         = 0x00  ## Ошибка при превышении лимита
  WILDCARD_LIMIT_FIRST*         = 0x01  ## Взять первые термы по алфавиту
  WILDCARD_LIMIT_MOST_FREQUENT* = 0x02  ## Взять самые частые
  WILDCARD_PATTERN_MULTI*       = 0x10  ## '*' — любая последовательность
  WILDCARD_PATTERN_SINGLE*      = 0x20  ## '?' — один символ
  WILDCARD_PATTERN_GLOB*        = 0x30  ## и то и другое

# =============================================================================
# КОНСТАНТЫ — флаги QueryParser::feature_flag
# =============================================================================
const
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
  FLAG_NGRAMS*                  = 2048
  FLAG_CJK_NGRAM*               = 2048   ## устаревший псевдоним FLAG_NGRAMS
  FLAG_WORD_BREAKS*             = 4096
  FLAG_WILDCARD_MULTI*          = 8192
  FLAG_WILDCARD_SINGLE*         = 16384
  FLAG_WILDCARD_GLOB*           = 24576
  FLAG_FUZZY*                   = 32768  ## 2.x: нечёткие термы (edit distance)
  FLAG_ACCUMULATE*              = 65536
  FLAG_NO_POSITIONS*            = 0x20000
  FLAG_NO_PROPER_NOUN_HEURISTIC* = 0x40000 ## 2.x: не считать слова с заглавной
                                           ## буквы именами собственными
  FLAG_DEFAULT*                 = 7      ## PHRASE | BOOLEAN | LOVEHATE
  # Историческое имя обёртки. Значение 262144 == 0x40000 и в 2.x совпадает
  # с FLAG_NO_PROPER_NOUN_HEURISTIC (отдельного флага «стемминг» в Xapian нет).
  FLAG_STEMMING*                = FLAG_NO_PROPER_NOUN_HEURISTIC

# =============================================================================
# КОНСТАНТЫ — стратегии стемминга и стоп-слов
# =============================================================================
const
  STEM_NONE*          = 0
  STEM_SOME*          = 1
  STEM_ALL*           = 2
  STEM_ALL_Z*         = 3
  STEM_SOME_FULL_POS* = 4

const
  STOP_NONE*    = 0  ## Не отбрасывать стоп-слова
  STOP_ALL*     = 1  ## Отбрасывать все стоп-слова
  STOP_STEMMED* = 2  ## Отбрасывать и по стеммированной форме

# =============================================================================
# КОНСТАНТЫ — порядок docid, snippet, ESet, TermGenerator
# =============================================================================
const
  # ВНИМАНИЕ: в прежней версии значения были перепутаны.
  DOCID_ORDER_DESCENDING* = 0
  DOCID_ORDER_ASCENDING*  = 1
  DOCID_ORDER_DONT_CARE*  = 2

const
  SNIPPET_BACKGROUND_MODEL*    = 1
  SNIPPET_EXHAUSTIVE*          = 2
  SNIPPET_EMPTY_WITHOUT_MATCH* = 4
  SNIPPET_NGRAMS*              = 2048
  SNIPPET_CJK_NGRAM*           = 2048
  SNIPPET_WORD_BREAKS*         = 4096

const
  ESET_INCLUDE_QUERY_TERMS* = 1  ## Enquire::INCLUDE_QUERY_TERMS
  ESET_USE_EXACT_TERMFREQ*  = 2  ## Enquire::USE_EXACT_TERMFREQ

const
  TERMGEN_SPELLING*     = 128    ## TermGenerator::FLAG_SPELLING
  TERMGEN_SYNONYM*      = 256    ## оставлено для совместимости (в 2.x нет)
  TERMGEN_NGRAMS*       = 2048   ## TermGenerator::FLAG_NGRAMS
  TERMGEN_WORD_BREAKS*  = 4096   ## TermGenerator::FLAG_WORD_BREAKS

# =============================================================================
# ИЕРАРХИЯ ИСКЛЮЧЕНИЙ (xapian/error.h, 2.x)
# Корень объявлен БЕЗ `object of RootObj` и с `inheritable`: тогда Nim
# распознаёт цепочку как импортированные C++ исключения и генерирует
# catch (Xapian::XxxError&).
# =============================================================================
type
  XapianError* {.importcpp: "Xapian::Error", inheritable.} = object
  XapianLogicError* {.importcpp: "Xapian::LogicError".} = object of XapianError
  XapianAssertionError* {.importcpp: "Xapian::AssertionError".} = object of XapianLogicError
  XapianInvalidArgumentError* {.importcpp: "Xapian::InvalidArgumentError".} = object of XapianLogicError
  XapianInvalidOperationError* {.importcpp: "Xapian::InvalidOperationError".} = object of XapianLogicError
  XapianUnimplementedError* {.importcpp: "Xapian::UnimplementedError".} = object of XapianLogicError
  XapianRuntimeError* {.importcpp: "Xapian::RuntimeError".} = object of XapianError
  XapianDatabaseError* {.importcpp: "Xapian::DatabaseError".} = object of XapianRuntimeError
  XapianDatabaseCorruptError* {.importcpp: "Xapian::DatabaseCorruptError".} = object of XapianDatabaseError
  XapianDatabaseCreateError* {.importcpp: "Xapian::DatabaseCreateError".} = object of XapianDatabaseError
  XapianDatabaseLockError* {.importcpp: "Xapian::DatabaseLockError".} = object of XapianDatabaseError
  XapianDatabaseModifiedError* {.importcpp: "Xapian::DatabaseModifiedError".} = object of XapianDatabaseError
  XapianDatabaseClosedError* {.importcpp: "Xapian::DatabaseClosedError".} = object of XapianDatabaseError
  XapianDatabaseOpeningError* {.importcpp: "Xapian::DatabaseOpeningError".} = object of XapianDatabaseError
  XapianDatabaseVersionError* {.importcpp: "Xapian::DatabaseVersionError".} = object of XapianDatabaseOpeningError
  XapianDatabaseNotFoundError* {.importcpp: "Xapian::DatabaseNotFoundError".} = object of XapianDatabaseOpeningError
  XapianDocNotFoundError* {.importcpp: "Xapian::DocNotFoundError".} = object of XapianRuntimeError
  XapianFeatureUnavailableError* {.importcpp: "Xapian::FeatureUnavailableError".} = object of XapianRuntimeError
  XapianInternalError* {.importcpp: "Xapian::InternalError".} = object of XapianRuntimeError
  XapianNetworkError* {.importcpp: "Xapian::NetworkError".} = object of XapianRuntimeError
  XapianNetworkTimeoutError* {.importcpp: "Xapian::NetworkTimeoutError".} = object of XapianNetworkError
  XapianQueryParserError* {.importcpp: "Xapian::QueryParserError".} = object of XapianRuntimeError
  XapianSerialisationError* {.importcpp: "Xapian::SerialisationError".} = object of XapianRuntimeError
  XapianRangeError* {.importcpp: "Xapian::RangeError".} = object of XapianRuntimeError
  XapianWildcardError* {.importcpp: "Xapian::WildcardError".} = object of XapianRuntimeError

# =============================================================================
# ТИПЫ — основные объекты (иерархия повторяет C++)
# =============================================================================
type
  XapianDatabase* {.importcpp: "Xapian::Database", inheritable.} = object
  XapianWritableDatabase* {.importcpp: "Xapian::WritableDatabase".} = object of XapianDatabase
  XapianDocument*      {.importcpp: "Xapian::Document".}      = object
  XapianStem*          {.importcpp: "Xapian::Stem".}          = object
  XapianQuery*         {.importcpp: "Xapian::Query".}         = object
  XapianQueryParser*   {.importcpp: "Xapian::QueryParser".}   = object
  XapianTermGenerator* {.importcpp: "Xapian::TermGenerator".} = object
  XapianEnquire*       {.importcpp: "Xapian::Enquire".}       = object
  XapianMSet*          {.importcpp: "Xapian::MSet".}          = object
  XapianESet*          {.importcpp: "Xapian::ESet".}          = object
  XapianRSet*          {.importcpp: "Xapian::RSet".}          = object
  XapianRegistry*      {.importcpp: "Xapian::Registry".}      = object
  XapianCompactor*     {.importcpp: "Xapian::Compactor".}     = object

# Итераторы (все — однонаправленные, кроме MSet/ESet: у них есть и `--`)
type
  XapianTermIterator*     {.importcpp: "Xapian::TermIterator".}     = object
  XapianPostingIterator*  {.importcpp: "Xapian::PostingIterator".}  = object
  XapianValueIterator*    {.importcpp: "Xapian::ValueIterator".}    = object
  XapianPositionIterator* {.importcpp: "Xapian::PositionIterator".} = object
  XapianMSetIterator*     {.importcpp: "Xapian::MSetIterator".}     = object
  XapianESetIterator*     {.importcpp: "Xapian::ESetIterator".}     = object

# Весовые схемы: Weight — абстрактная база, остальные её наследуют.
type
  XapianWeight* {.importcpp: "Xapian::Weight", inheritable.} = object
  XapianBM25Weight*     {.importcpp: "Xapian::BM25Weight".}     = object of XapianWeight
  XapianBM25PlusWeight* {.importcpp: "Xapian::BM25PlusWeight".} = object of XapianWeight
  XapianBoolWeight*     {.importcpp: "Xapian::BoolWeight".}     = object of XapianWeight
  XapianTradWeight*     {.importcpp: "Xapian::TradWeight".}     = object of XapianWeight
  XapianCoordWeight*    {.importcpp: "Xapian::CoordWeight".}    = object of XapianWeight
  XapianDiceWeight*     {.importcpp: "Xapian::DiceWeight".}     = object of XapianWeight
  XapianTfIdfWeight*    {.importcpp: "Xapian::TfIdfWeight".}    = object of XapianWeight
  XapianInL2Weight*     {.importcpp: "Xapian::InL2Weight".}     = object of XapianWeight
  XapianIfB2Weight*     {.importcpp: "Xapian::IfB2Weight".}     = object of XapianWeight
  XapianIneB2Weight*    {.importcpp: "Xapian::IneB2Weight".}    = object of XapianWeight
  XapianBB2Weight*      {.importcpp: "Xapian::BB2Weight".}      = object of XapianWeight
  XapianPL2Weight*      {.importcpp: "Xapian::PL2Weight".}      = object of XapianWeight
  XapianPL2PlusWeight*  {.importcpp: "Xapian::PL2PlusWeight".}  = object of XapianWeight
  XapianDLHWeight*      {.importcpp: "Xapian::DLHWeight".}      = object of XapianWeight
  XapianDPHWeight*      {.importcpp: "Xapian::DPHWeight".}      = object of XapianWeight
  XapianLMJMWeight*         {.importcpp: "Xapian::LMJMWeight".}         = object of XapianWeight
  XapianLMDirichletWeight*  {.importcpp: "Xapian::LMDirichletWeight".}  = object of XapianWeight
  XapianLMAbsDiscountWeight* {.importcpp: "Xapian::LMAbsDiscountWeight".} = object of XapianWeight
  XapianLM2StageWeight*     {.importcpp: "Xapian::LM2StageWeight".}     = object of XapianWeight

# Deciders
type
  XapianMatchDecider* {.importcpp: "Xapian::MatchDecider", inheritable.} = object
  XapianValueSetMatchDecider* {.importcpp: "Xapian::ValueSetMatchDecider".} = object of XapianMatchDecider
  XapianExpandDecider* {.importcpp: "Xapian::ExpandDecider", inheritable.} = object
  XapianExpandDeciderAnd* {.importcpp: "Xapian::ExpandDeciderAnd".} = object of XapianExpandDecider
  XapianExpandDeciderFilterTerms* {.importcpp: "Xapian::ExpandDeciderFilterTerms".} = object of XapianExpandDecider

# Posting sources
type
  XapianPostingSource* {.importcpp: "Xapian::PostingSource", inheritable.} = object
  XapianValuePostingSource* {.importcpp: "Xapian::ValuePostingSource".} = object of XapianPostingSource
  XapianValueWeightPostingSource* {.importcpp: "Xapian::ValueWeightPostingSource".} = object of XapianValuePostingSource
  XapianValueMapPostingSource* {.importcpp: "Xapian::ValueMapPostingSource".} = object of XapianValuePostingSource
  XapianDecreasingValueWeightPostingSource* {.importcpp: "Xapian::DecreasingValueWeightPostingSource".} = object of XapianValueWeightPostingSource
  XapianFixedWeightPostingSource* {.importcpp: "Xapian::FixedWeightPostingSource".} = object of XapianPostingSource

# Процессоры полей и диапазонов (2.x: только RangeProcessor-семейство)
type
  XapianFieldProcessor* {.importcpp: "Xapian::FieldProcessor", inheritable.} = object
  XapianRangeProcessor* {.importcpp: "Xapian::RangeProcessor", inheritable.} = object
  XapianDateRangeProcessor* {.importcpp: "Xapian::DateRangeProcessor".} = object of XapianRangeProcessor
  XapianNumberRangeProcessor* {.importcpp: "Xapian::NumberRangeProcessor".} = object of XapianRangeProcessor

# Stopper / KeyMaker / MatchSpy
type
  XapianStopper* {.importcpp: "Xapian::Stopper", inheritable.} = object
  XapianSimpleStopper* {.importcpp: "Xapian::SimpleStopper".} = object of XapianStopper
  XapianKeyMaker* {.importcpp: "Xapian::KeyMaker", inheritable.} = object
  XapianMultiValueKeyMaker* {.importcpp: "Xapian::MultiValueKeyMaker".} = object of XapianKeyMaker
  XapianMatchSpy* {.importcpp: "Xapian::MatchSpy", inheritable.} = object
  XapianValueCountMatchSpy* {.importcpp: "Xapian::ValueCountMatchSpy".} = object of XapianMatchSpy

# Геопоиск (xapian/geospatial.h)
type
  XapianLatLongCoord* {.importcpp: "Xapian::LatLongCoord".} = object
    latitude*: cdouble     ## широта, градусы
    longitude*: cdouble    ## долгота, градусы
  XapianLatLongCoords* {.importcpp: "Xapian::LatLongCoords".} = object
  XapianLatLongCoordsIterator* {.importcpp: "Xapian::LatLongCoordsIterator".} = object
  XapianLatLongMetric* {.importcpp: "Xapian::LatLongMetric", inheritable.} = object
  XapianGreatCircleMetric* {.importcpp: "Xapian::GreatCircleMetric".} = object of XapianLatLongMetric
  XapianLatLongDistancePostingSource* {.importcpp: "Xapian::LatLongDistancePostingSource".} = object of XapianValuePostingSource
  XapianLatLongDistanceKeyMaker* {.importcpp: "Xapian::LatLongDistanceKeyMaker".} = object of XapianKeyMaker

# =============================================================================
# БИНАРНО-БЕЗОПАСНАЯ СТРОКА (std::string)
# serialise()/get_value() могут содержать нулевые байты — cstring их обрезал бы.
# Пример: LatLongCoords::serialise() всегда содержит \0, и прежний
# addValue(doc, slot, serialise(coords)) сохранял обрезанное значение.
# =============================================================================
type
  XapianBytes* {.importcpp: "std::string", header: "<string>".} = object

# Список подзапросов (std::vector<Xapian::Query>) для n-арных операторов
# AND/OR/NEAR/PHRASE/... — безопасная замена seq[XapianQuery]: Nim не должен
# перемещать C++ объекты memcpy-ем при росте последовательности.
type
  XapianQueryList* {.importcpp: "std::vector<Xapian::Query>", header: "<vector>".} = object

proc bytesSize(b: XapianBytes): csize_t {.importcpp: "#.size()".}
proc bytesData(b: XapianBytes): pointer {.importcpp: "(void*)#.data()".}
proc bytesFromRaw(p: pointer, n: csize_t): XapianBytes
    {.importcpp: "std::string((const char*)#, #)".}


# =============================================================================
# МЕТОДЫ ОШИБОК
# =============================================================================
proc getMsg*(e: XapianError): cstring          {.importcpp: "const_cast<char*>(#.get_msg().c_str())".}
proc getType*(e: XapianError): cstring         {.importcpp: "const_cast<char*>(#.get_type())".}
proc getContext*(e: XapianError): cstring      {.importcpp: "const_cast<char*>(#.get_context().c_str())".}
proc getErrorString*(e: XapianError): cstring  {.importcpp: "const_cast<char*>(#.get_error_string())".}
  ## Может вернуть nil, если у ошибки нет errno-строки.
proc getDescription*(e: XapianError): cstring  {.importcpp: csOf("#.get_description()").}

# =============================================================================
# ВЕРСИЯ
# =============================================================================
proc xapianVersionString*(): cstring {.importcpp: "const_cast<char*>(Xapian::version_string())".}
  ## Версия библиотеки, с которой слинкована программа.
proc xapianMajorVersion*(): cint     {.importcpp: "Xapian::major_version()".}
proc xapianMinorVersion*(): cint     {.importcpp: "Xapian::minor_version()".}
proc xapianRevision*(): cint         {.importcpp: "Xapian::revision()".}
proc xapianHeaderVersion*(): cstring {.importcpp: "const_cast<char*>(XAPIAN_VERSION)".}
  ## Версия заголовков, с которыми скомпилирована обёртка.

# =============================================================================
# ЧИСЛОВОЕ КОДИРОВАНИЕ (xapian/queryparser.h)
# =============================================================================
proc sortableSerialiseBytes*(value: cdouble): XapianBytes
    {.importcpp: "Xapian::sortable_serialise(@)".}
  ## Бинарно-безопасная форма (рекомендуется).
proc sortableSerialise*(value: cdouble): cstring
    {.importcpp: csOf("Xapian::sortable_serialise(#)").}
  ## Строка с сохранением порядка сортировки. Для чисел результат не содержит
  ## \0, но предпочтительнее sortableSerialiseBytes().
proc sortableUnserialise*(serialised: cstring): cdouble
    {.importcpp: "Xapian::sortable_unserialise(#)".}
proc sortableUnserialise*(serialised: XapianBytes): cdouble
    {.importcpp: "Xapian::sortable_unserialise(#)".}

# =============================================================================
# DATABASE — конструкторы
# =============================================================================
proc newDatabase*(): XapianDatabase
    {.importcpp: "Xapian::Database()", constructor.}
proc newDatabase*(path: cstring): XapianDatabase
    {.importcpp: "Xapian::Database(@)", constructor.}
proc newDatabase*(path: cstring, flags: cint): XapianDatabase
    {.importcpp: "Xapian::Database(@)", constructor.}
proc newDatabaseFromFd*(fd: cint, flags: cint = 0): XapianDatabase
    {.importcpp: "Xapian::Database(@)", constructor.}
  ## Открывает базу по уже открытому файловому дескриптору (2.x).

proc newWritableDatabase*(): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase()", constructor.}
proc newWritableDatabase*(path: cstring, flags: cint): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase(@)", constructor.}
proc newWritableDatabase*(path: cstring, flags: cint,
                          blockSize: cint): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase(@)", constructor.}
proc newInMemoryDatabase*(): XapianWritableDatabase
    {.importcpp: "Xapian::WritableDatabase(std::string_view(\"\"), Xapian::DB_BACKEND_INMEMORY)".}

# =============================================================================
# DATABASE — чтение (WritableDatabase наследует все эти процедуры)
# =============================================================================
proc addDatabase*(db: var XapianDatabase, other: XapianDatabase)
    {.importcpp: "#.add_database(@)".}
proc addDatabase*(db: var XapianWritableDatabase, other: XapianWritableDatabase)
    {.importcpp: "#.add_database(@)".}
proc shardCount*(db: XapianDatabase): csize_t {.importcpp: "#.size()".}
  ## Число шардов (Database::size(), 2.x).
proc reopen*(db: var XapianDatabase): bool {.importcpp: "#.reopen()".}
proc close*(db: var XapianDatabase)        {.importcpp: "#.close()".}
proc getDescription*(db: XapianDatabase): cstring
    {.importcpp: csOf("#.get_description()").}
proc getDoccount*(db: XapianDatabase): XapianDbCount
    {.importcpp: "#.get_doccount()".}
proc getLastdocid*(db: XapianDatabase): XapianDocId
    {.importcpp: "#.get_lastdocid()".}
proc getAvlength*(db: XapianDatabase): XapianWeightVal
    {.importcpp: "#.get_average_length()".}
proc getAveragelength*(db: XapianDatabase): XapianWeightVal
    {.importcpp: "#.get_average_length()".}
proc getTotalLength*(db: XapianDatabase): culonglong
    {.importcpp: "#.get_total_length()".}
proc getTermfreq*(db: XapianDatabase, term: cstring): XapianDbCount
    {.importcpp: "#.get_termfreq(std::string_view(#))".}
proc termExists*(db: XapianDatabase, term: cstring): bool
    {.importcpp: "#.term_exists(std::string_view(#))".}
proc getCollectionFreq*(db: XapianDatabase, term: cstring): XapianTermCount
    {.importcpp: "#.get_collection_freq(std::string_view(#))".}
proc getValueFreq*(db: XapianDatabase, slot: XapianSlot): XapianDbCount
    {.importcpp: "#.get_value_freq(@)".}
proc getValueLowerBound*(db: XapianDatabase, slot: XapianSlot): cstring
    {.importcpp: csOf("#.get_value_lower_bound(#)").}
proc getValueUpperBound*(db: XapianDatabase, slot: XapianSlot): cstring
    {.importcpp: csOf("#.get_value_upper_bound(#)").}
proc getDocumentLengthLowerBound*(db: XapianDatabase): XapianDocLength
    {.importcpp: "#.get_doclength_lower_bound()".}
proc getDocumentLengthUpperBound*(db: XapianDatabase): XapianDocLength
    {.importcpp: "#.get_doclength_upper_bound()".}
proc getUniqueTermsLowerBound*(db: XapianDatabase): XapianTermCount
    {.importcpp: "#.get_unique_terms_lower_bound()".}
proc getUniqueTermsUpperBound*(db: XapianDatabase): XapianTermCount
    {.importcpp: "#.get_unique_terms_upper_bound()".}
proc getWdfUpperBound*(db: XapianDatabase, term: cstring): XapianTermCount
    {.importcpp: "#.get_wdf_upper_bound(std::string_view(#))".}
proc getDocLength*(db: XapianDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_doclength(@)".}
proc getUniqueTerms*(db: XapianDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_unique_terms(@)".}
proc getWdfDocMax*(db: XapianDatabase, did: XapianDocId): XapianTermCount
    {.importcpp: "#.get_wdfdocmax(@)".}
proc getDocument*(db: XapianDatabase, docid: XapianDocId): XapianDocument
    {.importcpp: "#.get_document(@)".}
proc getDocument*(db: XapianDatabase, docid: XapianDocId,
                  flags: cuint): XapianDocument
    {.importcpp: "#.get_document(@)".}
proc getSpellingSuggestion*(db: XapianDatabase, word: cstring): cstring
    {.importcpp: csOf("#.get_spelling_suggestion(std::string_view(#))").}
proc getSpellingSuggestion*(db: XapianDatabase, word: cstring,
                            maxEditDistance: cuint): cstring
    {.importcpp: csOf("#.get_spelling_suggestion(std::string_view(#), #)").}
proc getMetadata*(db: XapianDatabase, key: cstring): cstring
    {.importcpp: csOf("#.get_metadata(std::string_view(#))").}
proc getUUID*(db: XapianDatabase): cstring
    {.importcpp: csOf("#.get_uuid()").}
proc getRevision*(db: XapianDatabase): cuint
    {.importcpp: "#.get_revision()".}
  ## Номер ревизии (glass/honey).
proc hasPositions*(db: XapianDatabase): bool {.importcpp: "#.has_positions()".}
proc keepAlive*(db: XapianDatabase)          {.importcpp: "#.keep_alive()".}
proc isLocked*(db: XapianDatabase): bool     {.importcpp: "#.locked()".}
proc lockDatabase*(db: var XapianDatabase, flags: cint = 0): XapianWritableDatabase
    {.importcpp: "#.lock(@)".}
  ## Database::lock(): превращает базу для чтения в записываемую (2.x).
proc unlockDatabase*(db: var XapianWritableDatabase): XapianDatabase
    {.importcpp: "#.unlock()".}
proc checkDatabase*(path: cstring, opts: cint = 0): csize_t
    {.importcpp: "Xapian::Database::check(std::string_view(#), #)".}
  ## Проверка целостности (Database::check, 2.x). opts — DBCHECK_*.
  ## Вывод отчёта подавлен; число ошибок — в результате.
proc reconstructText*(db: XapianDatabase, did: XapianDocId, length: csize_t = 0,
                      prefix: cstring = "", startPos: XapianPos = 0,
                      endPos: XapianPos = 0): cstring
    {.importcpp: csOf("#.reconstruct_text(#, #, std::string_view(#), #, #)").}
  ## Восстанавливает текст документа из позиционных данных (2.x).

# --- Compact ---
proc newCompactor*(): XapianCompactor
    {.importcpp: "Xapian::Compactor()", constructor.}
  ## Базовый Compactor (колбэки set_status/resolve_duplicate_metadata
  ## по умолчанию ничего не делают).
proc compact*(db: var XapianDatabase, output: cstring, flags: cuint = 0,
              blockSize: cint = 0)
    {.importcpp: "#.compact(std::string_view(#), #, #)".}
proc compact*(db: var XapianDatabase, output: cstring, flags: cuint,
              blockSize: cint, compactor: var XapianCompactor)
    {.importcpp: "#.compact(std::string_view(#), #, #, #)".}
proc compactToFd*(db: var XapianDatabase, fd: cint, flags: cuint = 0,
                  blockSize: cint = 0)
    {.importcpp: "#.compact(#, #, #)".}

# --- Итераторы базы ---
proc alltermsBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.allterms_begin()".}
proc alltermsBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.allterms_begin(std::string_view(#))".}
proc alltermsEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.allterms_end()".}
proc postlistBegin*(db: XapianDatabase, term: cstring): XapianPostingIterator
    {.importcpp: "#.postlist_begin(std::string_view(#))".}
proc postlistEnd*(db: XapianDatabase, term: cstring): XapianPostingIterator
    {.importcpp: "#.postlist_end(std::string_view(#))".}
proc termlistBegin*(db: XapianDatabase, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.termlist_begin(@)".}
proc termlistEnd*(db: XapianDatabase, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.termlist_end(@)".}
proc positionlistBegin*(db: XapianDatabase, docid: XapianDocId,
                        term: cstring): XapianPositionIterator
    {.importcpp: "#.positionlist_begin(#, std::string_view(#))".}
proc positionlistEnd*(db: XapianDatabase, docid: XapianDocId,
                      term: cstring): XapianPositionIterator
    {.importcpp: "#.positionlist_end(#, std::string_view(#))".}
proc valuestreamBegin*(db: XapianDatabase, slot: XapianSlot): XapianValueIterator
    {.importcpp: "#.valuestream_begin(@)".}
proc valuestreamEnd*(db: XapianDatabase, slot: XapianSlot): XapianValueIterator
    {.importcpp: "#.valuestream_end(@)".}
proc spellingBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.spellings_begin()".}
proc spellingEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.spellings_end()".}
proc synonymsBegin*(db: XapianDatabase, term: cstring): XapianTermIterator
    {.importcpp: "#.synonyms_begin(std::string_view(#))".}
proc synonymsEnd*(db: XapianDatabase, term: cstring): XapianTermIterator
    {.importcpp: "#.synonyms_end(std::string_view(#))".}
proc synonymKeysBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.synonym_keys_begin()".}
proc synonymKeysBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.synonym_keys_begin(std::string_view(#))".}
proc synonymKeysEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.synonym_keys_end()".}
proc metadataKeysBegin*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.metadata_keys_begin()".}
proc metadataKeysBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
    {.importcpp: "#.metadata_keys_begin(std::string_view(#))".}
proc metadataKeysEnd*(db: XapianDatabase): XapianTermIterator
    {.importcpp: "#.metadata_keys_end()".}

# =============================================================================
# WRITABLEDATABASE — запись
# =============================================================================
proc addDocument*(db: var XapianWritableDatabase, doc: XapianDocument): XapianDocId
    {.importcpp: "#.add_document(@)".}
proc deleteDocument*(db: var XapianWritableDatabase, docid: XapianDocId)
    {.importcpp: "#.delete_document(@)".}
proc deleteDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring)
    {.importcpp: "#.delete_document(std::string_view(#))".}
proc replaceDocument*(db: var XapianWritableDatabase, docid: XapianDocId,
                      doc: XapianDocument)
    {.importcpp: "#.replace_document(@)".}
proc replaceDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring,
                      doc: XapianDocument): XapianDocId
    {.importcpp: "#.replace_document(std::string_view(#), #)".}
proc commit*(db: var XapianWritableDatabase)
    {.importcpp: "#.commit()".}
proc beginTransaction*(db: var XapianWritableDatabase, flushed: bool = true)
    {.importcpp: "#.begin_transaction(@)".}
proc commitTransaction*(db: var XapianWritableDatabase)
    {.importcpp: "#.commit_transaction()".}
proc cancelTransaction*(db: var XapianWritableDatabase)
    {.importcpp: "#.cancel_transaction()".}
proc addSpelling*(db: var XapianWritableDatabase, word: cstring,
                  freqinc: XapianTermCount = 1)
    {.importcpp: "#.add_spelling(std::string_view(#), #)".}
proc removeSpelling*(db: var XapianWritableDatabase, word: cstring,
                     freqdec: XapianTermCount = 1): XapianTermCount
    {.importcpp: "#.remove_spelling(std::string_view(#), #)", discardable.}
proc addSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
    {.importcpp: "#.add_synonym(std::string_view(#), std::string_view(#))".}
proc removeSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
    {.importcpp: "#.remove_synonym(std::string_view(#), std::string_view(#))".}
proc clearSynonyms*(db: var XapianWritableDatabase, term: cstring)
    {.importcpp: "#.clear_synonyms(std::string_view(#))".}
proc setMetadata*(db: var XapianWritableDatabase, key: cstring, value: cstring)
    {.importcpp: "#.set_metadata(std::string_view(#), std::string_view(#))".}

# =============================================================================
# DOCUMENT
# =============================================================================
proc newDocument*(): XapianDocument
    {.importcpp: "Xapian::Document()", constructor.}
proc getData*(doc: XapianDocument): cstring
    {.importcpp: csOf("#.get_data()").}
proc getDataBytes*(doc: XapianDocument): XapianBytes
    {.importcpp: "#.get_data()".}
proc setData*(doc: var XapianDocument, data: cstring)
    {.importcpp: "#.set_data(std::string_view(#))".}
proc setData*(doc: var XapianDocument, data: XapianBytes)
    {.importcpp: "#.set_data(#)".}
proc getValue*(doc: XapianDocument, slot: XapianSlot): cstring
    {.importcpp: csOf("#.get_value(#)").}
proc getValueBytes*(doc: XapianDocument, slot: XapianSlot): XapianBytes
    {.importcpp: "#.get_value(@)".}
proc addValue*(doc: var XapianDocument, slot: XapianSlot, value: cstring)
    {.importcpp: "#.add_value(#, std::string_view(#))".}
proc addValue*(doc: var XapianDocument, slot: XapianSlot, value: XapianBytes)
    {.importcpp: "#.add_value(#, #)".}
  ## Бинарно-безопасная перегрузка: сюда попадает `addValue(doc, slot,
  ## serialise(coords))`.
proc removeValue*(doc: var XapianDocument, slot: XapianSlot)
    {.importcpp: "#.remove_value(@)".}
proc clearValues*(doc: var XapianDocument)
    {.importcpp: "#.clear_values()".}
proc addTerm*(doc: var XapianDocument, tname: cstring,
              wdfinc: XapianTermCount = 1)
    {.importcpp: "#.add_term(std::string_view(#), #)".}
proc addPosting*(doc: var XapianDocument, tname: cstring,
                 tpos: XapianPos, wdfinc: XapianTermCount = 1)
    {.importcpp: "#.add_posting(std::string_view(#), #, #)".}
proc addBooleanTerm*(doc: var XapianDocument, term: cstring)
    {.importcpp: "#.add_boolean_term(std::string_view(#))".}
proc removeTerm*(doc: var XapianDocument, tname: cstring)
    {.importcpp: "#.remove_term(std::string_view(#))".}
proc removePosting*(doc: var XapianDocument, tname: cstring,
                    tpos: XapianPos, wdfdec: XapianTermCount = 1)
    {.importcpp: "#.remove_posting(std::string_view(#), #, #)".}
proc removePostings*(doc: var XapianDocument, tname: cstring,
                     termPosFirst, termPosLast: XapianPos,
                     wdfdec: XapianTermCount = 1): XapianPos
    {.importcpp: "#.remove_postings(std::string_view(#), #, #, #)", discardable.}
proc clearTerms*(doc: var XapianDocument)
    {.importcpp: "#.clear_terms()".}
proc termlistCount*(doc: XapianDocument): XapianTermCount
    {.importcpp: "#.termlist_count()".}
proc termlistBegin*(doc: XapianDocument): XapianTermIterator
    {.importcpp: "#.termlist_begin()".}
proc termlistEnd*(doc: XapianDocument): XapianTermIterator
    {.importcpp: "#.termlist_end()".}
proc valuesCount*(doc: XapianDocument): XapianTermCount
    {.importcpp: "#.values_count()".}
proc valuesBegin*(doc: XapianDocument): XapianValueIterator
    {.importcpp: "#.values_begin()".}
proc valuesEnd*(doc: XapianDocument): XapianValueIterator
    {.importcpp: "#.values_end()".}
proc getDocId*(doc: XapianDocument): XapianDocId
    {.importcpp: "#.get_docid()".}
proc getDescription*(doc: XapianDocument): cstring
    {.importcpp: csOf("#.get_description()").}
proc serialise*(doc: XapianDocument): XapianBytes
    {.importcpp: "#.serialise()".}
proc unserialiseDocument*(serialised: XapianBytes): XapianDocument
    {.importcpp: "Xapian::Document::unserialise(#)".}

# =============================================================================
# STEM
# =============================================================================
proc newStem*(): XapianStem
    {.importcpp: "Xapian::Stem()", constructor.}
proc newStem*(language: cstring): XapianStem
    {.importcpp: "Xapian::Stem(@)", constructor.}
proc newStem*(language: cstring, fallback: bool): XapianStem
    {.importcpp: "Xapian::Stem(@)", constructor.}
  ## fallback = true: при неизвестном языке вернуть пустой стеммер без ошибки.
proc stemWord*(s: XapianStem, word: cstring): cstring
    {.importcpp: csOf("#(std::string(#))").}
proc getDescription*(s: XapianStem): cstring
    {.importcpp: csOf("#.get_description()").}
proc isNone*(s: XapianStem): bool {.importcpp: "#.is_none()".}
  ## true, если стеммер «пустой» (язык не задан).
proc isNoop*(s: XapianStem): bool {.importcpp: "#.is_none()", deprecated: "используйте isNone".}
proc getAvailableLanguages*(): cstring
    {.importcpp: csOf("Xapian::Stem::get_available_languages()").}

# =============================================================================
# STOPPER
# =============================================================================
proc newSimpleStopper*(): XapianSimpleStopper
    {.importcpp: "Xapian::SimpleStopper()", constructor.}
proc addStopWord*(s: var XapianSimpleStopper, word: cstring)
    {.importcpp: "#.add(std::string(#))".}
proc isStopWord*(s: XapianSimpleStopper, term: cstring): bool
    {.importcpp: "#(std::string(#))".}
proc getDescription*(s: XapianSimpleStopper): cstring
    {.importcpp: csOf("#.get_description()").}

# =============================================================================
# TERMGENERATOR
# =============================================================================
proc newTermGenerator*(): XapianTermGenerator
    {.importcpp: "Xapian::TermGenerator()", constructor.}
proc setDocument*(tg: var XapianTermGenerator, doc: var XapianDocument)
    {.importcpp: "#.set_document(@)".}
proc getDocument*(tg: XapianTermGenerator): XapianDocument
    {.importcpp: "#.get_document()".}
proc setDatabase*(tg: var XapianTermGenerator, db: XapianWritableDatabase)
    {.importcpp: "#.set_database(@)".}
proc setStemmer*(tg: var XapianTermGenerator, stemmer: XapianStem)
    {.importcpp: "#.set_stemmer(@)".}
proc setStemStrategy*(tg: var XapianTermGenerator, strategy: cint)
    {.importcpp: "#.set_stemming_strategy(static_cast<Xapian::TermGenerator::stem_strategy>(#))".}
proc setStopper*(tg: var XapianTermGenerator, stop: ptr XapianStopper)
    {.importcpp: "#.set_stopper(@)".}
proc setStopperStrategy*(tg: var XapianTermGenerator, strategy: cint)
    {.importcpp: "#.set_stopper_strategy(static_cast<Xapian::TermGenerator::stop_strategy>(#))".}
proc setMaxWordLength*(tg: var XapianTermGenerator, maxLen: cuint)
    {.importcpp: "#.set_max_word_length(@)".}
proc setFlags*(tg: var XapianTermGenerator, toggle: cint, mask: cint = 0): cint
    {.importcpp: "#.set_flags(@)", discardable.}
proc indexText*(tg: var XapianTermGenerator, text: cstring,
                wdfinc: XapianTermCount = 1, prefix: cstring = "")
    {.importcpp: "#.index_text(std::string_view(#), #, std::string_view(#))".}
proc indexTextWithoutPositions*(tg: var XapianTermGenerator, text: cstring,
                                wdfinc: XapianTermCount = 1, prefix: cstring = "")
    {.importcpp: "#.index_text_without_positions(std::string_view(#), #, std::string_view(#))".}
proc increaseTermpos*(tg: var XapianTermGenerator, delta: XapianPos = 100)
    {.importcpp: "#.increase_termpos(@)".}
proc getTermpos*(tg: XapianTermGenerator): XapianPos
    {.importcpp: "#.get_termpos()".}
proc setTermpos*(tg: var XapianTermGenerator, termpos: XapianPos)
    {.importcpp: "#.set_termpos(@)".}
proc setTermposLimit*(tg: var XapianTermGenerator, limit: XapianPos)
    {.importcpp: "#.set_termpos_limit(@)".}
proc getDescription*(tg: XapianTermGenerator): cstring
    {.importcpp: csOf("#.get_description()").}

# =============================================================================
# QUERY
# =============================================================================
proc newQuery*(): XapianQuery
    {.importcpp: "Xapian::Query()", constructor.}
  ## Пустой запрос (не совпадает ни с чем; empty() == true).
proc newQuery*(tname: cstring): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
proc newQuery*(tname: cstring, wqf: XapianTermCount, pos: XapianPos): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
proc newQuery*(op: cint, left, right: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(static_cast<Xapian::Query::op>(#), #, #)".}
proc newQueryWithWindow(left, right: XapianQuery, op: cint,
                        window: XapianTermCount): XapianQuery
    {.importcpp: "([&]() { Xapian::Query q_[2] = {#, #}; return Xapian::Query(static_cast<Xapian::Query::op>(#), q_, q_ + 2, #); }())".}
proc newQueryScaleWeight*(factor: cdouble, q: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
proc newQueryValueRange*(slot: XapianSlot, lo, hi: cstring): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_RANGE, #, std::string_view(#), std::string_view(#))".}
proc newQueryValueGe*(slot: XapianSlot, value: cstring): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_GE, #, std::string_view(#))".}
proc newQueryValueLe*(slot: XapianSlot, value: cstring): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_LE, #, std::string_view(#))".}
proc newQueryValueRange*(slot: XapianSlot, lo, hi: XapianBytes): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_RANGE, #, #, #)".}
  ## Бинарно-безопасная перегрузка: границы могут содержать нулевые байты.
proc newQueryValueGe*(slot: XapianSlot, value: XapianBytes): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_GE, #, #)".}
proc newQueryValueLe*(slot: XapianSlot, value: XapianBytes): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_VALUE_LE, #, #)".}
proc newQueryWildcard*(pattern: cstring, maxExpansion: XapianTermCount = 0,
                       flags: cint = 0, combiner: cint = QUERY_OP_SYNONYM): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_WILDCARD, std::string_view(#), #, #, static_cast<Xapian::Query::op>(#))".}
  ## Wildcard-запрос. flags: WILDCARD_LIMIT_* | WILDCARD_PATTERN_*.
proc newQueryEditDistance*(pattern: cstring, maxExpansion: XapianTermCount,
                           flags: cint, combiner: cint, editDistance: cuint,
                           minPrefixLen: csize_t = 0): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_EDIT_DISTANCE, std::string_view(#), #, #, static_cast<Xapian::Query::op>(#), #, #)".}
  ## Нечёткий поиск по расстоянию правок (2.x).
proc newQueryFromPostingSource*(ps: ptr XapianPostingSource): XapianQuery
    {.importcpp: "Xapian::Query(@)", constructor.}
  ## Оборачивает PostingSource в Query. Любой наследник принимается
  ## напрямую: `newQueryFromPostingSource(addr geoSource)`.
  ## Источник должен жить, пока жив Query/Enquire (если clone() не реализован,
  ## Xapian берёт владение указателем — тогда создавайте через new).

proc queryMatchAll*(): XapianQuery     {.importcpp: "(Xapian::Query(Xapian::Query::MatchAll))".}
proc queryMatchNothing*(): XapianQuery {.importcpp: "(Xapian::Query(Xapian::Query::MatchNothing))".}

proc getOp*(q: XapianQuery): cint
    {.importcpp: "static_cast<int>(#.get_type())".}
proc getLength*(q: XapianQuery): XapianTermCount {.importcpp: "#.get_length()".}
proc getNumSubqueries*(q: XapianQuery): csize_t  {.importcpp: "#.get_num_subqueries()".}
proc getSubquery*(q: XapianQuery, n: csize_t): XapianQuery
    {.importcpp: "#.get_subquery(@)".}
proc getLeafWqf*(q: XapianQuery): XapianTermCount {.importcpp: "#.get_leaf_wqf()".}
proc getLeafPos*(q: XapianQuery): XapianPos       {.importcpp: "#.get_leaf_pos()".}
proc empty*(q: XapianQuery): bool                 {.importcpp: "#.empty()".}
proc getDescription*(q: XapianQuery): cstring
    {.importcpp: csOf("#.get_description()").}
proc serialise*(q: XapianQuery): XapianBytes {.importcpp: "#.serialise()".}
proc unserialiseQuery*(s: XapianBytes): XapianQuery
    {.importcpp: "Xapian::Query::unserialise(#)".}
proc unserialiseQuery*(s: XapianBytes, r: XapianRegistry): XapianQuery
    {.importcpp: "Xapian::Query::unserialise(#, #)".}
proc getTermsBegin*(q: XapianQuery): XapianTermIterator
    {.importcpp: "#.get_terms_begin()".}
proc getTermsEnd*(q: XapianQuery): XapianTermIterator
    {.importcpp: "#.get_terms_end()".}
  ## Все термы запроса (в порядке позиции).
proc getUniqueTermsBegin*(q: XapianQuery): XapianTermIterator
    {.importcpp: "#.get_unique_terms_begin()".}
proc getUniqueTermsEnd*(q: XapianQuery): XapianTermIterator
    {.importcpp: "#.get_unique_terms_end()".}
  ## Уникальные термы запроса в лексикографическом порядке.

# --- n-арные запросы ---
proc newQueryList*(): XapianQueryList
    {.importcpp: "std::vector<Xapian::Query>()", constructor.}
proc add*(subs: var XapianQueryList, q: XapianQuery)
    {.importcpp: "#.push_back(#)".}
proc len*(subs: XapianQueryList): int
    {.importcpp: "static_cast<int>(#.size())".}
proc newQueryFromListRaw(subs: XapianQueryList, op: cint,
                         window: XapianTermCount): XapianQuery
    {.importcpp: "([&]() { auto& v_ = #; return Xapian::Query(static_cast<Xapian::Query::op>(#), v_.begin(), v_.end(), #); }())".}

# Операторы над запросами
proc queryAnd*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_AND, #, #)".}
proc queryOr*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_OR, #, #)".}
proc queryAndNot*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_AND_NOT, #, #)".}
proc queryXor*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_XOR, #, #)".}
proc queryAndMaybe*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_AND_MAYBE, #, #)".}
proc queryFilter*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_FILTER, #, #)".}
proc querySynonym*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_SYNONYM, #, #)".}
proc queryMax*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_MAX, #, #)".}
proc queryEliteSet*(a, b: XapianQuery): XapianQuery
    {.importcpp: "Xapian::Query(Xapian::Query::OP_ELITE_SET, #, #)".}

# =============================================================================
# QUERYPARSER
# =============================================================================
proc newQueryParser*(): XapianQueryParser
    {.importcpp: "Xapian::QueryParser()", constructor.}
proc setDatabase*(qp: var XapianQueryParser, db: XapianDatabase)
    {.importcpp: "#.set_database(@)".}
proc setStemmer*(qp: var XapianQueryParser, stemmer: XapianStem)
    {.importcpp: "#.set_stemmer(@)".}
proc setStemStrategy*(qp: var XapianQueryParser, strategy: cint)
    {.importcpp: "#.set_stemming_strategy(static_cast<Xapian::QueryParser::stem_strategy>(#))".}
proc setStopper*(qp: var XapianQueryParser, stop: ptr XapianStopper)
    {.importcpp: "#.set_stopper(@)".}
proc setStopperStrategy*(qp: var XapianQueryParser, strategy: cint)
    {.importcpp: "#.set_stopper_strategy(static_cast<Xapian::QueryParser::stop_strategy>(#))".}
proc setDefaultOp*(qp: var XapianQueryParser, op: cint)
    {.importcpp: "#.set_default_op(static_cast<Xapian::Query::op>(#))".}
proc getDefaultOp*(qp: XapianQueryParser): cint
    {.importcpp: "static_cast<int>(#.get_default_op())".}
proc setMaxExpansion*(qp: var XapianQueryParser, limit: XapianTermCount,
                      maxType: cint = WILDCARD_LIMIT_ERROR,
                      flags: cuint = FLAG_WILDCARD or FLAG_PARTIAL or FLAG_FUZZY)
    {.importcpp: "#.set_max_expansion(@)".}
  ## 2.x: ограничение раскрытия wildcard/partial/fuzzy.
proc setMinWildcardPrefix*(qp: var XapianQueryParser, minPrefixLen: cuint,
                           flags: cuint = FLAG_WILDCARD or FLAG_PARTIAL)
    {.importcpp: "#.set_min_wildcard_prefix(@)".}
proc addPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
    {.importcpp: "#.add_prefix(std::string_view(#), std::string_view(#))".}
proc addPrefix*(qp: var XapianQueryParser, field: cstring,
                proc2: ptr XapianFieldProcessor)
    {.importcpp: "#.add_prefix(std::string_view(#), #)".}
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
    {.importcpp: "#.add_boolean_prefix(std::string_view(#), std::string_view(#))".}
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring,
                       exclusive: bool)
    {.importcpp: "#.add_boolean_prefix(std::string_view(#), std::string_view(#), #)".}
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring,
                       proc2: ptr XapianFieldProcessor, exclusive: bool)
    {.importcpp: "#.add_boolean_prefix(std::string_view(#), #, #)".}
proc addRangeProcessor*(qp: var XapianQueryParser, rp: ptr XapianRangeProcessor)
    {.importcpp: "#.add_rangeprocessor(@)".}
proc addRangeProcessor*(qp: var XapianQueryParser, rp: ptr XapianRangeProcessor,
                        grouping: cstring)
    {.importcpp: "#.add_rangeprocessor(#, ([&]() { static thread_local std::string g_; g_ = std::string(#); return &g_; })())".}
  ## grouping: процессоры с одинаковой группой взаимно исключают друг друга.
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring): XapianQuery
    {.importcpp: "#.parse_query(std::string_view(#))".}
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring,
                 flags: cuint): XapianQuery
    {.importcpp: "#.parse_query(std::string_view(#), #)".}
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring,
                 flags: cuint, defaultPrefix: cstring): XapianQuery
    {.importcpp: "#.parse_query(std::string_view(#), #, std::string_view(#))".}
proc getCorrection*(qp: XapianQueryParser): cstring
    {.importcpp: csOf("#.get_corrected_query_string()").}
proc unstemBegin*(qp: XapianQueryParser, term: cstring): XapianTermIterator
    {.importcpp: "#.unstem_begin(std::string_view(#))".}
proc unstemEnd*(qp: XapianQueryParser, term: cstring): XapianTermIterator
    {.importcpp: "#.unstem_end(std::string_view(#))".}
proc stoplistBegin*(qp: XapianQueryParser): XapianTermIterator
    {.importcpp: "#.stoplist_begin()".}
proc stoplistEnd*(qp: XapianQueryParser): XapianTermIterator
    {.importcpp: "#.stoplist_end()".}
proc getDescription*(qp: XapianQueryParser): cstring
    {.importcpp: csOf("#.get_description()").}


# =============================================================================
# ENQUIRE
# =============================================================================
proc newEnquire*(db: XapianDatabase): XapianEnquire
    {.importcpp: "Xapian::Enquire(@)", constructor.}
  ## Принимает и XapianWritableDatabase (наследник).
proc setQuery*(e: var XapianEnquire, query: XapianQuery)
    {.importcpp: "#.set_query(@)".}
proc setQuery*(e: var XapianEnquire, query: XapianQuery, qlen: XapianTermCount)
    {.importcpp: "#.set_query(@)".}
proc getQuery*(e: XapianEnquire): XapianQuery
    {.importcpp: "#.get_query()".}

# Весовая схема: одна generic-процедура вместо 15 перегрузок.
# Параметр — конкретный наследник Weight (а не база), чтобы не было срезки.
proc setWeightingScheme*[W: XapianWeight](e: var XapianEnquire, w: W)
    {.importcpp: "#.set_weighting_scheme(@)".}

proc setCollapse*(e: var XapianEnquire, slot: XapianSlot, limit: XapianDbCount = 1)
    {.importcpp: "#.set_collapse_key(@)".}
proc setDocidOrder*(e: var XapianEnquire, order: cint)
    {.importcpp: "#.set_docid_order(static_cast<Xapian::Enquire::docid_order>(#))".}
  ## order: DOCID_ORDER_ASCENDING / DESCENDING / DONT_CARE.
proc setSortByRelevance*(e: var XapianEnquire)
    {.importcpp: "#.set_sort_by_relevance()".}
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
proc setCutoff*(e: var XapianEnquire, percentThreshold: cint,
                weightThreshold: cdouble = 0.0)
    {.importcpp: "#.set_cutoff(@)".}
proc setTimeLimit*(e: var XapianEnquire, timeLimit: cdouble)
    {.importcpp: "#.set_time_limit(@)".}

proc getMSet*(e: XapianEnquire, first, maxitems: XapianDbCount): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getMSet*(e: XapianEnquire, first, maxitems,
              checkatleast: XapianDbCount): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getMSet*(e: XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getMSet*(e: XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet, matchdecider: ptr XapianMatchDecider): XapianMSet
    {.importcpp: "#.get_mset(@)".}
proc getESet*(e: XapianEnquire, maxitems: XapianTermCount,
              rset: XapianRSet): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getESet*(e: XapianEnquire, maxitems: XapianTermCount,
              rset: XapianRSet, flags: cint): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getESet*(e: XapianEnquire, maxitems: XapianTermCount,
              rset: XapianRSet, flags: cint,
              decider: ptr XapianExpandDecider): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getESet*(e: XapianEnquire, maxitems: XapianTermCount,
              rset: XapianRSet, flags: cint,
              decider: ptr XapianExpandDecider, minWeight: cdouble): XapianESet
    {.importcpp: "#.get_eset(@)".}
proc getMatchingTermsBegin*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.get_matching_terms_begin(@)".}
proc getMatchingTermsEnd*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
    {.importcpp: "#.get_matching_terms_end(@)".}
proc getMatchingTermsBegin*(e: XapianEnquire, it: XapianMSetIterator): XapianTermIterator
    {.importcpp: "#.get_matching_terms_begin(@)".}
proc getMatchingTermsEnd*(e: XapianEnquire, it: XapianMSetIterator): XapianTermIterator
    {.importcpp: "#.get_matching_terms_end(@)".}
proc addMatchSpy*(e: var XapianEnquire, spy: ptr XapianMatchSpy)
    {.importcpp: "#.add_matchspy(@)".}
proc clearMatchSpies*(e: var XapianEnquire)
    {.importcpp: "#.clear_matchspies()".}
proc setExpansionScheme*(e: XapianEnquire, name: cstring, k: cdouble = 1.0)
    {.importcpp: "#.set_expansion_scheme(std::string_view(#), #)".}
  ## name: "bo1" или "trad".
proc getDescription*(e: XapianEnquire): cstring
    {.importcpp: csOf("#.get_description()").}

# =============================================================================
# MSET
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
proc getMaxPossible*(m: XapianMSet): XapianWeightVal {.importcpp: "#.get_max_possible()".}
proc getMaxAttained*(m: XapianMSet): XapianWeightVal {.importcpp: "#.get_max_attained()".}
proc getFirstItem*(m: XapianMSet): XapianDbCount {.importcpp: "#.get_firstitem()".}
proc size*(m: XapianMSet): cint        {.importcpp: "#.size()".}
proc empty*(m: XapianMSet): bool       {.importcpp: "#.empty()".}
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
proc fetch*(m: XapianMSet)
    {.importcpp: "#.fetch()".}
proc getMSetTermFreq*(m: XapianMSet, term: cstring): XapianDbCount
    {.importcpp: "#.get_termfreq(std::string_view(#))".}
proc getMSetTermWeight*(m: XapianMSet, term: cstring): XapianWeightVal
    {.importcpp: "#.get_termweight(std::string_view(#))".}
proc sortByRelevance*(m: var XapianMSet)
    {.importcpp: "#.sort_by_relevance()".}
proc getDescription*(m: XapianMSet): cstring
    {.importcpp: csOf("#.get_description()").}

# Сниппет собственными средствами Xapian (требует позиции в индексе).
# Раньше эти процедуры зависели от {.emit.}-мостов docsWorker.nim и без него
# не линковались; теперь реализованы напрямую.
proc snippet*(m: XapianMSet, text: cstring, length: csize_t, flags: cuint,
              hiStart: cstring, hiEnd: cstring, omit: cstring): cstring
    {.importcpp: csOf("#.snippet(std::string_view(#), #, Xapian::Stem(), #, std::string_view(#), std::string_view(#), std::string_view(#))").}
  ## Сниппет без стеммера. flags: SNIPPET_*.
proc snippetWithStemRaw(m: XapianMSet, text: cstring, length: csize_t,
                        stem: XapianStem, flags: cuint,
                        hiStart: cstring, hiEnd: cstring, omit: cstring): cstring
    {.importcpp: csOf("#.snippet(std::string_view(#), #, #, #, std::string_view(#), std::string_view(#), std::string_view(#))").}

# =============================================================================
# MSETITERATOR
# =============================================================================
proc getDocument*(it: XapianMSetIterator): XapianDocument
    {.importcpp: "#.get_document()".}
proc getWeight*(it: XapianMSetIterator): XapianWeightVal
    {.importcpp: "#.get_weight()".}
proc getPercent*(it: XapianMSetIterator): cint {.importcpp: "#.get_percent()".}
proc getRank*(it: XapianMSetIterator): XapianDbCount {.importcpp: "#.get_rank()".}
proc getCollapseKey*(it: XapianMSetIterator): cstring
    {.importcpp: csOf("#.get_collapse_key()").}
proc getCollapseCount*(it: XapianMSetIterator): XapianDbCount
    {.importcpp: "#.get_collapse_count()".}
proc getSortKey*(it: XapianMSetIterator): cstring
    {.importcpp: csOf("#.get_sort_key()").}
proc getDocId*(it: XapianMSetIterator): XapianDocId {.importcpp: "*#".}
proc getDescription*(it: XapianMSetIterator): cstring
    {.importcpp: csOf("#.get_description()").}
proc inc*(it: var XapianMSetIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianMSetIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianMSetIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianMSetIterator): bool {.importcpp: "(# != #)".}

# =============================================================================
# RSET
# =============================================================================
proc newRSet*(): XapianRSet {.importcpp: "Xapian::RSet()", constructor.}
proc addDocument*(r: var XapianRSet, docid: XapianDocId)
    {.importcpp: "#.add_document(@)".}
proc addDocument*(r: var XapianRSet, it: XapianMSetIterator)
    {.importcpp: "#.add_document(@)".}
proc removeDocument*(r: var XapianRSet, docid: XapianDocId)
    {.importcpp: "#.remove_document(@)".}
proc containsDocument*(r: XapianRSet, docid: XapianDocId): bool
    {.importcpp: "#.contains(@)".}
proc empty*(r: XapianRSet): bool           {.importcpp: "#.empty()".}
proc size*(r: XapianRSet): XapianDbCount   {.importcpp: "#.size()".}
proc getDescription*(r: XapianRSet): cstring
    {.importcpp: csOf("#.get_description()").}

# =============================================================================
# ESET & ESETITERATOR
# =============================================================================
proc size*(e: XapianESet): cint         {.importcpp: "#.size()".}
proc empty*(e: XapianESet): bool        {.importcpp: "#.empty()".}
proc getEBound*(e: XapianESet): XapianTermCount {.importcpp: "#.get_ebound()".}
proc getESetUpperBound*(e: XapianESet): XapianTermCount {.importcpp: "#.get_ebound()".}
proc esetBegin*(e: XapianESet): XapianESetIterator {.importcpp: "#.begin()".}
proc esetEnd*(e: XapianESet): XapianESetIterator   {.importcpp: "#.end()".}
proc esetBack*(e: XapianESet): XapianESetIterator  {.importcpp: "#.back()".}
proc getDescription*(e: XapianESet): cstring
    {.importcpp: csOf("#.get_description()").}
proc getTerm*(it: XapianESetIterator): cstring
    {.importcpp: csOf("*#").}
proc getWeight*(it: XapianESetIterator): XapianWeightVal
    {.importcpp: "#.get_weight()".}
proc getDescription*(it: XapianESetIterator): cstring
    {.importcpp: csOf("#.get_description()").}
proc inc*(it: var XapianESetIterator)  {.importcpp: "++#".}
proc dec*(it: var XapianESetIterator)  {.importcpp: "--#".}
proc `==`*(a, b: XapianESetIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianESetIterator): bool {.importcpp: "(# != #)".}

# =============================================================================
# TERMITERATOR (однонаправленный: оператора `--` нет)
# =============================================================================
proc getTerm*(it: XapianTermIterator): cstring {.importcpp: csOf("*#").}
proc getTermFreq*(it: XapianTermIterator): XapianDbCount
    {.importcpp: "#.get_termfreq()".}
proc getWdf*(it: XapianTermIterator): XapianTermCount {.importcpp: "#.get_wdf()".}
proc positionlistCount*(it: XapianTermIterator): XapianTermCount
    {.importcpp: "#.positionlist_count()".}
proc poslistBegin*(it: XapianTermIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_begin()".}
proc poslistEnd*(it: XapianTermIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_end()".}
proc skipTo*(it: var XapianTermIterator, tname: cstring)
    {.importcpp: "#.skip_to(std::string_view(#))".}
proc getDescription*(it: XapianTermIterator): cstring
    {.importcpp: csOf("#.get_description()").}
proc inc*(it: var XapianTermIterator)  {.importcpp: "++#".}
proc `==`*(a, b: XapianTermIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianTermIterator): bool {.importcpp: "(# != #)".}

# =============================================================================
# POSTINGITERATOR
# =============================================================================
proc getDocId*(it: XapianPostingIterator): XapianDocId {.importcpp: "*#".}
proc getDocumentLength*(it: XapianPostingIterator): XapianDocLength
    {.importcpp: "#.get_doclength()".}
proc getWdf*(it: XapianPostingIterator): XapianTermCount {.importcpp: "#.get_wdf()".}
proc getUniqueTerms*(it: XapianPostingIterator): XapianTermCount
    {.importcpp: "#.get_unique_terms()".}
proc getWdfDocMax*(it: XapianPostingIterator): XapianTermCount
    {.importcpp: "#.get_wdfdocmax()".}
proc poslistBegin*(it: XapianPostingIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_begin()".}
proc poslistEnd*(it: XapianPostingIterator): XapianPositionIterator
    {.importcpp: "#.positionlist_end()".}
proc skipTo*(it: var XapianPostingIterator, docid: XapianDocId)
    {.importcpp: "#.skip_to(@)".}
proc getDescription*(it: XapianPostingIterator): cstring
    {.importcpp: csOf("#.get_description()").}
proc inc*(it: var XapianPostingIterator)  {.importcpp: "++#".}
proc `==`*(a, b: XapianPostingIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianPostingIterator): bool {.importcpp: "(# != #)".}

# =============================================================================
# VALUEITERATOR
# =============================================================================
proc getSlot*(it: XapianValueIterator): XapianSlot {.importcpp: "#.get_valueno()".}
proc getValue*(it: XapianValueIterator): cstring {.importcpp: csOf("*#").}
proc getValueBytes*(it: XapianValueIterator): XapianBytes {.importcpp: "*#".}
proc getDocid*(it: XapianValueIterator): XapianDocId {.importcpp: "#.get_docid()".}
proc skipTo*(it: var XapianValueIterator, docid: XapianDocId)
    {.importcpp: "#.skip_to(@)".}
proc checkDocid*(it: var XapianValueIterator, docid: XapianDocId): bool
    {.importcpp: "#.check(@)".}
proc getDescription*(it: XapianValueIterator): cstring
    {.importcpp: csOf("#.get_description()").}
proc inc*(it: var XapianValueIterator)  {.importcpp: "++#".}
proc `==`*(a, b: XapianValueIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianValueIterator): bool {.importcpp: "(# != #)".}

# =============================================================================
# POSITIONITERATOR
# =============================================================================
proc getPosition*(it: XapianPositionIterator): XapianPos {.importcpp: "*#".}
proc skipTo*(it: var XapianPositionIterator, pos: XapianPos)
    {.importcpp: "#.skip_to(@)".}
proc getDescription*(it: XapianPositionIterator): cstring
    {.importcpp: csOf("#.get_description()").}
proc inc*(it: var XapianPositionIterator)  {.importcpp: "++#".}
proc `==`*(a, b: XapianPositionIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianPositionIterator): bool {.importcpp: "(# != #)".}

# =============================================================================
# ВЕСОВЫЕ СХЕМЫ — конструкторы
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
  ## В 2.x TradWeight помечен устаревшим (то же, что BM25 с k2=k3=0, b=1).
proc newCoordWeight*(): XapianCoordWeight
    {.importcpp: "Xapian::CoordWeight()", constructor.}
proc newDiceWeight*(): XapianDiceWeight
    {.importcpp: "Xapian::DiceWeight()", constructor.}
proc newTfIdfWeight*(): XapianTfIdfWeight
    {.importcpp: "Xapian::TfIdfWeight()", constructor.}
proc newTfIdfWeight*(normalizations: cstring): XapianTfIdfWeight
    {.importcpp: "Xapian::TfIdfWeight(@)", constructor.}
proc newTfIdfWeight*(normalizations: cstring, slope, delta: cdouble): XapianTfIdfWeight
    {.importcpp: "Xapian::TfIdfWeight(@)", constructor.}
proc newLMJMWeight*(lambda: cdouble = 0.0): XapianLMJMWeight
    {.importcpp: "Xapian::LMJMWeight(@)", constructor.}
proc newLMDirichletWeight*(mu: cdouble = 2000.0, delta: cdouble = 0.05): XapianLMDirichletWeight
    {.importcpp: "Xapian::LMDirichletWeight(@)", constructor.}
proc newLMAbsDiscountWeight*(delta: cdouble = 0.7): XapianLMAbsDiscountWeight
    {.importcpp: "Xapian::LMAbsDiscountWeight(@)", constructor.}
proc newLM2StageWeight*(lambda: cdouble = 0.7, mu: cdouble = 2000.0): XapianLM2StageWeight
    {.importcpp: "Xapian::LM2StageWeight(@)", constructor.}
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

proc weightName*(w: XapianWeight): cstring {.importcpp: csOf("#.name()").}
  ## Имя схемы (например "Xapian::BM25Weight"); применимо к любому наследнику.

# =============================================================================
# DECIDERS
# =============================================================================
proc newValueSetMatchDecider*(slot: XapianSlot, inclusive: bool): XapianValueSetMatchDecider
    {.importcpp: "Xapian::ValueSetMatchDecider(@)", constructor.}
proc addValue*(d: var XapianValueSetMatchDecider, value: cstring)
    {.importcpp: "#.add_value(std::string(#))".}
proc removeValue*(d: var XapianValueSetMatchDecider, value: cstring)
    {.importcpp: "#.remove_value(std::string(#))".}
proc newExpandDeciderAnd*(first, second: ptr XapianExpandDecider): XapianExpandDeciderAnd
    {.importcpp: "Xapian::ExpandDeciderAnd(@)", constructor.}

# =============================================================================
# MATCHSPY / KEYMAKER / REGISTRY
# =============================================================================
proc newValueCountMatchSpy*(slot: XapianSlot): XapianValueCountMatchSpy
    {.importcpp: "Xapian::ValueCountMatchSpy(@)", constructor.}
proc getTotal*(spy: XapianValueCountMatchSpy): csize_t
    {.importcpp: "#.get_total()".}
proc valuesBegin*(spy: XapianValueCountMatchSpy): XapianTermIterator
    {.importcpp: "#.values_begin()".}
proc valuesEnd*(spy: XapianValueCountMatchSpy): XapianTermIterator
    {.importcpp: "#.values_end()".}
proc topValuesBegin*(spy: XapianValueCountMatchSpy, maxvalues: csize_t): XapianTermIterator
    {.importcpp: "#.top_values_begin(@)".}
proc topValuesEnd*(spy: XapianValueCountMatchSpy, maxvalues: csize_t): XapianTermIterator
    {.importcpp: "#.top_values_end(@)".}
proc getDescription*(spy: XapianValueCountMatchSpy): cstring
    {.importcpp: csOf("#.get_description()").}

proc newMultiValueKeyMaker*(): XapianMultiValueKeyMaker
    {.importcpp: "Xapian::MultiValueKeyMaker()", constructor.}
proc addValue*(km: var XapianMultiValueKeyMaker, slot: XapianSlot,
               reverse: bool = false, defvalue: cstring = "")
    {.importcpp: "#.add_value(#, #, std::string_view(#))".}

proc newRegistry*(): XapianRegistry
    {.importcpp: "Xapian::Registry()", constructor.}
proc registerWeightScheme*[W: XapianWeight](r: var XapianRegistry, wt: W)
    {.importcpp: "#.register_weighting_scheme(@)".}
proc registerPostingSource*[P: XapianPostingSource](r: var XapianRegistry, src: P)
    {.importcpp: "#.register_posting_source(@)".}
proc registerMatchSpy*[S: XapianMatchSpy](r: var XapianRegistry, spy: S)
    {.importcpp: "#.register_match_spy(@)".}
proc registerLatLongMetric*[M: XapianLatLongMetric](r: var XapianRegistry, metric: M)
    {.importcpp: "#.register_lat_long_metric(@)".}
proc registerKeyMaker*(r: var XapianRegistry, keymaker: ptr XapianKeyMaker)
    {.importcpp: "#.register_key_maker(@)".}
  ## Registry берёт владение keymaker: создавайте его через new в C++/alloc.
proc getWeightingScheme*(r: XapianRegistry, name: cstring): ptr XapianWeight
    {.importcpp: "const_cast<Xapian::Weight*>(#.get_weighting_scheme(std::string_view(#)))".}
proc getPostingSource*(r: XapianRegistry, name: cstring): ptr XapianPostingSource
    {.importcpp: "const_cast<Xapian::PostingSource*>(#.get_posting_source(std::string_view(#)))".}
proc getMatchSpy*(r: XapianRegistry, name: cstring): ptr XapianMatchSpy
    {.importcpp: "const_cast<Xapian::MatchSpy*>(#.get_match_spy(std::string_view(#)))".}
proc getKeyMaker*(r: XapianRegistry, name: cstring): ptr XapianKeyMaker
    {.importcpp: "const_cast<Xapian::KeyMaker*>(#.get_key_maker(std::string_view(#)))".}

# =============================================================================
# ПРОЦЕССОРЫ ДИАПАЗОНОВ (2.x; ValueRangeProcessor-семейство удалено)
# =============================================================================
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
                            flags: cuint = 0, epochYear: cint = 1970): XapianDateRangeProcessor
    {.importcpp: "Xapian::DateRangeProcessor(@)", constructor.}

# =============================================================================
# POSTING SOURCE
# =============================================================================
proc newValueWeightPostingSource*(slot: XapianSlot): XapianValueWeightPostingSource
    {.importcpp: "Xapian::ValueWeightPostingSource(@)", constructor.}
proc newDecreasingValueWeightPostingSource*(slot: XapianSlot,
    rangeStart: XapianDocId = 0, rangeEnd: XapianDocId = 0): XapianDecreasingValueWeightPostingSource
    {.importcpp: "Xapian::DecreasingValueWeightPostingSource(@)", constructor.}
proc newValueMapPostingSource*(slot: XapianSlot): XapianValueMapPostingSource
    {.importcpp: "Xapian::ValueMapPostingSource(@)", constructor.}
proc addMapping*(s: var XapianValueMapPostingSource, key: cstring, weight: cdouble)
    {.importcpp: "#.add_mapping(std::string(#), #)".}
proc clearMappings*(s: var XapianValueMapPostingSource)
    {.importcpp: "#.clear_mappings()".}
proc setDefaultWeight*(s: var XapianValueMapPostingSource, wt: cdouble)
    {.importcpp: "#.set_default_weight(@)".}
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
proc setMaxWeight*(ps: var XapianPostingSource, w: XapianWeightVal)
    {.importcpp: "#.set_maxweight(@)".}
proc getDocid*(ps: XapianPostingSource): XapianDocId
    {.importcpp: "#.get_docid()".}
proc getWeight*(ps: XapianPostingSource): XapianWeightVal
    {.importcpp: "#.get_weight()".}
proc atEnd*(ps: XapianPostingSource): bool {.importcpp: "#.at_end()".}
proc getDescription*(ps: XapianPostingSource): cstring
    {.importcpp: csOf("#.get_description()").}

# =============================================================================
# ГЕОПРОСТРАНСТВЕННЫЙ ПОИСК
# =============================================================================
proc milesToMetres*(miles: cdouble): cdouble {.importcpp: "Xapian::miles_to_metres(@)".}
proc metresToMiles*(metres: cdouble): cdouble {.importcpp: "Xapian::metres_to_miles(@)".}

proc newLatLongCoord*(): XapianLatLongCoord
    {.importcpp: "Xapian::LatLongCoord()", constructor.}
proc newLatLongCoord*(latitude, longitude: cdouble): XapianLatLongCoord
    {.importcpp: "Xapian::LatLongCoord(@)", constructor.}
proc serialise*(c: XapianLatLongCoord): XapianBytes {.importcpp: "#.serialise()".}
proc getDescription*(c: XapianLatLongCoord): cstring
    {.importcpp: csOf("#.get_description()").}

proc newLatLongCoords*(): XapianLatLongCoords
    {.importcpp: "Xapian::LatLongCoords()", constructor.}
proc newLatLongCoords*(coord: XapianLatLongCoord): XapianLatLongCoords
    {.importcpp: "Xapian::LatLongCoords(@)", constructor.}
proc append*(coords: var XapianLatLongCoords, coord: XapianLatLongCoord)
    {.importcpp: "#.append(@)".}
proc empty*(coords: XapianLatLongCoords): bool {.importcpp: "#.empty()".}
proc size*(coords: XapianLatLongCoords): csize_t {.importcpp: "#.size()".}
proc serialise*(coords: XapianLatLongCoords): XapianBytes
    {.importcpp: "#.serialise()".}
  ## Бинарные данные с \0: храните через addValue(doc, slot, XapianBytes).
proc unserialise*(coords: var XapianLatLongCoords, serialised: XapianBytes)
    {.importcpp: "#.unserialise(@)".}
proc getDescription*(coords: XapianLatLongCoords): cstring
    {.importcpp: csOf("#.get_description()").}
proc coordsBegin*(coords: XapianLatLongCoords): XapianLatLongCoordsIterator
    {.importcpp: "#.begin()".}
proc coordsEnd*(coords: XapianLatLongCoords): XapianLatLongCoordsIterator
    {.importcpp: "#.end()".}
proc getCoord*(it: XapianLatLongCoordsIterator): XapianLatLongCoord
    {.importcpp: "*#".}
proc `==`*(a, b: XapianLatLongCoordsIterator): bool {.importcpp: "(# == #)".}
proc `!=`*(a, b: XapianLatLongCoordsIterator): bool {.importcpp: "(# != #)".}
proc inc*(it: var XapianLatLongCoordsIterator) {.importcpp: "++#".}

proc newGreatCircleMetric*(): XapianGreatCircleMetric
    {.importcpp: "Xapian::GreatCircleMetric()", constructor.}
proc newGreatCircleMetric*(earthRadiusMetres: cdouble): XapianGreatCircleMetric
    {.importcpp: "Xapian::GreatCircleMetric(@)", constructor.}
proc pointwiseDistance*(m: XapianLatLongMetric, a, b: XapianLatLongCoord): cdouble
    {.importcpp: "#.pointwise_distance(@)".}
proc distance*(m: XapianLatLongMetric, a, b: XapianLatLongCoords): cdouble
    {.importcpp: "#(@)".}

proc newLatLongDistancePostingSource*(slot: XapianSlot,
    coords: XapianLatLongCoords, maxRange: cdouble = 0.0,
    k1: cdouble = 1000.0, k2: cdouble = 1.0): XapianLatLongDistancePostingSource
    {.importcpp: "Xapian::LatLongDistancePostingSource(@)", constructor.}
proc newLatLongDistancePostingSource*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianLatLongMetric,
    maxRange: cdouble = 0.0, k1: cdouble = 1000.0,
    k2: cdouble = 1.0): XapianLatLongDistancePostingSource
    {.importcpp: "Xapian::LatLongDistancePostingSource(@)", constructor.}

proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords): XapianLatLongDistanceKeyMaker
    {.importcpp: "Xapian::LatLongDistanceKeyMaker(@)", constructor.}
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords,
    metric: XapianLatLongMetric): XapianLatLongDistanceKeyMaker
    {.importcpp: "Xapian::LatLongDistanceKeyMaker(@)", constructor.}
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianLatLongMetric,
    defDist: cdouble): XapianLatLongDistanceKeyMaker
    {.importcpp: "Xapian::LatLongDistanceKeyMaker(@)", constructor.}

# =============================================================================
# UNICODE (xapian/unicode.h, 2.x) — работа с одним кодпоинтом
# =============================================================================
proc unicodeToLower*(ch: cuint): cuint {.importcpp: "Xapian::Unicode::tolower(@)".}
proc unicodeToUpper*(ch: cuint): cuint {.importcpp: "Xapian::Unicode::toupper(@)".}
proc unicodeIsWordchar*(ch: cuint): bool {.importcpp: "Xapian::Unicode::is_wordchar(@)".}
proc unicodeIsWhitespace*(ch: cuint): bool {.importcpp: "Xapian::Unicode::is_whitespace(@)".}
proc unicodeIsCurrency*(ch: cuint): bool {.importcpp: "Xapian::Unicode::is_currency(@)".}

{.pop.}

# =============================================================================
# ПРОЦЕДУРЫ С ТЕЛОМ НА NIM (вне push header: они не импортируются)
# =============================================================================
proc len*(b: XapianBytes): int =
  ## Длина в байтах (учитывает нулевые байты).
  result = int(bytesSize(b))

proc `$`*(b: XapianBytes): string =
  ## Полная бинарно-безопасная копия в Nim-строку.
  let n = len(b)
  result = newString(n)
  if n > 0:
    copyMem(addr result[0], bytesData(b), n)

proc toBytes*(s: string): XapianBytes =
  ## Nim-строка -> std::string (с учётом нулевых байтов).
  if len(s) == 0:
    result = bytesFromRaw(nil, csize_t(0))
  else:
    result = bytesFromRaw(unsafeAddr s[0], csize_t(len(s)))

proc newQuery*(op: cint, left, right: XapianQuery,
               window: XapianTermCount): XapianQuery =
  ## NEAR/PHRASE/ELITE_SET с параметром (окно / число термов).
  result = newQueryWithWindow(left, right, op, window)

proc snippetWithStem*(m: XapianMSet, text: cstring, stem: XapianStem,
                      length: csize_t, flags: cuint,
                      hiStart: cstring, hiEnd: cstring, omit: cstring): cstring =
  ## Сниппет с явным стеммером (нужно для кириллицы).
  result = snippetWithStemRaw(m, text, length, stem, flags, hiStart, hiEnd, omit)

proc getTermsBegin*(qp: XapianQueryParser): XapianTermIterator
    {.deprecated: "у QueryParser нет get_terms_begin; используйте getTermsBegin(query: XapianQuery) от результата parseQuery".} =
  ## Совместимость с docsWorker.getMSetTermInfo: возвращает ПУСТОЙ итератор.
  var r: XapianTermIterator
  result = r
proc getTermsEnd*(qp: XapianQueryParser): XapianTermIterator
    {.deprecated: "см. getTermsBegin(qp)".} =
  var r: XapianTermIterator
  result = r

proc newQuery*(op: cint, subs: XapianQueryList,
               window: XapianTermCount = 0): XapianQuery =
  ## n-арный запрос: AND/OR/NEAR/PHRASE/SYNONYM/MAX/ELITE_SET... над списком.
  ## window — ширина окна для NEAR/PHRASE (для PHRASE обычно число слов).
  result = newQueryFromListRaw(subs, op, window)






