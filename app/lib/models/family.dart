import 'package:flutter/foundation.dart';

const relationships = ['Partner', 'Grandparent', 'Nanny', 'Aunt or uncle', 'Family friend', 'Other'];
const permissions = {true: 'Can add and edit', false: 'View only'};

class FamilyInvite {
  FamilyInvite.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        code = json['code'] as String?,
        name = json['name'] as String,
        relationship = json['relationship'] as String,
        canEdit = json['can_edit'] as bool,
        created = DateTime.parse(json['created_at'] as String).toLocal();

  final String id;
  final String? code;
  final String name;
  final String relationship;
  final bool canEdit;
  final DateTime created;

  // A distinct path loads the join flow even from an already open app.
  // Keep the bearer code in the fragment, out of HTTP logs and referrers.
  String get link {
    final origin = kIsWeb ? Uri.base.origin : const String.fromEnvironment('APP_ORIGIN', defaultValue: 'https://ohbabybaby.app');
    return '$origin/join#/j/$code';
  }

  String message(String owner, String baby) =>
      '$owner invited you to help track $baby in Oh baby baby! (${permissions[canEdit]!.toLowerCase()}).\n\n'
      'Sign in and tap Join to open the same log: $link\n\nIf asked for an invite code: $code';
}

// A messaging app may drop the fragment. Still offer to enter the code
// instead of silently opening the recipient's personal log.
String? inviteFromUrl(Uri url) {
  if (url.fragment.startsWith('/j/')) return url.fragment;
  return url.path == '/join' || url.path == '/join/' ? '' : null;
}

String? inviteCode(String input) {
  final value = input.trim();
  final uri = Uri.tryParse(value);
  final path = uri != null && uri.hasAuthority ? (uri.hasFragment ? uri.fragment : uri.path) : value;
  return RegExp(r'^(?:/j/)?([A-Za-z0-9_-]{22})$').firstMatch(path)?.group(1);
}

class SharedLog {
  SharedLog.fromJson(Map<String, dynamic> json)
      : id = json['id'] as String,
        name = json['name'] as String,
        canEdit = json['can_edit'] as bool;

  final String id;
  final String name;
  final bool canEdit;
}

typedef Family = ({List<FamilyInvite> invites, List<SharedLog> shared});
