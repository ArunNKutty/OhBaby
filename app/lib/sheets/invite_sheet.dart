import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../auth/session_recovery.dart';
import '../data/feeding_store.dart';
import '../models/family.dart';
import '../screens/login_screen.dart';
import '../sync/api_client.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

Uri whatsappInvite(String message) => Uri.https('wa.me', '/', {'text': message});
Uri emailInvite(String message) => Uri(
      scheme: 'mailto',
      query: 'subject=Oh%20baby%20baby%21%20invitation&body=${Uri.encodeComponent(message)}',
    );

String ownerName(FeedingStore store) {
  if (store.userDisplayName.isNotEmpty) return store.userDisplayName;
  final name = store.userEmail?.split('@').first ?? '';
  return name.isEmpty ? 'A parent' : name[0].toUpperCase() + name.substring(1);
}

Future<void> showInviteSheet(BuildContext context, FeedingStore store, {FamilyInvite? invite, InviteDraft? draft, bool retry = false}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => _InviteSheet(store, invite, draft, retry),
    );

class _InviteSheet extends StatefulWidget {
  const _InviteSheet(this.store, this.invite, this.draft, this.retry);
  final FeedingStore store;
  final FamilyInvite? invite;
  final InviteDraft? draft;
  final bool retry;

  @override
  State<_InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<_InviteSheet> {
  late FamilyInvite? _invite = widget.invite;
  late String _name = widget.draft?.name ?? '';
  late String? _relationship = widget.draft?.relationship;
  late bool _canEdit = widget.draft?.canEdit ?? true;
  bool _busy = false;
  String? _feedback;

  @override
  void initState() {
    super.initState();
    if (widget.retry) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _create(allowRecovery: false);
      });
    }
  }

  Future<void> _create({bool allowRecovery = true}) async {
    if (_busy) return;
    if (_name.isEmpty || _relationship == null) {
      setState(() => _feedback = 'Enter their name and choose who they are.');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _feedback = null;
    });
    final store = widget.store;
    final draft = (name: _name, relationship: _relationship!, canEdit: _canEdit);
    Future<FamilyInvite> send() => SyncService(store).invite(draft.name, draft.relationship, draft.canEdit);
    try {
      FamilyInvite invite;
      try {
        invite = await send();
      } on ApiException catch (e) {
        // Only an authentication rejection guarantees the server made no invite.
        if (e.status != 401 || !allowRecovery || !mounted) rethrow;
        final restored = await recoverSession(context, store, SessionRecovery(store, draft: draft));
        if (!mounted || !restored) rethrow;
        invite = await send();
      }
      if (mounted) setState(() => _invite = invite);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _feedback = switch (e.status) {
          401 => 'Sign in again to create this invite. Your entries are still on this device.',
          404 => 'Only the owner of a synced profile can invite someone.',
          null => 'Could not reach the server. Check your connection.',
          _ => 'Could not create the invite. Check your family list before trying again.',
        };
      });
    } catch (_) {
      if (mounted) setState(() => _feedback = 'Could not confirm the invite. Check your family list before trying again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _copy(String link) async {
    try {
      await Clipboard.setData(ClipboardData(text: link));
      if (mounted) setState(() => _feedback = 'Link copied');
    } catch (_) {
      if (mounted) setState(() => _feedback = 'Select the link to copy it manually.');
    }
  }

  Future<void> _share(Uri uri) async {
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication, webOnlyWindowName: uri.scheme == 'mailto' ? '_self' : '_blank')) return;
    } catch (_) {
      // A phone may not have a handler for this action.
    }
    if (mounted) setState(() => _feedback = 'Could not open the app. Copy the link instead.');
  }

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final invite = _invite;
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(24, 0, 24, MediaQuery.viewInsetsOf(context).bottom + 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (invite == null) ...[
              Text('Invite someone', style: text.headlineMedium),
              const SizedBox(height: 6),
              Text('They’ll sign in with their own account to join ${widget.store.babyName}’s log.'),
              TextFormField(
                initialValue: widget.draft?.name,
                autofocus: !widget.retry,
                enabled: !_busy,
                textCapitalization: TextCapitalization.words,
                maxLength: 80,
                decoration: const InputDecoration(labelText: 'Their name', counterText: ''),
                onChanged: (value) => _name = value.trim(),
              ),
              const SizedBox(height: 20),
              Text('Who they are', style: text.titleMedium),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: [
                  for (final role in relationships)
                    ChoiceChip(
                      label: Text(role),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      side: BorderSide(color: context.colors.divider),
                      selected: role == _relationship,
                      onSelected: _busy ? null : (_) => setState(() => _relationship = role),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              Text('What they can do', style: text.titleMedium),
              const SizedBox(height: 10),
              Segmented<bool>(
                expand: true,
                options: permissions,
                selected: _canEdit,
                onChanged: (value) {
                  if (!_busy) setState(() => _canEdit = value);
                },
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _busy ? null : _create,
                icon: const Icon(Icons.link_rounded),
                label: Text(_busy ? 'Creating…' : 'Create invite link'),
              ),
            ] else ..._shareActions(invite),
            if (_feedback != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Semantics(liveRegion: true, child: Text(_feedback!, textAlign: TextAlign.center)),
              ),
          ],
        ),
      ),
    );
  }

  List<Widget> _shareActions(FamilyInvite invite) {
    final text = Theme.of(context).textTheme;
    final message = invite.message(ownerName(widget.store), widget.store.babyName);
    return [
      Text('Send ${invite.name} the invite', style: text.headlineMedium),
      const SizedBox(height: 6),
      Text('Anyone with the link can join as ${invite.relationship.toLowerCase()}, so send it only to ${invite.name}. '
          'Expires ${DateFormat('d MMM, HH:mm').format(invite.created.add(const Duration(days: 7)))}.'),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.only(left: 12),
        decoration: BoxDecoration(color: context.colors.pill, borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          const Icon(Icons.link_rounded),
          const SizedBox(width: 10),
          Expanded(child: SelectableText(invite.link, style: text.titleSmall)),
          IconButton(tooltip: 'Copy link', onPressed: () => _copy(invite.link), icon: const Icon(Icons.content_copy_rounded)),
        ]),
      ),
      const SizedBox(height: 16),
      SelectableText(message),
      const SizedBox(height: 20),
      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
        for (final (label, icon, uri) in [
          ('WhatsApp', Icons.chat_rounded, whatsappInvite(message)),
          ('Email', Icons.mail_rounded, emailInvite(message)),
        ])
          TextButton(
            onPressed: () => _share(uri),
            child: Column(children: [
              CircleAvatar(radius: 26, backgroundColor: context.colors.selected, child: Icon(icon, color: context.colors.ink)),
              const SizedBox(height: 8),
              Text(label, style: text.titleSmall),
            ]),
          ),
      ]),
    ];
  }
}
