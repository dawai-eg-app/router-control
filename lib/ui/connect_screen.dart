import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../net/device_gateway.dart';
import '../net/gateway_finder.dart';
import '../net/local_net.dart';
import '../net/router_models.dart';
import '../zte/zte_client.dart';
import 'home_screen.dart';
import 'raw_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _user = TextEditingController(text: 'admin');
  final TextEditingController _password = TextEditingController();

  final FlutterSecureStorage _store = const FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  bool _busy = false;
  bool _advanced = false;
  bool _locked = false;
  bool _offerOtherAddress = false;
  bool _remember = true;
  bool _autoTried = false;
  bool _discovering = true;
  String? _discoveryNote;
  String? _error;
  String? _detail;
  ZteClient? _client;
  String _clientAddress = '';
  String _clientScheme = 'http';

  @override
  void initState() {
    super.initState();
    _startDiscovery();
  }

  /// المصدر الأول: بوابة الواي فاي من نظام أندرويد. وبعدها آخر عنوان اشتغل،
  /// وبعدها قايمة العناوين المعروفة.
  Future<void> _startDiscovery() async {
    setState(() {
      _discovering = true;
      _discoveryNote = null;
      _detail = null;
    });
    String? saved;
    try {
      saved = await _store.read(key: 'last_router_address');
    } catch (_) {}
    final String? device = await DeviceGateway.read();
    if (!mounted) return;
    if (device != null) _address.text = device;
    final String? found = await GatewayFinder.find(preferred: saved, device: device);
    if (!mounted) return;
    setState(() {
      _discovering = false;
      if (found != null) {
        _address.text = found;
        final int? answeredPort = GatewayFinder.lastPort[found];
        final String via = (device != null && device == found)
            ? 'عنوان الواي فاي'
            : (saved != null && saved == found ? 'آخر عنوان اشتغل' : 'من قايمة العناوين المعروفة');
        final String portNote = answeredPort == null
            ? ''
            : (answeredPort == 80
                ? ' — بيرد على المنفذ 80.'
                : ' — بيرد على المنفذ ' + answeredPort.toString() + ' بس.');
        _discoveryNote = 'الراوتر بيرد على ' + found + ' (' + via + ')' + portNote;
      } else {
        final String head = device != null
            ? 'عنوان الواي فاي: ' + device + '، ومش بيرد.'
            : 'مقدرناش نقرا عنوان الواي فاي من النظام.';
        final List<String> tried = GatewayFinder.lastTried;
        _discoveryNote = tried.isEmpty
            ? head + ' ومفيش شبكة محلية على الموبايل؛ اتأكد إن الواي فاي شغال، واكتب العنوان من لابل الراوتر.'
            : head + ' جرّبنا ' + tried.length.toString() +
                ' عنوان على المنافذ 80 و443 و8080: ' + tried.join('، ');
        final Map<String, String> errs = GatewayFinder.lastErrors;
        if (errs.isNotEmpty) {
          final String firstIp = errs.keys.first;
          _detail = 'آخر خطأ على ' + firstIp + ': ' + (errs[firstIp] ?? '');
        }
      }
    });
    if (!_autoTried) {
      _autoTried = true;
      await _tryStoredPassword();
    }
  }

  /// لو فيه باسورد محفوظ، بندخل بيه مرة واحدة بس.
  Future<void> _tryStoredPassword() async {
    String? stored;
    try {
      stored = await _store.read(key: 'admin_password');
    } catch (_) {}
    if (stored == null || stored.isEmpty) return;
    if (!mounted || _busy || _locked) return;
    setState(() {
      _password.text = stored!;
      _remember = true;
    });
    await _connect();
  }

  Future<void> _forgetPassword() async {
    try {
      await _store.delete(key: 'admin_password');
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _password.clear();
      _remember = false;
      _discoveryNote = 'الباسورد المحفوظ اتمسح من الجهاز.';
    });
  }

  /// بيقرا عنوان الواي فاي تاني، عشان المستخدم يشوفه بعينه قبل ما يدوس دخول.
  /// بيفتح شاشة القراءة والتشخيص من غير أي دخول.
  void _openDiagnostics() {
    String address = '';
    try {
      address = ZteClient.normalizeRouterIpv4(_address.text);
    } on FormatException {
      address = '';
    }
    if (address.isEmpty && GatewayFinder.lastTried.isNotEmpty) {
      address = GatewayFinder.lastTried.first;
    }
    if (address.isEmpty) address = '192.168.1.1';
    final String scheme = GatewayFinder.lastScheme[address] ?? 'http';
    final ZteClient client = ZteClient(address, scheme: scheme);
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => RawScreen(client: client)),
    );
  }

  Future<void> _readDeviceAddress() async {
    setState(() => _discovering = true);
    final String? device = await DeviceGateway.read();
    if (!mounted) return;
    setState(() {
      _discovering = false;
      if (device != null) {
        _address.text = device;
        _discoveryNote = 'عنوان الواي فاي من الموبايل: ' + device + ' — عدّله لو مختلف.';
      } else {
        _discoveryNote = DeviceGateway.lastError != null
            ? 'قراءة عنوان الواي فاي فشلت: ' + DeviceGateway.lastError!
            : 'النظام مرجّعش عنوان بوابة. اكتب العنوان من لابل الراوتر.';
      }
    });
  }

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.clear();
    _password.dispose();
    _client?.close();
    super.dispose();
  }

  Future<void> _connect() async {
    if (!kLoginEnabled) {
      setState(() {
        _error = 'النسخة دي بتقرا بس: مفيش محاولة دخول، عشان الراوتر بيعمل قفل بعد محاولتين. '
            'دوس زرار «فحص الراوتر» اللي فوق، وبعدين «اقرأ كود صفحة الدخول»، وابعت الصورة.';
        _detail = null;
        _offerOtherAddress = false;
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
      _detail = null;
    });

    try {
      final String address = ZteClient.normalizeRouterIpv4(_address.text);
      final String scheme = GatewayFinder.lastScheme[address] ?? 'http';
      if (_client == null ||
          _clientAddress != address ||
          _clientScheme != scheme ||
          _client!.isClosed) {
        _client?.close();
        _client = ZteClient(address, scheme: scheme);
        _clientAddress = address;
        _clientScheme = scheme;
      }
      final ZteClient client = _client!;
      await client.login(username: _user.text.trim(), password: _password.text);
      try {
        await _store.write(key: 'last_network_prefix', value: LocalNet.subnetOf(address));
        await _store.write(key: 'last_router_address', value: address);
        if (_remember) {
          await _store.write(key: 'admin_password', value: _password.text);
        } else {
          await _store.delete(key: 'admin_password');
        }
      } catch (_) {}
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => HomeScreen(client: client)),
      );
    } on FormatException {
      SecurityDiagnostics.recordBlockedAddress();
      if (mounted) {
        setState(() => _error = 'اكتب عنوان IPv4 خاص بالشبكة المحلية فقط، مثل 192.168.1.1.');
      }
    } catch (e) {
      if (!mounted) return;
      final bool locked = e is ZteException && e.locked;
      if (e is ZteException && e.authFailure) {
        // الراوتر رد فعلًا ورفض الباسورد: ده مش فشل شبكة، ومفيش داعي نغيّر العنوان.
        try {
          await _store.delete(key: 'admin_password');
        } catch (_) {}
        if (!mounted) return;
        setState(() {
          _locked = locked;
          _offerOtherAddress = false;
          _error = e.message +
              '\nالراوتر موجود ورد على الطلب، بس رفض الباسورد.\n'
                  'الافتراضي على راوترات ZTE غالبًا admin / admin، أو الباسورد اللي على استيكر الراوتر. '
                  'الراوتر بيعمل قفل بعد محاولتين غلط، فخد وقتك قبل ما تجرّب تاني.\n'
                  'لو كان فيه باسورد محفوظ على الجهاز، اتمسح عشان تكتبه من جديد.';
          _detail = _technical(e.detail);
        });
      } else if (locked) {
        setState(() {
          _error = e.toString();
          _locked = true;
          _offerOtherAddress = false;
          _detail = _technical(e.detail);
        });
      } else {
        await _diagnoseFailure(_address.text.trim(), e);
      }
    } finally {
      _password.clear();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// تفاصيل تقنية موحّدة: كود الرد والعنوان والموديل لو معروفين.
  String _technical(String? base) {
    final List<String> parts = <String>[];
    if (base != null && base.isNotEmpty) parts.add(base);
    final String? exchange = _client?.lastExchange;
    if (exchange != null && exchange.isNotEmpty) parts.add('آخر تبادل: ' + exchange);
    final String? model = _client?.model;
    if (model != null && model.isNotEmpty) parts.add('الموديل: ' + model);
    if (SecurityDiagnostics.events.isNotEmpty) {
      parts.add('آخر حدث: ' + SecurityDiagnostics.events.last);
    }
    return parts.join('\n');
  }

  /// بيفرّق بين: مش على شبكة البيت خالص، أو على شبكة البيت والراوتر مش بيرد.
  Future<void> _diagnoseFailure(String rawAddress, Object error) async {
    // لو الاستثناء نفسه عنده سبب واضح (timeout / socket / tls / تحويل مرفوض)،
    // بنعرضه هو بدل الرسالة العامة.
    if (error is ZteException && error.detail != null) {
      final String tech = _technical(error.detail);
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _detail = tech;
        _offerOtherAddress = true;
      });
      return;
    }
    final String detail = error is ZteException && error.detail != null
        ? error.detail!
        : error.toString();
    String address = rawAddress;
    try {
      address = ZteClient.normalizeRouterIpv4(rawAddress);
    } catch (_) {}
    final List<String> subnets = await LocalNet.privateSubnets();
    final String target = LocalNet.subnetOf(address);
    String? lastPrefix;
    try {
      lastPrefix = await _store.read(key: 'last_network_prefix');
    } catch (_) {}
    if (!mounted) return;

    if (subnets.isEmpty) {
      setState(() {
        _offerOtherAddress = false;
        _error = 'إنت مش متصل بشبكة البيت. التطبيق مش شايف أي شبكة محلية على الموبايل. '
            'فعّل الواي فاي واتصل بشبكة البيت، وبعدها جرّب تاني.';
        _detail = detail;
      });
      return;
    }

    if (target.isNotEmpty && !subnets.contains(target)) {
      final String now = subnets.map((String s) => '$s.x').join(' أو ');
      final bool differentFromLast = lastPrefix != null &&
          lastPrefix.isNotEmpty &&
          !subnets.contains(lastPrefix);
      setState(() {
        _offerOtherAddress = true;
        _error = 'إنت على شبكة تانية، مش الشبكة اللي فيها الراوتر $address.\n'
            'شبكتك الحالية: $now.'
            '${differentFromLast ? '\nودي مش زي آخر شبكة اتصلت منها ($lastPrefix.x).' : ''}'
            '\nاتصل بشبكة البيت، أو جرّب عنوان الراوتر في الشبكة اللي انت عليها.';
        _detail = detail;
      });
      return;
    }

    setState(() {
      _offerOtherAddress = true;
      _error = 'الراوتر مش موجود.\n'
          'جرّبنا العنوان $address والموبايل على نفس الشبكة ($target.x)، '
          'بس مفيش رد.\n'
          'اتأكد إن الواي فاي متصل بشبكة البيت، وإن العنوان هو اللي على لابل الراوتر '
          '(مش كل الراوترات 192.168.1.1)، وبعدها جرّب تاني.';
      _detail = detail + '\nالطلب: http://' + address + ':80/';
    });
  }

  Future<void> _pickOtherAddress() async {
    final List<String> subnets = await LocalNet.privateSubnets();
    final String guess = subnets.isEmpty ? '192.168.1' : subnets.first;
    final List<String> options = <String>[
      '$guess.1',
      ...GatewayFinder.knownOrder,
      ...RouterModels.knownDefaultAddresses(),
    ];
    final List<String> unique = <String>[];
    for (final String o in options) {
      if (!unique.contains(o)) unique.add(o);
    }
    if (!mounted) return;
    final String? picked = await showDialog<String>(
      context: context,
      builder: (BuildContext ctx) => SimpleDialog(
        title: const Text('جرّب عنوان تاني'),
        children: <Widget>[
          const Padding(
            padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              'العنوان بيتكتب من لابل الراوتر. راوترات الفيبر الجديدة (زي هواوي HG8145V5) '
              'عنوانها 192.168.100.1 مش 192.168.1.1. دي الاقتراحات:',
              style: TextStyle(fontSize: 12),
            ),
          ),
          ...unique.map((String o) => SimpleDialogOption(
                onPressed: () => Navigator.pop(ctx, o),
                child: Text(o),
              )),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    setState(() {
      _address.text = picked;
      _error = null;
      _offerOtherAddress = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  Icon(Icons.router, size: 48, color: theme.colorScheme.primary),
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      onPressed: _openDiagnostics,
                      icon: const Icon(Icons.bug_report_outlined, size: 28),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 14),
                        child: Text('فحص الراوتر', style: TextStyle(fontSize: 20)),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'قراءة فقط — من غير أي دخول. جواه زرار «اقرأ كود صفحة الدخول».',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12),
                  ),
                  const SizedBox(height: 16),
                  Text('تحكم الراوتر', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                  const SizedBox(height: 6),
                  Text(
                    'الاتصال محلي بعنوان IPv4 خاص فقط. الاتصال غير مشفّر، فلا تستخدم التطبيق خارج شبكة موثوقة.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                _discovering
                                    ? 'بندوّر على الراوتر على شبكتك…'
                                    : (_address.text.isEmpty
                                        ? 'مفيش عنوان للراوتر'
                                        : 'عنوان الراوتر: ' + _address.text),
                                style: theme.textTheme.titleSmall,
                              ),
                              if (_discoveryNote != null) ...<Widget>[
                                const SizedBox(height: 4),
                                Text(_discoveryNote!, style: theme.textTheme.bodySmall),
                              ],
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: _discovering || _busy ? null : _startDiscovery,
                          icon: const Icon(Icons.refresh),
                          tooltip: 'دوّر تاني',
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _address,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'عنوان الراوتر',
                      helperText: 'مقروء من الواي فاي. عدّله لو مختلف عن اللي على لابل الراوتر.',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        onPressed: _discovering || _busy ? null : _readDeviceAddress,
                        icon: const Icon(Icons.settings_ethernet),
                        label: const Text('اقرأ العنوان تاني'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _password,
                    obscureText: true,
                    enabled: !_locked,
                    decoration: const InputDecoration(
                      labelText: 'باسورد الأدمن',
                      helperText: 'لا يُحفظ على الجهاز، ويُستخدم للجلسة الحالية فقط.',
                      border: OutlineInputBorder(),
                    ),
                    onSubmitted: (_) => _busy ? null : _connect(),
                  ),
                  CheckboxListTile(
                    value: _remember,
                    onChanged: _locked
                        ? null
                        : (bool? v) => setState(() => _remember = v ?? false),
                    title: const Text('احفظ الباسورد على الجهاز'),
                    subtitle: const Text(
                      'بيتخزن مشفّر على الموبايل (Keystore) وبس، ومش بيتكتب في أي لوج ولا في النسخ الاحتياطي.',
                    ),
                    controlAffinity: ListTileControlAffinity.leading,
                    contentPadding: EdgeInsets.zero,
                  ),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton.icon(
                      onPressed: _busy ? null : _forgetPassword,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('امسح الباسورد المحفوظ'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => setState(() => _advanced = !_advanced),
                      child: Text(_advanced ? 'إخفاء الخيارات' : 'خيارات متقدمة'),
                    ),
                  ),
                  if (_advanced) ...<Widget>[
                    TextField(
                      controller: _user,
                      decoration: const InputDecoration(
                        labelText: 'اسم المستخدم',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer)),
                          if (_detail != null) ...<Widget>[
                            const SizedBox(height: 8),
                            SelectableText(
                              'تفاصيل تقنية: ' + _detail!,
                              style: TextStyle(
                                fontSize: 11,
                                fontFamily: 'monospace',
                                color: theme.colorScheme.onErrorContainer,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: <Widget>[
                        if (_offerOtherAddress)
                          OutlinedButton.icon(
                            onPressed: _pickOtherAddress,
                            icon: const Icon(Icons.swap_horiz),
                            label: const Text('جرّب عنوان تاني'),
                          ),
                        OutlinedButton.icon(
                          onPressed: DeviceGateway.openWifiSettings,
                          icon: const Icon(Icons.wifi),
                          label: const Text('فتح إعدادات الواي فاي'),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _error = null;
                            _detail = null;
                          }),
                          child: const Text('إلغاء'),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: (_busy || _locked) ? null : _connect,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: _busy
                          ? const SizedBox(
                              height: 20,
                              width: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Text('دخول'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
