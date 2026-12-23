import 'package:flutter/foundation.dart';

/// Starts and stops picking widgets.
///
/// Not a fact, so that the inspector does not show up in what it inspects.
final class EvidenceInspectorController {
  final _isActive = ValueNotifier(false);

  /// Whether taps pick widgets instead of reaching the app.
  ValueListenable<bool> get isActive => _isActive;

  /// Starts picking.
  void activate() => _isActive.value = true;

  /// Gives the taps back to the app.
  void deactivate() => _isActive.value = false;

  /// Starts or stops picking.
  void toggle() => _isActive.value = !_isActive.value;

  /// Releases the listeners. The controller cannot be used afterwards.
  void dispose() => _isActive.dispose();
}
