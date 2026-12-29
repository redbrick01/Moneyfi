import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Link slow or failed Edge Function calls to the Supabase Logs timeline.
/// Only inspect headers. Reading the body here would consume the SDK's stream.
class SupabaseTraceClient extends http.BaseClient {
  SupabaseTraceClient(
    this._inner, {
    this.slowAfter = const Duration(seconds: 2),
    void Function(String)? log,
  }) : log = log ?? debugPrint;

  final http.Client _inner;
  final Duration slowAfter;
  final void Function(String) log;

  static const _functions = {
    'sync-local-db',
    'get-sync-local-db',
    'get-portfolio-snapshots',
    'get-portfolio-diagnosis',
    'update-holding-prices',
    'get-user-company-news-summaries',
    'get-market-news-summary',
  };
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final path = request.url.pathSegments;
    if (path.length != 3 ||
        path[0] != 'functions' ||
        path[1] != 'v1' ||
        !_functions.contains(path.last)) {
      return _inner.send(request);
    }

    final timer = Stopwatch()..start();
    final http.StreamedResponse response;
    try {
      response = await _inner.send(request);
    } catch (_) {
      log(
        '[supabase] function=${path.last} status=transport_error '
        'elapsed_ms=${timer.elapsedMilliseconds}',
      );
      rethrow;
    }
    timer.stop();
    if (response.statusCode >= 400 || timer.elapsed >= slowAfter) {
      final id = response.headers.entries
          .where((entry) => entry.key.toLowerCase() == 'sb-request-id')
          .firstOrNull
          ?.value;
      log(
        '[supabase] function=${path.last} status=${response.statusCode} '
        'headers_ms=${timer.elapsedMilliseconds}'
        '${id != null && _uuid.hasMatch(id) ? ' sb-request-id=$id' : ''}',
      );
    }
    return response;
  }

  @override
  void close() => _inner.close();
}
