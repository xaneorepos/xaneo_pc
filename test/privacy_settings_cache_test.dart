import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo_dropdown/xaneo_dropdown.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xaneo/l10n/app_localizations.dart';
import 'package:xaneo/providers/scale_provider.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/services/api_service.dart';
import 'package:xaneo/services/privacy_settings_state.dart';
import 'package:xaneo/widgets/xaneo_settings_modal.dart';

void main() {
  testWidgets(
    'privacy shows cached choices and preserves edits during refresh',
    (tester) async {
      await tester.runAsync(() async {
        final font = FontLoader('Inter')
          ..addFont(rootBundle.load('assets/fonts/Inter-Regular.ttf'));
        await font.load();
      });
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final cache = PrivacySettingsState(ApiService.baseUrl, '42')
        ..applySnapshot({'who_can_message': 'contacts'});
      await cache.writeCache();
      final otherAccount = PrivacySettingsState(ApiService.baseUrl, '43');
      await otherAccount.readCache();
      expect(otherAccount['who_can_message'], isNull);

      final reply = Completer<void>();
      final saved = <Map<String, dynamic>>[];
      final dio = ApiService().dio;
      final interceptor = InterceptorsWrapper(
        onRequest: (request, handler) async {
          final Map<String, dynamic> data;
          if (!request.path.endsWith('/user/privacy-settings/')) {
            data = {'id': 42, 'username': 'ada'};
          } else if (request.method == 'PATCH') {
            saved.add(Map<String, dynamic>.from(request.data as Map));
            data = {'who_can_message': 'nobody', 'who_can_call': 'contacts'};
          } else {
            await reply.future;
            data = {'who_can_message': 'all', 'who_can_call': 'contacts'};
          }
          handler.resolve(
            Response(requestOptions: request, statusCode: 200, data: data),
          );
        },
      );
      dio.interceptors.add(interceptor);
      addTearDown(() => dio.interceptors.remove(interceptor));
      await tester.binding.setSurfaceSize(const Size(1024, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ScaleProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            locale: const Locale('en'),
            theme: ThemeData(fontFamily: 'Inter'),
            home: XaneoSettingsModal(
              currentUser: {'id': 42, 'username': 'ada'},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final privacy = find.text('Privacy');
      await tester.ensureVisible(privacy);
      await tester.pumpAndSettle();
      await tester.tap(privacy);
      await tester.pumpAndSettle();

      final controls = find.byType(XaneoCustomDropdown<String?>);
      XaneoCustomDropdown<String?> control(int index) =>
          tester.widget<XaneoCustomDropdown<String?>>(controls.at(index));
      expect(control(0).value, 'contacts');
      expect(control(1).value, isNull);
      control(0).onChanged!('nobody');
      await tester.pump();
      reply.complete();
      await tester.pumpAndSettle();
      expect(control(0).value, 'nobody');
      expect(control(1).value, 'contacts');

      final save = find.text('Save');
      await tester.ensureVisible(save);
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(saved.single, {'who_can_message': 'nobody'});
      final reopened = PrivacySettingsState(ApiService.baseUrl, '42');
      await reopened.readCache();
      expect(reopened['who_can_message'], 'nobody');
      expect(reopened['who_can_call'], 'contacts');
    },
  );
}
