import 'dart:convert';

import '../data/feeding_store.dart';

typedef InviteDraft = ({String name, String relationship, bool canEdit});

/// Only non-credential state needed to resume a full-page Google redirect.
class SessionRecovery {
  SessionRecovery(FeedingStore store, {this.draft})
      : user = store.userId,
        baby = store.babyId;

  final String? user;
  final String baby;
  final InviteDraft? draft;

  bool matches(FeedingStore store) =>
      store.signedIn && user != null && user!.isNotEmpty && store.userId == user && store.babyId == baby;

  String encode() => jsonEncode({
        'user': user,
        'baby': baby,
        if (draft case final invite?)
          'invite': {'name': invite.name, 'relationship': invite.relationship, 'can_edit': invite.canEdit},
      });

  static SessionRecovery? restore(FeedingStore store, String? raw) {
    if (raw == null) return null;
    try {
      final data = jsonDecode(raw);
      if (data is! Map || data['user'] != store.userId || data['baby'] != store.babyId || !store.signedIn) return null;
      if (data['invite'] case {'name': String name, 'relationship': String role, 'can_edit': bool edit}) {
        return SessionRecovery(store, draft: (name: name, relationship: role, canEdit: edit));
      }
      return SessionRecovery(store);
    } on FormatException {
      return null;
    }
  }
}
