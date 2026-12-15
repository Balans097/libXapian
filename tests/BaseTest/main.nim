# main.nim — наглядный пример использования docsWorker / libXapian
#
# Компиляция:
#   nim cpp -d:release main.nim
#   (флаг -lxapian передаётся автоматически через libXapian.nim)
#
# Что демонстрирует этот файл:
#   1. Создание/открытие индекса с настройками
#   2. Индексация директории с прогрессом
#   3. Индексация «на лету» (строки, не файлы)
#   4. Поиск: простой, булев, фразовый, fuzzy
#   5. Комбинированный поиск с фильтрами
#   6. Поиск по метаданным (расширение, дата, размер)
#   7. Вывод в разных форматах (таблица, JSON, Markdown, CSV)
#   8. Пагинация и сортировка
#   9. Расширение запроса (ESet / псевдорелевантная обратная связь)
#  10. Статистика индекса
#  11. Экспорт отчёта
#  12. Очистка и удаление документов

import strformat, os, strutils, sequtils, options
import docsWorker

# =============================================================================
# КОНФИГУРАЦИЯ
# =============================================================================
const
  INDEX_PATH  = "demo_index"               ## Путь к базе Xapian
  DEMO_DIR    = "demo_docs"                ## Директория с тестовыми файлами (рядом с бинарём)
  SCAN_DIR    = "/home/admin/Библиотека"   ## Директория для индексации
  REPORT_FILE = "search_report.json"       ## Выходной JSON-отчёт

# =============================================================================
# ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ ДЛЯ КРАСИВОГО ВЫВОДА
# =============================================================================

proc banner(title: string) =
  let line = repeat("═", 70)
  echo "\n" & line
  echo "  " & title
  echo line

proc section(title: string) =
  echo "\n" & repeat("─", 60)
  echo "  » " & title
  echo repeat("─", 60)

proc ok(msg: string)   = echo "  ✓ " & msg
proc info(msg: string) = echo "  ℹ " & msg
proc warn(msg: string) = echo "  ⚠ " & msg

# =============================================================================
# ШАГ 0: СОЗДАНИЕ ТЕСТОВЫХ ФАЙЛОВ
# =============================================================================

proc createDemoFiles() =
  section "Создание тестовых файлов"
  createDir(DEMO_DIR)

  let files = [
    ("readme.md",
     "# Xapian Search Engine\n\nXapian — мощная поисковая библиотека " &
     "с открытым исходным кодом. Поддерживает BM25, TF-IDF и другие схемы " &
     "взвешивания. Написана на C++, имеет биндинги для Python, Ruby, Nim."),

    ("install.txt",
     "Установка Xapian на Fedora:\n\n" &
     "sudo dnf install xapian-core-devel xapian-bindings\n\n" &
     "Компиляция Nim-проекта:\n" &
     "nim cpp -d:release --passL:\"-lxapian\" main.nim"),

    ("tutorial.md",
     "## Быстрый старт\n\n" &
     "Создайте индекс:\n```nim\nvar w = newIndexWorker(\"mydb\")\n```\n\n" &
     "Добавьте документы:\n```nim\ndiscard indexDocument(w, \"doc:1\", \"Привет мир\")\n```\n\n" &
     "Выполните поиск:\n```nim\nlet (res, stats) = search(w, \"привет\")\n```"),

    ("api_reference.nim",
     "# docsWorker API\n\n" &
     "## IndexWorker\nnewIndexWorker*(path: string): IndexWorker\n" &
     "indexDocument*(w, path, content): XapianDocId\n" &
     "indexFile*(w, filePath): bool\n" &
     "indexDirectory*(w, dirPath): int\n\n" &
     "## SearchWorker\nnewSearchWorker*(path): SearchWorker\n" &
     "search*(w, queryStr): (seq[SearchResult], SearchStats)\n" &
     "searchCombined*(w, text, ext, dateAfter, dateBefore): tuple"),

    ("notes.txt",
     "Заметки по оптимизации:\n" &
     "- Использовать BM25+ для больших документов\n" &
     "- Включать позиции терминов для поиска фраз\n" &
     "- commit() вызывать пакетами, не после каждого документа\n" &
     "- SearchWorker безопасен для параллельного использования"),

    ("changelog.md",
     "# История изменений\n\n## 1.4.30\n- Исправлены утечки памяти\n" &
     "- Улучшена производительность DPH\n\n" &
     "## 1.4.29\n- Добавлен FLAG_ACCUMULATE\n- Поддержка сжатия Zstd"),

    ("search_theory.txt",
     "Поисковые модели:\n\n" &
     "BM25 (Best Match 25) — вероятностная модель на основе TF-IDF.\n" &
     "k1 контролирует насыщение частоты терма.\n" &
     "b контролирует нормализацию длины документа.\n\n" &
     "TF-IDF: вес = tf * log(N/df)\n" &
     "где N — число документов, df — документная частота терма."),
  ]

  for (name, content) in files:
    writeFile(DEMO_DIR / name, content)
    ok name

  info &"Создано {len(files)} файлов в {DEMO_DIR}"

# =============================================================================
# ШАГ 1: ИНДЕКСАЦИЯ ДИРЕКТОРИИ
# =============================================================================

proc step1_indexDirectory(w: IndexWorker) =
  section "Индексация директории"
  info &"Путь: {SCAN_DIR}"

  let count = indexDirectoryProgress(w, SCAN_DIR, recursive = true,
    proc(done, total: int, path: string) {.closure.} =
      write(stdout, &"\r  Индексирование: {done}/{total}  {splitFile(path).name:<30}")
      flushFile(stdout))
  echo ""
  ok &"Проиндексировано файлов: {count}"


# =============================================================================
# ШАГ 2: ИНДЕКСАЦИЯ СТРОК «НА ЛЕТУ»
# =============================================================================

proc step2_indexStrings(w: IndexWorker) =
  section "Индексация произвольного контента (не файлов)"

  let docs = @[
    ("wiki:xapian",
     "Xapian — свободная поисковая библиотека с открытым исходным кодом, " &
     "написанная Джеймсом Аечисоном. Поддерживает множество операторов запросов."),
    ("wiki:nim",
     "Nim — статически типизированный компилируемый язык программирования. " &
     "Сочетает производительность C с читаемостью Python."),
    ("wiki:search_engine",
     "Поисковый движок — программная система для поиска информации. " &
     "Ключевые компоненты: краулер, индексатор, процессор запросов, ранжировщик."),
    ("wiki:bm25",
     "BM25 (Okapi BM25) — ранжирующая функция, применяемая поисковыми системами " &
     "для оценки релевантности документов. Относится к семейству tf-idf."),
    ("wiki:inverted_index",
     "Инвертированный индекс — структура данных, используемая для полнотекстового поиска. " &
     "Для каждого терма хранит список документов (postings list)."),
  ]
  indexStrings(w, docs)
  ok &"Добавлено вручную: {len(docs)} документов"
  ok &"Итого в индексе: {getDocCount(w)} документов"

# =============================================================================
# ШАГ 3: СТАТИСТИКА ИНДЕКСА
# =============================================================================

proc step3_indexStats(w: IndexWorker) =
  section "Статистика индекса"
  let (docs, avgLen, terms) = getIndexStats(w)
  ok &"Документов:          {docs}"
  ok &"Уникальных термов:   {terms}"
  ok &"Средняя длина doc:   {avgLen:.1f} слов"
  ok &"Последний docId:     {getLastDocId(w)}"
  ok &"Версия Xapian:       {xapianVersion()}"

# =============================================================================
# ШАГ 4: РЕЖИМЫ ПОИСКА
# =============================================================================

proc step4_searchModes(w: IndexWorker) =
  section "Различные режимы поиска"

  # 4a. Простой поиск
  info "smExact: «поиск библиотека»"
  let (r1, s1) = search(w, "поиск библиотека", smExact, limit = 5)
  displayResults(r1, s1, @["поиск", "библиотека"])

  # 4b. Фразовый поиск
  info "smPhrase: «открытым исходным кодом»"
  let (r2, s2) = search(w, "открытым исходным кодом", smPhrase, limit = 5)
  displayResults(r2, s2)

  # 4c. Булев поиск
  info "smBoolean: «nim AND компилируемый»"
  let (r3, s3) = search(w, "nim AND компилируемый", smBoolean, limit = 5)
  displayResults(r3, s3)

  # 4d. Fuzzy / wildcard
  info "smFuzzy: «индекс*»"
  let (r4, s4) = search(w, "индекс", smFuzzy, limit = 5)
  displayResults(r4, s4)

# =============================================================================
# ШАГ 5: ПОИСК ПО МЕТАДАННЫМ
# =============================================================================

proc step5_metaSearch(w: IndexWorker) =
  section "Поиск по метаданным"

  # Открываем SearchWorker для демонстрации
  let sw = newSearchWorker(INDEX_PATH)
  defer: close(sw)

  # По расширению
  info "Все файлы .md"
  let (rExt, sExt) = searchByExtension(sw, ".md", limit = 10)
  for r in rExt:
    ok &"{r.path} ({r.percent}%)"
  info &"Всего .md: {sExt.totalEstimated}"

  # По полю через QueryParser
  info "Поиск по полю title: «readme»"
  let (rF, _) = searchByField(sw, "title", "readme", limit = 5)
  for r in rF:
    ok &"{r.path}"

  # Комбинированный: текст + расширение
  info "Комбинированный: «xapian» в файлах .nim"
  let (rC, sC) = searchCombined(sw, "xapian", ext = ".nim", limit = 5)
  displayResults(rC, sC)

# =============================================================================
# ШАГ 6: СОРТИРОВКА И ПАГИНАЦИЯ
# =============================================================================

proc step6_sortAndPage(w: IndexWorker) =
  section "Сортировка и пагинация"
  let sw = newSearchWorker(INDEX_PATH)
  defer: close(sw)

  # Сортировка по дате (новые первыми)
  info "По дате (новые первыми)"
  let (rDate, _) = search(sw, "поиск", smExact, sortMode = smDateDesc, limit = 20)
  for r in rDate[0 ..< min(3, len(rDate))]:
    ok &"{r.modified}  {r.path}"

  # Пагинация: страница 1 (3 записи на страницу)
  info "Пагинация: страница 1 (3 на страницу)"
  let
    (allRes, _) = search(sw, "xapian", smFuzzy, limit = 20)
    page1 = paginateResults(allRes, page = 1, perPage = 3)
  for r in page1:
    ok &"[{r.rank+1}] {r.path}"

# =============================================================================
# ШАГ 7: ФОРМАТЫ ВЫВОДА
# =============================================================================

proc step7_outputFormats(w: IndexWorker) =
  section "Форматы вывода"
  let sw = newSearchWorker(INDEX_PATH)
  defer: close(sw)
  let (res, _) = search(sw, "поиск", smExact, limit = 3)

  info "--- TABLE ---"
  echo formatResults(res, ofTable)

  info "--- MARKDOWN ---"
  echo formatResults(res, ofMarkdown)

  info "--- CSV (первые 2 строки) ---"
  let
    csv      = formatResults(res, ofCsv)
    csvLines = splitLines(csv)
  for line in csvLines[0 .. min(2, high(csvLines))]:
    echo "  " & line

# =============================================================================
# ШАГ 8: РАСШИРЕНИЕ ЗАПРОСА (ESet)
# =============================================================================

proc step8_queryExpansion(w: IndexWorker) =
  section "Расширение запроса (ESet / псевдорелевантная обратная связь)"
  let sw = newSearchWorker(INDEX_PATH)
  defer: close(sw)
  let (res, _) = search(sw, "поиск", smExact, limit = 3)
  if len(res) == 0:
    warn "Нет результатов для расширения"
    return
  let
    docIds = mapIt(res, it.docId)
    baseQ   = parseQueryString(sw, "поиск", smExact)
    expanded = expandQuery(sw, baseQ, docIds, maxTerms = 8)
  info "Предложенные термы для расширения запроса:"
  for t in expanded:
    ok t

# =============================================================================
# ШАГ 9: ЭКСПОРТ ОТЧЁТА
# =============================================================================

proc step9_export(w: IndexWorker) =
  section "Экспорт отчёта"
  let sw = newSearchWorker(INDEX_PATH)
  defer: close(sw)
  let (res, stats) = search(sw, "библиотека поиск", smExact, limit = 10)
  saveReport(res, stats, REPORT_FILE)
  ok &"Отчёт сохранён: {REPORT_FILE}"
  exportResults(res, "results.csv", ofCsv)
  ok "CSV экспортирован: results.csv"
  exportResults(res, "results.html", ofHtml)
  ok "HTML экспортирован: results.html"

# =============================================================================
# ШАГ 10: УДАЛЕНИЕ ДОКУМЕНТОВ
# =============================================================================

proc step10_delete(w: IndexWorker) =
  section "Удаление документа"
  # Ищем реальный путь notes.txt через SLOT_PATH (value-слот).
  # walkDir может вернуть путь с иной нормализацией Unicode (NFC/NFD),
  # чем та, что хранится в базе — ищем по суффиксу через все документы.
  let sw       = newSearchWorker(INDEX_PATH)
  var realPath = ""
  # notes.txt создан в DEMO_DIR, но проиндексирован через SCAN_DIR
  let (allDocs, _) = search(sw, "notes", smFuzzy, limit = 500)
  for r in allDocs:
    if endsWith(r.path, "notes.txt"):
      realPath = r.path
      break
  # Если поиск не нашёл — перебираем все документы через getDocument
  if len(realPath) == 0:
    for docId in 1u64 .. getDocCount(sw):
      let opt = getDocument(sw, docId)
      if isSome(opt):
        let r = get(opt)
        if endsWith(r.path, "notes.txt"):
          realPath = r.path
          break
  close(sw)

  if len(realPath) == 0:
    warn "notes.txt не найден в индексе"
    return

  let
    before  = getDocCountFresh(w)
    existed = deleteDocument(w, realPath)
    after   = getDocCountFresh(w)
  ok &"Документов до: {before}, после: {after}"
  if existed:
    info &"Удалён: {realPath}"
  else:
    warn &"deleteDocument вернул false для: {realPath}"

# =============================================================================
# ШАГ 11: СТЕММЕР
# =============================================================================

proc step11_stemmer(w: IndexWorker) =
  section "Стеммер"
  let words = ["поиск", "поисковый", "поисковые", "библиотека", "библиотеки",
               "индексирование", "индекс"]
  for word in words:
    let stemmed = stemWord(w, word)
    ok &"{word:<20} → {stemmed}"
  info &"Доступные языки: {getStemLanguages()}"

# =============================================================================
# MAIN
# =============================================================================

proc main() =
  banner "Демонстрация docsWorker / libXapian — Xapian " &
         xapianVersion()

  # Настройка опций индексации
  var opts = defaultIndexOptions()
  opts.stemLang       = "russian"
  opts.maxResults     = 20
  opts.indexPositions = true
  opts.weightScheme   = wsBM25

  # Создаём тестовые файлы
  createDemoFiles()

  # Открываем / создаём индекс
  section "Открытие индекса"
  let w = newIndexWorker(INDEX_PATH, opts)
  defer: close(w)
  ok &"База: {INDEX_PATH}"

  # Очищаем индекс перед каждым запуском демо — иначе документы
  # от предыдущих запусков накапливаются и счётчик растёт бесконечно.
  clearIndex(w)

  # Индексация
  step1_indexDirectory(w)
  step2_indexStrings(w)

  # Статистика
  step3_indexStats(w)

  # Поиск
  step4_searchModes(w)
  step5_metaSearch(w)
  step6_sortAndPage(w)
  step7_outputFormats(w)
  step8_queryExpansion(w)

  # Экспорт
  step9_export(w)

  # Удаление
  step10_delete(w)

  # Стеммер
  step11_stemmer(w)

  banner "Готово"
  ok "Все шаги выполнены успешно"
  info &"Созданные файлы: {INDEX_PATH}/  {REPORT_FILE}  results.csv  results.html"
  info &"Тестовые файлы: {DEMO_DIR}/"
  info &"Проиндексированная директория: {SCAN_DIR}/"

when isMainModule:
  main()
