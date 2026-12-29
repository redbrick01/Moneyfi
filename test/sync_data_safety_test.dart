import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/sync/services/sync_preview.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() async => db.close());

  Future<int> asset(String title) => db.createAsset(
    assetType: '주식',
    title: title,
    alias: '',
    hidden: false,
    currencyCode: 'KRW',
    value: '0',
    change: '',
    icon: Icons.wallet,
    quantityLabel: '',
    quantityValue: '',
    averageLabel: '',
    averageValue: '',
    note: '',
  );

  test(
    'a transfer counts once, even when only its two lines remain dirty',
    () async {
      await db.customStatement(
        "INSERT INTO transaction_events (client_id, occurred_at, kind, dirty) "
        "VALUES ('transfer', '2026-12-15', 'transfer', 1)",
      );
      await db.customStatement(
        "INSERT INTO transaction_lines (event_id, client_id, dirty, action, cash_delta) "
        "VALUES (1, 'out', 1, 'withdraw', -25), (1, 'in', 1, 'deposit', 25)",
      );
      expect((await readPendingCounts(db)).total, 1);
      await db.customStatement('UPDATE transaction_events SET dirty = 0');
      expect((await readPendingCounts(db)).transactions, 1);
      await db.customStatement('UPDATE transaction_lines SET dirty = 0');
      expect((await readPendingCounts(db)).total, 0);
    },
  );

  test('pending operations include deletes, notes and closing an asset', () async {
    final id = await asset('예금');
    await asset('삭제');
    await db.customStatement(
      'UPDATE assets SET dirty = 0, pending_closed = 1 WHERE id = ?', [id],
    );
    await db.customStatement(
      "UPDATE assets SET deleted_at = '2026-12-15' WHERE id <> ?", [id],
    );
    await db.customStatement(
      "INSERT INTO snapshot_notes (snapshot_date, note, dirty) VALUES ('2026-12-15','메모',1)",
    );
    final pending = await readPendingCounts(db);
    expect(pending.total, 3);
    expect(pending.assets, 1);
    expect(pending.notes, 1);
    expect(pending.closures, 1);
  });

  test('changed ownerless journal invalidates a confirmed replacement', () async {
    final original = await db.exportReviewBackup(null);
    await db.customStatement(
      "INSERT INTO daily_investment_reviews (review_date, status, mode, created_at, updated_at) "
      "VALUES ('2026-12-15', 'draft', 'trade', '2026-12-15', '2026-12-15')",
    );
    await expectLater(
      db.replaceLocalSyncData(
        {},
        ownerId: 'next',
        enforceOwnerMatch: true,
        expectedOwnerlessReviewBackup: original,
      ),
      throwsStateError,
    );
    expect(await db.localDataOwner(), isNull);
    expect(await db.select(db.dailyInvestmentReviews).get(), hasLength(1));
  });

  test('orphan cash leg uses its account asset only until acknowledged', () async {
    final id = await asset('계좌 자산');
    final account = await db.createCashAccount(
      assetId: id,
      currencyCode: 'KRW',
      name: '계좌',
      note: '',
    );
    await db.customStatement(
      "INSERT INTO transaction_events (client_id, occurred_at, kind) "
      "VALUES ('event', '2026-12-15', 'cash_flow')",
    );
    await db.customStatement(
      "INSERT INTO transaction_lines (event_id, asset_id, cash_account_id, "
      "client_id, last_modified_at, dirty, action, cash_delta) "
      "VALUES (1, 999, ?, 'line', '2026-12-15', 1, 'deposit', 25)",
      [account.abs()],
    );
    await db.customStatement('UPDATE assets SET dirty = 0');
    await db.customStatement('UPDATE cash_accounts SET dirty = 0');
    final sent = await db.buildDirtySyncPayload();
    final line = (sent['transaction_lines'] as List).single as Map;
    expect(line['asset_client_id'], (await db.select(db.assets).getSingle()).clientId);
    expect(line['client_id'], 'line');
    expect(line['cash_delta'], 25);
    expect(await db.hasPendingSyncChanges(), isTrue);
    await db.customStatement("UPDATE cash_accounts SET currency_code = 'USD'");
    expect((await db.buildDirtySyncPayload())['transaction_lines'], isEmpty);
    const ack = {'transaction_lines': ['line']};
    await db.markDirtySyncPayloadAsSynced(sent, ack);
    expect(await db.hasPendingSyncChanges(), isTrue);
    await db.customStatement("UPDATE cash_accounts SET currency_code = 'KRW'");
    await db.markDirtySyncPayloadAsSynced(sent, ack);
    expect(await db.hasPendingSyncChanges(), isFalse);
  });

  test(
    'a partial refresh identifies missed holdings and preserves their last price and time',
    () async {
      await db.assignLocalDataOwner('owner');
      final group = await asset('주식');
      for (final symbol in ['000001', '000002']) {
        await db.createHolding(
          assetId: group,
          currencyCode: 'KRW',
          exchangeCode: '',
          name: symbol,
          symbol: symbol,
          quantity: 1,
          averagePrice: 90,
          currentPrice: 100,
          note: '',
        );
      }
      final holdings = await db.fetchHoldingsForMarketRefresh();
      final now = DateTime.utc(2026, 12, 17);
      final rows = [
        for (final h in holdings)
          {
            'client_id': h.clientId,
            'symbol': h.symbol,
            'currency_code': 'KRW',
            'exchange_code': '',
            'current_price': 110,
            'market_updated_at': now.toIso8601String(),
          },
      ];
      await db.applyServerHoldingPrices(
        rows,
        ownerId: 'owner',
        canApply: () => true,
      );
      final accepted = <String>{};
      await db.applyServerHoldingPrices(
        [
          {
            ...rows.first,
            'current_price': 120,
            'market_updated_at': now
                .add(const Duration(minutes: 1))
                .toIso8601String(),
          },
          {...rows.last, 'current_price': 0},
        ],
        ownerId: 'owner',
        canApply: () => true,
        matchedClientIds: accepted,
      );
      expect(accepted, {holdings.first.clientId});
      final missed = (await db.fetchHoldingById(holdings.last.id!))!;
      expect(missed.currentPrice, 110);
      expect(DateTime.parse(missed.marketUpdatedAt!), now);
      expect(
        HoldingQuoteState.resolve(missed, matched: false, now: now),
        HoldingQuoteState.missed,
      );
      expect(
        HoldingQuoteState.resolve(missed, matched: null, now: now),
        HoldingQuoteState.saved,
      );
      expect(
        HoldingQuoteState.resolve(
          missed,
          matched: true,
          now: now.add(const Duration(days: 7)),
        ),
        HoldingQuoteState.stale,
      );
    },
  );

  test('server quote refresh updates only matching owned holdings', () async {
    await db.assignLocalDataOwner('first-user');
    final id = await db.createHolding(
      assetId: await asset('주식'),
      currencyCode: 'KRW',
      exchangeCode: '',
      name: '삼성전자',
      symbol: '005930',
      quantity: 2,
      averagePrice: 70,
      currentPrice: 75,
      note: 'local edit',
    );
    final before = (await db.select(db.holdings).get()).single;
    final quote = {
      'client_id': before.clientId,
      'symbol': '005930',
      'currency_code': 'KRW',
      'exchange_code': '',
      'current_price': 80,
      'market_updated_at': '2026-11-26T12:00:00Z',
    };

    Future<int> apply(
      Map<String, dynamic> row, {
      String owner = 'first-user',
    }) => db.applyServerHoldingPrices(
      [row],
      ownerId: owner,
      canApply: () => true,
    );

    expect(
      await db.applyServerHoldingPrices(
        [quote],
        ownerId: 'first-user',
        clientId: 'different-holding',
        canApply: () => true,
      ),
      0,
    );
    expect(await apply(quote, owner: 'second-user'), 0);
    expect(await apply({...quote, 'symbol': '000660'}), 0);
    expect(await apply(quote), 1);
    final updated = (await db.select(db.holdings).get()).single;
    expect(updated.id, id);
    expect(updated.currentPrice, 80);
    expect(updated.note, 'local edit');
    expect(updated.dirty, before.dirty);
    expect(updated.lastModifiedAt, before.lastModifiedAt);
    expect(
      await apply({...quote, 'market_updated_at': '2026-11-26T12:01:00Z'}),
      1,
    );
    expect(await apply({...quote, 'current_price': 60}), 0);
    final latest = (await db.select(db.holdings).get()).single;
    expect(latest.currentPrice, 80);
    expect(
      DateTime.parse(latest.marketUpdatedAt!),
      DateTime.utc(2026, 11, 26, 12, 1),
    );
  });

  test(
    'remote replacement refuses dirty local records without deleting them',
    () async {
      final id = await asset('보존할 자산');
      await expectLater(
        db.replaceLocalSyncData({
          'assets': <Map<String, Object?>>[],
        }, requireCleanLocal: true),
        throwsStateError,
      );
      expect((await db.select(db.assets).get()).single.id, id);
      expect(await db.hasPendingSyncChanges(), isTrue);
    },
  );

  test(
    'a failed holding calculation rolls back same-account replacement',
    () async {
      await db.assignLocalDataOwner('owner');
      final original = await asset('기존 자산');
      await db.customStatement('UPDATE assets SET dirty = 0');
      await db.customStatement('''
      CREATE TEMP TRIGGER fail_holding BEFORE UPDATE OF quantity ON holdings
      BEGIN SELECT RAISE(ABORT, 'test holding failure'); END
    ''');
      CoreApplyStage? stage;
      await expectLater(
        db.replaceLocalSyncData(
          {
            'assets': [
              {'client_id': 'asset', 'title': '새 자산'},
            ],
            'holdings': [
              {'client_id': 'holding', 'asset_client_id': 'asset'},
            ],
            'transaction_events': [
              {'client_id': 'event', 'occurred_at': '2026-11-15'},
            ],
            'transaction_lines': [
              {
                'client_id': 'line',
                'event_client_id': 'event',
                'holding_client_id': 'holding',
                'quantity_delta': 1,
              },
            ],
          },
          ownerId: 'owner',
          expectedOwnerId: 'owner',
          enforceOwnerMatch: true,
          requireCleanLocal: true,
          onStage: (value) => stage = value,
        ),
        throwsA(
          predicate((e) => e.toString().contains('test holding failure')),
        ),
      );
      expect(stage, CoreApplyStage.holdings);
      expect((await db.select(db.assets).get()).single.id, original);
      expect(await db.select(db.holdings).get(), isEmpty);
      expect(await db.select(db.transactionEvents).get(), isEmpty);
      expect(await db.hasPendingSyncChanges(), isFalse);
    },
  );

  test(
    'acknowledgement leaves edits made after payload creation dirty',
    () async {
      final id = await asset('처음');
      final sent = await db.buildDirtySyncPayload();
      final clientId = (sent['assets'] as List).single['client_id'] as String;
      await db.customStatement(
        'UPDATE assets SET title = ?, dirty = 1 WHERE id = ?',
        ['나중 수정', id],
      );
      await db.markDirtySyncPayloadAsSynced(sent, {
        'assets': [clientId],
        'holdings': <String>[],
        'cash_accounts': <String>[],
        'transaction_events': <String>[],
        'transaction_lines': <String>[],
        'snapshot_notes': <String>[],
      });
      expect(await db.hasPendingSyncChanges(), isTrue);
      expect((await db.select(db.assets).get()).single.title, '나중 수정');
    },
  );

  test(
    'legacy cleanup never deletes a user record by its display name',
    () async {
      final assetId = await asset('주식');
      final id = await db.createHolding(
        assetId: assetId,
        currencyCode: 'KRW',
        exchangeCode: '',
        name: '생활비 통장',
        symbol: 'CASH',
        quantity: 1,
        averagePrice: 1000,
        currentPrice: 1000,
        note: '',
      );
      await db.removeLegacySeededCashHoldings();
      expect((await db.select(db.holdings).get()).single.id, id);
    },
  );

  test('account change during a pull cannot replace existing data', () async {
    await db.assignLocalDataOwner('first-user');
    final id = await asset('기존 계정');
    await db.assignLocalDataOwner('second-user');
    await expectLater(
      db.replaceLocalSyncData(
        {'assets': <Map<String, Object?>>[]},
        enforceOwnerMatch: true,
        expectedOwnerId: 'first-user',
      ),
      throwsStateError,
    );
    expect((await db.select(db.assets).get()).single.id, id);
  });

  test(
    'recovered price seeds only a matching holding with a missing quote',
    () async {
      await db.assignLocalDataOwner('first-user');
      final id = await db.createHolding(
        assetId: await asset('주식'),
        currencyCode: 'KRW',
        exchangeCode: '',
        name: '삼성전자',
        symbol: '005930',
        quantity: 10,
        averagePrice: 100,
        currentPrice: 0,
        note: '',
      );
      final holding = (await db.fetchHoldingById(id))!;
      await db.customStatement('UPDATE holdings SET dirty = 0');
      Future<bool> seed(double price, {String owner = 'first-user'}) =>
          db.saveMissingHoldingPrice(
            holding,
            price,
            ownerId: owner,
            canApply: () => true,
          );

      expect(await seed(120, owner: 'second-user'), isFalse);
      expect(await seed(0), isFalse);
      expect(await seed(120), isTrue);
      expect(await seed(90), isFalse);
      final saved = (await db.select(db.holdings).get()).single;
      expect(saved.currentPrice, 120);
      expect(saved.marketUpdatedAt, isNull);
      expect(saved.dirty, isTrue);
    },
  );

  test('account switch isolates journal and restores it on return', () async {
    await db.assignLocalDataOwner('first-user');
    await db.customStatement(
      "INSERT INTO daily_investment_reviews (review_date, status, mode, created_at, updated_at) VALUES ('2026-11-15', 'draft', 'manual', 'now', 'now')",
    );
    expect(await db.hasLocalCoreData(), isTrue);
    await db.replaceLocalSyncData(
      {'assets': <Map<String, Object?>>[]},
      requireCleanLocal: true,
      ownerId: 'second-user',
      enforceOwnerMatch: true,
      expectedOwnerId: 'first-user',
    );
    expect(await db.localDataOwner(), 'second-user');
    expect(await db.select(db.dailyInvestmentReviews).get(), isEmpty);
    await db.replaceLocalSyncData(
      {'assets': <Map<String, Object?>>[]},
      ownerId: 'first-user',
      enforceOwnerMatch: true,
      expectedOwnerId: 'second-user',
    );
    expect(
      (await db.select(db.dailyInvestmentReviews).get()).single.reviewDate,
      '2026-11-15',
    );
  });

  test('matching ownerless core keeps local-only investment review', () async {
    final id = await asset('기존 자산');
    final clientId = (await db.select(db.assets).get()).single.clientId!;
    await db.customStatement('UPDATE assets SET dirty = 0');
    await db.customStatement(
      "INSERT INTO daily_investment_reviews (review_date, status, mode, created_at, updated_at) VALUES ('2026-11-15', 'draft', 'manual', 'now', 'now')",
    );

    await db.replaceLocalSyncData(
      {
        'assets': [
          {'client_id': clientId, 'title': '기존 자산'},
        ],
      },
      requireCleanLocal: true,
      ownerId: 'current-user',
      enforceOwnerMatch: true,
      expectedOwnerId: null,
      requireOwnerlessMatch: true,
    );

    expect(await db.localDataOwner(), 'current-user');
    expect((await db.select(db.assets).get()).single.clientId, clientId);
    expect(await db.select(db.dailyInvestmentReviews).get(), hasLength(1));
    expect(id, greaterThan(0));
  });

  test('different ownerless core does not retain local-only review', () async {
    await asset('다른 계정 자산');
    await db.customStatement('UPDATE assets SET dirty = 0');
    await db.customStatement(
      "INSERT INTO daily_investment_reviews (review_date, status, mode, created_at, updated_at) VALUES ('2026-11-15', 'draft', 'manual', 'now', 'now')",
    );

    final payload = {
      'assets': [
        {'client_id': 'different-client-id', 'title': '서버 자산'},
      ],
    };
    await expectLater(
      db.replaceLocalSyncData(
        payload,
        requireCleanLocal: true,
        ownerId: 'current-user',
        enforceOwnerMatch: true,
        requireOwnerlessMatch: true,
      ),
      throwsStateError,
    );
    expect(await db.localDataOwner(), isNull);
    expect(await db.select(db.dailyInvestmentReviews).get(), hasLength(1));

    await db.replaceLocalSyncData(
      payload,
      requireCleanLocal: true,
      ownerId: 'current-user',
      enforceOwnerMatch: true,
      expectedOwnerId: null,
    );

    expect(await db.select(db.dailyInvestmentReviews).get(), isEmpty);
  });

  test('account change during replacement rolls back all deletions', () async {
    await db.assignLocalDataOwner('first-user');
    final id = await asset('보존할 자산');
    await db.customStatement('UPDATE assets SET dirty = 0');
    var checks = 0;
    await expectLater(
      db.replaceLocalSyncData(
        {'assets': <Map<String, Object?>>[]},
        requireCleanLocal: true,
        ownerId: 'first-user',
        canApply: () => ++checks == 1,
      ),
      throwsStateError,
    );
    expect((await db.select(db.assets).get()).single.id, id);
    expect(await db.localDataOwner(), 'first-user');
  });
}
