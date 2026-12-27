import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../zte/zte_client.dart';
import 'home_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final TextEditingController _address = TextEditingController(text: '192.168.1.1');
  final TextEditingController _user = TextEditingController(text: 'admin');
  final TextEditingController _password = TextEditingController();

  bool _busy = false;
  bool _advanced = false;
  bool _locked = false;
  String? _error;
  ZteClient? _client;
  String _clientAddress = '';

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
      setState(() {
        _error = e.toString();
        _locked = locked || (_client?.lockout ?? false);
      });
    } finally {
      _password.clear();
      if (mounted) setState(() => _busy = false);
    }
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
                  TextField(
                    controller: _address,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                    ],
                    decoration: const InputDecoration(
                      labelText: 'عنوان IPv4 المحلي للراوتر',
                      hintText: '192.168.1.1',
                      border: OutlineInputBorder(),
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
                  if (_advanced)
                    TextField(
                      controller: _user,
                      decoration: const InputDecoration(
                        labelText: 'اسم المستخدم',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  if (_error != null) ...<Widget>[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.errorContainer,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(_error!, style: TextStyle(color: theme.colorScheme.onErrorContainer)),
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
