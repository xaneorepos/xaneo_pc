import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/utils/profile_media_index.dart';

void main() {
  test('indexes each shared media tab in a background isolate', () async {
    final index = await compute<ProfileMediaSource, ProfileMediaIndex>(
      buildProfileMediaIndex,
      (
        messages: [
          {'id': 1, 'content': 'Открыть example.org'},
          {'id': 2, 'attached_file_id': 42, 'attached_file_name': 'cover.PNG'},
          {'id': 3, 'file_url': 'https://cdn.example.org/report.pdf'},
          {'id': 4, 'file_url': 'https://cdn.example.org/song.mp3'},
          {'id': '5', 'content': 'https://example.com/keep-hidden'},
          {'id': '6', 'content': 'ciphertext'},
        ],
        decryptedMessages: {
          5: '{"type":"voice","file_id":43}',
          6: 'https://example.com/from-decrypted-message',
        },
        fileMetadata: {},
        apiBaseUrl: 'https://app.example.org:8443/api',
      ),
    );

    expect(index.media.single, (
      url: 'https://app.example.org:8443/api/files/download/42/',
      name: 'cover.PNG',
    ));
    expect(index.files.single.url, 'https://cdn.example.org/report.pdf');
    expect(index.music.single.url, 'https://cdn.example.org/song.mp3');
    expect(
      index.voice.single.url,
      'https://app.example.org:8443/api/files/download/43/',
    );
    expect(index.links.map((item) => item.url), [
      'https://example.org',
      'https://example.com/from-decrypted-message',
    ]);
  });
}
