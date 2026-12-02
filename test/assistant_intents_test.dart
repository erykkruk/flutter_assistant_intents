import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_assistant_intents/flutter_assistant_intents.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(AssistantIntents.channelName);
  const codec = StandardMethodCodec();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  final outgoingCalls = <MethodCall>[];

  setUp(() {
    outgoingCalls.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      outgoingCalls.add(call);
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  /// Simulates the native side calling into the Dart handler and returns the
  /// decoded response envelope.
  Future<Object?> invokeFromNative(String method, Object? arguments) async {
    final data = codec.encodeMethodCall(MethodCall(method, arguments));
    ByteData? responseData;
    await messenger.handlePlatformMessage(
      AssistantIntents.channelName,
      data,
      (reply) => responseData = reply,
    );
    expect(responseData, isNotNull, reason: 'native call $method got no reply');
    return codec.decodeEnvelope(responseData!);
  }

  AssistantIntentHandlers handlers({
    AddTaskHandler? onAddTask,
    CompleteTaskHandler? onCompleteTask,
    QueryTasksHandler? onQueryTasks,
  }) {
    return AssistantIntentHandlers(
      onAddTask:
          onAddTask ?? (request) async => const AssistantTaskResult.success(),
      onCompleteTask: onCompleteTask ??
          (request) async => const AssistantTaskResult.success(),
      onQueryTasks: onQueryTasks ?? (request) async => const <AssistantTask>[],
    );
  }

  group('registerHandlers', () {
    test('notifies the native side that handlers are ready', () async {
      AssistantIntents.instance.registerHandlers(handlers());
      await null; // let the fire-and-forget invoke complete

      expect(AssistantIntents.instance.hasHandlers, isTrue);
      expect(
        outgoingCalls.map((c) => c.method),
        contains('handlers.registered'),
      );
    });

    test('answers the native handlers.sync handshake with true', () async {
      AssistantIntents.instance.registerHandlers(handlers());

      final response = await invokeFromNative('handlers.sync', null);

      expect(response, isTrue);
    });
  });

  group('intent.addTask', () {
    test('decodes the payload and returns the handler result', () async {
      AddTaskRequest? received;
      AssistantIntents.instance.registerHandlers(
        handlers(
          onAddTask: (request) async {
            received = request;
            return const AssistantTaskResult.success(
              message: 'Added',
              taskId: 'task-1',
            );
          },
        ),
      );

      final response = await invokeFromNative('intent.addTask', {
        'title': 'Buy milk',
        'dueDate': '2026-07-11T10:00:00.000Z',
        'notes': 'semi-skimmed',
      });

      expect(received!.title, 'Buy milk');
      expect(received!.dueDate, DateTime.utc(2026, 7, 11, 10));
      expect(received!.notes, 'semi-skimmed');
      expect(response, {
        'success': true,
        'message': 'Added',
        'taskId': 'task-1',
      });
    });

    test('missing optional fields decode as null / empty', () async {
      AddTaskRequest? received;
      AssistantIntents.instance.registerHandlers(
        handlers(
          onAddTask: (request) async {
            received = request;
            return const AssistantTaskResult.success();
          },
        ),
      );

      await invokeFromNative('intent.addTask', {'title': ''});

      expect(received!.title, isEmpty);
      expect(received!.dueDate, isNull);
      expect(received!.notes, isNull);
    });

    test('a throwing handler yields a generic speakable failure', () async {
      AssistantIntents.instance.registerHandlers(
        handlers(onAddTask: (request) async => throw StateError('boom')),
      );

      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {}; // swallow the reported error
      addTearDown(() => FlutterError.onError = originalOnError);

      final response = await invokeFromNative(
        'intent.addTask',
        {'title': 'X'},
      );

      expect(response, isA<Map<Object?, Object?>>());
      final map = response! as Map<Object?, Object?>;
      expect(map['success'], isFalse);
      expect(map['message'], isNotEmpty);
    });
  });

  group('intent.completeTask', () {
    test('decodes the title and returns the handler result', () async {
      CompleteTaskRequest? received;
      AssistantIntents.instance.registerHandlers(
        handlers(
          onCompleteTask: (request) async {
            received = request;
            return const AssistantTaskResult.failure('Task not found');
          },
        ),
      );

      final response =
          await invokeFromNative('intent.completeTask', {'title': 'Laundry'});

      expect(received!.title, 'Laundry');
      final map = response! as Map<Object?, Object?>;
      expect(map['success'], isFalse);
      expect(map['message'], 'Task not found');
    });
  });

  group('intent.queryTasks', () {
    test('decodes the filter and encodes the task list', () async {
      QueryTasksRequest? received;
      AssistantIntents.instance.registerHandlers(
        handlers(
          onQueryTasks: (request) async {
            received = request;
            return [
              AssistantTask(
                id: 't1',
                title: 'Water plants',
                dueDate: DateTime.utc(2026, 7, 11),
              ),
              const AssistantTask(
                id: 't2',
                title: 'Old chore',
                isCompleted: true,
              ),
            ];
          },
        ),
      );

      final response =
          await invokeFromNative('intent.queryTasks', {'filter': 'today'});

      expect(received!.filter, TaskQueryFilter.today);
      final list = response! as List<Object?>;
      expect(list, hasLength(2));
      final first = list.first! as Map<Object?, Object?>;
      expect(first['id'], 't1');
      expect(first['title'], 'Water plants');
      expect(first['dueDate'], '2026-07-11T00:00:00.000Z');
      expect(first['isCompleted'], isFalse);
    });

    test('unknown filter falls back to today', () async {
      QueryTasksRequest? received;
      AssistantIntents.instance.registerHandlers(
        handlers(
          onQueryTasks: (request) async {
            received = request;
            return const <AssistantTask>[];
          },
        ),
      );

      await invokeFromNative('intent.queryTasks', {'filter': 'yesterday'});

      expect(received!.filter, TaskQueryFilter.today);
    });

    test('a throwing handler yields an empty list', () async {
      AssistantIntents.instance.registerHandlers(
        handlers(onQueryTasks: (request) async => throw StateError('boom')),
      );

      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {};
      addTearDown(() => FlutterError.onError = originalOnError);

      final response =
          await invokeFromNative('intent.queryTasks', {'filter': 'all'});

      expect(response, isEmpty);
    });
  });

  group('intent.performAction', () {
    test('decodes the action id and parameters', () async {
      AssistantActionRequest? received;
      AssistantIntents.instance.registerHandlers(
        AssistantIntentHandlers(
          onAction: (request) async {
            received = request;
            return const AssistantTaskResult.success(message: 'Ordered');
          },
        ),
      );

      final response = await invokeFromNative('intent.performAction', {
        'action': 'order_coffee',
        'parameters': {'size': 'large', 'shots': 2},
      });

      expect(received!.action, 'order_coffee');
      expect(received!.parameters, {'size': 'large', 'shots': 2});
      final map = response! as Map<Object?, Object?>;
      expect(map['success'], isTrue);
      expect(map['message'], 'Ordered');
    });

    test('missing parameters decode as an empty map', () async {
      AssistantActionRequest? received;
      AssistantIntents.instance.registerHandlers(
        AssistantIntentHandlers(
          onAction: (request) async {
            received = request;
            return const AssistantTaskResult.success();
          },
        ),
      );

      await invokeFromNative('intent.performAction', {'action': 'refresh'});

      expect(received!.action, 'refresh');
      expect(received!.parameters, isEmpty);
    });

    test('a throwing handler yields a generic speakable failure', () async {
      AssistantIntents.instance.registerHandlers(
        AssistantIntentHandlers(
          onAction: (request) async => throw StateError('boom'),
        ),
      );

      final originalOnError = FlutterError.onError;
      FlutterError.onError = (details) {};
      addTearDown(() => FlutterError.onError = originalOnError);

      final response =
          await invokeFromNative('intent.performAction', {'action': 'x'});

      final map = response! as Map<Object?, Object?>;
      expect(map['success'], isFalse);
      expect(map['message'], isNotEmpty);
    });
  });

  group('unregistered handlers', () {
    test('task intents answer with a polite failure', () async {
      AssistantIntents.instance.registerHandlers(
        AssistantIntentHandlers(
          onAction: (request) async => const AssistantTaskResult.success(),
        ),
      );

      final addResponse =
          await invokeFromNative('intent.addTask', {'title': 'X'});
      final completeResponse =
          await invokeFromNative('intent.completeTask', {'title': 'X'});

      for (final response in [addResponse, completeResponse]) {
        final map = response! as Map<Object?, Object?>;
        expect(map['success'], isFalse);
        expect(map['message'], isNotEmpty);
      }
    });

    test('query intent answers with an empty list', () async {
      AssistantIntents.instance.registerHandlers(
        AssistantIntentHandlers(
          onAction: (request) async => const AssistantTaskResult.success(),
        ),
      );

      final response =
          await invokeFromNative('intent.queryTasks', {'filter': 'today'});

      expect(response, isEmpty);
    });

    test('performAction answers with a polite failure', () async {
      AssistantIntents.instance.registerHandlers(handlers());

      final response =
          await invokeFromNative('intent.performAction', {'action': 'x'});

      final map = response! as Map<Object?, Object?>;
      expect(map['success'], isFalse);
      expect(map['message'], isNotEmpty);
    });
  });

  group('updateShortcuts', () {
    test('sends the Android labels over the channel', () async {
      await AssistantIntents.instance.updateShortcuts(
        androidShortcuts: const AndroidShortcutsConfig(
          addTaskLabel: 'Dodaj zadanie',
          queryTodayLabel: 'Na dzisiaj',
        ),
      );

      final call =
          outgoingCalls.singleWhere((c) => c.method == 'shortcuts.update');
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['addTaskLabel'], 'Dodaj zadanie');
      expect(args['queryTodayLabel'], 'Na dzisiaj');
      expect(args['addTaskLongLabel'], 'Add a new task');
      expect(args['publishTaskShortcuts'], isTrue);
      expect(args['customShortcuts'], isEmpty);
    });

    test('sends custom shortcuts and the task-preset opt-out', () async {
      await AssistantIntents.instance.updateShortcuts(
        androidShortcuts: const AndroidShortcutsConfig(
          publishTaskShortcuts: false,
          customShortcuts: [
            AndroidCustomShortcut(
              id: 'coffee',
              action: 'order_coffee',
              shortLabel: 'Coffee',
              longLabel: 'Order a coffee',
            ),
            AndroidCustomShortcut(
              id: 'refresh',
              action: 'refresh',
              shortLabel: 'Refresh',
            ),
          ],
        ),
      );

      final call =
          outgoingCalls.singleWhere((c) => c.method == 'shortcuts.update');
      final args = call.arguments as Map<Object?, Object?>;
      expect(args['publishTaskShortcuts'], isFalse);
      final custom = args['customShortcuts']! as List<Object?>;
      expect(custom, hasLength(2));
      final coffee = custom.first! as Map<Object?, Object?>;
      expect(coffee['id'], 'coffee');
      expect(coffee['action'], 'order_coffee');
      expect(coffee['shortLabel'], 'Coffee');
      expect(coffee['longLabel'], 'Order a coffee');
      final refresh = custom.last! as Map<Object?, Object?>;
      expect(refresh['longLabel'], 'Refresh', reason: 'falls back to short');
    });

    group('custom shortcut warnings', () {
      final warnings = <String>[];
      late DebugPrintCallback originalDebugPrint;

      setUp(() {
        warnings.clear();
        originalDebugPrint = debugPrint;
        debugPrint = (message, {wrapWidth}) => warnings.add(message ?? '');
      });

      tearDown(() => debugPrint = originalDebugPrint);

      Future<void> updateWith(List<AndroidCustomShortcut> customShortcuts) =>
          AssistantIntents.instance.updateShortcuts(
            androidShortcuts: AndroidShortcutsConfig(
              customShortcuts: customShortcuts,
            ),
          );

      List<Object?> sentShortcuts() => (outgoingCalls
              .singleWhere((c) => c.method == 'shortcuts.update')
              .arguments as Map<Object?, Object?>)['customShortcuts']!
          as List<Object?>;

      test('warns about duplicate ids and still sends both', () async {
        await expectLater(
          updateWith(const [
            AndroidCustomShortcut(id: 'coffee', action: 'a', shortLabel: 'A'),
            AndroidCustomShortcut(id: 'coffee', action: 'b', shortLabel: 'B'),
          ]),
          completes,
        );

        expect(warnings, [contains('used more than once')]);
        expect(sentShortcuts(), hasLength(2));
      });

      test('warns about a blank id', () async {
        await updateWith(const [
          AndroidCustomShortcut(id: '  ', action: 'a', shortLabel: 'A'),
        ]);

        expect(warnings, [contains('blank id')]);
        expect(sentShortcuts(), hasLength(1));
      });

      test('warns about a blank action', () async {
        await updateWith(const [
          AndroidCustomShortcut(id: 'coffee', action: '', shortLabel: 'A'),
        ]);

        expect(warnings, [contains('blank action')]);
      });

      test('warns about ids with the reserved built-in prefix', () async {
        await updateWith(const [
          AndroidCustomShortcut(
            id: 'flutter_assistant_intents.add_task',
            action: 'a',
            shortLabel: 'A',
          ),
        ]);

        expect(warnings, [contains('reserved')]);
      });

      test('stays silent for distinct ids that share an action', () async {
        await updateWith(const [
          AndroidCustomShortcut(id: 'small', action: 'order', shortLabel: 'S'),
          AndroidCustomShortcut(id: 'large', action: 'order', shortLabel: 'L'),
        ]);

        expect(warnings, isEmpty);
        expect(sentShortcuts(), hasLength(2));
      });
    });

    test('is a no-op when no platform implementation exists', () async {
      messenger.setMockMethodCallHandler(channel, null);

      await expectLater(
        AssistantIntents.instance.updateShortcuts(),
        completes,
      );
    });

    test('wraps platform errors in PlatformShortcutException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'shortcuts_failed', message: 'nope');
      });

      await expectLater(
        AssistantIntents.instance.updateShortcuts(),
        throwsA(
          isA<PlatformShortcutException>()
              .having((e) => e.code, 'code', 'shortcuts_failed'),
        ),
      );
    });
  });

  group('donations', () {
    MethodCall singleCall(String method) =>
        outgoingCalls.singleWhere((c) => c.method == method);

    test('donateAddTask sends the task with a UTC due date', () async {
      await AssistantIntents.instance.donateAddTask(
        title: 'Buy milk',
        dueDate: DateTime.utc(2026, 10, 15, 9, 30),
        notes: '2 litres',
      );

      expect(singleCall('donations.addTask').arguments, {
        'dueDate': '2026-10-15T09:30:00.000Z',
        'notes': '2 litres',
        'title': 'Buy milk',
      });
    });

    test('donateAddTask converts a local due date to UTC', () async {
      final local = DateTime(2026, 10, 15, 9, 30);

      await AssistantIntents.instance.donateAddTask(
        title: 'Buy milk',
        dueDate: local,
      );

      final args =
          singleCall('donations.addTask').arguments as Map<Object?, Object?>;
      expect(args['dueDate'], local.toUtc().toIso8601String());
      expect(args['dueDate'], endsWith('Z'));
      expect(args['notes'], isNull);
    });

    test('donateCompleteTask sends the title', () async {
      await AssistantIntents.instance.donateCompleteTask(title: 'Buy milk');

      expect(singleCall('donations.completeTask').arguments, {
        'title': 'Buy milk',
      });
    });

    test('donateQueryTasks sends the filter wire name', () async {
      await AssistantIntents.instance.donateQueryTasks(
        filter: TaskQueryFilter.all,
      );
      await AssistantIntents.instance.donateQueryTasks();

      final filters = outgoingCalls
          .where((c) => c.method == 'donations.queryTasks')
          .map((c) => (c.arguments as Map<Object?, Object?>)['filter']);
      expect(filters, ['all', 'today']);
    });

    test('reportAndroidShortcutUsed sends the shortcut id', () async {
      await AssistantIntents.instance.reportAndroidShortcutUsed('coffee');

      expect(singleCall('shortcuts.reportUsed').arguments, {'id': 'coffee'});
    });

    test('rejects blank titles and ids before calling native', () async {
      await expectLater(
        AssistantIntents.instance.donateAddTask(title: ' '),
        throwsArgumentError,
      );
      await expectLater(
        AssistantIntents.instance.donateCompleteTask(title: ''),
        throwsArgumentError,
      );
      await expectLater(
        AssistantIntents.instance.reportAndroidShortcutUsed(''),
        throwsArgumentError,
      );

      expect(outgoingCalls, isEmpty);
    });

    test('is a no-op when no platform implementation exists', () async {
      messenger.setMockMethodCallHandler(channel, null);

      await expectLater(
        AssistantIntents.instance.donateAddTask(title: 'Buy milk'),
        completes,
      );
    });

    test('wraps native failures in PlatformShortcutException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'donation_failed', message: 'nope');
      });

      await expectLater(
        AssistantIntents.instance.donateCompleteTask(title: 'Buy milk'),
        throwsA(
          isA<PlatformShortcutException>()
              .having((e) => e.code, 'code', 'donation_failed'),
        ),
      );
    });
  });

  group('donateAction', () {
    test('sends the action and parameters and returns the native answer',
        () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        outgoingCalls.add(call);
        return true;
      });

      final donated = await AssistantIntents.instance.donateAction(
        'order_coffee',
        parameters: const {'size': 'large', 'shots': 2},
      );

      expect(donated, isTrue);
      expect(outgoingCalls.single.method, 'donations.action');
      expect(outgoingCalls.single.arguments, {
        'action': 'order_coffee',
        'parameters': {'size': 'large', 'shots': 2},
      });
    });

    test('sends empty parameters by default', () async {
      await AssistantIntents.instance.donateAction('clear_completed');

      expect(outgoingCalls.single.arguments, {
        'action': 'clear_completed',
        'parameters': <String, Object?>{},
      });
    });

    test('answers false when native has nothing bound to the action', () async {
      final donated =
          await AssistantIntents.instance.donateAction('clear_completed');

      expect(donated, isFalse);
    });

    test('answers false when no platform implementation exists', () async {
      messenger.setMockMethodCallHandler(channel, null);

      final donated =
          await AssistantIntents.instance.donateAction('clear_completed');

      expect(donated, isFalse);
    });

    test('rejects a blank action before calling native', () async {
      await expectLater(
        AssistantIntents.instance.donateAction('  '),
        throwsArgumentError,
      );

      expect(outgoingCalls, isEmpty);
    });

    test('wraps native failures in PlatformShortcutException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'donation_failed', message: 'nope');
      });

      await expectLater(
        AssistantIntents.instance.donateAction('order_coffee'),
        throwsA(
          isA<PlatformShortcutException>()
              .having((e) => e.code, 'code', 'donation_failed')
              .having((e) => e.message, 'message', 'nope'),
        ),
      );
    });
  });

  group('pinned Android shortcuts', () {
    const coffee = AndroidCustomShortcut(
      id: 'coffee',
      action: 'order_coffee',
      shortLabel: 'Coffee',
      longLabel: 'Order a coffee',
      icon: 'ic_shortcut_coffee',
    );

    void answerWith(Object? value) {
      messenger.setMockMethodCallHandler(channel, (call) async {
        outgoingCalls.add(call);
        return value;
      });
    }

    test('canRequestPinAndroidShortcut returns the native answer', () async {
      answerWith(true);

      final supported =
          await AssistantIntents.instance.canRequestPinAndroidShortcut();

      expect(supported, isTrue);
      expect(outgoingCalls.single.method, 'shortcuts.isPinSupported');
    });

    test('requestPinAndroidShortcut sends the shortcut map', () async {
      answerWith(true);

      final accepted =
          await AssistantIntents.instance.requestPinAndroidShortcut(coffee);

      expect(accepted, isTrue);
      expect(outgoingCalls.single.method, 'shortcuts.requestPin');
      expect(outgoingCalls.single.arguments, coffee.toMap());
    });

    test('both answer false when native answers null or false', () async {
      answerWith(null);
      expect(
        await AssistantIntents.instance.canRequestPinAndroidShortcut(),
        isFalse,
      );

      answerWith(false);
      expect(
        await AssistantIntents.instance.requestPinAndroidShortcut(coffee),
        isFalse,
      );
    });

    test('both answer false when no platform implementation exists', () async {
      messenger.setMockMethodCallHandler(channel, null);

      expect(
        await AssistantIntents.instance.canRequestPinAndroidShortcut(),
        isFalse,
      );
      expect(
        await AssistantIntents.instance.requestPinAndroidShortcut(coffee),
        isFalse,
      );
    });

    test('rejects blank ids, blank actions and the reserved prefix', () async {
      for (final shortcut in const [
        AndroidCustomShortcut(id: ' ', action: 'a', shortLabel: 'A'),
        AndroidCustomShortcut(id: 'a', action: '', shortLabel: 'A'),
        AndroidCustomShortcut(
          id: 'flutter_assistant_intents.add_task',
          action: 'a',
          shortLabel: 'A',
        ),
      ]) {
        await expectLater(
          AssistantIntents.instance.requestPinAndroidShortcut(shortcut),
          throwsArgumentError,
          reason: shortcut.id,
        );
      }

      expect(outgoingCalls, isEmpty);
    });

    test('wraps native failures in PlatformShortcutException', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'pin_failed', message: 'nope');
      });

      await expectLater(
        AssistantIntents.instance.requestPinAndroidShortcut(coffee),
        throwsA(
          isA<PlatformShortcutException>()
              .having((e) => e.code, 'code', 'pin_failed'),
        ),
      );
    });
  });
}
