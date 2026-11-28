import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/widgets/xb_markdown_text.dart';

String _renderedText(WidgetTester tester) => tester
    .widgetList<SelectableText>(find.byType(SelectableText))
    .map((widget) => widget.textSpan?.toPlainText() ?? widget.data ?? '')
    .join('\n');

void main() {
  testWidgets('Markdown keeps soft breaks and renders inline links', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: XbMarkdownText(
            text:
                'Первая строка\n[Ссылка](https://example.org) и **жирный текст**',
            style: TextStyle(color: Colors.white, fontSize: 14),
          ),
        ),
      ),
    );

    final text = _renderedText(tester);
    expect(text, contains('Первая строка\nСсылка'));
    expect(text, contains('жирный текст'));
    expect(text, isNot(contains('https://example.org')));
    expect(text, isNot(contains('**')));
  });

  testWidgets('a short table keeps the bubble and its timestamp compact', (
    tester,
  ) async {
    const bubble = ValueKey('message-bubble');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: AlignmentDirectional.topEnd,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 620),
              child: IntrinsicWidth(
                child: Column(
                  key: bubble,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const XbMarkdownText(
                      text:
                          '| Привет | Привет |\n| --- | --- |\n| как дела? | норм |',
                      style: TextStyle(fontSize: 16),
                    ),
                    const Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: Text('10:28'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    expect(tester.takeException(), isNull);
    expect(find.byType(Table), findsOneWidget);
    final width = tester.getSize(find.byKey(bubble)).width;
    expect(width, closeTo(tester.getSize(find.byType(Table)).width, 1));
    expect(width, lessThan(300));
  });

  testWidgets(
    'wide Markdown tables and fenced code scroll in a narrow bubble',
    (tester) async {
      const source = '''
| First column with a long name | Second column with a long name |
| --- | --- |
| value | other value |

```dart
final aVeryLongVariableNameThatDoesNotFitInTheChatBubble = true;
```
''';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 205),
                child: IntrinsicWidth(
                  child: const XbMarkdownText(
                    text: source,
                    style: TextStyle(color: Colors.white, fontSize: 14),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(Table), findsOneWidget);
      expect(_renderedText(tester), contains('aVeryLongVariableName'));
      final scrollViews = tester.widgetList<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(
        scrollViews.where(
          (view) =>
              view.scrollDirection == Axis.horizontal &&
              (view.controller?.position.maxScrollExtent ?? 0) > 0,
        ),
        hasLength(2),
      );
      final markdown = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
      expect(
        (markdown.styleSheet?.codeblockDecoration as BoxDecoration).color,
        const Color(0xFF151719),
      );
    },
  );
}
