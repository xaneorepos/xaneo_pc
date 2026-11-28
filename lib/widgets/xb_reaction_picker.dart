import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../utils/xb_media_cache.dart';

import 'xb_feature_modal.dart';

final _assetId = RegExp(r'^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$');
final _token = RegExp(r'^\[xe:([a-f0-9-]+)\]$');

Uri _expressionUri(Dio dio, String path, [Map<String, String>? query]) {
  return Uri.parse(
    dio.options.baseUrl,
  ).resolve('/api/expressions/$path').replace(queryParameters: query);
}

final xbEmojiPattern = RegExp(
  r'\[xe:([a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12})\]',
);

Future<void> authorizeXbEmojis(
  Dio dio, {
  required String text,
  required String cipher,
  required String chatId,
  DateTime? sendAt,
}) async {
  final ids = xbEmojiPattern
      .allMatches(text)
      .map((match) => match.group(1)!)
      .toSet();
  if (ids.isEmpty) return;
  final response = await dio.postUri<Map<String, dynamic>>(
    _expressionUri(dio, 'authorize/'),
    data: {
      'ids': ids.toList(),
      'encrypted_text': cipher,
      'chat_id': chatId,
      if (sendAt != null) 'send_at': sendAt.toUtc().toIso8601String(),
    },
  );
  final authorized = response.data?['authorized'];
  if (response.statusCode != 200 ||
      authorized is! List ||
      !ids.every(authorized.contains)) {
    throw StateError('Не удалось подтвердить отправку кастомных эмодзи.');
  }
}

Future<String?> chooseXbReaction(BuildContext context, Dio dio) =>
    chooseXbEmoji(context, dio, title: 'Кастомные реакции XB');

Future<String?> chooseXbEmoji(
  BuildContext context,
  Dio dio, {
  String title = 'Кастомные эмодзи XB',
}) {
  return showXbFeatureModal<String>(
    context,
    builder: (context) => XbFeatureContent(
      title: Text(title),
      icon: Icons.emoji_emotions_outlined,
      content: SizedBox(
        width: 390,
        height: 300,
        child: XbEmojiLibrary(
          dio: dio,
          onSelected: (token) => Navigator.of(context).pop(token),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Закрыть'),
        ),
      ],
    ),
  );
}

class XbEmojiLibrary extends StatefulWidget {
  const XbEmojiLibrary({
    super.key,
    required this.dio,
    required this.onSelected,
    this.query = '',
    this.onScopeChanged,
  });

  final Dio dio;
  final ValueChanged<String> onSelected;
  final String query;
  final VoidCallback? onScopeChanged;

  @override
  State<XbEmojiLibrary> createState() => _XbEmojiLibraryState();
}

class _XbEmojiLibraryState extends State<XbEmojiLibrary> {
  final _requests = <String, Future<Map<String, dynamic>>>{};
  String? _packId;
  String? _packTitle;

  Future<Map<String, dynamic>> _load(String path) async {
    final response = await widget.dio.getUri<Map<String, dynamic>>(
      _expressionUri(widget.dio, path),
    );
    if (response.statusCode != 200 || response.data == null) {
      throw StateError('Could not load the emoji library');
    }
    return response.data!;
  }

  Widget _results(BuildContext context, Map<String, dynamic> data) {
    final browsingPacks = _packId == null;
    if (browsingPacks && data['custom_emoji_allowed'] != true) {
      return const Center(
        child: Text(
          'Кастомные эмодзи доступны с активной подпиской XB.',
          textAlign: TextAlign.center,
        ),
      );
    }

    final raw = data[browsingPacks ? 'packs' : 'assets'];
    final query = widget.query.toLowerCase();
    final items = (raw is List ? raw : const [])
        .whereType<Map>()
        .where((item) {
          final label = item[browsingPacks ? 'title' : 'name']?.toString() ?? '';
          return _assetId.hasMatch(item['id']?.toString() ?? '') &&
              (!browsingPacks || item['kind'] == 'emoji') &&
              label.toLowerCase().contains(query);
        })
        .toList();
    if (items.isEmpty) {
      return Center(
        child: Text(
          query.isNotEmpty
              ? 'По запросу ничего не найдено.'
              : browsingPacks
              ? 'Нет наборов эмодзи.'
              : 'В наборе пока нет эмодзи.',
          textAlign: TextAlign.center,
        ),
      );
    }

    if (browsingPacks) {
      return ListView.builder(
        key: const ValueKey('xb-emoji-packs'),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final pack = items[index];
          final title = pack['title']?.toString() ?? '';
          return Material(
            type: MaterialType.transparency,
            child: ListTile(
              dense: true,
              leading: const Icon(Icons.emoji_emotions_outlined),
              trailing: const Icon(Icons.chevron_right_rounded),
              title: Text(title),
              onTap: () {
                widget.onScopeChanged?.call();
                setState(() {
                  _packId = pack['id'].toString();
                  _packTitle = title;
                });
              },
            ),
          );
        },
      );
    }

    return GridView.builder(
      key: ValueKey(_packId),
      padding: const EdgeInsets.symmetric(horizontal: 8),
      itemCount: items.length,
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 56,
        mainAxisSpacing: 4,
        crossAxisSpacing: 4,
      ),
      itemBuilder: (context, index) {
        final asset = items[index];
        final token = '[xe:${asset['id']}]';
        return IconButton(
          tooltip: asset['name']?.toString(),
          onPressed: () => widget.onSelected(token),
          icon: XbReactionGlyph(dio: widget.dio, emoji: token, size: 32),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final packId = _packId;
    final path = packId == null ? 'packs/' : 'packs/$packId/';
    return Column(
      children: [
        if (packId != null)
          Row(
            children: [
              IconButton(
                tooltip: 'К наборам',
                onPressed: () {
                  widget.onScopeChanged?.call();
                  setState(() {
                    _packId = null;
                    _packTitle = null;
                  });
                },
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              Expanded(
                child: Text(_packTitle ?? '', overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        Expanded(
          child: FutureBuilder<Map<String, dynamic>>(
            future: _requests.putIfAbsent(path, () => _load(path)),
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                );
              }
              final data = snapshot.data;
              if (data != null) return _results(context, data);
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Не удалось загрузить эмодзи.'),
                    TextButton(
                      onPressed: () => setState(() {
                        _requests.remove(path);
                      }),
                      child: const Text('Повторить'),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

final _nameMedia = XbMediaCache(
  lifetime: const Duration(minutes: 1),
  maximumEntries: 40,
  maximumBytes: 2 * 1024 * 1024,
);

class XbReactionGlyph extends StatefulWidget {
  const XbReactionGlyph({
    super.key,
    required this.dio,
    required this.emoji,
    required this.size,
    this.messageId,
    this.inlineMessageId,
  }) : nameAssetId = null,
       nameUserId = null;

  const XbReactionGlyph.name({
    super.key,
    required this.dio,
    required String assetId,
    required String nameUserId,
    required this.size,
  }) : nameAssetId = assetId,
       nameUserId = nameUserId,
       emoji = '',
       messageId = null,
       inlineMessageId = null;

  final Dio dio;
  final String emoji;
  final double size;
  final String? messageId;
  final String? inlineMessageId;
  final String? nameUserId;
  final String? nameAssetId;

  @override
  State<XbReactionGlyph> createState() => _XbReactionGlyphState();
}

class _XbReactionGlyphState extends State<XbReactionGlyph> {
  Future<Uint8List?>? _image;
  Uint8List? _decodeFailure;

  @override
  void initState() {
    super.initState();
    _image = _load();
  }

  @override
  void didUpdateWidget(covariant XbReactionGlyph oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.emoji != widget.emoji ||
        oldWidget.messageId != widget.messageId ||
        oldWidget.inlineMessageId != widget.inlineMessageId ||
        oldWidget.nameUserId != widget.nameUserId ||
        oldWidget.nameAssetId != widget.nameAssetId ||
        oldWidget.dio != widget.dio) {
      _image = _load();
    }
  }

  Future<Uint8List?>? _load() {
    final id = widget.nameAssetId ?? _token.firstMatch(widget.emoji)?.group(1);
    if (id == null || !_assetId.hasMatch(id)) return null;
    final user = widget.nameUserId;
    if (user == null) return _fetch(widget.dio, _mediaUri(id));
    final dio = widget.dio;
    final uri = _mediaUri(id);
    return _nameMedia.load(dio, uri, 'name-emoji', () => _fetchName(dio, uri));
  }

  Future<Uint8List?> _fetchName(Dio dio, Uri uri) async {
    final posterUri = uri.replace(
      queryParameters: {...uri.queryParameters, 'still': '1'},
    );
    final poster = await _fetch(dio, posterUri, stage: 'name-poster');
    if (poster != null) return poster;
    return _fetch(dio, uri, stage: 'name-original');
  }

  Uri _mediaUri(String id) => _expressionUri(widget.dio, 'media/$id/', {
    'kind': 'emoji',
    if (widget.messageId != null) 'reaction': widget.messageId!,
    if (widget.inlineMessageId != null) 'message': widget.inlineMessageId!,
    if (widget.nameUserId != null) 'user': widget.nameUserId!,
  });

  Future<Uint8List?> _fetch(Dio dio, Uri uri, {String? stage}) async {
    final watch = stage == null ? null : (Stopwatch()..start());
    try {
      final image = await dio.getUri<List<int>>(
        uri,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: false,
        ),
      );
      final bytes = image.data;
      final ok = image.statusCode == 200 && bytes != null && bytes.isNotEmpty;
      final supported = ok && (stage == null || _isWebp(bytes));
      if (stage != null) {
        xbMediaLog(
          stage,
          'host=${uri.host}'
                  ' http=${image.statusCode}'
                  ' bytes=${bytes?.length ?? 0}'
                  ' elapsedMs=${watch!.elapsedMilliseconds}' +
              (ok && !supported ? ' result=invalid-webp' : ''),
          warning: !supported,
        );
      }
      if (!supported) return null;
      return Uint8List.fromList(bytes);
    } on DioException catch (error) {
      if (stage != null) {
        xbMediaLog(
          stage,
          'host=${uri.host}'
          ' ${xbMediaFailure(error)} elapsedMs=${watch!.elapsedMilliseconds}',
          warning: true,
        );
      }
      return null;
    }
  }

  bool _isWebp(List<int> bytes) {
    if (bytes.length < 12) return false;
    return String.fromCharCodes(bytes.take(4)) == 'RIFF' &&
        String.fromCharCodes(bytes.skip(8).take(4)) == 'WEBP';
  }

  @override
  Widget build(BuildContext context) {
    if (_image == null)
      return Text(widget.emoji, style: TextStyle(fontSize: widget.size));
    return FutureBuilder<Uint8List?>(
      future: _image,
      builder: (context, snapshot) => SizedBox.square(
        dimension: widget.size,
        child: snapshot.hasData
            ? Image.memory(
                snapshot.data!,
                fit: BoxFit.contain,
                errorBuilder: (_, error, trace) {
                  if (widget.nameUserId == null) {
                    return const Icon(Icons.emoji_emotions_outlined);
                  }
                  if (!identical(_decodeFailure, snapshot.data)) {
                    _decodeFailure = snapshot.data;
                    xbMediaLog(
                      'name-emoji',
                      'result=decode-failed',
                      warning: true,
                    );
                  }
                  return const SizedBox.shrink();
                },
              )
            : widget.nameUserId == null
            ? Icon(Icons.emoji_emotions_outlined, size: widget.size)
            : null,
      ),
    );
  }
}
