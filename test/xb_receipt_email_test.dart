import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xaneo/providers/scale_provider.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/services/api_service.dart';
import 'package:xaneo/widgets/xb_subscription_modal.dart';

void main() {
  testWidgets('XB uses confirmed profile email and accepts manual fallback', (
    tester,
  ) async {
    for (final verified in [true, false]) {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      final dio = ApiService().dio;
      final submittedEmails = <String>[];
      final interceptor = InterceptorsWrapper(
        onRequest: (request, handler) {
          final path = request.uri.path;
          final data = switch (path) {
            _ when path.endsWith('/user/profile/') => {
              'email': 'profile@example.test',
              'email_verified': verified,
            },
            _ when path.endsWith('/xb/subscription/checkout/') => {
              'order_id': 'xb_0123456789abcdef0123456789abcdef',
              'pay_url': null,
            },
            _ => {'checkout_available': true, 'receipt_email_required': true},
          };
          if (path.endsWith('/xb/subscription/checkout/')) {
            submittedEmails.add(
              (request.data as Map)['receipt_email'] as String,
            );
          }
          handler.resolve(
            Response(requestOptions: request, statusCode: 200, data: data),
          );
        },
      );
      dio.interceptors.add(interceptor);
      addTearDown(() => dio.interceptors.remove(interceptor));
      await tester.binding.setSurfaceSize(const Size(1024, 1400));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ScaleProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!,
            ),
            home: const XbSubscriptionModal(),
          ),
        ),
      );
      final buy = find.text('Get XB for 159 ₽');
      for (var frame = 0; frame < 20 && buy.evaluate().isEmpty; frame++) {
        await tester.pump(const Duration(milliseconds: 25));
      }
      expect(
        buy,
        findsOneWidget,
        reason: tester
            .widgetList<Text>(find.byType(Text))
            .map((text) => text.data)
            .join(' / '),
      );

      final field = find.byType(TextField);
      if (verified) {
        expect(field, findsNothing);
      } else {
        await tester.ensureVisible(field);
        expect(tester.widget<TextField>(field).controller!.text, isEmpty);
        await tester.enterText(field, 'manual@example.test');
      }
      await tester.ensureVisible(buy);
      await tester.tap(buy);
      await tester.pumpAndSettle();

      expect(submittedEmails, [
        verified ? 'profile@example.test' : 'manual@example.test',
      ]);
      await tester.pumpWidget(const SizedBox.shrink());
      dio.interceptors.remove(interceptor);
    }
    await tester.binding.setSurfaceSize(null);
  });
}
