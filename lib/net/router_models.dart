/// جدول الموديل ← العنوان الافتراضي.
///
/// القايمة نفسها جاية من بوست مطوّر تطبيق راوتر تاني (تليجرام 303422840)،
/// وكل عنوان هنا اقتراح بيتجرب فعليًا؛ مفيش حاجة بتتأكد من الجدول.
class RouterModels {
  /// موديلات الفيبر اللي البوست ذكرها.
  static const List<String> knownModels = <String>[
    'HG8145V5',
    'HG8141A5',
    'HS8545M',
    'HS8125C',
    'HG8145X6-10',
    'HG8145X7-10',
    'F679L',
    'F670L',
    'F660',
    'F6600P',
    'F6705',
    'F680',
    'HG6145D2',
    'HG6145F3',
    'TG7161U',
    'TG5241',
    'G83',
    'G-2426G-P',
  ];

  /// عناوين افتراضية معروفة. الأكيد منها من البوست: هواوي HG8145V5 = 192.168.100.1،
  /// والباقي العنوان الشائع لعائلته (اقتراح، مش حقيقة مؤكدة).
  static const Map<String, String> defaults = <String, String>{
    'HG8145V5': '192.168.100.1',
    'HG8141A5': '192.168.100.1',
    'HS8545M': '192.168.100.1',
    'HS8125C': '192.168.100.1',
    'HG8145X6-10': '192.168.100.1',
    'HG8145X7-10': '192.168.100.1',
    'F679L': '192.168.1.1',
    'F670L': '192.168.1.1',
    'F660': '192.168.1.1',
    'F6600P': '192.168.1.1',
    'F6705': '192.168.1.1',
    'F680': '192.168.1.1',
    'HG6145D2': '192.168.1.1',
    'HG6145F3': '192.168.1.1',
    'TG7161U': '192.168.1.1',
    'TG5241': '192.168.1.1',
    'G83': '192.168.1.1',
    'G-2426G-P': '192.168.1.1',
  };

  /// العنوان المقترح لموديل معروف، أو null.
  static String? defaultAddress(String? model) {
    if (model == null) return null;
    final String m = model.toUpperCase();
    for (final MapEntry<String, String> e in defaults.entries) {
      if (m.contains(e.key.toUpperCase())) return e.value;
    }
    return null;
  }

  /// كل العناوين الافتراضية في الجدول، من غير تكرار.
  static List<String> knownDefaultAddresses() {
    final List<String> out = <String>[];
    for (final String ip in defaults.values) {
      if (!out.contains(ip)) out.add(ip);
    }
    return out;
  }
}
