import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/session_recovery.dart';
import '../auth/sign_in_flow.dart';
import '../data/feeding_store.dart';
import '../platform/browser.dart';
import '../sync/api_client.dart';
import '../theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/common.dart';
import '../onboarding/onboarding.dart';
import 'main_shell.dart';
import 'onboarding_flow.dart';

Future<bool> recoverSession(BuildContext context, FeedingStore store, SessionRecovery recovery, {bool returning = false}) async {
  final restored = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => LoginScreen(store: store, recovery: recovery, returning: returning)),
  );
  return restored == true && recovery.matches(store) && !store.needsSignIn;
}

/// Sign up or log in. Google sign-in creates the account the first time.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.store, this.recovery, this.returning = false});

  final FeedingStore store;
  final SessionRecovery? recovery;
  final bool returning;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late Future<FirebaseAuthStatus> _status;
  late final StreamSubscription<void> _arrivals;
  String? _error;
  bool _signingIn = false;

  FeedingStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _arrivals = inviteArrivals.listen((_) => setState(() {}));
    _status = _load();
  }

  @override
  void dispose() {
    _arrivals.cancel();
    super.dispose();
  }

  Future<FirebaseAuthStatus> _load() async {
    final api = store.api;
    if (api == null) {
      throw ApiException('The server is not configured in this build.');
    }
    final status = await api.firebaseStatus();
    if (mounted && status.configured && (widget.recovery == null || widget.returning)) {
      unawaited(_finishRedirect(status));
    }
    return status;
  }

  /// A home-screen app signs in with a full-page redirect, so Google's answer
  /// arrives here when the app loads again.
  Future<void> _finishRedirect(FirebaseAuthStatus status) async {
    setState(() => _signingIn = true);
    try {
      if (await completeRedirectSignIn(store, status, recovery: widget.recovery)) _openLog();
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Google sign-in did not finish. Please try again.');
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  void _openLog() {
    if (!mounted) return;
    if (widget.recovery != null) {
      Navigator.pop(context, true);
      return;
    }
    final home = needsOnboarding(store)
        ? OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: 2)
        : MainShell(store: store);
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => home));
  }

  void _reload() {
    setState(() {
      _error = null;
      _status = _load();
    });
  }

  Future<void> _signIn(FirebaseAuthStatus status) async {
    if (_signingIn) return;
    setState(() {
      _signingIn = true;
      _error = null;
    });
    final recovery = widget.recovery;
    final redirect = recovery != null && displayMode() == 'standalone';
    try {
      if (redirect) {
        saveRecovery(recovery.encode());
        saveGoogleReturn('login');
      }
      // False means the page is on its way to Google; it signs in on return.
      if (!await signInWithGoogle(store, status, recovery: recovery)) return;
      _openLog();
    } on ApiException catch (e) {
      if (redirect) {
        takeRecovery();
        saveGoogleReturn(null);
      }
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (redirect) {
        takeRecovery();
        saveGoogleReturn(null);
      }
      if (mounted) setState(() => _error = 'Google sign-in did not finish. Please try again.');
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final joining = widget.recovery == null && pendingInvite != null;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Center(child: BabyAvatar(size: 104)),
                const SizedBox(height: 20),
                Text(
                  joining ? 'You’re invited to track a baby' : widget.recovery == null ? 'Welcome to ${AppLogo.name}' : 'Sign in again',
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(height: 8),
                Text(
                  joining
                      ? 'Sign in with your own account, then tap Join to open the shared baby log.'
                      : widget.recovery == null
                          ? 'Sign up or log in to keep everything you log safe in your account, on any phone.'
                          : 'Your session expired. Continue as ${store.userEmail} to resume syncing. Your entries are still on this device.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.muted, fontSize: 16, height: 1.4),
                ),
                const SizedBox(height: 32),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: c.card,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: FutureBuilder<FirebaseAuthStatus>(
                    future: _status,
                    builder: (context, snap) {
                      if (snap.connectionState != ConnectionState.done) {
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: Center(child: CircularProgressIndicator(color: c.primary)),
                        );
                      }
                      if (snap.hasError) {
                        return _Message(
                          text: snap.error is ApiException
                              ? (snap.error! as ApiException).message
                              : 'Sign-in could not be checked.',
                          onRetry: _reload,
                        );
                      }
                      final status = snap.data!;
                      if (!status.configured) {
                        return const _Message(
                          text: 'Sign-in is not set up on this server yet. Please check back soon.',
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FilledButton.icon(
                            onPressed: _signingIn ? null : () => _signIn(status),
                            icon: _signingIn
                                ? SizedBox.square(
                                    dimension: 20,
                                    child: CircularProgressIndicator(strokeWidth: 2, color: c.onPrimary),
                                  )
                                : const Icon(Icons.login_rounded),
                            label: const Text('Continue with Google'),
                          ),
                          const SizedBox(height: 12),
                          if (widget.recovery == null)
                            Text('New here? This creates your account.', textAlign: TextAlign.center, style: TextStyle(color: c.muted))
                          else if (widget.recovery!.draft != null)
                            const Text('Your invite will be retried after sign-in.', textAlign: TextAlign.center),
                          if (_error != null) ...[
                            const SizedBox(height: 12),
                            Text(_error!, textAlign: TextAlign.center),
                          ],
                        ],
                      );
                    },
                  ),
                ),
                if (widget.recovery != null)
                  TextButton(onPressed: _signingIn ? null : () => Navigator.pop(context, false), child: const Text('Not now')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.text, this.onRetry});

  final String text;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(text, textAlign: TextAlign.center, style: const TextStyle(height: 1.4)),
        if (onRetry != null) ...[
          const SizedBox(height: 12),
          OutlinedButton(onPressed: onRetry, child: const Text('Try again')),
        ],
      ],
    );
  }
}
