String? _recovery;

void saveRecovery(String value) => _recovery = value;

String? takeRecovery() {
  final value = _recovery;
  _recovery = null;
  return value;
}

void captureInvite() {}

String? takeInvite() => null;

void redirectBrowser(String url) {}

void replaceBrowserUrl(String url) {}

String displayMode() => 'browser';

void hideBootSplash() {}
