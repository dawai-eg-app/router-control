/// تنقية أي رد من الراوتر قبل عرضه أو تصويره:
/// بتشيل الماك والسيريال والأسماء والباسوردات والتوكنات.
class Scrubber {
  static final RegExp _mac = RegExp(r'\b([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}\b');
  static final RegExp _ip = RegExp(r'\b(?:\d{1,3}\.){3}\d{1,3}\b');
  static final RegExp _serial = RegExp(r'\b[A-Z]{3}[0-9A-Z]{6,}\b');
  static final RegExp _hex = RegExp(r'\b[0-9A-Fa-f]{24,}\b');
  static final RegExp _tagged = RegExp(r'<([A-Za-z0-9_.\-]+)>([^<]*)</\1>');

  static const Set<String> secretKeys = <String>{
    'password', 'passwd', 'pwd', 'psk', 'wpakey', 'wlanpassword', 'presharedkey',
    'key', 'secret', 'token', 'sessiontoken', 'logintoken', 'authkey',
  };

  static const Set<String> identityKeys = <String>{
    'ssid', 'essid', 'hostname', 'hostname1', 'macaddress', 'mac', 'devmac',
    'serialnumber', 'serial', 'imei', 'imsi', 'username', 'devicename', 'nickname',
  };

  static String scrub(String input) {
    var out = input.replaceAllMapped(_tagged, (Match m) {
      final String name = m.group(1)!.toLowerCase();
      final String value = m.group(2) ?? '';
      if (value.trim().isEmpty) return m.group(0)!;
      if (secretKeys.contains(name)) return '<${m.group(1)}>***</${m.group(1)}>';
      if (identityKeys.contains(name)) return '<${m.group(1)}>${_mask(value.trim())}</${m.group(1)}>';
      return m.group(0)!;
    });
    out = out.replaceAllMapped(_mac, (_) => 'XX:XX:XX:XX:XX:XX');
    out = out.replaceAllMapped(_ip, (Match m) {
      final List<String> parts = m.group(0)!.split('.');
      return '${parts[0]}.${parts[1]}.${parts[2]}.xx';
    });
    out = out.replaceAllMapped(_serial, (_) => 'SERIAL');
    out = out.replaceAllMapped(_hex, (_) => 'TOKEN');
    return out;
  }

  static String _mask(String value) {
    if (value.length <= 2) return '**';
    return '${value.substring(0, 1)}***${value.substring(value.length - 1)}';
  }
}
