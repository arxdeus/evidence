import 'dart:async';

import 'package:evidence/evidence.dart';
import 'package:evidence/inspector.dart';
import 'package:evidence_flutter_inspector/evidence_flutter_inspector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _refresh = Duration(milliseconds: 700);

final _panel = find.byKey(const ValueKey('evidence_inspector_panel'));
final _handle = find.byKey(const ValueKey('evidence_inspector_handle'));

void main() {
  late Inspector inspector;
  late EvidenceInspectorController controller;

  setUp(() {
    inspector = Inspector(describe: (_, value) => '$value')..install();
    controller = EvidenceInspectorController();
  });

  tearDown(() {
    inspector.uninstall();
    controller.dispose();
  });

  Future<void> pumpApp(
    WidgetTester tester,
    Widget home, {
    Inspector? other,
    bool isEnabled = true,
  }) => tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => EvidenceInspector(
        inspector: other ?? inspector,
        controller: controller,
        isEnabled: isEnabled,
        child: child!,
      ),
      home: Scaffold(body: Center(child: home)),
    ),
  );

  /// Starts the inspector and taps [target], which the app must not notice.
  Future<void> pick(WidgetTester tester, Finder target) async {
    controller.activate();
    await tester.pump();
    await tester.tapAt(tester.getCenter(target));
    await tester.pump();
  }

  /// Taps [target] in the panel, which may have to scroll first.
  Future<void> tapInPanel(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
  }

  Finder inPanel(Finder finder) =>
      find.descendant(of: _panel, matching: finder);

  testWidgets('starts with the button and ends with the cross', (tester) async {
    await pumpApp(tester, const Text('target'));
    await tester.tap(find.byTooltip('Inspect facts'));
    await tester.pump();
    expect(find.textContaining('Tap a widget'), findsOneWidget);

    await tester.tap(find.byTooltip('Close the inspector'));
    await tester.pump();
    expect(find.textContaining('Tap a widget'), findsNothing);
    expect(controller.isActive.value, isFalse);
  });

  testWidgets('leaves nothing in the tree when it is disabled', (tester) async {
    await pumpApp(tester, const Text('target'), isEnabled: false);
    controller.activate();
    await tester.pump();
    expect(find.byTooltip('Inspect facts'), findsNothing);
    expect(find.textContaining('Tap a widget'), findsNothing);
  });

  testWidgets('shows the fact of the tapped widget, not the tap to the app', (
    tester,
  ) async {
    final count = Fact(3, label: 'count');
    final doubled = Fact.derived(() => count.value * 2, label: 'doubled');
    var taps = 0;
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: doubled,
        builder: (context, value, _) => TextButton(
          onPressed: () => taps++,
          child: Text('value $value'),
        ),
      ),
    );
    await pick(tester, find.text('value 6'));
    await tester.tap(find.byTooltip('Select the widget above'));
    await tester.pump();

    expect(taps, 0);
    expect(inPanel(find.text('doubled')), findsWidgets);
    expect(inPanel(find.text('Computed from count')), findsOneWidget);
    expect(inPanel(find.text('count')), findsOneWidget);

    // Follows changes, keeps the last one in the history.
    count.value = 5;
    await tester.pump(_refresh);
    expect(inPanel(find.text('10')), findsOneWidget);
    expect(inPanel(find.textContaining('6 -> 10')), findsOneWidget);
  });

  testWidgets('leads from a rule to its inputs and back', (tester) async {
    final user = Fact<String?>(null, label: 'user');
    final name = Fact.derived<String?>(() => require(user), label: 'name');
    final title = Fact.derived(() => 'Hi ${name.value}', label: 'title');
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: title,
        builder: (context, value, _) => Text(value),
      ),
    );
    await pick(tester, find.text('Hi null'));
    await tapInPanel(tester, inPanel(find.text('name')));
    expect(
      inPanel(
        find.text('Absent, and so is user'),
      ),
      findsOneWidget,
    );
    await tapInPanel(tester, inPanel(find.byTooltip('Back')));
    expect(inPanel(find.text('Computed from name')), findsOneWidget);
  });

  testWidgets('explains a failed rule', (tester) async {
    final user = Fact<String?>('Ann', label: 'user');
    final name = Fact.derived<String>(() => require(user), label: 'name');
    final title = Fact.derived(() => 'Hi ${name.value}', label: 'title');
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: title,
        builder: (context, value, _) => Text(value),
      ),
    );
    await pick(tester, find.text('Hi Ann'));

    final errors = <Object>[];
    runZonedGuarded(() => user.value = null, (error, _) => errors.add(error));
    expect(errors.single, isA<MissingFactException>());
    await tester.pump(_refresh);
    expect(
      inPanel(find.text('title: Failed together with name')),
      findsOneWidget,
    );
    await tapInPanel(tester, inPanel(find.text('name')));
    expect(inPanel(find.text('Missing required fact: user')), findsOneWidget);
  });

  testWidgets('finds facts behind streams, notifiers and diagnostics', (
    tester,
  ) async {
    final streamed = Fact(1, label: 'streamed');
    final inherited = Fact(2, label: 'inherited');
    final declared = Fact(3, label: 'declared');
    final notifier = ValueNotifier(4);
    addTearDown(notifier.dispose);
    await pumpApp(
      tester,
      _Scope(
        notifier: inherited,
        child: _Card(
          fact: declared,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              StreamBuilder(
                stream: streamed.stream,
                builder: (context, _) => const Text('stream'),
              ),
              ListenableBuilder(
                listenable: notifier,
                builder: (context, _) => const Text('notifier'),
              ),
              const Offstage(child: Text('hidden')),
            ],
          ),
        ),
      ),
    );
    await pick(tester, find.text('stream'));
    expect(inPanel(find.text('streamed')), findsOneWidget);

    await tester.tap(find.byTooltip('Select the widget above'));
    await tester.pump();
    final copied = _captureClipboard(tester);
    await tester.tap(find.byTooltip('Copy a report'));
    await tester.pump();
    final report = copied.single;
    expect(report, contains('Widget: _Card'));
    expect(report, contains('evidence_inspector_test.dart:'));
    expect(report, contains('Read by _Card (this widget)'));
    expect(report, contains('Read by _Card through _Scope (this widget)'));
    expect(report, contains('Read by StreamBuilder<int> (inside)'));
    // The animations of Flutter and its Material library are left out.
    expect(
      report.split('Other sources').last.trim(),
      matches(RegExp(r'^- ValueNotifier<int>#\w+ = 4 \(inside\)$')),
    );
    expect(report, isNot(contains('FadeTransition')));
  });

  testWidgets('hides values that the inspector does not reveal', (
    tester,
  ) async {
    final secret = Fact('hunter2', label: 'secret');
    final plain = ValueNotifier('letmein');
    addTearDown(plain.dispose);
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: secret,
        builder: (context, _, _) => ValueListenableBuilder(
          key: const ValueKey('ann@example.com'),
          valueListenable: plain,
          builder: (context, _, _) => const Text('target'),
        ),
      ),
      other: Inspector(),
    );
    final copied = _captureClipboard(tester);
    await pick(tester, find.text('target'));
    await tester.tap(find.byTooltip('Copy a report'));
    await tester.pump();
    await tester.pump();

    expect(find.byTooltip('Copied'), findsOneWidget);
    expect(copied.single, contains('secret = present'));
    expect(copied.single, isNot(contains('hunter2')));
    expect(copied.single, isNot(contains('letmein')));
    expect(copied.single, isNot(contains('ann@example.com')));
    expect(inPanel(find.textContaining('hunter2')), findsNothing);
  });

  testWidgets('keeps the state during a pause, but not a removed widget', (
    tester,
  ) async {
    final count = Fact(1, label: 'count');
    final isVisible = ValueNotifier(true);
    addTearDown(isVisible.dispose);
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: isVisible,
        builder: (context, visible, _) => visible
            ? ValueListenableBuilder(
                valueListenable: count,
                builder: (context, value, _) => Text('count $value'),
              )
            : const SizedBox(),
      ),
    );
    await pick(tester, find.text('count 1'));
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    count.value = 2;
    await tester.pump(_refresh);
    expect(find.text('count 2'), findsOneWidget);
    expect(inPanel(find.text('1')), findsOneWidget);

    isVisible.value = false;
    await tester.pump();
    await tester.pump(_refresh);
    expect(_panel, findsNothing);
    expect(find.textContaining('Tap a widget'), findsOneWidget);
  });

  testWidgets('moves the panel, but not out of the screen', (tester) async {
    await pumpApp(tester, const Text('target'));
    await pick(tester, find.text('target'));
    final start = tester.getTopLeft(_panel);
    await tester.drag(_handle, const Offset(30, -60));
    await tester.pump();
    expect(tester.getTopLeft(_panel).dy, lessThan(start.dy));
    expect(tester.getTopLeft(_panel).dx, greaterThan(start.dx));
    await tester.drag(_handle, const Offset(0, -5000));
    await tester.pump();
    expect(tester.getTopLeft(_panel).dy, 8);
  });

  testWidgets('inspects a dialog and fits a small screen', (tester) async {
    tester.view
      ..physicalSize = const Size(320, 480)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final count = Fact(1, label: 'inDialog');
    final below = Fact(1, label: 'below');
    await pumpApp(
      tester,
      Builder(
        builder: (context) => ValueListenableBuilder(
          valueListenable: below,
          builder: (context, _, _) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                content: ValueListenableBuilder(
                  valueListenable: count,
                  builder: (context, value, _) => Text('dialog $value'),
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await pick(tester, find.text('dialog 1'));
    expect(inPanel(find.text('inDialog')), findsOneWidget);
    expect(inPanel(find.text('below')), findsNothing);
  });

  testWidgets('survives code of the app that throws', (tester) async {
    await pumpApp(
      tester,
      _Broken(
        child: ListenableBuilder(
          listenable: _BrokenListenable(),
          builder: (context, _) => const Text('target'),
        ),
      ),
    );
    await pick(tester, find.text('target'));
    expect(tester.takeException(), isNull);
    expect(inPanel(find.textContaining('<unavailable>')), findsOneWidget);
    await tester.tap(find.byTooltip('Select the widget above'));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(inPanel(find.text('_Broken')), findsWidgets);
  });

  testWidgets('fits a tiny window, large text and an open keyboard', (
    tester,
  ) async {
    tester.view
      ..physicalSize = const Size(320, 480)
      ..devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2.5;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final count = Fact(1, label: 'count');
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: count,
        builder: (context, value, _) => Text('$value'),
      ),
    );
    await pick(tester, find.text('1'));
    expect(tester.takeException(), isNull);

    // The tap was in the upper half, so the panel is at the bottom.
    await tester.tapAt(const Offset(160, 20));
    tester.view.viewInsets = const FakeViewPadding(bottom: 200);
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(tester.getBottomLeft(_panel).dy, lessThanOrEqualTo(280));

    tester.view
      ..viewInsets = FakeViewPadding.zero
      ..physicalSize = const Size(10, 10);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps opened facts during a pause', (tester) async {
    final a = Fact(1, label: 'a');
    final b = Fact.derived(() => a.value + 10, label: 'b');
    final c = Fact.derived(() => b.value + 100, label: 'c');
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: c,
        builder: (context, value, _) => Text('$value'),
      ),
    );
    await pick(tester, find.text('111'));
    await tapInPanel(tester, inPanel(find.text('b')));
    await tester.tap(find.byTooltip('Pause'));
    await tester.pump();
    a.value = 2;
    await tester.tap(find.byTooltip('Make larger'));
    await tester.pump();
    expect(inPanel(find.text('11')), findsOneWidget);
    expect(inPanel(find.text('12')), findsNothing);

    await tester.tap(find.byTooltip('Follow changes'));
    await tester.pump();
    expect(inPanel(find.text('12')), findsOneWidget);
  });

  testWidgets('names the absent input, also after a repeated read', (
    tester,
  ) async {
    final user = Fact<String?>(null, label: 'user');
    final count = Fact(1, label: 'count');
    final name = Fact.derived<String?>(() {
      if (user.value == null && count.value > 0) return require(user);
      return '';
    }, label: 'name');
    await pumpApp(
      tester,
      ValueListenableBuilder(
        valueListenable: name,
        builder: (context, value, _) => Text('name $value'),
      ),
    );
    await pick(tester, find.text('name null'));
    expect(inPanel(find.text('Absent, and so is user')), findsOneWidget);
  });

  testWidgets('names the widget that gets a fact from an inherited one', (
    tester,
  ) async {
    await pumpApp(
      tester,
      _Scope(
        notifier: Fact(2, label: 'inherited'),
        child: _Card(fact: Fact(3), child: const Text('target')),
      ),
    );
    await pick(tester, find.text('target'));
    expect(
      inPanel(find.text('Read by _Card through _Scope (this widget)')),
      findsOneWidget,
    );
  });

  testWidgets('searches a large page', (tester) async {
    final count = Fact(1, label: 'count');
    final user = Fact(1, label: 'user');
    await pumpApp(
      tester,
      _Card(
        fact: user,
        isInherited: false,
        child: Wrap(
          children: [
            for (var i = 0; i < 400; i++)
              _Card(
                fact: count,
                isInherited: false,
                child: ValueListenableBuilder(
                  valueListenable: count,
                  builder: (context, value, _) => const Text('.'),
                ),
              ),
          ],
        ),
      ),
    );
    await pick(tester, find.text('.').first);
    await tester.tap(find.byTooltip('Select the widget above'));
    await tester.pump();
    await tester.tap(find.byTooltip('Select the widget above'));
    await tester.pump();
    expect(inPanel(find.text('Facts (2)')), findsOneWidget);
    await tester.scrollUntilVisible(
      inPanel(find.textContaining('too many widgets')),
      100,
      scrollable: inPanel(find.byType(Scrollable)).last,
    );
  });
}

List<String> _captureClipboard(WidgetTester tester) {
  final copied = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call case MethodCall(
      method: 'Clipboard.setData',
      arguments: {'text': final String text},
    )) {
      copied.add(text);
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return copied;
}

class _Scope extends InheritedNotifier<Fact<int>> {
  const _Scope({required super.notifier, required super.child});

  static int of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Scope>()!.notifier!.value;
}

class _Card extends StatelessWidget {
  const _Card({
    required this.fact,
    required this.child,
    this.isInherited = true,
  });

  final Fact<int> fact;
  final Widget child;
  final bool isInherited;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    properties.add(DiagnosticsProperty('fact', fact));
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.all(isInherited ? _Scope.of(context) * 4 : 1),
    child: child,
  );
}

/// Fails to describe itself.
class _Broken extends StatelessWidget {
  const _Broken({required this.child});

  final Widget child;

  @override
  void debugFillProperties(DiagnosticPropertiesBuilder properties) {
    super.debugFillProperties(properties);
    throw StateError('Not ready');
  }

  @override
  Widget build(BuildContext context) => child;
}

/// Has no value yet.
class _BrokenListenable extends ChangeNotifier implements ValueListenable<int> {
  @override
  int get value => throw StateError('Not ready');
}
