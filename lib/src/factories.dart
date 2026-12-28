import 'package:evidence/src/event.dart';
import 'package:evidence/src/fact/fact.dart';
import 'package:evidence/src/pipeline/pipeline.dart';
import 'package:evidence/src/scope.dart';
import 'package:listen/listen.dart';

/// Short names for the parts of a controller.
///
/// ```dart
/// final class Cart with Scope {
///   late final items = fact(const <Item>[]);
///   late final isEmpty = derived(() => items.value.isEmpty);
///   late final checkedOut = event<List<Item>>();
/// }
/// ```
///
/// The fields are `late`, because an initializer cannot use `this` otherwise.
///
/// The scope disposes its facts and pipelines. Values from [derived] and events
/// have no end: listeners that were added without a scope have to be removed.
extension Factories on Scope {
  /// Creates a [Fact] that starts with [initial] and that this scope disposes.
  ///
  /// The scope refers to the fact until then. Use [Fact.new] for a fact that
  /// lives longer than the scope or much shorter.
  Fact<T> fact<T>(
    T initial, {
    String? label,
    bool Function(T, T)? equality,
  }) => own(Fact(initial, label: label, equality: equality));

  /// Creates a value computed by [compute]. See [Fact.derived].
  ValueListenable<T> derived<T>(
    T Function() compute, {
    String? label,
    bool Function(T, T)? equality,
  }) => Fact.derived(compute, label: label, equality: equality);

  /// Creates an [Event].
  Event<E> event<E>({String? label}) => Event(label: label);

  /// Creates a [Pipeline] that this scope disposes.
  Pipeline pipeline({
    required EventTransformer<Object?, Object?> transformer,
  }) => own(Pipeline(transformer: transformer));
}
