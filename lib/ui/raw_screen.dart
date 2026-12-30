import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../zte/models.dart';
import '../zte/scrubber.dart';
import '../zte/zte_client.dart';
import 'home_screen.dart';

class RawScreen extends StatefulWidget {
  const RawScreen({super.key, required this.client});

  final ZteClient client;

  @override
  State<RawScreen> createState() => _RawScreenState();
}

class _RawScreenState extends State<RawScreen> {
  final TextEditingController _tag = TextEditingController(text: 'accessdev_ssiddev_lua.lua');
  final TextEditingController _inst = TextEditingController(text: 'OBJ_ACCESSDEV_ID');
  final TextEditingController _view = TextEditingController();

  bool _busy = false;
  ProbeResult? _result;

  static const MethodChannel _channel = MethodChannel('router_control/system');
  String _savedPath = '';

  bool _readingLogin = false;

  final TextEditingController _user = TextEditingController(text: 'admin');
  final TextEditingController _pass = TextEditingController();
  bool _loggingIn = false;
  String _loginStatus = '';

  /// محاولة دخول واحدة بس من هنا، بنفس ترتيب الطلب اللي صفحة الراوتر بتستخدمه.
  Future<void> _tryLogin() async {
    if (_loggingIn) return;
    final String user = _user.text.trim();
    final String pass = _pass.text;
    if (user.isEmpty || pass.isEmpty) {
      _snack('اكتب اسم المستخدم والباسورد الأول.');
      return;
    }
    setState(() {
      _loggingIn = true;
      _loginStatus = 'بيجرّب دخول واحد…';
    });
    String status;
    try {
      await widget.client.login(username: user, password: pass);
      status = 'تم الدخول. الراوتر قبل البيانات.';
    } on ZteException catch (e) {
      status = e.message;
    } catch (e) {
      status = 'فشل: ' + e.toString();
    }
    _pass.clear();
    if (!mounted) return;
    setState(() {
      _loggingIn = false;
      _loginStatus = status;
    });
  }

  void _openHome() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => HomeScreen(client: widget.client)),
    );
  }

  /// بيقرا صفحة الدخول ويستخرج كود التشفير (من غير أي محاولة دخول).
  Future<void> _readLoginPage() async {
    setState(() => _readingLogin = true);
    try {
      await widget.client.readLoginPageHints();
    } catch (e) {
      _snack('فشل: ' + e.toString());
    }
    if (!mounted) return;
    setState(() => _readingLogin = false);
  }

  /// بيشارك الملف المحفوظ (زرار منفصل).
  Future<void> _shareSaved() async {
    if (_savedPath.isEmpty) {
      await _saveHomePage();
      return;
    }
    try {
      final String? r = await _channel.invokeMethod<String>('shareFile', <String, String>{
        'path': _savedPath,
        'mime': 'text/html',
      });
      _snack(r == null || r.isEmpty ? 'المشاركة مش متاحة على الجهاز ده.' : r);
    } catch (e) {
      _snack('المشاركة فشلت: ' + e.toString());
    }
  }

  /// بيحفظ صفحة الراوتر الرئيسية كملف ويشاركها.
  Future<void> _saveHomePage() async {
    final String html = widget.client.homeHtml;
    if (html.isEmpty) {
      _snack('لسه مفيش صفحة متقراة. افتح تاب الأجهزة الأول أو استنى التحديث.');
      return;
    }
    try {
      final String path = Directory.systemTemp.path + '/router_home_page.html';
      final File f = File(path);
      await f.writeAsString(html);
      _savedPath = path;
      String shared = '';
      try {
        final String? r = await _channel.invokeMethod<String>('shareFile', <String, String>{
          'path': path,
          'mime': 'text/html',
        });
        shared = r ?? '';
      } catch (_) {
        shared = '';
      }
      _snack('اتحفظت: ' + path + (shared.isEmpty ? '' : ' · ' + shared));
    } catch (e) {
      _snack('مقدرناش نحفظ الملف: ' + e.toString());
    }
  }

  Future<void> _copyHints() async {
    final List<String> lines = <String>[
      ...widget.client.deviceProbe,
      if (widget.client.pagePaths.isNotEmpty) '--- مسارات من الصفحة ---',
      ...widget.client.pagePaths,
      if (widget.client.pageHints.isNotEmpty) '--- مقتطفات ---',
      ...widget.client.pageHints,
    ];
    await Clipboard.setData(ClipboardData(text: lines.join('\n')));
    _snack('اتنسخ.');
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  static const List<String> _candidates = <String>[
    'accessdev_ssiddev_lua.lua',
    'accessdev_landevs_lua.lua',
    'dsl_interface_status_lua.lua',
    'status_lua.lua',
    'devinfo_lua.lua',
    'wlan_basic_lua.lua',
    'wlan_multi_ssid_lua.lua',
    'firewall_parentctrl_lua.lua',
    'wlan_status_lua.lua',
    'wlan_ssid_status_lua.lua',
    'traffic_statistics_lua.lua',
    'wan_statistics_lua.lua',
    'accessdev_statistics_lua.lua',
    'eth_interface_status_lua.lua',
    'qos_global_lua.lua',
    'qos_classification_lua.lua',
    'qos_policing_lua.lua',
    'sntp_lua.lua',
  ];

  @override
  void dispose() {
    _tag.dispose();
    _inst.dispose();
    _view.dispose();
    _user.dispose();
    _pass.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    setState(() => _busy = true);
    final ProbeResult r = await widget.client.probe(
      _tag.text.trim(),
      view: _view.text.trim().isEmpty ? null : _view.text.trim(),
      instId: _inst.text.trim().isEmpty ? null : _inst.text.trim(),
    );
    if (!mounted) return;
    setState(() {
      _result = r;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('فحص الراوتر')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          const Text('الشاشة دي بتسأل الراوتر عن بياناته وبتعرض الرد، عشان نساعدك لو حاجة مش ظاهرة. مفيش أي تغيير في إعدادات الراوتر من هنا.'),
          const SizedBox(height: 6),
          const Text('الردود الخام بتتشال منها الأسماء والماكات وأرقام الأجهزة تلقائيًا. الباسورد نفسه مش بيتعرض في أي مكان، اللي بيتبعت للراوتر بصمة منه بس.'),
          const SizedBox(height: 8),
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHigh,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('محاولة دخول واحدة',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                  const SizedBox(height: 4),
                  const Text(
                    'النسخة دي بتسمح بمحاولة واحدة بس، عشان الراوتر بيعمل قفل بعد محاولتين. اتأكد من الباسورد قبل ما تدوس.',
                    style: TextStyle(fontSize: 11),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _user,
                    decoration: const InputDecoration(
                      labelText: 'اسم المستخدم',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: _pass,
                    obscureText: true,
                    decoration: const InputDecoration(
                      labelText: 'الباسورد',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _loggingIn ? null : _tryLogin,
                      icon: const Icon(Icons.login),
                      label: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(_loggingIn ? 'بيجرّب…' : 'جرّب دخول واحد'),
                      ),
                    ),
                  ),
                  if (_loginStatus.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    Text(_loginStatus,
                        style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  ],
                  if (widget.client.lastTokenText.isNotEmpty ||
                      widget.client.lastHash.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    Text(
                      '_sessionTOKEN اللي اتبعت: ' +
                          (widget.client.lastSessionTokenSent.isEmpty
                              ? '(فاضي)'
                              : widget.client.lastSessionTokenSent),
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                  ],
                  if (widget.client.lastHash.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 10),
                    const Text('التوكن اللي الراوتر رجّعه:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    SelectableText(
                      widget.client.lastTokenText,
                      style: const TextStyle(
                          fontSize: 22, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                    ),
                    const SizedBox(height: 10),
                    const Text('البصمة اللي اتبعتت للراوتر:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                    SelectableText(
                      widget.client.lastHash,
                      style: const TextStyle(
                          fontSize: 20, fontWeight: FontWeight.bold, fontFamily: 'monospace'),
                    ),
                  ],
                  if (widget.client.isLoggedIn) ...<Widget>[
                    const SizedBox(height: 8),
                    OutlinedButton(
                      onPressed: _openHome,
                      child: const Text('افتح الشاشة الرئيسية'),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          Card(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  const Text('قراءة الصفحة الرئيسية', style: TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  if (widget.client.deviceProbe.isNotEmpty)
                    SelectableText(
                      widget.client.deviceProbe.join('\n'),
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                    ),
                  if (widget.client.pagePaths.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text('مسارات مقترحة من الصفحة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    SelectableText(
                      widget.client.pagePaths.join('\n'),
                      style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                    ),
                  ],
                  if (widget.client.loginTrace.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text('تبادل الدخول:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    SelectableText(
                      widget.client.loginTrace.join('\n'),
                      style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                    ),
                    if (widget.client.loginSentBody.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      const Text('جسم طلب الدخول (بالبصمة مش الباسورد):',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      SelectableText(
                        widget.client.loginSentBody,
                        style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                      ),
                    ],
                    if (widget.client.cookieLog.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 4),
                      const Text('Set-Cookie من الراوتر:',
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      SelectableText(
                        widget.client.cookieLog.join('\n'),
                        style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                      ),
                    ],
                  ],
                  const SizedBox(height: 10),
                  FilledButton.icon(
                    onPressed: _readingLogin ? null : _readLoginPage,
                    icon: const Icon(Icons.code),
                    label: Text(_readingLogin ? 'بيقرا…' : 'اقرأ كود صفحة الدخول'),
                  ),
                  if (widget.client.loginHiddenFields.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text('الحقول المخفية في الفورم:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    SelectableText(
                      widget.client.loginHiddenFields.join('\n'),
                      style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                    ),
                  ],
                  if (widget.client.loginScriptFiles.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 4),
                    Text('ملفات JS: ' + widget.client.loginScriptFiles.join(' , '),
                        style: const TextStyle(fontSize: 10)),
                  ],
                  if (widget.client.loginPageJs.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text('كود صفحة الدخول:',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    SelectableText(
                      widget.client.loginPageJs,
                      style: const TextStyle(fontSize: 9, fontFamily: 'monospace'),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Text('توكن الجلسة: ' + widget.client.tokenShort,
                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                  Text('مصدره: ' + widget.client.tokenSource,
                      style: const TextStyle(fontSize: 11)),
                  if (widget.client.rawBodies.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text('رد الراوتر الخام (زي ما هو):',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    ...widget.client.rawBodies.map((String body) => Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: SelectableText(
                            body,
                            style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                          ),
                        )),
                  ],
                  if (widget.client.pageHints.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    const Text('مقتطفات من الصفحة الرئيسية:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    SelectableText(
                      widget.client.pageHints.join('\n\n'),
                      style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: _saveHomePage,
                          icon: const Icon(Icons.save_alt),
                          label: const Text('احفظ صفحة الراوتر'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _shareSaved,
                        child: const Text('شارك الملف'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: <Widget>[
                      OutlinedButton(
                        onPressed: _copyHints,
                        child: const Text('انسخ المقتطفات'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 8),
          if (SecurityDiagnostics.events.isNotEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    const Text('سجل الأمان (في الذاكرة فقط)'),
                    const SizedBox(height: 4),
                    ...SecurityDiagnostics.events.map((String event) => Text(event)),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 12),
          TextField(
            controller: _tag,
            decoration: const InputDecoration(labelText: 'اسم الصفحة', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _inst,
            decoration: const InputDecoration(labelText: 'كود الجهاز (اختياري)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _view,
            decoration: const InputDecoration(labelText: 'صفحة العرض (اختياري)', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: _candidates
                .map((String c) => ActionChip(
                      label: Text(c, style: const TextStyle(fontSize: 11)),
                      onPressed: () => setState(() => _tag.text = c),
                    ))
                .toList(),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _busy ? null : _run,
            child: _busy
                ? const SizedBox(height: 18, width: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('اقرأ من الراوتر'),
          ),
          const SizedBox(height: 12),
          if (_result != null) ...<Widget>[
            Row(
              children: <Widget>[
                Icon(_result!.ok ? Icons.check_circle : Icons.error, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(_result!.tag, style: const TextStyle(fontWeight: FontWeight.bold))),
                IconButton(
                  icon: const Icon(Icons.copy),
                  tooltip: 'نسخ',
                  onPressed: () => Clipboard.setData(ClipboardData(text: Scrubber.scrub(_result!.body))),
                ),
              ],
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              color: Theme.of(context).colorScheme.surfaceContainerHighest,
              child: SelectableText(
                Scrubber.scrub(_result!.body),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 11),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
