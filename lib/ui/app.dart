import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/services.dart';
import '../state/app_state.dart';
import 'agent_screens.dart';
import 'login_screen.dart';
import 'pos_screen.dart';
import 'theme.dart';
import 'widgets.dart';

class VaultPosApp extends StatefulWidget {
  const VaultPosApp({super.key, required this.services});
  final Services services;

  @override
  State<VaultPosApp> createState() => _VaultPosAppState();
}

class _VaultPosAppState extends State<VaultPosApp> with WidgetsBindingObserver {
  late final AppState app = AppState(widget.services);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    themeChoice.addListener(_themeChanged);
    _pickPalette();
    app.boot();
  }

  @override
  void dispose() {
    themeChoice.removeListener(_themeChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  // The tablet's own light/dark setting changed.
  @override
  void didChangePlatformBrightness() => _themeChanged();

  /// Light or dark, as chosen on the till or else as the tablet is set.
  /// True when that changed the colours in use.
  bool _pickPalette() {
    final light = switch (themeChoice.value) {
      ThemeMode.light => true,
      ThemeMode.dark => false,
      ThemeMode.system =>
        WidgetsBinding.instance.platformDispatcher.platformBrightness ==
            Brightness.light,
    };
    final p = light ? lightPalette : darkPalette;
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: p.surface,
        statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: p.bg,
        systemNavigationBarIconBrightness: light
            ? Brightness.dark
            : Brightness.light,
      ),
    );
    if (identical(C.palette, p)) return false;
    C.use(p);
    return true;
  }

  void _themeChanged() {
    if (!_pickPalette() || !mounted) return;
    setState(() {});
    // Every screen and open box reads its colours while building: rebuild
    // them all, keeping their state (a sale in progress stays as it was).
    void mark(Element e) {
      e.markNeedsBuild();
      e.visitChildren(mark);
    }

    (context as Element).visitChildren(mark);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) => MaterialApp(
        title: 'Canteen Pay',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        home: ValueListenableBuilder<UpdateState>(
          valueListenable: widget.services.updater.state,
          builder: (context, update, _) {
            if (update.required) return _MustUpdate(app: app, state: update);
            return _home();
          },
        ),
      ),
    );
  }

  Widget _home() {
    if (app.booting) return const SplashScreen();
    final session = app.session;
    if (session == null) return LoginScreen(app: app);
    // The key makes a fresh till for each sign-in.
    if (session.isVendor) {
      return PosScreen(
        key: ValueKey('pos-${session.vendorID}-${session.kind}'),
        app: app,
      );
    }
    return SchoolsScreen(key: ValueKey('agent-${session.agentID}'), app: app);
  }
}

/// The opening screen, as before.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.fingerprint, color: C.accent, size: 100),
            SizedBox(height: 16),
            Text(
              'CANTEEN PAY',
              style: TextStyle(
                color: C.text,
                fontSize: 32,
                fontWeight: FontWeight.w700,
              ),
            ),
            SizedBox(height: 8),
            Text(
              'Fingerprint-Verified Billing',
              style: TextStyle(color: C.text2, fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown when the office has set a minimum version newer than this build.
/// New (the old app could not update itself); drawn in the app's own style.
class _MustUpdate extends StatelessWidget {
  const _MustUpdate({required this.app, required this.state});
  final AppState app;
  final UpdateState state;

  @override
  Widget build(BuildContext context) {
    final updater = app.services.updater;
    final downloading = state.stage == UpdateStage.downloading;
    final wanted = state.info.latest.isEmpty
        ? state.info.minSupported
        : state.info.latest;
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.fingerprint, color: C.accent, size: 100),
            const SizedBox(height: 16),
            Text(
              'Update required',
              style: TextStyle(
                color: C.text,
                fontSize: 24,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              width: 420,
              child: Text(
                'This is version ${updater.installedVersion}. '
                'Version $wanted is needed to continue.'
                '${state.info.message.isEmpty ? '' : '\n${state.info.message}'}',
                textAlign: TextAlign.center,
                style: TextStyle(color: C.text2, fontSize: 16),
              ),
            ),
            const SizedBox(height: 32),
            if (downloading) ...[
              SizedBox(
                width: 240,
                height: 8,
                child: LinearProgressIndicator(
                  value: state.progress > 0 ? state.progress : null,
                  color: C.accent,
                  backgroundColor: C.surfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Downloading... ${(state.progress * 100).round()}%',
                style: TextStyle(color: C.text2, fontSize: 15),
              ),
            ] else ...[
              if (state.stage == UpdateStage.failed)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Text(
                    state.error,
                    textAlign: TextAlign.center,
                    style: TextStyle(color: C.red, fontSize: 13),
                  ),
                ),
              PosButton.filled(
                state.stage == UpdateStage.ready ? 'Install' : 'Update Now',
                onTap: updater.downloadAndInstall,
                width: 220,
                height: 52,
              ),
              PosButton.text(
                'Download with the browser',
                onTap: updater.openLink,
                textColor: C.text2,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
