import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../services/api_service.dart';
import '../services/logger_service.dart';

typedef _Scope = (String, int);
typedef _Entry = ({DateTime stored, Uint8List bytes});

int xbMediaSessionEpoch(Dio dio) =>
    dio.options.extra[ApiService.sessionCacheEpochKey] as int? ?? 0;

/// Bounded, session-scoped cache for private images. Only successful reads are
/// retained, and a request started under a previous session cannot refill it.
class XbMediaCache {
  XbMediaCache({
    required this.lifetime,
    required this.maximumEntries,
    required this.maximumBytes,
  });

  final Duration lifetime;
  final int maximumEntries;
  final int maximumBytes;
  final _partitions = Expando<_MediaPartition>();

  _Scope _scope(Dio dio) => (dio.options.baseUrl, xbMediaSessionEpoch(dio));

  _MediaPartition _partition(Dio dio) {
    final scope = _scope(dio);
    final previous = _partitions[dio];
    if (previous != null && previous.scope == scope) return previous;
    return _partitions[dio] = _MediaPartition(scope);
  }

  Uint8List? read(Dio dio, Uri uri) {
    final partition = _partition(dio);
    final entry = partition.ready.remove(uri);
    if (entry == null) return null;
    if (DateTime.now().difference(entry.stored) >= lifetime) {
      partition.bytes -= entry.bytes.length;
      return null;
    }
    partition.ready[uri] = entry;
    return entry.bytes;
  }

  Future<Uint8List?> load(
    Dio dio,
    Uri uri,
    String label,
    Future<Uint8List?> Function() fetch,
  ) {
    final cached = read(dio, uri);
    if (cached != null) {
      xbMediaLog(label, 'source=memory bytes=' + cached.length.toString());
      return Future.value(cached);
    }
    final partition = _partition(dio);
    return partition.pending[uri] ??= _fetch(dio, uri, partition, fetch)
        .whenComplete(() {
          partition.pending.remove(uri);
        });
  }

  Future<Uint8List?> _fetch(
    Dio dio,
    Uri uri,
    _MediaPartition partition,
    Future<Uint8List?> Function() fetch,
  ) async {
    final bytes = await fetch();
    if (!identical(_partitions[dio], partition) ||
        _scope(dio) != partition.scope) {
      return null;
    }
    if (bytes == null || bytes.length > maximumBytes) return bytes;
    while (partition.ready.isNotEmpty &&
        (partition.ready.length >= maximumEntries ||
            partition.bytes + bytes.length > maximumBytes)) {
      final oldest = partition.ready.keys.first;
      partition.bytes -= partition.ready.remove(oldest)!.bytes.length;
    }
    partition.ready[uri] = (stored: DateTime.now(), bytes: bytes);
    partition.bytes += bytes.length;
    return bytes;
  }

  void clear(Dio dio) {
    _partitions[dio] = null;
  }
}

class _MediaPartition {
  _MediaPartition(this.scope);

  final _Scope scope;
  final ready = <Uri, _Entry>{};
  final pending = <Uri, Future<Uint8List?>>{};
  int bytes = 0;
}

/// Keep request URLs, account IDs, tokens and response bodies out of the log.
void xbMediaLog(String stage, String result, {bool warning = false}) {
  if (warning) {
    Logger.warning('XBMedia', 'stage=$stage $result');
  } else {
    Logger.info('XBMedia', 'stage=$stage $result');
  }
}

String xbMediaFailure(DioException error) =>
    'error=' +
    error.type.name +
    ' http=' +
    (error.response?.statusCode?.toString() ?? 'none');
