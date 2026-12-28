import 'zte_client.dart';

/// نتيجة أي محاولة كتابة على الراوتر.
/// مفيش "نجاح" غير لما القراءة بعد الكتابة تأكد إن التغيير موجود.
enum WriteStatus { ok, blocked, unverified, error }

class WriteOutcome {
  const WriteOutcome(this.status, this.message);

  final WriteStatus status;
  final String message;

  bool get isOk => status == WriteStatus.ok;

  static WriteOutcome asBlocked(String message) => WriteOutcome(WriteStatus.blocked, message);
  static WriteOutcome asOk(String message) => WriteOutcome(WriteStatus.ok, message);
  static WriteOutcome asUnverified(String message) => WriteOutcome(WriteStatus.unverified, message);
  static WriteOutcome asError(String message) => WriteOutcome(WriteStatus.error, message);
}

/// كل قاعدة بيكتبها التطبيق بتاخد الاسم ده، عشان الرجوع يلاقيها بسهولة.
const String appRulePrefix = 'AK-';

/// نافذة زمنية في اليوم، بالدقايق من نص الليل.
class TimeWindow {
  const TimeWindow(this.startMin, this.endMin);

  final int startMin;
  final int endMin;

  static String hhmm(int minutes) {
    final int h = minutes ~/ 60;
    final int m = minutes % 60;
    return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}';
  }

  String get startText => hhmm(startMin);
  String get endText => hhmm(endMin);

  /// ١٢ بالليل لـ٦ الصبح بتوقيت القاهرة.
  static const TimeWindow midnightToSix = TimeWindow(0, 360);

  /// بتحول نص زي "06:00" أو "6:0" أو رقم دقايق لنافذة. بترجع null لو مش مفهوم.
  static int? minutesOf(String raw) {
    final String t = raw.trim();
    if (t.isEmpty) return null;
    final RegExpMatch? m = RegExp(r'^(\d{1,2}):(\d{1,2})').firstMatch(t);
    if (m != null) {
      final int? h = int.tryParse(m.group(1)!);
      final int? mm = int.tryParse(m.group(2)!);
      if (h == null || mm == null || h > 23 || mm > 59) return null;
      return h * 60 + mm;
    }
    final int? plain = int.tryParse(t);
    if (plain != null && plain >= 0 && plain <= 1439) return plain;
    return null;
  }
}

/// قاعدة رقابة أبوية كما قرأناها من الراوتر.
class ParentalRule {
  const ParentalRule({
    required this.raw,
    required this.mac,
    required this.name,
    required this.identity,
    required this.enabled,
    required this.startMin,
    required this.endMin,
    required this.daysText,
    required this.actionText,
  });

  final Map<String, String> raw;
  final String mac;
  final String name;
  final String identity;
  final bool enabled;
  final int? startMin;
  final int? endMin;
  final String daysText;
  final String actionText;

  bool get blocksInternet {
    final String a = actionText.toLowerCase();
    return a.isEmpty || a.contains('ban') || a.contains('block') || a.contains('deny');
  }

  String get windowText {
    if (startMin == null || endMin == null) return 'الوقت مش مفهوم';
    return '${TimeWindow.hhmm(startMin!)} – ${TimeWindow.hhmm(endMin!)}';
  }
}

/// أسماء الحقول كما هي على الراوتر. بنتعلمها من قاعدة موجودة، مش بنفترضها.
class ParentalSchema {
  const ParentalSchema({
    required this.macField,
    required this.nameField,
    required this.identityField,
    required this.enableField,
    required this.startField,
    required this.endField,
    required this.daysField,
    required this.actionField,
    required this.idField,
    required this.fieldNames,
  });

  final String macField;
  final String? nameField;
  final String? identityField;
  final String? enableField;
  final String? startField;
  final String? endField;
  final String? daysField;
  final String? actionField;
  final String? idField;
  final List<String> fieldNames;

  bool get canCopy => macField.isNotEmpty && startField != null && endField != null;

  static ParentalSchema? learn(List<Map<String, String>> rows) {
    if (rows.isEmpty) return null;
    final Map<String, String> merged = <String, String>{};
    for (final Map<String, String> row in rows) {
      for (final MapEntry<String, String> e in row.entries) {
        merged[e.key] = e.value;
      }
    }
    String? pickExact(List<String> names) {
      for (final String n in names) {
        for (final String k in merged.keys) {
          if (k.toLowerCase() == n) return k;
        }
      }
      return null;
    }

    String? pickContains(List<String> parts) {
      for (final String p in parts) {
        for (final String k in merged.keys) {
          if (k.toLowerCase().contains(p)) return k;
        }
      }
      return null;
    }

    final String? mac = pickExact(<String>['macaddress', 'mac', 'devmac', 'hostmac', 'clientmac']) ??
        pickContains(<String>['mac']);
    if (mac == null) return null;

    final String? start = pickExact(<String>['timestart', 'starttime', 'start', 'begin', 'from']) ??
        pickContains(<String>['start', 'begin']);
    final String? end = pickExact(<String>['timeend', 'endtime', 'end', 'stop', 'to']) ??
        pickContains(<String>['end', 'stop']);

    return ParentalSchema(
      macField: mac,
      nameField: pickExact(<String>['name', 'rulename', 'policyname']) ?? pickContains(<String>['name']),
      identityField: pickExact(<String>['useridentity', 'identity', 'hostname', 'devicename']) ??
          pickContains(<String>['identity']),
      enableField: pickExact(<String>['enable', 'enabled', 'active', 'status']),
      startField: start,
      endField: end,
      daysField: pickExact(<String>['days', 'day', 'weekdays', 'repeat']) ?? pickContains(<String>['day']),
      actionField: pickExact(<String>['action', 'filteraction', 'policy']) ?? pickContains(<String>['action']),
      idField: pickExact(<String>['id', 'instid', 'index', 'instanceid']),
      fieldNames: merged.keys.toList(),
    );
  }

  ParentalRule toRule(Map<String, String> row) {
    String value(String? field) => field == null ? '' : (row[field] ?? '').trim();
    final String enabledRaw = value(enableField).toLowerCase();
    final bool enabled = !(enabledRaw == '0' || enabledRaw == 'false' || enabledRaw == 'no' || enabledRaw == 'off');
    return ParentalRule(
      raw: row,
      mac: value(macField),
      name: value(nameField),
      identity: value(identityField),
      enabled: enabled,
      startMin: TimeWindow.minutesOf(value(startField)),
      endMin: TimeWindow.minutesOf(value(endField)),
      daysText: value(daysField),
      actionText: value(actionField),
    );
  }

  /// بنبني حقول قاعدة جديدة من نسخة قاعدة موجودة، وبنغيّر بس اللي بيعرّف الجهاز.
  /// لو أي حقل لسه بيشاور على الجهاز القديم، بنرجع null بدل ما نكتب قاعدة
  /// ممكن تتحط على الجهاز الغلط.
  Map<String, String>? copyFor({
    required Map<String, String> template,
    required String templateMac,
    required String newMac,
    required String newName,
  }) {
    final Map<String, String> out = Map<String, String>.from(template);
    final String oldMac = templateMac.trim().toLowerCase();
    final String target = newMac.trim();
    if (idField != null) out.remove(idField);
    for (final String key in out.keys.toList()) {
      final String val = (out[key] ?? '').trim().toLowerCase();
      if (oldMac.isNotEmpty && val == oldMac) out[key] = target;
    }
    if (nameField != null) out[nameField!] = newName;
    final String? ident = identityField;
    if (ident != null && ident != nameField) {
      final String identVal = (out[ident] ?? '').trim().toLowerCase();
      if (identVal == oldMac || identVal.isEmpty) out[ident] = target;
    }
    out[macField] = target;
    for (final MapEntry<String, String> e in out.entries) {
      if (oldMac.isNotEmpty && e.value.trim().toLowerCase() == oldMac) return null;
    }
    bool hasTarget = false;
    for (final String v in out.values) {
      if (v.trim().toLowerCase() == target.toLowerCase()) {
        hasTarget = true;
        break;
      }
    }
    if (!hasTarget) return null;
    return out;
  }
}

/// حالة قراءة صفحة الرقابة الأبوية.
class ParentalRead {
  const ParentalRead({
    required this.rules,
    required this.schema,
    required this.tagUsed,
    required this.instUsed,
    required this.error,
  });

  final List<ParentalRule> rules;
  final ParentalSchema? schema;
  final String tagUsed;
  final String instUsed;
  final String? error;

  bool get canWrite => schema != null && schema!.canCopy;
}

/// قراءة الرقابة الأبوية فقط. لا توجد عمليات كتابة في v0.1.4.
class ParentalControl {
  ParentalControl(this.client);

  final ZteClient client;

  static const List<String> tags = <String>['firewall_parentctrl_lua.lua'];
  static const List<String> instIds = <String>[
    'OBJ_FIREWALL_PARENTALCTRL_ID',
    'OBJ_PARENTALCONTROL_ID',
    'OBJ_FIREWALL_PARENTAL_CONTROL_ID',
    'OBJ_PCTRL_ID',
  ];

  Future<ParentalRead> read() async {
    String? lastError;
    for (final String tag in tags) {
      for (final String inst in instIds) {
        try {
          final List<Map<String, String>> rows = await client.readInstances(
            view: ZteClient.parentalView,
            tag: tag,
            instId: inst,
          );
          if (rows.isEmpty) continue;
          final ParentalSchema? schema = ParentalSchema.learn(rows);
          final List<ParentalRule> rules = <ParentalRule>[];
          if (schema != null) {
            for (final Map<String, String> r in rows) {
              rules.add(schema.toRule(r));
            }
          }
          return ParentalRead(
            rules: rules,
            schema: schema,
            tagUsed: tag,
            instUsed: inst,
            error: null,
          );
        } catch (e) {
          lastError = e.toString();
        }
      }
    }
    return ParentalRead(
      rules: const <ParentalRule>[],
      schema: null,
      tagUsed: tags.first,
      instUsed: instIds.first,
      error: lastError,
    );
  }

  /// أول قاعدة مطابقة للجدول المطلوب، عشان نتعلم منها وننسخها.
  static ParentalRule? templateFor(List<ParentalRule> rules, TimeWindow window) {
    for (final ParentalRule r in rules) {
      if (!r.enabled || !r.blocksInternet) continue;
      if (r.startMin == window.startMin && r.endMin == window.endMin) return r;
    }
    return null;
  }

  /// القواعد اللي التطبيق نفسه كتبها (باسمه)، عشان الرجوع يمسحها لوحده.
  static List<ParentalRule> appRules(ParentalRead read) {
    return read.rules
        .where((ParentalRule r) => r.name.startsWith(appRulePrefix))
        .toList();
  }

  /// بتضيف قاعدة لجهاز واحد، وبعدها بتقرا تاني وتتأكد.
  Future<WriteOutcome> addRule({
    required ParentalRead before,
    required ParentalRule template,
    required String mac,
    required String name,
  }) async {
    final ParentalSchema? schema = before.schema;
    if (schema == null || !schema.canCopy) {
      return WriteOutcome.asBlocked('مفيش أسماء حقول مؤكدة من الراوتر، فمفيش كتابة.');
    }
    final Map<String, String>? params = schema.copyFor(
      template: template.raw,
      templateMac: template.mac,
      newMac: mac,
      newName: name,
    );
    if (params == null) {
      return WriteOutcome.asBlocked('مش قادرين ننسخ القاعدة بأمان للجهاز ده.');
    }
    final String action = await _actionFor('Add');
    if (action.isEmpty) {
      return WriteOutcome.asBlocked('مش لاقيينين اسم أمر الإضافة في صفحة الراوتر، فمفيش كتابة.');
    }
    params['IF_ACTION'] = action;
    try {
      final String response = await client.menuWrite(
        tag: before.tagUsed,
        instId: before.instUsed,
        params: params,
      );
      if (!ZteClient.responseOk(response)) {
        return WriteOutcome.asError('الراوتر رفض الطلب. مفيش تغيير.');
      }
    } catch (e) {
      return WriteOutcome.asError('الطلب مشي وصل. مفيش تغيير مؤكد.');
    }
    final ParentalRead after = await read();
    for (final ParentalRule r in after.rules) {
      if (r.mac.toLowerCase() != mac.trim().toLowerCase()) continue;
      if (r.startMin == template.startMin && r.endMin == template.endMin && r.enabled) {
        return WriteOutcome.asOk('القراءة أكدت القاعدة على الجهاز: ${r.windowText}.');
      }
      return WriteOutcome.asUnverified('القاعدة ظهرت بس بجدول مختلف (${r.windowText}). راجعها من صفحة الراوتر.');
    }
    return WriteOutcome.asUnverified(
      'الراوتر قبل الطلب، لكن القراءة مش لاقية قاعدة للجهاز ده. متعتمدش عليها، وراجع صفحة الرقابة الأبوية.',
    );
  }

  /// بتمسح قاعدة كتبها التطبيق، وبتتأكد بالقراءة إنها اختفت.
  Future<WriteOutcome> removeRule(ParentalRead state, ParentalRule rule) async {
    final ParentalSchema? schema = state.schema;
    if (schema == null) return WriteOutcome.asBlocked('مفيش أسماء حقول مؤكدة، فمفيش مسح.');
    final String? idField = schema.idField;
    if (idField == null) {
      return WriteOutcome.asBlocked('مش عارفين رقم القاعدة على الراوتر، فمفيش مسح من التطبيق. امسحها من صفحة الراوتر.');
    }
    final String id = (rule.raw[idField] ?? '').trim();
    if (id.isEmpty) return WriteOutcome.asBlocked('رقم القاعدة مش موجود في القراءة، فمفيش مسح.');
    final String action = await _actionFor('Delete');
    if (action.isEmpty) return WriteOutcome.asBlocked('مش لاقيينين اسم أمر المسح في صفحة الراوتر.');
    final Map<String, String> params = <String, String>{
      'IF_ACTION': action,
      idField: id,
      schema.macField: rule.mac,
    };
    try {
      final String response = await client.menuWrite(
        tag: state.tagUsed,
        instId: state.instUsed,
        params: params,
      );
      if (!ZteClient.responseOk(response)) return WriteOutcome.asError('الراوتر رفض المسح.');
    } catch (_) {
      return WriteOutcome.asError('طلب المسح مشي وصل.');
    }
    final ParentalRead after = await read();
    for (final ParentalRule r in after.rules) {
      if (r.mac.toLowerCase() == rule.mac.toLowerCase() && r.name == rule.name) {
        return WriteOutcome.asUnverified('القاعدة لسه موجودة بعد المسح. امسحها من صفحة الراوتر.');
      }
    }
    return WriteOutcome.asOk('القراءة أكدت إن القاعدة اتشالت.');
  }

  Future<String> _actionFor(String preferred) async {
    try {
      final String html = await client.menuView(ZteClient.parentalView);
      final List<String> actions = _actionsIn(html);
      if (actions.contains(preferred)) return preferred;
      for (final String a in actions) {
        if (a.toLowerCase() == preferred.toLowerCase()) return a;
      }
    } catch (_) {}
    return '';
  }

  static List<String> _actionsIn(String html) {
    final Set<String> out = <String>{};
    final RegExp re = RegExp(r'''IF_ACTION\s*[=:,]\s*['"]([A-Za-z_]+)['"]''');
    for (final RegExpMatch m in re.allMatches(html)) {
      final String? g = m.group(1);
      if (g != null && g.isNotEmpty) out.add(g);
    }
    return out.toList();
  }
}

/// أسماء حقول QoS كما هي على الراوتر. بتتعلم من قاعدة موجودة، مش بتفترض.
class QosSchema {
  const QosSchema({
    required this.nameField,
    required this.rateField,
    required this.idField,
    required this.macField,
    required this.policingRefField,
    required this.ingressField,
    required this.destIpField,
    required this.sample,
  });

  final String nameField;
  final String? rateField;
  final String? idField;
  final String? macField;
  final String? policingRefField;
  final String? ingressField;
  final String? destIpField;
  final Map<String, String> sample;

  static String? _pick(Map<String, String> keys, List<String> exact, List<String> contains) {
    for (final String n in exact) {
      for (final String k in keys.keys) {
        if (k.toLowerCase() == n) return k;
      }
    }
    for (final String c in contains) {
      for (final String k in keys.keys) {
        if (k.toLowerCase().contains(c)) return k;
      }
    }
    return null;
  }

  static Map<String, String> _merge(List<Map<String, String>> rows) {
    final Map<String, String> m = <String, String>{};
    for (final Map<String, String> r in rows) {
      for (final MapEntry<String, String> e in r.entries) {
        m[e.key] = e.value;
      }
    }
    return m;
  }

  /// قاعدة Traffic Policing: الاسم + المعدل بالكيلوبت.
  static QosSchema? policing(List<Map<String, String>> rows) {
    if (rows.isEmpty) return null;
    final Map<String, String> m = _merge(rows);
    final String? name = _pick(m, <String>['name', 'policyname'], <String>['name']);
    final String? rate = _pick(m, <String>['committedrate', 'rate', 'cir'], <String>['rate']);
    if (name == null || rate == null) return null;
    return QosSchema(
      nameField: name,
      rateField: rate,
      idField: _pick(m, <String>['id', 'index'], <String>['index']),
      macField: null,
      policingRefField: null,
      ingressField: null,
      destIpField: null,
      sample: m,
    );
  }

  /// قاعدة Classification: الاسم + الماك المصدر + رقم قاعدة الـPolicing.
  static QosSchema? classification(List<Map<String, String>> rows) {
    if (rows.isEmpty) return null;
    final Map<String, String> m = _merge(rows);
    final String? name = _pick(m, <String>['name'], <String>['name']);
    final String? mac = _pick(m, <String>['sourcemac', 'srcmac', 'macaddress'], <String>['mac']);
    if (name == null || mac == null) return null;
    return QosSchema(
      nameField: name,
      rateField: null,
      idField: _pick(m, <String>['id', 'index'], <String>['index']),
      macField: mac,
      policingRefField: _pick(m, <String>['trafficpolicingruleindex', 'policingruleindex', 'policingindex'], <String>['policing']),
      ingressField: _pick(m, <String>['ingress', 'direction', 'interface'], <String>['ingress']),
      destIpField: _pick(m, <String>['destinationip', 'destip', 'destinationipaddress'], <String>['destip']),
      sample: m,
    );
  }
}

/// حالة QoS كما هي مقروءة، ومعاها اللي محتاجينه للكتابة.
class QosStatus {
  const QosStatus({
    required this.switchOn,
    required this.classifications,
    required this.policing,
    required this.note,
    this.policingTag = '',
    this.classificationTag = '',
    this.policingRows = const <Map<String, String>>[],
    this.classificationRows = const <Map<String, String>>[],
    this.policingSchema,
    this.classificationSchema,
    this.wanIngressValue,
    this.lanIngressValue,
  });

  final bool? switchOn;
  final int classifications;
  final int policing;
  final String note;
  final String policingTag;
  final String classificationTag;
  final List<Map<String, String>> policingRows;
  final List<Map<String, String>> classificationRows;
  final QosSchema? policingSchema;
  final QosSchema? classificationSchema;

  /// قيمة اتجاه WAN وLAN كما هي في قايمة الصفحة نفسها (مش تخمين).
  final String? wanIngressValue;
  final String? lanIngressValue;

  /// حد التنزيل بيتطبق على الوجهة (IP) على اتجاه WAN، ومحتاج:
  /// QoS شغال + قاعدة مرجعية + إن الصفحة نفسها تعرض اتجاه WAN.
  bool get canWriteDownload =>
      switchOn == true &&
      policingSchema != null &&
      classificationSchema != null &&
      classificationSchema!.destIpField != null &&
      wanIngressValue != null;

  bool get canWrite =>
      switchOn == true && policingSchema != null && classificationSchema != null;

  List<Map<String, String>> get appPolicing => policingRows
      .where((Map<String, String> r) =>
          (r[policingSchema?.nameField ?? ''] ?? '').startsWith(appRulePrefix))
      .toList();

  List<Map<String, String>> get appClassifications => classificationRows
      .where((Map<String, String> r) =>
          (r[classificationSchema?.nameField ?? ''] ?? '').startsWith(appRulePrefix))
      .toList();
}

class QosProbe {
  QosProbe(this.client);

  final ZteClient client;

  static const String view = 'qos&Menu3Location=0';
  static const List<String> classificationTags = <String>[
    'qos_classification_lua.lua',
    'qos_classify_lua.lua',
  ];
  static const List<String> policingTags = <String>[
    'qos_policing_lua.lua',
    'qos_trafficpolicing_lua.lua',
  ];

  Future<QosStatus> read() async {
    bool? switchOn;
    String note = 'صفحة QoS مش مقروءة من التطبيق لسه.';
    try {
      final List<Map<String, String>> global =
          await client.readInstances(view: view, tag: 'qos_global_lua.lua');
      if (global.isNotEmpty) {
        for (final MapEntry<String, String> e in global.first.entries) {
          final String k = e.key.toLowerCase();
          if (k.contains('enable') || k.contains('switch')) {
            final String v = e.value.toLowerCase();
            switchOn = !(v == '0' || v == 'off' || v == 'false' || v == 'disable' || v == 'disabled');
            break;
          }
        }
        note = switchOn == true ? 'الـQoS شغال على الراوتر.' : 'الـQoS مقفول على الراوتر.';
      }
    } catch (_) {}

    List<Map<String, String>> classes = const <Map<String, String>>[];
    String classTag = '';
    for (final String tag in classificationTags) {
      try {
        final List<Map<String, String>> rows = await client.readInstances(view: view, tag: tag);
        if (rows.isNotEmpty) {
          classes = rows;
          classTag = tag;
          break;
        }
      } catch (_) {}
    }
    List<Map<String, String>> police = const <Map<String, String>>[];
    String policeTag = '';
    for (final String tag in policingTags) {
      try {
        final List<Map<String, String>> rows = await client.readInstances(view: view, tag: tag);
        if (rows.isNotEmpty) {
          police = rows;
          policeTag = tag;
          break;
        }
      } catch (_) {}
    }
    String? wanValue;
    String? lanValue;
    if (classTag.isNotEmpty) {
      try {
        final String html = await client.menuView(view);
        final Map<String, String> opts = ingressOptions(html);
        wanValue = opts['WAN'];
        lanValue = opts['LAN'];
      } catch (_) {}
    }
    return QosStatus(
      switchOn: switchOn,
      wanIngressValue: wanValue,
      lanIngressValue: lanValue,
      classifications: classes.length,
      policing: police.length,
      note: note,
      policingTag: policeTag,
      classificationTag: classTag,
      policingRows: police,
      classificationRows: classes,
      policingSchema: QosSchema.policing(police),
      classificationSchema: QosSchema.classification(classes),
    );
  }

  /// حد الرفع لكل جهاز: قاعدة Traffic Policing بالمعدل المطلوب، وقاعدة
  /// Classification على Ingress LAN بالماك المصدر. القراءة بعدها بتأكد.
  Future<WriteOutcome> applyUploadLimit({
    required QosStatus before,
    required String mac,
    required int kbps,
  }) async {
    final QosSchema? policing = before.policingSchema;
    final QosSchema? classification = before.classificationSchema;
    if (before.switchOn != true) {
      return WriteOutcome.asBlocked('الـQoS مقفول على الراوتر. لازم يتفتح من صفحة الراوتر الأول.');
    }
    if (policing == null || classification == null) {
      return WriteOutcome.asBlocked(
        'مفيش قاعدة QoS مرجعية على الراوتر نتعلم منها أسماء الحقول، فمفيش كتابة.',
      );
    }
    final String suffix = mac.replaceAll(':', '').toLowerCase();
    final String policeName = '${appRulePrefix}up-${suffix.length >= 4 ? suffix.substring(suffix.length - 4) : suffix}';
    final String classRef = '${appRulePrefix}lan-$policeName';

    final Map<String, String> pParams = Map<String, String>.from(policing.sample);
    if (policing.idField != null) pParams.remove(policing.idField);
    pParams[policing.nameField] = policeName;
    if (policing.rateField != null) pParams[policing.rateField!] = kbps.toString();

    try {
      final String r1 = await client.menuWrite(tag: before.policingTag, params: pParams);
      if (!ZteClient.responseOk(r1)) {
        return WriteOutcome.asError('الراوتر رفض قاعدة السرعة. مفيش تغيير.');
      }
    } catch (_) {
      return WriteOutcome.asError('طلب قاعدة السرعة مشي وصل.');
    }

    final QosStatus afterPolice = await read();
    Map<String, String>? created;
    for (final Map<String, String> row in afterPolice.policingRows) {
      if ((row[policing.nameField] ?? '') == policeName) {
        created = row;
        break;
      }
    }
    if (created == null) {
      return WriteOutcome.asUnverified('الراوتر قبل قاعدة السرعة، لكن القراءة مش لاقياها. متعتمدش عليها.');
    }

    final Map<String, String> cParams = Map<String, String>.from(classification.sample);
    if (classification.idField != null) cParams.remove(classification.idField);
    cParams[classification.nameField] = classRef;
    if (classification.macField != null) cParams[classification.macField!] = mac;
    if (classification.policingRefField != null && policing.idField != null) {
      final String ref = (created[policing.idField!] ?? '').trim();
      if (ref.isNotEmpty) cParams[classification.policingRefField!] = ref;
    }

    try {
      final String r2 = await client.menuWrite(tag: before.classificationTag, params: cParams);
      if (!ZteClient.responseOk(r2)) {
        return WriteOutcome.asUnverified(
          'قاعدة السرعة اتكتبت، لكن قاعدة التطبيق على الجهاز اترفضت. حد الرفع مش مطبق، والرجوع متاح.',
        );
      }
    } catch (_) {
      return WriteOutcome.asUnverified(
        'قاعدة السرعة اتكتبت، لكن طلب التطبيق على الجهاز مشي وصل. حد الرفع مش مطبق، والرجوع متاح.',
      );
    }

    final QosStatus after = await read();
    bool rateOk = false;
    for (final Map<String, String> row in after.policingRows) {
      if ((row[policing.nameField] ?? '') != policeName) continue;
      final int? v = int.tryParse((row[policing.rateField ?? ''] ?? '').trim());
      if (v == kbps) rateOk = true;
    }
    bool classOk = false;
    for (final Map<String, String> row in after.classificationRows) {
      if ((row[classification.nameField] ?? '') != classRef) continue;
      final String m = (row[classification.macField ?? ''] ?? '').trim().toLowerCase();
      if (m == mac.toLowerCase()) classOk = true;
    }
    if (rateOk && classOk) {
      return WriteOutcome.asOk('القراءة أكدت حد الرفع $kbps كيلوبت على الجهاز.');
    }
    return WriteOutcome.asUnverified('القراءة مش بتأكد حد الرفع كامل على الجهاز. راجعه من صفحة QoS، والرجوع متاح.');
  }

  /// قايمة اتجاه الـIngress كما هي في صفحة الراوتر: بنقرا قيم WAN وLAN
  /// من الـoptions نفسها، مش بنخمّنها.
  static Map<String, String> ingressOptions(String html) {
    final Map<String, String> out = <String, String>{};
    final RegExp re = RegExp(
      "<option[^>]*value=[\"']([^\"']*)[\"'][^>]*>([^<]*)</option>",
      caseSensitive: false,
    );
    for (final RegExpMatch m in re.allMatches(html)) {
      final String v = (m.group(1) ?? '').trim();
      final String label = (m.group(2) ?? '').trim().toUpperCase();
      if (v.isEmpty) continue;
      if (label == 'WAN' || label.startsWith('WAN ')) out['WAN'] = v;
      if (label == 'LAN' || label.startsWith('LAN ')) out['LAN'] = v;
    }
    return out;
  }

  /// حد التنزيل لكل جهاز: قاعدة Traffic Policing بالمعدل، وقاعدة Classification
  /// على Ingress = WAN بمطابقة عنوان الوجهة (IP الجهاز). القراءة بعدها بتأكد.
  /// لازم يكون للجهاز IP ثابت، لأن المطابقة بالـIP مش بالماك.
  Future<WriteOutcome> applyDownloadLimit({
    required QosStatus before,
    required String ip,
    required String mac,
    required int kbps,
  }) async {
    final QosSchema? policing = before.policingSchema;
    final QosSchema? classification = before.classificationSchema;
    if (before.switchOn != true) {
      return WriteOutcome.asBlocked('الـQoS مقفول على الراوتر. لازم يتفتح من صفحة الراوتر الأول.');
    }
    if (policing == null || classification == null) {
      return WriteOutcome.asBlocked('مفيش قاعدة QoS مرجعية نتعلم منها أسماء الحقول، فمفيش كتابة.');
    }
    final String? destField = classification.destIpField;
    final String? wan = before.wanIngressValue;
    if (destField == null) {
      return WriteOutcome.asBlocked('صفحة Classification مش فيها حقل عنوان وجهة، فمفيش مطابقة لكل جهاز.');
    }
    if (wan == null) {
      return WriteOutcome.asBlocked('صفحة الراوتر مش بتعرض اتجاه WAN في الـIngress، فحد التنزيل مش قابل للكتابة.');
    }
    if (ip.trim().isEmpty) {
      return WriteOutcome.asBlocked('مفيش عنوان IP للجهاز ده في القراءة، فمفيش مطابقة وجهة.');
    }

    final String suffix = mac.replaceAll(':', '').toLowerCase();
    final String tail = suffix.length >= 4 ? suffix.substring(suffix.length - 4) : suffix;
    final String policeName = '${appRulePrefix}dlrate-$tail';
    final String className = '${appRulePrefix}dl-$tail';

    final Map<String, String> pParams = Map<String, String>.from(policing.sample);
    if (policing.idField != null) pParams.remove(policing.idField);
    pParams[policing.nameField] = policeName;
    if (policing.rateField != null) pParams[policing.rateField!] = kbps.toString();
    try {
      final String r1 = await client.menuWrite(tag: before.policingTag, params: pParams);
      if (!ZteClient.responseOk(r1)) {
        return WriteOutcome.asError('الراوتر رفض قاعدة معدل التنزيل. مفيش تغيير.');
      }
    } catch (_) {
      return WriteOutcome.asError('طلب قاعدة معدل التنزيل مشي وصل.');
    }

    final QosStatus afterPolice = await read();
    Map<String, String>? created;
    for (final Map<String, String> row in afterPolice.policingRows) {
      if ((row[policing.nameField] ?? '') == policeName) {
        created = row;
        break;
      }
    }
    if (created == null) {
      return WriteOutcome.asUnverified('الراوتر قبل قاعدة المعدل، لكن القراءة مش لاقياها. متعتمدش عليها.');
    }

    final Map<String, String> cParams = Map<String, String>.from(classification.sample);
    if (classification.idField != null) cParams.remove(classification.idField);
    cParams[classification.nameField] = className;
    cParams[destField] = ip.trim();
    final String? ingressField = classification.ingressField;
    if (ingressField != null) cParams[ingressField] = wan;
    if (classification.policingRefField != null && policing.idField != null) {
      final String ref = (created[policing.idField!] ?? '').trim();
      if (ref.isNotEmpty) cParams[classification.policingRefField!] = ref;
    }

    try {
      final String r2 = await client.menuWrite(tag: before.classificationTag, params: cParams);
      if (!ZteClient.responseOk(r2)) {
        return WriteOutcome.asUnverified(
          'قاعدة المعدل اتكتبت، لكن قاعدة التطبيق على الوجهة اترفضت. حد التنزيل مش مطبق، والرجوع متاح.',
        );
      }
    } catch (_) {
      return WriteOutcome.asUnverified(
        'قاعدة المعدل اتكتبت، لكن طلب التطبيق على الوجهة مشي وصل. حد التنزيل مش مطبق، والرجوع متاح.',
      );
    }

    final QosStatus after = await read();
    bool rateOk = false;
    for (final Map<String, String> row in after.policingRows) {
      if ((row[policing.nameField] ?? '') != policeName) continue;
      final int? v = int.tryParse((row[policing.rateField ?? ''] ?? '').trim());
      if (v == kbps) rateOk = true;
    }
    bool classOk = false;
    for (final Map<String, String> row in after.classificationRows) {
      if ((row[classification.nameField] ?? '') != className) continue;
      final String d = (row[destField] ?? '').trim();
      if (d == ip.trim()) classOk = true;
    }
    if (rateOk && classOk) {
      return WriteOutcome.asOk('القراءة أكدت حد تنزيل $kbps كيلوبت على الوجهة $ip.');
    }
    return WriteOutcome.asUnverified(
      'القراءة مش بتأكد حد التنزيل على الوجهة. راجعه من صفحة QoS، والرجوع متاح.',
    );
  }

  /// بتمسح قواعد التطبيق من QoS، وبتتأكد بالقراءة.
  Future<WriteOutcome> removeAppRules(QosStatus state) async {
    int removed = 0;
    for (final Map<String, String> row in state.appClassifications) {
      final QosSchema? sch = state.classificationSchema;
      if (sch == null || sch.idField == null) break;
      final Map<String, String> params = <String, String>{
        'IF_ACTION': 'Delete',
        sch.idField!: (row[sch.idField!] ?? ''),
        sch.nameField: (row[sch.nameField] ?? ''),
      };
      try {
        await client.menuWrite(tag: state.classificationTag, params: params);
        removed += 1;
      } catch (_) {}
    }
    for (final Map<String, String> row in state.appPolicing) {
      final QosSchema? sch = state.policingSchema;
      if (sch == null || sch.idField == null) break;
      final Map<String, String> params = <String, String>{
        'IF_ACTION': 'Delete',
        sch.idField!: (row[sch.idField!] ?? ''),
        sch.nameField: (row[sch.nameField] ?? ''),
      };
      try {
        await client.menuWrite(tag: state.policingTag, params: params);
        removed += 1;
      } catch (_) {}
    }
    final QosStatus after = await read();
    final int left = after.appPolicing.length + after.appClassifications.length;
    if (left == 0 && removed > 0) {
      return WriteOutcome.asOk('القراءة أكدت إن قواعد التطبيق اتشالت من QoS.');
    }
    if (removed == 0) return WriteOutcome.asBlocked('مفيش قواعد للتطبيق على QoS.');
    return WriteOutcome.asUnverified('فيه $left قاعدة لسه موجودة. امسحها من صفحة QoS.');
  }
}
