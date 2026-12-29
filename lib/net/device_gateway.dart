import 'dart:io';

import 'package:flutter/services.dart';

import '../zte/zte_client.dart';

/// عنوان الراوتر الحقيقي من نظام أندرويد (بوابة شبكة الواي فاي).
///
/// ده المصدر الأول: مش قيمة مكتوبة في الكود، ومش تخمين من عنوان الموبايل.
class DeviceGateway {
  static const MethodChannel _channel = MethodChannel('router_control/system');

  /// آخر قيمة خام رجعت من النظام، للتشخيص.
  static String? lastRaw;
  static String? lastError;

  static Future<String?> read() async {
    if (!Platform.isAndroid) return null;
    try {
      final String? raw = await _channel.invokeMethod<String>('gateway');
      lastRaw = raw;
      lastError = null;
      if (raw == null || raw.isEmpty) return null;
      try {
        return ZteClient.normalizeRouterIpv4(raw);
      } on FormatException {
        return null;
      }
    } on PlatformException catch (e) {
      lastError = e.message ?? e.code;
      return null;
    } on MissingPluginException {
      lastError = 'جسر النظام مش موجود في النسخة دي.';
      return null;
    }
  }

  static Future<void> openWifiSettings() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<void>('wifiSettings');
    } catch (_) {}
  }
}
