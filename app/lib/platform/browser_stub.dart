String? _recovery;

void saveRecovery(String value) => _recovery = value;

String? takeRecovery() {
  final value = _recovery;
  _recovery = null;
  return value;
}

String? _invite;

String? readInvite() => _invite;

void writeInvite(String? invite) => _invite = invite;

void redirectBrowser(String url) {}

void replaceBrowserUrl(String url) {}

String displayMode() => 'browser';

void hideBootSplash() {}
