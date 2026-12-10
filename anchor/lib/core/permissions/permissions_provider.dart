import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/usage_stats_service.dart';

/// Tracks whether all required permissions have been granted.
///
/// Android special permissions are only relevant on Android. On Web, macOS,
/// Windows, Linux, and iOS, this immediately resolves to true so users enter
/// the dashboard without being blocked on Android-only system prompts.
final permissionsGrantedProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb || !Platform.isAndroid) return true;

  final prefs = await SharedPreferences.getInstance();
  final skippedOrGranted = prefs.getBool('permissions_granted') ?? false;
  if (skippedOrGranted) {
    return true;
  }

  return false;
});

/// Whether usage stats permission is currently granted.
final usageStatsPermissionProvider = FutureProvider<bool>((ref) async {
  if (kIsWeb || !Platform.isAndroid) return false;
  final usageStats = UsageStatsService();
  return usageStats.hasPermission();
});
