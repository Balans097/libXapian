# libXapian.nim — Справочник API

Полная FFI-обёртка над C++ API Xapian (xapian-core 1.4.x) для Nim.


**Зависимость:** `-lxapian` (подключается автоматически)  
**Важно:** все типы Xapian — value-типы (`object`), не `ref`.

---

## Содержание

1. [Базовые типы](#базовые-типы)
2. [Константы](#константы)
3. [Типы объектов](#типы-объектов)
4. [Версия](#версия)
5. [Утилиты числового кодирования](#утилиты-числового-кодирования)
6. [Database — чтение](#database--чтение)
7. [Database — итераторы](#database--итераторы)
8. [WritableDatabase — запись](#writabledatabase--запись)
9. [WritableDatabase — чтение (наследованные)](#writabledatabase--чтение-наследованные)
10. [Document](#document)
11. [Stem](#stem)
12. [Stopper](#stopper)
13. [TermGenerator](#termgenerator)
14. [Query — конструкторы](#query--конструкторы)
15. [Query — операторы и методы](#query--операторы-и-методы)
16. [QueryParser](#queryparser)
17. [Enquire](#enquire)
18. [MSet](#mset)
19. [MSetIterator](#msetiterator)
20. [RSet](#rset)
21. [ESet и ESetIterator](#eset-и-esetiterator)
22. [TermIterator](#termiterator)
23. [PostingIterator](#postingiterator)
24. [ValueIterator](#valueiterator)
25. [PositionIterator](#positioniterator)
26. [Весовые схемы](#весовые-схемы)
27. [MatchSpy](#matchspy)
28. [KeyMaker](#keymaker)
29. [Compactor](#compactor)
30. [Registry](#registry)
31. [Процессоры диапазонов](#процессоры-диапазонов)
32. [PostingSource](#postingsource)
33. [Геопространственный поиск](#геопространственный-поиск)
34. [Иерархия ошибок](#иерархия-ошибок)

---

## Базовые типы

| Тип Nim | C++ тип | Описание |
|---|---|---|
| `XapianDocId` | `Xapian::docid` (`cuint`) | Идентификатор документа |
| `XapianTermCount` | `Xapian::termcount` (`cuint`) | Счётчик термов / wdf |
| `XapianDocLength` | `Xapian::doclength` (`cuint`) | Длина документа |
| `XapianPercent` | `cint` | Процент релевантности [0..100] |
| `XapianSlot` | `Xapian::valueno` (`cuint`) | Номер value-слота |
| `XapianDbCount` | `Xapian::doccount` (`cuint`) | Счётчик документов |
| `XapianPos` | `Xapian::termpos` (`cuint`) | Позиция терма в документе |
| `XapianWeightVal` | `double` (`cdouble`) | Вес документа / терма |

---

## Константы

### Флаги открытия базы (`DB_*`)

| Константа | Значение | Описание |
|---|---|---|
| `DB_CREATE_OR_OPEN` | `0x00` | Открыть или создать (по умолчанию) |
| `DB_CREATE_OR_OVERWRITE` | `0x01` | Создать или перезаписать существующую |
| `DB_CREATE` | `0x02` | Только создать; ошибка если уже существует |
| `DB_OPEN` | `0x03` | Только открыть; ошибка если не существует |
| `DB_NO_SYNC` | `0x04` | Не вызывать `fdatasync`/`fsync` при commit |
| `DB_FULL_SYNC` | `0x08` | Обеспечить реальную запись на диск |
| `DB_DANGEROUS` | `0x10` | In-place update (быстрее, без snapshot) |
| `DB_NO_TERMLIST` | `0x20` | Не создавать таблицу термлистов |
| `DB_RETRY_LOCK` | `0x40` | Ждать снятия блокировки записи (≥ 1.4.2) |
| `DB_BACKEND_GLASS` | `0x100` | Использовать glass backend |
| `DB_BACKEND_CHERT` | `0x200` | Chert backend (устарело в 1.4) |
| `DB_BACKEND_STUB` | `0x300` | Только stub-базы |
| `DB_BACKEND_INMEMORY` | `0x400` | In-memory база |

### Операторы запросов (`QUERY_OP_*`)

| Константа | Значение | Описание |
|---|---|---|
| `QUERY_OP_AND` | 0 | Все термы должны присутствовать |
| `QUERY_OP_OR` | 1 | Хотя бы один терм |
| `QUERY_OP_AND_NOT` | 2 | Левый без правого |
| `QUERY_OP_XOR` | 3 | Ровно один из двух |
| `QUERY_OP_AND_MAYBE` | 4 | Левый обязателен, правый влияет на вес |
| `QUERY_OP_FILTER` | 5 | Булев фильтр без влияния на вес |
| `QUERY_OP_NEAR` | 6 | Термы рядом (в пределах window) |
| `QUERY_OP_PHRASE` | 7 | Точная фраза |
| `QUERY_OP_VALUE_RANGE` | 8 | Значение в диапазоне [lo, hi] |
| `QUERY_OP_SCALE_WEIGHT` | 9 | Масштабирование веса |
| `QUERY_OP_ELITE_SET` | 10 | Выбор лучших N термов |
| `QUERY_OP_VALUE_GE` | 11 | Значение ≥ порога |
| `QUERY_OP_VALUE_LE` | 12 | Значение ≤ порога |
| `QUERY_OP_SYNONYM` | 13 | Синонимы |
| `QUERY_OP_MAX` | 14 | Максимум весов |
| `QUERY_OP_WILDCARD` | 15 | Wildcard-расширение |

### Флаги QueryParser (`FLAG_*`)

| Константа | Значение | Описание |
|---|---|---|
| `FLAG_DEFAULT` | 7 | `FLAG_PHRASE\|FLAG_BOOLEAN\|FLAG_LOVEHATE` |
| `FLAG_BOOLEAN` | 1 | Операторы AND, OR, NOT |
| `FLAG_PHRASE` | 2 | Поиск фразы в кавычках |
| `FLAG_LOVEHATE` | 4 | Операторы `+` и `-` |
| `FLAG_BOOLEAN_ANY_CASE` | 8 | AND/OR/NOT без учёта регистра |
| `FLAG_WILDCARD` | 16 | Wildcard `*` в конце слова |
| `FLAG_PURE_NOT` | 32 | NOT без обязательного позитивного терма |
| `FLAG_PARTIAL` | 64 | Частичное совпадение последнего слова |
| `FLAG_SPELLING_CORRECTION` | 128 | Коррекция орфографии |
| `FLAG_SYNONYM` | 256 | Раскрытие синонимов |
| `FLAG_AUTO_SYNONYMS` | 512 | Автоматические синонимы для одиночных термов |
| `FLAG_AUTO_MULTIWORD_SYNONYMS` | 1024 | Автоматические многословные синонимы |
| `FLAG_NGRAMS` / `FLAG_CJK_NGRAM` | 2048 | Режим n-gram (CJK и др.) |
| `FLAG_ACCUMULATE` | 65536 | Накапливать флаги (≥ 1.4.18) |
| `FLAG_NO_POSITIONS` | 0x20000 | Без позиционной информации (≥ 1.4.23) |
| `FLAG_STEMMING` | 262144 | Явный стемминг при поиске |

### Стратегии стемминга (`STEM_*`)

| Константа | Значение | Описание |
|---|---|---|
| `STEM_NONE` | 0 | Без стемминга |
| `STEM_SOME` | 1 | Стеммированные + нестеммированные (по умолчанию QP) |
| `STEM_ALL` | 2 | Только стеммированные (без Z-префикса) |
| `STEM_ALL_Z` | 3 | Только стеммированные (с Z-префиксом) |
| `STEM_SOME_FULL_POS` | 4 | Как STEM_SOME, но позиции для обоих форм (≥ 1.4.22) |

### Порядок docid (`DOCID_ORDER_*`)

| Константа | Описание |
|---|---|
| `DOCID_ORDER_ASCENDING` | По возрастанию docid |
| `DOCID_ORDER_DESCENDING` | По убыванию docid |
| `DOCID_ORDER_DONT_CARE` | Без гарантии порядка |

### Флаги ESet

| Константа | Описание |
|---|---|
| `ESET_INCLUDE_QUERY_TERMS` | Включать термы исходного запроса в ESet |
| `ESET_USE_EXACT_TERMFREQ` | Использовать точные частоты (медленнее) |

### Флаги snippet (`SNIPPET_*`)

| Константа | Значение | Описание |
|---|---|---|
| `SNIPPET_BACKGROUND_MODEL` | 1 | Учитывать вес не-запросных термов |
| `SNIPPET_EXHAUSTIVE` | 2 | Перебирать все кандидаты снипетов |
| `SNIPPET_EMPTY_WITHOUT_MATCH` | 4 | Вернуть `""` если ни один терм не найден |
| `SNIPPET_NGRAMS` / `SNIPPET_CJK_NGRAM` | 2048 | Режим n-gram |

### Флаги компактирования

| Константа | Описание |
|---|---|
| `COMPACT_NO_RENUMBER` | Сохранить оригинальные docid |
| `COMPACT_MULTIPASS` | Многопроходное слияние (быстрее, больше диска) |
| `COMPACT_SINGLE_FILE` | Результат — один файл (только glass) |

### Флаги TermGenerator

| Константа | Описание |
|---|---|
| `TERMGEN_SPELLING` | Индексировать данные для орфографии |
| `TERMGEN_SYNONYM` | Индексировать синонимы |
| `TERMGEN_NGRAMS` | Режим n-gram |

### Флаги документа

| Константа | Значение | Описание |
|---|---|---|
| `DOC_ASSUME_VALID` | 1 | Пропустить проверку существования при `get_document` |

---

## Типы объектов

### Основные

| Тип | C++ класс | Описание |
|---|---|---|
| `XapianDatabase` | `Xapian::Database` | База данных (только чтение) |
| `XapianWritableDatabase` | `Xapian::WritableDatabase` | База с возможностью записи |
| `XapianDocument` | `Xapian::Document` | Документ |
| `XapianStem` | `Xapian::Stem` | Стеммер |
| `XapianQuery` | `Xapian::Query` | Запрос |
| `XapianQueryParser` | `Xapian::QueryParser` | Парсер запросов |
| `XapianTermGenerator` | `Xapian::TermGenerator` | Генератор термов при индексации |
| `XapianEnquire` | `Xapian::Enquire` | Интерфейс поиска |
| `XapianMSet` | `Xapian::MSet` | Результаты поиска |
| `XapianESet` | `Xapian::ESet` | Расширение запроса (термы) |
| `XapianRSet` | `Xapian::RSet` | Множество релевантных документов |

### Итераторы

| Тип | Описание |
|---|---|
| `XapianTermIterator` | По термам базы / документа |
| `XapianPostingIterator` | По posting-листу терма |
| `XapianValueIterator` | По value-слотам |
| `XapianPositionIterator` | По позициям терма в документе |
| `XapianMSetIterator` | По результатам поиска |
| `XapianESetIterator` | По термам расширения |

### Весовые схемы

| Тип | Описание |
|---|---|
| `XapianBM25Weight` | BM25 (по умолчанию) |
| `XapianBM25PlusWeight` | BM25+ (лучше для длинных документов) |
| `XapianBoolWeight` | Булев (без взвешивания, 0 или 1) |
| `XapianTradWeight` | Традиционный Okapi TF-IDF |
| `XapianCoordWeight` | Координационный вес |
| `XapianLMWeight` | Языковая модель |
| `XapianTfIdfWeight` | TF-IDF с настраиваемой нормализацией |
| `XapianInL2Weight` | In-expB2 (DFR framework) |
| `XapianIfB2Weight` | If-expB2 (DFR framework) |
| `XapianIneB2Weight` | IneB2 (DFR framework) |
| `XapianBB2Weight` | BB2 (DFR framework) |
| `XapianPL2Weight` | PL2 (DFR framework) |
| `XapianPL2PlusWeight` | PL2+ (DFR framework) |
| `XapianDLHWeight` | DLH (divergence from randomness) |
| `XapianDPHWeight` | DPH (divergence from randomness) |

### Прочие типы

| Тип | Описание |
|---|---|
| `XapianMatchDecider` | Базовый класс фильтра совпадений |
| `XapianExpandDecider` | Базовый класс фильтра расширения |
| `XapianPostingSource` | Источник posting-листа |
| `XapianValueWeightPostingSource` | Posting source по value-слоту |
| `XapianFixedWeightPostingSource` | Posting source с фиксированным весом |
| `XapianStopper` | Базовый класс стоп-слов |
| `XapianSimpleStopper` | Простой стоппер (список слов) |
| `XapianKeyMaker` | Ключ сортировки |
| `XapianMultiValueKeyMaker` | Многоуровневый ключ по value-слотам |
| `XapianMatchSpy` | Наблюдатель за поиском |
| `XapianValueCountMatchSpy` | Подсчёт частот значений слота |
| `XapianRegistry` | Реестр классов (для сериализации) |
| `XapianCompactor` | Компактирование базы |

---

## Версия

```nim
proc xapianVersionString*(): cstring
proc xapianMajorVersion*(): cint
proc xapianMinorVersion*(): cint
proc xapianRevision*(): cint
```

---

## Утилиты числового кодирования

```nim
proc sortableSerialise*(value: cdouble): cstring
```
Кодирует `double` в строку с лексикографическим порядком, совпадающим с числовым. Используется для хранения чисел в value-слотах с возможностью диапазонного поиска.

> ⚠️ Возвращаемый указатель действителен **только до конца выражения** (временный `std::string`). Немедленно конвертируйте результат или передавайте в `addValue`.

```nim
proc sortableUnserialise*(serialised: cstring): cdouble
```
Декодирует строку, созданную `sortableSerialise`, обратно в `double`.

---

## Database — чтение

### Конструкторы

```nim
proc newDatabase*(): XapianDatabase
proc newDatabase*(path: cstring): XapianDatabase
proc newDatabase*(path: cstring, flags: cint): XapianDatabase
proc newWritableDatabase*(): XapianWritableDatabase
proc newWritableDatabase*(path: cstring, flags: cint): XapianWritableDatabase
proc newInMemoryDatabase*(): XapianWritableDatabase
```
`newInMemoryDatabase()` создаёт пустую in-memory базу (`DB_BACKEND_INMEMORY`).

### Статистика

```nim
proc getDoccount*(db: XapianDatabase): XapianDbCount
proc getLastdocid*(db: XapianDatabase): XapianDocId
proc getAvlength*(db: XapianDatabase): XapianWeightVal
proc getAveragelength*(db: XapianDatabase): XapianWeightVal
proc getTotalLength*(db: XapianDatabase): culonglong
proc getTermfreq*(db: XapianDatabase, term: cstring): XapianDbCount
proc getCollectionFreq*(db: XapianDatabase, term: cstring): XapianTermCount
proc getValueFreq*(db: XapianDatabase, slot: XapianSlot): XapianDbCount
proc getValueLowerBound*(db: XapianDatabase, slot: XapianSlot): cstring
proc getValueUpperBound*(db: XapianDatabase, slot: XapianSlot): cstring
proc getDocumentLengthLowerBound*(db: XapianDatabase): XapianDocLength
proc getDocumentLengthUpperBound*(db: XapianDatabase): XapianDocLength
proc getWdfUpperBound*(db: XapianDatabase, term: cstring): XapianTermCount
proc getUniqueTerms*(db: XapianDatabase, did: XapianDocId): XapianTermCount
proc getDocLength*(db: XapianDatabase, did: XapianDocId): XapianTermCount
proc termExists*(db: XapianDatabase, term: cstring): bool
proc isLocked*(db: XapianDatabase): bool
proc hasPositions*(db: XapianDatabase): bool
```

### Получение документа

```nim
proc getDocument*(db: XapianDatabase, docid: XapianDocId): XapianDocument
proc getDocument*(db: XapianDatabase, docid: XapianDocId, flags: cuint): XapianDocument
```
`flags = DOC_ASSUME_VALID` пропускает проверку существования документа.

### Метаданные, UUID, орфография

```nim
proc getMetadata*(db: XapianDatabase, key: cstring): cstring
proc getUUID*(db: XapianDatabase): cstring
proc getSpellingSuggestion*(db: XapianDatabase, word: cstring): cstring
proc getDescription*(db: XapianDatabase): cstring
```

### Управление соединением

```nim
proc addDatabase*(db: var XapianDatabase, other: XapianDatabase)
proc reopen*(db: var XapianDatabase): bool
proc close*(db: var XapianDatabase)
proc keepAlive*(db: XapianDatabase)
```

---

## Database — итераторы

```nim
proc alltermsBegin*(db: XapianDatabase): XapianTermIterator
proc alltermsBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
proc alltermsEnd*(db: XapianDatabase): XapianTermIterator

proc postlistBegin*(db: XapianDatabase, term: cstring): XapianPostingIterator
proc postlistEnd*(db: XapianDatabase, term: cstring): XapianPostingIterator

proc termlistBegin*(db: XapianDatabase, docid: XapianDocId): XapianTermIterator
proc termlistEnd*(db: XapianDatabase, docid: XapianDocId): XapianTermIterator

proc valuestreamBegin*(db: XapianDatabase, slot: XapianSlot): XapianValueIterator
proc valuestreamEnd*(db: XapianDatabase, slot: XapianSlot): XapianValueIterator

proc spellingBegin*(db: XapianDatabase): XapianTermIterator
proc spellingEnd*(db: XapianDatabase): XapianTermIterator

proc synonymsBegin*(db: XapianDatabase, term: cstring): XapianTermIterator
proc synonymsEnd*(db: XapianDatabase, term: cstring): XapianTermIterator
proc synonymKeysBegin*(db: XapianDatabase): XapianTermIterator
proc synonymKeysBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
proc synonymKeysEnd*(db: XapianDatabase): XapianTermIterator

proc metadataKeysBegin*(db: XapianDatabase): XapianTermIterator
proc metadataKeysBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
proc metadataKeysEnd*(db: XapianDatabase): XapianTermIterator
```

---

## WritableDatabase — запись

```nim
proc addDocument*(db: var XapianWritableDatabase, doc: XapianDocument): XapianDocId
proc deleteDocument*(db: var XapianWritableDatabase, docid: XapianDocId)
proc deleteDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring)
proc replaceDocument*(db: var XapianWritableDatabase, docid: XapianDocId, doc: XapianDocument)
proc replaceDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring, doc: XapianDocument): XapianDocId
proc commit*(db: var XapianWritableDatabase)
proc cancel*(db: var XapianWritableDatabase)
proc beginTransaction*(db: var XapianWritableDatabase, flushed: bool = true)
proc commitTransaction*(db: var XapianWritableDatabase)
proc cancelTransaction*(db: var XapianWritableDatabase)
proc addSpelling*(db: var XapianWritableDatabase, word: cstring, freqinc: XapianTermCount = 1)
proc removeSpelling*(db: var XapianWritableDatabase, word: cstring, freqdec: XapianTermCount = 1)
proc addSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
proc removeSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
proc clearSynonyms*(db: var XapianWritableDatabase, term: cstring)
proc setMetadata*(db: var XapianWritableDatabase, key: cstring, value: cstring)
proc compact*(db: XapianWritableDatabase, output: cstring, flags: cint = 0)
```

---

## WritableDatabase — чтение (наследованные)

`XapianWritableDatabase` наследует все методы чтения `XapianDatabase`. В Nim наследование не поддерживается для `importcpp`, поэтому методы объявлены явно для обоих типов. Доступны все методы из раздела [Database — чтение](#database--чтение) и [Database — итераторы](#database--итераторы), плюс:

```nim
proc reopen*(db: var XapianWritableDatabase): bool
proc close*(db: var XapianWritableDatabase)
proc getDescription*(db: XapianWritableDatabase): cstring
```

---

## Document

### Конструктор

```nim
proc newDocument*(): XapianDocument
```

### Данные документа

```nim
proc getData*(doc: XapianDocument): cstring
proc setData*(doc: var XapianDocument, data: cstring)
```
> ⚠️ `getData` использует `thread_local` буфер — конвертируйте результат в `string` (`$`) немедленно.

### Value-слоты

```nim
proc getValue*(doc: XapianDocument, slot: XapianSlot): cstring
proc addValue*(doc: var XapianDocument, slot: XapianSlot, value: cstring)
proc removeValue*(doc: var XapianDocument, slot: XapianSlot)
proc clearValues*(doc: var XapianDocument)
proc valuesBegin*(doc: XapianDocument): XapianValueIterator
proc valuesEnd*(doc: XapianDocument): XapianValueIterator
proc valuesCount*(doc: XapianDocument): XapianTermCount
```
> ⚠️ `getValue` использует `thread_local` буфер — конвертируйте немедленно.

### Термы и постинги

```nim
proc addTerm*(doc: var XapianDocument, tname: cstring, wdfinc: XapianTermCount = 1)
proc addPosting*(doc: var XapianDocument, tname: cstring, tpos: XapianPos, wdfinc: XapianTermCount = 1)
proc addBooleanTerm*(doc: var XapianDocument, term: cstring)
proc removeTerm*(doc: var XapianDocument, tname: cstring)
proc removePosting*(doc: var XapianDocument, tname: cstring, tpos: XapianPos, wdfdec: XapianTermCount = 1)
proc removePostings*(doc: var XapianDocument, tname: cstring,
                     termPosFirst, termPosLast: XapianPos,
                     wdfdec: XapianTermCount = 1): XapianTermCount
proc clearTerms*(doc: var XapianDocument)
proc termlistCount*(doc: XapianDocument): XapianTermCount
proc termlistBegin*(doc: XapianDocument): XapianTermIterator
proc termlistEnd*(doc: XapianDocument): XapianTermIterator
```

### Прочие методы

```nim
proc getDocId*(doc: XapianDocument): XapianDocId
proc serialise*(doc: XapianDocument): cstring
proc unserialiseDocument*(serialised: cstring): XapianDocument
proc getDescription*(doc: XapianDocument): cstring
```

---

## Stem

```nim
proc newStem*(): XapianStem                    # "none" — без стемминга
proc newStem*(language: cstring): XapianStem   # "russian", "english", "german" и т.д.
proc stemWord*(s: XapianStem, word: cstring): cstring
proc isNoop*(s: XapianStem): bool
proc getDescription*(s: XapianStem): cstring
proc getAvailableLanguages*(): cstring         # Список через пробел
```

> `stemWord` возвращает указатель на `thread_local` буфер.

**Поддерживаемые языки (выборка):** arabic, armenian, basque, catalan, danish, dutch, english, earlyenglish, finnish, french, german, hungarian, indonesian, irish, italian, lithuanian, nepali, norwegian, portuguese, romanian, russian, spanish, swedish, tamil, turkish.

---

## Stopper

```nim
proc newSimpleStopper*(): XapianSimpleStopper
proc addStopWord*(s: var XapianSimpleStopper, word: cstring)
proc isStopWord*(s: XapianSimpleStopper, term: cstring): bool
proc getDescription*(s: XapianSimpleStopper): cstring
```

---

## TermGenerator

```nim
proc newTermGenerator*(): XapianTermGenerator
proc setDocument*(tg: var XapianTermGenerator, doc: var XapianDocument)
proc getDocument*(tg: XapianTermGenerator): XapianDocument
proc setDatabase*(tg: var XapianTermGenerator, db: var XapianWritableDatabase)
proc setStemmer*(tg: var XapianTermGenerator, stemmer: XapianStem)
proc setStemStrategy*(tg: var XapianTermGenerator, strategy: cint)
proc setStopper*(tg: var XapianTermGenerator, stop: ptr XapianStopper)
proc setStopperCaseSensitivity*(tg: var XapianTermGenerator, b: bool)
proc setMaxWordLength*(tg: var XapianTermGenerator, maxLen: cuint)
proc setFlags*(tg: var XapianTermGenerator, toggle: cint, mask: cint = 0)
proc indexText*(tg: var XapianTermGenerator, text: cstring,
                wdfinc: XapianTermCount = 1, prefix: cstring = "")
proc indexTextWithoutPositions*(tg: var XapianTermGenerator, text: cstring,
                                 wdfinc: XapianTermCount = 1, prefix: cstring = "")
proc increaseTermpos*(tg: var XapianTermGenerator, delta: XapianPos = 100)
proc getTermpos*(tg: XapianTermGenerator): XapianPos
proc setTermpos*(tg: var XapianTermGenerator, termpos: XapianPos)
proc getDescription*(tg: XapianTermGenerator): cstring
```

`strategy` принимает константы `STEM_NONE`, `STEM_SOME`, `STEM_ALL`, `STEM_ALL_Z`, `STEM_SOME_FULL_POS`.

---

## Query — конструкторы

```nim
proc newQuery*(): XapianQuery                            # MatchNothing
proc newQuery*(tname: cstring): XapianQuery              # По одному терму
proc newQuery*(tname: cstring, wqf: XapianTermCount, pos: XapianPos): XapianQuery
proc newQuery*(op: cint, left, right: XapianQuery): XapianQuery
proc newQuery*(op: cint, left, right: XapianQuery, window: XapianTermCount): XapianQuery
proc newQueryScaleWeight*(factor: cdouble, q: XapianQuery): XapianQuery
proc newQueryValueRange*(slot: XapianSlot, lo, hi: cstring): XapianQuery
proc newQueryValueGe*(slot: XapianSlot, value: cstring): XapianQuery
proc newQueryValueLe*(slot: XapianSlot, value: cstring): XapianQuery
proc queryMatchAll*(): XapianQuery      # Все документы
proc queryMatchNothing*(): XapianQuery  # Ни одного документа
proc newQueryFromPostingSource*(ps: ptr XapianLatLongDistancePostingSource): XapianQuery
```

---

## Query — операторы и методы

### Булевые операторы

```nim
proc queryAnd*(a, b: XapianQuery): XapianQuery
proc queryOr*(a, b: XapianQuery): XapianQuery
proc queryAndNot*(a, b: XapianQuery): XapianQuery
proc queryXor*(a, b: XapianQuery): XapianQuery
proc queryAndMaybe*(a, b: XapianQuery): XapianQuery
proc queryFilter*(a, b: XapianQuery): XapianQuery
proc querySynonym*(a, b: XapianQuery): XapianQuery
proc queryMax*(a, b: XapianQuery): XapianQuery
proc queryEliteSet*(a, b: XapianQuery): XapianQuery
```

### Инспекция запроса

```nim
proc getOp*(q: XapianQuery): cint
proc getLength*(q: XapianQuery): XapianTermCount
proc getNumSubqueries*(q: XapianQuery): cint
proc getSubquery*(q: XapianQuery, n: cint): XapianQuery
proc empty*(q: XapianQuery): bool
proc getDescription*(q: XapianQuery): cstring
proc serialise*(q: XapianQuery): cstring
proc unserialiseQuery*(s: cstring): XapianQuery
proc unserialiseQuery*(s: cstring, r: XapianRegistry): XapianQuery
```

---

## QueryParser

```nim
proc newQueryParser*(): XapianQueryParser
proc setDatabase*(qp: var XapianQueryParser, db: XapianDatabase)
proc setStemmer*(qp: var XapianQueryParser, stemmer: XapianStem)
proc setStemStrategy*(qp: var XapianQueryParser, strategy: cint)
proc setStopper*(qp: var XapianQueryParser, stop: ptr XapianStopper)
proc setDefaultOp*(qp: var XapianQueryParser, op: cint)
proc getDefaultOp*(qp: XapianQueryParser): cint
proc setMaxExpansion*(qp: var XapianQueryParser, limit: cint,
                      docFreqPercent: cint = 0, op: cint = QUERY_OP_SYNONYM)
proc addPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring,
                       exclusive: ptr bool)
proc addValueRangeProcessor*(qp: var XapianQueryParser, vrp: ptr XapianValueRangeProcessor)
proc addRangeProcessor*(qp: var XapianQueryParser, rp: ptr XapianRangeProcessor)
proc addFieldProcessor*(qp: var XapianQueryParser, field: cstring, fp: ptr XapianFieldProcessor)
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring): XapianQuery
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring, flags: cuint): XapianQuery
proc parseQuery*(qp: var XapianQueryParser, queryString: cstring,
                 flags: cuint, defaultPrefix: cstring): XapianQuery
proc getCorrection*(qp: XapianQueryParser): cstring
proc unstemBegin*(qp: XapianQueryParser, term: cstring): XapianTermIterator
proc unstemEnd*(qp: XapianQueryParser, term: cstring): XapianTermIterator
proc getTermsBegin*(qp: XapianQueryParser): XapianTermIterator
proc getTermsEnd*(qp: XapianQueryParser): XapianTermIterator
proc getDescription*(qp: XapianQueryParser): cstring
```

---

## Enquire

```nim
proc newEnquire*(db: XapianDatabase): XapianEnquire
proc newEnquire*(db: XapianWritableDatabase): XapianEnquire
proc setQuery*(e: var XapianEnquire, query: XapianQuery)
proc setQuery*(e: var XapianEnquire, query: XapianQuery, qlen: XapianTermCount)
proc getQuery*(e: XapianEnquire): XapianQuery
```

### Весовые схемы

```nim
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25PlusWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBoolWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianTradWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianTfIdfWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianLMWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianCoordWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianDLHWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianDPHWeight)
# ... и все остальные схемы DFR
proc setExpansionScheme*(e: var XapianEnquire, name: cstring, k: cdouble = 1.0)
```
`name`: `"bo1"` (Bose-Einstein), `"prob"` или `"trad"` (вероятностная, ≥ 1.4.26).

### Сортировка и коллапс

```nim
proc setCollapse*(e: var XapianEnquire, slot: XapianSlot, limit: cint = 1)
proc setDocidOrder*(e: var XapianEnquire, order: cint)
proc setSort*(e: var XapianEnquire, slot: XapianSlot, reverse: bool)
proc setSortByRelevanceThenValue*(e: var XapianEnquire, slot: XapianSlot, reverse: bool)
proc setSortByValueThenRelevance*(e: var XapianEnquire, slot: XapianSlot, reverse: bool)
proc setSortByKey*(e: var XapianEnquire, sorter: ptr XapianKeyMaker, reverse: bool)
proc setSortByRelevanceThenKey*(e: var XapianEnquire, sorter: ptr XapianKeyMaker, reverse: bool)
proc setSortByKeyThenRelevance*(e: var XapianEnquire, sorter: ptr XapianKeyMaker, reverse: bool)
proc setTimeLimit*(e: var XapianEnquire, timeLimit: cdouble)
```

### Получение результатов

```nim
proc getMSet*(e: var XapianEnquire, first, maxitems: XapianDbCount): XapianMSet
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount): XapianMSet
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet): XapianMSet
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet, matchdecider: ptr XapianMatchDecider): XapianMSet
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount, rset: XapianRSet): XapianESet
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount, rset: XapianRSet, flags: cint): XapianESet
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount, rset: XapianRSet, flags: cint,
              decider: ptr XapianExpandDecider): XapianESet
```

### Совпавшие термы

```nim
proc getMatchingTermsBegin*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
proc getMatchingTermsEnd*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
proc getMatchingTermsBegin*(e: XapianEnquire, it: XapianMSetIterator): XapianTermIterator
proc getMatchingTermsEnd*(e: XapianEnquire, it: XapianMSetIterator): XapianTermIterator
```

### MatchSpy

```nim
proc addMatchSpy*(e: var XapianEnquire, spy: ptr XapianMatchSpy)
proc clearMatchSpies*(e: var XapianEnquire)
proc getDescription*(e: XapianEnquire): cstring
```

---

## MSet

```nim
proc getMatchesLowerBound*(m: XapianMSet): XapianDbCount
proc getMatchesEstimated*(m: XapianMSet): XapianDbCount
proc getMatchesUpperBound*(m: XapianMSet): XapianDbCount
proc getUncollapsedMatchesLowerBound*(m: XapianMSet): XapianDbCount
proc getUncollapsedMatchesEstimated*(m: XapianMSet): XapianDbCount
proc getUncollapsedMatchesUpperBound*(m: XapianMSet): XapianDbCount
proc getMaxPossible*(m: XapianMSet): XapianWeightVal
proc getMaxAttained*(m: XapianMSet): XapianWeightVal
proc size*(m: XapianMSet): cint
proc empty*(m: XapianMSet): bool
proc msetBegin*(m: XapianMSet): XapianMSetIterator
proc msetEnd*(m: XapianMSet): XapianMSetIterator
proc msetBack*(m: XapianMSet): XapianMSetIterator
proc msetAt*(m: XapianMSet, i: XapianDbCount): XapianMSetIterator
proc convertToPercent*(m: XapianMSet, wt: XapianWeightVal): cint
proc convertToPercent*(m: XapianMSet, it: XapianMSetIterator): cint
proc fetch*(m: XapianMSet, b, e: XapianMSetIterator)   # Prefetch диапазона
proc fetch*(m: XapianMSet, item: XapianMSetIterator)   # Prefetch одного элемента
proc fetch*(m: XapianMSet)                             # Prefetch всего MSet
proc getMSetTermFreq*(m: XapianMSet, term: cstring): XapianDbCount
proc getMSetTermWeight*(m: XapianMSet, term: cstring): XapianWeightVal
proc getDescription*(m: XapianMSet): cstring
```

### Снипеты (через C-мосты в docsWorker.nim)

```nim
proc snippet*(m: XapianMSet, text: cstring,
              length: csize_t, flags: cuint,
              hiStart, hiEnd, omit: cstring): cstring

proc snippetWithStem*(m: XapianMSet, text: cstring, stem: XapianStem,
                      length: csize_t, flags: cuint,
                      hiStart, hiEnd, omit: cstring): cstring
```

> Реализованы через `extern "C"` функции `xapian_mset_snippet` / `xapian_mset_snippet_stem` в `docsWorker.nim`. Возвращают указатель на `thread_local` буфер. Требуют `indexPositions = true`. `flags = SNIPPET_BACKGROUND_MODEL or SNIPPET_EXHAUSTIVE` — рекомендованное значение.

---

## MSetIterator

```nim
proc getDocId*(it: XapianMSetIterator): XapianDocId    # Разыменование
proc getDocument*(it: XapianMSetIterator): XapianDocument
proc getWeight*(it: XapianMSetIterator): XapianWeightVal
proc getPercent*(it: XapianMSetIterator): cint
proc getRank*(it: XapianMSetIterator): XapianDbCount
proc getCollapseKey*(it: XapianMSetIterator): cstring
proc getCollapseCount*(it: XapianMSetIterator): XapianDocId
proc getSortKey*(it: XapianMSetIterator): cstring
proc getDescription*(it: XapianMSetIterator): cstring
proc inc*(it: var XapianMSetIterator)
proc dec*(it: var XapianMSetIterator)
proc `==`*(a, b: XapianMSetIterator): bool
proc `!=`*(a, b: XapianMSetIterator): bool
```

---

## RSet

```nim
proc newRSet*(): XapianRSet
proc addDocument*(r: var XapianRSet, docid: XapianDocId)
proc removeDocument*(r: var XapianRSet, docid: XapianDocId)
proc containsDocument*(r: XapianRSet, docid: XapianDocId): bool
proc empty*(r: XapianRSet): bool
proc size*(r: XapianRSet): XapianDbCount
proc getDescription*(r: XapianRSet): cstring
```

---

## ESet и ESetIterator

```nim
proc size*(e: XapianESet): cint
proc empty*(e: XapianESet): bool
proc getESetUpperBound*(e: XapianESet): XapianWeightVal
proc esetBegin*(e: XapianESet): XapianESetIterator
proc esetEnd*(e: XapianESet): XapianESetIterator
proc getDescription*(e: XapianESet): cstring

proc getTerm*(it: XapianESetIterator): cstring   # thread_local буфер
proc getWeight*(it: XapianESetIterator): XapianWeightVal
proc inc*(it: var XapianESetIterator)
proc dec*(it: var XapianESetIterator)
proc `==`*(a, b: XapianESetIterator): bool
proc `!=`*(a, b: XapianESetIterator): bool
```

---

## TermIterator

```nim
proc getTerm*(it: XapianTermIterator): cstring   # thread_local буфер
proc getTermFreq*(it: XapianTermIterator): XapianDbCount
proc getWdf*(it: XapianTermIterator): XapianTermCount
proc poslistBegin*(it: XapianTermIterator): XapianPositionIterator
proc poslistEnd*(it: XapianTermIterator): XapianPositionIterator
proc skipTo*(it: var XapianTermIterator, tname: cstring)
proc getDescription*(it: XapianTermIterator): cstring
proc inc*(it: var XapianTermIterator)
proc dec*(it: var XapianTermIterator)
proc `==`*(a, b: XapianTermIterator): bool
proc `!=`*(a, b: XapianTermIterator): bool
```

---

## PostingIterator

```nim
proc getDocId*(it: XapianPostingIterator): XapianDocId   # Разыменование
proc getDocumentLength*(it: XapianPostingIterator): XapianDocLength
proc getWdf*(it: XapianPostingIterator): XapianTermCount
proc poslistBegin*(it: XapianPostingIterator): XapianPositionIterator
proc poslistEnd*(it: XapianPostingIterator): XapianPositionIterator
proc skipTo*(it: var XapianPostingIterator, docid: XapianDocId)
proc getDescription*(it: XapianPostingIterator): cstring
proc inc*(it: var XapianPostingIterator)
proc dec*(it: var XapianPostingIterator)
proc `==`*(a, b: XapianPostingIterator): bool
proc `!=`*(a, b: XapianPostingIterator): bool
```

---

## ValueIterator

```nim
proc getSlot*(it: XapianValueIterator): XapianSlot
proc getValue*(it: XapianValueIterator): cstring
proc getDocid*(it: XapianValueIterator): XapianDocId
proc skipTo*(it: var XapianValueIterator, docid: XapianDocId)
proc checkDocid*(it: var XapianValueIterator, docid: XapianDocId): bool
proc getDescription*(it: XapianValueIterator): cstring
proc inc*(it: var XapianValueIterator)
proc dec*(it: var XapianValueIterator)
proc `==`*(a, b: XapianValueIterator): bool
proc `!=`*(a, b: XapianValueIterator): bool
```

---

## PositionIterator

```nim
proc getPosition*(it: XapianPositionIterator): XapianPos   # Разыменование
proc skipTo*(it: var XapianPositionIterator, pos: XapianPos)
proc getDescription*(it: XapianPositionIterator): cstring
proc inc*(it: var XapianPositionIterator)
proc dec*(it: var XapianPositionIterator)
proc `==`*(a, b: XapianPositionIterator): bool
proc `!=`*(a, b: XapianPositionIterator): bool
```

---

## Весовые схемы

### BM25

```nim
proc newBM25Weight*(): XapianBM25Weight
proc newBM25Weight*(k1, k2, k3, b, minNormLen: cdouble): XapianBM25Weight
```
Параметры: `k1` — насыщение TF (обычно 1.2–2.0), `b` — нормализация длины (0.75), `k2` — IDF для часто встречающихся (обычно 0), `k3` — вес терма в запросе (обычно 8).

### BM25+

```nim
proc newBM25PlusWeight*(): XapianBM25PlusWeight
proc newBM25PlusWeight*(k1, k2, k3, b, minNormLen, delta: cdouble): XapianBM25PlusWeight
```
`delta` — нижняя граница TF-компоненты (обычно 1.0). Лучше BM25 для длинных документов.

### Прочие

```nim
proc newBoolWeight*(): XapianBoolWeight
proc newTradWeight*(k: cdouble = 1.0): XapianTradWeight
proc newCoordWeight*(): XapianCoordWeight
proc newTfIdfWeight*(): XapianTfIdfWeight
proc newTfIdfWeight*(normalizations: cstring): XapianTfIdfWeight
proc newLMWeight*(): XapianLMWeight
proc newInL2Weight*(): XapianInL2Weight
proc newInL2Weight*(c: cdouble): XapianInL2Weight
proc newIfB2Weight*(): XapianIfB2Weight
proc newIfB2Weight*(c: cdouble): XapianIfB2Weight
proc newIneB2Weight*(): XapianIneB2Weight
proc newIneB2Weight*(c: cdouble): XapianIneB2Weight
proc newBB2Weight*(): XapianBB2Weight
proc newBB2Weight*(c: cdouble): XapianBB2Weight
proc newPL2Weight*(): XapianPL2Weight
proc newPL2Weight*(c: cdouble): XapianPL2Weight
proc newPL2PlusWeight*(): XapianPL2PlusWeight
proc newPL2PlusWeight*(c, delta: cdouble): XapianPL2PlusWeight
proc newDLHWeight*(): XapianDLHWeight
proc newDPHWeight*(): XapianDPHWeight
```

---

## MatchSpy

```nim
proc newValueCountMatchSpy*(slot: XapianSlot): XapianValueCountMatchSpy
proc getTotal*(spy: XapianValueCountMatchSpy): XapianDbCount
proc valuesBegin*(spy: XapianValueCountMatchSpy): XapianTermIterator
proc valuesEnd*(spy: XapianValueCountMatchSpy): XapianTermIterator
proc topValuesBegin*(spy: XapianValueCountMatchSpy, maxvalues: cint): XapianTermIterator
proc topValuesEnd*(spy: XapianValueCountMatchSpy, maxvalues: cint): XapianTermIterator
proc getDescription*(spy: XapianValueCountMatchSpy): cstring
```
`topValuesBegin` возвращает значения в порядке убывания частоты.

---

## KeyMaker

```nim
proc newMultiValueKeyMaker*(): XapianMultiValueKeyMaker
proc addValue*(km: var XapianMultiValueKeyMaker, slot: XapianSlot, reverse: bool = false)
```

---

## Compactor

```nim
proc newCompactor*(): XapianCompactor
proc setBlockSize*(c: var XapianCompactor, blockSize: cuint)
proc setRenumber*(c: var XapianCompactor, renumber: bool)
proc setMultipass*(c: var XapianCompactor, multipass: bool)
proc addSource*(c: var XapianCompactor, srcdir: cstring)
proc compact*(c: var XapianCompactor, destdir: cstring)
proc getDescription*(c: XapianCompactor): cstring
```

---

## Registry

```nim
proc newRegistry*(): XapianRegistry
proc registerWeightScheme*(r: var XapianRegistry, wt: XapianWeight)
proc registerPostingSource*(r: var XapianRegistry, src: XapianPostingSource)
proc registerMatchSpy*(r: var XapianRegistry, spy: XapianMatchSpy)
```

---

## Процессоры диапазонов

```nim
proc newStringValueRangeProcessor*(slot: XapianSlot): XapianStringValueRangeProcessor
proc newStringValueRangeProcessor*(slot: XapianSlot, str: cstring, prefix: bool = true): XapianStringValueRangeProcessor
proc newDateValueRangeProcessor*(slot: XapianSlot): XapianDateValueRangeProcessor
proc newDateValueRangeProcessor*(slot: XapianSlot, str: cstring, prefix: bool = true): XapianDateValueRangeProcessor
proc newNumberValueRangeProcessor*(slot: XapianSlot): XapianNumberValueRangeProcessor
proc newNumberValueRangeProcessor*(slot: XapianSlot, str: cstring, prefix: bool = true): XapianNumberValueRangeProcessor
proc newRangeProcessor*(slot: XapianSlot): XapianRangeProcessor
proc newRangeProcessor*(slot: XapianSlot, str: cstring, flags: cuint = 0): XapianRangeProcessor
proc newNumberRangeProcessor*(slot: XapianSlot): XapianNumberRangeProcessor
proc newNumberRangeProcessor*(slot: XapianSlot, str: cstring, flags: cuint = 0): XapianNumberRangeProcessor
proc newDateRangeProcessor*(slot: XapianSlot): XapianDateRangeProcessor
proc newDateRangeProcessor*(slot: XapianSlot, str: cstring, flags: cuint = 0): XapianDateRangeProcessor
```

---

## PostingSource

```nim
proc newValueWeightPostingSource*(slot: XapianSlot): XapianValueWeightPostingSource
proc newFixedWeightPostingSource*(wt: XapianWeightVal): XapianFixedWeightPostingSource
proc getTermfreqMin*(ps: XapianPostingSource): XapianDbCount
proc getTermfreqEst*(ps: XapianPostingSource): XapianDbCount
proc getTermfreqMax*(ps: XapianPostingSource): XapianDbCount
proc getMaxWeight*(ps: XapianPostingSource): XapianWeightVal
proc getDocid*(ps: XapianPostingSource): XapianDocId
proc getWeight*(ps: XapianPostingSource): XapianWeightVal
proc atEnd*(ps: XapianPostingSource): bool
proc getDescription*(ps: XapianPostingSource): cstring
```

---

## Геопространственный поиск

### Утилиты конвертации

```nim
proc milesToMetres*(miles: cdouble): cdouble
proc metresToMiles*(metres: cdouble): cdouble
```

### LatLongCoord

```nim
proc newLatLongCoord*(): XapianLatLongCoord
proc newLatLongCoord*(latitude, longitude: cdouble): XapianLatLongCoord
proc serialise*(c: XapianLatLongCoord): cstring
proc getDescription*(c: XapianLatLongCoord): cstring
```

### LatLongCoords (коллекция точек)

```nim
proc newLatLongCoords*(): XapianLatLongCoords
proc newLatLongCoords*(coord: XapianLatLongCoord): XapianLatLongCoords
proc append*(coords: var XapianLatLongCoords, coord: XapianLatLongCoord)
proc empty*(coords: XapianLatLongCoords): bool
proc serialise*(coords: XapianLatLongCoords): cstring
proc getDescription*(coords: XapianLatLongCoords): cstring
proc coordsBegin*(coords: XapianLatLongCoords): XapianLatLongCoordsIterator
proc coordsEnd*(coords: XapianLatLongCoords): XapianLatLongCoordsIterator
```

### LatLongCoordsIterator

```nim
proc `==`*(a, b: XapianLatLongCoordsIterator): bool
proc `!=`*(a, b: XapianLatLongCoordsIterator): bool
proc inc*(it: var XapianLatLongCoordsIterator)
```

### GreatCircleMetric

```nim
proc newGreatCircleMetric*(): XapianGreatCircleMetric
proc newGreatCircleMetric*(earthRadiusMetres: cdouble): XapianGreatCircleMetric
```

### LatLongDistancePostingSource

```nim
proc newLatLongDistancePostingSource*(slot: XapianSlot,
    coords: XapianLatLongCoords, maxRange: cdouble = 0.0): XapianLatLongDistancePostingSource
proc newLatLongDistancePostingSource*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianGreatCircleMetric,
    maxRange: cdouble = 0.0): XapianLatLongDistancePostingSource
```
`maxRange = 0.0` — без ограничения радиуса. Объект должен жить на стеке той же функции, что вызывает `getMSet`.

### LatLongDistanceKeyMaker

```nim
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords): XapianLatLongDistanceKeyMaker
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianGreatCircleMetric): XapianLatLongDistanceKeyMaker
proc newLatLongDistanceKeyMaker*(slot: XapianSlot,
    coords: XapianLatLongCoords, metric: XapianGreatCircleMetric,
    defDist: cdouble): XapianLatLongDistanceKeyMaker
```
`defDist` — расстояние для документов без значения в слоте.

### Упаковка PostingSource в Query

```nim
proc newQueryFromPostingSource*(ps: ptr XapianLatLongDistancePostingSource): XapianQuery
```
`ps` должен оставаться на стеке в течение всего поиска.

---

## Иерархия ошибок

Все типы — потомки `XapianError`. Методы ошибок:

```nim
proc getMsg*(e: XapianError): cstring
proc getType*(e: XapianError): cstring
proc getContext*(e: XapianError): cstring
proc getDescription*(e: XapianError): cstring
proc getErrorString*(e: XapianError): cstring
proc getErrno*(e: XapianError): cint
```

**Иерархия:**
```
XapianError
├── XapianLogicError
│   ├── XapianAssertionError
│   ├── XapianInvalidArgumentError
│   ├── XapianInvalidOperationError
│   ├── XapianUnimplementedError
│   ├── XapianTypeError
│   └── XapianRangeError
└── XapianRuntimeError
    ├── XapianDatabaseError
    │   ├── XapianDatabaseClosedError
    │   ├── XapianDatabaseCorruptError
    │   ├── XapianDatabaseCreateError
    │   ├── XapianDatabaseLockError
    │   ├── XapianDatabaseModifiedError
    │   ├── XapianDatabaseNotFoundError
    │   ├── XapianDatabaseOpeningError
    │   └── XapianDatabaseVersionError
    ├── XapianDocNotFoundError
    ├── XapianFeatureUnavailableError
    ├── XapianInternalError
    ├── XapianNetworkError
    │   └── XapianNetworkTimeoutError
    ├── XapianQueryParserError
    └── XapianSerialisationError
```

> ⚠️ C++ исключения Xapian **не перехватываются** стандартным Nim `except`. Используйте C-мосты `indexTextSafe`/`replaceDocumentSafe` из `docsWorker.nim` с последующим вызовом `raiseIfXapianError()`.
