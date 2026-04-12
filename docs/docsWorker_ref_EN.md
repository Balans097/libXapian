# docsWorker.nim — Reference Guide

High-level API for indexing and full-text search via Xapian 1.4.x.

**Compilation:** `nim cpp -d:release` — flags `-lxapian` are automatically linked via `libXapian.nim`.

## Architecture

```
docsWorker.nim
├── C++ → Nim exception bridge   (raiseIfXapianError, XapianCppError)
├── IndexWorker                  (write + search via WritableDatabase)
├── SearchWorker                 (read-only, parallel-safe)
├── IndexOptions                 (indexing settings)
├── SearchResult / SearchStats   (search results)
└── Utilities                    (formatting, sorting, pagination)
```

## Document Value Slots

| Constant | Slot # | Content |
|----------|--------|---------|
| `SLOT_PATH` | 0 | Document path / URI |
| `SLOT_MTIME` | 1 | Modification time `"yyyyMMddHHmmss"` |
| `SLOT_SIZE` | 2 | File size (sortable-encoded double) |
| `SLOT_TITLE` | 3 | Title / filename without extension |
| `SLOT_LANG` | 4 | Language (ISO code, e.g. `"russian"`) |
| `SLOT_TYPE` | 5 | Extension / MIME-type (e.g. `".md"`) |

## Boolean Term Prefixes

| Constant | Prefix | Purpose |
|----------|--------|---------|
| `PREFIX_EXT` | `"E"` | File extension |
| `PREFIX_LANG` | `"L"` | Language |
| `PREFIX_TYPE` | `"T"` | Type |
| `PREFIX_HASH` | `"H"` | Path hash (unique document key) |
| `PREFIX_TITLE` | `"S"` | Title (Subject, as in Omega) |

> **Note:** `PREFIX_PATH` (`"P"`) is intentionally *not* used as a Boolean term: Cyrillic and long paths exceed Xapian's 245-byte limit. Paths are stored in `SLOT_PATH` (value slot). Document uniqueness is ensured via `PREFIX_HASH`.

---

## C++ → Nim Exception Bridge

Xapian throws C++ exceptions that are not caught by standard Nim `except`. The bridge is implemented via a `{.emit.}` block with a `thread_local` buffer:

```nim
type XapianCppError* = object of CatchableError
  ## Nim wrapper over Xapian::Error. Catchable with regular except.

proc raiseIfXapianError*() {.inline.}
  ## Call after indexTextSafe / replaceDocumentSafe.
  ## If C++ caught an error — throws XapianCppError with description text.
```

**Usage pattern:**
```nim
indexTextSafe(tg, text, 1, "")
raiseIfXapianError()
```

---

## Enumerations

### SearchMode

| Value | Description |
|-------|-------------|
| `smExact` | AND over stemmed forms of all query words |
| `smPhrase` | Exact phrase (words in sequence) |
| `smBoolean` | Boolean syntax: `AND`, `OR`, `NOT`, `+`, `-` |
| `smFuzzy` | Wildcard `*`, partial match, spell correction |
| `smNear` | Words nearby (NEAR operator) |

### SortMode

| Value | Description |
|-------|-------------|
| `smRelevance` | By BM25 weight descending (default) |
| `smDateAsc` | By modification date, oldest first |
| `smDateDesc` | By modification date, newest first |
| `smSizeAsc` | By file size, smallest first |
| `smSizeDesc` | By file size, largest first |
| `smAlphaAsc` | By path A→Z |
| `smAlphaDesc` | By path Z→A |

### OutputFormat

| Value | Description |
|-------|-------------|
| `ofTable` | Aligned table for terminal output |
| `ofJson` | JSON array of objects |
| `ofCsv` | CSV with header row |
| `ofHtml` | HTML `<ol>` list |
| `ofMarkdown` | Markdown `###` headers |
| `ofPlain` | Plain text |

### WeightScheme

| Value | Description |
|-------|-------------|
| `wsBM25` | BM25 — recommended by default |
| `wsBM25Plus` | BM25+ — better for long documents |
| `wsTfIdf` | TF-IDF |
| `wsBool` | Boolean (all matches = weight 1) |
| `wsTrad` | Traditional Okapi |
| `wsDLH` | DLH |
| `wsDPH` | DPH |

---

## Data Types

### IndexOptions

Indexing settings. Create via `defaultIndexOptions()` and modify needed fields.

```nim
IndexOptions* = object
  stemLang*:       string    # Stemmer language: "russian", "english", etc.
  maxResults*:     int       # Default maximum search results
  chunkSize*:      int       # Chunk size when reading files (bytes)
  ignoreHidden*:   bool      # Skip hidden files/directories (starting with ".")
  followSymlinks*: bool      # Follow symbolic links
  extensions*:     seq[string]  # Whitelist of extensions (no dot: "txt", "md")
  ignoreDirs*:     seq[string]  # Directory names to skip
  minFileSize*:    int64     # Minimum file size (0 = no limit)
  maxFileSize*:    int64     # Maximum file size (0 = no limit)
  weightScheme*:   WeightScheme  # Weighting scheme
  indexPositions*: bool      # Index term positions (required for smPhrase)
```

**Default extensions:** `txt md rst org html htm xml json yaml yml toml csv tsv nim py js ts go rs c cpp h hpp java kt cs rb php swift lua sh bash zsh fish sql r`

**Default ignored directories:** `.git .hg .svn node_modules .venv venv __pycache__ .idea .vscode build dist _build`

### SearchResult

```nim
SearchResult* = object
  docId*:    uint64              # Numeric document ID in Xapian database
  path*:     string              # Path / URI (from SLOT_PATH)
  title*:    string              # Title (from SLOT_TITLE)
  snippet*:  string              # Text snippet (up to 200 Unicode chars)
  score*:    float               # BM25 weight
  percent*:  int                 # Relevance percentage [0..100]
  rank*:     uint64              # Position in results (0-based)
  fileSize*: int64               # File size in bytes
  modified*: string              # Modification date "yyyyMMddHHmmss"
  lang*:     string              # Language (from SLOT_LANG)
  fileType*: string              # Extension (from SLOT_TYPE)
  metadata*: Table[string, string]  # Additional metadata
```

### SearchStats

```nim
SearchStats* = object
  totalLower*:     uint64   # Lower bound estimate of matches
  totalEstimated*: uint64   # Estimated number of matches
  totalUpper*:     uint64   # Upper bound estimate of matches
  returnedCount*:  int      # Actually returned results count
  queryTimeMs*:    float    # Query time in milliseconds
  correctedQuery*: string   # Corrected query (spell correction)
  maxWeight*:      float    # Maximum weight in result set
```

---

## IndexWorker

```nim
IndexWorker* = ref object
  dbPath*:   string                # Path to database directory
  db*:       XapianWritableDatabase
  opts*:     IndexOptions
  stem*:     XapianStem
  tgen*:     XapianTermGenerator
  qparser*:  XapianQueryParser
  sortMode*: SortMode
```

> Opens `WritableDatabase` — only one instance per database at a time.

## SearchWorker

```nim
SearchWorker* = ref object
  dbPath*:  string
  db*:      XapianDatabase         # Read-only
  opts*:    IndexOptions
  stem*:    XapianStem
  qparser*: XapianQueryParser
```

> Opens `Database` (read-only) — multiple instances can be opened in parallel.

---

## Initialization

### Default Options

```nim
proc defaultIndexOptions*(): IndexOptions
  ## Returns IndexOptions with sensible default values.
```

### Creating Workers

```nim
proc newIndexWorker*(path: string,
                     opts: IndexOptions = defaultIndexOptions()): IndexWorker
  ## Opens or creates Xapian database for writing.
  ## path — database directory (DB_CREATE_OR_OPEN).

proc newSearchWorker*(path: string, stemLang: string = "russian"): SearchWorker
  ## Opens database read-only.

proc newInMemoryWorker*(opts: IndexOptions = defaultIndexOptions()): IndexWorker
  ## In-memory database — for testing. dbPath = ":memory:".
  ## getDocCountFresh is unavailable for in-memory databases.

proc close*(w: IndexWorker)
  ## commit + close WritableDatabase.

proc close*(w: SearchWorker)
  ## Closes Database.
```

**Example:**
```nim
var opts = defaultIndexOptions()
opts.stemLang     = "russian"
opts.weightScheme = wsBM25

let w = newIndexWorker("my_index", opts)
defer: w.close()
```

---

## Statistics and Metadata

```nim
proc getDocCount*(w: IndexWorker): uint64
  ## Counter from WritableDatabase — cached. May be stale after deletion.

proc getDocCount*(w: SearchWorker): uint64

proc getDocCountFresh*(w: IndexWorker): uint64
  ## Fresh counter — opens separate XapianDatabase from disk.
  ## Use after deleteDocument for accurate value.
  ## Unavailable for in-memory databases.

proc getAverageLength*(w: SearchWorker): float
proc getLastDocId*(w: IndexWorker): uint64

proc getMetadata*(w: IndexWorker, key: string): string
proc setMetadata*(w: IndexWorker, key: string, value: string)

proc termExists*(w: SearchWorker, term: string): bool
proc getTermFreq*(w: SearchWorker, term: string): uint64

proc getSpellingSuggestion*(w: SearchWorker, word: string): string
  ## Spell correction (Xapian 1.4.x: get_spelling_suggestion).

proc validateIndex*(w: IndexWorker): bool
proc validateIndex*(w: SearchWorker): bool
  ## true if database contains at least one document.

proc commitIndex*(w: IndexWorker)
  ## Explicit commit without closing database.
```

---

## File Indexing

### Filesystem Scanning

```nim
proc scanFiles*(path: string, recursive: bool = true,
                opts: IndexOptions = defaultIndexOptions()): seq[string]
  ## Returns list of files respecting opts.ignoreHidden, opts.ignoreDirs,
  ## opts.followSymlinks, opts.minFileSize, opts.maxFileSize.

proc filterByExtension*(files: seq[string], exts: seq[string]): seq[string]
  ## Filters by extensions (no dot, case-insensitive).

proc shouldSkip*(filePath: string, opts: IndexOptions): bool
  ## true if file should be skipped per opts rules.

proc extractText*(filePath: string): string
  ## Extracts text from file. HTML/XML: strips tags.
  ## JSON: extracts string values. Others: returns raw content.
```

### Indexing a Single File

```nim
proc indexFile*(w: IndexWorker, filePath: string): bool
  ## Indexes one file from disk.
  ## false if file skipped by shouldSkip, doesn't exist,
  ## contains < 2 bytes of text, or Xapian error occurred.
  ## Uniqueness ensured via PREFIX_HASH & hash(filePath).
```

### Indexing Directories

```nim
proc indexDirectory*(w: IndexWorker, dirPath: string,
                     recursive: bool = true): int
  ## Indexes all eligible files. Returns count of successfully
  ## indexed files. Automatically calls commit at end.

proc indexDirectoryProgress*(w: IndexWorker, dirPath: string,
                              recursive: bool = true,
                              onProgress: proc(done, total: int,
                                               path: string)): int
  ## Same, but calls onProgress after each file.
  ## onProgress called regardless of indexFile result.
```

**Progress example:**
```nim
let count = w.indexDirectoryProgress("/home/user/docs", recursive = true,
  proc(done, total: int, path: string) =
    stdout.write &"\r{done}/{total} {splitFile(path).name}"
    stdout.flushFile())
echo ""
```

### Indexing Arbitrary Content

```nim
proc indexDocument*(w: IndexWorker, path: string, content: string,
                    title: string = "", lang: string = ""): XapianDocId {.discardable.}
  ## Indexes arbitrary document (URI + text).
  ## path used as URI and uniqueness key (via hash(path)).
  ## If document with same path exists — replaces it.

proc indexStrings*(w: IndexWorker, docs: seq[(string, string)])
  ## Indexes set of (uri, content). commit at end.
```

**Example:**
```nim
w.indexStrings(@[
  ("wiki:xapian", "Xapian — open-source search library"),
  ("doc:readme",  "# README\n\nProject description..."),
])
```

---

## Document Deletion

```nim
proc deleteDocument*(w: IndexWorker, path: string): bool {.discardable.}
  ## Deletes document by path/URI. true if document existed.
  ## Search via PREFIX_HASH & hash(path) — stable ASCII term,
  ## independent of path length or Cyrillic characters.
  ## After call, use getDocCountFresh for accurate counter.

proc deleteDocumentById*(w: IndexWorker, docId: uint64)
  ## Deletes document by numeric ID. Automatically calls commit.

proc clearIndex*(w: IndexWorker)
  ## Completely recreates database: commit → close → removeDir → create.
```

---

## Search

### Basic Search Functions

```nim
proc search*(w: SearchWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance
            ): (seq[SearchResult], SearchStats)
  ## Main search function for SearchWorker.
  ## limit = -1 → uses opts.maxResults.

proc search*(w: IndexWorker, queryStr: string,
             mode: SearchMode = smExact,
             first: int = 0, limit: int = -1,
             sortMode: SortMode = smRelevance
            ): (seq[SearchResult], SearchStats)
  ## Search via IndexWorker (opens temporary read-only Database).
```

**Example:**
```nim
let (results, stats) = sw.search("search library", smBoolean, limit = 10)
echo &"Found: ~{stats.totalEstimated}"
for r in results:
  echo &"[{r.rank+1}] {r.path} ({r.percent}%)"
```

### Specialized Search

```nim
proc searchByField*(w: SearchWorker, field, value: string,
                    limit: int = -1): (seq[SearchResult], SearchStats)
  ## Search by QueryParser field: field:value.
  ## Supported fields: "path", "ext", "lang", "type", "title".

proc searchByPath*(w: SearchWorker,
                   pathPattern: string): (seq[SearchResult], SearchStats)
  ## Search via SLOT_PATH using newQueryValueGe.

proc searchByExtension*(w: SearchWorker, ext: string,
                        limit: int = -1): (seq[SearchResult], SearchStats)
  ## Search by extension (with or without dot: ".md" or "md").

proc searchByDateRange*(w: SearchWorker,
                        after, before: string): (seq[SearchResult], SearchStats)
  ## Search by date range. Format: "yyyyMMddHHmmss".

proc searchBySize*(w: SearchWorker,
                   minBytes, maxBytes: int64): (seq[SearchResult], SearchStats)
  ## Search by file size range.

proc searchCombined*(w: SearchWorker, textQuery: string,
                     ext: string = "", dateAfter: string = "",
                     dateBefore: string = "",
                     mode: SearchMode = smExact,
                     limit: int = -1): (seq[SearchResult], SearchStats)
  ## Text query + optional extension filter and date range.
```

### Low-Level Search

```nim
proc searchQuery*(db: XapianDatabase, query: XapianQuery,
                  first: int = 0, maxItems: int = 50,
                  checkAtLeast: int = 0,
                  sortMode: SortMode = smRelevance,
                  sortSlot: XapianSlot = SLOT_MTIME,
                  scheme: WeightScheme = wsBM25
                 ): (seq[SearchResult], SearchStats)
  ## Search with ready-made XapianQuery object.
```

### Query Building

```nim
proc andQuery*(a, b: XapianQuery): XapianQuery
proc orQuery*(a, b: XapianQuery): XapianQuery
proc andNotQuery*(a, b: XapianQuery): XapianQuery
proc filterQuery*(main, filter: XapianQuery): XapianQuery

proc buildValueRangeQuery*(slot: XapianSlot, lo, hi: string): XapianQuery
proc buildValueGeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildValueLeQuery*(slot: XapianSlot, value: string): XapianQuery
proc buildDateRangeQuery*(after, before: string): XapianQuery
proc buildSizeRangeQuery*(minBytes, maxBytes: int64): XapianQuery
proc buildExtensionQuery*(ext: string): XapianQuery
proc buildFieldQuery*(qp: var XapianQueryParser, field, value: string): XapianQuery

proc parseQueryString*(w: SearchWorker, raw: string,
                       mode: SearchMode = smBoolean): XapianQuery
  ## Parses query string via worker's QueryParser.
```

---

## Access to Individual Documents

```nim
proc getDocument*(w: SearchWorker, docId: uint64): Option[SearchResult]
  ## Returns document by ID or none if not found.

proc getAllTerms*(w: SearchWorker, prefix: string = ""): seq[string]
  ## All terms in index, optionally filtered by prefix.
  ## Example: getAllTerms("E") → all file extensions.

proc getDocumentTerms*(w: SearchWorker, docId: uint64): seq[string]
  ## All terms of a specific document.
```

---

## Query Expansion (ESet / Pseudo-Relevance Feedback)

```nim
proc expandQuery*(w: SearchWorker, query: XapianQuery,
                  relevantDocIds: seq[uint64],
                  maxTerms: int = 10): seq[string]
  ## Returns terms for query expansion based on ESet.
  ## relevantDocIds — docIds of documents considered relevant.
  ## Boolean terms (E, L, T, H, S) automatically filtered out.
  ## Requests maxTerms*3 candidates, returns maxTerms clean words.
```

**Example:**
```nim
let (results, _) = sw.search("search", smExact, limit = 3)
let docIds = results.mapIt(it.docId)
let baseQ  = sw.parseQueryString("search", smExact)
let terms  = sw.expandQuery(baseQ, docIds, maxTerms = 8)
# terms = @["library", "index", "term", ...]
```

---

## Spelling and Stemming

```nim
proc addSpelling*(w: IndexWorker, word: string, freq: int = 1)
  ## Adds word to spelling database.

proc addSynonym*(w: IndexWorker, term: string, synonym: string)
  ## Adds synonym.

proc stemWord*(w: IndexWorker, word: string): string
proc stemWord*(w: SearchWorker, word: string): string
  ## Stems word via worker's stemmer.

proc getStemLanguages*(): string
  ## List of supported stemmer languages, space-separated.
```

---

## Snippets and Highlighting

```nim
proc generateSnippet*(content: string, query: string = "",
                      maxLen: int = 200): string
  ## Generates snippet from text. If query given — tries to find
  ## search terms and return context around them.
  ## maxLen — in Unicode characters (not bytes).

proc highlightTerms*(text: string, terms: seq[string],
                     color: ForegroundColor = fgYellow): string
  ## Highlights terms in text via ANSI escape codes.

proc truncate*(text: string, maxLen: int, ellipsis: string = "…"): string
  ## Truncates string to maxLen bytes with suffix.
```

---

## Utility Functions

```nim
proc pathToAscii*(path: string): string
  ## Encodes path to ASCII-compatible form via percent-encoding.
  ## Bytes outside 0x21..0x7E replaced with %XX.
  ## Used internally when adding Boolean terms.

proc xapianVersion*(): string
  ## Xapian version as string "1.4.30".

proc xapianVersionTuple*(): tuple[major, minor, rev: int]
  ## Xapian version as tuple.

proc getSupportedExtensions*(): seq[string]
  ## List of extensions from defaultIndexOptions().

proc getIndexStats*(w: IndexWorker): tuple[docs: uint64, avgLen: float, terms: int64]
  ## Index statistics: document count, average length, unique term count.
  ## docs read from WritableDatabase (cached).

proc printIndexStats*(w: IndexWorker)
  ## Prints statistics to stdout.
```

---

## Result Formatting

```nim
proc formatResults*(results: seq[SearchResult], fmt: OutputFormat,
                    hiTerms: seq[string] = @[]): string
  ## Formats results in chosen format.

proc printResults*(results: seq[SearchResult], fmt: OutputFormat = ofTable)
  ## Prints results to stdout.

proc displayResults*(results: seq[SearchResult], stats: SearchStats,
                     hiTerms: seq[string] = @[])
  ## Outputs results with stats header and term highlighting.

proc exportResults*(results: seq[SearchResult], filePath: string,
                    fmt: OutputFormat = ofJson)
  ## Saves results to file.

proc saveReport*(results: seq[SearchResult], stats: SearchStats,
                 filePath: string)
  ## Saves JSON report with results and statistics.
```

---

## Sorting, Pagination, Filtering

```nim
proc sortResults*(results: var seq[SearchResult], mode: SortMode)
  ## Sorts results in-place by chosen mode.

proc filterByScore*(results: seq[SearchResult],
                    minPercent: int = 0,
                    minScore: float = 0.0): seq[SearchResult]
  ## Filters by minimum percentage and/or weight.

proc paginateResults*(results: seq[SearchResult],
                      page: int, perPage: int): seq[SearchResult]
  ## Returns slice of results for page page (1-based).

proc deduplicateByPath*(results: seq[SearchResult]): seq[SearchResult]
  ## Removes duplicates by path field.

proc topN*(results: seq[SearchResult], n: int): seq[SearchResult]
  ## First N results.
```

---

## Aggregation

```nim
proc groupByField*(results: seq[SearchResult],
                   field: string): Table[string, seq[SearchResult]]
  ## Groups by field. Supported fields: "ext"/"type", "lang", "modified".

proc countByField*(results: seq[SearchResult],
                   field: string): Table[string, int]
  ## Counts documents by field.
```

---

## Complete Example

```nim
import docsWorker

# Initialization
var opts = defaultIndexOptions()
opts.stemLang     = "russian"
opts.weightScheme = wsBM25Plus

let w = newIndexWorker("my_index", opts)
defer: w.close()

# Clear before first indexing
w.clearIndex()

# Index directory
let count = w.indexDirectory("/home/user/docs", recursive = true)
echo &"Indexed: {count} files"

# Add documents manually
w.indexStrings(@[
  ("note:intro", "Introduction to full-text search"),
])

# Search
let sw = newSearchWorker("my_index")
defer: sw.close()

let (results, stats) = sw.search("search", smBoolean, limit = 5)
echo &"Found: ~{stats.totalEstimated} | Time: {stats.queryTimeMs:.1f}ms"
displayResults(results, stats)

# Deletion
discard w.deleteDocument("/home/user/docs/old.txt")
echo &"Documents: {w.getDocCountFresh()}"

# Formatting
let json = formatResults(results, ofJson)
saveReport(results, stats, "report.json")
```

---

## Important Limitations and Features

### Hash as Unique Key

Documents are identified by `PREFIX_HASH & toHex(hash(path) and 0x7FFFFFFF)`. Hash is computed only from path (without mtime) — ensures stability between runs. `deleteDocument(path)` reproduces the same hash and finds document via `termExists`.

### Cyrillic in Paths

Xapian Boolean terms are limited to 245 bytes and require ASCII-compatible content. Cyrillic paths violate this limit. **Solution:** path stored in `SLOT_PATH` (value slot, no limits), uniqueness ensured via hash.

### getDocCount vs getDocCountFresh

`getDocCount(w: IndexWorker)` returns cached value from `WritableDatabase`. After `deleteDocument` (which calls `commit`), cache may not be updated. Use `getDocCountFresh(w)`, which opens separate read-only `XapianDatabase` and reads fresh counter from disk.

### smExact for Cyrillic

`smExact` builds AND-query over stemmed forms via C++ helper `build_exact_query`. Requires `STEM_ALL` both during indexing and search — only then do stemmed forms match. With `STEM_SOME` (stemming only lowercase Latin), Cyrillic queries in `smExact` will yield no results.

### IndexWorker for Parallel Work

`IndexWorker` uses `WritableDatabase` with exclusive lock on Glass backend — only one instance per database. `SearchWorker` uses `Database` (read-only) — multiple instances can be opened simultaneously.
