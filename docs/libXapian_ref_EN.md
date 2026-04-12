# libXapian.nim — Reference Guide

FFI wrapper over the Xapian C++ API (`xapian-core 1.4.x`) for Nim.

**Compilation:** `nim cpp -d:release` — `-lxapian` flags and `xapian.h` header are linked automatically.

> **Important:** All Xapian types are **value types** (`object`), not `ref`. Passing to a `var` parameter means in-place modification.  
> Strings are returned via `cstring`; the result is valid until the end of the expression or until the next call to the same function (`thread_local` buffer).  
> C++ exceptions (`Xapian::Error`) are **not** caught by standard Nim `except` — use the exception bridge from `docsWorker.nim`.

---

## Basic Types

| Nim Type | C++ Type | Description |
|----------|----------|-------------|
| `XapianDocId` | `Xapian::docid` | Numeric document ID (`cuint`) |
| `XapianTermCount` | `Xapian::termcount` | Term occurrence count (`cuint`) |
| `XapianDocLength` | `Xapian::doclength` | Document length (`cuint`) |
| `XapianPercent` | `int` | Relevance percentage `[0..100]` (`cint`) |
| `XapianSlot` | `Xapian::valueno` | Value slot number (`cuint`) |
| `XapianDbCount` | `Xapian::doccount` | Number of documents in the database (`cuint`) |
| `XapianPos` | `Xapian::termpos` | Term position in document (`cuint`) |
| `XapianWeightVal` | `double` | Weight / relevance (`cdouble`) |

---

## Constants

### Database Open Flags

| Constant | Value | Description |
|----------|-------|-------------|
| `DB_CREATE_OR_OPEN` | 1 | Open or create |
| `DB_CREATE_OR_OVERWRITE` | 2 | Create or overwrite |
| `DB_CREATE` | 3 | Create only (error if exists) |
| `DB_OPEN` | 4 | Open only (error if missing) |
| `DB_NO_REVISION` | 8 | Skip revision check |
| `DB_DONT_CHECK_REVISION` | 16 | Do not verify revision on open |
| `DB_RETRY_LOCK` | 32 | Retry acquiring lock (≥ 1.4.2) |
| `DB_BACKEND_GLASS` | 0x100 | Glass backend |
| `DB_BACKEND_CHERT` | 0x200 | Chert backend (deprecated in 1.4, removed in 1.5) |
| `DB_BACKEND_STUB` | 0x400 | Stub file |
| `DB_BACKEND_INMEMORY` | 0x800 | In-memory database |

### Query Operators

| Constant | Value | Description |
|----------|-------|-------------|
| `QUERY_OP_AND` | 0 | Intersection |
| `QUERY_OP_OR` | 1 | Union |
| `QUERY_OP_AND_NOT` | 2 | Exclusion |
| `QUERY_OP_XOR` | 3 | Symmetric difference |
| `QUERY_OP_AND_MAYBE` | 4 | AND with optional boost from second |
| `QUERY_OP_FILTER` | 5 | Filter without altering weight |
| `QUERY_OP_NEAR` | 6 | Nearby words (within window) |
| `QUERY_OP_PHRASE` | 7 | Exact phrase |
| `QUERY_OP_VALUE_RANGE` | 8 | Value slot range |
| `QUERY_OP_SCALE_WEIGHT` | 9 | Scale weight |
| `QUERY_OP_ELITE_SET` | 10 | Top N terms from a set |
| `QUERY_OP_VALUE_GE` | 11 | Slot value ≥ threshold |
| `QUERY_OP_VALUE_LE` | 12 | Slot value ≤ threshold |
| `QUERY_OP_SYNONYM` | 13 | Synonyms |
| `QUERY_OP_MAX` | 14 | Maximum weight from subqueries |
| `QUERY_OP_WILDCARD` | 15 | Wildcard expansion |

### QueryParser Flags

| Constant | Value | Description |
|----------|-------|-------------|
| `FLAG_DEFAULT` | 0 | No flags |
| `FLAG_BOOLEAN` | 1 | Boolean operators `AND`/`OR`/`NOT` |
| `FLAG_PHRASE` | 2 | Phrase search in quotes |
| `FLAG_LOVEHATE` | 4 | `+` and `-` operators |
| `FLAG_BOOLEAN_ANY_CASE` | 8 | Case-insensitive boolean operators |
| `FLAG_WILDCARD` | 16 | Wildcard `*` |
| `FLAG_PURE_NOT` | 32 | `NOT` without `AND` |
| `FLAG_PARTIAL` | 64 | Partial match (for autocomplete) |
| `FLAG_SPELLING_CORRECTION` | 128 | Spelling correction |
| `FLAG_SYNONYM` | 256 | Synonyms |
| `FLAG_AUTO_SYNONYMS` | 512 | Automatic synonyms |
| `FLAG_AUTO_MULTIWORD_SYNONYMS` | 1024 | Multi-word synonyms |
| `FLAG_CJK_NGRAM` / `FLAG_NGRAMS` | 2048 | CJK N-grams |
| `FLAG_ACCUMULATE` | 4096 | Accumulation (≥ 1.4.18) |
| `FLAG_NO_POSITIONS` | 8192 | No term positions (≥ 1.4.23) |
| `FLAG_STEMMING` | 262144 | Explicit stemming during search |

### Stemming Strategies (TermGenerator / QueryParser)

| Constant | Value | Description |
|----------|-------|-------------|
| `STEM_NONE` | 0 | No stemming |
| `STEM_SOME` | 1 | Stem lowercase words (Latin only) |
| `STEM_ALL` | 2 | Stem all words (**recommended for Cyrillic**) |
| `STEM_ALL_Z` | 3 | Stemming with Z-prefix |
| `STEM_SOME_FULL_POS` | 4 | `STEM_SOME` with full positions (≥ 1.4.22) |

### DocID Order in Results

| Constant | Value | Description |
|----------|-------|-------------|
| `DOCID_ORDER_ASCENDING` | 0 | Ascending |
| `DOCID_ORDER_DESCENDING` | 1 | Descending |
| `DOCID_ORDER_DONT_CARE` | 2 | Arbitrary order |

### ESet Flags

| Constant | Value | Description |
|----------|-------|-------------|
| `ESET_INCLUDE_QUERY_TERMS` | 1 | Include original query terms |
| `ESET_USE_EXACT_TERMFREQ` | 2 | Exact term frequencies |

### Compactor Flags

| Constant | Value | Description |
|----------|-------|-------------|
| `COMPACT_NO_RENUMBER` | 1 | Do not renumber docIds |
| `COMPACT_MULTIPASS` | 2 | Multi-pass compaction |
| `COMPACT_SINGLE_FILE` | 4 | Single file (Glass, ≥ 1.4.x) |

### TermGenerator Flags

| Constant | Value | Description |
|----------|-------|-------------|
| `TERMGEN_SPELLING` | 128 | Add words to spelling database |
| `TERMGEN_SYNONYM` | 256 | Add synonyms |
| `TERMGEN_NGRAMS` | 2048 | CJK N-grams |

---

## Error Hierarchy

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

**Error object methods:**
```nim
proc getMsg*(e: XapianError): cstring          # Message text
proc getType*(e: XapianError): cstring         # Error type
proc getContext*(e: XapianError): cstring      # Context
proc getDescription*(e: XapianError): cstring  # Full description
proc getErrorString*(e: XapianError): cstring  # System errno message
proc getErrno*(e: XapianError): cint           # errno code
```
> These types are C++ objects. They cannot be caught via Nim `except`. Use the C++ bridge from `docsWorker.nim` (`raiseIfXapianError`).

---

## Version

```nim
proc xapianVersionString*(): cstring   # "1.4.30"
proc xapianMajorVersion*(): cint       # 1
proc xapianMinorVersion*(): cint       # 4
proc xapianRevision*(): cint           # 30
```

---

## Numeric Encoding

For storing numbers in value slots with correct lexicographical ordering:

```nim
proc sortableSerialise*(value: cdouble): cstring
  ## Encodes double → string. Result is valid only in the current expression.

proc sortableUnserialise*(serialised: cstring): cdouble
  ## Decodes string → double.
```

---

## Database (Read-Only)

### Constructors
```nim
proc newDatabase*(): XapianDatabase
proc newDatabase*(path: cstring): XapianDatabase
proc newDatabase*(path: cstring, flags: cint): XapianDatabase
```

### Statistics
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

### Document & Metadata Access
```nim
proc getDocument*(db: XapianDatabase, docid: XapianDocId): XapianDocument
proc getSpellingSuggestion*(db: XapianDatabase, word: cstring): cstring
proc getMetadata*(db: XapianDatabase, key: cstring): cstring
proc getUUID*(db: XapianDatabase): cstring
proc getDescription*(db: XapianDatabase): cstring
proc hasPositions*(db: XapianDatabase): bool
```

### Connection Management
```nim
proc addDatabase*(db: var XapianDatabase, other: XapianDatabase)
proc keepAlive*(db: XapianDatabase)
proc reopen*(db: var XapianDatabase): bool
proc close*(db: var XapianDatabase)
```

### Database Iterators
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

## WritableDatabase

### Constructors
```nim
proc newWritableDatabase*(): XapianWritableDatabase
proc newWritableDatabase*(path: cstring, flags: cint): XapianWritableDatabase
proc newInMemoryDatabase*(): XapianWritableDatabase  # Xapian::DB_BACKEND_INMEMORY
```

### Documents
```nim
proc addDocument*(db: var XapianWritableDatabase, doc: XapianDocument): XapianDocId
proc deleteDocument*(db: var XapianWritableDatabase, docid: XapianDocId)
proc deleteDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring)
proc replaceDocument*(db: var XapianWritableDatabase, docid: XapianDocId, doc: XapianDocument)
proc replaceDocument*(db: var XapianWritableDatabase, uniqueTerm: cstring,
                      doc: XapianDocument): XapianDocId
```
> `replaceDocument` by `uniqueTerm` requires an ASCII-compatible term (≤ 245 bytes). Do not pass Cyrillic paths directly — use a hash.

### Transactions & Commit
```nim
proc commit*(db: var XapianWritableDatabase)
proc cancel*(db: var XapianWritableDatabase)
proc beginTransaction*(db: var XapianWritableDatabase, flushed: bool = true)
proc commitTransaction*(db: var XapianWritableDatabase)
proc cancelTransaction*(db: var XapianWritableDatabase)
```

### Spelling & Synonyms
```nim
proc addSpelling*(db: var XapianWritableDatabase, word: cstring, freqinc: XapianTermCount = 1)
proc removeSpelling*(db: var XapianWritableDatabase, word: cstring, freqdec: XapianTermCount = 1)
proc addSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
proc removeSynonym*(db: var XapianWritableDatabase, term: cstring, synonym: cstring)
proc clearSynonyms*(db: var XapianWritableDatabase, term: cstring)
```

### Metadata & Utilities
```nim
proc setMetadata*(db: var XapianWritableDatabase, key: cstring, value: cstring)
proc compact*(db: XapianWritableDatabase, output: cstring, flags: cint = 0)
proc reopen*(db: var XapianWritableDatabase): bool
proc close*(db: var XapianWritableDatabase)
proc getDescription*(db: XapianWritableDatabase): cstring
```

### Read Methods (Inherited from Database)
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
> The `getDoccount(db: XapianWritableDatabase)` counter is cached and updates only after `commit`. For an accurate value immediately after deletion, open a separate read-only `XapianDatabase`.

---

## Document

```nim
proc newDocument*(): XapianDocument
```

### Data & Value Slots
```nim
proc getData*(doc: XapianDocument): cstring
  ## thread_local buffer — result is valid until the next getData call.
proc setData*(doc: var XapianDocument, data: cstring)

proc getValue*(doc: XapianDocument, slot: XapianSlot): cstring
  ## thread_local buffer — one call at a time.
proc addValue*(doc: var XapianDocument, slot: XapianSlot, value: cstring)
proc removeValue*(doc: var XapianDocument, slot: XapianSlot)
proc clearValues*(doc: var XapianDocument)
```

### Terms
```nim
proc addTerm*(doc: var XapianDocument, tname: cstring, wdfinc: XapianTermCount = 1)
proc addPosting*(doc: var XapianDocument, tname: cstring, tpos: XapianPos,
                 wdfinc: XapianTermCount = 1)
proc addBooleanTerm*(doc: var XapianDocument, term: cstring)
  ## Term does not affect weighting. Length ≤ 245 bytes, ASCII-compatible only.
proc removeTerm*(doc: var XapianDocument, tname: cstring)
proc removePosting*(doc: var XapianDocument, tname: cstring, tpos: XapianPos,
                    wdfdec: XapianTermCount = 1)
proc removePostings*(doc: var XapianDocument, tname: cstring,
                     termPosFirst, termPosLast: XapianPos,
                     wdfdec: XapianTermCount = 1): XapianTermCount
proc clearTerms*(doc: var XapianDocument)
proc termlistCount*(doc: XapianDocument): XapianTermCount
```

### Document Iterators
```nim
proc termlistBegin*(doc: XapianDocument): XapianTermIterator
proc termlistEnd*(doc: XapianDocument): XapianTermIterator
proc valuesBegin*(doc: XapianDocument): XapianValueIterator
proc valuesEnd*(doc: XapianDocument): XapianValueIterator
```

### Miscellaneous
```nim
proc getDocId*(doc: XapianDocument): XapianDocId
proc getDescription*(doc: XapianDocument): cstring
proc serialise*(doc: XapianDocument): cstring
proc unserialiseDocument*(serialised: cstring): XapianDocument
```

---

## Stem (Stemmer)

```nim
proc newStem*(): XapianStem                   # No-op stemmer
proc newStem*(language: cstring): XapianStem  # "russian", "english", etc.

proc stemWord*(s: XapianStem, word: cstring): cstring
  ## Stems a word. Result in thread_local buffer.

proc getDescription*(s: XapianStem): cstring
proc isNoop*(s: XapianStem): bool

proc getAvailableLanguages*(): cstring
  ## Space-separated list of languages (thread_local buffer).
```
**Available languages:** `arabic armenian basque catalan danish dutch earlyenglish english finnish french german german2 hungarian indonesian irish italian kraaij_pohlmann lithuanian lovins nepali norwegian porter portuguese romanian russian spanish swedish tamil turkish`

---

## SimpleStopper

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
  ## Use STEM_ALL for Cyrillic.
proc setStopper*(tg: var XapianTermGenerator, stop: ptr XapianStopper)
proc setStopperCaseSensitivity*(tg: var XapianTermGenerator, b: bool)
proc setMaxWordLength*(tg: var XapianTermGenerator, maxLen: cuint)
proc setFlags*(tg: var XapianTermGenerator, toggle: cint, mask: cint = 0)

proc indexText*(tg: var XapianTermGenerator, text: cstring,
                wdfinc: XapianTermCount = 1, prefix: cstring = "")
  ## Indexes text with positions. May throw Xapian::Error — use
  ## indexTextSafe from docsWorker.nim.
proc indexTextWithoutPositions*(tg: var XapianTermGenerator, text: cstring,
                                 wdfinc: XapianTermCount = 1, prefix: cstring = "")
proc increaseTermpos*(tg: var XapianTermGenerator, delta: XapianPos = 100)
proc getTermpos*(tg: XapianTermGenerator): XapianPos
proc setTermpos*(tg: var XapianTermGenerator, termpos: XapianPos)
proc getDescription*(tg: XapianTermGenerator): cstring
```

---

## Query

### Constructors
```nim
proc newQuery*(): XapianQuery                     # Empty query (MatchNothing)
proc newQuery*(tname: cstring): XapianQuery       # Single term query
proc newQuery*(tname: cstring, wqf: XapianTermCount, pos: XapianPos): XapianQuery
proc newQuery*(op: cint, left, right: XapianQuery): XapianQuery
proc newQuery*(op: cint, left, right: XapianQuery, window: XapianTermCount): XapianQuery
proc newQueryScaleWeight*(factor: cdouble, q: XapianQuery): XapianQuery

proc newQueryValueRange*(slot: XapianSlot, lo, hi: cstring): XapianQuery
  ## Documents with slot value in range [lo, hi].
proc newQueryValueGe*(slot: XapianSlot, value: cstring): XapianQuery
  ## Slot value ≥ value.
proc newQueryValueLe*(slot: XapianSlot, value: cstring): XapianQuery
  ## Slot value ≤ value.

proc queryMatchAll*(): XapianQuery      # All documents
proc queryMatchNothing*(): XapianQuery  # No documents
```

### Query Operators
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

### Inspection & Serialization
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
  ## Weighted field: title:foo → S-term
proc addBooleanPrefix*(qp: var XapianQueryParser, field: cstring, prefix: cstring)
  ## Boolean field: path:foo → P-term (no weight impact)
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
  ## Corrected query string after FLAG_SPELLING_CORRECTION.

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
```

### Query Setup
```nim
proc setQuery*(e: var XapianEnquire, query: XapianQuery)
proc setQuery*(e: var XapianEnquire, query: XapianQuery, qlen: XapianTermCount)
proc getQuery*(e: XapianEnquire): XapianQuery
```

### Weighting Schemes
```nim
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25Weight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBM25PlusWeight)
proc setWeightingScheme*(e: var XapianEnquire, w: XapianBoolWeight)
  ## Required for queryMatchAll() — BM25 gives weight 0 to all documents without terms.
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

### Sorting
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

### Retrieving Results
```nim
proc getMSet*(e: var XapianEnquire, first, maxitems: XapianDbCount): XapianMSet
proc getMSet*(e: var XapianEnquire, first, maxitems, checkatleast: XapianDbCount): XapianMSet
  ## checkatleast — minimum documents to check. For queryMatchAll, pass total.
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

## MSet (Search Results)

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
proc getDocId*(it: XapianMSetIterator): XapianDocId  # Dereference: *it
proc getDescription*(it: XapianMSetIterator): cstring
proc inc*(it: var XapianMSetIterator)
proc dec*(it: var XapianMSetIterator)
proc `==`*(a, b: XapianMSetIterator): bool
proc `!=`*(a, b: XapianMSetIterator): bool
```

---

## RSet (Relevant Document Set)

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

## ESet & ESetIterator (Query Expansion)

```nim
proc size*(e: XapianESet): cint
proc empty*(e: XapianESet): bool
proc getESetUpperBound*(e: XapianESet): XapianWeightVal
proc esetBegin*(e: XapianESet): XapianESetIterator
proc esetEnd*(e: XapianESet): XapianESetIterator
proc getDescription*(e: XapianESet): cstring

proc getTerm*(it: XapianESetIterator): cstring
  ## thread_local buffer. FIX: (*it).c_str() previously returned a dangling pointer.
proc getWeight*(it: XapianESetIterator): XapianWeightVal
proc inc*(it: var XapianESetIterator)
proc dec*(it: var XapianESetIterator)
proc `==`*(a, b: XapianESetIterator): bool
proc `!=`*(a, b: XapianESetIterator): bool
```

---

## Iterators

### TermIterator
```nim
proc getTerm*(it: XapianTermIterator): cstring
  ## thread_local buffer. FIX: (*it).c_str() previously returned a dangling pointer.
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

### PostingIterator
```nim
proc getDocId*(it: XapianPostingIterator): XapianDocId   # Dereference: *it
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

### ValueIterator
```nim
proc getSlot*(it: XapianValueIterator): XapianSlot
proc getValue*(it: XapianValueIterator): cstring   # Dereference: *it
proc getDocid*(it: XapianValueIterator): XapianDocId
proc skipTo*(it: var XapianValueIterator, docid: XapianDocId)
proc checkDocid*(it: var XapianValueIterator, docid: XapianDocId): bool
proc getDescription*(it: XapianValueIterator): cstring
proc inc*(it: var XapianValueIterator)
proc dec*(it: var XapianValueIterator)
proc `==`*(a, b: XapianValueIterator): bool
proc `!=`*(a, b: XapianValueIterator): bool
```

### PositionIterator
```nim
proc getPosition*(it: XapianPositionIterator): XapianPos  # Dereference: *it
proc skipTo*(it: var XapianPositionIterator, pos: XapianPos)
proc getDescription*(it: XapianPositionIterator): cstring
proc inc*(it: var XapianPositionIterator)
proc dec*(it: var XapianPositionIterator)
proc `==`*(a, b: XapianPositionIterator): bool
proc `!=`*(a, b: XapianPositionIterator): bool
```

---

## Weighting Schemes — Constructors

| Scheme | Constructors | Description |
|--------|--------------|-------------|
| `XapianBM25Weight` | `newBM25Weight()`, `newBM25Weight(k1,k2,k3,b,minNormLen)` | BM25 (default) |
| `XapianBM25PlusWeight` | `newBM25PlusWeight()`, `newBM25PlusWeight(k1,k2,k3,b,minNormLen,delta)` | BM25+ for long documents |
| `XapianBoolWeight` | `newBoolWeight()` | All matched docs = weight 1 |
| `XapianTradWeight` | `newTradWeight(k=1.0)` | Traditional Okapi |
| `XapianCoordWeight` | `newCoordWeight()` | Count of matched terms |
| `XapianTfIdfWeight` | `newTfIdfWeight()`, `newTfIdfWeight(normalizations)` | TF-IDF |
| `XapianLMWeight` | `newLMWeight()` | Language Model |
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

## Value Range Processors

```nim
# String ranges
proc newStringValueRangeProcessor*(slot: XapianSlot): XapianStringValueRangeProcessor
proc newStringValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                    prefix: bool = true): XapianStringValueRangeProcessor
# Date ranges
proc newDateValueRangeProcessor*(slot: XapianSlot): XapianDateValueRangeProcessor
proc newDateValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                  prefix: bool = true): XapianDateValueRangeProcessor
# Numeric ranges (old API)
proc newNumberValueRangeProcessor*(slot: XapianSlot): XapianNumberValueRangeProcessor
proc newNumberValueRangeProcessor*(slot: XapianSlot, str: cstring,
                                    prefix: bool = true): XapianNumberValueRangeProcessor
# New Range API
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

## Important Notes

### `thread_local` Buffers
The following functions use a `thread_local std::string` to store the returned string. The pointer is valid until the next call to the same function in the same thread:
`getData(doc)`, `getValue(doc, slot)`, `stemWord(s, word)`, `getAvailableLanguages()`  
`getTerm(it: XapianESetIterator)`, `getTerm(it: XapianTermIterator)`  
**Always** convert to a Nim `string` using `$` immediately after calling.

### Term Limits
Boolean terms (including unique terms for `replaceDocument`) must be ASCII-compatible and not exceed 245 bytes. Cyrillic paths violate both conditions — use a hash or another ASCII identifier.

### Relation to `docsWorker.nim`
`libXapian.nim` provides **only the FFI layer**. The exception bridge (`raiseIfXapianError`), safe wrappers (`indexTextSafe`, `replaceDocumentSafe`), and the high-level API are located in `docsWorker.nim`.
