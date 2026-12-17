# docsWorker.nim — Complete Reference

> A high-level indexing and full-text search API on top of `libXapian.nim` (Xapian 2.x).
> This description was compiled from the module's source code (≈ 2130 lines) and covers all exported
> symbols (`*`), as well as the internal procedures without which the behavior of the API cannot be explained.
> All examples follow the adopted rules: prefix calls (`len(A)`, `close(w)`), the dot only
> for fields, `echo "text"` without parentheses, declaration groups as a block, imports on a single line.

---

## Table of Contents

1. Purpose and architecture
2. Installation and compilation
3. Quick start
4. Index data model (slots, prefixes, hash, stored data)
5. Types and parameters (`IndexOptions`, `SearchResult`, modes and schemes)
6. Error handling
7. Worker lifecycle, data visibility, multiprocessing
8. File layer: scanning, filters, decoding, text extraction
9. Indexing and index maintenance
10. Query construction and syntax
11. Running a search
12. Specialized searches (fields, path, date, size, combined)
13. Access to documents, terms, suggestions, query expansion
14. Geospatial search
15. Snippets, highlighting, string truncation
16. Formatting and exporting results
17. Client-side aggregation, sorting and pagination
18. Utilities and database information
19. Recipes
20. Summary table of edge cases
21. Observations on the code (for the maintainer)
22. Alphabetical API index

---

## 1. Purpose and Architecture

`docsWorker.nim` hides the low-level FFI layer `libXapian.nim` behind two objects:

| Object         | Role                                   | Database access                   |
|----------------|----------------------------------------|-----------------------------------|
| `IndexWorker`  | indexing, deletion, maintenance; plus searching committed data | `WritableDatabase` (one writer per database) |
| `SearchWorker` | searching and reading documents only   | `Database` (there can be many readers) |

### 1.1. Layers

```
┌───────────────────────────────────────────────────────────────┐
│ Your code                                                     │
├───────────────────────────────────────────────────────────────┤
│ docsWorker.nim                                                │
│   files ─► decoding ─► text extraction ─► DocMeta             │
│   DocMeta ─► buildDocument ─► replaceDocument (by H term)     │
│   query string ─► buildXapianQuery (mode) ─► Enquire          │
│   MSet ─► collectResults ─► SearchResult/SearchStats          │
│   results ─► snippets / formatting / export                   │
├───────────────────────────────────────────────────────────────┤
│ libXapian.nim  (imported C++ types Xapian::*)                 │
├───────────────────────────────────────────────────────────────┤
│ libxapian (C++17, Xapian >= 2.0)                              │
└───────────────────────────────────────────────────────────────┘
```

### 1.2. Single-file indexing pipeline (`indexFile`)

1. `shouldSkip` — filtering out by name (hidden file) and size (`minFileSize`/`maxFileSize`).
2. `fileExists` — the file must exist.
3. `getFileDocMeta` — path, extension, title (file name without extension), path hash, mtime, size.
4. `extractText` → `decodeText` (BOM, UTF-16, windows-1251) → for `.html/.htm/.xml/.xhtml` — `stripMarkup`, for `.json` — collecting strings.
5. Content shorter than 2 bytes — the file is rejected.
6. `buildDocument` — values (slots), boolean terms, text terms (`TermGenerator`), storing the text.
7. `replaceDocument(H + pathHash)` — inserting or replacing the document with the same path hash.
8. The commit (`commit`) is **not** performed in `indexFile`, but at the level of the calling function (`indexDirectory` etc.) or by you via `commitIndex`.

### 1.3. Search pipeline

1. The mode (`SearchMode`) determines how the string is turned into a `XapianQuery`.
2. `Enquire` receives the query, the weighting scheme and the sort order.
3. `getMSet(first, maxItems, checkAtLeast)` returns a window of results.
4. `collectResults` reads the document's slots and data, builds a snippet and, if needed, the matched terms.
5. A pair `(seq[SearchResult], SearchStats)` is returned.

---

## 2. Installation and Compilation

### 2.1. Requirements

* Nim (tested with 2.2.x), **C++** backend: `nim cpp`.
* Xapian headers and library **version 2.0 or later** (the module contains `static_assert(XAPIAN_AT_LEAST(2, 0, 0))`; on Fedora — the `xapian-core-devel` package, the name may differ in other distributions).
* A C++17 compiler: the `-std=c++17` and `-lxapian` flags are added automatically by the `{.passC.}` / `{.passL.}` directives in `libXapian.nim`.
* The files `libXapian.nim` and `docsWorker.nim` are located side by side (or on the module search path).

### 2.2. Build command

```bash
nim cpp -d:release main.nim
```

### 2.3. What to import

`docsWorker` **does not re-export** `libXapian`. To work only through the high-level functions, this is enough:

```nim
import docsWorker
```

If you need Xapian types (`XapianQuery`, `XapianDocId`, `XapianSlot`, `XapianDocument`, `XapianLatLongDistanceKeyMaker`) — for example, for `searchQuery`, `parseQueryString`, `andQuery`, `addGeoValue` — import both libraries:

```nim
import libXapian, docsWorker
```

> Some names (`close`, `getDocument`, `deleteDocument`, `search`, `truncate`, `getMetadata`, `stemWord`) are overloaded both in `libXapian` and in `docsWorker`; Nim distinguishes them by argument types. There will be no conflicts as long as the argument types are distinguishable.

---

## 3. Quick Start

### 3.1. Indexing a directory and searching

```nim
import docsWorker

const
  IndexDir = "/var/lib/myindex"      # Xapian database directory
  DocsDir  = "/home/maria/docs"      # what we index

# Create (or open) the database for writing.
let idx = newIndexWorker(IndexDir)
defer: close(idx)                    # close commits and closes the database

# Index all suitable files recursively; the function commits at the end.
let indexed = indexDirectory(idx, DocsDir)
echo "Files indexed: " & $indexed

# Open the database for reading and search.
let sw = newSearchWorker(IndexDir)
defer: close(sw)

let (results, stats) = search(sw, "охрана труда на стройплощадке")
displayResults(results, stats)
```

A note on module-level `defer`: it runs when the program terminates, in reverse order of registration. For long-running processes, close the workers explicitly.

### 3.2. In-memory database (tests)

```nim
import docsWorker

let mem = newInMemoryWorker()
indexDocument(mem, "note://1", "Кошки и собаки — домашние животные", title = "Животные")
indexDocument(mem, "note://2", "Стройплощадка: правила охраны труда", title = "ОТ")

# For an in-memory database, search via IndexWorker reads the same database (no commit needed).
let (res, _) = search(mem, "собаки")
for r in res:
  echo r.path & "  " & $r.percent & "%"
# → note://1  (the percentage depends on the corpus)
```

### 3.3. Search filtered by extension and dates

```nim
let (res, stats) = searchCombined(sw, "протокол совещания",
                                  ext = "txt",           # ".TXT" and "txt" are also accepted; see section 12.4
                                  dateAfter = "2026-01",
                                  dateBefore = "2026-12-31")
```

---

## 4. Index Data Model

Each indexed object (a file or an arbitrary “uri + text” pair) corresponds to one Xapian document with the following parts.

### 4.1. Value slots

| Constant      | # | Contents                                      | Format                                      | Used for                                  |
|---------------|---|-----------------------------------------------|---------------------------------------------|-------------------------------------------|
| `SLOT_PATH`   | 0 | path or URI                                   | string as is                                | `smAlpha*` sorting, `searchByPath`, `getIndexedPaths`, reading a result |
| `SLOT_MTIME`  | 1 | modification time                             | `yyyyMMddHHmmss`, **local time**            | sorting by date, date ranges, incremental check |
| `SLOT_SIZE`   | 2 | size                                          | `sortableSerialise(double)` (binary string) | sorting by size, size ranges              |
| `SLOT_TITLE`  | 3 | title                                         | string                                      | output                                    |
| `SLOT_LANG`   | 4 | language label                                | string (by default — the worker's `stemLang`) | output                                  |
| `SLOT_TYPE`   | 5 | lowercase extension, with the dot             | string (`.txt`)                             | output                                    |
| `SLOT_GEO`    | 6 | point coordinates                             | serialized `LatLongCoords` (binary)         | `searchByGeo`                             |

Specifics:

* **Size** for files is the size on disk (`getFileInfo(...).size`); for `indexDocument` it is the length of `content` in bytes. For the same path, the values from these two sources differ if a different version is on disk.
* **Time** for `indexFile` is the file's mtime; for `indexDocument` it is the moment of the call (`now()`).
* Xapian does not store empty values: if, for example, a document has an empty extension (path `README`), the `SLOT_TYPE` slot is absent. For `getIndexedPaths` this means that a document with an empty path **will not get** into the list.
* The comment in the module header does not list the `SLOT_GEO` slot, but the constant is defined (`6`).
* Xapian compares values byte by byte: sorting by `SLOT_PATH` follows the order of UTF-8 bytes, not a language's alphabet (uppercase before lowercase, Cyrillic after Latin).

### 4.2. Term prefixes

| Constant        | Prefix  | What it stores                     | Indexed?       | Query                     |
|-----------------|---------|------------------------------------|----------------|---------------------------|
| `PREFIX_PATH`   | `P`     | the whole path (boolean term)      | yes, if `1 + path length ≤ 240` bytes | `path:`  |
| `PREFIX_EXT`    | `E`     | extension with the dot (`E.txt`)   | yes            | `ext:`, `type:`           |
| `PREFIX_LANG`   | `L`     | language label                     | yes            | `lang:`                   |
| `PREFIX_TYPE`   | `T`     | —                                  | **no** (reserved) | `type:` is a synonym of `ext:` |
| `PREFIX_HASH`   | `H`     | `pathHash(path)`, 16 hex characters | yes (unique document key) | internal      |
| `PREFIX_TITLE`  | `S`     | title words (per Omega: Subject)   | yes            | `title:`                  |

Words without a prefix are **word stems** (the result of `STEM_ALL` stemming, without the `Z` prefix), in lowercase.

Example of the terms of a document added by the call
`indexDocument(w, "/a/b.txt", "Кошки и собаки", title = "Заметка")`:

```
H<16 hex characters>   — unique key
E.txt                  — extension
Lrussian               — language
P/a/b.txt              — path
Sзаметк                — title with the S prefix
заметк                 — title without a prefix
кошк, и, собак         — content words (stems; stop words are not removed)
```

(The exact form of the stems is determined by the Snowball stemmer for the chosen language.)

### 4.3. Document identity: `hash64` and `pathHash`

```nim
proc hash64*(text: string): uint64      # FNV-1a, 64 bits, over the bytes of the string
proc pathHash*(path: string): string    # 16 hex characters (uppercase)
```

* A document is uniquely identified by the term `"H" & pathHash(path)`. This is exactly what `replaceDocument`, `deleteDocument`, `findDocIdByPath`, `getDocumentByPath` work with.
* The hash is stable across runs, platforms and Nim versions (unlike `hash()` from `std/hashes`).
* The collision probability with a million documents is on the order of 3·10⁻⁸ (see the comment in the source).

Example values:

| `path`                    | `pathHash(path)`   |
|---------------------------|--------------------|
| `/home/maria/docs/a.txt`  | `F01BA8C8C4517CB4` |
| `a.txt`                   | `7ED582B5571BBD5A` |
| `./a.txt`                 | `82CDA0E669DE44C7` |
| `/data/отчёт.md`          | `6D398A157BBAEA76` |
| `` (empty string)         | `CBF29CE484222325` |

**Consequence — the path is not normalized.** `a.txt`, `./a.txt` and `/home/maria/docs/a.txt` are three different documents, even if the file is one and the same. Practical rule: always pass **absolute** paths to indexing (`absolutePath(...)` / `expandFilename(...)`) and directory roots written the same way. A difference in letter case in paths also yields different documents.

### 4.4. Stored document data

`setData` receives at most **65,535 bytes** of extracted (already decoded and stripped of markup) text, cut at a UTF-8 character boundary (`cutAtRuneBoundary`). It is this text that:

* is returned by `getDocument`, `getDocumentByPath`, `getDocumentData` (in the `snippet` field);
* is used by the manual and native snippets.

The index is built from the **full** text, not from the saved fragment. Therefore a word from the “tail” of a file (beyond 64 KiB) will find the document, but the snippet will not be able to show the context — it will start from the beginning of the saved text.

### 4.5. What is indexed and how

| Part                | Weight (`wdf_inc`) | Prefix | Positions                     |
|---------------------|--------------------|--------|-------------------------------|
| title               | 10                 | `S`    | yes (if `indexPositions`)     |
| title               | 2                  | —      | yes                           |
| content             | 1                  | —      | yes                           |

* A position gap `increaseTermpos(100)` is made between the title and the content: a phrase cannot “spill over” from the title into the body.
* If `indexPositions = false`, `indexTextWithoutPositions` is used: the index is smaller, but `smPhrase`, `smNear`, quoted phrases in `smBoolean` and the native snippet **do not work**.
* The title for files is the file name without the extension (`отчёт.2026.docx` → `отчёт.2026`), for `indexDocument` — the `title` parameter or, if it is empty, the name from the path.
* Stemming: `STEM_ALL`. The index stores stems **without** the `Z` prefix; queries are also built from stems. Changing the stemmer language requires a **full reindex**.

### 4.6. Limits

| Limit                               | Value             | Source                                     |
|-------------------------------------|-------------------|--------------------------------------------|
| term length in Xapian               | 245 bytes         | Xapian                                     |
| `P` term length                     | ≤ 240 bytes (with prefix) | `MAX_TERM_BYTES`                   |
| stored text                         | 65,535 bytes      | `buildDocument`                            |
| `H` term length                     | 17 bytes          | `1 + HASH_HEX_LEN`                         |
| `smNear` window width (minimum)     | 10 positions      | `NEAR_MIN_WINDOW`                          |

A path longer than 240 bytes is indexed normally (stored in `SLOT_PATH`, identified by `H`), but **is not found** by a `path:` query — use `searchByPath` (section 12.2).

---

## 5. Types and Parameters

### 5.1. `SearchMode` — how the query string is interpreted

| Value        | How the query is built                                                               | Operators/syntax    | Requires positions |
|--------------|--------------------------------------------------------------------------------------|---------------------|--------------------|
| `smExact`    | the words of the text are parsed by the same `TermGenerator` as documents; joined with `AND` | none (punctuation is ignored) | no |
| `smPhrase`   | the same stems, `OP_PHRASE`, window = number of words: words **consecutive, in the given order** | none     | **yes** |
| `smBoolean`  | `QueryParser` with flags `BOOLEAN, BOOLEAN_ANY_CASE, LOVEHATE, PHRASE, WILDCARD`     | `AND OR NOT XOR NEAR ADJ`, `+ -`, `"phrase"`, `word*`, fields `title: path: ext: type: lang:`, parentheses | for phrases — yes |
| `smFuzzy`    | `QueryParser` with flags `PARTIAL, WILDCARD, SPELLING_CORRECTION`                    | `word*`; the last word is treated as a prefix | no |
| `smNear`     | the same stems, `OP_NEAR`, window `max(10, number of words + 5)`: words **close together, order irrelevant** | none | **yes** |

Details and edge cases — section 10.

### 5.2. `SortMode`

| Value            | Implementation in `searchQuery`                              | Order                                     |
|------------------|--------------------------------------------------------------|-------------------------------------------|
| `smRelevance`    | `setDocidOrder(DONT_CARE)`                                   | by descending weight                      |
| `smDateAsc`      | `setSortByValueThenRelevance(SLOT_MTIME, false)`             | old → new, ties broken by weight          |
| `smDateDesc`     | same, `true`                                                 | new → old                                 |
| `smSizeAsc`      | by `SLOT_SIZE`, `false`                                      | small → large                             |
| `smSizeDesc`     | by `SLOT_SIZE`, `true`                                       | large → small                             |
| `smAlphaAsc`     | `setSort(SLOT_PATH, false)`                                  | path A → Z (byte order)                   |
| `smAlphaDesc`    | `setSort(SLOT_PATH, true)`                                   | path Z → A                                |
| `smGeoProximity` | `setSortByKey(geoKeyMaker, false)` if `geoKeyMaker != nil`; otherwise — like `smRelevance` | by increasing distance |

Edge cases:

* `search(...)` (both overloads) does not pass `geoKeyMaker`, so `smGeoProximity` there **silently** behaves like `smRelevance`. To sort by distance, use `searchByGeo`.
* Documents whose sort slot is empty are considered the smallest.
* `SortMode` in `search` affects the order **across the whole result set** (Xapian sorts before selecting the window); `sortResults` from section 17 reorders only the window already obtained.

### 5.3. `OutputFormat`

`ofTable`, `ofJson`, `ofCsv`, `ofHtml`, `ofMarkdown`, `ofPlain` — see section 16.

### 5.4. `WeightScheme`

| Value            | Scheme                        | Notes |
|------------------|-------------------------------|-------|
| `wsBM25`         | BM25                          | default, recommended |
| `wsBM25Plus`     | BM25+                         | according to the comment — better for long documents |
| `wsTfIdf`        | TF-IDF                        | |
| `wsBool`         | boolean (weight 0)            | `score` is meaningless, `smRelevance` does not order; do not use `filterByScore` |
| `wsTrad`         | traditional Okapi             | |
| `wsDLH`, `wsDPH` | DLH, DPH (DFR, parameter-free)| |
| `wsCoord`        | coordination matching         | weight = number of matched terms |
| `wsDice`         | Dice coefficient              | |
| `wsInL2`, `wsPL2`| DFR schemes                   | |
| `wsLMDirichlet`  | language model, Dirichlet smoothing | |

The scheme is taken from the worker's `opts.weightScheme`, **but** it is not applied everywhere (see 21.3): `search`, `searchWithExpansion`, `searchByGeo` take it into account; the specialized `searchBy*` and `searchCombined` always work with `wsBM25`.

### 5.5. `IndexOptions`

| Field              | Type          | Default      | Purpose and edge cases |
|--------------------|---------------|--------------|------------------------|
| `stemLang`         | `string`      | `"russian"`  | stemmer language; `""` or `"none"` — no stemming; unknown language → `XapianCppError`. Applied **when** the worker is **created**: changing the field later does not change the stemmer. Also serves as the default `lang` label of documents |
| `maxResults`       | `int`         | `50`         | size of the result window if `limit ≤ 0` |
| `chunkSize`        | `int`         | `65_536`     | **not used** in the current implementation (reserved) |
| `ignoreHidden`     | `bool`        | `true`       | skip files and directories whose names start with `.`; not applied to the traversal root |
| `followSymlinks`   | `bool`        | `false`      | follow symbolic links to files and directories |
| `extensions`       | `seq[string]` | see below    | whitelist of extensions for directories; an empty list — **any** files, including those without an extension |
| `ignoreDirs`       | `seq[string]` | see below    | names of directories skipped entirely (exact match, case-sensitive, at any depth) |
| `minFileSize`      | `int64`       | `1`          | lower size bound; the value `0` disables the check (`indexFile` will reject empty files anyway) |
| `maxFileSize`      | `int64`       | `0`          | upper bound; `0` — no limit |
| `weightScheme`     | `WeightScheme`| `wsBM25`     | see 5.4 |
| `indexPositions`   | `bool`        | `true`       | store term positions; without them there are no phrases, `NEAR` or native snippets |
| `useNativeSnippet` | `bool`        | `false`      | use `MSet::snippet()` (HTML with inserted `<b>`) |
| `snippetLength`    | `int`         | `300`        | native snippet length **in bytes**; the manual snippet is always 200 characters |
| `fallbackCp1251`   | `bool`        | `true`       | treat a file with invalid UTF-8 as text in windows-1251 |

Default extensions (`extensions`):

```
txt md rst org html htm xml json yaml yml toml csv tsv
nim py js ts go rs c cpp h hpp java kt cs rb php swift lua
sh bash zsh fish sql r
```

Default directories (`ignoreDirs`):

```
.git .hg .svn node_modules .venv venv __pycache__ .idea .vscode build dist _build
```

Configuration example (fields are modified like those of an ordinary object):

```nim
var opts = defaultIndexOptions()
opts.stemLang = "english"
opts.extensions = @["md", "txt"]
opts.maxFileSize = 5_000_000          # skip files > ~5 MB
opts.followSymlinks = true
let idx = newIndexWorker("/var/lib/en-index", opts)
```

Changing the options of an already created worker (`ref object`) is acceptable for “lightweight” fields that are read on every call:

```nim
sw.opts.useNativeSnippet = true       # enable native snippets
sw.opts.weightScheme = wsBM25Plus     # change the weighting scheme (for functions that take it into account)
sw.opts.maxResults = 20
```

The fields `stemLang` and `indexPositions` must not be changed after the worker has been created and indexing has been done (index consistency would be broken, see 7.5).

### 5.6. `SearchResult`

| Field           | Filled in              | Description |
|-----------------|------------------------|-------------|
| `docId`         | always                 | document number in the database; **unstable** after `compactIndex` without `noRenumber` — store the path, not the `docId` |
| `path`          | always                 | value of `SLOT_PATH` |
| `title`         | always                 | value of `SLOT_TITLE` |
| `snippet`       | always                 | fragment (in search) or the whole saved text (`getDocument`) |
| `score`         | in search              | Xapian weight (`0` for `getDocument`) |
| `percent`       | in search              | percentage of the maximum attainable weight for the query, 0–100 |
| `rank`          | in search              | **absolute** zero-based position in the results (takes `first` into account); formatting outputs `rank + 1` |
| `fileSize`      | if the slot is set     | size |
| `modified`      | if the slot is set     | `yyyyMMddHHmmss` |
| `lang`, `fileType` | if the slots are set | language label and extension |
| `metadata`      | **never** by the module | empty table; intended for your code (used by `groupByField`) |
| `matchingTerms` | `withTerms = true` in `search` | the query terms matched by the document (these are stems, not words of the text) |
| `snippetIsHtml` | native snippet         | `true` — `snippet` contains ready-made HTML |
| `geoDistance`   | `searchByGeo`          | distance in meters; otherwise `0.0` |

### 5.7. `SearchStats`

| Field            | Description |
|------------------|-------------|
| `totalLower`, `totalEstimated`, `totalUpper` | lower/expected/upper estimates of the number of matches. They become exact only when Xapian has checked all matches; `search` requests checking of at least `3 × limit` documents |
| `returnedCount`  | number of items in the results |
| `queryTimeMs`    | **CPU** time of `getMSet` (`cpuTime`), excluding snippet building and excluding waiting for disk/threads |
| `correctedQuery` | query corrected using the dictionary (only `search`/`searchWithExpansion`, not for `smBoolean`); `""` — nothing to correct |
| `maxWeight`      | maximum weight attained |

### 5.8. Workers and `SyncReport`

```nim
IndexWorker  = ref object   # dbPath, db, opts, stem, tgen, qparser, sortMode, closed
SearchWorker = ref object   # dbPath, db, opts, stem, qparser, closed
SyncReport   = object       # added, updated, skipped, removed, failed: int
```

The fields `IndexWorker.sortMode` and `IndexWorker.qparser` are public but are not used by the module in working scenarios (searching via `IndexWorker` builds a temporary parser on every call).

---

## 6. Error Handling

### 6.1. A single error type

```nim
type XapianCppError* = object of CatchableError
```

The `translateXapian` template wraps the body in `try ... except XapianError` and raises `XapianCppError`, whose message is `Xapian::Error::get_description()`: the Xapian class name and the text.

```nim
try:
  let sw = newSearchWorker("/no/such/index")
  close(sw)
except XapianCppError as e:
  echo "Xapian error: " & e.msg
  # Example output (the text depends on the Xapian version):
  # Xapian error: DatabaseOpeningError: Couldn't stat '/no/such/index' ...
```

### 6.2. Typical situations

| Situation | What happens |
|-----------|--------------|
| `newSearchWorker` on a nonexistent directory | `XapianCppError` (`DatabaseOpeningError`) |
| A second `newIndexWorker` on the same database | `XapianCppError` (`DatabaseLockError`) — there is only one writer |
| The parent directory of the database does not exist | `XapianCppError` on creation |
| Unknown stemmer language | `XapianCppError` (in `newStemSafe`) |
| Syntax error in `smBoolean` (e.g., a dangling operator) | `XapianCppError` (`QueryParserError`) |
| A reader has fallen more than one revision behind the writer | `XapianCppError` (`DatabaseModifiedError`) — call `reopen` and retry |
| `deleteDocumentById` with a nonexistent id | `XapianCppError` (`DocNotFoundError`) |
| `getDocumentTerms` for a nonexistent id | `XapianCppError` |
| Empty key in `setMetadata` | `XapianCppError` (`InvalidArgumentError`, per Xapian's rules) |
| Invalid coordinates (latitude outside [−90; 90] or longitude outside [−180; 180]) in `indexDocumentWithGeo` | `XapianCppError` (`InvalidArgumentError`) |
| Operations on a closed database (`close` has already been called) | `XapianCppError`; methods do not check `w.closed`, use `isOpen` |
| A query that is empty or consists of punctuation | **not an error** — empty results |

### 6.3. Functions that “swallow” errors

| Function | Behavior on error |
|----------|-------------------|
| `indexFile` | returns `false` (both `XapianError` and `CatchableError`) |
| `getSpellingSuggestion` | returns `""` |
| `correctQuery` (internal) | returns `""` |
| `getDocument`, `getDocumentByPath`, `getDocumentData` | `none` / `""` |
| `iterateSynonymKeys`, `getSynonyms` | empty list (backend without synonyms) |
| `getDatabaseInfo` (field `uuid`) | `""` for an in-memory database |
| `search(IndexWorker)` when closing the temporary handle | ignored |

### 6.4. Functions without exception translation

The query constructors `buildValueRangeQuery`, `buildValueGeQuery`, `buildValueLeQuery`, `buildDateRangeQuery`, `buildSizeRangeQuery`, `buildExtensionQuery`, `andQuery`, `orQuery`, `andNotQuery`, `filterQuery`, as well as `addGeoValue`, are not wrapped in `translateXapian`. Errors there are unlikely (invalid arguments), but if they do occur, it is a “raw” `XapianError`, which **is not caught** by `except CatchableError` (the Xapian hierarchy in `libXapian.nim` is declared without `RootObj`). To be safe, catch them like this:

```nim
try:
  discard buildExtensionQuery("txt")
except XapianError:
  echo "query constructor error"
```

Inside `indexDocumentWithGeo` the `addGeoValue` call is protected, so invalid coordinates lead to an ordinary `XapianCppError`.

---

## 7. Worker Lifecycle, Data Visibility, Multiprocessing

### 7.1. Creation

```nim
proc newStemSafe*(lang: string): XapianStem
proc newIndexWorker*(path: string, opts: IndexOptions = defaultIndexOptions()): IndexWorker
proc newSearchWorker*(path: string, stemLang: string = "russian"): SearchWorker
proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker
proc defaultIndexOptions*(): IndexOptions
```

**`newStemSafe(lang)`** — a stemmer by language name. `""` and `"none"` (in any case) give an “empty” stemmer. The names are English, following the Snowball classification (`"russian"`, `"english"`, `"german"`, ...); the list is provided by `getStemLanguages()`.

Edge cases:

* The Russian stemmer **does not change** Latin-script words: in a mixed Russian-English corpus, English words are indexed without stemming, and the query “documents” will not find “document”.
* The document's language label (`lang` in `indexDocument`) **does not affect** stemming: stems are always built by the worker's stemmer.

**`newIndexWorker(path, opts)`** — opens or creates a database (`DB_CREATE_OR_OPEN`) for writing.

* The database directory is created if its parent exists; if the parent is missing, it is an error.
* The spelling dictionary (`TERMGEN_SPELLING`) is attached — for on-disk databases.
* **Do not pass `":memory:"`**: the function will create a directory with that name on disk, while part of the internal logic (including skipping the spelling dictionary, searching via `w.db`) will consider the database in-memory. For an in-memory database use `newInMemoryWorker`.
* Locking: only one writer per directory is possible at a time.

**`newSearchWorker(path, stemLang)`** — opens a database for reading. It creates its own set of default `opts` (`maxResults = 50`, etc.) with the specified `stemLang`.

* The stemmer language **must match** the language used during indexing (by default `"russian"` in both cases); otherwise queries will be built from different stems and find fewer documents.
* Databases created by Xapian 1.4 with obsolete backends may fail to open (`chert` and others were removed in 2.x).

**`newInMemoryWorker(opts)`** — an in-memory database (`dbPath == ":memory:"`).

* No spelling dictionary: `getSpellingSuggestion` returns `""`, `correctedQuery` is empty.
* No `UUID`, no synonyms (the synonym reading functions return empty lists).
* On `close` or process termination the data is lost.
* `search(IndexWorker)` for it reads the same database and sees **uncommitted** changes.

### 7.2. Closing and state

```nim
proc isOpen*(w: IndexWorker): bool
proc isOpen*(w: SearchWorker): bool
proc close*(w: IndexWorker)
proc close*(w: SearchWorker)
```

* `close(IndexWorker)` performs `commit`, then `close`, and sets `closed = true`. Calling it again is safe.
* `close(SearchWorker)` closes the read handle.
* After `close`, any other operations on the worker lead to `XapianCppError`; the procedures do not check `closed`.
* **Danger:** a `SearchWorker` obtained from `asSearchWorker(idx)` shares the database with the `IndexWorker`. By the semantics of `Xapian::Database`, the handles share internal state, so such a `SearchWorker` should not be closed while the `IndexWorker` is still needed. Close only the `IndexWorker`.

### 7.3. `asSearchWorker` and `reopen`

```nim
proc asSearchWorker*(w: IndexWorker): SearchWorker
proc reopen*(w: SearchWorker): bool
```

`asSearchWorker` — a `SearchWorker` over the same database as the `IndexWorker` (nothing is copied). Its queries see **uncommitted** changes **too**. Use it for in-memory databases and for “live” search during indexing. After `clearIndex(idx)` or `close(idx)`, a previously created `asSearchWorker` is invalid — create a new one.

`reopen` picks up revisions committed by another process; it returns `true` if a new revision has appeared.

A typical “reader with an active writer” pattern:

```nim
proc safeSearch(sw: SearchWorker, q: string): (seq[SearchResult], SearchStats) =
  # If the writer has managed to make several commits, Xapian throws
  # DatabaseModifiedError: reopen the database and repeat the query once.
  try:
    result = search(sw, q)
  except XapianCppError:
    discard reopen(sw)
    result = search(sw, q)
```

### 7.4. Data visibility table

| Operation | Which of the writer's changes it sees |
|-----------|---------------------------------------|
| `search(IndexWorker, ...)` — on-disk database | only **committed** ones (each call opens a new read-only handle) |
| `search(IndexWorker, ...)` — in-memory | all |
| `SearchWorker` from `newSearchWorker` | a snapshot as of opening/`reopen` |
| `SearchWorker` from `asSearchWorker` | all, including uncommitted ones |
| `getDocCount(IndexWorker)`, `getIndexStats` | via the write handle (according to the code comment — a “cache”; for accuracy after deletions use `getDocCountFresh`) |
| `getDocCountFresh` | only committed ones (a separate read-only handle) |
| `findDocIdByPath`, internal checks of incremental indexing | via the write handle (see uncommitted data) |
| `getIndexedPaths` | calls `commit`, then reads |

What performs a commit (`commit`):

| Function | Does it `commit`? |
|----------|-------------------|
| `indexDocument`, `indexDocumentWithGeo`, `indexFile` | **no** |
| `indexDirectory`, `indexDirectoryProgress`, `indexStrings`, `indexDirectoryIncremental` | yes, once at the end |
| `deleteDocument`, `deleteDocumentById` | yes, after every call (slow for bulk deletions) |
| `deleteByPathPrefix`, `getIndexedPaths`, `compactIndex`, `clearIndex`, `close` | yes |
| `commitIndex` | yes (explicit commit) |

Xapian flushes accumulated changes on its own when an internal threshold is exceeded (by default on the order of 10,000 changes), but you cannot rely on this. After a series of `indexDocument` calls, call `commitIndex`.

### 7.5. Consistency of indexing and search parameters

| Parameter | Requirement |
|-----------|-------------|
| `stemLang` | the same for indexing and searching; if changed — reindex (`clearIndex` + index again) |
| `indexPositions` | constant for a database; a mixed database gives different phrase search results for old and new documents |
| set of prefixes | cannot be changed (the query fields are hard-coded) |

### 7.6. Threads and processes

* Workers are **not thread-safe**; each thread needs its own `SearchWorker`.
* The `cstring` getters of `libXapian` use a `thread_local` buffer of the call site — the result must be copied (`$x`) immediately; all functions of the module do this.
* One writer per database; readers can work concurrently (including from other processes) and pick up changes via `reopen`.

### 7.7. Metadata and counters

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

(For brevity the overloads are shown with `|`; in the source they are separate procedures.)

* `getLastDocId` — the largest `docid` used; it is **not** equal to the number of documents (after deletions the count is less than `getLastDocId`).
* `getMetadata` for a nonexistent key returns `""`. `setMetadata` with an empty value deletes the key (Xapian semantics); with an empty **key** it is an error. The change is visible to readers after `commit`.
* `getTermFreq` — the number of documents containing the term. The term must be given in its “index” form: a lowercase stem or with a prefix, for example `"Lrussian"`, `"E.txt"`, `"кошк"`.
* `getSpellingSuggestion` — correction of a word using the dictionary; for in-memory databases and databases without a dictionary — `""`; if the word is “correct” (in the dictionary and frequent) — also `""`.

```nim
setMetadata(idx, "owner", "ZS Africa Solutions")
commitIndex(idx)
echo getMetadata(sw, "owner")       # after reopen(sw) on the reader
echo getTermFreq(sw, "E.md")        # how many .md documents are in the database
```

---

## 8. File Layer: Scanning, Filters, Decoding, Text Extraction

### 8.1. Filters

```nim
proc shouldSkip*(filePath: string, opts: IndexOptions): bool
proc shouldSkipDir*(dirPath: string, opts: IndexOptions): bool
proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string]
```

**`shouldSkip`** checks only the file name and size:

* `ignoreHidden` and the name starts with `.` → skip;
* `minFileSize > 0` and the size is smaller → skip; `maxFileSize > 0` and the size is larger → skip;
* if the size cannot be determined (`getFileSize` error), the size checks do **not** filter the file out.

Path components above the file name are **not checked** (previously, checking all components caused everything to be skipped with a root like `/home/u/build/src`).

**`shouldSkipDir`** — a directory is skipped if it is hidden (with `ignoreHidden`) or its name is in `ignoreDirs`. The name is taken as `name & ext`, so the directory `foo.d` is compared as `foo.d`.

**`filterByExtension`**:

* empty `exts` → returns the list unchanged (any files, including those without an extension);
* extensions are normalized: `"TXT"`, `".txt"`, `"txt"` are equivalent;
* only the **last** extension is compared: for `archive.tar.gz` it is `.gz`;
* a file without an extension is always filtered out when the list is non-empty.

```nim
let opts = defaultIndexOptions()
echo shouldSkip("/home/maria/.bashrc", opts)            # true  (hidden)
echo shouldSkipDir("/home/maria/project/node_modules", opts)   # true
echo shouldSkipDir("/home/maria/build/src", opts)       # false (src), “build” is higher up the path
echo filterByExtension(@["a.TXT", "b.md", "c", "d.tar.gz"], @["txt", ".gz"])
# → @["a.TXT", "d.tar.gz"]
```

### 8.2. `scanFiles`

```nim
proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string]
```

Traversal rules:

| Situation | Result |
|-----------|--------|
| `path` is a file | `@[path]` without any filters (including hidden, any size, any extension) |
| `path` does not exist | empty list, **without an error** |
| regular file | included if `shouldSkip = false` |
| symbolic link to a file | included only with `followSymlinks` and `shouldSkip = false` |
| symbolic link to a directory | traversed only with `followSymlinks` and `recursive`; the path is resolved via `expandFilename` |
| directory | traversed with `recursive` and `shouldSkipDir = false` |
| link cycle | protected by the `visited` set (by the directory's real path): a directory is not traversed twice |
| unreadable subdirectory | usually skipped silently (`walkDir` without `checkDir`) |

Edge cases:

* The root `path` is not checked against `ignoreHidden`/`ignoreDirs`: the directory `~/.config/app` can be indexed explicitly, although nested hidden directories will be skipped.
* The order of results is determined by the file system and is **not sorted**; consequently, `docid`s may turn out differently when reindexing from scratch.
* A broken file link with `followSymlinks = true` will get into the list (the size cannot be determined), but `indexFile` will then return `false`.
* A file accessible via two paths (the original and a link) will be indexed as **two** documents.
* Extensions are **not** filtered here; the filter is applied by `indexDirectory` and related functions.

### 8.3. Content decoding

```nim
proc cp1251ToUtf8*(raw: string): string
proc utf16ToUtf8*(raw: string, bigEndian: bool): string
proc decodeText*(raw: string, fallbackCp1251: bool = true): string
```

**`decodeText`**, in order:

1. BOM `FF FE` → UTF-16 LE; `FE FF` → UTF-16 BE (the BOM is removed).
2. A UTF-8 BOM (`EF BB BF`) is removed.
3. A null byte in the first 8192 bytes → “binary data”, the result is `""`.
4. If `fallbackCp1251` and `validateUtf8(text) >= 0` (invalid UTF-8) → `cp1251ToUtf8`.
5. Otherwise the text is returned as is.

Edge cases:

| Input | Result |
|-------|--------|
| UTF-16 **without BOM** | contains zeros → considered binary → `""` (the file is not indexed) |
| empty string | `""` |
| invalid UTF-8 with `fallbackCp1251 = false` | text as is (the invalid bytes get into Xapian) |
| text in KOI8-R / cp866 / ISO-8859-x | not detected: it will be “decoded” as windows-1251 (producing garbage) |
| valid UTF-8 | unchanged; a rare windows-1251 text that happens to be valid UTF-8 is not recognized |
| null byte after the 8192nd byte | the check will not trigger; the `cstring` API will cut the text off at it during indexing — the rest **will not be indexed** |

**`cp1251ToUtf8`**: bytes `0x00–0x7F` are unchanged; `0xC0–0xFF` → `U+0410…U+044F`; the range `0x80–0xBF` — by a table; the undefined byte `0x98` is replaced with a space.

```nim
echo cp1251ToUtf8("\xCF\xF0\xE8\xE2\xE5\xF2")        # Привет
echo cp1251ToUtf8("\x98")                            # " " (space)
```

**`utf16ToUtf8`**: a BOM (`U+FEFF`) inside the data is discarded; surrogate pairs are combined; an odd trailing byte is discarded; a “lone” surrogate is encoded as is (producing an invalid UTF-8 sequence).

```nim
echo utf16ToUtf8("\x1F\x04\x40\x04\x38\x04\x32\x04\x35\x04\x42\x04", false)   # Привет
```

### 8.4. HTML/XML

```nim
proc decodeEntities*(text: string): string
```

Supported are `&amp; &lt; &gt; &quot; &apos; &nbsp;` (the last one yields an ordinary space), decimal `&#1055;` and hexadecimal `&#x41F;` numeric references. The search window for `;` is at most 9 characters after `&`.

| Input | Result |
|-------|--------|
| `&mdash;`, `&laquo;`, `&copy;` | **not** decoded (remain literally) |
| `AT&T` (no `;` nearby) | unchanged |
| `&#x110000;` (greater than `0x10FFFF`) | unchanged |
| `&#xZZ;` | unchanged (the parse error is suppressed) |
| `&#0;` | a null character is inserted; subsequent indexing via `cstring` will truncate the text — an extremely rare case |

The internal `stripMarkup` (applied to `.html .htm .xml .xhtml`):

* removes comments `<!-- -->` (an unclosed one — to the end of the file);
* removes the **contents** of `<script>` and `<style>` entirely;
* replaces each tag with a space, then decodes entities and collapses spaces.

Limitations:

* A word broken by a tag (`<b>П</b>ривет`) turns into two words (“П ривет”).
* A lone `<` character in the text (formulas, “a < b”) “eats” everything up to the nearest `>`; if there is no `>` — to the end of the file.
* A `>` inside an attribute value ends the tag prematurely.
* `<![CDATA[ ... ]]>` sections are not handled in any special way (text inside that contains `>` will be distorted).
* Entities are decoded **after** tags are removed, so an escaped `&lt;b&gt;` remains in the text as the literal `<b>`.

### 8.5. `extractText`

```nim
proc extractText*(filePath: string, fallbackCp1251: bool = true): string
```

| Extension (lowercase) | Behavior |
|-----------------------|----------|
| `.html .htm .xml .xhtml` | `stripMarkup` |
| `.json` | **strings** are collected: keys and string values (numbers, `true/false/null` are discarded), separated by spaces; on a parse error (including JSON Lines, comments) — the source text |
| any other | decoded text unchanged |

Edge cases:

* An unreadable file (no permissions, disappeared) → `""` (without an exception).
* The file is read **entirely** into memory (`readFile`); `chunkSize` is not used. For very large files, set `maxFileSize`.
* `.xhtml` is processed, but it is not in the default extension list — add it to `extensions`.
* The contents of `.csv`, `.yaml`, `.md` and the like are not parsed: they are indexed as plain text (commas and markup are cut off by `TermGenerator`).
* JSON nesting is handled recursively; pathologically deep JSON could theoretically exhaust the stack.

```nim
echo extractText("/tmp/config.json")
# {"title":"Отчёт","tags":["hse","kinshasa"],"n":5}  →  title Отчёт tags hse kinshasa
```

---

## 9. Indexing and Index Maintenance

### 9.1. `indexDocument`

```nim
proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "", lang: string = ""): XapianDocId {.discardable.}
```

Indexes an arbitrary “identifier + text” pair: the path may be a URI, and the text may come from anywhere. If a document with the same `path` already exists, it is **replaced** (`replaceDocument`).

Metadata: title — `title` or the name from the path; extension — from the path; language — `lang` or `stemLang`; time — current; size — `len(content)`.

Edge cases:

| Situation | Behavior |
|-----------|----------|
| `content = ""` | the document is created (only the title and internal terms are indexed) |
| `title = ""` and a path like `wiki://Кошка` | the title is the result of `splitFile(path).name` (`Кошка`); for paths without a slash — the whole path without the “extension” after the last dot |
| path without a dot (`README`) | the extension is empty: term `E` without a value, slot `SLOT_TYPE` empty; found by `searchByExtension(sw, "")` |
| path longer than 240 bytes | no `P` term, `path:` does not work; search with `searchByPath` |
| `content` with a null byte | the text is truncated at it (indexing via `cstring`) |
| `content` > 64 KiB | indexed in full, 65,535 bytes are stored |
| `lang = "english"` with `stemLang = "russian"` | only the label and the `Lenglish` term change, stemming remains Russian |
| repeated call with the same `path` | overwrite, the `docid` is returned (usually the previous one) |
| no `commit` | changes are not visible to readers until `commitIndex`/`close` |

Example:

```nim
indexDocument(idx, "wiki://Кошка", "Кошки — домашние хищные млекопитающие.",
              title = "Кошка", lang = "russian")
indexDocument(idx, "wiki://Кошка", "Обновлённый текст статьи про кошек.",
              title = "Кошка")                      # will replace the previous document
commitIndex(idx)
```

### 9.2. `indexFile`

```nim
proc indexFile*(w: IndexWorker, filePath: string): bool
```

Returns `true` only on a successful write. Returns `false` if:

* the file is hidden with `ignoreHidden` or does not pass the size filter (`shouldSkip`);
* the file does not exist (`fileExists = false`, including a broken link);
* the extracted text is shorter than **2 bytes** (empty, binary, a single letter);
* any Xapian error or `CatchableError` occurs (suppressed, indexing of other files is not interrupted).

Important consequences:

* **`indexFile` does not check the extension** — the `opts.extensions` list works only in the directory functions. `indexFile(idx, "/tmp/data.bin")` will index a `.bin` file if it turns out to contain text.
* If a file was previously indexed and then became empty/binary, `indexFile` returns `false` and **does not delete** the stale document. Delete it manually (`deleteDocument`), or use `indexDirectoryIncremental` with `removeMissing` for files that have disappeared (but not for “spoiled” ones).
* A file's title is its name without the extension; no title is extracted from the content.
* The time is the mtime in the **local time zone**; when the zone changes or daylight saving time kicks in, the strings no longer match, and incremental indexing will consider the files modified.
* There is no commit: call `commitIndex`.

```nim
if indexFile(idx, "/home/maria/docs/протокол.md"):
  commitIndex(idx)
else:
  echo "File not indexed (hidden, empty, binary or inaccessible)"
```

### 9.3. `indexDirectory`, `indexDirectoryProgress`, `indexStrings`

```nim
proc indexDirectory*(w: IndexWorker, dirPath: string, recursive: bool = true): int
proc indexDirectoryProgress*(w: IndexWorker, dirPath: string, recursive: bool = true,
                             onProgress: proc(done, total: int, path: string)): int
proc indexStrings*(w: IndexWorker, docs: seq[(string, string)])
```

* Pipeline: `scanFiles` → `filterByExtension(opts.extensions)` → `indexFile` for each → `commit`.
* The result is the **number of successfully indexed** files.
* A nonexistent directory → `0`, without an error. If `dirPath` is a file, it is indexed **only** if its extension is in `extensions` (unlike a direct `indexFile`).
* `indexDirectoryProgress` calls `onProgress(i + 1, total, path)` after **every** file, including rejected ones; `total` is the number of files after extension filtering. `nil` is allowed. An exception thrown in the callback interrupts the work **without** the final `commit` (the accumulated changes remain uncommitted until you call `commitIndex`/`close`).
* `indexStrings` accepts `(uri, content)`; it calls `indexDocument` for each pair and does one `commit`.

```nim
proc report(done, total: int, path: string) =
  if done mod 100 == 0 or done == total:
    echo "[" & $done & "/" & $total & "] " & path

let ok = indexDirectoryProgress(idx, "/home/maria/docs", true, report)
echo "Succeeded: " & $ok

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

Algorithm: for each filtered file, `(mtime, size)` is taken from disk and compared with those saved in the document.

| State | Action | Counter |
|-------|--------|---------|
| no document, `indexFile` succeeds | add | `added` |
| exists, mtime and size match | skip | `skipped` |
| exists, they differ, `indexFile` succeeds | reindex | `updated` |
| `indexFile` returned `false` | nothing | `failed` |

Then, if `removeMissing`, documents whose paths **start with `dirPath` + separator** and are not in the current file set are deleted. At the end — `commit`.

Edge cases (important!):

* **The directory is inaccessible or does not exist** → the file set is empty → with `removeMissing = true`, **all** documents with this prefix will be deleted from the index. Before running, check `dirExists(dirPath)` or pass `removeMissing = false`, especially for network/removable media.
* Files excluded from the set by filters (you narrowed `extensions`, added to `ignoreDirs`, they became hidden, they exceeded `maxFileSize`) are considered “missing” and are **deleted** from the index.
* A separator is appended to the prefix, so `/data` does not affect `/data2/...`. But the paths in the index must be written **the same way** as the traversal builds them: relative and absolute roots must not be mixed.
* If `dirPath` is a file, no deletion is performed (the prefix `file/` matches nothing).
* Files that `indexFile` consistently rejects (empty, binary) are re-read on every run and end up in `failed`.
* A match is checked by mtime with one-second precision and by size: an edit within the same second that does not change the size will not be noticed.
* The operation is not atomic: there is a single `commit` at the end; on abnormal termination, some changes may have been flushed automatically and some lost.
* Documents added by `indexDocument` with paths inside `dirPath` (not files on disk) are deleted as “missing”.

```nim
let rep = indexDirectoryIncremental(idx, "/home/maria/docs")
echo "Added: " & $rep.added & ", updated: " & $rep.updated &
     ", unchanged: " & $rep.skipped & ", removed: " & $rep.removed &
     ", errors: " & $rep.failed

# A safe run for a network directory:
if dirExists("/mnt/share/docs"):
  discard indexDirectoryIncremental(idx, "/mnt/share/docs")
else:
  echo "Directory unavailable — synchronization skipped"
```

### 9.5. Finding and deleting documents

```nim
proc findDocIdByPath*(w: IndexWorker, path: string): uint64
proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.}
proc deleteDocumentById*(w: IndexWorker, docId: uint64)
proc getIndexedPaths*(w: IndexWorker): seq[(uint64, string)]
proc deleteByPathPrefix*(w: IndexWorker, prefix: string): int
```

| Function | Behavior | Edge cases |
|----------|----------|------------|
| `findDocIdByPath` | `docid` by the `H` term; `0` if none | sees uncommitted data; the path must match the indexed one **character for character** |
| `deleteDocument(path)` | deletes and **does a `commit`**; `true` if it existed | very slow for bulk deletion — use `deleteByPathPrefix` or `indexDirectoryIncremental` |
| `deleteDocumentById` | deletes by `docid`, then `commit` | nonexistent id → `XapianCppError` |
| `getIndexedPaths` | **first `commit`**, then all `(docid, path)` by slot 0 | documents without a path (empty slot value) are not returned |
| `deleteByPathPrefix` | deletes all documents whose path `startsWith(prefix)`; number deleted | see below |

Warnings for `deleteByPathPrefix`:

* **An empty prefix deletes all documents.**
* The prefix does not respect directory boundaries: `/data` will also delete `/data2/...`; for a directory, pass the path with a trailing separator: `"/data/"`.
* It is case-sensitive.

```nim
let removed = deleteByPathPrefix(idx, "/home/maria/docs/archive/")
echo "Removed: " & $removed

if deleteDocument(idx, "/home/maria/docs/old.txt"):
  echo "Document deleted"
```

### 9.6. Counters, clearing, compaction, checking

```nim
proc getDocCountFresh*(w: IndexWorker): uint64
proc clearIndex*(w: IndexWorker)
proc compactIndex*(w: IndexWorker, outputPath: string, noRenumber: bool = false)
proc checkIndex*(path: string, fix: bool = false): int
proc commitIndex*(w: IndexWorker)
```

**`getDocCountFresh`** — the number of documents via a separate read-only handle (committed only); for in-memory it reads the write handle.

**`clearIndex`** — complete re-creation of the database:

* on-disk database: `commit`, `close`, **`removeDir(dbPath)`**, creation of a new database; in-memory: a new empty database;
* `TermGenerator` is bound to the new database, `closed = false`;
* **destructive**: the **entire directory** `dbPath` is deleted with all its contents. Make sure it contains nothing but the database;
* previously obtained `asSearchWorker` instances and open readers (`SearchWorker`) become invalid (a reader needs to reopen after re-creation);
* metadata (`setMetadata`), synonyms and the spelling dictionary are deleted together with the database.

**`compactIndex`** — copies the database into a new directory `outputPath` with optimization (`Database::compact`) after a `commit`.

* `noRenumber = true` preserves `docid`s; by default the documents are renumbered (consecutively, without “holes”).
* The output directory must differ from the source one; if it exists, the behavior is determined by Xapian (an error is possible).
* The source database is not modified; you have to swap the directory yourself after closing the writer and the readers.
* For in-memory databases the operation is probably not supported (Xapian error).

**`checkIndex`** — a static integrity check by path (does not require a worker): returns the number of problems found, `0` — all is well. `fix = true` enables `DBCHECK_FIX`, otherwise — a brief tree check. It is better to run the check when nobody is writing to the database. A nonexistent path → `XapianCppError`.

```nim
# Scheduled maintenance
let problems = checkIndex("/var/lib/myindex")
if problems == 0:
  compactIndex(idx, "/var/lib/myindex.compact", noRenumber = true)
  close(idx)
  # then: move /var/lib/myindex.compact into the place of /var/lib/myindex
else:
  echo "Problems found: " & $problems
```

### 9.7. Spelling and synonyms

```nim
proc addSpelling*(w: IndexWorker, word: string, freq: int = 1)
proc removeSpelling*(w: IndexWorker, word: string, freq: int = 1)
proc addSynonym*(w: IndexWorker, term: string, synonym: string)
proc removeSynonym*(w: IndexWorker, term: string, synonym: string)
proc clearSynonyms*(w: IndexWorker, term: string)
```

* The spelling dictionary is populated automatically when indexing an on-disk database (`TERMGEN_SPELLING`); `addSpelling` adds words manually (special terms).
* Synonyms are stored in the database and read by `getSynonyms` / `iterateSynonymKeys`, but **the standard search modes do not apply them** (the `FLAG_SYNONYM`/`FLAG_AUTO_SYNONYMS` flags are not enabled). To expand a query with synonyms, do it in your own code (example below).
* An in-memory database does not support the spelling dictionary or synonyms (Xapian error or empty result).
* Synonym terms are specified in index form (lowercase stem).

```nim
addSynonym(idx, "стройплощадка", "объект")
commitIndex(idx)

# Manual query expansion with synonyms:
discard reopen(sw)
var parts = @["стройплощадка"]
for syn in getSynonyms(sw, "стройплощадка"):
  add(parts, syn)
let (res, _) = search(sw, join(parts, " OR "), smBoolean)
```

(`join` requires `import strutils`.)

---

## 10. Query Construction and Syntax

### 10.1. Text parsing: `analyzeText` (internal)

The `smExact`, `smPhrase`, `smNear` modes (and snippet calculation) use a single procedure: the text is parsed by **the same `TermGenerator`** that indexes a document (word boundaries, case, `STEM_ALL` stemming); the terms are arranged by positions.

Consequences:

* Punctuation does not interfere: “кошки, собаки” → terms `кошк`, `собак` (the previous implementation split on spaces and searched for `кошки,`).
* Case does not matter (`КОШКИ` = `кошки`).
* Repetitions are preserved: “кот кот” gives two terms (for a phrase these are two consecutive words).
* Stop words are **not removed**: prepositions and conjunctions participate in `smExact` as mandatory (`AND`) and in phrases.
* For text without words (`""`, `"!!!"`, `"  "`) an empty query results → **empty results**.
* Latin-script words are not stemmed with the Russian stemmer (see 7.1).

### 10.2. Modes

#### `smExact`

All words of the query must be present in the document (in the title or the text, in any order and place). One term — a single query, several — `AND`.

```nim
let (res, _) = search(sw, "охрана труда")          # documents that contain both words
```

#### `smPhrase`

Words consecutive and in the given order; the window equals the number of words. Requires positions (`indexPositions = true`). For a single word it is equivalent to `smExact`.

```nim
let (res, _) = search(sw, "охрана труда", smPhrase)
# finds “...по охране труда...”, but not “труда охраны” and not “охрана, а затем труд”
```

Edge cases: a phrase does not cross the title/body boundary (a gap of 100 positions); stop words inside a phrase are mandatory (`"охрана и труда"` will not find “охрана труда”); in a database without positions the results are **always empty** (no error).

#### `smNear`

Words within a window of `max(10, number of words + 5)` positions, order irrelevant. Positions are mandatory. For a single word — like `smExact`.

```nim
let (res, _) = search(sw, "охрана труда стройплощадка", smNear)
```

#### `smBoolean`

Parsing by `QueryParser` with flags `FLAG_BOOLEAN | FLAG_BOOLEAN_ANY_CASE | FLAG_LOVEHATE | FLAG_PHRASE | FLAG_WILDCARD`. The default operator between words is `AND`.

| Construct | Meaning | Example |
|-----------|---------|---------|
| `a b` | `a AND b` | `охрана труда` |
| `a AND b`, `a and b` | AND (operator case does not matter) | `охрана AND труда` |
| `a OR b` | OR | `кошки OR собаки` |
| `a NOT b` | a, but not b | `труд NOT охрана` |
| `a XOR b` | either one or the other | |
| `a NEAR b`, `a ADJ b` | close / consecutive | `охрана NEAR труда` |
| `+a -b` | require a, exclude b | `+охрана -отчёт` |
| `"phrase of words"` | exact phrase (positions needed) | `"охрана труда"` |
| `wor*` | wildcard over **index terms** | `библиот*` |
| `( ... )` | grouping | `(кошки OR собаки) AND дом` |
| `title:word` | search in the title | `title:протокол` |
| `ext:txt` / `type:txt` | extension (case and dot do not matter) | `ext:md` |
| `lang:russian` | language label (exact value, case matters) | |
| `path:/exact/path` | exact path; spaces — in quotes | `path:"/home/maria/мои документы/a.txt"` |

`smBoolean` edge cases:

* **The words `and`, `or`, `not`, `xor`, `near`, `adj` in any case are operators.** The English query “to be or not to be” will be parsed as an expression and will probably produce an error or an unexpected result. For ordinary text use `smExact`.
* A “dangling” operator (`кошки AND`, `OR собаки`) → `XapianCppError` (`QueryParserError`). If the query is entered by a user, wrap the call in `try`.
* A query consisting only of exclusions (`-word`) is not supported (`FLAG_PURE_NOT` is not enabled).
* Field names are lowercase (`title:`); `TITLE:` is not recognized as a field and turns into ordinary words (the exception is `ext:`/`type:`, which the module normalizes itself).
* The value of a boolean field (`path:`, `lang:`, `ext:`) is not stemmed or lowercased (apart from extension normalization).
* The wildcard `wor*` is matched against the **stems** in the index: `книги*` finds nothing if the index holds the stem `книг` — give a prefix no longer than the stem (`кни*`, `книг*`).
* Boolean fields work as filters: they contribute no weight.
* `normalizeFieldValues` splits the query on a **single space**; a field written after a tab or a line break does not get extension normalization.
* Empty query — empty results.

```nim
let (r1, _) = search(sw, "title:протокол AND ext:md", smBoolean)
let (r2, _) = search(sw, "(охрана OR безопасность) AND труд* -черновик", smBoolean)
let (r3, _) = search(sw, "path:\"/home/maria/docs/протокол №1.md\"", smBoolean)
```

#### `smFuzzy`

`QueryParser` with `FLAG_PARTIAL | FLAG_WILDCARD | FLAG_SPELLING_CORRECTION`; the default operator is `AND`.

* The last word is treated as a **prefix** (suitable for “search as you type”): the query `охран тру` finds “охрана труда”.
* The `*` wildcard is allowed.
* `FLAG_SPELLING_CORRECTION` **does not change** the query itself: Xapian merely computes a corrected string. The correction for the user is supplied by `SearchStats.correctedQuery` (via a separate dictionary pass).
* Boolean operators are not enabled: `OR` will be an ordinary word.

### 10.3. Query constructors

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

* `buildFieldQuery(qp, "title", "протокол")` parses `field:value` with `FLAG_DEFAULT` (`BOOLEAN | PHRASE | LOVEHATE`). A value containing spaces must be enclosed in quotes (`"\"охрана труда\""`), otherwise only the first word goes into the field and the rest become ordinary words. An unknown field turns into the ordinary words `field` and `value`.
* `buildValueRangeQuery` — a range of slot values, **both bounds inclusive**, byte-by-byte comparison. For dates and paths the bounds are strings; for sizes — the result of `sortableSerialise` (use `buildSizeRangeQuery`).
* `buildDateRangeQuery(after, before)` — strings in `yyyyMMddHHmmss` format; **only digits** are taken from the arguments, everything else is thrown out, then the lower bound is padded with zeros and the upper one with nines to 14 characters (longer than 14 is truncated):

| Call | Lower | Upper |
|------|-------|-------|
| `("2024", "2024")` | `20240000000000` | `20249999999999` (all of 2024; 2025 is not included) |
| `("2024-05", "2024-05")` | `20240500000000` | `20240599999999` (all of May) |
| `("2024-05-01", "2024-05-01")` | `20240501000000` | `20240501999999` (the whole day) |
| `("", "")` | `00000000000000` | `99999999999999` (everything that has an mtime set) |
| `("abc", "")` | like an empty string | |

  If `after > before` — empty results. The time is local.
* `buildSizeRangeQuery(min, max)` — inclusive; `min > max` — empty.
* `buildExtensionQuery(ext)` — the term `E` + the normalized extension (see 12.4).
* `andQuery`, `orQuery`, `andNotQuery`, `filterQuery` — combinators. `filterQuery(main, f)` — `f` selects documents but **does not affect** the weight.
* `parseQueryString(sw, raw, mode)` — builds a `XapianQuery` from a string (`smBoolean` by default); it can then be combined and executed via `searchQuery`.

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

(A `let` block of several declarations follows the adopted style; `sw.stem` is copied into a variable because `searchQuery` takes a `var` parameter.)

---

## 11. Running a Search

### 11.1. `searchQuery` — low-level search

```nim
proc searchQuery*(db: XapianDatabase, query: XapianQuery, stem: var XapianStem,
                  first: int = 0, maxItems: int = 50, checkAtLeast: int = 0,
                  sortMode: SortMode = smRelevance, sortSlot: XapianSlot = SLOT_MTIME,
                  scheme: WeightScheme = wsBM25, useNativeSnippet: bool = false,
                  snippetLength: int = 300, withTerms: bool = false,
                  geoKeyMaker: ptr XapianLatLongDistanceKeyMaker = nil,
                  snippetQuery: string = ""): (seq[SearchResult], SearchStats)
```

| Parameter | Description and edge cases |
|-----------|----------------------------|
| `first` | window offset (zero-based). If `first` ≥ the number of matches — an empty list, the statistics are still filled in |
| `maxItems` | window size and the limit of `collectResults`; `≤ 0` leads to an empty window — use the `search*` functions, where `limit ≤ 0` is replaced by `maxResults` |
| `checkAtLeast` | minimum number of matches checked; effectively `max(checkAtLeast, maxItems × 3)`. The larger it is, the more accurate `totalLower/Estimated/Upper`; to get the **exact** number of matches, pass a deliberately large value |
| `sortMode` | see 5.2; `sortSlot` is not used in the current implementation |
| `scheme` | weighting; `wsBM25` by default regardless of the worker's options |
| `useNativeSnippet`, `snippetLength` | native snippets (see 15.2) |
| `withTerms` | fill in `matchingTerms` |
| `geoKeyMaker` | needed for `smGeoProximity` |
| `snippetQuery` | stems of the query words for choosing the snippet fragment and highlighting |

If `useNativeSnippet` is on and `snippetQuery` is given, `Z` terms (`"Z" & stem`) are added to the query: they are not in the index and affect neither the weight nor the results, but Xapian sees them among the query terms and highlights all forms of the word.

### 11.2. `search`

```nim
proc search*(w: SearchWorker, queryStr: string, mode: SearchMode = smExact,
             first: int = 0, limit: int = -1, sortMode: SortMode = smRelevance,
             withTerms: bool = false): (seq[SearchResult], SearchStats)
proc search*(w: IndexWorker, ...)   # same parameters
```

What it does:

1. `lim = limit` if `limit > 0`, otherwise `opts.maxResults` (a value of `0` or negative means “default”; you cannot request zero results).
2. Builds the query according to the mode, applies `opts.weightScheme`, native snippet per `opts`.
3. Computes `snippetTerms` — the stems of the query words for the snippet.
4. For modes other than `smBoolean`, fills in `stats.correctedQuery`.

Specifics of `search(IndexWorker)`:

* for an on-disk database, a new read-only handle is opened **on every call** and closed upon completion — only **committed** documents are visible, and the overhead is noticeable with frequent queries. For a hot path use a separate `SearchWorker` (and `reopen`) or `asSearchWorker`;
* for an in-memory database, `w.db` is used directly.

Pagination:

```nim
proc page(sw: SearchWorker, q: string, pageNo, perPage: int) =
  let
    first = (pageNo - 1) * perPage
    (res, st) = search(sw, q, smExact, first = first, limit = perPage)
  echo "Page " & $pageNo & ", approximately found: " & $st.totalEstimated
  for r in res:
    echo $(r.rank + 1) & ". " & r.path        # rank is absolute: page 3 starts at 41
```

Edge cases:

* `totalEstimated` is an estimate; for an exact total use `searchQuery` with a large `checkAtLeast`.
* `queryTimeMs` is CPU time, not wall-clock time.
* Corrected query: words are lowercased, operators and punctuation are lost; the “correction” is applied to each word separately and may replace a correct but rare word with a similar frequent one.
* With `withTerms = true`, `matchingTerms` contains stems, not words from the document.

```nim
let (res, stats) = search(sw, "охрна труда", smExact, withTerms = true)
if len(res) == 0 and len(stats.correctedQuery) > 0:
  echo "Did you mean: " & stats.correctedQuery      # “охрана труда”
```

---

## 12. Specialized Searches

General notes: the functions work only on a `SearchWorker`; they use `opts.maxResults` (or `limit`, where present); they **always** apply `wsBM25` and manual snippets (without query highlighting: the fragment is taken from the beginning of the text); they do not fill in `correctedQuery`; they do not accept `first` (first window only).

### 12.1. `searchByField`

```nim
proc searchByField*(w: SearchWorker, field, value: string, limit: int = -1)
```

Equivalent to the query `field:value` via `FLAG_DEFAULT`. Fields: `title`, `path`, `ext`, `type`, `lang`.

```nim
let (res, _) = searchByField(sw, "title", "протокол")
let (res2, _) = searchByField(sw, "title", "\"совещание подрядчиков\"")   # a value with a space goes in quotes
```

### 12.2. `searchByPath`

```nim
proc searchByPath*(w: SearchWorker, pathPattern: string)
```

Documents whose path **starts** with `pathPattern` (the range `[pathPattern, pathPattern & "\xFF"]` over `SLOT_PATH`; the byte `0xFF` does not occur in UTF-8). Works for any characters and any path length; the order of results is undefined (the query is boolean); the window is `opts.maxResults`, paging is not possible.

* An empty pattern — all documents.
* The pattern is simply a string prefix, not a mask or a regular expression: `/data` will also capture `/data2/...`; for a directory, specify `"/data/"`.

```nim
let (res, st) = searchByPath(sw, "/home/maria/docs/2026/")
echo "Found in the 2026 directory: " & $st.totalEstimated
```

### 12.3. `searchByLang`

```nim
proc searchByLang*(w: SearchWorker, lang: string, limit: int = -1)
```

Documents with the label `lang` (term `L<lang>`, case matters). The default label is `stemLang` at the time of indexing (`"russian"`).

### 12.4. `searchByExtension`

```nim
proc searchByExtension*(w: SearchWorker, ext: string, limit: int = -1)
```

The extension is normalized: `"txt"`, `".txt"`, `"TXT"`, `".TXT"` → `.txt`. An empty string → term `E` — **documents without an extension**.

### 12.5. `searchByDateRange`, `searchBySize`

```nim
proc searchByDateRange*(w: SearchWorker, after, before: string)
proc searchBySize*(w: SearchWorker, minBytes, maxBytes: int64)
```

For the date format and the padding of short forms, see 10.3. All ranges are inclusive.

```nim
let (inMay, _)  = searchByDateRange(sw, "2026-05", "2026-05")        # all of May 2026
let (big, _)    = searchBySize(sw, 1_000_000, high(int64))          # larger than 1 MB
```

Edge cases: a document's size is the size of the **file** (or the string length for `indexDocument`); zero and negative bounds are allowed; a date range covers only documents that have an mtime set.

### 12.6. `searchCombined`

```nim
proc searchCombined*(w: SearchWorker, textQuery: string, ext: string = "",
                     dateAfter: string = "", dateBefore: string = "",
                     mode: SearchMode = smExact, limit: int = -1)
```

A text query in the given mode + optional filters (`filterQuery`: they do not affect the weight).

* If only `dateAfter` is given, the upper bound is `99991231235959`; if only `dateBefore`, the lower one is `00000000000000`.
* An **empty `textQuery`** yields an empty subquery: do not expect “all documents matching the filters” to be returned. For pure filtering use `searchByExtension`, `searchByDateRange`, or combine the constructors from 10.3 via `searchQuery`.

```nim
let (res, st) = searchCombined(sw, "протокол совещания", ext = "md",
                               dateAfter = "2026-06", mode = smPhrase, limit = 20)
```

---

## 13. Documents, Terms, Suggestions, Query Expansion

### 13.1. Reading documents

```nim
proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult]
proc getDocumentByPath*(w: SearchWorker, path: string): Option[SearchResult]
proc getDocumentData*(w: SearchWorker, docId: uint64): string
```

* `getDocument` returns `some` with `path`, `title`, `modified`, `lang`, `fileType`, `fileSize` filled in; `snippet` receives the **whole saved text** (up to 64 KiB) — it is not a snippet. `score`, `percent`, `rank` are zero. A nonexistent `docId` or any error → `none`.
* `getDocumentByPath` searches by the `H` term and calls `getDocument`; no document → `none`.
* `getDocumentData` — the saved text or `""`.
* The saved text is the **extracted** one, not the original: for HTML — without tags, for JSON — strings only, for windows-1251 — already in UTF-8.

```nim
let doc = getDocumentByPath(sw, "/home/maria/docs/протокол.md")
if isSome(doc):
  let d = get(doc)
  echo d.title & " (" & $d.fileSize & " bytes, modified " & d.modified & ")"
else:
  echo "Document not found"
```

### 13.2. Terms

```nim
proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string]
proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string]
proc getDocumentUniqueTermCount*(w: SearchWorker, docId: uint64): uint64
proc getDocumentLength*(w: SearchWorker, docId: uint64): uint64
```

* `getAllTerms` without a prefix returns the **entire** vocabulary, including internal terms (`H…`, `P…`, `E…`, `L…`, `S…`) — on large databases this is a great deal; always restrict `prefix`. `getAllTerms(sw, "E")` — all extensions, `getAllTerms(sw, "L")` — all languages.
* `getDocumentTerms` — the terms of a specific document (including internal ones); a nonexistent `docId` → `XapianCppError`.
* `getDocumentUniqueTermCount` — the number of unique terms; `getDocumentLength` — the sum of `wdf` (including the title boost of ×10 and ×2).

### 13.3. `autocomplete`

```nim
proc autocomplete*(w: SearchWorker, prefix: string, limit: int = 10): seq[string]
```

Index terms beginning with `prefix` (lowercase, in alphabetical order), without internal prefixes (those begin with capital letters).

Edge cases:

* The results are **stems**, not word forms: `кни` → `книг`, but `книги` returns nothing (the prefix is longer than the stem).
* Empty prefix → empty list; `limit ≤ 0` → empty list.
* Suggests across the whole database, without regard to filters.

```nim
echo autocomplete(sw, "охр", 5)       # @["охран", "охотник", ...] (depends on the corpus)
```

### 13.4. Matching terms, relevance feedback, expansion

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

* `getMatchingTerms` — query terms present in the document (a search is performed first; the termlist table is needed, incompatible with `DB_NO_TERMLIST`).
* `expandQuery` — terms from the `ESet` (pseudo-relevance feedback) based on a set of “relevant” documents; internal terms (beginning with `P E L T H S`) are filtered out. An empty set of documents gives an empty or nearly empty result.
* `searchWithExpansion` — two passes: the first `firstPassLimit` results are considered relevant; up to 5 expansion terms are taken from them; the final query is an `OR` of the original and new terms (that is, it **widens** the results).
  * No results from the first pass → `(empty, SearchStats())` with zero statistics is returned.
  * No suitable expansion terms → the outcome of the original query (without `snippetQuery`, the snippet taken from the beginning of the text).
  * Does not accept `first` or `sortMode`.
* `getMSetTermInfo` — weight debugging: for each query term — its frequency and weight in the results (window of `maxResults`). The keys are terms in index form.

```nim
let (res, st) = searchWithExpansion(sw, "охрана труда", smExact, firstPassLimit = 5, finalLimit = 30)
echo "Approximately found after expansion: " & $st.totalEstimated

for term, info in getMSetTermInfo(sw, "охрана труда"):
  echo term & ": freq=" & $info.freq & " weight=" & $info.weight
```

---

## 14. Geospatial Search

### 14.1. Writing coordinates

```nim
proc addGeoValue*(doc: var XapianDocument, lat, lon: float, slot: XapianSlot = SLOT_GEO)
proc indexDocumentWithGeo*(w: IndexWorker, path: string, content: string,
                           lat, lon: float, title: string = "", lang: string = ""): XapianDocId {.discardable.}
```

`indexDocumentWithGeo` is the same as `indexDocument`, plus a coordinate in `SLOT_GEO`. Bounds: latitude `[-90; 90]`, longitude `[-180; 180]`; otherwise `XapianCppError`. One point per document; a repeated call with the same path replaces the document (including its coordinate).

### 14.2. `searchByGeo`

```nim
proc searchByGeo*(w: SearchWorker, lat, lon: float, radiusMetres: float,
                  textQuery: string = "", mode: SearchMode = smExact,
                  limit: int = -1, sortByDistance: bool = true
                 ): (seq[SearchResult], SearchStats)
```

* Documents within a radius of `radiusMetres` meters along the great circle (`GreatCircleMetric`); `geoDistance` holds the distance in meters.
* `textQuery` (optional) is combined via `AND`.
* `sortByDistance = true` — sorting by increasing distance (text relevance does not affect the order); `false` — by weight (the source's weight is inversely proportional to the distance).
* Documents without `SLOT_GEO` are not found.
* According to the Xapian documentation, a zero maximum range in `LatLongDistancePostingSource` means “no limit”: `radiusMetres = 0` is not “this point only” but “all documents with a coordinate”. Do not use negative values.
* Uses the worker's `opts.weightScheme` and snippet options.

```nim
import docsWorker, strformat

indexDocumentWithGeo(idx, "poi://gombe-site", "Площадка Gombe, склад материалов", -4.3047, 15.2878,
                     title = "Склад Gombe")
indexDocumentWithGeo(idx, "poi://limete-site", "Площадка Limete, бетонный узел", -4.3830, 15.3560,
                     title = "Бетонный узел Limete")
commitIndex(idx)

let (res, _) = searchByGeo(asSearchWorker(idx), -4.3100, 15.2900, 10_000.0, "площадка")
for r in res:
  echo &"{r.title}: {r.geoDistance:.0f} m"
```

(If the reader is opened separately after `commitIndex`, use `newSearchWorker`; `asSearchWorker` is shown for brevity and must not be closed separately from the writer.)

---

## 15. Snippets, Highlighting, String Truncation

### 15.1. Manual snippet: `generateSnippet`

```nim
proc generateSnippet*(content: string, query: string = "", maxLen: int = 200): string
```

* `maxLen` — the maximum number of **characters** (runes), not bytes.
* If `query` is given: the first word (in query word order) found in the text case-insensitively (Unicode) is located; the window starts 50 bytes before the match (backing off to a character boundary); `…` is added at the start if the text is cut on the left, and at the end if it is cut on the right.
* If nothing is found or `query` is empty: the whole text (if not longer than `maxLen`) or the first `maxLen` characters + `…`.
* Empty `content` → `""`.
* In `search*`, the **stems** of the query words (`snippetTerms`) are passed instead of `query`. For regular Russian words the stem is a prefix of the word form, and the search works; for suppletive forms (`человек` / `люди`) there will be no match, and the snippet will start from the beginning of the text.
* If Unicode lowercasing changes the length of the string (rare characters such as `İ`), ASCII lowercasing is used — case-insensitivity for Cyrillic is then lost.
* The length of the manual snippet in `search*` is fixed — **200 characters**; `opts.snippetLength` applies only to native ones.
* Line breaks inside the snippet are preserved.

```nim
echo generateSnippet("Правила охраны труда на строительной площадке…", "охран", 40)
echo generateSnippet("", "что-то")                      # empty string
echo generateSnippet("короткий текст", "")              # the whole text
```

### 15.2. Native snippets (`useNativeSnippet`)

Enabled by `opts.useNativeSnippet = true` and require `indexPositions = true`. `MSet::snippet()` is called with the stemmer, the flags `SNIPPET_BACKGROUND_MODEL | SNIPPET_EXHAUSTIVE`, `<b>…</b>` highlighting and an ellipsis `...` (three dots). The length is `opts.snippetLength` **bytes**.

* The result is HTML (the text is escaped by Xapian), `snippetIsHtml = true`. The text formats (`ofPlain`, `ofCsv`, `ofJson`, `ofMarkdown`, `displayResults`) remove tags and decode entities (`plainSnippet`); `ofHtml` inserts the HTML as is and **ignores** `hiTerms`.
* The native snippet works on the saved 64 KiB of text.
* Only `search`, `searchWithExpansion` and `searchByGeo` pass the query stems for highlighting; in `searchBy*` and `searchCombined` native snippets are not enabled at all.
* With empty saved text, the manual path is used (the result is empty).

### 15.3. `highlightTerms`

```nim
proc highlightTerms*(text: string, terms: seq[string], color: ForegroundColor = fgYellow): string
```

Highlights with an ANSI color (`std/terminal`) the occurrences of the words `terms`, case-insensitively (including Cyrillic), in a single pass.

* Overlapping and adjacent matches are merged; damage to inserted escape sequences by short terms (`"1"`, `"m"`) is ruled out.
* Empty text or empty list → the text unchanged. Empty terms are ignored.
* **Substring** occurrences are highlighted: the term `кни` will highlight the beginning of `книга`, `книги`, and also matches in the middle of words.
* If the length changes after lowercasing, ASCII lowercasing is used (see 15.1).
* Pass words (or stems, as prefixes), not operators.

```nim
echo highlightTerms("Правила охраны труда", @["охран", "труд"], fgGreen)
```

### 15.4. `truncate`

```nim
proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string
```

Truncation by the number of **characters**; text not longer than `maxLen` is returned as is. `maxLen = 0` → only `ellipsis` (for non-empty text). Cyrillic is not broken in the middle of a character.

---

## 16. Formatting and Exporting Results

### 16.1. `formatResults`

```nim
proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string
```

| Format | Contents | Specifics and edge cases |
|--------|----------|--------------------------|
| `ofPlain` | `[N] path (P%)`, a line with the snippet, `---` | `N = rank + 1`; snippet without tags; line breaks in the snippet are preserved; `hiTerms` are not used |
| `ofTable` | a header and rows `№ % path title` | path is truncated to 48, title to 28 characters; **the snippet is not output** |
| `ofJson` | a `pretty` array of objects | fields: `docId, rank, path, title, score, percent, snippet, modified, size, lang, type, geoDistance, matchingTerms`; **`rank` is zero-based** (in other formats `rank + 1`); empty results → `[]` |
| `ofCsv` | header `rank,percent,path,title,score,snippet` | the fields `path`, `title`, `snippet` are quoted (`"` is doubled); line breaks in the snippet remain inside the quotes (allowed by RFC 4180, but simple line-based parsers will break); `score` — 4 decimal places |
| `ofHtml` | `<ol class="xapian-results">` with a list of `<li>` | `path` and `title` are escaped; the snippet is ready-made HTML or escaped text with `<mark>` around `hiTerms`; empty results → an empty `<ol>` |
| `ofMarkdown` | a third-level heading `[N] title` with the percentage, a `**Path:**` line, a `>` quote | the snippet is collapsed into one line; `hiTerms` are wrapped in `**…**` |

Edge cases:

* `href` in `ofHtml` is the value of `path` after escaping, but **without URL encoding and without a scheme check**. If untrusted URIs (`javascript:...`, from `indexDocument`) get into `path`, the page becomes vulnerable. Filter schemes on your side.
* `ofHtml` and `hiTerms`: highlighting works on the escaped text; if the string length changes after lowercasing, highlighting is skipped; with partially overlapping ranges, the second part is discarded.
* `ofMarkdown`: the substitution `replace(snip, t, "**" & t & "**")` is case-sensitive and sequential — if one term contains another, nested `****` results. The title and path are not escaped: a backtick in the path will break `` `…` ``.
* An empty `results` gives an empty string for `ofPlain`/`ofTable` (for `ofTable` — only the header).

```nim
let (res, stats) = search(sw, "охрана труда")
echo formatResults(res, ofPlain)
```

Example `ofPlain` output:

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
* `displayResults` — a summary for the terminal: `🔍 Найдено: ~N | Показано: K | Время: X.Xмс` (found, shown, time in ms), if present — the line `📝 Возможно, вы искали: "…"` (“did you mean”), then a separator, the results (`[number] path (percent%)` and the snippet with ANSI highlighting of `hiTerms`) and a separator. Designed for a terminal with UTF-8 and emoji support.

```nim
let (res, st) = search(sw, "охрана труда")
displayResults(res, st, @["охран", "труд"])
```

### 16.3. Export

```nim
proc exportResults*(results: seq[SearchResult], filePath: string, fmt: OutputFormat = ofJson)
proc saveReport*(results: seq[SearchResult], stats: SearchStats, filePath: string)
```

* `exportResults` writes `formatResults` to a file (**overwriting**); I/O errors (`IOError`) are not translated into `XapianCppError`.
* `saveReport` writes JSON: a `stats` object (estimates, time, corrected query, maximum weight) and a `results` array in `ofJson` format.

```nim
exportResults(res, "/tmp/results.csv", ofCsv)
saveReport(res, st, "/tmp/report.json")
```

### 16.4. `escapeHtml`

```nim
proc escapeHtml*(text: string): string
```

Escapes `& < > "`; the apostrophe is **not** escaped. Suitable for text and for attribute values in double quotes.

---

## 17. Client-side Aggregation, Sorting and Pagination

All functions operate on an **already obtained** `seq[SearchResult]` (usually a single result window).

```nim
proc groupByField*(results: seq[SearchResult], field: string): Table[string, seq[SearchResult]]
proc countByField*(results: seq[SearchResult], field: string): Table[string, int]
proc sortResults*(results: var seq[SearchResult], mode: SortMode)
proc filterByScore*(results: seq[SearchResult], minPercent: int = 0, minScore: float = 0.0): seq[SearchResult]
proc paginateResults*(results: seq[SearchResult], page: int, perPage: int): seq[SearchResult]
proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult]
proc topN*(results: seq[SearchResult], n: int): seq[SearchResult]
```

| Function | Behavior and edge cases |
|----------|-------------------------|
| `groupByField` / `countByField` | field: `"ext"`/`"type"` → `fileType`; `"lang"` → `lang`; `"modified"` → `yyyyMMdd` (first 8 characters of the date); any other → the value of `r.metadata[field]` or `"unknown"` (since `metadata` is not filled in by the module, this is always `"unknown"` unless you have filled it in yourself). The key is an empty string if the document has an empty value |
| `sortResults` | local **stable** sort of the window: `smRelevance` — by `score` descending; `smAlpha*` — by path; `smDate*` — by `modified` (strings); `smSize*` — by `fileSize`; `smGeoProximity` — by `geoDistance` (without geo all are zeros, the order is preserved) |
| `filterByScore` | keeps results with `percent ≥ minPercent` and `score ≥ minScore`; with `wsBool` and other degenerate schemes it will cut off everything if a non-zero threshold is set |
| `paginateResults` | pages start at **1**; `page < 1` is treated as the first; out of bounds → `@[]`; `perPage` must be > 0 |
| `deduplicateByPath` | keeps the first occurrence of each path (useful after merging result sets) |
| `topN` | the first `n` (or all, if there are fewer); `n` must be ≥ 0 |

The fundamental difference from server-side sorting: `sortResults` does not change **which** documents made it into the window. If you need the whole result set sorted by date, set `sortMode` in `search`.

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

## 18. Utilities and Database Information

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

| Function | Notes |
|----------|-------|
| `stemWord` | the stem of a word by the worker's stemmer; handy for checking how a word is stored in the index: `stemWord(sw, "кошки")` → `кошк` |
| `getIndexStats` | `terms` is counted by a **full pass over the vocabulary** (O(N)) — expensive on large databases; `docs` — via the write handle (for an exact number after deletions — `getDocCountFresh`) |
| `printIndexStats` | prints documents, terms, average and total length |
| `getDatabaseInfo` | `uuid` — `""` for in-memory; `hasPositions` — whether the database stores positions (for the database as a whole) |
| `validateIndex` | `true` if there is more than zero documents; this is **not** an integrity check (for that — `checkIndex`) |
| `getSupportedExtensions` | default extensions (without the dot) |
| `getStemLanguages` | a string with the languages available in Xapian (the separator is set by Xapian) |
| `iterateMetadataKeys` | keys of user metadata with the prefix |
| `iterateSynonymKeys`, `getSynonyms` | in a database without synonym support (in-memory) — empty lists |
| `xapianVersion`, `xapianVersionTuple` | `"2.2.1"` and `(2, 2, 1)` |

```nim
echo "Xapian " & xapianVersion()
echo stemWord(sw, "строительство")
let info = getDatabaseInfo(sw)
echo "Documents: " & $info.docs & ", UUID: " & info.uuid
```

---

## 19. Recipes

### 19.1. A service: periodic synchronization + live search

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
    echo "Directory unavailable, synchronization skipped"
    return
  let rep = indexDirectoryIncremental(idx, DocsDir)
  echo "+" & $rep.added & " ~" & $rep.updated & " -" & $rep.removed
  discard reopen(sw)                     # the reader picks up the new revision

proc ask(q: string) =
  try:
    let (res, st) = search(sw, q)
    displayResults(res, st)
  except XapianCppError:
    discard reopen(sw)                   # DatabaseModifiedError → one retry
    let (res, st) = search(sw, q)
    displayResults(res, st)

syncOnce()
ask("охрана труда")
close(sw)
close(idx)
```

### 19.2. Changing the stemmer language

Stems are stored in the index, so changing `stemLang` requires reindexing:

```nim
var opts = defaultIndexOptions()
opts.stemLang = "french"
let idx = newIndexWorker("/var/lib/myindex", opts)
clearIndex(idx)                          # WARNING: deletes the entire database directory
discard indexDirectory(idx, "/home/maria/docs")
close(idx)
```

Afterwards, open readers with the same language: `newSearchWorker(path, "french")`.

### 19.3. Search as you type

```nim
proc suggest(sw: SearchWorker, typed: string): seq[SearchResult] =
  # The last word is a prefix, the words before it are mandatory.
  let (res, _) = search(sw, typed, smFuzzy, limit = 10)
  result = res

echo autocomplete(sw, "охр", 8)          # word completion options (stems)
let r = suggest(sw, "правила охран")
```

### 19.4. Searching only titles of a certain type

```nim
let (res, _) = search(sw, "title:протокол AND ext:md AND NOT черновик", smBoolean, sortMode = smDateDesc)
```

### 19.5. HTML results page

```nim
sw.opts.useNativeSnippet = true          # snippets with <b>…</b>, already escaped
let (res, _) = search(sw, "охрана труда")
writeFile("/tmp/results.html",
          "<!doctype html><meta charset=\"utf-8\">" & formatResults(res, ofHtml))
```

If a path may contain untrusted URIs, filter the results beforehand (see the note on `ofHtml`).

### 19.6. Indexing without positions to save space

```nim
var opts = defaultIndexOptions()
opts.indexPositions = false              # smaller database; phrases/NEAR/native snippets unavailable
let idx = newIndexWorker("/var/lib/small-index", opts)
```

Remember: `smPhrase`, `smNear` and quoted phrases will return **empty results** without an error.

### 19.7. Checking document identity

```nim
let p = "/home/maria/docs/a.txt"
echo pathHash(p)                         # F01BA8C8C4517CB4
echo findDocIdByPath(idx, p)             # 0 if not indexed
```

---

## 20. Summary Table of Edge Cases

| # | Situation | Result |
|---|-----------|--------|
| 1 | Empty query or one without any letters or digits (`""`, `"!!!"`) | empty results, not an error |
| 2 | Dangling operator in `smBoolean` | `XapianCppError` |
| 3 | `smPhrase`/`smNear` on a database without positions | empty results |
| 4 | Query in `smBoolean` with English `or/and/not` as words | treated as operators |
| 5 | `limit = 0` or negative | replaced by `maxResults` |
| 6 | `first` greater than the number of matches | empty list, statistics filled in |
| 7 | Different spellings of a path (`a.txt`, `./a.txt`, absolute) | different documents |
| 8 | Path > 240 bytes | indexed, but `path:` does not find it; `searchByPath` does |
| 9 | File < 2 bytes, binary, empty | `indexFile` → `false` |
| 10 | File became empty after indexing | the old document remains |
| 11 | `indexFile` on a file with a “foreign” extension | indexed (the extension list is not checked) |
| 12 | `indexDirectory` on a nonexistent directory | `0`, without an error |
| 13 | `indexDirectoryIncremental` on an inaccessible directory with `removeMissing` | all documents of the prefix are deleted |
| 14 | `deleteByPathPrefix("")` | deletes everything |
| 15 | `deleteByPathPrefix("/data")` | also affects `/data2/...` |
| 16 | `clearIndex` | the entire database directory is deleted |
| 17 | `newIndexWorker(":memory:")` | a directory `:memory:` is created; use `newInMemoryWorker` |
| 18 | A second writer on the same database | `XapianCppError` (lock) |
| 19 | A reader has fallen behind the writer | `XapianCppError` → `reopen` and retry |
| 20 | Stemmer language of search ≠ that of indexing | fewer matches; reindexing/the correct language needed |
| 21 | File not in UTF-8 (cp1251) | decoded (`fallbackCp1251`); KOI8-R/cp866 — garbage |
| 22 | UTF-16 without BOM | considered binary, skipped |
| 23 | Null bytes after the 8192nd byte | indexing is cut off at the first null |
| 24 | `&mdash;`, `&laquo;` in HTML | remain literally |
| 25 | A lone `<` in HTML/XML | eats text up to the nearest `>` |
| 26 | Short date forms (`"2024"`, `"2024-05"`) | padded automatically, the upper bound is inclusive |
| 27 | `searchByExtension("")` | documents without an extension |
| 28 | `searchCombined` with an empty `textQuery` | does not return “everything matching the filters” |
| 29 | `searchByGeo` with radius `0` | no radius limit (per the Xapian documentation) |
| 30 | `smGeoProximity` in `search` | silently = relevance |
| 31 | Native snippet + `ofHtml` | HTML is inserted as is, `hiTerms` are ignored |
| 32 | `path` with the `javascript:` URI scheme in `ofHtml` | XSS risk: filtering needed |
| 33 | `getDocument` on a nonexistent id | `none` |
| 34 | `deleteDocumentById` on a nonexistent id | `XapianCppError` |
| 35 | `getAllTerms` without a prefix on a large database | huge result |
| 36 | `autocomplete` with a prefix longer than the stem | empty |
| 37 | Synonyms are set, but search “does not see” them | the modes do not enable `FLAG_SYNONYM` |
| 38 | `wsBool`/`wsCoord` and sorting by relevance | degenerate scores |
| 39 | Closed worker | `XapianCppError` on any operation |
| 40 | `close` on an `asSearchWorker` reader | may close the shared database |
| 41 | `compactIndex` without `noRenumber` | `docId`s change |
| 42 | Time zone change/clock change | incremental indexing reindexes files |
| 43 | Two edits of a file within one second without a size change | not noticed by incremental indexing |
| 44 | A single word in `smPhrase`/`smNear` | like `smExact` |
| 45 | Stop words in an `smExact` query | mandatory (not discarded) |
| 46 | English words with the Russian stemmer | not stemmed |
| 47 | A word beyond the first 64 KiB of a file | found, but not shown in the snippet |
| 48 | `ofJson.rank` | zero-based (in other formats `rank + 1`) |
| 49 | `queryTimeMs` | CPU time of `getMSet` |
| 50 | `chunkSize`, `sortSlot` | not used |

---

## 21. Observations on the Code (for the Maintainer)

This section does not concern the API; it records what is discovered on careful reading and will be useful during further development.

### 21.1. Unused elements

* `IndexOptions.chunkSize`, the `sortSlot` parameter in `searchQuery`, the fields `IndexWorker.sortMode` and `IndexWorker.qparser` (for `IndexWorker` the parser is built anew for every query) — take no part in the logic.
* `PREFIX_TYPE` is not indexed; `type:` is a synonym of `ext:`.
* `SearchResult.metadata` is never filled in by the module (used only by `groupByField`/`countByField` as a fallback).
* `setupQueryParserW` (a parser not bound to a database) is needed only for `IndexWorker.qparser`.

### 21.2. Inconsistencies in the application of `opts`

* `opts.weightScheme` is taken into account by `search`, `searchWithExpansion`, `searchByGeo`; it is not taken into account by `searchByField`, `searchByLang`, `searchByExtension`, `searchByDateRange`, `searchBySize`, `searchCombined`, `searchByPath` (always `wsBM25`), or by `getMSetTermInfo`.
* Native snippets are enabled per `opts` only in `search`, `searchWithExpansion`, `searchByGeo`.

### 21.3. Functional gaps

* Synonyms and spelling correction do not affect the query itself: the `FLAG_SYNONYM`/`FLAG_AUTO_SYNONYMS` flags are needed (synonyms), as well as applying `correctedQuery` in the calling code.
* `searchCombined` with an empty `textQuery` does not work as “filters only”.
* `indexFile` does not delete the stale document if the file has become unsuitable for indexing.
* `smGeoProximity` in `search` is unreachable without `geoKeyMaker`.
* `ofHtml`: no URI scheme check in `href`; `ofMarkdown`: no escaping.
* `deleteByPathPrefix`: no protection against an empty prefix or against crossing directory boundaries.
* `indexDirectoryIncremental`: no protection against mass deletion when the directory is inaccessible.
* Exceptions from the query constructors are not translated into `XapianCppError`.
* `stripMarkup`: simplistic tag parsing (a lone `<`, `>` in attributes, CDATA).

### 21.4. Improvement ideas

1. Normalize the path (`absolutePath` + `normalizedPath`) in one place before computing the hash.
2. Add a `first`/`sortMode`/`scheme` parameter to `searchBy*`, or build them on a common `searchQueryEx`.
3. Enable `FLAG_SYNONYM` in the `smBoolean`/`smFuzzy` modes via an option.
4. A “mass deletion” lock: a threshold on the share of documents deleted in `indexDirectoryIncremental`.
5. An explicit `w.closed` check in public procedures with a clear error message.

---

## 22. Alphabetical API Index

| Name | Section |
|------|---------|
| `addGeoValue` | 14.1 |
| `addQueryFields (internal)` | 4.2 |
| `addSpelling` | 9.7 |
| `addSynonym` | 9.7 |
| `analyzeText (internal)` | 10.1 |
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
| `SLOT_* / PREFIX_* (constants)` | 4.1, 4.2 |
| `SortMode` | 5.2 |
| `sortResults` | 17 |
| `stemWord` | 18 |
| `stripMarkup (internal)` | 8.4 |
| `SyncReport` | 5.8 |
| `termExists` | 7.7 |
| `topN` | 17 |
| `translateXapian (template)` | 6.1 |
| `truncate` | 15.4 |
| `utf16ToUtf8` | 8.3 |
| `validateIndex` | 18 |
| `WeightScheme` | 5.4 |
| `XapianCppError` | 6.1 |
| `xapianVersion` | 18 |
| `xapianVersionTuple` | 18 |

---

*End of reference.*

