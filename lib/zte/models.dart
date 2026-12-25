class RouterDevice {
  final String name;
  final String ip;
  final String mac;
  final String band;
  final String? connectedFor;
  final bool online;
  final int? rxBytes;
  final int? txBytes;

  const RouterDevice({
    required this.name,
    required this.ip,
    required this.mac,
    required this.band,
    this.connectedFor,
    this.online = true,
    this.rxBytes,
    this.txBytes,
  });

  bool get hasTraffic => rxBytes != null || txBytes != null;
}

String formatBytes(int? bytes) {
  if (bytes == null) return '';
  if (bytes < 1024) return '$bytes بايت';
  final double kb = bytes / 1024;
  if (kb < 1024) return '${kb.toStringAsFixed(1)} كيلو';
  final double mb = kb / 1024;
  if (mb < 1024) return '${mb.toStringAsFixed(1)} ميجا';
  final double gb = mb / 1024;
  return '${gb.toStringAsFixed(2)} جيجا';
}

class WifiNetwork {
  final String ssid;
  final String password;
  final String band;

  const WifiNetwork({required this.ssid, required this.password, required this.band});
}

class KeyValue {
  final String key;
  final String value;
  const KeyValue(this.key, this.value);
}

class ProbeResult {
  final String tag;
  final bool ok;
  final String body;
  const ProbeResult({required this.tag, required this.ok, required this.body});
}
