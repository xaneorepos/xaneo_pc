Map<String, dynamic> channelDiscussionMetadata(Map source) => {
  if (source.containsKey('discussion_group_id')) ...{
    'discussion_group_id': source['discussion_group_id'],
    'discussion_group_attached_at': source['discussion_group_attached_at'],
  },
};

({int? groupId, DateTime? attachedAt}) channelDiscussionBinding(Map? source) {
  final group = int.tryParse(source?['discussion_group_id']?.toString() ?? '');
  return (
    groupId: group != null && group > 0 ? group : null,
    attachedAt: DateTime.tryParse(
      source?['discussion_group_attached_at']?.toString() ?? '',
    ),
  );
}

bool channelPostSupportsComments({
  required int? groupId,
  required DateTime? attachedAt,
  required DateTime? postedAt,
  required String messageType,
  required Map metadata,
}) {
  if (groupId == null ||
      messageType == 'system' ||
      messageType == 'call' ||
      messageType.startsWith('user_')) {
    return false;
  }
  return (metadata['group_id'] == groupId && metadata['has_thread'] == true) ||
      attachedAt == null ||
      postedAt == null ||
      !postedAt.isBefore(attachedAt);
}
