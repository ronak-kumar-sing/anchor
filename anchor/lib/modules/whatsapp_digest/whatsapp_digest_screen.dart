import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:uuid/uuid.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/services/notification_feed_service.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../data/remote/gemini_api.dart';
import '../../data/remote/whatsapp_bridge_api.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/settings_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';
import '../../providers/whatsapp_bridge_provider.dart';
import 'whatsapp_message_source.dart';
import 'whatsapp_notification_service.dart';

const _uuid = Uuid();

/// WhatsApp Digest — AI-summarized group chat highlights.
class WhatsappDigestScreen extends ConsumerStatefulWidget {
  const WhatsappDigestScreen({super.key});

  @override
  ConsumerState<WhatsappDigestScreen> createState() =>
      _WhatsappDigestScreenState();
}

class _WhatsappDigestScreenState extends ConsumerState<WhatsappDigestScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late TabController _tabController;
  bool _generatingDigest = false;
  String? _lastError;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _tabController = TabController(length: 3, vsync: this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncAndroidFeed());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncAndroidFeed();
    }
  }

  Future<void> _syncAndroidFeed() async {
    if (kIsWeb || !Platform.isAndroid) return;
    await ref.read(notificationFeedProvider.notifier).ensureListening();
    ref.invalidate(waStatusProvider);
    ref.invalidate(allLocalGroupsProvider);
    ref.invalidate(trackedGroupsProvider);
    ref.invalidate(unprocessedMessageCountsProvider);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bridgeAsync = ref.watch(waStatusProvider);
    final settings = ref.watch(settingsProvider).valueOrNull;
    final enabled = settings?.whatsappDigestEnabled ?? true;

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildBody(context, enabled, bridgeAsync, isMobileLayout: true),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody:
          _buildBody(context, enabled, bridgeAsync, isMobileLayout: false),
    );
  }

  Widget _buildBody(
    BuildContext context,
    bool enabled,
    AsyncValue<WAStatus> bridgeAsync, {
    required bool isMobileLayout,
  }) {
    final horizontalPad = isMobileLayout ? 20.0 : 0.0;

    return Column(
      children: [
        AnchorPageHeader(
          eyebrow: 'GROUP INTEL',
          title: 'WhatsApp Digest',
          subtitle: 'Important deadlines & notices without the noise',
          actions: [
            if (enabled)
              bridgeAsync.when(
                data: (status) => status == WAStatus.connected
                    ? (_generatingDigest
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: AnchorTheme.accent),
                          )
                        : PrimaryButton(
                            'Generate',
                            _generateDigest,
                            height: 38,
                            icon: Icons.auto_awesome_rounded,
                          ))
                    : const SizedBox.shrink(),
                loading: () => const SizedBox.shrink(),
                error: (_, _) => const SizedBox.shrink(),
              ),
            if (isMobileLayout) ...[
              const SizedBox(width: 8),
              AnchorIconButton(
                icon: Icons.settings_outlined,
                tooltip: 'Settings',
                onTap: () => context.push(Routes.settings),
              ),
            ],
          ],
        ),

        // ── Connection Status Banner ──
        Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPad),
          child: Column(
            children: [
              _ConnectionBanner(
                onConnect: _startBridgeAndConnect,
                onShowQr: _showQrCode,
              ),
              if (_lastError != null) ...[
                const SizedBox(height: 10),
                _ErrorPill(
                  message: _lastError!,
                  onDismiss: () => setState(() => _lastError = null),
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 14),

        // ── Tab Bar ──
        Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPad),
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: AnchorTheme.cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AnchorTheme.cardBorder),
            ),
            child: TabBar(
              controller: _tabController,
              tabs: const [
                Tab(text: 'Today'),
                Tab(text: 'History'),
                Tab(text: 'Groups'),
              ],
              indicator: BoxDecoration(
                color: AnchorTheme.accent,
                borderRadius: BorderRadius.circular(9),
              ),
              indicatorSize: TabBarIndicatorSize.tab,
              labelColor: AnchorTheme.onAccent,
              unselectedLabelColor: AnchorTheme.textSecondary,
              labelStyle:
                  GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
              unselectedLabelStyle:
                  GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
              dividerColor: Colors.transparent,
            ),
          ),
        ),

        // ── Tab Views ──
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _TodayTab(
                onAddToTasks: _addToTasks,
                onGenerateNow: _generateDigest,
                enabled: enabled,
                horizontalPad: horizontalPad,
                bottomPad: isMobileLayout ? 108 : 36,
              ),
              _HistoryTab(
                onAddToTasks: _addToTasks,
                horizontalPad: horizontalPad,
                bottomPad: isMobileLayout ? 108 : 36,
              ),
              _GroupsTab(
                horizontalPad: horizontalPad,
                bottomPad: isMobileLayout ? 108 : 36,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _startBridgeAndConnect() async {
    setState(() => _lastError = null);

    if (kIsWeb) {
      setState(() => _lastError =
          'WhatsApp Bridge requires the desktop or Android app.');
      return;
    }

    if (Platform.isAndroid) {
      final granted = await WhatsappNotificationService.requestPermission();
      if (granted) {
        await _syncAndroidFeed();
      } else {
        ref.invalidate(waStatusProvider);
      }
      return;
    }

    final bridge = ref.read(whatsappBridgeProvider);
    try {
      final started = await bridge.startBridge();
      if (!started) {
        setState(() => _lastError =
            'Could not start WhatsApp bridge. Ensure Node.js is installed and the whatsapp-bridge directory is present.');
      }
    } catch (e) {
      setState(() => _lastError = 'Bridge error: $e');
    }

    ref.invalidate(waStatusProvider);
    ref.invalidate(waQrCodeProvider);
    ref.invalidate(waGroupsProvider);
  }

  Future<void> _showQrCode() async {
    await showAnchorModal(
      context: context,
      builder: (_) => const _QrCodeSheet(),
    );
  }

  Future<void> _generateDigest() async {
    final dao = ref.read(whatsappDaoProvider);
    if (!kIsWeb && Platform.isAndroid) {
      await ref.read(notificationFeedProvider.notifier).syncActiveNotifications();
    }

    var targetGroups = await dao.getTrackedGroups();
    if (targetGroups.isEmpty) {
      targetGroups = await dao.getAllGroups();
    }

    if (targetGroups.isEmpty) {
      if (mounted) {
        _showSnackBar(
          'No WhatsApp messages captured yet. Send/receive a message or enable Notification Access.',
        );
      }
      return;
    }

    setState(() {
      _generatingDigest = true;
      _lastError = null;
    });

    final gemini = ref.read(geminiApiProvider);
    final source = _currentSource();
    int digestsCreated = 0;

    try {
      for (final group in targetGroups) {
        final since = group.lastDigestAt;
        var messages = await source.fetchMessages(
          groupName: group.name,
          groupJid: group.jid,
          since: since,
        );
        if (messages.isEmpty && since != null) {
          messages = await source.fetchMessages(
            groupName: group.name,
            groupJid: group.jid,
          );
        }

        if (messages.isEmpty) continue;

        final formatted =
            messages.map((m) => '[${m.senderName}]: ${m.text}').join('\n');
        final aiSummary = await _summarizeWithRetry(gemini, formatted);
        final summary = (aiSummary != null && aiSummary.trim().isNotEmpty)
            ? aiSummary.trim()
            : _buildOfflineWhatsappDigest(messages);

        final digestId = _uuid.v4();
        await dao.insertDigest(WhatsappDigestsCompanion(
          id: Value(digestId),
          groupName: Value(group.name),
          groupJid: Value(group.jid),
          rawMessages: Value(formatted),
          summary: Value(summary),
          digestDate: Value(DateTime.now()),
        ));

        await dao.updateGroupLastDigest(group.jid, DateTime.now());
        await source.markProcessed(messages);
        digestsCreated++;

        final syncService = ref.read(syncServiceProvider);
        unawaited(syncService.backupDigest(digestId));
      }

      await dao.cleanupOldRawMessages(days: 7);

      ref.invalidate(todayDigestsProvider);
      ref.invalidate(recentDigestsProvider);
      ref.invalidate(unprocessedMessageCountsProvider);
      ref.invalidate(recentWhatsappRawMessagesProvider);

      if (mounted) {
        _showSnackBar(
          digestsCreated > 0
              ? 'Generated $digestsCreated WhatsApp digest(s) ✓'
              : 'No new unprocessed WhatsApp messages to summarize.',
        );
      }
    } catch (e, st) {
      debugPrint('[WA Digest] Generation failed: $e\n$st');
      if (mounted) {
        setState(() => _lastError = 'Failed to generate digest: $e');
      }
    } finally {
      if (mounted) setState(() => _generatingDigest = false);
    }
  }

  String _buildOfflineWhatsappDigest(List<WhatsappMessage> messages) {
    final actionRegex = RegExp(
      r'\b(deadline|due|submit|exam|quiz|urgent|tomorrow|today|meeting|class|interview|assignment|form)\b',
      caseSensitive: false,
    );
    return messages.take(10).map((m) {
      final clean = m.text.replaceAll('\n', ' ').trim();
      final timeStr = formatIndiaTime12h(m.timestamp);
      if (actionRegex.hasMatch(clean)) {
        return '- ACTION REQUIRED: [${m.senderName} · $timeStr] $clean';
      }
      return '- [${m.senderName} · $timeStr] $clean';
    }).join('\n');
  }

  WhatsappMessageSource _currentSource() {
    if (kIsWeb) {
      throw UnsupportedError('WhatsApp Digest is not available on the web.');
    }
    if (Platform.isAndroid) {
      return NotificationMessageSource(ref.read(whatsappDaoProvider));
    }
    return BridgeMessageSource(ref.read(whatsappBridgeProvider));
  }

  Future<String?> _summarizeWithRetry(GeminiApi gemini, String formatted) async {
    final first = await gemini.summarizeWhatsappMessages(formatted);
    if (first != null && first.isNotEmpty) return first;
    await Future.delayed(const Duration(seconds: 1));
    return gemini.summarizeWhatsappMessages(formatted);
  }

  Future<void> _addToTasks(String actionText) async {
    final taskDao = ref.read(taskDaoProvider);
    await taskDao.upsertTask(TasksCompanion(
      id: Value(_uuid.v4()),
      title: Value(actionText),
      label: const Value('WhatsApp'),
      source: const Value('local'),
      isCompleted: const Value(false),
      priority: const Value(2),
      createdAt: Value(DateTime.now()),
    ));
    ref.invalidate(activeTasksProvider);
    ref.invalidate(topTasksProvider);
    ref.read(syncServiceProvider).syncTasks().then((_) {
      ref.invalidate(activeTasksProvider);
      ref.invalidate(topTasksProvider);
    });
    if (mounted) {
      _showSnackBar('Added to Task Center ✓');
    }
  }

  void _showSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }
}

class _ErrorPill extends StatelessWidget {
  final String message;
  final VoidCallback onDismiss;

  const _ErrorPill({required this.message, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AnchorTheme.statusRed.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AnchorTheme.statusRed.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline,
              size: 15, color: AnchorTheme.statusRed),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: AnchorTheme.statusRed),
            ),
          ),
          GestureDetector(
            onTap: onDismiss,
            child:
                const Icon(Icons.close, size: 15, color: AnchorTheme.statusRed),
          ),
        ],
      ),
    );
  }
}

class _QrCodeSheet extends ConsumerWidget {
  const _QrCodeSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final qrAsync = ref.watch(waQrCodeProvider);

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      child: SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Scan with WhatsApp', style: AnchorTheme.display(18)),
            const SizedBox(height: 6),
            Text(
              'Open WhatsApp → Linked Devices → Link a Device',
              style: GoogleFonts.inter(
                  fontSize: 13, color: AnchorTheme.textMuted),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            qrAsync.when(
              data: (qr) {
                if (qr == null || qr.isEmpty) {
                  return Container(
                    width: 220,
                    height: 220,
                    decoration: BoxDecoration(
                      color: AnchorTheme.cardInset,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Center(
                      child: Text(
                        'Waiting for QR code...',
                        style: GoogleFonts.inter(
                            fontSize: 13, color: AnchorTheme.textMuted),
                      ),
                    ),
                  );
                }
                try {
                  final base64Data = qr.contains(',') ? qr.split(',')[1] : qr;
                  final bytes = base64Decode(base64Data);
                  return Container(
                    width: 220,
                    height: 220,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    ),
                  );
                } catch (_) {
                  return Text('Could not load QR code',
                      style: GoogleFonts.inter(color: AnchorTheme.statusRed));
                }
              },
              loading: () => const SizedBox(
                width: 220,
                height: 220,
                child: Center(
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: AnchorTheme.accent)),
              ),
              error: (e, _) => Text('Error: $e',
                  style: GoogleFonts.inter(color: AnchorTheme.statusRed)),
            ),
            const SizedBox(height: 24),
            PrimaryButton('Close', () => Navigator.of(context).pop()),
          ],
        ),
      ),
    );
  }
}

class _ConnectionBanner extends ConsumerWidget {
  final VoidCallback onConnect;
  final VoidCallback onShowQr;

  const _ConnectionBanner({required this.onConnect, required this.onShowQr});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final statusAsync = ref.watch(waStatusProvider);
    final isDesktop = !kIsWeb && !Platform.isAndroid && !Platform.isIOS;

    if (kIsWeb) {
      return const _StatusRow(
        icon: Icons.info_outline_rounded,
        color: AnchorTheme.textSecondary,
        label: 'Live WhatsApp capture runs on Desktop & Android apps',
      );
    }

    return statusAsync.when(
      data: (status) {
        if (status == WAStatus.connected) {
          return _StatusRow(
            icon: Icons.check_circle_rounded,
            color: AnchorTheme.statusGreen,
            label: isDesktop
                ? 'WhatsApp bridge connected'
                : 'WhatsApp notification reader active',
          );
        }

        if (status == WAStatus.qrPending) {
          return _StatusRow(
            icon: Icons.qr_code_rounded,
            color: AnchorTheme.accent,
            label: 'Scan QR code to link WhatsApp',
            trailing: PrimaryButton('Show QR', onShowQr, height: 32),
          );
        }

        return _StatusRow(
          icon: isDesktop
              ? Icons.desktop_windows_outlined
              : Icons.notifications_off_outlined,
          color: AnchorTheme.textSecondary,
          label: isDesktop
              ? 'WhatsApp bridge not connected'
              : 'WhatsApp notification access required',
          trailing: GestureDetector(
            onTap: onConnect,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: const Color(0xFF25D366),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                isDesktop ? 'Start Bridge' : 'Grant Access',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: Colors.black,
                ),
              ),
            ),
          ),
        );
      },
      loading: () => const SizedBox(
        height: 36,
        child: Center(
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: AnchorTheme.accent),
          ),
        ),
      ),
      error: (_, _) => _StatusRow(
        icon: Icons.error_outline,
        color: AnchorTheme.statusRed,
        label: 'Bridge unavailable',
        trailing: TextButton(
          onPressed: onConnect,
          child: const Text('Retry'),
        ),
      ),
    );
  }
}

class _StatusRow extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final Widget? trailing;

  const _StatusRow({
    required this.icon,
    required this.color,
    required this.label,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(
                  fontSize: 13, fontWeight: FontWeight.w600, color: color),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }
}

class _TodayTab extends ConsumerWidget {
  final ValueChanged<String> onAddToTasks;
  final VoidCallback onGenerateNow;
  final bool enabled;
  final double horizontalPad;
  final double bottomPad;

  const _TodayTab({
    required this.onAddToTasks,
    required this.onGenerateNow,
    required this.enabled,
    required this.horizontalPad,
    required this.bottomPad,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final digestsAsync = ref.watch(todayDigestsProvider);
    final rawMsgs =
        ref.watch(recentWhatsappRawMessagesProvider).valueOrNull ?? const [];
    final pendingMsgs = rawMsgs.where((m) => !m.isProcessed).toList();

    return digestsAsync.when(
      data: (digests) {
        if (digests.isEmpty && rawMsgs.isEmpty) {
          return _EmptyState(
            icon: Icons.chat_bubble_outline,
            title: enabled ? 'No digests today' : 'WhatsApp Digest disabled',
            subtitle: enabled
                ? 'Grant Notification Access above; incoming WhatsApp messages will appear live and summarize into digests.'
                : 'Enable WhatsApp Digest in Settings to get started',
          );
        }

        return RefreshIndicator(
          color: AnchorTheme.accent,
          backgroundColor: AnchorTheme.cardBg,
          onRefresh: () async {
            if (!kIsWeb && Platform.isAndroid) {
              await ref
                  .read(notificationFeedProvider.notifier)
                  .syncActiveNotifications();
            }
            ref.invalidate(todayDigestsProvider);
            ref.invalidate(unprocessedMessageCountsProvider);
            ref.invalidate(recentWhatsappRawMessagesProvider);
          },
          child: ListView(
            padding: EdgeInsets.fromLTRB(
                horizontalPad, 16, horizontalPad, bottomPad),
            children: [
              if (rawMsgs.isNotEmpty) ...[
                CleanCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.mark_chat_unread_outlined,
                              size: 16, color: Color(0xFF25D366)),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              pendingMsgs.isEmpty
                                  ? 'Recent WhatsApp Inbox (${rawMsgs.length})'
                                  : '${pendingMsgs.length} Unsummarized Messages',
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: AnchorTheme.textPrimary,
                              ),
                            ),
                          ),
                          if (pendingMsgs.isNotEmpty)
                            GestureDetector(
                              onTap: onGenerateNow,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: AnchorTheme.accent,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  'Summarize',
                                  style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                    color: AnchorTheme.onAccent,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      ...rawMsgs.take(5).map((m) => Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(
                                  child: Text(
                                    '${m.groupName} · ${m.senderName}: ${m.messageText}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      color: m.isProcessed
                                          ? AnchorTheme.textMuted
                                          : AnchorTheme.textPrimary,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  formatIndiaTime12h(m.timestamp,
                                      includeSuffix: false),
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AnchorTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
              ],
              for (var i = 0; i < digests.length; i++)
                _DigestCard(
                  digest: digests[i],
                  onAddToTasks: onAddToTasks,
                ).animate(delay: (i * 60).ms).fadeIn(duration: 240.ms),
            ],
          ),
        );
      },
      loading: () => const Center(
          child: CircularProgressIndicator(
              strokeWidth: 2, color: AnchorTheme.accent)),
      error: (_, _) => const Center(child: Text('Error loading digests')),
    );
  }
}

class _HistoryTab extends ConsumerWidget {
  final ValueChanged<String> onAddToTasks;
  final double horizontalPad;
  final double bottomPad;

  const _HistoryTab({
    required this.onAddToTasks,
    required this.horizontalPad,
    required this.bottomPad,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final digestsAsync = ref.watch(recentDigestsProvider);

    return digestsAsync.when(
      data: (digests) => digests.isEmpty
          ? const _EmptyState(
              icon: Icons.history,
              title: 'No history yet',
              subtitle: 'Past digests from the last 7 days will appear here',
            )
          : RefreshIndicator(
              color: AnchorTheme.accent,
              backgroundColor: AnchorTheme.cardBg,
              onRefresh: () async => ref.invalidate(recentDigestsProvider),
              child: ListView.builder(
                padding: EdgeInsets.fromLTRB(
                    horizontalPad, 16, horizontalPad, bottomPad),
                itemCount: digests.length,
                itemBuilder: (context, i) => _DigestCard(
                  digest: digests[i],
                  onAddToTasks: onAddToTasks,
                ).animate(delay: (i * 60).ms).fadeIn(duration: 240.ms),
              ),
            ),
      loading: () => const Center(
          child: CircularProgressIndicator(
              strokeWidth: 2, color: AnchorTheme.accent)),
      error: (_, _) => const Center(child: Text('Error loading history')),
    );
  }
}

class _GroupsTab extends ConsumerWidget {
  final double horizontalPad;
  final double bottomPad;

  const _GroupsTab({
    required this.horizontalPad,
    required this.bottomPad,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final waStatus = ref.watch(waStatusProvider).valueOrNull;
    final waGroups = ref.watch(waGroupsProvider).valueOrNull ?? [];
    final localGroups = ref.watch(allLocalGroupsProvider).valueOrNull ?? [];

    if (waStatus != WAStatus.connected && localGroups.isEmpty) {
      return const _EmptyState(
        icon: Icons.groups_outlined,
        title: 'Connect WhatsApp first',
        subtitle: 'Once connected, your groups will appear here',
      );
    }

    final trackedJids = {for (final g in localGroups) if (g.isTracked) g.jid};
    final count = waGroups.isEmpty ? localGroups.length : waGroups.length;

    return ListView.builder(
      padding:
          EdgeInsets.fromLTRB(horizontalPad, 16, horizontalPad, bottomPad),
      itemCount: count,
      itemBuilder: (context, i) {
        final String jid;
        final String name;
        final int participants;

        if (waGroups.isNotEmpty) {
          jid = waGroups[i].jid;
          name = waGroups[i].name;
          participants = waGroups[i].participantCount;
        } else {
          jid = localGroups[i].jid;
          name = localGroups[i].name;
          participants = localGroups[i].participantCount;
        }

        final isTracked = trackedJids.contains(jid);

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AnchorTheme.cardBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isTracked
                  ? AnchorTheme.accent.withValues(alpha: 0.4)
                  : AnchorTheme.cardBorder,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  color: const Color(0xFF25D366).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.groups_rounded,
                    size: 19, color: Color(0xFF25D366)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AnchorTheme.textPrimary)),
                    Text('$participants members',
                        style: GoogleFonts.inter(
                            fontSize: 11.5, color: AnchorTheme.textMuted)),
                  ],
                ),
              ),
              Switch(
                value: isTracked,
                onChanged: (val) {
                  ref
                      .read(whatsappDaoProvider)
                      .setGroupTracked(jid, tracked: val);
                  ref.invalidate(allLocalGroupsProvider);
                  ref.invalidate(trackedGroupsProvider);
                },
                activeThumbColor: AnchorTheme.accent,
                activeTrackColor: AnchorTheme.accent.withValues(alpha: 0.3),
                inactiveTrackColor: AnchorTheme.cardInset,
                inactiveThumbColor: AnchorTheme.textMuted,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DigestCard extends StatelessWidget {
  final WhatsappDigest digest;
  final ValueChanged<String> onAddToTasks;

  const _DigestCard({required this.digest, required this.onAddToTasks});

  @override
  Widget build(BuildContext context) {
    final lines = digest.summary
        .split('\n')
        .where((l) => l.trim().isNotEmpty)
        .toList();

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: CleanCard(
        padding: const EdgeInsets.all(18),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: const Color(0xFF25D366).withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: const Icon(Icons.message_rounded,
                      size: 18, color: Color(0xFF25D366)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(digest.groupName,
                          style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AnchorTheme.textPrimary)),
                      Text(_formatDate(digest.digestDate),
                          style: GoogleFonts.inter(
                              fontSize: 11.5, color: AnchorTheme.textMuted)),
                    ],
                  ),
                ),
                if (digest.todoistTaskId != null)
                  const StatusPill(
                      label: 'SYNCED', color: AnchorTheme.statusBlue),
              ],
            ),
            const SizedBox(height: 14),
            ...lines.map((line) {
              final isAction = line.toUpperCase().contains('ACTION');
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      margin: const EdgeInsets.only(top: 7),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: isAction
                            ? AnchorTheme.statusRed
                            : AnchorTheme.textMuted,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            line.replaceFirst(RegExp(r'^[-•]\s*'), ''),
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              height: 1.5,
                              color: AnchorTheme.textPrimary,
                              fontWeight:
                                  isAction ? FontWeight.w600 : FontWeight.w400,
                            ),
                          ),
                          if (isAction) ...[
                            const SizedBox(height: 6),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => onAddToTasks(line.replaceFirst(
                                    RegExp(r'^[-•]\s*(ACTION REQUIRED:\s*)?',
                                        caseSensitive: false),
                                    '')),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 5),
                                  decoration: BoxDecoration(
                                    color:
                                        AnchorTheme.accent.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                        color: AnchorTheme.accent
                                            .withValues(alpha: 0.35)),
                                  ),
                                  child: Text('→ Add to Tasks',
                                      style: GoogleFonts.inter(
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: AnchorTheme.accent)),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  String _formatDate(DateTime dt) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final yesterday = today.subtract(const Duration(days: 1));
    final date = DateTime(dt.year, dt.month, dt.day);

    if (date == today) return 'Today';
    if (date == yesterday) return 'Yesterday';
    return '${dt.day}/${dt.month}/${dt.year}';
  }
}

class _EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _EmptyState({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: AnchorTheme.cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: AnchorTheme.cardBorder),
              ),
              child: Icon(icon, size: 26, color: AnchorTheme.textMuted),
            ),
            const SizedBox(height: 14),
            Text(title, style: AnchorTheme.display(17)),
            const SizedBox(height: 6),
            Text(subtitle,
                style: GoogleFonts.inter(
                    fontSize: 13, color: AnchorTheme.textMuted),
                textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}
