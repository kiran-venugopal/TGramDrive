import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../app/router/app_providers.dart';
import '../../app/theme/tgram_colors.dart';
import '../../app/theme/tgram_theme.dart';
import '../../core/utils/countries.dart';
import '../../core/utils/log_exporter.dart';
import '../../data/models/auth_state.dart';
import '../widgets/tgram_brand_header.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> {
  final _phoneCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  late CountryDialCode _selectedCountry;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _selectedCountry = detectDefaultCountry();
  }

  @override
  void dispose() {
    _phoneCtrl.dispose();
    _codeCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  void _submitPhone() {
    final digits = _phoneCtrl.text.replaceAll(RegExp(r'[^\d]'), '');
    if (digits.isEmpty) return;
    ref
        .read(authProvider.notifier)
        .submitPhone('${_selectedCountry.cleanDialCode}$digits');
  }

  Future<void> _pickCountry() async {
    final picked = await showDialog<CountryDialCode>(
      context: context,
      builder: (ctx) => _CountryPickerDialog(selected: _selectedCountry),
    );
    if (picked != null && mounted) {
      setState(() => _selectedCountry = picked);
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authProvider);
    final isDesktop = MediaQuery.sizeOf(context).width >= 900;

    return Scaffold(
      body: SafeArea(
        child: isDesktop
            ? _buildDesktopLayout(context, auth)
            : _buildMobileLayout(context, auth),
      ),
    );
  }

  Widget _buildMobileLayout(BuildContext context, AuthState auth) {
    final p = context.palette;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: Column(
          children: [
            TGramBrandHeader(
              trailing: Text(
                'Step 1 / 2',
                style: TGramTypography.mono(
                  fontSize: 12,
                  color: p.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Sign in with Telegram',
                      style: Theme.of(context).textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Connect your Telegram account to turn Saved Messages and channels into a private cloud drive.',
                      style: Theme.of(context)
                          .textTheme
                          .bodyMedium
                          ?.copyWith(color: p.onSurfaceVariant),
                    ),
                    const SizedBox(height: 20),
                    _buildAuthCard(context, auth, showQrButton: true),
                    if (auth.step == AuthStep.waitQrConfirmation &&
                        auth.qrLink != null) ...[
                      const SizedBox(height: 16),
                      _buildQrCard(context, auth),
                    ],
                    const SizedBox(height: 20),
                    _privacyFooter(context),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopLayout(BuildContext context, AuthState auth) {
    final p = context.palette;
    return Column(
      children: [
        const TGramBrandHeader(),
        Expanded(
          child: Row(
            children: [
              // Left setup steps sidebar
              Container(
                width: 240,
                color: p.surfaceContainerLow,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        'ONBOARDING',
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(
                              color: p.onSurfaceVariant,
                              letterSpacing: 0.8,
                            ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _stepPill(
                      context,
                      icon: Icons.login_rounded,
                      label: '1. Telegram Login',
                      active: true,
                    ),
                    const SizedBox(height: 6),
                    _stepPill(
                      context,
                      icon: Icons.dns_rounded,
                      label: '2. Mount Channels',
                      active: false,
                    ),
                    const SizedBox(height: 6),
                    _stepPill(
                      context,
                      icon: Icons.cloud_sync_rounded,
                      label: '3. Sync Index',
                      active: false,
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: p.surfaceContainer,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: p.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('OS Keychain Storage',
                              style: Theme.of(context).textTheme.labelMedium),
                          const SizedBox(height: 4),
                          Text(
                            'Session keys stay encrypted in your native OS credential store.',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              VerticalDivider(width: 1, color: p.outlineVariant),
              // Center login form
              Expanded(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Sign in with Telegram',
                              style: Theme.of(context).textTheme.headlineLarge),
                          const SizedBox(height: 8),
                          Text(
                            'Connect your Telegram account to turn Saved Messages and channels into a private desktop drive.',
                            style: Theme.of(context)
                                .textTheme
                                .bodyMedium
                                ?.copyWith(color: p.onSurfaceVariant),
                          ),
                          const SizedBox(height: 24),
                          _buildAuthCard(context, auth, showQrButton: false),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              VerticalDivider(width: 1, color: p.outlineVariant),
              // Right QR & Security panel
              Container(
                width: 320,
                color: p.surfaceContainerLow,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'QUICK QR SIGN-IN',
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                            color: p.onSurfaceVariant,
                            letterSpacing: 0.8,
                          ),
                    ),
                    const SizedBox(height: 16),
                    _buildQrCard(context, auth),
                    const SizedBox(height: 16),
                    _privacyFooter(context),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _stepPill(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool active,
  }) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: active ? TGramColors.brandSky : Colors.transparent,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          Icon(
            icon,
            size: 18,
            color: active ? Colors.white : p.onSurfaceVariant,
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: active ? Colors.white : p.onSurfaceVariant,
                ),
          ),
        ],
      ),
    );
  }

  Widget _buildAuthCard(
    BuildContext context,
    AuthState auth, {
    required bool showQrButton,
  }) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: p.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (auth.errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(10),
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: TGramColors.darkErrorContainer,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    auth.errorMessage!,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: TGramColors.darkOnErrorContainer),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      if (auth.step == AuthStep.error)
                        TextButton.icon(
                          onPressed: () =>
                              ref.read(authProvider.notifier).retryConnection(),
                          style: TextButton.styleFrom(
                            foregroundColor: TGramColors.darkOnErrorContainer,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          icon: const Icon(Icons.refresh_rounded, size: 16),
                          label: const Text('Retry Connection'),
                        ),
                      TextButton.icon(
                        onPressed: () =>
                            DiagnosticLogActions.exportToFile(context),
                        style: TextButton.styleFrom(
                          foregroundColor: TGramColors.darkOnErrorContainer,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.download_rounded, size: 16),
                        label: const Text('Export Logs'),
                      ),
                      TextButton.icon(
                        onPressed: () =>
                            DiagnosticLogActions.copyToClipboard(context),
                        style: TextButton.styleFrom(
                          foregroundColor: TGramColors.darkOnErrorContainer,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          minimumSize: Size.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.copy_rounded, size: 16),
                        label: const Text('Copy Logs'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
          if (auth.step == AuthStep.initializing)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 28),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (auth.step == AuthStep.error)
            Text(
              'Unable to start Telegram sign-in. Fix the issue above and tap Retry Connection.',
              style: Theme.of(context)
                  .textTheme
                  .bodySmall
                  ?.copyWith(color: p.onSurfaceVariant),
            )
          else if (auth.step == AuthStep.waitCode) ...[
            Text('Enter verification code',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              auth.codeHint ?? 'Check your Telegram app or SMS for the code.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _codeCtrl,
              keyboardType: TextInputType.number,
              style: TGramTypography.mono(fontSize: 16),
              decoration: const InputDecoration(
                hintText: '12345',
                contentPadding:
                    EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              ),
              onSubmitted: (_) =>
                  ref.read(authProvider.notifier).submitCode(_codeCtrl.text),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: auth.isBusy
                  ? null
                  : () => ref
                      .read(authProvider.notifier)
                      .submitCode(_codeCtrl.text),
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.brandSky,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              child: Text(auth.isBusy ? 'Verifying...' : 'Verify Code'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: auth.isBusy
                  ? null
                  : () => ref.read(authProvider.notifier).logOut(),
              child: const Text('Use a different phone number'),
            ),
          ] else if (auth.step == AuthStep.waitPassword) ...[
            Text('Two-Step Verification',
                style: Theme.of(context).textTheme.titleMedium),
            if (auth.passwordHint != null && auth.passwordHint!.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('Hint: ${auth.passwordHint}',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: _passwordCtrl,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                hintText: 'Cloud password',
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                suffixIcon: IconButton(
                  onPressed: () =>
                      setState(() => _obscurePassword = !_obscurePassword),
                  icon: Icon(_obscurePassword
                      ? Icons.visibility_rounded
                      : Icons.visibility_off_rounded),
                ),
              ),
              onSubmitted: (_) => ref
                  .read(authProvider.notifier)
                  .submitPassword(_passwordCtrl.text),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: auth.isBusy
                  ? null
                  : () => ref
                      .read(authProvider.notifier)
                      .submitPassword(_passwordCtrl.text),
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.brandSky,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              child: Text(auth.isBusy ? 'Checking...' : 'Unlock Account'),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: auth.isBusy
                  ? null
                  : () => ref.read(authProvider.notifier).logOut(),
              child: const Text('Use a different account'),
            ),
          ] else if (auth.step == AuthStep.waitQrConfirmation && showQrButton) ...[
            Text('Scan QR with Telegram',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Open Telegram on another device, go to Settings > Devices > Link Desktop Device, and scan.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => ref.read(authProvider.notifier).logOut(),
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: p.outlineVariant),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.phone_android_rounded, size: 16),
              label: const Text('Sign in with phone number instead'),
            ),
          ] else ...[
            Row(
              children: [
                Text('Phone number',
                    style: Theme.of(context).textTheme.labelMedium),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${_selectedCountry.flagEmoji} ${_selectedCountry.name}',
                    textAlign: TextAlign.end,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context)
                        .textTheme
                        .bodySmall
                        ?.copyWith(color: p.onSurfaceVariant),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Tooltip(
                  message:
                      '${_selectedCountry.name} (${_selectedCountry.dialCode})',
                  child: InkWell(
                    key: const ValueKey('country_picker_button'),
                    onTap: auth.isBusy ? null : _pickCountry,
                    borderRadius: BorderRadius.circular(999),
                    child: Container(
                      height: 48,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        color: p.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: p.outlineVariant),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _selectedCountry.flagEmoji,
                            style: const TextStyle(fontSize: 16),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _selectedCountry.dialCode,
                            style: TGramTypography.mono(fontSize: 13),
                          ),
                          const SizedBox(width: 2),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 20,
                            color: p.onSurfaceVariant,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _phoneCtrl,
                    keyboardType: TextInputType.phone,
                    style: TGramTypography.mono(fontSize: 14),
                    decoration: const InputDecoration(
                      hintText: '(555) 234-8910',
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                    onSubmitted: (_) => _submitPhone(),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'We will send a verification code to your Telegram app.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: auth.isBusy ? null : _submitPhone,
              style: FilledButton.styleFrom(
                backgroundColor: TGramColors.brandSky,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: const StadiumBorder(),
              ),
              icon: const Icon(Icons.arrow_forward_rounded, size: 18),
              label: Text(auth.isBusy ? 'Sending...' : 'Send Login Code'),
            ),
            if (showQrButton) ...[
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: Divider(color: p.outlineVariant)),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Text('OR',
                        style: Theme.of(context).textTheme.labelSmall),
                  ),
                  Expanded(child: Divider(color: p.outlineVariant)),
                ],
              ),
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: auth.isBusy
                    ? null
                    : () => ref.read(authProvider.notifier).requestQr(),
                style: OutlinedButton.styleFrom(
                  backgroundColor: p.surfaceContainerHigh,
                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                  side: BorderSide(color: p.outlineVariant),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: const StadiumBorder(),
                ),
                icon: const Icon(Icons.qr_code_2_rounded,
                    color: TGramColors.brandBlue),
                label: const Text('Sign in with QR code'),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildQrCard(BuildContext context, AuthState auth) {
    final p = context.palette;
    final hasQr = auth.qrLink != null && auth.qrLink!.isNotEmpty;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: p.surfaceContainer,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: p.outlineVariant),
      ),
      child: Column(
        children: [
          Container(
            width: 156,
            height: 156,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: hasQr ? Colors.white : p.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: p.outlineVariant),
            ),
            child: hasQr
                ? QrImageView(data: auth.qrLink!, size: 136)
                : const Center(
                    child: Icon(
                      Icons.qr_code_2_rounded,
                      size: 72,
                      color: TGramColors.brandBlue,
                    ),
                  ),
          ),
          const SizedBox(height: 14),
          Text('Scan with Telegram',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Open Telegram on your phone, go to Settings > Devices, and scan this code.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => ref.read(authProvider.notifier).requestQr(),
            style: OutlinedButton.styleFrom(
              side: BorderSide(color: p.outlineVariant),
              shape: const StadiumBorder(),
            ),
            icon: const Icon(Icons.refresh_rounded, size: 16),
            label: Text(hasQr ? 'Refresh QR' : 'Generate QR Code'),
          ),
        ],
      ),
    );
  }

  Widget _privacyFooter(BuildContext context) {
    final p = context.palette;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: p.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: p.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.verified_user_rounded,
              size: 18, color: TGramColors.brandBlue),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Zero third-party servers. TGramDrive connects directly to Telegram MTProto data centers.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}

class _CountryPickerDialog extends StatefulWidget {
  const _CountryPickerDialog({required this.selected});

  final CountryDialCode selected;

  @override
  State<_CountryPickerDialog> createState() => _CountryPickerDialogState();
}

class _CountryPickerDialogState extends State<_CountryPickerDialog> {
  final _searchCtrl = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  List<CountryDialCode> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return kCountries;
    final cleanQ = q.replaceAll('+', '').replaceAll('-', '');
    return kCountries.where((c) {
      if (c.name.toLowerCase().contains(q)) return true;
      if (c.isoCode.toLowerCase().contains(q)) return true;
      final cleanDial = c.cleanDialCode.replaceAll('+', '');
      return c.dialCode.toLowerCase().contains(q) ||
          (cleanQ.isNotEmpty && cleanDial.contains(cleanQ));
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final items = _filtered;

    return Dialog(
      backgroundColor: p.surfaceContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: p.outlineVariant),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 540),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Select Country',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close_rounded, size: 20),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _searchCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Search country name or code (e.g. India, +91)',
                  prefixIcon: Icon(Icons.search_rounded, size: 20),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
                onChanged: (v) => setState(() => _query = v),
              ),
              const SizedBox(height: 10),
              Expanded(
                child: items.isEmpty
                    ? Center(
                        child: Text(
                          'No matching countries',
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      )
                    : ListView.separated(
                        itemCount: items.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: p.outlineVariant),
                        itemBuilder: (ctx, i) {
                          final country = items[i];
                          final isSelected =
                              country.isoCode == widget.selected.isoCode;
                          return ListTile(
                            dense: true,
                            selected: isSelected,
                            selectedTileColor:
                                TGramColors.darkPrimary.withValues(alpha: 0.14),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                            leading: Text(
                              country.flagEmoji,
                              style: const TextStyle(fontSize: 20),
                            ),
                            title: Text(
                              country.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              country.isoCode,
                              style: TGramTypography.mono(
                                fontSize: 11,
                                color: p.onSurfaceVariant,
                              ),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  country.dialCode,
                                  style: TGramTypography.mono(
                                    fontSize: 13,
                                    color: isSelected
                                        ? TGramColors.brandBlue
                                        : p.onSurfaceVariant,
                                  ),
                                ),
                                if (isSelected) ...[
                                  const SizedBox(width: 6),
                                  const Icon(
                                    Icons.check_rounded,
                                    size: 18,
                                    color: TGramColors.brandBlue,
                                  ),
                                ],
                              ],
                            ),
                            onTap: () => Navigator.of(context).pop(country),
                          );
                        },
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
