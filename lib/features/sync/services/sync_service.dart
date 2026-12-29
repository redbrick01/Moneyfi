import 'dart:async';
import 'dart:convert';

import 'sync_acknowledgement.dart';
import 'sync_preview.dart';

import 'package:drift/isolate.dart' show DriftRemoteException;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:sqlite3/sqlite3.dart' show SqliteException;
import 'package:supabase_flutter/supabase_flutter.dart';

enum CorePullFailure {
  session('AUTH', '로그인 상태가 변경됐어요. 다시 로그인해 주세요.'),
  local('LOCAL', '이 기기의 저장 데이터를 확인하지 못했어요.'),
  owner('OWNER', '이 기기의 데이터 소유 계정을 확인해 주세요.'),
  previous('PREVIOUS', '이전 계정의 변경사항을 먼저 동기화해 주세요.'),
  pending('PENDING', '이 기기의 변경사항을 먼저 동기화해 주세요.'),
  download('FETCH', '서버에서 데이터를 받지 못했어요. 연결을 확인해 주세요.'),
  payload('FORMAT', '서버 데이터 형식을 읽지 못했어요. 앱 버전을 확인해 주세요.'),
  changed('CHANGED', '동기화 중 계정이나 자산 상태가 변경됐어요.'),
  write('WRITE', '이 기기에 자산과 거래 내역을 저장하지 못했어요.'),
  snapshots('LINK', '기존 스냅샷과 자산을 연결하지 못했어요.'),
  holdings('HOLDINGS', '보유 종목의 수량과 평단가를 계산하지 못했어요.'),
  cash('CASH', '현금 계좌의 잔액을 계산하지 못했어요.'),
  commit('COMMIT', '이 기기에 변경사항을 저장하지 못했어요.');

  const CorePullFailure(this.code, this.message);
  final String code;
  final String message;
  String get detail => '$message (CORE-$code)';
}

class SyncService {
  SyncService._();

  static final SyncService instance = SyncService._();

  final statusRevision = ValueNotifier<int>(0);
  final _confirmed = <String, DateTime>{};

  Future<DateTime?> lastConfirmation(String userId) async {
    if (_confirmed.containsKey(userId)) return _confirmed[userId];
    try {
      final stamp = await SharedPreferencesAsync().getInt(
        'last_core_confirmation_$userId',
      );
      return stamp == null ? null : DateTime.fromMillisecondsSinceEpoch(stamp);
    } catch (_) {
      return null;
    }
  }

  Future<void> _recordConfirmation(String userId) async {
    if (AuthService.currentUser?.id != userId) return;
    final now = DateTime.now();
    _confirmed[userId] = now;
    try {
      await SharedPreferencesAsync().setInt(
        'last_core_confirmation_$userId',
        now.millisecondsSinceEpoch,
      );
    } catch (_) {
      // A missing preferences store must not turn an acknowledged write into a failure.
    }
  }

  Future<SyncPreview> previewManualSync(String userId) async {
    if (!canSync || AuthService.currentUser?.id != userId) {
      throw CorePullFailure.session;
    }
    final local = await readLocalSyncPlan(AppDatabase.instance);
    if (local.owner != null &&
        local.owner != userId &&
        local.outgoing.total > 0) {
      throw CorePullFailure.previous;
    }
    final payload = await _downloadCore(userId, requireOwner: true);
    try {
      return SyncPreview(userId, local, remoteCounts(payload));
    } on FormatException {
      throw CorePullFailure.payload;
    }
  }

  Future<Map<String, dynamic>> _downloadCore(
    String userId, {
    bool requireOwner = false,
  }) async {
    if (!canSync || AuthService.currentUser?.id != userId) {
      throw CorePullFailure.session;
    }
    final response = await AuthService.client.functions.invoke(
      'get-sync-local-db',
      body: const <String, Object?>{},
    );
    if (AuthService.currentUser?.id != userId) throw CorePullFailure.session;
    if (response.status != 200) throw CorePullFailure.download;
    if (response.data is! Map) throw CorePullFailure.payload;
    final payload = Map<String, dynamic>.from(response.data as Map);
    if (payload['ok'] != true) throw CorePullFailure.download;
    if (!_isSupportedCorePayload(payload)) throw CorePullFailure.payload;
    if ((requireOwner || payload['user_id'] != null) &&
        payload['user_id'] != userId) {
      throw CorePullFailure.session;
    }
    return payload;
  }

  bool _isSyncing = false;
  int _assetLifecycleRevision = 0;
  bool _isPullingCoreData = false;
  bool _isPullingSnapshots = false;
  Future<CorePullFailure?>? _inFlightCorePull;
  Future<int>? _inFlightSnapshotPull;
  Future<bool>? _inFlightRefresh;
  String? _inFlightCorePullUserId;
  String? _inFlightSnapshotPullUserId;
  String? _inFlightRefreshUserId;

  bool _stopping = false;

  bool get isStopping => _stopping;

  void stopNewRequests() => _stopping = true;

  bool get canSync =>
      !_stopping &&
      AuthService.isInitialized &&
      AuthService.currentUser != null;

  bool get isSyncing => _isSyncing || _isPullingCoreData || _isPullingSnapshots;

  Future<bool> syncNow({
    String reason = 'manual',
    bool requireAcknowledgement = true,
    String? expectedUserId,
  }) async {
    if (!canSync || _isSyncing) {
      return false;
    }

    _isSyncing = true;
    try {
      final startedUserId = AuthService.currentUser?.id;
      final owner = await AppDatabase.instance.localDataOwner();
      if (startedUserId == null ||
          (expectedUserId != null && startedUserId != expectedUserId) ||
          AuthService.currentUser?.id != startedUserId ||
          (owner != null && owner != startedUserId)) {
        return false;
      }
      if (owner == null) {
        if (await AppDatabase.instance.hasLocalCoreData()) return false;
        await AppDatabase.instance.assignLocalDataOwner(startedUserId);
      }
      final reopened = await _syncAssetClosures(startedUserId, closed: false);
      if (reopened == null) return false;
      final payload = await _buildPayload();
      if (await AppDatabase.instance.localDataOwner() != startedUserId ||
          AuthService.currentUser?.id != startedUserId) {
        return false;
      }
      final session = AuthService.client.auth.currentSession;
      debugPrint(
        '[sync] start reason=$reason canSync=$canSync hasSession=${session != null}',
      );
      if (_isPayloadEmpty(payload)) {
        debugPrint('[sync] skipped empty payload reason=$reason');
        final closed = await _syncAssetClosures(startedUserId, closed: true);
        if (closed == null) return false;
        if (closed + reopened > 0) await _recordConfirmation(startedUserId);
        return true;
      }

      final response = await AuthService.client.functions
          .invoke('sync-local-db', body: payload)
          .onError<FunctionException>((error, stackTrace) async {
            final details = error.details;
            if (details is Map &&
                details['error'] == 'asset_closed' &&
                details['closed_assets'] is String &&
                AuthService.currentUser?.id == startedUserId &&
                await AppDatabase.instance.localDataOwner() == startedUserId) {
              final decoded = jsonDecode(details['closed_assets'] as String);
              if (decoded is Map) {
                _assetLifecycleRevision++;
                await AppDatabase.instance.applyRemoteAssetClosures(
                  Map<String, String>.from(decoded),
                );
              }
            }
            Error.throwWithStackTrace(error, stackTrace);
          });
      debugPrint('[sync] response reason=$reason status=${response.status}');
      if (response.status != 200) {
        debugPrint('[sync] non-200 reason=$reason');
        return false;
      }
      if (response.data is Map && (response.data as Map)['ok'] == false) {
        debugPrint('[sync] rejected reason=$reason');
        return false;
      }
      final responsePayload = response.data is Map
          ? Map<String, Object?>.from(response.data as Map)
          : const <String, Object?>{};
      if (AuthService.currentUser?.id != startedUserId ||
          (responsePayload['user_id'] != null &&
              responsePayload['user_id'] != startedUserId)) {
        return false;
      }
      final acceptedClientIds = responsePayload['accepted_client_ids'] is Map
          ? Map<String, Object?>.from(
              responsePayload['accepted_client_ids'] as Map,
            )
          : null;
      final conflictCount = responsePayload['conflict_count'];
      if (conflictCount is num && conflictCount > 0) {
        debugPrint(
          '[sync] conflict reason=$reason count=${conflictCount.toInt()}',
        );
      }
      final accepted = syncPayloadWasAccepted(payload, responsePayload);
      if ((requireAcknowledgement && !accepted) ||
          await AppDatabase.instance.localDataOwner() != startedUserId ||
          AuthService.currentUser?.id != startedUserId) {
        return false;
      }
      await AppDatabase.instance.markDirtySyncPayloadAsSynced(
        payload,
        acceptedClientIds,
      );
      final completed = await _syncAssetClosures(startedUserId, closed: true);
      if (completed == null) return false;
      if (accepted) await _recordConfirmation(startedUserId);
      debugPrint('[sync] success reason=$reason');
      return true;
    } catch (error, stackTrace) {
      final session = AuthService.client.auth.currentSession;
      debugPrint('[sync] failed reason=$reason type=${error.runtimeType}');
      debugPrint(
        '[sync] session state reason=$reason hasSession=${session != null}',
      );
      debugPrintStack(stackTrace: stackTrace);
      return false;
    } finally {
      _isSyncing = false;
      statusRevision.value++;
    }
  }

  /// Returns the number of applied requests, or null if synchronization failed.
  Future<int?> _syncAssetClosures(String userId, {required bool closed}) async {
    var applied = 0;
    final db = AppDatabase.instance;
    for (final asset in await db.fetchPendingAssetClosures()) {
      final clientId = asset.clientId;
      final requestedClosed = asset.pendingClosed;
      if (clientId == null || requestedClosed != closed) continue;
      if (await db.localDataOwner() != userId ||
          AuthService.currentUser?.id != userId) {
        return null;
      }
      final result = await AuthService.client.rpc(
        'set_asset_closed',
        params: {
          'p_client_id': clientId,
          'p_closed': requestedClosed,
          'p_expected_closed_at': asset.closedAt,
        },
      );
      if (AuthService.currentUser?.id != userId ||
          await db.localDataOwner() != userId) {
        return null;
      }
      if (result is! Map ||
          !['applied', 'conflict', 'has_balance'].contains(result['status'])) {
        return null;
      }
      _assetLifecycleRevision++;
      await db.completeAssetClosure(
        clientId,
        requestedClosed: closed,
        closedAt: result['closed_at'] as String?,
      );
      if (result['status'] == 'applied') applied++;
    }
    return applied;
  }

  void syncInBackground({String reason = 'background'}) {
    unawaited(syncNow(reason: reason));
  }

  Future<bool> pullRemoteCoreData({
    String reason = 'foreground',
    bool allowAccountSwitch = false,
    bool allowSafeAccountSwitch = false,
  }) async =>
      await pullRemoteCoreDataWithDiagnostics(
        reason: reason,
        allowAccountSwitch: allowAccountSwitch,
        allowSafeAccountSwitch: allowSafeAccountSwitch,
      ) ==
      null;

  /// A null result means the replacement committed successfully.
  Future<CorePullFailure?> pullRemoteCoreDataWithDiagnostics({
    String reason = 'foreground',
    bool allowAccountSwitch = false,
    bool allowSafeAccountSwitch = false,
    SyncPreview? preview,
  }) async {
    final userId = AuthService.currentUser?.id;
    if (preview != null) {
      if (preview.userId != userId) return CorePullFailure.session;
      if (isSyncing) return CorePullFailure.changed;
      allowAccountSwitch = preview.switchAccount;
    }
    if (userId == null || !canSync) {
      return CorePullFailure.session;
    }
    if (_inFlightCorePull != null && _inFlightCorePullUserId == userId) {
      return _inFlightCorePull!;
    }

    final future = _pullRemoteCoreDataInternal(
      preview: preview,
      reason: reason,
      userId: userId,
      allowAccountSwitch: allowAccountSwitch,
      allowSafeAccountSwitch: allowSafeAccountSwitch,
    );
    _inFlightCorePull = future;
    _inFlightCorePullUserId = userId;
    try {
      return await future;
    } finally {
      if (identical(_inFlightCorePull, future)) {
        _inFlightCorePull = null;
        _inFlightCorePullUserId = null;
      }
    }
  }

  // Reopening a clean portfolio shortly after a complete pull should not start
  // another burst of Data API reads while the next stock quote is loading.
  Future<Duration> remainingAutoPullDelay(String userId) async {
    try {
      final stamp = await SharedPreferencesAsync().getInt(
        'last_full_pull_$userId',
      );
      if (stamp == null) return Duration.zero;
      final age = DateTime.now().difference(
        DateTime.fromMillisecondsSinceEpoch(stamp),
      );
      const interval = Duration(seconds: 30);
      return age.isNegative || age >= interval ? Duration.zero : interval - age;
    } catch (_) {
      return Duration.zero;
    }
  }

  Future<bool> refreshFromServer({String reason = 'foreground'}) async {
    final userId = AuthService.currentUser?.id;
    if (userId == null || !canSync) {
      return false;
    }
    if (_inFlightRefresh != null && _inFlightRefreshUserId == userId) {
      return _inFlightRefresh!;
    }
    final future = _refreshFromServerInternal(reason: reason);
    _inFlightRefresh = future;
    _inFlightRefreshUserId = userId;
    try {
      return await future;
    } finally {
      if (identical(_inFlightRefresh, future)) {
        _inFlightRefresh = null;
        _inFlightRefreshUserId = null;
      }
    }
  }

  Future<int> pullRemoteSnapshots({String reason = 'foreground'}) async {
    final userId = AuthService.currentUser?.id;
    if (userId == null || !canSync) {
      return 0;
    }
    if (_inFlightSnapshotPull != null &&
        _inFlightSnapshotPullUserId == userId) {
      return _inFlightSnapshotPull!;
    }
    if (_isPullingSnapshots && _inFlightSnapshotPullUserId == userId) {
      return 0;
    }

    final future = _pullRemoteSnapshotsInternal(reason: reason, userId: userId);
    _inFlightSnapshotPull = future;
    _inFlightSnapshotPullUserId = userId;
    try {
      return await future;
    } finally {
      if (identical(_inFlightSnapshotPull, future)) {
        _inFlightSnapshotPull = null;
        _inFlightSnapshotPullUserId = null;
      }
    }
  }

  Future<CorePullFailure?> _pullRemoteCoreDataInternal({
    required String reason,
    required String userId,
    required bool allowAccountSwitch,
    required bool allowSafeAccountSwitch,
    required SyncPreview? preview,
  }) async {
    _isPullingCoreData = true;
    var failure = CorePullFailure.local;
    try {
      final db = AppDatabase.instance;
      if (preview != null) {
        await db.transaction(() async {
          if (await readLocalSyncPlan(db) != preview.local) {
            throw CorePullFailure.changed;
          }
          if (!canSync || AuthService.currentUser?.id != userId) {
            throw CorePullFailure.session;
          }
          if (preview.adopt) await db.assignLocalDataOwner(userId);
        });
      }
      final owner = await db.localDataOwner();
      if (preview != null &&
          owner != (preview.adopt ? userId : preview.local.owner)) {
        return CorePullFailure.changed;
      }
      if (!allowAccountSwitch &&
          !allowSafeAccountSwitch &&
          owner != userId &&
          await AppDatabase.instance.hasLocalCoreData()) {
        debugPrint(
          '[core-pull] blocked: local data belongs to another or unknown account',
        );
        return CorePullFailure.owner;
      }
      if (await AppDatabase.instance.hasPendingSyncChanges() ||
          (await db.fetchPendingAssetClosures()).isNotEmpty) {
        if (preview != null && preview.local.outgoing.total == 0) {
          return CorePullFailure.changed;
        }
        if (owner != userId) {
          return owner == null
              ? CorePullFailure.owner
              : CorePullFailure.previous;
        }
        if (!await syncNow(
          reason: '${reason}_before_pull',
          expectedUserId: userId,
          requireAcknowledgement: true,
        )) {
          debugPrint('[core-pull] blocked: local changes need synchronization');
          return CorePullFailure.pending;
        }
      }
      final assetLifecycleRevision = _assetLifecycleRevision;
      debugPrint('[core-pull] start reason=$reason');
      failure = CorePullFailure.download;
      final payload = await _downloadCore(
        userId,
        requireOwner: preview != null,
      );
      if (preview != null) {
        failure = CorePullFailure.payload;
        remoteCounts(payload);
      }

      debugPrint(
        '[core-pull] payload counts reason=$reason '
        'assets=${_payloadCount(payload['assets'])} '
        'holdings=${_payloadCount(payload['holdings'])} '
        'cash_accounts=${_payloadCount(payload['cash_accounts'])} '
        'transaction_events=${_payloadCount(payload['transaction_events'])} '
        'transaction_lines=${_payloadCount(payload['transaction_lines'])}',
      );
      if (AuthService.currentUser?.id != userId) {
        debugPrint('[core-pull] ignored stale response reason=$reason');
        return CorePullFailure.session;
      }
      await AppDatabase.instance.replaceLocalSyncData(
        payload,
        requireCleanLocal: true,
        ownerId: userId,
        enforceOwnerMatch: true,
        expectedOwnerId: owner,
        expectedOwnerlessReviewBackup: preview?.local.ownerlessBackup,
        requireOwnerlessMatch: allowSafeAccountSwitch && !allowAccountSwitch,
        onStage: (stage) {
          failure = switch (stage) {
            CoreApplyStage.owner => CorePullFailure.owner,
            CoreApplyStage.pending => CorePullFailure.pending,
            CoreApplyStage.changed => CorePullFailure.changed,
            CoreApplyStage.check => CorePullFailure.local,
            CoreApplyStage.write => CorePullFailure.write,
            CoreApplyStage.snapshots => CorePullFailure.snapshots,
            CoreApplyStage.holdings => CorePullFailure.holdings,
            CoreApplyStage.cash => CorePullFailure.cash,
            CoreApplyStage.commit => CorePullFailure.commit,
          };
        },
        canApply: () {
          final valid =
              AuthService.currentUser?.id == userId &&
              assetLifecycleRevision == _assetLifecycleRevision;
          if (!valid) failure = CorePullFailure.changed;
          return valid;
        },
      );
      await _recordConfirmation(userId);
      debugPrint('[core-pull] success reason=$reason');
      return null;
    } on CorePullFailure catch (error) {
      return error;
    } catch (error, stackTrace) {
      final cause = error is DriftRemoteException ? error.remoteCause : error;
      final diagnostic = switch (cause) {
        SqliteException e => 'sqlite=${e.extendedResultCode}',
        FunctionException e => 'http=${e.status}',
        _ => 'type=${cause.runtimeType}',
      };
      if (error is FunctionException && error.status == 401) {
        failure = CorePullFailure.session;
      }
      if (error is FormatException && failure == CorePullFailure.download) {
        failure = CorePullFailure.payload;
      }
      debugPrint(
        '[core-pull] failed reason=$reason code=${failure.code} $diagnostic',
      );
      debugPrintStack(stackTrace: stackTrace);
      return failure;
    } finally {
      _isPullingCoreData = false;
      statusRevision.value++;
    }
  }

  Future<bool> _refreshFromServerInternal({required String reason}) async {
    final userId = AuthService.currentUser?.id;
    final corePulled = await pullRemoteCoreData(reason: '${reason}_core');
    if (!corePulled) {
      return false;
    }

    final snapshots = await pullRemoteSnapshots(reason: '${reason}_snapshots');
    if (snapshots >= 0 &&
        userId != null &&
        AuthService.currentUser?.id == userId) {
      try {
        await SharedPreferencesAsync().setInt(
          'last_full_pull_$userId',
          DateTime.now().millisecondsSinceEpoch,
        );
      } catch (_) {
        // Preference storage is optional. The pull itself succeeded.
      }
    }
    return true;
  }

  bool _isSupportedCorePayload(Map<String, dynamic> payload) {
    return payload['payload_version'] == 4 &&
        payload['schema_mode'] == 'ledger_only_delta';
  }

  int _payloadCount(Object? value) {
    return value is List ? value.length : 0;
  }

  Future<int> _pullRemoteSnapshotsInternal({
    required String reason,
    required String userId,
  }) async {
    _isPullingSnapshots = true;
    try {
      debugPrint('[snapshot-pull] start reason=$reason');
      final db = AppDatabase.instance;
      bool sameUser() => AuthService.currentUser?.id == userId;
      if (await db.localDataOwner() != userId || !sameUser()) return -1;

      Future<Map<String, dynamic>> request(Map<String, Object?> body) async {
        if (!sameUser()) throw StateError('Snapshot owner changed');
        final response = await AuthService.client.functions.invoke(
          'get-portfolio-snapshots',
          body: body,
        );
        final data = response.data;
        if (response.status != 200 ||
            data is! Map ||
            data['ok'] != true ||
            data['user_id'] != userId ||
            !sameUser()) {
          throw StateError('Invalid snapshot response');
        }
        return Map<String, dynamic>.from(data);
      }

      List<Map<String, dynamic>> rows(Map<String, dynamic> payload) =>
          (payload['snapshots'] as List).cast<Map<String, dynamic>>();

      final manifest = await request({'mode': 'manifest'});
      if (!manifest.containsKey('revisions')) {
        // Servers predating revision tracking return the full snapshot payload.
        return await db.importRemotePortfolioSnapshots(
          rows(manifest),
          ownerId: userId,
          canApply: sameUser,
        );
      }
      final revisions = Map<String, String>.from(manifest['revisions'] as Map);
      final local = await db.snapshotRevisions();
      final changed = revisions.keys
          .where((date) => revisions[date] != local[date])
          .toList();
      final removed = local.keys
          .where((date) => !revisions.containsKey(date))
          .toList();
      var imported = 0;
      for (var start = 0; start < changed.length; start += 20) {
        final dates = changed.skip(start).take(20).toList();
        final snapshots = rows(
          await request({'mode': 'dates', 'dates': dates}),
        );
        if (snapshots.any(
          (row) =>
              !dates.contains(row['snapshot_date']) ||
              row['sync_revision'] is! String,
        )) {
          throw StateError('Invalid snapshot batch');
        }
        imported += await db.importRemotePortfolioSnapshots(
          snapshots,
          ownerId: userId,
          canApply: sameUser,
        );
      }
      await db.importRemotePortfolioSnapshots(
        [],
        removedDates: removed,
        ownerId: userId,
        canApply: sameUser,
      );
      return imported;
    } catch (error, stackTrace) {
      debugPrint(
        '[snapshot-pull] failed reason=$reason type=${error.runtimeType}',
      );
      debugPrintStack(stackTrace: stackTrace);
      return -1;
    } finally {
      _isPullingSnapshots = false;
    }
  }

  void pullRemoteSnapshotsInBackground({String reason = 'background'}) {
    unawaited(pullRemoteSnapshots(reason: reason));
  }

  Future<Map<String, Object?>> _buildPayload() async {
    return AppDatabase.instance.buildDirtySyncPayload();
  }

  bool _isPayloadEmpty(Map<String, Object?> payload) {
    for (final entry in payload.entries) {
      final value = entry.value;
      if (value is List && value.isNotEmpty) {
        return false;
      }
    }
    return true;
  }
}
