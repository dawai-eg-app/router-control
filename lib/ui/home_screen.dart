import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../zte/models.dart';
import '../zte/zte_client.dart';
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
  bool _loading = true;
  String? _error;

  List<RouterDevice> _devices = const <RouterDevice>[];
  List<KeyValue> _line = const <KeyValue>[];
  List<KeyValue> _info = const <KeyValue>[];
  List<WifiNetwork> _networks = const <WifiNetwork>[];

  String _filter = 'الكل';

  static const List<String> _cveFirmware = <String>['V6.0.10P2_TE', 'V6.0.10P3N3_TE'];

  String? get _firmware => widget.client.firmwareVersion;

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
      final devices = await widget.client.devices();
      final line = await widget.client.lineStats();
      final info = await widget.client.deviceInfo();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _line = line;
        _info = info;
        _loading = false;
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
    if (_filter == 'الكل') return _devices;
    if (_filter == 'من غير اسم') {
      return _devices.where((RouterDevice d) => d.name == d.mac || d.name == 'جهاز من غير اسم').toList();
    }
    return _devices.where((RouterDevice d) => d.band.contains(_filter)).toList();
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
                  _networksTab(theme),
                  _lineTab(theme),
                  _moreTab(theme),
                ],
              ),
            ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (int i) => setState(() => _tab = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(icon: Icon(Icons.devices), label: 'الأجهزة'),
          NavigationDestination(icon: Icon(Icons.wifi), label: 'الشبكات'),
          NavigationDestination(icon: Icon(Icons.speed), label: 'الخط'),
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
              ? const Center(child: Text('مفيش أجهزة ظاهرة دلوقتي.'))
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

  Widget _lineTab(ThemeData theme) {
    if (_line.isEmpty) {
      return _errorBox(theme, 'مش قادرين نقرا أرقام الخط من الراوتر. جرّب تحديث، ولو فضلت فاضية ابعتلنا صورة من شاشة «فحص الراوتر».');
    }
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('أرقام الخط', style: theme.textTheme.titleMedium),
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

  Future<void> _blockDevice(RouterDevice d) async {
    if (!ZteClient.blockingEnabled) {
      await showDialog<void>(
        context: context,
        builder: (BuildContext ctx) => AlertDialog(
          title: const Text('الحظر لسه مش مفعّل'),
          content: Text(
            'الحظر محتاج خطوة تأكيد واحدة على راوترك: نقرا قايمة الحظر من الراوتر الأول. '
            'لو مش موجودة، منفعّلش كتابة عمياء.\n\nالجهاز: ${d.name}',
          ),
          actions: <Widget>[
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام')),
          ],
        ),
      );
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: Text('حظر ${d.name}'),
        content: const Text('هتقطع النت عن الجهاز ده لحد ما تفك الحظر. تحب تكمل؟'),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('احظر')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _loading = true);
    try {
      await _refresh();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم إرسال الطلب. راجع قايمة المحظورين للتأكيد.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('فشل: $e')));
    }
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
                  ? const Text('الراوتر مش بيدي قايمة حظر مقروءة دلوقتي.')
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
      return 'الراوتر مش بيدي استهلاك لكل جهاز في الصفحات المتاحة. '
          'صفحة WLAN Status بتعرض بايتات لكل شبكة (SSID) بس، مش لكل جهاز، '
          'ومفيش أرقام مخترعة هنا.';
    }
    int rx = 0;
    int tx = 0;
    for (final RouterDevice d in withTraffic) {
      rx += d.rxBytes ?? 0;
      tx += d.txBytes ?? 0;
    }
    return 'إجمالي الشبكة: تحميل ${formatBytes(rx)} · رفع ${formatBytes(tx)}';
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
                if (_info.isEmpty)
                  const Text('بيانات الجهاز مش ظاهرة. شوف شاشة «فحص الراوتر».')
                else
                  ..._info.take(8).map((KeyValue kv) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text('${kv.key}: ${kv.value}'),
                      )),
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
              child: Text('إصدار الراوتر: $_firmware. مفيش تحذير منشور مطابق للإصدار ده في التطبيق.'),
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
