# libXapian
Высокоуровневый API для индексации и полнотекстового поиска через Xapian



## Снимки экрана
![Результаты работы тестового приложения]("./screenshots/Clipboard 1.png")
![Результаты работы тестового приложения]("./screenshots/Clipboard 1.png")


# libXapian & docsWorker
[![Nim](https://img.shields.io/badge/Nim-2.2.8%2B-yellow.svg)](https://nim-lang.org)
[![Xapian](https://img.shields.io/badge/Xapian-1.4.x-blue.svg)](https://xapian.org)
[![License](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

> 🦄 Высокоуровневый Nim API для полнотекстового поиска и индексации через Xapian.  
> 📦 Включает низкоуровневый FFI-мост (`libXapian.nim`) и готовый к использованию рабочий слой (`docsWorker.nim`).

---

## 📖 Описание
Проект предоставляет идиоматичную обёртку над `xapian-core 1.4.x` для языка Nim.  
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
sudo apt install libxapian-dev gcc g++

# macOS
brew install xapian gcc





