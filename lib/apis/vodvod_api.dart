import 'package:dio/dio.dart';
import 'package:frosty/apis/base_api_client.dart';
import 'package:frosty/models/vodvod_broadcast.dart';

/// Client for the vodvod.top indexer.
///
/// vodvod keeps a history of every channel's streams, so broadcasts
/// Twitch no longer lists — hidden or sub-only past broadcasts — stay
/// discoverable and playable from Twitch's VOD CDN.
class VodVodApi extends BaseApiClient {
  VodVodApi(Dio dio) : super(dio, 'https://api.vodvod.top');

  /// Returns the broadcasts vodvod has indexed for the channel [login],
  /// newest first.
  ///
  /// Unknown and uncovered channels answer with an empty list, and even
  /// popular channels can have gaps; an empty index simply leaves the
  /// list Helix-only.
  Future<List<VodvodBroadcast>> getChannelBroadcasts({
    required String login,
  }) async {
    final data = await get<JsonList>('/channels/@$login');
    return data.whereType<JsonMap>().map(VodvodBroadcast.fromJson).toList();
  }
}