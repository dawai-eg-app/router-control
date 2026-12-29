import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../net/local_net.dart';
import '../zte/models.dart';
import '../zte/zte_client.dart';
import 'control_screen.dart';
import 'raw_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.client});

  final ZteClient client;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final FlutterSecureStorage _store = const FlutterSecureStorage();

  int _tab = 0;
  bool _controlOpened = false;
  bool _loading = true;
  String? _error;

  List<RouterDevice> _devices = const <RouterDevice>[];
  List<KeyValue> _line = const <KeyValue>[];
  List<KeyValue> _info = const <KeyValue>[];
  List<WifiNetwork> _networks = const <WifiNetwork>[];
  Map<String, String> _facts = const <String, String>{};
  List<String> _myIps = const <String>[];

  String _filter = 'الكل';

  static const List<String> _cveFirmware = <String>['V6.0.10P2_TE', 'V6.0.10P3N3_TE'];

  String? get _firmware => widget.client.firmwareVersion;

  String? get _model => widget.client.model;

  @override
  void dispose() {
    widget.client.close();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadNetworks();
    _refresh();
  }

  Future<void> _loadNetworks() async {
    try {
      final raw = await _store.read(key: 'wifi_networks');
      if (raw == null || raw.isEmpty) return;
      final list = jsonDecode(raw);
      if (list is List) {
        final parsed = list
            .whereType<Map<String, dynamic>>()
            .map((Map<String, dynamic> m) => WifiNetwork(
                  ssid: (m['ssid'] ?? '').toString(),
                  password: (m['password'] ?? '').toString(),
                  band: (m['band'] ?? '').toString(),
                ))
            .toList();
        if (mounted) setState(() => _networks = parsed);
      }
    } catch (_) {}
  }

  Future<void> _saveNetworks() async {
    try {
      final raw = jsonEncode(_networks
          .map((WifiNetwork n) => <String, String>{'ssid': n.ssid, 'password': n.password, 'band': n.band})
          .toList());
      await _store.write(key: 'wifi_networks', value: raw);
    } catch (_) {}
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      // الأجهزة الأول وبعدها الباقي، عشان الواجهة ماتعلّقش على اللودر.
      final List<RouterDevice> devices = await widget.client.devices();
      final List<String> myIps = await LocalNet.ownAddresses();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _myIps = myIps;
        _loading = false;
      });
      final line = await widget.client.lineStats();
      final info = await widget.client.deviceInfo();
      final Map<String, String> facts = await widget.client.readNetworkFacts();
      if (!mounted) return;
      setState(() {
        _line = line;
        _info = info;
        _facts = facts;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  List<RouterDevice> get _filtered {
    final List<RouterDevice> base = _sorted;
    if (_filter == 'الكل') return base;
    if (_filter == 'من غير اسم') {
      return _devices.where((RouterDevice d) => d.name == d.mac || d.name == 'جهاز من غير اسم').toList();
    }
    return base.where((RouterDevice d) => d.band.contains(_filter)).toList();
  }

  /// الأكثر استهلاكًا الأول لما الراوتر بيقول بايتات لكل جهاز.
  List<RouterDevice> get _sorted {
    final bool any = _devices.any((RouterDevice d) => d.hasTraffic);
    if (!any) return _devices;
    final List<RouterDevice> copy = List<RouterDevice>.from(_devices);
    copy.sort((RouterDevice a, RouterDevice b) {
      final int av = (a.rxBytes ?? 0) + (a.txBytes ?? 0);
      final int bv = (b.rxBytes ?? 0) + (b.txBytes ?? 0);
      return bv.compareTo(av);
    });
    return copy;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('تحكم الراوتر'),
        actions: <Widget>[
          IconButton(
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'تحديث',
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _refresh,
              child: IndexedStack(
                index: _tab,
                children: <Widget>[
                  _devicesTab(theme),
                  _controlTab(theme),
                  _networksTab(theme),
                  _lineTab(theme),
                  _moreTab(theme),
                ],
              ),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() {
          _tab = i;
          if (i == 1) _controlOpened = true;
        }),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.devices), label: 'الأجهزة'),
          NavigationDestination(icon: Icon(Icons.tune), label: 'التحكم'),
          NavigationDestination(icon: Icon(Icons.wifi), label: 'الشبكات'),
          NavigationDestination(icon: Icon(Icons.speed), label: 'السرعة'),
          NavigationDestination(icon: Icon(Icons.more_horiz), label: 'المزيد'),
        ],
      ),
    );
  }

  Widget _devicesTab(ThemeData theme) {
    if (_error != null) {
      return _errorBox(theme, _error!);
    }
    final List<RouterDevice> list = _filtered;
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
          child: Row(
            children: <Widget>[
              Text('${_devices.length} جهاز متصل', style: theme.textTheme.titleMedium),
              const Spacer(),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: Text(_trafficSummary(), style: theme.textTheme.bodySmall),
        ),
        SizedBox(
          height: 48,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            children: <String>['الكل', '2.4', '5', 'من غير اسم']
                .map((String f) => Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        label: Text(f),
                        selected: _filter == f,
                        onSelected: (_) => setState(() => _filter = f),
                      ),
                    ))
                .toList(),
          ),
        ),
        Expanded(
          child: list.isEmpty
              ? ListView(
                  padding: const EdgeInsets.all(16),
                  children: <Widget>[
                    const Text('مفيش أجهزة ظاهرة دلوقتي.'),
                    if (widget.client.deviceProbe.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      const Text('صفحات الأجهزة اللي اتجربت:',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      SelectableText(
                        widget.client.deviceProbe.join('\n'),
                        style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                      ),
                    ],
                    if (widget.client.pageHints.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      const Text('مقتطفات من الصفحة الرئيسية:',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      SelectableText(
                        widget.client.pageHints.join('\n\n'),
                        style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                      ),
                    ],
                    if (widget.client.pagePaths.isNotEmpty) ...<Widget>[
                      const SizedBox(height: 12),
                      const Text('مسارات مقترحة من الصفحة:',
                          style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 4),
                      SelectableText(
                        widget.client.pagePaths.join('\n'),
                        style: const TextStyle(fontSize: 10, fontFamily: 'monospace'),
                      ),
                    ],
                  ],
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: list.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (BuildContext context, int i) {
                    final RouterDevice d = list[i];
                    return Card(
                      child: ListTile(
                        leading: Icon(d.band.contains('5') ? Icons.wifi : Icons.wifi_2_bar),
                        title: Text(d.name),
                        isThreeLine: d.hasTraffic,
                        trailing: IconButton(
                          icon: const Icon(Icons.block),
                          tooltip: 'حظر',
                          onPressed: () => _blockDevice(d),
                        ),
                        subtitle: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(<String>[
                              if (d.ip.isNotEmpty) d.ip,
                              if (d.mac.isNotEmpty) d.mac,
                              if (d.band.isNotEmpty) d.band,
                              if (_myIps.contains(d.ip)) 'ده جهازك',
                              if (d.connectedFor != null) 'متصل من ${d.connectedFor}',
                            ].join(' · ')),
                            if (d.hasTraffic)
                              Text(
                                'تحميل ${formatBytes(d.rxBytes)} · رفع ${formatBytes(d.txBytes)}',
                                style: theme.textTheme.bodySmall,
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _controlTab(ThemeData theme) {
    if (!_controlOpened) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text(
            'شاشة التحكم بتقرا حالة الرقابة الأبوية والـQoS من الراوتر. افتحها من تحت.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }
    return ControlScreen(client: widget.client);
  }

  Widget _networksTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('شبكاتك', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'ضيف اسم الشبكة والباسورد مرة واحدة، والتطبيق يعمل الكود ويحفظه على جهازك.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        ..._networks.map((WifiNetwork n) => Card(
              child: ListTile(
                leading: const Icon(Icons.wifi),
                title: Text(n.ssid),
                subtitle: Text(n.band.isEmpty ? 'باسورد محفوظ' : n.band),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    IconButton(
                      icon: const Icon(Icons.qr_code_2),
                      tooltip: 'كود QR',
                      onPressed: () => _showQr(n),
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'حذف',
                      onPressed: () {
                        setState(() => _networks = _networks.where((WifiNetwork x) => x != n).toList());
                        _saveNetworks();
                      },
                    ),
                  ],
                ),
              ),
            )),
        const SizedBox(height: 8),
        FilledButton.tonalIcon(
          onPressed: _addNetwork,
          icon: const Icon(Icons.add),
          label: const Text('ضيف شبكة'),
        ),
      ],
    );
  }

  Future<void> _addNetwork() async {
    final TextEditingController ssid = TextEditingController();
    final TextEditingController pass = TextEditingController();
    final TextEditingController band = TextEditingController();
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('شبكة جديدة'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: ssid,
              decoration: const InputDecoration(labelText: 'اسم الشبكة'),
            ),
            TextField(
              controller: pass,
              decoration: const InputDecoration(labelText: 'الباسورد'),
            ),
            TextField(
              controller: band,
              decoration: const InputDecoration(labelText: 'الباند (2.4 أو 5) اختياري'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حفظ')),
        ],
      ),
    );
    if (ok == true && ssid.text.trim().isNotEmpty) {
      setState(() {
        _networks = <WifiNetwork>[
          ..._networks,
          WifiNetwork(ssid: ssid.text.trim(), password: pass.text, band: band.text.trim()),
        ];
      });
      await _saveNetworks();
    }
    ssid.dispose();
    pass.dispose();
    band.dispose();
  }

  Future<void> _showQr(WifiNetwork n) async {
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('كود الشبكة'),
        content: const Text(
          'الكود ده بيدي أي حد يشوفه إنه يدخل الشبكة من غير باسورد. '
          'خد بالك من لقطات الشاشة ومن مشاركة الصورة. تحب تعرضه؟',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اعرض الكود')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    final String data = 'WIFI:T:WPA;S:${n.ssid};P:${n.password};;';
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text(n.ssid),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(data: data, version: QrVersions.auto, size: 220),
            ),
            const SizedBox(height: 12),
            const Text('امسح الكود بكاميرا الموبايل وهيتصل بالشبكة.', textAlign: TextAlign.center),
          ],
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('قفل')),
        ],
      ),
    );
  }

  /// بيدوّر على حقل في بيانات الشبكة بأي كلمة من الكلمات، وبيرجع أول قيمة.
  String? _fact(List<String> keys) {
    for (final String key in keys) {
      final String k = key.toLowerCase();
      for (final MapEntry<String, String> e in _facts.entries) {
        if (e.key.toLowerCase().contains(k) && e.value.trim().isNotEmpty) {
          return e.value.trim();
        }
      }
    }
    return null;
  }

  Widget _networkCard(ThemeData theme) {
    final List<List<String>> rows = <List<String>>[
      <String>['RSRP', _fact(<String>['rsrp']) ?? ''],
      <String>['RSRQ', _fact(<String>['rsrq']) ?? ''],
      <String>['SINR', _fact(<String>['sinr']) ?? ''],
      <String>['RSSI', _fact(<String>['rssi']) ?? ''],
      <String>['نوع الشبكة', _fact(<String>['network type', 'nettype', 'network_type', 'rat']) ?? ''],
      <String>['الباند', _fact(<String>['band']) ?? ''],
      <String>['المشغل', _fact(<String>['operator', 'plmn', 'spn']) ?? ''],
      <String>['حالة الاتصال', _fact(<String>['connection status', 'connect status', 'ps state']) ?? ''],
      <String>['مدة الاتصال', _fact(<String>['connect time', 'uptime', 'duration']) ?? ''],
    ].where((List<String> r) => r[1].isNotEmpty).toList();

    if (rows.isEmpty) {
      final List<String> probe = widget.client.statusProbe;
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('حالة الشبكة', style: theme.textTheme.titleMedium),
              const SizedBox(height: 6),
              const Text('غير متاح على الموديل ده: الراوتر مش بيرجّع قوة إشارة ولا نوع شبكة في الصفحات المتاحة.'),
              if (probe.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                const Text('صفحات الحالة اللي اتجربت:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                const SizedBox(height: 4),
                SelectableText(
                  probe.join('\n'),
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('حالة الشبكة', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            ...rows.map((List<String> r) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      Expanded(child: Text(r[0], style: theme.textTheme.bodyMedium)),
                      Text(r[1], style: theme.textTheme.titleSmall),
                    ],
                  ),
                )),
          ],
        ),
      ),
    );
  }

  Widget _lineTab(ThemeData theme) {
    if (_line.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(12),
        children: <Widget>[
          _networkCard(theme),
          const SizedBox(height: 8),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('سرعة الخط', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  const Text(
                    'غير متاح على الموديل ده: الراوتر مش راوتر DSL، فمفيش أرقام تزامن خط أرضي يقراها.',
                  ),
                  const SizedBox(height: 6),
                  const Text(
                    'قياس التحميل والرفع الحقيقي محتاج سيرفر برّه الشبكة، والتطبيق مش بيكلم أي سيرفر خارجي.',
                    style: TextStyle(fontSize: 12),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }
    final double? down = _lineValue(<String>['DownstreamRate', 'DownCurrRate']);
    final double? up = _lineValue(<String>['UpstreamRate', 'UpCurrRate']);
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('سرعة الخط', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text(
                  'الأرقام دي سرعة التزامن اللي الراوتر شايفها على الخط، مش قياس تحميل فعلي.',
                  style: theme.textTheme.bodySmall,
                ),
                const SizedBox(height: 12),
                _gauge(theme, 'التنزيل', down, const Color(0xFF0B6B4F)),
                const SizedBox(height: 12),
                _gauge(theme, 'الرفع', up, const Color(0xFF1B5E9C)),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('قياس السرعة (ping وتحميل ورفع)', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                const Text(
                  'مش متاح في التطبيق. قياس التحميل والرفع الحقيقي وping الإنترنت محتاجين سيرفر برّه الشبكة، '
                  'والتطبيق مش بيكلم أي سيرفر خارجي.',
                ),
                const SizedBox(height: 6),
                const Text(
                  'اللي متاح: أرقام الخط من الراوتر فوق، وأرقام الخط الكاملة تحت.',
                  style: TextStyle(fontSize: 12),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('أرقام الخط كاملة', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                ..._line.map((KeyValue kv) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4),
                      child: Row(
                        children: <Widget>[
                          Expanded(child: Text(_lineLabel(kv.key), style: theme.textTheme.bodyMedium)),
                          Text(kv.value, style: theme.textTheme.titleSmall),
                        ],
                      ),
                    )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          'الأرقام دي هي اللي الدعم بيطلبها. لو جودة الخط نزلت أو الأخطاء زادت، دي أول حاجة تقولها لهم.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _gauge(ThemeData theme, String label, double? kbps, Color color) {
    final bool known = kbps != null && kbps > 0;
    final double mbps = known ? kbps / 1000 : 0;
    final double frac = known ? (mbps / 100).clamp(0.0, 1.0).toDouble() : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: Text(label, style: theme.textTheme.bodyLarge)),
            Text(
              known ? '${mbps.toStringAsFixed(1)} ميجا' : 'مش مقروء',
              style: theme.textTheme.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: 6),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(
            value: frac,
            minHeight: 10,
            backgroundColor: theme.colorScheme.surfaceContainerHighest,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }

  /// أول رقم في قيمة من الراوتر (زي "20610 kbps" أو "10.9 dB").
  double? _lineValue(List<String> keys) {
    for (final String k in keys) {
      for (final KeyValue kv in _line) {
        if (kv.key.toLowerCase() != k.toLowerCase()) continue;
        final RegExpMatch? m = RegExp(r'\d+(?:\.\d+)?').firstMatch(kv.value);
        if (m != null) return double.tryParse(m.group(0)!);
      }
    }
    return null;
  }

  Future<void> _blockDevice(RouterDevice d) async {
    setState(() => _controlOpened = true);
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => ControlScreen(client: widget.client)),
    );
    if (mounted) await _refresh();
  }

  Future<void> _showBlocked() async {
    setState(() => _loading = true);
    List<RouterDevice> blocked = const <RouterDevice>[];
    String? error;
    try {
      blocked = await widget.client.blockedDevices();
    } catch (e) {
      error = e.toString();
    }
    if (!mounted) return;
    setState(() => _loading = false);
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('المحظورين'),
        content: SizedBox(
          width: 320,
          child: error != null
              ? Text(error)
              : blocked.isEmpty
                  ? const Text('غير متاح على الموديل ده: الراوتر مش بيرجّع قايمة الأجهزة المحظورة في الصفحات المتاحة.')
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: blocked
                          .map((RouterDevice b) => ListTile(
                                dense: true,
                                title: Text(b.name),
                                subtitle: Text(b.mac),
                              ))
                          .toList(),
                    ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('قفل')),
        ],
      ),
    );
  }

  String _trafficSummary() {
    final List<RouterDevice> withTraffic =
        _devices.where((RouterDevice d) => d.hasTraffic).toList();
    if (withTraffic.isEmpty) {
      final List<String> probe = widget.client.deviceProbe;
      return 'الراوتر مش بيدي استهلاك لكل جهاز في الصفحات المتاحة. '
          'صفحة WLAN Status بتعرض بايتات لكل شبكة (SSID) بس، مش لكل جهاز، '
          'ومفيش أرقام مخترعة هنا.'
          '${probe.isEmpty ? '' : '\n\nصفحات الأجهزة اللي اتجربت:\n' + probe.join('\n')}';
    }
    int rx = 0;
    int tx = 0;
    RouterDevice top = withTraffic.first;
    int topBytes = -1;
    for (final RouterDevice d in withTraffic) {
      rx += d.rxBytes ?? 0;
      tx += d.txBytes ?? 0;
      final int total = (d.rxBytes ?? 0) + (d.txBytes ?? 0);
      if (total > topBytes) {
        topBytes = total;
        top = d;
      }
    }
    return 'إجمالي الشبكة: تحميل ${formatBytes(rx)} · رفع ${formatBytes(tx)}'
        '\nالأكثر استهلاكًا: ${top.name} (${formatBytes(topBytes)})';
  }

  String _lineLabel(String key) {
    const Map<String, String> labels = <String, String>{
      'DownstreamRate': 'سرعة التحميل',
      'UpstreamRate': 'سرعة الرفع',
      'DownCurrRate': 'سرعة التحميل الحالية',
      'UpCurrRate': 'سرعة الرفع الحالية',
      'DownstreamNoiseMargin': 'جودة التحميل (SNR)',
      'UpstreamNoiseMargin': 'جودة الرفع (SNR)',
      'DownstreamAttenuation': 'توهين التحميل',
      'UpstreamAttenuation': 'توهين الرفع',
      'CRCErrors': 'أخطاء CRC',
      'FECErrors': 'أخطاء FEC',
      'LinkStatus': 'حالة الخط',
      'Status': 'الحالة',
    };
    return labels[key] ?? key;
  }

  Widget _aboutRow(String label, String? value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: <Widget>[
          Expanded(child: Text(label)),
          Text(value == null || value.isEmpty ? 'غير متاح' : value),
        ],
      ),
    );
  }

  Widget _moreTab(ThemeData theme) {
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('حول', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                ...<Widget>[
                  _aboutRow('الموديل', widget.client.model ?? _fact(<String>['model', 'devicename'])),
                  _aboutRow('الفيرموير', _firmware ?? _fact(<String>['softwareversion', 'firmware'])),
                  _aboutRow('الهاردوير', _fact(<String>['hardware', 'hwversion', 'hardwareversion'])),
                  _aboutRow('وقت الراوتر', _fact(<String>['system time', 'current time', 'devicetime', 'time'])),
                  _aboutRow('اسم الشبكة', _fact(<String>['ssid'])),
                  if (_info.isEmpty && widget.client.model == null)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: Text('غير متاح على الموديل ده.'),
                    )
                  else
                    ..._info
                        .where((KeyValue kv) =>
                            !kv.key.toLowerCase().contains('password') &&
                            !kv.key.toLowerCase().contains('pwd'))
                        .take(6)
                        .map((KeyValue kv) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text('${kv.key}: ${kv.value}'),
                            )),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        if (_firmware != null && _cveFirmware.contains(_firmware))
          Card(
            color: theme.colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('تحذير أمني منشور', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 6),
                  Text(
                    'الإصدار اللي على الراوتر ($_firmware) مذكور في تحذير منشور على NVD رقم CVE-2026-34472: '
                    'أي جهاز على نفس الشبكة يقدر يقرا باسورد الواي فاي. '
                    'التوصية: راجع WE بخصوص تحديث للراوتر، وخلي باسورد الواي فاي قوي ومختلف عن باسورد الأدمن.',
                  ),
                ],
              ),
            ),
          )
        else if (_firmware != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'إصدار الراوتر: $_firmware.'
                '${_model != null ? ' الموديل: $_model.' : ''}'
                ' مفيش تحذير منشور مطابق للإصدار ده في التطبيق.',
              ),
            ),
          ),
        const SizedBox(height: 8),
        Card(
          child: ListTile(
            leading: const Icon(Icons.block),
            title: const Text('المحظورين'),
            subtitle: const Text('بنقرا من الراوتر قايمة الأجهزة المحظورة، لو متاحة.'),
            onTap: _showBlocked,
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.bug_report_outlined),
            title: const Text('فحص الراوتر'),
            subtitle: const Text('بنسأل الراوتر عن بياناته ونعرضها، من غير أي تغيير.'),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(builder: (_) => RawScreen(client: widget.client)),
            ),
          ),
        ),
        const SizedBox(height: 8),
        const SizedBox(height: 8),
        Text(
          'النسخة دي قراءة فقط: بتقرا من الراوتر ومبتغيّرش أي إعداد.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 4),
        Text(
          'التطبيق ده بيتكلم مع الراوتر على شبكة البيت بس. مفيش حسابات، ومفيش إرسال لأي سيرفر برّه.',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }

  Widget _errorBox(ThemeData theme, String message) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: <Widget>[
        Icon(Icons.wifi_off, size: 48, color: theme.colorScheme.error),
        const SizedBox(height: 12),
        Text(message, textAlign: TextAlign.center),
        const SizedBox(height: 12),
        Center(
          child: FilledButton(onPressed: _refresh, child: const Text('إعادة المحاولة')),
        ),
      ],
    );
  }
}
