import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'account_service.dart';
import 'logger_service.dart';
import 'secure_session_storage.dart';
import '../utils/qr_request_helper.dart';
import '../utils/ssl_helper.dart';
import '../utils/xb_attachment_limit.dart';

/// API сервис для Xaneo PC с поддержкой автоматического сохранения сессионных кук (через Dio)
class ApiService {
  // Базовый URL сервера (настраивается через --dart-define=API_BASE_URL=...)
  static String _baseUrl = const String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://xaneo.ru/api/v1',
  );

  // User-Agent для идентификации приложения
  static const String _userAgent = 'XaneoPC/1.0 xaneo-app';

  // Future для предотвращения одновременных запросов на обновление токена
  Future<ApiResponse>? _refreshFuture;
  int? _refreshFutureGeneration;
  int _sessionGeneration = 0;
  static const sessionCacheEpochKey = 'xaneoSessionCacheEpoch';
  bool _sessionCommitInProgress = false;
  bool _sessionExpiryInProgress = false;
  final SecureSessionStorage _secureStorage = SecureSessionStorage();

  Future<void> Function()? onSessionExpired;
  Future<void> Function()? onBeforeLogout;
  void Function()? onLogout;

  // Throttling protection
  DateTime? _throttledUntil;

  /// Проверка, активен ли рейтлимит от сервера
  bool get isThrottled =>
      _throttledUntil != null && DateTime.now().isBefore(_throttledUntil!);

  /// Время окончания рейтлимита
  DateTime? get throttledUntil => _throttledUntil;

  /// Сброс локального статуса троттлинга
  void clearThrottle() {
    _throttledUntil = null;
  }

  Future<void> beginSessionCommit() async {
    _sessionCommitInProgress = true;
    final inFlightRefresh = _refreshFuture;
    invalidateSessionGeneration();
    if (inFlightRefresh != null) {
      try {
        await inFlightRefresh;
      } catch (_) {
        // The new session commit still owns the next state even when the old
        // refresh failed unexpectedly.
      }
    }
  }

  void endSessionCommit() {
    _sessionCommitInProgress = false;
  }

  void invalidateSessionGeneration() {
    _sessionGeneration++;
    _dio.options.extra[sessionCacheEpochKey] = _sessionGeneration;
    _refreshFuture = null;
    _refreshFutureGeneration = null;
  }

  // Singleton
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;

  // Dio instance
  late final Dio _dio;

  // CookieJar instance
  final CookieJar _cookieJar = CookieJar();
  String? _qrCsrfToken;

  // Геттер для базового URL
  static String get baseUrl => _baseUrl;

  static bool get isLocalBuild {
    final host = Uri.tryParse(_baseUrl)?.host.toLowerCase() ?? '';
    if (host == 'localhost' ||
        host.endsWith('.local') ||
        host == '::1' ||
        host.startsWith('127.') ||
        host.startsWith('10.') ||
        host.startsWith('192.168.') ||
        host.startsWith('169.254.') ||
        (host.contains(':') &&
            (host.startsWith('fc') ||
                host.startsWith('fd') ||
                host.startsWith('fe80:')))) {
      return true;
    }
    final parts = host.split('.');
    if (parts.length == 4 && parts.first == '172') {
      final second = int.tryParse(parts[1]);
      return second != null && second >= 16 && second <= 31;
    }
    return false;
  }

  static String get appDisplayName => isLocalBuild ? 'Xaneo Beta' : 'Xaneo';

  /// Публичный доступ к Dio для использования в виджетах
  Dio get dio => _dio;

  /// Установить базовый URL (для настройки)
  static void setBaseUrl(String url) {
    _baseUrl = url.replaceAll(RegExp(r'/$'), '');
    _instance._dio.options.baseUrl = _baseUrl;
  }

  /// Получить WebSocket URL для чата
  static String getWebSocketUrl(String chatId) {
    final uri = Uri.parse(_baseUrl);
    final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final host = uri.host;
    final port = uri.hasPort ? ':${uri.port}' : '';

    return '$scheme://$host$port/ws/chat/$chatId/';
  }

  static String getQrLoginWebSocketUrl() {
    final uri = Uri.parse(_baseUrl);
    final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host}$port/ws/qr-login/';
  }

  static String getSessionEventsWebSocketUrl() {
    final uri = Uri.parse(_baseUrl);
    final scheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host}$port/ws/session/';
  }

  ApiService._internal() {
    _dio = Dio(
      BaseOptions(
        baseUrl: _baseUrl,
        connectTimeout: const Duration(seconds: 15),
        receiveTimeout: const Duration(seconds: 15),
        validateStatus: (status) => status != null && status < 600,
      ),
    );

    _dio.interceptors.add(CookieManager(_cookieJar));

    // Автоматическое добавление авторизации и обновление токенов при получении 401
    _dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final path = options.path;
          // Если сервер установил рейтлимит 429, блокируем фоновые запросы локально
          if (isThrottled) {
            final isBackgroundPoll =
                path.contains('/auth/device-login/pending/') ||
                path.contains('/chats/') ||
                path.contains('/system/info/');
            if (isBackgroundPoll) {
              return handler.resolve(
                Response(
                  requestOptions: options,
                  statusCode: 429,
                  data: {
                    'detail':
                        'Request was throttled locally. Expected available until $_throttledUntil',
                  },
                ),
              );
            }
          }

          final isInteractiveAuthRequest =
              path.contains('/auth/mobile-login/') ||
              path.contains('/auth/send-tfa-code/') ||
              path.contains('/auth/verify-tfa-code/') ||
              path.contains('/auth/quick-login/') ||
              path.contains('/auth/device-grant/revoke/');
          final isAuthFlowRequest = path.contains('/auth/');
          if (!options.headers.containsKey('Authorization') &&
              !isInteractiveAuthRequest &&
              !path.contains('/auth/token/refresh/') &&
              !path.contains('/auth/login/') &&
              !path.contains('/auth/register/')) {
            final token = await getAccessToken();
            if (token != null && token.isNotEmpty) {
              options.headers['Authorization'] = 'Bearer $token';
            }
          }
          if (isAuthFlowRequest &&
              !path.contains('/auth/qr-status/') &&
              !path.contains('/auth/device-login/')) {
            Logger.info(
              'AuthTrace',
              'auth request interactive=$isInteractiveAuthRequest '
                  'jwtAttached=${options.headers['Authorization'] != null}',
            );
          }
          return handler.next(options);
        },
        onResponse: (response, handler) async {
          if (response.statusCode == 401) {
            final path = response.requestOptions.path;
            final isInteractiveAuthRequest =
                path.contains('/auth/mobile-login/') ||
                path.contains('/auth/send-tfa-code/') ||
                path.contains('/auth/verify-tfa-code/') ||
                path.contains('/auth/quick-login/') ||
                path.contains('/auth/device-grant/revoke/');
            // Избегаем бесконечных циклов на эндпоинтах авторизации и обновления токена
            if (isInteractiveAuthRequest ||
                path.contains('/auth/token/refresh/') ||
                path.contains('/auth/login/') ||
                path.contains('/auth/token/')) {
              return handler.next(response);
            }

            // Если запрос уже был ретраем — не повторяем, чтобы не зациклиться
            if (response.requestOptions.extra['_retried'] == true) {
              return handler.next(response);
            }

            final authHeader =
                response.requestOptions.headers['Authorization'] as String?;
            if (authHeader != null && authHeader.startsWith('Bearer ')) {
              final requestToken = authHeader.substring(7);
              final currentToken = await getAccessToken();

              if (currentToken != null && requestToken != currentToken) {
                // Токен запроса отличается от текущего — просто повторяем с новым токеном
                final options = response.requestOptions;
                options.headers['Authorization'] = 'Bearer $currentToken';
                options.extra['_retried'] = true;
                try {
                  final retryResponse = await _dio.fetch(options);
                  return handler.resolve(retryResponse);
                } catch (e) {
                  Logger.warning(
                    'ApiService',
                    'Error retrying with refreshed token: $e',
                  );
                }
                return handler.next(response);
              }
            }

            // Рефреш токена
            final refreshRes = await refreshToken();
            if (!refreshRes.success) {
              if (refreshRes.statusCode == 400 ||
                  refreshRes.statusCode == 401 ||
                  refreshRes.statusCode == 403) {
                await _notifySessionExpired();
              }
              // Рефреш упал (429, сеть и т.д.) — прекращаем, не повторяем запрос
              Logger.warning(
                'ApiService',
                'Token refresh failed, aborting retry: ${refreshRes.error}',
              );
              return handler.next(response);
            }

            final newToken = await getAccessToken();
            if (newToken != null) {
              final options = response.requestOptions;
              options.headers['Authorization'] = 'Bearer $newToken';
              options.extra['_retried'] = true;
              try {
                final retryResponse = await _dio.fetch(options);
                return handler.resolve(retryResponse);
              } catch (e) {
                Logger.warning(
                  'ApiService',
                  'Error retrying request after token refresh: $e',
                );
              }
            }
          }
          return handler.next(response);
        },
      ),
    );

    // Настройка Dio для проверки SSL с доверенными доверенными доменами
    _dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient();
        client.findProxy = findProxyForConfiguredBackend;
        client.badCertificateCallback = validateSslCertificate;
        return client;
      },
    );
  }

  /// Получить Options с базовыми заголовками
  Options _getOptions({
    String? contentType,
    Map<String, dynamic>? extraHeaders,
  }) {
    final headers = <String, dynamic>{
      'User-Agent': _userAgent,
      'Accept': 'application/json',
      ...?extraHeaders,
    };
    if (contentType != null) {
      headers['Content-Type'] = contentType;
    }
    return Options(headers: headers);
  }

  /// Получить Options с авторизацией
  Future<Options> _getAuthOptions() async {
    final token = await getAccessToken();
    final extraHeaders = <String, dynamic>{};
    if (token != null) {
      extraHeaders['Authorization'] = 'Bearer $token';
    }
    return _getOptions(
      contentType: 'application/json',
      extraHeaders: extraHeaders,
    );
  }

  // ==================== АВТОРИЗАЦИЯ ====================

  /// Создает сессию QR кода с передачей публичного ключа клиента
  Future<String?> _ensureQrCsrfToken() async {
    final apiUri = Uri.parse(_baseUrl);
    final origin = '${apiUri.scheme}://${apiUri.authority}';
    final rootUri = Uri.parse('$origin/');

    // The session-expiry flow clears the cookie jar. Never reuse a cached
    // CSRF header unless the matching cookie still exists.
    final existingCookies = await _cookieJar.loadForRequest(rootUri);
    for (final cookie in existingCookies) {
      if (cookie.name == 'csrftoken' && cookie.value == _qrCsrfToken) {
        return _qrCsrfToken;
      }
    }

    _qrCsrfToken = null;
    await _dio.get(
      '$origin/qr-login/',
      options: Options(headers: {'User-Agent': _userAgent}),
    );
    final cookies = await _cookieJar.loadForRequest(rootUri);
    for (final cookie in cookies) {
      if (cookie.name == 'csrftoken') {
        _qrCsrfToken = cookie.value;
        return _qrCsrfToken;
      }
    }
    return null;
  }

  Options _qrPostOptions(String csrfToken) => Options(
    headers: buildQrRequestHeaders(
      baseUrl: _baseUrl,
      csrfToken: csrfToken,
      userAgent: _userAgent,
    ),
  );

  Future<ApiResponse> createQrSession(String webPub) async {
    try {
      final csrfToken = await _ensureQrCsrfToken();
      if (csrfToken == null) {
        return ApiResponse(success: false, error: 'CSRF bootstrap failed');
      }
      final response = await _dio.post(
        '$_baseUrl/auth/qr-code/',
        data: {'web_pub': webPub, 'client_type': 'pc'},
        options: _qrPostOptions(csrfToken),
      );
      if (response.statusCode == 200) {
        Logger.info('AuthTrace', 'createQrSession response status=200');
        return ApiResponse(success: true, data: response.data);
      }
      Logger.warning(
        'AuthTrace',
        'createQrSession response status=${response.statusCode}',
      );
      return ApiResponse(
        success: false,
        error: 'Error: ${response.statusCode}',
        statusCode: response.statusCode,
      );
    } catch (e) {
      Logger.error('ApiService', 'createQrSession error: $e');
      return ApiResponse(success: false, error: e.toString());
    }
  }

  /// Получает статус QR кода по токену сессии
  Future<ApiResponse> getQrStatus(String token, String pollSecret) async {
    try {
      final csrfToken = await _ensureQrCsrfToken();
      if (csrfToken == null) {
        return ApiResponse(success: false, error: 'CSRF bootstrap failed');
      }
      final response = await _dio.post(
        '$_baseUrl/auth/qr-status/',
        data: {'token': token, 'poll_secret': pollSecret},
        options: _qrPostOptions(csrfToken),
      );
      if (response.statusCode == 200) {
        return ApiResponse(success: true, data: response.data);
      }
      return ApiResponse(
        success: false,
        error: 'Error: ${response.statusCode}',
        statusCode: response.statusCode,
      );
    } catch (e) {
      Logger.error('ApiService', 'getQrStatus error: $e');
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<void> cancelQrSession(String token, String pollSecret) async {
    try {
      final csrfToken = await _ensureQrCsrfToken();
      if (csrfToken == null) return;
      await _dio.post(
        '$_baseUrl/auth/qr-cancel/',
        data: {'token': token, 'poll_secret': pollSecret},
        options: _qrPostOptions(csrfToken),
      );
    } catch (e) {
      Logger.warning('ApiService', 'cancelQrSession error: $e');
    }
  }

  Future<ApiResponse> requestNotificationLogin({
    required String identifier,
    required String recipientPublicKey,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/notification-login/request/',
        data: {
          'identifier': identifier,
          'client_type': 'pc',
          'recipient_public_key': recipientPublicKey,
          'device_name': Platform.localHostname,
        },
        options: _getOptions(contentType: 'application/json'),
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> verifyNotificationLogin({
    required String challengeId,
    required String pollSecret,
    required String code,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/notification-login/verify/',
        data: {
          'challenge_id': challengeId,
          'poll_secret': pollSecret,
          'code': code,
        },
        options: _getOptions(contentType: 'application/json'),
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> getNotificationLoginStatus(
    String challengeId,
    String pollSecret,
  ) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/device-login/status/',
        data: {'challenge_id': challengeId, 'poll_secret': pollSecret},
        options: _getOptions(contentType: 'application/json'),
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> verifyNotificationLoginPassword({
    required String challengeId,
    required String pollSecret,
    required String password,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/notification-login/password/',
        data: {
          'challenge_id': challengeId,
          'poll_secret': pollSecret,
          'password': password,
        },
        options: _getOptions(contentType: 'application/json'),
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> getNotificationLoginPasswordHint({
    required String challengeId,
    required String pollSecret,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/notification-login/password-hint/',
        data: {'challenge_id': challengeId, 'poll_secret': pollSecret},
        options: _getOptions(contentType: 'application/json'),
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<void> cancelNotificationLogin(
    String challengeId,
    String pollSecret,
  ) async {
    try {
      await _dio.post(
        '$_baseUrl/auth/device-login/cancel/',
        data: {'challenge_id': challengeId, 'poll_secret': pollSecret},
        options: _getOptions(contentType: 'application/json'),
      );
    } catch (_) {}
  }

  Future<ApiResponse> getPendingDeviceLogins() async {
    try {
      final response = await _dio.get(
        '$_baseUrl/auth/device-login/pending/',
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  Future<ApiResponse> decideDeviceLogin({
    required String challengeId,
    required bool confirmed,
    Map<String, dynamic>? transferPayload,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/device-login/decision/',
        data: {
          'challenge_id': challengeId,
          'confirmed': confirmed,
          if (transferPayload != null) 'transfer_payload': transferPayload,
          if (confirmed && transferPayload == null) 'no_keys': true,
        },
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: e.toString());
    }
  }

  /// Проверяет логин и пароль и сообщает, требуется ли 2FA.
  Future<ApiResponse> mobileLogin(String username, String password) async {
    try {
      Logger.info('AuthTrace', 'mobile-login request started');
      final response = await _dio.post(
        '$_baseUrl/auth/mobile-login/',
        options: _getOptions(contentType: 'application/json'),
        data: {'username': username, 'password': password},
      );
      final result = _handleDioResponse(response, isAuthRequest: true);
      Logger.info(
        'AuthTrace',
        'mobile-login response status=${result.statusCode} '
            'success=${result.success} authSuccess=${result.data?['auth_success']} '
            'tfaRequired=${result.data?['tfa_required']} '
            'requires2fa=${result.data?['requires_2fa']} '
            'responseTfaEnabled=${result.data?['user_info']?['tfa_enabled']} '
            'hasChallenge=${result.data?['token'] != null || result.data?['temp_token'] != null}',
      );
      return result;
    } catch (e) {
      Logger.error('ApiService', 'Mobile login preflight failed', e);
      return ApiResponse(
        success: false,
        error: 'Ошибка подключения к серверу: $e',
      );
    }
  }

  /// Отправляет код 2FA на email, привязанный к временному токену.
  Future<ApiResponse> sendTfaCode(String token) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/send-tfa-code/',
        options: _getOptions(contentType: 'application/json'),
        data: {'token': token},
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (e) {
      Logger.error('ApiService', 'Failed to send 2FA code', e);
      return ApiResponse(success: false, error: 'Не удалось отправить код: $e');
    }
  }

  /// Проверяет шестизначный код 2FA.
  Future<ApiResponse> verifyTfaCode(String token, String code) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/verify-tfa-code/',
        options: _getOptions(contentType: 'application/json'),
        data: {'token': token, 'code': code},
      );
      final result = _handleDioResponse(response, isAuthRequest: true);
      Logger.info(
        'AuthTrace',
        'verify-tfa response status=${result.statusCode} '
            'success=${result.success} confirmed=${result.data?['success'] == true}',
      );
      if (result.success && result.data?['success'] == true) {
        final nestedTokens = result.data?['tokens'];
        final tokenData = nestedTokens is Map
            ? Map<String, dynamic>.from(nestedTokens)
            : result.data!;
        final access = tokenData['access'];
        final refresh = tokenData['refresh'];
        final jwtIssued = access is String && refresh is String;
        Logger.info(
          'AuthTrace',
          'verify-tfa accepted; jwtIssued=$jwtIssued '
              'legacyFallbackRequired=${!jwtIssued}',
        );
        if (jwtIssued) {
          await saveAccessToken(access);
          await saveRefreshToken(refresh);
        }
        return ApiResponse(
          success: true,
          statusCode: result.statusCode,
          data: {...result.data!, '_jwt_issued': jwtIssued},
        );
      }
      return result;
    } catch (e) {
      Logger.error('ApiService', 'Failed to verify 2FA code', e);
      return ApiResponse(success: false, error: 'Не удалось проверить код: $e');
    }
  }

  /// Вход в систему
  /// Возвращает Map с данными пользователя или ошибкой
  Future<ApiResponse> login(String username, String password) async {
    Logger.info('ApiService', 'Attempting login');
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/login/',
        options: _getOptions(contentType: 'application/json'),
        data: {'username': username, 'password': password},
      );

      final result = _handleDioResponse(response, isAuthRequest: true);
      Logger.info('ApiService', 'Login result: success=${result.success}');
      return result;
    } catch (e) {
      Logger.error('ApiService', 'Login connection error', e);
      return ApiResponse(
        success: false,
        error: 'Ошибка подключения к серверу: $e',
      );
    }
  }

  // ==================== РЕГИСТРАЦИЯ С ПОДТВЕРЖДЕНИЕМ EMAIL ====================

  /// Проверить доступность имени пользователя (username)
  Future<ApiResponse> checkUsername(String username) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/auth/check-username/',
        queryParameters: {'username': username},
        options: _getOptions(),
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка проверки имени пользователя: $e',
      );
    }
  }

  /// Проверить доступность email
  Future<ApiResponse> checkEmail(String email) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/auth/check-email/',
        queryParameters: {'email': email},
        options: _getOptions(),
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка проверки email: $e');
    }
  }

  /// Отправить код подтверждения на email
  /// Возвращает ApiResponse с success: true если код отправлен
  Future<ApiResponse> sendVerificationCode({
    required String email,
    required String username,
  }) async {
    try {
      final urlStr = '$_baseUrl/auth/send-verification-code/';
      final data = {'email': email, 'username': username};
      final options = _getOptions(contentType: 'application/json');

      final response = await _dio.post(urlStr, options: options, data: data);

      return _handleDioResponse(response);
    } catch (e) {
      Logger.error('ApiService', 'Failed to send verification code', e);
      return ApiResponse(success: false, error: 'Ошибка отправки кода: $e');
    }
  }

  /// Проверить код подтверждения email
  /// Возвращает ApiResponse с success: true если код верный
  Future<ApiResponse> verifyEmailCode({
    required String email,
    required String code,
  }) async {
    try {
      final urlStr = '$_baseUrl/auth/verify-email-code/';
      final data = {'email': email, 'code': code};
      final options = _getOptions(contentType: 'application/json');

      final response = await _dio.post(urlStr, options: options, data: data);

      return _handleDioResponse(response);
    } catch (e) {
      Logger.error('ApiService', 'Failed to verify email code', e);
      return ApiResponse(success: false, error: 'Ошибка проверки кода: $e');
    }
  }

  /// Регистрация нового пользователя (после подтверждения email)
  /// Требует, что email был подтверждён через verifyEmailCode
  Future<ApiResponse> register({
    required String username,
    required String email,
    required String password,
    required String passwordConfirm,
    required String birthDate,
    String? firstName,
    File? avatarFile,
  }) async {
    try {
      final urlStr = '$_baseUrl/auth/register/';
      dynamic data;
      Options options;

      if (avatarFile != null) {
        final fileName = avatarFile.path.split('/').last;
        data = FormData.fromMap({
          'username': username,
          'email': email,
          'password': password,
          'password_confirm': passwordConfirm,
          'birth_date': birthDate,
          'email_verified': true,
          if (firstName != null) 'realname': firstName,
          'avatar': await MultipartFile.fromFile(
            avatarFile.path,
            filename: fileName,
          ),
        });
        options = _getOptions(contentType: 'multipart/form-data');
      } else {
        data = {
          'username': username,
          'email': email,
          'password': password,
          'password_confirm': passwordConfirm,
          'birth_date': birthDate,
          'email_verified': true,
          if (firstName != null) 'realname': firstName,
        };
        options = _getOptions(contentType: 'application/json');
      }

      final response = await _dio.post(urlStr, options: options, data: data);

      final result = _handleDioResponse(response, isAuthRequest: true);

      // Сохраняем токены при успешной регистрации
      if (result.success && result.data != null) {
        if (result.data!['access'] != null) {
          await saveAccessToken(result.data!['access'] as String);
        }
        if (result.data!['refresh'] != null) {
          await saveRefreshToken(result.data!['refresh'] as String);
        }
      }

      return result;
    } catch (e) {
      Logger.error('ApiService', 'Registration failed', e);
      return ApiResponse(success: false, error: 'Ошибка регистрации: $e');
    }
  }

  /// Загрузить аватарку профиля пользователя
  Future<ApiResponse> uploadAvatar(File file) async {
    try {
      final options = await _getAuthOptions();
      options.contentType = 'multipart/form-data';

      final fileName = file.path.split('/').last;
      final formData = FormData.fromMap({
        'avatar': await MultipartFile.fromFile(file.path, filename: fileName),
      });

      final response = await _dio.post(
        '$_baseUrl/user/upload-avatar/',
        data: formData,
        options: options,
      );

      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка загрузки аватара: $e');
    }
  }

  /// Получение JWT токена
  Future<ApiResponse> obtainToken(String username, String password) async {
    Logger.info('ApiService', 'obtainToken called');
    Logger.warning(
      'AuthTrace',
      'JWT password endpoint requested; this must only happen after '
          'non-2FA preflight or verified legacy 2FA',
    );
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/token/',
        options: _getOptions(contentType: 'application/json'),
        data: {'username': username, 'password': password},
      );

      final result = _handleDioResponse(response);

      // Сохраняем токены
      if (result.success && result.data != null) {
        Logger.info('ApiService', 'obtainToken succeeded. Saving tokens.');
        if (result.data!['access'] != null) {
          await saveAccessToken(result.data!['access'] as String);
        }
        if (result.data!['refresh'] != null) {
          await saveRefreshToken(result.data!['refresh'] as String);
        }
      } else {
        Logger.warning('ApiService', 'obtainToken failed: ${result.error}');
      }

      return result;
    } catch (e) {
      Logger.error(
        'ApiService',
        'obtainToken connection error for user: $username',
        e,
      );
      return ApiResponse(success: false, error: 'Ошибка получения токена: $e');
    }
  }

  /// Обновление access токена
  Future<ApiResponse> refreshToken() async {
    Logger.info('ApiService', 'Starting token refresh process...');
    final generation = _sessionGeneration;
    if (_sessionCommitInProgress) {
      return ApiResponse(success: false, error: 'Session switch in progress');
    }
    if (_refreshFuture != null && _refreshFutureGeneration == generation) {
      Logger.info(
        'ApiService',
        'Token refresh already in progress, sharing future.',
      );
      return _refreshFuture!;
    }

    final completer = Completer<ApiResponse>();
    _refreshFuture = completer.future;
    _refreshFutureGeneration = generation;

    try {
      final refreshToken = await getRefreshToken();
      if (refreshToken == null) {
        Logger.warning(
          'ApiService',
          'Refresh token not found in local storage.',
        );
        final res = ApiResponse(
          success: false,
          error: 'Refresh токен не найден',
        );
        completer.complete(res);
        return res;
      }

      final response = await _dio.post(
        '$_baseUrl/auth/token/refresh/',
        options: _getOptions(contentType: 'application/json'),
        data: {'refresh': refreshToken},
      );

      final result = _handleDioResponse(response);

      if (result.success && result.data != null) {
        final newAccess = result.data!['access'] as String?;
        final newRefresh = result.data!['refresh'] as String?;

        Logger.info(
          'ApiService',
          'Token refreshed successfully. Updating tokens locally.',
        );
        final currentRefresh = await getRefreshToken();
        if (newAccess != null &&
            generation == _sessionGeneration &&
            currentRefresh == refreshToken) {
          await saveAccessToken(newAccess);
          if (newRefresh != null) {
            await saveRefreshToken(newRefresh);
          }
          // Синхронизируем новые токены в списке сохраненных аккаунтов
          await AccountService().updateAccessToken(
            refreshToken,
            newAccess,
            newRefresh,
          );
        }
      } else {
        Logger.error(
          'ApiService',
          'Token refresh failed on server: ${result.error}',
        );
      }

      completer.complete(result);
      return result;
    } catch (e) {
      Logger.error('ApiService', 'Exception during token refresh', e);
      final res = ApiResponse(
        success: false,
        error: 'Ошибка обновления токена: $e',
      );
      completer.complete(res);
      return res;
    } finally {
      if (_refreshFutureGeneration == generation) {
        _refreshFuture = null;
        _refreshFutureGeneration = null;
      }
    }
  }

  /// Refreshes a non-active account without mutating global session state.
  Future<RefreshedCredentials?> refreshCredentials(String refreshToken) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/token/refresh/',
        options: _getOptions(contentType: 'application/json'),
        data: {'refresh': refreshToken},
      );
      final result = _handleDioResponse(response);
      final access = result.data?['access']?.toString();
      if (!result.success || access == null || access.isEmpty) return null;
      return RefreshedCredentials(
        accessToken: access,
        refreshToken: result.data?['refresh']?.toString() ?? refreshToken,
      );
    } catch (_) {
      return null;
    }
  }

  /// Проверка валидности токена
  Future<ApiResponse> verifyToken() async {
    try {
      final token = await getAccessToken();
      if (token == null) {
        return ApiResponse(success: false, error: 'Токен не найден');
      }

      final response = await _dio.post(
        '$_baseUrl/auth/token/verify/',
        options: _getOptions(contentType: 'application/json'),
        data: {'token': token},
      );

      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка проверки токена: $e');
    }
  }

  // ==================== XSEC-2 CRYPTO ENDPOINTS ====================

  /// Загрузить публичные ключи и зашифрованный blob на сервер
  Future<ApiResponse> uploadKeys({
    required String x25519PublicKey,
    required String ed25519PublicKey,
    required Map<String, dynamic> encryptedBlob,
    Map<String, dynamic>? recoveryBlob,
  }) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/xsec2/upload-keys/',
        options: options,
        data: {
          'x25519_public_key': x25519PublicKey,
          'ed25519_public_key': ed25519PublicKey,
          'encrypted_blob': encryptedBlob,
          if (recoveryBlob != null) 'recovery_blob': recoveryBlob,
        },
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка отправки ключей на сервер: $e',
      );
    }
  }

  /// Получить свои зашифрованные ключи с сервера
  Future<ApiResponse> getMyKeys() async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/xsec2/my-keys/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения ключей с сервера: $e',
      );
    }
  }

  /// Получить публичные ключи собеседника по имени пользователя
  Future<ApiResponse> getUserPublicKey(String username) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/xsec2/keys/$username/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения публичного ключа пользователя: $e',
      );
    }
  }

  /// Получить симметричный ключ чата для групповых чатов / каналов
  Future<ApiResponse> getChatKey(String chatId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/xsec2/keys/chat/$chatId/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения ключа чата: $e',
      );
    }
  }

  /// Получить информацию и ключи текущей эпохи E2EE для группы/канала
  Future<ApiResponse> getGroupEpochCurrent(String chatId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/xsec2/group/$chatId/epoch/current/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка получения эпохи: $e');
    }
  }

  /// Получить ключи исторической эпохи E2EE для группы/канала
  Future<ApiResponse> getGroupEpochHistorical(
    String chatId,
    int epochId,
  ) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/xsec2/group/$chatId/epoch/$epochId/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения исторической эпохи: $e',
      );
    }
  }

  /// Получить токен доступа к LiveKit комнате для WebRTC звонков
  Future<ApiResponse> getLiveKitToken(String roomName) async {
    try {
      final options = await _getAuthOptions();
      final baseUrlWithoutV1 = _baseUrl.replaceAll('/v1', '');
      final response = await _dio.get(
        '$baseUrlWithoutV1/webrtc/livekit-token/',
        queryParameters: {'room': roomName},
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения LiveKit токена: $e',
      );
    }
  }

  // ==================== MESSAGING ENDPOINTS ====================

  /// Получить список чатов
  Future<ApiResponse> getChats() async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get('$_baseUrl/chats/', options: options);
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения списка чатов: $e',
      );
    }
  }

  /// Чаты, в которые сервер разрешил пересылку текущему пользователю.
  Future<ApiResponse> getForwardTargets() async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/chats/',
        options: options,
        queryParameters: const {'purpose': 'forward', 'limit': 100},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Forward targets failed: $e');
    }
  }

  /// Серверные метаданные исходного сообщения без раскрытия ключей чата.
  Future<ApiResponse> getForwardSource(String messageId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/messages/forward/',
        options: options,
        queryParameters: {'message_id': messageId},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Forward source failed: $e');
    }
  }

  Future<ApiResponse> forwardMessage({
    required String messageId,
    required String targetChatId,
    required bool showAttribution,
    required String encryptedText,
    String signature = '',
    int? targetEpochId,
  }) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/messages/forward/',
        options: options,
        data: {
          'message_id': messageId,
          'target_chat_id': targetChatId,
          'show_attribution': showAttribution,
          'encrypted_text': encryptedText,
          'signature': signature,
          'target_epoch_id': targetEpochId,
        },
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Forward failed: $e');
    }
  }

  /// Архивировать/разархивировать чат
  Future<ApiResponse> archiveChat(String chatId, bool isArchived) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/chats/archive/',
        options: options,
        data: {'chat_id': chatId, 'is_archived': isArchived},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка архивации чата: $e');
    }
  }

  Future<ApiResponse> pinChat(String chatId, bool isPinned) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/chats/pin/',
        options: options,
        data: {'chat_id': chatId, 'is_pinned': isPinned},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка закрепления чата: $e');
    }
  }

  Future<ApiResponse> muteChat(String chatId, bool isMuted) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/chats/mute/',
        options: options,
        data: {'chat_id': chatId, 'is_muted': isMuted},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка уведомлений чата: $e');
    }
  }

  Future<ApiResponse> clearChatHistory(String chatId, String chatType) async {
    try {
      final options = await _getAuthOptions();
      final legacyBaseUrl = _baseUrl.replaceFirst(RegExp(r'/v1$'), '');
      final response = await _dio.post(
        '$legacyBaseUrl/clear-chat-history/',
        options: options,
        data: {'chat_id': chatId, 'chat_type': chatType},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка очистки истории: $e');
    }
  }

  Future<ApiResponse> deleteChat(String chatId) async {
    try {
      final options = await _getAuthOptions();
      final legacyBaseUrl = _baseUrl.replaceFirst(RegExp(r'/v1$'), '');
      final response = await _dio.post(
        '$legacyBaseUrl/delete-chat/',
        options: options,
        data: {'chat_id': chatId},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка удаления чата: $e');
    }
  }

  /// Получить список сообщений в чате
  Future<ApiResponse> getMessages(
    String chatId, {
    int? limit,
    int? offset,
  }) async {
    try {
      final options = await _getAuthOptions();
      final queryParams = {
        'chat_id': chatId,
        if (chatId.startsWith('channel_')) 'include_channel_comments': '1',
        if (limit != null) 'limit': limit,
        if (offset != null) 'offset': offset,
      };
      final response = await _dio.get(
        '$_baseUrl/encrypted-messages/',
        options: options,
        queryParameters: queryParams,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения сообщений: $e',
      );
    }
  }

  Future<Response<dynamic>> scheduledMessageRequest(
    String method,
    String path,
    dynamic data,
    Map<String, dynamic>? query,
  ) async {
    final auth = await _getAuthOptions();
    return _dio.request(
      '$_baseUrl$path',
      data: data,
      queryParameters: query,
      options: auth.copyWith(
        method: method,
        contentType: data is FormData
            ? 'multipart/form-data'
            : Headers.jsonContentType,
      ),
    );
  }

  Future<dynamic> fetchLinkPreview(Uri url) async {
    final response = await _dio.post('$_baseUrl/link-preview/',
      options: await _getAuthOptions(), data: {'url': url.toString()});
    return response.data;
  }

  /// Отправить зашифрованное сообщение
  Future<ApiResponse> sendMessage(String chatId, String encryptedText) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/encrypted-messages/',
        options: options,
        data: {'chat_id': chatId, 'encrypted_text': encryptedText},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка отправки сообщения: $e',
      );
    }
  }

  /// Получить метаданные файла
  Future<ApiResponse> getFileMetadata(String fileId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/files/metadata/$fileId/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения метаданных файла: $e',
      );
    }
  }

  /// Загрузить файл на сервер
  Future<ApiResponse> uploadFile(
    File file,
    String fileType,
    String chatId, {
    String? description,
    ProgressCallback? onSendProgress,
  }) async {
    try {
      final size = await file.length();
      final options = await _getAuthOptions();
      options.contentType = 'multipart/form-data';
      if (size > freeAttachmentLimit) {
        await checkLargeAttachment(size, () async {
          final response = await _dio.get(
            '$_baseUrl/xb/subscription/status/',
            options: await _getAuthOptions(),
          );
          final data = response.data;
          return response.statusCode == 200 && data is Map
              ? data['max_file_size'] as int?
              : null;
        });
        options.sendTimeout = Duration.zero;
        options.receiveTimeout = const Duration(minutes: 30);
      }

      String fileName = file.path.split('/').last;
      if (Platform.isWindows) {
        fileName = file.path.split('\\').last;
      }

      FormData formData = FormData.fromMap({
        'file_type': fileType,
        'chat_id': chatId,
        if (description != null) 'description': description,
        'file': await MultipartFile.fromFile(file.path, filename: fileName),
      });

      final response = await _dio.post(
        '$_baseUrl/files/upload/',
        options: options,
        data: formData,
        onSendProgress: onSendProgress,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка загрузки файла: $e');
    }
  }

  /// Поиск пользователей, групп, каналов
  Future<ApiResponse> searchUsers(String query) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/user/search/',
        options: options,
        queryParameters: {'q': query},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка поиска: $e');
    }
  }

  Future<ApiResponse> quickLogin(
    String deviceGrant, {
    String? challengeId,
    String? code,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/quick-login/',
        data: {
          'client_type': 'pc',
          'device_grant': deviceGrant,
          if (challengeId != null) 'challenge_id': challengeId,
          if (code != null) 'tfa_code': code,
        },
        options: _getOptions(contentType: 'application/json'),
      );
      return _handleDioResponse(response, isAuthRequest: true);
    } catch (_) {
      return ApiResponse(success: false);
    }
  }

  Future<bool> revokeDeviceGrant(String deviceGrant) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/device-grant/revoke/',
        data: {'client_type': 'pc', 'device_grant': deviceGrant},
        options: _getOptions(contentType: 'application/json'),
      );
      return response.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  Future<void> clearExpiredSession() async {
    await onBeforeLogout?.call();
    await beginSessionCommit();
    try {
      await _secureStorage.clearActiveSession();
      await clearCookies();
    } finally {
      onLogout?.call();
      endSessionCommit();
    }
  }

  /// Очистить все куки сессии
  Future<void> clearCookies() async {
    _qrCsrfToken = null;
    await _cookieJar.deleteAll();
  }

  /// Выход из системы
  Future<void> logout() async {
    await onBeforeLogout?.call();
    await beginSessionCommit();
    try {
      final refresh = await getRefreshToken();
      if (refresh != null && refresh.isNotEmpty) {
        await revokeRefreshToken(refresh);
      }
      await _secureStorage.clearActiveSession();
      await clearCookies();
    } finally {
      onLogout?.call();
      endSessionCommit();
    }
  }

  Future<void> _notifySessionExpired() async {
    if (_sessionExpiryInProgress) return;
    _sessionExpiryInProgress = true;
    try {
      final callback = onSessionExpired;
      if (callback != null) {
        await callback();
      } else {
        await _secureStorage.clearActiveSession();
        await clearCookies();
      }
    } finally {
      _sessionExpiryInProgress = false;
    }
  }

  Future<bool> revokeRefreshToken(String refreshToken) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/auth/token/revoke/',
        options: _getOptions(contentType: 'application/json'),
        data: {'refresh': refreshToken},
      );
      return response.statusCode != null && response.statusCode! < 300;
    } catch (_) {
      return false;
    }
  }

  // ==================== ПРОФИЛЬ ====================

  /// Получить профиль пользователя
  Future<ApiResponse> getProfile() async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/user/profile/',
        options: options,
      );

      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка получения профиля: $e');
    }
  }

  Future<ApiResponse> getProfileWithAccessToken(String accessToken) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/user/profile/',
        options: _getOptions(
          extraHeaders: {'Authorization': 'Bearer $accessToken'},
        ),
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Profile validation failed: $e',
      );
    }
  }

  Future<ApiResponse> getSecurityOverview() async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get('$_baseUrl/security/', options: options);
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка загрузки настроек безопасности: $e',
      );
    }
  }

  Future<ApiResponse> requestTfaSettingsCode(String action) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/security/tfa/send-code/',
        data: {'action': action},
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка отправки кода: $e');
    }
  }

  Future<ApiResponse> confirmTfaSettings(String action, String code) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/security/tfa/confirm/',
        data: {'action': action, 'code': code},
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка проверки кода: $e');
    }
  }

  Future<ApiResponse> terminateSession(int sessionId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.delete(
        '$_baseUrl/security/sessions/$sessionId/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка завершения сессии: $e');
    }
  }

  Future<ApiResponse> terminateAllSessions() async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.delete(
        '$_baseUrl/security/sessions/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка завершения всех сессий: $e',
      );
    }
  }

  /// Получить публичный профиль пользователя по ID.
  /// Сервер применяет настройки приватности: birth_date/age приходят null,
  /// если день рождения скрыт; bio может быть пустым.
  Future<ApiResponse> getUserById(int userId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.get(
        '$_baseUrl/user/$userId/',
        options: options,
      );

      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения профиля пользователя: $e',
      );
    }
  }

  // ==================== ХРАНЕНИЕ ТОКЕНОВ ====================

  /// Сохранить access токен
  Future<void> saveAccessToken(String token) async {
    final current = await _secureStorage.readActiveSession();
    await _secureStorage.writeActiveSession(
      (current ??
              const SessionSecrets(
                accessToken: '',
                refreshToken: '',
                x25519Private: '',
                ed25519Private: '',
              ))
          .copyWith(accessToken: token),
    );
  }

  /// Получить access токен
  Future<String?> getAccessToken() async {
    return (await _secureStorage.readActiveSession())?.accessToken;
  }

  /// Сохранить refresh токен
  Future<void> saveRefreshToken(String token) async {
    final current = await _secureStorage.readActiveSession();
    await _secureStorage.writeActiveSession(
      (current ??
              const SessionSecrets(
                accessToken: '',
                refreshToken: '',
                x25519Private: '',
                ed25519Private: '',
              ))
          .copyWith(refreshToken: token),
    );
  }

  /// Получить refresh токен
  Future<String?> getRefreshToken() async {
    return (await _secureStorage.readActiveSession())?.refreshToken;
  }

  /// Проверить, авторизован ли пользователь
  Future<bool> isAuthenticated() async {
    final token = await getAccessToken();
    return token != null && token.isNotEmpty;
  }

  /// Обработка ответа сервера
  ApiResponse _handleDioResponse(
    Response response, {
    bool isAuthRequest = false,
  }) {
    final statusCode = response.statusCode ?? 500;

    // Пытаемся получить данные
    Map<String, dynamic>? data;
    if (response.data != null) {
      if (response.data is Map) {
        data = Map<String, dynamic>.from(response.data as Map);
      } else if (response.data is String &&
          (response.data as String).isNotEmpty) {
        try {
          data = jsonDecode(response.data as String) as Map<String, dynamic>;
        } catch (_) {
          // Игнорируем, если не JSON
        }
      }
    }

    // Успешные статусы
    if (statusCode >= 200 && statusCode < 300) {
      return ApiResponse(success: true, data: data, statusCode: statusCode);
    }

    // Обработка ошибок
    String errorMessage = 'Неизвестная ошибка';

    if (data != null) {
      // Стандартные ошибки Django REST Framework
      if (data['detail'] != null) {
        errorMessage = data['detail'].toString();
      } else if (data['error'] != null) {
        errorMessage = data['error'].toString();
      } else if (data['message'] != null) {
        errorMessage = data['message'].toString();
      } else if (data['non_field_errors'] != null) {
        errorMessage = (data['non_field_errors'] as List).join(', ');
      } else {
        // Ошибки по полям
        final errors = <String>[];
        data.forEach((key, value) {
          if (value is List) {
            errors.add('$key: ${value.join(', ')}');
          } else {
            errors.add('$key: $value');
          }
        });
        if (errors.isNotEmpty) {
          errorMessage = errors.join('\n');
        }
      }
    }

    // Специфичные ошибки по статусам
    switch (statusCode) {
      case 401:
        if (isAuthRequest) {
          errorMessage = 'Неверные учетные данные';
        } else if (errorMessage == 'Неизвестная ошибка') {
          errorMessage = 'Требуется авторизация (401)';
        }
        break;
      case 403:
        errorMessage = 'Доступ запрещён';
        break;
      case 404:
        errorMessage = 'Ресурс не найден';
        break;
      case 429:
        errorMessage = errorMessage != 'Неизвестная ошибка'
            ? errorMessage
            : 'Слишком много запросов (429)';
        // Извлекаем время блокировки (в секундах)
        int throttleSeconds = 30;
        final match = RegExp(r'(\d+)\s*seconds?').firstMatch(errorMessage);
        if (match != null) {
          throttleSeconds = int.tryParse(match.group(1) ?? '') ?? 30;
        } else {
          final retryAfterHeader = response.headers.value('retry-after');
          if (retryAfterHeader != null) {
            throttleSeconds = int.tryParse(retryAfterHeader) ?? 30;
          }
        }
        _throttledUntil = DateTime.now().add(
          Duration(seconds: throttleSeconds),
        );
        Logger.warning(
          'ApiService',
          'Rate limit hit (429). Pausing background requests for ${throttleSeconds}s until $_throttledUntil',
        );
        break;
      case 500:
        errorMessage = 'Ошибка сервера';
        break;
    }

    Logger.warning(
      'ApiService',
      'API request failed: ${response.requestOptions.method} ${response.requestOptions.path} -> status $statusCode, error: $errorMessage',
    );

    return ApiResponse(
      success: false,
      error: errorMessage,
      data: data,
      statusCode: statusCode,
    );
  }

  /// Проверка доступности сервера
  Future<bool> checkServerAvailability() async {
    try {
      final response = await _dio
          .get('$_baseUrl/system/info/', options: _getOptions())
          .timeout(const Duration(seconds: 5));

      final available = response.statusCode == 200;
      Logger.info('ApiService', 'Server availability check result: $available');
      return available;
    } catch (e) {
      Logger.warning('ApiService', 'Server availability check failed: $e');
      return false;
    }
  }

  /// Отметить сообщения в чате как прочитанные
  Future<ApiResponse> markMessagesAsRead(String chatId) async {
    try {
      final options = await _getAuthOptions();
      final response = await _dio.post(
        '$_baseUrl/messages/mark-read/',
        options: options,
        data: {'chat_id': chatId},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка отметки сообщений как прочитанных: $e',
      );
    }
  }

  /// Нажатие на inline-кнопку бота под сообщением (callback_data-кнопка).
  /// Эндпоинт живёт под /api/bots/, а не /api/v1/ — отрезаем /v1 как в getLiveKitToken.
  Future<ApiResponse> activateBotCallback(
    int messageId,
    String buttonId,
  ) async {
    try {
      final options = await _getAuthOptions();
      final baseUrlWithoutV1 = _baseUrl.replaceAll('/v1', '');
      final response = await _dio.post(
        '$baseUrlWithoutV1/bots/callbacks/activate/',
        options: options,
        data: {'message_id': messageId, 'button_id': buttonId},
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Не удалось выполнить действие: $e',
      );
    }
  }

  /// Список зарегистрированных команд бота для меню рядом с полем ввода.
  Future<ApiResponse> getBotCommands(String username) async {
    try {
      final options = await _getAuthOptions();
      final baseUrlWithoutV1 = _baseUrl.replaceAll('/v1', '');
      final encodedUsername = Uri.encodeComponent(username);
      final response = await _dio.get(
        '$baseUrlWithoutV1/bots/$encodedUsername/commands/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Не удалось загрузить команды бота: $e',
      );
    }
  }

  /// Создать новый канал (POST /api/v1/channels/create/)
  Future<ApiResponse> createChannel({
    required String name,
    String? username,
    String? description,
    bool isPrivate = false,
    File? avatarFile,
  }) async {
    try {
      final options = await _getAuthOptions();
      final String privacy = isPrivate ? 'private' : 'public';
      final Map<String, dynamic> mapData = {
        'name': name,
        'privacy': privacy,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (!isPrivate && username != null && username.isNotEmpty)
          'username': username.replaceAll('@', '').trim(),
      };

      dynamic dataToSend;
      if (avatarFile != null) {
        dataToSend = FormData.fromMap({
          ...mapData,
          'avatar': await MultipartFile.fromFile(
            avatarFile.path,
            filename: avatarFile.path.split(Platform.pathSeparator).last,
          ),
        });
      } else {
        dataToSend = mapData;
      }

      final response = await _dio.post(
        '$_baseUrl/channels/create/',
        data: dataToSend,
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка создания канала: $e');
    }
  }

  /// Создать новую группу (POST /api/v1/groups/create/)
  Future<ApiResponse> createGroup({
    required String name,
    String? username,
    String? description,
    bool isPrivate = false,
    File? avatarFile,
  }) async {
    try {
      final options = await _getAuthOptions();
      final String privacy = isPrivate ? 'private' : 'public';
      final Map<String, dynamic> mapData = {
        'name': name,
        'privacy': privacy,
        if (description != null && description.isNotEmpty)
          'description': description,
        if (!isPrivate && username != null && username.isNotEmpty)
          'username': username.replaceAll('@', '').trim(),
      };

      dynamic dataToSend;
      if (avatarFile != null) {
        dataToSend = FormData.fromMap({
          ...mapData,
          'avatar': await MultipartFile.fromFile(
            avatarFile.path,
            filename: avatarFile.path.split(Platform.pathSeparator).last,
          ),
        });
      } else {
        dataToSend = mapData;
      }

      final response = await _dio.post(
        '$_baseUrl/groups/create/',
        data: dataToSend,
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(success: false, error: 'Ошибка создания группы: $e');
    }
  }

  /// Получить актуальные настройки группы или канала.
  Future<ApiResponse> getCommunityDetails({
    required String chatId,
    required bool isGroup,
  }) async {
    try {
      final options = await _getAuthOptions();
      final id = chatId.replaceFirst('group_', '').replaceFirst('channel_', '');
      final resource = isGroup ? 'groups' : 'channels';
      final response = await _dio.get(
        '$_baseUrl/$resource/$id/',
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Не удалось загрузить настройки: $e',
      );
    }
  }

  /// Сохранить настройки группы или канала тем же PATCH-контрактом, что и web.
  Future<ApiResponse> updateCommunity({
    required String chatId,
    required bool isGroup,
    required Map<String, dynamic> data,
    File? avatarFile,
  }) async {
    try {
      final options = await _getAuthOptions();
      final id = chatId.replaceFirst('group_', '').replaceFirst('channel_', '');
      final resource = isGroup ? 'groups' : 'channels';
      dynamic body = data;
      if (avatarFile != null) {
        body = FormData.fromMap({
          ...data,
          'avatar': await MultipartFile.fromFile(
            avatarFile.path,
            filename: avatarFile.path.split(Platform.pathSeparator).last,
          ),
        });
      }
      final response = await _dio.patch(
        '$_baseUrl/$resource/$id/',
        data: body,
        options: options,
      );
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Не удалось сохранить настройки: $e',
      );
    }
  }

  /// Получить подробную информацию о канале (включая owner_id, can_post, is_owner и т.д.)
  Future<ApiResponse> getChannelDetails(dynamic channelId) async {
    try {
      final options = await _getAuthOptions();
      final idStr = channelId.toString().replaceFirst('channel_', '');
      final id = int.tryParse(idStr) ?? idStr;

      try {
        final response = await _dio.get(
          '$_baseUrl/channels/$id/',
          options: options,
        );
        if (response.statusCode != null && response.statusCode! < 400) {
          return _handleDioResponse(response);
        }
      } catch (_) {}

      final response2 = await _dio.get(
        '$_baseUrl/channels/info/$id/',
        options: options,
      );
      return _handleDioResponse(response2);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка получения детальной информации о канале: $e',
      );
    }
  }

  Future<ApiResponse> getChannelPostComments(
    int channelId,
    int postId, {
    int offset = 0,
    int limit = 100,
  }) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/channels/$channelId/posts/$postId/comments/',
        queryParameters: {'offset': offset, 'limit': limit},
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } catch (error) {
      return ApiResponse(success: false, error: error.toString());
    }
  }

  Future<ApiResponse> getChannelCommentSummary(int channelId, int postId) =>
      getChannelCommentSummaries(channelId, [postId]);

  Future<ApiResponse> getChannelCommentSummaries(
    int channelId,
    Iterable<int> postIds,
  ) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/channels/$channelId/comments/summaries/',
        queryParameters: {'post_ids': postIds.join(',')},
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } catch (error) {
      return ApiResponse(success: false, error: error.toString());
    }
  }

  Future<ApiResponse> createChannelPostComment(
    int channelId,
    int postId, {
    required String encryptedText,
    required String signature,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/channels/$channelId/posts/$postId/comments/create/',
        data: {'encrypted_text': encryptedText, 'signature': signature},
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } catch (error) {
      return ApiResponse(success: false, error: error.toString());
    }
  }

  /// Присоединиться к группе или подписаться на канал
  Future<ApiResponse> joinChat(String chatId) async {
    try {
      final options = await _getAuthOptions();
      Response response;
      if (chatId.startsWith('channel_')) {
        final channelIdStr = chatId.replaceFirst('channel_', '');
        final channelId = int.tryParse(channelIdStr) ?? channelIdStr;
        response = await _dio.post(
          '$_baseUrl/channels/subscribe/',
          options: options,
          data: {'channel_id': channelId, 'action': 'subscribe'},
        );
      } else if (chatId.startsWith('group_')) {
        final groupId = chatId.replaceFirst('group_', '');
        response = await _dio.post(
          '$_baseUrl/groups/$groupId/join/',
          options: options,
        );
      } else {
        response = await _dio.post(
          '$_baseUrl/chats/join/',
          options: options,
          data: {'chat_id': chatId},
        );
      }
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка при вступлении/подписке: $e',
      );
    }
  }

  /// Покинуть группу или отписаться от канала
  Future<ApiResponse> leaveChat(String chatId) async {
    try {
      final options = await _getAuthOptions();
      Response response;
      if (chatId.startsWith('channel_')) {
        final channelIdStr = chatId.replaceFirst('channel_', '');
        final channelId = int.tryParse(channelIdStr) ?? channelIdStr;
        response = await _dio.post(
          '$_baseUrl/channels/subscribe/',
          options: options,
          data: {'channel_id': channelId, 'action': 'unsubscribe'},
        );
      } else if (chatId.startsWith('group_')) {
        final groupId = chatId.replaceFirst('group_', '');
        response = await _dio.post(
          '$_baseUrl/groups/$groupId/leave/',
          options: options,
        );
      } else {
        response = await _dio.post(
          '$_baseUrl/chats/leave/',
          options: options,
          data: {'chat_id': chatId},
        );
      }
      return _handleDioResponse(response);
    } catch (e) {
      return ApiResponse(
        success: false,
        error: 'Ошибка при выходе/отписке: $e',
      );
    }
  }

  Future<ApiResponse> getXbSubscriptionStatus({String? orderId}) async {
    try {
      final response = await _dio.get(
        '$_baseUrl/xb/subscription/status/',
        queryParameters: {if (orderId != null) 'order_id': orderId},
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } on DioException {
      return ApiResponse(success: false);
    }
  }

  Future<ApiResponse> createXbSubscriptionCheckout(
    String plan, {
    String? receiptEmail,
  }) async {
    try {
      final response = await _dio.post(
        '$_baseUrl/xb/subscription/checkout/',
        data: {'plan': plan, if (receiptEmail != null) 'receipt_email': receiptEmail},
        options: await _getAuthOptions(),
      );
      return _handleDioResponse(response);
    } on DioException {
      return ApiResponse(success: false);
    }
  }

}

class RefreshedCredentials {
  final String accessToken;
  final String refreshToken;

  const RefreshedCredentials({
    required this.accessToken,
    required this.refreshToken,
  });
}

/// Результат API запроса
class ApiResponse {
  final bool success;
  final Map<String, dynamic>? data;
  final String? error;
  final int? statusCode;

  ApiResponse({required this.success, this.data, this.error, this.statusCode});

  @override
  String toString() {
    if (success) {
      return 'ApiResponse(success: true, data: $data)';
    }
    return 'ApiResponse(success: false, error: $error, statusCode: $statusCode)';
  }
}
