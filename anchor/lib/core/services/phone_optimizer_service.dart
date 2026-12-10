import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../modules/smarterphone/launcher_service.dart';
import '../../modules/smarterphone/smarterphone_models.dart';
import '../../providers/database_provider.dart';
import 'focus_guard_service.dart';

@immutable
class PhoneOptReport {
  final int freeRamMb;
  final int totalRamMb;
  final double freeStorageGb;
  final double totalStorageGb;
  final int batteryLevel;
  final bool isCharging;
  final double batteryTempC;
  final bool powerSaveMode;
  final bool anchorBatteryUnrestricted;
  final bool systemGrayscaleEnabled;
  final bool writeSecureSettingsGranted;
  final bool usagePermission;
  final String networkType;
  final bool bgmiInstalled;
  final bool geminiInstalled;
  final String? lastActionSummary;
  final String activePreset;

  const PhoneOptReport({
    this.freeRamMb = 0,
    this.totalRamMb = 0,
    this.freeStorageGb = 0,
    this.totalStorageGb = 0,
    this.batteryLevel = -1,
    this.isCharging = false,
    this.batteryTempC = 0,
    this.powerSaveMode = false,
    this.anchorBatteryUnrestricted = false,
    this.systemGrayscaleEnabled = false,
    this.writeSecureSettingsGranted = false,
    this.usagePermission = false,
    this.networkType = 'WIFI',
    this.bgmiInstalled = false,
    this.geminiInstalled = false,
    this.lastActionSummary,
    this.activePreset = 'balanced',
  });

  int get ramUsedPercent => totalRamMb > 0
      ? (((totalRamMb - freeRamMb) / totalRamMb) * 100).round().clamp(0, 100)
      : 0;

  /// Honest thermal / performance readiness check for heavy gaming (BGMI).
  String get gamingHealthNote {
    if (powerSaveMode) {
      return 'Power Saver ON: Android is throttling CPU/GPU clocks. Turn OFF before BGMI.';
    }
    if (batteryTempC >= 40.0) {
      return 'Thermal warning (${batteryTempC.toStringAsFixed(1)}°C): cool phone to stop frame drops.';
    }
    if (ramUsedPercent >= 82) {
      return 'High RAM pressure ($ramUsedPercent%): close background apps & trim cache.';
    }
    return 'Thermals (${batteryTempC.toStringAsFixed(1)}°C) & RAM ($freeRamMb MB free) look healthy.';
  }

  PhoneOptReport copyWith({
    int? freeRamMb,
    int? totalRamMb,
    double? freeStorageGb,
    double? totalStorageGb,
    int? batteryLevel,
    bool? isCharging,
    double? batteryTempC,
    bool? powerSaveMode,
    bool? anchorBatteryUnrestricted,
    bool? systemGrayscaleEnabled,
    bool? writeSecureSettingsGranted,
    bool? usagePermission,
    String? networkType,
    bool? bgmiInstalled,
    bool? geminiInstalled,
    String? lastActionSummary,
    String? activePreset,
  }) {
    return PhoneOptReport(
      freeRamMb: freeRamMb ?? this.freeRamMb,
      totalRamMb: totalRamMb ?? this.totalRamMb,
      freeStorageGb: freeStorageGb ?? this.freeStorageGb,
      totalStorageGb: totalStorageGb ?? this.totalStorageGb,
      batteryLevel: batteryLevel ?? this.batteryLevel,
      isCharging: isCharging ?? this.isCharging,
      batteryTempC: batteryTempC ?? this.batteryTempC,
      powerSaveMode: powerSaveMode ?? this.powerSaveMode,
      anchorBatteryUnrestricted:
          anchorBatteryUnrestricted ?? this.anchorBatteryUnrestricted,
      systemGrayscaleEnabled:
          systemGrayscaleEnabled ?? this.systemGrayscaleEnabled,
      writeSecureSettingsGranted:
          writeSecureSettingsGranted ?? this.writeSecureSettingsGranted,
      usagePermission: usagePermission ?? this.usagePermission,
      networkType: networkType ?? this.networkType,
      bgmiInstalled: bgmiInstalled ?? this.bgmiInstalled,
      geminiInstalled: geminiInstalled ?? this.geminiInstalled,
      lastActionSummary: lastActionSummary ?? this.lastActionSummary,
      activePreset: activePreset ?? this.activePreset,
    );
  }
}

/// Non-root Android performance, BGMI frame-stability, battery, and cache optimizer.
class PhoneOptimizerController extends Notifier<PhoneOptReport> {
  @override
  PhoneOptReport build() {
    refresh();
    return const PhoneOptReport();
  }

  Future<void> refresh() async {
    final map = await LauncherService.instance.getOptimizationReport();
    if (map.isEmpty) return;
    state = state.copyWith(
      freeRamMb: map['freeRamMb'] as int? ?? 0,
      totalRamMb: map['totalRamMb'] as int? ?? 0,
      freeStorageGb: (map['freeStorageGb'] as num?)?.toDouble() ?? 0.0,
      totalStorageGb: (map['totalStorageGb'] as num?)?.toDouble() ?? 0.0,
      batteryLevel: map['batteryLevel'] as int? ?? -1,
      isCharging: map['isCharging'] as bool? ?? false,
      batteryTempC: (map['batteryTempC'] as num?)?.toDouble() ?? 0.0,
      powerSaveMode: map['powerSaveMode'] as bool? ?? false,
      anchorBatteryUnrestricted:
          map['anchorBatteryUnrestricted'] as bool? ?? false,
      systemGrayscaleEnabled:
          map['systemGrayscaleEnabled'] as bool? ?? false,
      writeSecureSettingsGranted:
          map['writeSecureSettingsGranted'] as bool? ?? false,
      usagePermission: map['usagePermission'] as bool? ?? false,
      networkType: map['networkType'] as String? ?? 'WIFI',
      bgmiInstalled: map['bgmiInstalled'] as bool? ?? false,
      geminiInstalled: map['geminiInstalled'] as bool? ?? false,
    );
  }

  /// Apply an actionable non-root optimization profile (`bgmi_boost`, `focus_battery`, `clean_cache`).
  Future<String> applyPreset(String preset) async {
    final guardCtrl = ref.read(focusGuardProvider.notifier);

    if (preset == 'clean_cache') {
      final freedKb = await _trimAnchorTempAndOldMessages();
      await refresh();
      final msg =
          'Cleared ${freedKb}KB temp files/logs. Free RAM: ${state.freeRamMb}MB.';
      state = state.copyWith(activePreset: 'clean_cache', lastActionSummary: msg);
      return msg;
    }

    if (preset == 'bgmi_boost') {
      // Block heavy background social apps that wake network/CPU during matches.
      for (final key in ['instagram', 'youtube', 'facebook', 'snapchat', 'reddit']) {
        final target = kBlockerAppAliases[key];
        if (target != null) {
          await guardCtrl.blockPackage(target.packageName, label: target.label);
        }
      }
      final freedKb = await _trimAnchorTempAndOldMessages();
      await refresh();
      final powerNote = state.powerSaveMode
          ? ' Turn OFF Battery Saver next for full CPU/GPU clocks.'
          : '';
      final msg =
          'BGMI Boost ON: blocked 5 background social apps & trimmed ${freedKb}KB.$powerNote';
      state = state.copyWith(activePreset: 'bgmi_boost', lastActionSummary: msg);
      return msg;
    }

    if (preset == 'focus_battery') {
      await guardCtrl.blockPackage('com.instagram.android', label: 'Instagram');
      await guardCtrl.blockPackage('com.google.android.youtube', label: 'YouTube');
      await guardCtrl.setGameWeekendsOnly(true);
      await ref.read(smarterPhoneProvider.notifier).setColorway('terminal');
      await refresh();
      const msg =
          'Focus Saver ON: dark CRT palette active, Instagram/YT blocked & games locked to weekends.';
      state = state.copyWith(activePreset: 'focus_battery', lastActionSummary: msg);
      return msg;
    }

    await refresh();
    const msg = 'Refreshed live phone metrics.';
    state = state.copyWith(activePreset: 'balanced', lastActionSummary: msg);
    return msg;
  }

  Future<int> _trimAnchorTempAndOldMessages() async {
    int freedBytes = 0;
    try {
      if (!kIsWeb) {
        final tempDir = await getTemporaryDirectory();
        if (tempDir.existsSync()) {
          for (final entity in tempDir.listSync()) {
            if (entity is File && entity.path.endsWith('.png')) {
              final stat = entity.statSync();
              if (DateTime.now().difference(stat.modified).inHours >= 12) {
                freedBytes += stat.size;
                entity.deleteSync();
              }
            }
          }
        }
      }
    } catch (_) {}
    try {
      await ref.read(whatsappDaoProvider).cleanupOldRawMessages(days: 7);
    } catch (_) {}
    return (freedBytes / 1024).round();
  }
}

final phoneOptimizerProvider =
    NotifierProvider<PhoneOptimizerController, PhoneOptReport>(
  PhoneOptimizerController.new,
);
