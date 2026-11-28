import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/providers/scale_provider.dart';
import '../lib/providers/theme_provider.dart';
import '../lib/widgets/base_custom_modal.dart';
import '../lib/widgets/emoji_picker_panel.dart';
import '../lib/widgets/xb_markdown_composer.dart';
import '../lib/widgets/xb_markdown_text.dart';
import '../lib/widgets/xb_personalization.dart';
import '../lib/widgets/xb_reaction_picker.dart';
import '../lib/widgets/xb_todos.dart';

const uuid = '01234567-9876-1234-abcd-123456789abc';
const token = '[xe:$uuid]';

Dio fixture(
  void Function(RequestOptions, RequestInterceptorHandler) onRequest,
) =>
    Dio(BaseOptions(baseUrl: 'https://xaneo.example/api/v1/'))
      ..interceptors.add(InterceptorsWrapper(onRequest: onRequest));

void reply(
  RequestOptions request,
  RequestInterceptorHandler handler,
  Object body, {
  int statusCode = 200,
}) {
  handler.resolve(
    Response(requestOptions: request, statusCode: statusCode, data: body),
  );
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('the chat emoji panel opens XB packs and inserts an asset', (
    tester,
  ) async {
    var packRequests = 0;
    var mediaRequests = 0;
    final api = fixture((request, handler) {
      final path = request.uri.path;
      if (path.endsWith('/packs/')) {
        packRequests++;
        reply(request, handler, {
          'custom_emoji_allowed': true,
          'packs': [
            {'id': uuid, 'kind': 'emoji', 'title': 'Яркие эмодзи'},
          ],
        });
      } else if (path.endsWith('/packs/$uuid/')) {
        reply(request, handler, {
          'assets': [
            {'id': uuid, 'name': 'Искра'},
          ],
        });
      } else {
        expect(path, '/api/expressions/media/$uuid/');
        mediaRequests++;
        reply(request, handler, base64Decode(
          'UklGRjIAAABXRUJQVlA4ICYAAACQAQCdASoCAAIAAgA0JaACdLoAA5gA/vDo9/uDM+rscPm+x7McAA==',
        ));
      }
    });
    final controller = TextEditingController(text: 'ab');
    final focus = FocusNode();
    final anchor = GlobalKey();
    addTearDown(controller.dispose);
    addTearDown(focus.dispose);
    controller.selection = const TextSelection.collapsed(offset: 1);

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
              key: anchor,
              onPressed: () => showEmojiPickerPanel(
                context: context,
                anchorKey: anchor,
                controller: controller,
                focusNode: focus,
                isDark: false,
                xbDio: api,
              ),
              child: const Text('Open emoji'),
            ),
        ),
      ),
    ));
    await tester.tap(find.text('Open emoji'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    expect(packRequests, 0);

    await tester.tap(find.text('XB'));
    await tester.pumpAndSettle();
    expect(packRequests, 1);
    await tester.enterText(find.byType(TextField), 'Яркие');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Яркие эмодзи'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Искра'), findsOneWidget);
    expect(mediaRequests, 1);
    expect(find.byType(Image), findsOneWidget);

    await tester.tap(find.byTooltip('Искра'));
    await tester.pumpAndSettle();
    expect(controller.text, 'a${token}b');
  });

  testWidgets('name emoji picker opens while waiting and retries in place', (
    tester,
  ) async {
    final requests = <(RequestOptions, RequestInterceptorHandler)>[];
    List<String>? saved;
    String? userId;
    final api = fixture((request, handler) {
      expect(request.uri.path, '/api/expressions/name/');
      if (request.method == 'GET') {
        requests.add((request, handler));
      } else {
        expect(request.data, {'ids': ['✨']});
        reply(request, handler, {'user_id': 42, 'ids': ['✨']});
      }
    });

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ScaleProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showXbNameEmojiEditor(
                  context,
                  api,
                  onSaved: (id, values) {
                    userId = id;
                    saved = values;
                  },
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    expect(requests, hasLength(1));
    expect(find.text('Эмодзи рядом с именем'), findsOneWidget);
    expect(find.text('Загружаем эмодзи…'), findsOneWidget);
    expect(find.text('Убрать эмодзи'), findsNothing);

    final (firstRequest, firstHandler) = requests.single;
    reply(firstRequest, firstHandler, {}, statusCode: 503);
    await tester.pumpAndSettle();
    expect(find.text('Не удалось загрузить эмодзи.'), findsOneWidget);
    await tester.tap(find.text('Повторить'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(requests, hasLength(2));
    expect(find.text('Загружаем эмодзи…'), findsOneWidget);

    final (secondRequest, secondHandler) = requests.last;
    reply(secondRequest, secondHandler, {'free_emojis': ['✨'], 'allowed': false});
    await tester.pumpAndSettle();
    expect(find.text('Загружаем эмодзи…'), findsNothing);
    expect(find.text('Выбрать из наборов XB'), findsNothing);
    await tester.tap(find.text('✨'));
    await tester.pumpAndSettle();

    expect(userId, '42');
    expect(saved, ['✨']);
    expect(find.text('Эмодзи рядом с именем'), findsNothing);
  });

  test(
    'authorization sends deduplicated IDs and only the encrypted message',
    () async {
      var requests = 0;
      final api = fixture((request, handler) {
        requests++;
        expect(request.uri.path, '/api/expressions/authorize/');
        expect(request.data, {
          'ids': [uuid],
          'encrypted_text': 'sealed',
          'chat_id': 'group_42',
          'send_at': '2099-02-01T00:00:00.000Z',
        });
        reply(request, handler, {
          'authorized': [uuid],
        });
      });
      await authorizeXbEmojis(
        api,
        text: 'plain',
        cipher: 'sealed',
        chatId: 'group_42',
      );
      await authorizeXbEmojis(
        api,
        text: 'plain $token $token',
        cipher: 'sealed',
        chatId: 'group_42',
        sendAt: DateTime.utc(2099, 2, 1),
      );
      expect(requests, 1);
    },
  );

  test(
    'task labels and permissions use the assignments received from the server',
    () {
      final items = [
        (text: 'Buy milk', assigneeId: 42, assigneeName: 'Ada'),
        (text: 'Feed the cat', assigneeId: null, assigneeName: null),
      ];
      final config = xbTodoConfig(items);
      expect(config, {
        'items': [
          {'assignee_id': 42},
          {'assignee_id': null},
        ],
      });
      expect(jsonEncode(config), isNot(contains('Buy milk')));
      final assignee = xbTodoAssignee({'0': 42}, 0)!;
      expect(
        xbTodoLabel(
          {'assignee_id': 777, 'assignee_name': 'Spoof'},
          assignee,
          '7',
        ),
        'Назначено участнику',
      );
      expect(xbTodoLabel({}, assignee, '42'), 'Назначено тебе');
    },
  );

  testWidgets('desktop appearance keeps a live preview beside the controls', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1100, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final peerApi = fixture((request, handler) {
      expect(request.uri.path, '/api/xb/chat-appearance/17/');
      reply(request, handler, {
        'appearance': {
          'enabled': true,
          'background_url': '//other.example/cover.webp',
          'colors': {'background': '#101418'},
        },
      });
    });
    expect(xbAppearanceMediaUri(peerApi, '//other.example/cover.webp'), isNull);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: XbPeerDecoration(dio: peerApi, userId: '17'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(DecoratedBox), findsWidgets);
    expect(find.byType(Image), findsNothing);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);

    final api = fixture(
      (request, handler) => reply(request, handler, {
        'can_edit': true,
        'appearance': {
          'enabled': true,
          'colors': <String, String>{},
          'texts': <String, String>{},
          'profile': <String, dynamic>{},
        },
      }),
    );
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider(create: (_) => ScaleProvider()),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showXbAppearanceEditor(context, api),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(
      find.byWidgetPredicate((widget) => widget is BaseCustomModal),
      findsOneWidget,
    );
    final controls = find.text('Показывать оформление чата');
    final preview = find.text('Предпросмотр');
    expect(
      tester.getTopLeft(preview).dx,
      greaterThan(tester.getTopLeft(controls).dx),
    );
    await tester.tap(find.text('Пустой чат'));
    await tester.pumpAndSettle();
    expect(find.text('Нет сообщений'), findsOneWidget);
    await tester.tap(find.text('Тексты чата'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Приветствие'),
      'Новый заголовок',
    );
    await tester.pumpAndSettle();
    expect(find.text('Новый заголовок'), findsNWidgets(2));
  });

  testWidgets(
    'Markdown shows the authorized inline emoji scoped to its message',
    (tester) async {
      final reads = <Uri>[];
      final api = fixture((request, handler) {
        reads.add(request.uri);
        reply(request, handler, <int>[], statusCode: 403);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: XbMarkdownText(
              text:
                  '# Title\n\nHi $token\n\n![alt](https://foreign.example/pic.png)',
              style: const TextStyle(fontSize: 14),
              dio: api,
              messageId: '27',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(XbReactionGlyph), findsOneWidget);
      expect(find.text('alt'), findsOneWidget);
      expect(reads.single.path, '/api/expressions/media/$uuid/');
      expect(reads.single.queryParameters, {'kind': 'emoji', 'message': '27'});
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'Markdown toolbar appends formatting and returns the updated draft',
    (tester) async {
      final api = fixture(
        (request, handler) => reply(request, handler, {'is_active': true}),
      );
      await tester.binding.setSurfaceSize(const Size(1100, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      XbMarkdownResult? result;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ScaleProvider()),
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async =>
                      result = await showXbMarkdownComposer(context, api, ''),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate((widget) => widget is BaseCustomModal),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsNothing);
      await tester.tap(find.byTooltip('Заголовок'));
      await tester.pumpAndSettle();
      expect(find.text('Предпросмотр'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Заголовок'), findsOneWidget);
      await tester.tap(find.text('Вставить в черновик'));
      await tester.pumpAndSettle();
      expect(result, (text: '\n## Заголовок\n', send: false));

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '**готово**');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отправить'));
      await tester.pumpAndSettle();
      expect(result, (text: '**готово**', send: true));
    },
  );
}
