import 'dart:async';
import 'dart:io';

import 'local_net.dart';

/// بيدوّر على عنوان الراوتر في الشبكة اللي الموبايل عليها.
///
/// مفيش صلاحيات ومفيش إعدادات. الطريقة:
/// ١) بنقرا شبكات الموبايل الخاصة ونبني منها عناوين البوابة الشائعة.
/// ٢) وبنضيف دايمًا العناوين الشائعة نفسها، حتى لو قراءة الشبكة رجعت فاضية،
///    عشان أجهزة كتير بتمنع قراءة الواجهات.
/// ٣) وأول عنوان بيرد بـHTTP هو الراوتر. الدخول نفسه هو اللي بيأكد بعدها.
class GatewayFinder {
  static const List<String> lastOctets = <String>['1', '254', '100'];

  /// عناوين البوابة الشائعة على راوترات البيت، بتتجرب دايمًا.
  static const List<String> common = <String>[
    '192.168.1.1',
    '192.168.0.1',
    '192.168.8.1',
    '192.168.100.1',
    '192.168.1.254',
    '10.0.0.1',
  ];

  /// آخر عناوين اتجربت، عشان الشاشة تقول إيه اللي حصل.
  static List<String> lastTried = <String>[];

  /// نص آخر خطأ لكل عنوان، عشان نعرف السبب مش بس «مفيش رد».
  static Map<String, String> lastErrors = <String, String>{};

  static const Duration connectTimeout = Duration(seconds: 15);
  static const Duration readTimeout = Duration(seconds: 20);
  static const int attempts = 2;

  static Future<List<String>> candidates({String? preferred}) async {
    final List<String> subnets = await LocalNet.privateSubnets();
    final List<String> out = <String>[];
    if (preferred != null && preferred.isNotEmpty) out.add(preferred);
    for (final String s in subnets) {
      for (final String l in lastOctets) {
        final String ip = '$s.$l';
        if (!out.contains(ip)) out.add(ip);
      }
    }
    for (final String ip in common) {
      if (!out.contains(ip)) out.add(ip);
    }
    return out;
  }

  /// آخر منفذ رد لكل عنوان (80 أو 8080).
  static Map<String, int> lastPort = <String, int>{};

  /// محاولة واحدة على منفذ واحد، وبترجع نص الخطأ لو فشلت.
  static Future<String> _attemptPort(String ip, int port) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = connectTimeout;
      final HttpClientRequest req =
          await client.getUrl(Uri.parse('http://$ip:$port/')).timeout(connectTimeout);
      // من غير متابعة تحويل: أي رد من الراوتر (حتى 302) معناه إنه موجود.
      req.followRedirects = false;
      final HttpClientResponse res = await req.close().timeout(readTimeout);
      await res.drain<void>().timeout(readTimeout);
      lastPort[ip] = port;
      return '';
    } catch (e) {
      return 'port ' + port.toString() + ': ' + e.toString();
    } finally {
      client?.close(force: true);
    }
  }

  /// بيجرب 80 الأول، وبعده 8080.
  static Future<String> _attempt(String ip) async {
    final String first = await _attemptPort(ip, 80);
    if (first.isEmpty) return '';
    final String second = await _attemptPort(ip, 8080);
    if (second.isEmpty) return '';
    return first;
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
  static Future<String?> find({String? preferred}) async {
    lastErrors = <String, String>{};
    final List<String> list = await candidates(preferred: preferred);
    lastTried = list;
    if (list.isEmpty) return null;

    // آخر عنوان شغال بيتجرب الأول لوحده، وبعد كده الباقي.
    if (preferred != null && preferred.isNotEmpty) {
      if (await answers(preferred)) return preferred;
    }
    final List<String> rest =
        list.where((String ip) => ip != preferred).toList();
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
