import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../zte/control.dart';
import '../zte/models.dart';
import '../zte/zte_client.dart';

/// شاشة التحكم: اختيار أجهزة الأولاد، الجدول، الاستثناءات، ومراجعة قبل أي كتابة.
///
/// القاعدة: مفيش أي كتابة على الراوتر قبل تأكيد صريح، ومفيش رسالة نجاح غير
/// لما القراءة بعد الكتابة تأكد التغيير.
class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key, required this.client});

  final ZteClient client;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  final FlutterSecureStorage _store = const FlutterSecureStorage();

  bool _loading = true;
  bool _applying = false;
  String? _error;

  List<RouterDevice> _devices = const <RouterDevice>[];
  ParentalRead? _parental;
  QosStatus? _qos;

  final Set<String> _kids = <String>{};
  final Set<String> _exceptions = <String>{};
  final Map<String, String> _names = <String, String>{};

  static const TimeWindow _window = TimeWindow.midnightToSix;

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
      await _loadSelection();
      final List<RouterDevice> devices = await widget.client.devices();
      final ParentalRead parental = await ParentalControl(widget.client).read();
      final QosStatus qos = await QosProbe(widget.client).read();
      if (!mounted) return;
      setState(() {
        _devices = devices;
        _parental = parental;
        _qos = qos;
        for (final RouterDevice d in devices) {
          if (d.mac.isNotEmpty) _names[d.mac.toLowerCase()] = d.name;
        }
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

  Future<void> _loadSelection() async {
    try {
      final String? kids = await _store.read(key: 'control_kids');
      final String? exc = await _store.read(key: 'control_exceptions');
      _kids.clear();
      _exceptions.clear();
      for (final String m in _decodeList(kids)) {
        _kids.add(m);
      }
      for (final String m in _decodeList(exc)) {
        _exceptions.add(m);
      }
    } catch (_) {}
  }

  static List<String> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return const <String>[];
    try {
      final dynamic data = jsonDecode(raw);
      if (data is List) {
        return data.map((dynamic e) => e.toString().toLowerCase()).toList();
      }
    } catch (_) {}
    return const <String>[];
  }

  Future<void> _saveSelection() async {
    try {
      await _store.write(key: 'control_kids', value: jsonEncode(_kids.toList()));
      await _store.write(key: 'control_exceptions', value: jsonEncode(_exceptions.toList()));
    } catch (_) {}
  }

  List<RouterDevice> get _targets {
    final List<RouterDevice> out = <RouterDevice>[];
    for (final RouterDevice d in _devices) {
      final String key = d.mac.toLowerCase();
      if (key.isEmpty) continue;
      if (!_kids.contains(key)) continue;
      if (_exceptions.contains(key)) continue;
      out.add(d);
    }
    return out;
  }

  String _nameOf(String mac) => _names[mac.toLowerCase()] ?? mac;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return ListView(
        padding: const EdgeInsets.all(24),
        children: <Widget>[
          Text(_error!, textAlign: TextAlign.center),
          const SizedBox(height: 12),
          Center(child: FilledButton(onPressed: _load, child: const Text('إعادة المحاولة'))),
        ],
      );
    }
    final ParentalRead? parental = _parental;
    final bool canWrite = parental != null && parental.canWrite;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: <Widget>[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text('تحكم أجهزة الأولاد', style: theme.textTheme.titleMedium),
                const SizedBox(height: 6),
                Text(
                  'اختار الأجهزة اللي عايز تحكمها. الحفظ بيحصل على الراوتر نفسه، '
                  'ومفيش أي رقم بيتقال إنه مطبق غير بعد ما نقراه من الراوتر تاني.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (!canWrite) _writeBlockedCard(theme),
        const SizedBox(height: 8),
        Text('الأجهزة المتصلة', style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        if (_devices.isEmpty)
          const Card(
            child: Padding(
              padding: EdgeInsets.all(12),
              child: Text('مفيش أجهزة ظاهرة دلوقتي. اضغط تحديث وانت على شبكة البيت.'),
            ),
          ),
        ..._devices.where((RouterDevice d) => d.mac.isNotEmpty).map(_deviceCard),
        const SizedBox(height: 8),
        _scheduleCard(theme),
        const SizedBox(height: 8),
        _speedsCard(theme),
        const SizedBox(height: 8),
        _exceptionsCard(theme),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _applying ? null : _review,
          icon: const Icon(Icons.rule),
          label: const Text('مراجعة قبل الحفظ'),
        ),
        const SizedBox(height: 8),
        Text(
          'الجدول بيتكتب بساعة الراوتر. لو ساعة الراوتر مش مظبوطة على توقيت القاهرة، '
          'المنع هيبدأ في وقت تاني، فراجعها من صفحة SNTP في الراوتر.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _writeBlockedCard(ThemeData theme) {
    return Card(
      color: theme.colorScheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('الكتابة على الراوتر مقفولة لحد ما المسار يتأكد', style: theme.textTheme.titleSmall),
            const SizedBox(height: 6),
            const Text(
              'التطبيق مش بيكتب إعدادات على الراوتر من غير ما يتأكد من أسماء الحقول من الراوتر نفسه. '
              'عشان نفتح الكتابة: اعمل قاعدة واحدة من صفحة الرقابة الأبوية في المتصفح '
              '(جهاز واحد، من ١٢ لـ٦، كل يوم، Ban Internet Access)، وبعدها اضغط تحديث هنا. '
              'التطبيق هيتعلم من القاعدة دي ويكمّل الباقي لوحده، وكل قاعدة بيضيفها بيقراها تاني للتأكيد.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _deviceCard(RouterDevice d) {
    final String key = d.mac.toLowerCase();
    final bool kid = _kids.contains(key);
    final bool exempt = _exceptions.contains(key);
    return Card(
      child: CheckboxListTile(
        value: kid,
        onChanged: (bool? v) {
          setState(() {
            if (v == true) {
              _kids.add(key);
              _names[key] = d.name;
            } else {
              _kids.remove(key);
              _exceptions.remove(key);
            }
          });
          _saveSelection();
        },
        title: Text(d.name),
        subtitle: Text(
          <String>[
            if (d.ip.isNotEmpty) d.ip,
            if (exempt) 'مستثنى',
          ].join(' · '),
        ),
        secondary: Icon(exempt ? Icons.lock_open : Icons.devices),
      ),
    );
  }

  Widget _scheduleCard(ThemeData theme) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('جدول المنع', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text('من ${_window.startText} لـ${_window.endText}، كل يوم، بتوقيت القاهرة.',
                style: theme.textTheme.bodyLarge),
            const SizedBox(height: 4),
            Text('الأجهزة اللي مش مختارة أو المستثناة مش بتتأثر.', style: theme.textTheme.bodySmall),
          ],
        ),
      ),
    );
  }

  Widget _speedsCard(ThemeData theme) {
    final QosStatus? qos = _qos;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('حدود السرعة', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Row(
              children: <Widget>[
                const Expanded(child: Text('التنزيل: ٥ ميجا لكل جهاز')),
                Text('مش متاح', style: TextStyle(color: theme.colorScheme.error)),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'الراوتر مش بيدي حد تنزيل لكل جهاز. مفيش رقم تنزيل بيتطبق، والشاشة مش هتقول غير كده.',
            ),
            const Divider(height: 20),
            Row(
              children: <Widget>[
                const Expanded(child: Text('الرفع: ١ ميجا لكل جهاز')),
                Text(qos?.switchOn == true ? 'محتاج قاعدة مرجعية' : 'مش مطبق',
                    style: TextStyle(color: theme.colorScheme.error)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'حد الرفع ممكن على الراوتر ده عن طريق QoS (Ingress LAN + Source MAC + Traffic Policing kbps)، '
              'بس ${qos?.note ?? 'حالة الـQoS مش مقروءة'} '
              'ومفيش قاعدة موجودة نتعلم منها أسماء الحقول. مش مطبق لحد ما يتظبط من صفحة الراوتر.',
            ),
          ],
        ),
      ),
    );
  }

  Widget _exceptionsCard(ThemeData theme) {
    final List<RouterDevice> exempt = _devices
        .where((RouterDevice d) => _exceptions.contains(d.mac.toLowerCase()))
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('الاستثناءات', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              exempt.isEmpty
                  ? 'مفيش جهاز مستثنى دلوقتي. تقدر تستثني جهاز أو اتنين بالاسم.'
                  : 'مستثنى: ${exempt.map((RouterDevice d) => d.name).join('، ')}',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: _devices
                  .where((RouterDevice d) => _kids.contains(d.mac.toLowerCase()))
                  .map((RouterDevice d) {
                final String key = d.mac.toLowerCase();
                final bool on = _exceptions.contains(key);
                return FilterChip(
                  label: Text(d.name),
                  selected: on,
                  onSelected: (bool v) {
                    setState(() {
                      if (v) {
                        if (_exceptions.length >= 2) return;
                        _exceptions.add(key);
                      } else {
                        _exceptions.remove(key);
                      }
                    });
                    _saveSelection();
                  },
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _review() async {
    final List<RouterDevice> targets = _targets;
    final ParentalRead? parental = _parental;
    if (parental == null) return;
    if (_kids.isEmpty) {
      await _message('اختار جهاز واحد على الأقل الأول.');
      return;
    }
    final ParentalRule? template = ParentalControl.templateFor(parental.rules, _window);
    final List<RouterDevice> covered = <RouterDevice>[];
    final List<RouterDevice> toAdd = <RouterDevice>[];
    for (final RouterDevice d in targets) {
      bool has = false;
      for (final ParentalRule r in parental.rules) {
        if (r.mac.toLowerCase() == d.mac.toLowerCase() &&
            r.startMin == _window.startMin &&
            r.endMin == _window.endMin &&
            r.enabled) {
          has = true;
          break;
        }
      }
      if (has) {
        covered.add(d);
      } else {
        toAdd.add(d);
      }
    }

    final List<RouterDevice> exempt = _devices
        .where((RouterDevice d) => _exceptions.contains(d.mac.toLowerCase()))
        .toList();

    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('مراجعة قبل الحفظ'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const Text('الجدول: من ١٢:٠٠ بالليل لـ٦:٠٠ الصبح، كل يوم، بتوقيت القاهرة.'),
              const SizedBox(height: 8),
              Text('الأجهزة اللي هيتكتب لها قاعدة (${toAdd.length}):'),
              if (toAdd.isEmpty) const Text('· مفيش، كله متسجل قبل كده'),
              ...toAdd.map((RouterDevice d) => Text('· ${d.name}')),
              const SizedBox(height: 8),
              Text('متسجل عند الراوتر بالفعل (${covered.length}):'),
              if (covered.isEmpty) const Text('· مفيش'),
              ...covered.map((RouterDevice d) => Text('· ${d.name}')),
              const SizedBox(height: 8),
              Text('مستثنى (${exempt.length}):'),
              if (exempt.isEmpty) const Text('· مفيش'),
              ...exempt.map((RouterDevice d) => Text('· ${d.name}')),
              const SizedBox(height: 8),
              const Text('السرعة: التنزيل ٥ ميجا — مش متاح على الراوتر ده، مش هيتطبق. الرفع ١ ميجا — مش مطبق دلوقتي.'),
              const SizedBox(height: 8),
              if (template == null)
                const Text(
                  'مفيش قاعدة مرجعية على الراوتر، فالكتابة مش هتتم. التطبيق هيقولك تعمل إيه.',
                )
              else
                Text('هننسخ القاعدة المرجعية (${template.windowText}) لكل جهاز من غير ما نغيّر الجدول.'),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(
            onPressed: template == null ? null : () => Navigator.pop(ctx, true),
            child: const Text('اكتب على الراوتر'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (template == null) {
      await _message(
        'مفيش قاعدة مرجعية على الراوتر. اعمل قاعدة واحدة من صفحة الرقابة الأبوية في المتصفح '
        '(جهاز واحد، ١٢ لـ٦، كل يوم)، واضغط تحديث هنا، وبعدها التطبيق يكمّل الباقي.',
      );
      return;
    }
    await _apply(parental, template, toAdd);
  }

  Future<void> _apply(ParentalRead parental, ParentalRule template, List<RouterDevice> toAdd) async {
    setState(() => _applying = true);
    final List<String> lines = <String>[];
    bool stopped = false;
    for (final RouterDevice d in toAdd) {
      final WriteOutcome outcome = await ParentalControl(widget.client).addRule(
        before: parental,
        template: template,
        mac: d.mac,
        name: d.name,
      );
      lines.add('${d.name}: ${outcome.message}');
      if (!outcome.isOk) {
        stopped = true;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _applying = false);
    if (lines.isEmpty) {
      await _message('مفيش حاجة اتكتبت: كل الأجهزة المختارة متسجلة بالفعل.');
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('نتيجة الكتابة'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              ...lines.map((String l) => Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Text(l),
                  )),
              if (stopped)
                const Text(
                  'وقفنا عند أول جهاز مش مؤكد، ومكملناش على الباقي. راجع صفحة الرقابة الأبوية في الراوتر قبل أي محاولة تانية.',
                ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام')),
        ],
      ),
    );
    await _load();
  }

  Future<void> _message(String text) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        content: Text(text),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام')),
        ],
      ),
    );
  }
}
