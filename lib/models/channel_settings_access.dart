class ChannelSettingsAccess {
  const ChannelSettingsAccess({
    this.editInfo = false,
    this.manageSettings = false,
  });

  final bool editInfo;
  final bool manageSettings;

  bool get canOpen => editInfo || manageSettings;

  factory ChannelSettingsAccess.fromApi(Map data) {
    if (data['is_banned'] == true) return const ChannelSettingsAccess();
    final access = data['settings_access'];
    if (access is Map) {
      return ChannelSettingsAccess(
        editInfo: access['edit_info'] == true,
        manageSettings: access['manage_settings'] == true,
      );
    }
    if (data['is_creator'] == true || data['is_owner'] == true) {
      return const ChannelSettingsAccess(editInfo: true, manageSettings: true);
    }
    final permissions = data['admin_permissions'];
    if (data['is_admin'] == true && permissions is Map) {
      return ChannelSettingsAccess(
        editInfo: permissions['change-info'] == true,
        manageSettings: permissions['manage-permissions'] == true,
      );
    }
    return const ChannelSettingsAccess();
  }

  Map<String, bool> toJson() => {
        'edit_info': editInfo,
        'manage_settings': manageSettings,
      };
}
