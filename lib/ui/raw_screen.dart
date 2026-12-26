import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../zte/models.dart';
import '../zte/scrubber.dart';
import '../zte/zte_client.dart';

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
          const Text('الأسماء والماكات والباسوردات وأرقام الأجهزة بتتشال تلقائيًا من العرض، فمفيش بيانات شخصية تطلع في صورة.'),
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
