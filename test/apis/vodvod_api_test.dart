import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/apis/base_api_client.dart';
import 'package:frosty/apis/vodvod_api.dart';
import 'package:http_mock_adapter/http_mock_adapter.dart';

import '../fixtures/api_responses.dart';

void main() {
  late Dio dio;
  late DioAdapter dioAdapter;
  late VodVodApi api;

  setUp(() {
    dio = Dio(BaseOptions());
    dioAdapter = DioAdapter(dio: dio);
    api = VodVodApi(dio);
  });

  test('parses the channel index into broadcasts', () async {
    dioAdapter.onGet(
      'https://api.vodvod.top/channels/@testuser',
      (server) => server.reply(200, vodvodChannelBroadcastsResponse),
    );

    final broadcasts = await api.getChannelBroadcasts(login: 'testuser');

    expect(broadcasts, hasLength(3));
    expect(broadcasts.first.streamId, '319636964965');
    expect(broadcasts.first.startTs, 1796566947);
    expect(broadcasts[1].streamId, '319561218279');
    expect(broadcasts[2].durationSeconds, isNull);
  });

  test('returns an empty list for uncovered channels', () async {
    // vodvod answers unknown channels with 200 and an empty array.
    dioAdapter.onGet(
      'https://api.vodvod.top/channels/@nobody',
      (server) => server.reply(200, <dynamic>[]),
    );

    expect(await api.getChannelBroadcasts(login: 'nobody'), isEmpty);
  });

  test('throws a server error for 5xx responses', () {
    dioAdapter.onGet(
      'https://api.vodvod.top/channels/@testuser',
      (server) => server.reply(500, {'message': 'boom'}),
    );

    expect(
      () => api.getChannelBroadcasts(login: 'testuser'),
      throwsA(isA<ServerException>()),
    );
  });
}