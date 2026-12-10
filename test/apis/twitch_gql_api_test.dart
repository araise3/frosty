import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/apis/twitch_gql_api.dart';
import 'package:frosty/models/playback_access_token.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

void main() {
  late Dio dio;
  late DioAdapter dioAdapter;
  late TwitchGqlApi api;

  setUp(() {
    dio = Dio(BaseOptions());
    dioAdapter = DioAdapter(dio: dio);
    api = TwitchGqlApi(dio);
  });

  Map<String, dynamic> persistedQuery(Map<String, Object> variables) => {
    'operationName': 'PlaybackAccessToken',
    'extensions': {
      'persistedQuery': {
        'version': 1,
        'sha256Hash':
            'ed230aa1e33e07eebb8928504583da78a5173989fadfb1ac94be06a04f3cdbe9',
      },
    },
    'variables': variables,
  };

  const vodVariables = <String, Object>{
    'isLive': false,
    'login': '',
    'isVod': true,
    'vodID': '2300000001',
    'playerType': 'site',
    'platform': 'web',
  };

  group('getVodPlaybackAccessToken', () {
    test('requests a video token and parses it', () async {
      dioAdapter.onPost(
        'https://gql.twitch.tv/gql',
        (server) => server.reply(200, {
          'data': {
            'videoPlaybackAccessToken': {
              'value': '{"chansub":{"restricted_bitrates":[]}}',
              'signature': 'vodsig',
            },
          },
        }),
        data: persistedQuery(vodVariables),
      );

      final token = await api.getVodPlaybackAccessToken(videoId: '2300000001');

      expect(token.signature, 'vodsig');
      expect(token.restrictedQualities, isEmpty);
    });

    test('falls back to the inline template when the hash is unknown', () {
      dioAdapter
        ..onPost(
          'https://gql.twitch.tv/gql',
          (server) => server.reply(200, {
            'errors': [
              {'message': 'PersistedQueryNotFound'},
            ],
          }),
          data: persistedQuery(vodVariables),
        )
        ..onPost(
          'https://gql.twitch.tv/gql',
          (server) => server.reply(200, {
            'data': {
              'videoPlaybackAccessToken': {
                'value': '{}',
                'signature': 'templatesig',
              },
            },
          }),
          data: Matchers.any,
        );

      expect(
        api.getVodPlaybackAccessToken(videoId: '2300000001'),
        completion(
          isA<PlaybackAccessToken>().having(
            (t) => t.signature,
            'signature',
            'templatesig',
          ),
        ),
      );
    });
  });

  group('buildVodHlsUrl', () {
    test('builds the Usher VOD playlist URL with the token', () {
      const token = PlaybackAccessToken(value: '{"a":1}', signature: 'sig');

      final uri = Uri.parse(
        api.buildVodHlsUrl(videoId: '2300000001', token: token),
      );

      expect(uri.host, 'usher.ttvnw.net');
      expect(uri.path, '/vod/2300000001.m3u8');
      expect(uri.queryParameters['sig'], 'sig');
      expect(uri.queryParameters['token'], '{"a":1}');
      expect(uri.queryParameters['allow_source'], 'true');
      expect(uri.queryParameters['play_session_id'], hasLength(32));
    });
  });
}
