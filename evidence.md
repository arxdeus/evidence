# Evidence: факты, события и объяснимые решения во Flutter

> **Исторический черновик.** Описывает другую модель: факты по типу, `World`,
> `publish`, `synchronize`. Библиотека устроена иначе, см.
> [пример](example/evidence_example.dart).
> Документ сохранён ради разбора предметных сценариев и границ модулей.

Примеры на Dart показывают предлагаемый API. Типы Evidence, расширения
`BuildContext` и инспектор ниже пока не являются частью приложения.

**Факт отвечает на вопрос «что истинно сейчас?», событие на вопрос «что
произошло?».** Flutter наблюдает факты, а по клику отправляет сообщение.
Правила вычисляют новые факты и сохраняют основания выводов. Внешние
операции выполняются отдельно от вычислений и от `build`.

**`Fact` описывает состояние, `Synchronization` связывает факты, а `Scope`
задаёт время жизни связи.** При закрытии области все её синхронизации
уничтожаются автоматически. Снимать каждую вручную не нужно.

**Граница модуля:** фича объявляет, что ей нужно и что она предоставляет.
Приложение решает, кто с кем связан. Общий движок не даёт модулям общего
доступа к данным. [Раздел 14](#module-boundaries) разбирает, как заменить
поставщика, добавить обязательную проверку и сохранить объяснение результата.

Например, при подключении гарнитуры:

```text
ConnectRequested(device)   пользователь один раз нажал «Подключить»
Connecting(device)         попытка выполняется
HeadsetConnected(device)   устройство подтвердило готовность
TrainingAvailable(user)    из готовности и других условий следует доступность
```

Перестроить кнопку можно сколько угодно раз. Это не должно повторять
запрос на подключение, запускать навигацию или менять данные устройства.

## 1. Fact и Event

В основе модели лежит различие между утверждениями и сообщениями в
Syndicate. Дополнение Evidence: для производного факта можно запросить
основания, а для конкретной операции проследить цепочку вызвавших её событий.

| Свойство | `Fact` | `Event` |
| --- | --- | --- |
| Смысл | Актуальное состояние | Отдельное происшествие |
| Время жизни | Пока есть основание | Момент доставки |
| Хранение | В области действия владельца | Нет, кроме диагностической истории |
| Новый подписчик | Видит текущее значение | Не получает прошлые сообщения |
| Повтор | Равное значение можно не публиковать повторно | Два одинаковых сообщения остаются двумя событиями |
| Реакция | Пересчёт зависимых значений | Обработка конкретного сообщения |
| Flutter | `watch`, `read` | `emit`, `listen` |
| Ближайшая аналогия | `ValueListenable<T>` | `Stream<T>` без повторной выдачи истории |

| Факт | Событие |
| --- | --- |
| `HeadsetConnected` | `ConnectRequested` |
| `BatteryLevel(78)` | `BatteryPacketReceived(78)` |
| `TrainingActive` | `StartTrainingRequested` |
| `TrainingProgress(0.75)` | `TrainingFinished` |
| `Authenticated` | `LogoutRequested` |
| `CalibrationAvailable` | `CalibrationStarted` |
| `ConnectionErrorVisible` | `RetryPressed` |
| `ApplicationVisible` | `ApplicationResumed` |

```dart
emit(const RetryPressed());
emit(const RetryPressed());
emit(const RetryPressed());
```

Это три разных нажатия. Сколько попыток реально запустить, решает политика
конкурентности обработчика, а не сравнение значений события.

```dart
publish(const BatteryLevel(78));
publish(const BatteryLevel(78));
publish(const BatteryLevel(78));
```

Для одного устройства и одного источника это одно актуальное значение.
Если важен сам факт поступления каждого пакета, исходный поток сохраняют
отдельно. По изменению заряда нельзя восстановить число пакетов.

### Владелец, ключ и основания

У каждого исходного факта есть владелец: приложение, сессия аккаунта,
соединение, экран или операция. При закрытии области отзываются её
утверждения и освобождаются принадлежащие ей ресурсы. Это явная операция
жизненного цикла, а не ожидание сборки мусора.

В коротких примерах `watch<BatteryLevel>()` подразумевает область одного
соединения. При нескольких гарнитурах ключ включает идентификатор соединения.
Для пользовательских данных важна и сессия аккаунта. Значение `78` не
является частью ключа: заряд одного устройства меняется, а не создаёт новое
устройство. Источники конфликтующих значений требуют явной политики выбора.

**Производный факт** получают из других фактов. **Основание** здесь означает
причину, которой самой по себе достаточно для вывода. Например, экран нужно
удерживать включённым, пока идёт тренировка **или** запись EEG:

```text
KeepScreenAwake
├── TrainingActive(session: 42)
└── EegRecordingActive(recording: 17)
```

Для одного экрана это один `KeepScreenAwake` с двумя основаниями, а не два
запроса драйверу. Отозвать факт значит убрать его из текущего состояния.
Это не команда немедленно выключить экран.

Это обобщение идеи из [ScreenWakelock](../lib/src/core/platform/screen_wakelock.dart)
и объединения видимости нескольких регистраций в
[DefaultContentRefreshHub](../packages/local/nergy_sync/lib/src/read/default_content_refresh_hub.dart).

### Scope: время жизни синхронизации

В `scope.synchronize<T>(compute)` передаётся только функция вычисления.
`Scope` сам создаёт `Synchronization<T>`, сразу привязывает её к себе,
вычисляет первый результат и следит за изменениями входных фактов.
Публичного конструктора и отдельного шага регистрации нет. Если передать
одну функцию в два `Scope`, каждый получит собственную синхронизацию.

Например, тренировка и запись EEG независимо удерживают экран включённым:

```dart
final training = session.child();
final recording = session.child();
training.synchronize<KeepScreenAwake>((facts) {
  facts.require<TrainingActive>();
  return const KeepScreenAwake();
});

recording.synchronize<KeepScreenAwake>((facts) {
  facts.require<EegRecordingActive>();
  return const KeepScreenAwake();
});
```

Обе синхронизации выводят факт с одним и тем же ключом. Каждая снимает
только своё основание. **Сам факт исчезает, когда снято последнее основание.**

| Что произошло | Основания `KeepScreenAwake` | Что видит драйвер |
| --- | --- | --- |
| Идут тренировка и запись | Тренировка и запись | Удерживать экран включённым |
| `training.dispose()` | Только запись | Ничего не меняется |
| `recording.dispose()` | Нет | Факт отозван, можно снять удержание |

Если бы оба `require` стояли **в одной** функции, это было бы одно основание
из двух обязательных условий: тренировка **и** запись. Тогда завершение
любой из них сняло бы единственное основание.

`dispose()` сначала деактивирует область и всех её потомков. Они больше
не принимают регистрации и публикации, в том числе запоздалые ответы.
Затем движок освобождает ресурсы от дочерних областей к родительской.
Он снимает подписки, удаляет экземпляры синхронизаций из графа и отзывает
факты и основания закрытых областей. Прочитанные факты других владельцев
сохраняются. Оставшиеся правила пересчитываются одним пакетом.
Повторный `dispose()` ничего не меняет.

**Потеря входного факта и закрытие области различаются.** Если вход исчез,
правило остаётся активным и сможет снова вывести результат. После закрытия
области даже повторная публикация входа не восстановит эту связь.
Вложенность определяет время жизни, но не даёт доступа к чужим фактам.

## 2. Интеграция с Flutter

```mermaid
flowchart TD
    UI[Flutter Widget] -->|emit / request| E[Сообщение]
    E --> H[Обработчик]
    H --> D[Драйвер]
    H -->|состояние операции| F[Факты]
    D -->|наблюдения| F
    F --> R[Чистые правила]
    R -->|производные факты| F
    F -->|watch| UI
    H -->|одноразовый эффект| L[Слушатель в Compose]
    L -->|диалог или переход| UI
    E --> T[История причин]
    F --> P[Граф оснований]
    R --> P
```

Виджету не нужен доступ к контейнеру зависимостей или техническим драйверам.
Во всех примерах `context.watch<T>()` и `context.emit(...)` работают внутри
текущего экземпляра фичи. Они не ищут `T` по всему приложению. Изображённые
на схеме факты и обработчики принадлежат одной такой области, не общей шине.
Привязка к Flutter предоставляет следующие операции:

| API | Назначение |
| --- | --- |
| `context.watch<T>()` | Получить факт и перестраиваться при изменении |
| `context.select<T, R>(selector)` | Следить только за выбранной частью значения |
| `context.read<T>()` | Прочитать снимок без подписки |
| `context.emit(event)` | Отправить одноразовое сообщение без ожидания ответа |
| `context.request(command)` | Дождаться типизированного ответа на свой запрос |
| `EventListener<T>` | Обработать входящее событие вне `build` |

`context.listen<T>(callback)` можно предоставить как сокращение для
управляемой подписки. Он не должен создавать новый слушатель при каждом
вызове `build`. Ниже для ясности используется `EventListener<T>`.

### Где живут подписки

- Корень создаёт `Scope` приложения. Синхронизации регистрируются один раз
  при создании своей области, не в `build`. DI управляет областями приложения
  и сессии, Compose закрывает созданную им область экрана при уходе с него.
- Область соединения владеет подписками на оборудование, а не экран,
  на котором сейчас показан заряд.
- `watch` привязывает наблюдение к элементу Flutter. При изменении значения
  перестраиваются только зависимые элементы. `read` не создаёт зависимости.
- `EventListener` владеет подпиской на сообщения. Уход виджета не означает
  остановку операции уровня приложения или другого экрана.
- При отсутствии Flutter-обёртки остаётся привычный путь: приватный
  `Store<T>` в `pureflow`, наружу `ValueListenable<T>`, в UI
  `ValueListenableBuilder(valueListenable: value, ...)`.

## 3. Реактивный поток: уровень заряда

### Факт

```dart
final class BatteryLevel extends Fact {
  const BatteryLevel(this.percent);

  final int percent;
}
```

### Источник

```dart
final class BatteryDriver extends Driver {
  BatteryDriver(this._batteryStream);

  final Stream<int> _batteryStream;

  @override
  void register(DriverScope scope) {
    scope.bind(
      _batteryStream,
      (percent) => BatteryLevel(percent),
    );
  }
}
```

`bind` подписывается на поток, преобразует данные в актуальный факт и
отменяет подписку при закрытии области. При разрыве соединения драйвер
отзывает заряд старого устройства. Политика на ошибку или завершение самого
потока задаётся явно: сохранить последнюю известную величину с признаком
устаревания или отозвать её. Неизвестный заряд не равен нулю.

Если источник уже хранит состояние, надо прочитать и начальный снимок.
Например, в [BciBatteryPollCoordinator](../lib/src/implementation/coordination/headset/bci_battery_poll_coordinator.dart)
после подписки отдельно обрабатывается `deviceState.value`: одна только
подписка на изменения не сообщает о ранее подключённой гарнитуре.

### Виджет

```dart
final class BatteryIndicatorWidget extends StatelessWidget {
  const BatteryIndicatorWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final battery = context.watch<BatteryLevel>();

    if (battery == null) {
      return const SizedBox.shrink();
    }

    return Text('${battery.percent}%');
  }
}
```

```text
BLE Stream → BatteryDriver → BatteryLevel(78)
           → Store<BatteryLevel?> → Flutter Widget
```

Если родитель не должен зависеть от заряда, можно ограничить область
перестроения отдельным виджетом или явным builder:

```dart
FactBuilder<BatteryLevel>(
  builder: (context, battery) {
    if (battery == null) return const SizedBox.shrink();
    return Text('${battery.percent}%');
  },
);
```

`FactBuilder` может использовать `ValueListenableBuilder` внутри. Flutter
получает текущее значение независимо от того, когда пришёл последний пакет.

## 4. Реактивная деривация

Условие предупреждения о низком заряде не должно дублироваться в виджетах.
Пример правила с условным порогом 20%. Здесь и в §8 `connection` обозначает
`Scope` одного соединения. Разрыв связи закрывает его, уход с экрана нет.

```dart
connection.synchronize<LowBattery>((facts) {
  facts.require<HeadsetConnected>();

  final battery = facts.require<BatteryLevel>();
  final charging = facts.require<ChargingState>();

  if (charging.active) return null;
  if (battery.percent >= 20) return null;

  return LowBattery(battery.percent);
});
```

`require<T>()` регистрирует зависимость. Отсутствие обязательного входа
означает, что вывод пока не получен. Это не авария приложения. `null`
снимает вывод данного правила, но не выводы других правил с тем же ключом.
Правило чистое: без IO, таймеров, `await`, навигации и логгера.

```dart
final class BatteryWarningWidget extends StatelessWidget {
  const BatteryWarningWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final warning = context.watch<LowBattery>();

    if (warning == null) return const SizedBox.shrink();

    return LowBatteryBannerWidget(percent: warning.percent);
  }
}
```

```mermaid
flowchart TD
    A[BatteryLevel: 15] --> D[LowBattery: 15]
    B[HeadsetConnected] --> D
    C[ChargingState: false] --> D
    D --> E[BatteryWarningWidget]
    A --> F[BatteryIndicatorWidget]
```

При `ChargingState(false) → ChargingState(true)` исчезает предупреждение,
но сохраняется сам заряд. Виджету не нужно знать ни порог, ни протокол BLE.

```text
world.why<LowBattery>()
  LowBattery(15)
  ├── HeadsetConnected
  ├── BatteryLevel(15), 15 < 20
  └── ChargingState(false)
```

Чтобы объяснять не только прочитанные значения, но и сравнение `15 < 20`,
его нужно представить в правиле как именованное условие. Обычная функция
Dart не раскрывает движку смысл произвольного `if` автоматически.

## 5. Одноразовое событие: клик по кнопке

### Входящее сообщение

```dart
final class ConnectRequested extends Event {
  const ConnectRequested(this.deviceId);

  final String deviceId;
}
```

```dart
FilledButton(
  onPressed: () => context.emit(ConnectRequested(device.id)),
  child: Text(context.localization.connect),
);
```

Виджет не открывает BLE-соединение, не запускает `Pipeline` и не выставляет
`isLoading`. Он сообщает о намерении пользователя.

### Обработка

```dart
final connect = on<ConnectRequested>(
  concurrency: droppable,
  handle: (event, scope) async {
    final deviceId = event.deviceId;
    scope.publish(Connecting(deviceId));

    try {
      await connectDevice(deviceId);
    } on Exception catch (error, stackTrace) {
      scope.report(error, stackTrace);
      if (!scope.isActive) return;
      scope.emit(ConnectionFailed(deviceId));
    }
  },
);
```

`connectDevice` здесь и `launchTraining` в разделе 9 являются узкими
функциями, переданными при сборке модуля. Обработчик не выбирает драйвер
из контейнера и не знает, какой модуль или SDK реализует операцию.

`Connecting` принадлежит области попытки и автоматически отзывается при
успехе, ошибке или отмене. `HeadsetConnected` принадлежит области соединения
и публикуется по подтверждённому состоянию оборудования. Для BCI успешный
BLE-линк ещё не означает завершения инициализации гарнитуры.

В примере контракт `connect` охватывает попытку до подтверждения результата.
Если SDK только принимает команду и отвечает позднее, область попытки нужно
сохранять до соответствующего подтверждения, ошибки, отмены или таймаута.

### Политика конкурентности

Исполнение предлагается строить на существующем `pureflow.Pipeline`.

| Событие | Политика | Поведение |
| --- | --- | --- |
| `ConnectRequested` | `droppable` | Не начинать ещё одну попытку, пока идёт текущая |
| `SearchChanged` | `restartable` | Заменить устаревший поиск новым |
| `SaveRequested` | `sequential` | Выполнять сохранения по очереди |

Ключ конкурентности выбирается явно: на экран, устройство, сессию или
ресурс. Отмена не откатывает уже выполненную операцию платформы. После
`await` обработчик проверяет актуальность перед публикацией результата.
Новые ручные счётчики поколений или флаги конкуренции не требуются.

### Реактивная кнопка

```dart
final class ConnectButtonWidget extends StatelessWidget {
  const ConnectButtonWidget({
    required this.deviceId,
    super.key,
  });

  final String deviceId;

  @override
  Widget build(BuildContext context) {
    final connecting = context.watch<Connecting>();

    return FilledButton(
      onPressed: connecting == null
          ? () => context.emit(ConnectRequested(deviceId))
          : null,
      child: connecting?.deviceId == deviceId
          ? const CircularProgressIndicator()
          : Text(context.localization.connect),
    );
  }
}
```

Здесь у списка одна общая попытка. Пока она идёт, все кнопки отключены,
а индикатор показан только у выбранного устройства.

```mermaid
sequenceDiagram
    participant UI as Flutter
    participant E as Обработчик
    participant F as Факты
    participant D as Драйвер BLE и BCI
    UI->>E: ConnectRequested
    E->>F: Connecting
    F-->>UI: Показать индикатор
    E->>D: connect()
    D->>F: HeadsetConnected после подтверждения
    D-->>E: Попытка завершена
    E->>F: Отозвать Connecting
    F-->>UI: Показать подключённое устройство
```

## 6. Одноразовые эффекты в обратную сторону

Показать Snackbar, воспроизвести звук, выполнить вибрацию или перейти на
другой экран нужно один раз, а не при каждом перестроении.

**Нельзя выполнять навигацию из `build`:**

```dart
// Антипример: повторный build может повторить переход.
final connected = context.watch<HeadsetConnected>();
if (connected != null) {
  context.go('/');
}
```

`StreamBuilder` тоже не является обработчиком каждого события. Flutter
может вызвать builder только для части снимков потока. Наблюдение за
состоянием и обработка каждого сообщения имеют разные гарантии.

### Слушатель в Compose

```dart
EventListener<ConnectionFailed>(
  onEvent: (context, event) {
    showConnectionError(context);
  },
  child: const DevicesWidget(),
);
```

Для группы эффектов:

```dart
final class DevicesComposeWidget extends StatelessWidget {
  const DevicesComposeWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return EventListeners(
      listeners: [
        listen<ConnectionSucceeded>(
          (context, event) => context.go('/'),
        ),
        listen<ConnectionFailed>(
          (context, event) => showConnectionError(context),
        ),
      ],
      child: const DevicesScreen(),
    );
  }
}
```

В этом варианте источник подтверждения отправляет `ConnectionSucceeded`
только для связанной попытки, а не при каждом чтении `HeadsetConnected`.
Область слушателя ограничена текущим сценарием подключения. Нельзя считать
любое фоновое подключение поводом закрыть произвольный экран.

Внутри `EventListener` используется жизненный цикл `State`:

1. Подписаться один раз в `initState`, если источник уже передан виджету.
2. При замене источника в `didUpdateWidget` отписаться от старого и
   подключиться к новому. Если источник зависит от `InheritedWidget`,
   отслеживать его в `didChangeDependencies`.
3. При обычном rebuild обновить callback, не воспроизводя старое событие.
4. Отменить подписку в `dispose`. После асинхронного разрыва проверить
   `mounted` перед работой с контекстом.

У перехода должен быть **один владелец**. Например, в текущем
[BciConnectComposeWidget](../lib/src/implementation/compose/bci_connect/bci_connect_compose_widget.dart)
есть пути через `_closeIfConnected` и `_onConnect`. При переносе в Evidence
нужно выбрать единую точку перехода и для ручного, и для автоматического
подключения. Не следует одновременно переходить по ответу на запрос и по
сообщению об успехе одной и той же операции.

## 7. Request: когда вызывающий код ожидает ответ

Если результат нужен только инициатору, пара `emit` и `listen` сложнее,
чем один типизированный запрос. `Request<R>` является сообщением с
корреляцией между конкретным вызовом и его ответом, а не хранимым фактом.

```dart
final class Login extends Request<LoginResult> {
  const Login({
    required this.email,
    required this.password,
  });

  final String email;
  final String password;
}
```

```dart
onPressed: () async {
  final result = await context.request(
    Login(email: email, password: password),
  );

  if (!context.mounted) return;

  switch (result) {
    case LoginSucceeded():
      context.go('/');
    case InvalidCredentials():
      showInvalidCredentials(context);
    case LoginUnavailable():
      showNetworkError(context);
  }
},
```

У `request` ровно один обработчик. У `emit` может быть несколько независимых
слушателей или ни одного. Запрос должен завершаться и при отказе в запуске,
отмене или таймауте, иначе инициатор навсегда останется в ожидании.

`LoginSucceeded` отвечает на конкретный запрос, а `Authenticated` описывает
сессию для всех потребителей. Не надо передавать пароль, токены или другие
секреты в граф происхождения и диагностическую историю.

## 8. Реакции на переходы фактов

Смена состояния отличается от его наличия. При отключении гарнитуры
индикатор может перестроиться, пользователь получить уведомление, а
приложение начать восстановление связи. Для каждой задачи нужна своя
семантика.

| Оператор | Когда выполняется |
| --- | --- |
| `scope.synchronize<T>(compute)` | Поддерживает вывод из фактов, пока жив `scope` |
| `on<T>` | Получает отдельное сообщение |
| `onEnter<T>` | Состояние по ключу перешло из отсутствующего в присутствующее |
| `onExit<T>` | Исчезло последнее основание состояния по ключу |
| `onChange<T>` | Изменилось значение уже существующего факта |
| `whilePresent<T>` | Удерживает ресурс на всё время существования факта |

Если экран открылся после подключения гарнитуры, `watch` сразу видит
подключение, а `whilePresent` активирует необходимый ресурс. `onEnter`
по умолчанию не имитирует новое подключение при регистрации слушателя.
Для зависимостей, меняющихся вместе, реакции должны видеть итог одного
пакетного обновления, а не промежуточные комбинации входов.

### Опрос батареи

```dart
connection.synchronize<BatteryPollingRequired>((facts) {
  facts.require<ApplicationVisible>();
  final headset = facts.require<HeadsetConnected>();
  return BatteryPollingRequired(headset.deviceId);
});
```

```dart
whilePresent<BatteryPollingRequired>(
  (fact, scope) {
    scope.periodic(
      const Duration(minutes: 1),
      () => scope.emit(RefreshBattery(fact.deviceId)),
    );
  },
);
```

При исчезновении факта runtime освобождает таймер. При переносе текущего
поведения нужно также отдельно сохранить немедленный запрос после возврата
в foreground, отсутствие такого запроса при одном только подключении и
`droppable` для пересекающихся запросов. Таймер не должен перезапускаться
при каждом новом значении заряда.

### Одно предупреждение при пересечении порога

```dart
onEnter<LowBattery>(
  (fact, scope) {
    scope.emit(LowBatteryWarning(fact.percent));
  },
);
```

```text
21%  LowBattery отсутствует
19%  факт появился, показать предупреждение
18%  значение изменилось, не повторять предупреждение
17%  значение изменилось, не повторять предупреждение
25%  факт исчез
19%  факт появился снова, показать новое предупреждение
```

Переход отслеживается по ключу устройства, а не по проценту заряда.
Предупреждение как баннер можно рисовать по `watch<LowBattery>()`, а звук
предупреждения запускать по `onEnter<LowBattery>`. Это разные реакции на
одни и те же данные.

## 9. Пример целого экрана подготовки к тренировке

Feature-виджет отображает собственные факты и сообщает о клике. Область
ограничена выбранной тренировкой и сессией пользователя. Индикаторы
гарнитуры и батареи добавляет Compose как соседние виджеты в слот экрана.
Тренировка не читает `HeadsetConnected` или `BatteryLevel` даже ради UI.

```dart
final class TrainingPrepareWidget extends StatelessWidget {
  const TrainingPrepareWidget({super.key});

  @override
  Widget build(BuildContext context) {
    final available = context.watch<TrainingAvailable>();
    final starting = context.watch<TrainingStarting>();

    return Column(
      children: [
        if (available == null)
          const TrainingRequirementsWidget(),
        StartTrainingButtonWidget(
          loading: starting != null,
          onPressed: available == null || starting != null
              ? null
              : () => context.emit(
                  StartTrainingRequested(available.trainingId),
                ),
        ),
      ],
    );
  }
}
```

Каждый слот получает область своего модуля. При изменении заряда
перестраивается индикатор из раздела 3, а не вся форма запуска. Анимации,
фокус и прокрутка остаются локальными деталями Flutter.

Compose отвечает за навигацию и сообщения пользователю:

```dart
final class TrainingPrepareComposeWidget extends StatelessWidget {
  const TrainingPrepareComposeWidget({super.key});

  @override
  Widget build(BuildContext context) {
    return EventListeners(
      listeners: [
        listen<TrainingStarted>(
          (context, event) {
            context.go('/training/${event.sessionId}');
          },
        ),
        listen<TrainingStartFailed>(
          (context, event) {
            showTrainingError(context, event.reason);
          },
        ),
        listen<TrainingUnavailable>(
          (context, event) => showTrainingRequirements(context),
        ),
      ],
      child: const TrainingPrepareWidget(),
    );
  }
}
```

Обработчик проверяет актуальность действия повторно. Отключённая кнопка
не заменяет проверку бизнес-условий и прав доступа:

```dart
final startTraining = on<StartTrainingRequested>(
  concurrency: droppable,
  handle: (event, scope) async {
    final available = scope.read<TrainingAvailable>();

    if (available == null || available.trainingId != event.trainingId) {
      scope.emit(const TrainingUnavailable());
      return;
    }

    scope.publish(TrainingStarting(event.trainingId));

    final result = await launchTraining(event.trainingId);

    if (!scope.isActive) return;
    scope.emit(result);
  },
);
```

Здесь `launchTraining` возвращает типизированный результат `TrainingStarted` или
`TrainingStartFailed` для ожидаемых исходов. Область операции должна
закрываться при отзыве необходимых полномочий, например при смене аккаунта.
`TrainingStarting` исчезает при завершении операции, а `TrainingActive`
живёт столько, сколько существует подтверждённая сессия тренировки.

## 10. Высокочастотные потоки EEG

**Stream является транспортом данных.** Не все отсчёты нужно превращать в
факты, а не все события можно сводить к последнему значению.

| Источник | Представление |
| --- | --- |
| Заряд, подключение, авторизация | Fact |
| Найденные устройства, прогресс тренировки | Fact или коллекция фактов по ключу |
| Клик, завершение тренировки, команда классификатора | Event |
| Сырые EEG-отсчёты и пакеты BLE | Stream |
| Данные waveform | Stream и ограниченный буфер |
| Качество сигнала, актуальная концентрация | Производный Fact |

```mermaid
flowchart LR
    A[BCI Hardware] --> B[EEG Stream]
    B --> C[Фильтрация]
    C --> D[Классификатор]
    C --> E[Буфер графика]
    C --> F[Запись]
    D -->|ClassificationChanged| G[Events]
    D -->|ConcentrationLevel| H[Facts]
    E --> I[CustomPainter]
    H --> J[Flutter Widgets]
```

Например, [BciCommandsPanelWidget](../lib/src/feature/headset/widget/bci_commands_panel_widget.dart)
слушает `eventStream` и `eegSampleStream`, но обновляет журнал отсчётов
только каждые 250 сэмплов. Обработка исходных данных не должна зависеть от
частоты рендера Flutter. Для происхождения агрегата достаточно записать
идентификатор измерения, интервал и версию обработки, а не отдельный узел
графа на каждый отсчёт.

## 11. Деривация и причинность асинхронных событий

Нужны два разных графа. Смешивание текущего состояния с историей приводит
к тому, что старый клик продолжает считаться основанием активной сессии.

### Граф актуальных оснований: почему это истинно сейчас?

```text
training.TrainingAvailable
└── training.Admission = allowed
    ├── access-check → authorization.Authenticated
    ├── preparation-check → calibration.CalibrationCompleted
    └── equipment-check → headset.HeadsetConnected
```

Здесь показан граф **инспектора приложения**, не код тренировки. Фича
видит только `Admission`. В этом примере каждая проверка обязательна.
Отзыв последнего основания `HeadsetConnected` снимает допуск, но не
переписывает историю подключения. Набор проверок условный, не требование
обязательной калибровки или авторизации во всех режимах Nergy.

### Граф причинности: как это возникло?

```text
HeadsetConnected(device: 42)
└── BciInitializationCompleted
    └── BleConnectionEstablished
        └── BluetoothDriver.connect()
            └── ConnectRequested
                └── User tap: DeviceCardWidget
```

Runtime создаёт контекст операции и передаёт его через асинхронные границы:

```text
Trace ID:     41
Event ID:     172
Parent Event: 169
Operation:    ConnectRequested
Source:       DeviceCardWidget
```

Подтверждение от оборудования связывается с попыткой, только если транспорт
позволяет сделать это надёжно. Совпадение по времени само по себе не
доказывает причинную связь. При отсутствии корреляции нужно показать
независимое внешнее наблюдение, а не выдумывать инициатора.

| Запрос инспектора | Что объясняет |
| --- | --- |
| `world.why<TrainingAvailable>()` | Текущие основания доступности |
| `world.trace<HeadsetConnected>()` | История конкретного подключения |
| `world.whyNot<TrainingAvailable>()` | Неудовлетворённые условия и неизвестные входы |
| `world.dependents<HeadsetConnected>()` | Какие выводы зависят от подключения |
| `world.simulate(...)` | Как поменяются выводы при гипотетическом изменении фактов |

Историческая трассировка может быть доступна только в debug-сборке. Объём
истории ограничен, секреты и персональные данные исключаются. Механизм
диагностики не должен требовать передачи логгера в бизнес-функции.

## 12. Одноразовые события, которые нельзя потерять

У обычного broadcast-потока Dart нет очереди для будущего слушателя.
Сообщение, отправленное при отсутствии подписчика, пропадает. Иногда это
правильно. В других случаях пользователь всё ещё должен принять решение.

| Сценарий | Модель |
| --- | --- |
| Вибрация при успехе | Event |
| Необязательный Snackbar | Event |
| Ответ на клик конкретного инициатора | Request |
| Подтверждение, без которого нельзя завершить выход | Fact до решения |
| Решение о продолжении сохранённой тренировки | Fact до решения |
| Необходимость авторизации или обязательного обновления | Fact |

Вместо одноразового `ShowResumeTrainingDialog` публикуется состояние:

```dart
ResumeDecisionRequired(sessionId: sessionId);
```

Виджет декларативно отображает overlay:

```dart
final decision = context.watch<ResumeDecisionRequired>();

return Stack(
  children: [
    const TrainingSceneWidget(),
    if (decision != null)
      ResumeDialogWidget(
        onContinue: () => context.emit(
          ResumeAccepted(decision.sessionId),
        ),
        onDiscard: () => context.emit(
          ResumeDeclined(decision.sessionId),
        ),
      ),
  ],
);
```

После принятия ответа обработчик снимает запрос решения. Пересоздание
экрана не теряет его, пока жива сессия. Если решение должно пережить
перезапуск процесса, необходимо сохранить его в хранилище. Сам по себе
факт в памяти этого не гарантирует.

Это вариант представления логики `_handleResumeAndStartScenario` из
[NeuroTrainingGameSessionWidget](../lib/src/feature/neuro_training/widget/neuro_training_game_session_widget.dart).
Если вместо overlay нужен системный или императивный диалог, его показом
управляет один владелец по ключу запроса. Решение подтверждается явно.

Отдельный случай: **сохранить результат тренировки и показать завершение**.
Сохранение не должно зависеть от наличия слушателя UI или от открытого
диалога выхода. `TrainingFinished(sessionId)` обрабатывается в области
сессии. Запись прогресса идемпотентна по ключу аккаунта и сессии.
Интерфейс независимо решает, когда показать результат. Повторный рендер
или переподписка не должны повторять запись.

## 13. Публичный API Evidence

### Для Flutter

```text
context.watch<T>()
context.select<T, R>(selector)
context.read<T>()
context.emit(event)
context.request(command)
FactBuilder<T>()
EventListener<T>()
EventListeners(...)
```

### Для бизнес-правил

```text
scope.synchronize<T>(compute)
on<T>()
onEnter<T>()
onExit<T>()
onChange<T>()
whilePresent<T>()
```

### Для источников данных и владельцев ресурсов

```text
scope.child()
scope.dispose()
scope.publish(fact)
scope.retract(fact)
scope.emit(event)
scope.bind(stream, mapper)
scope.periodic(duration, callback)
scope.onDispose(callback)
```

`scope.retract` отзывает основание своего владельца. Он не должен снимать
чужой запрос на тот же ресурс. Например, закрытие экрана поиска снимает
`NeedsBluetoothScan(screen)`, но при наличии `NeedsBluetoothScan(auto)`
физическое сканирование продолжается. Конфликты фильтров и эксклюзивный
доступ к подключению требуют отдельной политики драйвера.

### Для диагностики

```text
world.why<T>()
world.whyNot<T>()
world.trace<T>()
world.dependents<T>()
world.simulate(...)
```

<a id="module-boundaries"></a>

## 14. Независимые модули: кто определяет связь

**Модуль определяет потребность, приложение выбирает источник.** Если
`training` импортирует `headset/facts.dart` вместо `HeadsetController`,
зависимость от `headset` никуда не исчезает. Поэтому даже публичные факты
поставщика нельзя читать из другой фичи. Их видит код сборки связи.

Критерий независимости: можно подключить к потребителю другой источник,
не меняя ни его код, ни исходного поставщика. Потребитель при этом зависит
от **смысла своего входа**. Убрать эту зависимость нельзя: рекомендации
должны отличать готовый результат от ожидания данных. Знать, что результат
получен из `mental_states`, им не требуется.

### 14.1. Один способ соединения: выход → преобразование → вход

| Сторона | Чем владеет | Что ей недоступно |
| --- | --- | --- |
| Поставщик | Своими данными и явно опубликованным выходом только для чтения | Перечень потребителей и их правила |
| Потребитель | Типом входа, его обязательностью, смыслом состояний и локальными выводами | Контроллеры, хранилища и внутренние типы поставщика |
| Сборка приложения | Выбором источника, преобразованием, областью жизни и диагностикой связи | Произвольная запись внутренних состояний модулей |
| `core` / Evidence | Механизмом наблюдения, отзыва, доставки и трассировки | Список фич, названия бизнес-фактов и правила продукта |

```mermaid
flowchart LR
    subgraph M[mental_states]
        OUT[Выход состояния]
    end
    subgraph A[Сборка приложения]
        MAP[Адаптер рекомендаций]
    end
    subgraph S[scenarios]
        IN[Вход RecommendationContext]
        RULE[Подбор и порядок карточек]
        IN --> RULE
    end
    OUT --> MAP --> IN
```

Стрелки показывают поток данных. В исходниках **адаптер зависит от обоих
контрактов**, а фичи не импортируют ни друг друга, ни адаптер. Если типы
и смысл совпадают, достаточно передать функцию чтения напрямую. Обёртка
или класс на каждую стрелку не нужны.

Не вводим ещё один обязательный слой `integration/`. Интеграция в Nergy
уже имеет конкретные места, пути относительно `lib/src/`:

| Задача | Владелец и место |
| --- | --- |
| Определить вход, выход и внутреннюю политику | `feature/<owner>/`, рядом с потребляющим кодом |
| Преобразовать данные или делегировать вызов порта | `implementation/feature/<consumer>/adapter/`, роль Adapter |
| Упорядочить несколько действий, обработать отмену или повтор | `implementation/coordination/<owner>/`, роль Coordinator |
| Соединить виджеты разных модулей, обработать переход | `implementation/compose/<screen>/`, роль Compose |
| Выбрать поставщиков, зарегистрировать связи, управлять временем жизни | DI приложения или Compose для локальных связей экрана |

Adapter не инициирует процесс. Coordinator получает узкие функции, а не
модуль целиком. Compose не определяет порядок бизнес-операций. Для связи
сразу нескольких источников не требуется, чтобы один адаптер импортировал
другой: сборка передаёт их результаты как отдельные входы.

### 14.2. Область доступа вместо глобальной шины

У каждого экземпляра модуля своё пространство. Полный `world` доступен
сборке и диагностике, но не виджету, правилу или драйверу прикладной фичи.

- Вход передаётся явно через конструктор или функцию сборки. Его нельзя
  получить по строке, через `Type`, глобальный singleton или обход родителей.
- Внутри модуля `watch<T>()` обозначает чтение единственного локального
  значения типа `T`. Для двух значений одного типа передаются разные
  типизированные ссылки или ключи экземпляров. Неоднозначность является
  ошибкой сборки, не правилом «победил последний».
- `publish` и `retract` действуют только на собственные утверждения. Связь
  предоставляет потребителю доступ на чтение, не чужой `Store` или `Scope`.
- `emit` не рассылает событие всем модулям, где встретился такой же тип.
  Сообщения пересекают границу только по явно подключённому выходу.
- Compose передаёт виджету ограниченный интерфейс его экземпляра. При
  использовании Flutter-обёртки `context` обращается только к нему. До
  принятия такой обёртки действуют обычные параметры конструктора проекта.

Выбор реактивного движка не меняет эти правила. `Store.derive` в Caffeine
или `Computed` в pureflow могут пересчитать результат, но не определяют,
кому разрешено читать источник. В этой схеме не нужны два движка сразу.

### 14.3. Один вход: рекомендации без зависимости от mental_states

В проекте такой контракт уже есть. Его объявляет
[scenarios](../lib/src/feature/scenarios/entity/recommendation_context.dart):

```dart
typedef RecommendationContext = ({AggregateState? latest, bool pending});
```

[RecommendationsController](../lib/src/feature/scenarios/controller/recommendations_controller.dart)
получает `RecommendationContext Function() readContext`. Он сам выбирает
список, порядок и условия обновления карточек. Модель квадрантов, стадии
загрузки и детали калибровки остаются за границей модуля.

Текущая [сборка в DI](../lib/src/implementation/feature/dependencies/entity/initialization_steps/recommendations_controller_step.dart)
подключает [проекцию](../lib/src/implementation/feature/scenarios/adapter/recommendation_context_adapter.dart).
Ниже сокращённо показаны две альтернативы одного входа:

```dart
// Сборка с измерениями. Значения читаются внутри реактивного вычисления.
RecommendationContext fromMeasurements() => recommendationContextOf(
  aggregate.state.value,
  profile: aggregate.calibrationStatus.value,
  resolving: aggregate.calibrationResolving.value,
);

// Сборка продукта без персонализации. Это явный выбор, а не сбой DI.
RecommendationContext popularOnly() => (latest: null, pending: false);
```

Сборка передаёт `readContext: fromMeasurements` или `readContext: popularOnly`.
Во втором случае код `scenarios` не меняется. Если первый вариант не удалось
подключить, нельзя молча выбирать второй: это скроет ошибку конфигурации.

При замене источника нужно сохранить не только типы, но и переходы:

| Входное состояние | `latest` | `pending` |
| --- | --- | --- |
| Идёт замер | Последний снимок, если есть | `true` |
| Первая загрузка без снимка | `null` | `resolving` или `profile.hasNeuroProfile` |
| Тихое обновление со снимком | Предыдущий снимок | `false` |
| Ошибка со снимком | Предыдущий снимок | `false` |
| Пусто или первый замер не удался | `null` | `false` |

`latest == null` само по себе не означает «покажи популярное прямо сейчас».
При `pending` блок показывает ожидание. Обе части входа читаются из одного
согласованного снимка. Не зеркалируем их в новый изменяемый `Store` только
для перехода через границу.

**Что добавляет Evidence к обычному callback?** Для каждой связи сборка
регистрирует источник, вход и преобразование. При вычислении проекции
движок сохраняет, какие выходы участвовали в этом результате. Если значение
приходит из обычного callback без инструментирования, граф заканчивается
на этой явно помеченной границе. Нельзя восстановить причины из `bool`.

Например, ниже весь код, которому одновременно известны обе стороны.
`bind<T>` возвращает функцию чтения `T Function()` и записывает ребро в
граф сборки. `graph` остаётся в DI. `measurements` содержит только
экспортированные выходы конкретного экземпляра, а не его контроллер.

```dart
final readContext = graph.bind<RecommendationContext>(
  input: scenarios.contextInput,
  project: (read) => recommendationContextOf(
    read(measurements.state),
    profile: read(measurements.profile),
    resolving: read(measurements.resolving),
  ),
);

final recommendations = RecommendationsController(
  logger: logger,
  readContext: readContext,
);
```

`scenarios.contextInput` обозначает объявленный потребителем типизированный
вход. `read` принимает ссылку на выход, не имя модуля. Для обычной функции
`recommendationContextOf` автоматически видны три чтения, но не конкретная
ветка `switch`. Подробный вывод ниже возможен при дополнительной разметке
веток условия, как описано в §15.

```text
scenarios.isLoading = true
└── scenarios.context.pending = true
    └── recommendationContextOf: первая загрузка без снимка
        ├── mental_states.latest = отсутствует
        └── mental_states.resolving = true
```

Только инспектор приложения видит путь целиком. Для `scenarios` последние
три строки не являются ни API, ни условием показа карточек.

### 14.4. Несколько вкладов: допуск к тренировке

**Contribution является способом заполнить один вход из нескольких
источников, а не вторым механизмом обмена.** Если правила разных модулей
независимы, приложение собирает их результаты. Потребитель объявляет, как
их объединять. Если источник всегда один, коллекция вкладов не нужна.

В Nergy проверка [маршрута Nergy](../flavors/nergy/lib/routing/nergy_app_router.dart)
и [маршрута Neurocode](../flavors/neurocode/lib/routing/neurocode_app_router.dart)
для моторных тренировок учитывает `NeuroTrainingCapabilities.feature`, а
[готовность Unity](../lib/src/feature/neuro_training/controller/neuro_training_game_controller.dart)
проверяется при запуске. Это разные этапы. Не нужно требовать готовности
Unity для входа на экран, который ещё только должен загрузить сцену.
Дальше приведён пример целевой политики старта, не изменение текущих допусков.

Тренировка определяет собственный язык проверки. Состояние `pending` не
является разрешением. `unavailable` означает, что ответ получить не удалось.

```dart
enum Verdict { allowed, denied, pending, unavailable }

Verdict admissionOf({
  required Verdict access,
  required Verdict runtimeReady,
  required Iterable<Verdict> additional,
}) {
  final checks = [access, runtimeReady, ...additional];
  if (checks.contains(Verdict.denied)) return Verdict.denied;
  if (checks.contains(Verdict.unavailable)) return Verdict.unavailable;
  if (checks.contains(Verdict.pending)) return Verdict.pending;
  return Verdict.allowed;
}
```

Это чистая свёртка статусов. Для объяснения связи хранят основания каждого
входа отдельно, включая все одновременные причины отказа. Код фичи оперирует
своими категориями причин, без идентификаторов чужих модулей и строк вроде
`subscription_required`. Конкретное действие исправления, например переход
к настройке оборудования, связывает Compose по типизированному контракту.

**Почему недостаточно `blockers.isEmpty`?** Пустой список может означать,
что проверки ещё не подключены. Поэтому состав требований фиксируется при
сборке конкретного режима **отдельно от их текущих ответов**:

1. `access` и `runtimeReady` обязательны. Для каждого нужен ровно один
   источник. Ноль или два являются ошибкой до активации модуля.
2. В состав режима можно добавить от нуля до нескольких проверок. Ключ
   каждого вклада уникален в пределах входа. Для назначенного набора
   каждый ответ обязателен. Пропущенная регистрация обнаруживается только
   если ожидаемый состав задан независимо, например в плане сборки бренда.
3. До первого ответа слот содержит `pending`. При потере назначенного
   источника он становится `unavailable`, а не исчезает из набора. Снять
   требование может лишь новая явно собранная политика режима.
4. Только `allowed` порождает `TrainingAvailable`. Отказ, неизвестность и
   недоступность блокируют запуск. Перед необратимым вызовом обработчик
   повторно проверяет решение для той же сессии и той же тренировки.

| Ситуация | Результат |
| --- | --- |
| Оба обязательных входа разрешили, дополнительных нет | Старт разрешён |
| Обязательный вход не подключили | Ошибка сборки |
| Дополнительная проверка назначена, ответ ещё не пришёл | Ожидание, старт закрыт |
| Один источник отказал, другой ещё загружается | Отказ, в инспекторе видны оба основания |
| Источник разрешал, затем исчез в ходе подготовки | Отзыв допуска и отмена подготовки |
| Политика изменилась после подтверждённого старта | Отдельное правило продолжения, не автоматический откат |

Добавление, например, проверки подписки к одному режиму меняет адаптер
и состав этого режима. Тренировка не узнаёт, что существует подписка.
Но если продукт требует новый вариант поведения **самой тренировки**,
например ограничить длительность, вместо допуска нужен новый вход с этим
смыслом. Не следует прятать новую зависимость в поле `metadata`.

Не всякая коллекция объединяется через `AND`. Владельцы `KeepScreenAwake`
используют `ANY`: достаточно одного активного основания. Набор карточек
Dashboard объединяется по уникальному ключу и сортируется по приоритету
с устойчивым вторичным ключом. Виджет и локализацию собирает Compose,
`WidgetBuilder` не попадает в ядро Evidence.

### 14.5. Команды, сообщения и процедуры между модулями

| Потребность | Как соединять |
| --- | --- |
| Знать текущее значение | Один вход только для чтения и проекция выхода |
| Объединить несколько источников | Тот же вход, явно заданный набор вкладов и функция свёртки |
| Выполнить операцию и получить ответ | Порт потребителя, один обработчик `Request<R>` |
| Узнать о свершившемся действии | Выход события и явно подключённые получатели |
| Провести несколько операций в нужном порядке | Один Coordinator, не цепочка неявных подписок |

**Пример: отключение.** В проекте [автосопряжение](../lib/src/implementation/feature/dependencies/entity/helpers/bci_auto_pairing_gate.dart)
и [VR](../lib/src/implementation/feature/dependencies/entity/initialization_steps/vr_game_controller_step.dart)
используют операции Bluetooth. VR уже имеет собственный
[VrBleGateway](../lib/src/feature/vr/data/vr_ble_gateway.dart) и
[адаптер](../lib/src/implementation/feature/vr/adapter/bluetooth_vr_ble_adapter.dart).
Вместо глобального `emit(DisconnectRequested())` вызывается собственный
порт конкретного соединения. Предлагаемый протокол на стороне интеграции:

```text
VR:                  close(link)
Adapter:             link → deviceId + connectionId
Bluetooth:           disconnect(requestId, connectionId)
Ответ инициатору:    closed | staleConnection | failed
Подтверждение SDK:   DeviceDisconnected(connectionId) → локальные реакции
```

`requestId` различает логические операции. Повтор доставки сохраняет его,
а обработчик дедуплицирует повтор в пределах согласованного срока хранения.
`connectionId` отличает два подключения к одному устройству. Запоздалый
запрос старого владельца не закрывает новое соединение. Если транспорт не
умеет различать подключения, нужна явная сериализация у владельца ресурса,
а не обещание гарантии по одному `deviceId`. Ответ и уведомление не должны
дважды инициировать один переход UI.

**Пример: завершение тренировки.** Запись статистики и экспорт модели имеют
порядок и разные последствия ошибки. Их нельзя заменить двумя независимыми
слушателями `TrainingFinished`. Сценарий остаётся у
[TrainingCompletionCoordinator](../lib/src/implementation/coordination/neuro_training/training_completion_coordinator.dart).
Evidence связывает вход, попытку и результаты в trace, но не подменяет
гарантии записи или порядок `await`.

### 14.6. Сборка, отзыв и замена поставщика

1. **Описать.** Потребитель объявляет вход, тип, ключ, область, обязательность
   и поведение без ответа. У публичного выхода есть владелец, но нет ссылки
   на потребителя. Доменный словарь не переносится в `core`.
2. **Связать.** DI выбирает выходы и передаёт функции или реактивные значения.
   Для каждого ребра регистрируются источник, потребитель, преобразование,
   идентификатор связи и владелец времени жизни. Идентификаторы нужны для
   диагностики, они не дают права получить данные по имени.
3. **Проверить и активировать.** Проверить обязательные входы, дубли,
   область и циклы чистых вычислений. Установить слушателей и получить
   согласованный начальный снимок до разрешения внешних операций. Ошибка
   сборки освобождает созданные ресурсы в обратном порядке.
4. **Работать.** При изменении данных сначала пересчитать зависимые входы
   и выводы пакетом, затем запускать реакции. Изменение только основания
   фиксируется для инспектора, даже если итоговое значение не изменилось.
5. **Отозвать.** При выходе из аккаунта закрыть старую область и её связи,
   отменить принадлежащие ей `Pipeline` и подписки, снять её основания.
   Не публиковать запоздалый результат в следующую область. Источник уровня
   приложения не удерживает ссылку на уничтоженный экран.
6. **Заменить.** Для другой конфигурации собрать новые связи с теми же
   входными контрактами. Если замена происходит на ходу, не смешивать
   снимки разных пользователей или устройств. До готовности нового набора
   показывать `pending` или `unavailable`, не старое разрешение.

В первой версии граф синхронных дериваций ацикличен. Граф команд может
содержать ответ в обратную сторону, но ответ коррелируется с запросом и
не запускает его повторно. Цикл в импортах, цикл в вычислениях и повторная
доставка сообщения являются тремя разными ошибками.

### 14.7. Как проверить независимость до внедрения

| Проверка | Ожидаемое наблюдение |
| --- | --- |
| Собрать `scenarios` с `popularOnly`, без `mental_states` | Нет импорта или ожидания отсутствующего модуля, доступна неперсональная выдача |
| Подключить реактивный источник вместо `popularOnly` | Меняется сборка, не код `scenarios`. Обновление со снимком не скрывает карточки |
| Добавить проверку только одному продуктовому режиму | Нет правок Training или других проверок. Другой режим не получает вклад |
| Удалить назначенный источник допуска | На старте ошибка сборки, в работе `unavailable`, никогда не `allowed` |
| Открыть два экземпляра одного экрана | Сообщение и ответ одного экземпляра не вызывают переход во втором |
| Закрыть одного из двух владельцев ресурса | Исчезает конкретное основание, второй владелец сохраняет ресурс |
| Сменить аккаунт между запросом и ответом | Результат не публикуется для нового пользователя |
| Сравнить `why()` и доступные входы фичи | Инспектор показывает исходную причину через адаптер, фича читает только свой вход |

Для первого эксперимента достаточно одной связи `mental_states → scenarios`.
Зафиксировать текущую выдачу и `pending` для таблицы из §14.3. Затем
подключить ту же проекцию с регистрацией происхождения и сравнить результаты.
Если для этого нужно передать `world` в контроллер или создать зеркальную
копию состояния, эксперимент не выдержал критерий независимости.

### 14.8. Граница пакетов

```text
packages/local/
  evidence/                  # типы входов, область, вывод, история причин
    lib/src/
      fact.dart
      event.dart
      request.dart
      world.dart
      scope.dart
      synchronization.dart
      reaction.dart
      provenance.dart
      trace.dart
  evidence_flutter/          # локальные привязки, builder и listener
    lib/src/
      evidence_scope.dart
      fact_builder.dart
      event_listener.dart
      context_extension.dart
lib/src/
  feature/scenarios/         # собственный RecommendationContext и подбор
  implementation/
    feature/scenarios/adapter/  # проекция из источника
    coordination/               # межмодульные процедуры
    compose/                    # сборка UI и навигация
    feature/dependencies/       # регистрация связей приложения
```

Пакеты Evidence здесь проектируемые. Не нужны переезд `feature/` в
`features/`, обязательные папки для пустых ролей или новый класс для каждой
связи. Архитектурная граница определяется тем, кто может получить данные
и выполнить действие, а не названием каталога.

## 15. Объяснимые решения и пределы модели

### Несколько способов получить результат

Совместные условия образуют `AND`, альтернативные основания образуют `OR`.
Например, условная рекомендация дыхательной практики:

```text
Recommended(breathing) =
    (HighStress AND BreathingAvailable)
 OR (HighFatigue AND BreathingAvailable)
 OR (PopularScenario AND MeasurementAbsent)
```

Это иллюстрация, а не формула действующего алгоритма рекомендаций Nergy.
Если исчезает `HighStress`, рекомендация может сохраниться из-за усталости.
Её значение для UI не поменялось, но граф оснований изменился. Инспектор
должен видеть эту разницу без обязательного rebuild виджета.

### Почему результата нет

Пример вывода инспектора:

```text
TrainingAvailable = не выведено
├── Authenticated: да
├── HeadsetConnected: да
└── CalibrationCompleted: нет
    ├── OpenEyesCompleted: да
    ├── ClosedEyesCompleted: да
    └── EmgCompleted: результат ещё не получен
```

Отсутствие доказательства не означает доказанного отсутствия. Для
измерения нужно различать загрузку, подтверждённое отсутствие результата,
успешную загрузку и ошибку. В текущем
[адаптере рекомендаций](../lib/src/implementation/feature/scenarios/adapter/recommendation_context_adapter.dart)
для этого уже различаются `latest` и `pending`.

Простого отслеживания реально прочитанных значений недостаточно для полного
`whyNot`: из-за раннего возврата оставшиеся условия могут не выполняться.
Для полных объяснений нужны именованные предикаты и явные операции
`all`, `any`, `not`, `where`. Если часть условий неизвестна, инспектор
должен это показывать, а не объявлять их ложными.

### Желаемое состояние и внешняя реальность

```text
RecordingDesired(session)   калибровка запросила запись
RecordingStarting(session)  драйвер начал операцию
RecordingActive(session)    оборудование подтвердило запись
```

Продолжение калибровки зависит от `RecordingActive`, а не от самого
желания записывать. Инспектор может показать неудовлетворённый запрос и
указать, какой вход мешает запуску.

Отзыв факта не отменяет совершившееся действие. Например, в
[DefaultOutbox](../packages/local/nergy_sync/lib/src/write/default_outbox.dart)
команда B может ждать, пока первая команда A дойдёт до срока повтора.
`whyNot(Sendable(B))` должен показать порядок очереди и задержку A.
Отзыв разрешения на отправку блокирует новые попытки, но не отменяет
команду, уже принятую сервером. Для этого нужна отдельная операция.

### Гипотетические изменения

```dart
final simulation = world.fork();
simulation.retract(HeadsetConnected(deviceId));
final changes = simulation.diff(world);
```

```diff
- HeadsetConnected
- TrainingAvailable
- BatteryPollingRequired
+ ConnectionWarningVisible
```

Симуляция пересчитывает только чистые правила. Она не включает Bluetooth,
не изменяет БД, не выполняет запросы и не осуществляет переходы Flutter.
Граф зависимостей может подсказать сценарии проверки отказов, но не
заменяет проверку реального драйвера и интеграционные тесты.

## 16. Что стандартизировать и проверять

| Ограничение | Где проверять |
| --- | --- |
| Факт неизменяем, ключ и владелец определены | Типы, AST и runtime |
| Чистая деривация не выполняет IO, `async` и навигацию | Границы API, анализ вызовов и импортов |
| Обработчик не принимает `BuildContext` или логгер бизнес-параметром | AST и импорты |
| Виджет не получает драйвер, драйвер не импортирует UI | Граф импортов |
| Фича не импортирует и не реэкспортирует другую фичу, даже её публичные факты | Граф директив, включая транзитивные экспорты |
| У фичи нет доступа к `world`, глобальному поиску по имени или чужому изменяемому состоянию | Границы API, разрешённые типы и анализ вызовов |
| На каждый обязательный вход есть ровно один источник или явно заданная свёртка | Сборка каждого режима и обоих брендов |
| Снятие обязательного источника не превращается в выдачу разрешения | Runtime и проверка переходов |
| Производный факт имеет хотя бы одно актуальное основание | Runtime |
| Прекращение одного основания не снимает остальные | Runtime |
| Одно правило в двух `Scope`: после закрытия первого на изменения реагирует только второй | Проверка независимости регистраций |
| Закрытие родителя отключает все дочерние синхронизации, повторное закрытие безопасно | Проверка жизненного цикла |
| Поздняя публикация после закрытия не восстанавливает вывод | Проверка отзыва |
| Данные разных аккаунтов и соединений изолированы | Области сессий и ключи |
| У запроса один обработчик и определённый исход при отмене | Регистрация и runtime |
| У навигационного эффекта один владелец | Композиция и область доставки |
| Повторное построение UI не запускает бизнес-эффекты | Проверка границ и жизненного цикла |
| Неизвестное значение не подменяется отрицательным | Типы и правила |
| Циклические деривации в первой версии запрещены | Проверка графа зависимостей |
| Симуляция не выполняет внешние операции | Изолированный runtime без драйверов |
| Секреты и персональные данные не попадают в trace | Политика диагностических полей |

Это требования к предлагаемой модели, а не перечень уже реализованных
проверок `project_lint`.

## 17. Краткая памятка

| Примитив | Вопрос |
| --- | --- |
| **Fact** | Что истинно сейчас? |
| **Event** | Что произошло? |
| **Request** | Что выполнить и какой ответ вернуть инициатору? |
| **Synchronization** | Что следует из существующих фактов? |
| **Scope** | До какого момента действует связь? |
| **Reaction** | Что сделать в ответ на сообщение или переход? |
| **Driver** | Как взаимодействовать с внешним миром? |
| **Widget** | Как представить факты пользователю? |

В большинстве прикладных виджетов достаточно трёх операций:

```dart
final state = context.watch<SomeFact>();
context.emit(const SomethingHappened());
final result = await context.request(SomeCommand());
```

Главный принцип: **текущее бизнес-решение объясняется актуальными
основаниями, а конкретное действие отслеживается по цепочке событий**.
Эти две задачи не требуют превращать клик в вечный факт или каждое
изменение состояния в команду.

## Первоисточники

- [Syndicate: From Events to Reactions](https://syndicate-lang.org/papers/from-events-to-reactions-a-progress-report-20160301-1747.pdf): утверждения, сообщения и реакции на переходы.
- [Syndicate: типизированные пространства фактов](https://syndicate-lang.org/papers/cgjf-jfp20.pdf): владельцы утверждений и управление временем жизни.
- [Provenance Semirings](https://www.cs.ucdavis.edu/~green/papers/pods07.pdf): совместные и альтернативные основания вывода.
- [PUG](https://arxiv.org/abs/1808.05752): объяснение существующих и отсутствующих результатов запросов.
- [Flutter: ValueListenableBuilder](https://api.flutter.dev/flutter/widgets/ValueListenableBuilder-class.html) и [StreamBuilder](https://api.flutter.dev/flutter/widgets/StreamBuilder-class.html): наблюдение за значениями и частота вызовов builder.
- [Flutter: State.initState](https://api.flutter.dev/flutter/widgets/State/initState.html) и [BuildContext.mounted](https://api.flutter.dev/flutter/widgets/BuildContext/mounted.html): жизненный цикл подписок и работа с контекстом после `await`.
- [Dart: StreamController.broadcast](https://api.dart.dev/dart-async/StreamController/StreamController.broadcast.html): доставка без буферизации для будущих подписчиков.
