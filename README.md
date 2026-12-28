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
`ValueListenable`. The facts and the event can outlive `checkout`. Disposing
the scope removes the connections it owns.

A fact that nobody refers to needs no disposal. If something may still hold it,
call `fact.dispose()` or create it with `scope.fact(0)`, and the scope will do
it. The fact then keeps its value, forgets all listeners and accepts no more
writes.

## Asynchronous work

Use a `Pipeline` to decide what happens when another task arrives:

| Strategy | Behavior |
| --- | --- |
| `sequential()` | Run tasks in arrival order, one at a time. |
| `concurrent()` | Run tasks independently. |
| `restartable()` | Mark the previous task inactive when a new one starts. |
| `droppable()` | Mark new tasks inactive while another task is running. |

Cancellation is cooperative. A task may already have started, so check
`context.isActive` after awaiting work and before applying the result.
The [search example](https://github.com/arxdeus/evidence/blob/v1.0.0/example/evidence_example.dart)
uses `restartable()` to keep older responses from replacing newer results.

## Debugging

Import `package:evidence/inspector.dart` for traces, explanations and error
reports. The optional [DevTools extension](https://pub.dev/packages/evidence_devtools)
and [Flutter inspector](https://pub.dev/packages/evidence_flutter_inspector)
are separate packages, not dependencies of `evidence`.
