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

  static Future<List<String>> candidates() async {
    final List<String> subnets = await LocalNet.privateSubnets();
    final List<String> out = <String>[];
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

  static Future<bool> answers(String ip) async {
    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
      final HttpClientRequest req = await client
          .getUrl(Uri.parse('http://$ip/'))
          .timeout(const Duration(seconds: 3));
      final HttpClientResponse res = await req.close().timeout(const Duration(seconds: 3));
      await res.drain<void>().timeout(const Duration(seconds: 3));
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
    lastTried = list;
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
