import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../utils/xb_media_cache.dart';
import 'xb_reaction_picker.dart';

final _personId = RegExp(r'^[1-9][0-9]{0,19}$');

final _nameAssetUuid = RegExp(
  r'^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$',
  caseSensitive: false,
);

String? _nameAssetId(String value) {
  final id = value.startsWith('[xe:') && value.endsWith(']')
      ? value.substring(4, value.length - 1)
      : value;
  return _nameAssetUuid.hasMatch(id) ? id.toLowerCase() : null;
}

List<String> xbNameEmojiValues(Object? value) {
  if (value is! List || value.isEmpty) return const [];
  final first = value.last;
  return first is String && first.isNotEmpty && first.length <= 64
      ? [first]
      : const [];
}

Map<String, dynamic>? xbMessagePerson(Map? message) {
  if (message == null ||
      message['message_type'] == 'channel_post_mirror' ||
      message['chat_id']?.toString().startsWith('channel_') == true) {
    return null;
  }
  final raw = message['author'];
  final author = raw is Map ? raw : const {};
  if (author['identity_type'] == 'channel') return null;
  return {
    'id': author['id'] ?? message['author_id'] ?? message['sender_id'],
    'name_emojis': author['name_emojis'] ?? message['author_name_emojis'],
    'is_deleted': author['is_deleted'] ?? message['author_is_deleted'],
    'is_active': author['is_active'],
  };
}

Map<String, dynamic>? xbForwardedPerson(Map? forwarded) {
  if (forwarded?['show_attribution'] != true ||
      forwarded?['original_author_type'] == 'channel')
    return null;
  return {
    'id': forwarded!['original_author_id'],
    'name_emojis': forwarded['original_author_name_emojis'],
  };
}

Map<String, dynamic> xbContactPerson(Map contact) => {
  'id': contact['contact_user_id'],
  'name_emojis': contact['contact_user_name_emojis'],
  'is_deleted': contact['contact_user_is_deleted'],
};

/// Plain-text surfaces such as OS notification titles can display Unicode.
String xbPlainDisplayName(String name, Map? person) {
  if (person?['is_deleted'] == true || person?['is_active'] == false)
    return name;
  final values = xbNameEmojiValues(person?['name_emojis']);
  if (values.isEmpty || _nameAssetId(values.first) != null) return name;
  return '$name ' + values.first;
}

/// A person's display name and their server-provided emoji.
class XbDisplayName extends StatelessWidget {
  const XbDisplayName(
    this.name, {
    super.key,
    required this.dio,
    this.person,
    this.lookupIfMissing = false,
    this.style,
    this.overflow,
    this.maxLines,
    this.textAlign,
  });

  final String name;
  final Dio? dio;
  final Map? person;
  final bool lookupIfMissing;
  final TextStyle? style;
  final TextOverflow? overflow;
  final int? maxLines;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final text = Text(
      name,
      style: style,
      maxLines: maxLines,
      overflow: overflow,
      textAlign: textAlign,
    );
    final person = this.person;
    if (person == null ||
        person['is_deleted'] == true ||
        person['is_active'] == false) {
      return text;
    }
    final id = (person['id'] ?? person['user_id'])?.toString();
    final values = person['name_emojis'];
    final uid = id != null && _personId.hasMatch(id) ? id : null;
    if (values is! List && lookupIfMissing && uid != null && dio != null) {
      return XbCallDisplayName(
        name,
        dio: dio,
        userId: uid,
        style: style,
        maxLines: maxLines,
        overflow: overflow,
        textAlign: textAlign,
      );
    }
    final items = xbNameEmojiValues(values);
    if (items.isEmpty) return text;
    final value = items.first;
    final size =
        style?.fontSize ?? DefaultTextStyle.of(context).style.fontSize ?? 14;
    final asset = _nameAssetId(value);
    final api = dio;
    if (asset != null && (api == null || uid == null)) return text;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: text),
        const SizedBox(width: 4),
        if (asset != null)
          XbReactionGlyph.name(
            key: ValueKey((uid, value)),
            dio: api!,
            assetId: asset,
            nameUserId: uid!,
            size: size,
          )
        else
          Text(
            value,
            style: TextStyle(
              fontFamily: 'Noto Color Emoji',
              fontFamilyFallback: const [
                'Segoe UI Emoji',
                'Apple Color Emoji',
                'Noto Emoji',
              ],
              fontSize: size,
            ),
            maxLines: 1,
          ),
      ],
    );
  }
}

final _nameLookups =
    Expando<Map<(String, String, int), Future<Map<String, dynamic>?>>>();

/// Resolves profile data when the surrounding chat or contact is incomplete.
class XbCallDisplayName extends StatefulWidget {
  const XbCallDisplayName(
    this.name, {
    super.key,
    required this.dio,
    required this.userId,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
  });

  final String name;
  final Dio? dio;
  final String? userId;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;

  @override
  State<XbCallDisplayName> createState() => _XbCallDisplayNameState();
}

class _XbCallDisplayNameState extends State<XbCallDisplayName> {
  (Dio, String, String, int)? _scope;
  Future<Map<String, dynamic>?>? _person;

  @override
  void initState() {
    super.initState();
    _updateRequest();
  }

  @override
  void didUpdateWidget(covariant XbCallDisplayName oldWidget) {
    super.didUpdateWidget(oldWidget);
    _updateRequest();
  }

  void _updateRequest() {
    final dio = widget.dio;
    final id = widget.userId;
    if (dio == null || id == null || !_personId.hasMatch(id)) {
      _scope = null;
      _person = null;
      return;
    }
    final origin = dio.options.baseUrl;
    final epoch = xbMediaSessionEpoch(dio);
    final scope = (dio, origin, id, epoch);
    if (_scope == scope) return;
    _scope = scope;
    final pending = _nameLookups[dio] ??= {};
    final key = (origin, id, epoch);
    _person = pending[key] ??= _fetch(dio, id, origin, epoch).whenComplete(() {
      pending.remove(key);
    });
  }

  Future<Map<String, dynamic>?> _fetch(
    Dio dio,
    String id,
    String origin,
    int epoch,
  ) async {
    final uri = Uri.parse(origin).resolve('/api/v1/user/$id/');
    final watch = Stopwatch()..start();
    try {
      final response = await dio.getUri<Map<String, dynamic>>(
        uri,
        options: Options(receiveTimeout: const Duration(seconds: 5)),
      );
      if (epoch != xbMediaSessionEpoch(dio) || origin != dio.options.baseUrl)
        return null;
      final data = response.data;
      final ok = response.statusCode == 200 && data?['id']?.toString() == id;
      xbMediaLog(
        'name-profile',
        'host=${uri.host}'
                ' http=${response.statusCode}'
                ' elapsedMs=${watch.elapsedMilliseconds}'
                ' hasNameEmoji=' +
            xbNameEmojiValues(data?['name_emojis']).isNotEmpty.toString(),
        warning: !ok,
      );
      return ok ? data : null;
    } on DioException catch (error) {
      xbMediaLog(
        'name-profile',
        'host=${uri.host}'
            ' ${xbMediaFailure(error)} elapsedMs=${watch.elapsedMilliseconds}',
        warning: true,
      );
      return null;
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map<String, dynamic>?>(
    key: ValueKey(_scope),
    future: _person,
    builder: (_, snapshot) => XbDisplayName(
      widget.name,
      dio: widget.dio,
      person: snapshot.data,
      style: widget.style,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
      textAlign: widget.textAlign,
    ),
  );
}
