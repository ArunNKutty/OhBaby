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

Stream<Uri> get hashChanges => const web.EventStreamProvider<web.HashChangeEvent>('hashchange')
    .forTarget(web.window)
    .map((event) => Uri.parse(event.newURL));

String? readTabValue(String key) {
  try {
    return web.window.sessionStorage.getItem(key);
  } catch (_) {
    return null;
  }
}

void writeTabValue(String key, String? value) {
  try {
    if (value == null) {
      web.window.sessionStorage.removeItem(key);
    } else {
      web.window.sessionStorage.setItem(key, value);
    }
  } catch (_) {
    // Storage can be disabled. The current page can still run in memory.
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

/// Removes a database the browser keeps for this site, without waiting.
Future<void> deleteBrowserDatabase(String name) async {
  try {
    web.window.indexedDB.deleteDatabase(name);
  } catch (_) {}
}
