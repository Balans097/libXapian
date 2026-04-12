# Xapian Terminology Glossary

This document contains definitions of key concepts used in the [Xapian](https://xapian.org/) search library. Sources: official documentation, beginner's guide [[7]], and developer reference.

---

## 🔤 Core Indexing Terms

### Term
A **term** is a byte string (often a word or its stem) that describes a document. Terms are analogous to entries in a book's index: each document can be described by multiple terms, and a query is formed from a list of terms (possibly connected by Boolean operators).

### Term Prefix
By convention in Xapian, terms can have a prefix (usually an uppercase letter) indicating the document field they originate from or the type of information. For example: `A` = author, `S` = subject/title, `T` = body text. This enables field-specific searches. [[7]]

### Stemming / Stemmer
**Stemming** is a linguistic normalization process that reduces various word forms to a common base (stem). For example: `talking`, `talks`, `talked` → `talk`.

> **Important:** A stemmer's output is not necessarily a valid dictionary word — the key is that words with similar meanings map to the same form. [[7]]

Xapian uses Snowball algorithms for over 30 languages. [[2]]

### Stop Word
A **stop word** is a word ignored during indexing and/or searching, typically due to high frequency or low semantic value. Examples: `the`, `a`, `to`, `и`, `в`, `на`.

### Synonym
Xapian can store synonyms for terms and use them for **query expansion**, improving search recall.

---

## 🔍 Search and Ranking Terms

### MSet (Match Set)
**MSet** is a ranked list of documents returned as a result of executing a query. Documents are ordered by weight (probability of relevance): the first document has the highest chance of being relevant, the second is next, etc. The number of documents in an MSet can be limited.

### ESet (Expand Set)
**ESet** is a ranked list of terms that can be used to expand the original query. These terms statistically distinguish relevant from non-relevant documents well.

### RSet (Relevance Set)
**RSet** is a set of documents marked by the user as relevant. Used for:
- Suggesting new terms to add to the query (from ESet);
- Adjusting term weights to re-rank results.

### Snippet
A **snippet** is a brief fragment of document text highlighted in search results, with matches to the query emphasized. In Xapian, the `MSet::snippet()` method selects a continuous text segment based on query match positions (terms, phrases, wildcards), with configurable length and stemmer support. [[71]]

### Query
A **query** is an expression of an information need in a form understandable to the search system. Typically a text string containing terms and possibly Boolean operators (`AND`, `OR`, `NOT`).

### Query Expansion
**Query expansion** modifies the original query to increase search recall, e.g., by adding synonyms or terms from an ESet.

### Boolean Retrieval
**Boolean retrieval** extracts documents matching a Boolean query (terms connected by `AND`, `OR`, `AND_NOT` operators). In Xapian, a Boolean query can serve as a filter before probabilistic ranking.

---

## ⚙️ Technical Terms

### Database / Backend
In Xapian, a **database** is essentially a collection of indexed documents (unlike relational DBMS). Also called an *index*.

Available backend formats:
| Backend | Description |
|---------|-------------|
| **Glass** | Default format in Xapian 1.4+ |
| **Chert** | Stable format in 1.2.x (faster than Flint, smaller footprint) |
| **Flint** | Default format in 1.0.x (deprecated) |
| **Quartz** | Pre-1.0 format (completely removed) |

### Compactor
The **Compactor** (`Xapian::Compactor`) is a component designed for:
- Compressing a single database;
- Merging and compressing multiple databases.

Compaction fills data blocks as densely as possible, reducing database size and improving search performance. Available both as an API and as the `xapian-compact` command-line utility. [[3]][[41]][[47]]

### Document ID
A unique positive integer identifying a document in a Xapian database.

### Document Data
Arbitrary metadata attached to a document: URL, title, annotation, etc. Format is free-form; for Omega compatibility, `key=value` pairs (one per line) are recommended.

### Value
A **Value** is a discrete document attribute — metadata stored in a numbered slot. Designed for fast access during search: used for sorting, range filtering, duplicate elimination. For fields displayed in results, prefer using **Document Data**.

### Posting List
A **posting list** is a list of documents indexed by a specific term — essentially a list of document IDs.

### Posting
An indexing instance: the fact that a specific term occurs in a specific document.

---

## 📊 Statistics and Metrics

### Term Frequency
The number of documents in the database containing a given term. Used in ranking formulas.

### Collection Frequency
The total number of occurrences of a term across the entire database (sum of `wdf` across all documents).

### Within-Document Frequency (wdf)
The number of times a term is extracted from a document during indexing. Usually equals the word count, but in Xapian can be artificially increased to boost the weight of specific text sections.

### Within-Document Positions (wdp)
The positions (word numbers) in a document where a term occurs. Enables phrase search and snippet generation. Example: if a word appears at positions 5, 22, and 131 → `wdp = [5, 22, 131]`.

### Within-Query Frequency (wqf)
The number of occurrences of a term in the query. Used in the BM25 weighting scheme.

### Normalised Document Length (ndl)
The ratio of a document's length (number of terms) to the average document length in the collection. An average document has `ndl = 1`; short documents have `< 1`, long documents have `> 1`. Used in probabilistic ranking models.

### BM25
The default weighting scheme in Xapian. An improved probabilistic model that has shown the best results in TREC tests. Also known as "Okapi BM25".

### Precision
The proportion of relevant documents among those returned:
```
Precision = relevant_returned / all_returned
```

### Recall
The proportion of relevant documents found by the system:
```
Recall = relevant_returned / all_relevant_in_collection
```

### Relevance
A document is considered **relevant** if it satisfies the user's information need. An ideal system returns only relevant documents.

---

## 🧩 Other Terms

### Indexer
A component that accepts documents in various formats, processes them (tokenization, stemming, etc.), and stores them in a database for subsequent searching.

### Searcher
A component that accepts queries, consults the database, and returns a ranked list of relevant documents.

### Edit Distance
A measure of the number of "edits" (insertion, deletion, substitution, transposition of characters) required to transform one string into another. Used for suggesting spelling corrections.

### Probabilistic IR
A search approach based on weighting formulas derived from probability theory, for ranking documents by estimated relevance.

### Test Collection
A set of documents and queries with complete relevance labeling, used for objective evaluation of search algorithm effectiveness.

### UTF-8
The standard variable-byte encoding for Unicode. Used in Xapian to support multilingual search.

### Omega
A ready-made web application for search based on Xapian: includes indexers and a CGI script. Suitable for quick deployment without writing code.

---

## 📋 Abbreviation Summary

| Abbreviation | Expansion | Description |
|--------------|-----------|-------------|
| **IR** | Information Retrieval | Information retrieval |
| **MSet** | Match Set | Ranked list of found documents |
| **ESet** | Expand Set | Terms for query expansion |
| **RSet** | Relevance Set | User-marked relevant documents |
| **wdf** | Within-Document Frequency | Term frequency within a document |
| **wdp** | Within-Document Positions | Term positions within a document |
| **wqf** | Within-Query Frequency | Term frequency within a query |
| **ndl** | Normalised Document Length | Normalized document length |

---

> 💡 **Tip:** For practical familiarity with these terms, we recommend studying [Getting Started with Xapian](https://getting-started-with-xapian.readthedocs.io/) and experimenting with code examples.

*Document generated based on official Xapian documentation. Last updated: April 2026.*

---

## 📚 References and Sources

1. **Xapian Official Documentation** — Architecture, backend formats, probabilistic search, weighting schemes, and developer guide.  
   🔗 https://xapian.org/docs/

2. **Xapian API Reference (Doxygen)** — Complete C++ API documentation: `Database`, `Query`, `MSet`, `ESet`, `Compactor`, `Stem`, `TermGenerator`, `QueryParser`, and more.  
   🔗 https://xapian.org/docs/apidoc/html/

3. **Xapian Getting Started / Tutorial** — Step-by-step examples of indexing, query parser configuration, snippet generation, query expansion, and weighting schemes.  
   🔗 https://xapian.org/docs/tutorial.html

4. **Snowball Stemming Algorithms** — Description of stemming algorithms built into Xapian (support for 30+ languages, including Russian).  
   🔗 https://snowballstem.org/

5. **Manning, C. D., Raghavan, P., & Schütze, H. (2008). *Introduction to Information Retrieval*.** — Foundational textbook on information retrieval. Covers in detail: BM25, Precision/Recall, probabilistic models, system evaluation, stop words, synonyms, and test collections.  
   🔗 https://nlp.stanford.edu/IR-book/

6. **Xapian Omega Documentation** — Ready-made web application, indexers, and CGI interface based on Xapian.  
   🔗 https://xapian.org/docs/omega/

7. **`xapian-compact` Man Page & Compactor API** — Guide to the command-line utility and `Xapian::Compactor` class for compressing and merging indexes.  
   🔗 https://manpages.debian.org/unstable/xapian-tools/xapian-compact.1.en.html

8. **Xapian Source Repository** — Source code, examples, test sets, and issue tracker.  
   🔗 https://github.com/xapian/xapian
