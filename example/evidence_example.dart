import 'dart:async';
import 'dart:io';

import 'package:evidence/evidence.dart';

/// Концепт: поиск. О журнале и сессии не знает.
final class Search with Scope {
  Search(this._api) {
    onChange(query, (_, text) => _find(text));
  }

  final Future<List<String>> Function(String text) _api;

  final query = MutableFact('', label: 'query');
  final results = MutableFact(const <String>[], label: 'results');
  final opened = Event<String>(label: 'opened');

  late final hasResults = DerivedFact(
    () => results.value.isNotEmpty,
    label: 'hasResults',
  );
  late final _requests = own(Pipeline(transformer: restartable()));

  void open(int index) => opened.emit(results.value[index]);

  void _find(String text) => unawaited(
    _requests.run((context) async {
      final found = await _api(text);
      if (context.isActive) results.value = found;
    }),
  );
}

/// Концепт: кто пользуется приложением.
final class Session {
  final user = MutableFact<String?>(null);
}

/// Синхронизации. Только здесь концепты встречаются.
void connect(
  Scope app,
  Search search,
  Session session,
  void Function(String line) log,
) {
  app
    ..on(search.opened, (item) {
      final user = session.user.value;
      if (user == null) return;
      log('$user открывает: $item');
    })
    ..when(search.hasResults, (active) {
      log('результаты показаны');
      active.onDispose(() => log('результаты скрыты'));
    });
}

Future<void> run(void Function(String line) log) async {
  final app = Scope();
  final session = Session();
  final search = app.own(Search((text) async => ['$text 1', '$text 2']));
  connect(app, search, session, log);

  search.query.value = 'к';
  search.query.value = 'кот'; // Отменяет предыдущий запрос.
  await Future<void>.delayed(const Duration(milliseconds: 20));
  // результаты показаны

  search.open(0); // Никто не вошёл, синхронизация молчит.
  session.user.value = 'Аня';
  search.open(0);
  // Аня открывает: кот 1

  app.dispose(); // Закрывает поиск, его запросы и синхронизации.
  // результаты скрыты
}

Future<void> main() => run(stdout.writeln);
