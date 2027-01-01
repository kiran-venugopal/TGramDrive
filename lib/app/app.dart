import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/models/auth_state.dart';
import '../ui/screens/biometric_lock_screen.dart';
import '../ui/screens/channel_selection_screen.dart';
import '../ui/screens/login_screen.dart';
import '../ui/screens/workspace_screen.dart';
import 'router/app_providers.dart';
import 'theme/tgram_colors.dart';
import 'theme/tgram_theme.dart';

class TGramDriveApp extends ConsumerStatefulWidget {
  const TGramDriveApp({super.key});

  @override
  ConsumerState<TGramDriveApp> createState() => _TGramDriveAppState();
}

class _TGramDriveAppState extends ConsumerState<TGramDriveApp> {
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onResume: () {
        final auth = ref.read(authProvider);
        final workspace = ref.read(workspaceProvider);
        if (auth.step == AuthStep.ready && workspace.initialized) {
          ref.read(workspaceProvider.notifier).pullLatestRemoteIndexOnResume();
        }
      },
    );
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Eagerly initialize share and app-link channels so cold-start intents
    // are captured and buffered while locked, signing in, or onboarding.
    ref.watch(shareHandlerProvider);
    ref.watch(appLinkHandlerProvider);

    final settings = ref.watch(settingsProvider);
    final auth = ref.watch(authProvider);
    final workspace = ref.watch(workspaceProvider);

    final ThemeData darkTheme =
        TGramTheme.dark(amoled: settings.themePreset == TGramThemePreset.amoled);
    final ThemeMode themeMode = switch (settings.themePreset) {
      TGramThemePreset.system => ThemeMode.system,
      TGramThemePreset.darkSlate || TGramThemePreset.amoled => ThemeMode.dark,
    };

    Widget home;
    if (settings.biometricLockEnabled && settings.isLocked) {
      home = const BiometricLockScreen();
    } else if (auth.step != AuthStep.ready) {
      home = const LoginScreen();
    } else if (!workspace.initialized) {
      home = const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    } else if (!workspace.onboardingCompleted) {
      home = const ChannelSelectionScreen();
    } else {
      home = const WorkspaceScreen();
    }

    return MaterialApp(
      title: 'TGramDrive',
      debugShowCheckedModeBanner: false,
      themeMode: themeMode,
      theme: TGramTheme.light(),
      darkTheme: darkTheme,
      home: home,
    );
  }
}
