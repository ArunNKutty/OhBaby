import '../models/family.dart';
import 'browser_stub.dart' if (dart.library.html) 'browser_web.dart';

export 'browser_stub.dart' if (dart.library.html) 'browser_web.dart' hide readInvite, writeInvite;

String? _pendingInvite;
String? get pendingInvite => _pendingInvite;

// Run before Flutter takes over routing. A Google redirect returns to '/'
// without the fragment, so restore the pending invite from this tab.
void captureInvite([Uri? url]) {
  final invite = inviteFromUrl(url ?? Uri.base);
  if (invite == null) {
    _pendingInvite = readInvite();
  } else {
    saveInvite(invite);
    replaceBrowserUrl('/');
  }
}

void saveInvite(String? invite) {
  _pendingInvite = invite;
  writeInvite(invite);
}

String? takeInvite() {
  final invite = _pendingInvite;
  saveInvite(null);
  return invite;
}
