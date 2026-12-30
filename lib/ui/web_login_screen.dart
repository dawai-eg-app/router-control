import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../zte/zte_client.dart';
import 'home_screen.dart';

/// صفحة دخول الراوتر نفسها جوه التطبيق.
/// إحنا مش بنقلّد الطلب: بنملا الخانتين في صفحة ZTE وندوس زرار الدخول بتاعها،
/// فهي اللي بتحسب البصمة وتبعت الطلب بالكوكيز والترويسات الصح. مرة واحدة بس.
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
  bool _https = false;
  bool _attempted = false;
  bool _busy = false;
  bool _loggedIn = false;
  String _status = 'الصفحة بتحمّل…';
  String _url = '';
  String _tokenSnippet = '';
  String _detail = '';

  String get _startUrl => (_https ? 'https' : 'http') + '://' + widget.address + '/';

  Future<void> _open({bool https = false}) async {
    final InAppWebViewController? c = _web;
    setState(() {
      _https = https;
      _status = 'بيفتح ' + _startUrl + ' …';
      _detail = '';
    });
    if (c == null) return;
    await c.loadUrl(urlRequest: URLRequest(url: WebUri(_startUrl)));
  }

  Future<void> _readState({bool afterAttempt = false}) async {
    final InAppWebViewController? c = _web;
    if (c == null) return;
    const String js = '''
(function(){
  var html = document.documentElement ? document.documentElement.outerHTML : '';
  var i = html.indexOf('_sessionTOKEN');
  var snip = i >= 0 ? html.substring(Math.max(0, i - 200), Math.min(html.length, i + 200)) : '';
  var errEl = document.querySelector('#login_err, .login_err, .error, #errMsg, .errmsg');
  var err = errEl ? (errEl.innerText || '').trim() : '';
  var bodyText = document.body ? (document.body.innerText || '') : '';
  var m = bodyText.match(/You have login failed[^\\n]*/);
  var hidden = [];
  var inputs = document.querySelectorAll('input[type=hidden]');
  for (var k = 0; k < inputs.length && k < 12; k++) {
    hidden.push((inputs[k].name || inputs[k].id || '?') + '=' + (inputs[k].value || ''));
  }
  return JSON.stringify({
    url: location.href,
    hasPassword: !!document.getElementById('Frm_Password'),
    hasUser: !!document.getElementById('Frm_Username'),
    err: err,
    failMsg: m ? m[0] : '',
    snip: snip,
    title: document.title,
    cookieLen: (document.cookie || '').length,
    htmlLen: html.length,
    hidden: hidden
  });
})()
''';
    String raw = '';
    try {
      raw = (await c.evaluateJavascript(source: js)).toString();
    } catch (e) {
      raw = '';
    }
    Map<String, dynamic> info = <String, dynamic>{};
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map) info = Map<String, dynamic>.from(decoded);
    } catch (_) {}
    if (!mounted) return;
    final String url = info['url']?.toString() ?? '';
    final String snip = info['snip']?.toString() ?? '';
    final String err = (info['err'] ?? '').toString();
    final String failMsg = (info['failMsg'] ?? '').toString();
    final bool hasPassword = info['hasPassword'] == true;
    final String hidden = (info['hidden'] is List)
        ? (info['hidden'] as List).map((dynamic e) => e.toString()).join(' · ')
        : '';
    final String htmlLen = (info['htmlLen'] ?? '').toString();
    setState(() {
      if (url.isNotEmpty) _url = url;
      if (snip.isNotEmpty) _tokenSnippet = snip;
      _detail = <String>[
        if (htmlLen.isNotEmpty) 'حجم الصفحة: ' + htmlLen + ' حرف',
        if (hidden.isNotEmpty) 'الحقول المخفية: ' + hidden,
      ].join('\n');
      if (!afterAttempt) {
        _status = hasPassword
            ? 'صفحة الدخول ظاهرة. دوس «سجّل الدخول مرة واحدة».'
            : 'الصفحة ظاهرة، بس مش صفحة دخول.';
        return;
      }
      if (!hasPassword) {
        _loggedIn = true;
        _status = 'تم الدخول. الصفحة اللي ظهرت مش صفحة دخول.';
      } else {
        _status = 'الدخول فشل: صفحة الدخول ظهرت تاني.';
      }
      if (failMsg.isNotEmpty) _status += '\nالراوتر بيقول: ' + failMsg;
      if (err.isNotEmpty) _status += '\nرسالة في الصفحة: ' + err;
    });
  }

  Future<void> _attemptLogin() async {
    final InAppWebViewController? c = _web;
    if (c == null || _attempted || _busy) return;
    setState(() {
      _busy = true;
      _attempted = true;
      _status = 'بيملا الخانتين ويدوس زرار الدخول بتاع الصفحة…';
    });
    final String userJs = jsonEncode(widget.username);
    final String passJs = jsonEncode(widget.password);
    final String js = '''
(function(){
  var u = document.getElementById('Frm_Username');
  var p = document.getElementById('Frm_Password');
  if (!u || !p) return 'no-form';
  u.value = $userJs;
  p.value = $passJs;
  u.dispatchEvent(new Event('input', {bubbles:true}));
  p.dispatchEvent(new Event('input', {bubbles:true}));
  p.dispatchEvent(new Event('change', {bubbles:true}));
  var b = document.querySelector('#loginBtn, .loginBtn, input[type=submit], button[type=submit], button[onclick*="login"], a[onclick*="login"], input[type=button]');
  if (b) { b.click(); return 'clicked'; }
  var f = document.forms && document.forms.length ? document.forms[0] : null;
  if (f) { f.submit(); return 'submitted'; }
  return 'no-button';
})()
''';
    String res = '';
    try {
      res = (await c.evaluateJavascript(source: js)).toString();
    } catch (e) {
      res = 'js-error';
    }
    await Future<void>.delayed(const Duration(seconds: 6));
    if (!mounted) return;
    setState(() => _busy = false);
    await _readState(afterAttempt: true);
    if (!mounted) return;
    if (res == 'no-form' || res == 'no-button') {
      setState(() => _status = 'ملقيناش خانة أو زرار الدخول في الصفحة (' + res + '). الصفحة اللي ظاهرة مش زي المتوقع.');
    }
  }

  /// بعد نجاح الدخول في الصفحة، بناخد الكوكيز والتوكن ونكمل بيهم في التطبيق.
  Future<void> _openHome() async {
    setState(() => _status = 'بنقرا جلسة الدخول من الصفحة…');
    Map<String, String> cookies = <String, String>{};
    String token = '';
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
        final String js = '''
(function(){
  var t = document.getElementById('_sessionTOKEN');
  return t ? (t.value || '') : '';
})()
''';
        token = (await c.evaluateJavascript(source: js)).toString();
      }
    } catch (_) {}
    if (!mounted) return;
    final ZteClient client = ZteClient(
      widget.address,
      scheme: _https ? 'https' : 'http',
    );
    client.adoptSession(cookies: cookies, sessionToken: token);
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
                mediaPlaybackRequiresUserGesture: true,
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
                if (request.isForMainFrame != true) return;
                if (!mounted) return;
                setState(() {
                  _status = 'الصفحة مكتبتش: ' + error.description;
                });
              },
              onLoadStop: (InAppWebViewController controller, WebUri? url) async {
                await _readState(afterAttempt: _attempted);
              },
            ),
          ),
          Container(
            width: double.infinity,
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text('النتيجة',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                const SizedBox(height: 4),
                SelectableText(_status, style: const TextStyle(fontSize: 13)),
                if (_url.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  SelectableText('العنوان: ' + _url,
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
                ],
                if (_detail.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 4),
                  SelectableText(_detail, style: const TextStyle(fontSize: 10)),
                ],
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: (_attempted || _busy) ? null : _attemptLogin,
                        icon: const Icon(Icons.login),
                        label: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(_attempted ? 'المحاولة اتستخدمت' : 'سجّل الدخول مرة واحدة'),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: <Widget>[
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _readState(afterAttempt: _attempted),
                        child: const Text('اقرأ حالة الصفحة'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => _open(https: !_https),
                        child: Text(_https ? 'افتح بـ http' : 'افتح بـ https'),
                      ),
                    ),
                  ],
                ),
                if (_loggedIn) ...<Widget>[
                  const SizedBox(height: 6),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonal(
                      onPressed: _openHome,
                      child: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 6),
                        child: Text('افتح الشاشة الرئيسية بجلسة الصفحة'),
                      ),
                    ),
                  ),
                ],
                if (_tokenSnippet.isNotEmpty) ...<Widget>[
                  const SizedBox(height: 6),
                  const Text('HTML حوالي _sessionTOKEN:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  SelectableText(
                    _tokenSnippet,
                    style: const TextStyle(fontSize: 9, fontFamily: 'monospace'),
                  ),
                ],
                const SizedBox(height: 4),
                const Text(
                  'محاولة واحدة بس: الراوتر بيقفل الحساب دقيقة بعد محاولتين. الصفحة اللي فوق هي صفحة الراوتر نفسه.',
                  style: TextStyle(fontSize: 10),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
