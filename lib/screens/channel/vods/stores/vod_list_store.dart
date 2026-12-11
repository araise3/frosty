import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:frosty/apis/twitch_api.dart';
import 'package:frosty/apis/vodvod_api.dart';
import 'package:frosty/models/video.dart';
import 'package:frosty/models/vodvod_broadcast.dart';
import 'package:frosty/utils/vod_discovery.dart';
import 'package:mobx/mobx.dart';

part 'vod_list_store.g.dart';

class VodListStore = VodListStoreBase with _$VodListStore;

/// A channel's videos from Helix, one [VideoType] at a time, paginated.
///
/// On the past-broadcasts tab the list is merged with the vodvod index:
/// videos whose stream is indexed carry its exact start timestamp (for
/// direct-CDN playback), and broadcasts Twitch no longer lists — hidden
/// or sub-only — are synthesized as hidden videos.
abstract class VodListStoreBase with Store {
  final TwitchApi twitchApi;
  final String userId;

  /// The vodvod indexer for hidden and sub-only broadcasts; null keeps
  /// the list Helix-only.
  final VodVodApi? vodVodApi;

  /// The channel's login, the key for the vodvod index.
  final String? login;

  /// The channel's display name, for synthesized videos.
  final String? userName;

  /// Pagination cursor for the next page; null once the list is complete.
  String? _cursor;

  /// Bumped on every type switch or refresh so responses for an older
  /// request are dropped.
  var _generation = 0;

  /// The vodvod index for the current refresh; null while it is loading,
  /// unavailable, or not applicable (other tabs).
  List<VodvodBroadcast>? _broadcasts;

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

  VodListStoreBase({
    required this.twitchApi,
    required this.userId,
    this.vodVodApi,
    this.login,
    this.userName,
  }) {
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
    _broadcasts = null;
    unawaited(_loadBroadcasts(generation));
    await _fetch(generation);
  }

  /// Loads the next page, if there is one and nothing is loading.
  @action
  Future<void> loadMore() async {
    if (!hasMore) return;
    await _fetch(_generation);
  }

  /// Fetches the vodvod index for the current refresh. Failures leave the
  /// list Helix-only; the index merges in whenever it arrives.
  Future<void> _loadBroadcasts(int generation) async {
    final api = vodVodApi;
    final channel = login;
    if (api == null || channel == null || channel.isEmpty) return;
    if (_type != VideoType.archive) return;
    try {
      final broadcasts = await api.getChannelBroadcasts(login: channel);
      if (generation != _generation) return;
      runInAction(() {
        _broadcasts = broadcasts;
        _merge();
      });
    } catch (e) {
      if (generation != _generation) return;
      debugPrint('VodListStore: vodvod index failed: $e');
    }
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
          _merge();
        });
      }
    }
  }

  /// Merges the vodvod index into the loaded videos:
  ///
  /// - videos whose stream is indexed carry its exact start timestamp;
  /// - synthesized entries a later page has now covered with the real
  ///   video are dropped;
  /// - broadcasts Twitch doesn't list are synthesized as hidden videos.
  ///   While pagination is still running, only ones newer than the oldest
  ///   loaded video — older ones may still arrive on a later page; once
  ///   it's done, all of them.
  void _merge() {
    final broadcasts = _broadcasts;
    if (broadcasts == null) return;

    // Only real (Helix) videos count here: a synthesized entry carries the
    // broadcast ID as its streamId too and must not heal against itself.
    final loadedStreamIds = <String>{
      for (final video in _videos)
        if (video.streamId != null && !isHiddenVideo(video)) video.streamId!,
    };

    // Self-healing: a synthesized entry whose broadcast shows up in a
    // later page is replaced by the real video. The removal can break the
    // newest-first order (the published video may be newer than what
    // precedes it), so it counts as a change for the sort below.
    final countBeforeHeal = _videos.length;
    _videos.removeWhere((video) {
      final broadcastId = hiddenBroadcastIdOf(video);
      return broadcastId != null && loadedStreamIds.contains(broadcastId);
    });
    final healed = _videos.length != countBeforeHeal;

    final byStreamId = <String, VodvodBroadcast>{
      for (final broadcast in broadcasts)
        if (broadcast.streamId.isNotEmpty) broadcast.streamId: broadcast,
    };

    // Enrich loaded videos with the exact start timestamps.
    for (var i = 0; i < _videos.length; i++) {
      final video = _videos[i];
      if (video.startTs != null || video.streamId == null) continue;
      final startTs = byStreamId[video.streamId]?.startTs;
      if (startTs != null) _videos[i] = video.withStartTs(startTs);
    }

    // Synthesize the hidden broadcasts.
    final realVideos =
        _videos.where((video) => hiddenBroadcastIdOf(video) == null).toList();
    int? oldestEpoch;
    for (final video in realVideos) {
      final epoch = DateTime.tryParse(video.createdAt)?.millisecondsSinceEpoch;
      if (epoch != null && (oldestEpoch == null || epoch < oldestEpoch)) {
        oldestEpoch = epoch;
      }
    }
    // Without a real video to compare against, wait for the first page —
    // unless it already answered empty, which completes the list.
    if (realVideos.isEmpty && !_hasLoaded) return;

    final synthesizedIds = <String>{
      for (final video in _videos)
        if (hiddenBroadcastIdOf(video) case final String broadcastId)
          broadcastId,
    };
    final paginationDone = _cursor == null;
    final userLogin = login ?? '';
    final userDisplayName = userName ?? userLogin;
    var added = false;
    for (final broadcast in broadcasts) {
      if (!broadcast.isSynthesizable) continue;
      if (loadedStreamIds.contains(broadcast.streamId)) continue;
      if (!synthesizedIds.add(broadcast.streamId)) continue;
      if (!paginationDone) {
        // Later pages only carry videos older than the oldest loaded one;
        // a broadcast older than that may still arrive, so wait for it.
        if (oldestEpoch == null) continue;
        if (broadcast.startTs! * 1000 <= oldestEpoch) continue;
      }
      _videos.add(
        broadcast.toVideoTwitch(
          userId: userId,
          userLogin: userLogin,
          userName: userDisplayName,
        ),
      );
      added = true;
    }
    if (added || healed) _sortVideos();
  }

  /// Keeps the merged list newest-first.
  void _sortVideos() {
    _videos.sort((a, b) => b.createdAt.compareTo(a.createdAt));
  }
}