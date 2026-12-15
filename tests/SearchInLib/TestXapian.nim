# TestXapian.nim
# Интерактивный поиск по библиотеке (совместим с docsWorker.nim)
# nim cpp -d:release TestXapian.nim



import os, strformat, times, strutils, sequtils
import docsWorker


const
  LIBRARY_DIR = "/home/admin/Библиотека"
  INDEX_DIR   = "./books_xapian_db"

# -----------------------------------------------------------------------------
# ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ ДЛЯ ОТЛАДКИ
# -----------------------------------------------------------------------------
proc showDebugInfo*(w: SearchWorker, query: string) =
  echo &"\n🔍 Отладка запроса: \"{query}\""
  echo repeat("─", 60)
  
  let stemmed = stemWord(w, toLowerAscii(query))
  echo &"   Стем: \"{query}\" → \"{stemmed}\""
  
  let
    allTerms = getAllTerms(w)
    queryLower = toLowerAscii(query)
  var matches: seq[string] = @[]
  
  for t in allTerms:
    if len(t) > 0 and t[0] notin ['P', 'E', 'L', 'T', 'H', 'S', 'Z']:
      if contains(t, queryLower) or (len(stemmed) > 0 and contains(t, stemmed)):
        add(matches, t)
        if len(matches) >= 10: break
  
  if len(matches) > 0:
    echo &"   ✅ Найдено {len(matches)} потенциальных совпадений в индексе:"
    for t in matches:
      echo &"      • {t}"
  else:
    echo "   ⚠️ Прямых совпадений не найдено. Возможные причины:"
    echo "      • Слово не попало в индекс (проверьте extractText)"
    echo "      • Терм стеммируется иначе (попробуйте smBoolean)"
    echo "      • Регистр/кодировка (проверьте UTF-8 файлов)"

# -----------------------------------------------------------------------------
# УЛУЧШЕННЫЙ ПОИСК С АВТООПРЕДЕЛЕНИЕМ РЕЖИМА
# -----------------------------------------------------------------------------
proc smartSearch*(w: SearchWorker, queryStr: string, limit: int = 15): (seq[SearchResult], SearchStats) =
  var mode = smExact
  if contains(queryStr, "\""):
    mode = smPhrase
  elif contains(toUpperAscii(queryStr), " AND ") or contains(toUpperAscii(queryStr), " OR ") or contains(toUpperAscii(queryStr), " NOT "):
    mode = smBoolean
  elif '*' in queryStr or '?' in queryStr:
    mode = smFuzzy
  
  var r = search(w, queryStr, mode = mode, limit = limit)
  
  # Fallback: если smExact дал 0 результатов, пробуем smBoolean
  if len(r[0]) == 0 and mode == smExact:
    r = search(w, queryStr, mode = smBoolean, limit = limit)
    if len(r[0]) > 0:
      echo "   💡 Использован fallback-режим: smBoolean"
  
  r

# -----------------------------------------------------------------------------
# ОСНОВНАЯ ПРОГРАММА
# -----------------------------------------------------------------------------
proc main() =
  echo "📚 Xapian Nim Wrapper — Умный интерактивный поиск"
  echo repeat("═", 65)

  if not dirExists(LIBRARY_DIR):
    echo "❌ Директория не найдена: ", LIBRARY_DIR
    return

  let
    opts = defaultIndexOptions()
    indexer = newIndexWorker(INDEX_DIR, opts)

  echo &"\n📂 Индексация: {LIBRARY_DIR}"
  var lastPct = 0

  proc onProgress(done, total: int, filePath: string) =
    let pct = int(float(done) / float(total) * 100.0)
    if pct - lastPct >= 5 or pct >= 100:
      lastPct = pct
      write(stdout, &"\r📝 [{done}/{total}] {pct:3d}% | {extractFilename(filePath):<35}")
      flushFile(stdout)

  let
    t0 = epochTime()
    successCount = indexDirectoryProgress(indexer, LIBRARY_DIR, recursive = true, onProgress)
  echo &"\n✅ Индексация завершена. Успешно: {successCount} файлов за {epochTime() - t0:.2f} сек."
  close(indexer)

  echo "\n🔍 Инициализация поискового модуля..."
  var searcher = newSearchWorker(INDEX_DIR, stemLang = "russian")
  
  let docCount = getDocCount(searcher)
  echo &"📊 В индексе: {docCount} документов"
  
  let sampleTerms = getAllTerms(searcher)
  if len(sampleTerms) > 0:
    let userTerms = filterIt(sampleTerms, len(it) > 0 and it[0] notin ['P','E','L','T','H','S','Z'])
    if len(userTerms) > 0:
      let count = min(10, len(userTerms))
      echo &"🔤 Примеры термов: {join(userTerms[0..<count], \", \")}"

  echo repeat("─", 65)
  echo "🔍 Команды: запрос | /debug <слово> | /terms | /help | exit"
  echo repeat("─", 65)

  while true:
    write(stdout, "\n🔎 > ")
    flushFile(stdout)

    var line = ""
    try:
      line = readLine(stdin)
    except EOFError:
      echo ""
      break

    let input = strip(line)
    if len(input) == 0 or toLowerAscii(input) in ["exit", "quit", "выход", "вых"]:
      break

    if startsWith(input, "/"):
      let
        parts = splitWhitespace(input)
        cmd = toLowerAscii(parts[0])
      
      case cmd
      of "/debug", "/dbg", "/отладка":
        if len(parts) >= 2:
          showDebugInfo(searcher, join(parts[1..^1], " "))
        else:
          echo "   Использование: /debug <слово или фраза>"
      
      of "/terms", "/термы":
        var prefix = ""
        if len(parts) >= 2:
          prefix = parts[1]
          
        let terms = if len(prefix) > 0: getAllTerms(searcher, prefix) else: getAllTerms(searcher)
        if len(terms) > 0:
          if len(prefix) > 0:
            echo &"📋 Термы с префиксом '{prefix}':"
          else:
            echo "📋 Термы:"
          var count = 0
          for t in terms:
            if len(t) > 0 and t[0] notin ['P','E','L','T','H','S','Z']:
              echo &"   • {t}"
              inc(count)
              if count >= 30: break
        else:
          echo "   ⚪ Термы не найдены"
      
      of "/help", "/?", "/помощь":
        echo """
   📖 Доступные команды:
      /debug <слово>   — показать стем и совпадения в индексе
      /terms [префикс] — список термов в индексе
      /help            — эта справка
      exit / quit      — выход
      
   💡 Советы по поиску:
      • Кириллица: "программирование", "алгоритм"
      • Фраза: "машинное обучение" (в кавычках)
      • Булев: "книга AND язык" или "код -черновик"
      • Wildcard: "програ*" найдёт "программа", "программирование"
      • Регистр не важен: "Python" = "python"
        """
      
      else:
        echo &"   ⚠️ Неизвестная команда: {cmd}. Введите /help для справки."
      continue

    echo &"\n🔎 Запрос: \"{input}\""
    
    try:
      # Деструктуризация кортежа из smartSearch
      let (results, stats) = smartSearch(searcher, input, limit = 15)

      if len(results) == 0:
        echo "   ⚪ Результатов нет."
        if len(splitWhitespace(input)) == 1 and len(input) > 2:
          echo "   💡 Попробуйте: /debug \"", input, "\" для анализа"
          echo "   💡 Или используйте wildcard: \"", input, "*\""
        if len(stats.correctedQuery) > 0:
          echo &"   ✏️ Возможно, вы искали: \"{stats.correctedQuery}\""
      else:
        echo &"   📊 Найдено ~{stats.totalEstimated} | Показано: {stats.returnedCount} | Время: {stats.queryTimeMs:.1f}мс"
        echo repeat("─", 65)

        for r in results:
          let fname = extractFilename(r.path)
          echo &"   [{r.rank+1:2d}] {fname:<45} ({r.percent:3d}%)"
          if len(r.snippet) > 0:
            let snip = if len(r.snippet) > 110: r.snippet[0..109] & "…" else: r.snippet
            echo &"        {snip}"
        echo repeat("─", 65)
        
    except XapianCppError as e:
      echo &"   ❌ Ошибка Xapian: {e.msg}"
    except Exception as e:
      echo &"   ❌ Ошибка: {e.msg}"
      echo "   💡 Попробуйте /debug для диагностики"

  close(searcher)
  echo "\n🏁 Завершено. База индекса: ", INDEX_DIR

when isMainModule:
  main()