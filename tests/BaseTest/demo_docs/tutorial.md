## Быстрый старт

Создайте индекс:
```nim
var w = newIndexWorker("mydb")
```

Добавьте документы:
```nim
discard indexDocument(w, "doc:1", "Привет мир")
```

Выполните поиск:
```nim
let (res, stats) = search(w, "привет")
```