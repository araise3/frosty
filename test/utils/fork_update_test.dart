import 'package:flutter_test/flutter_test.dart';
import 'package:frosty/utils/fork_update.dart';

Map<String, Object?> _feed(List<Map<String, Object?>> versions) => {
  'apps': [
    {'bundleIdentifier': 'com.frostyfork.frosty', 'versions': versions},
  ],
};

void main() {
  group('newerBuildInSource', () {
    test('returns the newest build above the current one', () {
      final update = newerBuildInSource(
        _feed([
          {'version': '5.2.0', 'buildVersion': '12'},
          {'version': '5.3.0', 'buildVersion': '14'},
          {'version': '5.2.0', 'buildVersion': '13'},
        ]),
        12,
      );
      expect(update, (version: '5.3.0', build: 14));
    });

    test('returns null when already up to date', () {
      expect(
        newerBuildInSource(
          _feed([
            {'version': '5.2.0', 'buildVersion': '12'},
          ]),
          12,
        ),
        isNull,
      );
    });

    test('ignores malformed feeds and entries', () {
      expect(newerBuildInSource(null, 1), isNull);
      expect(newerBuildInSource({'apps': []}, 1), isNull);
      expect(newerBuildInSource({'apps': 'nope'}, 1), isNull);
      expect(
        newerBuildInSource(
          _feed([
            {'version': 5, 'buildVersion': '99'},
            {'version': '5.2.0', 'buildVersion': 'abc'},
            {'version': '5.2.1', 'buildVersion': 3},
          ]),
          1,
        ),
        (version: '5.2.1', build: 3),
      );
    });
  });

  test('isSideloadStoreCallback matches SideStore/AltStore schemes only', () {
    expect(
      isSideloadStoreCallback(
        Uri.parse('sidestore-com.frostyfork.frosty.c5jvyz33u2://'),
      ),
      isTrue,
    );
    expect(
      isSideloadStoreCallback(Uri.parse('altstore-com.frostyfork.frosty://')),
      isTrue,
    );
    expect(
      isSideloadStoreCallback(Uri.parse('https://www.twitch.tv/caedrel')),
      isFalse,
    );
    expect(isSideloadStoreCallback(Uri.parse('sidestore://')), isFalse);
  });

  test('checkForForkUpdate is a no-op without a source URL', () async {
    // Tests don't pass UPDATE_SOURCE_URL, so no request is made.
    expect(forkUpdateSourceUrl, isEmpty);
    expect(await checkForForkUpdate(currentBuild: '1'), isNull);
  });
}
