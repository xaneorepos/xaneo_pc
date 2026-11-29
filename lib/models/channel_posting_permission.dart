bool channelCanPost(Map<String, dynamic> chat) =>
    chat['is_banned'] != true && chat['can_post'] == true;

bool channelCanPostFromDetails(Map<String, dynamic> channel) {
  if (channel['is_banned'] == true) return false;
  final permission = channel['can_post'];
  if (permission is bool) return permission;

  // Older servers send roles and admin permissions in channel details.
  final adminPermissions = channel['admin_permissions'];
  return channel['is_creator'] == true ||
      channel['is_owner'] == true ||
      (channel['is_admin'] == true &&
          adminPermissions is Map &&
          adminPermissions['post-messages'] == true);
}
