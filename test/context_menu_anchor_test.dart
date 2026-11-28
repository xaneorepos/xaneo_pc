import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:xaneo/providers/scale_provider.dart';
import 'package:xaneo/widgets/custom_context_menu.dart';

void main() {
  testWidgets('the menu follows the composer edge using its actual height', (
    tester,
  ) async {
    const screen = Size(460, 360);
    await tester.binding.setSurfaceSize(screen);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Rect anchor = const Rect.fromLTWH(355, 286, 30, 48);
    int itemCount = 3;

    await tester.pumpWidget(
      ChangeNotifierProvider(
        create: (_) => ScaleProvider(),
        child: MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => CustomContextMenu.show(
                  context: context,
                  anchor: anchor,
                  items: [
                    for (var index = 0; index < itemCount; index++)
                      CustomContextMenuItem(
                        label: 'Action $index',
                        subtitle: index.isEven ? 'Description' : null,
                        onTap: () {},
                      ),
                  ],
                ),
                child: const Text('Open menu'),
              ),
            ),
          ),
        ),
      ),
    );
    final trigger = find.text('Open menu');
    final menu = find.byType(BackdropFilter);
    for (final count in [3, 1]) {
      itemCount = count;
      await tester.tap(trigger);
      await tester.pumpAndSettle();
      final rect = tester.getRect(menu);
      expect(anchor.top - rect.bottom, closeTo(7, 0.01));
      expect(rect.right, lessThanOrEqualTo(screen.width - 16));
      await tester.tapAt(const Offset(12, 200));
      await tester.pumpAndSettle();
      expect(menu, findsNothing);
    }

    anchor = const Rect.fromLTWH(355, 20, 30, 48);
    await tester.tap(trigger);
    await tester.pumpAndSettle();
    expect(tester.getRect(menu).top - anchor.bottom, closeTo(7, 0.01));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
