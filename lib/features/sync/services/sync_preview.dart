import 'dart:convert';

import 'package:moneyfy/db/app_database.dart';

/// A transfer and its settlement lines describe one user transaction.
typedef SyncCounts = ({
  int assets,
  int holdings,
  int cash,
  int transactions,
  int notes,
  int closures,
});

extension SyncCountsText on SyncCounts {
  int get total => assets + holdings + cash + transactions + notes + closures;

  String get breakdown => [
    '자산 $assets',
    '종목 $holdings',
    '현금 계좌 $cash',
    '거래 $transactions',
    if (notes != 0) '메모 $notes',
    if (closures != 0) '종료·재개 $closures',
  ].join(' · ');
}

Future<SyncCounts> readPendingCounts(AppDatabase db) async {
  final row = await db.customSelect('''
    SELECT
      (SELECT COUNT(*) FROM assets WHERE dirty = 1) AS assets,
      (SELECT COUNT(*) FROM holdings WHERE dirty = 1) AS holdings,
      (SELECT COUNT(*) FROM cash_accounts WHERE dirty = 1) AS cash,
      (SELECT COUNT(*) FROM (
        SELECT id FROM transaction_events WHERE dirty = 1
        UNION SELECT event_id FROM transaction_lines WHERE dirty = 1
      )) AS transactions,
      (SELECT COUNT(*) FROM snapshot_notes WHERE dirty = 1) AS notes,
      (SELECT COUNT(*) FROM assets
        WHERE pending_closed IS NOT NULL AND deleted_at IS NULL) AS closures
  ''').getSingle();
  return (
    assets: row.read<int>('assets'),
    holdings: row.read<int>('holdings'),
    cash: row.read<int>('cash'),
    transactions: row.read<int>('transactions'),
    notes: row.read<int>('notes'),
    closures: row.read<int>('closures'),
  );
}

SyncCounts remoteCounts(Map<String, dynamic> payload) {
  int count(String key) {
    final rows = payload[key];
    if (rows is! List || rows.any((row) => row is! Map)) {
      throw const FormatException('Invalid sync preview');
    }
    return rows.length;
  }

  count('transaction_lines');
  return (
    assets:
        count('assets') +
        (payload.containsKey('historical_assets')
            ? count('historical_assets')
            : 0),
    holdings: count('holdings'),
    cash: count('cash_accounts'),
    transactions: count('transaction_events'),
    notes: 0,
    closures: 0,
  );
}

typedef LocalSyncPlan = ({
  String? owner,
  bool hasData,
  SyncCounts outgoing,
  String changes,
  String? ownerlessBackup,
  bool hasReviews,
});

/// Read inside a short transaction. Never hold a DB lock across a dialog or HTTP.
/// Compare stored fields, since legacy rows get fresh fallback times on upload.
Future<LocalSyncPlan> readLocalSyncPlan(
  AppDatabase db,
) => db.transaction(() async {
  final owner = await db.localDataOwner();
  final outgoing = await readPendingCounts(db);
  final changes = <String, Object?>{};
  if (outgoing.total > 0) {
    for (final table in const [
      'assets',
      'holdings',
      'cash_accounts',
      'transaction_events',
      'transaction_lines',
      'snapshot_notes',
    ]) {
      final extra = table == 'assets'
          ? ' OR (pending_closed IS NOT NULL AND deleted_at IS NULL)'
          : '';
      changes[table] =
          (await db
                  .customSelect(
                    'SELECT * FROM $table WHERE dirty = 1$extra ORDER BY rowid',
                  )
                  .get())
              .map((row) => row.data)
              .toList();
    }
  }
  final backup = owner == null && outgoing.total == 0
      ? await db.exportReviewBackup(null)
      : null;
  return (
    owner: owner,
    hasData: await db.hasLocalCoreData(),
    outgoing: outgoing,
    changes: jsonEncode(changes),
    ownerlessBackup: backup,
    hasReviews:
        backup != null && (jsonDecode(backup)['reviews'] as List).isNotEmpty,
  );
});

class SyncPreview {
  const SyncPreview(this.userId, this.local, this.incoming);
  final String userId;
  final LocalSyncPlan local;
  final SyncCounts incoming;

  bool get adopt => local.owner == null && local.outgoing.total > 0;
  bool get switchAccount => !adopt && local.owner != userId;
  bool get replace => switchAccount && local.hasData;

  String describe(String account) => [
    '동기화 계정\n$account',
    '보낼 변경 ${local.outgoing.total}건 (삭제 포함)\n${local.outgoing.breakdown}',
    '받을 데이터 ${incoming.total}건 (현재 서버 기준)\n${incoming.breakdown}',
    '변경사항을 먼저 보낸 뒤 서버에서 다시 받아요. 전송 후 건수가 달라질 수 있어요. 과거 스냅샷은 집계에서 제외해요.',
    if (adopt) '소유자가 확인되지 않은 이 기기의 데이터를 위 계정에 연결하고 전송해요.',
    if (replace) '이 기기의 자산·거래·스냅샷을 위 계정의 데이터로 교체해요.',
    if (replace && local.owner != null)
      '이전 계정의 일지는 기기에 보관하고 해당 계정으로 돌아오면 복원해요.',
    if (local.hasReviews)
      '소유자 없는 일지가 교체될 수 있어요. 동기화 전에 일지 백업을 클립보드에 복사해요. 다른 내용을 복사하기 전에 개인 파일에 저장해 주세요.',
  ].join('\n\n');
}
