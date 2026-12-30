import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:xml/xml.dart';

import 'models.dart';

/// النسخة دي بتقرا بس: مفيش أي محاولة دخول، عشان الراوتر بيعمل قفل بعد محاولتين.
const bool kLoginEnabled = false;

class ZteException implements Exception {
  ZteException(
    this.message, {
    this.locked = false,
    this.securityBlocked = false,
    this.authFailure = false,
    this.detail,
  });
  final String message;
  final bool locked;
  final bool securityBlocked;

  /// الراوتر رد فعلًا بس رفض بيانات الدخول. ده مش فشل شبكة.
  final bool authFailure;

  /// نص الاستثناء الأصلي، للعرض في شاشة الخطأ عشان نعرف السبب بدل التخمين.
  final String? detail;

  @override
  String toString() => message;
}

/// Short-lived, in-memory diagnostics. Values supplied by the user are never logged.
class SecurityDiagnostics {
  static final List<String> _events = <String>[];
  static List<String> get events => List<String>.unmodifiable(_events);

  static void recordBlockedAddress() => _record('اترفض عنوان غير محلي قبل الاتصال.');
  static void recordBlockedRedirect() => _record('اترفض تحويل HTTP قبل متابعة الاتصال.');
  static void recordFollowedRedirect(String where) => _record('اتبع تحويل محلي إلى: ' + where);
  static void recordSwitchedToHttps(String host) =>
      _record('اتحوّلت الجلسة كلها لـhttps على ' + host + ':443.');
  static void recordBlockedWrite() => _record('اترفضت محاولة كتابة إعدادات؛ الكتابة مقفولة في هذا الإصدار.');

  static void _record(String message) {
    _events.add('${DateTime.now().toIso8601String()} · $message');
    if (_events.length > 30) _events.removeAt(0);
  }
}

/// عميل محلي لراوتر ZTE على شبكة البيت.
///
/// قواعد الأمان المتفق عليها في المراجعة:
/// - قراءة فقط في النسخة دي. مفيش أي طلب بيكتب إعدادات.
/// - الطلبات بفاصل زمني ثابت، ومفيش إعادة محاولة تلقائية.
/// - طريقة الدخول بتتقرأ من الراوتر، ومش بنفترضها. لو الراوتر بيعلن طريقة
///   مش مدعومة (RSA)، بنوقف ونقول للمستخدم، مش بنخمّن.
/// - مفيش تخزين نصي لأي باسورد أو توكن، ومفيش لوج بيكتبهم.
/// - محلل XML بيرفض أي مستند فيه DTD أو ENTITY (حماية من XXE).
class ZteClient {
  factory ZteClient(
    String routerIpv4, {
    http.Client? httpClient,
    String scheme = 'http',
    Duration minRequestGap = const Duration(milliseconds: 1200),
  }) {
    final String host = normalizeRouterIpv4(routerIpv4);
    final String s = scheme == 'https' ? 'https' : 'http';
    return ZteClient._(host, s, httpClient ?? ZteClient.defaultClient(), minRequestGap);
  }

  ZteClient._(this._host, this._scheme, this._http, this._minGap);

  final String _host;
  String _scheme;
  String get baseUrl => '$_scheme://$_host';

  /// الأصل اللي الطلبات بتتبعت له فعلًا (سكيم + بورت)، للعرض في التشخيص.
  String get origin => '$_scheme://$_host:${_scheme == 'https' ? 443 : 80}';
  final http.Client _http;
  final Duration _minGap;
  final Map<String, String> _cookies = {};

  String? _sessionToken;
  bool _loggedIn = false;
  bool _closed = false;
  int _loginFailures = 0;
  DateTime _lastRequest = DateTime.fromMillisecondsSinceEpoch(0);

  /// إصدار السوفتوير كما قرأه التطبيق من الراوتر، لو متاح.
  String? firmwareVersion;

  /// موديل الراوتر كما قرأه التطبيق من الراوتر، لو متاح.
  String? model;

  /// آخر تبادل مع الراوتر (كود الرد والعنوان) للعرض في «تفاصيل تقنية».
  String? lastExchange;

  /// خطوات الدخول كما حصلت فعلًا، للعرض في «تفاصيل تقنية».
  List<String> loginTrace = <String>[];

  /// بيانات الدخول في الذاكرة بس (مش بتتكتب في أي مكان)، عشان إعادة دخول صامتة
  /// لو الراوتر قال SessionTimeout.
  String? _usernameMemo;
  String? _passwordMemo;
  DateTime _lastRelogin = DateTime.fromMillisecondsSinceEpoch(0);

  /// أي كتابة مسموحة بس لو الإصدار معروف ومطابق تمامًا، وفي النسخة دي
  /// مفيش أي كتابة أصلاً.
  bool get writesAllowed => false;

  bool get isLoggedIn => _loggedIn;
  bool get isClosed => _closed;
  bool get lockout => _loginFailures >= 2;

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

  static String normalizeRouterIpv4(String raw) {
    final String input = raw.trim();
    final InternetAddress? address = InternetAddress.tryParse(input);
    if (address == null || address.type != InternetAddressType.IPv4 || address.address != input) {
      throw const FormatException('A canonical IPv4 address is required.');
    }
    final List<int> octets = address.rawAddress;
    final bool privateRange = octets[0] == 10 ||
        (octets[0] == 172 && octets[1] >= 16 && octets[1] <= 31) ||
        (octets[0] == 192 && octets[1] == 168);
    if (!privateRange) {
      throw const FormatException('Only RFC1918 IPv4 addresses are allowed.');
    }
    return address.address;
  }

  /// هل العنوان IPv4 خاص (RFC1918)؟
  static bool isPrivateIpv4(String host) {
    final InternetAddress? a = InternetAddress.tryParse(host);
    if (a == null || a.type != InternetAddressType.IPv4) return false;
    final List<int> o = a.rawAddress;
    if (o.length != 4) return false;
    return o[0] == 10 ||
        (o[0] == 192 && o[1] == 168) ||
        (o[0] == 172 && o[1] >= 16 && o[1] <= 31);
  }

  /// عميل افتراضي بيقبل شهادة الراوتر المحلية (self-signed) للعناوين الخاصة بس.
  /// أي عنوان عام بيفضل مرفوض زي أي تطبيق تاني.
  static http.Client defaultClient() {
    final HttpClient inner = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    inner.badCertificateCallback = (X509Certificate cert, String host, int port) =>
        isPrivateIpv4(host);
    return IOClient(inner);
  }

  bool _isAllowedUri(Uri uri) {
    try {
      final bool schemeOk = uri.scheme == _scheme &&
          ((_scheme == 'http' && uri.port == 80) || (_scheme == 'https' && uri.port == 443));
      return schemeOk &&
          uri.host == _host &&
          uri.userInfo.isEmpty &&
          normalizeRouterIpv4(uri.host) == _host;
    } on FormatException {
      return false;
    }
  }

  Uri _requestUri(String pathAndQuery) {
    try {
      final Uri uri = Uri.parse('$baseUrl$pathAndQuery');
      if (_isAllowedUri(uri)) return uri;
    } on FormatException {
      // Malformed request paths are rejected and never sent.
    }
    SecurityDiagnostics.recordBlockedAddress();
    throw ZteException('اترفض الطلب: الاتصال مسموح بعنوان IPv4 خاص فقط.', securityBlocked: true);
  }

  Map<String, String> get _headers => <String, String>{
        if (_cookies.isNotEmpty)
          'Cookie': _cookies.entries.map((MapEntry<String, String> e) => '${e.key}=${e.value}').join('; '),
        'Referer': '$baseUrl/',
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': 'text/xml, application/xml, text/html, */*',
        if (_sessionToken != null && _sessionToken!.isNotEmpty)
          '_sessionTOKEN': _sessionToken!,
      };

  Future<void> _throttle() async {
    final Duration since = DateTime.now().difference(_lastRequest);
    if (since < _minGap) {
      await Future<void>.delayed(_minGap - since);
    }
    _lastRequest = DateTime.now();
  }

  void _storeCookies(http.Response r) {
    final String? raw = r.headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    if (!cookieLog.contains(raw) && cookieLog.length < 6) {
      cookieLog.add(_snippet(raw));
    }
    _parseCookies(raw);
  }

  /// كوكيز الراوتر: ممكن تيجي كذا واحدة في نفس الهيدر، وفيه فاصلة جوه Expires.
  void _parseCookies(String raw) {
    final List<String> parts = raw.split(RegExp(r',\s*(?=[A-Za-z0-9_\-]+=)'));
    for (final String part in parts) {
      final String first = part.split(';').first.trim();
      final int i = first.indexOf('=');
      if (i <= 0) continue;
      final String name = first.substring(0, i).trim();
      final String value = first.substring(i + 1).trim();
      if (name.isEmpty) continue;
      final String low = name.toLowerCase();
      if (low == 'expires' || low == 'path' || low == 'domain' || low == 'max-age') continue;
      _cookies[name] = value;
    }
  }

  /// بيرسل الطلب مرة واحدة، وبيصنّف أي فشل في الشبكة برسالة مفهومة.
  Future<http.StreamedResponse> _sendOnce(http.Request request, Duration timeout) async {
    final String where = request.url.toString();
    try {
      return await _http.send(request).timeout(timeout);
    } on TimeoutException {
      throw ZteException('انتهت مهلة الاتصال بالراوتر.', detail: 'timeout · ' + where);
    } on HandshakeException catch (e) {
      throw ZteException('الراوتر قدّم شهادة TLS مرفوضة.', detail: 'tls · ' + e.toString() + ' · ' + where);
    } on SocketException catch (e) {
      throw ZteException('اتصال مرفوض أو الشبكة مش موصولة.', detail: 'socket · ' + e.toString() + ' · ' + where);
    } on HttpException catch (e) {
      throw ZteException('خطأ HTTP أثناء الاتصال.', detail: 'http · ' + e.toString() + ' · ' + where);
    }
  }

  Future<http.Response> _send(
    http.Request request,
    Duration timeout, {
    int depth = 0,
    bool followLocal = false,
  }) async {
    final bool targetOk = followLocal
        ? (isPrivateIpv4(request.url.host) &&
            request.url.userInfo.isEmpty &&
            ((request.url.scheme == 'http' && request.url.port == 80) ||
                (request.url.scheme == 'https' && request.url.port == 443)))
        : _isAllowedUri(request.url);
    if (!targetOk) {
      SecurityDiagnostics.recordBlockedAddress();
      throw ZteException('اترفض الطلب: الاتصال مسموح بعنوان IPv4 خاص فقط.', securityBlocked: true);
    }
    request.followRedirects = false;
    await _throttle();
    final http.StreamedResponse streamed = await _sendOnce(request, timeout);

    // الراوتر بيحوّل الصفحة الرئيسية لصفحة الدخول. بنقبل التحويل بس لو رايح
    // لنفس الجهاز ونفس المنفذ وعلى HTTP، وبعدد خطوات محدود.
    if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
      final String? location = streamed.headers['location'];
      _storeCookiesFromHeaders(streamed.headers);
      await streamed.stream.drain<void>();
      if (location == null || location.trim().isEmpty) {
        return http.Response('', streamed.statusCode);
      }
      final Uri next = request.url.resolve(location.trim());
      final bool okTarget = isPrivateIpv4(next.host) &&
          next.userInfo.isEmpty &&
          ((next.scheme == 'http' && next.port == 80) ||
              (next.scheme == 'https' && next.port == 443));
      if (!okTarget || depth >= 3 || request.method != 'GET') {
        SecurityDiagnostics.recordBlockedRedirect();
        final String target = next.scheme + '://' + next.host + ':' + next.port.toString() + next.path;
        final String why = next.scheme != 'http'
            ? 'الراوتر بيحوّل لـhttps، والتطبيق بيكلم HTTP محلي بس.'
            : (next.port != 80 ? 'الراوتر بيحوّل لمنفذ ' + next.port.toString() + ' مش 80.' : 'التحويل اتجاوز الحد المسموح.');
        throw ZteException(
          'الراوتر طلب تحويل لوجهة مش مسموحة؛ التطبيق رفض التحويل.',
          securityBlocked: true,
          detail: why + ' · ' + target,
        );
      }
      if (next.scheme == 'https' && next.port == 443 && _scheme != 'https') {
        // الراوتر بيحوّل لـhttps: بنكمّل الجلسة كلها على https عشان الكوكي ماتضيعش.
        _scheme = 'https';
        SecurityDiagnostics.recordSwitchedToHttps(next.host);
      }
      lastExchange = request.method + ' ' + request.url.toString() + ' → HTTP ' +
          streamed.statusCode.toString() + ' (تحويل إلى ' + next.toString() + ')';
      SecurityDiagnostics.recordFollowedRedirect(
        next.host + ':' + next.port.toString() + next.path,
      );
      final http.Request again = http.Request('GET', next)
        ..headers.addAll(request.headers)
        ..followRedirects = false;
      return _send(again, timeout, depth: depth + 1, followLocal: true);
    }

    final http.Response response = await http.Response.fromStream(streamed);
    _storeCookies(response);
    lastExchange = request.method + ' ' + request.url.toString() + ' → HTTP ' +
        response.statusCode.toString();
    return response;
  }

  void _storeCookiesFromHeaders(Map<String, String> headers) {
    final String? raw = headers['set-cookie'];
    if (raw == null || raw.isEmpty) return;
    for (final String part in raw.split(',')) {
      final String kv = part.split(';').first.trim();
      final int i = kv.indexOf('=');
      if (i > 0) _cookies[kv.substring(0, i)] = kv.substring(i + 1);
    }
  }

  Future<String> _get(String pathAndQuery) async {
    final http.Request request = http.Request('GET', _requestUri(pathAndQuery))
      ..headers.addAll(_headers)
      ..followRedirects = false;
    return (await _send(request, const Duration(seconds: 8))).body;
  }

  Future<String> _post(String pathAndQuery, Map<String, String> body) async {
    final Uri uri = _requestUri(pathAndQuery);
    const Set<String> loginFields = <String>{'action', 'Username', 'Password', '_sessionTOKEN'};
    const Set<String> formLoginFields = <String>{
      'action',
      'Frm_Username',
      'Frm_Password',
      'Frm_Logintoken',
    };
    final bool isFormLogin = uri.path == '/' &&
        uri.queryParameters.isEmpty &&
        ((body['action'] == 'login' &&
                body['Frm_Username']?.isNotEmpty == true &&
                body['Frm_Password']?.isNotEmpty == true &&
                body.keys.every(formLoginFields.contains)) ||
            (body['Action'] == 'Login' &&
                body['Username']?.isNotEmpty == true &&
                body['Password']?.isNotEmpty == true &&
                body.keys.every(<String>{
                  'Action',
                  'Username',
                  'Password',
                  '_sessionTOKEN',
                }.contains)));
    if (isFormLogin) {
      final http.Request formRequest = http.Request('POST', uri)
        ..headers.addAll(_headers)
        ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
        ..bodyFields = body
        ..followRedirects = false;
      return (await _send(formRequest, const Duration(seconds: 15))).body;
    }
    const Set<String> formEntryFields = <String>{
      'action',
      'Frm_Username',
      'Frm_Password',
      'Frm_Logintoken',
      '_sessionTOKEN',
    };
    final bool isLoginOnly = uri.path == '/' &&
        uri.queryParameters['_type'] == 'loginData' &&
        uri.queryParameters['_tag'] == 'login_entry' &&
        body['action'] == 'login' &&
        ((body['Username']?.isNotEmpty == true &&
                body['Password']?.isNotEmpty == true &&
                body.keys.every(loginFields.contains)) ||
            (body['Frm_Username']?.isNotEmpty == true &&
                body['Frm_Password']?.isNotEmpty == true &&
                body.keys.every(formEntryFields.contains)));
    if (!isLoginOnly) {
      SecurityDiagnostics.recordBlockedWrite();
      throw ZteException(
        'طلبات POST لإعدادات الراوتر مقفولة في هذا الإصدار.',
        securityBlocked: true,
      );
    }
    final http.Request request = http.Request('POST', uri)
      ..headers.addAll(_headers)
      ..headers['Content-Type'] = 'application/x-www-form-urlencoded'
      ..bodyFields = body
      ..followRedirects = false;
    return (await _send(request, const Duration(seconds: 15))).body;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _cookies.clear();
    _sessionToken = null;
    _usernameMemo = null;
    _passwordMemo = null;
    _loggedIn = false;
    _http.close();
  }

  /// هل الرد بيقول إن الجلسة انتهت؟
  static bool isSessionTimeout(String body) =>
      body.contains('SessionTimeout') || body.contains('Session Timeout');

  /// قيمة IF_ERRORSTR في رد الراوتر، للعرض في التشخيص.
  static String errorStr(String body) {
    final RegExpMatch? m = RegExp(
      r'<IF_ERRORSTR>\s*(?:<!\[CDATA\[)?\s*([A-Za-z0-9_]+)',
    ).firstMatch(body);
    if (m != null) return m.group(1)!;
    final RegExpMatch? j = RegExp(r'"IF_ERRORSTR"\s*:\s*"([A-Za-z0-9_]+)"').firstMatch(body);
    return j == null ? '' : j.group(1)!;
  }

  /// طلب ajax بهيدرز ZTE وتوكن السيشن، مع إعادة دخول صامتة مرة واحدة.
  Future<http.Response> _ajaxGet(String pathAndQuery) async {
    http.Response res = await _sendAjax(pathAndQuery);
    if (isSessionTimeout(res.body) &&
        _usernameMemo != null &&
        _passwordMemo != null &&
        DateTime.now().difference(_lastRelogin) > const Duration(seconds: 60)) {
      _lastRelogin = DateTime.now();
      try {
        await login(username: _usernameMemo!, password: _passwordMemo!);
        res = await _sendAjax(pathAndQuery);
      } catch (_) {}
    }
    return res;
  }

  Future<http.Response> _sendAjax(String pathAndQuery) async {
    String path = pathAndQuery;
    final String ts = DateTime.now().millisecondsSinceEpoch.toString();
    final String sep = path.contains('?') ? '&' : '?';
    if (_sessionToken != null && _sessionToken!.isNotEmpty && !path.contains('_sessionTOKEN')) {
      path += sep + '_sessionTOKEN=' + _sessionToken!;
    }
    path += (path.contains('?') ? '&' : '?') + '_=' + ts;
    final http.Request request = http.Request('GET', _requestUri(path))
      ..headers.addAll(_headers)
      ..followRedirects = false;
    return _send(request, const Duration(seconds: 8));
  }

  Future<void> login({required String username, required String password}) async {
    if (lockout) {
      throw ZteException(
        'الراوتر قفل المحاولات بعد محاولتين غلط. استنى دقيقة وجرّب تاني.',
        locked: true,
      );
    }
    _cookies.clear();
    _loggedIn = false;

    final String page;
    try {
      page = await _get('/');
    } on ZteException {
      rethrow;
    } catch (e) {
      throw ZteException('الراوتر مش بيرد على العنوان ده.', detail: e.toString());
    }
    _sessionToken = _findSessionToken(page);
    model = _findModel(page) ?? model;

    loginTrace = <String>[];
    loginTrace.add('GET / → ' + (lastExchange ?? 'من غير كود رد'));
    loginTrace.add('الأصل: ' + origin);
    loginTrace.add('توكن السيشن من الصفحة: ' + tokenHint);
    if (page.toLowerCase().contains('captcha') || page.toLowerCase().contains('verifycode')) {
      loginTrace.add('الصفحة فيها كابتشا/كود تحقق.');
    }
    if (page.contains('type="password"')) {
      loginTrace.add('صفحة الدخول فيها خانة باسورد.');
    }
    final String? formToken = _findFormToken(page);
    loginTrace.add('توكن الفورم (Frm_Logintoken): ' + (formToken == null ? 'مفيش' : 'موجود'));
    final List<String> fieldNames = _formFieldNames(page);
    if (fieldNames.isNotEmpty) loginTrace.add('حقول الصفحة: ' + fieldNames.join(', '));
    if (model != null) loginTrace.add('الموديل من الصفحة: ' + model!);

    // طريقة الدخول بتتحدد من الصفحة نفسها: فورم Frm_Logintoken = ZTE القديم،
    // غير كده = واجهة loginData الحديثة. محاولة واحدة بس، عشان الراوتر بيقفل.
    if (formToken != null && _sessionToken == null) {
      await _formLogin(username: username, password: password, formToken: formToken);
      return;
    }

    // بنقرأ الطريقة اللي الراوتر بيعلنها، مش بنفترضها.
    final bool rsaAdvertised = await _routerAdvertisesRsa();
    if (rsaAdvertised) {
      throw ZteException(
        'الراوتر بيستخدم طريقة دخول مشفرة (RSA) مش مدعومة في النسخة دي، '
        'ومش هنخمّن طريقة تانية.',
      );
    }

    final String tokenXml = await _get(
      '/?_type=loginData&_tag=login_token&_=${DateTime.now().millisecondsSinceEpoch}',
    );
    loginTrace.add('رد التوكن: ' + _snippet(tokenXml));
    final String token = _xmlText(tokenXml);
    if (token.isEmpty) {
      throw ZteException(
        'الراوتر مرجّعش توكن الدخول. جرّب تاني بعد شوية.',
        detail: 'توكن الدخول فاضي · ' + (lastExchange ?? ''),
      );
    }

    // الصيغة المتفق عليها لراوترات ZXHN: base64( SHA-256(باسورد + توكن) ).
    final String hash = base64Encode(
      utf8.encode(sha256.convert(utf8.encode('$password$token')).toString()),
    );
    final Map<String, String> fields = <String, String>{
      'action': 'login',
      'Frm_Username': username,
      'Frm_Password': hash,
      'Frm_Logintoken': token,
      if (_sessionToken != null) '_sessionTOKEN': _sessionToken!,
    };
    loginSentBody = fields.entries
        .map((MapEntry<String, String> e) =>
            e.key + '=' + (e.key == 'Frm_Password' ? '***' : e.value))
        .join('&');
    final String resp = await _post('/?_type=loginData&_tag=login_entry', fields);

    loginTrace.add('POST login_entry → ' + (lastExchange ?? 'من غير كود رد'));
    loginTrace.add('جسم الطلب: ' + loginSentBody);
    loginTrace.add('Set-Cookie: ' +
        (cookieLog.isEmpty ? 'مفيش' : cookieLog.join(' | ')));
    if (resp.contains('loginErrMsg')) {
      final RegExpMatch? m =
          RegExp(r'"loginErrMsg"\s*:\s*"([^"]*)"').firstMatch(resp);
      if (m != null) loginTrace.add('رسالة الراوتر: ' + m.group(1)!);
    }
    loginTrace.add('رد الدخول: ' + _snippet(resp));
    final bool modernOk = _loginSucceeded(resp) || await _verifyLoggedIn();
    if (!modernOk) {
      _loginFailures += 1;
      final String routerSay = _xmlText(resp);
      throw ZteException(
        lockout
            ? 'الباسورد غلط. الراوتر قفل المحاولات دلوقتي، استنى دقيقة وجرّب تاني.'
            : 'الباسورد غلط. الراوتر موجود ورد، بس رفض الباسورد.',
        locked: lockout,
        authFailure: true,
        detail: _traceDetail(routerSay.isEmpty ? resp : routerSay),
      );
    }
    _usernameMemo = username;
    _passwordMemo = password;

    // التحقق الحقيقي: بعد الدخول الصفحة الرئيسية مش صفحة دخول.
    bool ok = false;
    String after = '';
    try {
      after = await _get('/');
      ok = !looksLikeLogin(after);
      loginTrace.add('الصفحة بعد الدخول: ' + (ok ? 'مش صفحة دخول' : 'لسه صفحة دخول'));
      loginTrace.add('كوكيز الجلسة: ' + (_cookies.isEmpty ? 'مفيش' : _cookies.keys.join(', ')));
      final String? fresh = _findSessionToken(after);
      if (fresh != null) {
        _sessionToken = fresh;
        loginTrace.add('توكن بعد الدخول: ' + tokenHint);
      }
    } catch (_) {}

    if (!ok) {
      // محاولة تانية بصيغة LuQUID القياسية: POST / بـAction=Login.
      final String token = _sessionToken ?? '';
      final String formHash = base64Encode(
        utf8.encode(sha256.convert(utf8.encode('$password$token')).toString()),
      );
      try {
        final String formResp = await _post('/', <String, String>{
          'Action': 'Login',
          'Username': username,
          'Password': formHash,
          if (token.isNotEmpty) '_sessionTOKEN': token,
        });
        loginTrace.add('POST / Action=Login → ' + (lastExchange ?? ''));
        loginTrace.add('رد Action=Login: ' + _snippet(formResp));
        after = await _get('/');
        ok = !looksLikeLogin(after);
        loginTrace.add('الصفحة بعد Action=Login: ' + (ok ? 'مش صفحة دخول' : 'لسه صفحة دخول'));
      } catch (e) {
        loginTrace.add('POST / Action=Login فشل: ' + _snippet(e.toString()));
      }
    }

    if (!ok) {
      _loggedIn = false;
      _loginFailures += 1;
      throw ZteException(
        'الدخول فشل: الراوتر رجّع صفحة الدخول تاني.',
        authFailure: true,
        detail: _traceDetail(after),
      );
    }

    _loginFailures = 0;
    _loggedIn = true;
  }

  /// الراوتر بيعرض مفتاح عام لو الدخول بتاعه RSA.
  Future<bool> _routerAdvertisesRsa() async {
    for (final String tag in <String>['login_rsa_pub', 'login_rsa', 'login_pubkey']) {
      try {
        final String body = await _get('/?_type=loginData&_tag=$tag&_=${DateTime.now().millisecondsSinceEpoch}');
        final String t = _xmlText(body);
        if (t.length >= 64 && RegExp(r'^[0-9A-Fa-f]+$').hasMatch(t)) return true;
        if (t.contains('BEGIN PUBLIC KEY') || t.contains('MII')) return true;
      } catch (e) {
        if (e is ZteException && e.securityBlocked) rethrow;
      }
    }
    return false;
  }

  bool _loginSucceeded(String body) {
    final String t = body.trim();
    if (t.startsWith('{')) {
      try {
        final dynamic map = jsonDecode(t);
        if (map is Map) {
          if (map.containsKey('login_need_refresh')) return true;
          final dynamic err = map['IF_ERRORSTR'];
          if (err is String) return err.toUpperCase() == 'SUCC';
        }
      } catch (_) {}
    }
    if (t.startsWith('<') && !_hasDoctype(t)) {
      try {
        final XmlDocument doc = XmlDocument.parse(t);
        for (final XmlElement el in doc.findAllElements('IF_ERRORSTR')) {
          if (el.innerText.toUpperCase() == 'SUCC') return true;
        }
        for (final XmlElement el in doc.findAllElements('login_need_refresh')) {
          return el.innerText.trim() == '0' || el.innerText.trim() == '1';
        }
      } catch (_) {}
    }
    return t.contains('SUCC');
  }

  /// بيبعت الدخول بصيغة ZTE القديمة: فورم Frm_* + base64(SHA-256(باسورد+توكن)).
  Future<void> _formLogin({
    required String username,
    required String password,
    required String formToken,
  }) async {
    final String hash = sha256.convert(utf8.encode('$password$formToken')).toString();
    final String encoded = base64Encode(utf8.encode(hash));
    final String resp = await _post('/', <String, String>{
      'action': 'login',
      'Frm_Username': username,
      'Frm_Password': encoded,
      'Frm_Logintoken': formToken,
    });
    loginTrace.add('POST / (فورم Frm_*) → ' + (lastExchange ?? 'من غير كود رد'));
    loginTrace.add('رد الدخول: ' + _snippet(resp));
    final bool ok = _loginSucceeded(resp) || await _verifyLoggedIn();
    if (!ok) {
      _loginFailures += 1;
      throw ZteException(
        lockout
            ? 'الراوتر رفض الدخول وقفل المحاولات. استنى دقيقة وجرّب تاني.'
            : 'الراوتر رفض الباسورد أو طريقة الدخول.',
        locked: lockout,
        authFailure: true,
        detail: _traceDetail(resp),
      );
    }
    _loginFailures = 0;
    _loggedIn = true;
  }

  /// هل الصفحة دي صفحة دخول؟
  static bool looksLikeLogin(String html) =>
      html.contains('type="password"') ||
      html.contains('Frm_Password') ||
      html.contains('_sessionTOKEN');

  /// بعد الدخول بنتأكد بقراءة صفحة محمية، مش بالاعتماد على شكل الرد.
  Future<bool> _verifyLoggedIn() async {
    try {
      final String body = await _get(
        '/?_type=menuData&_tag=devinfo_lua.lua&_=${DateTime.now().millisecondsSinceEpoch}',
      );
      if (isSessionTimeout(body)) return false;
      final String err = errorStr(body);
      if (err.isNotEmpty && err.toUpperCase() != 'SUCC') return false;
      final String t = body.toLowerCase();
      if (t.contains('frm_logintoken') || t.contains('login_entry')) return false;
      if (body.contains('type="password"') || body.contains('Frm_Password')) return false;
      return body.contains('OBJ_') ||
          body.contains('Instance') ||
          body.contains('IF_ERRORSTR>SUCC');
    } catch (_) {
      return false;
    }
  }

  String _snippet(String raw) {
    final String t = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 160 ? t : t.substring(0, 160) + '…';
  }

  String _traceDetail(String routerSay) {
    final List<String> parts = <String>[...loginTrace];
    if (lastExchange != null) parts.add('آخر تبادل: ' + lastExchange!);
    final String say = _snippet(routerSay);
    if (say.isNotEmpty) parts.add('رد الراوتر: ' + say);
    if (model != null) parts.add('الموديل: ' + model!);
    return parts.join('\n');
  }

  /// توكن الفورم في واجهة ZTE القديمة.
  String? _findFormToken(String html) {
    final RegExpMatch? m = RegExp(
      '''name=["']Frm_Logintoken["'][^>]*value=["']([^"']*)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    if (m != null && m.group(1)!.isNotEmpty) return m.group(1);
    final RegExpMatch? m2 = RegExp(
      r'''Frm_Logintoken["']?\s+value=["']([^"']+)["']''',
      caseSensitive: false,
    ).firstMatch(html);
    return (m2 == null || m2.group(1)!.isEmpty) ? null : m2.group(1);
  }

  /// أسماء حقول الفورم في صفحة الدخول (أسماء بس، من غير أي قيم).
  List<String> _formFieldNames(String html) {
    final List<String> out = <String>[];
    for (final RegExpMatch m
        in RegExp('''name=["']([A-Za-z0-9_]{2,32})["']''').allMatches(html)) {
      final String n = m.group(1)!;
      if (!out.contains(n)) out.add(n);
      if (out.length >= 12) break;
    }
    return out;
  }

  /// بيقرا موديل الراوتر من صفحة الدخول (زي ZXHN H188A)، لو مكتوب فيها.
  String? _findModel(String html) {
    final RegExpMatch? m = RegExp(
      r'(ZXHN|ZXV10|ZXDSL|ZTE)\s*[-]?\s*([A-Za-z0-9]{2,12})',
    ).firstMatch(html);
    if (m != null) return (m.group(1)! + ' ' + m.group(2)!).trim();
    final RegExpMatch? title = RegExp(r'<title>([^<]{2,80})</title>').firstMatch(html);
    if (title != null) {
      final String t = title.group(1)!.trim();
      if (t.isNotEmpty) return t;
    }
    return null;
  }

  String? _findSessionToken(String html) {
    final List<RegExp> patterns = <RegExp>[
      RegExp('''name=["']_sessionTOKEN["'][^>]*value=["']([^"']+)["']''', caseSensitive: false),
      RegExp('''_sessionTOKEN\\s*[=:]\\s*["']?([A-Za-z0-9]{6,})''', caseSensitive: false),
      RegExp('''sessionToken\\s*[=:]\\s*["']?([A-Za-z0-9]{6,})''', caseSensitive: false),
      RegExp('''sess_token\\s*[=:]\\s*["']?([A-Za-z0-9]{6,})''', caseSensitive: false),
      RegExp('''_sessiontoken\\s*[=:]\\s*["']?([A-Za-z0-9]{6,})''', caseSensitive: false),
    ];
    for (int i = 0; i < patterns.length; i++) {
      final RegExpMatch? m = patterns[i].firstMatch(html);
      if (m != null && m.group(1)!.isNotEmpty) {
        tokenSource = 'نمط ' + (i + 1).toString() + ' · ' + m.group(1)!.substring(0, m.group(1)!.length < 8 ? m.group(1)!.length : 8);
        return m.group(1);
      }
    }
    tokenSource = 'مفيش';
    return null;
  }

  /// توكن مختصر للعرض في التشخيص (أول ٦ حروف بس).
  String get tokenShort =>
      _sessionToken == null ? 'مفيش' : _sessionToken!.substring(0, _sessionToken!.length < 8 ? _sessionToken!.length : 8);

  String get tokenHint => _sessionToken == null
      ? 'مفيش'
      : _sessionToken!.substring(0, _sessionToken!.length < 6 ? _sessionToken!.length : 6);

  bool _hasDoctype(String body) {
    final String lower = body.toLowerCase();
    return lower.contains('<!doctype') || lower.contains('<!entity');
  }

  String _xmlText(String body) {
    final String t = body.trim();
    if (t.startsWith('<') && !_hasDoctype(t)) {
      try {
        return XmlDocument.parse(t).rootElement.innerText.trim();
      } catch (_) {}
    }
    return t;
  }

  Future<String> menuData({
    String? view,
    required String tag,
    String? instId,
  }) async {
    if (!_loggedIn) throw ZteException('مش مسجل دخول.');
    if (view != null && view.isNotEmpty) {
      await _get('/?_type=menuView&_tag=$view');
    }
    final StringBuffer q = StringBuffer('/?_type=menuData&_tag=$tag');
    if (instId != null && instId.isNotEmpty) q.write('&_InstID=$instId');
    return (await _ajaxGet(q.toString())).body;
  }

  /// أسماء صفحات الأجهزة كما هي في واجهة الراوتر نفسه (من قايمة الصفحات).
  static const List<String> deviceTags = <String>[
    'accessdev_ssiddev_lua.lua',
    'accessdev_landevs_lua.lua',
    'wlan_status_lua.lua',
    'wlan_ssid_status_lua.lua',
    'accessdev_statistics_lua.lua',
    'traffic_statistics_lua.lua',
  ];

  /// صفحات «الأجهزة المتصلة» اللي بنجربها على واجهة ZTE، بالترتيب.
  static const List<String> devicePages = <String>[
    'getpage.lua?pid=1002&nextpage=net_wlanstation.lua',
    'getpage.lua?pid=1002&nextpage=net_wlanstation.t.lua',
    'getpage.lua?pid=1002&nextpage=net_localnet.lua',
    'getpage.lua?pid=1002&nextpage=lan_devices.lua',
    'getpage.lua?pid=1002&nextpage=net_lanstation.lua',
    'getpage.lua?pid=1002&nextpage=accessdev.lua',
    'getpage.lua?pid=1002&nextpage=net_usb.lua',
    '?_type=menuData&_tag=wlan_client_info_lua.lua',
    '?_type=menuData&_tag=accessdev_lua.lua',
    '?_type=menuData&_tag=wlan_station_lua.lua',
    '?_type=menuData&_tag=accessdev_ssiddev_lua.lua',
    '?_type=menuData&_tag=accessdev_landevs_lua.lua',
    '?_type=menuData&_tag=localnet_status_lua.lua',
  ];

  /// نتيجة كل محاولة قراءة صفحة أجهزة: المسار والطول وعدد الأجهزة اللي فيه.
  List<String> deviceProbe = <String>[];

  /// مقتطفات من صفحة الراوتر الرئيسية بتوضح منين بتيجي بيانات الأجهزة.
  List<String> pageHints = <String>[];

  /// مسارات مقترحة مستخرجة من الصفحة نفسها (nextpage / _tag / .lua).
  List<String> pagePaths = <String>[];

  /// آخر HTML للصفحة الرئيسية، عشان نقدر نحفظه ونبعته للمراجعة.
  String homeHtml = '';

  /// أجسام الردود الخام اللي فيها خطأ، زي ما هي، للعرض والتشخيص.
  List<String> rawBodies = <String>[];

  /// اسم المتغير اللي اتاخد منه توكن الجلسة.
  String tokenSource = 'مفيش';

  /// جسم طلب الدخول اللي اتبعت (الباسورد متخفي).
  String loginSentBody = '';

  /// هيدرات Set-Cookie اللي رجعت من الراوتر (مقتطعة).
  List<String> cookieLog = <String>[];

  /// كود صفحة الدخول (جافاسكريبت) زي ما هو، لمعرفة التشفير الصح.
  String loginPageJs = '';

  /// الحقول المخفية في فورم الدخول.
  List<String> loginHiddenFields = <String>[];

  /// ملفات الجافاسكريبت اللي الصفحة بتحمّلها.
  List<String> loginScriptFiles = <String>[];

  /// بيقرا صفحة الدخول ويستخرج كود التشفير والحقول المخفية، من غير أي دخول.
  Future<void> readLoginPageHints() async {
    loginPageJs = '';
    loginHiddenFields = <String>[];
    loginScriptFiles = <String>[];
    String page = '';
    // المنفذ 80 الأول زي ما طلبنا، و443 احتياطي.
    final String before = _scheme;
    _scheme = 'http';
    try {
      page = await _get('/');
    } catch (_) {
      _scheme = 'https';
      try {
        page = await _get('/');
      } catch (e) {
        _scheme = before;
        loginPageJs = 'GET / فشل: ' + e.toString();
        return;
      }
    }
    loginPageJs = 'الأصل: ' + origin + '\n';
    for (final RegExpMatch m in RegExp(
      '''<input[^>]*type=["']hidden["'][^>]*>''',
      caseSensitive: false,
    ).allMatches(page)) {
      loginHiddenFields.add(_snippet(m.group(0)!));
      if (loginHiddenFields.length >= 12) break;
    }
    final List<String> needles = <String>[
      'Frm_Password',
      'base64',
      'Frm_Logintoken',
      'sha256',
      'encrypt',
    ];
    final StringBuffer buf = StringBuffer();
    for (final String n in needles) {
      final int i = page.indexOf(n);
      if (i < 0) {
        buf.writeln('--- ' + n + ' --- مش موجود');
        continue;
      }
      final int from = i > 200 ? i - 200 : 0;
      final int to = i + 1400 < page.length ? i + 1400 : page.length;
      buf.writeln('--- ' + n + ' ---');
      buf.writeln(page.substring(from, to));
      if (buf.length > 7000) break;
    }
    for (final RegExpMatch m in RegExp(
      '''<script[^>]+src=["']([^"']+)["']''',
      caseSensitive: false,
    ).allMatches(page)) {
      final String src = m.group(1)!;
      if (!loginScriptFiles.contains(src)) loginScriptFiles.add(src);
      if (loginScriptFiles.length >= 4) break;
    }
    // ملفات الجافاسكريبت الخارجية: بنجيب أول اتنين فيهم كلمة تشفير.
    int fetched = 0;
    for (final String src in loginScriptFiles) {
      if (fetched >= 2) break;
      try {
        final String path = src.startsWith('/') ? src : '/' + src;
        final String js = await _get(path);
        if (!(js.contains('Frm_Password') ||
            js.contains('base64') ||
            js.contains('sha256') ||
            js.contains('encrypt'))) {
          continue;
        }
        fetched++;
        buf.writeln('--- ملف ' + src + ' ---');
        buf.writeln(js.length <= 2500 ? js : js.substring(0, 2500));
      } catch (e) {
        buf.writeln('--- ملف ' + src + ' فشل: ' + _snippet(e.toString()));
      }
    }
    loginPageJs = buf.toString();
  }

  /// صفحات حالة الشبكة/LTE اللي بنجربها، بالترتيب.
  static const List<String> statusPages = <String>[
    '?_type=menuData&_tag=status_lua.lua',
    '?_type=menuData&_tag=devinfo_lua.lua',
    '?_type=menuData&_tag=wlan_status_lua.lua',
    '?_type=menuData&_tag=eth_interface_status_lua.lua',
    '?_type=menuData&_tag=wan_statistics_lua.lua',
    '?_type=menuData&_tag=traffic_statistics_lua.lua',
  ];

  /// نتيجة كل محاولة قراءة صفحة حالة: المسار وكود الرد وعدد الأزواج.
  List<String> statusProbe = <String>[];

  /// بيانات الشبكة كما قرأها التطبيق (عنوان الحقل ← القيمة).
  Map<String, String> networkFacts = <String, String>{};

  /// بيقرا صفحات الحالة ويجمع منها أزواج (عنوان، قيمة).
  Future<Map<String, String>> readNetworkFacts() async {
    statusProbe = <String>[];
    networkFacts = <String, String>{};
    final List<String> targets = <String>[];
    for (final String p in <String>[...await _discoverStatusPaths(), ...statusPages]) {
      if (!targets.contains(p)) targets.add(p);
    }
    int probed = 0;
    final DateTime started = DateTime.now();
    for (final String path in targets) {
      if (probed >= 4 || DateTime.now().difference(started) > const Duration(seconds: 20)) {
        statusProbe.add('(وقفت المحاولات عشان الواجهة ما تعلّقش)');
        break;
      }
      probed++;
      try {
        final http.Response res = await _getFull('/' + path);
        final String body = res.body;
        if (body.contains('Frm_Logintoken') || body.contains('login_entry')) {
          statusProbe.add(path + ' · HTTP ' + res.statusCode.toString() + ' · صفحة دخول');
          continue;
        }
        final Map<String, String> pairs = parsePairs(body);
        statusProbe.add(
          path + ' · HTTP ' + res.statusCode.toString() + ' · ' +
              body.length.toString() + ' حرف · حقول: ' + pairs.length.toString(),
        );
        for (final MapEntry<String, String> e in pairs.entries) {
          networkFacts.putIfAbsent(e.key, () => e.value);
        }
      } catch (e) {
        statusProbe.add(path + ' · فشل: ' + _snippet(e.toString()));
      }
    }
    return networkFacts;
  }

  /// لينكات صفحات الحالة من صفحة الراوتر نفسها.
  Future<List<String>> _discoverStatusPaths() async {
    final List<String> out = <String>[];
    try {
      final String home = await _get('/');
      final RegExp linkRe = RegExp(
        r'(?:href|src|url)\s*=\s*[\x22\x27]([^\x22\x27]+)[\x22\x27]',
        caseSensitive: false,
      );
      for (final RegExpMatch m in linkRe.allMatches(home)) {
        final String raw = m.group(1)!;
        final String low = raw.toLowerCase();
        if (!(low.contains('status') || low.contains('lte') || low.contains('wan') || low.contains('signal'))) {
          continue;
        }
        if (raw.startsWith('http') || raw.startsWith('//') || raw.startsWith('#')) continue;
        final String path = raw.startsWith('/') ? raw.substring(1) : raw;
        if (!out.contains(path)) out.add(path);
        if (out.length >= 8) break;
      }
    } catch (_) {}
    return out;
  }

  /// بيستخرج أزواج (عنوان، قيمة) من جدول HTML أو متغيرات JS أو XML.
  static Map<String, String> parsePairs(String body) {
    final Map<String, String> out = <String, String>{};
    for (final RegExpMatch row in RegExp(
      r'<tr[^>]*>([\s\S]*?)</tr>',
      caseSensitive: false,
    ).allMatches(body)) {
      final List<String> cells = <String>[];
      for (final RegExpMatch c in RegExp(
        r'<t[dh][^>]*>([\s\S]*?)</t[dh]>',
        caseSensitive: false,
      ).allMatches(row.group(1) ?? '')) {
        cells.add(_plainText(c.group(1) ?? ''));
      }
      if (cells.length >= 2 &&
          cells[0].isNotEmpty &&
          cells[1].isNotEmpty &&
          cells[0].length <= 48) {
        out.putIfAbsent(cells[0], () => cells[1]);
      }
    }
    for (final RegExpMatch m in RegExp(
      "var\\s+([A-Za-z0-9_]{2,40})\\s*=\\s*[\"']([^\"']{1,120})[\"']",
    ).allMatches(body)) {
      out.putIfAbsent(m.group(1)!, () => m.group(2)!);
    }
    for (final RegExpMatch m in RegExp(
      r'<ParaName>\s*([^<]{1,48})\s*</ParaName>\s*<ParaValue>\s*([^<]{1,120})\s*</ParaValue>',
      caseSensitive: false,
    ).allMatches(body)) {
      out.putIfAbsent(m.group(1)!, () => m.group(2)!);
    }
    return out;
  }

  Future<List<RouterDevice>> devices() async {
    deviceProbe = <String>[];
    // الصفحة الرئيسية بعد الدخول هي اللي فيها جدول WLAN Device List.
    final List<RouterDevice> home = await _devicesFromHome();
    if (home.isNotEmpty) {
      // الصفحة الرئيسية كفاية؛ مش بنعمل طلبات زيادة تعلّق الواجهة.
      return home;
    }
    final List<RouterDevice> tagged = await _devicesFromTags();
    if (tagged.isNotEmpty) {
      return tagged;
    }
    final List<RouterDevice> wifi = const <RouterDevice>[];
    final List<RouterDevice> lan = const <RouterDevice>[];
    final List<RouterDevice> html = await _devicesFromPages();
    final Set<String> seen = <String>{};
    final List<RouterDevice> out = <RouterDevice>[];
    for (final RouterDevice d in <RouterDevice>[...home, ...wifi, ...lan, ...html]) {
      final String key = d.mac.isNotEmpty ? d.mac.toLowerCase() : '${d.ip}|${d.name}';
      if (seen.add(key)) out.add(d);
    }
    return out;
  }

  /// بيستخرج من الصفحة نفسها أي مسار ممكن يجيب الأجهزة، ومقتطفات تدل على المصدر.
  void _collectPageHints(String home) {
    pageHints = <String>[];
    pagePaths = <String>[];
    for (final String needle in <String>[
      'URL =',
      'URL=',
      'nextpage=',
      'AccessDev',
      'MACAddress',
      'HostName',
      'HostNameList',
      'ajax',
      'getpage',
    ]) {
      final int i = home.indexOf(needle);
      if (i < 0) continue;
      final int from = i > 100 ? i - 100 : 0;
      final int to = i + 220 < home.length ? i + 220 : home.length;
      pageHints.add(needle + ' → ' + _snippet(home.substring(from, to)));
    }
    for (final RegExpMatch m in RegExp(r'nextpage=([A-Za-z0-9_.\-]+)').allMatches(home)) {
      final String path = 'getpage.lua?pid=1002&nextpage=' + m.group(1)!;
      if (!pagePaths.contains(path)) pagePaths.add(path);
    }
    for (final RegExpMatch m in RegExp(r'([A-Za-z0-9_]{3,40}\.lua)').allMatches(home)) {
      final String path = '?_type=menuData&_tag=' + m.group(1)!;
      if (!pagePaths.contains(path)) pagePaths.add(path);
    }
    if (pagePaths.length > 10) pagePaths = pagePaths.sublist(0, 10);
  }

  /// بيقرا الصفحة الرئيسية بعد الدخول: فيها جدول WLAN/LAN/USB Devices.
  Future<List<RouterDevice>> _devicesFromHome() async {
    try {
      final http.Response res = await _getFull('/');
      final String body = res.body;
      if (body.contains('Frm_Logintoken')) {
        deviceProbe.add('GET / · HTTP ' + res.statusCode.toString() + ' · صفحة دخول (السيشن مش داخل)');
        return const <RouterDevice>[];
      }
      homeHtml = body;
      _collectPageHints(body);
      final List<RouterDevice> found = parseDeviceHtml(body);
      final int rows = RegExp(
        r'<tr[^>]*>',
        caseSensitive: false,
      ).allMatches(body).length;
      deviceProbe.add(
        'GET / (الصفحة الرئيسية) · HTTP ' + res.statusCode.toString() + ' · ' +
            body.length.toString() + ' حرف · صفوف الجدول: ' + rows.toString() +
            ' · أجهزة: ' + found.length.toString(),
      );
      return found;
    } catch (e) {
      deviceProbe.add('GET / · فشل: ' + _snippet(e.toString()));
      return const <RouterDevice>[];
    }
  }

  /// بيقرا صفحات HTML/JSON بتاعة واجهة ZTE ويستخرج الأجهزة منها.
  /// بيبدأ باللينكات اللي في صفحة الراوتر نفسها، وبعدها المسارات المعروفة.
  Future<List<RouterDevice>> _devicesFromPages() async {
    final List<RouterDevice> out = <RouterDevice>[];
    final List<String> targets = <String>[];
    for (final String p in <String>[
      ...pagePaths,
      ...await _discoverDevicePaths(),
      ...await _discoverLuaTags(),
      ...devicePages,
    ]) {
      if (!targets.contains(p)) targets.add(p);
    }
    bool peeked = false;
    int probed = 0;
    final DateTime started = DateTime.now();
    for (final String path in targets) {
      if (probed >= 6 || DateTime.now().difference(started) > const Duration(seconds: 25)) {
        deviceProbe.add('(وقفت المحاولات عشان الواجهة ما تعلّقش)');
        break;
      }
      probed++;
      try {
        http.Response res = await _getFull('/' + path);
        String body = res.body;
        if (res.statusCode == 200 && body.length < 400) {
          // بعض الفيرموير بيرفض الطلب من غير كاش-باستر.
          final http.Response again =
              await _getFull('/' + path + '&_=' + DateTime.now().millisecondsSinceEpoch.toString());
          if (again.body.length > body.length) {
            res = again;
            body = again.body;
          }
        }
        if (body.contains('Frm_Logintoken') || body.contains('login_entry')) {
          deviceProbe.add(path + ' · HTTP ' + res.statusCode.toString() + ' · صفحة دخول');
          continue;
        }
        final List<RouterDevice> found = parseDeviceHtml(body);
        final String err = errorStr(body);
        String line = path + ' · HTTP ' + res.statusCode.toString() + ' · ' +
            body.length.toString() + ' حرف · أجهزة: ' + found.length.toString() +
            (err.isEmpty ? '' : ' · IF_ERRORSTR: ' + err);
        if (res.statusCode == 200 && !peeked) {
          peeked = true;
          line += '\n  أول الرد: ' + _snippet(body);
        }
        deviceProbe.add(line);
        for (final RouterDevice d in found) {
          final String key = d.mac.isNotEmpty ? d.mac.toLowerCase() : '${d.ip}|${d.name}';
          bool exists = false;
          for (final RouterDevice e in out) {
            final String ek = e.mac.isNotEmpty ? e.mac.toLowerCase() : '${e.ip}|${e.name}';
            if (ek == key) exists = true;
          }
          if (!exists) out.add(d);
        }
      } catch (e) {
        deviceProbe.add(path + ' · فشل: ' + _snippet(e.toString()));
      }
    }
    return out;
  }

  /// بيستخرج أي مسار .lua مذكور في صفحة الراوتر ويجربه كـ_tag.
  Future<List<String>> _discoverLuaTags() async {
    final List<String> out = <String>[];
    try {
      final String home = await _get('/');
      for (final RegExpMatch m in RegExp(r'([A-Za-z0-9_]{3,40}\.lua)').allMatches(home)) {
        final String tag = m.group(1)!;
        final String path = '?_type=menuData&_tag=' + tag;
        if (!out.contains(path)) out.add(path);
        if (out.length >= 6) break;
      }
    } catch (_) {}
    return out;
  }

  /// بيقرا صفحة الراوتر الرئيسية ويستخرج منها لينكات صفحات الأجهزة.
  Future<List<String>> _discoverDevicePaths() async {
    final List<String> out = <String>[];
    try {
      final String home = await _get('/');
      final RegExp linkRe = RegExp(
        "(?:href|src|url)\\s*=\\s*[\"']([^\"']+)[\"']",
        caseSensitive: false,
      );
      for (final RegExpMatch m in linkRe.allMatches(home)) {
        final String raw = m.group(1)!;
        final String low = raw.toLowerCase();
        if (!(low.contains('station') ||
            low.contains('localnet') ||
            low.contains('accessdev') ||
            low.contains('landev') ||
            low.contains('devices'))) {
          continue;
        }
        if (raw.startsWith('http') || raw.startsWith('//') || raw.startsWith('#')) continue;
        final String path = raw.startsWith('/') ? raw.substring(1) : raw;
        if (!out.contains(path)) out.add(path);
        if (out.length >= 8) break;
      }
    } catch (_) {}
    return out;
  }

  /// زي _get بس بترجع كود الرد كمان، عشان التشخيص.
  Future<http.Response> _getFull(String pathAndQuery) => _ajaxGet(pathAndQuery);

  /// بيستخرج الأجهزة من HTML صفحة (جدول) أو من JSON جواها.
  /// الاعتماد على وجود MAC صحيح، مش على أسماء الأعمدة.
  static List<RouterDevice> parseDeviceHtml(String body) {
    final RegExp macRe = RegExp(r'([0-9A-Fa-f]{2}[:-]){5}[0-9A-Fa-f]{2}');
    final RegExp ipRe = RegExp(r'\b(\d{1,3}\.\d{1,3}\.\d{1,3}\.\d{1,3})\b');
    final List<RouterDevice> out = <RouterDevice>[];
    final Set<String> seen = <String>{};

    final Iterable<RegExpMatch> rows = RegExp(
      r'<tr[^>]*>([\s\S]*?)</tr>',
      caseSensitive: false,
    ).allMatches(body);
    for (final RegExpMatch row in rows) {
      final String html = row.group(1) ?? '';
      final RegExpMatch? macMatch = macRe.firstMatch(html);
      if (macMatch == null) continue;
      final String mac = macMatch.group(0)!;
      if (!seen.add(mac.toLowerCase())) continue;
      final List<String> cells = <String>[];
      for (final RegExpMatch cell in RegExp(
        r'<t[dh][^>]*>([\s\S]*?)</t[dh]>',
        caseSensitive: false,
      ).allMatches(html)) {
        cells.add(_plainText(cell.group(1) ?? ''));
      }
      if (cells.isEmpty) cells.add(_plainText(html));
      String ip = '';
      String name = '';
      String band = '';
      String port = '';
      for (final String c in cells) {
        if (c.isEmpty) continue;
        final String low = c.toLowerCase();
        final RegExpMatch? m = ipRe.firstMatch(c);
        if (ip.isEmpty && m != null && !c.contains(':') && !low.contains('mac')) {
          ip = m.group(1)!;
        }
        if (band.isEmpty && (c.contains('2.4') || c.contains('5G') || c.contains('5GHz'))) {
          band = c;
        }
        if (port.isEmpty &&
            (low.contains('ssid') || low.startsWith('lan') || low.contains('usb'))) {
          port = c;
        }
        if (name.isEmpty &&
            !c.contains(mac) &&
            ipRe.firstMatch(c) == null &&
            !low.contains('mac') &&
            !low.contains('ssid')) {
          name = c;
        }
      }
      // عمود Port بيقول الشبكة: SSID = واي فاي، LAN/USB = سلكي.
      final String where = port.isNotEmpty
          ? port
          : (band.isNotEmpty ? band : '');
      out.add(RouterDevice(
        name: name.isEmpty ? mac : name,
        ip: ip,
        mac: mac,
        band: where,
      ));
    }
    if (out.isEmpty) {
      // مش جدول: بناخد أي MAC في الصفحة ومعاه أقرب IP واسم (JSON أو نص).
      for (final RegExpMatch m in macRe.allMatches(body)) {
        final String mac = m.group(0)!;
        if (!seen.add(mac.toLowerCase())) continue;
        final int from = m.start > 160 ? m.start - 160 : 0;
        final int to = m.end + 160 < body.length ? m.end + 160 : body.length;
        final String window = _plainText(body.substring(from, to));
        final RegExpMatch? ipm = ipRe.firstMatch(window);
        String name = '';
        for (final String part in window.split(RegExp(r'[\s,;:"\[\]{}<>]+'))) {
          final String t = part.trim();
          if (t.length < 3) continue;
          if (t.contains(mac) || ipRe.hasMatch(t)) continue;
          if (RegExp('[A-Za-z]').hasMatch(t) && RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(t)) {
            name = t;
            break;
          }
        }
        out.add(RouterDevice(
          name: name.isEmpty ? mac : name,
          ip: ipm == null ? '' : ipm.group(1)!,
          mac: mac,
          band: '',
        ));
      }
    }
    return out;
  }

  static String _plainText(String html) {
    return html
        .replaceAll(RegExp(r'<[^>]*>'), ' ')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  Future<List<RouterDevice>> _devicesFrom(String tag) async {
    final List<String?> ids = <String?>[...accessObjCandidates, null];
    for (final String? obj in ids) {
      try {
        final String body = await menuData(tag: tag, instId: obj);
        final List<Map<String, String>> rows = parseInstances(body);
        final String err = errorStr(body);
        if (err.isNotEmpty && !rawBodies.contains(body) && rawBodies.length < 4) {
          rawBodies.add(tag + ': ' + body);
        }
        deviceProbe.add(
          tag + (obj == null ? '' : ' (_InstID=' + obj + ')') +
              ' · HTTP 200 · ' + body.length.toString() + ' حرف · صفوف: ' +
              rows.length.toString() +
              (err.isEmpty ? '' : ' · IF_ERRORSTR: ' + err) +
              (err.isEmpty ? '' : ' · جسم: ' + _snippet(body)),
        );
        if (rows.isNotEmpty) {
          return rows.map(_toDevice).toList();
        }
      } catch (e) {
        deviceProbe.add(tag + (obj == null ? '' : ' (_InstID=' + obj + ')') +
            ' · فشل: ' + _snippet(e.toString()));
      }
    }
    return const <RouterDevice>[];
  }

  /// بيجرب أسماء صفحات الأجهزة اللي الراوتر نفسه بيعلنها.
  Future<List<RouterDevice>> _devicesFromTags() async {
    final List<RouterDevice> out = <RouterDevice>[];
    final DateTime started = DateTime.now();
    for (final String tag in deviceTags) {
      if (DateTime.now().difference(started) > const Duration(seconds: 20)) break;
      final List<RouterDevice> found = await _devicesFrom(tag);
      for (final RouterDevice d in found) {
        final String key = d.mac.isNotEmpty ? d.mac.toLowerCase() : '${d.ip}|${d.name}';
        bool exists = false;
        for (final RouterDevice e in out) {
          final String ek = e.mac.isNotEmpty ? e.mac.toLowerCase() : '${e.ip}|${e.name}';
          if (ek == key) exists = true;
        }
        if (!exists) out.add(d);
      }
      if (out.isNotEmpty) break;
    }
    return out;
  }

  RouterDevice _toDevice(Map<String, String> m) {
    String pick(List<String> keys) {
      for (final String k in keys) {
        for (final MapEntry<String, String> e in m.entries) {
          if (e.key.toLowerCase() == k.toLowerCase() && e.value.trim().isNotEmpty) {
            return e.value.trim();
          }
        }
      }
      return '';
    }

    final String mac = pick(<String>['MACAddress', 'MacAddress', 'MAC', 'DevMac', 'MacAddr']);
    final String name = pick(<String>['HostName', 'Hostname', 'DeviceName', 'Name', 'NickName']);
    final String ip = pick(<String>['IPAddress', 'IPAddr', 'IP', 'IpAddress', 'IPv4Address']);
    final String essid = pick(<String>['ESSID', 'SSID', 'EssId']);
    final String time = pick(<String>['AssociatedTime', 'ConnectTime', 'ActiveTime', 'OnlineTime', 'UpTime']);
    final String active = pick(<String>['Active', 'Status', 'Online', 'IsActive']).toLowerCase();
    final int? rx = _toInt(pick(<String>[
      'RxBytes', 'ReceivedBytes', 'BytesReceived', 'DownBytes', 'RecvBytes', 'Rx',
    ]));
    final int? tx = _toInt(pick(<String>[
      'TxBytes', 'TransmittedBytes', 'BytesSent', 'UpBytes', 'SendBytes', 'Tx',
    ]));
    final bool online = !(active == '0' || active == 'false' || active == 'no' || active == 'inactive');

    return RouterDevice(
      name: name.isNotEmpty ? name : (mac.isNotEmpty ? mac : 'جهاز من غير اسم'),
      ip: ip,
      mac: mac,
      band: essid,
      connectedFor: time.isEmpty ? null : time,
      online: online,
      rxBytes: rx,
      txBytes: tx,
    );
  }

  static int? _toInt(String raw) {
    final String t = raw.trim();
    if (t.isEmpty) return null;
    final int? direct = int.tryParse(t);
    if (direct != null) return direct;
    final RegExpMatch? m = RegExp(r'^(\d+(?:\.\d+)?)').firstMatch(t);
    if (m == null) return null;
    final double? v = double.tryParse(m.group(1)!);
    if (v == null) return null;
    return v.round();
  }

  Future<List<KeyValue>> lineStats() async {
    const List<String> candidates = <String>[
      'dsl_interface_status_lua.lua',
      'dsl_status_lua.lua',
      'wan_dsl_status_lua.lua',
    ];
    for (final String tag in candidates) {
      try {
        final String body = await menuData(view: 'dslWanStatus', tag: tag);
        final List<Map<String, String>> rows = parseInstances(body);
        if (rows.isNotEmpty) {
          return rows.first.entries
              .where((MapEntry<String, String> e) => e.value.trim().isNotEmpty)
              .map((MapEntry<String, String> e) => KeyValue(e.key, e.value))
              .toList();
        }
      } catch (_) {}
    }
    return const <KeyValue>[];
  }

  Future<List<KeyValue>> deviceInfo() async {
    for (final String tag in infoTags) {
      try {
        final String body = await menuData(tag: tag);
        final List<Map<String, String>> rows = parseInstances(body);
        if (rows.isNotEmpty) {
          final List<KeyValue> values = rows.first.entries
              .where((MapEntry<String, String> e) => e.value.trim().isNotEmpty)
              .map((MapEntry<String, String> e) => KeyValue(e.key, e.value))
              .toList();
          for (final KeyValue kv in values) {
            final String k = kv.key.toLowerCase();
            if (k.contains('softwareversion') || k.contains('firmware')) {
              firmwareVersion = kv.value.trim();
            }
            if (k.contains('model')) {
              model = kv.value.trim();
            }
          }
          return values;
        }
      } catch (_) {}
    }
    return const <KeyValue>[];
  }

  /// مسارات الرقابة الأبوية وفلتر الماك، قراءة فقط.
  static const String parentalView = 'parentCtrl&Menu3Location=0';
  static const List<String> parentalTags = <String>['firewall_parentctrl_lua.lua'];
  static const List<String> macFilterTags = <String>[
    'filter_mac_lua.lua',
    'firewall_macfilter_lua.lua',
    'wlan_macfilter_lua.lua',
    'accessdev_macfilter_lua.lua',
  ];

  /// أي كتابة مقفولة لحد ما المسار يتأكد على الراوتر نفسه.
  static const bool blockingEnabled = false;

  Future<List<Map<String, String>>> parentalPolicies() async {
    for (final String tag in parentalTags) {
      try {
        final String body = await menuData(view: parentalView, tag: tag);
        final List<Map<String, String>> rows = parseInstances(body);
        if (rows.isNotEmpty) return rows;
      } catch (_) {}
    }
    return const <Map<String, String>>[];
  }

  Future<List<Map<String, String>>> macFilterEntries() async {
    for (final String tag in macFilterTags) {
      try {
        final String body = await menuData(tag: tag);
        final List<Map<String, String>> rows = parseInstances(body);
        if (rows.isNotEmpty) return rows;
      } catch (_) {}
    }
    return const <Map<String, String>>[];
  }

  /// المحظورين كما بيقولهم الراوتر، من أي مصدر قراءة متاح.
  Future<List<RouterDevice>> blockedDevices() async {
    final List<Map<String, String>> out = <Map<String, String>>[
      ...await parentalPolicies(),
      ...await macFilterEntries(),
    ];
    final Set<String> seen = <String>{};
    final List<RouterDevice> result = <RouterDevice>[];
    for (final Map<String, String> m in out) {
      final RouterDevice d = _toDevice(m);
      if (d.mac.isEmpty) continue;
      if (seen.add(d.mac.toLowerCase())) result.add(d);
    }
    return result;
  }

  Future<ProbeResult> probe(String tag, {String? view, String? instId}) async {
    try {
      final String body = await menuData(view: view, tag: tag, instId: instId);
      return ProbeResult(tag: tag, ok: true, body: body);
    } catch (e) {
      return ProbeResult(tag: tag, ok: false, body: e.toString());
    }
  }

  /// صفحة الراوتر كـHTML. بنستخدمها بس عشان نعرف اسم أمر الكتابة اللي
  /// الصفحة نفسها بتستخدمه، مش عشان نخمّنه.
  Future<String> menuView(String view) async {
    if (!_loggedIn) throw ZteException('مش مسجل دخول.');
    return _get('/?_type=menuView&_tag=$view');
  }

  /// قراءة كيانات صفحة. بترجع فاضية لو الصفحة مش موجودة أو الرد مش مفهوم.
  Future<List<Map<String, String>>> readInstances({
    String? view,
    required String tag,
    String? instId,
  }) async {
    if (!_loggedIn) throw ZteException('مش مسجل دخول.');
    final String body = await menuData(view: view, tag: tag, instId: instId);
    return parseInstances(body);
  }

  /// Fail-closed compatibility guard: configuration writes are disabled in v0.1.4.
  Future<String> menuWrite({
    required String tag,
    String? instId,
    required Map<String, String> params,
  }) async {
    SecurityDiagnostics.recordBlockedWrite();
    throw ZteException(
      'الكتابة على إعدادات الراوتر مقفولة في هذا الإصدار.',
      securityBlocked: true,
    );
  }

  /// هل رد الراوتر على كتابة بيقول إن الطلب اتقبل؟ ده مش دليل على إن التغيير
  /// حصل: الدليل هو القراءة اللي بعده.
  static bool responseOk(String body) {
    final String t = body.trim();
    if (t.isEmpty) return false;
    final RegExpMatch? m = RegExp(
      r'<IF_ERRORSTR>\s*(?:<!\[CDATA\[)?\s*([A-Za-z]+)',
      caseSensitive: false,
    ).firstMatch(t);
    if (m != null) {
      final String? v = m.group(1);
      return v != null && v.toUpperCase() == 'SUCC';
    }
    return t.contains('SUCC');
  }

  static List<Map<String, String>> parseInstances(String body) {
    final String t = body.trim();
    if (!t.startsWith('<')) return const <Map<String, String>>[];
    final String lower = t.toLowerCase();
    if (lower.contains('<!doctype') || lower.contains('<!entity')) {
      return const <Map<String, String>>[];
    }
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(t);
    } catch (_) {
      return const <Map<String, String>>[];
    }
    final List<Map<String, String>> out = <Map<String, String>>[];
    for (final XmlElement el in doc.findAllElements('Instance')) {
      final Map<String, String> m = <String, String>{};
      for (final XmlElement child in el.childElements) {
        m[child.name.local] = child.innerText.trim();
      }
      if (m.isNotEmpty) out.add(m);
    }
    return out;
  }
}
