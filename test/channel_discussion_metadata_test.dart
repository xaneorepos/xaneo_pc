import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/models/channel_discussion_metadata.dart';

void main() {
  test('comments require a group and preserve existing older threads', () {
    final attachedAt = DateTime.utc(2026, 9, 10);
    final olderPost = DateTime.utc(2026, 9, 9);
    const thread = {'group_id': 20, 'has_thread': true};

    bool supports(
      int? groupId,
      DateTime postedAt,
      Map metadata, {
      String type = 'regular',
    }) => channelPostSupportsComments(
      groupId: groupId,
      attachedAt: attachedAt,
      postedAt: postedAt,
      messageType: type,
      metadata: metadata,
    );

    expect(supports(null, olderPost, thread), isFalse);
    expect(supports(20, olderPost, thread), isTrue);
    expect(supports(21, olderPost, thread), isFalse);
    expect(supports(20, attachedAt, {}), isTrue);
    expect(supports(20, attachedAt, {}, type: 'user_joined'), isFalse);
  });

  test('an explicit unlink clears cached discussion metadata', () {
    expect(channelDiscussionMetadata({}), isEmpty);
    expect(channelDiscussionMetadata({'discussion_group_id': null}), {
      'discussion_group_id': null,
      'discussion_group_attached_at': null,
    });
  });
}
