enum PollMode { single, multiple, quiz }

typedef PollOption = ({String id, String text});

class PollDraft {
  const PollDraft({
    required this.question,
    required this.options,
    required this.mode,
    required this.isAnonymous,
    required this.requiresConfirmation,
    this.correctOptionId,
    this.explanation = '',
  });

  final String question;
  final List<PollOption> options;
  final PollMode mode;
  final bool isAnonymous;
  final bool requiresConfirmation;
  final String? correctOptionId;
  final String explanation;

  factory PollDraft.fromContent(
    Map<String, dynamic> content, {
    Map<String, dynamic> state = const {},
  }) {
    bool flag(String key, {bool fallback = false}) =>
        (state[key] ?? content[key] ?? fallback) == true;
    final rawOptions = content['options'];
    final options = rawOptions is List ? rawOptions.whereType<Map>() : <Map>[];
    return PollDraft(
      question: content['question']?.toString() ?? '',
      options: [
        for (final option in options)
          if (option['id'] != null)
            (
              id: option['id'].toString(),
              text: option['text']?.toString() ?? '',
            ),
      ],
      mode: flag('is_quiz')
          ? PollMode.quiz
          : flag('is_multiple_choice')
          ? PollMode.multiple
          : PollMode.single,
      isAnonymous: flag('is_anonymous', fallback: true),
      requiresConfirmation: flag('requires_confirmation'),
      correctOptionId: content['correct_option_id']?.toString(),
      explanation: content['explanation']?.toString() ?? '',
    );
  }

  Map<String, dynamic> get _settings => {
    'is_multiple_choice': mode == PollMode.multiple,
    'is_quiz': mode == PollMode.quiz,
    'is_anonymous': isAnonymous,
    'requires_confirmation': requiresConfirmation,
    if (mode == PollMode.quiz) 'correct_option_id': correctOptionId,
  };

  Map<String, dynamic> toConfig() => {
    ..._settings,
    'options': [
      for (final option in options) {'id': option.id},
    ],
  };

  Map<String, dynamic> toContent() => {
    ..._settings,
    'type': 'poll',
    'question': question,
    'is_native': true,
    'options': [
      for (final option in options) {'id': option.id, 'text': option.text},
    ],
    if (mode == PollMode.quiz) 'explanation': explanation,
  };
}
