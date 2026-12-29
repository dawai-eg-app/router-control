import 'dart:io';

/// شبكة الموبايل الحالية من غير أي صلاحيات: بنقرا عناوين الواجهات بس.
class LocalNet {
  /// بادئات الشبكات الخاصة اللي الموبايل متصل بيها (زي 192.168.1).
  static Future<List<String>> privateSubnets() async {
    final List<String> out = <String>[];
    try {
      final List<NetworkInterface> ifs = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final NetworkInterface i in ifs) {
        for (final InternetAddress a in i.addresses) {
          final List<int> o = a.rawAddress;
          if (o.length != 4) continue;
          final bool priv = o[0] == 10 ||
              (o[0] == 192 && o[1] == 168) ||
              (o[0] == 172 && o[1] >= 16 && o[1] <= 31);
          if (!priv) continue;
          final String s = '${o[0]}.${o[1]}.${o[2]}';
          if (!out.contains(s)) out.add(s);
        }
      }
    } catch (_) {}
    return out;
  }

  /// عناوين الموبايل نفسه على الشبكات الخاصة (عشان نعلم «ده جهازك»).
  static Future<List<String>> ownAddresses() async {
    final List<String> out = <String>[];
    try {
      final List<NetworkInterface> ifs = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      for (final NetworkInterface i in ifs) {
        for (final InternetAddress a in i.addresses) {
          final List<int> o = a.rawAddress;
          if (o.length != 4) continue;
          final bool priv = o[0] == 10 ||
              (o[0] == 192 && o[1] == 168) ||
              (o[0] == 172 && o[1] >= 16 && o[1] <= 31);
          if (priv && !out.contains(a.address)) out.add(a.address);
        }
      }
    } catch (_) {}
    return out;
  }

  /// أول تلاتة أرقام من العنوان: هوية الشبكة اللي بنقارن بيها.
  static String subnetOf(String ip) {
    final List<String> p = ip.split('.');
    if (p.length != 4) return '';
    return '${p[0]}.${p[1]}.${p[2]}';
  }
}
