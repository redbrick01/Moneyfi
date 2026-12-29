import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/account/screens/my_page.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/features/sync/services/sync_service.dart';
import 'package:moneyfy/features/sync/services/sync_preview.dart';
import 'package:moneyfy/features/transactions/screens/transaction_sync_feedback.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets(
    'My previews, cancels and retries transfers, then exports only approved text',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      const url = 'https://moneyfy.test';
      const codec = StringCodec();
      const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
      final directory = Directory.systemTemp.createTempSync('moneyfy_sync_');
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        pathProvider,
        (_) async => directory.path,
      );
      messenger.setMockMessageHandler('flutter/assets', (message) async {
        return codec.decodeMessage(message) == 'assets/config.json'
            ? codec.encodeMessage(
                '{"SUPABASE_URL":"$url","SUPABASE_ANON_KEY":"test-key"}',
              )
            : null;
      });

      const user = 'sync-user';
      var clipboard = '기존 내용';
      var writes = 0;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = call.arguments['text'] as String;
          writes++;
        }
        return null;
      });
      final core = <String, dynamic>{
        'ok': true,
        'user_id': user,
        'schema_mode': 'ledger_only_delta',
        'payload_version': 4,
        'assets': [
          {'client_id': 'a', 'title': '내 계좌', 'asset_type': '현금'},
        ],
        'holdings': [],
        'cash_accounts': [
          for (final id in ['from', 'to'])
            {'client_id': id, 'asset_client_id': 'a', 'name': id},
        ],
        'transaction_events': [
          {
            'client_id': 'evt',
            'kind': 'transfer',
            'occurred_at': '2026-12-15',
            'title': '이체',
          },
        ],
        'transaction_lines': [
          for (final out in [true, false])
            {
              'client_id': out ? 'out' : 'in',
              'event_client_id': 'evt',
              'asset_client_id': 'a',
              'cash_account_client_id': out ? 'from' : 'to',
              'action': out ? 'transfer_out' : 'transfer_in',
              'cash_delta': out ? -10 : 10,
            },
        ],
      };
      var reads = 0;
      var sends = 0;
      final stored = <String, Map>{};
      http.Response json(Object data) => http.Response(
        jsonEncode(data),
        200,
        headers: {'content-type': 'application/json'},
      );
      final supabase = await Supabase.initialize(
        url: url,
        anonKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          localStorage: EmptyLocalStorage(),
        ),
        httpClient: MockClient((request) async {
          if (request.url.path == '/functions/v1/get-sync-local-db') {
            reads++;
            return json(core);
          }
          expect(request.url.path, '/functions/v1/sync-local-db');
          sends++;
          if (sends == 1) throw const SocketException('offline');
          final body = jsonDecode(request.body);
          final lines = (body['transaction_lines'] as List).cast<Map>();
          expect(lines, hasLength(2));
          for (final line in lines.take(sends == 2 ? 1 : 2)) {
            stored[line['client_id']] = line;
          }
          core['transaction_lines'] = stored.values.toList();
          return json({
            'ok': true,
            'conflict_count': 0,
            'accepted_client_ids': {
              'transaction_events': ['evt'],
              'transaction_lines': stored.keys.toList(),
            },
          });
        }),
      );
      final db = AppDatabase.instance;
      final service = SyncService.instance;
      addTearDown(() async {
        await supabase.dispose();
        await db.close();
        messenger.setMockMethodCallHandler(pathProvider, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        messenger.setMockMessageHandler('flutter/assets', null);
        directory.deleteSync(recursive: true);
      });
      await AuthService.initialize();
      Future<void> login(String id) async {
        await supabase.client.auth.recoverSession(
          '{"access_token":"e30.e30.test","token_type":"bearer",'
          '"user":{"id":"$id","email":"test@example.com"}}',
        );
      }

      await login(user);
      Future<void> waitFor(Finder finder) async {
        for (var i = 0; i < 120 && finder.evaluate().isEmpty; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 12));
          await tester.pump(const Duration(milliseconds: 30));
        }
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        expect(finder, findsOneWidget);
      }

      Future<void> tap(String label) async {
        final target = find.text(label);
        await tester.ensureVisible(target);
        await tester.pump();
        await tester.tap(target);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
      }

      Future<void> edit(int value) async {
        await db.customStatement(
          "UPDATE transaction_events SET dirty=1, last_modified_at='2026-12-15T00:00:$value'",
        );
        await db.customStatement(
          "UPDATE transaction_lines SET dirty=1, last_modified_at='2026-12-15T00:00:$value', "
          "cash_delta=CASE WHEN client_id='out' THEN -$value ELSE $value END",
        );
      }

      await tester.runAsync(() async {
        await db.replaceLocalSyncData(core, ownerId: user);
        expect(await service.syncNow(), isTrue);
        expect(await service.lastConfirmation(user), isNull);
        await edit(20);
        await tester.pumpWidget(
          MaterialApp(theme: AppTheme.light, home: const MyPage()),
        );
        await waitFor(find.textContaining('전송 대기 1건 (거래 1건 포함)'));
        await tap('이 기기와 동기화');
        await waitFor(find.text('동기화 미리보기'));
        expect(
          find
              .textContaining('test@example.com')
              .evaluate()
              .any(
                (e) =>
                    (e.widget as Text).data!.contains('보낼 변경 1건') &&
                    (e.widget as Text).data!.contains('받을 데이터 4건'),
              ),
          isTrue,
        );
        await tap('취소');
        expect(reads, 1);
        expect(sends, 0);
        expect(await db.hasPendingSyncChanges(), isTrue);
        expect(writes, 0);

        final preview = await service.previewManualSync(user);
        await edit(21);
        expect(
          await service.pullRemoteCoreDataWithDiagnostics(preview: preview),
          CorePullFailure.changed,
        );
        expect(sends, 0);
        // Offline and partially acknowledged pushes must both preserve the edit.
        for (var i = 0; i < 2; i++) {
          expect(await syncSavedTransaction('test_save'), '기기 저장 완료 · 동기화 대기 1건');
        }
        expect(await service.lastConfirmation(user), isNull);
        expect((await readPendingCounts(db)).transactions, 1);
        await edit(35);
        expect(await syncSavedTransaction('test_save'), isNull);
        expect(stored.length, 2);
        expect(stored['in']!['cash_delta'], 35);
        expect(stored['out']!['cash_delta'], -35);
        expect(await db.hasPendingSyncChanges(), isFalse);
        expect(await service.lastConfirmation(user), isNotNull);
        expect(await service.lastConfirmation('another'), isNull);
        await waitFor(find.textContaining('전송 대기 0건'));
        expect(find.textContaining('마지막 서버 확인 기록 없음'), findsNothing);
        await tap('이 기기와 동기화');
        await waitFor(find.text('동기화 미리보기'));
        await tap('동기화 시작');
        await waitFor(find.text('동기화를 완료했어요.'));
        expect(find.text('자산과 거래 내역을 동기화했어요.'), findsNothing);
        expect(sends, 3);
        expect(await db.select(db.transactionLines).get(), hasLength(2));
        expect(
          (await db.select(db.cashAccounts).get()).map((a) => a.balance),
          unorderedEquals([-35, 35]),
        );
        // A device with legacy, unscoped reviews must not copy or adopt on cancel.
        await db.customStatement('DELETE FROM local_data_scope');
        await db.customStatement(
          "INSERT INTO daily_investment_reviews (review_date, status, mode, created_at, updated_at) "
          "VALUES ('2026-12-15', 'draft', 'trade', '2026-12-15', '2026-12-15')",
        );
        final beforeCancel = await db.exportReviewBackup(null);
        await tap('이 기기와 동기화');
        await waitFor(find.text('일지 복사 후 동기화'));
        await tap('취소');
        expect(await db.localDataOwner(), isNull);
        expect(await db.exportReviewBackup(null), beforeCancel);
        expect(writes, 0);
        expect(sends, 3);
        await db.assignLocalDataOwner(user);
        // The sync confirmation can cover the last settings row.
        ScaffoldMessenger.of(tester.element(find.text('내보내기')))
            .removeCurrentSnackBar();
        await tester.pump();
        await tap('내보내기');
        final report = find.byKey(const ValueKey('export-preview'));
        await waitFor(report);
        expect(tester.widget<Text>(report).data, isNot(contains('_krw')));
        await tap('취소');
        expect(clipboard, '기존 내용');
        expect(writes, 0);
        await tap('내보내기');
        await waitFor(report);
        await tap('금액 가리기');
        final approved = tester.widget<Text>(report).data;
        expect(approved, contains('_krw'));
        await tap('미리보기 내용 복사');
        for (var i = 0; i < 100 && writes == 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
        expect(writes, 1);
        expect(clipboard, approved);
        await tap('내보내기');
        await waitFor(report);
        await login('another');
        await waitFor(find.textContaining('계정이 변경되어'));
        expect(report, findsNothing);
        expect(writes, 1);
        expect(
          await service.pullRemoteCoreDataWithDiagnostics(preview: preview),
          CorePullFailure.session,
        );
        expect(await db.localDataOwner(), user);
        await edit(40);
        final before = reads;
        await expectLater(
          service.previewManualSync('another'),
          throwsA(CorePullFailure.previous),
        );
        expect(reads, before);
        expect(await db.hasPendingSyncChanges(), isTrue);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    },
  );
}
