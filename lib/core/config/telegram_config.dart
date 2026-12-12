/// Telegram MTProto application credentials configuration.
/// Must be provided at build/run time via `--dart-define-from-file=.env`
/// or `--dart-define=TELEGRAM_API_ID=...` & `--dart-define=TELEGRAM_API_HASH=...`
/// (from untracked local `.env` or CI/CD secrets).
class TelegramConfig {
  const TelegramConfig({
    required this.apiId,
    required this.apiHash,
  });

  static const int defaultApiId = int.fromEnvironment(
    'TELEGRAM_API_ID',
    defaultValue: 0,
  );

  static const String defaultApiHash = String.fromEnvironment(
    'TELEGRAM_API_HASH',
    defaultValue: '',
  );

  static const TelegramConfig defaults = TelegramConfig(
    apiId: defaultApiId,
    apiHash: defaultApiHash,
  );

  final int apiId;
  final String apiHash;

  bool get isValid => apiId > 0 && apiHash.trim().isNotEmpty;

  TelegramConfig copyWith({int? apiId, String? apiHash}) {
    return TelegramConfig(
      apiId: apiId ?? this.apiId,
      apiHash: apiHash ?? this.apiHash,
    );
  }
}
