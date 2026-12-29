# evidence

Keep state in **facts**, describe what happened with **events**, and use a
**scope** to connect them for as long as needed. The core is pure Dart and
does not depend on Flutter.

```sh
dart pub add evidence
```

## A shopping cart

The cart only needs to know how many items it holds. A rule calculates the
total, and a subscription reports changes while the checkout screen is open.

```dart
import 'package:evidence/evidence.dart';

void main() {
  final quantity = Fact(0);
  final total = Fact.derived(() => quantity.value * 4);
  final added = Event<int>();
  final checkout = Scope();

  checkout.on(added, (count) => quantity.value += count);
  checkout.onChange(total, (before, after) => print('$before -> $after'));

  added.emit(2); // 0 -> 8
  added.emit(1); // 8 -> 12
  checkout.dispose();
  added.emit(1); // Both subscriptions have ended. The total is still 12.
}
```

`Fact.derived` tracks the facts it reads and returns a read-only
`ValueListenable`. The facts and the event were created without a scope, so they
outlive `checkout`. Disposing it only removes the connections it owns.

## Lifetimes

A controller is a scope itself. Its subscriptions and the facts it creates with
`fact` end together with it:

```dart
import 'package:evidence/evidence.dart';

final class Greeting with Scope {
  Greeting(ValueListenable<String> user) {
    onChange(user, (_, name) => text.value = 'Hello, $name');
  }

  late final text = fact('Hello');
}

void main() {
  final user = Fact('Ann');
  final app = Scope();
  final greeting = app.own(Greeting(user));

  greeting.text.addListener(() => print(greeting.text.value));
  user.value = 'Bob'; // Hello, Bob

  app.dispose(); // Ends the greeting, its fact and its subscription.
  user.value = 'Eve'; // Prints nothing.
  print(greeting.text.value); // Hello, Bob
}
```

| Created with | How it ends |
| --- | --- |
| `scope.fact`, `scope.watch`, `scope.pipeline`, `scope.own` | Together with the scope. |
| `Fact(...)` | You may call `dispose`, but do not have to. |
| `Fact.derived`, `Event`, `scope.derived`, `scope.event` | There is no `dispose`. Remove the listeners you have added yourself. |

A disposed fact keeps its value, so reading it is safe. It forgets its
listeners, streams and rules and ignores new ones. Writing to it is a mistake:
an assertion fails in debug builds, and release builds ignore the write. After
an `await`, check `isDisposed` before you write to a fact of the scope.

### Avoid leaks

Anything that nobody refers to is collected without `dispose`. A leak needs
something that lives longer and still holds it:

- Let the side with the shorter life own the subscription. A screen that
  observes the session calls `screen.onChange(session.user, ...)`.
- Give each screen its own scope. A scope holds what it has created or observes
  until it ends, so `app.fact(...)` is wrong for facts that come and go. Use
  `Fact(...)` for them.
- Undo `addListener` with `removeListener` and `stream.listen` with `cancel`,
  unless the fact is disposed. A scope does this for its own subscriptions only.
- Check it in a test: once the screen is disposed and nobody else listens,
  `session.user.hasListeners` should be `false`.

## Asynchronous work

Use a `Pipeline` to decide what happens when another task arrives:

| Strategy | Behavior |
| --- | --- |
| `sequential()` | Run tasks in arrival order, one at a time. |
| `concurrent()` | Run tasks independently. |
| `restartable()` | Mark the previous task inactive when a new one starts. |
| `droppable()` | Skip new tasks while another task is running. |

Cancellation is cooperative. A task may already have started, so check
`context.isActive` after awaiting work and before applying the result.
A task skipped by `droppable()` is never called: `run` returns `null`, or throws
`PipelineCancelled` if the type of the result does not allow `null`.
The tasks of a pipeline created with `scope.pipeline` also become inactive when
the scope ends.
The [search example](https://github.com/arxdeus/evidence/blob/v1.1.0/example/evidence_example.dart)
uses `restartable()` to keep older responses from replacing newer results.

## Debugging

Import `package:evidence/inspector.dart` for traces, explanations and error
reports. The optional [DevTools extension](https://pub.dev/packages/evidence_devtools)
and [Flutter inspector](https://pub.dev/packages/evidence_flutter_inspector)
are separate packages, not dependencies of `evidence`.
