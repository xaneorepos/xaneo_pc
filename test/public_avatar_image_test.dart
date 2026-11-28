import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/widgets/public_avatar_image.dart';

String _source(Image image) =>
    ((image.image as ResizeImage).imageProvider as NetworkImage).url;

void main() {
  testWidgets(
    'CDN failure tries the public origin and avoids immediate repeats',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (value) {
              context = value;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      const cdn = 'https://cdn.xaneo.ru/media/avatars/avatars/example.png?v=2';
      const origin = 'https://xaneo.ru/media/avatars/avatars/example.png?v=2';
      final avatar = PublicAvatarImage(
        url: cdn,
        size: 32,
        fallback: (_) => const Text('A'),
      );
      final first = avatar.build(context) as Image;
      expect(_source(first), cdn);

      final error = NetworkImageLoadException(
        statusCode: 500,
        uri: Uri.parse(cdn),
      );
      final second = first.errorBuilder!(context, error, null) as Image;
      expect(_source(second), origin);
      expect(_source(avatar.build(context) as Image), origin);
      expect(second.errorBuilder!(context, error, null), isA<Text>());
      expect(avatar.build(context), isA<Text>());
    },
  );

  test('origin fallback only maps public avatars on the configured CDN', () {
    for (final url in [
      'https://cdn.xaneo.ru/media/secure_files/photo.png',
      'https://cdn.xaneo.ru/media/avatars/%2fprivate.png',
      'https://cdn.xaneo.ru:8443/media/avatars/photo.png',
      'https://cdn.xaneo.ru.evil.example/media/avatars/photo.png',
      'https://user@cdn.xaneo.ru/media/avatars/photo.png',
    ]) {
      expect(PublicAvatarImage.originFallback(Uri.parse(url)), isNull);
    }
  });
}
