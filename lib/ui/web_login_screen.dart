import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../zte/zte_client.dart';
import 'home_screen.dart';

/// صفحة دخول الراوتر نفسها جوه التطبيق.
/// إحنا مش بنقلّد الطلب ومش بندوس بالنيابة عن الصفحة: بنملا الخانات بس،
/// وأحمد بيدوس زرار الدخول اللي في صفحة الراوتر بنفسه — زي المتصفح بالظبط.
class WebLoginScreen extends StatefulWidget {
  const WebLoginScreen({
    super.key,
    required this.address,
    required this.username,
    required this.password,
  });

  final String address;
  final String username;
  final String password;

  @override
  State<WebLoginScreen> createState() => _WebLoginScreenState();
}

class _WebLoginScreenState extends State<WebLoginScreen> {
  InAppWebViewController? _web;
  bool _https = true;
  bool _busy = false;
  bool _loggedIn = false;
  bool _prefilled = false;
  String _status = 'الصفحة بتحمّل…';
  String _url = '';
  String _detail = '';
  String _fields = '';
  String _prefillInfo = '';
  String _tokenSnippet = '';
  String _token = '';
  String _probeUrl = '';
  String _tokenSources = '';
  String _probeWith = '';
  String _probeWithout = '';

  String get _startUrl => (_https ? 'https' : 'http') + '://' + widget.address + '/';

  Future<void> _open({bool https = false}) async {
    final InAppWebViewController? c = _web;
    setState(() {
      _https = https;
      _status = 'بيفتح ' + _startUrl + ' …';
      _detail = '';
      _fields = '';
    });
    if (c == null) return;
    await c.loadUrl(urlRequest: URLRequest(url: WebUri(_startUrl)));
  }

  Future<Map<String, dynamic>> _eval(String js) async {
    final InAppWebViewController? c = _web;
    if (c == null) return <String, dynamic>{};
    String raw = '';
    try {
      raw = (await c.evaluateJavascript(source: js)).toString();
    } catch (_) {
      return <String, dynamic>{};
    }
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return <String, dynamic>{};
  }

  Future<void> _readState() async {
    const String js = r'''
(function(){
  var html = document.documentElement ? document.documentElement.outerHTML : '';
  var i = html.indexOf('_sessionTOKEN');
  var snip = i >= 0 ? html.substring(Math.max(0, i - 200), Math.min(html.length, i + 200)) : '';
  var bodyText = document.body ? (document.body.innerText || '') : '';
  var m = bodyText.match(/You have login failed[^\n]*/);
  var cap = false;
  var els = document.querySelectorAll('input');
  for (var k = 0; k < els.length; k++) {
    var tag = ((els[k].id || '') + ' ' + (els[k].name || '')).toLowerCase();
    if (tag.indexOf('captcha') >= 0 || tag.indexOf('verify') >= 0 || tag.indexOf('checkcode') >= 0) cap = true;
  }
  var tok = '';
  var tel = document.getElementById('_sessionTOKEN');
  if (tel && tel.value) tok = tel.value;
  else if (window._sessionTOKEN) tok = String(window._sessionTOKEN);
  else { var tm = html.match(/_sessionTOKEN[^A-Za-z0-9]{1,4}([A-Za-z0-9]{6,})/); if (tm) tok = tm[1]; }
  return JSON.stringify({
    url: location.href,
    hasPassword: !!document.querySelector('input[type=password]'),
    err: m ? m[0] : '',
    snip: snip,
    htmlLen: html.length,
    captcha: cap,
    token: tok
  });
})()
''';
    final Map<String, dynamic> info = await _eval(js);
    if (!mounted) return;
    final String url = info['url']?.toString() ?? '';
    final bool hasPassword = info['hasPassword'] == true;
    final String err = (info['err'] ?? '').toString();
    final String snip = info['snip']?.toString() ?? '';
    final String htmlLen = (info['htmlLen'] ?? '').toString();
    setState(() {
      if (url.isNotEmpty) _url = url;
      if (snip.isNotEmpty) _tokenSnippet = snip;
      final String tok = info['token']?.toString() ?? '';
      if (tok.isNotEmpty) _token = tok;
      _detail = <String>[
        if (htmlLen.isNotEmpty) 'حجم الصفحة: ' + htmlLen + ' حرف',
        if (info['captcha'] == true) 'الصفحة فيها خانة كود تحقق (كابتشا).',
      ].join('\n');
      if (hasPassword) {
        if (_prefilled) {
          _status = widget.password.isEmpty
              ? 'اسم المستخدم اتملا. اكتب الباسورد في الصفحة فوق، وبعدين دوس زرار الدخول.'
              : 'الاسم والباسورد اتملوا. دوس زرار الدخول اللي في الصفحة فوق بنفسك.';
        } else {
          _status = 'صفحة الدخول ظاهرة. دوس «١. املأ الاسم والباسورد» وبعدين دوس زرار الدخول اللي فوق.';
        }
      }
      if (err.isNotEmpty) _status += '\nالراوتر بيقول: ' + err;
    });
  }

  Future<void> _prefill() async {
    final InAppWebViewController? c = _web;
    if (c == null) return;
    setState(() {
      _busy = true;
      _status = 'بيملا الخانات…';
    });
    final String userJs = jsonEncode(widget.username);
    final String passJs = jsonEncode(widget.password);
    final String js = '''
(function(){
  function set(el, v){
    if(!el) return false;
    try { el.focus(); } catch (e) {}
    el.value = v;
    try { el.dispatchEvent(new Event('input',{bubbles:true})); } catch (e) {}
    try { el.dispatchEvent(new Event('change',{bubbles:true})); } catch (e) {}
    try { el.dispatchEvent(new KeyboardEvent('keyup',{bubbles:true})); } catch (e) {}
    return true;
  }
  var u = document.getElementById('Frm_Username')
        || document.querySelector('input[name="Frm_Username"]')
        || document.querySelector('input[type=text]');
  var p = document.querySelector('input[type=password]')
        || document.getElementById('FakePassword')
        || document.getElementById('Frm_Password');
  var okU = set(u, $userJs);
  var okP = $passJs === '' ? (p ? true : false) : set(p, $passJs);
  return JSON.stringify({
    user: u ? ((u.id || '') + '/' + (u.name || '') + '/' + (u.type || '')) : 'مفيش',
    pass: p ? ((p.id || '') + '/' + (p.name || '') + '/' + (p.type || '')) : 'مفيش',
    okUser: okU,
    okPass: okP
  });
})()
''';
    final Map<String, dynamic> r = await _eval(js);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _prefilled = (r['okUser'] == true) && (r['okPass'] == true);
      _prefillInfo = 'خانة الاسم: ' +
          (r['user'] ?? '؟').toString() +
          ' · خانة الباسورد: ' +
          (r['pass'] ?? '؟').toString();
      if (!_prefilled) {
        _status = 'مقدرناش نملا الخانات. شوف «خانات الصفحة» تحت.';
      } else if (widget.password.isEmpty) {
        _status = 'اسم المستخدم اتملا. اكتب الباسورد في خانته في الصفحة فوق بإيدك، '
            'وبعدين دوس زرار الدخول اللي في الصفحة.';
      } else {
        _status = 'الاسم والباسورد اتملوا. دوس زرار الدخول اللي في الصفحة فوق بنفسك.';
      }
    });
  }

  /// بيوصف كل خانات وأزرار الصفحة (من غير أي دخول) عشان نعرف الصفحة بتبعت إيه.
  Future<void> _dumpFields() async {
    const String js = r'''
(function(){
  var rows = [];
  var els = document.querySelectorAll('input, button, select, a[onclick], [onclick]');
  for (var i = 0; i < els.length && i < 40; i++) {
    var e = els[i];
    var vis = true;
    try {
      var st = window.getComputedStyle(e);
      vis = (st.display !== 'none' && st.visibility !== 'hidden' && e.offsetParent !== null);
    } catch (err) {}
    var line = e.tagName + ' | id=' + (e.id || '-') + ' | name=' + (e.name || '-') +
      ' | type=' + (e.type || '-') + ' | ' + (vis ? 'ظاهر' : 'مخفي');
    if (e.type === 'password') line += ' | طول القيمة=' + ((e.value || '').length);
    var t = (e.innerText || '').replace(/\s+/g, ' ').trim();
    if (t) line += ' | نص=' + t.substring(0, 24);
    rows.push(line);
  }
  var forms = [];
  for (var f = 0; f < document.forms.length && f < 6; f++) {
    forms.push('form' + f + ': action=' + (document.forms[f].action || '-') +
      ' method=' + (document.forms[f].method || '-') +
      ' id=' + (document.forms[f].id || '-'));
  }
  return JSON.stringify({rows: rows, forms: forms});
})()
''';
    final Map<String, dynamic> r = await _eval(js);
    if (!mounted) return;
    final List<String> rows = (r['rows'] is List)
        ? (r['rows'] as List).map((dynamic e) => e.toString()).toList()
        : <String>[];
    final List<String> forms = (r['forms'] is List)
        ? (r['forms'] as List).map((dynamic e) => e.toString()).toList()
        : <String>[];
    setState(() {
      _fields = <String>[...forms, ...rows].join('\n');
    });
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('خانات الصفحة'),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: SelectableText(
              <String>[
                'العنوان: ' + _url,
                _detail,
                _prefillInfo,
                '',
                _fields.isEmpty ? 'مفيش خانات ظاهرة.' : _fields,
                if (_tokenSnippet.isNotEmpty) '',
                if (_tokenSnippet.isNotEmpty) 'HTML حوالي _sessionTOKEN:',
                if (_tokenSnippet.isNotEmpty) _tokenSnippet,
              ].join('\n'),
              style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
            ),
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('اقفل'),
          ),
        ],
      ),
    );
  }

  /// بيدوّر على التوكن في كل مكان ممكن في الصفحة (خانة مخفية، متغيّر عام، نص الصفحة).
  Future<void> _scanTokens() async {
    const String js = r"""
(function(){
  var out = {dom: '', globals: [], html: ''};
  try {
    var el = document.getElementById('_sessionTOKEN');
    if (el && el.value) out.dom = el.value;
  } catch (e) {}
  try {
    for (var k in window) {
      try {
        if (!/token/i.test(k)) continue;
        var v = window[k];
        if (typeof v === 'string' && v.length >= 4 && v.length <= 64) {
          out.globals.push(k + '=' + v);
          if (out.globals.length >= 6) break;
        }
      } catch (e) {}
    }
  } catch (e) {}
  try {
    var m = document.documentElement.outerHTML.match(/_sessionTOKEN[^A-Za-z0-9]{1,4}([A-Za-z0-9]{6,})/);
    if (m) out.html = m[1];
  } catch (e) {}
  return JSON.stringify(out);
})()
""";
    final Map<String, dynamic> r = await _eval(js);
    if (!mounted) return;
    final List<String> globals = (r['globals'] is List)
        ? (r['globals'] as List).map((dynamic e) => e.toString()).toList()
        : <String>[];
    final String dom = (r['dom'] ?? '').toString();
    final String fromHtml = (r['html'] ?? '').toString();
    String picked = dom;
    if (picked.isEmpty && globals.isNotEmpty) {
      final int eq = globals.first.indexOf('=');
      picked = eq > 0 ? globals.first.substring(eq + 1) : '';
    }
    if (picked.isEmpty) picked = fromHtml;
    setState(() {
      if (picked.isNotEmpty) _token = picked;
      _tokenSources = <String>[
        'خانة _sessionTOKEN: ' + (dom.isEmpty ? 'فاضية' : _short(dom)),
        if (globals.isNotEmpty) 'متغيّرات: ' + globals.map(_shortVar).join(' · '),
        if (fromHtml.isNotEmpty) 'من نص الصفحة: ' + _short(fromHtml),
      ].join('\n');
    });
  }

  String _short(String v) =>
      v.length <= 8 ? v : v.substring(0, 8) + '…';

  String _shortVar(String kv) {
    final int eq = kv.indexOf('=');
    if (eq <= 0) return kv;
    return kv.substring(0, eq) + '=' + _short(kv.substring(eq + 1));
  }

  /// الفحص الحقيقي للجلسة: بنسأل الراوتر نفسه سؤال بيانات، مرة بالتوكن ومرة من غيره.
  /// SessionTimeout أو صفحة HTML = مش مسجّل دخول.
  Future<void> _checkSession() async {
    await _scanTokens();
    final String base = '/?_type=menuData&_tag=devinfo_lua.lua&_=' +
        DateTime.now().millisecondsSinceEpoch.toString();
    final String withToken =
        _token.isEmpty ? base : '/?_type=menuData&_tag=devinfo_lua.lua&_sessionTOKEN=$_token&_=' +
            DateTime.now().millisecondsSinceEpoch.toString();
    _probeUrl = withToken;
    final String a = await _webFetch(withToken);
    final String b = _token.isEmpty ? '' : await _webFetch(base);
    if (!mounted) return;
    final bool okA = _looksLikeData(a);
    setState(() {
      _probeWith = _describe(a);
      _probeWithout = b.isEmpty ? '' : _describe(b);
      _loggedIn = okA;
      if (okA) {
        _status = 'مسجّل دخول ✓ الراوتر قبِل الجلسة والبيانات بترجع.';
      } else if (_token.isEmpty) {
        _status = 'مش لاقي توكن في الصفحة، والراوتر بيرفض الجلسة. '
            'شوف سطور التوكن تحت وصوّرها.';
      } else {
        _status = 'فيه توكن والراوتر لسه بيرفض. شوف نتيجتين الفحص تحت وصوّرها.';
      }
    });
  }

  bool _looksLikeData(String body) {
    final String low = body.trimLeft().toLowerCase();
    if (body.contains('SessionTimeout')) return false;
    if (low.startsWith('<!doctype') || low.startsWith('<html')) return false;
    return body.trim().startsWith('<') && body.trim().isNotEmpty;
  }

  String _describe(String body) {
    final String low = body.trimLeft().toLowerCase();
    if (body.isEmpty) return 'مفيش رد';
    if (body.startsWith('RC_')) return body;
    if (body.contains('SessionTimeout')) return 'SessionTimeout';
    if (low.startsWith('<!doctype') || low.startsWith('<html')) return 'صفحة HTML';
    final String t = body.replaceAll(RegExp(r'\s+'), ' ').trim();
    return t.length <= 90 ? t : t.substring(0, 90) + '…';
  }

  /// بينفّذ طلب أجاكس من جوه صفحة الراوتر المفتوحة: الصفحة بتحط الكوكيز
  /// والترويسات بتاعتها، وبعدين بنقرا الرد من متغيّر على الصفحة.
  Future<String> _webFetch(String path) async {
    final InAppWebViewController? c = _web;
    if (c == null) return 'RC_NO_WEBVIEW';
    final String p = jsonEncode(path);
    try {
      await c.evaluateJavascript(source: """
(function(){
  window.__rcFetch = null;
  try {
    fetch($p, {credentials:'include'})
      .then(function(r){ return r.text(); })
      .then(function(t){ window.__rcFetch = t; })
      .catch(function(e){ window.__rcFetch = 'RC_ERROR:' + e; });
  } catch (e) { window.__rcFetch = 'RC_ERROR:' + e; }
  return 'started';
})()
""");
    } catch (e) {
      return 'RC_ERROR:' + e.toString();
    }
    for (int i = 0; i < 40; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 250));
      try {
        final dynamic v = await c.evaluateJavascript(
          source: "window.__rcFetch === null ? '' : String(window.__rcFetch)",
        );
        final String out = v == null ? '' : v.toString();
        if (out.isNotEmpty) return out;
      } catch (_) {}
    }
    return 'RC_TIMEOUT';
  }

  /// بعد نجاح الدخول في الصفحة، بناخد الكوكيز والتوكن ونكمل بيهم في التطبيق.
  Future<void> _openHome() async {
    setState(() => _status = 'بنقرا جلسة الدخول من الصفحة…');
    Map<String, String> cookies = <String, String>{};
    String token = _token;
    try {
      final List<Cookie> list = await CookieManager.instance().getCookies(
        url: WebUri(_startUrl),
      );
      for (final Cookie c in list) {
        cookies[c.name] = c.value;
      }
    } catch (_) {}
    try {
      final InAppWebViewController? c = _web;
      if (c != null) {
        final dynamic t = await c.evaluateJavascript(source: r'''
(function(){
  var t = document.getElementById('_sessionTOKEN');
  if (t && t.value) return t.value;
  if (window._sessionTOKEN) return String(window._sessionTOKEN);
  var m = document.documentElement.outerHTML.match(/_sessionTOKEN[^A-Za-z0-9]{1,4}([A-Za-z0-9]{6,})/);
  return m ? m[1] : '';
})()
''');
        token = t.toString();
      }
    } catch (_) {}
    if (!mounted) return;
    final ZteClient client = ZteClient(
      widget.address,
      scheme: _https ? 'https' : 'http',
    );
    client.adoptSession(cookies: cookies, sessionToken: token);
    // الأهم: طلبات البيانات بتتبعت من جوه الصفحة نفسها، فبتاخد جلسة الراوتر
    // الحقيقية بدل ما نحاول ننقلها.
    client.webFetch = _webFetch;
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => HomeScreen(client: client)),
    );
    setState(() {
      _status = 'اتفتحت الشاشة الرئيسية بجلسة الصفحة (' +
          cookies.length.toString() +
          ' كوكي' +
          (token.isEmpty ? ' · توكن: مفيش' : ' · توكن: موجود') +
          ').';
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('دخول من صفحة الراوتر')),
      body: Column(
        children: <Widget>[
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_startUrl)),
              initialSettings: InAppWebViewSettings(
                javaScriptEnabled: true,
                domStorageEnabled: true,
                javaScriptCanOpenWindowsAutomatically: false,
              ),
              onWebViewCreated: (InAppWebViewController controller) {
                _web = controller;
              },
              onReceivedServerTrustAuthRequest: (InAppWebViewController controller,
                  URLAuthenticationChallenge challenge) async {
                // شهادة الراوتر موقّعة من نفسه، فلازم نقبلها وإلا الصفحة مش هتفتح.
                return ServerTrustAuthResponse(
                  action: ServerTrustAuthResponseAction.PROCEED,
                );
              },
              onReceivedError: (InAppWebViewController controller,
                  WebResourceRequest request, WebResourceError error) async {
                if (request.isForMainFrame == false) return;
                if (!mounted) return;
                setState(() => _status = 'الصفحة مكتبتش: ' + error.description);
              },
              onLoadStop: (InAppWebViewController controller, WebUri? url) async {
                await _readState();
                await _checkSession();
              },
            ),
          ),
          Material(
            color: theme.colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Text(
                    _status,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                  if (_url.isNotEmpty)
                    Text(
                      _url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                    ),
                  Text(
                    'توكن الصفحة: ' +
                        (_token.isEmpty
                            ? 'مفيش'
                            : _token.substring(0, _token.length < 8 ? _token.length : 8) + '…'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                  ),
                  if (_probeUrl.isNotEmpty)
                    Text(
                      'طلب الفحص: ' + _probeUrl,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 9, fontFamily: 'monospace'),
                    ),
                  if (_tokenSources.isNotEmpty)
                    Text(
                      _tokenSources,
                      maxLines: 4,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 9, fontFamily: 'monospace'),
                    ),
                  if (_probeWith.isNotEmpty)
                    Text(
                      'مع التوكن: ' + _probeWith,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 9, fontFamily: 'monospace'),
                    ),
                  if (_probeWithout.isNotEmpty)
                    Text(
                      'من غير توكن: ' + _probeWithout,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 9, fontFamily: 'monospace'),
                    ),
                  if (!_loggedIn) ...<Widget>[
                    const SizedBox(height: 6),
                    FilledButton.icon(
                      onPressed: _busy ? null : _prefill,
                      icon: const Icon(Icons.keyboard),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 10),
                        child: Text('١. املأ الاسم والباسورد', style: TextStyle(fontSize: 16)),
                      ),
                    ),
                    const SizedBox(height: 6),
                    OutlinedButton.icon(
                      onPressed: _dumpFields,
                      icon: const Icon(Icons.list_alt),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 8),
                        child: Text('٢. خانات الصفحة (صوّرها)', style: TextStyle(fontSize: 15)),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '٣. دوس زرار الدخول اللي في صفحة الراوتر فوق بنفسك',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 4),
                  if (_loggedIn) ...<Widget>[
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _openHome,
                        icon: const Icon(Icons.dashboard),
                        label: const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text('افتح الشاشة الرئيسية', style: TextStyle(fontSize: 17)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    spacing: 8,
                    children: <Widget>[
                      TextButton(
                        onPressed: _readState,
                        child: const Text('اقرأ الحالة'),
                      ),
                      TextButton(
                        onPressed: () => _open(https: !_https),
                        child: Text(_https ? 'افتح بـ http' : 'افتح بـ https'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
