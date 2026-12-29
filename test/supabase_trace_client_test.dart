import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneyfy/features/auth/services/supabase_trace_client.dart';

void main() {
  const id = '01234567-89ab-cdef-0123-456789abcdef';
  final logs = <String>[];
  final sync = Uri.parse(
    'https://example.org/functions/v1/sync-local-db?secret=1',
  );
  setUp(logs.clear);

  test('preserves the response and logs only safe metadata', () async {
    final client = SupabaseTraceClient(
      MockClient((request) async {
        expect(request.body, 'private portfolio');
        return http.Response(
          'private failure',
          502,
          headers: {'SB-Request-ID': id},
        );
      }),
      log: logs.add,
    );
    final result = await client.post(sync, body: 'private portfolio');
    expect(result.body, 'private failure');
    expect(result.statusCode, 502);
    expect(
      logs.single,
      matches(
        RegExp(
          '^\\[supabase\\] function=sync-local-db status=502 headers_ms=\\d+ sb-request-id=$id\$',
        ),
      ),
    );
  });

  test('suppresses fast success, auth and arbitrary URL segments', () async {
    final client = SupabaseTraceClient(
      MockClient(
        (request) async => http.Response('', request.url == sync ? 200 : 403),
      ),
      log: logs.add,
    );
    await client.get(sync);
    await client.get(sync.resolve('/auth/v1/token'));
    await client.get(sync.resolve('/functions/v1/private'));
    expect(logs, isEmpty);
  });

  test('slow diagnosis is logged without a malformed ID', () async {
    final client = SupabaseTraceClient(
      MockClient(
        (request) async =>
            http.Response('', 200, headers: {'sb-request-id': 'secret'}),
      ),
      slowAfter: Duration.zero,
      log: logs.add,
    );
    await client.get(sync.resolve('get-portfolio-diagnosis'));
    expect(logs.single, contains('get-portfolio-diagnosis status=200'));
    expect(logs.single, isNot(contains('secret')));
  });

  test(
    'transport failure is rethrown without logging exception contents',
    () async {
      final error = http.ClientException('secret', sync);
      final client = SupabaseTraceClient(
        MockClient((_) async => throw error),
        log: logs.add,
      );
      await expectLater(client.get(sync), throwsA(same(error)));
      expect(logs.single, contains('transport_error'));
      expect(logs.single, isNot(contains('secret')));
    },
  );
}
