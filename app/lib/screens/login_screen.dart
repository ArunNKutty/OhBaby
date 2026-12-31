import 'dart:async';

import 'package:flutter/material.dart';

import '../auth/firebase_sign_in.dart';
import '../auth/session_recovery.dart';
import '../auth/sign_in_flow.dart';
import '../data/feeding_store.dart';
import '../platform/browser.dart';
import '../sync/api_client.dart';
import '../theme.dart';
import '../widgets/account_form.dart';
import 'password_screens.dart';

Future<bool> recoverSession(BuildContext context, FeedingStore store, SessionRecovery recovery, {bool returning = false}) async {
  final restored = await Navigator.of(context).push<bool>(
    MaterialPageRoute(builder: (_) => LoginScreen(store: store, recovery: recovery, returning: returning)),
  );
  return restored == true && recovery.matches(store) && !store.needsSignIn;
}

/// Signs the same parent back in after their session expired.
class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key, required this.store, required this.recovery, this.returning = false});

  final FeedingStore store;
  final SessionRecovery recovery;

  /// Google's page just sent them back here.
  final bool returning;

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  late Future<FirebaseAuthStatus> _status;
  late final _email = TextEditingController(text: widget.store.userEmail);
  final _password = TextEditingController();
  String? _error;
  bool _signingIn = false;

  FeedingStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _status = _load();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<FirebaseAuthStatus> _load() async {
    final api = store.api;
    if (api == null) {
      throw ApiException('The server is not configured in this build.');
    }
    final status = await api.firebaseStatus();
    if (mounted && status.configured && widget.returning) {
      // A home-screen app signs in with a full-page redirect, so Google's answer
      // arrives here when the app loads again.
      unawaited(_signIn(() => completeRedirectSignIn(store, status, recovery: widget.recovery), _googleFailed));
    }
    return status;
  }

  void _reload() {
    setState(() {
      _error = null;
      _status = _load();
    });
  }

  static const _googleFailed = 'Google sign-in did not finish. Please try again.';

  /// [attempt] answers false when there is no sign-in to finish here.
  Future<void> _signIn(Future<bool> Function() attempt, String failed) async {
    if (_signingIn) return;
    setState(() {
      _signingIn = true;
      _error = null;
    });
    try {
      if (await attempt() && mounted) Navigator.pop(context, true);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = failed);
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  Future<void> _withGoogle(FirebaseAuthStatus status) => _signIn(() async {
        final redirect = displayMode() == 'standalone';
        try {
          if (redirect) {
            saveRecovery(widget.recovery.encode());
            saveGoogleReturn('login');
          }
          // False means the page is on its way to Google; it signs in on return.
          return await signInWithGoogle(store, status, recovery: widget.recovery);
        } catch (_) {
          if (redirect) {
            takeRecovery();
            saveGoogleReturn(null);
          }
          rethrow;
        }
      }, _googleFailed);

  Future<void> _withPassword(FirebaseAuthStatus status) async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    await _signIn(() async {
      final idToken = await signInWithEmailPassword(webConfig(store, status), _email.text, _password.text);
      await startSession(store, idToken, recovery: widget.recovery);
      return true;
    }, 'Sign in did not work. Check your details and try again.');
  }

  @override
  Widget build(BuildContext context) => Theme(data: accountTheme(Theme.of(context).brightness), child: Builder(builder: _page));

  Widget _page(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 56, 24, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Welcome back', style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 6),
              Text(
                'Your session expired. Sign in as ${store.userEmail} to resume syncing. Your entries are still on this device.',
                style: TextStyle(color: c.muted, height: 1.35),
              ),
              if (widget.recovery.draft != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Your invite will be retried after sign-in.', style: TextStyle(color: c.muted, height: 1.35)),
                ),
              const SizedBox(height: 24),
              FutureBuilder<FirebaseAuthStatus>(
                future: _status,
                builder: (context, snap) {
                  if (snap.connectionState != ConnectionState.done) {
                    return Center(child: CircularProgressIndicator(color: c.primary));
                  }
                  if (snap.hasError) {
                    return _Message(
                      text: snap.error is ApiException ? (snap.error! as ApiException).message : 'Sign-in could not be checked.',
                      onRetry: _reload,
                    );
                  }
                  final status = snap.data!;
                  if (!status.configured) {
                    return const _Message(text: 'Sign-in is not set up on this server yet. Please check back soon.');
                  }
                  final submit = _signingIn ? null : () => _withPassword(status);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      AccountFields(
                        email: _email,
                        password: _password,
                        error: _error,
                        onSubmit: submit,
                        onForgot: _signingIn ? null : () => openForgotPassword(context, store, _email.text),
                      ),
                      const SizedBox(height: 12),
                      FilledButton(onPressed: submit, child: Text(_signingIn ? 'Please wait…' : 'Sign in')),
                      const SizedBox(height: 16),
                      GoogleOption(label: 'Continue with Google', onPressed: _signingIn ? null : () => _withGoogle(status)),
                    ],
                  );
                },
              ),
              const SizedBox(height: 16),
              TextButton(onPressed: _signingIn ? null : () => Navigator.pop(context, false), child: const Text('Not now')),
            ],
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
