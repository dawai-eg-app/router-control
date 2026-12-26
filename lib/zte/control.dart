import 'zte_client.dart';

/// نتيجة أي محاولة كتابة على الراوتر.
///
/// قاعدة ثابتة: مفيش "نجاح" غير لما القراءة بعد الكتابة تأكد إن التغيير موجود.
enum WriteStatus { ok, blocked, unverified, error }

class WriteOutcome {
  const WriteOutcome(this.status, this.message);

  final WriteStatus status;
  final String message;

  bool get isOk => status == WriteStatus.ok;

  static WriteOutcome blocked(String message) => WriteOutcome(WriteStatus.blocked, message);
  static WriteOutcome ok(String message) => WriteOutcome(WriteStatus.ok, message);
  static WriteOutcome unverified(String message) => WriteOutcome(WriteStatus.unverified, message);
  static WriteOutcome error(String message) => WriteOutcome(WriteStatus.error, message);
}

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
  ///
  /// لو أي حقل لسه بيشاور على الجهاز القديم، بنرفض (بنرجع null) بدل ما نكتب
  /// قاعدة ممكن تتحط على الجهاز الغلط.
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
      if (oldMac.isNotEmpty && val == oldMac) {
        out[key] = target;
      }
    }
    if (nameField != null) out[nameField!] = newName;
    final String? ident = identityField;
    if (ident != null && ident != nameField) {
      final String identVal = (out[ident] ?? '').trim().toLowerCase();
      if (identVal == oldMac || identVal.isEmpty) {
        out[ident] = target;
      }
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

/// قراءة وكتابة الرقابة الأبوية. كل كتابة بتتأكد بقراءة بعدها.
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

  /// بتضيف قاعدة لجهاز واحد، وبعدها بتقرا تاني وتتأكد.
  Future<WriteOutcome> addRule({
    required ParentalRead before,
    required ParentalRule template,
    required String mac,
    required String name,
  }) async {
    final ParentalSchema? schema = before.schema;
    if (schema == null || !schema.canCopy) {
      return WriteOutcome.blocked('مفيش أسماء حقول مؤكدة من الراوتر، فمفيش كتابة.');
    }
    final Map<String, String>? params = schema.copyFor(
      template: template.raw,
      templateMac: template.mac,
      newMac: mac,
      newName: name,
    );
    if (params == null) {
      return WriteOutcome.blocked(
        'مش قادرين ننسخ القاعدة بأمان للجهاز ده: فيه حقل لسه بيشاور على الجهاز القديم.',
      );
    }

    final String action = await _addAction();
    if (action.isEmpty) {
      return WriteOutcome.blocked(
        'مش لاقيينين اسم أمر الإضافة في صفحة الراوتر، فمفيش كتابة من غير تأكيد.',
      );
    }

    params['IF_ACTION'] = action;

    try {
      final String response = await client.menuWrite(
        tag: before.tagUsed,
        instId: before.instUsed,
        params: params,
      );
      if (!ZteClient.responseOk(response)) {
        return WriteOutcome.error('الراوتر رفض الطلب. مفيش تغيير.');
      }
    } catch (e) {
      return WriteOutcome.error('الطلب مشي وصل. مفيش تغيير مؤكد: $e');
    }

    final ParentalRead after = await read();
    for (final ParentalRule r in after.rules) {
      if (r.mac.toLowerCase() != mac.trim().toLowerCase()) continue;
      final bool sameWindow = r.startMin == template.startMin && r.endMin == template.endMin;
      if (sameWindow && r.enabled) {
        return WriteOutcome.ok('القراءة أكدت القاعدة على الجهاز: ${r.windowText}.');
      }
      return WriteOutcome.unverified(
        'القاعدة ظهرت للجهاز بس مش بنفس الجدول (${r.windowText}). راجعها من صفحة الراوتر.',
      );
    }
    return WriteOutcome.unverified(
      'الراوتر قبل الطلب، لكن القراءة مش لاقية قاعدة للجهاز ده. متعتمدش عليها، وراجع صفحة الرقابة الأبوية.',
    );
  }

  Future<String> _addAction() async {
    try {
      final String html = await client.menuView(ZteClient.parentalView);
      final List<String> actions = _actionsIn(html);
      for (final String preferred in <String>['Add', 'add', 'Apply', 'apply']) {
        if (actions.contains(preferred)) return preferred;
      }
      if (actions.length == 1) return actions.first;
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

/// حالة QoS كما هي مقروءة. قراءة بس: مفيش كتابة على صفحة QoS في النسخة دي.
class QosStatus {
  const QosStatus({required this.switchOn, required this.classifications, required this.policing, required this.note});

  final bool? switchOn;
  final int classifications;
  final int policing;
  final String note;

  static const String downloadUnsupported =
      'الراوتر مش بيدي حد تنزيل لكل جهاز.';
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
    int classes = 0;
    int police = 0;
    String note = 'صفحة QoS مش مقروءة من التطبيق لسه.';
    try {
      final List<Map<String, String>> global = await client.readInstances(view: view, tag: 'qos_global_lua.lua');
      if (global.isNotEmpty) {
        final Map<String, String> row = global.first;
        for (final MapEntry<String, String> e in row.entries) {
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
    for (final String tag in classificationTags) {
      try {
        final List<Map<String, String>> rows = await client.readInstances(view: view, tag: tag);
        if (rows.isNotEmpty) {
          classes = rows.length;
          break;
        }
      } catch (_) {}
    }
    for (final String tag in policingTags) {
      try {
        final List<Map<String, String>> rows = await client.readInstances(view: view, tag: tag);
        if (rows.isNotEmpty) {
          police = rows.length;
          break;
        }
      } catch (_) {}
    }
    return QosStatus(switchOn: switchOn, classifications: classes, policing: police, note: note);
  }
}
