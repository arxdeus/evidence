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
  });

  group('the facts of a controller end with it', () {
    test('and forget all their subscribers', () async {
      final cart = _Cart();
      final calls = <Object?>[];
      void listener() => calls.add(cart.items.value);
      cart.items.addListener(listener);
      final subscription = cart.items.stream.listen(calls.add);
      cart.length.addListener(() => calls.add(cart.length.value));
      expect(cart.items.hasListeners, isTrue);

      cart.dispose();
      expect(cart.items.hasListeners, isFalse);
      expect(() => cart.items.value = ['tea'], throwsA(isA<AssertionError>()));
      expect(calls, isEmpty);
      expect((cart.items.value, cart.length.value), (const <String>[], 0));
      await subscription.cancel();
    });

    test('if an owner of the controller ends', () {
      final app = Scope();
      final items = app.own(_Cart()).items..subscribed();
      app.dispose();
      expect(items.hasListeners, isFalse);
    });

    test('even if they are first used after its end', () {
      final cart = _Cart()..dispose();
      cart.items.subscribed();
      expect((cart.length.value, cart.items.hasListeners), (0, false));
    });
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
