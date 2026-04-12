# libXapian.nim — Справочник

FFI-обёртка над C++ API Xapian (xapian-core 1.4.x) для Nim.  
Компиляция: `nim cpp -d:release` — флаги `-lxapian` и заголовок `xapian.h` подключаются автоматически.

> **Важно:** все типы Xapian — value-типы (`object`), не `ref`. Передача в `var`-параметр означает изменение на месте.  
> Строки возвращаются через `cstring`; результат действителен до конца выражения или до следующего вызова той же функции (thread_local буфер).  
> Исключения C++ (Xapian::Error) не перехватываются стандартным `except` — используйте мост из `docsWorker.nim`.

---

## Базовые типы

| Nim-тип | C++-тип | Описание |
|---|---|---|
| `XapianDocId` | `Xapian::docid` | Числовой идентификатор документа (`cuint`) |
| `XapianTermCount` | `Xapian::termcount` | Количество вхождений терма (`cuint`) |
| `XapianDocLength` | `Xapian::doclength` | Длина документа (`cuint`) |
| `XapianPercent` | `int` | Процент релевантности \[0..100\] (`cint`) |
| `XapianSlot` | `Xapian::valueno` | Номер слота значений (`cuint`) |
| `XapianDbCount` | `Xapian::doccount` | Количество документов в базе (`cuint`) |
| `XapianPos` | `Xapian::termpos` | Позиция терма в документе (`cuint`) |
| `XapianWeightVal` | `double` | Вес/релевантность (`cdouble`) |

---

## Константы

### Флаги открытия базы

| Константа | Значение | Описание |
|---|---|---|
| `DB_CREATE_OR_OPEN` | 1 | Открыть или создать |
| `DB_CREATE_OR_OVERWRITE` | 2 | Создать или перезаписать |
| `DB_CREATE` | 3 | Только создать (ошибка если существует) |
| `DB_OPEN` | 4 | Только открыть (ошибка если не существует) |
| `DB_NO_REVISION` | 8 | Без проверки ревизий |
| `DB_DONT_CHECK_REVISION` | 16 | Не проверять ревизию при открытии |
| `DB_RETRY_LOCK` | 32 | Повторять попытку получить блокировку (≥ 1.4.2) |
| `DB_BACKEND_GLASS` | 0x100 | Бэкенд Glass |
| `DB_BACKEND_CHERT` | 0x200 | Бэкенд Chert (устарел в 1.4, удалён в 1.5) |
| `DB_BACKEND_STUB` | 0x400 | Stub-файл |
| `DB_BACKEND_INMEMORY` | 0x800 | In-memory база |

### Операторы запросов

| Константа | Значение | Описание |
|---|---|---|
| `QUERY_OP_AND` | 0 | Пересечение |
| `QUERY_OP_OR` | 1 | Объединение |
| `QUERY_OP_AND_NOT` | 2 | Исключение |
| `QUERY_OP_XOR` | 3 | Симметрическая разность |
| `QUERY_OP_AND_MAYBE` | 4 | AND с опциональным буст-вторым |
| `QUERY_OP_FILTER` | 5 | Фильтрация без изменения веса |
| `QUERY_OP_NEAR` | 6 | Слова рядом (в окне) |
| `QUERY_OP_PHRASE` | 7 | Точная фраза |
| `QUERY_OP_VALUE_RANGE` | 8 | Диапазон значений слота |
| `QUERY_OP_SCALE_WEIGHT` | 9 | Масштабирование веса |
| `QUERY_OP_ELITE_SET` | 10 | Лучшие N термов из набора |
| `QUERY_OP_VALUE_GE` | 11 | Значение слота ≥ порога |
| `QUERY_OP_VALUE_LE` | 12 | Значение слота ≤ порога |
| `QUERY_OP_SYNONYM` | 13 | Синонимы |
| `QUERY_OP_MAX` | 14 | Максимальный вес из подзапросов |
| `QUERY_OP_WILDCARD` | 15 | Wildcard-расширение |

### Флаги QueryParser

| Константа | Значение | Описание |
|---|---|---|
| `FLAG_DEFAULT` | 0 | Без флагов |
| `FLAG_BOOLEAN` | 1 | Булевы операторы AND/OR/NOT |
| `FLAG_PHRASE` | 2 | Фразовый поиск в кавычках |
| `FLAG_LOVEHATE` | 4 | Операторы `+` и `-` |
| `FLAG_BOOLEAN_ANY_CASE` | 8 | Булевы операторы без учёта регистра |
| `FLAG_WILDCARD` | 16 | Wildcard `*` |
| `FLAG_PURE_NOT` | 32 | NOT без AND |
| `FLAG_PARTIAL` | 64 | Частичное совпадение (для автодополнения) |
| `FLAG_SPELLING_CORRECTION` | 128 | Орфографические исправления |
| `FLAG_SYNONYM` | 256 | Синонимы |
| `FLAG_AUTO_SYNONYMS` | 512 | Автоматические синонимы |
| `FLAG_AUTO_MULTIWORD_SYNONYMS` | 1024 | Многословные синонимы |
| `FLAG_CJK_NGRAM` / `FLAG_NGRAMS` | 2048 | CJK N-граммы |
| `FLAG_ACCUMULATE` | 4096 | Накопление (≥ 1.4.18) |
| `FLAG_NO_POSITIONS` | 8192 | Без позиций термов (≥ 1.4.23) |
| `FLAG_STEMMING` | 262144 | Явный стемминг при поиске |

### Стратегии стемминга (TermGenerator / QueryParser)

| Константа | Значение | Описание |
|---|---|---|
| `STEM_NONE` | 0 | Без стемминга |
| `STEM_SOME` | 1 | Стемминг строчных слов (только латиница) |
| `STEM_ALL` | 2 | Стемминг всех слов (**рекомендуется для кириллицы**) |
| `STEM_ALL_Z` | 3 | Стемминг с Z-префиксом |
| `STEM_SOME_FULL_POS` | 4 | STEM_SOME с полными позициями (≥ 1.4.22) |

### Порядок docId в результатах

| Константа | Значение | Описание |
|---|---|---|
| `DOCID_ORDER_ASCENDING` | 0 | По возрастанию |
| `DOCID_ORDER_DESCENDING` | 1 | По убыванию |
| `DOCID_ORDER_DONT_CARE` | 2 | Произвольный порядок |

### Флаги ESet

| Константа | Значение | Описание |
|---|---|---|
| `ESET_INCLUDE_QUERY_TERMS` | 1 | Включать термы исходного запроса |
| `ESET_USE_EXACT_TERMFREQ` | 2 | Точные частоты термов |

### Флаги компактора

| Константа | Значение | Описание |
|---|---|---|
| `COMPACT_NO_RENUMBER` | 1 | Не перенумеровывать docId |
| `COMPACT_MULTIPASS` | 2 | Многопроходная компактация |
| `COMPACT_SINGLE_FILE` | 4 | Один файл (Glass, ≥ 1.4.x) |

### Флаги TermGenerator

| Константа | Значение | Описание |
|---|---|---|
| `TERMGEN_SPELLING` | 128 | Добавлять слова в орфографическую базу |
| `TERMGEN_SYNONYM` | 256 | Добавлять синонимы |
| `TERMGEN_NGRAMS` | 2048 | CJK N-граммы |

---

## Иерархия ошибок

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

Методы объектов ошибок:

```nim
proc getMsg*(e: XapianError): cstring          # Текст сообщения
proc getType*(e: XapianError): cstring         # Тип ошибки
proc getContext*(e: XapianError): cstring      # Контекст
proc getDescription*(e: XapianError): cstring  # Полное описание
proc getErrorString*(e: XapianError): cstring  # Системное сообщение errno
proc getErrno*(e: XapianError): cint           # Код errno
```

> Эти типы — C++ объекты. Перехватить их через Nim `except` нельзя. Используйте C++-мост из `docsWorker.nim` (`raiseIfXapianError`).

---

## Версия

```nim
proc xapianVersionString*(): cstring   # "1.4.30"
proc xapianMajorVersion*(): cint       # 1
proc xapianMinorVersion*(): cint       # 4
proc xapianRevision*(): cint           # 30
```

---

## Числовое кодирование

Для хранения чисел в слотах значений с корректным лексикографическим порядком:

```nim
proc sortableSerialise*(value: cdouble): cstring
  ## Кодирует double → строку. Результат действителен только в текущем выражении.

proc sortableUnserialise*(serialised: cstring): cdouble
  ## Декодирует строку → double.
```

---

## Database (только чтение)

### Конструкторы

```nim
proc newDatabase*(): XapianDatabase
proc newDatabase*(path: cstring): XapianDatabase
proc newDatabase*(path: cstring, flags: cint): XapianDatabase
```

### Статистика

```nim
proc getDoccount*(db: XapianDatabase): XapianDbCount
proc getLastdocid*(db: XapianDatabase): XapianDocId
proc getAvlength*(db: XapianDatabase): XapianWeightVal
proc getAveragelength*(db: XapianDatabase): XapianWeightVal
proc getTermfreq*(db: XapianDatabase, term: cstring): XapianDbCount
proc termExists*(db: XapianDatabase, term: cstring): bool
proc getCollectionFreq*(db: XapianDatabase, term: cstring): XapianTermCount
proc getValueFreq*(db: XapianDatabase, slot: XapianSlot): XapianDbCount
proc getValueLowerBound*(db: XapianDatabase, slot: XapianSlot): cstring
proc getValueUpperBound*(db: XapianDatabase, slot: XapianSlot): cstring
proc getDocumentLengthLowerBound*(db: XapianDatabase): XapianDocLength
proc getDocumentLengthUpperBound*(db: XapianDatabase): XapianDocLength
proc getWdfUpperBound*(db: XapianDatabase, term: cstring): XapianTermCount
```

### Доступ к документам и метаданным

```nim
proc getDocument*(db: XapianDatabase, docid: XapianDocId): XapianDocument
proc getSpellingSuggestion*(db: XapianDatabase, word: cstring): cstring
proc getMetadata*(db: XapianDatabase, key: cstring): cstring
proc getUUID*(db: XapianDatabase): cstring
proc getDescription*(db: XapianDatabase): cstring
proc hasPositions*(db: XapianDatabase): bool
```

### Управление соединением

```nim
proc addDatabase*(db: var XapianDatabase, other: XapianDatabase)
proc keepAlive*(db: XapianDatabase)
proc reopen*(db: var XapianDatabase): bool
proc close*(db: var XapianDatabase)
```

### Итераторы Database

```nim
proc alltermsBegin*(db: XapianDatabase): XapianTermIterator
proc alltermsEnd*(db: XapianDatabase): XapianTermIterator
proc alltermsBegin*(db: XapianDatabase, prefix: cstring): XapianTermIterator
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

## WritableDatabase (запись)

### Конструкторы

```nim
proc newWritableDatabase*(): XapianWritableDatabase
proc newWritableDatabase*(path: cstring, flags: cint): XapianWritableDatabase
proc newInMemoryDatabase*(): XapianWritableDatabase  # Xapian::DB_BACKEND_INMEMORY
```

### Документы

```nim
proc addDocument*(db: var XapianWritableDatabase, doc: XapianDocument): XapianDocId
proc deleteDocument*(db: var XapianWritableDatabase, docid: XapianDocId)
proc deleteDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring)
proc replaceDocument*(db: var XapianWritableDatabase, docid: XapianDocId, doc: XapianDocument)
proc replaceDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring,
                      doc: XapianDocument): XapianDocId
```

> `replaceDocument` по `uniqueTerm` требует **ASCII-совместимого** терма (длина ≤ 245 байт). Не передавайте кириллические пути напрямую — используйте хеш.

### Транзакции и фиксация

```nim
proc commit*(db: var XapianWritableDatabase)
proc cancel*(db: var XapianWritableDatabase)
proc beginTransaction*(db: var XapianWritableDatabase, flushed: bool = true)
proc commitTransaction*(db: var XapianWritableDatabase)
proc cancelTransaction*(db: var XapianWritableDatabase)
```

### Орфография и синонимы

```nim
proc addSpelling*(db: var XapianWritableDatabase, word: cstring, freqinc: XapianTermCount = 1)
proc removeSpelling*(db: var XapianWritableDatabase, word: cstring, freqdec: XapianTermCount = 1)
proc addSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
proc removeSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
proc clearSynonyms*(db: var XapianWritableDatabase, term: cstring)
```

### Метаданные и служебное

```nim
proc setMetadata*(db: var XapianWritableDatabase, key: cstring, value: cstring)
proc compact*(db: XapianWritableDatabase, output: cstring, flags: cint = 0)
proc reopen*(db: var XapianWritableDatabase): bool
proc close*(db: var XapianWritableDatabase)
proc getDescription*(db: XapianWritableDatabase): cstring
```

### Методы чтения (унаследованы от Database)

```nim
proc getDoccount*(db: XapianWritableDatabase): XapianDbCount
proc getLastdocid*(db: XapianWritableDatabase): XapianDocId
proc getAvlength*(db: XapianWritableDatabase): XapianWeightVal
proc getTermfreq*(db: XapianWritableDatabase, term: cstring): XapianDbCount
proc termExists*(db: XapianWritableDatabase, term: cstring): bool
proc getMetadata*(db: XapianWritableDatabase, key: cstring): cstring
proc getDocument*(db: XapianWritableDatabase, docid: XapianDocId): XapianDocument
proc getSpellingSuggestion*(db: XapianWritableDatabase, word: cstring): cstring
proc alltermsBegin*(db: XapianWritableDatabase): XapianTermIterator
proc alltermsEnd*(db: XapianWritableDatabase): XapianTermIterator
proc alltermsBegin*(db: XapianWritableDatabase, prefix: cstring): XapianTermIterator
proc postlistBegin*(db: XapianWritableDatabase, term: cstring): XapianPostingIterator
proc postlistEnd*(db: XapianWritableDatabase, term: cstring): XapianPostingIterator
proc termlistBegin*(db: XapianWritableDatabase, docid: XapianDocId): XapianTermIterator
proc termlistEnd*(db: XapianWritableDatabase, docid: XapianDocId): XapianTermIterator
proc synonymsBegin*(db: XapianWritableDatabase, term: cstring): XapianTermIterator
proc synonymsEnd*(db: XapianWritableDatabase, term: cstring): XapianTermIterator
proc metadataKeysBegin*(db: XapianWritableDatabase): XapianTermIterator
proc metadataKeysEnd*(db: XapianWritableDatabase): XapianTermIterator
```

> Счётчик `getDoccount(db: XapianWritableDatabase)` кэширован и обновляется только после `commit`. Для актуального значения сразу после удаления — открывайте отдельный `XapianDatabase`.

---

## Document

```nim
proc newDocument*(): XapianDocument
```

### Данные и значения слотов

```nim
proc getData*(doc: XapianDocument): cstring
  ## thread_local буфер — результат действителен до следующего вызова getData.
proc setData*(doc: var XapianDocument, data: cstring)

proc getValue*(doc: XapianDocument, slot: XapianSlot): cstring
  ## thread_local буфер — один вызов за раз.
proc addValue*(doc: var XapianDocument, slot: XapianSlot, value: cstring)
proc removeValue*(doc: var XapianDocument, slot: XapianSlot)
proc clearValues*(doc: var XapianDocument)
```

### Термы

```nim
proc addTerm*(doc: var XapianDocument, tname: cstring, wdfinc: XapianTermCount = 1)
proc addPosting*(doc: var XapianDocument, tname: cstring, tpos: XapianPos,
                 wdfinc: XapianTermCount = 1)
proc addBooleanTerm*(doc: var XapianDocument, term: cstring)
  ## Терм не влияет на взвешивание. Длина ≤ 245 байт, только ASCII-совместимые байты.
proc removeTerm*(doc: var XapianDocument, tname: cstring)
proc removePosting*(doc: var XapianDocument, tname: cstring, tpos: XapianPos,
                    wdfdec: XapianTermCount = 1)
proc removePostings*(doc: var XapianDocument, tname: cstring,
                     termPosFirst, termPosLast: XapianPos,
                     wdfdec: XapianTermCount = 1): XapianTermCount
proc clearTerms*(doc: var XapianDocument)
proc termlistCount*(doc: XapianDocument): XapianTermCount
```

### Итераторы документа

```nim
proc termlistBegin*(doc: XapianDocument): XapianTermIterator
proc termlistEnd*(doc: XapianDocument): XapianTermIterator
proc valuesBegin*(doc: XapianDocument): XapianValueIterator
proc valuesEnd*(doc: XapianDocument): XapianValueIterator
```

### Прочее

```nim
proc getDocId*(doc: XapianDocument): XapianDocId
proc getDescription*(doc: XapianDocument): cstring
proc serialise*(doc: XapianDocument): cstring
proc unserialiseDocument*(serialised: cstring): XapianDocument
```

---

## Stem (стеммер)

```nim
proc newStem*(): XapianStem                   # Нет-оп стеммер
proc newStem*(language: cstring): XapianStem  # "russian", "english" и др.

proc stemWord*(s: XapianStem, word: cstring): cstring
  ## Стеммирует слово. Результат в thread_local буфере.

proc getDescription*(s: XapianStem): cstring
proc isNoop*(s: XapianStem): bool

proc getAvailableLanguages*(): cstring
  ## Список языков через пробел (thread_local буфер).
```

Доступные языки: `arabic armenian basque catalan danish dutch earlyenglish english finnish french german german2 hungarian indonesian irish italian kraaij_pohlmann lithuanian lovins nepali norwegian porter portuguese romanian russian spanish swedish tamil turkish`

---

## SimpleStopper (стоп-слова)

```nim
proc newSimpleStopper*(): XapianSimpleStopper
proc addStopWord*(s: var XapianSimpleStopper, word: cstring)
proc isStopWord*(s: XapianSimpleStopper, term: cstring): bool
proc getDescription*(s: XapianSimpleStopper): cstring
```

---

## TermGenerator (индексатор текста)

```nim
proc newTermGenerator*(): XapianTermGenerator
proc setDocument*(tg: var XapianTermGenerator, doc: var XapianDocument)
proc getDocument*(tg: XapianTermGenerator): XapianDocument
proc setDatabase*(tg: var XapianTermGenerator, db: var XapianWritableDatabase)
proc setStemmer*(tg: var XapianTermGenerator, stemmer: XapianStem)
proc setStemStrategy*(tg: var XapianTermGenerator, strategy: cint)
  ## Используйте STEM_ALL для кириллицы.
proc setStopper*(tg: var XapianTermGenerator, stop: ptr XapianStopper)
proc setStopperCaseSensitivity*(tg: var XapianTermGenerator, b: bool)
proc setMaxWordLength*(tg: var XapianTermGenerator, maxLen: cuint)
proc setFlags*(tg: var XapianTermGenerator, toggle: cint, mask: cint = 0)

proc indexText*(tg: var XapianTermGenerator, text: cstring,
                wdfinc: XapianTermCount = 1, prefix: cstring = "")
  ## Индексирует текст с позициями. Может бросить Xapian::Error — используйте
  ## indexTextSafe из docsWorker.nim.
proc indexTextWithoutPositions*(tg: var XapianTermGenerator, text: cstring,
                                 wdfinc: XapianTermCount = 1, prefix: cstring = "")
proc increaseTermpos*(tg: var XapianTermGenerator, delta: XapianPos = 100)
proc getTermpos*(tg: XapianTermGenerator): XapianPos
proc setTermpos*(tg: var XapianTermGenerator, termpos: XapianPos)
proc getDescription*(tg: XapianTermGenerator): cstring
```

---

## Query (запрос)

### Конструкторы

```nim
proc newQuery*(): XapianQuery                     # Пустой запрос (MatchNothing)
proc newQuery*(tname: cstring): XapianQuery       # Запрос по одному терму
proc newQuery*(tname: cstring, wqf: XapianTermCount, pos: XapianPos): XapianQuery
proc newQuery*(op: cint, left, right: XapianQuery): XapianQuery
proc newQuery*(op: cint, left, right: XapianQuery, window: XapianTermCount): XapianQuery
proc newQueryScaleWeight*(factor: cdouble, q: XapianQuery): XapianQuery

proc newQueryValueRange*(slot: XapianSlot, lo, hi: cstring): XapianQuery
  ## Документы со значением слота в диапазоне [lo, hi].
proc newQueryValueGe*(slot: XapianSlot, value: cstring): XapianQuery
  ## Значение слота ≥ value.
proc newQueryValueLe*(slot: XapianSlot, value: cstring): XapianQuery
  ## Значение слота ≤ value.

proc queryMatchAll*(): XapianQuery      # Все документы
proc queryMatchNothing*(): XapianQuery  # Ни одного документа
```

### Операторы над запросами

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

### Инспекция и сериализация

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
  ## Поле с взвешиванием: title:foo → S-терм
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
  ## Булево поле: path:foo → P-терм (без влияния на вес)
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
  ## Исправленная строка запроса после FLAG_SPELLING_CORRECTION.

proc unstemBegin*(qp: XapianQueryParser, term: cstring): XapianTermIterator
proc unstemEnd*(qp: XapianQueryParser, term: cstring): XapianTermIterator
proc getTermsBegin*(qp: XapianQueryParser): XapianTermIterator
proc getTermsEnd*(qp: XapianQueryParser): XapianTermIterator
proc getDescription*(qp: XapianQueryParser): cstring
```

---

## Enquire (выполнение поиска)

```nim
proc newEnquire*(db: XapianDatabase): XapianEnquire
proc newEnquire*(db: XapianWritableDatabase): XapianEnquire
```

### Настройка запроса

```nim
proc setQuery*(e: var XapianEnquire, query: XapianQuery)
proc setQuery*(e: var XapianEnquire, query: XapianQuery, qlen: XapianTermCount)
proc getQuery*(e: XapianEnquire): XapianQuery
```

### Весовые схемы

```nim
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25PlusWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBoolWeight)
  ## Обязателен для queryMatchAll() — BM25 даёт вес 0 всем документам без термов.
proc setWeightingScheme*(e: var XapianEnquire, w: XapianTradWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianTfIdfWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianLMWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianCoordWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianDLHWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianDPHWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianInL2Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianIfB2Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianIneB2Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBB2Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianPL2Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianPL2PlusWeight)
```

### Сортировка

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
  ## checkatleast — минимум документов для проверки. Для queryMatchAll передавайте total.
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet): XapianMSet
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount,
              rset: ptr XapianRSet, matchdecider: ptr XapianMatchDecider): XapianMSet

proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount, rset: XapianRSet): XapianESet
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount, rset: XapianRSet,
              flags: cint): XapianESet
proc getESet*(e: var XapianEnquire, maxitems: XapianDbCount, rset: XapianRSet,
              flags: cint, decider: ptr XapianExpandDecider): XapianESet

proc getMatchingTermsBegin*(e: XapianEnquire, docid: XapianDocId): XapianTermIterator
```

---

## MSet (результаты поиска)

```nim
proc size*(m: XapianMSet): cint
proc empty*(m: XapianMSet): bool
proc getMatchesLowerBound*(m: XapianMSet): XapianDbCount
proc getMatchesEstimated*(m: XapianMSet): XapianDbCount
proc getMatchesUpperBound*(m: XapianMSet): XapianDbCount
proc getUncollapsedMatchesLowerBound*(m: XapianMSet): XapianDbCount
proc getUncollapsedMatchesEstimated*(m: XapianMSet): XapianDbCount
proc getUncollapsedMatchesUpperBound*(m: XapianMSet): XapianDbCount
proc getMaxPossible*(m: XapianMSet): XapianWeightVal
proc getMaxAttained*(m: XapianMSet): XapianWeightVal
proc convertToPercent*(m: XapianMSet, wt: XapianWeightVal): cint
proc convertToPercent*(m: XapianMSet, it: XapianMSetIterator): cint
proc fetch*(m: XapianMSet, b, e: XapianMSetIterator)
proc fetch*(m: XapianMSet)
proc msetBegin*(m: XapianMSet): XapianMSetIterator
proc msetEnd*(m: XapianMSet): XapianMSetIterator
proc msetBack*(m: XapianMSet): XapianMSetIterator
proc msetAt*(m: XapianMSet, i: XapianDbCount): XapianMSetIterator
proc getDescription*(m: XapianMSet): cstring
```

### MSetIterator

```nim
proc getDocument*(it: XapianMSetIterator): XapianDocument
proc getWeight*(it: XapianMSetIterator): XapianWeightVal
proc getPercent*(it: XapianMSetIterator): cint
proc getRank*(it: XapianMSetIterator): XapianDbCount
proc getCollapseKey*(it: XapianMSetIterator): cstring
proc getCollapseCount*(it: XapianMSetIterator): XapianDocId
proc getDocId*(it: XapianMSetIterator): XapianDocId  # Разыменование: *it
proc getDescription*(it: XapianMSetIterator): cstring
proc inc*(it: var XapianMSetIterator)
proc dec*(it: var XapianMSetIterator)
proc `==`*(a, b: XapianMSetIterator): bool
proc `!=`*(a, b: XapianMSetIterator): bool
```

---

## RSet (множество релевантных документов)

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

## ESet и ESetIterator (расширение запроса)

```nim
proc size*(e: XapianESet): cint
proc empty*(e: XapianESet): bool
proc getESetUpperBound*(e: XapianESet): XapianWeightVal
proc esetBegin*(e: XapianESet): XapianESetIterator
proc esetEnd*(e: XapianESet): XapianESetIterator
proc getDescription*(e: XapianESet): cstring

proc getTerm*(it: XapianESetIterator): cstring
  ## thread_local буфер. FIX: (*it).c_str() давал dangling pointer.
proc getWeight*(it: XapianESetIterator): XapianWeightVal
proc inc*(it: var XapianESetIterator)
proc dec*(it: var XapianESetIterator)
proc `==`*(a, b: XapianESetIterator): bool
proc `!=`*(a, b: XapianESetIterator): bool
```

---

## TermIterator

```nim
proc getTerm*(it: XapianTermIterator): cstring
  ## thread_local буфер. FIX: (*it).c_str() давал dangling pointer.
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
proc getDocId*(it: XapianPostingIterator): XapianDocId   # Разыменование: *it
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
proc getValue*(it: XapianValueIterator): cstring   # Разыменование: *it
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
proc getPosition*(it: XapianPositionIterator): XapianPos  # Разыменование: *it
proc skipTo*(it: var XapianPositionIterator, pos: XapianPos)
proc getDescription*(it: XapianPositionIterator): cstring
proc inc*(it: var XapianPositionIterator)
proc dec*(it: var XapianPositionIterator)
proc `==`*(a, b: XapianPositionIterator): bool
proc `!=`*(a, b: XapianPositionIterator): bool
```

---

## Весовые схемы — конструкторы

| Схема | Конструкторы | Описание |
|---|---|---|
| `XapianBM25Weight` | `newBM25Weight()`, `newBM25Weight(k1,k2,k3,b,minNormLen)` | BM25 (по умолчанию) |
| `XapianBM25PlusWeight` | `newBM25PlusWeight()`, `newBM25PlusWeight(k1,k2,k3,b,minNormLen,delta)` | BM25+ для длинных документов |
| `XapianBoolWeight` | `newBoolWeight()` | Все совпавшие документы = вес 1 |
| `XapianTradWeight` | `newTradWeight(k=1.0)` | Традиционный Okapi |
| `XapianCoordWeight` | `newCoordWeight()` | Количество совпавших термов |
| `XapianTfIdfWeight` | `newTfIdfWeight()`, `newTfIdfWeight(normalizations)` | TF-IDF |
| `XapianLMWeight` | `newLMWeight()` | Языковая модель |
| `XapianDLHWeight` | `newDLHWeight()` | DLH |
| `XapianDPHWeight` | `newDPHWeight()` | DPH |
| `XapianInL2Weight` | `newInL2Weight()`, `newInL2Weight(c)` | I(n)L2 |
| `XapianIfB2Weight` | `newIfB2Weight()`, `newIfB2Weight(c)` | IfB2 |
| `XapianIneB2Weight` | `newIneB2Weight()`, `newIneB2Weight(c)` | IneB2 |
| `XapianBB2Weight` | `newBB2Weight()`, `newBB2Weight(c)` | BB2 |
| `XapianPL2Weight` | `newPL2Weight()`, `newPL2Weight(c)` | PL2 |
| `XapianPL2PlusWeight` | `newPL2PlusWeight()`, `newPL2PlusWeight(c, delta)` | PL2+ |

---

## ValueCountMatchSpy

```nim
proc newValueCountMatchSpy*(slot: XapianSlot): XapianValueCountMatchSpy
proc getSlot*(spy: XapianValueCountMatchSpy): XapianSlot
proc getTotal*(spy: XapianValueCountMatchSpy): XapianDbCount
proc valuesBegin*(spy: XapianValueCountMatchSpy): XapianTermIterator
proc valuesEnd*(spy: XapianValueCountMatchSpy): XapianTermIterator
proc topValuesBegin*(spy: XapianValueCountMatchSpy, maxvalues: cint): XapianTermIterator
proc topValuesEnd*(spy: XapianValueCountMatchSpy, maxvalues: cint): XapianTermIterator
proc getDescription*(spy: XapianValueCountMatchSpy): cstring
```

---

## MultiValueKeyMaker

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

## Процессоры диапазонов значений

```nim
# Строковые диапазоны
proc newStringValueRangeProcessor*(slot: XapianSlot): XapianStringValueRangeProcessor
proc newStringValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                    prefix: bool = true): XapianStringValueRangeProcessor
# Диапазоны дат
proc newDateValueRangeProcessor*(slot: XapianSlot): XapianDateValueRangeProcessor
proc newDateValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                  prefix: bool = true): XapianDateValueRangeProcessor
# Числовые диапазоны (старый API)
proc newNumberValueRangeProcessor*(slot: XapianSlot): XapianNumberValueRangeProcessor
proc newNumberValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                    prefix: bool = true): XapianNumberValueRangeProcessor
# Новый API диапазонов
proc newRangeProcessor*(slot: XapianSlot): XapianRangeProcessor
proc newRangeProcessor*(slot: XapianSlot, str: cstring, flags: cuint = 0): XapianRangeProcessor
proc newNumberRangeProcessor*(slot: XapianSlot): XapianNumberRangeProcessor
proc newNumberRangeProcessor*(slot: XapianSlot, str: cstring,
                               flags: cuint = 0): XapianNumberRangeProcessor
proc newDateRangeProcessor*(slot: XapianSlot): XapianDateRangeProcessor
proc newDateRangeProcessor*(slot: XapianSlot, str: cstring,
                             flags: cuint = 0): XapianDateRangeProcessor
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

## Важные примечания

### thread_local буферы

Следующие функции используют `thread_local std::string` для хранения возвращаемой строки. Указатель действителен до **следующего вызова той же функции в том же потоке**:

- `getData(doc)`, `getValue(doc, slot)`, `stemWord(s, word)`, `getAvailableLanguages()`
- `getTerm(it: XapianESetIterator)`, `getTerm(it: XapianTermIterator)`

Всегда конвертируйте в Nim `string` через `$` сразу после вызова.

### Ограничения термов

Boolean-термы (в т.ч. уникальные термы для `replaceDocument`) должны быть ASCII-совместимы и не превышать **245 байт**. Кириллические пути нарушают оба условия — используйте хеш или другой ASCII-идентификатор.

### Связь с docsWorker.nim

`libXapian.nim` предоставляет только FFI-слой. Мост исключений (`raiseIfXapianError`), безопасные обёртки (`indexTextSafe`, `replaceDocumentSafe`) и высокоуровневый API находятся в `docsWorker.nim`.
