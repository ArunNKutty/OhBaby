import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/feeding_store.dart';
import '../models/family.dart';
import '../screens/join_family.dart';
import '../sheets/invite_sheet.dart';
import '../sync/sync_service.dart';
import '../theme.dart';
import 'common.dart';

class FamilyCard extends StatefulWidget {
  const FamilyCard({super.key, required this.store});
  final FeedingStore store;

  @override
  State<FamilyCard> createState() => _FamilyCardState();
}

class _FamilyCardState extends State<FamilyCard> {
  FeedingStore get store => widget.store;
  late Future<List<FamilyInvite>> _family = SyncService(store).family();

  void _reload() {
    setState(() {
      _family = SyncService(store).family();
    });
  }

  Future<void> _invite([FamilyInvite? invite]) async {
    await showInviteSheet(context, store, invite: invite);
    if (mounted) _reload();
  }

  Future<void> _revoke(FamilyInvite invite) async {
    final action = invite.code == null ? 'Remove access' : 'Cancel invite';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('$action for ${invite.name}?'),
        content: const Text('The link will stop working and anyone who used it will lose access. '
            'To change permissions, send a new invite afterwards.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Keep')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    try {
      await SyncService(store).revokeInvite(invite.id);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Could not confirm removal. Check the family list and retry.')));
    }
    if (mounted) _reload();
  }

  Future<void> _join() async {
    final text = await askText(context, title: 'Join a family', initial: '', hint: 'Paste the invite link', done: 'Join', maxLength: 512);
    if (text == null || !mounted) return;
    await joinFamily(context, store, text);
    if (mounted) _reload();
  }

  @override
  Widget build(BuildContext context) {
    final owner = ownerName(store);
    // A member joined by invitation: the baby is the family's, so there is
    // nobody to invite and nothing to remove.
    final member = store.onTeam;
    return AppCard(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(member
            ? 'You are part of ${store.babyName}’s family. Everyone sees the same log.'
            : 'Track ${store.babyName} together. Invite a partner, grandparent or nanny to add and see entries.'),
        const SizedBox(height: 12),
        _person('$owner (you)', store.userEmail ?? '', member ? permissions[store.canEdit]! : 'Owner'),
        // The list holds invites only, so the owner is added here.
        if (member) _person('Parent', 'Started this family', 'Owner'),
        FutureBuilder<List<FamilyInvite>>(
          future: _family,
          builder: (context, snapshot) {
            if (store.needsSignIn) {
              return const Text('Sign in again under Account to load your family.');
            }
            if (snapshot.hasError) {
              return TextButton(onPressed: _reload, child: const Text('Could not load family. Retry'));
            }
            final family = snapshot.data;
            if (family == null) return const LinearProgressIndicator();
            return Column(children: [
              for (final invite in family)
                if (member)
                  _person(invite.name, '${invite.relationship} · ${permissions[invite.canEdit]}', 'Joined')
                else
                  _person(
                    invite.name,
                    '${invite.relationship} · ${permissions[invite.canEdit]}',
                    invite.code == null ? 'Joined' : 'Invited ${DateFormat('d MMM').format(invite.created)}',
                    onTap: invite.code == null ? () => _revoke(invite) : () => _invite(invite),
                    trailing: IconButton(
                      tooltip: invite.code == null ? 'Remove access' : 'Cancel invite',
                      icon: const Icon(Icons.person_remove_rounded, size: 20),
                      onPressed: () => _revoke(invite),
                    ),
                  ),
            ]);
          },
        ),
        if (!member) ...[
          const SizedBox(height: 12),
          FilledButton.icon(onPressed: _invite, icon: const Icon(Icons.person_add_alt_1_rounded), label: const Text('Invite someone')),
          TextButton(onPressed: _join, child: const Text('Got an invite? Join a family')),
        ],
      ]),
    );
  }

  Widget _person(String name, String detail, String badge, {VoidCallback? onTap, Widget? trailing}) {
    final c = context.colors;
    final text = Theme.of(context).textTheme;
    return Column(children: [
      const Divider(),
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(children: [
            CircleAvatar(backgroundColor: c.selected, foregroundColor: c.ink, child: Text(name.characters.firstOrNull?.toUpperCase() ?? '?')),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(name, style: text.titleSmall),
              Text(detail, style: text.bodySmall?.copyWith(color: c.muted)),
            ])),
            const SizedBox(width: 6),
            Container(
              constraints: const BoxConstraints(maxWidth: 98),
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 7),
              decoration: BoxDecoration(color: c.pill, borderRadius: BorderRadius.circular(6)),
              child: Text(badge, style: text.bodySmall),
            ),
            if (trailing != null) trailing else if (onTap != null) const Icon(Icons.chevron_right_rounded, size: 18),
          ]),
        ),
      ),
    ]);
  }
}
