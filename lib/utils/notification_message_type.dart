import 'dart:convert';

import '../l10n/app_localizations.dart';

enum _Attachment { photo, video, audio, file, mixed }

final _typeLabelEmoji = RegExp(
  r'^\p{Extended_Pictographic}\uFE0F?\s+',
  unicode: true,
);

/// The Win32 capsule uses text labels with its own separate action icons.
String windowsNotificationTypeLabel(String label) =>
    label.replaceFirst(_typeLabelEmoji, '');

/// Returns a user-facing type for structured messages and attachments.
String? notificationMessageType(
  String body, {
  Map<String, dynamic>? message,
  String? eventType,
  AppLocalizations? labels,
}) {
  final metadata = message ?? const <String, dynamic>{};
  // Only the server envelope identifies a poll. A sender can put the same
  // fields (including is_native) in an ordinary encrypted text message.
  final envelopeTypes = [
    eventType,
    metadata['message_type'],
    metadata['type'],
  ].map(_normalized);
  if (envelopeTypes.any((type) => type == 'poll' || type == 'poll_message')) {
    return labels?.opros_6ff1 ?? 'Опрос';
  }

  Map<String, dynamic>? payload;
  if (body.trimLeft().startsWith('{')) {
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map<String, dynamic>) payload = decoded;
    } on FormatException {
      // An ordinary message may start with a brace.
    }
  }

  if (const {'poll', 'poll_message'}.contains(_normalized(payload?['type']))) {
    payload = null;
  }

  final types = [
    ...envelopeTypes,
    payload?['type'],
    if (metadata['message_data'] case final Map details) details['type'],
  ].map(_normalized);
  for (final type in types) {
    final label = switch (type) {
      'todo_list' ||
      'todo_list_message' => labels?.spisokZadach_cfa4 ?? 'Список задач',
      'voice' || 'voice_message' =>
        labels?.golosovoeSoobschenie_4a85 ?? 'Голосовое сообщение',
      'video_message' => labels?.videosoobschenie_d687 ?? 'Видеосообщение',
      'call' => labels?.zvonok_e8d5 ?? 'Звонок',
      _ => null,
    };
    if (label != null) return label;
  }

  final attachments = <_Attachment>{};
  var hasFileReference = false;
  for (final data in [
    metadata,
    if (payload != null) payload,
    if (metadata['message_data'] case final Map details) details,
  ]) {
    final kind = _attachmentKind(data);
    if (kind == _Attachment.file) {
      hasFileReference = true;
    } else if (kind != null) {
      attachments.add(kind);
    }
    for (final key in ['attached_file', 'attachment', 'file']) {
      final attached = data[key];
      if (attached is! Map) continue;
      final attachedKind = _attachmentKind(attached);
      if (attachedKind == null || attachedKind == _Attachment.file) {
        hasFileReference = true;
      } else {
        attachments.add(attachedKind);
      }
    }
    for (final key in ['files', 'images', 'media', 'attachments']) {
      final items = data[key];
      if (items is! List) continue;
      for (final item in items) {
        if (item == null) continue;
        final name = item is String ? item : '';
        final kind = _attachmentKind(
          item is Map ? item : {'file_name': name},
          fallback: key == 'images' ? _Attachment.photo : _Attachment.file,
        );
        if (kind != null) attachments.add(kind);
      }
    }
  }

  // A generic envelope may also carry a fully described attachment.
  final attachment = attachments.length > 1
      ? _Attachment.mixed
      : attachments.firstOrNull;
  return switch (attachment) {
    _Attachment.photo => labels?.fotografiya_5709 ?? 'Фотография',
    _Attachment.video => labels?.video_a095 ?? 'Видео',
    _Attachment.audio => labels?.audiozapis_867d ?? 'Аудиозапись',
    _Attachment.file => labels?.fayl_826d ?? 'Файл',
    _Attachment.mixed => labels?.vlozhenie_ef44 ?? 'Вложение',
    null =>
      hasFileReference ||
              types.any((type) => type == 'file' || type == 'file_message')
          ? labels?.fayl_826d ?? 'Файл'
          : types.any(
              (type) =>
                  type == 'media' || type == 'attachment' || type == 'files',
            )
          ? labels?.vlozhenie_ef44 ?? 'Вложение'
          : null,
  };
}

String _normalized(Object? value) =>
    value?.toString().trim().toLowerCase() ?? '';

_Attachment? _attachmentKind(Map data, {_Attachment? fallback}) {
  final kinds = [
    data['attached_file_kind'],
    data['file_type'],
    data['media_type'],
    data['attached_file_type'],
    data['mime_type'],
    data['type'],
  ].map(_normalized);
  if (kinds.contains('document')) return _Attachment.file;
  for (final kind in kinds) {
    if (kind == 'image' || kind.startsWith('image/')) return _Attachment.photo;
    if (kind == 'video' || kind.startsWith('video/')) return _Attachment.video;
    if (kind == 'audio' || kind.startsWith('audio/')) return _Attachment.audio;
  }

  final name = _normalized(
    data['attached_file_name'] ??
        data['file_name'] ??
        data['original_filename'] ??
        data['name'],
  );
  final extension = name.split('.').last;
  if (name.contains('.')) {
    if (const {
      'jpg',
      'jpeg',
      'png',
      'gif',
      'webp',
      'heic',
      'bmp',
      'svg',
    }.contains(extension)) {
      return _Attachment.photo;
    }
    if (const {
      'mp4',
      'mov',
      'mkv',
      'webm',
      'avi',
      'm4v',
      '3gp',
    }.contains(extension)) {
      return _Attachment.video;
    }
    if (const {
      'mp3',
      'wav',
      'aac',
      'flac',
      'm4a',
      'ogg',
      'opus',
      'wma',
    }.contains(extension)) {
      return _Attachment.audio;
    }
  }
  if (fallback != null) return fallback;
  if (data['file_id'] != null ||
      data['attached_file_id'] != null ||
      data['file_name'] != null ||
      data['attached_file_name'] != null) {
    return _Attachment.file;
  }
  return null;
}
