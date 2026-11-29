import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../l10n/structured_message_strings.dart';
import '../models/chat/poll_draft.dart';
import 'xb_todos.dart';

class XbStructuredCard extends StatelessWidget {
  const XbStructuredCard({
    super.key,
    required this.title,
    required this.icon,
    required this.scale,
    required this.foreground,
    required this.children,
  });

  final String title;
  final IconData icon;
  final double scale;
  final Color foreground;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    width: 260 * scale,
    padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            Icon(icon, size: 18 * scale, color: foreground),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  color: foreground,
                  fontSize: 15 * scale,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...children,
      ],
    ),
  );
}

class XbStructuredRow extends StatelessWidget {
  const XbStructuredRow({
    super.key,
    required this.label,
    required this.checked,
    required this.scale,
    required this.foreground,
    this.indicatorColor,
    this.completed = false,
    this.trailing,
    this.onTap,
    this.onUnavailable,
  });

  final String label;
  final bool checked;
  final bool completed;
  final double scale;
  final Color foreground;
  final Color? indicatorColor;
  final Widget? trailing;
  final VoidCallback? onTap;
  final VoidCallback? onUnavailable;

  @override
  Widget build(BuildContext context) {
    final color = indicatorColor ?? foreground;
    return Semantics(
      checked: checked,
      enabled: onTap != null,
      child: InkWell(
        onTap: onTap ?? onUnavailable,
        mouseCursor: onTap == null && onUnavailable != null
            ? SystemMouseCursors.forbidden
            : null,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: Row(
            children: [
              AnimatedContainer(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 150),
                width: 18 * scale,
                height: 18 * scale,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: checked ? color : Colors.transparent,
                  border: Border.all(
                    color: color.withValues(alpha: checked ? 1 : .6),
                    width: 1.5,
                  ),
                ),
                child: checked
                    ? Icon(
                        Icons.check,
                        color: color.computeLuminance() > .5
                            ? const Color(0xFF18181B)
                            : Colors.white,
                        size: 12 * scale,
                      )
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: completed
                        ? foreground.withValues(alpha: .55)
                        : foreground,
                    fontSize: 13.5 * scale,
                    decoration: completed ? TextDecoration.lineThrough : null,
                  ),
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 6), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}

Set<String> xbPollSelection(dynamic selection) {
  if (selection is String) {
    try {
      selection = jsonDecode(selection);
    } on FormatException {
      return {};
    }
  }
  return selection is List ? selection.map((id) => id.toString()).toSet() : {};
}

int xbPollCount(dynamic value) => int.tryParse(value?.toString() ?? '') ?? 0;

class XbPollCard extends StatefulWidget {
  const XbPollCard({
    super.key,
    required this.poll,
    required this.state,
    required this.counts,
    required this.current,
    required this.content,
    required this.scale,
    required this.foreground,
    required this.buildAvatar,
    this.vote,
  });

  final PollDraft poll;
  final Map<String, dynamic> state;
  final Map<String, dynamic> counts;
  final Set<String> current;
  final Object? content;
  final double scale;
  final Color foreground;
  final Widget Function(Map voter, String name, double size) buildAvatar;
  final Future<bool> Function(Map<String, dynamic> ballot)? vote;

  @override
  State<XbPollCard> createState() => _XbPollCardState();
}

class _XbPollCardState extends State<XbPollCard> {
  Set<String>? _draft;
  Set<String>? _pending;

  String _text(String key) => structuredMessageText(context, key);

  @override
  void didUpdateWidget(XbPollCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.content != widget.content) {
      _draft = null;
      _pending = null;
    } else if (!setEquals(widget.current, oldWidget.current) &&
        setEquals(widget.current, _draft)) {
      _draft = null;
    }
  }

  String _optionId(String id) {
    if (!id.startsWith('opt_') || widget.counts.containsKey(id)) return id;
    // Legacy encrypted polls could be stored without server option metadata.
    return int.tryParse(id.substring(4))?.toString() ?? id;
  }

  Future<void> _submit(Set<String> next, {String? optionId}) async {
    final vote = widget.vote;
    if (_pending != null || vote == null) return;
    setState(() => _pending = next);
    var succeeded = false;
    try {
      succeeded = await vote({
        if (optionId == null) ...{
          'confirmed': true,
          'option_ids': next.toList(),
        } else ...{
          'option_id': optionId,
          'remove_vote': !next.contains(optionId),
        },
      });
    } finally {
      if (mounted && identical(_pending, next)) {
        setState(() {
          _pending = null;
          if (succeeded) _draft = null;
        });
      }
    }
  }

  void _choose(String id) {
    final next = Set<String>.of(_draft ?? widget.current);
    if (!next.remove(id)) {
      if (widget.poll.mode != PollMode.multiple) next.clear();
      next.add(id);
    }
    if (widget.poll.requiresConfirmation) {
      setState(() => _draft = setEquals(next, widget.current) ? null : next);
    } else {
      _submit(next, optionId: id);
    }
  }

  @override
  Widget build(BuildContext context) {
    final poll = widget.poll;
    final scale = widget.scale;
    final foreground = widget.foreground;
    final muted = TextStyle(
      color: foreground.withValues(alpha: .65),
      fontSize: 11 * scale,
    );
    final quiz = poll.mode == PollMode.quiz;
    final answered = quiz && widget.current.isNotEmpty;
    final closed = widget.state['is_closed'] == true;
    final canVote =
        widget.vote != null && !closed && !answered && _pending == null;
    final shown = _pending ?? _draft ?? widget.current;
    final showResults = !quiz || answered || closed;
    final correct = answered ? poll.correctOptionId : null;
    final total = widget.counts.values.fold<int>(
      0,
      (sum, count) => sum + xbPollCount(count),
    );
    final recent = poll.isAnonymous
        ? const <String, dynamic>{}
        : xbTodoMap(widget.state['recent_voters']);

    return XbStructuredCard(
      title: poll.question.isEmpty
          ? AppLocalizations.of(context)?.poll ?? 'Poll'
          : poll.question,
      icon: Icons.poll_outlined,
      scale: scale,
      foreground: foreground,
      children: [
        Text(
          [
            _text('pollModal.${poll.mode.name}'),
            _text(poll.isAnonymous ? 'poll.anonymous' : 'poll.public'),
            if (closed) _text('poll.closed'),
          ].join(' · '),
          style: muted,
        ),
        const SizedBox(height: 4),
        for (final option in poll.options)
          _option(
            option,
            shown: shown,
            correct: correct == null ? null : _optionId(correct),
            recent: recent,
            showResults: showResults,
            total: total,
            canVote: canVote,
            muted: muted,
          ),
        if (poll.requiresConfirmation &&
            !answered &&
            !closed &&
            !setEquals(shown, widget.current))
          TextButton(
            onPressed: canVote && (!quiz || shown.isNotEmpty)
                ? () => _submit(shown)
                : null,
            child: Text(
              _text('poll.confirm'),
              style: TextStyle(color: foreground),
            ),
          ),
        if (correct != null) ...[
          const SizedBox(height: 4),
          Text(
            _text(
              widget.current.contains(_optionId(correct))
                  ? 'poll.correct'
                  : 'poll.incorrect',
            ),
            style: TextStyle(color: foreground, fontWeight: FontWeight.w600),
          ),
          if (poll.explanation.isNotEmpty) Text(poll.explanation, style: muted),
        ],
        const SizedBox(height: 4),
        Text(
          _text('poll.responses').replaceAll('{count}', '$total'),
          style: muted,
        ),
      ],
    );
  }

  Widget _option(
    PollOption option, {
    required Set<String> shown,
    required String? correct,
    required Map recent,
    required bool showResults,
    required int total,
    required bool canVote,
    required TextStyle muted,
  }) {
    final id = _optionId(option.id);
    final rawVoters = recent[id];
    final voters = showResults && rawVoters is List
        ? rawVoters.whereType<Map>().take(3).toList()
        : const <Map>[];
    final percent = total == 0
        ? 0
        : (xbPollCount(widget.counts[id]) * 100 / total).round();
    return XbStructuredRow(
      key: ValueKey(option.id),
      label: option.text,
      checked: shown.contains(id) || correct == id,
      indicatorColor: correct == id ? const Color(0xFF4ADE80) : null,
      scale: widget.scale,
      foreground: widget.foreground,
      onTap: canVote ? () => _choose(id) : null,
      trailing: showResults
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (voters.isNotEmpty) ...[
                  _voters(voters),
                  const SizedBox(width: 6),
                ],
                Text('$percent%', style: muted),
              ],
            )
          : null,
    );
  }

  Widget _voters(List<Map> voters) {
    final names = [
      for (final voter in voters)
        voter['is_deleted'] == true
            ? _text('poll.deletedVoter')
            : [voter['first_name'], voter['username']]
                      .whereType<String>()
                      .map((name) => name.trim())
                      .where((name) => name.isNotEmpty)
                      .firstOrNull ??
                  _text('poll.participant'),
    ];
    final size = 22 * widget.scale;
    final step = 14 * widget.scale;
    return Tooltip(
      message: names.join(', '),
      child: SizedBox(
        width: size + step * (voters.length - 1),
        height: size,
        child: Stack(
          children: [
            for (var index = voters.length - 1; index >= 0; index--)
              PositionedDirectional(
                start: index * step,
                child: widget.buildAvatar(voters[index], names[index], size),
              ),
          ],
        ),
      ),
    );
  }
}
