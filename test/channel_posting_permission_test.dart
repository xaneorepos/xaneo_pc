import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/models/channel_posting_permission.dart';

void main() {
  test('a channel composer opens only with an explicit grant', () {
    expect(channelCanPost({'is_subscribed': true}), isFalse);
    expect(channelCanPost({'is_admin': true}), isFalse);
    expect(channelCanPost({'can_post': false, 'is_admin': true}), isFalse);
    expect(channelCanPost({'can_post': true}), isTrue);
    expect(channelCanPost({'can_post': true, 'is_banned': true}), isFalse);
  });

  test('legacy details distinguish an admin from a publisher', () {
    final details = {
      'is_admin': true,
      'admin_permissions': {'post-messages': true},
    };
    expect(channelCanPostFromDetails({'is_admin': true}), isFalse);
    expect(channelCanPostFromDetails(details), isTrue);
    expect(channelCanPostFromDetails({...details, 'can_post': false}), isFalse);
    expect(channelCanPostFromDetails({'is_creator': true}), isTrue);
  });
}
