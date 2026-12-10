import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:notification_listener_service/notification_event.dart';
import 'package:notification_listener_service/notification_listener_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/local/daos/whatsapp_dao.dart';
import '../../modules/whatsapp_digest/whatsapp_notification_service.dart';
import '../../providers/database_provider.dart';
import '../../providers/whatsapp_bridge_provider.dart';
import 'usage_stats_service.dart';

/// Convert any [DateTime] into Indian Standard Time (IST, UTC+05:30).
DateTime toIndiaTime(DateTime dt) =>
    dt.toUtc().add(const Duration(hours: 5, minutes: 30));

/// Format a [DateTime] in concise 12h IST format, e.g. `10:25p IST`.
String formatIndiaTime12h(DateTime dt, {bool includeSuffix = true}) {
  final ist = toIndiaTime(dt);
  final h12 = ist.hour % 12 == 0 ? 12 : ist.hour % 12;
  final amPm = ist.hour < 12 ? 'a' : 'p';
  final min = ist.minute.toString().padLeft(2, '0');
  return includeSuffix ? '$h12:$min$amPm IST' : '$h12:$min$amPm';
}

/// Captured live Android notification shown in SmarterPhone & Notification views.
@immutable
class CapturedNotificationItem {
  final String id;
  final String packageName;
  final String appLabel;
  final String title;
  final String content;
  final int timestampMs;
  final bool isWhatsapp;
  final bool canReply;
  final int? systemNotificationId;

  const CapturedNotificationItem({
    required this.id,
    required this.packageName,
    required this.appLabel,
    required this.title,
    required this.content,
    required this.timestampMs,
    this.isWhatsapp = false,
    this.canReply = false,
    this.systemNotificationId,
  });

  DateTime get timestamp => DateTime.fromMillisecondsSinceEpoch(timestampMs);

  Map<String, dynamic> toJson() => {
        'id': id,
        'packageName': packageName,
        'appLabel': appLabel,
        'title': title,
        'content': content,
        'timestampMs': timestampMs,
        'isWhatsapp': isWhatsapp,
        'canReply': canReply,
        'systemNotificationId': systemNotificationId,
      };

  factory CapturedNotificationItem.fromJson(Map<String, dynamic> json) =>
      CapturedNotificationItem(
        id: json['id'] as String? ?? '',
        packageName: json['packageName'] as String? ?? '',
        appLabel: json['appLabel'] as String? ?? 'App',
        title: json['title'] as String? ?? '',
        content: json['content'] as String? ?? '',
        timestampMs: json['timestampMs'] as int? ?? 0,
        isWhatsapp: json['isWhatsapp'] as bool? ?? false,
        canReply: json['canReply'] as bool? ?? false,
        systemNotificationId: json['systemNotificationId'] as int?,
      );
}

@immutable
class NotificationFeedState {
  final bool permissionGranted;
  final List<CapturedNotificationItem> items;
  final int unreadCount;

  const NotificationFeedState({
    this.permissionGranted = false,
    this.items = const [],
    this.unreadCount = 0,
  });

  int get whatsappCount => items.where((n) => n.isWhatsapp).length;

  NotificationFeedState copyWith({
    bool? permissionGranted,
    List<CapturedNotificationItem>? items,
    int? unreadCount,
  }) {
    return NotificationFeedState(
      permissionGranted: permissionGranted ?? this.permissionGranted,
      items: items ?? this.items,
      unreadCount: unreadCount ?? this.unreadCount,
    );
  }
}

/// Unified Android notification & WhatsApp live feed service.
class NotificationFeedController extends Notifier<NotificationFeedState> {
  static const _kStoredNotifs = 'sp_recent_notifications';
  static const _kUnread = 'sp_unread_notifications';
  static StreamSubscription<ServiceNotificationEvent>? _sub;
  final Map<String, ServiceNotificationEvent> _replyableEvents = {};

  @override
  NotificationFeedState build() {
    ref.onDispose(() {
      _sub?.cancel();
      _sub = null;
    });
    _init();
    return const NotificationFeedState();
  }

  Future<void> _init() async {
    await _loadPersisted();
    await ensureListening();
  }

  Future<void> _loadPersisted() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kStoredNotifs);
    final unread = prefs.getInt(_kUnread) ?? 0;
    List<CapturedNotificationItem> items = const [];
    if (raw != null) {
      try {
        items = (jsonDecode(raw) as List<dynamic>)
            .map((e) =>
                CapturedNotificationItem.fromJson(e as Map<String, dynamic>))
            .where((n) => n.title.isNotEmpty || n.content.isNotEmpty)
            .toList();
      } catch (_) {}
    }
    state = state.copyWith(items: items, unreadCount: unread);
  }

  /// Check permission, attach single notification stream, and ingest active status-bar alerts.
  Future<void> ensureListening() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final granted = await WhatsappNotificationService.isPermissionGranted();
    state = state.copyWith(permissionGranted: granted);
    if (!granted) return;

    final whatsappDao = ref.read(whatsappDaoProvider);

    _sub ??= NotificationListenerService.notificationsStream.listen(
      (event) async {
        await _handleEvent(event, whatsappDao);
      },
      onError: (Object e) {
        debugPrint('[NotifFeed] Stream error: $e');
      },
    );

    await syncActiveNotifications();
  }

  /// Read currently active notifications so alerts posted before startup are not missed.
  Future<void> syncActiveNotifications() async {
    if (kIsWeb || !Platform.isAndroid) return;
    final granted = await WhatsappNotificationService.isPermissionGranted();
    state = state.copyWith(permissionGranted: granted);
    if (!granted) return;

    try {
      final active = await NotificationListenerService.getActiveNotifications();
      final whatsappDao = ref.read(whatsappDaoProvider);
      for (final event in active) {
        await _handleEvent(event, whatsappDao, countUnread: false);
      }
    } catch (e) {
      debugPrint('[NotifFeed] Active notification poll skipped: $e');
    }
  }

  Future<void> _handleEvent(
    ServiceNotificationEvent event,
    WhatsappDao whatsappDao, {
    bool countUnread = true,
  }) async {
    if (event.hasRemoved == true || event.onGoing == true) return;
    final pkg = event.packageName ?? '';
    final title = (event.title ?? '').trim();
    final content = (event.content ?? '').trim();
    if (pkg.isEmpty || (title.isEmpty && content.isEmpty)) return;
    if (pkg == 'com.example.anchor' || pkg == 'android') return;

    final isWa = pkg == 'com.whatsapp' || pkg == 'com.whatsapp.w4b';
    if (isWa) {
      final ingested =
          await WhatsappNotificationService.ingestNotificationEvent(
        event,
        whatsappDao,
      );
      if (ingested) {
        ref.invalidate(allLocalGroupsProvider);
        ref.invalidate(trackedGroupsProvider);
        ref.invalidate(unprocessedMessageCountsProvider);
      }
      if (WhatsappNotificationService.isSummaryNotification(title, content)) {
        return;
      }
    }

    final key = '${pkg}_${title}_$content'.hashCode.toString();
    if (event.canReply == true && event.id != null) {
      _replyableEvents[key] = event;
    }

    final label = pkg == 'com.whatsapp.w4b'
        ? 'WA Business'
        : getAppDisplayName(pkg);

    final item = CapturedNotificationItem(
      id: key,
      packageName: pkg,
      appLabel: label,
      title: title,
      content: content,
      timestampMs: DateTime.now().millisecondsSinceEpoch,
      isWhatsapp: isWa,
      canReply: event.canReply ?? false,
      systemNotificationId: event.id,
    );

    final updated = List<CapturedNotificationItem>.from(state.items)
      ..removeWhere((existing) => existing.id == item.id);
    updated.insert(0, item);
    if (updated.length > 35) {
      updated.removeRange(35, updated.length);
    }

    final nextUnread = countUnread
        ? (state.unreadCount + 1).clamp(0, 99)
        : state.unreadCount;

    state = state.copyWith(items: updated, unreadCount: nextUnread);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _kStoredNotifs,
      jsonEncode(updated.take(25).map((e) => e.toJson()).toList()),
    );
    await prefs.setInt(_kUnread, nextUnread);
  }

  /// Reply directly inline to an active replyable notification (e.g., WhatsApp) when supported.
  Future<bool> sendQuickReply(String itemId, String message) async {
    final event = _replyableEvents[itemId];
    if (event == null || event.canReply != true) return false;
    try {
      return await event.sendReply(message);
    } catch (e) {
      debugPrint('[NotifFeed] quick reply failed: $e');
      return false;
    }
  }

  Future<void> markAllRead() async {
    state = state.copyWith(unreadCount: 0);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kUnread, 0);
  }

  Future<void> clearAll() async {
    state = state.copyWith(items: const [], unreadCount: 0);
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kStoredNotifs);
    await prefs.setInt(_kUnread, 0);
  }
}

final notificationFeedProvider =
    NotifierProvider<NotificationFeedController, NotificationFeedState>(
  NotificationFeedController.new,
);
