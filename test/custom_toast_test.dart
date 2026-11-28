import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:xaneo/providers/appearance_provider.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/widgets/custom_toast.dart';

void main() {
  testWidgets('toast uses XNX colors for its type and active color scheme', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'appearance_notification_style': 'raven',
    });
    final theme = ThemeProvider();
    final appearance = AppearanceProvider();
    addTearDown(theme.dispose);
    addTearDown(appearance.dispose);

    late BuildContext page;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: theme),
          ChangeNotifierProvider.value(value: appearance),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              page = context;
              return const Scaffold();
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await theme.importXnx('''
{
  colors = {
    toast-success-text = "#aabbcc";
    toast-success-icon = "#abcdef";
  };
  schemes = {
    dark = { colors = {
      toast-success-bg = "#112233cc";
      toast-success-border = "#778899";
    }; };
    light = { colors = {
      toast-success-bg = "#ddeeff";
      toast-success-text = "#123456";
    }; };
  };
}
''');

    CustomToast.show(page, 'Saved', type: ToastType.success);
    await tester.pumpAndSettle();

    final label = find.text('Saved');
    expect(tester.widget<Text>(label).style?.color, const Color(0xFFAABBCC));
    expect(
      tester
          .widget<Icon>(find.byIcon(Icons.check_circle_outline_rounded))
          .color,
      const Color(0xFFABCDEF),
    );
    final decoration = find.ancestor(
      of: label,
      matching: find.byType(DecoratedBox),
    );
    final boxes = tester.widgetList<DecoratedBox>(decoration);
    expect(
      boxes.any(
        (box) =>
            (box.decoration as BoxDecoration).color == const Color(0xCC112233),
      ),
      isTrue,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is ColoredBox && widget.color == const Color(0xFF778899),
      ),
      findsOneWidget,
    );
    expect(find.byType(BackdropFilter), findsNothing);

    theme.setDarkMode(false);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(label).style?.color, const Color(0xFF123456));
    expect(
      boxes.any(
        (box) =>
            (box.decoration as BoxDecoration).color == const Color(0xFFDDEEFF),
      ),
      isTrue,
    );

    CustomToast.show(page, 'Unconfigured', type: ToastType.info);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.text('Saved'), findsNothing);

    CustomToast.show(
      page,
      'Authentication',
      type: ToastType.success,
      useXnx: false,
    );
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(
      tester.widget<Text>(find.text('Authentication')).style?.color,
      Colors.white,
    );
    CustomToast.hide();
    await tester.pumpAndSettle();
  });

  testWidgets('only the latest toast is inserted and it dismisses itself', (
    tester,
  ) async {
    late BuildContext page;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) {
            page = context;
            return const Scaffold();
          },
        ),
      ),
    );

    CustomToast.show(page, 'Old');
    CustomToast.show(page, 'Latest', type: ToastType.warning);
    await tester.pumpAndSettle();
    expect(find.text('Old'), findsNothing);
    expect(find.text('Latest'), findsOneWidget);
    expect(
      tester.widget<Icon>(find.byIcon(Icons.warning_amber_rounded)).color,
      Colors.white,
    );

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('Latest'), findsNothing);
  });
}
