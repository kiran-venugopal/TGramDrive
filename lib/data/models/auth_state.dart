import 'dart:typed_data';

enum AuthStep {
  initializing,
  waitPhoneNumber,
  waitCode,
  waitQrConfirmation,
  waitPassword,
  ready,
  error,
}

class TelegramUser {
  const TelegramUser({
    required this.id,
    required this.firstName,
    this.lastName = '',
    this.username,
    this.phoneNumber = '',
    this.isPremium = false,
    this.dcId = 2,
  });

  final int id;
  final String firstName;
  final String lastName;
  final String? username;
  final String phoneNumber;
  final bool isPremium;
  final int dcId;

  String get fullName =>
      [firstName, lastName].where((s) => s.trim().isNotEmpty).join(' ').trim();

  String get initials {
    final parts = fullName.split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return 'TG';
    if (parts.length == 1) return parts.first.substring(0, parts.first.length >= 2 ? 2 : 1).toUpperCase();
    return '${parts.first[0]}${parts.last[0]}'.toUpperCase();
  }

  /// PRD FR-1.3: Standard 2,000 MiB vs Telegram Premium 4,000 MiB.
  int get maxSingleFileBytes =>
      (isPremium ? 4000 : 2000) * 1024 * 1024;

  String get tierLabel => isPremium ? '4 GB Tier' : '2 GB Tier';

  int get maxCaptionLength => isPremium ? 4096 : 1024;
}

class AuthState {
  const AuthState({
    this.step = AuthStep.initializing,
    this.user,
    this.profilePhotoBytes,
    this.qrLink,
    this.codeHint,
    this.passwordHint,
    this.errorMessage,
    this.isBusy = false,
    this.usingDemoGateway = false,
  });

  final AuthStep step;
  final TelegramUser? user;
  final Uint8List? profilePhotoBytes;
  final String? qrLink;
  final String? codeHint;
  final String? passwordHint;
  final String? errorMessage;
  final bool isBusy;
  final bool usingDemoGateway;

  AuthState copyWith({
    AuthStep? step,
    TelegramUser? user,
    Uint8List? profilePhotoBytes,
    bool clearProfilePhoto = false,
    String? qrLink,
    String? codeHint,
    String? passwordHint,
    String? errorMessage,
    bool clearError = false,
    bool? isBusy,
    bool? usingDemoGateway,
  }) {
    return AuthState(
      step: step ?? this.step,
      user: user ?? this.user,
      profilePhotoBytes: clearProfilePhoto
          ? null
          : (profilePhotoBytes ?? this.profilePhotoBytes),
      qrLink: qrLink ?? this.qrLink,
      codeHint: codeHint ?? this.codeHint,
      passwordHint: passwordHint ?? this.passwordHint,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isBusy: isBusy ?? this.isBusy,
      usingDemoGateway: usingDemoGateway ?? this.usingDemoGateway,
    );
  }
}
