import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo_dropdown/xaneo_dropdown.dart';

void main() {
  testWidgets('the selector can clear a value and dismiss without choosing', (
    tester,
  ) async {
    final changes = <String?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: XaneoCustomDropdown<String?>(
              value: 'group',
              options: const [(null, 'Not linked'), ('group', 'A group')],
              onChanged: changes.add,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('A group'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.check_rounded), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Not linked'), findsNothing);
    expect(changes, isEmpty);

    await tester.tap(find.text('A group'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not linked'));
    await tester.pumpAndSettle();
    expect(changes, [null]);
  });

  testWidgets('long menus near the bottom of a window can be scrolled', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 300));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final changes = <int>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.bottomRight,
            child: XaneoCustomDropdown<int>(
              value: 0,
              options: [for (var i = 0; i < 30; i++) (i, 'Member $i')],
              onChanged: changes.add,
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Member 0'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Member 29'), 170);
    await tester.tap(find.text('Member 29'));
    await tester.pumpAndSettle();
    expect(changes, [29]);
    expect(tester.takeException(), isNull);
  });
}
