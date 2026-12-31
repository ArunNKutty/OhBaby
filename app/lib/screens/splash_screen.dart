import 'dart:async';

import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../platform/browser.dart';
import '../theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/common.dart';
import '../onboarding/onboarding.dart';
import 'main_shell.dart';
import 'onboarding_flow.dart';
import 'password_screens.dart';

/// Shown on every launch until on-device storage opens, as the saved session
/// lives there. Then the log for a signed-in user or the login page for
/// everyone else. Coming back from Google's sign-in page is not a launch: that
/// stays blank and returns to the form.
class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key, required this.store});

  final FeedingStore store;

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  final _googleReturn = takeGoogleReturn();
  final _emailAction = takeEmailAction();
  late final _resetting = _emailAction?.mode == 'resetPassword';

  @override
  void initState() {
    super.initState();
    unawaited(_continue());
  }

  Future<void> _continue() async {
    await _storageReady();
    if (!mounted) return;
    final store = widget.store;
    // The account may already have a baby this device hasn't fetched yet: give the
    // launch sync up to 3 seconds to find it before opening setup.
    for (var i = 0; i < 30 && store.syncing && needsOnboarding(store); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
      if (!mounted) return;
    }
    final Widget home;
    if (!store.signedIn) {
      home = OnboardingFlow(
        store: store,
        kind: resolveOnboardingKind(store, signedIn: false),
        initialStep: _googleReturn == null && !interestPending && !_resetting ? 0 : accountStep,
        googleReturn: _googleReturn,
        signIn: _resetting,
      );
    } else if (needsOnboarding(store)) {
      home = OnboardingFlow(
        store: store,
        kind: OnboardingKind.returningUser,
        initialStep: relationshipStep,
        googleReturn: _googleReturn,
      );
    } else {
      home = MainShell(store: store);
    }
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    navigator.pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 300),
        pageBuilder: (_, __, ___) => home,
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    // A link from an email: it opens over the screen they would have seen anyway.
    switch (_emailAction) {
      case (mode: 'resetPassword', :final code):
        navigator.push(MaterialPageRoute<void>(builder: (_) => NewPasswordScreen(store: store, code: code)));
      case (mode: _, :final code):
        unawaited(confirmEmailLink(store, messenger, code));
      case null:
    }
  }

  Future<void> _storageReady() {
    final store = widget.store;
    if (store.storageReady) return Future.value();
    final done = Completer<void>();
    void check() {
      if (store.storageReady && !done.isCompleted) {
        store.removeListener(check);
        done.complete();
      }
    }

    store.addListener(check);
    return done.future;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (_googleReturn != null) return Scaffold(backgroundColor: c.bg);
    return Scaffold(
      backgroundColor: c.bg,
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const BabyAvatar(size: 132),
            const SizedBox(height: 24),
            Text(
              AppLogo.name,
              style: TextStyle(fontFamily: wordmarkFont, color: c.ink, fontSize: 32, fontWeight: FontWeight.w800),
            ),
            const SizedBox(height: 10),
            Text('Every feed, day and night.', style: TextStyle(color: c.muted, fontSize: 16)),
          ],
        ),
      ),
    );
  }
}
