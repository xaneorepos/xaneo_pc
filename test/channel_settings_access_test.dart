import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:xaneo/models/channel_settings_access.dart';
import 'package:xaneo/providers/scale_provider.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/widgets/edit_community_modal.dart';

void main() {
  test('the server grant distinguishes settings from posting', () {
    expect(ChannelSettingsAccess.fromApi({'can_post': true}).canOpen, isFalse);
    expect(
      ChannelSettingsAccess.fromApi({
        'settings_access': {'edit_info': true, 'manage_settings': false},
      }).editInfo,
      isTrue,
    );
    expect(ChannelSettingsAccess.fromApi({'is_admin': true}).canOpen, isFalse);
  });

  testWidgets('channel reactions wrap in a narrow window', (tester) async {
    await tester.binding.setSurfaceSize(const Size(405, 610));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ChangeNotifierProvider(create: (_) => ScaleProvider()),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: EditChannelModal(
              chatId: 'channel_42',
              data: {
                'name': 'Channel',
                'settings_access': {'edit_info': false, 'manage_settings': true},
                'advanced_settings': {
                  'reactions_enabled': true,
                  'allowed_reactions': ['👍', '🙌', '💎'],
                },
              },
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(FilterChip), findsWidgets);
    expect(find.text('💎'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
