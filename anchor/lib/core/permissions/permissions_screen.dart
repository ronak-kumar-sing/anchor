import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../design/anchor_theme.dart';
import '../services/usage_stats_service.dart';
import '../widgets/anchor_background.dart';
import '../widgets/slice_widgets.dart';

/// Permission request screen shown before the app starts on Android.
class PermissionsScreen extends StatefulWidget {
  final VoidCallback onPermissionsGranted;

  const PermissionsScreen({super.key, required this.onPermissionsGranted});

  @override
  State<PermissionsScreen> createState() => _PermissionsScreenState();
}

class _PermissionsScreenState extends State<PermissionsScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late AnimationController _pulseController;
  bool _isLoading = false;
  bool _isWatchingUsageStats = false;

  final List<_PermissionItem> _permissions = [];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _initPermissions();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseController.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _isWatchingUsageStats) {
      _checkUsageStatsAfterReturn();
    }
  }

  Future<void> _checkUsageStatsAfterReturn() async {
    final usageStats = UsageStatsService();
    final granted = await usageStats.hasPermission();

    final usageItem = _permissions.firstWhere(
      (p) => p.title == 'Usage Access',
      orElse: () => _permissions.first,
    );

    if (usageItem.title == 'Usage Access' && mounted) {
      setState(() {
        usageItem.status =
            granted ? PermissionStatus.granted : PermissionStatus.denied;
      });

      if (granted && _allGranted) {
        await Future.delayed(const Duration(milliseconds: 400));
        if (mounted) _saveAndProceed();
      }
    }

    if (mounted) {
      setState(() => _isWatchingUsageStats = false);
    }
  }

  void _initPermissions() {
    _permissions.addAll([
      _PermissionItem(
        icon: Icons.notifications_outlined,
        title: 'Notifications',
        description: 'Daily brief alerts and task reminders',
        permissions: [Permission.notification],
      ),
      _PermissionItem(
        icon: Icons.storage_outlined,
        title: 'Storage',
        description: 'Save your journal, progress, and settings locally',
        permissions: [
          Permission.storage,
          Permission.photos,
          Permission.videos,
          Permission.audio,
        ],
      ),
      _PermissionItem(
        icon: Icons.access_time_outlined,
        title: 'Usage Access',
        description: 'Track screen time across apps',
        permissions: const [],
        isSpecial: true,
      ),
      _PermissionItem(
        icon: Icons.layers_outlined,
        title: 'Display Over Apps',
        description: 'Floating widget for screen mirror',
        permissions: [Permission.systemAlertWindow],
        isSpecial: true,
      ),
      _PermissionItem(
        icon: Icons.wifi_outlined,
        title: 'Internet',
        description: 'Sync with Todoist and Gemini AI',
        permissions: null,
        isNormal: true,
      ),
    ]);
    _checkExistingPermissions();
  }

  Future<void> _checkExistingPermissions() async {
    for (final item in _permissions) {
      if (item.isNormal) {
        item.status = PermissionStatus.granted;
      } else if (item.title == 'Usage Access') {
        final usageStats = UsageStatsService();
        final granted = await usageStats.hasPermission();
        item.status =
            granted ? PermissionStatus.granted : PermissionStatus.denied;
      } else if (item.permissions != null && item.permissions!.isNotEmpty) {
        item.status = await item.effectiveStatus;
      }
    }
    if (mounted) setState(() {});

    if (_allGranted) {
      _saveAndProceed();
    }
  }

  bool get _allGranted => _permissions.every((p) => p.isGranted);

  Future<void> _requestAll() async {
    if (_isLoading) return;
    HapticFeedback.mediumImpact();
    setState(() => _isLoading = true);

    try {
      for (final item in _permissions) {
        if (item.isGranted || item.isNormal) continue;

        if (item.title == 'Usage Access') {
          await _requestUsageAccess(item);
        } else {
          item.status = await item.request();
        }
        if (mounted) setState(() {});
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }

    if (_allGranted) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (mounted) _saveAndProceed();
    }
  }

  Future<void> _saveAndProceed() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('permissions_granted', true);
    widget.onPermissionsGranted();
  }

  Future<void> _openSettings() async {
    await openAppSettings();
  }

  Future<void> _requestUsageAccess(_PermissionItem item) async {
    final usageStats = UsageStatsService();
    final alreadyGranted = await usageStats.hasPermission();

    if (alreadyGranted) {
      setState(() => item.status = PermissionStatus.granted);
      return;
    }

    setState(() => _isWatchingUsageStats = true);
    await usageStats.requestPermission();
    _pollForUsageStatsGrant(item);
  }

  Future<void> _pollForUsageStatsGrant(_PermissionItem item) async {
    final usageStats = UsageStatsService();

    for (var i = 0; i < 60; i++) {
      await Future.delayed(const Duration(seconds: 1));
      final granted = await usageStats.hasPermission();

      if (granted && mounted) {
        setState(() {
          item.status = PermissionStatus.granted;
          _isWatchingUsageStats = false;
        });

        if (_allGranted) {
          await Future.delayed(const Duration(milliseconds: 400));
          if (mounted) _saveAndProceed();
        }
        return;
      }

      if (!_isWatchingUsageStats) break;
    }

    if (mounted) setState(() => _isWatchingUsageStats = false);
  }

  @override
  Widget build(BuildContext context) {
    final allGranted = _allGranted;
    final someDenied = _permissions.any((p) => p.isDenied);

    return Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 16),
              Row(
                children: [
                  AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, child) {
                      final color = allGranted
                          ? AnchorTheme.statusGreen
                          : AnchorTheme.accent;
                      return Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: color,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: color.withValues(
                                  alpha: 0.35 * _pulseController.value),
                              blurRadius: 12,
                              spreadRadius: 2,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 10),
                  Text(
                    allGranted ? 'ALL SYSTEMS READY' : 'DEVICE SETUP',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.8,
                      color: allGranted
                          ? AnchorTheme.statusGreen
                          : AnchorTheme.accent,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _saveAndProceed,
                    child: Text(
                      'Skip',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AnchorTheme.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Text(
                'Permission Control',
                style: AnchorTheme.display(30),
              ),
              const SizedBox(height: 8),
              Text(
                'Anchor needs these permissions for local screen awareness and timely nudges. All personal data stays on your device.',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  color: AnchorTheme.textSecondary,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),

              Expanded(
                child: ListView.builder(
                  itemCount: _permissions.length,
                  itemBuilder: (context, index) {
                    return _PermissionTile(
                      item: _permissions[index],
                      onRequest: () => _requestSingle(_permissions[index]),
                      isWatching: _permissions[index].title == 'Usage Access'
                          ? _isWatchingUsageStats
                          : false,
                    );
                  },
                ),
              ),

              const SizedBox(height: 16),

              if (someDenied && !allGranted) ...[
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    onPressed: _openSettings,
                    icon: const Icon(Icons.settings_outlined,
                        size: 16, color: AnchorTheme.textSecondary),
                    label: Text(
                      'Open System Settings',
                      style: GoogleFonts.inter(color: AnchorTheme.textSecondary),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              SizedBox(
                width: double.infinity,
                height: 50,
                child: PrimaryButton(
                  allGranted ? 'Enter Anchor' : 'Grant Permissions',
                  _isLoading
                      ? null
                      : (allGranted ? _saveAndProceed : _requestAll),
                  icon: allGranted ? Icons.arrow_forward_rounded : Icons.verified_user_outlined,
                ),
              ),
              const SizedBox(height: 10),
              Center(
                child: Text(
                  'Private by design · Zero third-party analytics',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _requestSingle(_PermissionItem item) async {
    if (_isLoading) return;
    HapticFeedback.lightImpact();
    if (item.isNormal) return;

    setState(() => _isLoading = true);
    try {
      if (item.title == 'Usage Access') {
        await _requestUsageAccess(item);
        return;
      }

      if (item.isSpecial && item.isDenied) {
        await openAppSettings();
        return;
      }

      item.status = await item.request();
      if (mounted) setState(() {});

      if (_allGranted) {
        await Future.delayed(const Duration(milliseconds: 400));
        if (mounted) _saveAndProceed();
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }
}

class _PermissionItem {
  final IconData icon;
  final String title;
  final String description;
  final List<Permission>? permissions;
  final bool isSpecial;
  final bool isNormal;
  PermissionStatus status = PermissionStatus.denied;

  _PermissionItem({
    required this.icon,
    required this.title,
    required this.description,
    this.permissions,
    this.isSpecial = false,
    this.isNormal = false,
  });

  bool get isGranted =>
      status == PermissionStatus.granted ||
      status == PermissionStatus.limited;
  bool get isDenied =>
      status == PermissionStatus.denied ||
      status == PermissionStatus.permanentlyDenied;

  Future<PermissionStatus> get effectiveStatus async {
    if (permissions == null || permissions!.isEmpty) {
      return PermissionStatus.denied;
    }

    PermissionStatus? result;
    for (final perm in permissions!) {
      final s = await perm.status;
      if (s.isGranted || s.isLimited) {
        return PermissionStatus.granted;
      }
      if (s.isPermanentlyDenied) {
        result = s;
      } else if (result == null || !result.isPermanentlyDenied) {
        result = s;
      }
    }
    return result ?? PermissionStatus.denied;
  }

  Future<PermissionStatus> request() async {
    if (permissions == null || permissions!.isEmpty) {
      return PermissionStatus.denied;
    }

    PermissionStatus? result;
    for (final perm in permissions!) {
      try {
        final s = await perm.request();
        if (s.isGranted || s.isLimited) {
          return PermissionStatus.granted;
        }
        if (s.isPermanentlyDenied) {
          result = s;
        } else if (result == null || !result.isPermanentlyDenied) {
          result = s;
        }
      } catch (e) {
        debugPrint('Permission request skipped for $perm: $e');
      }
    }
    return result ?? PermissionStatus.denied;
  }
}

class _PermissionTile extends StatelessWidget {
  final _PermissionItem item;
  final VoidCallback onRequest;
  final bool isWatching;

  const _PermissionTile({
    required this.item,
    required this.onRequest,
    this.isWatching = false,
  });

  @override
  Widget build(BuildContext context) {
    final Color statusColor;
    final String statusText;
    final IconData statusIcon;

    if (item.isGranted) {
      statusColor = AnchorTheme.statusGreen;
      statusText = 'GRANTED';
      statusIcon = Icons.check_rounded;
    } else if (isWatching) {
      statusColor = AnchorTheme.statusOrange;
      statusText = 'WAITING';
      statusIcon = Icons.hourglass_top_rounded;
    } else if (item.isDenied && item.isSpecial) {
      statusColor = AnchorTheme.statusOrange;
      statusText = 'MANUAL';
      statusIcon = Icons.open_in_new_rounded;
    } else if (item.isDenied) {
      statusColor = AnchorTheme.statusRed;
      statusText = 'REQUIRED';
      statusIcon = Icons.lock_outline_rounded;
    } else {
      statusColor = AnchorTheme.textMuted;
      statusText = 'PENDING';
      statusIcon = Icons.circle_outlined;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AnchorTheme.cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: item.isGranted
              ? AnchorTheme.cardBorder
              : statusColor.withValues(alpha: 0.35),
          width: 1,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: statusColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(item.icon, size: 18, color: statusColor),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      item.title,
                      style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AnchorTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    StatusPill(
                      label: statusText,
                      color: statusColor,
                      icon: statusIcon,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  item.description,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AnchorTheme.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (!item.isGranted) ...[
            const SizedBox(width: 8),
            InkWell(
              onTap: onRequest,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: AnchorTheme.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: AnchorTheme.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: isWatching
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(AnchorTheme.accent),
                        ),
                      )
                    : Text(
                        item.isSpecial ? 'Open' : 'Allow',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AnchorTheme.accent,
                        ),
                      ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
