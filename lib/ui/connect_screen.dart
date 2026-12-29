import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../net/gateway_finder.dart';
import '../net/local_net.dart';
import '../zte/zte_client.dart';
import 'home_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final TextEditingController _address = TextEditingController();
  final TextEditingController _user = TextEditingController(text: 'admin');
  final TextEditingController _password = TextEditingController();

  final FlutterSecureStorage _store = const FlutterSecureStorage();

  bool _busy = false;
  bool _advanced = false;
  bool _locked = false;
  bool _offerOtherAddress = false;
  bool _discovering = true;
  String? _discoveryNote;
  String? _error;
  String? _detail;
  ZteClient? _client;
  String _clientAddress = '';

  @override
  void initState() {
    super.initState();
    _startDiscovery();
  }

  /// بنستخدم آخر عنوان اشتغل، ولو مفيش بندوّر على بوابة الشبكة.
  Future<void> _startDiscovery() async {
    setState(() {
      _discovering = true;
      _discoveryNote = null;
    });
    String? saved;
    try {
      saved = await _store.read(key: 'last_router_address');
    } catch (_) {}
    if (!mounted) return;
    if (saved != null && saved.isNotEmpty) {
      final String last = saved;
      setState(() {
        _address.text = last;
        _discoveryNote = 'بنجرب آخر عنوان اشتغل: ' + last;
      });
    }
    final String? found = await GatewayFinder.find(preferred: saved);
    if (!mounted) return;
    setState(() {
      _discovering = false;
      if (found != null) {
        _address.text = found;
        final int? answeredPort = GatewayFinder.lastPort[found];
        _discoveryNote = (answeredPort != null && answeredPort != 80)
            ? 'الراوتر بيرد على المنفذ ' + answeredPort.toString() + ' — التطبيق بيكلم 80 بس.'
            : 'لقينا الراوتر على ' + found;
      } else {
        final List<String> tried = GatewayFinder.lastTried;
        _discoveryNote = tried.isEmpty
            ? 'ملقيناش أي شبكة على الموبايل. اتأكد إن الواي فاي شغال، أو اكتب العنوان من «خيارات متقدمة».'
            : 'جرّبنا ' + tried.length.toString() + ' عنوان، كلهم مرتين بمهلة ١٥ ثانية: ' + tried.join('، ');
        final Map<String, String> errs = GatewayFinder.lastErrors;
        if (errs.isNotEmpty) {
          final String firstIp = errs.keys.first;
          _detail = 'آخر خطأ على ' + firstIp + ': ' + (errs[firstIp] ?? '');
        }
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
    setState(() {
      _busy = true;
      _error = null;
      _detail = null;
    });

    try {
      final String address = ZteClient.normalizeRouterIpv4(_address.text);
      if (_client == null || _clientAddress != address || _client!.isClosed) {
        _client?.close();
        _client = ZteClient(address);
        _clientAddress = address;
      }
      final ZteClient client = _client!;
      await client.login(username: _user.text.trim(), password: _password.text);
      try {
        await _store.write(key: 'last_network_prefix', value: LocalNet.subnetOf(address));
        await _store.write(key: 'last_router_address', value: address);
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
      if (locked) {
        setState(() {
          _error = e.toString();
          _locked = true;
          _offerOtherAddress = false;
        });
      } else {
        await _diagnoseFailure(_address.text.trim(), e);
      }
    } finally {
      _password.clear();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// بيفرّق بين: مش على شبكة البيت خالص، أو على شبكة البيت والراوتر مش بيرد.
  Future<void> _diagnoseFailure(String rawAddress, Object error) async {
    // لو الاستثناء نفسه عنده سبب واضح (timeout / socket / tls / تحويل مرفوض)،
    // بنعرضه هو بدل الرسالة العامة.
    if (error is ZteException && error.detail != null) {
      final String last = SecurityDiagnostics.events.isEmpty
          ? ''
          : '\nآخر حدث: ' + SecurityDiagnostics.events.last;
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _detail = error.detail! + last;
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
      _error = 'الراوتر مش بيرد على $address. الموبايل على نفس الشبكة ($target.x)، '
          'بس العنوان ده مش بيرد. اتأكد من العنوان من لابل الراوتر، أو جرّب عنوان تاني.';
      _detail = detail + '\nالطلب: http://' + address + ':80/';
    });
  }

  Future<void> _pickOtherAddress() async {
    final List<String> subnets = await LocalNet.privateSubnets();
    final String guess = subnets.isEmpty ? '192.168.1' : subnets.first;
    final List<String> options = <String>[
      '$guess.1',
      '192.168.1.1',
      '192.168.0.1',
      '192.168.8.1',
      '192.168.100.1',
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
              'العنوان بيتكتب من لابل الراوتر. دي العناوين الشائعة على شبكتك:',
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
                  Icon(Icons.router, size: 64, color: theme.colorScheme.primary),
                  const SizedBox(height: 12),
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
                      controller: _address,
                      keyboardType: TextInputType.number,
                      inputFormatters: <TextInputFormatter>[
                        FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                      ],
                      decoration: const InputDecoration(
                        labelText: 'عنوان IPv4 المحلي للراوتر (يدوي)',
                        hintText: '192.168.1.1',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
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
                    if (_offerOtherAddress) ...<Widget>[
                      const SizedBox(height: 8),
                      OutlinedButton.icon(
                        onPressed: _pickOtherAddress,
                        icon: const Icon(Icons.swap_horiz),
                        label: const Text('جرّب عنوان تاني'),
                      ),
                    ],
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
