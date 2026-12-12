/// Parses Telegram `FLOOD_WAIT_X` / `Too Many Requests: retry after X` errors
/// so background channel scanners and file transfers can back off cleanly.
class FloodWaitException implements Exception {
  const FloodWaitException(this.seconds, [this.rawMessage = '']);

  final int seconds;
  final String rawMessage;

  Duration get backoffDuration => Duration(seconds: seconds + 1);

  @override
  String toString() => 'FloodWaitException(retry after ${seconds}s)';

  static int? parseSeconds(String message) {
    final floodMatch = RegExp(r'FLOOD_WAIT_(\d+)').firstMatch(message);
    if (floodMatch != null) {
      return int.tryParse(floodMatch.group(1)!);
    }
    final retryMatch = RegExp(r'retry after (\d+)', caseSensitive: false).firstMatch(message);
    if (retryMatch != null) {
      return int.tryParse(retryMatch.group(1)!);
    }
    return null;
  }
}
