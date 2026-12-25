class RouterDevice {
  final String name;
  final String ip;
  final String mac;
  final String band;
  final String? connectedFor;
  final bool online;

  const RouterDevice({
    required this.name,
    required this.ip,
    required this.mac,
    required this.band,
    this.connectedFor,
    this.online = true,
  });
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
