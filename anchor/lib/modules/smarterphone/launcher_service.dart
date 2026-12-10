import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/platform/native_bridge.dart';

@immutable
class InstalledAppInfo {
  final String packageName;
  final String label;
  final bool isSystem;
  final bool isGame;

  const InstalledAppInfo({
    required this.packageName,
    required this.label,
    this.isSystem = false,
    this.isGame = false,
  });

  String get firstLetter {
    final trimmed = label.trim().toUpperCase();
    if (trimmed.isEmpty) return '#';
    final code = trimmed.codeUnitAt(0);
    return (code >= 65 && code <= 90) ? trimmed[0] : '#';
  }
}

@immutable
class PhoneSystemStatus {
  final int batteryLevel;
  final bool isCharging;
  final bool isDefaultLauncher;
  final String networkType;
  final int freeRamMb;
  final double batteryTempC;

  const PhoneSystemStatus({
    this.batteryLevel = -1,
    this.isCharging = false,
    this.isDefaultLauncher = false,
    this.networkType = 'WIFI',
    this.freeRamMb = -1,
    this.batteryTempC = 0.0,
  });
}

/// Platform bridge to query and launch Android apps, control media playback,
/// and toggle Anchor as the phone's Home launcher.
class LauncherService {
  LauncherService._();
  static final LauncherService instance = LauncherService._();

  final Map<String, Uint8List?> _iconCache = {};

  static bool get _isAndroid => !kIsWeb && Platform.isAndroid;
  static bool get _supportsNativeHost =>
      !kIsWeb && (Platform.isAndroid || Platform.isMacOS);

  Future<List<InstalledAppInfo>> getInstalledApps({
    bool includeSystem = false,
  }) async {
    if (!_supportsNativeHost) return _demoApps;
    try {
      final raw = await NativeBridge.launcherChannel
          .invokeListMethod<Map<dynamic, dynamic>>(
        'getInstalledApps',
        {'includeSystem': includeSystem},
      );
      if (raw == null || raw.isEmpty) return _demoApps;
      return raw
          .map((item) => InstalledAppInfo(
                packageName: item['packageName'] as String? ?? '',
                label: item['label'] as String? ?? '',
                isSystem: item['isSystem'] as bool? ?? false,
                isGame: item['isGame'] as bool? ?? false,
              ))
          .where((a) => a.packageName.isNotEmpty)
          .toList();
    } on MissingPluginException {
      return _demoApps;
    } on PlatformException {
      return _demoApps;
    }
  }

  Future<Uint8List?> getAppIcon(String packageName) async {
    if (!_supportsNativeHost) return null;
    if (_iconCache.containsKey(packageName)) return _iconCache[packageName];
    try {
      final bytes = await NativeBridge.launcherChannel.invokeMethod<Uint8List>(
        'getAppIcon',
        {'packageName': packageName},
      );
      _iconCache[packageName] = bytes;
      return bytes;
    } catch (_) {
      _iconCache[packageName] = null;
      return null;
    }
  }

  Future<bool> launchApp(String packageName) async {
    if (!_supportsNativeHost) return false;
    try {
      return await NativeBridge.launcherChannel.invokeMethod<bool>(
            'launchApp',
            {'packageName': packageName},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openQuickApp(String kind) async {
    if (!_supportsNativeHost) return false;
    try {
      return await NativeBridge.launcherChannel.invokeMethod<bool>(
            'openQuickApp',
            {'kind': kind},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> openAppInfo(String packageName) async {
    if (!_isAndroid) return;
    try {
      await NativeBridge.launcherChannel.invokeMethod(
        'openAppInfo',
        {'packageName': packageName},
      );
    } catch (_) {}
  }

  Future<void> openHomeLauncherSettings() async {
    if (!_isAndroid) return;
    try {
      await NativeBridge.launcherChannel
          .invokeMethod('openHomeLauncherSettings');
    } catch (_) {}
  }

  Future<void> dispatchMediaKey(String action) async {
    if (!_isAndroid) return;
    try {
      await NativeBridge.launcherChannel.invokeMethod(
        'dispatchMediaKey',
        {'action': action},
      );
    } catch (_) {}
  }

  Future<bool> isGeminiInstalled() async {
    if (!_supportsNativeHost) return false;
    try {
      return await NativeBridge.launcherChannel
              .invokeMethod<bool>('isGeminiInstalled') ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> sendToGeminiApp(String prompt) async {
    if (!_supportsNativeHost) return false;
    try {
      return await NativeBridge.launcherChannel.invokeMethod<bool>(
            'sendToGeminiApp',
            {'prompt': prompt},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> getOptimizationReport() async {
    if (!_supportsNativeHost) {
      return {
        'freeRamMb': 3420,
        'totalRamMb': 8192,
        'freeStorageGb': 48.2,
        'totalStorageGb': 128.0,
        'batteryLevel': 84,
        'isCharging': false,
        'batteryTempC': 33.4,
        'powerSaveMode': false,
        'anchorBatteryUnrestricted': true,
        'usagePermission': false,
        'networkType': 'WIFI',
        'bgmiInstalled': true,
        'geminiInstalled': true,
      };
    }
    try {
      return await NativeBridge.launcherChannel
              .invokeMapMethod<String, dynamic>('getOptimizationReport') ??
          const {};
    } catch (_) {
      return const {};
    }
  }

  Future<bool> openOptimizationSetting(String target) async {
    if (!_supportsNativeHost) return false;
    try {
      return await NativeBridge.launcherChannel.invokeMethod<bool>(
            'openOptimizationSetting',
            {'target': target},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Toggles Android system-wide Monochromacy (Black & White across all apps)
  /// when `WRITE_SECURE_SETTINGS` has been granted.
  Future<Map<String, dynamic>> setSystemGrayscale(bool enabled) async {
    if (!_supportsNativeHost) {
      return {'applied': false, 'permissionGranted': false, 'enabled': false};
    }
    try {
      return await NativeBridge.launcherChannel.invokeMapMethod<String, dynamic>(
            'setSystemGrayscale',
            {'enabled': enabled},
          ) ??
          const {'applied': false, 'permissionGranted': false, 'enabled': false};
    } catch (_) {
      return const {'applied': false, 'permissionGranted': false, 'enabled': false};
    }
  }

  Future<PhoneSystemStatus> getSystemStatus() async {
    if (!_supportsNativeHost) {
      return const PhoneSystemStatus(batteryLevel: 84, isCharging: false);
    }
    try {
      final map = await NativeBridge.launcherChannel
          .invokeMapMethod<String, dynamic>('getSystemStatus');
      if (map == null) return const PhoneSystemStatus();
      return PhoneSystemStatus(
        batteryLevel: map['batteryLevel'] as int? ?? -1,
        isCharging: map['isCharging'] as bool? ?? false,
        isDefaultLauncher: map['isDefaultLauncher'] as bool? ?? false,
        networkType: map['networkType'] as String? ?? 'WIFI',
        freeRamMb: map['freeRamMb'] as int? ?? -1,
        batteryTempC: (map['batteryTempC'] as num?)?.toDouble() ?? 0.0,
      );
    } catch (_) {
      return const PhoneSystemStatus();
    }
  }

  Future<bool> revealPathInFinder(String path) async {
    if (kIsWeb || !Platform.isMacOS) return false;
    try {
      return await NativeBridge.launcherChannel.invokeMethod<bool>(
            'revealPathInFinder',
            {'path': path},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> openUrl(String url) async {
    if (kIsWeb || !Platform.isMacOS) return false;
    try {
      return await NativeBridge.launcherChannel.invokeMethod<bool>(
            'openUrl',
            {'url': url},
          ) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static const List<InstalledAppInfo> _demoApps = [
    InstalledAppInfo(packageName: 'quick:phone', label: 'Phone'),
    InstalledAppInfo(packageName: 'quick:messages', label: 'Messages'),
    InstalledAppInfo(packageName: 'quick:camera', label: 'Camera'),
    InstalledAppInfo(packageName: 'com.whatsapp', label: 'WhatsApp'),
    InstalledAppInfo(
        packageName: 'com.google.android.apps.maps', label: 'Maps'),
    InstalledAppInfo(
        packageName: 'com.google.android.calendar', label: 'Calendar'),
    InstalledAppInfo(packageName: 'com.spotify.music', label: 'Music'),
    InstalledAppInfo(packageName: 'com.instagram.android', label: 'Instagram'),
    InstalledAppInfo(
        packageName: 'com.google.android.youtube', label: 'YouTube'),
  ];
}
