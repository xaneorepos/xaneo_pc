import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:xaneo_dropdown/xaneo_dropdown.dart';

import '../l10n/app_localizations.dart';
import '../l10n/structured_message_strings.dart';
import 'custom_toast.dart';
import 'xb_feature_modal.dart';

typedef XbTodoItem = ({String text, int? assigneeId, String? assigneeName});

class XbTodoDraft {
  const XbTodoDraft(this.title, this.items, {this.sourceIndices});

  final String title;
  final List<XbTodoItem> items;
  final List<int?>? sourceIndices;

  factory XbTodoDraft.fromContent(
    Map<String, dynamic> content,
    Map<String, dynamic> assignees,
  ) {
    final rawItems = content['items'];
    final items = rawItems is List ? rawItems : [];
    return XbTodoDraft(
      content['title']?.toString() ?? '',
      [
        for (final (index, item) in items.indexed)
          (
            text: item is Map
                ? item['text']?.toString() ?? ''
                : item.toString(),
            assigneeId: xbTodoAssignee(assignees, index),
            assigneeName:
                item is Map &&
                    item['assignee_id'] == xbTodoAssignee(assignees, index)
                ? item['assignee_name']?.toString()
                : null,
          ),
      ],
      sourceIndices: List<int>.generate(items.length, (index) => index),
    );
  }

  Map<String, dynamic> toConfig() =>
      xbTodoConfig(items, sourceIndices: sourceIndices);
}

Uri _url(Dio dio, String path, [Map<String, String>? query]) => Uri.parse(
  dio.options.baseUrl,
).resolve('/api/v1/$path').replace(queryParameters: query);

Map<String, dynamic> xbTodoMap(dynamic value) {
  if (value is String) {
    try {
      value = jsonDecode(value);
    } on FormatException {
      return {};
    }
  }
  return value is Map ? Map<String, dynamic>.from(value) : {};
}

Map<String, dynamic> xbTodoConfig(
  List<XbTodoItem> items, {
  List<int?>? sourceIndices,
}) => {
  'items': [
    for (final (index, item) in items.indexed)
      {
        'assignee_id': item.assigneeId,
        if (sourceIndices?[index] case final sourceIndex?)
          'source_index': sourceIndex,
      },
  ],
};

Map<String, dynamic> xbTodoPayload(XbTodoDraft draft) => {
  'type': 'todo_list',
  'title': draft.title,
  'is_native': true,
  'items': [
    for (final item in draft.items)
      {
        'text': item.text,
        'completed': false,
        if (item.assigneeId != null) 'assignee_id': item.assigneeId,
        if (item.assigneeName != null) 'assignee_name': item.assigneeName,
      },
  ],
};

int? xbTodoAssignee(dynamic assignments, int index) {
  final id = xbTodoMap(assignments)[index.toString()];
  return id is int && id > 0 ? id : null;
}

Map<int?, List<int>> xbTodoGroups(Map assignments, int count, String? selfId) {
  final grouped = <int?, List<int>>{};
  for (var index = 0; index < count; index++) {
    final id = xbTodoAssignee(assignments, index);
    grouped.putIfAbsent(id, () => []).add(index);
  }
  final self = int.tryParse(selfId ?? '');
  return {
    if (self != null && grouped.containsKey(self)) self: grouped[self]!,
    for (final entry in grouped.entries)
      if (entry.key != null && entry.key != self) entry.key: entry.value,
    if (grouped.containsKey(null)) null: grouped[null]!,
  };
}

String xbTodoLabel(dynamic item, int assignedId, String? selfId) {
  if (assignedId.toString() == selfId) return 'Назначено тебе';
  if (item is Map && item['assignee_id']?.toString() == assignedId.toString()) {
    final name = item['assignee_name'];
    if (name is String && name.trim().isNotEmpty) return name;
  }
  return 'Назначено участнику';
}

Future<Map<String, dynamic>> updateXbTodo(
  Dio dio,
  String id,
  int index,
  bool completed,
) async {
  final response = await dio.postUri(
    _url(dio, 'todo-toggle/'),
    data: {
      'todo_message_id': id,
      'item_index': index,
      'is_completed': completed,
    },
  );
  final result = xbTodoMap(response.data);
  if (response.statusCode != 200 ||
      result['success'] != true ||
      result['completion_status'] is! Map) {
    throw StateError('Не удалось обновить задачу.');
  }
  return result;
}

Future<XbTodoDraft?> showXbTodoComposer(
  BuildContext context,
  Dio dio,
  String chatId, {
  required bool supportsAssignment,
  XbTodoDraft? initial,
  Future<String?> Function(XbTodoDraft)? onSave,
}) => showXbFeatureModal<XbTodoDraft>(
  context,
  builder: (_) => _XbTodoComposer(
    dio: dio,
    chatId: chatId,
    supportsAssignment: supportsAssignment,
    initial: initial,
    onSave: onSave,
  ),
);

class _XbTodoComposer extends StatefulWidget {
  const _XbTodoComposer({
    required this.dio,
    required this.chatId,
    required this.supportsAssignment,
    this.initial,
    this.onSave,
  });

  final Dio dio;
  final String chatId;
  final bool supportsAssignment;
  final XbTodoDraft? initial;
  final Future<String?> Function(XbTodoDraft)? onSave;

  @override
  State<_XbTodoComposer> createState() => _XbTodoComposerState();
}

class _Item {
  _Item({this.text = '', this.assigneeId, this.assigneeName, this.sourceIndex});

  String text;
  int? assigneeId;
  String? assigneeName;
  final int? sourceIndex;
}

class _XbTodoComposerState extends State<_XbTodoComposer> {
  late final _items = <_Item>[
    for (final (index, item)
        in (widget.initial?.items ?? <XbTodoItem>[]).indexed)
      _Item(
        text: item.text,
        assigneeId: item.assigneeId,
        assigneeName: item.assigneeName,
        sourceIndex: widget.initial?.sourceIndices?[index],
      ),
    if (widget.initial?.items.isNotEmpty != true) _Item(),
  ];
  final _form = GlobalKey<FormState>();
  late final _members = widget.supportsAssignment ? _loadMembers() : null;
  late String _title = widget.initial?.title ?? '';
  late bool _delegate = _items.any((item) => item.assigneeId != null);
  bool _saving = false;

  String _text(String key) => structuredMessageText(context, key);

  Future<Map<int, String>> _loadMembers() async {
    final response = await widget.dio.getUri(
      _url(widget.dio, 'todo-delegation/', {'chat_id': widget.chatId}),
    );
    final result = xbTodoMap(response.data);
    return {
      if (result['can_delegate'] == true)
        for (final member
            in (result['participants'] as List? ?? []).whereType<Map>())
          if (member['id'] is int)
            member['id'] as int: member['name']?.toString() ?? '',
    };
  }

  Future<void> _submit(Map<int, String> members) async {
    if (_form.currentState?.validate() != true) return;
    final items = _items.where((item) => item.text.isNotEmpty).toList();
    final draft = XbTodoDraft(
      _title,
      [
        for (final item in items)
          (
            text: item.text,
            assigneeId: _delegate ? item.assigneeId : null,
            assigneeName: _delegate && item.assigneeId != null
                ? members[item.assigneeId] ?? item.assigneeName
                : null,
          ),
      ],
      sourceIndices: [for (final item in items) item.sourceIndex],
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
  Widget build(BuildContext context) => FutureBuilder<Map<int, String>>(
    future: _members,
    builder: (context, snapshot) {
      final members = snapshot.data ?? const <int, String>{};
      final strings = AppLocalizations.of(context);
      final heading = widget.initial == null
          ? strings?.sozdatSpisokZadach_4018 ?? 'Create to-do list'
          : _text('edit.title');
      final label = _text('todoModal.listNameLabel');
      return XbFeatureContent(
        title: Text(heading),
        icon: Icons.checklist_rounded,
        content: SizedBox(
          width: 470,
          child: SingleChildScrollView(
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    initialValue: _title,
                    enabled: !_saving,
                    decoration: InputDecoration(labelText: label),
                    maxLength: 80,
                    validator: (value) =>
                        value?.trim().isNotEmpty == true ? null : label,
                    onChanged: (value) => _title = value.trim(),
                  ),
                  if (_members != null) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(_text('todoDelegation.title')),
                      subtitle: members.isEmpty
                          ? Text(
                              _text(
                                snapshot.hasError
                                    ? 'todoDelegation.unavailable'
                                    : snapshot.connectionState ==
                                          ConnectionState.waiting
                                    ? 'todoDelegation.loading'
                                    : 'todoDelegation.xbRequired',
                              ),
                            )
                          : null,
                      value: _delegate,
                      onChanged: _saving || members.isEmpty
                          ? null
                          : (value) => setState(() => _delegate = value),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Text(
                    strings?.spisokZadach_1852 ?? 'Tasks',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  for (var index = 0; index < _items.length; index++)
                    _buildItem(_items[index], index, members),
                  if (_items.length < 100)
                    TextButton.icon(
                      onPressed: _saving
                          ? null
                          : () => setState(() => _items.add(_Item())),
                      icon: const Icon(Icons.add),
                      label: Text(
                        _text(
                          'todoModal.addItem',
                        ).replaceFirst(RegExp(r'^\+\s*'), ''),
                      ),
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
            onPressed: _saving ? null : () => _submit(members),
            child: Text(
              widget.initial == null
                  ? strings?.sozdatSpisokZadach_0416 ?? 'Create'
                  : _text('structuredEdit.save'),
            ),
          ),
        ],
      );
    },
  );

  Widget _buildItem(_Item item, int index, Map<int, String> members) {
    final choices = {
      ...members,
      if (item.assigneeId case final id? when !members.containsKey(id))
        id: item.assigneeName ?? _text('todoDelegation.assignee'),
    };
    return Column(
      key: ObjectKey(item),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextFormField(
          initialValue: item.text,
          enabled: !_saving,
          decoration: InputDecoration(
            labelText: '${_text('todoModal.itemPlaceholder')} ${index + 1}',
            suffixIcon: _items.length == 1
                ? null
                : IconButton(
                    tooltip: MaterialLocalizations.of(
                      context,
                    ).deleteButtonTooltip,
                    onPressed: _saving
                        ? null
                        : () => setState(() => _items.remove(item)),
                    icon: const Icon(Icons.close),
                  ),
          ),
          onChanged: (value) => item.text = value.trim(),
          validator: (_) =>
              index == 0 && _items.every((item) => item.text.isEmpty)
              ? _text('todoModal.emptyAlert')
              : null,
        ),
        if (_delegate) ...[
          const SizedBox(height: 6),
          XaneoCustomDropdown<int>(
            value: item.assigneeId ?? 0,
            label: _text('todoDelegation.assignee'),
            expanded: true,
            options: [
              (0, _text('todoDelegation.anyone')),
              for (final member in choices.entries) (member.key, member.value),
            ],
            onChanged: _saving || members.isEmpty
                ? null
                : (id) => setState(() {
                    item.assigneeId = id == 0 ? null : id;
                    item.assigneeName = choices[id];
                  }),
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
  }
}
