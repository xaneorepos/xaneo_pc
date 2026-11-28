import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../lib/widgets/xb_personalization.dart';

void main() {
  testWidgets('chat preloads its cover, and the panel refreshes it in place', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final cache = XbPeerAppearanceCache();
    final dio = Dio(BaseOptions(baseUrl: 'https://xaneo.example/api/v1/'));
    XbProfilePalette? painted;
    final downloaded = <String>[];
    int appearanceRequests = 0;
    String? version = '1';
    final png = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jX1sAAAAASUVORK5CYII=',
    );
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (request, handler) {
          if (request.uri.path.endsWith('/profile-cover/')) {
            downloaded.add(request.uri.queryParameters['v']!);
            handler.resolve(
              Response<List<int>>(
                requestOptions: request,
                statusCode: 200,
                data: png,
              ),
            );
            return;
          }
          appearanceRequests++;
          handler.resolve(
            Response<Map<String, dynamic>>(
              requestOptions: request,
              statusCode: 200,
              data: {
                'appearance': version == null
                    ? null
                    : {
                        'enabled': true,
                        'colors': {'background': '#101418'},
                        'profile': {
                          'enabled': true,
                          'banner_from': '#111111',
                          'background': version == '1' ? '#182430' : '#503020',
                          'surface': '#27282a',
                          'text': '#f9f9f9',
                          'accent': '#0f7788',
                          'banner_to': '#222222',
                          'cover_url':
                              '/api/xb/chat-appearance/17/profile-cover/?v=$version',
                        },
                      },
              },
            ),
          );
        },
      ),
    );

    Widget view({required bool panel, String viewer = '3'}) => MaterialApp(
      home: Column(
        children: [
          SizedBox(
            height: 100,
            child: XbPeerDecoration(
              dio: dio,
              cache: cache,
              userId: '17',
              viewerId: viewer,
            ),
          ),
          if (panel)
            XbPeerDecoration(
              dio: dio,
              cache: cache,
              userId: '17',
              viewerId: viewer,
              cover: true,
              profileBuilder: (_, palette, cover) {
                painted = palette;
                return cover;
              },
            ),
        ],
      ),
    );

    await tester.pumpWidget(view(panel: false));
    await tester.pumpAndSettle();
    expect(appearanceRequests, 1);
    expect(downloaded, ['1']);

    await tester.pumpWidget(view(panel: true));
    expect(find.byType(Image), findsOneWidget);
    expect(painted?.background, const Color(0xff182430));
    expect(painted?.surface, const Color(0xff27282a));
    await tester.pumpAndSettle();
    expect(downloaded, ['1']);

    version = '2';
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(downloaded, ['1', '2']);
    expect(painted?.background, const Color(0xff503020));
    expect(painted?.accent, const Color(0xff0f7788));
    final provider =
        tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    final data = (provider.imageProvider as MemoryImage).bytes;
    expect(data, isA<Uint8List>());

    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(downloaded, ['1', '2']);

    version = null;
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);
    expect(painted, isNull);

    version = '3';
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsOneWidget);

    version = null;
    await tester.pumpWidget(view(panel: true, viewer: '4'));
    expect(find.byType(Image), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(Image), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
