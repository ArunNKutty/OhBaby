import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme.dart';

/// The server counts bytes, so a name in Tamil runs out sooner than one in English.
TextInputFormatter maxBytes(int max) =>
    TextInputFormatter.withFunction((before, after) => utf8.encode(after.text).length > max ? before : after);

const weakAccountMessage = 'Enter a valid email and a password of at least 8 characters.';

/// Email and password, with a name first when creating an account.
class AccountFields extends StatefulWidget {
  const AccountFields({
    super.key,
    this.name,
    required this.email,
    required this.password,
    required this.error,
    required this.onSubmit,
    this.onForgot,
  });

  /// Only when creating an account.
  final TextEditingController? name;
  final TextEditingController email;
  final TextEditingController password;
  final String? error;

  /// Null while busy.
  final VoidCallback? onSubmit;

  /// "Forgot password?", offered when signing in. Null while busy.
  final VoidCallback? onForgot;

  @override
  State<AccountFields> createState() => _AccountFieldsState();
}

class _AccountFieldsState extends State<AccountFields> {
  bool _hidden = true;

  @override
  Widget build(BuildContext context) {
    final creating = widget.name != null;
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (creating) ...[
            NameField(controller: widget.name!),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: widget.email,
            autocorrect: false,
            autofillHints: const [AutofillHints.email],
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: widget.password,
            obscureText: _hidden,
            autocorrect: false,
            enableSuggestions: false,
            autofillHints: [creating ? AutofillHints.newPassword : AutofillHints.password],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => widget.onSubmit?.call(),
            decoration: InputDecoration(
              labelText: 'Password',
              helperText: creating ? 'At least 8 characters' : null,
              suffixIcon: IconButton(
                tooltip: _hidden ? 'Show password' : 'Hide password',
                color: context.colors.muted,
                onPressed: () => setState(() => _hidden = !_hidden),
                icon: Icon(_hidden ? Icons.visibility_rounded : Icons.visibility_off_rounded),
              ),
            ),
          ),
          if (!creating) ...[
            const SizedBox(height: 12),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                style: TextButton.styleFrom(minimumSize: const Size(48, 48), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                onPressed: widget.onForgot,
                child: const Text('Forgot password?'),
              ),
            ),
          ],
          FormError(widget.error),
        ],
      ),
    );
  }
}

class NameField extends StatelessWidget {
  const NameField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) => TextField(
        controller: controller,
        autofillHints: const [AutofillHints.name],
        textCapitalization: TextCapitalization.words,
        textInputAction: TextInputAction.next,
        inputFormatters: [maxBytes(80)],
        decoration: const InputDecoration(labelText: 'Your name'),
      );
}

class FormError extends StatelessWidget {
  const FormError(this.message, {super.key});

  final String? message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        liveRegion: true,
        // The red is too dark to read on the dark theme.
        child: Text(message!, style: TextStyle(color: Theme.of(context).brightness == Brightness.dark ? c.ink : c.danger)),
      ),
    );
  }
}

/// An "or" line, then the Google button.
class GoogleOption extends StatelessWidget {
  const GoogleOption({super.key, required this.label, required this.onPressed});

  final String label;

  /// Null while busy.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: Divider()),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Text('or', style: TextStyle(color: c.muted)),
            ),
            const Expanded(child: Divider()),
          ],
        ),
        const SizedBox(height: 16),
        OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(52),
            side: BorderSide(color: c.divider, width: 1.5),
          ),
          onPressed: onPressed,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const ExcludeSemantics(
                child: Text('G', style: TextStyle(color: Color(0xFF4285F4), fontSize: 20, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 10),
              Flexible(child: Text(label)),
            ],
          ),
        ),
      ],
    );
  }
}
