/// The broadcast a channel is live with right now, as GQL reports it.
///
/// Stream Rewind builds the CDN path of the broadcast's recording from
/// these: the broadcast [id] and the second it started.
class LiveBroadcast {
  final String id;
  final DateTime startedAt;

  const LiveBroadcast({required this.id, required this.startedAt});

  /// Parses `{data: {user: {stream: {id, createdAt}}}}`. Null when the
  /// channel is offline (no stream) or the response is malformed.
  static LiveBroadcast? fromGqlResponse(Map<String, dynamic> response) {
    final data = response['data'];
    if (data is! Map) return null;
    final user = data['user'];
    if (user is! Map) return null;
    final stream = user['stream'];
    if (stream is! Map) return null;
    final id = stream['id'];
    final createdAt = stream['createdAt'];
    if (id is! String || id.isEmpty || createdAt is! String) return null;
    final startedAt = DateTime.tryParse(createdAt);
    if (startedAt == null) return null;
    return LiveBroadcast(id: id, startedAt: startedAt);
  }
}
