import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/xb_media_cache.dart';
import '../l10n/xb_subscription_localizations.dart';
import 'xb_subscription_modal.dart';
import 'xb_feature_modal.dart';
import 'xb_reaction_picker.dart';
import 'xb_subscription_design.dart' show XbLoadingMark;
import 'xb_display_name.dart';
import 'custom_toast.dart';

Map<String, dynamic> _map(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

Uri _api(Dio dio, String path) =>
    Uri.parse(dio.options.baseUrl).resolve('/api/$path');

Map<String, dynamic> _successful(Response response) {
  if (response.statusCode != 200) {
    throw DioException.badResponse(
      statusCode: response.statusCode ?? 500,
      requestOptions: response.requestOptions,
      response: response,
    );
  }
  return _map(response.data);
}

String? xbPeerId(dynamic chatUser) {
  if (chatUser is! Map) return null;
  final id = (chatUser['id'] ?? chatUser['user_id'])?.toString();
  return id != null && RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(id) ? id : null;
}

Color? _color(dynamic value) =>
    value is String && RegExp(r'^#[0-9a-fA-F]{6}$').hasMatch(value)
    ? Color(0xFF000000 | int.parse(value.substring(1), radix: 16))
    : null;

Uri? xbAppearanceMediaUri(Dio dio, Object? value) {
  if (value is! String) return null;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      uri.hasScheme ||
      uri.hasAuthority ||
      uri.hasFragment ||
      !RegExp(
        r'^/api/(?:v1/)?xb/chat-appearance/[1-9][0-9]{0,19}/(?:background|profile-cover)/$',
      ).hasMatch(uri.path) ||
      uri.queryParameters.keys.any((key) => key != 'v'))
    return null;
  return Uri.parse(dio.options.baseUrl).resolveUri(uri);
}

const _showPeerKey = 'show_xb_peer_appearance';
final _showPeer = ValueNotifier<bool>(true);
bool _peerSettingReady = false;
final _loadPeerSetting = SharedPreferences.getInstance().then((prefs) {
  _peerSettingReady = true;
  _showPeer.value = prefs.getBool(_showPeerKey) ?? true;
});

Future<void> _setShowPeer(bool enabled) async {
  await _loadPeerSetting;
  _showPeer.value = enabled;
  await (await SharedPreferences.getInstance()).setBool(_showPeerKey, enabled);
}

class XbChatStyle {
  XbChatStyle(Map<String, dynamic> config)
    : _colors = _map(config['colors']),
      _texts = _map(config['texts']);

  final Map<String, dynamic> _colors;
  final Map<String, dynamic> _texts;

  Color? color(String name) => _color(_colors[name]);

  String? text(String name) {
    final value = _texts[name];
    return value is String && value.trim().isNotEmpty ? value : null;
  }
}

final _appearanceMedia = XbMediaCache(
  lifetime: const Duration(minutes: 2),
  maximumEntries: 6,
  maximumBytes: 12 * 1024 * 1024,
);

typedef _PeerScope = (Dio, String, String, String?, int);

/// Chat and profile share data for the same peer without cancelling other peers.
class XbPeerAppearanceCache {
  final _peers = <_PeerScope, _PeerAppearanceSource>{};

  _PeerAppearanceSource _forPeer(Dio dio, String peer, String? viewer) {
    final key = (
      dio,
      dio.options.baseUrl,
      peer,
      viewer,
      xbMediaSessionEpoch(dio),
    );
    final existing = _peers.remove(key);
    final source = existing ?? _PeerAppearanceSource(key);
    _peers[key] = source;
    if (_peers.length > 6) {
      final idle = _peers.keys
          .where((entry) => entry != key && !_peers[entry]!.isObserved)
          .firstOrNull;
      if (idle != null) _peers.remove(idle)?.invalidate();
    }
    return source;
  }

  void clear() {
    for (final source in _peers.values) {
      source.invalidate();
    }
    _peers.clear();
  }
}

class _PeerAppearanceSource extends ChangeNotifier {
  _PeerAppearanceSource(this.key);

  final _PeerScope key;
  bool _valid = true;
  Map<String, dynamic>? _config;
  DateTime? _checkedAt;
  Future<Map<String, dynamic>?>? _pending;

  bool get isObserved => hasListeners;
  bool get isCurrent =>
      _valid &&
      key.$2 == key.$1.options.baseUrl &&
      key.$5 == xbMediaSessionEpoch(key.$1);

  void invalidate() {
    _valid = false;
    _config = null;
    _checkedAt = null;
  }

  Map<String, dynamic>? get recent {
    final checkedAt = _checkedAt;
    return isCurrent &&
            checkedAt != null &&
            DateTime.now().difference(checkedAt) <= const Duration(minutes: 1)
        ? _config
        : null;
  }

  Uri? media(Map<String, dynamic> config, {required bool cover}) {
    if (!isCurrent) return null;
    final value = cover
        ? _map(config['profile'])['cover_url']
        : config['background_url'];
    final uri = xbAppearanceMediaUri(key.$1, value);
    final kind = cover ? 'profile-cover' : 'background';
    return uri != null &&
            uri.path.endsWith('/$kind/') &&
            uri.pathSegments.contains(key.$3)
        ? uri
        : null;
  }

  Future<Map<String, dynamic>?> refresh({required bool force}) {
    if (!isCurrent) return Future.value(null);
    final pending = _pending;
    if (pending != null) return pending;
    final checkedAt = _checkedAt;
    if (!force &&
        checkedAt != null &&
        DateTime.now().difference(checkedAt) < const Duration(seconds: 2)) {
      return Future.value(_config);
    }
    return _pending = _fetch().whenComplete(() {
      _pending = null;
    });
  }

  Future<Map<String, dynamic>?> _fetch() async {
    final watch = Stopwatch()..start();
    final uri = _api(key.$1, 'xb/chat-appearance/' + key.$3 + '/');
    try {
      final response = await key.$1.getUri(
        uri,
        options: Options(receiveTimeout: const Duration(seconds: 8)),
      );
      if (!isCurrent) return null;
      final payload = _successful(response)['appearance'];
      final config = _map(payload);
      final profile = _map(config['profile']);
      xbMediaLog(
        'appearance-config',
        'host=${uri.host} http=200 elapsedMs=${watch.elapsedMilliseconds}'
            ' visible=${payload is Map}'
            " backgroundEnabled=${config['enabled'] == true}"
            " backgroundPresent=${config['background_url'] != null}"
            " profileEnabled=${profile['enabled'] == true}"
            " coverPresent=${profile['cover_url'] != null}",
      );
      _config = config;
      _checkedAt = DateTime.now();
      notifyListeners();
      return config;
    } on DioException catch (error) {
      xbMediaLog(
        'appearance-config',
        'host=${uri.host}'
            ' ${xbMediaFailure(error)} elapsedMs=${watch.elapsedMilliseconds}',
        warning: true,
      );
      if (isCurrent) {
        _config = null;
        _checkedAt = null;
        notifyListeners();
      }
      return null;
    }
  }

  Set<Uri?> _enabledMedia(Map<String, dynamic> config) => {
    if (config['enabled'] == true) media(config, cover: false),
    if (_map(config['profile'])['enabled'] == true) media(config, cover: true),
  };

  Uint8List? cachedImage(Uri? uri) {
    if (!isCurrent || uri == null) return null;
    return _appearanceMedia.read(key.$1, uri);
  }

  Future<Uint8List?> image(Uri uri) async {
    if (!isCurrent ||
        _config == null ||
        !_enabledMedia(_config!).contains(uri)) {
      return null;
    }
    final cached = cachedImage(uri);
    if (cached != null) return cached;
    final dio = key.$1;
    final stage = uri.path.endsWith('/profile-cover/') ? 'cover' : 'background';
    final bytes = await _appearanceMedia.load(
      dio,
      uri,
      stage,
      () => _fetchImage(dio, uri, stage),
    );
    final config = _config;
    if (!isCurrent ||
        bytes == null ||
        config == null ||
        !_enabledMedia(config).contains(uri))
      return null;
    return bytes;
  }

  Future<Uint8List?> _fetchImage(Dio dio, Uri uri, String stage) async {
    final watch = Stopwatch()..start();
    try {
      final reply = await dio.getUri<List<int>>(
        uri,
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: false,
          receiveTimeout: const Duration(seconds: 8),
        ),
      );
      final bytes = reply.data;
      final ok = reply.statusCode == 200 && bytes != null && bytes.isNotEmpty;
      xbMediaLog(
        stage,
        'host=${uri.host}'
        ' http=${reply.statusCode}'
        ' bytes=${bytes?.length ?? 0}'
        ' elapsedMs=${watch.elapsedMilliseconds}',
        warning: !ok,
      );
      return ok ? Uint8List.fromList(bytes) : null;
    } on DioException catch (error) {
      xbMediaLog(
        stage,
        'host=${uri.host}'
        ' ${xbMediaFailure(error)} elapsedMs=${watch.elapsedMilliseconds}',
        warning: true,
      );
      return null;
    }
  }
}

class XbProfilePalette {
  XbProfilePalette(Map<String, dynamic> profile)
    : background = _color(profile['background']),
      surface = _color(profile['surface']),
      text = _color(profile['text']),
      muted = _color(profile['muted']),
      accent = _color(profile['accent']);

  final Color? background;
  final Color? surface;
  final Color? text;
  final Color? muted;
  final Color? accent;

  Color? get border => muted?.withValues(alpha: .22);
}

typedef XbProfileBuilder =
    Widget Function(
      BuildContext context,
      XbProfilePalette? palette,
      Widget cover,
    );

const _coverDecodeWidth = 1280;

typedef _PeerDecoration = ({
  List<Color> colors,
  Uint8List? image,
  String style,
  XbProfilePalette? palette,
});

class XbPeerDecoration extends StatefulWidget {
  const XbPeerDecoration({
    super.key,
    required this.dio,
    required this.userId,
    this.viewerId,
    this.cache,
    this.cover = false,
    this.onChatStyle,
    this.profileBuilder,
  }) : assert(profileBuilder == null || cover);

  final Dio dio;
  final String userId;
  final String? viewerId;
  final XbPeerAppearanceCache? cache;
  final bool cover;
  final ValueChanged<XbChatStyle?>? onChatStyle;
  final XbProfileBuilder? profileBuilder;

  @override
  State<XbPeerDecoration> createState() => _XbPeerDecorationState();
}

class _XbPeerDecorationState extends State<XbPeerDecoration>
    with WidgetsBindingObserver {
  final _localCache = XbPeerAppearanceCache();
  XbPeerAppearanceCache get _cache => widget.cache ?? _localCache;
  _PeerDecoration? _data;
  Uint8List? _decodeFailure;
  Timer? _timer;
  int _generation = 0;
  int _paintGeneration = 0;
  _PeerAppearanceSource? _source;
  Map<String, dynamic>? _lastConfig;
  bool _hasPainted = false;
  late int _sessionEpoch = xbMediaSessionEpoch(widget.dio);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _showPeer.addListener(_preferenceChanged);
    if (_peerSettingReady && _showPeer.value) {
      final source = _bind();
      _data = _decoration(source, source.recent);
    }
    _startTimer();
    unawaited(_load());
  }

  _PeerAppearanceSource _bind() {
    final source = _source;
    if (source != null && source.isCurrent) return source;
    _unbind();
    final next = _cache._forPeer(widget.dio, widget.userId, widget.viewerId);
    _source = next;
    next.addListener(_sourceChanged);
    return next;
  }

  void _unbind() {
    _source?.removeListener(_sourceChanged);
    _source = null;
    _lastConfig = null;
    _hasPainted = false;
    _paintGeneration++;
  }

  void _sourceChanged() {
    final source = _source;
    if (!mounted || !_showPeer.value || source == null || !source.isCurrent)
      return;
    _apply(source, source.recent);
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(
      widget.cover ? const Duration(seconds: 10) : const Duration(minutes: 1),
      (_) {
        final state = WidgetsBinding.instance.lifecycleState;
        if (state == null || state == AppLifecycleState.resumed)
          unawaited(_load(force: true));
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(_load(force: true));
  }

  @override
  void didUpdateWidget(covariant XbPeerDecoration oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.userId != oldWidget.userId ||
        widget.viewerId != oldWidget.viewerId ||
        widget.dio != oldWidget.dio ||
        widget.cache != oldWidget.cache ||
        widget.cover != oldWidget.cover ||
        _sessionEpoch != xbMediaSessionEpoch(widget.dio)) {
      _generation++;
      _sessionEpoch = xbMediaSessionEpoch(widget.dio);
      _unbind();
      _data = null;
      if (widget.cover != oldWidget.cover) _startTimer();
      unawaited(_load());
    }
  }

  void _preferenceChanged() {
    _generation++;
    _unbind();
    if (!_showPeer.value) {
      _cache.clear();
      _appearanceMedia.clear(widget.dio);
      setState(() => _data = null);
    }
    unawaited(_load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _unbind();
    _showPeer.removeListener(_preferenceChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  _PeerDecoration? _decoration(
    _PeerAppearanceSource source,
    Map<String, dynamic>? config,
  ) {
    if (config == null) return null;
    final cover = widget.cover;
    final profile = _map(config['profile']);
    final colors = _map(config['colors']);
    if ((cover ? profile['enabled'] : config['enabled']) != true) return null;
    final from = _color(cover ? profile['banner_from'] : colors['background']);
    final to = _color(cover ? profile['banner_to'] : colors['background']);
    if (from == null || to == null) return null;
    return (
      colors: [from, to],
      image: source.cachedImage(source.media(config, cover: cover)),
      style: cover ? profile['style']?.toString() ?? 'aurora' : 'background',
      palette: cover ? XbProfilePalette(profile) : null,
    );
  }

  Future<void> _load({bool force = false}) async {
    final generation = _generation;
    await _loadPeerSetting;
    if (!mounted ||
        generation != _generation ||
        _sessionEpoch != xbMediaSessionEpoch(widget.dio))
      return;
    if (!_showPeer.value ||
        !RegExp(r'^[1-9][0-9]{0,19}$').hasMatch(widget.userId)) {
      xbMediaLog(
        widget.cover ? 'cover' : 'background',
        !_showPeer.value ? 'result=viewer-disabled' : 'result=missing-peer',
      );
      widget.onChatStyle?.call(null);
      return;
    }
    final source = _bind();
    await source.refresh(force: force);
    if (mounted &&
        identical(source, _source) &&
        source.isCurrent &&
        generation == _generation &&
        _showPeer.value) {
      _apply(source, source.recent);
    }
  }

  void _apply(_PeerAppearanceSource source, Map<String, dynamic>? config) {
    if (_hasPainted && identical(_lastConfig, config)) return;
    _hasPainted = true;
    _lastConfig = config;
    final paint = ++_paintGeneration;
    final decoration = _decoration(source, config);
    setState(() => _data = decoration);
    if (!widget.cover) {
      widget.onChatStyle?.call(
        config?['enabled'] == true ? XbChatStyle(config!) : null,
      );
      if (widget.cache != null &&
          config != null &&
          _map(config['profile'])['enabled'] == true) {
        final uri = source.media(config, cover: true);
        if (uri != null && source.cachedImage(uri) == null) {
          unawaited(_warmCover(source, uri, paint));
        }
      }
    }
    if (config == null || decoration == null || decoration.image != null)
      return;
    final uri = source.media(config, cover: widget.cover);
    if (uri == null) {
      final value = widget.cover
          ? _map(config['profile'])['cover_url']
          : config['background_url'];
      xbMediaLog(
        widget.cover ? 'cover' : 'background',
        value == null
            ? 'result=no-file-configured'
            : 'result=rejected-media-url',
        warning: value != null,
      );
      return;
    }
    unawaited(_paintImage(source, uri, config, paint));
  }

  bool _canPaint(_PeerAppearanceSource source, int paint) =>
      mounted &&
      identical(source, _source) &&
      source.isCurrent &&
      _showPeer.value &&
      paint == _paintGeneration;

  Future<void> _paintImage(
    _PeerAppearanceSource source,
    Uri uri,
    Map<String, dynamic> config,
    int paint,
  ) async {
    final image = await source.image(uri);
    if (image != null && _canPaint(source, paint)) {
      setState(() => _data = _decoration(source, config));
    }
  }

  Future<void> _warmCover(
    _PeerAppearanceSource source,
    Uri uri,
    int paint,
  ) async {
    final image = await source.image(uri);
    if (image == null || !_canPaint(source, paint)) return;
    await precacheImage(
      ResizeImage.resizeIfNeeded(_coverDecodeWidth, null, MemoryImage(image)),
      context,
      onError: (_, _) {},
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = _showPeer.value && _source?.isCurrent == true ? _data : null;
    final profileBuilder = widget.profileBuilder;
    final decoration = data == null
        ? const SizedBox.shrink()
        : _buildDecoration(data);
    return profileBuilder == null
        ? decoration
        : profileBuilder(context, data?.palette, decoration);
  }

  Widget _buildDecoration(_PeerDecoration data) {
    final background = DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: data.colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: data.image == null
          ? const SizedBox.expand()
          : Image.memory(
              data.image!,
              fit: BoxFit.cover,
              width: double.infinity,
              height: double.infinity,
              cacheWidth: widget.cover ? _coverDecodeWidth : null,
              excludeFromSemantics: true,
              errorBuilder: (_, error, trace) {
                if (!identical(_decodeFailure, data.image)) {
                  _decodeFailure = data.image;
                  xbMediaLog(
                    widget.cover ? 'cover' : 'background',
                    'result=decode-failed',
                    warning: true,
                  );
                }
                return const SizedBox.expand();
              },
            ),
    );
    if (!widget.cover) return IgnorePointer(child: background);
    return SizedBox(
      width: double.infinity,
      height: data.style == 'minimal' && data.image == null ? 68 : 132,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: background,
      ),
    );
  }
}

Future<void> showXbNameEmojiEditor(
  BuildContext context,
  Dio dio, {
  void Function(String, List<String>)? onSaved,
}) async {
  try {
    final uri = _api(dio, 'expressions/name/');
    final selection = await showXbFeatureModal<List<String>>(
      context,
      builder: (_) => _XbNameEmojiPicker(dio: dio, uri: uri),
    );
    if (selection == null) return;
    final saved = await dio.postUri(uri, data: {'ids': selection});
    final result = _successful(saved);
    final userId = result['user_id']?.toString();
    if (userId != null) onSaved?.call(userId, xbNameEmojiValues(result['ids']));
    if (context.mounted) {
      CustomToast.show(
        context,
        'Эмодзи рядом с именем обновлён.',
        type: ToastType.success,
      );
    }
  } catch (_) {
    if (context.mounted) {
      CustomToast.show(
        context,
        'Не удалось изменить эмодзи рядом с именем.',
        type: ToastType.error,
      );
    }
  }
}

class _XbNameEmojiPicker extends StatefulWidget {
  const _XbNameEmojiPicker({required this.dio, required this.uri});

  final Dio dio;
  final Uri uri;

  @override
  State<_XbNameEmojiPicker> createState() => _XbNameEmojiPickerState();
}

class _XbNameEmojiPickerState extends State<_XbNameEmojiPicker> {
  final _cancel = CancelToken();
  late Future<Map<String, dynamic>> _profile = _loadProfile();

  Future<Map<String, dynamic>> _loadProfile() async =>
      _successful(await widget.dio.getUri(widget.uri, cancelToken: _cancel));

  void _retry() {
    setState(() {
      _profile = _loadProfile();
    });
  }

  @override
  void dispose() {
    _cancel.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>>(
      future: _profile,
      builder: (context, snapshot) {
        final profile = snapshot.data;
        final raw = profile?['free_emojis'];
        final free = raw is List ? raw.whereType<String>() : const <String>[];

        return XbFeatureContent(
          title: const Text('Эмодзи рядом с именем'),
          icon: Icons.emoji_emotions_outlined,
          content: SingleChildScrollView(
            child: switch (snapshot.connectionState) {
              ConnectionState.done when snapshot.hasError => Column(
                children: [
                  const Text('Не удалось загрузить эмодзи.'),
                  TextButton(
                    onPressed: _retry,
                    child: const Text('Повторить'),
                  ),
                ],
              ),
              ConnectionState.done => Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final emoji in free)
                    IconButton(
                      onPressed: () => Navigator.pop(context, [emoji]),
                      icon: Text(emoji, style: const TextStyle(fontSize: 22)),
                    ),
                ],
              ),
              _ => Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    XbLoadingMark(
                      color: Theme.of(context).colorScheme.onSurface,
                      animationsEnabled: !MediaQuery.disableAnimationsOf(context),
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Semantics(
                        liveRegion: true,
                        child: const Text('Загружаем эмодзи…'),
                      ),
                    ),
                  ],
                ),
              ),
            },
          ),
          actions: [
            if (profile != null)
              TextButton(
                onPressed: () => Navigator.pop(context, <String>[]),
                child: const Text('Убрать эмодзи'),
              ),
            if (profile?['allowed'] == true)
              TextButton(
                onPressed: () async {
                  final token = await chooseXbEmoji(context, widget.dio);
                  final id = token == null
                      ? null
                      : xbEmojiPattern.firstMatch(token)?.group(1);
                  if (!context.mounted || id == null) return;
                  Navigator.pop(context, [id]);
                },
                child: const Text('Выбрать из наборов XB'),
              ),
          ],
        );
      },
    );
  }
}

Future<void> showXbAppearanceEditor(BuildContext context, Dio dio) =>
    showXbFeatureModal<void>(
      context,
      width: 940,
      builder: (_) => _XbAppearanceEditor(dio: dio),
    );

class _XbAppearanceEditor extends StatefulWidget {
  const _XbAppearanceEditor({required this.dio});

  final Dio dio;

  @override
  State<_XbAppearanceEditor> createState() => _XbAppearanceEditorState();
}

class _XbAppearanceEditorState extends State<_XbAppearanceEditor> {
  static const _texts = {
    'empty_title': ('Приветствие', 100),
    'empty_description': ('Описание', 300),
    'input_placeholder': ('Подсказка для сообщения', 100),
    'status_online': ('В сети', 80),
    'status_offline': ('Не в сети', 80),
    'typing': ('Печатает', 80),
    'recording_voice': ('Записывает голосовое', 80),
    'sending_photo': ('Отправляет фото', 80),
    'sending_video': ('Отправляет видео', 80),
    'sending_file': ('Отправляет файл', 80),
  };
  static const _colors = {
    'background': 'Фон',
    'surface': 'Панели',
    'text': 'Текст',
    'muted': 'Подписи',
    'incoming_bg': 'Фон входящих',
    'incoming_text': 'Текст входящих',
    'outgoing_bg': 'Фон исходящих',
    'outgoing_text': 'Текст исходящих',
    'accent': 'Акцент',
    'banner_from': 'Начало градиента обложки',
    'banner_to': 'Конец градиента обложки',
  };

  Map<String, dynamic>? _config;
  final _formKey = GlobalKey<FormState>();
  bool _canEdit = false;
  bool _busy = true;
  String? _message;
  String _avatarGradient = '';
  int _previewMode = 0;
  Map<String, dynamic> _textsDraft = {};
  Map<String, dynamic> _colorsDraft = {};
  Map<String, dynamic> _profileDraft = {};

  Uri get _url => _api(widget.dio, 'xb/chat-appearance/');

  @override
  void initState() {
    super.initState();
    _loadAppearance();
  }

  Future<void> _loadAppearance() => _run(() async {
    await _loadPeerSetting;
    if (!mounted) return;
    final response = _successful(await widget.dio.getUri(_url));
    if (!mounted) return;
    _config = _map(response['appearance']);
    _canEdit = response['can_edit'] == true;
    _textsDraft = _map(_config!['texts']);
    _colorsDraft = _map(_config!['colors']);
    _profileDraft = _map(_config!['profile'])..remove('cover_url');
    _avatarGradient = _config!['avatar_gradient']?.toString() ?? '';
  });

  Future<void> _openSubscription() async {
    await XbSubscriptionModal.show(context: context);
    if (mounted) await _loadAppearance();
  }

  Future<void> _run(Future<void> Function() execute) async {
    if (mounted)
      setState(() {
        _busy = true;
        _message = null;
      });
    try {
      await execute();
    } catch (error) {
      final description = error is DioException
          ? _map(error.response?.data)['error']
          : null;
      _message = description is String
          ? description
          : 'Не удалось обновить оформление XB.';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _save() {
    if (_formKey.currentState?.validate() != true) return;
    _run(() async {
      _successful(
        await widget.dio.putUri(
          _url,
          data: {
            'enabled': _config?['enabled'] == true,
            'texts': _textsDraft,
            'colors': _colorsDraft,
            'profile': _profileDraft,
            if (_avatarGradient.isNotEmpty) 'avatar_gradient': _avatarGradient,
          },
        ),
      );
      if (mounted) Navigator.pop(context);
    });
  }

  void _image({required bool cover, required bool remove}) {
    _run(() async {
      final uri = _api(
        widget.dio,
        'xb/chat-appearance/${cover ? 'profile-cover' : 'background'}/',
      );
      final Response response;
      if (remove) {
        response = await widget.dio.deleteUri(uri);
      } else {
        final result = await FilePicker.pickFiles(
          type: FileType.custom,
          allowedExtensions: ['jpg', 'jpeg', 'png', 'webp'],
        );
        final file = result?.files.single;
        if (file?.path == null) return;
        if (file!.size > 8 * 1024 * 1024) {
          _message = 'Размер изображения не должен превышать 8 МиБ.';
          return;
        }
        response = await widget.dio.postUri(
          uri,
          data: FormData.fromMap({
            cover ? 'cover' : 'background': await MultipartFile.fromFile(
              file.path!,
              filename: file.name,
            ),
          }),
        );
      }
      final updated = _map(_successful(response)['appearance']);
      final cfg = _config!;
      cfg['background_url'] = updated['background_url'];
      cfg['profile'] = _map(updated['profile']);
      _message = remove ? 'Изображение удалено.' : 'Изображение сохранено.';
    });
  }

  Widget _field(String name, Map<String, dynamic> values) => TextFormField(
    initialValue: values[name]?.toString(),
    enabled: _canEdit && !_busy,
    decoration: InputDecoration(labelText: _colors[name]),
    validator: (value) => _color(value) == null ? 'Формат #RRGGBB' : null,
    onChanged: (value) => setState(() => values[name] = value.trim()),
  );

  Widget _imageActions({required bool cover}) {
    final uri = cover
        ? _map(_config?['profile'])['cover_url']
        : _config?['background_url'];
    return Wrap(
      spacing: 8,
      children: [
        if (_canEdit)
          TextButton(
            onPressed: _busy ? null : () => _image(cover: cover, remove: false),
            child: Text(cover ? 'Загрузить обложку' : 'Загрузить фон'),
          ),
        if (uri != null)
          TextButton(
            onPressed: _busy ? null : () => _image(cover: cover, remove: true),
            child: Text(cover ? 'Удалить обложку' : 'Удалить фон'),
          ),
      ],
    );
  }

  Widget _preview(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Color chatColor(String name, Color fallback) =>
        _color(_colorsDraft[name]) ?? fallback;
    Color profileColor(String name, Color fallback) =>
        _color(_profileDraft[name]) ?? fallback;
    String label(String name, String fallback) {
      final text = _textsDraft[name]?.toString() ?? '';
      return text.isEmpty ? fallback : text;
    }

    final avatarColors = _avatarGradient
        .split('|')
        .map(_color)
        .whereType<Color>()
        .toList();
    final avatar = Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: avatarColors.length == 2 ? null : scheme.primaryContainer,
        gradient: avatarColors.length == 2
            ? LinearGradient(colors: avatarColors)
            : null,
      ),
      child: const Icon(Icons.person_outline, size: 20),
    );

    Widget bubble(String text, {required bool outgoing}) => Align(
      alignment: outgoing
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 12),
        decoration: BoxDecoration(
          color: chatColor(
            outgoing ? 'outgoing_bg' : 'incoming_bg',
            scheme.surfaceContainerHighest,
          ),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: chatColor(
              outgoing ? 'outgoing_text' : 'incoming_text',
              scheme.onSurface,
            ),
          ),
        ),
      ),
    );
    final isProfile = _previewMode == 2;
    final foreground = isProfile
        ? profileColor('text', scheme.onSurface)
        : chatColor('text', scheme.onSurface);
    final muted = isProfile
        ? profileColor('muted', scheme.onSurfaceVariant)
        : chatColor('muted', scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Предпросмотр', style: theme.textTheme.titleSmall),
        Text('Глазами собеседника', style: theme.textTheme.bodySmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (index, title) in const [
              (0, 'Переписка'),
              (1, 'Пустой чат'),
              (2, 'Профиль'),
            ])
              ChoiceChip(
                label: Text(title),
                selected: _previewMode == index,
                onSelected: (_) => setState(() => _previewMode = index),
              ),
          ],
        ),
        const SizedBox(height: 10),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: Container(
            color: isProfile
                ? profileColor('surface', scheme.surfaceContainer)
                : chatColor('background', scheme.surfaceContainer),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (isProfile)
                  Container(
                    height: _profileDraft['style'] == 'minimal' ? 62 : 94,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          profileColor('banner_from', scheme.primaryContainer),
                          profileColor('banner_to', scheme.secondaryContainer),
                        ],
                      ),
                    ),
                  ),
                Container(
                  color: isProfile
                      ? profileColor('surface', scheme.surfaceContainer)
                      : chatColor('surface', scheme.surfaceContainerHighest),
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      avatar,
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              isProfile ? 'Ваш профиль' : 'Чат с вами',
                              style: TextStyle(
                                color: foreground,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            Text(
                              label('status_online', 'В сети'),
                              style: TextStyle(color: muted),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (!isProfile) ...[
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: _previewMode == 0
                        ? Column(
                            children: [
                              bubble(
                                'Привет! Рад тебя видеть.',
                                outgoing: false,
                              ),
                              bubble(
                                'Привет! Давай пообщаемся.',
                                outgoing: true,
                              ),
                            ],
                          )
                        : Padding(
                            padding: const EdgeInsets.symmetric(vertical: 22),
                            child: Column(
                              children: [
                                Text(
                                  label('empty_title', 'Нет сообщений'),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: foreground),
                                ),
                                Text(
                                  label(
                                    'empty_description',
                                    'Начните общение прямо сейчас',
                                  ),
                                  textAlign: TextAlign.center,
                                  style: TextStyle(color: muted),
                                ),
                              ],
                            ),
                          ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      label('input_placeholder', 'Сообщение'),
                      style: TextStyle(color: muted),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _controls(BuildContext context, Map<String, dynamic> cfg) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (_message != null)
        Text(
          _message!,
          style: TextStyle(color: Theme.of(context).colorScheme.primary),
        ),
      if (!_canEdit)
        Text(
          XbSubscriptionLocalizations.of(context)
              .text('messenger.premium.appearanceRequiresSubscription'),
        ),
      ValueListenableBuilder<bool>(
        valueListenable: _showPeer,
        builder: (context, value, child) => SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Показывать оформление собеседников'),
          value: value,
          onChanged: _setShowPeer,
        ),
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Показывать оформление чата'),
        value: cfg['enabled'] == true,
        onChanged: _canEdit && !_busy
            ? (value) => setState(() => cfg['enabled'] = value)
            : null,
      ),
      _imageActions(cover: false),
      ExpansionTile(
        title: const Text('Тексты чата'),
        children: [
          for (final text in _texts.entries)
            TextFormField(
              initialValue: _textsDraft[text.key]?.toString(),
              enabled: _canEdit && !_busy,
              maxLength: text.value.$2,
              maxLines: text.key == 'empty_description' ? 3 : 1,
              decoration: InputDecoration(
                labelText: text.value.$1,
                helperText: null,
                counterText: '',
              ),
              onChanged: (value) =>
                  setState(() => _textsDraft[text.key] = value.trim()),
            ),
        ],
      ),
      ExpansionTile(
        title: const Text('Цвета чата'),
        children: [
          for (final key in _colorsDraft.keys)
            if (_colors.containsKey(key)) _field(key, _colorsDraft),
        ],
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Показывать оформление профиля'),
        value: _profileDraft['enabled'] == true,
        onChanged: _canEdit && !_busy
            ? (value) => setState(() => _profileDraft['enabled'] = value)
            : null,
      ),
      _imageActions(cover: true),
      ExpansionTile(
        title: const Text('Стиль и цвета профиля'),
        children: [
          DropdownButtonFormField<String>(
            initialValue: _profileDraft['style']?.toString() ?? 'aurora',
            items: const [
              DropdownMenuItem(value: 'aurora', child: Text('Градиент')),
              DropdownMenuItem(value: 'grid', child: Text('Сетка')),
              DropdownMenuItem(value: 'minimal', child: Text('Минимализм')),
            ],
            onChanged: _canEdit && !_busy
                ? (style) {
                    if (style != null) {
                      setState(() => _profileDraft['style'] = style);
                    }
                  }
                : null,
          ),
          for (final key in _profileDraft.keys)
            if (_colors.containsKey(key)) _field(key, _profileDraft),
          TextFormField(
            initialValue: _avatarGradient,
            enabled: _canEdit && !_busy,
            decoration: const InputDecoration(
              labelText: 'Градиент аватара',
              hintText: '#RRGGBB|#RRGGBB',
            ),
            validator: (value) =>
                value != null &&
                    value.isNotEmpty &&
                    !RegExp(
                      r'^#[0-9a-fA-F]{6}\|#[0-9a-fA-F]{6}$',
                    ).hasMatch(value)
                ? 'Формат #RRGGBB|#RRGGBB'
                : null,
            onChanged: (value) =>
                setState(() => _avatarGradient = value.trim()),
          ),
        ],
      ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final cfg = _config;
    final l10n = XbSubscriptionLocalizations.of(context);
    return XbFeatureContent(
      title: const Text('Чат и профиль'),
      icon: Icons.palette_outlined,
      subtitle: 'Настройте, как собеседники видят ваш чат и профиль',
      content: cfg == null
          ? (_busy
                ? const Center(
                    widthFactor: 1,
                    heightFactor: 2,
                    child: CircularProgressIndicator(),
                  )
                : Text(_message ?? 'Оформление недоступно.'))
          : Form(
              key: _formKey,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final controls = _controls(context, cfg);
                  if (constraints.maxWidth < 680) {
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          controls,
                          const SizedBox(height: 16),
                          _preview(context),
                        ],
                      ),
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: SingleChildScrollView(child: controls)),
                      const SizedBox(width: 20),
                      Expanded(
                        child: SingleChildScrollView(child: _preview(context)),
                      ),
                    ],
                  );
                },
              ),
            ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Закрыть'),
        ),
        if (!_busy && cfg == null)
          TextButton(
            onPressed: _loadAppearance,
            child: const Text('Повторить'),
          ),
        if (cfg != null && !_canEdit)
          FilledButton(
            onPressed: _busy ? null : _openSubscription,
            child: Text(l10n.text('messenger.premium.menuTitle')),
          ),
        if (_canEdit)
          FilledButton(
            onPressed: _busy ? null : _save,
            child: const Text('Сохранить'),
          ),
      ],
    );
  }
}
