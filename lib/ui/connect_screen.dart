import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../zte/zte_client.dart';
import 'home_screen.dart';

class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key});

  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  final FlutterSecureStorage _store = const FlutterSecureStorage();
  final TextEditingController _address = TextEditingController(text: 'http://192.168.1.1');
  final TextEditingController _user = TextEditingController(text: 'admin');
  final TextEditingController _password = TextEditingController();

  bool _busy = false;
  bool _advanced = false;
  bool _locked = false;
  String? _error;
  ZteClient? _client;
  String _clientAddress = '';

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    try {
      final savedAddress = await _store.read(key: 'router_address');
      final savedPassword = await _store.read(key: 'router_password');
      if (!mounted) return;
      setState(() {
        if (savedAddress != null && savedAddress.isNotEmpty) _address.text = savedAddress;
        if (savedPassword != null) _password.text = savedPassword;
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _address.dispose();
    _user.dispose();
    _password.dispose();
    super.dispose();
  }

  String _normalize(String raw) {
    var a = raw.trim();
    if (a.isEmpty) a = '192.168.1.1';
    if (!a.startsWith('http://') && !a.startsWith('https://')) a = 'http://$a';
    while (a.endsWith('/')) {
      a = a.substring(0, a.length - 1);
    }
    return a;
  }

  Future<void> _connect() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final String address = _normalize(_address.text);
    if (_client == null || _clientAddress != address) {
      _client = ZteClient(address);
      _clientAddress = address;
    }
    final ZteClient client = _client!;
    try {
      await client.login(username: _user.text.trim(), password: _password.text);
      try {
        await _store.write(key: 'router_address', value: client.baseUrl);
        await _store.write(key: 'router_password', value: _password.text);
      } catch (_) {}
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => HomeScreen(client: client)),
      );
    } catch (e) {
      if (!mounted) return;
      final bool locked = e is ZteException && e.locked;
      setState(() {
        _error = e.toString();
        _locked = locked || client.lockout;
      });
    } finally {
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
                    'بيشتغل على شبكة البيت بس، ومفيش أي حاجة بتطلع برّه.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    controller: _address,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'عنوان الراوتر',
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
                  const SizedBox(height: 16),
                  Text(
                    'الباسورد بيتخزن على جهازك بس، ومش بيتبعت لأي مكان.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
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
