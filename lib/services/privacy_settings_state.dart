import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Last confirmed account settings and the edits in the current form.
class PrivacySettingsState {
  PrivacySettingsState(String server, String? accountId)
    : _cacheKey = accountId == null || accountId.isEmpty
          ? null
          : 'privacy_settings.v1.${Uri.encodeComponent(server)}.${Uri.encodeComponent(accountId)}';

  final String? _cacheKey;
  final _saved = <String, String>{};
  final _edited = <String, String>{};

  static const _options = {'all', 'contacts', 'nobody'};
  static const _fields = {
    'who_can_message',
    'who_can_call',
    'who_can_record_voice',
    'who_can_send_files',
    'who_can_send_links',
    'who_can_invite',
    'who_sees_nickname',
    'who_sees_avatar',
    'who_sees_birthday',
    'who_sees_online_time',
  };

  String? operator [](String field) => _edited[field] ?? _saved[field];

  bool get hasChanges => _edited.isNotEmpty;
  Map<String, String> get changes => Map.of(_edited);

  void edit(String field, String value) {
    if (_saved[field] == value) {
      _edited.remove(field);
    } else {
      _edited[field] = value;
    }
  }

  bool applySnapshot(Object? response) {
    final settings = _decode(response);
    if (settings.isEmpty) return false;
    _saved.addAll(settings);
    _edited.removeWhere((field, value) => _saved[field] == value);
    return true;
  }

  void confirmSave(Map<String, String> sent, Object? response) {
    _saved.addAll(sent);
    _edited.removeWhere((field, value) => sent[field] == value);
    applySnapshot(response);
  }

  Future<void> readCache() async {
    final key = _cacheKey;
    if (key == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = prefs.getString(key);
      if (encoded != null) applySnapshot(jsonDecode(encoded));
    } catch (_) {
      // The network can still load the account settings.
    }
  }

  Future<void> writeCache() async {
    final key = _cacheKey;
    if (key == null || _saved.isEmpty) return;
    final snapshot = jsonEncode(_saved);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, snapshot);
    } catch (_) {
      // A cache failure does not change the result of the server request.
    }
  }

  static Map<String, String> _decode(Object? response) {
    final data = response is Map
        ? response['privacy_settings'] ?? response
        : null;
    if (data is! Map) return {};
    return {
      for (final field in _fields)
        if (_options.contains(data[field])) field: data[field] as String,
    };
  }
}
