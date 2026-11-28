import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import 'xb_feature_modal.dart';

typedef XbTodoItem = ({String text, int? assigneeId, String? assigneeName});
typedef XbTodoDraft = ({String title, List<XbTodoItem> items});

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

Map<String, dynamic>? xbTodoConfig(List<XbTodoItem> items) {
  if (!items.any((item) => item.assigneeId != null)) return null;
  return {
    'items': [
      for (final item in items) {'assignee_id': item.assigneeId},
    ],
  };
}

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

Iterable<int> xbOrderedTodoIndices(Map assignments, int count, String? selfId) {
  final grouped = <int?, List<int>>{};
  for (var index = 0; index < count; index++) {
    final id = xbTodoAssignee(assignments, index);
    grouped.putIfAbsent(id, () => []).add(index);
  }
  final self = int.tryParse(selfId ?? '');
  return [
    if (self != null) ...?grouped[self],
    for (final entry in grouped.entries)
      if (entry.key != null && entry.key != self) ...entry.value,
    ...?grouped[null],
  ];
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
  String chatId,
) => showXbFeatureModal<XbTodoDraft>(
  context,
  builder: (_) => _XbTodoComposer(dio: dio, chatId: chatId),
);

class _XbTodoComposer extends StatefulWidget {
  const _XbTodoComposer({required this.dio, required this.chatId});

  final Dio dio;
  final String chatId;

  @override
  State<_XbTodoComposer> createState() => _XbTodoComposerState();
}

class _Item {
  String text = '';
  int? assigneeId;
}

class _XbTodoComposerState extends State<_XbTodoComposer> {
  final _items = [_Item()];
  final _form = GlobalKey<FormState>();
  late final _members = _loadMembers();
  String _title = '';
  bool _delegate = false;

  Future<Map<int, String>> _loadMembers() async {
    try {
      final response = await widget.dio.getUri(
        _url(widget.dio, 'todo-delegation/', {'chat_id': widget.chatId}),
      );
      final result = xbTodoMap(response.data);
      if (response.statusCode != 200 || result['can_delegate'] != true)
        return {};
      return {
        for (final member
            in (result['participants'] as List? ?? []).whereType<Map>())
          if (member['id'] is int)
            member['id'] as int: member['name']?.toString() ?? '',
      };
    } on DioException {
      return {};
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<int, String>>(
    future: _members,
    builder: (context, snapshot) {
      final members = snapshot.data ?? const <int, String>{};
      return XbFeatureContent(
        title: const Text('Создать список задач'),
        icon: Icons.checklist_rounded,
        subtitle: 'Соберите задачи в одном сообщении',
        content: SizedBox(
          width: 470,
          child: SingleChildScrollView(
            child: Form(
              key: _form,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextFormField(
                    decoration: const InputDecoration(
                      labelText: 'Название списка',
                    ),
                    maxLength: 80,
                    onChanged: (value) => _title = value.trim(),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Пункты списка',
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  const SizedBox(height: 8),
                  for (var index = 0; index < _items.length; index++)
                    _buildItem(_items[index], index, members),
                  if (_items.length < 100)
                    TextButton.icon(
                      onPressed: () => setState(() => _items.add(_Item())),
                      icon: const Icon(Icons.add),
                      label: const Text('Добавить пункт'),
                    ),
                  if (members.isNotEmpty)
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Назначить исполнителей'),
                      subtitle: const Text(
                        'Выберите участника для каждого пункта',
                      ),
                      value: _delegate,
                      onChanged: (value) => setState(() => _delegate = value),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Отмена'),
          ),
          FilledButton(
            onPressed: () {
              if (_form.currentState?.validate() != true) return;
              final items = [
                for (final item in _items)
                  if (item.text.isNotEmpty)
                    (
                      text: item.text,
                      assigneeId: _delegate ? item.assigneeId : null,
                      assigneeName: _delegate ? members[item.assigneeId] : null,
                    ),
              ];
              if (items.isEmpty) return;
              Navigator.pop(context, (title: _title, items: items));
            },
            child: const Text('Отправить'),
          ),
        ],
      );
    },
  );

  Widget _buildItem(_Item item, int index, Map<int, String> members) => Column(
    key: ObjectKey(item),
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      TextFormField(
        decoration: InputDecoration(
          labelText: 'Пункт ${index + 1}',
          suffixIcon: _items.length == 1
              ? null
              : IconButton(
                  tooltip: 'Удалить пункт',
                  onPressed: () => setState(() => _items.remove(item)),
                  icon: const Icon(Icons.close),
                ),
        ),
        onChanged: (value) => item.text = value.trim(),
        validator: (_) =>
            index == 0 && _items.every((item) => item.text.isEmpty)
            ? 'Добавь хотя бы один пункт.'
            : null,
      ),
      if (_delegate && members.isNotEmpty)
        DropdownButtonFormField<int>(
          initialValue: item.assigneeId ?? 0,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Исполнитель'),
          items: [
            const DropdownMenuItem(value: 0, child: Text('Любой участник')),
            for (final member in members.entries)
              DropdownMenuItem(
                value: member.key,
                child: Text(member.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) =>
              setState(() => item.assigneeId = id == 0 ? null : id),
        ),
      const SizedBox(height: 12),
    ],
  );
}
