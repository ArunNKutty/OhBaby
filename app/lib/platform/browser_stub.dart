String? _recovery;

void saveRecovery(String value) => _recovery = value;

String? takeRecovery() {
  final value = _recovery;
  _recovery = null;
  return value;
}

Stream<Uri> get hashChanges => const Stream.empty();

final _tab = <String, String>{};

String? readTabValue(String key) => _tab[key];

void writeTabValue(String key, String? value) {
  if (value == null) {
    _tab.remove(key);
  } else {
    _tab[key] = value;
  }
}

/// Where the last redirect went, for tests.
String? stubRedirect;

void redirectBrowser(String url) => stubRedirect = url;

void replaceBrowserUrl(String url) {}

/// Tests set this to 'standalone' to act as the home-screen app.
String stubDisplayMode = 'browser';

String displayMode() => stubDisplayMode;

void hideBootSplash() {}

Future<void> deleteBrowserDatabase(String name) async {}
