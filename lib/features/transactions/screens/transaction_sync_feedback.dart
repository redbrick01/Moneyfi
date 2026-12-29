import 'package:flutter/material.dart';
import 'package:moneyfy/components/feedback/app_snackbar.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/features/sync/services/sync_preview.dart';
import 'package:moneyfy/features/sync/services/sync_service.dart';

/// Called only after a local commit. A failed push must never invite a second save.
Future<String?> syncSavedTransaction(String reason) async {
  final sync = SyncService.instance;
  final userId = AuthService.currentUser?.id;
  if (!sync.canSync || userId == null) return null;
  try {
    final confirmed = await sync.syncNow(
      reason: reason,
      expectedUserId: userId,
    );
    if (confirmed || AuthService.currentUser?.id != userId) return null;
    final db = AppDatabase.instance;
    if (await db.localDataOwner() != userId) return null;
    final counts = await readPendingCounts(db);
    if (AuthService.currentUser?.id != userId || counts.total == 0) return null;
    return '기기 저장 완료 · 동기화 대기 ${counts.total}건';
  } catch (_) {
    if (AuthService.currentUser?.id != userId) return null;
    return '기기 저장 완료 · 동기화 확인 필요';
  }
}

void showTransactionSyncNotice(BuildContext context, String message) {
  AppSnackBar.showInfo(context, message, hasFloatingNavInset: true);
}
