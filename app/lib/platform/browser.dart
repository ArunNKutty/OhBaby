import 'dart:async';

import '../models/family.dart';
import 'browser_stub.dart' if (dart.library.html) 'browser_web.dart';

export 'browser_stub.dart' if (dart.library.html) 'browser_web.dart';

String? _pendingInvite;
String? get pendingInvite => _pendingInvite;

// A legacy /#/j/ link changes only the hash in an already-running tab.
final _arrivals = StreamController<void>.broadcast();
Stream<void> get inviteArrivals => _arrivals.stream;

void handleHashChange(Uri url) {
  if (!url.fragment.startsWith('/j/')) return;
  captureInvite(url);
  _arrivals.add(null);
}

// Run before Flutter takes over routing. A Google redirect returns to '/'
// without the fragment, so restore the pending invite from this tab.
void captureInvite([Uri? url]) {
  final invite = inviteFromUrl(url ?? Uri.base);
  if (invite == null) {
    _pendingInvite = readTabValue('familyInvite');
  } else {
    replaceBrowserUrl('/');
    saveInvite(invite);
  }
}

void saveInvite(String? invite) {
  writeTabValue('familyInvite', invite);
  _pendingInvite = invite;
}

String? takeInvite() {
  final invite = pendingInvite;
  saveInvite(null);
  return invite;
}

/// Set by the website's "Sign up to hear first" link, until the server has it.
/// Kept for this tab, so it survives Google's page and the verification email.
bool get interestPending => readTabValue('interest') != null;

void captureInterest([Uri? url]) {
  if ((url ?? Uri.base).queryParameters['interest'] != 'button') return;
  replaceBrowserUrl('/');
  writeTabValue('interest', 'button');
}

final _interestSaved = StreamController<void>.broadcast();
Stream<void> get interestSaved => _interestSaved.stream;

void finishInterest() {
  writeTabValue('interest', null);
  _interestSaved.add(null);
}

/// Which form left for Google's page, 'login' or 'signup', so the app returns
/// to it instead of the splash. web/index.html reads the same key.
void saveGoogleReturn(String? form) => writeTabValue('googleReturn', form);

String? takeGoogleReturn() {
  final form = readTabValue('googleReturn');
  saveGoogleReturn(null);
  return form;
}

/// What a link in one of Firebase's emails asks for: 'resetPassword' or
/// 'verifyEmail', and its one-time code.
typedef EmailAction = ({String mode, String code});

EmailAction? _emailAction;

/// The code lets whoever holds it change the password, so it stays in memory
/// only and leaves the address bar at once.
void captureEmailAction([Uri? url]) {
  final link = url ?? Uri.base;
  final mode = link.queryParameters['mode'], code = link.queryParameters['oobCode'];
  if (mode == null || code == null || code.isEmpty) return;
  // The console has one address for every kind of email, so anything else, such
  // as undoing an email change, goes on to Firebase's own page.
  if (mode != 'resetPassword' && mode != 'verifyEmail') return redirectBrowser('/__/auth/action?${link.query}');
  replaceBrowserUrl('/');
  _emailAction = (mode: mode, code: code);
}

EmailAction? takeEmailAction() {
  final action = _emailAction;
  _emailAction = null;
  return action;
}
