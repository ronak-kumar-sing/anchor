import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:uuid/uuid.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/services/ai_control_service.dart';
import '../../core/services/focus_guard_service.dart';
import '../../core/services/mcp_bridge_service.dart';
import '../../core/services/notification_feed_service.dart';
import '../../core/services/phone_optimizer_service.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../data/local/local_ai_models.dart';
import '../../providers/api_provider.dart';
import '../../providers/chat_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/journey_config_provider.dart';
import '../../providers/progress_provider.dart';
import '../../providers/screen_time_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';

const _uuid = Uuid();

const List<String> _kSuggestedPrompts = [
  'Optimize phone for BGMI',
  'Block Instagram',
  'Only allow games on weekends',
  'Set game timer to 20 minutes',
  'Summarize WhatsApp & check my tasks',
];

/// AI Daily Coach — personalized guidance powered by your live Anchor context.
class AICoachScreen extends ConsumerStatefulWidget {
  const AICoachScreen({super.key});

  @override
  ConsumerState<AICoachScreen> createState() => _AICoachScreenState();
}

class _AICoachScreenState extends ConsumerState<AICoachScreen> {
  final _inputController = TextEditingController();
  final _scrollController = ScrollController();
  bool _sending = false;
  bool _backingUp = false;
  String? _streamingReply;
  String? _streamingSource;

  @override
  void dispose() {
    _inputController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollController.hasClients) {
        _scrollController.animateTo(
          _scrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _sendMessage([String? overrideText]) async {
    final question = (overrideText ?? _inputController.text).trim();
    if (question.isEmpty || _sending) return;

    if (overrideText == null) {
      _inputController.clear();
    }

    final sessionId = ref.read(chatSessionProvider);
    final chatDao = ref.read(chatDaoProvider);

      setState(() {
        _sending = true;
        _streamingReply = null;
        _streamingSource = null;
      });

    try {
      await chatDao.insertMessage(ChatMessagesCompanion(
        id: Value(_uuid.v4()),
        sessionId: Value(sessionId),
        isUser: const Value(true),
        content: Value(question),
        timestamp: Value(DateTime.now()),
      ));
      _scrollToBottom();

      // Gather live context from Anchor modules
      final journey = await ref.read(journeyConfigProvider.future);
      final activeTasks = await ref.read(activeTasksProvider.future);
      final weeklyProgress = await ref.read(weeklyProgressProvider.future);
      final todayMinutes =
          await ref.read(todayScreenTimeProvider.future).catchError((_) => 0);
      final categoryMinutes = await ref
          .read(screenTimeByCategoryProvider.future)
          .catchError((_) => <String, int>{});
      final recentMessages = await chatDao.getSessionMessages(sessionId);

      final history = recentMessages
          .take(12)
          .map((m) => {
                'role': m.isUser ? 'user' : 'assistant',
                'content': m.content,
              })
          .toList();

      final progressMap = {
        for (final p in weeklyProgress)
          p.dimensionName: '${p.currentWeekTotal}/${p.weeklyTarget} ${p.unit}',
      };

      final screenSummary = todayMinutes > 0
          ? '${todayMinutes}m total (${categoryMinutes['productive'] ?? 0}m productive, ${categoryMinutes['distracted'] ?? 0}m distracted)'
          : 'No screen time logged today';

      final aiCtrl = ref.read(aiControlServiceProvider);
      final directActions = await aiCtrl.executeDirectUserCommand(question, ref);
      final guard = ref.read(focusGuardProvider);
      final notifFeed = ref.read(notificationFeedProvider);
      final bgmiMins =
          await ref.read(todayBgmiMinutesProvider.future).catchError((_) => 0);
      final opt = ref.read(phoneOptimizerProvider);
      final phoneControlContext = '''
  • India Time (IST): ${formatIndiaTime12h(DateTime.now())}
  • BGMI Game Time Today: ${bgmiMins}m | RAM Free: ${opt.freeRamMb}MB | Temp: ${opt.batteryTempC.toStringAsFixed(1)}°C
  • Blocked Apps: ${guard.blockedPackages.isEmpty ? 'None' : guard.blockedPackages.map((pkg) => guard.blockedLabels[pkg] ?? pkg).join(', ')}
  • Game Timer Limit: ${guard.gameDailyLimitMinutes == 0 ? 'Unlimited' : '${guard.gameDailyLimitMinutes}m/day (${guard.gameMinutesUsedLocal}m played today)'}
  • Games Weekends Only: ${guard.gameWeekendsOnly ? 'ON (Mon-Fri locked)' : 'OFF'}
  • Recent Notifications: ${notifFeed.unreadCount} unread (${notifFeed.whatsappCount} WhatsApp)
  • Direct Actions Just Executed: ${directActions.isEmpty ? 'None' : directActions.join('; ')}''';

      await ref.read(localAiServiceProvider).initialize();
      final gemini = ref.read(geminiApiProvider);
      String reply;

      if (gemini.isConfigured) {
        String latestText = '';
        await for (final chunk in gemini.generateCoachResponseStream(
          question: question,
          daysRemaining: journey.daysRemaining,
          independenceLabel: journey.label,
          activeTasks: activeTasks.take(12).map((t) => t.title).toList(),
          weeklyProgress: progressMap,
          screenTimeSummary: screenSummary,
          phoneControlContext: phoneControlContext,
          chatHistory: history,
        )) {
          if (!mounted) return;
          latestText = chunk.text;
          setState(() {
            _streamingReply = AiControlService.stripActionTags(chunk.text);
            _streamingSource = chunk.sourceLabel;
          });
          _scrollToBottom();
        }
        final outcome = await aiCtrl.executeModelResponseTags(latestText, ref);
        final allActions = {...directActions, ...outcome.executedActions}.toList();
        final body = outcome.cleanedReply.isNotEmpty
            ? outcome.cleanedReply
            : _buildOfflineCoachReply(
                question: question,
                daysRemaining: journey.daysRemaining,
                label: journey.label,
                activeTasks: activeTasks,
                weeklyProgress: weeklyProgress,
                screenSummary: screenSummary,
                executedActions: allActions,
              );
        reply = allActions.isEmpty || outcome.cleanedReply.isEmpty
            ? body
            : '**AI Actions Executed:**\n${allActions.map((a) => '• $a').join('\n')}\n\n$body';
      } else {
        reply = _buildOfflineCoachReply(
          question: question,
          daysRemaining: journey.daysRemaining,
          label: journey.label,
          activeTasks: activeTasks,
          weeklyProgress: weeklyProgress,
          screenSummary: screenSummary,
          executedActions: directActions,
          missingKey: true,
        );
      }

      if (mounted) {
        setState(() {
          _streamingReply = null;
          _streamingSource = null;
        });
      }

      await chatDao.insertMessage(ChatMessagesCompanion(
        id: Value(_uuid.v4()),
        sessionId: Value(sessionId),
        isUser: const Value(false),
        content: Value(reply),
        timestamp: Value(DateTime.now()),
      ));

      ref.invalidate(chatSessionsProvider);
      _scrollToBottom();
    } catch (e) {
      debugPrint('AI Coach error: $e');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to generate reply: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _sending = false;
          _streamingReply = null;
          _streamingSource = null;
        });
      }
    }
  }

  String _buildOfflineCoachReply({
    required String question,
    required int daysRemaining,
    required String label,
    required List<Task> activeTasks,
    required List<dynamic> weeklyProgress,
    required String screenSummary,
    List<String> executedActions = const [],
    bool missingKey = false,
  }) {
    final buf = StringBuffer();
    if (executedActions.isNotEmpty) {
      buf.writeln('**AI Actions Executed:**');
      for (final a in executedActions) {
        buf.writeln('• $a');
      }
      buf.writeln();
    }
    final top = activeTasks.take(3).map((t) => '• ${t.title}').join('\n');
    buf.writeln(
      'IST: **${formatIndiaTime12h(DateTime.now())}** · **$daysRemaining days** remaining until $label, **${activeTasks.length} active task(s)**, and $screenSummary.',
    );
    if (top.isNotEmpty) {
      buf.writeln('\nTop priorities right now:\n$top');
    }
    if (missingKey && executedActions.isEmpty) {
      buf.writeln(
        '\nDownload Qwen3 in Settings -> Local AI or add a Gemini key for full conversational AI.',
      );
    }
    return buf.toString().trim();
  }

  Future<void> _backupSession() async {
    final sessionId = ref.read(chatSessionProvider);
    setState(() => _backingUp = true);
    final ok = await ref.read(syncServiceProvider).backupChatSession(sessionId);
    if (mounted) {
      setState(() => _backingUp = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            ok
                ? 'Conversation backed up to Todoist ✓'
                : 'Connect Todoist & send at least one message first.',
          ),
        ),
      );
    }
  }

  void _startNewSession() {
    ref.read(chatSessionProvider.notifier).state =
        'session_${DateTime.now().millisecondsSinceEpoch}';
  }

  void _showHistorySheet() {
    showAnchorModal(
      context: context,
      builder: (ctx) => _ChatHistorySheet(
        onSelectSession: (id) {
          ref.read(chatSessionProvider.notifier).state = id;
          Navigator.pop(ctx);
        },
        onNewSession: () {
          _startNewSession();
          Navigator.pop(ctx);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildBody(context, isMobileLayout: true),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildBody(context, isMobileLayout: false),
    );
  }

  Widget _buildBody(BuildContext context, {required bool isMobileLayout}) {
    final localAi = ref.watch(localAiServiceProvider);
    final gemini = ref.watch(geminiApiProvider);
    final messagesAsync = ref.watch(chatMessagesProvider);
    final journey = ref.watch(journeyConfigProvider).valueOrNull;
    final activeTasks = ref.watch(activeTasksProvider).valueOrNull ?? const [];
    final weekly = ref.watch(weeklyProgressProvider).valueOrNull ?? const [];

    final bottomNavSpace = isMobileLayout ? 116.0 : 24.0;

    return Column(
      children: [
        AnchorPageHeader(
          eyebrow: 'INTELLIGENCE',
          title: 'AI Daily Coach',
          subtitle: 'Context-aware guidance from your live student data',
          actions: [
            AnchorIconButton(
              icon: Icons.auto_awesome_rounded,
              tooltip: 'Open Google Gemini app with MCP context',
              onTap: () => ref
                  .read(mcpBridgeProvider.notifier)
                  .askGeminiAppWithLiveContext(_inputController.text),
            ),
            const SizedBox(width: 8),
            AnchorIconButton(
              icon: Icons.history_rounded,
              tooltip: 'Past conversations',
              onTap: _showHistorySheet,
            ),
            const SizedBox(width: 8),
            AnchorIconButton(
              icon: Icons.add_comment_outlined,
              tooltip: 'New conversation',
              onTap: _startNewSession,
            ),
            const SizedBox(width: 8),
            AnchorIconButton(
              icon: _backingUp ? Icons.sync : Icons.cloud_upload_outlined,
              tooltip: 'Backup conversation to Todoist',
              onTap: _backingUp ? () {} : _backupSession,
            ),
          ],
        ),

        // Live Context Strip
        Padding(
          padding: EdgeInsets.symmetric(horizontal: isMobileLayout ? 20 : 0),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                GestureDetector(
                  onTap: () => context.push(Routes.settings),
                  child: _ContextChip(
                    icon: Icons.memory_rounded,
                    label: gemini.activeEngineLabel,
                    color: gemini.isConfigured
                        ? AnchorTheme.statusGreen
                        : AnchorTheme.statusOrange,
                  ),
                ),
                const SizedBox(width: 8),
                _ContextChip(
                  icon: Icons.timelapse_rounded,
                  label: '${journey?.daysRemaining ?? 365}d left',
                  color: AnchorTheme.accent,
                ),
                const SizedBox(width: 8),
                _ContextChip(
                  icon: Icons.checklist_rounded,
                  label: '${activeTasks.length} active tasks',
                  color: AnchorTheme.statusBlue,
                ),
                const SizedBox(width: 8),
                if (weekly.isNotEmpty)
                  _ContextChip(
                    icon: Icons.insights_rounded,
                    label:
                        '${weekly.first.dimensionName}: ${weekly.first.currentWeekTotal.toStringAsFixed(1)} ${weekly.first.unit}',
                    color: AnchorTheme.statusGreen,
                  ),
              ],
            ),
          ),
        ),

        if (localAi.isDownloading) ...[
          const SizedBox(height: 12),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: isMobileLayout ? 20 : 0),
            child: AccentCard(
              accentColor: AnchorTheme.accent,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.downloading_rounded,
                          size: 16, color: AnchorTheme.accent),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Installing ${kLocalGgufPresets.first.name} (${((localAi.downloadProgress ?? 0) * 100).round()}%)...',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AnchorTheme.textPrimary,
                          ),
                        ),
                      ),
                      TextButton(
                        onPressed: () =>
                            ref.read(localAiServiceProvider).cancelDownload(),
                        child: const Text('Cancel'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  AnchorProgressBar(
                    progress: localAi.downloadProgress ?? 0.0,
                    height: 6,
                  ),
                ],
              ),
            ),
          ),
        ] else if (!gemini.isConfigured) ...[
          const SizedBox(height: 12),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: isMobileLayout ? 20 : 0),
            child: AccentCard(
              accentColor: AnchorTheme.accent,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Icon(Icons.memory_rounded,
                      size: 18, color: AnchorTheme.accent),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      localAi.isOnDeviceSupported
                          ? 'Install Qwen3 0.6B (378 MB) for offline AI, or configure Ollama / Gemini.'
                          : 'Connect Ollama or configure a Gemini key in Settings.',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AnchorTheme.textSecondary,
                      ),
                    ),
                  ),
                  if (localAi.isOnDeviceSupported) ...[
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () => ref
                          .read(localAiServiceProvider)
                          .downloadPresetModel('qwen3-0.6b'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AnchorTheme.accent,
                        foregroundColor: AnchorTheme.onAccent,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        minimumSize: const Size(0, 32),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      child: const Text('Install', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                  IconButton(
                    onPressed: () => context.push(Routes.settings),
                    icon: const Icon(Icons.tune_rounded,
                        size: 18, color: AnchorTheme.textMuted),
                    tooltip: 'AI Settings',
                  ),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 12),

        // Chat Feed
        Expanded(
          child: messagesAsync.when(
            data: (messages) {
              if (messages.isEmpty) {
                return _EmptyCoachView(
                  onPromptTap: (prompt) => _sendMessage(prompt),
                );
              }
              return ListView.builder(
                controller: _scrollController,
                padding: EdgeInsets.fromLTRB(
                  isMobileLayout ? 20 : 0,
                  8,
                  isMobileLayout ? 20 : 0,
                  16,
                ),
                itemCount: messages.length + (_sending ? 1 : 0),
                itemBuilder: (context, index) {
                  if (_sending && index == messages.length) {
                    if (_streamingReply != null &&
                        _streamingReply!.trim().isNotEmpty) {
                      return _MessageBubble(
                        message: ChatMessage(
                          id: 'streaming',
                          sessionId: '',
                          isUser: false,
                          content: _streamingReply!,
                          timestamp: DateTime.now(),
                        ),
                        sourceTag: _streamingSource,
                      );
                    }
                    return const _TypingIndicator();
                  }
                  return _MessageBubble(message: messages[index])
                      .animate()
                      .fadeIn(duration: 220.ms)
                      .slideY(begin: 0.04, end: 0, duration: 220.ms);
                },
              );
            },
            loading: () => const Center(
              child: CircularProgressIndicator(color: AnchorTheme.accent),
            ),
            error: (e, _) => Center(
              child: Text(
                'Unable to load messages',
                style: GoogleFonts.inter(color: AnchorTheme.statusRed),
              ),
            ),
          ),
        ),

        // Input Composer
        Padding(
          padding: EdgeInsets.fromLTRB(
            isMobileLayout ? 20 : 0,
            8,
            isMobileLayout ? 20 : 0,
            bottomNavSpace,
          ),
          child: CleanCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            borderRadius: 18,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _inputController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendMessage(),
                    minLines: 1,
                    maxLines: 4,
                    style: GoogleFonts.inter(
                      fontSize: 14,
                      color: AnchorTheme.textPrimary,
                    ),
                    decoration: InputDecoration(
                      hintText: 'Ask your coach anything...',
                      hintStyle: GoogleFonts.inter(
                        fontSize: 14,
                        color: AnchorTheme.textMuted,
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 8),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    onTap: _sending ? null : () => _sendMessage(),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: _sending
                            ? AnchorTheme.surfaceContainerHigh
                            : AnchorTheme.accent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: _sending
                          ? const Padding(
                              padding: EdgeInsets.all(10),
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: AnchorTheme.accent,
                              ),
                            )
                          : const Icon(
                              Icons.arrow_upward_rounded,
                              size: 20,
                              color: AnchorTheme.onAccent,
                            ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _ContextChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _ContextChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 6),
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AnchorTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyCoachView extends StatelessWidget {
  final ValueChanged<String> onPromptTap;
  const _EmptyCoachView({required this.onPromptTap});

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Column(
            children: [
              Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  color: AnchorTheme.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(
                    color: AnchorTheme.accent.withValues(alpha: 0.35),
                  ),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 28,
                  color: AnchorTheme.accent,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'What do you want to tackle?',
                style: AnchorTheme.display(22),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 6),
              Text(
                'I read your countdown, active tasks, weekly progress, and screen time to give direct, honest advice.',
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: AnchorTheme.textSecondary,
                  height: 1.5,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 24),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.center,
                children: _kSuggestedPrompts.map((prompt) {
                  return CleanCard(
                    onTap: () => onPromptTap(prompt),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 12),
                    borderRadius: 14,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.bolt_rounded,
                          size: 15,
                          color: AnchorTheme.accent,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            prompt,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w500,
                              color: AnchorTheme.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageBubble extends StatelessWidget {
  final ChatMessage message;
  final String? sourceTag;
  const _MessageBubble({required this.message, this.sourceTag});

  @override
  Widget build(BuildContext context) {
    final isUser = message.isUser;
    final timeStr = DateFormat('HH:mm').format(message.timestamp);

    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.78,
        ),
        child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
          decoration: BoxDecoration(
            color: isUser
                ? AnchorTheme.accent.withValues(alpha: 0.14)
                : AnchorTheme.cardBg,
            borderRadius: BorderRadius.only(
              topLeft: const Radius.circular(18),
              topRight: const Radius.circular(18),
              bottomLeft: Radius.circular(isUser ? 18 : 6),
              bottomRight: Radius.circular(isUser ? 6 : 18),
            ),
            border: Border.all(
              color: isUser
                  ? AnchorTheme.accent.withValues(alpha: 0.35)
                  : AnchorTheme.cardBorder,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isUser) ...[
                    const Icon(Icons.auto_awesome,
                        size: 13, color: AnchorTheme.accent),
                    const SizedBox(width: 6),
                  ],
                  Flexible(
                    child: Text(
                      isUser
                          ? 'YOU'
                          : (sourceTag != null
                              ? 'ANCHOR AI · $sourceTag'
                              : 'ANCHOR AI'),
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: isUser
                            ? AnchorTheme.accent
                            : AnchorTheme.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    timeStr,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: AnchorTheme.textMuted,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              SelectableText(
                message.content,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  height: 1.55,
                  color: AnchorTheme.textPrimary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TypingIndicator extends StatelessWidget {
  const _TypingIndicator();

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: AnchorTheme.cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: AnchorTheme.cardBorder),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AnchorTheme.accent,
              ),
            ),
            const SizedBox(width: 10),
            Text(
              'Analyzing your data...',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AnchorTheme.textSecondary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChatHistorySheet extends ConsumerWidget {
  final ValueChanged<String> onSelectSession;
  final VoidCallback onNewSession;

  const _ChatHistorySheet({
    required this.onSelectSession,
    required this.onNewSession,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionsAsync = ref.watch(chatSessionsProvider);

    return Container(
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('Conversations', style: AnchorTheme.display(20)),
              const Spacer(),
              PrimaryButton(
                'New Chat',
                onNewSession,
                icon: Icons.add_rounded,
                height: 36,
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 340),
            child: sessionsAsync.when(
              data: (sessions) {
                if (sessions.isEmpty) {
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Center(
                      child: Text(
                        'No saved conversations yet.',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: AnchorTheme.textMuted,
                        ),
                      ),
                    ),
                  );
                }
                return ListView.separated(
                  shrinkWrap: true,
                  itemCount: sessions.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final msg = sessions[index];
                    return CleanCard(
                      onTap: () => onSelectSession(msg.sessionId),
                      padding: const EdgeInsets.all(14),
                      borderRadius: 14,
                      child: Row(
                        children: [
                          const Icon(Icons.chat_bubble_outline_rounded,
                              size: 16, color: AnchorTheme.accent),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  msg.content,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                    color: AnchorTheme.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  DateFormat('MMM d · HH:mm')
                                      .format(msg.timestamp),
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    color: AnchorTheme.textMuted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Icon(Icons.chevron_right_rounded,
                              size: 18, color: AnchorTheme.textMuted),
                        ],
                      ),
                    );
                  },
                );
              },
              loading: () => const Center(
                child: CircularProgressIndicator(color: AnchorTheme.accent),
              ),
              error: (_, _) => const SizedBox.shrink(),
            ),
          ),
        ],
      ),
    );
  }
}
