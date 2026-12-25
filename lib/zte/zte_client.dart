import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

import 'models.dart';

class ZteException implements Exception {
  ZteException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// عميل محلي لراوتر ZTE. بيتكلم مع الراوتر على شبكة البيت بس.
class ZteClient {
  ZteClient(this.baseUrl);

  final String baseUrl;
  final http.Client _http = http.Client();
  final Map<String, String> _cookies = {};

  String? _sessionToken;
  bool _loggedIn = false;

  bool get isLoggedIn => _loggedIn;

  static const List<String> accessObjCandidates = <String>[
    'OBJ_ACCESSDEV_ID',
    'OBJ_LOCALNETWORK_STATUS_ACCESSDEV_ID',
  ];

  static const List<String> infoTags = <String>[
    'status_lua.lua',
    'devinfo_lua.lua',
    'device_info_lua.lua',
    'system_info_lua.lua',
  ];

  Map<String, String> get _headers => <String, String>{
        if (_cookies.isNotEmpty)
          'Cookie': _cookies.entries.map((e) => '${e.key}=${e.value}').join('; '),
        'Referer': '$baseUrl/',
        'X-Requested-With': 'XMLHttpRequest',
      };

  void _storeCookies(http.Response r) {
    final raw = r.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    for (final part in raw.split(',')) {
      final kv = part.split(';').first.trim();
      final i = kv.indexOf('=');
      if (i > 0) _cookies[kv.substring(0, i)] = kv.substring(i + 1);
    }
  }

  Future<String> _get(String pathAndQuery) async {
    final r = await _http
        .get(Uri.parse('$baseUrl$pathAndQuery'), headers: _headers)
        .timeout(const Duration(seconds: 12));
    _storeCookies(r);
    return r.body;
  }

  Future<String> _post(String pathAndQuery, Map<String, String> body) async {
    final r = await _http
        .post(
          Uri.parse('$baseUrl$pathAndQuery'),
          headers: <String, String>{
            ..._headers,
            'Content-Type': 'application/x-www-form-urlencoded',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 15));
    _storeCookies(r);
    return r.body;
  }

  Future<void> login({required String username, required String password}) async {
    _cookies.clear();
    _loggedIn = false;

    final String page;
    try {
      page = await _get('/');
    } catch (_) {
      throw ZteException('الراوتر مش بيرد. تأكد إنك على شبكة البيت.');
    }
    _sessionToken = _findSessionToken(page);

    final tokenXml = await _get(
      '/?_type=loginData&_tag=login_token&_=${DateTime.now().millisecondsSinceEpoch}',
    );
    final token = _xmlText(tokenXml);
    if (token.isEmpty) {
      throw ZteException('الراوتر مرجّعش توكن الدخول. جرّب تاني.');
    }

    final hash = sha256.convert(utf8.encode('$password$token')).toString();
    final resp = await _post('/?_type=loginData&_tag=login_entry', <String, String>{
      'action': 'login',
      'Username': username,
      'Password': hash,
      if (_sessionToken != null) '_sessionTOKEN': _sessionToken!,
    });

    if (!_loginSucceeded(resp)) {
      throw ZteException('الباسورد غلط، جرّب تاني.');
    }
    _loggedIn = true;
  }

  bool _loginSucceeded(String body) {
    final t = body.trim();
    if (t.startsWith('{')) {
      try {
        final map = jsonDecode(t);
        if (map is Map) {
          if (map.containsKey('login_need_refresh')) return true;
          final err = map['IF_ERRORSTR'];
          if (err is String) return err.toUpperCase() == 'SUCC';
        }
      } catch (_) {}
    }
    if (t.startsWith('<')) {
      final doc = XmlDocument.parse(t);
      for (final el in doc.findAllElements('IF_ERRORSTR')) {
        if (el.innerText.toUpperCase() == 'SUCC') return true;
      }
      for (final el in doc.findAllElements('login_need_refresh')) {
        return el.innerText.trim() == '0' || el.innerText.trim() == '1';
      }
    }
    return t.contains('SUCC');
  }

  String? _findSessionToken(String html) {
    final patterns = <RegExp>[
      RegExp('''name=["']_sessionTOKEN["']\\s+value=["']([^"']+)["']''', caseSensitive: false),
      RegExp('''_sessionTOKEN\\s*=\\s*["']([^"']+)["']'''),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(html);
      if (m != null) return m.group(1);
    }
    return null;
  }

  String _xmlText(String body) {
    final t = body.trim();
    if (t.startsWith('<')) {
      try {
        return XmlDocument.parse(t).rootElement.innerText.trim();
      } catch (_) {}
    }
    return t;
  }

  Future<String> rawGet(String pathAndQuery) => _get(pathAndQuery);

  /// قراءة صفحة بيانات: خطوة عرض ثم خطوة بيانات.
  Future<String> menuData({
    String? view,
    required String tag,
    String? instId,
    String type = 'menuData',
  }) async {
    if (!_loggedIn) throw ZteException('مش مسجل دخول.');
    if (view != null && view.isNotEmpty) {
      await _get('/?_type=menuView&_tag=$view');
    }
    final q = StringBuffer('/?_type=$type&_tag=$tag');
    if (instId != null && instId.isNotEmpty) q.write('&_InstID=$instId');
    return _get(q.toString());
  }

  Future<List<RouterDevice>> devices() async {
    final wifi = await _devicesFrom('accessdev_ssiddev_lua.lua');
    final lan = await _devicesFrom('accessdev_landevs_lua.lua');
    final seen = <String>{};
    final out = <RouterDevice>[];
    for (final d in <RouterDevice>[...wifi, ...lan]) {
      final key = d.mac.isNotEmpty ? d.mac.toLowerCase() : '${d.ip}|${d.name}';
      if (seen.add(key)) out.add(d);
    }
    return out;
  }

  Future<List<RouterDevice>> _devicesFrom(String tag) async {
    for (final obj in accessObjCandidates) {
      try {
        final body = await menuData(tag: tag, instId: obj);
        final rows = parseInstances(body);
        if (rows.isNotEmpty) {
          return rows.map(_toDevice).toList();
        }
      } catch (_) {}
    }
    return const <RouterDevice>[];
  }

  RouterDevice _toDevice(Map<String, String> m) {
    String pick(List<String> keys) {
      for (final k in keys) {
        for (final e in m.entries) {
          if (e.key.toLowerCase() == k.toLowerCase() && e.value.trim().isNotEmpty) {
            return e.value.trim();
          }
        }
      }
      return '';
    }

    final mac = pick(<String>['MACAddress', 'MacAddress', 'MAC', 'DevMac', 'MacAddr']);
    final name = pick(<String>['HostName', 'Hostname', 'DeviceName', 'Name', 'NickName']);
    final ip = pick(<String>['IPAddress', 'IPAddr', 'IP', 'IpAddress', 'IPv4Address']);
    final essid = pick(<String>['ESSID', 'SSID', 'EssId']);
    final time = pick(<String>['AssociatedTime', 'ConnectTime', 'ActiveTime', 'OnlineTime', 'UpTime']);
    final active = pick(<String>['Active', 'Status', 'Online', 'IsActive']).toLowerCase();
    final online = !(active == '0' || active == 'false' || active == 'no' || active == 'inactive');

    return RouterDevice(
      name: name.isNotEmpty ? name : (mac.isNotEmpty ? mac : 'جهاز من غير اسم'),
      ip: ip,
      mac: mac,
      band: essid,
      connectedFor: time.isEmpty ? null : time,
      online: online,
    );
  }

  Future<List<KeyValue>> lineStats() async {
    const candidates = <String>[
      'dsl_interface_status_lua.lua',
      'dsl_status_lua.lua',
      'wan_dsl_status_lua.lua',
    ];
    for (final tag in candidates) {
      try {
        final body = await menuData(view: 'dslWanStatus', tag: tag);
        final rows = parseInstances(body);
        if (rows.isNotEmpty) {
          return rows.first.entries
              .where((e) => e.value.trim().isNotEmpty)
              .map((e) => KeyValue(e.key, e.value))
              .toList();
        }
      } catch (_) {}
    }
    return const <KeyValue>[];
  }

  Future<List<KeyValue>> deviceInfo() async {
    for (final tag in infoTags) {
      try {
        final body = await menuData(tag: tag);
        final rows = parseInstances(body);
        if (rows.isNotEmpty) {
          return rows.first.entries
              .where((e) => e.value.trim().isNotEmpty)
              .map((e) => KeyValue(e.key, e.value))
              .toList();
        }
      } catch (_) {}
    }
    return const <KeyValue>[];
  }

  Future<ProbeResult> probe(String tag, {String? view, String? instId}) async {
    try {
      final body = await menuData(view: view, tag: tag, instId: instId);
      return ProbeResult(tag: tag, ok: true, body: body);
    } catch (e) {
      return ProbeResult(tag: tag, ok: false, body: e.toString());
    }
  }

  static List<Map<String, String>> parseInstances(String body) {
    final t = body.trim();
    if (!t.startsWith('<')) return const <Map<String, String>>[];
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(t);
    } catch (_) {
      return const <Map<String, String>>[];
    }
    final out = <Map<String, String>>[];
    for (final el in doc.findAllElements('Instance')) {
      final m = <String, String>{};
      for (final child in el.childElements) {
        m[child.name.local] = child.innerText.trim();
      }
      if (m.isNotEmpty) out.add(m);
    }
    return out;
  }
}
