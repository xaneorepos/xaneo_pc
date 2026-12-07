import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel, rootBundle;
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:provider/provider.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:local_notifier/local_notifier.dart';
import 'package:window_manager/window_manager.dart';

import 'package:xaneo/main.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/services/webrtc/call_manager.dart';
import 'package:xaneo/screens/webrtc/active_call_screen.dart';
import 'package:xaneo/models/message_color_presets.dart';
import 'package:xaneo/utils/notification_message_type.dart';
import 'package:xaneo/utils/windows_notification_palette.dart';
import 'package:xaneo/services/xnx_font_loader.dart';
import 'api_service.dart';
import '../l10n/app_localizations.dart';

class NotificationService {
  static const customNotificationsPreference = 'use_custom_notifications';
  static const windowsNotifications = MethodChannel(
    'xaneo/windows_notification',
  );

  static final NotificationService _instance = NotificationService._internal();
  factory NotificationService() => _instance;
  NotificationService._internal();

  bool _initialized = false;
  String? _lastNotifiedChatId;
  String? _lastNotifiedBody;
  String? _lastNotifiedMessageId;
  DateTime? _lastNotifiedTime;

  LocalNotification? _activeCallNotification;
  String? _activeOverlayCallId;
  Future<void> _overlayOperations = Future<void>.value();
  Map<String, dynamic>? _pendingOverlayMessage;
  CallManager? _callManager;
  Future<void> Function()? onMessagePush;
  WebSocket? _pushSocket;

  void attachCallManager(CallManager manager) => _callManager = manager;

  bool sendCallAnswer(String callId) {
    final socket = _pushSocket;
    if (socket == null || socket.readyState != WebSocket.open) return false;
    socket.add(
      jsonEncode({
        'type': 'call_answer',
        'call_id': callId,
        'answer': 'livekit',
      }),
    );
    return true;
  }

  /// Инициализация сервиса уведомлений
  Future<void> init() async {
    if (_initialized) return;
    ApiService().onBeforeLogout = () async => _pushSocket?.close();
    ApiService().onLogout = () => _pushSocket?.close();

    try {
      if (!kIsWeb && Platform.isWindows) {
        await localNotifier.setup(
          appName: 'Xaneo',
          shortcutPolicy: ShortcutPolicy.requireCreate,
        );
      } else {
        await localNotifier.setup(appName: 'Xaneo');
      }
    } catch (e) {
      debugPrint('NotificationService: localNotifier setup error: $e');
    }

    _initialized = true;
    unawaited(_listenToPush());
    debugPrint('NotificationService: Initialized successfully');
  }

  Future<void> _listenToPush() async {
    var retries = 0;
    while (_initialized) {
      try {
        final token = await ApiService().getAccessToken();
        if (token == null || token.isEmpty) {
          await Future.delayed(const Duration(seconds: 5));
          continue;
        }
        final api = Uri.parse(ApiService.baseUrl);
        final uri = api.replace(
          scheme: api.scheme == 'https' ? 'wss' : 'ws',
          path: '/ws/notifications/',
          query: '',
          fragment: '',
        );
        final socket = await WebSocket.connect(
          uri.toString(),
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(const Duration(seconds: 10));
        _pushSocket = socket;
        socket.pingInterval = const Duration(minutes: 3);
        retries = 0;
        final accountWatch = Timer.periodic(const Duration(seconds: 15), (
          _,
        ) async {
          if (await ApiService().getAccessToken() != token) socket.close();
        });
        try {
          await for (final frame in socket) {
            if (frame is String) await _onPushEvent(frame);
          }
        } finally {
          accountWatch.cancel();
        }
      } catch (error) {
        debugPrint('NotificationService: direct socket failed: $error');
      } finally {
        _pushSocket?.close();
        _pushSocket = null;
      }
      retries = (retries + 1).clamp(0, 6);
      await Future.delayed(Duration(seconds: min(60, 1 << retries)));
    }
  }

  Future<void> _onPushEvent(String raw) async {
    final dynamic event;
    try {
      event = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (event is! Map<String, dynamic>) return;
    if (event['type'] == 'call') {
      _callManager?.handlePushIncomingCall(event);
    } else if (event['type'] == 'message') {
      final refresh = onMessagePush;
      if (refresh != null) {
        await refresh();
        return;
      }
      final focused = await windowManager.isFocused();
      if (!focused) {
        final context = navigatorKey.currentContext;
        final labels = context == null ? null : AppLocalizations.of(context);
        final windows = isCustomOverlaySupported();
        await showMessageNotification(
          chatId: event['chat_id']?.toString() ?? '',
          message: event,
          title: windows
              ? labels?.novoeSoobschenie_1d49 ?? 'Новое сообщение'
              : 'Xaneo',
          body: windows
              ? labels?.zashifrovannoeSoobschenie_ca35 ??
                    'Зашифрованное сообщение'
              : 'Новое зашифрованное сообщение',
        );
      }
    }
  }

  static bool isCustomOverlaySupported() => !kIsWeb && Platform.isWindows;

  /// Возвращает выбранный пользователем стиль уведомлений
  /// (`appearance_notification_style`, задаётся в настройках "Внешний вид").
  Future<NotificationStyle> _loadNotificationStyle(
    SharedPreferences prefs,
  ) async {
    return NotificationStyle.values.firstWhere(
      (e) => e.name == prefs.getString('appearance_notification_style'),
      orElse: () => NotificationStyle.standard,
    );
  }

  /// Возвращает аргумент иконки для `notify-send` (Linux) под выбранный
  /// стиль. Для "raven" подставляется логотип приложения вместо системной
  /// иконки — единственная часть нативного уведомления, которую реально
  /// можно стилизовать: local_notifier (Windows/macOS) не даёт задавать
  /// иконку на уровне отдельного уведомления.
  Future<String> _linuxIconForStyle(
    NotificationStyle style, {
    required String fallback,
  }) async {
    if (style != NotificationStyle.raven) return fallback;
    try {
      final data = await rootBundle.load('assets/logo.png');
      final tempDir = await getTemporaryDirectory();
      final file = File(
        p.join(tempDir.path, 'xaneo_raven_notification_icon.png'),
      );
      if (!await file.exists()) {
        await file.writeAsBytes(
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        );
      }
      return file.path;
    } catch (e) {
      debugPrint('NotificationService: failed to prepare raven icon: $e');
      return fallback;
    }
  }

  /// Удаление символов разметки (markdown) из текста уведомления
  static String stripFormatting(String text) {
    if (text.isEmpty) return text;
    String clean = text;
    clean = clean.replaceAllMapped(
      RegExp(r'```[\s\S]*?```'),
      (m) => m.group(0)!.replaceAll('```', ''),
    );
    clean = clean.replaceAllMapped(RegExp(r'`([^`]+)`'), (m) => m.group(1)!);
    clean = clean.replaceAllMapped(
      RegExp(r'\[([^\]]+)\]\([^)]+\)'),
      (m) => m.group(1)!,
    );
    clean = clean.replaceAllMapped(
      RegExp(r'!\[([^\]]*)\]\([^)]+\)'),
      (m) => m.group(1)!,
    );
    clean = clean.replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '');
    clean = clean.replaceAll(RegExp(r'^\s*>\s+', multiLine: true), '');
    clean = clean.replaceAllMapped(
      RegExp(r'(\*{1,3}|_{1,3})(.+?)\1'),
      (m) => m.group(2)!,
    );
    clean = clean.replaceAllMapped(
      RegExp(r'~{1,2}(.+?)~{1,2}'),
      (m) => m.group(1)!,
    );
    clean = clean.replaceAllMapped(
      RegExp(r'\|\|(.+?)\|\|'),
      (m) => m.group(1)!,
    );
    clean = clean.replaceAll(RegExp(r'[\*\_\`\~]'), '');
    return clean.trim();
  }

  /// Показать уведомление о новом сообщении
  Future<void> showMessageNotification({
    required String chatId,
    required String title,
    required String body,
    Map<String, dynamic>? message,
    String? eventType,
    String? avatar,
    String? gradient,
  }) async {
    final cleanTitle = stripFormatting(title);
    final context = navigatorKey.currentContext;
    final labels = context == null ? null : AppLocalizations.of(context);
    final typeLabel = notificationMessageType(
      body,
      message: message,
      eventType: eventType,
      labels: labels,
    );
    final cleanBody =
        typeLabel ??
        (body.trimLeft().startsWith('{') ? body.trim() : stripFormatting(body));
    final messageId = (message?['id'] ?? message?['message_id'])?.toString();

    final now = DateTime.now();
    if (_lastNotifiedChatId == chatId &&
        (messageId != null && _lastNotifiedMessageId != null
            ? messageId == _lastNotifiedMessageId
            : _lastNotifiedBody == body) &&
        _lastNotifiedTime != null &&
        now.difference(_lastNotifiedTime!).inSeconds < 3) {
      debugPrint('🔔 [DEDUPLICATED] Skipping duplicate notification');
      return;
    }
    _lastNotifiedChatId = chatId;
    _lastNotifiedBody = body;
    _lastNotifiedMessageId = messageId;
    _lastNotifiedTime = now;

    final prefs = await SharedPreferences.getInstance();
    // По умолчанию кастомный оверлей включен, если он поддерживается
    final useCustomNotifications =
        isCustomOverlaySupported() &&
        (prefs.getBool(customNotificationsPreference) ?? true);
    final notificationStyle = await _loadNotificationStyle(prefs);

    if (useCustomNotifications) {
      try {
        await _showCustomOverlay(
          chatId: chatId,
          title: cleanTitle,
          body: typeLabel == null
              ? cleanBody
              : windowsNotificationTypeLabel(typeLabel),
        );
        return;
      } catch (e) {
        debugPrint(
          'NotificationService: Failed to show custom overlay, falling back to native: $e',
        );
      }
    }

    // Если кастомный оверлей выключен, не поддерживается или упал, используем нативное уведомление ОС
    await _showNativeNotification(
      chatId: chatId,
      title: cleanTitle,
      body: cleanBody,
      style: notificationStyle,
    );
  }

  /// Показать уведомление о входящем звонке с кнопками
  Future<void> showCallNotification({
    required String callId,
    required String callerName,
    required String callType,
    String? avatar,
    String? gradient,
  }) async {
    final prefs = await SharedPreferences.getInstance();
    final useCustomNotifications =
        isCustomOverlaySupported() &&
        (prefs.getBool(customNotificationsPreference) ?? true);
    final notificationStyle = await _loadNotificationStyle(prefs);

    if (useCustomNotifications) {
      try {
        await _showCustomCallOverlay(
          callId: callId,
          callerName: callerName,
          callType: callType,
        );
        return;
      } catch (e) {
        debugPrint(
          'NotificationService: Failed to show custom call overlay, falling back to native: $e',
        );
      }
    }

    await _showNativeCallNotification(
      callId: callId,
      callerName: callerName,
      callType: callType,
      style: notificationStyle,
    );
  }

  /// Закрыть / скрыть активное уведомление звонка
  Future<void> dismissCallNotification() async {
    final native = _activeCallNotification;
    final overlayCallId = _activeOverlayCallId;
    _activeCallNotification = null;
    _activeOverlayCallId = null;
    if (native != null) {
      try {
        await native.close();
      } catch (e) {
        debugPrint(
          'NotificationService: error closing native notification: $e',
        );
      }
    }

    if (overlayCallId == null) return;
    try {
      await _runOverlayOperation(() async {
        await windowsNotifications.invokeMethod<void>('dismiss_call', {
          'call_id': overlayCallId,
        });
        final pending = _pendingOverlayMessage;
        if (pending != null && _activeOverlayCallId == null) {
          _pendingOverlayMessage = null;
          await _presentOverlay(pending);
        }
      });
    } catch (error) {
      debugPrint('NotificationService: error dismissing custom call: $error');
    }
  }

  /// Отображение системного нативного баннера сообщения
  Future<void> _showNativeNotification({
    required String chatId,
    required String title,
    required String body,
    NotificationStyle style = NotificationStyle.standard,
  }) async {
    final context = navigatorKey.currentContext;
    final l10n = context != null ? AppLocalizations.of(context) : null;
    final openText = l10n?.openChat ?? 'Открыть чат';
    final readText = l10n?.markAsRead ?? 'Прочитано';

    if (!kIsWeb && Platform.isLinux) {
      try {
        final icon = await _linuxIconForStyle(
          style,
          fallback: 'dialog-information',
        );
        final res = await Process.run('notify-send', [
          '--action=open=$openText',
          '--action=read=$readText',
          '-a',
          'Xaneo',
          '-i',
          icon,
          title,
          body,
        ]);

        final clickedAction = res.stdout.toString().trim();
        debugPrint(
          'NotificationService: Linux notify-send clicked action: "$clickedAction"',
        );

        if (clickedAction == 'open') {
          await windowManager.show();
          await windowManager.focus();
        } else if (clickedAction == 'read') {
          try {
            await ApiService().markMessagesAsRead(chatId);
          } catch (e) {
            debugPrint('Mark as read error: $e');
          }
        }
        return;
      } catch (e) {
        debugPrint('NotificationService: notify-send failed: $e');
      }
    }

    try {
      final notification = LocalNotification(
        title: title,
        body: body,
        actions: [
          LocalNotificationAction(text: openText),
          LocalNotificationAction(text: readText),
        ],
      );

      notification.onClick = () {
        debugPrint('Notification clicked: open chat');
        windowManager.show();
        windowManager.focus();
      };

      notification.onClickAction = (actionIndex) async {
        if (actionIndex == 0) {
          // Открыть чат
          debugPrint('Button clicked: open chat');
          await windowManager.show();
          await windowManager.focus();
        } else if (actionIndex == 1) {
          // Отметить как прочитанное
          debugPrint('Button clicked: mark as read');
          try {
            final res = await ApiService().markMessagesAsRead(chatId);
            debugPrint('Mark as read result: ${res.success}');
          } catch (e) {
            debugPrint('Mark as read error: $e');
          }
        }
      };

      await notification.show();
    } catch (e) {
      debugPrint('NotificationService: Error showing local_notification: $e');
    }
  }

  /// Отображение системного нативного баннера звонка с кнопками
  Future<void> _showNativeCallNotification({
    required String callId,
    required String callerName,
    required String callType,
    NotificationStyle style = NotificationStyle.standard,
  }) async {
    await dismissCallNotification();

    final context = navigatorKey.currentContext;
    final l10n = context != null ? AppLocalizations.of(context) : null;
    final typeText = callType == 'video'
        ? (l10n?.videozvonok_dd18 ?? 'видеозвонок')
        : (l10n?.golosovoyZvonok_5410 ?? 'аудиозвонок');
    final acceptText = l10n?.otvetit_e568 ?? 'Ответить';
    final declineText = l10n?.otklonit_8b0d ?? 'Отклонить';
    final titleText = l10n?.vhodyaschiyVyzov_905e ?? 'Входящий вызов';
    final bodyText = '$callerName ($typeText)';

    if (!kIsWeb && Platform.isLinux) {
      try {
        final icon = await _linuxIconForStyle(style, fallback: 'call-start');
        final res = await Process.run('notify-send', [
          '--action=accept=$acceptText',
          '--action=decline=$declineText',
          '-a',
          'Xaneo',
          '-u',
          'critical',
          '-i',
          icon,
          titleText,
          bodyText,
        ]);

        final clickedAction = res.stdout.toString().trim();
        debugPrint(
          'NotificationService: Linux call notify-send action: "$clickedAction"',
        );

        final ctx = navigatorKey.currentContext;
        if (ctx != null) {
          final callManager = ctx.read<CallManager>();
          if (clickedAction == 'accept') {
            await callManager.acceptIncomingCall();
            Navigator.of(ctx).push(
              MaterialPageRoute(builder: (context) => const ActiveCallScreen()),
            );
            await windowManager.show();
            await windowManager.focus();
          } else if (clickedAction == 'decline') {
            callManager.rejectIncomingCall();
          }
        }
        return;
      } catch (e) {
        debugPrint('NotificationService: notify-send for call failed: $e');
      }
    }

    try {
      final notification = LocalNotification(
        title: titleText,
        body: bodyText,
        actions: [
          LocalNotificationAction(text: acceptText),
          LocalNotificationAction(text: declineText),
        ],
      );

      notification.onClick = () async {
        await windowManager.show();
        await windowManager.focus();
      };

      notification.onClickAction = (actionIndex) async {
        final context = navigatorKey.currentContext;
        if (context != null) {
          final callManager = context.read<CallManager>();
          if (actionIndex == 0) {
            // Ответить
            await callManager.acceptIncomingCall();
            Navigator.of(context).push(
              MaterialPageRoute(builder: (context) => const ActiveCallScreen()),
            );
            await windowManager.show();
            await windowManager.focus();
          } else {
            // Отклонить
            callManager.rejectIncomingCall();
          }
        }
        await dismissCallNotification();
      };

      _activeCallNotification = notification;
      await notification.show();
    } catch (e) {
      debugPrint('NotificationService: Error showing call notification: $e');
    }
  }

  Future<T> _runOverlayOperation<T>(Future<T> Function() operation) {
    final result = _overlayOperations.then((_) => operation());
    _overlayOperations = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<void> _showCustomOverlay({
    required String chatId,
    required String title,
    required String body,
  }) => _runOverlayOperation(() async {
    final message = {
      'type': 'notification',
      'chat_id': chatId,
      'title': title,
      'body': body,
    };
    if (_activeOverlayCallId != null) {
      _pendingOverlayMessage = message;
      return;
    }
    _pendingOverlayMessage = null;
    await _presentOverlay(message);
  });

  Future<void> _showCustomCallOverlay({
    required String callId,
    required String callerName,
    required String callType,
  }) async {
    await dismissCallNotification();
    final manager = _callManager;
    if (manager != null &&
        (manager.state != CallState.incoming ||
            manager.activeCallId != callId)) {
      return;
    }
    _activeOverlayCallId = callId;
    try {
      await _runOverlayOperation(() async {
        if (_activeOverlayCallId != callId) return;
        await _presentOverlay({
          'type': 'call_incoming',
          'call_id': callId,
          'call_type': callType,
          'body': callerName,
        }, callId: callId);
      });
    } catch (_) {
      if (_activeOverlayCallId != callId) return;
      _activeOverlayCallId = null;
      rethrow;
    }
  }

  Future<void> _presentOverlay(
    Map<String, dynamic> payload, {
    String? callId,
  }) async {
    if (callId != null && _activeOverlayCallId != callId) return;
    final context = navigatorKey.currentContext;
    final labels = context == null ? null : AppLocalizations.of(context);
    final theme = context?.read<ThemeProvider?>();
    final family = theme?.fontFamily ?? 'Inter';
    final imported = XnxFontLoader.filesFor(family);
    const bundledFonts = {
      'Inter': ['Inter-Regular.ttf', 'Inter-Medium.ttf', 'Inter-Bold.ttf'],
      'Onest': ['Onest.ttf'],
      'Geist': ['Geist.ttf'],
    };
    final fontPaths = imported.isNotEmpty
        ? imported
        : [
            for (final name in bundledFonts[family] ?? const <String>[])
              'data/flutter_assets/assets/fonts/$name',
          ];
    final isCall = payload['type'] == 'call_incoming';
    final shown = await windowsNotifications.invokeMethod<bool>('show', {
      ...payload,
      'font_family': imported.isEmpty ? family : theme?.xnxTheme?.fontFamily,
      'font_paths': fontPaths,
      'icons': {
        'reply': FontAwesomeIcons.reply.codePoint,
        'open': FontAwesomeIcons.arrowUpRightFromSquare.codePoint,
        'close': FontAwesomeIcons.xmark.codePoint,
        'accept': FontAwesomeIcons.phone.codePoint,
        'decline': FontAwesomeIcons.phoneSlash.codePoint,
        'send': FontAwesomeIcons.solidPaperPlane.codePoint,
        'sending': FontAwesomeIcons.spinner.codePoint,
      },
      'palette': windowsNotificationPalette(
        dark: theme?.isDarkMode ?? true,
        theme: theme?.xnxTheme,
      ),
      if (isCall) ...{
        'title': payload['body'],
        'body': payload['call_type'] == 'video'
            ? labels?.vhodyaschiyVideozvonok_14d4 ?? 'Входящий видеозвонок'
            : labels?.vhodyaschiyVyzov_d2f3 ?? 'Входящий звонок',
      },
      'reply': labels?.otvetit_e568 ?? 'Ответить',
      'open': labels?.openChat ?? 'Открыть чат',
      'send': labels?.otpravit_6da0 ?? 'Отправить',
      'cancel': labels?.otmena_987b ?? 'Отмена',
      'send_error':
          labels?.neUdalosVypolnitDeystvie_3cfd ?? 'Не удалось отправить',
      'reply_hint': labels?.vashOtvet_40c2 ?? 'Ваш ответ',
      'accept': labels?.prinyat_5dc5 ?? 'Принять',
      'decline': labels?.otklonit_8b0d ?? 'Отклонить',
    });
    if (shown != true)
      throw StateError('Windows notification could not be shown');
  }
}
