import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/models/vodvod_broadcast.dart';

import '../fixtures/api_responses.dart';

Map<String, dynamic> entry(int index) {
  // Deep-copy the Metadata object so tests can mutate it: the fixture is
  // const and shared.
  final json = Map<String, dynamic>.from(vodvodChannelBroadcastsResponse[index] as Map);
  json['Metadata'] = Map<String, dynamic>.from(json['Metadata'] as Map);
  return json;
}

void main() {
  group('VodvodBroadcast.fromJson', () {
    test('parses the wrapped values of a recorded broadcast', () {
      final broadcast = VodvodBroadcast.fromJson(entry(1));

      expect(broadcast.streamId, '319561218279');
      expect(broadcast.startTs, 1796923881);
      expect(broadcast.durationSeconds, 23917.601);
      expect(broadcast.isPublic, isFalse);
      expect(broadcast.bytesFound, isTrue);
      expect(broadcast.maxViews, 41822);
      expect(broadcast.title, 'Hidden Sub-only Broadcast');
      expect(broadcast.gameName, 'Just Chatting');
      expect(broadcast.boxArtUrl, contains('ttv-boxart'));
    });

    test('reads invalid wrappers as unknown', () {
      // The still-recording entry: no duration, no bytes on the CDN.
      final broadcast = VodvodBroadcast.fromJson(entry(2));

      expect(broadcast.streamId, '319665731045');
      expect(broadcast.durationSeconds, isNull);
      expect(broadcast.bytesFound, isFalse);
      expect(broadcast.isPublic, isFalse);
    });

    test('survives a missing Metadata object', () {
      final broadcast = VodvodBroadcast.fromJson(const {'Link': '/x'});

      expect(broadcast.streamId, isEmpty);
      expect(broadcast.startTs, isNull);
      expect(broadcast.durationSeconds, isNull);
      expect(broadcast.maxViews, 0);
    });
  });

  group('isSynthesizable', () {
    test('requires a start time, a duration and CDN bytes', () {
      expect(VodvodBroadcast.fromJson(entry(1)).isSynthesizable, isTrue);
      expect(VodvodBroadcast.fromJson(entry(2)).isSynthesizable, isFalse);
    });

    test('rejects broadcasts the CDN does not serve', () {
      // Duration valid, but vodvod found no bytes on Twitch's CDN.
      final json = entry(1);
      (json['Metadata'] as Map)['BytesFound'] = {'Bool': false, 'Valid': true};

      expect(VodvodBroadcast.fromJson(json).isSynthesizable, isFalse);
    });

    test('rejects broadcasts without a duration', () {
      final json = entry(1);
      (json['Metadata'] as Map)['HlsDurationSeconds'] = {
        'Float64': 0,
        'Valid': false,
      };

      expect(VodvodBroadcast.fromJson(json).isSynthesizable, isFalse);
    });
  });

  group('toVideoTwitch', () {
    test('synthesizes a playable hidden video', () {
      final video = VodvodBroadcast.fromJson(entry(1)).toVideoTwitch(
        userId: '12345',
        userLogin: 'testuser',
        userName: 'TestUser',
      );

      expect(video.id, 'hidden_319561218279');
      expect(video.streamId, '319561218279');
      expect(video.userId, '12345');
      expect(video.userLogin, 'testuser');
      expect(video.userName, 'TestUser');
      expect(video.title, 'Hidden Sub-only Broadcast');
      expect(video.createdAt, '2026-12-10T17:31:21Z');
      // 23917.601s rounds to 6h38m38s.
      expect(video.duration, '6h38m38s');
      // Sub-only: Public false.
      expect(video.viewable, 'private');
      expect(video.viewCount, 41822);
      expect(video.type, 'archive');
      // Broadcasts Twitch doesn't list have no thumbnail anywhere.
      expect(video.thumbnailUrl, isEmpty);
      expect(video.startTs, 1796923881);
    });

    test('treats an unknown visibility as public', () {
      final json = entry(1);
      (json['Metadata'] as Map)['Public'] = {'Bool': false, 'Valid': false};

      final video = VodvodBroadcast.fromJson(json).toVideoTwitch(
        userId: '12345',
        userLogin: 'testuser',
        userName: 'TestUser',
      );

      expect(video.viewable, 'public');
    });
  });
}