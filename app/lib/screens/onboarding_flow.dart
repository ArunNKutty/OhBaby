import 'dart:async';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';

import '../auth/firebase_sign_in.dart';
import '../auth/session_recovery.dart';
import '../auth/sign_in_flow.dart';
import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/family.dart';
import '../models/trends.dart';
import '../onboarding/onboarding.dart';
import '../platform/browser.dart';
import '../sync/api_client.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/account_form.dart';
import '../widgets/app_logo.dart';
import '../widgets/baby_photo_button.dart';
import '../widgets/common.dart';
import '../widgets/relationship_picker.dart';
import 'join_family.dart';
import 'login_screen.dart';
import 'main_shell.dart';
import 'password_screens.dart';

/// Multi-step onboarding for new accounts, invite links, and signed-in parents.
class OnboardingFlow extends StatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.store,
    required this.kind,
    this.initialStep = 0,
    this.googleReturn,
    this.signIn = false,
    this.pickPhoto,
  });

  final FeedingStore store;
  final OnboardingKind kind;
  final int initialStep;

  /// Set when Google's page just sent the parent back: see [takeGoogleReturn].
  final String? googleReturn;

  /// Open the account step as "Welcome back".
  final bool signIn;

  /// Replaces the photo picker in tests.
  final Future<XFile?> Function()? pickPhoto;

  @override
  State<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends State<OnboardingFlow> {
  /// Changes when an invite is refused: they then set up a baby of their own.
  late OnboardingKind _kind = widget.kind;

  /// [_relationship] was about the refused invite's baby, not one they already have.
  bool _inviteRefused = false;
  late int _step = widget.initialStep.clamp(0, onboardingStepCount(_kind) - 1);
  late final _parentName = TextEditingController(text: _initialName());
  final _babyName = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late String? _relationship = store.membershipRelationship.isEmpty ? null : store.membershipRelationship;
  DateTime? _birthDate;
  late bool _busy = widget.googleReturn != null;
  String? _error;
  bool _awaitingEmailVerification = false;

  /// The account step shows "Welcome back" instead of "Create your account".
  late bool _signIn = widget.signIn || widget.googleReturn == 'login';

  /// Where the back arrow on "Welcome back" leads.
  int _beforeSignIn = 0;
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
    _firebase = _loadFirebase();
    unawaited(_finishGoogleRedirectIfNeeded());
  }

  Future<FirebaseAuthStatus> _loadFirebase() =>
      store.api?.firebaseStatus() ??
      Future.value(const FirebaseAuthStatus(configured: false, missing: [], setup: []));

  Future<FirebaseWebConfig> _web() async => webConfig(store, await _status());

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
      _stopWaitingForGoogle(_googleFailed);
      return;
    }
    // Signed in, only a session that expired during setup has a redirect to finish.
    final recovery = SessionRecovery.restore(store, takeRecovery());
    if (!status.configured || status.web == null || (store.signedIn && recovery == null) || displayMode() != 'standalone') {
      _stopWaitingForGoogle();
      return;
    }
    await _run(() async {
      if (!await completeRedirectSignIn(store, status, recovery: recovery)) return;
      // The reload lost a typed name: ask again rather than save the email's first part.
      if (recovery == null || store.userDisplayName.isNotEmpty) await _openHomeAfterAuth();
    }, _googleFailed);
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

  static const _googleFailed = 'Google sign-in did not finish. Please try again.';

  /// Once the account exists there is no going back to creating one.
  bool get _canGoBack => _step > 0 && _step != relationshipStep;

  void _goTo(int step, {bool signIn = false}) {
    FocusScope.of(context).unfocus();
    setState(() {
      if (signIn) _beforeSignIn = _step;
      _signIn = signIn;
      _step = step == accountStep && store.signedIn && !signIn ? relationshipStep : step;
      _error = null;
    });
  }

  void _back() {
    if (_awaitingEmailVerification) {
      setState(() {
        _awaitingEmailVerification = false;
        _error = null;
      });
    } else {
      _goTo(_signIn ? _beforeSignIn : _step - 1);
    }
  }

  void _fail(String message) => setState(() => _error = message);

  /// Runs one server action: busy meanwhile, and [failed] if it breaks without
  /// a message of its own.
  Future<void> _run(Future<void> Function() action, String failed) async {
    if (!mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    int? status;
    try {
      await action();
    } on ApiException catch (e) {
      error = e.message;
      status = e.status;
    } catch (_) {
      error = failed;
    }
    if (!mounted) return;
    // Only a 401: a sign-in that failed for another reason keeps its own message.
    final expired = status == 401 && store.needsSignIn;
    if (expired) error = 'Your sign-in ran out. Please sign in again.';
    setState(() {
      _busy = false;
      _error = error;
      // Signed in, but the next part failed: never offer to create the account
      // again. "Welcome back" stays, as signing in again retries.
      if (error != null && _step == accountStep && store.signedIn && !_signIn) _step = relationshipStep;
    });
    // Setup has no other way back to signing in.
    if (expired) {
      await recoverSession(context, store, SessionRecovery(store));
      // Not its answer: it is also false when signing in changed the baby.
      if (mounted && !store.needsSignIn) setState(() => _error = null);
    }
  }

  void _openHome() {
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute<void>(builder: (_) => MainShell(store: store)));
  }

  /// Keeps the name an existing account already has.
  Future<void> _saveName() async {
    final name = _parentName.text.trim();
    if (store.userDisplayName.isEmpty && name.isNotEmpty) await SyncService(store).saveDisplayName(name);
  }

  Future<void> _createAccount() async {
    if (_parentName.text.trim().isEmpty) return _fail('Enter your name.');
    if (!_email.text.contains('@') || _password.text.length < 8) {
      return _fail(weakAccountMessage);
    }
    await _run(() async {
      await signUpWithEmailPassword(await _web(), _email.text, _password.text);
      _awaitingEmailVerification = true;
    }, 'Could not create your account. Please try again.');
  }

  Future<void> _signInExisting() async {
    if (_email.text.trim().isEmpty || _password.text.isEmpty) return _fail('Enter your email and password.');
    await _run(() async {
      try {
        final idToken = await signInWithEmailPassword(await _web(), _email.text, _password.text);
        await startSession(store, idToken);
      } on ApiException catch (e) {
        if (e.message.contains('Verify your email')) _awaitingEmailVerification = true;
        rethrow;
      }
      await _openHomeAfterAuth();
    }, 'Sign in did not work. Check your details and try again.');
  }

  Future<void> _continueWithGoogle() => _run(() async {
        final status = await _status();
        if (displayMode() == 'standalone') saveGoogleReturn(_signIn ? 'login' : 'signup');
        try {
          // False means the page is on its way to Google; it signs in on return.
          if (!await signInWithGoogle(store, status)) return;
        } catch (_) {
          saveGoogleReturn(null);
          rethrow;
        }
        await _openHomeAfterAuth();
      }, _googleFailed);

  Future<void> _continueAfterEmailVerification() => _run(() async {
        final idToken = await firebaseIdTokenWhenVerified(await _web());
        await startSession(store, idToken);
        _awaitingEmailVerification = false;
        await _openHomeAfterAuth();
      }, 'Could not confirm your email yet. Try again in a moment.');

  Future<void> _resendVerification() async {
    await _run(() async => resendEmailVerification(await _web()), 'Could not resend the email. Try again later.');
    if (mounted && _error == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('We sent another verification email.')));
    }
  }

  /// Signed in: Today for an account with a baby, else the next setup step.
  Future<void> _openHomeAfterAuth() async {
    await _saveName();
    await SyncService(store).syncAfterRunning();
    if (!mounted) return;
    // The sync keeps quiet about a sign-in it could not renew.
    if (store.needsSignIn) throw ApiException('Sign in again to sync.', status: 401);
    // A failed sync looks like an empty account: show the error so they can retry.
    if (_kind != OnboardingKind.inviteNewUser && syncLeftAccountUnknown(store)) {
      throw ApiException(store.syncError ?? 'Still syncing your account. Try again in a moment.');
    }
    if (!needsOnboarding(store)) {
      if (_relationship != null && !_inviteRefused) await SyncService(store).saveMembershipRelationship(_relationship!);
      if (!store.onboardingComplete) await store.markOnboardingComplete();
      return _openHome();
    }
    if (_parentName.text.trim().isEmpty) _parentName.text = _initialName();
    _goTo(_relationship == null || !showsBabyStep(_kind) ? relationshipStep : babyStep);
  }

  Future<void> _submitRelationship() async {
    if (store.userDisplayName.isEmpty && _parentName.text.trim().isEmpty) return _fail('Enter your name.');
    if (_relationship == null) return _fail('Choose who you are to the baby.');
    await _run(() async {
      if (!showsBabyStep(_kind)) {
        try {
          return await _completeInviteJoin();
        } on ApiException catch (e) {
          final refusal = inviteRefusal(e);
          if (refusal == null || !mounted) rethrow;
          takeInvite();
          _kind = OnboardingKind.returningUser;
          _inviteRefused = true;
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(refusal)));
        }
      }
      if (!_inviteRefused) await store.setUserProfile(relationship: _relationship);
      await _openHomeAfterAuth();
    }, 'Something went wrong. Please try again.');
  }

  Future<void> _completeInviteJoin() async {
    final sync = SyncService(store);
    await _saveName();
    final code = inviteCode(pendingInvite ?? '');
    if (code != null) {
      await sync.acceptInvite(code, relationship: _relationship!);
      takeInvite();
    } else {
      await sync.saveMembershipRelationship(_relationship!);
    }
    await store.markOnboardingComplete();
    _openHome();
  }

  Future<void> _completeWithBaby({bool optionalBaby = false}) async {
    final babyName = _babyName.text.trim();
    if (!optionalBaby && babyName.isEmpty) return _fail('Enter a name.');
    await _run(() async {
      if (babyName.isNotEmpty) await store.setBabyName(babyName);
      if (_birthDate != null) await store.setBirthDate(_birthDate!);
      await SyncService(store).syncAfterRunning();
      await SyncService(store).saveMembershipRelationship(_relationship ?? 'Parent');
      await store.markOnboardingComplete();
      _openHome();
    }, 'Something went wrong. Please try again.');
  }

  Future<void> _pickBirthDate() async {
    final now = store.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _birthDate ?? now,
      firstDate: DateTime(now.year - 6),
      lastDate: now,
      helpText: 'Date of birth',
    );
    if (picked != null) setState(() => _birthDate = picked);
  }

  @override
  Widget build(BuildContext context) => Theme(data: accountTheme(Theme.of(context).brightness), child: Builder(builder: _page));

  Widget _page(BuildContext context) {
    final onAccount = _step == accountStep;
    final verifying = onAccount && _awaitingEmailVerification;
    final signingIn = onAccount && _signIn && !verifying;
    final google = _busy ? null : _continueWithGoogle;
    final (String label, VoidCallback action) = switch (_step) {
      0 => ('Get started', () => _goTo(1)),
      1 => ('Continue', () => _goTo(accountStep)),
      accountStep when verifying => ('I\'ve verified my email', _continueAfterEmailVerification),
      accountStep when signingIn => ('Sign in', _signInExisting),
      accountStep => ('Create account', _createAccount),
      relationshipStep => ('Continue', _submitRelationship),
      _ => ('Let\'s begin', _completeWithBaby),
    };
    final button = FilledButton(onPressed: _busy ? null : action, child: Text(_busy ? 'Please wait…' : label));
    final content = switch (_step) {
      0 => const _WelcomeStep(),
      1 => const _DayNightStep(),
      accountStep when verifying =>
        _VerifyEmailStep(email: _email.text.trim(), error: _error, onResend: _busy ? null : _resendVerification),
      accountStep => _AccountStep(
          name: signingIn ? null : _parentName,
          email: _email,
          password: _password,
          error: _error,
          onSubmit: _busy ? null : action,
          onGoogle: google,
          // On "Welcome back" the button belongs above the Google one.
          button: signingIn ? button : null,
          onSwitch: _busy ? null : () => _goTo(accountStep, signIn: !signingIn),
          onForgot: _busy ? null : () => openForgotPassword(context, store, _email.text),
        ),
      relationshipStep => _RelationshipStep(
          name: store.userDisplayName.isEmpty ? _parentName : null,
          joining: !showsBabyStep(_kind),
          relationship: _relationship,
          onRelationship: (r) => setState(() {
            _relationship = r;
            _error = null;
          }),
          error: _error,
        ),
      _ => _BabyStep(
          store: store,
          name: _babyName,
          birthDate: _birthDate,
          onPickDate: _pickBirthDate,
          onPhoto: (error) {
            if (mounted) setState(() => _error = error);
          },
          pickPhoto: widget.pickPhoto,
          error: _error,
        ),
    };
    return Scaffold(
      backgroundColor: context.colors.bg,
      body: SafeArea(
        child: Column(
          children: [
            ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 56),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: _canGoBack
                        ? IconButton(tooltip: 'Back', onPressed: _busy ? null : _back, icon: const Icon(Icons.arrow_back_rounded))
                        : null,
                  ),
                  Expanded(
                    child: Center(
                      child: signingIn ? null : _Dots(active: _step, count: onboardingStepCount(_kind)),
                    ),
                  ),
                  if (_step < accountStep && !store.signedIn)
                    TextButton(onPressed: () => _goTo(accountStep), child: const Text('Skip'))
                  else
                    const SizedBox(width: 64),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                key: ValueKey((_step, signingIn, verifying)),
                padding: _step == 0 ? const EdgeInsets.fromLTRB(28, 24, 28, 24) : const EdgeInsets.fromLTRB(24, 8, 24, 16),
                child: content,
              ),
            ),
            if (!signingIn) Padding(padding: const EdgeInsets.fromLTRB(24, 8, 24, 4), child: button),
            if (_step == 0 && !store.signedIn)
              TextButton(onPressed: () => _goTo(accountStep, signIn: true), child: const Text('I already have an account')),
            if (_step == babyStep)
              TextButton(
                onPressed: _busy ? null : () => _completeWithBaby(optionalBaby: true),
                child: const Text('I\'ll add these later'),
              ),
            SizedBox(height: _step == 0 || _step == babyStep ? 8 : 12),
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
    return Semantics(
      label: 'Step ${active + 1} of $count',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == active ? 22 : 8,
              height: 8,
              decoration: BoxDecoration(
                color: i == active ? c.primary : c.divider,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
        ],
      ),
    );
  }
}

/// A step's title and the line under it.
class _Heading extends StatelessWidget {
  const _Heading(this.title, this.line);

  final String title;
  final String line;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text(line, style: TextStyle(color: context.colors.muted, height: 1.35)),
        const SizedBox(height: 20),
      ],
    );
  }
}

class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        const BabyAvatar(size: 148),
        const SizedBox(height: 32),
        Text('Welcome to\n${AppLogo.name}', textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 14),
        Text(
          'The early days go by in a blur. We\'ll keep track of the feeds, naps and diaper changes, '
          'so you can spend less time remembering and more time with your little one.',
          textAlign: TextAlign.center,
          style: TextStyle(color: c.muted, height: 1.4, fontSize: 16),
        ),
        const SizedBox(height: 28),
        const Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            _FeaturePill('Feeds', EntryType.breast),
            _FeaturePill('Pumping', EntryType.pump),
            _FeaturePill('Diapers', EntryType.diaper),
            _FeaturePill('Sleep', EntryType.routine),
            _FeaturePill('Growth', EntryType.other, icon: Icons.straighten_rounded, kind: OtherKind.measurement),
          ],
        ),
      ],
    );
  }
}

class _FeaturePill extends StatelessWidget {
  const _FeaturePill(this.label, this.type, {this.icon, this.kind = OtherKind.other});

  final String label;
  final EntryType type;
  final IconData? icon;
  final OtherKind kind;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(6, 6, 14, 6),
      decoration: BoxDecoration(color: c.card, borderRadius: BorderRadius.circular(40), boxShadow: softShadow),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TypeIcon(type, size: 28, icon: icon, kind: kind),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(color: c.ink, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}

class _DayNightStep extends StatelessWidget {
  const _DayNightStep();

  static const _cards = [
    _FeatureCard('One-tap logging', Icons.touch_app_rounded, TintKind.feed),
    _FeatureCard('Your day at a glance', Icons.view_timeline_rounded, TintKind.pump, light: Color(0xFFD6E2E9)),
    _FeatureCard('Rhythms and trends', Icons.insights_rounded, TintKind.routine),
    _FeatureCard('Check-up reminders', Icons.calendar_month_rounded, TintKind.diaper, light: Color(0xFFDBE7E4)),
    _FeatureCard('Health passport', Icons.health_and_safety_rounded, TintKind.medicine),
    _FeatureCard('Share with family', Icons.group_add_rounded, TintKind.measurement),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const _Heading('We\'ve got you, day and night', 'Everything in one place, even at 3am.'),
        // Rows rather than a grid, so a tile grows with large text.
        for (var i = 0; i < _cards.length; i += 2) ...[
          if (i > 0) const SizedBox(height: 12),
          IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [Expanded(child: _cards[i]), const SizedBox(width: 12), Expanded(child: _cards[i + 1])],
            ),
          ),
        ],
      ],
    );
  }
}

class _FeatureCard extends StatelessWidget {
  const _FeatureCard(this.title, this.icon, this.tint, {this.light});

  final String title;
  final IconData icon;
  final TintKind tint;

  /// In the light theme, where the design's tile is paler than [tint].
  final Color? light;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      constraints: const BoxConstraints(minHeight: 143),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: dark ? c.tint(tint).bg : light ?? c.tint(tint).bg, borderRadius: BorderRadius.circular(20)),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 22, backgroundColor: c.card, child: Icon(icon, size: 24, color: c.ink)),
          const SizedBox(height: 12),
          Text(title, style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700, height: 1.2)),
        ],
      ),
    );
  }
}

class _VerifyEmailStep extends StatelessWidget {
  const _VerifyEmailStep({required this.email, required this.error, required this.onResend});

  final String email;
  final String? error;
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final address = email.isEmpty ? 'your inbox' : email;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Heading(
          'Check your email',
          'We sent a verification link to $address. Open it, then come back and tap "I\'ve verified my email" to continue.',
        ),
        TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: onResend,
          child: const Text('Resend verification email'),
        ),
        FormError(error),
      ],
    );
  }
}

/// "Create your account", or "Welcome back" when there is no [name] to fill in.
class _AccountStep extends StatelessWidget {
  const _AccountStep({
    required this.name,
    required this.email,
    required this.password,
    required this.error,
    required this.onSubmit,
    required this.onGoogle,
    required this.button,
    required this.onSwitch,
    required this.onForgot,
  });

  final TextEditingController? name;
  final TextEditingController email;
  final TextEditingController password;
  final String? error;
  final VoidCallback? onSubmit;
  final VoidCallback? onGoogle;
  final Widget? button;
  final VoidCallback? onSwitch;
  final VoidCallback? onForgot;

  @override
  Widget build(BuildContext context) {
    final creating = name != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        creating
            ? _Heading(
                'Create your account',
                interestPending
                    ? 'Sign up free and verify your email, and we’ll let you know when there’s news about the bedside button.'
                    : 'An account keeps everything you log safe, and lets family join you later.',
              )
            : const _Heading('Welcome back', 'Sign in to pick up where you left off.'),
        AccountFields(
          name: name,
          email: email,
          password: password,
          error: error,
          onSubmit: onSubmit,
          onForgot: onForgot,
        ),
        // "Welcome back": the button, then Google, then the way to a new account.
        if (!creating) ...[
          const SizedBox(height: 12),
          button!,
          const SizedBox(height: 16),
          GoogleOption(label: 'Continue with Google', onPressed: onGoogle),
          const SizedBox(height: 24),
          const Divider(),
          const SizedBox(height: 12),
          Center(child: TextButton(onPressed: onSwitch, child: const Text('New here? Create an account'))),
        ] else ...[
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton(
              style: TextButton.styleFrom(padding: EdgeInsets.zero),
              onPressed: onSwitch,
              child: const Text('Already have an account? Sign in'),
            ),
          ),
          const SizedBox(height: 8),
          GoogleOption(label: 'Sign up with Google', onPressed: onGoogle),
        ],
      ],
    );
  }
}

class _RelationshipStep extends StatelessWidget {
  const _RelationshipStep({
    required this.name,
    required this.joining,
    required this.relationship,
    required this.onRelationship,
    required this.error,
  });

  /// Only when the account has no name yet, as after Google.
  final TextEditingController? name;
  final bool joining;
  final String? relationship;
  final ValueChanged<String> onRelationship;
  final String? error;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Heading(
          'Who are you to the baby?',
          joining ? 'Your family will see this next to your name.' : 'Family you invite later will see this next to what you log.',
        ),
        if (name != null) ...[NameField(controller: name!), const SizedBox(height: 20)],
        RelationshipPicker(selected: relationship, onChanged: onRelationship),
        FormError(error),
      ],
    );
  }
}

class _BabyStep extends StatelessWidget {
  const _BabyStep({
    required this.store,
    required this.name,
    required this.birthDate,
    required this.onPickDate,
    required this.onPhoto,
    required this.pickPhoto,
    required this.error,
  });

  final FeedingStore store;

  final TextEditingController name;
  final DateTime? birthDate;
  final VoidCallback onPickDate;

  /// A photo was chosen (null) or could not be (what went wrong).
  final ValueChanged<String?> onPhoto;
  final Future<XFile?> Function()? pickPhoto;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    final age = birthDate == null ? null : ageLabel(birthDate!, DateTime.now());
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Heading(
          'Now, tell us about your little one',
          'Their name and birthday let us show how old they are on Today and in the health passport. '
              'A photo is a lovely extra. You can change any of this later.',
        ),
        const SizedBox(height: 4),
        ListenableBuilder(
          listenable: store,
          builder: (context, _) => Column(
            children: [
              BabyPhotoButton(store: store, size: 112, onResult: onPhoto, pickPhoto: pickPhoto),
              const SizedBox(height: 8),
              TextButton(
                onPressed: () => chooseBabyPhoto(context, store, onPhoto, pickPhoto: pickPhoto),
                child: Text(store.babyPhoto == null ? 'Add a photo' : 'Change photo'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: name,
          decoration: const InputDecoration(labelText: 'Baby\'s name'),
          textCapitalization: TextCapitalization.words,
        ),
        const SizedBox(height: 12),
        ListTile(
          onTap: onPickDate,
          tileColor: c.pill,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          leading: Icon(Icons.cake_rounded, color: c.muted),
          title: Text('Date of birth', style: text.titleMedium),
          subtitle: Text(birthDate == null
              ? 'Add'
              : '${DateFormat('d MMMM yyyy').format(birthDate!)}${age == null ? '' : ' · $age'}'),
          trailing: Icon(Icons.chevron_right_rounded, color: c.muted),
        ),
        FormError(error),
      ],
    );
  }
}
