# Концепция

Главная мысль: **время жизни нужно только тому, что работает само**: подпискам,
таймерам, задачам. Значению оно не нужно.

| Примитив | Что это | Нужен `Scope`? |
| --- | --- | --- |
| `Fact<T>` | Значение, которое можно читать и слушать | Нет |
| `Event<E>` | Разовое событие без текущего значения | Нет |
| `Pipeline` | Очередь асинхронных задач | Да, `own` |
| `Scope` | Время жизни: закрывает всё, чем владеет | Да, `own` у родителя |

`Fact` и `Event` создаются как обычные объекты, и убирает их сборщик мусора.
Вычисляемый факт подписан на свои входы, только пока его кто-то слушает.

## Правила

1. Контроллер **сам является** `Scope`: `class SearchController with Scope`.
2. Подписки запускаются в конструкторе. Отдельного этапа `mount` нет.
3. Родитель берёт готовый контроллер: `app.own(SearchController(api))`.
4. `dispose()` можно переопределять, родитель его вызовет.
5. Нужно закончить что-то раньше? Создай для этого дочерний `Scope`.
6. Ошибки обработчиков и очистки уходят в зону как необработанные.

## Scope целиком

```dart scope
/// Всё, что можно закончить: задачи, подписка, другой Scope.
abstract interface class Disposable {
  void dispose();
}

/// Время жизни. Закрывает всё, чем владеет, в обратном порядке.
mixin class Scope implements Disposable {
  final _owned = <Disposable>{};
  Scope? _parent;
  bool _isDisposed = false;

  bool get isDisposed => _isDisposed;

  /// Привязывает [item] к этому Scope и возвращает его.
  ///
  /// Закрытый Scope сразу закрывает и [item].
  T own<T extends Disposable>(T item) {
    if (_isDisposed) {
      item.dispose();
      return item;
    }
    _owned.add(item);
    if (item case final Scope child) child._parent = this;
    return item;
  }

  /// Вызывает [release], когда Scope закроется.
  void onDispose(void Function() release) => own(_Release(release));

  /// Слушает [stream], пока Scope открыт.
  void listen<T>(Stream<T> stream, void Function(T value) onData) {
    if (_isDisposed) return;
    final subscription = stream.listen(onData);
    onDispose(() => unawaited(subscription.cancel()));
  }

  @override
  @mustCallSuper
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _parent?._owned.remove(this);
    _parent = null;

    final items = _owned.toList().reversed;
    _owned.clear();
    for (final item in items) {
      try {
        item.dispose();
      } on Object catch (error, stack) {
        // Одна ошибка не мешает закрыть остальное.
        Zone.current.handleUncaughtError(error, stack);
      }
    }
  }
}

final class _Release implements Disposable {
  _Release(this._release);

  final void Function() _release;

  @override
  void dispose() => _release();
}
```

## Остальные примитивы

Это только API. Реализация остаётся от текущего движка.

```dart
sealed class Fact<T> implements ValueListenable<T> {
  T get value; // Чтение внутри DerivedFact создаёт зависимость.
  Stream<T> get stream; // Только изменения, без текущего значения.
}

final class MutableFact<T> extends Fact<T> {
  MutableFact(T initial);
  set value(T next);
}

final class DerivedFact<T> extends Fact<T> {
  DerivedFact(T Function() compute);
}

final class Event<E> {
  void emit(E event);
  Stream<E> get stream;
}

final class Pipeline implements Disposable {
  Pipeline(EventTransformer<Object?, Object?> transformer);
  Future<R> run<R>(Future<R> Function(PipelineEventContext context) task);
  void dispose(); // Отменяет задачи.
}

/// Слушатели узнают о нескольких изменениях один раз.
R batch<R>(R Function() action);
```

## Всё остальное строится сверху

Например, `when` не требует ничего нового. Пока условие истинно, открыт дочерний
`Scope`, и внутри него работают любые методы:

```dart when
extension ScopeReactions on Scope {
  void when(Fact<bool> condition, void Function(Scope active) body) {
    Scope? active;
    void update(bool isOn) {
      if (!isOn) {
        active?.dispose();
        active = null;
      } else if (active == null) {
        body(active = own(Scope()));
      }
    }

    listen(condition.stream, update);
    update(condition.value);
  }
}
```

## Пример

```dart example
final class SearchController with Scope {
  SearchController(this._api) {
    listen(query.stream, _onQuery);
  }

  final Api _api;

  final query = MutableFact('');
  final results = MutableFact(const <String>[]);
  final opened = Event<String>();

  late final hasResults = DerivedFact(() => results.value.isNotEmpty);
  late final _requests = own(Pipeline(restartable()));

  void _onQuery(String text) => unawaited(
    _requests.run((context) async {
      final found = await _api.search(text);
      if (context.isActive) results.value = found;
    }),
  );
}

Future<void> main() async {
  final app = Scope();
  final search = app.own(SearchController(Api()));

  app
    ..listen(search.opened.stream, (item) => print('открыт: $item'))
    ..when(search.hasResults, (active) {
      print('результаты показаны');
      active.onDispose(() => print('результаты скрыты'));
    });

  search.query.value = 'к';
  search.query.value = 'кот'; // Отменяет предыдущий запрос.
  await Future<void>.delayed(const Duration(milliseconds: 20));
  // результаты показаны

  search.opened.emit(search.results.value.first);
  // открыт: кот 1

  app.dispose(); // Закрывает поиск, его запросы, подписки и when.
  // результаты скрыты
}
```

## Что уходит

- `ScopeMixin`, `mount`, `own` с отложенным запуском и ошибка «Not mounted».
- `scope.source`, `scope.derived`, `scope.event`: у примитивов свои конструкторы.
- Отдельный граф у каждого корня. Граф один на изолят, поэтому любые факты можно
  читать вместе, а контроллеру не нужен родитель, чтобы их создать.
- `errorReporter`.

## Цена и открытые вопросы

- **Подписки стартуют при создании.** Если контроллер создали, но не передали в
  `own` и не закрыли, они продолжат работать.
- **Инспектор.** Сейчас он находит факты через `Scope`. Объяснить отдельный факт
  можно и без этого, а для полного списка нужен другой способ их найти.
- **`dispose()` синхронный.** Дождаться конца асинхронной очистки через него
  нельзя.
