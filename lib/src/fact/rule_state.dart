part of 'fact.dart';

/// Where a rule stands: a set of flags packed into one integer.
///
/// The members ask to be inlined: calls would slow the rules down by 5-20 %.
extension type const _RuleState(int value) {
  /// The state of a new rule.
  static const none = _RuleState(0);

  /// There is an outcome.
  static const computed = _RuleState(1 << 0);

  /// The inputs report their changes to the rule.
  static const subscribed = _RuleState(1 << 1);

  /// The outcome needs no check: until an input changes or, without a
  /// subscription, until the outermost read ends.
  static const fresh = _RuleState(1 << 2);

  /// The rule is being checked or evaluated.
  static const running = _RuleState(1 << 3);

  @pragma('vm:prefer-inline')
  bool get isComputed => _hasAny(computed);

  @pragma('vm:prefer-inline')
  bool get isSubscribed => _hasAny(subscribed);

  @pragma('vm:prefer-inline')
  bool get isFresh => _hasAny(fresh);

  @pragma('vm:prefer-inline')
  bool get isRunning => _hasAny(running);

  /// Whether a read has to check the inputs first.
  @pragma('vm:prefer-inline')
  bool get needsCheck => !_hasAny(fresh | running);

  /// Adds [flags].
  @pragma('vm:prefer-inline')
  _RuleState operator |(_RuleState flags) => _RuleState(value | flags.value);

  /// Removes [flags].
  @pragma('vm:prefer-inline')
  _RuleState operator -(_RuleState flags) => _RuleState(value & ~flags.value);

  @pragma('vm:prefer-inline')
  bool _hasAny(_RuleState flags) => value & flags.value != 0;
}
