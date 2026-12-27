import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../auth/firebase_sign_in.dart';
import '../auth/sign_in_flow.dart';
import '../data/feeding_store.dart';
import '../models/family.dart';
import '../models/trends.dart';
import '../onboarding/onboarding.dart';
import '../platform/browser.dart';
import '../sync/api_client.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/app_logo.dart';
import '../widgets/common.dart';
import 'main_shell.dart';

/// Multi-step onboarding for new accounts, invite links, and signed-in parents.
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.store,
    required this.kind,
    this.initialStep = 0,
    this.googleReturn,
  });

  final FeedingStore store;
  final OnboardingKind kind;
  final int initialStep;

  /// Set when Google's page just sent the parent back: see [takeGoogleReturn].
  final String? googleReturn;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  late int _step = widget.initialStep.clamp(0, onboardingStepCount(widget.kind) - 1);
  late final _parentName = TextEditingController(text: _initialName());
  late final _babyName = TextEditingController();
  late final _email = TextEditingController();
  late final _password = TextEditingController();
  String? _relationship;
  DateTime? _birthDate;
  bool _obscurePassword = true;
  late bool _busy = widget.googleReturn != null;
  String? _error;
  bool _awaitingEmailVerification = false;
  late bool _credentialSignInMode = widget.googleReturn == 'login';
  late bool _signedInOnSetup;
  late Future<FirebaseAuthStatus> _firebase;

  FeedingStore get store => widget.store;

  String _initialName() {
    if (store.userDisplayName.isNotEmpty) return store.userDisplayName;
    final mail = store.userEmail;
    if (mail != null && mail.contains('@')) return mail.split('@').first;
    return '';
  }

  @override
  void initState() {
    super.initState();
    _signedInOnSetup = store.signedIn;
    _firebase = _loadFirebase();
    if (widget.googleReturn == 'signup') {
      final savedName = readTabValue('googleReturnName');
      final savedRelationship = readTabValue('googleReturnRelationship');
      if (savedName != null && savedName.isNotEmpty) _parentName.text = savedName;
      if (savedRelationship != null && savedRelationship.isNotEmpty) _relationship = savedRelationship;
      writeTabValue('googleReturnName', null);
      writeTabValue('googleReturnRelationship', null);
    }
    if (_signedInOnSetup && widget.kind == OnboardingKind.returningUser) {
      _step = 2;
    }
    unawaited(_finishGoogleRedirectIfNeeded());
  }

  void _clearGoogleReturn() {
    saveGoogleReturn(null);
    writeTabValue('googleReturnName', null);
    writeTabValue('googleReturnRelationship', null);
  }

  Future<FirebaseAuthStatus> _loadFirebase() =>
      store.api?.firebaseStatus() ??
      Future.value(const FirebaseAuthStatus(configured: false, missing: [], setup: []));

  /// Asks again only after a failure: browsers block a popup that opens late.
  Future<FirebaseAuthStatus> _status() async {
    try {
      return await _firebase;
    } catch (_) {
      return _firebase = _loadFirebase();
    }
  }

  Future<void> _finishGoogleRedirectIfNeeded() async {
    final FirebaseAuthStatus status;
    try {
      status = await _firebase;
    } catch (_) {
      _stopWaitingForGoogle('Google sign-in did not finish. Please try again.');
      return;
    }
    if (!status.configured || status.web == null || store.signedIn || displayMode() != 'standalone') {
      _stopWaitingForGoogle();
      return;
    }
    if (!mounted) return;
    setState(() => _busy = true);
    try {
      if (await completeRedirectSignIn(store, status)) {
        if (_parentName.text.trim().isNotEmpty && _relationship != null) {
          await _afterGoogleSignIn();
        } else {
          await _openHomeAfterAuth();
        }
      }
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (_) {
      if (mounted) setState(() => _error = 'Google sign-in did not finish. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _stopWaitingForGoogle([String? error]) {
    if (!mounted || widget.googleReturn == null) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  void dispose() {
    _parentName.dispose();
    _babyName.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  int get _maxStep => onboardingStepCount(widget.kind) - 1;

  // A parent already signed in (the sync then failed) never gets "Create account";
  // the log in form stays, so they can retry.
  bool get _showCredentials =>
      !_signedInOnSetup && (_credentialSignInMode || !store.signedIn) && widget.kind != OnboardingKind.returningUser;

  void _back() {
    if (_step == 0) return;
    if (_step == 2 && _credentialSignInMode) {
      setState(() {
        _credentialSignInMode = false;
        _error = null;
      });
      return;
    }
    setState(() => _step -= 1);
  }

  void _skipIntro() => setState(() => _step = 2);

  Future<void> _finish() async {
    if (widget.kind == OnboardingKind.inviteNewUser) {
      await _completeInviteJoin();
    } else if (_step < _maxStep) {
      setState(() => _step += 1);
    } else {
      await _completeWithBaby();
    }
  }

  Future<void> _completeInviteJoin() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sync = SyncService(store);
      await sync.saveDisplayName(_parentName.text.trim());
      final code = inviteCode(pendingInvite ?? takeInvite() ?? '');
      if (code != null) {
        await sync.acceptInvite(code);
        takeInvite();
      }
      if (_relationship != null) {
        await sync.saveMembershipRelationship(_relationship!);
      }
      await store.markOnboardingComplete();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => MainShell(store: store)));
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _completeWithBaby({bool optionalBaby = false}) async {
    if (!store.signedIn) {
      setState(() => _error = 'Verify your email and finish account setup before adding a baby.');
      return;
    }
    final babyName = _babyName.text.trim();
    if (!optionalBaby && babyName.isEmpty) {
      setState(() => _error = 'Enter a name.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final sync = SyncService(store);
      if (babyName.isNotEmpty) await store.setBabyName(babyName);
      if (_birthDate != null) await store.setBirthDate(_birthDate!);
      if (_relationship != null) await store.setUserProfile(relationship: _relationship);
      await sync.saveDisplayName(_parentName.text.trim());
      await store.performSync?.call();
      await sync.saveMembershipRelationship(_relationship ?? 'Parent');
      await store.markOnboardingComplete();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => MainShell(store: store)));
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Something went wrong. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _submitSetup() async {
    final name = _parentName.text.trim();
    if (name.isEmpty || _relationship == null) {
      setState(() => _error = 'Enter your name and how you are related to the baby.');
      return;
    }
    if (_showCredentials) {
      if (_email.text.trim().isEmpty || _password.text.length < 8) {
        setState(() => _error = 'Enter a valid email and a password of at least 8 characters.');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _status();
      if (!status.configured || status.web == null) {
        throw ApiException('Sign-in is not set up on this server yet.');
      }
      if (_showCredentials) {
        await signUpWithEmailPassword(status.web!, _email.text, _password.text);
        setState(() {
          _awaitingEmailVerification = true;
          _busy = false;
        });
        return;
      }
      await SyncService(store).saveDisplayName(_parentName.text.trim());
      if (_relationship != null) await store.setUserProfile(relationship: _relationship);
      if (showsBabyStep(widget.kind)) {
        await _openHomeAfterAuth();
        return;
      }
      await _completeInviteJoin();
    } on ApiException catch (e) {
      if (e.message.contains('Verify your email')) {
        setState(() => _awaitingEmailVerification = true);
      }
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Could not create your account. Please try again.');
    } finally {
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  Future<void> _continueAfterEmailVerification() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _status();
      if (!status.configured || status.web == null) {
        throw ApiException('Sign-in is not set up on this server yet.');
      }
      final idToken = await firebaseIdTokenWhenVerified(status.web!);
      await startSession(store, idToken);
      _signedInOnSetup = true;
      await SyncService(store).saveDisplayName(_parentName.text.trim());
      if (_relationship != null) await store.setUserProfile(relationship: _relationship);
      setState(() => _awaitingEmailVerification = false);
      if (showsBabyStep(widget.kind)) {
        await _openHomeAfterAuth();
      } else {
        await _completeInviteJoin();
      }
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Could not confirm your email yet. Try again in a moment.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _resendVerification() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _status();
      if (!status.configured || status.web == null) {
        throw ApiException('Sign-in is not set up on this server yet.');
      }
      await resendEmailVerification(status.web!);
      setState(() => _error = 'We sent another verification email.');
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Could not resend the email. Try again later.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _afterGoogleSignIn() async {
    _signedInOnSetup = true;
    _awaitingEmailVerification = false;
    try {
      final profile = await store.api!.fetchProfile(store.accessToken!);
      final dn = profile['display_name'] as String? ?? '';
      if (dn.isNotEmpty) _parentName.text = dn;
    } catch (_) {}
    if (_parentName.text.trim().isEmpty) {
      final mail = store.userEmail;
      if (mail != null && mail.contains('@')) _parentName.text = mail.split('@').first;
    }
    final name = _parentName.text.trim();
    if (name.isNotEmpty) await SyncService(store).saveDisplayName(name);
    if (_relationship != null) await store.setUserProfile(relationship: _relationship);
    if (name.isNotEmpty && _relationship != null) {
      if (showsBabyStep(widget.kind)) {
        await _openHomeAfterAuth();
        return;
      }
      await _completeInviteJoin();
    } else {
      setState(() => _step = 2);
    }
  }

  Future<void> _openHomeAfterAuth() async {
    await SyncService(store).syncAfterRunning();
    if (!mounted) return;
    // A failed sync looks like an empty account: show the error so they can retry.
    if (widget.kind != OnboardingKind.inviteNewUser && syncLeftAccountUnknown(store)) {
      throw ApiException(store.syncError ?? 'Still syncing your account. Try again in a moment.');
    }
    if (!needsOnboarding(store)) {
      if (_relationship != null) await SyncService(store).saveMembershipRelationship(_relationship!);
      if (!store.onboardingComplete) await store.markOnboardingComplete();
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => MainShell(store: store)));
      return;
    }
    _signedInOnSetup = true;
    _credentialSignInMode = false;
    _parentName.text = store.userDisplayName.isNotEmpty ? store.userDisplayName : _initialName();
    if (widget.kind == OnboardingKind.inviteNewUser) {
      setState(() => _step = 2);
      return;
    }
    setState(() => _step = showsBabyStep(widget.kind) ? 3 : 2);
  }

  Future<void> _continueWithGoogle() async {
    if (!_credentialSignInMode) {
      final name = _parentName.text.trim();
      if (name.isEmpty || _relationship == null) {
        setState(() => _error = 'Enter your name and how you are related to the baby.');
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _status();
      if (!status.configured || status.web == null) {
        throw ApiException('Sign-in is not set up on this server yet.');
      }
      if (displayMode() == 'standalone') {
        saveGoogleReturn(_credentialSignInMode ? 'login' : 'signup');
        if (!_credentialSignInMode) {
          writeTabValue('googleReturnName', _parentName.text.trim());
          writeTabValue('googleReturnRelationship', _relationship);
        }
      }
      if (!await signInWithGoogle(store, status)) {
        setState(() => _busy = false);
        return;
      }
      if (_credentialSignInMode) {
        await _openHomeAfterAuth();
      } else {
        await _afterGoogleSignIn();
      }
    } on ApiException catch (e) {
      _clearGoogleReturn();
      setState(() => _error = e.message);
    } catch (_) {
      _clearGoogleReturn();
      setState(() => _error = 'Google sign-in did not finish. Please try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _signInExisting() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Enter your email and password.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final status = await _status();
      if (!status.configured || status.web == null) {
        throw ApiException('Sign-in is not set up on this server yet.');
      }
      final idToken = await signInWithEmailPassword(status.web!, _email.text, _password.text);
      await startSession(store, idToken);
      final profile = await store.api!.fetchProfile(store.accessToken!);
      await store.setUserProfile(displayName: profile['display_name'] as String? ?? '');
      _awaitingEmailVerification = false;
      await _openHomeAfterAuth();
    } on ApiException catch (e) {
      if (e.message.contains('Verify your email')) {
        setState(() => _awaitingEmailVerification = true);
      }
      setState(() => _error = e.message);
    } catch (_) {
      setState(() => _error = 'Sign in did not work. Check your details and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: c.bg,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 16, 0),
              child: Row(
                children: [
                  if (_step > 0)
                    IconButton(onPressed: _busy ? null : _back, icon: const Icon(Icons.arrow_back))
                  else
                    const SizedBox(width: 48),
                  Expanded(child: Center(child: _Dots(active: _step, count: onboardingStepCount(widget.kind)))),
                  if (_step < 2 && !store.signedIn)
                    TextButton(onPressed: _busy ? null : _skipIntro, child: const Text('Skip'))
                  else
                    const SizedBox(width: 48),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: switch (_step) {
                  0 => _WelcomeStep(text: text),
                  1 => _DayNightStep(text: text),
                  2 => _awaitingEmailVerification
                      ? _VerifyEmailStep(email: _email.text.trim(), text: text, onResend: _resendVerification)
                      : _SetupStep(
                          name: _parentName,
                          email: _email,
                          password: _password,
                          relationship: _relationship,
                          onRelationship: (r) => setState(() => _relationship = r),
                          showCredentials: _showCredentials,
                          signInMode: _credentialSignInMode,
                          onEnterSignInMode: () => setState(() {
                            _credentialSignInMode = true;
                            _error = null;
                          }),
                          onEnterSignUpMode: () => setState(() {
                            _credentialSignInMode = false;
                            _error = null;
                          }),
                          obscurePassword: _obscurePassword,
                          onTogglePassword: () => setState(() => _obscurePassword = !_obscurePassword),
                          onGoogle: _continueWithGoogle,
                          googleBusy: _busy,
                          text: text,
                        ),
                  _ => _BabyStep(
                      name: _babyName,
                      birthDate: _birthDate,
                      onPickDate: () async {
                        final now = store.now();
                        final picked = await showDatePicker(
                          context: context,
                          initialDate: _birthDate ?? now,
                          firstDate: DateTime(now.year - 6),
                          lastDate: now,
                          helpText: 'Date of birth',
                        );
                        if (picked != null) setState(() => _birthDate = picked);
                      },
                      onSkipLater: () => _completeWithBaby(optionalBaby: true),
                      text: text,
                    ),
                },
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Text(_error!, textAlign: TextAlign.center, style: TextStyle(color: c.muted)),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
              child: FilledButton(
                onPressed: _busy
                    ? null
                    : () {
                        if (_step == 0 || _step == 1) {
                          setState(() => _step += 1);
                        } else if (_step == 2) {
                          if (_awaitingEmailVerification) {
                            _continueAfterEmailVerification();
                          } else if (_showCredentials && _credentialSignInMode) {
                            _signInExisting();
                          } else {
                            _submitSetup();
                          }
                        } else if (_step == 3) {
                          _finish();
                        }
                      },
                child: Text(_busy
                    ? 'Please wait…'
                    : _step == 0
                        ? 'Get started'
                        : _step == 2
                            ? (_awaitingEmailVerification
                                ? 'I\'ve verified my email'
                                : (_showCredentials && _credentialSignInMode
                                    ? 'Log in'
                                    : (_showCredentials ? 'Create account' : 'Continue')))
                            : _step == 3
                                ? 'Let\'s begin'
                                : 'Continue'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Dots extends StatelessWidget {
  const _Dots({required this.active, required this.count});

  final int active;
  final int count;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < count; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            width: i == active ? 22 : 8,
            height: 8,
            decoration: BoxDecoration(
              color: i == active ? c.primary : c.divider,
              borderRadius: BorderRadius.circular(8),
            ),
          ),
        ],
      ],
    );
  }
}

class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep({required this.text});

  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        const SizedBox(height: 12),
        const BabyAvatar(size: 164),
        const SizedBox(height: 24),
        Text('Welcome to ${AppLogo.name}', textAlign: TextAlign.center, style: text.headlineMedium),
        const SizedBox(height: 12),
        Text(
          'The early days go by in a blur. We\'ll keep track of the feeds, naps and diaper changes, '
          'so you can spend less time remembering and more time with your little one.',
          textAlign: TextAlign.center,
          style: TextStyle(color: c.muted, height: 1.45, fontSize: 16),
        ),
        const SizedBox(height: 24),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: const [
            _FeaturePill('Feeds', Icons.favorite_border, Color(0xFFEACFC0)),
            _FeaturePill('Pumping', Icons.water_drop_outlined, Color(0xFFCCDCE3)),
            _FeaturePill('Diapers', Icons.baby_changing_station_outlined, Color(0xFFCFE0DA)),
            _FeaturePill('Sleep', Icons.bedtime_outlined, Color(0xFFDCD6EA)),
            _FeaturePill('Growth', Icons.straighten, Color(0xFFE5D8C8)),
          ],
        ),
      ],
    );
  }
}

class _FeaturePill extends StatelessWidget {
  const _FeaturePill(this.label, this.icon, this.tint);

  final String label;
  final IconData icon;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircleAvatar(radius: 14, backgroundColor: tint, child: Icon(icon, size: 16)),
          const SizedBox(width: 8),
          Text(label),
        ],
      ),
    );
  }
}

class _DayNightStep extends StatelessWidget {
  const _DayNightStep({required this.text});

  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('We\'ve got you, day and night', style: text.headlineMedium),
        const SizedBox(height: 8),
        Text('Everything in one place, even at 3am.', style: TextStyle(color: c.muted, fontSize: 16)),
        const SizedBox(height: 20),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12,
          mainAxisSpacing: 12,
          childAspectRatio: 1.1,
          children: const [
            _FeatureCard('One-tap logging', Icons.touch_app_outlined, Color(0xFFEACFC0)),
            _FeatureCard('Your day at a glance', Icons.view_day_outlined, Color(0xFFCCDCE3)),
            _FeatureCard('Rhythms and trends', Icons.show_chart, Color(0xFFDCD6EA)),
            _FeatureCard('Check-up reminders', Icons.event_outlined, Color(0xFFCFE0DA)),
            _FeatureCard('Health passport', Icons.verified_user_outlined, Color(0xFFE8D0D8)),
            _FeatureCard('Share with family', Icons.group_add_outlined, Color(0xFFE5D8C8)),
          ],
        ),
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard(this.title, this.icon, this.bg);

  final String title;
  final IconData icon;
  final Color bg;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(backgroundColor: Colors.white, child: Icon(icon)),
          const Spacer(),
          Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class _VerifyEmailStep extends StatelessWidget {
  const _VerifyEmailStep({required this.email, required this.text, required this.onResend});

  final String email;
  final TextTheme text;
  final Future<void> Function() onResend;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final address = email.isEmpty ? 'your inbox' : email;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Check your email', style: text.headlineMedium),
        const SizedBox(height: 12),
        Text(
          'We sent a verification link to $address. Open it, then come back and tap '
          '"I\'ve verified my email" to continue.',
          style: TextStyle(color: c.muted, height: 1.45, fontSize: 16),
        ),
        const SizedBox(height: 20),
        Text(
          'Your account stays inactive until you verify. You can add a baby after that.',
          style: TextStyle(color: c.muted, height: 1.4, fontSize: 14),
        ),
        const SizedBox(height: 24),
        TextButton(onPressed: onResend, child: const Text('Resend verification email')),
      ],
    );
  }
}

class _SetupStep extends StatelessWidget {
  const _SetupStep({
    required this.name,
    required this.email,
    required this.password,
    required this.relationship,
    required this.onRelationship,
    required this.showCredentials,
    required this.signInMode,
    required this.onEnterSignInMode,
    required this.onEnterSignUpMode,
    required this.obscurePassword,
    required this.onTogglePassword,
    required this.onGoogle,
    required this.googleBusy,
    required this.text,
  });

  final TextEditingController name;
  final TextEditingController email;
  final TextEditingController password;
  final String? relationship;
  final ValueChanged<String> onRelationship;
  final bool showCredentials;
  final bool signInMode;
  final VoidCallback onEnterSignInMode;
  final VoidCallback onEnterSignUpMode;
  final bool obscurePassword;
  final VoidCallback onTogglePassword;
  final Future<void> Function() onGoogle;
  final bool googleBusy;
  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final signingIn = showCredentials && signInMode;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(signingIn ? 'Login to existing account' : 'Let\'s get you set up', style: text.headlineMedium),
        if (!signingIn) ...[
          const SizedBox(height: 8),
          Text(
            'An account keeps everything you log safe, and lets family join you later.',
            style: TextStyle(color: c.muted, height: 1.4),
          ),
        ],
        if (!signingIn) ...[
          const SizedBox(height: 24),
          TextField(
            controller: name,
            decoration: const InputDecoration(labelText: 'Your name'),
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 20),
          Text('Who are you to the baby?', style: text.titleMedium),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final role in onboardingRelationships)
                ChoiceChip(
                  label: Text(role),
                  selected: relationship == role,
                  onSelected: (_) => onRelationship(role),
                ),
            ],
          ),
        ],
        if (showCredentials) ...[
          const SizedBox(height: 24),
          TextField(
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: password,
            obscureText: obscurePassword,
            decoration: InputDecoration(
              labelText: 'Password',
              helperText: signingIn ? null : 'At least 8 characters',
              suffixIcon: IconButton(
                onPressed: onTogglePassword,
                icon: Icon(obscurePassword ? Icons.visibility_outlined : Icons.visibility_off_outlined),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              children: [
                Expanded(child: Divider(color: c.divider)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Text('or', style: TextStyle(color: c.muted)),
                ),
                Expanded(child: Divider(color: c.divider)),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: googleBusy ? null : onGoogle,
            icon: googleBusy
                ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.login),
            label: const Text('Continue with Google'),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Divider(color: c.divider),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: signingIn ? onEnterSignUpMode : onEnterSignInMode,
              child: Text(signingIn ? 'New here? Create an account' : 'Already have an account? Log in'),
            ),
          ),
        ],
      ],
    );
  }
}

class _BabyStep extends StatelessWidget {
  const _BabyStep({
    required this.name,
    required this.birthDate,
    required this.onPickDate,
    required this.onSkipLater,
    required this.text,
  });

  final TextEditingController name;
  final DateTime? birthDate;
  final VoidCallback onPickDate;
  final VoidCallback onSkipLater;
  final TextTheme text;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final age = birthDate == null ? null : ageLabel(birthDate!, DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Now, tell us about your little one', style: text.headlineMedium),
        const SizedBox(height: 8),
        Text(
          'Their name and birthday let us show how old they are on Today and in the health passport. '
          'A photo is a lovely extra. You can change any of this later.',
          style: TextStyle(color: c.muted, height: 1.45),
        ),
        const SizedBox(height: 20),
        Center(child: BabyAvatar(size: 128)),
        const SizedBox(height: 8),
        Center(child: Text('Add a photo', style: text.titleMedium)),
        const SizedBox(height: 20),
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Baby\'s name'),
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 16),
        ListTile(
          onTap: onPickDate,
          tileColor: c.pill,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          leading: const Icon(Icons.cake_outlined),
          title: const Text('Date of birth'),
          subtitle: birthDate == null
              ? null
              : Text('${DateFormat('d MMMM yyyy').format(birthDate!)}${age == null ? '' : ' · $age'}'),
          trailing: const Icon(Icons.chevron_right),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: onSkipLater,
          child: const Text('I\'ll add these later'),
        ),
      ],
    );
  }
}

/// Routes after splash based on session and onboarding state.
Future<Widget> onboardingAwareHome(FeedingStore store) async {
  if (!store.signedIn) {
    return OnboardingFlow(store: store, kind: resolveOnboardingKind(store, signedIn: false));
  }
  if (needsOnboarding(store)) {
    return OnboardingFlow(store: store, kind: OnboardingKind.returningUser, initialStep: 2);
  }
  return MainShell(store: store);
}