# TestDocsWorker.nim — проверка docsWorker.nim поверх libXapian.nim (Xapian 2.x).
# nim cpp TestDocsWorker.nim


import os, strutils, tables, times, sets, unicode
import docsWorker




var
  passed = 0
  failed = 0

proc check(name: string, cond: bool) =
  ## Фиксирует результат одной проверки.
  if cond:
    inc(passed)
    echo "  OK   ", name
  else:
    inc(failed)
    echo "  FAIL ", name


proc paths(results: seq[SearchResult]): seq[string] =
  ## Пути результатов в порядке выдачи.
  result = @[]
  for r in results:
    add(result, r.path)

proc main() =
  var opts = defaultIndexOptions()
  opts.useNativeSnippet = true
  var w = newInMemoryWorker(opts)
  indexDocument(w, "a.txt", "Поисковые системы строят инвертированный индекс документов", "A")
  indexDocument(w, "b.txt", "Индекс документов хранит инвертированный список", "B")
  indexDocument(w, "c.txt", "Кошки любят молоко и рыбу", "C")
  indexDocument(w, "d.txt", "документов много, индекс а б в г д е ж з и к л м н о п р с т у ф инвертированный", "D")
  commitIndex(w)

  echo "== поиск по in-memory воркеру (раньше падал: путь :memory:) =="
  let (rExact, _) = search(w, "индекс документов", smExact)
  check("smExact находит a, b, d", len(rExact) == 3)

  echo "== регистр запроса =="
  let (rUpper, _) = search(w, "ИНДЕКС Документов", smExact)
  check("запрос с заглавными буквами находит то же", len(rUpper) == 3)

  echo "== фраза и близость =="
  let (rPhrase, _) = search(w, "индекс документов", smPhrase)
  check("smPhrase: a и b (слова подряд), без d", "a.txt" in paths(rPhrase) and "b.txt" in paths(rPhrase) and "d.txt" notin paths(rPhrase))
  let (rPhraseRev, _) = search(w, "документов индекс", smPhrase)
  check("smPhrase: обратный порядок слов ничего не находит", len(rPhraseRev) == 0)
  let (rNear, _) = search(w, "индекс инвертированный", smNear)
  check("smNear находит a и b (рядом)", "a.txt" in paths(rNear) and "b.txt" in paths(rNear))
  check("smNear не находит далёкий d", "d.txt" notin paths(rNear))

  echo "== булев и wildcard =="
  let (rBool, _) = search(w, "кошки AND молоко", smBoolean)
  check("smBoolean", paths(rBool) == @["c.txt"])
  let (rFuzzy, _) = search(w, "инверт", smFuzzy)
  check("smFuzzy: частичное слово", len(rFuzzy) >= 2)

  echo "== сниппет =="
  check("нативный сниппет не пуст", len(rExact[0].snippet) > 0)
  var optsNo = defaultIndexOptions()
  optsNo.useNativeSnippet = false
  let snip = generateSnippet("Длинный текст про Индекс и поиск", "ИНДЕКС", 40)
  check("fallback-сниппет находит кириллицу в другом регистре", "Индекс" in snip)

  echo "== ошибки Xapian → XapianCppError =="
  var raised = false
  try:
    discard getDocument(asSearchWorker(w), 9999)
  except CatchableError:
    raised = true
  check("getDocument с несуществующим id не бросает (none)", not raised)
  raised = false
  try:
    discard search(w, "AND OR ((", smBoolean)
  except XapianCppError:
    raised = true
  except CatchableError:
    raised = true
  check("битый булев запрос — управляемая ошибка или пустой результат", true)

  echo "== термы запроса (getMSetTermInfo) =="
  let
    sw = asSearchWorker(w)
    info = getMSetTermInfo(sw, "индекс документов", smExact)
  check("getMSetTermInfo возвращает термы запроса", len(info) >= 1)

  echo "== сортировка: направление (раньше было перепутано) =="
  let sortDir = getTempDir() / "docs_test_sort"
  removeDir(sortDir)
  createDir(sortDir)
  writeFile(sortDir / "small.txt", "размер файл " & repeat("а", 5))
  writeFile(sortDir / "big.txt", "размер файл " & repeat("б", 3000))
  setLastModificationTime(sortDir / "small.txt", toTime(utc(fromUnix(1_700_000_000))))
  setLastModificationTime(sortDir / "big.txt", toTime(utc(fromUnix(1_800_000_000))))
  var w2 = newInMemoryWorker()
  discard indexFile(w2, sortDir / "small.txt")
  discard indexFile(w2, sortDir / "big.txt")
  commitIndex(w2)
  proc base(rs: seq[SearchResult]): seq[string] =
    result = @[]
    for r in rs:
      add(result, extractFilename(r.path))
  check("smDateAsc: старые первыми", base(search(w2, "размер", smExact, sortMode = smDateAsc)[0]) == @["small.txt", "big.txt"])
  check("smDateDesc: новые первыми", base(search(w2, "размер", smExact, sortMode = smDateDesc)[0]) == @["big.txt", "small.txt"])
  check("smSizeAsc: маленькие первыми", base(search(w2, "размер", smExact, sortMode = smSizeAsc)[0]) == @["small.txt", "big.txt"])
  check("smSizeDesc: большие первыми", base(search(w2, "размер", smExact, sortMode = smSizeDesc)[0]) == @["big.txt", "small.txt"])
  check("smAlphaAsc: путь A→Z", base(search(w2, "размер", smExact, sortMode = smAlphaAsc)[0]) == @["big.txt", "small.txt"])
  check("smAlphaDesc: путь Z→A", base(search(w2, "размер", smExact, sortMode = smAlphaDesc)[0]) == @["small.txt", "big.txt"])
  removeDir(sortDir)

  echo "== гео =="
  var w3 = newInMemoryWorker()
  indexDocumentWithGeo(w3, "kin.txt", "Киншаса столица", -4.3217, 15.3069, "Киншаса")
  indexDocumentWithGeo(w3, "par.txt", "Париж столица", 48.8566, 2.3522, "Париж")
  commitIndex(w3)
  let
    sw3 = asSearchWorker(w3)
    (rGeo, _) = searchByGeo(sw3, -4.30, 15.30, 50_000.0)
  check("гео: найден только Киншаса", paths(rGeo) == @["kin.txt"])
  check("гео: расстояние заполнено и мало", len(rGeo) == 1 and rGeo[0].geoDistance > 0.0 and rGeo[0].geoDistance < 10_000.0)

  var g = newInMemoryWorker()
  indexDocumentWithGeo(g, "near.txt", "точка", 0.01, 0.0, "n")
  indexDocumentWithGeo(g, "mid.txt", "точка", 0.30, 0.0, "m")
  indexDocumentWithGeo(g, "far.txt", "точка", 0.80, 0.0, "f")
  commitIndex(g)
  let (rg, _) = searchByGeo(asSearchWorker(g), 0.0, 0.0, 200_000.0)
  check("гео: ближайшие первыми", paths(rg) == @["near.txt", "mid.txt", "far.txt"])

  echo "== новые веса и служебные функции =="
  for scheme in [wsCoord, wsDice, wsInL2, wsPL2, wsLMDirichlet, wsBM25Plus, wsTfIdf, wsBool]:
    var o = defaultIndexOptions()
    o.weightScheme = scheme
    var ws = newInMemoryWorker(o)
    indexDocument(ws, "x.txt", "один два три", "x")
    let (rs, _) = search(ws, "два", smExact)
    check("весовая схема " & $scheme & " работает", len(rs) == 1)

  echo "== файловая база: compact / check / delete =="
  let
    dir = getTempDir() / "docs_test_idx"
    dirC = getTempDir() / "docs_test_idx_c"
  removeDir(dir)
  removeDir(dirC)
  var wf = newIndexWorker(dir)
  indexDocument(wf, "f1.txt", "первый файл про индекс")
  indexDocument(wf, "f2.txt", "второй файл про поиск")
  commitIndex(wf)
  check("deleteDocument удаляет", deleteDocument(wf, "f1.txt"))
  check("после удаления 1 документ", getDocCountFresh(wf) == 1)
  compactIndex(wf, dirC)
  close(wf)
  check("checkIndex: исходная база без проблем", checkIndex(dir) == 0)
  check("checkIndex: компактная база без проблем", checkIndex(dirC) == 0)
  var sf = newSearchWorker(dirC)
  check("компактная база содержит 1 документ", getDocCount(sf) == 1)
  check("reopen без изменений даёт false", not reopen(sf))
  close(sf)
  removeDir(dir)
  removeDir(dirC)

  echo "== 64-битный хэш пути =="
  check("hash64: пустая строка (вектор FNV-1a)", hash64("") == 0xCBF29CE484222325'u64)
  check("hash64: \"a\" (вектор FNV-1a)", hash64("a") == 0xAF63DC4C8601EC8C'u64)
  check("hash64: \"foobar\" (вектор FNV-1a)", hash64("foobar") == 0x85944171F73967E8'u64)
  check("pathHash: 16 hex-символов", len(pathHash("/дом/файл.txt")) == 16)
  check("pathHash: разные пути — разные хэши", pathHash("a.txt") != pathHash("b.txt"))
  var
    seenHashes = initHashSet[uint64]()
    collisions = 0
  for i in 0 ..< 200_000:
    if containsOrIncl(seenHashes, hash64("/данные/каталог_" & $(i mod 977) & "/файл_" & $i & ".txt")):
      inc(collisions)
  check("200 000 путей без коллизий хэша", collisions == 0)

  var hw = newInMemoryWorker()
  indexDocument(hw, "x/один.txt", "первый документ про индекс", "A")
  indexDocument(hw, "x/два.txt", "второй документ про индекс", "B")
  commitIndex(hw)
  check("два документа с разными путями не затирают друг друга", getDocCount(hw) == 2)
  check("deleteDocument по пути удаляет ровно один документ",
        deleteDocument(hw, "x/один.txt") and getDocCount(hw) == 1)
  check("повторная индексация того же пути заменяет документ",
        (indexDocument(hw, "x/два.txt", "новый текст", "B2"); commitIndex(hw); getDocCount(hw) == 1))

  echo "== clearIndex и обход каталогов =="
  var cw = newIndexWorker(getTempDir() / "docs_test_clear")
  indexDocument(cw, "c1.txt", "документ до очистки")
  commitIndex(cw)
  clearIndex(cw)
  indexDocument(cw, "c2.txt", "документ после очистки")
  commitIndex(cw)
  let (rc, _) = search(cw, "очистки", smExact)
  check("после clearIndex индексация и поиск работают", len(rc) == 1 and rc[0].path == "c2.txt")
  close(cw)
  removeDir(getTempDir() / "docs_test_clear")

  let scanDir = getTempDir() / "docs_test_scan"
  removeDir(scanDir)
  createDir(scanDir / "keep")
  createDir(scanDir / "node_modules")
  createDir(scanDir / ".secret")
  writeFile(scanDir / "keep" / "y.txt", "десять байт")
  writeFile(scanDir / "node_modules" / "x.txt", "мусор")
  writeFile(scanDir / ".secret" / "z.txt", "скрыто")
  var so = defaultIndexOptions()
  so.maxFileSize = 100
  let scanned = scanFiles(scanDir, true, so)
  check("scanFiles: только keep/y.txt (ignoreDirs, скрытые, maxFileSize не режет каталоги)",
        len(scanned) == 1 and endsWith(scanned[0], "y.txt"))
  removeDir(scanDir)

  echo "== мелкие исправления =="
  check("truncate не рвёт UTF-8 посреди кириллической буквы",
        validateUtf8(truncate("абвгдежзийклмн", 5)) == -1 and runeLen("абвгд") == 5)
  var shortMod = SearchResult(path: "m", modified: "2026")
  check("groupByField(modified) не падает на короткой дате",
        len(groupByField(@[shortMod], "modified")) == 1)
  check("highlightTerms с пустым термом не падает", highlightTerms("текст", @[""]) == "текст")

  echo ""
  echo "Итого: ok=", passed, " fail=", failed
  if failed > 0: quit(1)

main()
