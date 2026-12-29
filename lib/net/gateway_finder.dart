import 'dart:async';
import 'dart:io';

import '../zte/zte_client.dart';
import 'local_net.dart';

/// بيدوّر على عنوان الراوتر في الشبكة اللي الموبايل عليها.
///
/// الترتيب:
/// ١) عنوان البوابة الحقيقي من نظام أندرويد (بوابة الواي فاي).
/// ٢) آخر عنوان اشتغل قبل كده.
/// ٣) قايمة العناوين المعروفة، بالترتيب اللي طلبه أحمد.
/// ٤) عناوين مبنية من شبكة الموبايل نفسها.
/// وأول عنوان بيرد هو الراوتر؛ الدخول هو اللي بيأكد بعدها.
class GatewayFinder {
  /// العناوين المعروفة، بالترتيب المتفق عليه.
  static const List<String> knownOrder = <String>[
    '192.168.1.1',
    '192.168.100.1',
    '192.168.0.1',
    '192.168.1.254',
    '192.168.8.1',
  ];

  /// البورتات اللي بنجربها على كل عنوان بالترتيب.
  static const List<int> ports = <int>[80, 443, 8080];

  static const List<String> lastOctets = <String>['1', '254', '100'];

  /// آخر عناوين اتجربت، عشان الشاشة تقول إيه اللي حصل.
  static List<String> lastTried = <String>[];

  /// نص آخر خطأ لكل عنوان، عشان نعرف السبب مش بس «مفيش رد».
  static Map<String, String> lastErrors = <String, String>{};

  /// آخر منفذ رد لكل عنوان (80 أو 443 أو 8080).
  static Map<String, int> lastPort = <String, int>{};

  /// الـscheme اللي رد بيها كل عنوان (http أو https).
  static Map<String, String> lastScheme = <String, String>{};

  /// عنوان الواي فاي اللي رجع من النظام، لو موجود.
  static String? lastDeviceGateway;

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration readTimeout = Duration(seconds: 20);
  static const int attempts = 2;

  static Future<List<String>> candidates({String? preferred, String? device}) async {
    final List<String> out = <String>[];
    if (device != null && device.isNotEmpty) out.add(device);
    if (preferred != null && preferred.isNotEmpty && !out.contains(preferred)) {
      out.add(preferred);
    }
    for (final String ip in knownOrder) {
      if (!out.contains(ip)) out.add(ip);
    }
    final List<String> subnets = await LocalNet.privateSubnets();
    for (final String s in subnets) {
      for (final String l in lastOctets) {
        final String ip = '$s.$l';
        if (!out.contains(ip)) out.add(ip);
      }
    }
    return out;
  }

  static String schemeFor(int port) => port == 443 ? 'https' : 'http';

  /// محاولة واحدة على منفذ واحد، وبترجع نص الخطأ لو فشلت.
  static Future<String> _attemptPort(String ip, int port) async {
    final String scheme = schemeFor(port);
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = connectTimeout;
      // شهادة الراوتر المحلية (self-signed) مقبولة للعناوين الخاصة بس.
      client.badCertificateCallback = (X509Certificate cert, String host, int p) =>
          ZteClient.isPrivateIpv4(host);
      final HttpClientRequest req =
          await client.getUrl(Uri.parse('$scheme://$ip:$port/')).timeout(connectTimeout);
      // من غير متابعة تحويل: أي رد من الراوتر (حتى 302) معناه إنه موجود.
      req.followRedirects = false;
      final HttpClientResponse res = await req.close().timeout(readTimeout);
      await res.drain<void>().timeout(readTimeout);
      lastPort[ip] = port;
      lastScheme[ip] = scheme;
      return '';
    } catch (e) {
      return '$scheme:$port · ' + e.toString();
    } finally {
      client?.close(force: true);
    }
  }

  /// بيجرب 80، وبعده 443، وبعده 8080.
  static Future<String> _attempt(String ip) async {
    final List<String> errors = <String>[];
    for (final int port in ports) {
      final String error = await _attemptPort(ip, port);
      if (error.isEmpty) return '';
      errors.add(error);
    }
    return errors.join(' | ');
  }

  /// بيجرب العنوان مرتين قبل ما يعتبره فاشل (الراوتر بطيء في التحميل).
  static Future<bool> answers(String ip) async {
    String last = '';
    for (int i = 0; i < attempts; i++) {
      last = await _attempt(ip);
      if (last.isEmpty) {
        lastErrors.remove(ip);
        return true;
      }
    }
    lastErrors[ip] = last;
    return false;
  }

  /// أول عنوان بيرد. بيرجع null لو مفيش حاجة ردت.
  static Future<String?> find({String? preferred, String? device}) async {
    lastErrors = <String, String>{};
    lastPort = <String, int>{};
    lastScheme = <String, String>{};
    lastDeviceGateway = device;
    final List<String> list = await candidates(preferred: preferred, device: device);
    lastTried = list;
    if (list.isEmpty) return null;

    // عنوان الواي فاي هو أول واحد بيتجرب، وبعده آخر عنوان شغال، وبعدهم الباقي.
    final List<String> first = <String>[];
    if (device != null && device.isNotEmpty) first.add(device);
    if (preferred != null && preferred.isNotEmpty && !first.contains(preferred)) {
      first.add(preferred);
    }
    for (final String ip in first) {
      if (await answers(ip)) return ip;
    }
    final List<String> rest = list.where((String ip) => !first.contains(ip)).toList();
    if (rest.isEmpty) return null;
    final List<Future<String?>> jobs = rest.map((String ip) async {
      final bool ok = await answers(ip);
      return ok ? ip : null;
    }).toList();
    final List<String?> results = await Future.wait(jobs);
    for (final String? r in results) {
      if (r != null) return r;
    }
    return null;
  }
}
