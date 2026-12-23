// A small shop that never stops. Run it, open the printed DevTools address and
// choose the Evidence tab:
//
//   dart run --enable-vm-service example/evidence_devtools_example.dart
import 'dart:async';
import 'dart:io';

import 'package:evidence/evidence.dart';
import 'package:evidence_devtools/evidence_devtools.dart';

final class Product {
  const Product(this.name, this.price);

  final String name;
  final int price;
}

const _products = [Product('tea', 4), Product('milk', 2), Product('honey', 9)];

final class Cart with Scope {
  Cart(this.discount);

  final ValueListenable<int> discount;

  late final items = fact(const <Product>[], label: 'items');
  late final isEmpty = derived(() => items.value.isEmpty);
  late final subtotal = derived(
    () => items.value.fold(0, (sum, product) => sum + product.price),
  );
  late final total = derived(() => subtotal.value - discount.value);
  late final checkedOut = event<int>(label: 'checkedOut');
  late final payments = pipeline(transformer: sequential());

  void add(Product product) => items.value = [...items.value, product];

  void checkOut() {
    checkedOut.emit(total.value);
    unawaited(
      payments.run((_) => Future<void>.delayed(const Duration(seconds: 5))),
    );
    items.value = const [];
  }
}

final class Shop with Scope {
  Shop() {
    onChange(cart.subtotal, (_, sum) => discount.value = sum ~/ 10);
    on(cart.checkedOut, (_) => orderCount.value++);
    periodic(const Duration(seconds: 1), _simulate);
  }

  late final discount = fact(0, label: 'discount');
  late final orderCount = fact(0);
  late final cart = own(Cart(discount));

  /// Fails until the first order.
  late final average = derived(
    () => orderCount.value == 0
        ? throw StateError('no orders yet')
        : cart.subtotal.value ~/ orderCount.value,
  );

  void _simulate() {
    final count = cart.items.value.length;
    if (count == _products.length) return cart.checkOut();
    cart.add(_products[count]);
    stdout.writeln('Added ${_products[count].name}');
  }
}

void main() {
  enableEvidenceTimeline();
  runZonedGuarded(() {
    final shop = Shop();
    shop.average.addListener(() {});
    shop.cart.isEmpty.addListener(() {});
  }, (error, _) => stdout.writeln('Caught: $error'));
}
