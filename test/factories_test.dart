import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';

import 'support.dart';

final class _Cart with Scope {
  late final items = fact(const <String>[], label: 'items');
  late final length = derived(() => items.value.length, label: 'length');
  late final checkedOut = event<int>(label: 'checkedOut');
  late final orders = pipeline(transformer: sequential());
}

void main() {
  test('a controller creates its parts with short names', () async {
    final cart = _Cart();
    final payloads = <int>[];
    cart
      ..on(cart.checkedOut, payloads.add)
      ..items.update((items) => [...items, 'tea'])
      ..checkedOut.emit(cart.length.value);
    expect(payloads, [1]);
    expect(
      [
        cart.items.label,
        cart.checkedOut.label,
        '${Inspector().explain(cart.length)}',
      ],
      ['items', 'checkedOut', startsWith('length = present (derived)')],
    );

    expect(await cart.orders.run((context) async => context.isActive), isTrue);
    cart.dispose();
    expect(await cart.orders.run((context) async => context.isActive), isFalse);
    // The controller does not own its facts, so they outlive it.
    cart.items.value = const [];
    expect(cart.length.value, 0);
  });

  test('facts take a custom equality', () {
    final scope = Scope();
    final source = scope.fact(1, equality: (a, b) => a.isEven == b.isEven);
    final parity = scope.derived(
      () => [source.value.isEven],
      equality: (a, b) => a.single == b.single,
    );
    final first = parity.value;
    source.value = 3;
    expect([source.value, parity.value], [1, same(first)]);
  });
}
