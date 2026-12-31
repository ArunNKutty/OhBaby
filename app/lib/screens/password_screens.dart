import 'package:flutter/material.dart';

import '../auth/firebase_sign_in.dart';
import '../auth/sign_in_flow.dart';
import '../data/feeding_store.dart';
import '../platform/browser.dart';
import '../sync/api_client.dart';
import '../theme.dart';
import '../widgets/account_form.dart';

const _title = 'Forgot Password';

/// Says it worked and returns to sign-in. If Back was tapped while the answer
/// was on its way the screen is already leaving, and popping again would take
/// the screen under it.
void _finish(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  if (ModalRoute.of(context)?.isCurrent ?? false) Navigator.pop(context);
}

void openForgotPassword(BuildContext context, FeedingStore store, String email) {
  FocusScope.of(context).unfocus();
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ForgotPasswordScreen(store: store, email: email)));
}

Future<FirebaseWebConfig> _web(FeedingStore store) async {
  final api = store.api;
  if (api == null) throw ApiException('Sign-in is not set up on this server yet.');
  return webConfig(store, await api.firebaseStatus());
}

/// The link in the "verify your email" message, which opens the app once the
/// email links point here.
Future<void> confirmEmailLink(FeedingStore store, ScaffoldMessengerState messenger, String code) async {
  // Sent back rather than asked to sign in here: an invite lives in that tab.
  var message = store.signedIn ? 'Email verified.' : 'Email verified. Go back to where you signed up to carry on.';
  try {
    await verifyEmailAddress(await _web(store), code);
  } on ApiException catch (e) {
    message = store.signedIn ? e.message : '${e.message} Try signing in.';
  } catch (_) {
    message = 'Could not verify your email. Open the link again in a moment.';
  }
  messenger.showSnackBar(SnackBar(content: Text(message)));
}

/// First half: email a link, which proves the address is theirs.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key, required this.store, required this.email});

  final FeedingStore store;

  /// Whatever they had typed on the sign-in form.
  final String email;

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  late final _email = TextEditingController(text: widget.email.trim());
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_busy) return;
    final email = _email.text.trim();
    if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email)) {
      setState(() => _error = 'Enter a valid email address.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await sendPasswordReset(await _web(widget.store), email);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is ApiException ? e.message : 'Could not send the email. Try again later.';
      });
      return;
    }
    if (!mounted) return;
    // The link opens in a new tab, which would not know about an invite.
    final back = pendingInvite == null ? '' : ' Then come back to this tab to sign in and join.';
    _finish(context, 'If there’s an account for this email, we’ve sent a link.$back');
  }

  @override
  Widget build(BuildContext context) => _PasswordPage(
        line: 'Enter your email and we’ll send you a link to set a new password.',
        children: [
          TextField(
            controller: _email,
            autocorrect: false,
            autofillHints: const [AutofillHints.email],
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _send(),
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          FormError(_error),
          const SizedBox(height: 24),
          FilledButton(onPressed: _busy ? null : _send, child: Text(_busy ? 'Please wait…' : 'Send reset link')),
        ],
      );
}

/// Second half, opened by the emailed link: choose the new password.
class NewPasswordScreen extends StatefulWidget {
  const NewPasswordScreen({super.key, required this.store, required this.code});

  final FeedingStore store;
  final String code;

  @override
  State<NewPasswordScreen> createState() => _NewPasswordScreenState();
}

class _NewPasswordScreenState extends State<NewPasswordScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _hidden = true;
  bool _busy = true;
  String? _error;

  /// The link turned out good, so there is something to submit.
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  String get _askAgain => widget.store.signedIn
      ? 'You can ask for a new one from the sign-in screen.'
      : 'Go back and tap “Forgot password?” for a new one.';

  Future<void> _check() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      _email.text = await passwordResetEmail(await _web(widget.store), widget.code);
      _ready = true;
    } on ApiException catch (e) {
      _error = e.status == 400 ? '${e.message} $_askAgain' : e.message;
    } catch (_) {
      _error = 'Could not check the link. Check your connection and try again.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _save() async {
    if (_busy) return;
    final password = _password.text;
    final wrong = password.length < 8
        ? weakAccountMessage
        : password != _confirm.text
            ? 'The two passwords don’t match.'
            : null;
    if (wrong != null) {
      setState(() => _error = wrong);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await setNewPassword(await _web(widget.store), widget.code, password);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e is! ApiException
            ? 'Could not change your password. Try again in a moment.'
            : e.status == 400
                ? '${e.message} $_askAgain'
                : e.message;
      });
      return;
    }
    if (!mounted) return;
    _finish(context, widget.store.signedIn ? 'Password changed.' : 'Password changed. Sign in with your new password.');
  }

  Widget _box(TextEditingController controller, String label, {String? helper, bool last = false}) => TextField(
        controller: controller,
        obscureText: _hidden,
        autocorrect: false,
        enableSuggestions: false,
        autofillHints: const [AutofillHints.newPassword],
        textInputAction: last ? TextInputAction.done : TextInputAction.next,
        onSubmitted: last ? (_) => _save() : null,
        decoration: InputDecoration(
          labelText: label,
          helperText: helper,
          suffixIcon: IconButton(
            tooltip: _hidden ? 'Show password' : 'Hide password',
            color: context.colors.muted,
            onPressed: () => setState(() => _hidden = !_hidden),
            icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) => _PasswordPage(
        line: 'Choose a new password.',
        children: [
          if (_ready) ...[
            TextField(controller: _email, readOnly: true, decoration: const InputDecoration(labelText: 'Email')),
            const SizedBox(height: 12),
            _box(_password, 'New password', helper: 'At least 8 characters'),
            const SizedBox(height: 12),
            _box(_confirm, 'Confirm new password', last: true),
          ],
          FormError(_error),
          const SizedBox(height: 24),
          if (_ready)
            FilledButton(onPressed: _busy ? null : _save, child: Text(_busy ? 'Please wait…' : _title))
          else if (_busy)
            const Center(child: CircularProgressIndicator(semanticsLabel: 'Please wait'))
          else
            OutlinedButton(onPressed: _check, child: const Text('Try again')),
        ],
      );
}

/// Back arrow, title and a line under it, as on the other account screens.
class _PasswordPage extends StatelessWidget {
  const _PasswordPage({required this.line, required this.children});

  final String line;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Theme(
        data: accountTheme(Theme.of(context).brightness),
        child: Builder(
          builder: (context) => Scaffold(
            backgroundColor: context.colors.bg,
            body: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.all(8),
                      child: IconButton(tooltip: 'Back', onPressed: () => Navigator.pop(context), icon: const Icon(Icons.arrow_back_rounded)),
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                      child: AutofillGroup(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(_title, style: Theme.of(context).textTheme.headlineMedium),
                            const SizedBox(height: 6),
                            Text(line, style: TextStyle(color: context.colors.muted, height: 1.35)),
                            const SizedBox(height: 20),
                            ...children,
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}
