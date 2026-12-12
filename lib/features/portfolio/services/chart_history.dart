import 'package:flutter/foundation.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/holding_price_history.dart';

typedef CloseRangeReader =
    Future<List<HoldingDailyClose>> Function(
      DateTime from,
      DateTime through,
      void Function(List<HoldingDailyClose>)? onPage,
    );

/// One continuous interval of completed sessions. Its boundaries include
/// weekends and non-trading days, even when no close exists on those dates.
class ChartHistory {
  const ChartHistory({required this.identity, required this.database});

  final String identity;
  final AppDatabase? database;

  Future<List<HoldingDailyClose>> load({
    required DateTime from,
    required DateTime recentFrom,
    required DateTime through,
    required CloseRangeReader read,
    required bool Function() cancelled,
    required void Function(DateTime, List<HoldingDailyClose>) publish,
    required bool refresh,
    required DateTime now,
  }) async {
    const day = Duration(days: 1);
    var closes = <HoldingDailyClose>[];
    var start = recentFrom;
    DateTime? savedEnd;
    DateTime? checked;
    var basis = now;
    try {
      final saved = await database?.readStockQuote(identity);
      if (saved != null) {
        final end = DateTime.parse(saved['end'] as String);
        final first = DateTime.parse(saved['start'] as String);
        final origin = DateTime.parse(saved['basis'] as String);
        if (!end.isAfter(through) &&
            !end.isBefore(recentFrom) &&
            !first.isAfter(recentFrom) &&
            now.difference(origin) < const Duration(days: 7)) {
          final restored = <HoldingDailyClose>[];
          for (final row in saved['prices'] as List) {
            final date = DateTime.fromMillisecondsSinceEpoch(
              row[0] as int,
              isUtc: true,
            );
            if (date.isBefore(from)) continue;
            final price = (row[1] as num).toDouble();
            if (!price.isFinite ||
                price <= 0 ||
                date.isAfter(end) ||
                date.isBefore(first) ||
                (restored.isNotEmpty && !date.isAfter(restored.last.date))) {
              throw const FormatException('Invalid chart cache');
            }
            restored.add(HoldingDailyClose(date: date, price: price));
          }
          if (restored.isNotEmpty) {
            checked = saved['_receivedAt'] as DateTime;
            savedEnd = end;
            start = first.isBefore(from) ? from : first;
            closes = restored;
            basis = origin;
          }
        }
      }
    } catch (error) {
      debugPrint('Chart cache read failed: ${error.runtimeType}');
    }
    if (cancelled()) return const [];

    Future<void> checkpoint() async {
      if (database == null || cancelled() || closes.isEmpty) return;
      try {
        await database!.saveStockQuote(identity, {
          'start': start.toIso8601String(),
          'end': through.toIso8601String(),
          'basis': basis.toIso8601String(),
          'prices': [
            for (final c in closes) [c.date.millisecondsSinceEpoch, c.price],
          ],
        }, now);
      } catch (error) {
        debugPrint('Chart cache write failed: ${error.runtimeType}');
      }
    }

    if (savedEnd != null) {
      publish(start, closes);
      if (refresh ||
          savedEnd != through ||
          now.difference(checked!) >= const Duration(minutes: 10)) {
        // An overlapping close detects a changed adjustment basis without
        // inferring a split from a large price movement between different days.
        final anchor = closes.last;
        final tail = await read(anchor.date, through, null);
        if (cancelled()) return const [];
        if (tail.isNotEmpty &&
            tail.first.date == anchor.date &&
            tail.first.price == anchor.price) {
          closes = [...closes.take(closes.length - 1), ...tail];
          publish(start, closes);
          await checkpoint();
        } else {
          savedEnd = null;
          basis = now;
        }
      }
    }
    if (savedEnd == null) {
      start = recentFrom;
      closes = await read(start, through, null);
      if (cancelled()) return const [];
      publish(start, closes);
      await checkpoint();
    }

    if (cancelled() || !start.isAfter(from)) return closes;
    // Publish pages as they arrive. Only the newer parallel cursor touches
    // the visible range until the two halves join successfully.
    final recent = closes;
    var persisted = recent.length;
    Future<void>? pendingWrite;
    try {
      final older = await read(from, start.subtract(day), (page) {
        if (cancelled() || page.isEmpty) return;
        start = page.first.date;
        closes = [...page, ...closes];
        publish(start, closes);
        // Save a contiguous prefix periodically, so leaving a slow ten-year
        // fetch does not discard all the pages already downloaded.
        if (closes.length - persisted >= 400 && pendingWrite == null) {
          persisted = closes.length;
          pendingWrite = checkpoint().whenComplete(() {
            pendingWrite = null;
          });
        }
      });
      await pendingWrite;
      if (cancelled()) return const [];
      closes = [...older, ...recent];
      start = from;
      await checkpoint();
      return closes;
    } catch (_) {
      await pendingWrite;
      if (closes.length > persisted) await checkpoint();
      rethrow;
    }
  }
}
