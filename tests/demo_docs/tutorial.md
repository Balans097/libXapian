## Быстрый старт

Создайте индекс:
```nim
var w = newIndexWorker("mydb")
```

Добавьте документы:
```nim
discard w.indexDocument("doc:1", "Привет мир")
```

Выполните поиск:
```nim
let (res, stats) = w.search("привет")
```