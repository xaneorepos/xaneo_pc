import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/xb_subscription_localizations.dart';
import 'xb_subscription_modal.dart';
import 'xb_feature_modal.dart';
import 'xb_markdown_text.dart';

typedef XbMarkdownResult = ({String text, bool send});

Future<XbMarkdownResult?> showXbMarkdownComposer(
  BuildContext context,
  Dio dio,
  String draft,
) => showXbFeatureModal<XbMarkdownResult>(
  context,
  width: 920,
  builder: (_) => _MarkdownAccess(dio: dio, draft: draft),
);

class _MarkdownAccess extends StatefulWidget {
  const _MarkdownAccess({required this.dio, required this.draft});

  final Dio dio;
  final String draft;

  @override
  State<_MarkdownAccess> createState() => _MarkdownAccessState();
}

class _MarkdownAccessState extends State<_MarkdownAccess> {
  late Future<bool> _access = _loadAccess();

  Future<bool> _loadAccess() async {
    final response = await widget.dio.getUri<Map<String, dynamic>>(
      Uri.parse(
        widget.dio.options.baseUrl,
      ).resolve('/api/v1/xb/subscription/status/'),
    );
    if (response.statusCode != 200 || response.data == null) {
      throw StateError('Could not load XB status');
    }
    return response.data!['is_active'] == true;
  }

  void _retry() => setState(() {
    _access = _loadAccess();
  });

  Future<void> _openSubscription() async {
    await XbSubscriptionModal.show(context: context);
    if (mounted) _retry();
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
    future: _access,
    builder: (context, snapshot) {
      final loading = snapshot.connectionState != ConnectionState.done;
      if (!loading && snapshot.data == true) {
        return _MarkdownComposer(draft: widget.draft, dio: widget.dio);
      }
      final l10n = XbSubscriptionLocalizations.of(context);
      return XbFeatureContent(
        title: const Text('Редактор Markdown'),
        icon: Icons.description_outlined,
        content: SizedBox(
          width: 400,
          child: loading
              ? const Center(
                  heightFactor: 2,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(
                  snapshot.hasError
                      ? 'Не удалось проверить подписку XB.'
                      : 'Редактор Markdown доступен с активной XB.',
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
          if (!loading)
            FilledButton(
              onPressed: snapshot.hasError ? _retry : _openSubscription,
              child: Text(
                snapshot.hasError
                    ? 'Повторить'
                    : l10n.text('messenger.premium.menuTitle'),
              ),
            ),
        ],
      );
    },
  );
}

class _MarkdownComposer extends StatefulWidget {
  const _MarkdownComposer({required this.draft, required this.dio});

  final String draft;
  final Dio dio;

  @override
  State<_MarkdownComposer> createState() => _MarkdownComposerState();
}

class _MarkdownComposerState extends State<_MarkdownComposer> {
  late final _draft = TextEditingController(text: widget.draft);
  final _focus = FocusNode();
  bool _preview = false;

  bool _valid(String text) => text.trim().isNotEmpty && text.length <= 4096;

  void _submit({required bool send}) {
    if (_valid(_draft.text)) {
      Navigator.pop(context, (text: _draft.text, send: send));
    }
  }

  @override
  void dispose() {
    _draft.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _insert(String before, String after, String example) {
    final value = _draft.value;
    final selection = value.selection.isValid
        ? value.selection
        : TextSelection.collapsed(offset: value.text.length);
    final start = selection.start.clamp(0, value.text.length);
    final end = selection.end.clamp(start, value.text.length);
    final body = start == end ? example : value.text.substring(start, end);
    final text = value.text.replaceRange(start, end, '$before$body$after');
    _draft.value = TextEditingValue(
      text: text,
      selection: TextSelection(
        baseOffset: start + before.length,
        extentOffset: start + before.length + body.length,
      ),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textStyle =
        theme.textTheme.bodyMedium ?? const TextStyle(fontSize: 14);
    final source = CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): () =>
            _submit(send: true),
        const SingleActivator(LogicalKeyboardKey.enter, meta: true): () =>
            _submit(send: true),
      },
      child: TextField(
        controller: _draft,
        focusNode: _focus,
        minLines: 10,
        maxLines: 14,
        style: textStyle.copyWith(fontFamily: 'monospace'),
        decoration: const InputDecoration(
          border: OutlineInputBorder(),
          hintText: 'Сообщение',
        ),
      ),
    );
    Widget preview() => Container(
      width: double.infinity,
      constraints: const BoxConstraints(minHeight: 240),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.onSurface.withValues(alpha: .04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.dividerColor),
      ),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _draft,
        builder: (context, value, child) => XbMarkdownText(
          text: value.text.isEmpty
              ? 'Здесь появится ваше сообщение.'
              : value.text,
          style: textStyle,
          dio: widget.dio,
          draftEmojiPreview: true,
        ),
      ),
    );

    return XbFeatureContent(
      title: const Text('Редактор Markdown'),
      icon: Icons.description_outlined,
      content: SingleChildScrollView(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final split = constraints.maxWidth >= 580;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (split || !_preview)
                  Wrap(
                    children: [
                      for (final action in const [
                        ('Заголовок', Icons.title, '\n## ', '\n', 'Заголовок'),
                        ('Жирный', Icons.format_bold, '**', '**', 'текст'),
                        ('Курсив', Icons.format_italic, '*', '*', 'текст'),
                        ('Цитата', Icons.format_quote, '\n> ', '\n', 'Цитата'),
                        (
                          'Список',
                          Icons.format_list_bulleted,
                          '\n- ',
                          '\n',
                          'Пункт',
                        ),
                        (
                          'Нумерованный список',
                          Icons.format_list_numbered,
                          '\n1. ',
                          '\n',
                          'Пункт',
                        ),
                        (
                          'Ссылка',
                          Icons.link_rounded,
                          '[',
                          '](https://example.org)',
                          'ссылка',
                        ),
                        ('Блок кода', Icons.code, '\n```\n', '\n```\n', 'code'),
                        (
                          'Таблица',
                          Icons.table_chart_outlined,
                          '\n',
                          '\n',
                          '| Столбец | Значение |\n| --- | --- |\n| Пункт | 1 |',
                        ),
                      ])
                        IconButton(
                          tooltip: action.$1,
                          icon: Icon(action.$2),
                          onPressed: () =>
                              _insert(action.$3, action.$4, action.$5),
                        ),
                    ],
                  ),
                const SizedBox(height: 10),
                if (split)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _pane(context, 'Редактор', source)),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _pane(context, 'Предпросмотр', preview()),
                      ),
                    ],
                  )
                else ...[
                  Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: TextButton(
                      onPressed: () => setState(() => _preview = !_preview),
                      child: Text(_preview ? 'Редактировать' : 'Предпросмотр'),
                    ),
                  ),
                  if (_preview) preview() else source,
                ],
              ],
            );
          },
        ),
      ),
      actions: [
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _draft,
          builder: (context, value, child) => Text(
            '${value.text.length} / 4096',
            style: theme.textTheme.bodySmall?.copyWith(
              color: value.text.length > 4096 ? theme.colorScheme.error : null,
            ),
          ),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _draft,
          builder: (context, value, child) => FilledButton(
            onPressed: _valid(value.text) ? () => _submit(send: false) : null,
            child: const Text('Вставить в черновик'),
          ),
        ),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _draft,
          builder: (context, value, child) => FilledButton(
            onPressed: _valid(value.text) ? () => _submit(send: true) : null,
            child: const Text('Отправить'),
          ),
        ),
      ],
    );
  }

  Widget _pane(BuildContext context, String title, Widget child) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(title, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: 8),
      child,
    ],
  );
}
