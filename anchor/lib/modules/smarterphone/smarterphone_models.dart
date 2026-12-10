import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// ITU-R BT.709 luminance grayscale matrix for true zero-colour monochrome mode.
const ColorFilter kGrayscaleColorFilter = ColorFilter.matrix(<double>[
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0.2126, 0.7152, 0.0722, 0, 0,
  0, 0, 0, 1, 0,
]);

/// Authentic SmarterPhone LCD / CRT / Paper colorway presets from smarterphone.co.
@immutable
class SmarterPhonePalette {
  final String id;
  final String name;
  final Color bg;
  final Color bgAlt;
  final Color ink;
  final Color muted;
  final Color rule;
  final Color highlight;
  final bool colorIcons;
  final bool isDarkDefault;

  const SmarterPhonePalette({
    required this.id,
    required this.name,
    required this.bg,
    required this.bgAlt,
    required this.ink,
    required this.muted,
    required this.rule,
    required this.highlight,
    this.colorIcons = false,
    this.isDarkDefault = false,
  });

  SmarterPhonePalette withLightDark({
    required bool dark,
    int tint = 5,
    int contrast = 5,
  }) {
    Color baseBg = bg;
    Color baseInk = ink;

    if (id != 'color') {
      final currentlyDark = bg.computeLuminance() < ink.computeLuminance();
      if (dark != currentlyDark) {
        baseBg = ink;
        baseInk = bg;
      }
    } else if (dark) {
      baseBg = const Color(0xFF17181D);
      baseInk = const Color(0xFFF4F1EA);
    }

    // Apply subtle LCD tint/contrast steps around the mid-point (5).
    // Keep pure B&W neutral without green or warm paper tint shifts.
    if (id != 'bw') {
      final tintShift = (tint - 5) * 0.025;
      if (tintShift != 0) {
        baseBg = Color.lerp(
              baseBg,
              tintShift > 0 ? const Color(0xFF9FB07B) : const Color(0xFFDCD8CC),
              tintShift.abs().clamp(0.0, 0.25),
            ) ??
            baseBg;
      }
    }

    final contrastAlpha = (0.55 + (contrast - 5) * 0.06).clamp(0.32, 0.88);
    final derivedMuted = Color.lerp(baseBg, baseInk, contrastAlpha) ?? baseInk;
    final derivedRule = Color.lerp(baseBg, baseInk, 0.28) ?? baseInk;
    final derivedAlt = Color.lerp(baseBg, baseInk, 0.06) ?? baseBg;

    return SmarterPhonePalette(
      id: id,
      name: name,
      bg: baseBg,
      bgAlt: derivedAlt,
      ink: baseInk,
      muted: derivedMuted,
      rule: derivedRule,
      highlight: id == 'color' ? const Color(0xFF2F6FD6) : baseInk,
      colorIcons: colorIcons,
      isDarkDefault: dark,
    );
  }
}

const List<SmarterPhonePalette> kSmarterPhonePalettes = [
  SmarterPhonePalette(
    id: 'classic',
    name: 'Classic',
    bg: Color(0xFFABB894),
    bgAlt: Color(0xFFA0AE88),
    ink: Color(0xFF1A2016),
    muted: Color(0xFF363D2E),
    rule: Color(0xFF6B765B),
    highlight: Color(0xFF1A2016),
  ),
  SmarterPhonePalette(
    id: 'amber',
    name: 'Amber',
    bg: Color(0xFF2B1A06),
    bgAlt: Color(0xFF352108),
    ink: Color(0xFFE4B456),
    muted: Color(0xFFB38A3C),
    rule: Color(0xFF684A19),
    highlight: Color(0xFFE4B456),
    isDarkDefault: true,
  ),
  SmarterPhonePalette(
    id: 'terminal',
    name: 'Terminal',
    bg: Color(0xFF04170B),
    bgAlt: Color(0xFF082312),
    ink: Color(0xFF7FE397),
    muted: Color(0xFF4CA463),
    rule: Color(0xFF1D4D2B),
    highlight: Color(0xFF7FE397),
    isDarkDefault: true,
  ),
  SmarterPhonePalette(
    id: 'backlight',
    name: 'Backlight',
    bg: Color(0xFF86D1C2),
    bgAlt: Color(0xFF7AC5B6),
    ink: Color(0xFF0C2B2A),
    muted: Color(0xFF25504E),
    rule: Color(0xFF4A827D),
    highlight: Color(0xFF0C2B2A),
  ),
  SmarterPhonePalette(
    id: 'ice',
    name: 'Ice',
    bg: Color(0xFFBCD0E4),
    bgAlt: Color(0xFFB0C5DB),
    ink: Color(0xFF111C30),
    muted: Color(0xFF2F405D),
    rule: Color(0xFF6B809E),
    highlight: Color(0xFF111C30),
  ),
  SmarterPhonePalette(
    id: 'paper',
    name: 'Paper',
    bg: Color(0xFFE9E6DC),
    bgAlt: Color(0xFFDFDBD0),
    ink: Color(0xFF17171A),
    muted: Color(0xFF54524A),
    rule: Color(0xFFA9A497),
    highlight: Color(0xFF17171A),
  ),
  SmarterPhonePalette(
    id: 'color',
    name: 'Color',
    bg: Color(0xFFE4E8EC),
    bgAlt: Color(0xFFD8DEE4),
    ink: Color(0xFF1E222B),
    muted: Color(0xFF5B6270),
    rule: Color(0xFFA8B0BC),
    highlight: Color(0xFF2F6FD6),
    colorIcons: true,
  ),
  SmarterPhonePalette(
    id: 'bw',
    name: 'B&W',
    bg: Color(0xFFFFFFFF),
    bgAlt: Color(0xFFF2F2F2),
    ink: Color(0xFF000000),
    muted: Color(0xFF525252),
    rule: Color(0xFFBBBBBB),
    highlight: Color(0xFF000000),
  ),
  SmarterPhonePalette(
    id: 'dark',
    name: 'Dark',
    bg: Color(0xFF141512),
    bgAlt: Color(0xFF1E201C),
    ink: Color(0xFFABB894),
    muted: Color(0xFF7B876A),
    rule: Color(0xFF3E4535),
    highlight: Color(0xFFABB894),
    isDarkDefault: true,
  ),
];

SmarterPhonePalette resolveSmarterPhonePalette(
  String id, {
  required bool followSun,
  String polarity = 'auto', // 'auto', 'light', 'dark'
  int tint = 5,
  int contrast = 5,
  DateTime? now,
}) {
  final base = kSmarterPhonePalettes.firstWhere(
    (p) => p.id == id,
    orElse: () => kSmarterPhonePalettes.first,
  );
  if (followSun) {
    final hour = (now ?? DateTime.now()).hour;
    final isDay = hour >= 6 && hour < 19;
    return base.withLightDark(
      dark: !isDay,
      tint: tint,
      contrast: contrast,
    );
  }
  final dark = switch (polarity) {
    'dark' => true,
    'light' => false,
    _ => base.isDarkDefault,
  };
  return base.withLightDark(dark: dark, tint: tint, contrast: contrast);
}

class ChecklistTodoItem {
  final String id;
  final String title;
  final bool done;

  const ChecklistTodoItem({
    required this.id,
    required this.title,
    this.done = false,
  });

  ChecklistTodoItem copyWith({String? title, bool? done}) => ChecklistTodoItem(
        id: id,
        title: title ?? this.title,
        done: done ?? this.done,
      );

  Map<String, dynamic> toJson() => {'id': id, 'title': title, 'done': done};

  factory ChecklistTodoItem.fromJson(Map<String, dynamic> json) =>
      ChecklistTodoItem(
        id: json['id'] as String? ?? '',
        title: json['title'] as String? ?? '',
        done: json['done'] as bool? ?? false,
      );
}

class QuickNoteItem {
  final String id;
  final String text;
  final int updatedMs;

  const QuickNoteItem({
    required this.id,
    required this.text,
    required this.updatedMs,
  });

  String get firstLine {
    final first = text.trim().split('\n').first.trim();
    return first.isEmpty ? 'Untitled note' : first;
  }

  Map<String, dynamic> toJson() =>
      {'id': id, 'text': text, 'updatedMs': updatedMs};

  factory QuickNoteItem.fromJson(Map<String, dynamic> json) => QuickNoteItem(
        id: json['id'] as String? ?? '',
        text: json['text'] as String? ?? '',
        updatedMs: json['updatedMs'] as int? ?? 0,
      );
}

const List<ChecklistTodoItem> kDefaultSmarterHabits = [
  ChecklistTodoItem(id: 'h1', title: 'Walk for 30 minutes', done: true),
  ChecklistTodoItem(id: 'h2', title: 'Text someone you love', done: false),
  ChecklistTodoItem(id: 'h3', title: 'Ten minutes outside', done: true),
];

class SmarterPhoneState {
  final bool retroModeEnabled;
  final String colorwayId;
  final String polarity; // 'auto' | 'light' | 'dark'
  final bool followSun;
  final int tintLevel;
  final int contrastLevel;
  final bool hideNotificationBar;
  final bool showMonochromeIcons;
  final bool noColorMode;
  final List<String> essentialPackages;
  final Set<String> hiddenPackages;
  final bool frictionEnabled;
  final int frictionDigits;
  final List<String> activeWidgets; // max 2: calendar, habits, checklist, notes
  final String worldClockCity;
  final int worldClockOffsetMinutes;
  final List<ChecklistTodoItem> checklist;
  final List<QuickNoteItem> notes;
  final int longestBreakMinutes;

  const SmarterPhoneState({
    this.retroModeEnabled = false,
    this.colorwayId = 'classic',
    this.polarity = 'auto',
    this.followSun = false,
    this.tintLevel = 5,
    this.contrastLevel = 5,
    this.hideNotificationBar = true,
    this.showMonochromeIcons = true,
    this.noColorMode = false,
    this.essentialPackages = const [],
    this.hiddenPackages = const {},
    this.frictionEnabled = true,
    this.frictionDigits = 4,
    this.activeWidgets = const ['calendar', 'habits'],
    this.worldClockCity = 'India (IST)',
    this.worldClockOffsetMinutes = 330,
    this.checklist = kDefaultSmarterHabits,
    this.notes = const [],
    this.longestBreakMinutes = 135,
  });

  int get maxEssentials => activeWidgets.isEmpty ? 32 : 20;

  SmarterPhonePalette get palette => effectivePalette();

  SmarterPhonePalette effectivePalette({bool forceMonochrome = false}) {
    final useBw = noColorMode || forceMonochrome;
    final resolved = resolveSmarterPhonePalette(
      useBw ? 'bw' : colorwayId,
      followSun: followSun,
      polarity: polarity,
      tint: tintLevel,
      contrast: contrastLevel,
    );
    if (!useBw) return resolved;
    return SmarterPhonePalette(
      id: resolved.id,
      name: resolved.name,
      bg: resolved.bg,
      bgAlt: resolved.bgAlt,
      ink: resolved.ink,
      muted: resolved.muted,
      rule: resolved.rule,
      highlight: resolved.ink,
      colorIcons: false,
      isDarkDefault: resolved.isDarkDefault,
    );
  }

  SmarterPhoneState copyWith({
    bool? retroModeEnabled,
    String? colorwayId,
    String? polarity,
    bool? followSun,
    int? tintLevel,
    int? contrastLevel,
    bool? hideNotificationBar,
    bool? showMonochromeIcons,
    bool? noColorMode,
    List<String>? essentialPackages,
    Set<String>? hiddenPackages,
    bool? frictionEnabled,
    int? frictionDigits,
    List<String>? activeWidgets,
    String? worldClockCity,
    int? worldClockOffsetMinutes,
    List<ChecklistTodoItem>? checklist,
    List<QuickNoteItem>? notes,
    int? longestBreakMinutes,
  }) {
    return SmarterPhoneState(
      retroModeEnabled: retroModeEnabled ?? this.retroModeEnabled,
      colorwayId: colorwayId ?? this.colorwayId,
      polarity: polarity ?? this.polarity,
      followSun: followSun ?? this.followSun,
      tintLevel: tintLevel ?? this.tintLevel,
      contrastLevel: contrastLevel ?? this.contrastLevel,
      hideNotificationBar: hideNotificationBar ?? this.hideNotificationBar,
      showMonochromeIcons: showMonochromeIcons ?? this.showMonochromeIcons,
      noColorMode: noColorMode ?? this.noColorMode,
      essentialPackages: essentialPackages ?? this.essentialPackages,
      hiddenPackages: hiddenPackages ?? this.hiddenPackages,
      frictionEnabled: frictionEnabled ?? this.frictionEnabled,
      frictionDigits: frictionDigits ?? this.frictionDigits,
      activeWidgets: activeWidgets ?? this.activeWidgets,
      worldClockCity: worldClockCity ?? this.worldClockCity,
      worldClockOffsetMinutes:
          worldClockOffsetMinutes ?? this.worldClockOffsetMinutes,
      checklist: checklist ?? this.checklist,
      notes: notes ?? this.notes,
      longestBreakMinutes: longestBreakMinutes ?? this.longestBreakMinutes,
    );
  }
}

class SmarterPhoneController extends Notifier<SmarterPhoneState> {
  static const _kRetroMode = 'sp_retro_mode';
  static const _kColorway = 'sp_colorway';
  static const _kPolarity = 'sp_polarity';
  static const _kFollowSun = 'sp_follow_sun';
  static const _kTint = 'sp_tint';
  static const _kContrast = 'sp_contrast';
  static const _kHideBar = 'sp_hide_bar';
  static const _kMonoIcons = 'sp_mono_icons';
  static const _kNoColorMode = 'sp_no_color_mode';
  static const _kEssentials = 'sp_essentials';
  static const _kHidden = 'sp_hidden';
  static const _kFrictionEnabled = 'sp_friction_enabled';
  static const _kFrictionDigits = 'sp_friction_digits';
  static const _kWidgets = 'sp_widgets';
  static const _kWorldCity = 'sp_world_city';
  static const _kWorldOffset = 'sp_world_offset';
  static const _kWorldCustom = 'sp_world_clock_custom';
  static const _kChecklist = 'sp_checklist';
  static const _kNotes = 'sp_notes';

  @override
  SmarterPhoneState build() {
    _load();
    return const SmarterPhoneState();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final checklistRaw = prefs.getString(_kChecklist);
    final notesRaw = prefs.getString(_kNotes);

    List<ChecklistTodoItem> checklist = kDefaultSmarterHabits;
    if (checklistRaw != null) {
      try {
        checklist = (jsonDecode(checklistRaw) as List<dynamic>)
            .map((e) => ChecklistTodoItem.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    List<QuickNoteItem> notes = const [];
    if (notesRaw != null) {
      try {
        notes = (jsonDecode(notesRaw) as List<dynamic>)
            .map((e) => QuickNoteItem.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (_) {}
    }

    state = SmarterPhoneState(
      retroModeEnabled: prefs.getBool(_kRetroMode) ?? false,
      colorwayId: prefs.getString(_kColorway) ?? 'classic',
      polarity: prefs.getString(_kPolarity) ?? 'auto',
      followSun: prefs.getBool(_kFollowSun) ?? false,
      tintLevel: prefs.getInt(_kTint) ?? 5,
      contrastLevel: prefs.getInt(_kContrast) ?? 5,
      hideNotificationBar: prefs.getBool(_kHideBar) ?? true,
      showMonochromeIcons: prefs.getBool(_kMonoIcons) ?? true,
      noColorMode: prefs.getBool(_kNoColorMode) ?? false,
      essentialPackages: prefs.getStringList(_kEssentials) ?? const [],
      hiddenPackages: (prefs.getStringList(_kHidden) ?? const []).toSet(),
      frictionEnabled: prefs.getBool(_kFrictionEnabled) ?? true,
      frictionDigits: prefs.getInt(_kFrictionDigits) ?? 4,
      activeWidgets:
          prefs.getStringList(_kWidgets) ?? const ['calendar', 'habits'],
      worldClockCity: (prefs.getBool(_kWorldCustom) ?? false)
          ? (prefs.getString(_kWorldCity) ?? 'India (IST)')
          : 'India (IST)',
      worldClockOffsetMinutes: (prefs.getBool(_kWorldCustom) ?? false)
          ? (prefs.getInt(_kWorldOffset) ?? 330)
          : 330,
      checklist: checklist,
      notes: notes,
    );
  }

  Future<void> setRetroMode(bool enabled) async {
    state = state.copyWith(retroModeEnabled: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kRetroMode, enabled);
  }

  Future<void> setColorway(String id) async {
    state = state.copyWith(colorwayId: id, polarity: 'auto', followSun: false);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kColorway, id);
    await prefs.setString(_kPolarity, 'auto');
    await prefs.setBool(_kFollowSun, false);
    await prefs.setInt('sp_updated_ms', DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> setPolarity(String polarity) async {
    final follow = polarity == 'follow_sun';
    state = state.copyWith(
      polarity: follow ? 'auto' : polarity,
      followSun: follow,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kPolarity, state.polarity);
    await prefs.setBool(_kFollowSun, follow);
    await prefs.setInt('sp_updated_ms', DateTime.now().millisecondsSinceEpoch);
  }

  Future<void> setFollowSun(bool enabled) async {
    state = state.copyWith(followSun: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFollowSun, enabled);
  }

  Future<void> setTint(int level) async {
    final clamped = level.clamp(1, 9);
    state = state.copyWith(tintLevel: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kTint, clamped);
  }

  Future<void> setContrast(int level) async {
    final clamped = level.clamp(1, 9);
    state = state.copyWith(contrastLevel: clamped);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kContrast, clamped);
  }

  Future<void> setHideNotificationBar(bool hide) async {
    state = state.copyWith(hideNotificationBar: hide);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kHideBar, hide);
  }

  Future<void> setMonoIcons(bool enabled) async {
    state = state.copyWith(showMonochromeIcons: enabled);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kMonoIcons, enabled);
  }

  /// Toggles phone-wide Black & White (zero colour) across Anchor, SmarterPhone,
  /// and synced wallpapers.
  Future<void> setNoColorMode(bool enabled) async {
    state = state.copyWith(
      noColorMode: enabled,
      colorwayId: enabled ? 'bw' : state.colorwayId,
      showMonochromeIcons: enabled ? true : state.showMonochromeIcons,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kNoColorMode, enabled);
    await prefs.setBool('anchor_wallpaper_monochrome', enabled);
    await prefs.setInt('sp_updated_ms', DateTime.now().millisecondsSinceEpoch);
    if (enabled) {
      await prefs.setString(_kColorway, 'bw');
      await prefs.setBool(_kMonoIcons, true);
    }
  }

  Future<void> setFriction({bool? enabled, int? digits}) async {
    state = state.copyWith(
      frictionEnabled: enabled ?? state.frictionEnabled,
      frictionDigits: digits ?? state.frictionDigits,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_kFrictionEnabled, state.frictionEnabled);
    await prefs.setInt(_kFrictionDigits, state.frictionDigits);
  }

  Future<void> toggleEssential(String packageName) async {
    final current = List<String>.from(state.essentialPackages);
    if (current.contains(packageName)) {
      current.remove(packageName);
    } else if (current.length < state.maxEssentials) {
      current.add(packageName);
    }
    state = state.copyWith(essentialPackages: current);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kEssentials, current);
  }

  Future<void> seedEssentialsIfEmpty(List<String> defaults) async {
    if (state.essentialPackages.isNotEmpty || defaults.isEmpty) return;
    final trimmed = defaults.take(state.maxEssentials).toList();
    state = state.copyWith(essentialPackages: trimmed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kEssentials, trimmed);
  }

  Future<void> replaceEssentials(List<String> next) async {
    final trimmed = next.take(state.maxEssentials).toList();
    state = state.copyWith(essentialPackages: trimmed);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kEssentials, trimmed);
  }

  Future<void> toggleHiddenApp(String packageName) async {
    final hidden = Set<String>.from(state.hiddenPackages);
    final essentials = List<String>.from(state.essentialPackages);
    if (hidden.contains(packageName)) {
      hidden.remove(packageName);
    } else {
      hidden.add(packageName);
      essentials.remove(packageName);
    }
    state = state.copyWith(hiddenPackages: hidden, essentialPackages: essentials);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kHidden, hidden.toList());
    await prefs.setStringList(_kEssentials, essentials);
  }

  Future<void> toggleWidget(String widgetId) async {
    final widgets = List<String>.from(state.activeWidgets);
    if (widgets.contains(widgetId)) {
      widgets.remove(widgetId);
    } else if (widgets.length < 2) {
      widgets.add(widgetId);
    } else {
      widgets.removeAt(0);
      widgets.add(widgetId);
    }
    state = state.copyWith(activeWidgets: widgets);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kWidgets, widgets);
  }

  Future<void> setWorldClock(
    String city,
    int offsetMinutes, {
    bool userSelected = true,
  }) async {
    state = state.copyWith(
      worldClockCity: city,
      worldClockOffsetMinutes: offsetMinutes,
    );
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWorldCity, city);
    await prefs.setInt(_kWorldOffset, offsetMinutes);
    await prefs.setBool(_kWorldCustom, userSelected);
  }

  Future<void> addChecklistItem(String title) async {
    final clean = title.trim();
    if (clean.isEmpty) return;
    final next = [
      ChecklistTodoItem(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        title: clean,
      ),
      ...state.checklist,
    ];
    await _saveChecklist(next);
  }

  Future<void> toggleChecklistItem(String id) async {
    final next = state.checklist
        .map((item) =>
            item.id == id ? item.copyWith(done: !item.done) : item)
        .toList();
    await _saveChecklist(next);
  }

  Future<void> removeChecklistItem(String id) async {
    final next = state.checklist.where((item) => item.id != id).toList();
    await _saveChecklist(next);
  }

  Future<void> _saveChecklist(List<ChecklistTodoItem> next) async {
    state = state.copyWith(checklist: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kChecklist,
      jsonEncode(next.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> upsertNote(String text, {String? id}) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final next = List<QuickNoteItem>.from(state.notes);
    if (id != null) {
      next.removeWhere((n) => n.id == id);
    }
    next.insert(
      0,
      QuickNoteItem(
        id: id ?? now.toString(),
        text: clean,
        updatedMs: now,
      ),
    );
    await _saveNotes(next);
  }

  Future<void> deleteNote(String id) async {
    final next = state.notes.where((n) => n.id != id).toList();
    await _saveNotes(next);
  }

  Future<void> _saveNotes(List<QuickNoteItem> next) async {
    state = state.copyWith(notes: next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('sp_updated_ms', DateTime.now().millisecondsSinceEpoch);
    await prefs.setString(
      _kNotes,
      jsonEncode(next.map((e) => e.toJson()).toList()),
    );
  }

  /// Applies SmarterPhone settings synced from the cloud backend.
  Future<void> applyCloudSnapshot(Map<String, dynamic> remote) async {
    final checklist = (remote['checklist'] as List<dynamic>? ?? const [])
        .map((e) => ChecklistTodoItem.fromJson(e as Map<String, dynamic>))
        .toList();
    final notes = (remote['notes'] as List<dynamic>? ?? const [])
        .map((e) => QuickNoteItem.fromJson(e as Map<String, dynamic>))
        .toList();

    final colorway = remote['colorwayId'] as String? ?? state.colorwayId;
    final polarity = remote['polarity'] as String? ?? state.polarity;
    final followSun = remote['followSun'] as bool? ?? state.followSun;
    final tint = (remote['tintLevel'] as num?)?.toInt() ?? state.tintLevel;
    final contrast =
        (remote['contrastLevel'] as num?)?.toInt() ?? state.contrastLevel;
    final noColor = remote['noColorMode'] as bool? ?? state.noColorMode;
    final city = remote['worldClockCity'] as String? ?? state.worldClockCity;
    final offset = (remote['worldClockOffsetMinutes'] as num?)?.toInt() ??
        state.worldClockOffsetMinutes;

    state = state.copyWith(
      colorwayId: colorway,
      polarity: polarity,
      followSun: followSun,
      tintLevel: tint,
      contrastLevel: contrast,
      noColorMode: noColor,
      worldClockCity: city,
      worldClockOffsetMinutes: offset,
      checklist: checklist.isNotEmpty ? checklist : state.checklist,
      notes: notes.isNotEmpty ? notes : state.notes,
    );

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kColorway, colorway);
    await prefs.setString(_kPolarity, polarity);
    await prefs.setBool(_kFollowSun, followSun);
    await prefs.setInt(_kTint, tint);
    await prefs.setInt(_kContrast, contrast);
    await prefs.setBool(_kNoColorMode, noColor);
    await prefs.setBool('anchor_wallpaper_monochrome', noColor);
    await prefs.setString(_kWorldCity, city);
    await prefs.setInt(_kWorldOffset, offset);
  }
}

final smarterPhoneProvider =
    NotifierProvider<SmarterPhoneController, SmarterPhoneState>(
  SmarterPhoneController.new,
);
