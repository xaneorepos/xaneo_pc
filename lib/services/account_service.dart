import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'crypto_service.dart';
import 'logger_service.dart';
import 'secure_session_storage.dart';

class AccountInfo {
  final int userId;
  final String username;
  final String? email;
  final String? avatarUrl;
  final String? avatarGradient;
  final String? firstName;
  final List<String> nameEmojis;
  final DateTime lastUsedAt;

  const AccountInfo({
    required this.userId,
    required this.username,
    this.email,
    this.avatarUrl,
    this.avatarGradient,
    this.firstName,
    this.nameEmojis = const [],
    required this.lastUsedAt,
  });

  Map<String, dynamic> toJson() => {
    'userId': userId,
    'username': username,
    'email': email,
    'avatarUrl': avatarUrl,
    'avatarGradient': avatarGradient,
    'firstName': firstName,
    'nameEmojis': nameEmojis,
    'lastUsedAt': lastUsedAt.toUtc().toIso8601String(),
  };

  factory AccountInfo.fromJson(Map<String, dynamic> json) {
    final rawId = json['userId'];
    final userId = rawId is int ? rawId : int.parse(rawId.toString());
    return AccountInfo(
      userId: userId,
      username: json['username']?.toString() ?? '',
      email: json['email']?.toString(),
      avatarUrl: json['avatarUrl']?.toString(),
      avatarGradient: json['avatarGradient']?.toString(),
      firstName: json['firstName']?.toString(),
      nameEmojis: json['nameEmojis'] is List
          ? (json['nameEmojis'] as List).whereType<String>().take(1).toList()
          : const [],
      lastUsedAt:
          DateTime.tryParse(json['lastUsedAt']?.toString() ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }
}

class AccountService {
  static const int maxAccounts = 5;
  static const String _accountsListKey = 'xaneo_accounts_list';
  static const String _activeUserIdKey = 'xaneo_active_user_id_v2';
  static const String _migrationKey = 'xaneo_accounts_secure_migrated_v2';

  static final AccountService _instance = AccountService._internal();
  factory AccountService() => _instance;
  AccountService._internal();

  final SecureSessionStorage _secureStorage = SecureSessionStorage();
  Future<void>? _migration;

  Future<void> _ensureMigrated() {
    return _migration ??= _migrateLegacyAccounts();
  }

  Future<void> _migrateLegacyAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_migrationKey) == true) return;

    final raw = prefs.getString(_accountsListKey);
    final metadata = <AccountInfo>[];
    final legacyActiveAccess =
        prefs.getString('xaneo_access_token') ??
        (await _secureStorage.readActiveSession())?.accessToken;
    int? activeUserId;

    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is! Map) continue;
            final json = Map<String, dynamic>.from(item);
            try {
              final account = AccountInfo.fromJson(json);
              if (account.userId <= 0 || account.username.isEmpty) continue;
              final secrets = SessionSecrets(
                accessToken: json['accessToken']?.toString() ?? '',
                refreshToken: json['refreshToken']?.toString() ?? '',
                x25519Private: json['x25519Private']?.toString() ?? '',
                ed25519Private: json['ed25519Private']?.toString() ?? '',
              );
              if (secrets.isComplete) {
                await _secureStorage.writeAccountSession(
                  account.userId,
                  secrets,
                );
                if (legacyActiveAccess != null &&
                    secrets.accessToken == legacyActiveAccess) {
                  activeUserId = account.userId;
                }
              }
              metadata.add(account);
            } catch (error) {
              Logger.warning(
                'AccountService',
                'Skipping malformed legacy account during migration: $error',
              );
            }
          }
        }
      } catch (error) {
        Logger.warning(
          'AccountService',
          'Legacy account list migration failed: $error',
        );
        rethrow;
      }
    }

    await prefs.setString(
      _accountsListKey,
      jsonEncode(metadata.map((account) => account.toJson()).toList()),
    );
    if (activeUserId != null) {
      await prefs.setInt(_activeUserIdKey, activeUserId);
    }
    await prefs.setBool(_migrationKey, true);
  }

  Future<List<AccountInfo>> getAccounts() async {
    await _ensureMigrated();
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_accountsListKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final accounts = <AccountInfo>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        try {
          accounts.add(AccountInfo.fromJson(Map<String, dynamic>.from(item)));
        } catch (error) {
          Logger.warning(
            'AccountService',
            'Ignoring malformed account: $error',
          );
        }
      }
      accounts.sort((a, b) => b.lastUsedAt.compareTo(a.lastUsedAt));
      return accounts;
    } catch (error) {
      Logger.warning(
        'AccountService',
        'Failed to read account metadata: $error',
      );
      return [];
    }
  }

  Future<int?> getActiveUserId() async {
    await _ensureMigrated();
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_activeUserIdKey);
  }

  Future<void> _saveAccounts(List<AccountInfo> accounts) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _accountsListKey,
      jsonEncode(accounts.map((account) => account.toJson()).toList()),
    );
  }

  Future<bool> saveCurrentAccount(
    Map<String, dynamic> profile, {
    String? deviceGrant,
  }) async {
    await _ensureMigrated();
    final activeSecrets = await _secureStorage.readActiveSession();
    if (activeSecrets == null || !activeSecrets.isComplete) {
      Logger.warning(
        'AccountService',
        'Cannot save current account: active secure session is incomplete',
      );
      return false;
    }

    final rawUserId = profile['id'];
    final userId = rawUserId is int
        ? rawUserId
        : int.tryParse(rawUserId?.toString() ?? '');
    final username = profile['username']?.toString() ?? '';
    if (userId == null || userId <= 0 || username.isEmpty) return false;

    final accounts = await getAccounts();
    final exists = accounts.any((item) => item.userId == userId);
    if (!exists && accounts.length >= maxAccounts) return false;

    final avatarUrl = profile['avatar_url']?.toString().trim();
    final account = AccountInfo(
      userId: userId,
      username: username,
      email: profile['email']?.toString(),
      avatarUrl: avatarUrl?.isNotEmpty == true
          ? avatarUrl
          : profile['avatar']?.toString(),
      avatarGradient: profile['avatar_gradient']?.toString(),
      firstName:
          profile['first_name']?.toString() ?? profile['realname']?.toString(),
      nameEmojis: profile['name_emojis'] is List
          ? (profile['name_emojis'] as List).whereType<String>().take(1).toList()
          : const [],
      lastUsedAt: DateTime.now().toUtc(),
    );

    accounts.removeWhere((item) => item.userId == userId);
    accounts.insert(0, account);
    final previous = await _secureStorage.readAccountSession(userId);
    await _secureStorage.writeAccountSession(
      userId,
      activeSecrets.copyWith(
        deviceGrant: deviceGrant ?? previous?.deviceGrant ?? '',
      ),
    );
    await _saveAccounts(accounts.take(maxAccounts).toList());
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_activeUserIdKey, userId);
    return true;
  }

  Future<List<AccountInfo>> getSavedLoginAccounts() async {
    final available = <AccountInfo>[];
    for (final account in await getAccounts()) {
      final secrets = await _secureStorage.readAccountSession(account.userId);
      if (secrets != null &&
          secrets.x25519Private.isNotEmpty &&
          secrets.deviceGrant?.isNotEmpty == true) {
        available.add(account);
      }
    }
    return available;
  }

  Future<ApiResponse> quickLogin(
    AccountInfo account, {
    String? challengeId,
    String? code,
  }) async {
    final saved = await _secureStorage.readAccountSession(account.userId);
    final grant = saved?.deviceGrant;
    if (saved == null ||
        saved.x25519Private.isEmpty ||
        grant == null ||
        grant.isEmpty) {
      return ApiResponse(success: false);
    }

    final response = await ApiService().quickLogin(
      grant,
      challengeId: challengeId,
      code: code,
    );
    final data = response.data;
    if (data?['requires_2fa'] == true || !response.success) return response;
    final profile = data?['user_info'];
    final access = data?['access'];
    final refresh = data?['refresh'];
    final replacement = data?['device_grant'];
    if (data?['success'] != true ||
        profile is! Map ||
        profile['id']?.toString() != '${account.userId}' ||
        access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty ||
        replacement is! String ||
        replacement.isEmpty) {
      return ApiResponse(success: false);
    }
    final prepared = saved.copyWith(
      accessToken: access,
      refreshToken: refresh,
      deviceGrant: replacement,
    );
    await _activateAccount(account.userId, prepared);
    return response;
  }

  Future<void> expireActiveSession() async {
    await _ensureMigrated();
    await ApiService().clearExpiredSession();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_activeUserIdKey);
  }

  Future<void> _activateAccount(int userId, SessionSecrets secrets) async {
    await ApiService().beginSessionCommit();
    try {
      await _secureStorage.writeAccountSession(userId, secrets);
      await _secureStorage.writeActiveSession(secrets);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_activeUserIdKey, userId);
      await CryptoService().clearKeys(keepStoredKeys: true);
      await CryptoService().loadKeysFromLocalStorage();
      await ApiService().clearCookies();
    } finally {
      ApiService().endSessionCommit();
    }
  }

  /// Validates the target credentials before publishing them as active.
  Future<bool> switchAccount(int userId) async {
    await _ensureMigrated();
    final accounts = await getAccounts();
    AccountInfo? target;
    for (final account in accounts) {
      if (account.userId == userId) {
        target = account;
        break;
      }
    }
    if (target == null) return false;

    final stored = await _secureStorage.readAccountSession(userId);
    if (stored == null || !stored.isComplete) return false;

    final refreshed = await ApiService().refreshCredentials(
      stored.refreshToken,
    );
    if (refreshed == null) return false;
    final prepared = stored.copyWith(
      accessToken: refreshed.accessToken,
      refreshToken: refreshed.refreshToken,
    );
    final profile = await ApiService().getProfileWithAccessToken(
      prepared.accessToken,
    );
    if (!profile.success || profile.data?['id']?.toString() != '$userId') {
      return false;
    }

    await _activateAccount(userId, prepared);
    accounts.removeWhere((item) => item.userId == userId);
    accounts.insert(
      0,
      AccountInfo(
        userId: target.userId,
        username: target.username,
        email: target.email,
        avatarUrl: target.avatarUrl,
        avatarGradient: target.avatarGradient,
        firstName: target.firstName,
        nameEmojis: profile.data?['name_emojis'] is List
            ? (profile.data!['name_emojis'] as List).whereType<String>().take(1).toList()
            : target.nameEmojis,
        lastUsedAt: DateTime.now().toUtc(),
      ),
    );
    await _saveAccounts(accounts);
    return true;
  }

  Future<void> restoreAccount(int? userId) async {
    if (userId == null) return;
    final secrets = await _secureStorage.readAccountSession(userId);
    if (secrets == null) return;
    await ApiService().beginSessionCommit();
    try {
      await _secureStorage.writeActiveSession(secrets);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_activeUserIdKey, userId);
      await CryptoService().loadKeysFromLocalStorage();
    } finally {
      ApiService().endSessionCommit();
    }
  }

  Future<void> removeAccount(int userId, {bool revoke = true}) async {
    await _ensureMigrated();
    final secrets = await _secureStorage.readAccountSession(userId);
    final grant = secrets?.deviceGrant;
    if (grant != null && grant.isNotEmpty) {
      final revoked = await ApiService().revokeDeviceGrant(grant);
      if (!revoked && revoke) throw StateError('DEVICE_GRANT_REVOKE_FAILED');
    }
    if (revoke && secrets != null && secrets.refreshToken.isNotEmpty) {
      final revoked = await ApiService().revokeRefreshToken(
        secrets.refreshToken,
      );
      if (!revoked) {
        throw StateError('REFRESH_TOKEN_REVOKE_FAILED');
      }
    }
    final accounts = await getAccounts();
    accounts.removeWhere((item) => item.userId == userId);
    await _saveAccounts(accounts);
    await _secureStorage.deleteAccountSession(userId);
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getInt(_activeUserIdKey) == userId) {
      await prefs.remove(_activeUserIdKey);
    }
  }

  Future<void> updateAccessToken(
    String previousRefreshToken,
    String newAccessToken, [
    String? newRefreshToken,
  ]) async {
    final activeUserId = await getActiveUserId();
    if (activeUserId == null) return;
    final stored = await _secureStorage.readAccountSession(activeUserId);
    if (stored == null || stored.refreshToken != previousRefreshToken) return;
    await _secureStorage.writeAccountSession(
      activeUserId,
      stored.copyWith(
        accessToken: newAccessToken,
        refreshToken: newRefreshToken,
      ),
    );
  }
}
