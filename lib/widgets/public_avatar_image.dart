import 'package:flutter/material.dart';

class PublicAvatarImage extends StatelessWidget {
  const PublicAvatarImage({
    super.key,
    required this.url,
    required this.size,
    required this.fallback,
    this.loadingBuilder,
  });

  final String url;
  final double size;
  final WidgetBuilder fallback;
  final ImageLoadingBuilder? loadingBuilder;

  static const _retryDelay = Duration(seconds: 45);
  static const _maxFailures = 128;
  static final _failures = <String, DateTime>{};

  static Uri? originFallback(Uri uri) {
    if (uri.scheme != 'https' ||
        uri.host != 'cdn.xaneo.ru' ||
        uri.port != 443 ||
        uri.userInfo.isNotEmpty ||
        uri.hasFragment) {
      return null;
    }
    const publicPaths = {
      'avatars',
      'group_avatars',
      'channel_avatars',
      'contact_avatars',
    };
    final parts = uri.pathSegments;
    if (parts.length < 3 ||
        parts.first != 'media' ||
        !publicPaths.contains(parts[1]) ||
        parts.any(
          (part) =>
              part.isEmpty ||
              part == '.' ||
              part == '..' ||
              part.contains('/') ||
              part.contains(r'\'),
        )) {
      return null;
    }
    return uri.replace(host: 'xaneo.ru');
  }

  static bool _shouldTry(String url) {
    final retryAt = _failures[url];
    if (retryAt == null) return true;
    if (DateTime.now().isBefore(retryAt)) return false;
    _failures.remove(url);
    return true;
  }

  static void _markFailed(String url) {
    if (_failures.containsKey(url)) return;
    if (_failures.length >= _maxFailures)
      _failures.remove(_failures.keys.first);
    _failures[url] = DateTime.now().add(_retryDelay);
  }

  @override
  Widget build(BuildContext context) {
    final source = Uri.tryParse(url);
    final origin = source == null ? null : originFallback(source)?.toString();
    final candidates = [url, if (origin != null) origin];
    final cacheSize = (size * MediaQuery.devicePixelRatioOf(context)).ceil();

    Widget load(BuildContext context, int index) {
      while (index < candidates.length && !_shouldTry(candidates[index])) {
        index++;
      }
      if (index == candidates.length) return fallback(context);

      final candidate = candidates[index];
      return Image.network(
        candidate,
        width: size,
        height: size,
        cacheWidth: cacheSize,
        cacheHeight: cacheSize,
        fit: BoxFit.cover,
        loadingBuilder: loadingBuilder,
        errorBuilder: (context, error, stackTrace) {
          _markFailed(candidate);
          return load(context, index + 1);
        },
      );
    }

    return load(context, 0);
  }
}
