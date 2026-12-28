/// Remembers which profiles already had a start-up job, so a second profile that
/// unlocks in the same session still gets its own (audit v2 No. 104).
class OncePerProfile {
  final Set<int> _started = {};

  /// True the first time [profileId] asks.
  bool begin(int profileId) => _started.add(profileId);

  /// Lets [profileId] start again after the job failed or was cut short.
  void retry(int profileId) => _started.remove(profileId);
}
