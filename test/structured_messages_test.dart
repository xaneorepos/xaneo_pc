import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo_dropdown/xaneo_dropdown.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:xaneo/models/chat/poll_draft.dart';
import 'package:xaneo/providers/scale_provider.dart';
import 'package:xaneo/providers/theme_provider.dart';
import 'package:xaneo/widgets/xb_feature_modal.dart';
import 'package:xaneo/widgets/xb_poll_composer.dart';
import 'package:xaneo/widgets/xb_structured_cards.dart';
import 'package:xaneo/widgets/xb_todos.dart';

void main() {
  test('poll metadata contains IDs and settings without encrypted text', () {
    const draft = PollDraft(
      question: 'Private question',
      options: [(id: '0', text: 'First'), (id: '7', text: 'Second')],
      mode: PollMode.quiz,
      isAnonymous: true,
      requiresConfirmation: true,
      correctOptionId: '7',
      explanation: 'Private explanation',
    );
    expect(draft.toConfig(), {
      'is_multiple_choice': false,
      'is_quiz': true,
      'is_anonymous': true,
      'requires_confirmation': true,
      'correct_option_id': '7',
      'options': [
        {'id': '0'},
        {'id': '7'},
      ],
    });
    expect(
      PollDraft.fromContent(draft.toContent()).explanation,
      draft.explanation,
    );
    expect(PollDraft.fromContent({}).isAnonymous, isTrue);
  });

  test('to-do edits preserve source indices and use server assignee IDs', () {
    final draft = XbTodoDraft.fromContent(
      {
        'title': 'Tasks',
        'items': [
          {'text': 'Shared', 'assignee_id': 42},
          {'text': 'Mine', 'assignee_id': 7, 'assignee_name': 'Ada'},
          {'text': 'Other', 'assignee_id': 9, 'assignee_name': 'Lin'},
        ],
      },
      {'1': 7, '2': 9},
    );
    expect(draft.items.first.assigneeId, isNull);
    expect(draft.items[1].assigneeName, 'Ada');
    expect(xbTodoGroups({'1': 7, '2': 9}, 3, '7').keys, [7, 9, null]);
    expect(draft.toConfig(), {
      'items': [
        {'source_index': 0, 'assignee_id': null},
        {'source_index': 1, 'assignee_id': 7},
        {'source_index': 2, 'assignee_id': 9},
      ],
    });
  });

  testWidgets(
    'poll editing uses the shared feature modal and locks voted settings',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final saved = <PollDraft>[];
      const original = PollDraft(
        question: 'Old question',
        options: [(id: '0', text: 'First'), (id: '4', text: 'Second')],
        mode: PollMode.quiz,
        isAnonymous: true,
        requiresConfirmation: true,
        correctOptionId: '4',
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => ThemeProvider()),
            ChangeNotifierProvider(create: (_) => ScaleProvider()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => CreatePollModal.show(
                    context,
                    initial: original,
                    hasVotes: true,
                    onSave: (draft) async {
                      saved.add(draft);
                      return null;
                    },
                  ),
                  child: const Text('Open poll'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open poll'));
      await tester.pumpAndSettle();
      expect(find.byType(XbFeatureContent), findsOneWidget);
      expect(
        tester
            .widget<XaneoCustomDropdown<PollMode>>(
              find.byType(XaneoCustomDropdown<PollMode>),
            )
            .onChanged,
        isNull,
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Old question'),
        'New question',
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(saved.single.question, 'New question');
      expect(saved.single.toConfig(), original.toConfig());
    },
  );

  testWidgets(
    'a confirmed poll sends the full ballot and hides anonymous voters',
    (tester) async {
      final ballots = <Map<String, dynamic>>[];
      const draft = PollDraft(
        question: 'Pick one or more',
        options: [(id: '0', text: 'First'), (id: '1', text: 'Second')],
        mode: PollMode.multiple,
        isAnonymous: true,
        requiresConfirmation: true,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: XbPollCard(
              poll: draft,
              state: const {
                'recent_voters': {
                  '0': [
                    {'username': 'secret'},
                  ],
                },
              },
              counts: const {'0': 1, '1': 0},
              current: const {},
              content: 'ciphertext',
              scale: 1,
              foreground: Colors.black,
              buildAvatar: (_, name, _) => Text(name),
              vote: (ballot) async {
                ballots.add(ballot);
                return true;
              },
            ),
          ),
        ),
      );
      final confirm = find.text('Confirm selection');
      expect(find.text('secret'), findsNothing);
      expect(confirm, findsNothing);
      await tester.tap(find.text('First'));
      await tester.tap(find.text('Second'));
      await tester.pump();
      expect(ballots, isEmpty);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(ballots, [
        {
          'confirmed': true,
          'option_ids': ['0', '1'],
        },
      ]);
      expect(confirm, findsNothing);
    },
  );
}
