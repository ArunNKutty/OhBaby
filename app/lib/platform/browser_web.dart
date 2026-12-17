import 'package:web/web.dart' as web;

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

String? readInvite() {
  try {
    return web.window.sessionStorage.getItem('familyInvite');
  } catch (_) {
    return null;
  }
}

void writeInvite(String? invite) {
  try {
    if (invite == null) {
      web.window.sessionStorage.removeItem('familyInvite');
    } else {
      web.window.sessionStorage.setItem('familyInvite', invite);
    }
  } catch (_) {
    // Popup sign-in can still use the in-memory invite.
  }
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
