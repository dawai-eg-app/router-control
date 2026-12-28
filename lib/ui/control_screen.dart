import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../zte/control.dart';
import '../zte/models.dart';
import '../zte/zte_client.dart';

/// شاشة التحكم: اختيار أجهزة الأولاد، الجدول، الاستثناءات، وتجربة على جهاز
/// واحد قبل التعميم، ورجوع يمسح كل اللي التطبيق كتبه.
///
/// مفيش أي كتابة على الراوتر قبل تأكيد صريح، ومفيش رسالة نجاح غير لما القراءة
/// بعد الكتابة تأكد التغيير.
class ControlScreen extends StatefulWidget {
  const ControlScreen({super.key, required this.client});

  final ZteClient client;

  @override
  State<ControlScreen> createState() => _ControlScreenState();
}

class _ControlScreenState extends State<ControlScreen> {
  final FlutterSecureStorage _store = const FlutterSecureStorage();

  bool _loading = true;
  bool _busy = false;
  String? _error;

  List<RouterDevice> _devices = const <RouterDevice>[];
  ParentalRead? _parental;
  QosStatus? _qos;

  final Set<String> _kids = <String>{};
  final Set<String> _exceptions = <String>{};
  String? _pilotMac;

  static const TimeWindow _window = TimeWindow.midnightToSix;
  static const int _uploadKbps = 1024;
  static const int _downloadKbps = 5120;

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

  Future<void> _loadSelection() async {
    try {
      final String? kids = await _store.read(key: 'control_kids');
      final String? exc = await _store.read(key: 'control_exceptions');
      _kids.clear();
      _exceptions.clear();
      for (final String m in _decode(kids)) {
        _kids.add(m);
      }
      for (final String m in _decode(exc)) {
        _exceptions.add(m);
      }
    } catch (_) {}
  }

  static List<String> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return const <String>[];
    try {
      final dynamic data = jsonDecode(raw);
      if (data is List) return data.map((dynamic e) => e.toString().toLowerCase()).toList();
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
      if (key.isEmpty || !_kids.contains(key) || _exceptions.contains(key)) continue;
      out.add(d);
    }
    return out;
  }

  bool _hasRule(RouterDevice d) {
    final ParentalRead? p = _parental;
    if (p == null) return false;
    for (final ParentalRule r in p.rules) {
      if (r.mac.toLowerCase() != d.mac.toLowerCase()) continue;
      if (r.startMin == _window.startMin && r.endMin == _window.endMin && r.enabled) return true;
    }
    return false;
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
    final bool canWrite = parental != null && parental.canWrite;
    final List<ParentalRule> mine = parental == null
        ? const <ParentalRule>[]
        : ParentalControl.appRules(parental);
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
                  'اختار الأجهزة، جرّب على جهاز واحد، وبعد ما نتأكد عمّم على الباقي. '
                  'أي رقم بيتقال هنا مطبق لازم يكون مقروء من الراوتر بعد الكتابة.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        ),
        if (!canWrite) _blockedCard(theme),
        const SizedBox(height: 8),
        Text('الأجهزة المتصلة (${_devices.length})', style: theme.textTheme.titleMedium),
        ..._devices.where((RouterDevice d) => d.mac.isNotEmpty).map(_deviceCard),
        const SizedBox(height: 8),
        _scheduleCard(theme),
        const SizedBox(height: 8),
        _speedsCard(theme, qos),
        const SizedBox(height: 8),
        _exceptionsCard(theme),
        const SizedBox(height: 12),
        if (_busy)
          const Center(child: Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator()))
        else ...<Widget>[
          FilledButton.icon(
            onPressed: canWrite ? _pilot : null,
            icon: const Icon(Icons.science_outlined),
            label: const Text('جرّب على جهاز واحد'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: canWrite ? _generalize : null,
            icon: const Icon(Icons.done_all),
            label: const Text('عمّم على الباقي'),
          ),
        ],
        const SizedBox(height: 8),
        if (mine.isNotEmpty)
          OutlinedButton.icon(
            onPressed: _busy ? null : _rollback,
            icon: const Icon(Icons.undo),
            label: Text('رجوع: امسح ${mine.length} قاعدة كتبها التطبيق'),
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

  Widget _blockedCard(ThemeData theme) {
    return Card(
      color: theme.colorScheme.secondaryContainer,
      child: const Padding(
        padding: EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text('الكتابة على الراوتر مقفولة لحد ما المسار يتأكد',
                style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 6),
            Text(
              'التطبيق مش بيكتب إعدادات من غير ما يتأكد من أسماء الحقول من الراوتر نفسه. '
              'عشان تفتح الكتابة: اعمل قاعدة واحدة من صفحة الرقابة الأبوية في المتصفح '
              '(جهاز واحد، من ١٢ لـ٦، كل يوم، Ban Internet Access)، وبعدها اضغط إعادة القراءة. '
              'التطبيق هيتعلم من القاعدة دي ويكمّل الباقي، وكل قاعدة بيضيفها بيقراها تاني للتأكيد.',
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
    final bool has = _hasRule(d);
    final bool pilot = _pilotMac == key;
    return Card(
      child: CheckboxListTile(
        value: kid,
        onChanged: (bool? v) {
          setState(() {
            if (v == true) {
              _kids.add(key);
            } else {
              _kids.remove(key);
              _exceptions.remove(key);
              if (pilot) _pilotMac = null;
            }
          });
          _saveSelection();
        },
        title: Text(d.name),
        subtitle: Text(<String>[
          if (d.ip.isNotEmpty) d.ip,
          if (exempt) 'مستثنى',
          if (has) 'مسجل عنده الجدول',
          if (pilot) 'اتجرب',
        ].join(' · ')),
        secondary: Icon(exempt ? Icons.lock_open : (has ? Icons.check_circle : Icons.devices)),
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
          ],
        ),
      ),
    );
  }

  Widget _speedsCard(ThemeData theme, QosStatus? qos) {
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
                Text(
                  qos != null && qos.canWriteDownload ? 'متاح' : 'مش متاح',
                  style: TextStyle(
                    color: qos != null && qos.canWriteDownload
                        ? theme.colorScheme.primary
                        : theme.colorScheme.error,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              qos != null && qos.canWriteDownload
                  ? 'بيتكتب على اتجاه WAN بمطابقة عنوان الوجهة، وبيتأكد بالقراءة. محتاج IP ثابت للجهاز (حجز DHCP)، لأن المطابقة بالـIP مش بالماك.'
                  : 'صفحة الراوتر مش بتعرض اتجاه WAN في الـIngress، أو مفيش قاعدة مرجعية، فمفيش رقم تنزيل بيتطبق.',
            ),
            if (qos != null && qos.canWriteDownload) ...<Widget>[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : _applyDownloadLimit,
                icon: const Icon(Icons.download),
                label: const Text('طبّق حد التنزيل ٥ ميجا على الأجهزة المختارة'),
              ),
            ],
            const Divider(height: 20),
            Row(
              children: <Widget>[
                const Expanded(child: Text('الرفع: ١ ميجا لكل جهاز')),
                Text(qos != null && qos.canWrite ? 'متاح' : 'مش مطبق',
                    style: TextStyle(
                        color: qos != null && qos.canWrite
                            ? theme.colorScheme.primary
                            : theme.colorScheme.error)),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'حد الرفع بيتكتب عن طريق QoS (Ingress LAN + Source MAC + Traffic Policing kbps). '
              '${qos?.note ?? 'حالة الـQoS مش مقروءة'}',
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _busy ? null : _applyUploadLimit,
              icon: const Icon(Icons.speed),
              label: const Text('طبّق حد الرفع ١ ميجا على الأجهزة المختارة'),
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
    final List<RouterDevice> picked = _devices
        .where((RouterDevice d) => _kids.contains(d.mac.toLowerCase()))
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
            if (picked.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: picked.map((RouterDevice d) {
                  final String key = d.mac.toLowerCase();
                  return FilterChip(
                    label: Text(d.name),
                    selected: _exceptions.contains(key),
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
          ],
        ),
      ),
    );
  }

  Future<void> _pilot() async {
    final ParentalRead? parental = _parental;
    if (parental == null) return;
    final List<RouterDevice> targets = _targets;
    if (targets.isEmpty) {
      await _message('اختار جهاز واحد على الأقل، ومتستثنيهوش.');
      return;
    }
    final ParentalRule? template = ParentalControl.templateFor(parental.rules, _window);
    if (template == null) {
      await _message(
        'مفيش قاعدة مرجعية على الراوتر نتعلم منها أسماء الحقول. اعمل قاعدة واحدة من صفحة '
        'الرقابة الأبوية (جهاز واحد، ١٢ لـ٦، كل يوم)، واضغط إعادة القراءة.',
      );
      return;
    }
    RouterDevice pilot = targets.first;
    for (final RouterDevice d in targets) {
      if (!_hasRule(d)) {
        pilot = d;
        break;
      }
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('تجربة على جهاز واحد'),
        content: Text(
          'هيتكتب على الراوتر قاعدة واحدة لجهاز «${pilot.name}»: منع من '
          '${_window.startText} لـ${_window.endText} كل يوم، وبنفس جدول القاعدة المرجعية. '
          'بعد الكتابة هنقرا الراوتر تاني، ولو القراءة مش بتأكد هنقولك ومش هنكمّل.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اكتب')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final WriteOutcome out = await ParentalControl(widget.client).addRule(
      before: parental,
      template: template,
      mac: pilot.mac,
      name: '${appRulePrefix}${pilot.name}',
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (out.isOk) _pilotMac = pilot.mac.toLowerCase();
    });
    await _message('${pilot.name}: ${out.message}');
    await _load();
  }

  Future<void> _generalize() async {
    final ParentalRead? parental = _parental;
    if (parental == null) return;
    if (_pilotMac == null) {
      await _message('جرّب على جهاز واحد الأول، وبعد ما القراءة تأكد، عمّم على الباقي.');
      return;
    }
    final ParentalRule? template = ParentalControl.templateFor(parental.rules, _window);
    if (template == null) return;
    final List<RouterDevice> rest =
        _targets.where((RouterDevice d) => !_hasRule(d)).toList();
    if (rest.isEmpty) {
      await _message('كل الأجهزة المختارة مسجل عندها الجدول بالفعل.');
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('تعميم على الباقي'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('هيتكتب لـ${rest.length} جهاز، من ${_window.startText} لـ${_window.endText} كل يوم:'),
              ...rest.map((RouterDevice d) => Text('· ${d.name}')),
              const SizedBox(height: 8),
              const Text('لو جهاز واحد طلع مش مؤكد، هنوقف ومش هنكمّل على الباقي.'),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اكتب للباقي')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final List<String> lines = <String>[];
    bool stopped = false;
    for (final RouterDevice d in rest) {
      final WriteOutcome out = await ParentalControl(widget.client).addRule(
        before: parental,
        template: template,
        mac: d.mac,
        name: '${appRulePrefix}${d.name}',
      );
      lines.add('${d.name}: ${out.message}');
      if (!out.isOk) {
        stopped = true;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('نتيجة التعميم'),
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
                const Text('وقفنا عند أول جهاز مش مؤكد. راجع صفحة الرقابة الأبوية قبل أي محاولة تانية.'),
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

  Future<void> _rollback() async {
    final ParentalRead? parental = _parental;
    if (parental == null) return;
    final List<ParentalRule> mine = ParentalControl.appRules(parental);
    final QosStatus? qos = _qos;
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('رجوع'),
        content: Text(
          'هيتشال ${mine.length} قاعدة كتبها التطبيق من الرقابة الأبوية'
          '${qos != null && qos.appPolicing.isNotEmpty ? '، وقواعد السرعة اللي كتبها التطبيق' : ''}. '
          'وبعد المسح هنقرا الراوتر تاني ونتأكد إنها اختفت.',
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('امسح')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final List<String> lines = <String>[];
    for (final ParentalRule r in mine) {
      final WriteOutcome out = await ParentalControl(widget.client).removeRule(parental, r);
      lines.add('${r.name}: ${out.message}');
    }
    if (qos != null && (qos.appPolicing.isNotEmpty || qos.appClassifications.isNotEmpty)) {
      final WriteOutcome out = await QosProbe(widget.client).removeAppRules(qos);
      lines.add('حد السرعة: ${out.message}');
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pilotMac = null;
    });
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('نتيجة الرجوع'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: lines.map((String l) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(l),
                )).toList(),
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('تمام')),
        ],
      ),
    );
    await _load();
  }

  Future<void> _applyUploadLimit() async {
    final QosStatus? qos = _qos;
    if (qos == null || !qos.canWrite) {
      await _message(
        'حد الرفع محتاج الـQoS شغال على الراوتر وقاعدة مرجعية واحدة نتعلم منها أسماء الحقول. '
        'افتح QoS من صفحة الراوتر واعمل قاعدة Classification وقاعدة Traffic Policing واحدة، وبعدها اضغط إعادة القراءة.',
      );
      return;
    }
    final List<RouterDevice> targets = _targets;
    if (targets.isEmpty) {
      await _message('اختار جهاز واحد على الأقل، ومتستثنيهوش.');
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('حد الرفع'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('هيتكتب حد رفع $_uploadKbps كيلوبت (١ ميجا) لكل جهاز من دول:'),
              ...targets.map((RouterDevice d) => Text('· ${d.name}')),
              const SizedBox(height: 8),
              const Text('حد التنزيل ٥ ميجا مش متاح على الراوتر ده، ومش هيتكتب أي رقم ليه.'),
              const Text('لو جهاز واحد طلع مش مؤكد، هنوقف ومش هنكمّل على الباقي.'),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اكتب')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final List<String> lines = <String>[];
    bool stopped = false;
    for (final RouterDevice d in targets) {
      final WriteOutcome out = await QosProbe(widget.client).applyUploadLimit(
        before: qos,
        mac: d.mac,
        kbps: _uploadKbps,
      );
      lines.add('${d.name}: ${out.message}');
      if (!out.isOk) {
        stopped = true;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('نتيجة حد الرفع'),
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
                const Text('وقفنا عند أول جهاز مش مؤكد. راجع صفحة QoS قبل أي محاولة تانية.'),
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

  Future<void> _applyDownloadLimit() async {
    final QosStatus? qos = _qos;
    if (qos == null || !qos.canWriteDownload) {
      await _message(
        'حد التنزيل محتاج الـQoS شغال، وقاعدة مرجعية، وإن صفحة الراوتر تعرض اتجاه WAN في الـIngress. '
        'افتح QoS من صفحة الراوتر واعمل قاعدة Classification وقاعدة Policing واحدة، وبعدها اضغط إعادة القراءة.',
      );
      return;
    }
    final List<RouterDevice> targets =
        _targets.where((RouterDevice d) => d.ip.trim().isNotEmpty).toList();
    if (targets.isEmpty) {
      await _message('مفيش جهاز مختار عنده عنوان IP نقراه، فمفيش مطابقة وجهة.');
      return;
    }
    final bool? ok = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('حد التنزيل'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text('هيتكتب حد تنزيل $_downloadKbps كيلوبت (٥ ميجا) على الوجهة دي:'),
              ...targets.map((RouterDevice d) => Text('· ${d.name} — ${d.ip}')),
              const SizedBox(height: 8),
              const Text('المطابقة بالـIP: لو الراوتر وزّع IP تاني للجهاز بعد كده، القاعدة تبقى على العنوان القديم.'),
              const Text('لو جهاز واحد طلع مش مؤكد، هنوقف ومش هنكمّل على الباقي.'),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('اكتب')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    final List<String> lines = <String>[];
    bool stopped = false;
    for (final RouterDevice d in targets) {
      final WriteOutcome out = await QosProbe(widget.client).applyDownloadLimit(
        before: qos,
        ip: d.ip,
        mac: d.mac,
        kbps: _downloadKbps,
      );
      lines.add('${d.name}: ${out.message}');
      if (!out.isOk) {
        stopped = true;
        break;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    await showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        title: const Text('نتيجة حد التنزيل'),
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
                const Text('وقفنا عند أول جهاز مش مؤكد. راجع صفحة QoS قبل أي محاولة تانية.'),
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
