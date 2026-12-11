import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/apis/twitch_api.dart';
import 'package:frosty/apis/vodvod_api.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/models/vodvod_broadcast.dart';
import 'package:frosty/screens/channel/vods/stores/vod_list_store.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:mocktail/mocktail.dart';

import '../../../fixtures/api_responses.dart';

class MockTwitchApi extends Mock implements TwitchApi {}

class MockVodVodApi extends Mock implements VodVodApi {}

void main() {
  const userId = '12345';
  late MockTwitchApi api;
  late MockVodVodApi vodApi;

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

  /// The vodvod fixture entries, plus one synthetic entry for a broadcast
  /// older than the fixture video (2026-12-06), to exercise the
  /// pagination frontier.
  VodvodBroadcast broadcast(int index) =>
      VodvodBroadcast.fromJson(vodvodChannelBroadcastsResponse[index]);

  final olderHiddenBroadcast = VodvodBroadcast.fromJson(const {
    'Metadata': {
      'StreamID': '319500000000',
      'StartTime': '2026-12-01T12:00:00Z',
      'HlsDurationSeconds': {'Float64': 3600, 'Valid': true},
      'BytesFound': {'Bool': true, 'Valid': true},
      'Public': {'Bool': false, 'Valid': true},
      'MaxViews': 100,
      'TitleAtStart': 'Older Hidden Broadcast',
      'GameNameAtStart': 'Just Chatting',
    },
  });

  void stubVodvod(List<VodvodBroadcast> broadcasts) {
    when(
      () => vodApi.getChannelBroadcasts(login: any(named: 'login')),
    ).thenAnswer((_) async => broadcasts);
  }

  VodListStore storeWithVodvod() => VodListStore(
    twitchApi: api,
    userId: userId,
    vodVodApi: vodApi,
    login: 'testuser',
    userName: 'TestUser',
  );

  setUp(() {
    api = MockTwitchApi();
    vodApi = MockVodVodApi();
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

  group('vodvod merge', () {
    test('enriches listed videos with the exact vodvod start timestamp', () async {
      stubPage(page(cursor: 'next_cursor'));
      stubVodvod([broadcast(0)]);

      final store = storeWithVodvod();
      await pumpEventQueue();

      final video = store.videos.single;
      expect(video.id, '2300000001');
      expect(video.streamId, '319636964965');
      expect(video.startTs, 1796566947);
    });

    test('synthesizes hidden broadcasts and gates by the pagination frontier', () async {
      stubPage(page(cursor: 'next_cursor'));
      stubVodvod([
        broadcast(0), // matches the listed video
        broadcast(1), // 2026-12-10: newer than the loaded video
        olderHiddenBroadcast, // 2026-12-01: a later page may still carry it
        broadcast(2), // still recording: no duration, no CDN bytes
      ]);

      final store = storeWithVodvod();
      await pumpEventQueue();

      // Newest-first: the newer hidden broadcast sorts above the real one;
      // the older one waits for the last page, the recording one never.
      expect(
        store.videos.map((video) => video.id),
        <String>['hidden_319561218279', '2300000001'],
      );

      // Last page loaded: the frontier lifts and the held-back entry joins.
      when(
        () => api.getVideos(userId: userId, cursor: 'next_cursor'),
      ).thenAnswer((_) async => page(count: 0));
      await store.loadMore();

      expect(store.hasMore, isFalse);
      expect(
        store.videos.map((video) => video.id),
        <String>['hidden_319561218279', '2300000001', 'hidden_319500000000'],
      );
    });

    test('drops a synthesized entry once a later page carries the real video', () async {
      stubPage(page(cursor: 'next_cursor'));
      stubVodvod([broadcast(0), broadcast(1)]);

      final store = storeWithVodvod();
      await pumpEventQueue();

      expect(
        store.videos.map((video) => video.id),
        <String>['hidden_319561218279', '2300000001'],
      );

      // Twitch publishes the broadcast between the two pages; the real
      // video replaces the synthesized entry.
      final published = Map<String, dynamic>.from(
        (twitchVideosResponse['data'] as List).single as Map,
      )
        ..['id'] = '2300000002'
        ..['stream_id'] = '319561218279'
        ..['created_at'] = '2026-12-10T17:31:26Z';
      when(
        () => api.getVideos(userId: userId, cursor: 'next_cursor'),
      ).thenAnswer(
        (_) async => VideosTwitch([VideoTwitch.fromJson(published)], {}),
      );
      await store.loadMore();

      expect(
        store.videos.map((video) => video.id),
        <String>['2300000002', '2300000001'],
      );
      expect(store.videos.where(isHiddenVideo), isEmpty);
    });

    test('keeps the list Helix-only when the vodvod index fails', () async {
      stubPage(page(cursor: 'next_cursor'));
      when(
        () => vodApi.getChannelBroadcasts(login: any(named: 'login')),
      ).thenThrow(Exception('vodvod down'));

      final store = storeWithVodvod();
      await pumpEventQueue();

      expect(store.videos, hasLength(1));
      expect(store.videos.single.id, '2300000001');
      expect(store.videos.single.startTs, isNull);
      expect(store.error, isNull);
      expect(store.hasLoaded, isTrue);
    });

    test('never merges the vodvod index outside the archive tab', () async {
      stubPage(page(cursor: 'c1'));
      stubPage(page(), type: VideoType.highlight);
      stubVodvod([broadcast(0), broadcast(1)]);

      final store = storeWithVodvod();
      await pumpEventQueue();
      expect(
        store.videos.map((video) => video.id),
        contains('hidden_319561218279'),
      );

      await store.setType(VideoType.highlight);

      expect(store.type, VideoType.highlight);
      expect(store.videos.map((video) => video.id), <String>['2300000001']);
      // Only the initial archive refresh consulted vodvod.
      verify(
        () => vodApi.getChannelBroadcasts(login: any(named: 'login')),
      ).called(1);
    });
  });
}
