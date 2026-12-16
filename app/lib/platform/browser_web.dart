import 'package:web/web.dart' as web;

String? _pendingInvite;

void saveRecovery(String value) => web.window.sessionStorage.setItem('signInRecovery', value);

String? takeRecovery() {
  try {
    final value = web.window.sessionStorage.getItem('signInRecovery');
    web.window.sessionStorage.removeItem('signInRecovery');
    return value;
  } catch (_) {
    return null;
  }
}

// Capture before Flutter takes over hash routing. Session storage carries the
// invitation across a Google redirect. Some browsers block storage entirely.
void captureInvite() {
  if (Uri.base.fragment.startsWith('/j/')) {
    _pendingInvite = Uri.base.fragment;
    replaceBrowserUrl('/');
    try {
      web.window.sessionStorage.setItem('familyInvite', _pendingInvite!);
    } catch (_) {
      // A popup login still works with the in-memory value.
    }
  }
}

String? takeInvite() {
  var link = _pendingInvite;
  _pendingInvite = null;
  try {
    link ??= web.window.sessionStorage.getItem('familyInvite');
    web.window.sessionStorage.removeItem('familyInvite');
  } catch (_) {
    // No session storage.
  }
  return link;
}

void redirectBrowser(String url) {
  web.window.location.href = url;
}

void replaceBrowserUrl(String url) {
  web.window.history.replaceState(null, '', url);
}

String displayMode() {
  if (web.window.matchMedia('(display-mode: standalone)').matches) {
    return 'standalone';
  }
  return 'browser';
}

void hideBootSplash() {
  final el = web.document.getElementById('boot');
  el?.classList.add('hidden');
}
