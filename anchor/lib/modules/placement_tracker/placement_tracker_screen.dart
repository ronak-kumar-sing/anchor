import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/responsive_content_layout.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../providers/placement_provider.dart';
import 'application_detail_screen.dart';

class PlacementTrackerScreen extends ConsumerStatefulWidget {
  const PlacementTrackerScreen({super.key});

  @override
  ConsumerState<PlacementTrackerScreen> createState() =>
      _PlacementTrackerScreenState();
}

class _PlacementTrackerScreenState
    extends ConsumerState<PlacementTrackerScreen> {
  bool _isSearching = false;
  String _statusFilter = 'all';
  final TextEditingController _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appsAsync = ref.watch(placementProvider);
    final filteredApps = ref.watch(filteredPlacementsProvider);
    final stats = ref.watch(placementStatsProvider);

    final statusFiltered = _statusFilter == 'all'
        ? filteredApps
        : filteredApps
            .where((a) => a.status.toLowerCase() == _statusFilter)
            .toList();

    final mobileBody = Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: _buildBody(
          context,
          appsAsync: appsAsync,
          filteredApps: filteredApps,
          statusFiltered: statusFiltered,
          stats: stats,
          isMobileLayout: true,
        ),
      ),
    );

    return ResponsiveContentLayout(
      mobileBody: mobileBody,
      desktopBody: _buildBody(
        context,
        appsAsync: appsAsync,
        filteredApps: filteredApps,
        statusFiltered: statusFiltered,
        stats: stats,
        isMobileLayout: false,
      ),
    );
  }

  Widget _buildBody(
    BuildContext context, {
    required AsyncValue<List<PlacementApplication>> appsAsync,
    required List<PlacementApplication> filteredApps,
    required List<PlacementApplication> statusFiltered,
    required Map<String, int> stats,
    required bool isMobileLayout,
  }) {
    final hPad = isMobileLayout ? 20.0 : 0.0;

    return Stack(
      children: [
        Column(
          children: [
            AnchorPageHeader(
              eyebrow: 'CAREER PIPELINE',
              title: 'Placement Tracker',
              subtitle: 'Applications, interviews & offers in one view',
              actions: [
                AnchorIconButton(
                  icon: Icons.search_rounded,
                  tooltip: 'Search applications',
                  onTap: () => setState(() => _isSearching = true),
                ),
                const SizedBox(width: 8),
                PrimaryButton(
                  'Add',
                  () => _showAddBottomSheet(context),
                  icon: Icons.add_rounded,
                  height: 38,
                ),
              ],
            ),
            Expanded(
              child: RefreshIndicator(
                color: AnchorTheme.accent,
                backgroundColor: AnchorTheme.cardBg,
                onRefresh: () => ref.read(placementProvider.notifier).refresh(),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    // Stat cards
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 4, hPad, 0),
                        child: isMobileLayout
                            ? GridView.count(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                crossAxisCount: 2,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                                childAspectRatio: 1.55,
                                children: _statCards(stats),
                              )
                            : Row(
                                children: [
                                  for (int i = 0; i < 4; i++) ...[
                                    if (i > 0) const SizedBox(width: 12),
                                    Expanded(child: _statCards(stats)[i]),
                                  ],
                                ],
                              ),
                      ),
                    ),

                    // Filter & Sort bar
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(hPad, 20, hPad, 12),
                        child: Row(
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    'all',
                                    'applied',
                                    'interview',
                                    'offer',
                                    'rejected',
                                  ].map((status) {
                                    final selected = _statusFilter == status;
                                    return MouseRegion(
                                      cursor: SystemMouseCursors.click,
                                      child: GestureDetector(
                                        onTap: () => setState(
                                            () => _statusFilter = status),
                                        child: AnimatedContainer(
                                          duration:
                                              const Duration(milliseconds: 140),
                                          margin:
                                              const EdgeInsets.only(right: 8),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: selected
                                                ? AnchorTheme.accent
                                                : AnchorTheme.cardBg,
                                            borderRadius:
                                                BorderRadius.circular(999),
                                            border: Border.all(
                                              color: selected
                                                  ? AnchorTheme.accent
                                                  : AnchorTheme.cardBorder,
                                            ),
                                          ),
                                          child: Text(
                                            status.toUpperCase(),
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: selected
                                                  ? AnchorTheme.onAccent
                                                  : AnchorTheme.textSecondary,
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }).toList(),
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            MouseRegion(
                              cursor: SystemMouseCursors.click,
                              child: GestureDetector(
                                onTap: () => _showSortSheet(context),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: AnchorTheme.cardBg,
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(
                                        color: AnchorTheme.cardBorder),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.sort_rounded,
                                          size: 14,
                                          color: AnchorTheme.textSecondary),
                                      const SizedBox(width: 5),
                                      Text(
                                        'Sort',
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AnchorTheme.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Applications List
                    appsAsync.when(
                      data: (_) {
                        if (statusFiltered.isEmpty) {
                          return const SliverFillRemaining(
                            hasScrollBody: false,
                            child: _EmptyState(),
                          );
                        }
                        return SliverPadding(
                          padding: EdgeInsets.fromLTRB(
                              hPad, 0, hPad, isMobileLayout ? 108 : 40),
                          sliver: SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) =>
                                  _buildListItem(statusFiltered[index]),
                              childCount: statusFiltered.length,
                            ),
                          ),
                        );
                      },
                      loading: () => const SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: CircularProgressIndicator(
                              color: AnchorTheme.accent),
                        ),
                      ),
                      error: (_, _) => SliverFillRemaining(
                        hasScrollBody: false,
                        child: Center(
                          child: Text(
                            'Error loading applications',
                            style: GoogleFonts.inter(
                                color: AnchorTheme.textSecondary),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        if (_isSearching) _buildSearchOverlay(context, filteredApps),
      ],
    );
  }

  List<Widget> _statCards(Map<String, int> stats) {
    return [
      _buildStatCard('APPLIED', stats['applied'] ?? 0, AnchorTheme.textPrimary),
      _buildStatCard('INTERVIEW', stats['interview'] ?? 0, AnchorTheme.accent),
      _buildStatCard('OFFER', stats['offer'] ?? 0, AnchorTheme.statusGreen),
      _buildStatCard('REJECTED', stats['rejected'] ?? 0, AnchorTheme.statusRed),
    ];
  }

  Widget _buildStatCard(String label, int value, Color color) {
    return CleanCard(
      padding: const EdgeInsets.all(16),
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned(
            right: -4,
            bottom: -10,
            child: Text(
              '$value',
              style: AnchorTheme.display(
                54,
                weight: FontWeight.w800,
                color: color.withValues(alpha: 0.08),
                height: 1.0,
              ),
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '$value',
                style: AnchorTheme.display(30, color: color, height: 1.0),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: AnchorTheme.textMuted,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildListItem(PlacementApplication app) {
    final dateStr = DateFormat('MMM dd').format(app.appliedDate);
    final initialLetter =
        app.company.isNotEmpty ? app.company[0].toUpperCase() : '?';

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: CleanCard(
        onTap: () => Navigator.push(context, ApplicationDetailScreen.route(app)),
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: AnchorTheme.cardInset,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AnchorTheme.cardBorder),
              ),
              alignment: Alignment.center,
              child: Text(initialLetter, style: AnchorTheme.display(18)),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    app.company,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AnchorTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    app.role,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      color: AnchorTheme.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  _StatusPill(status: app.status),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  dateStr.toUpperCase(),
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AnchorTheme.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                IconButton(
                  icon: const Icon(Icons.more_vert,
                      size: 18, color: AnchorTheme.textMuted),
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints(minWidth: 28, minHeight: 28),
                  onPressed: () => _showActionsSheet(context, app),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchOverlay(
      BuildContext context, List<PlacementApplication> filteredApps) {
    return Positioned.fill(
      child: Container(
        color: AnchorTheme.background.withValues(alpha: 0.98),
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Row(
              children: [
                AnchorIconButton(
                  icon: Icons.close_rounded,
                  tooltip: 'Close search',
                  onTap: () {
                    setState(() {
                      _isSearching = false;
                      _searchController.clear();
                      ref.read(placementFilterProvider.notifier).setSearchQuery('');
                    });
                  },
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    autofocus: true,
                    style: GoogleFonts.inter(
                        fontSize: 14, color: AnchorTheme.textPrimary),
                    decoration: InputDecoration(
                      hintText: 'Search company or role...',
                      prefixIcon: const Icon(Icons.search_rounded,
                          size: 18, color: AnchorTheme.textMuted),
                      suffixIcon: _searchController.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.clear_rounded, size: 16),
                              onPressed: () {
                                _searchController.clear();
                                ref
                                    .read(placementFilterProvider.notifier)
                                    .setSearchQuery('');
                              },
                            )
                          : null,
                    ),
                    onChanged: (text) => ref
                        .read(placementFilterProvider.notifier)
                        .setSearchQuery(text),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Expanded(
              child: filteredApps.isEmpty
                  ? Center(
                      child: Text(
                        'No matches found',
                        style: GoogleFonts.inter(
                            color: AnchorTheme.textMuted, fontSize: 14),
                      ),
                    )
                  : ListView.builder(
                      itemCount: filteredApps.length,
                      itemBuilder: (context, index) {
                        final app = filteredApps[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: CleanCard(
                            onTap: () {
                              setState(() {
                                _isSearching = false;
                                _searchController.clear();
                                ref
                                    .read(placementFilterProvider.notifier)
                                    .setSearchQuery('');
                              });
                              Navigator.push(
                                  context, ApplicationDetailScreen.route(app));
                            },
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(app.company,
                                          style: GoogleFonts.inter(
                                              fontSize: 14,
                                              fontWeight: FontWeight.w600,
                                              color: AnchorTheme.textPrimary)),
                                      Text(app.role,
                                          style: GoogleFonts.inter(
                                              fontSize: 12,
                                              color:
                                                  AnchorTheme.textSecondary)),
                                    ],
                                  ),
                                ),
                                _StatusPill(status: app.status),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAddBottomSheet(BuildContext context) {
    showAnchorModal(
      context: context,
      builder: (_) => _AddApplicationBottomSheet(
        onAdd: (app) =>
            ref.read(placementProvider.notifier).addApplication(app),
      ),
    );
  }

  void _showSortSheet(BuildContext context) {
    final currentFilter = ref.read(placementFilterProvider);
    showAnchorModal(
      context: context,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: AnchorTheme.cardFloat,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SectionHeader(label: 'Sort By'),
            const SizedBox(height: 16),
            _SortOptionItem(
              label: 'Date Added',
              isSelected:
                  currentFilter.sortOption == PlacementSortOption.dateAdded,
              onTap: () {
                ref
                    .read(placementFilterProvider.notifier)
                    .setSortOption(PlacementSortOption.dateAdded);
                Navigator.pop(ctx);
              },
            ),
            _SortOptionItem(
              label: 'Company A–Z',
              isSelected:
                  currentFilter.sortOption == PlacementSortOption.companyAZ,
              onTap: () {
                ref
                    .read(placementFilterProvider.notifier)
                    .setSortOption(PlacementSortOption.companyAZ);
                Navigator.pop(ctx);
              },
            ),
            _SortOptionItem(
              label: 'Status',
              isSelected:
                  currentFilter.sortOption == PlacementSortOption.status,
              onTap: () {
                ref
                    .read(placementFilterProvider.notifier)
                    .setSortOption(PlacementSortOption.status);
                Navigator.pop(ctx);
              },
            ),
            _SortOptionItem(
              label: 'Next Step Date',
              isSelected:
                  currentFilter.sortOption == PlacementSortOption.nextDate,
              onTap: () {
                ref
                    .read(placementFilterProvider.notifier)
                    .setSortOption(PlacementSortOption.nextDate);
                Navigator.pop(ctx);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showActionsSheet(BuildContext context, PlacementApplication app) {
    showAnchorModal(
      context: context,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: AnchorTheme.cardFloat,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
          border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionHeader(label: 'Actions · ${app.company}'),
            const SizedBox(height: 16),
            _ActionItem(
              label: 'Move to Interview',
              icon: Icons.chat_bubble_outline_rounded,
              onTap: () {
                ref
                    .read(placementProvider.notifier)
                    .updateStatus(app.id, 'interview');
                Navigator.pop(ctx);
              },
            ),
            _ActionItem(
              label: 'Mark Offer',
              icon: Icons.check_circle_outline_rounded,
              onTap: () {
                ref
                    .read(placementProvider.notifier)
                    .updateStatus(app.id, 'offer');
                Navigator.pop(ctx);
              },
            ),
            _ActionItem(
              label: 'Mark Rejected',
              icon: Icons.cancel_outlined,
              onTap: () {
                ref
                    .read(placementProvider.notifier)
                    .updateStatus(app.id, 'rejected');
                Navigator.pop(ctx);
              },
            ),
            _ActionItem(
              label: 'Edit Details',
              icon: Icons.edit_outlined,
              onTap: () {
                Navigator.pop(ctx);
                Navigator.push(context, ApplicationDetailScreen.route(app));
              },
            ),
            _ActionItem(
              label: 'Delete Record',
              icon: Icons.delete_outline_rounded,
              isDestructive: true,
              onTap: () {
                Navigator.pop(ctx);
                _confirmDelete(context, app.id);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmDelete(BuildContext context, String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Delete Application', style: AnchorTheme.display(18)),
        content: Text(
          'Are you sure you want to delete this placement record?',
          style: GoogleFonts.inter(color: AnchorTheme.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete',
                style: TextStyle(color: AnchorTheme.statusRed)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await ref.read(placementProvider.notifier).deleteApplication(id);
    }
  }
}

class _StatusPill extends StatelessWidget {
  final String status;
  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final (color, label) = switch (status.toLowerCase()) {
      'applied' => (AnchorTheme.textPrimary, 'APPLIED'),
      'interview' => (AnchorTheme.accent, 'INTERVIEWING'),
      'offer' => (AnchorTheme.statusGreen, 'OFFER'),
      _ => (AnchorTheme.statusRed, 'REJECTED'),
    };
    return StatusPill(label: label, color: color);
  }
}

class _SortOptionItem extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _SortOptionItem({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CleanCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        borderRadius: 14,
        borderColor: isSelected
            ? AnchorTheme.accent.withValues(alpha: 0.5)
            : AnchorTheme.cardBorder,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color:
                    isSelected ? AnchorTheme.accent : AnchorTheme.textPrimary,
              ),
            ),
            if (isSelected)
              const Icon(Icons.check_rounded,
                  color: AnchorTheme.accent, size: 18),
          ],
        ),
      ),
    );
  }
}

class _ActionItem extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  final bool isDestructive;

  const _ActionItem({
    required this.label,
    required this.icon,
    required this.onTap,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final color =
        isDestructive ? AnchorTheme.statusRed : AnchorTheme.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: CleanCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        borderRadius: 14,
        child: Row(
          children: [
            Icon(icon, color: color, size: 18),
            const SizedBox(width: 12),
            Text(
              label,
              style: GoogleFonts.inter(
                  fontSize: 14, fontWeight: FontWeight.w500, color: color),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.work_outline_rounded,
                size: 46, color: AnchorTheme.textMuted),
            const SizedBox(height: 14),
            Text('No applications match', style: AnchorTheme.display(18)),
            const SizedBox(height: 6),
            Text(
              'Track companies, interview rounds, and deadlines here.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                  fontSize: 13.5, color: AnchorTheme.textMuted),
            ),
          ],
        ),
      ),
    );
  }
}

class _AddApplicationBottomSheet extends StatefulWidget {
  final ValueChanged<PlacementApplication> onAdd;
  const _AddApplicationBottomSheet({required this.onAdd});

  @override
  State<_AddApplicationBottomSheet> createState() =>
      _AddApplicationBottomSheetState();
}

class _AddApplicationBottomSheetState
    extends State<_AddApplicationBottomSheet> {
  final _companyController = TextEditingController();
  final _roleController = TextEditingController();
  final _nextStepController = TextEditingController();
  final _notesController = TextEditingController();
  String _status = 'applied';
  DateTime? _nextStepDate;

  @override
  void dispose() {
    _companyController.dispose();
    _roleController.dispose();
    _nextStepController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.fromLTRB(
          24, 20, 24, MediaQuery.of(context).viewInsets.bottom + 24),
      decoration: const BoxDecoration(
        color: AnchorTheme.cardFloat,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        border: Border(top: BorderSide(color: AnchorTheme.cardBorderHover)),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('New Application', style: AnchorTheme.display(20)),
            const SizedBox(height: 18),
            _buildField('Company Name', _companyController, 'e.g. Google'),
            const SizedBox(height: 14),
            _buildField(
                'Role / Position', _roleController, 'e.g. Software Engineer'),
            const SizedBox(height: 14),
            const SectionHeader(label: 'Status'),
            const SizedBox(height: 8),
            Row(
              children: ['applied', 'interview', 'offer', 'rejected'].map((s) {
                final isSel = _status == s;
                final activeColor = switch (s) {
                  'applied' => AnchorTheme.textPrimary,
                  'interview' => AnchorTheme.accent,
                  'offer' => AnchorTheme.statusGreen,
                  _ => AnchorTheme.statusRed,
                };
                return Expanded(
                  child: GestureDetector(
                    onTap: () => setState(() => _status = s),
                    child: Container(
                      height: 36,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        color: isSel
                            ? activeColor.withValues(alpha: 0.14)
                            : AnchorTheme.cardInset,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isSel
                              ? activeColor.withValues(alpha: 0.55)
                              : AnchorTheme.cardBorder,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        s.toUpperCase(),
                        style: GoogleFonts.inter(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: isSel ? activeColor : AnchorTheme.textMuted,
                        ),
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
            const SizedBox(height: 14),
            _buildField('Next Step (optional)', _nextStepController,
                'e.g. Technical Interview'),
            const SizedBox(height: 14),
            const SectionHeader(label: 'Next Step Date'),
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: DateTime.now(),
                  firstDate: DateTime.now().subtract(const Duration(days: 365)),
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
                if (picked != null) setState(() => _nextStepDate = picked);
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AnchorTheme.cardInset,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AnchorTheme.cardBorder),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _nextStepDate != null
                          ? DateFormat('MMMM dd, yyyy').format(_nextStepDate!)
                          : 'Select Date (optional)',
                      style: GoogleFonts.inter(
                          fontSize: 13.5,
                          color: _nextStepDate != null
                              ? AnchorTheme.textPrimary
                              : AnchorTheme.textMuted),
                    ),
                    if (_nextStepDate != null)
                      GestureDetector(
                        onTap: () => setState(() => _nextStepDate = null),
                        child: const Icon(Icons.close,
                            size: 16, color: AnchorTheme.textMuted),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _buildField('Notes (optional)', _notesController,
                'e.g. Prepare System Design',
                maxLines: 3),
            const SizedBox(height: 22),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: ElevatedButton(
                onPressed: () {
                  if (_companyController.text.trim().isNotEmpty &&
                      _roleController.text.trim().isNotEmpty) {
                    widget.onAdd(PlacementApplication(
                      id: DateTime.now().millisecondsSinceEpoch.toString(),
                      company: _companyController.text.trim(),
                      role: _roleController.text.trim(),
                      status: _status,
                      appliedDate: DateTime.now(),
                      nextStep: _nextStepController.text.trim().isNotEmpty
                          ? _nextStepController.text.trim()
                          : null,
                      nextStepDate: _nextStepDate,
                      notes: _notesController.text.trim().isNotEmpty
                          ? _notesController.text.trim()
                          : null,
                    ));
                    Navigator.pop(context);
                  }
                },
                child: const Text('Create Application'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildField(
      String label, TextEditingController controller, String hint,
      {int maxLines = 1}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(label: label),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          maxLines: maxLines,
          textInputAction:
              maxLines == 1 ? TextInputAction.next : TextInputAction.newline,
          style:
              GoogleFonts.inter(fontSize: 14, color: AnchorTheme.textPrimary),
          decoration: InputDecoration(hintText: hint),
        ),
      ],
    );
  }
}
