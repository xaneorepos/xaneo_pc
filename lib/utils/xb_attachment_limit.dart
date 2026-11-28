const freeAttachmentLimit = 4 * 1024 * 1024 * 1024;
const xbAttachmentLimit = 8 * 1024 * 1024 * 1024;

Future<void> checkLargeAttachment(
  int size,
  Future<int?> Function() loadLimit,
) async {
  if (size <= freeAttachmentLimit) return;
  final limit = size > xbAttachmentLimit
      ? xbAttachmentLimit
      : await loadLimit();
  if (limit == null) {
    throw const XbAttachmentLimitException(
      'Не удалось проверить лимит вложения.',
    );
  }
  if (size > limit) {
    throw XbAttachmentLimitException(
      'Максимальный размер файла — ${limit ~/ (1024 * 1024 * 1024)} ГБ.',
    );
  }
}

class XbAttachmentLimitException implements Exception {
  const XbAttachmentLimitException(this.message);

  final String message;

  @override
  String toString() => message;
}
