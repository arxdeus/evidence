import 'package:devtools_app_shared/ui.dart';
import 'package:evidence_devtools_extension/src/connection/timeline.dart';
import 'package:evidence_devtools_extension/src/inspector_controller.dart';
import 'package:evidence_devtools_extension/src/ui/inspector_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_connection.dart';

void main() {
  late FakeConnection app;
  setUp(() => app = FakeConnection());

  void check(
    String name,
    Future<void> Function(WidgetTester tester, InspectorController inspector)
    body,
  ) => testWidgets(name, (tester) async {
    tester.view
      ..physicalSize = const Size(1400, 900)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final inspector = InspectorController(app);
    await tester.pumpWidget(
      MaterialApp(
        theme: themeFor(
          isDarkTheme: true,
          ideTheme: IdeTheme(),
          theme: ThemeData(colorScheme: darkColorScheme),
        ),
        home: Scaffold(body: InspectorScreen(inspector)),
      ),
    );
    await tester.pump();
    await body(tester, inspector);
    await tester.pumpWidget(const SizedBox());
    inspector.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  Future<void> open(WidgetTester tester, String tab) async {
    await tester.tap(find.widgetWithText(Tab, tab));
    await tester.pumpAndSettle(const Duration(milliseconds: 50));
  }

  check('lists facts with their values', (tester, inspector) async {
    expect(find.text('items'), findsOneWidget);
    expect(find.text('List<String> (2)'), findsOneWidget);
    expect(find.text('Bad state: no'), findsOneWidget);
    expect(find.text('not computed'), findsOneWidget);
    expect(find.text('9 (when last read)'), findsOneWidget);
  });

  check('filters with a button and with text', (tester, inspector) async {
    await tester.tap(find.text('Failed'));
    await tester.pump();
    expect(find.text('items'), findsNothing);
    expect(find.text('broken'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'nothing like this');
    await tester.pump();
    expect(find.text('Nothing matches.'), findsOneWidget);
  });

  check('shows the details of a fact', (tester, inspector) async {
    await tester.tap(find.text('Cart.count'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Reads'), findsOneWidget);
    expect(find.text('Read by rules'), findsOneWidget);
    expect(find.text('Session.user'), findsOneWidget);
    expect(find.textContaining('package:shop/cart.dart:12'), findsOneWidget);
  });

  check('follows a link to another fact', (tester, inspector) async {
    inspector.selectAny(2);
    await tester.pump();
    await tester.pump();
    await tester.tap(find.widgetWithText(InkWell, 'isEmpty').last);
    await tester.pump();
    expect(inspector.selection.value?.id, 3);
  });

  check('draws the graph', (tester, inspector) async {
    await open(tester, 'Graph');
    expect(find.text('items'), findsOneWidget);
    expect(find.text('isEmpty'), findsOneWidget);
    expect(find.text('broken'), findsNothing, reason: 'it is not connected');
  });

  check('shows the tree of scopes and a leak', (tester, inspector) async {
    await open(tester, 'Scopes');
    expect(find.text('Cart'), findsOneWidget);
    expect(find.text('disposed, but still in memory'), findsOneWidget);
    await tester.tap(find.text('Scope'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Disposes'), findsOneWidget);
    expect(find.text('Calls in the end'), findsOneWidget);
  });

  check('shows events and pipelines', (tester, inspector) async {
    await open(tester, 'Events');
    expect(find.text('checkedOut'), findsOneWidget);
    expect(find.text('Cart.requests'), findsOneWidget);
    expect(find.text('running: 1, waiting: 2'), findsOneWidget);
  });

  check('tells how to enable the timeline', (tester, inspector) async {
    await open(tester, 'Timeline');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.textContaining('enableEvidenceTimeline()'), findsOneWidget);
  });

  check('shows changes, the newest first', (tester, inspector) async {
    app.entries = [
      newEntry(1),
      newEntry(2, id: 6, kind: EntryKind.event, after: '42'),
      newEntry(
        3,
        id: 2,
        after: '7',
        frames: ['Cart.add (package:shop/a.dart)'],
      ),
    ];
    await open(tester, 'Timeline');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump();
    expect(find.text('0 → 7'), findsOneWidget);
    expect(find.text('42'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('0 → 7')).dy,
      lessThan(tester.getTopLeft(find.text('0 → 1')).dy),
    );
    await tester.tap(find.text('0 → 7'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('Cart.add'), findsOneWidget);
  });

  check('says when the app has no evidence', (tester, inspector) async {
    app.snapshot = null;
    await inspector.refresh();
    await tester.pump();
    expect(find.text('This isolate does not use evidence.'), findsOneWidget);
  });
}
