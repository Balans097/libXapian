# docsWorker API

## IndexWorker
newIndexWorker*(path: string): IndexWorker
indexDocument*(w, path, content): XapianDocId
indexFile*(w, filePath): bool
indexDirectory*(w, dirPath): int

## SearchWorker
newSearchWorker*(path): SearchWorker
search*(w, queryStr): (seq[SearchResult], SearchStats)
searchCombined*(w, text, ext, dateAfter, dateBefore): tuple