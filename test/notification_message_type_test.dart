import 'package:flutter_test/flutter_test.dart';
import 'package:xaneo/l10n/app_localizations_en.dart';
import 'package:xaneo/l10n/app_localizations_ru.dart';
import 'package:xaneo/utils/notification_message_type.dart';

void main() {
  test('Win32 type captions have no leading emoji glyphs', () {
    final labels = AppLocalizationsRu();
    expect(windowsNotificationTypeLabel(labels.fayl_826d), 'Файл');
    expect(windowsNotificationTypeLabel(labels.opros_6ff1), 'Опрос');
    expect(windowsNotificationTypeLabel(labels.fotografiya_5709), 'Фотография');
    expect(windowsNotificationTypeLabel(labels.audiozapis_867d), 'Аудиозапись');
  });

  test('recognizes structured encrypted bodies and server event names', () {
    expect(
      notificationMessageType('  {"type":"todo_list","tasks":[]}'),
      'Список задач',
    );
    expect(
      notificationMessageType(
        '{"type":"poll","question":"What next?"}',
        message: {'message_type': 'poll'},
      ),
      'Опрос',
    );
    expect(notificationMessageType('', eventType: 'poll_message'), 'Опрос');
    expect(
      notificationMessageType(
        '',
        message: {'message_type': 'todo_list_message'},
      ),
      'Список задач',
    );
    expect(
      notificationMessageType('{"type":"voice","file_id":"7"}'),
      'Голосовое сообщение',
    );
    expect(
      notificationMessageType('', eventType: 'video_message'),
      'Видеосообщение',
    );
    expect(notificationMessageType('{"type":"call","duration":12}'), 'Звонок');
  });

  test('a poll-shaped text body cannot turn the notification into a poll', () {
    const body =
        '{"type":"poll","is_native":true,"question":"What next?",'
        '"options":["A","B"],"files":[{"file_name":"pretend.pdf"}]}';
    expect(notificationMessageType(body), isNull);
    expect(
      notificationMessageType(
        body,
        eventType: 'encrypted_message',
        message: {'message_type': 'regular'},
      ),
      isNull,
    );
    expect(notificationMessageType('{"type":"poll_message"}'), isNull);
    expect(notificationMessageType(body, eventType: 'poll_message'), 'Опрос');
  });

  test('distinguishes attachment kinds across payload and server metadata', () {
    expect(
      notificationMessageType(
        '',
        eventType: 'file_message',
        message: {
          'message_data': {
            'attachment': {'mime_type': 'video/webm'},
          },
        },
      ),
      'Видео',
    );
    expect(
      notificationMessageType(
        '{"type":"file","mime_type":"image/png"}',
        message: {'attached_file_id': '42'},
      ),
      'Фотография',
    );
    expect(
      notificationMessageType('', message: {'attached_file_name': 'clip.MP4'}),
      'Видео',
    );
    expect(
      notificationMessageType('{"type":"file","mime_type":"audio/mpeg"}'),
      'Аудиозапись',
    );
    expect(
      notificationMessageType(
        '',
        message: {
          'attached_file_type': 'image/png',
          'attached_file_kind': 'document',
        },
      ),
      'Файл',
    );
    expect(notificationMessageType('', eventType: 'file_message'), 'Файл');
    expect(
      notificationMessageType(
        '{"type":"media","files":[{"file_name":"photo.jpg"},{"file_name":"report.pdf"}]}',
      ),
      'Вложение',
    );
  });

  test('labels follow the app locale and ordinary text stays available', () {
    expect(
      notificationMessageType(
        '',
        eventType: 'poll_message',
        labels: AppLocalizationsEn(),
      ),
      AppLocalizationsEn().opros_6ff1,
    );
    expect(notificationMessageType('{"custom":"paste"}'), isNull);
    expect(notificationMessageType('  {not valid JSON'), isNull);
    expect(notificationMessageType('Hello'), isNull);
  });
}
