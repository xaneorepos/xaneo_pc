import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xaneo/services/secure_session_storage.dart';
import 'package:xaneo/services/account_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'migrates legacy secrets once and removes their plaintext copies',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({
        'xaneo_access_token': 'access-token',
        'xaneo_refresh_token': 'refresh-token',
        'xsec2_x25519_private': 'x25519-private',
        'xsec2_ed25519_private': 'ed25519-private',
      });

      final storage = SecureSessionStorage();
      final migrated = await storage.readActiveSession();

      expect(migrated?.accessToken, 'access-token');
      expect(migrated?.refreshToken, 'refresh-token');
      expect(migrated?.x25519Private, 'x25519-private');
      expect(migrated?.ed25519Private, 'ed25519-private');

      final preferences = await SharedPreferences.getInstance();
      expect(preferences.containsKey('xaneo_access_token'), isFalse);
      expect(preferences.containsKey('xaneo_refresh_token'), isFalse);
      expect(preferences.containsKey('xsec2_x25519_private'), isFalse);
      expect(preferences.containsKey('xsec2_ed25519_private'), isFalse);
      expect(preferences.getBool('xaneo_secure_active_migrated_v2'), isTrue);
    },
  );
  test(
    'expiring the active session preserves saved grant and private keys',
    () async {
      FlutterSecureStorage.setMockInitialValues({});
      SharedPreferences.setMockInitialValues({
        'xaneo_secure_active_migrated_v2': true,
      });

      final storage = SecureSessionStorage();
      final accounts = AccountService();
      await storage.writeActiveSession(
        const SessionSecrets(
          accessToken: 'access',
          refreshToken: 'refresh',
          x25519Private: 'x25519',
          ed25519Private: 'ed25519',
        ),
      );
      final profile = {'id': 42, 'username': 'saved_user'};
      expect(
        await accounts.saveCurrentAccount(profile, deviceGrant: 'saved-grant'),
        isTrue,
      );
      expect(await accounts.saveCurrentAccount(profile), isTrue);

      await accounts.expireActiveSession();

      expect(await storage.readActiveSession(), isNull);
      expect(await accounts.getActiveUserId(), isNull);
      final account = (await accounts.getSavedLoginAccounts()).single;
      expect(account.userId, 42);
      final saved = await storage.readAccountSession(42);
      expect(saved?.deviceGrant, 'saved-grant');
      expect(saved?.x25519Private, 'x25519');
      expect(saved?.ed25519Private, 'ed25519');
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString('xaneo_accounts_list'),
        isNot(contains('saved-grant')),
      );
    },
  );
}
