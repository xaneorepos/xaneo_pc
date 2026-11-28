import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/widgets/xb_personalization.dart';

void main() {
  testWidgets(
    'a second chat and a late image cannot replace the current appearance',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final dio = Dio(BaseOptions(baseUrl: 'https://xaneo.example/api/v1/'));
      final cache = XbPeerAppearanceCache();
      final firstPeer = Completer<void>();
      final secondPeer = Completer<void>();
      final oldImage = Completer<void>();
      final configRequests = <String>[];
      final imageRequests = <String>[];
      var version = 1;
      final pixels = base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGMQVDIGAACuAGcVHqFfAAAAAElFTkSuQmCC',
      );
      // PNG decoders ignore trailing bytes. Distinguish the two server versions.
      final updated = <int>[...pixels, 2];

      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            final id = request.uri.pathSegments[3];
            if (request.uri.path.endsWith('/background/')) {
              final imageVersion = request.uri.queryParameters['v'];
              imageRequests.add(imageVersion!);
              if (imageVersion == '1') await oldImage.future;
              handler.resolve(
                Response<List<int>>(
                  requestOptions: request,
                  statusCode: 200,
                  data: imageVersion == '1' ? pixels : updated,
                ),
              );
              return;
            }
            configRequests.add(id);
            if (id == '17') {
              await firstPeer.future;
            } else {
              await secondPeer.future;
            }
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: request,
                statusCode: 200,
                data: {
                  'appearance': {
                    'enabled': true,
                    'colors': {
                      'background': id == '17' ? '#101418' : '#203040',
                    },
                    if (id == '17')
                      'background_url':
                          '/api/xb/chat-appearance/17/background/?v=$version',
                    'profile': {
                      'enabled': true,
                      'banner_from': '#242424',
                      'banner_to': '#363636',
                    },
                  },
                },
              ),
            );
          },
        ),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Column(
            children: [
              for (final id in ['17', '23'])
                SizedBox(
                  height: 44,
                  child: XbPeerDecoration(
                    key: ValueKey(id),
                    dio: dio,
                    userId: id,
                    viewerId: '11',
                    cache: cache,
                  ),
                ),
              XbPeerDecoration(
                dio: dio,
                userId: '17',
                viewerId: '11',
                cache: cache,
                cover: true,
              ),
            ],
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(configRequests, unorderedEquals(['17', '23']));

      Finder decorationFor(String id) => find.descendant(
        of: find.byKey(ValueKey(id)),
        matching: find.byType(DecoratedBox),
      );

      secondPeer.complete();
      await tester.pumpAndSettle();
      expect(decorationFor('23'), findsOneWidget);

      firstPeer.complete();
      await tester.pumpAndSettle();
      expect(decorationFor('17'), findsOneWidget);
      expect(decorationFor('23'), findsOneWidget);
      expect(imageRequests, ['1']);

      version = 2;
      await tester.pump(const Duration(seconds: 10));
      await tester.pumpAndSettle();
      expect(imageRequests, ['1', '2']);

      void expectNewImage() {
        final artwork = find.descendant(
          of: find.byKey(const ValueKey('17')),
          matching: find.byType(Image),
        );
        final displayed = tester.widget<Image>(artwork).image as MemoryImage;
        expect(displayed.bytes, orderedEquals(updated));
      }

      expectNewImage();
      oldImage.complete();
      await tester.pumpAndSettle();
      expectNewImage();
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    },
  );
}
