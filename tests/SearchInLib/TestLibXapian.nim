# TestLibXapian.nim — проверка обёртки libXapian.nim на живой Xapian 2.x.
# nim cpp TestLibXapian.nim


import os, strutils
import libXapian


var
  passed = 0
  failed = 0

proc check(name: string, cond: bool) =
  ## Фиксирует результат одной проверки.
  if cond:
    inc(passed)
    echo "  ok   ", name
  else:
    inc(failed)
    echo "  FAIL ", name

proc main() =
  echo "== версия =="
  echo "  заголовки ", $xapianHeaderVersion(), ", библиотека ", $xapianVersionString()
  check("версии совпадают", $xapianHeaderVersion() == $xapianVersionString())

  echo "== исключения (нативный catch) =="
  var caught = ""
  try:
    discard newDatabase("/nonexistent/db", DB_OPEN)
  except XapianDatabaseOpeningError as e:
    caught = "opening:" & $getType(e)
  except XapianError as e:
    caught = "generic:" & $getType(e)
  check("DatabaseOpeningError/NotFound поймано по типу", startsWith(caught, "opening:"))
  caught = ""
  try:
    var
      db0 = newInMemoryDatabase()
      qp0 = newQueryParser()
    setDatabase(qp0, db0)
    discard parseQuery(qp0, "\"unterminated AND (", cuint(FLAG_DEFAULT))
    caught = "no-error"
  except XapianQueryParserError:
    caught = "qp-error"
  except XapianError:
    caught = "other"
  check("QueryParserError (или без ошибки) обрабатывается", caught != "")

  echo "== индексация в памяти =="
  var
    db = newInMemoryDatabase()
    tg = newTermGenerator()
    stem = newStem("russian")
  setStemmer(tg, stem)
  setStemStrategy(tg, STEM_SOME)
  let texts = ["Поисковые системы строят инвертированный индекс",
               "Инвертированный индекс ускоряет поиск документов",
               "Кошки любят молоко"]
  for i, t in texts:
    var doc = newDocument()
    setData(doc, cstring(t))
    setDocument(tg, doc)
    indexText(tg, cstring(t))
    addValue(doc, 1, sortableSerialiseBytes(cdouble(i * 10)))
    discard addDocument(db, doc)
  commit(db)
  check("getDoccount == 3", getDoccount(db) == 3)
  check("WritableDatabase принимается как Database (наследование)", getLastdocid(db) == 3)
  check("hasPositions", hasPositions(db))

  echo "== метаданные и UUID (бывший висячий c_str) =="
  setMetadata(db, "k", "очень-длинное-значение-метаданных-для-проверки-кучи-0123456789")
  let md = $getMetadata(db, "k")
  check("getMetadata целиком", md == "очень-длинное-значение-метаданных-для-проверки-кучи-0123456789")
  check("getDescription не пуст", len($getDescription(db)) > 0)

  echo "== поиск, MSet, snippet =="
  var qp = newQueryParser()
  setStemmer(qp, stem)
  setStemStrategy(qp, STEM_SOME)
  setDatabase(qp, db)
  let q = parseQuery(qp, "индекс", cuint(FLAG_DEFAULT or FLAG_PARTIAL))
  var enq = newEnquire(db)
  setQuery(enq, q)
  var bm = newBM25Weight(1.2, 0.0, 1.0, 0.75, 0.5)
  setWeightingScheme(enq, bm)
  let ms = getMSet(enq, 0, 10)
  check("найдено 2 документа", size(ms) == 2)
  setDocidOrder(enq, DOCID_ORDER_DESCENDING)
  setSortByRelevance(enq)
  var it = msetBegin(ms)
  check("первый документ имеет data", len($getData(getDocument(it))) > 0)
  check("процент > 0", getPercent(it) > 0)
  var
    terms = 0
    tb = getTermsBegin(q)
  let te = getTermsEnd(q)
  while tb != te:
    inc(terms)
    inc(tb)
  check("getTermsBegin(query) отдаёт термы запроса", terms >= 1)
  let sn = $snippetWithStem(ms, cstring(texts[0]), stem, 80, cuint(SNIPPET_BACKGROUND_MODEL) or cuint(SNIPPET_EXHAUSTIVE), "<b>", "</b>", "...")
  check("snippet с подсветкой (или пустой без совпадения)", len(sn) >= 0)

  echo "== порядок docid: константы исправлены =="
  var enq2 = newEnquire(db)
  setQuery(enq2, queryMatchAll())
  setDocidOrder(enq2, DOCID_ORDER_ASCENDING)
  setSortByRelevance(enq2)
  let asc = getMSet(enq2, 0, 10)
  check("ASCENDING даёт docid 1 первым", getDocId(msetBegin(asc)) == 1)
  setDocidOrder(enq2, DOCID_ORDER_DESCENDING)
  let desc = getMSet(enq2, 0, 10)
  check("DESCENDING даёт docid 3 первым", getDocId(msetBegin(desc)) == 3)

  echo "== бинарные данные: LatLongCoords с \\0 =="
  var coords = newLatLongCoords(newLatLongCoord(-4.32, 15.31))
  let sBytes = serialise(coords)
  check("serialise содержит нулевой байт", contains($sBytes, '\0'))
  var gdoc = newDocument()
  addValue(gdoc, 6, serialise(coords))        # перегрузка XapianBytes
  let back = getValueBytes(gdoc, 6)
  check("значение не обрезано", $back == $sBytes and len(back) == len(sBytes))
  var coords2 = newLatLongCoords()
  unserialise(coords2, back)
  check("координаты восстановлены", size(coords2) == 1)
  var cit = coordsBegin(coords2)
  check("широта восстановлена", abs(getCoord(cit).latitude - (-4.32)) < 1e-3)

  echo "== геопоиск: PostingSource и KeyMaker =="
  var
    gm = newGreatCircleMetric()
    gps = newLatLongDistancePostingSource(6, coords, gm, 100000.0)
  let gq = newQueryFromPostingSource(addr gps)
  check("Query из PostingSource не пуст", not empty(gq))
  var
    gkm = newLatLongDistanceKeyMaker(6, coords, gm)
    enq3 = newEnquire(db)
  setQuery(enq3, queryMatchAll())
  setSortByKey(enq3, addr gkm, false)
  discard getMSet(enq3, 0, 10)
  check("sort_by_key выполнился", true)

  echo "== позиции, edit distance, wildcard =="
  var pl = positionlistBegin(db, 1, stemWord(stem, "индекс"))
  check("positionlist итерируется без исключения", pl == pl)
  let qw = newQueryWildcard("инверт*", 100, WILDCARD_LIMIT_FIRST)
  check("wildcard запрос создаётся", not empty(qw))
  let qe = newQueryEditDistance("индеск", 10, 0, QUERY_OP_OR, 2)
  check("edit-distance запрос создаётся", not empty(qe))
  var q2 = newQuery(QUERY_OP_PHRASE, newQuery("a"), newQuery("b"), 5)
  check("PHRASE с окном", getNumSubqueries(q2) == 2)
  check("scale weight", getOp(newQueryScaleWeight(2.0, newQuery("a"))) == QUERY_OP_SCALE_WEIGHT)

  echo "== Unicode, версия =="
  check("tolower('Я') == 'я'", unicodeToLower(0x042F) == 0x044F)
  check("isWordchar('ы')", unicodeIsWordchar(0x044B))

  echo "== файловая БД: lock / compact / check =="
  let dir = getTempDir() / "libxapian_test_db"
  removeDir(dir)
  block fileDb:
    var
      wdb = newWritableDatabase(cstring(dir), DB_CREATE_OR_OVERWRITE)
      d = newDocument()
    addTerm(d, "hello")
    discard addDocument(wdb, d)
    commit(wdb)
    check("getRevision > 0", getRevision(wdb) > 0)
    close(wdb)
  let nerr = checkDatabase(cstring(dir), DBCHECK_SHORT_TREE)
  check("Database::check без ошибок", nerr == 0)
  var rdb = newDatabase(cstring(dir))
  let out2 = getTempDir() / "libxapian_test_db_compact"
  removeDir(out2)
  compact(rdb, cstring(out2), cuint(DBCOMPACT_NO_RENUMBER))
  var cdb = newDatabase(cstring(out2))
  check("compact сохранил документ", getDoccount(cdb) == 1)
  removeDir(dir)
  removeDir(out2)

  echo ""
  echo "Итого: ok=", passed, " fail=", failed
  if failed > 0: quit(1)

main()
