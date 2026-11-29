import 'package:flutter/material.dart';
import 'package:xaneo_dropdown/xaneo_dropdown.dart';

import '../l10n/structured_message_strings.dart';
import '../models/chat/poll_draft.dart';
import 'xb_feature_modal.dart';
import 'custom_toast.dart';

class CreatePollModal extends StatefulWidget {
  const CreatePollModal({
    super.key,
    this.initial,
    this.hasVotes = false,
    this.onSave,
  });

  final PollDraft? initial;
  final bool hasVotes;
  final Future<String?> Function(PollDraft)? onSave;

  static Future<PollDraft?> show(
    BuildContext context, {
    PollDraft? initial,
    bool hasVotes = false,
    Future<String?> Function(PollDraft)? onSave,
  }) => showXbFeatureModal<PollDraft>(
    context,
    builder: (_) =>
        CreatePollModal(initial: initial, hasVotes: hasVotes, onSave: onSave),
  );

  @override
  State<CreatePollModal> createState() => _CreatePollModalState();
}

class _CreatePollModalState extends State<CreatePollModal> {
  final _formKey = GlobalKey<FormState>();
  late final _options = <PollOption>[
    ...?widget.initial?.options,
    if (widget.initial == null) ...[(id: '0', text: ''), (id: '1', text: '')],
  ];
  late String _question = widget.initial?.question ?? '';
  late String _explanation = widget.initial?.explanation ?? '';
  late PollMode _mode = widget.initial?.mode ?? PollMode.single;
  late bool _anonymous = widget.initial?.isAnonymous ?? false;
  late bool _confirmation = widget.initial?.requiresConfirmation ?? false;
  late String? _correct = widget.initial?.correctOptionId;
  late int _nextOptionId = _options.fold(0, (next, option) {
    final id = int.tryParse(option.id);
    return id != null && id >= next ? id + 1 : next;
  });
  bool _saving = false;

  String _text(String key) => structuredMessageText(context, 'pollModal.$key');

  String _modeLabel(PollMode mode) => _text(mode.name);

  void _addOption() {
    String id;
    do {
      id = (_nextOptionId++).toString();
    } while (_options.any((option) => option.id == id));
    setState(() => _options.add((id: id, text: '')));
  }

  Future<void> _submit() async {
    if (_formKey.currentState?.validate() != true) return;
    final options = _options.where((option) => option.text.isNotEmpty).toList();
    final String? error;
    if (options.length < 2) {
      error = _text('minOptionsAlert');
    } else if (_mode == PollMode.quiz &&
        !options.any((option) => option.id == _correct)) {
      error = _text('correctRequired');
    } else {
      error = null;
    }
    if (error != null) {
      CustomToast.show(context, error, type: ToastType.warning);
      return;
    }

    final draft = PollDraft(
      question: _question,
      options: options,
      mode: _mode,
      isAnonymous: _anonymous,
      requiresConfirmation: _confirmation,
      correctOptionId: _correct,
      explanation: _explanation,
    );
    final save = widget.onSave;
    if (save == null) {
      Navigator.pop(context, draft);
      return;
    }

    setState(() => _saving = true);
    try {
      final error = await save(draft);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (error == null) {
        Navigator.pop(context, draft);
      } else {
        CustomToast.show(context, error, type: ToastType.error);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final locked = widget.hasVotes;
    return XbFeatureContent(
      title: Text(
        widget.initial == null
            ? _text('title')
            : structuredMessageText(context, 'edit.title'),
      ),
      icon: Icons.poll_outlined,
      content: SizedBox(
        width: 470,
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (locked) ...[
                  Text(structuredMessageText(context, 'structuredEdit.voted')),
                  const SizedBox(height: 14),
                ],
                TextFormField(
                  initialValue: _question,
                  enabled: !_saving,
                  decoration: InputDecoration(
                    labelText: _text('questionLabel'),
                  ),
                  validator: (value) => value?.trim().isNotEmpty == true
                      ? null
                      : _text('questionLabel'),
                  onChanged: (value) => _question = value.trim(),
                ),
                const SizedBox(height: 14),
                XaneoCustomDropdown<PollMode>(
                  value: _mode,
                  label: _text('mode'),
                  expanded: true,
                  options: [
                    for (final mode in PollMode.values)
                      (mode, _modeLabel(mode)),
                  ],
                  onChanged: locked || _saving
                      ? null
                      : (mode) => setState(() => _mode = mode),
                ),
                const SizedBox(height: 14),
                Text(
                  _mode == PollMode.quiz
                      ? _text('quizHint')
                      : _text('optionsLabel'),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                const SizedBox(height: 8),
                for (var index = 0; index < _options.length; index++)
                  _buildOption(index),
                if (!locked && _options.length < 10)
                  TextButton.icon(
                    onPressed: _saving ? null : _addOption,
                    icon: const Icon(Icons.add),
                    label: Text(
                      _text('addOption').replaceFirst(RegExp(r'^\+\s*'), ''),
                    ),
                  ),
                if (_mode == PollMode.quiz) ...[
                  const SizedBox(height: 8),
                  TextFormField(
                    initialValue: _explanation,
                    enabled: !_saving,
                    maxLength: 500,
                    maxLines: 3,
                    decoration: InputDecoration(
                      labelText: _text('explanation'),
                    ),
                    onChanged: (value) => _explanation = value.trim(),
                  ),
                ],
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_text('confirmSelection')),
                  value: _confirmation,
                  onChanged: locked || _saving
                      ? null
                      : (value) => setState(() => _confirmation = value),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(_text('anonymous')),
                  value: _anonymous,
                  onChanged: locked || _saving
                      ? null
                      : (value) => setState(() => _anonymous = value),
                ),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(
            widget.initial == null
                ? _text('title')
                : structuredMessageText(context, 'structuredEdit.save'),
          ),
        ),
      ],
    );
  }

  Widget _buildOption(int index) {
    final option = _options[index];
    return Padding(
      key: ValueKey(option.id),
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          if (_mode == PollMode.quiz)
            IconButton(
              tooltip: _text('quizHint'),
              onPressed: widget.hasVotes || _saving
                  ? null
                  : () => setState(() => _correct = option.id),
              isSelected: _correct == option.id,
              icon: const Icon(Icons.radio_button_unchecked),
              selectedIcon: const Icon(Icons.radio_button_checked),
            ),
          Expanded(
            child: TextFormField(
              initialValue: option.text,
              enabled: !_saving,
              maxLength: 120,
              decoration: InputDecoration(
                labelText: '${_text('optionPlaceholder')} ${index + 1}',
                counterText: '',
                suffixIcon: widget.hasVotes || _options.length <= 2
                    ? null
                    : IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).deleteButtonTooltip,
                        onPressed: _saving
                            ? null
                            : () => setState(() {
                                _options.removeAt(index);
                                if (_correct == option.id) _correct = null;
                              }),
                        icon: const Icon(Icons.close),
                      ),
              ),
              validator: widget.hasVotes
                  ? (value) => value?.trim().isNotEmpty == true
                        ? null
                        : _text('optionPlaceholder')
                  : null,
              onChanged: (value) =>
                  _options[index] = (id: option.id, text: value.trim()),
            ),
          ),
        ],
      ),
    );
  }
}
