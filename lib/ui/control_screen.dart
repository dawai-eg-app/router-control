import 'package:flutter/material.dart';

import '../zte/control.dart';
import '../zte/models.dart';
import '../zte/zte_client.dart';

class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key, required this.client});

  final ZteClient client;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  bool _loading = true;
  String? _error;
  List<RouterDevice> _devices = const <RouterDevice>[];
  ParentalRead? _parental;
  QosStatus? _qos;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final List<RouterDevice> devices = await widget.client.devices();
      final ParentalRead parental = await ParentalControl(widget.client).read();
      final QosStatus qos = await QosProbe(widget.client).read();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _parental = parental;
        _qos = qos;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = 'تعذر قراءة الحالة من الراوتر. لم يتم تغيير أي إعداد.';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: <Widget>[
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Center(child: FilledButton(onPressed: _load, child: const Text('إعادة القراءة'))),
        ],
      );
    }

    final ParentalRead? parental = _parental;
    final QosStatus? qos = _qos;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Card(
          color: theme.colorScheme.secondaryContainer,
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('قراءة فقط في v0.1.4', style: TextStyle(fontWeight: FontWeight.bold)),
                SizedBox(height: 6),
                Text('كل مسارات كتابة إعدادات الراوتر مقفولة. لا يمكن تطبيق جدول أو تغيير إعداد من هذه النسخة.'),
              ],
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.devices),
            title: const Text('الأجهزة المتصلة'),
            subtitle: Text('تمت قراءة ${_devices.length} جهازًا من الراوتر.'),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.family_restroom),
            title: const Text('الرقابة الأبوية'),
            subtitle: Text(
              parental == null
                  ? 'غير مقروءة. لا يتم تعديلها من التطبيق.'
                  : 'قواعد مقروءة: ${parental.rules.length}. لا يتم تعديلها من التطبيق.',
            ),
          ),
        ),
        Card(
          child: ListTile(
            leading: const Icon(Icons.speed),
            title: const Text('QoS'),
            subtitle: Text(qos?.note ?? 'الحالة غير مقروءة. لا يتم تعديلها من التطبيق.'),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _load,
          icon: const Icon(Icons.refresh),
          label: const Text('إعادة القراءة'),
        ),
      ],
    );
  }
}
