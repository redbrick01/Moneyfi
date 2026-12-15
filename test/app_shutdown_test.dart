import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/app_shutdown.dart';
import 'package:moneyfy/db/app_database.dart';

void main() {
  testWidgets('concurrent quit requests wait for the same database close', (
    tester,
  ) async {
    final events = <String>[];
    final closed = Completer<void>();
    final shutdown = AppShutdown(
      stopRequests: () async => events.add('stop'),
      closeDatabase: () async {
        events.add('close');
        await closed.future;
      },
    );
    final listener = AppLifecycleListener(
      onExitRequested: shutdown.requestExit,
    );
    addTearDown(listener.dispose);
    final first = tester.binding.handleRequestAppExit().then((result) {
      events.add('exit');
      return result;
    });
    final second = tester.binding.handleRequestAppExit();
    await tester.pump();
    expect(shutdown.isClosing, isTrue);
    expect(events, ['stop', 'close']);
    closed.complete();
    expect(await first, AppExitResponse.exit);
    expect(await second, AppExitResponse.exit);
    expect(events, ['stop', 'close', 'exit']);
  });

  test(
    'a bridge failure still closes the background database and preserves data',
    () async {
      final dir = await Directory.systemTemp.createTemp('moneyfy-exit-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/test.sqlite');
      AppDatabase open() =>
          AppDatabase.forTesting(NativeDatabase.createInBackground(file));
      final db = open();
      await db.assignLocalDataOwner('test-owner');
      final errors = <FlutterErrorDetails>[];
      final original = FlutterError.onError;
      final shutdown = AppShutdown(
        stopRequests: () async => throw StateError('bridge'),
        closeDatabase: db.close,
      );
      FlutterError.onError = errors.add;
      try {
        expect(await shutdown.requestExit(), AppExitResponse.exit);
      } finally {
        FlutterError.onError = original;
      }
      expect(errors.single.exception, isA<StateError>());
      final reopened = open();
      addTearDown(reopened.close);
      expect(await reopened.localDataOwner(), 'test-owner');
      expect(
        (await reopened.customSelect('PRAGMA quick_check').getSingle())
            .data
            .values
            .single,
        'ok',
      );
    },
  );
}
