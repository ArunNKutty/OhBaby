// Run with flutter test --platform chrome test/invite_navigation_browser.dart
import 'package:baby_feed_tracker/models/family.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

void main() {
  // The running-shell widget test covers confirmation and cancellation.
  test('same-tab navigation delivers each invite once and clears the URL', () async {
    final window = web.window;
    final original = window.location.href;
    addTearDown(() => window.history.replaceState(null, '', original));
    final subscription = hashChanges.listen(handleHashChange);
    addTearDown(subscription.cancel);
    final received = <String?>[];
    final arrivals = inviteArrivals.listen((_) => received.add(takeInvite()));
    addTearDown(arrivals.cancel);
    final link = FamilyInvite.fromJson({
      'id': 'invite', 'name': 'Sam', 'relationship': 'Partner', 'can_edit': true,
      'code': 'AbC-0123456789_xyzABCD', 'created_at': '2026-12-16T12:00:00Z',
    }).link;
    // Set the starting path without unloading the browser test runner, then
    // follow the real href and wait for the browser's own hashchange event.
    for (final href in [link, link.replaceFirst('/join#', '/#')]) {
      window.history.replaceState(null, '', Uri.parse(href).path);
      final arrived = inviteArrivals.first.timeout(const Duration(seconds: 5));
      window.location.href = href;
      await arrived;
      expect(window.location.hash, isEmpty);
      expect(received, ['/j/AbC-0123456789_xyzABCD']);
      received.clear();
    }
  });
}
