import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../platform/native_bridge.dart';

const String kDefaultUpdateManifestUrl =
    'https://anchor-cloud-backend.vercel.app/api/version';

@immutable
class AppUpdateState {
  final String versionName;
  final int versionCode;
  final bool canInstallPackages;
  final String manifestUrl;
  final bool checking;
  final bool downloading;
  final double downloadProgress;
  final String? availableVersionName;
  final int? availableVersionCode;
  final String? availableApkUrl;
  final String? releaseNotes;
  final String? statusMessage;

  const AppUpdateState({
    this.versionName = '1.0.0',
    this.versionCode = 1,
    this.canInstallPackages = false,
    this.manifestUrl = kDefaultUpdateManifestUrl,
    this.checking = false,
    this.downloading = false,
    this.downloadProgress = 0.0,
    this.availableVersionName,
    this.availableVersionCode,
    this.availableApkUrl,
    this.releaseNotes,
    this.statusMessage,
  });

  bool get hasNewerVersion =>
      availableVersionCode != null && availableVersionCode! > versionCode;

  AppUpdateState copyWith({
    String? versionName,
    int? versionCode,
    bool? canInstallPackages,
    String? manifestUrl,
    bool? checking,
    bool? downloading,
    double? downloadProgress,
    String? availableVersionName,
    int? availableVersionCode,
    String? availableApkUrl,
    String? releaseNotes,
    String? statusMessage,
    bool clearStatus = false,
  }) {
    return AppUpdateState(
      versionName: versionName ?? this.versionName,
      versionCode: versionCode ?? this.versionCode,
      canInstallPackages: canInstallPackages ?? this.canInstallPackages,
      manifestUrl: manifestUrl ?? this.manifestUrl,
      checking: checking ?? this.checking,
      downloading: downloading ?? this.downloading,
      downloadProgress: downloadProgress ?? this.downloadProgress,
      availableVersionName: availableVersionName ?? this.availableVersionName,
      availableVersionCode: availableVersionCode ?? this.availableVersionCode,
      availableApkUrl: availableApkUrl ?? this.availableApkUrl,
      releaseNotes: releaseNotes ?? this.releaseNotes,
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
    );
  }
}

/// Manages Anchor's in-app Android APK version check, streaming download, and
/// local APK update installation via FileProvider.
class AppUpdateController extends Notifier<AppUpdateState> {
  static const _kManifestUrl = 'app_update_manifest_url';

  @override
  AppUpdateState build() {
    _init();
    return const AppUpdateState();
  }

  Future<void> _init() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(_kManifestUrl)?.trim() ?? '';
    final url = stored.isEmpty ? kDefaultUpdateManifestUrl : stored;
    await refreshVersionInfo(manifestUrl: url);
  }

  Future<void> refreshVersionInfo({String? manifestUrl}) async {
    if (kIsWeb || !Platform.isAndroid) {
      state = state.copyWith(manifestUrl: manifestUrl);
      return;
    }
    try {
      final info = await NativeBridge.launcherChannel
          .invokeMapMethod<String, dynamic>('getAppVersionInfo');
      if (info != null) {
        state = state.copyWith(
          versionName: info['versionName'] as String? ?? state.versionName,
          versionCode: (info['versionCode'] as num?)?.toInt() ?? state.versionCode,
          canInstallPackages: info['canInstallPackages'] as bool? ?? false,
          manifestUrl: manifestUrl,
        );
      }
    } catch (_) {}
  }

  Future<void> setManifestUrl(String url) async {
    final raw = url.trim();
    final clean = raw.isEmpty ? kDefaultUpdateManifestUrl : raw;
    state = state.copyWith(manifestUrl: clean, clearStatus: true);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kManifestUrl, clean);
  }

  /// Checks a JSON manifest (`{"version":"1.0.1","versionCode":2,"apkUrl":"...","notes":"..."}`)
  /// for a newer Anchor release.
  Future<void> checkForUpdate([String? overrideUrl]) async {
    final url = (overrideUrl ?? state.manifestUrl).trim();
    if (overrideUrl != null) {
      await setManifestUrl(url);
    }
    await refreshVersionInfo();

    if (url.isEmpty) {
      state = state.copyWith(
        statusMessage:
            'Running v${state.versionName} (${state.versionCode}). Enter an update JSON URL or pick an APK file below.',
      );
      return;
    }

    state = state.copyWith(checking: true, statusMessage: 'Checking update feed...');
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        state = state.copyWith(
          checking: false,
          statusMessage: 'Update server returned HTTP ${res.statusCode}',
        );
        return;
      }
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final verName = body['version'] as String? ??
          body['versionName'] as String? ??
          state.versionName;
      final verCode = (body['versionCode'] as num?)?.toInt() ?? state.versionCode;
      final apkUrl = body['apkUrl'] as String? ?? body['url'] as String? ?? '';
      final notes = body['notes'] as String? ?? '';

      state = state.copyWith(
        checking: false,
        availableVersionName: verName,
        availableVersionCode: verCode,
        availableApkUrl: apkUrl,
        releaseNotes: notes,
        statusMessage: verCode > state.versionCode
            ? 'Update available: v$verName ($verCode)'
            : 'Already on latest version v${state.versionName} (${state.versionCode})',
      );
    } catch (e) {
      state = state.copyWith(
        checking: false,
        statusMessage: 'Update check failed: $e',
      );
    }
  }

  /// Downloads [apkUrl] into temporary storage with live progress and launches Android's installer.
  Future<void> downloadAndInstallUpdate([String? customApkUrl]) async {
    if (kIsWeb || !Platform.isAndroid) return;
    final apkUrl = (customApkUrl ?? state.availableApkUrl ?? '').trim();
    if (apkUrl.isEmpty) {
      state = state.copyWith(statusMessage: 'No APK download URL available.');
      return;
    }

    state = state.copyWith(
      downloading: true,
      downloadProgress: 0.0,
      statusMessage: 'Downloading update APK...',
    );

    try {
      final dir = await getTemporaryDirectory();
      final outPath = '${dir.path}/anchor_update.apk';
      await Dio().download(
        apkUrl,
        outPath,
        onReceiveProgress: (received, total) {
          if (total > 0) {
            state = state.copyWith(downloadProgress: received / total);
          }
        },
      );
      state = state.copyWith(
        downloading: false,
        downloadProgress: 1.0,
        statusMessage: 'Opening Android installer...',
      );
      await installLocalApkPath(outPath);
    } catch (e) {
      state = state.copyWith(
        downloading: false,
        statusMessage: 'Download failed: $e',
      );
    }
  }

  /// Picks an `.apk` file on the device and launches the native in-app installer.
  Future<void> pickAndInstallLocalApk() async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['apk'],
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      await installLocalApkPath(path);
    } catch (e) {
      state = state.copyWith(statusMessage: 'Could not pick APK: $e');
    }
  }

  Future<void> installLocalApkPath(String path) async {
    if (kIsWeb || !Platform.isAndroid) return;
    try {
      final res = await NativeBridge.launcherChannel
          .invokeMapMethod<String, dynamic>('installApk', {'path': path});
      if (res?['needsPermission'] == true) {
        state = state.copyWith(
          canInstallPackages: false,
          statusMessage:
              'Allow "Install unknown apps" for Anchor in Android Settings, then tap Install again.',
        );
      } else if (res?['started'] == true) {
        state = state.copyWith(
          canInstallPackages: true,
          statusMessage: 'Installer prompt opened ✓',
        );
      } else {
        state = state.copyWith(
          statusMessage: res?['error'] as String? ?? 'Could not open installer.',
        );
      }
    } catch (e) {
      state = state.copyWith(statusMessage: 'Install failed: $e');
    }
  }
}

final appUpdateProvider =
    NotifierProvider<AppUpdateController, AppUpdateState>(
  AppUpdateController.new,
);
