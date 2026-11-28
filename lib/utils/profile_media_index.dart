import 'dart:convert';

import 'audio_metadata.dart';
import 'message_links.dart';

typedef ProfileMediaItem = ({String url, String? name});

typedef ProfileMediaSource = ({
  List<Map<String, dynamic>> messages,
  Map<int, String> decryptedMessages,
  Map<String, Map<String, dynamic>> fileMetadata,
  String apiBaseUrl,
});

class ProfileMediaIndex {
  final media = <ProfileMediaItem>[];
  final files = <ProfileMediaItem>[];
  final music = <ProfileMediaItem>[];
  final voice = <ProfileMediaItem>[];
  final links = <ProfileMediaItem>[];
}

Map<String, dynamic>? parseMessageCustomPayload(
  Map<String, dynamic> message,
  Map<int, String> decryptedMessages,
) {
  final id = int.tryParse(message['id'].toString()) ?? 0;
  final text =
      decryptedMessages[id] ?? message['encrypted_text']?.toString() ?? '';
  if (!text.trimLeft().startsWith('{')) return null;

  try {
    final parsed = jsonDecode(text);
    return parsed is Map<String, dynamic> ? parsed : null;
  } on FormatException {
    return null;
  }
}

ProfileMediaIndex buildProfileMediaIndex(ProfileMediaSource source) {
  final index = ProfileMediaIndex();
  final origin = Uri.parse(source.apiBaseUrl).origin;
  const mediaExtensions = [
    '.jpg',
    '.jpeg',
    '.png',
    '.webp',
    '.gif',
    '.mp4',
    '.mov',
  ];
  const audioExtensions = ['.mp3', '.m4a', '.flac', '.aac', '.ogg', '.wav'];

  for (final message in source.messages) {
    final attachmentId = (message['attached_file_id'] ?? message['file_id'])
        ?.toString();
    final customPayload = parseMessageCustomPayload(
      message,
      source.decryptedMessages,
    );
    final basePayload =
        customPayload ??
        (attachmentId == null
            ? null
            : {
                'type':
                    message['attached_file_kind'] ??
                    message['file_type'] ??
                    message['attached_file_type'] ??
                    'file',
                'file_id': attachmentId,
                'file_name':
                    message['attached_file_name'] ?? message['file_name'],
                'file_url': message['attached_file_url'] ?? message['file_url'],
                'mime_type':
                    message['attached_file_type'] ?? message['mime_type'] ?? '',
              });
    final payload = basePayload == null
        ? null
        : audioPayloadWithMetadata(
            basePayload,
            message,
            source.fileMetadata[attachmentId],
          );

    var url =
        (payload?['file_url'] ??
                payload?['media_url'] ??
                payload?['url'] ??
                message['file_url'] ??
                message['media_url'] ??
                message['url'])
            ?.toString() ??
        '';
    if (url.isEmpty && payload?['file_id'] != null) {
      url = '$origin/api/files/download/${payload!['file_id']}/';
    }

    if (url.isNotEmpty || payload != null) {
      final type =
          (payload?['type'] ??
                  payload?['message_type'] ??
                  message['message_type'] ??
                  message['type'])
              ?.toString()
              .toLowerCase();
      final name =
          (payload?['file_name'] ??
                  payload?['name'] ??
                  message['file_name'] ??
                  message['name'])
              ?.toString();
      final mime =
          (payload?['mime_type'] ?? message['mime_type'])
              ?.toString()
              .toLowerCase() ??
          '';
      final lowerUrl = url.toLowerCase();
      final lowerName = name?.toLowerCase() ?? '';
      bool hasExtension(String ext) =>
          lowerName.endsWith(ext) || lowerUrl.endsWith(ext);

      final item = (url: url, name: name == '' ? null : name);
      if (type == 'voice' ||
          type == 'recording_voice' ||
          type == 'recording_video' ||
          mime.contains('opus')) {
        index.voice.add(item);
      } else if (type == 'audio' ||
          (payload != null && isAudioAttachment(payload)) ||
          isAudioAttachment(message) ||
          audioExtensions.any(hasExtension)) {
        index.music.add(item);
      } else if (type == 'image' ||
          type == 'video' ||
          type == 'photo' ||
          mediaExtensions.any(hasExtension)) {
        index.media.add(item);
      } else {
        index.files.add(item);
      }
    }

    final id = int.tryParse(message['id'].toString());
    final text =
        source.decryptedMessages[id] ??
        (message['content'] ?? message['text'] ?? message['decrypted_text'])
            ?.toString() ??
        '';
    if (text.isNotEmpty && !text.trimLeft().startsWith('{')) {
      for (final match in findMessageLinks(text)) {
        index.links.add((url: match.uri.toString(), name: null));
      }
    }
  }

  return index;
}
