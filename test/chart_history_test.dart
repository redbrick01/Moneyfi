import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/holding_price_history.dart';
import 'package:moneyfy/features/portfolio/services/chart_history.dart';

void main() {
  final from = DateTime.utc(2016, 12, 10);
  final recent = DateTime.utc(2026, 9, 10);
  final end = DateTime.utc(2026, 12, 10);
  final next = DateTime.utc(2026, 12, 11);
  const day = Duration(days: 1);
  late AppDatabase db;
  late Directory directory;
  late File file;
  late List<(DateTime, DateTime)> requests;
  late List<List<double>> snapshots;
  late bool cancelled;
  late double divisor;
  HoldingDailyClose close(DateTime date, double price) =>
      HoldingDailyClose(date: date, price: price / divisor);
  setUp(() {
    directory = Directory.systemTemp.createTempSync('chart-history-');
    file = File('${directory.path}/history.db');
    db = AppDatabase.forTesting(NativeDatabase(file));
    requests = [];
    snapshots = [];
    cancelled = false;
    divisor = 1;
  });
  tearDown(() async {
    await db.close();
    directory.deleteSync(recursive: true);
  });

  Future<List<HoldingDailyClose>> load({
    DateTime? through,
    CloseRangeReader? reader,
    bool refresh = false,
    String identity = 'moneyfy://chart/test/adjusted/USD/NAS/TEST',
  }) {
    final last = through ?? end;
    return ChartHistory(identity: identity, database: db).load(
      from: from,
      recentFrom: recent,
      through: last,
      now: last.add(const Duration(hours: 1)),
      refresh: refresh,
      cancelled: () => cancelled,
      publish: (_, values) =>
          snapshots.add(values.map((c) => c.price).toList()),
      read: (start, stop, page) async {
        requests.add((start, stop));
        if (reader != null) return reader(start, stop, page);
        return [
          for (final c in [
            close(from, 20),
            close(recent, 80),
            close(end, 100),
            close(next, 120),
          ])
            if (!c.date.isBefore(start) && !c.date.isAfter(stop)) c,
        ];
      },
    );
  }

  test(
    'quarter first, then ten years, then reuse SQLite after a restart',
    () async {
      final values = await load();
      expect(requests, [(recent, end), (from, recent.subtract(day))]);
      expect(snapshots.first, [80, 100]);
      expect(values.map((c) => c.price), [20, 80, 100]);
      await db.close();
      db = AppDatabase.forTesting(NativeDatabase(file));
      requests.clear();
      expect((await load()).map((c) => c.price), [20, 80, 100]);
      expect(requests, isEmpty);
      await load(identity: 'moneyfy://chart/other/adjusted/USD/NAS/TEST');
      expect(requests, hasLength(2));
    },
  );

  test(
    'new session only reads overlap and missing tail, with no duplicate day',
    () async {
      await load();
      requests.clear();
      final values = await load(through: next);
      expect(requests, [(end, next)]);
      expect(values.map((c) => c.price), [20, 80, 100, 120]);
      requests.clear();
      await load(through: next, refresh: true);
      expect(requests, [(next, next)]);
    },
  );

  test('a rebased overlapping close replaces the full history', () async {
    await load();
    divisor = 10;
    requests.clear();
    final values = await load(through: next);
    expect(requests, [
      (end, next),
      (recent, next),
      (from, recent.subtract(day)),
    ]);
    expect(values.map((c) => c.price), [2, 8, 10, 12]);
    requests.clear();
    expect((await load(through: next)).first.price, 2);
    expect(requests, isEmpty);
  });

  test('partial failure resumes at the oldest contiguous page', () async {
    final boundary = DateTime.utc(2025, 1, 2);
    await expectLater(
      load(
        reader: (start, stop, page) async {
          if (start == recent) return [close(end, 100)];
          page!([close(boundary, 50)]);
          throw StateError('offline');
        },
      ),
      throwsStateError,
    );
    requests.clear();
    final rows = await load();
    expect(requests, [(from, boundary.subtract(day))]);
    expect(rows.map((c) => c.price), [20, 50, 100]);
  });

  test(
    'leaving during the initial request stops prefetch and writes',
    () async {
      await load(
        reader: (_, _, _) async {
          cancelled = true;
          return [close(end, 999)];
        },
      );
      expect(requests, hasLength(1));
      expect(snapshots, isEmpty);
      cancelled = false;
      expect((await load()).last.price, 100);
    },
  );

  test('closing after four pages keeps the contiguous checkpoint', () async {
    final start = recent.subtract(const Duration(days: 400));
    await load(
      reader: (first, last, onPage) async {
        if (first == recent) return [close(end, 100)];
        for (var page = 1; page <= 4; page++) {
          onPage!([
            for (var i = 0; i < 100; i++)
              close(recent.subtract(Duration(days: 100 * page - i)), 50),
          ]);
        }
        cancelled = true;
        return [];
      },
    );
    cancelled = false;
    requests.clear();
    final rows = await load();
    expect(requests, [(from, start.subtract(day))]);
    expect(rows, hasLength(402));
    expect(rows.last.price, 100);
  });
}
