import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/apis/twitch_api.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/screens/channel/vods/stores/vod_list_store.dart';
import 'package:mocktail/mocktail.dart';

import '../../../fixtures/api_responses.dart';

class MockTwitchApi extends Mock implements TwitchApi {}

void main() {
  const userId = '12345';
  late MockTwitchApi api;

  VideosTwitch page({String? cursor, int count = 1}) => VideosTwitch(
    List.filled(count, VideosTwitch.fromJson(twitchVideosResponse).data.single),
    cursor == null ? {} : {'cursor': cursor},
  );

  void stubPage(VideosTwitch result, {VideoType type = VideoType.archive}) {
    when(
      () => api.getVideos(
        userId: userId,
        type: type,
        cursor: any(named: 'cursor'),
      ),
    ).thenAnswer((_) async => result);
  }

  setUp(() {
    api = MockTwitchApi();
  });

  test('loads the first page of past broadcasts on creation', () async {
    stubPage(page(cursor: 'c1'));

    final store = VodListStore(twitchApi: api, userId: userId);
    await pumpEventQueue();

    expect(store.videos, hasLength(1));
    expect(store.hasLoaded, isTrue);
    expect(store.hasMore, isTrue);
    verify(() => api.getVideos(userId: userId)).called(1);
  });

  test('loadMore passes the cursor and stops at the last page', () async {
    when(
      () => api.getVideos(userId: userId),
    ).thenAnswer((_) async => page(cursor: 'c1'));
    when(
      () => api.getVideos(userId: userId, cursor: 'c1'),
    ).thenAnswer((_) async => page(count: 2));

    final store = VodListStore(twitchApi: api, userId: userId);
    await pumpEventQueue();
    await store.loadMore();

    expect(store.videos, hasLength(3));
    expect(store.hasMore, isFalse);

    // Nothing left: no further request beyond the two pages.
    await store.loadMore();
    verify(
      () => api.getVideos(
        userId: userId,
        cursor: any(named: 'cursor'),
      ),
    ).called(2);
  });

  test('setType reloads from the first page of that type', () async {
    stubPage(page(cursor: 'c1', count: 2));
    stubPage(page(), type: VideoType.highlight);

    final store = VodListStore(twitchApi: api, userId: userId);
    await pumpEventQueue();
    await store.setType(VideoType.highlight);

    expect(store.type, VideoType.highlight);
    expect(store.videos, hasLength(1));
    expect(store.hasMore, isFalse);
  });

  test('drops a slow response from the previous type', () async {
    final slow = Completer<VideosTwitch>();
    when(() => api.getVideos(userId: userId)).thenAnswer((_) => slow.future);
    stubPage(page(), type: VideoType.upload);

    final store = VodListStore(twitchApi: api, userId: userId);
    await store.setType(VideoType.upload);
    slow.complete(page(count: 5));
    await pumpEventQueue();

    expect(store.videos, hasLength(1));
    expect(store.isLoading, isFalse);
  });

  test('surfaces an error and keeps the list empty', () async {
    when(() => api.getVideos(userId: userId)).thenThrow(Exception('network'));

    final store = VodListStore(twitchApi: api, userId: userId);
    await pumpEventQueue();

    expect(store.videos, isEmpty);
    expect(store.error, isNotNull);
    expect(store.hasLoaded, isTrue);
    expect(store.isLoading, isFalse);
  });
}
