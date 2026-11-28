import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import '../lib/services/api_service.dart';
import '../lib/utils/xb_media_cache.dart';

void main() {
  test(
    'an old request cannot refill the cache after changing accounts',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://xaneo.example/api/v1/'));
      final image = Uri.parse('https://xaneo.example/background.webp');
      final cache = XbMediaCache(
        lifetime: const Duration(minutes: 1),
        maximumEntries: 2,
        maximumBytes: 8,
      );
      final pending = Completer<Uint8List?>();
      final stale = cache.load(dio, image, 'background', () => pending.future);
      dio.options.extra[ApiService.sessionCacheEpochKey] = 1;
      pending.complete(Uint8List.fromList([1]));
      expect(await stale, isNull);
      expect(cache.read(dio, image), isNull);
    },
  );

  test(
    'cache limits the total bytes and expires even successful reads',
    () async {
      final dio = Dio(BaseOptions(baseUrl: 'https://xaneo.example'));
      final a = Uri.parse('https://xaneo.example/a.webp');
      final b = Uri.parse('https://xaneo.example/b.webp');
      final cache = XbMediaCache(
        lifetime: const Duration(minutes: 1),
        maximumEntries: 2,
        maximumBytes: 4,
      );
      final bytes = Uint8List.fromList([1, 2, 3]);
      await cache.load(dio, a, 'background', () async => bytes);
      expect(cache.read(dio, a), same(bytes));
      await cache.load(dio, b, 'background', () async => bytes);
      expect(cache.read(dio, a), isNull);
      expect(cache.read(dio, b), same(bytes));
      final expired = XbMediaCache(
        lifetime: Duration.zero,
        maximumEntries: 2,
        maximumBytes: 4,
      );
      await expired.load(dio, a, 'background', () async => bytes);
      expect(expired.read(dio, a), isNull);
    },
  );
}
