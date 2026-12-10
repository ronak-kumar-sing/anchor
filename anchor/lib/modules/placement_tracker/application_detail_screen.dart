import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../core/design/anchor_theme.dart';
import '../../core/responsive/desktop_scaffold.dart';
import '../../core/widgets/anchor_background.dart';
import '../../core/widgets/slice_widgets.dart';
import '../../data/local/database.dart';
import '../../providers/placement_provider.dart';

class ApplicationDetailScreen extends ConsumerStatefulWidget {
  final PlacementApplication application;

  const ApplicationDetailScreen({super.key, required this.application});

  static Route route(PlacementApplication application) {
    return PageRouteBuilder(
      pageBuilder: (context, animation, secondaryAnimation) =>
          ApplicationDetailScreen(application: application),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final tween = Tween(begin: const Offset(1.0, 0.0), end: Offset.zero)
            .chain(CurveTween(curve: Curves.easeOutCubic));
        return SlideTransition(position: animation.drive(tween), child: child);
      },
    );
  }

  @override
  ConsumerState<ApplicationDetailScreen> createState() =>
      _ApplicationDetailScreenState();
}

class _ApplicationDetailScreenState
    extends ConsumerState<ApplicationDetailScreen> {
  late PlacementApplication _currentApp;
  bool _isEditing = false;
  late TextEditingController _companyController;
  late TextEditingController _roleController;
  late TextEditingController _nextStepController;
  late TextEditingController _notesController;
  late String _status;
  DateTime? _nextStepDate;

  @override
  void initState() {
    super.initState();
    _currentApp = widget.application;
    _companyController = TextEditingController(text: _currentApp.company);
    _roleController = TextEditingController(text: _currentApp.role);
    _nextStepController =
        TextEditingController(text: _currentApp.nextStep ?? '');
    _notesController = TextEditingController(text: _currentApp.notes ?? '');
    _status = _currentApp.status;
    _nextStepDate = _currentApp.nextStepDate;
  }

  @override
  void dispose() {
    _companyController.dispose();
    _roleController.dispose();
    _nextStepController.dispose();
    _notesController.dispose();
    super.dispose();
  }

  void _toggleEdit() {
    setState(() {
      _isEditing = !_isEditing;
      if (!_isEditing) {
        _companyController.text = _currentApp.company;
        _roleController.text = _currentApp.role;
        _nextStepController.text = _currentApp.nextStep ?? '';
        _notesController.text = _currentApp.notes ?? '';
        _status = _currentApp.status;
        _nextStepDate = _currentApp.nextStepDate;
      }
    });
  }

  Future<void> _saveChanges() async {
    if (_companyController.text.trim().isEmpty ||
        _roleController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Company and Role cannot be empty')),
      );
      return;
    }

    final updated = PlacementApplication(
      id: _currentApp.id,
      company: _companyController.text.trim(),
      role: _roleController.text.trim(),
      status: _status,
      appliedDate: _currentApp.appliedDate,
      nextStep: _nextStepController.text.trim().isNotEmpty
          ? _nextStepController.text.trim()
          : null,
      nextStepDate: _nextStepDate,
      notes: _notesController.text.trim().isNotEmpty
          ? _notesController.text.trim()
          : null,
    );

    await ref.read(placementProvider.notifier).updateApplication(updated);
    if (!mounted) return;
    setState(() {
      _currentApp = updated;
      _isEditing = false;
    });

    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Application updated ✓')),
    );
  }

  Future<void> _deleteApp() async {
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
      await ref
          .read(placementProvider.notifier)
          .deleteApplication(_currentApp.id);
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final (statusColor, statusLabel) = switch (_status.toLowerCase()) {
      'applied' => (AnchorTheme.textPrimary, 'APPLIED'),
      'interview' => (AnchorTheme.accent, 'INTERVIEWING'),
      'offer' => (AnchorTheme.statusGreen, 'OFFER'),
      _ => (AnchorTheme.statusRed, 'REJECTED'),
    };

    return Scaffold(
      backgroundColor: AnchorTheme.background,
      body: AnchorBackground(
        child: DesktopMaxWidth(
          maxContentWidth: 820,
          horizontalPadding: 0,
          child: Column(
            children: [
              AnchorPageHeader(
                eyebrow: _isEditing ? 'EDITING' : 'APPLICATION DETAILS',
                title: _isEditing ? 'Edit Application' : _currentApp.company,
                onBack: () => Navigator.pop(context),
                actions: [
                  if (!_isEditing) ...[
                    AnchorIconButton(
                      icon: Icons.delete_outline_rounded,
                      color: AnchorTheme.statusRed,
                      tooltip: 'Delete record',
                      onTap: _deleteApp,
                    ),
                    const SizedBox(width: 8),
                  ],
                  AnchorIconButton(
                    icon: _isEditing ? Icons.check_rounded : Icons.edit_outlined,
                    highlighted: _isEditing,
                    tooltip: _isEditing ? 'Save changes' : 'Edit',
                    onTap: _isEditing ? _saveChanges : _toggleEdit,
                  ),
                  if (_isEditing) ...[
                    const SizedBox(width: 8),
                    AnchorIconButton(
                      icon: Icons.close_rounded,
                      tooltip: 'Cancel edit',
                      onTap: _toggleEdit,
                    ),
                  ],
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      CleanCard(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (_isEditing) ...[
                              _buildTextField('Company Name', _companyController),
                              const SizedBox(height: 16),
                              _buildTextField(
                                  'Job Title / Role', _roleController),
                            ] else ...[
                              Text(_currentApp.company,
                                  style: AnchorTheme.display(28)),
                              const SizedBox(height: 6),
                              Text(
                                _currentApp.role,
                                style: GoogleFonts.inter(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w500,
                                  color: AnchorTheme.textSecondary,
                                ),
                              ),
                            ],
                            const SizedBox(height: 20),
                            if (_isEditing) ...[
                              const SectionHeader(label: 'Status'),
                              const SizedBox(height: 8),
                              Container(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                decoration: BoxDecoration(
                                  color: AnchorTheme.cardInset,
                                  borderRadius: BorderRadius.circular(12),
                                  border:
                                      Border.all(color: AnchorTheme.cardBorder),
                                ),
                                child: DropdownButtonHideUnderline(
                                  child: DropdownButton<String>(
                                    value: _status,
                                    isExpanded: true,
                                    dropdownColor: AnchorTheme.cardBgHigh,
                                    style: GoogleFonts.inter(
                                        fontSize: 14,
                                        color: AnchorTheme.textPrimary),
                                    items: const [
                                      DropdownMenuItem(
                                          value: 'applied',
                                          child: Text('Applied')),
                                      DropdownMenuItem(
                                          value: 'interview',
                                          child: Text('Interview')),
                                      DropdownMenuItem(
                                          value: 'offer', child: Text('Offer')),
                                      DropdownMenuItem(
                                          value: 'rejected',
                                          child: Text('Rejected')),
                                    ],
                                    onChanged: (v) =>
                                        setState(() => _status = v!),
                                  ),
                                ),
                              ),
                            ] else
                              StatusPill(
                                label: statusLabel,
                                color: statusColor,
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      CleanCard(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.calendar_today_rounded,
                                    size: 15, color: AnchorTheme.textMuted),
                                SizedBox(width: 8),
                                SectionHeader(label: 'Timeline & Next Steps'),
                              ],
                            ),
                            const Divider(height: 24),
                            _buildDetailRow(
                              'Applied Date',
                              DateFormat('MMMM dd, yyyy')
                                  .format(_currentApp.appliedDate),
                            ),
                            const SizedBox(height: 16),
                            if (_isEditing) ...[
                              _buildTextField(
                                  'Next Step (e.g. Technical Interview)',
                                  _nextStepController),
                              const SizedBox(height: 16),
                              const SectionHeader(label: 'Next Step Date'),
                              const SizedBox(height: 8),
                              GestureDetector(
                                onTap: () async {
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate:
                                        _nextStepDate ?? DateTime.now(),
                                    firstDate: DateTime(2024),
                                    lastDate: DateTime(2030),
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
                                  if (picked != null) {
                                    setState(() => _nextStepDate = picked);
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: AnchorTheme.cardInset,
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: AnchorTheme.cardBorder),
                                  ),
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text(
                                        _nextStepDate != null
                                            ? DateFormat('MMMM dd, yyyy')
                                                .format(_nextStepDate!)
                                            : 'Select Date',
                                        style: GoogleFonts.inter(
                                            fontSize: 14,
                                            color: AnchorTheme.textPrimary),
                                      ),
                                      if (_nextStepDate != null)
                                        GestureDetector(
                                          onTap: () => setState(
                                              () => _nextStepDate = null),
                                          child: const Icon(Icons.close,
                                              size: 16,
                                              color: AnchorTheme.textMuted),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ] else ...[
                              _buildDetailRow(
                                'Next Step',
                                _currentApp.nextStep ?? 'None scheduled',
                              ),
                              if (_currentApp.nextStepDate != null) ...[
                                const SizedBox(height: 16),
                                _buildDetailRow(
                                  'Next Step Date',
                                  DateFormat('MMMM dd, yyyy')
                                      .format(_currentApp.nextStepDate!),
                                ),
                              ],
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      CleanCard(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.notes_rounded,
                                    size: 15, color: AnchorTheme.textMuted),
                                SizedBox(width: 8),
                                SectionHeader(label: 'Tracker Notes'),
                              ],
                            ),
                            const Divider(height: 24),
                            if (_isEditing)
                              TextField(
                                controller: _notesController,
                                maxLines: 4,
                                style: GoogleFonts.inter(
                                    fontSize: 14,
                                    color: AnchorTheme.textPrimary),
                                decoration: const InputDecoration(
                                  hintText:
                                      'Add notes about interview prep, contacts, or questions...',
                                ),
                              )
                            else
                              Text(
                                _currentApp.notes ??
                                    'No notes recorded. Tap edit to write prep notes.',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  color: _currentApp.notes != null
                                      ? AnchorTheme.textSecondary
                                      : AnchorTheme.textMuted,
                                  height: 1.5,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(label: label),
        const SizedBox(height: 4),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            color: AnchorTheme.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildTextField(String label, TextEditingController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(label: label),
        const SizedBox(height: 8),
        TextField(
          controller: controller,
          style:
              GoogleFonts.inter(fontSize: 14, color: AnchorTheme.textPrimary),
        ),
      ],
    );
  }
}
