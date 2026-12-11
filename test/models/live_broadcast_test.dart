import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/models/live_broadcast.dart';

void main() {
  group('LiveBroadcast.fromGqlResponse', () {
    test('parses the stream ID and start time', () {
      final broadcast = LiveBroadcast.fromGqlResponse({
        'data': {
          'user': {
            'stream': {
              'id': '321853908448',
              'createdAt': '2026-12-11T14:55:50Z',
            },
          },
        },
      });

      expect(broadcast?.id, '321853908448');
      expect(broadcast?.startedAt, DateTime.utc(2026, 12, 11, 14, 55, 50));
    });

    test('is null when the channel is offline', () {
      expect(
        LiveBroadcast.fromGqlResponse({
          'data': {
            'user': {'stream': null},
          },
        }),
        isNull,
      );
    });

    test('is null for an unknown channel or a malformed response', () {
      expect(
        LiveBroadcast.fromGqlResponse({
          'data': {'user': null},
        }),
        isNull,
      );
      expect(
        LiveBroadcast.fromGqlResponse({
          'errors': [
            {'message': 'boom'},
          ],
        }),
        isNull,
      );
      expect(
        LiveBroadcast.fromGqlResponse({
          'data': {
            'user': {
              'stream': {'id': '', 'createdAt': 'not a date'},
            },
          },
        }),
        isNull,
      );
    });
  });
}
