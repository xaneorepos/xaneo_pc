import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xaneo/providers/scale_provider.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/services/api_service.dart';
import 'package:xaneo/widgets/xaneo_settings_modal.dart';
import 'package:xaneo/widgets/xb_subscription_modal.dart';

void main() {
  testWidgets('appearance has a stable settings entry and unlocks in place', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final dio = ApiService().dio;
    var active = false;
    var statusRequests = 0;
    var appearanceRequests = 0;
    final interceptor = InterceptorsWrapper(
      onRequest: (request, handler) {
        final path = request.uri.path;
        final Map<String, dynamic> data;
        if (path.endsWith('/xb/subscription/status/')) {
          statusRequests++;
          data = {
            'is_active': active,
            'active_until': active ? '2099-01-01T00:00:00Z' : null,
            'checkout_available': false,
          };
        } else if (path.endsWith('/xb/chat-appearance/')) {
          appearanceRequests++;
          data = {'can_edit': active, 'appearance': <String, dynamic>{}};
        } else {
          data = {'id': 42, 'first_name': 'Ada', 'username': 'ada'};
        }
        handler.resolve(
          Response(requestOptions: request, statusCode: 200, data: data),
        );
      },
    );
    dio.interceptors.add(interceptor);
    addTearDown(() => dio.interceptors.remove(interceptor));

    await tester.binding.setSurfaceSize(const Size(1024, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ScaleProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          home: XaneoSettingsModal(
            currentUser: {'id': 42, 'first_name': 'Ada', 'username': 'ada'},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final appearance = find.text('Chat and profile appearance');
    final editor = find.text('Чат и профиль');
    final save = find.text('Сохранить');
    expect(appearance, findsOneWidget);
    expect(statusRequests, 0);
    expect(appearanceRequests, 0);

    await tester.ensureVisible(appearance);
    await tester.pumpAndSettle();
    await tester.tap(appearance);
    await tester.pumpAndSettle();

    expect(editor, findsOneWidget);
    expect(appearanceRequests, 1);
    expect(find.text('Показывать оформление собеседников'), findsOneWidget);
    expect(save, findsNothing);

    final subscription = find.widgetWithText(FilledButton, 'XB Subscription');
    await tester.tap(subscription);
    await tester.pumpAndSettle();
    final purchaseModal = find.byType(XbSubscriptionModal);
    expect(purchaseModal, findsOneWidget);
    expect(statusRequests, 1);

    active = true;
    await tester.tap(
      find
          .descendant(
            of: purchaseModal,
            matching: find.byIcon(Icons.close_rounded),
          )
          .first,
    );
    await tester.pumpAndSettle();
    expect(editor, findsOneWidget);
    expect(appearanceRequests, 2);
    expect(save, findsOneWidget);
    expect(subscription, findsNothing);

    await tester.tap(find.text('Закрыть'));
    await tester.pumpAndSettle();
    expect(appearance, findsOneWidget);
  });
}
