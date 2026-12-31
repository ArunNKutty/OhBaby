import 'package:flutter/material.dart';

import '../auth/session_recovery.dart';
import '../data/feeding_store.dart';
import '../models/family.dart';
import '../platform/browser.dart';
import '../sync/api_client.dart';
import '../widgets/common.dart';
import '../sync/sync_service.dart';
import '../widgets/relationship_picker.dart';
import 'login_screen.dart';

/// Why the server will never accept this invite, or null when trying again may work.
String? inviteRefusal(ApiException e) => switch (e.status) {
      409 => 'You already have a family. To join another, its owner removes you, or you remove your members.',
      400 || 404 => 'This invite is invalid, expired or already used. Ask for a new link.',
      _ => null,
    };

/// Joins the family an invite link or code belongs to. This phone then shows
/// that baby, the same log as everyone else in the family.
Future<void> joinFamily(BuildContext context, FeedingStore store, String input) async {
  try {
    final code = inviteCode(input);
    if (code == null) throw ApiException('Invalid link', status: 400);
    final known = store.membershipRelationship;
    final relationship = await askRelationship(context, initial: known.isEmpty ? null : known);
    if (relationship == null || !context.mounted) return;
    final sync = SyncService(store);
    bool shown;
    try {
      shown = await whileBusy(context, () => sync.acceptInvite(code, relationship: relationship));
    } on ApiException catch (e) {
      if (e.status != 401 || !context.mounted) rethrow;
      // A standalone sign-in redirects away from this page.
      saveInvite(code);
      try {
        if (!await recoverSession(context, store, SessionRecovery(store)) || !context.mounted) return;
      } finally {
        takeInvite();
      }
      if (!context.mounted) return;
      shown = await whileBusy(context, () => sync.acceptInvite(code, relationship: relationship));
    }
    if (!context.mounted) return;
    final message = shown
        ? 'You joined ${store.babyName}’s family. Everyone sees the same log.'
        : 'You joined. The family’s log appears as soon as you are online.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  } on ApiException catch (e) {
    if (!context.mounted) return;
    final message = inviteRefusal(e) ?? 'Could not join. Check your connection and open the link again.';
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }
}
