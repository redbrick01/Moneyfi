import 'dart:ui' show AppExitResponse;

import 'package:flutter/widgets.dart';

/// Keep the engine alive until Drift has released its SQLite callbacks.
class AppShutdown {
  AppShutdown({required this.stopRequests, required this.closeDatabase});

  final Future<void> Function() stopRequests;
  final Future<void> Function() closeDatabase;
  Future<AppExitResponse>? _pending;

  bool get isClosing => _pending != null;

  Future<AppExitResponse> requestExit() => _pending ??= _shutdown();

  Future<AppExitResponse> _shutdown() async {
    for (final close in [stopRequests, closeDatabase]) {
      try {
        await close();
      } catch (error, stack) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stack,
            context: ErrorDescription('while closing Moneyfy'),
          ),
        );
      }
    }
    return AppExitResponse.exit;
  }
}
