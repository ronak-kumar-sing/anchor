import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:notification_listener_service/notification_event.dart';
import 'package:notification_listener_service/notification_listener_service.dart';

import '../../data/local/database.dart';
import '../../data/local/daos/whatsapp_dao.dart';

/// Android-only listener that ingests WhatsApp notifications cleanly
/// (skipping stacked summary banners and media-only stubs) and persists
/// structured messages in the local Drift database.
class WhatsappNotificationService {
  static const int _maxSenderLength = 40;
  static bool _isListening = false;
  static bool _requestingPermission = false;

  /// Check whether notification listener permission is granted.
  static Future<bool> isPermissionGranted() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    return NotificationListenerService.isPermissionGranted();
  }

  /// Request notification listener permission with a re-entrancy guard.
  static Future<bool> requestPermission() async {
    if (kIsWeb || !Platform.isAndroid || _requestingPermission) return false;
    _requestingPermission = true;
    try {
      return await NotificationListenerService.requestPermission();
    } finally {
      _requestingPermission = false;
    }
  }

  /// Start listening to WhatsApp notifications and sync active notifications.
  static Future<void> init(WhatsappDao whatsappDao) async {
    if (kIsWeb || !Platform.isAndroid) return;

    final granted = await NotificationListenerService.isPermissionGranted();
    if (!granted) {
      debugPrint('[WA Notification] Permission not granted');
      return;
    }

    // Always pull any already-posted status bar WhatsApp notifications.
    try {
      final active = await NotificationListenerService.getActiveNotifications();
      for (final event in active) {
        await ingestNotificationEvent(event, whatsappDao);
      }
    } catch (e) {
      debugPrint('[WA Notification] Active poll skipped: $e');
    }

    if (_isListening) return;
    debugPrint('[WA Notification] Starting notification stream listener...');
    _isListening = true;

    NotificationListenerService.notificationsStream.listen(
      (event) async {
        await ingestNotificationEvent(event, whatsappDao);
      },
      onError: (Object e) {
        debugPrint('[WA Notification] Stream error: $e');
      },
    );
  }

  /// Returns true when Android's stacked WhatsApp summary header would otherwise
  /// create a bogus "WhatsApp" chat entry ("5 messages from 2 chats").
  static bool isSummaryNotification(String title, String content) {
    final t = title.trim().toLowerCase();
    final c = content.trim().toLowerCase();
    if (t == 'whatsapp' || t == 'whatsapp business') {
      if (RegExp(r'\b\d+\s+(new\s+)?messages?\b').hasMatch(c) ||
          c.contains('messages from')) {
        return true;
      }
    }
    return false;
  }

  /// Strip stacked notification counts from chat titles like "Study Group (4 messages): Alex".
  static String cleanChatTitle(String rawTitle) {
    var clean = rawTitle.trim();
    clean = clean.replaceAll(
      RegExp(r'\s*\(\d+\s+(?:new\s+)?messages?\)$', caseSensitive: false),
      '',
    );
    return clean.trim();
  }

  /// Validate and persist a single [ServiceNotificationEvent] from WhatsApp.
  static Future<bool> ingestNotificationEvent(
    ServiceNotificationEvent event,
    WhatsappDao whatsappDao,
  ) async {
    if (event.hasRemoved == true || event.onGoing == true) return false;
    final pkg = event.packageName ?? '';
    if (pkg != 'com.whatsapp' && pkg != 'com.whatsapp.w4b') return false;

    final rawTitle = (event.title ?? '').trim();
    final content = (event.content ?? '').trim();
    if (rawTitle.isEmpty || content.isEmpty) return false;
    if (isSummaryNotification(rawTitle, content)) return false;
    if (_isSystemNotification(content) || _isMediaOnlyNotification(content)) {
      return false;
    }

    var chatTitle = cleanChatTitle(rawTitle);
    // Some Android ROMs format group notifications as "Group: Sender" in title.
    String? titleSenderHint;
    final titleColon = chatTitle.indexOf(': ');
    if (titleColon > 0 && !chatTitle.contains('http')) {
      titleSenderHint = chatTitle.substring(titleColon + 2).trim();
      chatTitle = cleanChatTitle(chatTitle.substring(0, titleColon));
    }
    if (chatTitle.isEmpty) return false;

    final extracted = _extractSenderAndText(chatTitle, content);
    final sender =
        (extracted.$1 == chatTitle && titleSenderHint != null && titleSenderHint.isNotEmpty)
            ? titleSenderHint
            : extracted.$1;
    final text = extracted.$2;
    if (text.isEmpty) return false;

    final now = DateTime.now();
    final messageId = _deriveMessageId(chatTitle, sender, text, now);

    // Track newly discovered Android chats automatically so Generate works on first tap,
    // without overwriting manual untrack choices on existing chats.
    final existingGroup = await whatsappDao.getGroupByJid(chatTitle);
    if (existingGroup == null) {
      await whatsappDao.upsertGroup(WhatsappGroupsCompanion(
        jid: Value(chatTitle),
        name: Value(chatTitle),
        isTracked: const Value(true),
        updatedAt: Value(now),
      ));
    } else {
      await whatsappDao.upsertGroup(WhatsappGroupsCompanion(
        jid: Value(chatTitle),
        name: Value(chatTitle),
        isTracked: Value(existingGroup.isTracked),
        lastDigestAt: Value(existingGroup.lastDigestAt),
        participantCount: Value(existingGroup.participantCount),
        updatedAt: Value(now),
      ));
    }

    await whatsappDao.upsertRawMessage(WhatsappRawMessagesCompanion(
      id: Value(messageId),
      groupJid: Value(chatTitle),
      groupName: Value(chatTitle),
      senderName: Value(sender),
      messageText: Value(text),
      timestamp: Value(now),
      isProcessed: const Value(false),
      createdAt: Value(now),
    ));

    debugPrint('[WA Notification] Captured "$chatTitle" <- $sender: $text');
    return true;
  }

  /// Heuristic to detect and skip WhatsApp system toasts.
  static bool _isSystemNotification(String content) {
    final lower = content.toLowerCase();
    return lower.contains('checking for new messages') ||
        lower.contains('whatsapp web is currently active') ||
        lower.contains('new chat') ||
        lower.contains('downloading messages') ||
        lower.contains('backup in progress') ||
        lower.contains('waiting for this message');
  }

  /// Detect media-only notifications that have no meaningful text.
  static bool _isMediaOnlyNotification(String content) {
    final lower = content.toLowerCase().trim();
    const mediaHints = [
      'image',
      'photo',
      'video',
      'voice message',
      'audio',
      'sticker',
      'document',
      'gif',
      'poll',
      'location',
      'contact card',
    ];
    return mediaHints.any((hint) => lower == hint || lower.endsWith(' $hint'));
  }

  static (String sender, String text) _extractSenderAndText(
    String title,
    String content,
  ) {
    final colonIndex = content.indexOf(': ');
    if (colonIndex > 0) {
      final candidate = content.substring(0, colonIndex).trim();
      final body = content.substring(colonIndex + 2).trim();
      if (candidate.length <= _maxSenderLength &&
          !_looksLikeForwardedHeader(candidate)) {
        return (candidate, body);
      }
    }
    return (title, content.trim());
  }

  static bool _looksLikeForwardedHeader(String candidate) {
    final lower = candidate.toLowerCase();
    return lower.startsWith('forwarded') || lower.startsWith('forwarded from');
  }

  static String _deriveMessageId(
    String groupName,
    String sender,
    String text,
    DateTime timestamp,
  ) {
    final input =
        '$groupName\n$sender\n$text\n${timestamp.year}-${timestamp.month}-${timestamp.day}-${timestamp.hour}-${timestamp.minute}';
    return sha1.convert(utf8.encode(input)).toString();
  }
}
