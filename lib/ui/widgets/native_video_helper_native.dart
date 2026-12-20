import 'package:media_kit/media_kit.dart';

/// Configures libmpv (`NativePlayer`) with TMPlayer / Telegram-style settings
/// for universal container & codec playback (MP4, MKV, AVI, WebM, MOV, FLV,
/// TS/M2TS, WMV, MPG, 3GP, VOB, RMVB, HEVC, VP9, AV1, AC3, DTS, etc.).
Future<void> configurePlatformMediaPlayer(Player player) async {
  final platform = player.platform;
  if (platform is! NativePlayer) return;
  try {
    await platform.setProperty('hwdec', 'auto-safe');
    await platform.setProperty('demuxer-lavf-probesize', '5000000');
    await platform.setProperty('demuxer-lavf-analyzeduration', '5.0');
    await platform.setProperty('network-timeout', '30');
    await platform.setProperty(
      'stream-lavf-o',
      'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
    );
    await platform.setProperty('keep-open', 'yes');
    await platform.setProperty('cache', 'yes');
    await platform.setProperty('demuxer-max-bytes', '67108864');
    await platform.setProperty('demuxer-max-back-bytes', '33554432');
  } catch (_) {
    // Non-fatal if an mpv property isn't supported on the current backend.
  }
}
