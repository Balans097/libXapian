# libXapian
Высокоуровневый API для индексации и полнотекстового поиска через Xapian



## Снимки экрана
![Результаты работы тестового приложения](./screenshots/Clipboard_1.png)
![Результаты работы тестового приложения](./screenshots/Clipboard_2.png)


# libXapian & docsWorker
[![Nim](https://img.shields.io/badge/Nim-2.2.8%2B-yellow.svg)](https://nim-lang.org)
[![Xapian](https://img.shields.io/badge/Xapian-2.2.x-blue.svg)](https://xapian.org)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> 🦄 Высокоуровневый Nim API для полнотекстового поиска и индексации через Xapian.  
> 📦 Включает низкоуровневый FFI-мост (`libXapian.nim`) и готовый к использованию рабочий слой (`docsWorker.nim`).

---

## 📖 Описание
Проект предоставляет идиоматичную обёртку над `xapian-core 2.2.x` для языка Nim.  
В отличие от прямых C++ биндингов, библиотека решает типичные проблемы взаимодействия Nim и Xapian:
- 🔗 **Мост исключений**: перехват `Xapian::Error` в C++ и конвертация в `CatchableError` в Nim без крахов RTTI.
- 🌍 **UTF-8 / Кириллица**: безопасная работа с юникодом, корректный стемминг (`STEM_ALL`), защита от dangling pointers при чтении `std::string`.
- 📊 **Готовые воркеры**: `IndexWorker` (чтение/запись) и `SearchWorker` (только чтение) с встроенной маршрутизацией полей, весовыми схемами и форматированием вывода.

---

## ✨ Возможности
| Функция | Описание |
|---------|----------|
| 🔍 Режимы поиска | `Exact`, `Phrase`, `Boolean`, `Fuzzy/Wildcard`, `Near` |
| ⚖️ Весовые схемы | BM25, BM25+, TF-IDF, Bool, Trad, DLH, DPH |
| 🏷 Фильтрация по полям | Путь, заголовок, расширение, язык, дата, размер |
| 📝 Сниппеты & Подсветка | Автогенерация контекста с `…` и ANSI/HTML-подсветка терминов |
| 🔤 Раскрытие запроса | ESet (псевдорелевантная обратная связь) + фильтрация служебных префиксов |
| 🌐 Spell Correction | Предложение исправлений опечаток через `get_spelling_suggestion` |
| 📦 Форматы вывода | Terminal Table, JSON, CSV, HTML, Markdown, Plain Text |
| 💾 In-Memory & Disk | Тестирование в памяти или персистентное хранение (Glass backend) |

---

## 🛠 Установка и требования

### Системные зависимости
```bash

# Fedora/RHEL
sudo dnf install xapian-core-devel

# Debian/Ubuntu
# В репозиториях обычно 1.4.x — нужна сборка xapian-core 2.2.x из исходников
sudo apt install gcc g++

# macOS
brew install xapian gcc







---

## 🔧 Изменения последней ревизии (проверено на Xapian 2.2.1, Nim 2.4.4)

**Исправлено**
- Запрос с пунктуацией («кошки, собаки») не находил ничего: теперь запросы разбираются тем же `TermGenerator`, что и документы.
- `indexDocument` записывал размер 0 — теперь длина содержимого.
- `ext:txt` и `type:` не работали (терм хранится как `.txt`, а `type:` не индексировался) — значения нормализуются, `type:` = `ext:`; `path:` теперь работает для путей до 240 байт.
- Слова заголовка не находились обычным поиском — заголовок индексируется и без префикса.
- Исправление опечаток не работало (не строился словарь) — включён `TERMGEN_SPELLING` для дисковых баз; коррекция по каждому слову.
- Нативный снипет не подсвечивал слова (стемы без префикса `Z`) — добавлены `Z`-термы в запрос снипета.
- Ручной снипет не учитывал запрос — теперь центрируется на найденных словах.
- `highlightTerms` портил ANSI-коды при коротких термах — один проход, без учёта регистра.
- `shouldSkip` отбрасывал все файлы, если корень лежит внутри каталога `build`, `dist` и т.п.
- `clearIndex` для in-memory создавал на диске каталог `:memory:`.
- Исключения Xapian (неверный docid, нет базы, неизвестный язык стеммера, блокировка) теперь `XapianCppError`, а не аварийное завершение.
- `searchByPath` возвращал все пути «больше» префикса — теперь именно с данным префиксом.
- Хэш файла при ошибке `getFileInfo` был одинаков у всех файлов.
- Обход: циклы символических ссылок, неверное разрешение относительных ссылок на каталоги.
- HTML/CSV-вывод не экранировал данные; HTML-разбор учитывает `<script>`, `<style>`, комментарии и сущности; JSON разбирается настоящим парсером.
- `close` идемпотентен; `.json`/бинарные файлы и UTF-16/windows-1251/BOM обрабатываются корректно.

**Добавлено**: `indexDirectoryIncremental` (+`SyncReport`), `findDocIdByPath`, `getIndexedPaths`, `deleteByPathPrefix`, `getDocumentByPath`, `getDocumentData`, `autocomplete`, `searchByLang`, `removeSpelling`/`removeSynonym`/`clearSynonyms`, `isOpen`, `newStemSafe`, `decodeText`/`cp1251ToUtf8`/`utf16ToUtf8`, `escapeHtml`; в libXapian — бинарно-безопасные `newQueryValueRange/Ge/Le(XapianBytes)` и `addRangeProcessor(..., grouping)`.

**Ограничения Xapian**: in-memory бэкенд не поддерживает исправление опечаток, синонимы и ревизии.
