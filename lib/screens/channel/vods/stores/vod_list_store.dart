import 'package:flutter/foundation.dart';
import 'package:frosty/apis/twitch_api.dart';
import 'package:frosty/models/video.dart';
import 'package:mobx/mobx.dart';

part 'vod_list_store.g.dart';

class VodListStore = VodListStoreBase with _$VodListStore;

/// A channel's videos from Helix, one [VideoType] at a time, paginated.
abstract class VodListStoreBase with Store {
  final TwitchApi twitchApi;
  final String userId;

  /// Pagination cursor for the next page; null once the list is complete.
  String? _cursor;

  /// Bumped on every type switch or refresh so responses for an older
  /// request are dropped.
  var _generation = 0;

  @readonly
  var _type = VideoType.archive;

  @readonly
  var _videos = ObservableList<VideoTwitch>();

  @readonly
  var _isLoading = false;

  /// Whether the first page has been requested and answered (or failed).
  @readonly
  var _hasLoaded = false;

  @readonly
  String? _error;

  @computed
  bool get hasMore => !_isLoading && _cursor != null;

  VodListStoreBase({required this.twitchApi, required this.userId}) {
    refresh();
  }

  /// Shows videos of [type], reloading from the first page.
  @action
  Future<void> setType(VideoType type) async {
    if (type == _type) return;
    _type = type;
    await refresh();
  }

  /// Reloads the first page of the current [type].
  @action
  Future<void> refresh() async {
    final generation = ++_generation;
    _cursor = null;
    _videos.clear();
    _hasLoaded = false;
    await _fetch(generation);
  }

  /// Loads the next page, if there is one and nothing is loading.
  @action
  Future<void> loadMore() async {
    if (!hasMore) return;
    await _fetch(_generation);
  }

  @action
  Future<void> _fetch(int generation) async {
    _isLoading = true;
    _error = null;
    try {
      final page = await twitchApi.getVideos(
        userId: userId,
        type: _type,
        cursor: _cursor,
      );
      if (generation != _generation) return;
      runInAction(() {
        _videos.addAll(page.data);
        _cursor = page.data.isEmpty ? null : page.cursor;
      });
    } catch (e) {
      if (generation != _generation) return;
      debugPrint('VodListStore: failed to load videos: $e');
      runInAction(() => _error = 'Unable to load videos.');
    } finally {
      if (generation == _generation) {
        runInAction(() {
          _isLoading = false;
          _hasLoaded = true;
        });
      }
    }
  }
}
