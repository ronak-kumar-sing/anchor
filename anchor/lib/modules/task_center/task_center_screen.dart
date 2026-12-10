import 'package:drift/drift.dart' show Value;
import 'package:flutter/material.dart';
import 'package:flutter_animate/flutter_animate.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_breakpoints.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/router/app_router.dart';
import '../../core/utils/date_extensions.dart';
import '../../core/utils/task_extensions.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../data/remote/sync_service.dart';
import '../../providers/api_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/sync_provider.dart';
import '../../providers/task_provider.dart';

/// Task Center — All tasks in one place with two-way Todoist sync.
class TaskCenterScreen extends ConsumerStatefulWidget {
  const TaskCenterScreen({super.key});

  @override
  ConsumerState<TaskCenterScreen> createState() => _TaskCenterScreenState();
}

class _TaskCenterScreenState extends ConsumerState<TaskCenterScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  String _filterLabel = 'All';
  String _filterProject = 'All Projects';
  final Set<String> _collapsedTaskIds = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    Future.microtask(() => _syncNow(silent: true));
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  Future<void> _syncNow({bool silent = false}) async {
    if (ref.read(syncStatusProvider) == SyncStatus.syncing) return;
    ref.read(syncStatusProvider.notifier).state = SyncStatus.syncing;
    try {
      final result = await ref.read(syncServiceProvider).syncTasks();
      ref.read(lastSyncResultProvider.notifier).state = result;
      ref.read(syncStatusProvider.notifier).state =
          result.hasErrors ? SyncStatus.error : SyncStatus.success;
      ref.read(lastSyncTimeProvider.notifier).state = DateTime.now();

      ref.invalidate(activeTasksProvider);
      ref.invalidate(overdueTasksProvider);
      ref.invalidate(tasksDueTodayProvider);
      ref.invalidate(completedTasksProvider);
      ref.invalidate(topTasksProvider);

      if (mounted && !silent) {
        final msg = result.hasErrors
            ? 'Sync note: ${result.errors.first}'
            : 'Synced ${result.tasksAdded} pulled, ${result.tasksPushed} pushed ✓';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(msg), duration: const Duration(seconds: 2)),
        );
      }
    } catch (e) {
      ref.read(syncStatusProvider.notifier).state = SyncStatus.error;
      if (mounted && !silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Sync failed: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeTasksAsync = ref.watch(activeTasksProvider);
    final overdueAsync = ref.watch(overdueTasksProvider);
    final todayAsync = ref.watch(tasksDueTodayProvider);
    final completedTasksAsync = ref.watch(completedTasksProvider);

    final overdueCount = overdueAsync.valueOrNull?.length ?? 0;
    final todayCount = todayAsync.valueOrNull?.length ?? 0;
    final activeCount = activeTasksAsync.valueOrNull?.length ?? 0;
    final upcomingCount = (activeCount - todayCount).clamp(0, 9999);

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildContent(
          context,
          isMobileLayout: true,
          activeTasksAsync: activeTasksAsync,
          todayAsync: todayAsync,
          completedTasksAsync: completedTasksAsync,
          overdueCount: overdueCount,
          todayCount: todayCount,
          upcomingCount: upcomingCount,
        ),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildContent(
        context,
        isMobileLayout: false,
        activeTasksAsync: activeTasksAsync,
        todayAsync: todayAsync,
        completedTasksAsync: completedTasksAsync,
        overdueCount: overdueCount,
        todayCount: todayCount,
        upcomingCount: upcomingCount,
      ),
    );
  }

  Widget _buildContent(
    BuildContext context, {
    required bool isMobileLayout,
    required AsyncValue<List<Task>> activeTasksAsync,
    required AsyncValue<List<Task>> todayAsync,
    required AsyncValue<List<Task>> completedTasksAsync,
    required int overdueCount,
    required int todayCount,
    required int upcomingCount,
  }) {
    final syncStatus = ref.watch(syncStatusProvider);
    final horizontalPad = isMobileLayout ? 20.0 : 0.0;
    final projectNames = <String>{
      for (final t in activeTasksAsync.valueOrNull ?? const <Task>[])
        if ((t.projectName ?? '').trim().isNotEmpty) t.projectName!.trim(),
    }.toList()
      ..sort();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnchorPageHeader(
          eyebrow: 'COMMAND CENTER',
          title: 'Tasks',
          subtitle: 'Two-way synced with Todoist & Morning Brief',
          actions: [
            AnchorIconButton(
              icon: syncStatus == SyncStatus.syncing
                  ? Icons.sync_rounded
                  : Icons.cloud_sync_outlined,
              highlighted: syncStatus == SyncStatus.syncing,
              tooltip: 'Sync with Todoist',
              onTap: _syncNow,
            ),
            const SizedBox(width: 8),
            PrimaryButton(
              'New Task',
              () => _showAddTaskBottomSheet(context),
              icon: Icons.add_rounded,
              height: 38,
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

        // ── Stats & Category Filter Row ──
        Padding(
          padding: EdgeInsets.symmetric(horizontal: horizontalPad),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildStatPill(
                    label: 'Overdue',
                    count: overdueCount,
                    color: AnchorTheme.statusRed,
                    hasDot: true,
                  ),
                  const SizedBox(width: 8),
                  _buildStatPill(
                    label: 'Today',
                    count: todayCount,
                    color: AnchorTheme.accent,
                    hasDot: true,
                  ),
                  const SizedBox(width: 8),
                  _buildStatPill(
                    label: 'Upcoming',
                    count: upcomingCount,
                    color: AnchorTheme.textSecondary,
                    hasDot: false,
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (projectNames.isNotEmpty) ...[
                    PopupMenuButton<String>(
                      onSelected: (val) => setState(() => _filterProject = val),
                      color: AnchorTheme.cardBgHigh,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                        side: const BorderSide(color: AnchorTheme.cardBorder),
                      ),
                      itemBuilder: (context) => [
                        'All Projects',
                        ...projectNames,
                      ]
                          .map((p) => PopupMenuItem(
                                value: p,
                                child: Text(
                                  p,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: _filterProject == p
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: _filterProject == p
                                        ? AnchorTheme.accent
                                        : AnchorTheme.textPrimary,
                                  ),
                                ),
                              ))
                          .toList(),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: AnchorTheme.cardBg,
                          border: Border.all(color: AnchorTheme.cardBorder),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.folder_outlined,
                                size: 15, color: AnchorTheme.textSecondary),
                            const SizedBox(width: 6),
                            Text(
                              _filterProject,
                              style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AnchorTheme.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            const Icon(Icons.keyboard_arrow_down_rounded,
                                size: 16, color: AnchorTheme.textMuted),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  PopupMenuButton<String>(
                    onSelected: (val) => setState(() => _filterLabel = val),
                    color: AnchorTheme.cardBgHigh,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AnchorTheme.cardBorder),
                    ),
                    itemBuilder: (context) => [
                      'All',
                      'Academic',
                      'Personal',
                      'Project',
                      'Habit',
                      'Placement',
                      'WhatsApp',
                    ]
                        .map((l) => PopupMenuItem(
                              value: l,
                              child: Text(
                                l,
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: _filterLabel == l
                                      ? FontWeight.w700
                                      : FontWeight.w400,
                                  color: _filterLabel == l
                                      ? AnchorTheme.accent
                                      : AnchorTheme.textPrimary,
                                ),
                              ),
                            ))
                        .toList(),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 7),
                      decoration: BoxDecoration(
                        color: AnchorTheme.cardBg,
                        border: Border.all(color: AnchorTheme.cardBorder),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.filter_list_rounded,
                              size: 15, color: AnchorTheme.textSecondary),
                          const SizedBox(width: 6),
                          Text(
                            _filterLabel,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AnchorTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 4),
                          const Icon(Icons.keyboard_arrow_down_rounded,
                              size: 16, color: AnchorTheme.textMuted),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 16),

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
              indicator: BoxDecoration(
                color: AnchorTheme.accent,
                borderRadius: BorderRadius.circular(9),
              ),
              labelStyle:
                  GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
              unselectedLabelStyle:
                  GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
              labelColor: AnchorTheme.onAccent,
              unselectedLabelColor: AnchorTheme.textSecondary,
              dividerColor: Colors.transparent,
              indicatorSize: TabBarIndicatorSize.tab,
              tabs: const [
                Tab(text: 'Active'),
                Tab(text: 'Today'),
                Tab(text: 'Completed'),
              ],
            ),
          ),
        ),

        // ── Tab Content ──
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: [
              _TaskList(
                tasksAsync: activeTasksAsync,
                emptyMessage: 'No active tasks yet. Add your first priority.',
                filterLabel: _filterLabel,
                filterProject: _filterProject,
                collapsedTaskIds: _collapsedTaskIds,
                onToggleExpand: _toggleExpandTask,
                onAddSubtask: _showAddSubtaskBottomSheet,
                horizontalPad: horizontalPad,
                bottomPad: isMobileLayout ? 108 : 36,
                onRefresh: _syncNow,
                onAction: _completeTask,
                onDelete: _deleteTask,
              ),
              _TaskList(
                tasksAsync: todayAsync,
                emptyMessage:
                    'Nothing due today. Focus on long-horizon goals.',
                filterLabel: _filterLabel,
                filterProject: _filterProject,
                collapsedTaskIds: _collapsedTaskIds,
                onToggleExpand: _toggleExpandTask,
                onAddSubtask: _showAddSubtaskBottomSheet,
                horizontalPad: horizontalPad,
                bottomPad: isMobileLayout ? 108 : 36,
                onRefresh: _syncNow,
                onAction: _completeTask,
                onDelete: _deleteTask,
              ),
              _TaskList(
                tasksAsync: completedTasksAsync,
                emptyMessage: 'Completed tasks will appear here.',
                filterLabel: _filterLabel,
                filterProject: _filterProject,
                collapsedTaskIds: _collapsedTaskIds,
                onToggleExpand: _toggleExpandTask,
                onAddSubtask: _showAddSubtaskBottomSheet,
                horizontalPad: horizontalPad,
                bottomPad: isMobileLayout ? 108 : 36,
                onRefresh: _syncNow,
                onAction: _reopenTask,
                onDelete: _deleteTask,
                isCompletedList: true,
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildStatPill({
    required String label,
    required int count,
    required Color color,
    required bool hasDot,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasDot) ...[
            Container(
              width: 7,
              height: 7,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            '$count $label'.toUpperCase(),
            style: GoogleFonts.inter(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.6,
              color: color,
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _completeTask(Task task) async {
    if (task.todoistId != null) {
      try {
        await ref.read(todoistApiProvider).closeTask(task.todoistId!);
      } catch (_) {}
    }
    await ref.read(taskDaoProvider).completeTask(task.id);
    _invalidateTasks();
    _showSnackBar('Task completed ✓');
  }

  Future<void> _reopenTask(Task task) async {
    if (task.todoistId != null) {
      try {
        await ref.read(todoistApiProvider).reopenTask(task.todoistId!);
      } catch (_) {}
    }
    await ref.read(taskDaoProvider).reopenTask(task.id);
    _invalidateTasks();
    _showSnackBar('Task reopened');
  }

  Future<void> _deleteTask(Task task) async {
    if (task.todoistId != null) {
      try {
        await ref.read(todoistApiProvider).deleteTask(task.todoistId!);
      } catch (_) {}
    }
    await ref.read(taskDaoProvider).deleteTask(task.id);
    _invalidateTasks();
    _showSnackBar('Task deleted');
  }

  void _invalidateTasks() {
    ref.invalidate(activeTasksProvider);
    ref.invalidate(overdueTasksProvider);
    ref.invalidate(tasksDueTodayProvider);
    ref.invalidate(completedTasksProvider);
    ref.invalidate(topTasksProvider);

    ref.read(syncServiceProvider).syncTasks().then((_) {
      ref.invalidate(activeTasksProvider);
      ref.invalidate(overdueTasksProvider);
      ref.invalidate(tasksDueTodayProvider);
      ref.invalidate(completedTasksProvider);
      ref.invalidate(topTasksProvider);
    });
  }

  void _showSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        content: Text(message),
      ),
    );
  }

  void _toggleExpandTask(String taskId) {
    setState(() {
      if (!_collapsedTaskIds.remove(taskId)) {
        _collapsedTaskIds.add(taskId);
      }
    });
  }

  void _showAddTaskBottomSheet(BuildContext context) {
    showAnchorModal(
      context: context,
      builder: (_) => const AddTaskBottomSheet(),
    );
  }

  void _showAddSubtaskBottomSheet(Task parentTask) {
    showAnchorModal(
      context: context,
      builder: (_) => AddTaskBottomSheet(parentTask: parentTask),
    );
  }
}

class TaskTreeEntry {
  final Task task;
  final int depth;
  final int directChildCount;
  final int totalDescendantCount;

  const TaskTreeEntry({
    required this.task,
    required this.depth,
    required this.directChildCount,
    required this.totalDescendantCount,
  });
}

/// Organizes flat tasks (and Todoist `parentId` subtasks) into an ordered tree.
List<TaskTreeEntry> buildTaskTree(
  List<Task> tasks, {
  Set<String> collapsedIds = const {},
}) {
  if (tasks.isEmpty) return const [];
  final byId = <String, Task>{for (final t in tasks) t.id: t};
  final childrenByParent = <String, List<Task>>{};
  final roots = <Task>[];

  for (final t in tasks) {
    final pid = t.parentId;
    if (pid != null && pid.isNotEmpty && pid != t.id && byId.containsKey(pid)) {
      childrenByParent.putIfAbsent(pid, () => []).add(t);
    } else {
      roots.add(t);
    }
  }

  int cmp(Task a, Task b) {
    final so = a.sortOrder.compareTo(b.sortOrder);
    if (so != 0) return so;
    final pr = a.priority.compareTo(b.priority);
    if (pr != 0) return pr;
    return a.createdAt.compareTo(b.createdAt);
  }

  roots.sort(cmp);
  for (final list in childrenByParent.values) {
    list.sort(cmp);
  }

  int countDescendants(String id, Set<String> visiting) {
    if (!visiting.add(id)) return 0;
    final children = childrenByParent[id] ?? const [];
    var total = children.length;
    for (final c in children) {
      total += countDescendants(c.id, visiting);
    }
    visiting.remove(id);
    return total;
  }

  final output = <TaskTreeEntry>[];
  final visited = <String>{};

  void walk(Task node, int depth) {
    if (!visited.add(node.id)) return;
    final children = childrenByParent[node.id] ?? const [];
    output.add(TaskTreeEntry(
      task: node,
      depth: depth,
      directChildCount: children.length,
      totalDescendantCount: countDescendants(node.id, <String>{}),
    ));
    if (!collapsedIds.contains(node.id)) {
      for (final child in children) {
        walk(child, depth + 1);
      }
    }
  }

  for (final root in roots) {
    walk(root, 0);
  }
  return output;
}

class _TaskList extends StatelessWidget {
  final AsyncValue<List<Task>> tasksAsync;
  final String emptyMessage;
  final String filterLabel;
  final String filterProject;
  final Set<String> collapsedTaskIds;
  final void Function(String taskId) onToggleExpand;
  final void Function(Task parentTask) onAddSubtask;
  final double horizontalPad;
  final double bottomPad;
  final Future<void> Function() onRefresh;
  final void Function(Task) onAction;
  final void Function(Task) onDelete;
  final bool isCompletedList;

  const _TaskList({
    required this.tasksAsync,
    required this.emptyMessage,
    required this.filterLabel,
    required this.filterProject,
    required this.collapsedTaskIds,
    required this.onToggleExpand,
    required this.onAddSubtask,
    required this.horizontalPad,
    required this.bottomPad,
    required this.onRefresh,
    required this.onAction,
    required this.onDelete,
    this.isCompletedList = false,
  });

  @override
  Widget build(BuildContext context) {
    return tasksAsync.when(
      data: (tasks) {
        final filteredTasks = tasks.where((t) {
          final labelOk = filterLabel == 'All' ||
              t.label?.toLowerCase() == filterLabel.toLowerCase();
          final projectOk = filterProject == 'All Projects' ||
              (t.projectName ?? '').trim() == filterProject;
          return labelOk && projectOk;
        }).toList();

        final treeEntries = buildTaskTree(
          filteredTasks,
          collapsedIds: collapsedTaskIds,
        );

        if (treeEntries.isEmpty) {
          return RefreshIndicator(
            onRefresh: onRefresh,
            color: AnchorTheme.accent,
            backgroundColor: AnchorTheme.cardBgHigh,
            child: LayoutBuilder(
              builder: (context, constraints) => SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                child: SizedBox(
                  height: constraints.maxHeight,
                  child: Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.inbox_outlined,
                            size: 46, color: AnchorTheme.textMuted),
                        const SizedBox(height: 14),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 32),
                          child: Text(
                            emptyMessage,
                            style: GoogleFonts.inter(
                                fontSize: 14, color: AnchorTheme.textMuted),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        return RefreshIndicator(
          onRefresh: onRefresh,
          color: AnchorTheme.accent,
          backgroundColor: AnchorTheme.cardBgHigh,
          child: ListView.builder(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
                horizontalPad, 16, horizontalPad, bottomPad),
            itemCount: treeEntries.length,
            itemBuilder: (context, index) {
              final entry = treeEntries[index];
              final task = entry.task;
              return Dismissible(
                key: ValueKey(task.id),
                direction: DismissDirection.endToStart,
                background: Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  alignment: Alignment.centerRight,
                  decoration: BoxDecoration(
                    color: AnchorTheme.statusRed.withValues(alpha: 0.18),
                    borderRadius:
                        BorderRadius.circular(AnchorTheme.radiusCard),
                    border: Border.all(
                        color: AnchorTheme.statusRed.withValues(alpha: 0.45)),
                  ),
                  child: const Icon(Icons.delete_outline,
                      color: AnchorTheme.statusRed),
                ),
                onDismissed: (_) => onDelete(task),
                child: _TaskItem(
                  task: task,
                  depth: entry.depth,
                  subtaskCount: entry.totalDescendantCount,
                  directSubtaskCount: entry.directChildCount,
                  isCollapsed: collapsedTaskIds.contains(task.id),
                  onToggleExpand: entry.directChildCount > 0
                      ? () => onToggleExpand(task.id)
                      : null,
                  onAddSubtask: () => onAddSubtask(task),
                  onAction: () => onAction(task),
                  onDelete: () => onDelete(task),
                  onEdit: () {
                    showAnchorModal(
                      context: context,
                      builder: (_) => AddTaskBottomSheet(taskToEdit: task),
                    );
                  },
                  isCompleted: isCompletedList,
                ),
              )
                  .animate(delay: (index.clamp(0, 12) * 35).ms)
                  .fadeIn(duration: 220.ms)
                  .slideY(begin: 0.04, end: 0, duration: 220.ms);
            },
          ),
        );
      },
      loading: () => const Center(
          child: CircularProgressIndicator(color: AnchorTheme.accent)),
      error: (_, _) => Center(
        child: Text(
          'Error loading tasks',
          style: GoogleFonts.inter(fontSize: 14, color: AnchorTheme.statusRed),
        ),
      ),
    );
  }
}

class _TaskItem extends StatefulWidget {
  final Task task;
  final int depth;
  final int subtaskCount;
  final int directSubtaskCount;
  final bool isCollapsed;
  final VoidCallback? onToggleExpand;
  final VoidCallback onAddSubtask;
  final VoidCallback onAction;
  final VoidCallback onDelete;
  final VoidCallback onEdit;
  final bool isCompleted;

  const _TaskItem({
    required this.task,
    this.depth = 0,
    this.subtaskCount = 0,
    this.directSubtaskCount = 0,
    this.isCollapsed = false,
    this.onToggleExpand,
    required this.onAddSubtask,
    required this.onAction,
    required this.onDelete,
    required this.onEdit,
    required this.isCompleted,
  });

  @override
  State<_TaskItem> createState() => _TaskItemState();
}

class _TaskItemState extends State<_TaskItem> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final task = widget.task;
    final priorityColor = _priorityColor(task.priority);
    final indentPx = (widget.depth.clamp(0, 4)) * 20.0;

    String? dueText;
    if (task.dueDate != null) {
      if (task.isOverdue) {
        dueText = 'Overdue';
      } else if (task.isDueToday) {
        dueText = 'Today';
      } else {
        final days = task.dueDate!.difference(DateTime.now()).inDays + 1;
        dueText = days == 1 ? 'Tomorrow' : task.dueDate!.toIsoDate;
      }
    }

    return Padding(
      padding: EdgeInsets.only(left: indentPx),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: GestureDetector(
          onTap: widget.onEdit,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            margin: const EdgeInsets.only(bottom: 8),
            padding: EdgeInsets.all(widget.depth > 0 ? 12 : 15),
            decoration: BoxDecoration(
              color: _hovering
                  ? AnchorTheme.cardBgHigh
                  : (widget.depth > 0
                      ? AnchorTheme.cardBg.withValues(alpha: 0.72)
                      : AnchorTheme.cardBg),
              border: Border.all(
                color: _hovering
                    ? AnchorTheme.cardBorderHover
                    : AnchorTheme.cardBorder,
              ),
              borderRadius: BorderRadius.circular(AnchorTheme.radiusCard),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (widget.onToggleExpand != null)
                  GestureDetector(
                    onTap: widget.onToggleExpand,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 6, top: 2),
                      child: Icon(
                        widget.isCollapsed
                            ? Icons.chevron_right_rounded
                            : Icons.expand_more_rounded,
                        size: 20,
                        color: AnchorTheme.textSecondary,
                      ),
                    ),
                  )
                else if (widget.depth > 0)
                  const Padding(
                    padding: EdgeInsets.only(right: 6, top: 3),
                    child: Icon(
                      Icons.subdirectory_arrow_right_rounded,
                      size: 16,
                      color: AnchorTheme.textMuted,
                    ),
                  ),
                GestureDetector(
                  onTap: widget.onAction,
                  child: Container(
                    margin: const EdgeInsets.only(top: 2),
                    width: widget.depth > 0 ? 20 : 22,
                    height: widget.depth > 0 ? 20 : 22,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: widget.isCompleted
                          ? priorityColor.withValues(alpha: 0.2)
                          : Colors.transparent,
                      border: Border.all(color: priorityColor, width: 2),
                    ),
                    child: widget.isCompleted
                        ? Center(
                            child: Icon(Icons.check_rounded,
                                size: 12, color: priorityColor),
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        task.title,
                        style: GoogleFonts.inter(
                          fontSize: widget.depth > 0 ? 14 : 15,
                          fontWeight: FontWeight.w600,
                          color: AnchorTheme.textPrimary,
                          decoration: widget.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                          height: 1.25,
                        ),
                      ),
                      if (task.description != null &&
                          task.description!.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          task.description!,
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AnchorTheme.textSecondary,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      if (task.label != null ||
                          dueText != null ||
                          widget.subtaskCount > 0 ||
                          (task.projectName != null &&
                              task.projectName!.isNotEmpty)) ...[
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (widget.subtaskCount > 0)
                              _TagChip(
                                label:
                                    '${widget.subtaskCount} subtask${widget.subtaskCount == 1 ? '' : 's'}',
                                icon: Icons.account_tree_outlined,
                                textColor: AnchorTheme.accent,
                                bgColor:
                                    AnchorTheme.accent.withValues(alpha: 0.12),
                                borderColor:
                                    AnchorTheme.accent.withValues(alpha: 0.35),
                              ),
                            if (task.projectName != null &&
                                task.projectName!.isNotEmpty &&
                                widget.depth == 0)
                              _TagChip(
                                label: task.projectName!,
                                icon: Icons.folder_outlined,
                                textColor: AnchorTheme.textSecondary,
                                bgColor: AnchorTheme.cardInset,
                                borderColor: AnchorTheme.cardBorder,
                              ),
                            if (task.label != null)
                              _buildCategoryChip(task.label!),
                            if (dueText != null)
                              _buildDueDateChip(task, dueText),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
                if (!widget.isCompleted && (_hovering || isMobile(context)))
                  IconButton(
                    icon: const Icon(
                      Icons.add_circle_outline_rounded,
                      size: 18,
                      color: AnchorTheme.textSecondary,
                    ),
                    tooltip: 'Add subtask',
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: widget.onAddSubtask,
                  ),
                if (_hovering || isMobile(context))
                  IconButton(
                    icon: const Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: AnchorTheme.textMuted,
                    ),
                    tooltip: 'Delete task',
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints(minWidth: 28, minHeight: 28),
                    onPressed: widget.onDelete,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Color _priorityColor(int priority) {
    switch (priority) {
      case 1:
        return AnchorTheme.statusRed;
      case 2:
        return AnchorTheme.statusOrange;
      case 3:
        return AnchorTheme.statusBlue;
      default:
        return AnchorTheme.textMuted;
    }
  }

  Widget _buildCategoryChip(String category) {
    final style = _categoryStyle(category);
    return _TagChip(
      label: category,
      icon: style.$1,
      textColor: style.$2,
      bgColor: style.$2.withValues(alpha: 0.14),
      borderColor: style.$2.withValues(alpha: 0.3),
    );
  }

  Widget _buildDueDateChip(Task task, String dueText) {
    final isAlert = task.isOverdue || task.isDueToday;
    final color = isAlert ? AnchorTheme.statusRed : AnchorTheme.textSecondary;
    return _TagChip(
      label: dueText,
      icon: Icons.calendar_today_outlined,
      textColor: color,
      bgColor: isAlert
          ? AnchorTheme.statusRed.withValues(alpha: 0.14)
          : AnchorTheme.cardInset,
      borderColor: isAlert
          ? AnchorTheme.statusRed.withValues(alpha: 0.3)
          : AnchorTheme.cardBorder,
    );
  }
}

(IconData, Color) _categoryStyle(String category) {
  switch (category.toLowerCase()) {
    case 'academic':
      return (Icons.school_outlined, AnchorTheme.statusPurple);
    case 'personal':
      return (Icons.person_outline, AnchorTheme.statusGreen);
    case 'project':
      return (Icons.work_outline, AnchorTheme.statusBlue);
    case 'habit':
      return (Icons.star_outline, AnchorTheme.accent);
    case 'placement':
      return (Icons.trending_up_rounded, AnchorTheme.statusOrange);
    case 'whatsapp':
      return (Icons.chat_bubble_outline_rounded, const Color(0xFF25D366));
    default:
      return (Icons.label_outline, AnchorTheme.textSecondary);
  }
}

class _TagChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final Color textColor;
  final Color bgColor;
  final Color borderColor;

  const _TagChip({
    required this.label,
    this.icon,
    required this.textColor,
    required this.bgColor,
    required this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(AnchorTheme.radiusTag),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 12, color: textColor),
            const SizedBox(width: 4),
          ],
          Text(
            label.toUpperCase(),
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.5,
              color: textColor,
            ),
          ),
        ],
      ),
    );
  }
}

// ─── Add / Edit Task & Subtask Modal ──────────────────────────────────────
class AddTaskBottomSheet extends ConsumerStatefulWidget {
  final Task? taskToEdit;
  final Task? parentTask;
  const AddTaskBottomSheet({super.key, this.taskToEdit, this.parentTask});

  @override
  ConsumerState<AddTaskBottomSheet> createState() => AddTaskBottomSheetState();
}

class AddTaskBottomSheetState extends ConsumerState<AddTaskBottomSheet> {
  final _titleController = TextEditingController();
  final _descriptionController = TextEditingController();
  DateTime? _dueDate;
  int _priority = 4;
  String _label = 'Academic';
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    if (widget.taskToEdit != null) {
      _titleController.text = widget.taskToEdit!.title;
      _descriptionController.text = widget.taskToEdit!.description ?? '';
      _dueDate = widget.taskToEdit!.dueDate;
      _priority = widget.taskToEdit!.priority;
      _label = widget.taskToEdit!.label ?? 'Academic';
    } else if (widget.parentTask != null) {
      _label = widget.parentTask!.label ?? 'Academic';
      _priority = widget.parentTask!.priority;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final desktop = isDesktop(context) || isTablet(context);
    final labelStyle = _categoryStyle(_label);

    return Container(
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(
          24, 14, 24, desktop ? 24 : 24 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!desktop) ...[
              Center(
                child: Container(
                  width: 44,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            Text(
              widget.taskToEdit != null
                  ? 'Edit Task'
                  : (widget.parentTask != null ? 'New Subtask' : 'New Task'),
              style: AnchorTheme.display(20),
            ),
            if (widget.parentTask != null) ...[
              const SizedBox(height: 4),
              Text(
                'Under: ${widget.parentTask!.title}',
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AnchorTheme.accent,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _titleController,
              autofocus: true,
              textInputAction: TextInputAction.next,
              style: GoogleFonts.inter(
                  fontSize: 15, color: AnchorTheme.textPrimary),
              decoration: const InputDecoration(hintText: 'Task Title'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descriptionController,
              style: GoogleFonts.inter(
                  fontSize: 14, color: AnchorTheme.textSecondary),
              maxLines: 3,
              decoration:
                  const InputDecoration(hintText: 'Description (optional)'),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Text(
                  'Priority:',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    color: AnchorTheme.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Row(
                  children: [1, 2, 3, 4].map((p) {
                    final isSelected = _priority == p;
                    final Color pColor = switch (p) {
                      1 => AnchorTheme.statusRed,
                      2 => AnchorTheme.statusOrange,
                      3 => AnchorTheme.statusBlue,
                      _ => AnchorTheme.textMuted,
                    };
                    return GestureDetector(
                      onTap: () => setState(() => _priority = p),
                      child: Container(
                        margin: const EdgeInsets.only(right: 10),
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: isSelected
                                ? AnchorTheme.accent
                                : pColor.withValues(alpha: 0.45),
                            width: isSelected ? 2.5 : 1.5,
                          ),
                        ),
                        child: Center(
                          child: Container(
                            width: 12,
                            height: 12,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: pColor,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                PopupMenuButton<String>(
                  onSelected: (val) => setState(() => _label = val),
                  color: AnchorTheme.cardBgHigh,
                  itemBuilder: (context) => [
                    'Academic',
                    'Personal',
                    'Project',
                    'Habit',
                    'Placement',
                  ]
                      .map((l) => PopupMenuItem(value: l, child: Text(l)))
                      .toList(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: labelStyle.$2.withValues(alpha: 0.14),
                      border: Border.all(
                          color: labelStyle.$2.withValues(alpha: 0.35)),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(labelStyle.$1, size: 14, color: labelStyle.$2),
                        const SizedBox(width: 6),
                        Text(
                          _label.toUpperCase(),
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: labelStyle.$2,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                GestureDetector(
                  onTap: () async {
                    final date = await showDatePicker(
                      context: context,
                      initialDate: _dueDate ?? DateTime.now(),
                      firstDate:
                          DateTime.now().subtract(const Duration(days: 365)),
                      lastDate: DateTime.now().add(const Duration(days: 365)),
                      builder: (context, child) => Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.dark(
                            primary: AnchorTheme.accent,
                            onPrimary: AnchorTheme.onAccent,
                            surface: AnchorTheme.cardBgHigh,
                            onSurface: AnchorTheme.textPrimary,
                          ),
                        ),
                        child: child!,
                      ),
                    );
                    if (date != null) setState(() => _dueDate = date);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: AnchorTheme.cardBg,
                      border: Border.all(color: AnchorTheme.cardBorder),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.calendar_today_outlined,
                            size: 14, color: AnchorTheme.textSecondary),
                        const SizedBox(width: 6),
                        Text(
                          _dueDate != null
                              ? _dueDate!.toIsoDate.toUpperCase()
                              : 'DUE DATE',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AnchorTheme.textSecondary,
                          ),
                        ),
                        if (_dueDate != null) ...[
                          const SizedBox(width: 6),
                          GestureDetector(
                            onTap: () => setState(() => _dueDate = null),
                            child: const Icon(Icons.close_rounded,
                                size: 14, color: AnchorTheme.textMuted),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                onPressed: _isSaving ? null : _saveTask,
                child: _isSaving
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: AnchorTheme.onAccent,
                        ),
                      )
                    : Text(
                        widget.taskToEdit != null
                            ? 'Save Task'
                            : (widget.parentTask != null
                                ? 'Add Subtask'
                                : 'Add Task'),
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
              ),
            ),
            if (widget.taskToEdit != null) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () {
                  final parent = widget.taskToEdit!;
                  Navigator.pop(context);
                  showAnchorModal(
                    context: context,
                    builder: (_) => AddTaskBottomSheet(parentTask: parent),
                  );
                },
                icon: const Icon(Icons.subdirectory_arrow_right_rounded,
                    size: 16),
                label: const Text('Add Subtask Under This Task'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _saveTask() async {
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Task title is required')),
      );
      return;
    }

    setState(() => _isSaving = true);
    final isEditing = widget.taskToEdit != null;
    final todoistId = widget.taskToEdit?.todoistId;

    if (isEditing && todoistId != null) {
      try {
        await ref.read(todoistApiProvider).updateTask(
              todoistId: todoistId,
              title: title,
              description: _descriptionController.text.trim(),
              dueDate: _dueDate,
              priority: _priority,
            );
      } catch (_) {}
    }

    final parent = widget.parentTask;
    final taskId = widget.taskToEdit?.id ??
        'local_${DateTime.now().millisecondsSinceEpoch}';
    final task = TasksCompanion(
      id: Value(taskId),
      title: Value(title),
      description: Value(_descriptionController.text.trim().isNotEmpty
          ? _descriptionController.text.trim()
          : null),
      priority: Value(_priority),
      label: Value(_label),
      dueDate: Value(_dueDate),
      parentId: Value(
          isEditing ? widget.taskToEdit!.parentId : parent?.id),
      todoistParentId: Value(
          isEditing ? widget.taskToEdit!.todoistParentId : parent?.todoistId),
      todoistProjectId: Value(isEditing
          ? widget.taskToEdit!.todoistProjectId
          : parent?.todoistProjectId),
      projectName: Value(
          isEditing ? widget.taskToEdit!.projectName : parent?.projectName),
      source: Value(widget.taskToEdit?.source ?? 'local'),
    );

    await ref.read(taskDaoProvider).upsertTask(task);
    ref.invalidate(activeTasksProvider);
    ref.invalidate(overdueTasksProvider);
    ref.invalidate(tasksDueTodayProvider);
    ref.invalidate(completedTasksProvider);
    ref.invalidate(topTasksProvider);

    ref.read(syncServiceProvider).syncTasks().then((_) {
      ref.invalidate(activeTasksProvider);
      ref.invalidate(overdueTasksProvider);
      ref.invalidate(tasksDueTodayProvider);
      ref.invalidate(completedTasksProvider);
      ref.invalidate(topTasksProvider);
    });

    if (mounted) {
      Navigator.pop(context);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 1),
          content: Text(isEditing ? 'Task updated ✓' : 'Task added ✓'),
        ),
      );
    }
  }
}
