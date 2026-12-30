import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:router_control/zte/zte_client.dart';

void main() {
  group('router IPv4 validation', () {
    test('accepts only canonical RFC1918 IPv4 addresses', () {
      expect(ZteClient.normalizeRouterIpv4('10.0.0.1'), '10.0.0.1');
      expect(ZteClient.normalizeRouterIpv4('172.16.0.1'), '172.16.0.1');
      expect(ZteClient.normalizeRouterIpv4('172.31.255.254'), '172.31.255.254');
      expect(ZteClient.normalizeRouterIpv4('192.168.1.1'), '192.168.1.1');
    });

    test('rejects URLs, hostnames, ports, and non-private addresses', () {
      for (final String value in <String>[
        'http://192.168.1.1',
        'https://192.168.1.1',
        '192.168.1.1:8080',
        'router.local',
        '8.8.8.8',
        '172.32.0.1',
        '127.0.0.1',
        '169.254.1.1',
        '0.0.0.0',
        '224.0.0.1',
      ]) {
        expect(() => ZteClient.normalizeRouterIpv4(value), throwsFormatException, reason: value);
      }
    });
  });

  test('refuses router writes before sending any request', () async {
    var requestCount = 0;
    final MockClient transport = MockClient((http.Request request) async {
      requestCount++;
      return http.Response('', 200);
    });
    final ZteClient client = ZteClient(
      '192.168.1.1',
      httpClient: transport,
      minRequestGap: Duration.zero,
    );

    expect(client.writesAllowed, isFalse);
    await expectLater(
      client.menuWrite(tag: 'any', params: <String, String>{'IF_ACTION': 'Add'}),
      throwsA(isA<ZteException>()),
    );
    expect(requestCount, 0);
    expect(SecurityDiagnostics.events.last, contains('الكتابة مقفولة'));
    client.close();
  });

  test('rejects a redirect without following it', () async {
    final List<http.Request> requests = <http.Request>[];
    final MockClient transport = MockClient((http.Request request) async {
      requests.add(request);
      final String tag = request.url.queryParameters['_tag'] ?? '';
      if (request.url.path == '/' && tag.isEmpty) return http.Response('<root/>', 200);
      if (tag == 'login_token') return http.Response('<root>one-time-token</root>', 200);
      if (tag == 'login_entry') {
        return http.Response(
          '{"data":{"login_need_refresh":true,"sess_token":"tok-123456"}}',
          200,
        );
      }
      if (tag.startsWith('login_rsa') || tag == 'login_pubkey') return http.Response('<root>no</root>', 200);
      return http.Response('', 302, headers: <String, String>{'location': 'http://8.8.8.8/'});
    });
    final ZteClient client = ZteClient(
      '192.168.1.1',
      httpClient: transport,
      minRequestGap: Duration.zero,
    );

    await client.login(username: 'admin', password: 'test-password');
    final result = await client.probe('status_lua.lua');

    expect(result.ok, isFalse);
    expect(result.body, contains('رفض التحويل'));
    expect(requests.last.followRedirects, isFalse);
    expect(requests.length, greaterThanOrEqualTo(4));
    expect(requests.length, lessThanOrEqualTo(15));
    expect(requests.every((http.Request request) => request.url.host == '192.168.1.1'), isTrue);
    expect(SecurityDiagnostics.events.last, contains('تحويل HTTP'));
    client.close();
  });
}
