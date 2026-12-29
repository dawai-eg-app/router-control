import 'dart:async';
import 'dart:io';

import 'local_net.dart';

/// بيدوّر على عنوان الراوتر في الشبكة اللي الموبايل عليها.
///
/// مفيش صلاحيات ومفيش إعدادات: بنجرب عناوين البوابة الشائعة في نفس الشبكة،
/// وبنعتبر أي عنوان بيرد بـHTTP هو الراوتر. العنوان اللي بيلاقيه بيتأكد بعدها
/// من الدخول نفسه.
class GatewayFinder {
  static const List<String> lastOctets = <String>['1', '254', '100'];

  static Future<List<String>> candidates() async {
    final List<String> subnets = await LocalNet.privateSubnets();
    final List<String> out = <String>[];
    for (final String s in subnets) {
      for (final String l in lastOctets) {
        final String ip = '$s.$l';
        if (!out.contains(ip)) out.add(ip);
      }
    }
    return out;
  }

  static Future<bool> answers(String ip) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 2);
      final HttpClientRequest req = await client
          .getUrl(Uri.parse('http://$ip/'))
          .timeout(const Duration(seconds: 2));
      final HttpClientResponse res = await req.close().timeout(const Duration(seconds: 2));
      await res.drain<void>().timeout(const Duration(seconds: 2));
      return true;
    } catch (_) {
      return false;
    } finally {
      client?.close(force: true);
    }
  }

  /// أول عنوان بيرد. بيرجع null لو مفيش حاجة ردت.
  static Future<String?> find() async {
    final List<String> list = await candidates();
    if (list.isEmpty) return null;
    final List<Future<String?>> jobs = list.map((String ip) async {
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
