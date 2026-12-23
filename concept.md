# Концепция

Evidence помогает строить приложение из независимых концептов и явных
синхронизаций между ними. Идея взята из работы
[Concepts & Synchronizations](https://arxiv.org/abs/2508.14511).

| Примитив | Что это | Знает о |
| --- | --- | --- |
| `Fact<T>` | Состояние: базовое (`MutableFact`) или вычисляемое (`DerivedFact`) | Ни о чём |
| `Event<E>` | Триггер с payload, без текущего значения | Ни о чём |
| `Scope` | Время жизни: закрывает всё, чем владеет | Ни о чём |
| Синхронизации | `on`, `onChange`, `when` и другие правила между фактами и событиями | Обо всех трёх |

**Время жизни нужно только тому, что работает само:** подпискам, таймерам,
задачам. Факту и событию оно не нужно, их убирает сборщик мусора.

## Концепт

Обычный класс. Факты хранят его состояние, методы выполняют действия, события
сообщают о случившемся. О других концептах он не знает.

```dart example
/// Концепт: поиск. О журнале и сессии не знает.
final class Search with Scope {
  Search(this._api) {
    onChange(query, (_, text) => _find(text));
  }

  final Future<List<String>> Function(String text) _api;

  final query = MutableFact('', label: 'query');
  final results = MutableFact(const <String>[], label: 'results');
  final opened = Event<String>(label: 'opened');

  late final hasResults = DerivedFact(
    () => results.value.isNotEmpty,
    label: 'hasResults',
  );
  late final _requests = own(Pipeline(transformer: restartable()));

  void open(int index) => opened.emit(results.value[index]);

  void _find(String text) => unawaited(
    _requests.run((context) async {
      final found = await _api(text);
      if (context.isActive) results.value = found;
    }),
  );
}

/// Концепт: кто пользуется приложением.
final class Session {
  final user = MutableFact<String?>(null);
}
```

## Синхронизация

Читается как *когда*, *где*, *тогда*: произошло событие, выполнено условие,
вызвать действие. Живёт в `Scope` и заканчивается вместе с ним.

```dart example
/// Синхронизации. Только здесь концепты встречаются.
void connect(
  Scope app,
  Search search,
  Session session,
  void Function(String line) log,
) {
  app
    ..on(search.opened, (item) {
      final user = session.user.value;
      if (user == null) return;
      log('$user открывает: $item');
    })
    ..when(search.hasResults, (active) {
      log('результаты показаны');
      active.onDispose(() => log('результаты скрыты'));
    });
}
```

Соберём всё вместе:

```dart example
Future<void> run(void Function(String line) log) async {
  final app = Scope();
  final session = Session();
  final search = app.own(Search((text) async => ['$text 1', '$text 2']));
  connect(app, search, session, log);

  search.query.value = 'к';
  search.query.value = 'кот'; // Отменяет предыдущий запрос.
  await Future<void>.delayed(const Duration(milliseconds: 20));
  // результаты показаны

  search.open(0); // Никто не вошёл, синхронизация молчит.
  session.user.value = 'Аня';
  search.open(0);
  // Аня открывает: кот 1

  app.dispose(); // Закрывает поиск, его запросы и синхронизации.
  // результаты скрыты
}
```

Полный код лежит в [example/evidence_example.dart](example/evidence_example.dart).

## Правила

### Факты

1. Чтение `value` внутри `DerivedFact` создаёт зависимость. Правило вычисляет
   значение и ничего не меняет: запись внутри него бросает `StateError`.
2. `DerivedFact` подписан на входы, только пока подписан кто-то на него. Чтобы
   держать его в актуальном состоянии без слушателей, есть `scope.keepAlive`.
3. Слушатели вызываются, когда все факты уже пересчитаны. `batch` объединяет
   несколько записей в одно уведомление.
4. Ошибка правила является таким же результатом, как значение. Её получает
   каждый, кто читает факт, пока не изменится вход.

### Время жизни

1. Контроллер **сам является** `Scope` и запускает подписки в конструкторе.
2. Родитель берёт готовый контроллер: `app.own(Search(api))`.
3. `dispose()` можно переопределять. Родитель его вызовет и закроет контроллер,
   даже если переопределение упало.
4. Ресурсы закрываются в обратном порядке. Закрытый `Scope` ничего не запускает,
   а переданное ему сразу закрывает.
5. Нужно закончить что-то раньше? Создайте дочерний `Scope`.

### Ошибки

Ошибки слушателей, обработчиков, таймеров и очистки уходят в зону как
необработанные и не мешают остальным. Исключение: ошибка условия в `waitUntil`
приходит в его `Future`.

## Синхронизации целиком

| Метод | Что делает |
| --- | --- |
| `on(event, handler)` | Обрабатывает каждый payload |
| `onChange(source, handler)` | Передаёт прошлое и текущее значение |
| `when(condition, body)` | Пока условие истинно, держит открытым дочерний `Scope` |
| `whenPresent(source, body)` | То же для каждого значения, отличного от `null` |
| `listen(stream, onData)` | Слушает поток |
| `bind(stream, fact, mapper)` | Пишет элементы потока в факт |
| `watch(listenable)` | Превращает внешний `ValueListenable` в факт |
| `periodic`, `delay` | Таймеры |
| `waitUntil(source, test)` | Ждёт значения. `false`, если закончился `Scope` или время |
| `keepAlive(fact)` | Держит правило подписанным |
| `prove(claims, ground)` | Добавляет основание, пока жив `Scope` |

`when` не требует отдельных вариантов остальных методов. Внутри него открыт
обычный `Scope`:

```dart
app.when(isOnline, (active) {
  active
    ..periodic(const Duration(minutes: 1), refresh)
    ..on(retryRequested, (_) => refresh());
});
```

### Несколько оснований

`Claims` нужен, когда один вывод поддерживают независимые причины. Каждая
снимается вместе со своим `Scope`, вывод исчезает с последней:

```dart
final keepAwake = Claims.any(label: 'keepAwake');

training.prove(keepAwake, isTraining);
recording.prove(keepAwake, isRecording);

app.when(keepAwake.conclusion, (active) {
  screen.lock();
  active.onDispose(screen.unlock);
});
```

## Инспектор

Подключается отдельно и ничего не стоит, пока не установлен. Ядро знает о нём
только через `Observer`.

```dart
import 'package:evidence/inspector.dart';

final inspector = Inspector(describe: (_, value) => '$value')..install();
print(inspector.explain(search.hasResults));
// hasResults = true (derived)
//   results = [кот 1, кот 2] (source)
```

- **Имена** берутся из `label` у факта и события.
- **Значения скрыты.** Без `describe` видна только форма: `present`, `absent`,
  `true`, имя `enum`.
- **`report()`** подходит для отчёта об ошибке: ничего не вычисляет, не
  использует `describe` и скрывает имена с параметрами.
- **Видно только то, что создано после `install`.** Объяснить отдельный факт
  можно и без установки.

## Цена и ограничения

- **Подписки стартуют при создании.** Если контроллер создали, но не передали в
  `own` и не закрыли, они продолжат работать. То же, если конструктор упал на
  середине.
- **Граф один на изолят.** Любые факты можно читать вместе, поэтому
  независимость концептов держится на соглашении: синхронизации лежат отдельно,
  концепты друг друга не импортируют.
- **Запись не блокируется после закрытия.** Поздний ответ отсекает
  `context.isActive` в `Pipeline` или `isDisposed`.
- **`dispose()` синхронный.** Дождаться конца задач можно через
  `Pipeline.close()`.
- **Участники цикла держат друг друга**, пока подписаны и цикл не разорван.
