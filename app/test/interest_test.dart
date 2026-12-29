import 'dart:convert';

import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/main.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

void main() {
  setUp(() => captureInterest(Uri.parse('https://app.test/?interest=button')));
  tearDown(() => writeTabValue('interest', null));

  test('only the website link counts', () {
    writeTabValue('interest', null);
    captureInterest(Uri.parse('https://app.test/'));
    captureInterest(Uri.parse('https://app.test/?interest=other'));
    expect(interestPending, isFalse);
  });

  testWidgets('a visitor from the website goes straight to sign-up', (tester) async {
    phoneSize(tester);
    final store = FeedingStore();
    await store.load();
    store.api = ApiClient(
      httpClient: MockClient((_) async => http.Response(jsonEncode({'configured': true, 'web': {}}), 200)),
    );
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    expect(find.text('Create your account'), findsOneWidget);
    expect(find.textContaining('verify your email'), findsOneWidget);
    expect(interestPending, isTrue);
  });

  testWidgets('interest is sent once signed in, retried after a failure, and confirmed', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var status = 500;
    var sent = 0;
    store.api = ApiClient(httpClient: MockClient((req) async {
      final path = req.url.path;
      if (path == '/v1/interest') {
        sent++;
        expect(req.headers['Authorization'], 'Bearer access');
        return http.Response('', status);
      }
      return http.Response(
        jsonEncode({
          'babies': [{'id': store.babyId, 'name': 'Bea', 'role': 'owner', 'birth_date': '2026-09-01'}],
          'entries': [], 'appointments': [], 'invites': [], 'sync_token': 1, 'photo': null, 'version': 0,
        }),
        200,
      );
    }));
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();

    final sync = SyncService(store);
    await tester.runAsync(sync.syncNow);
    expect((sent, interestPending, store.syncError), (1, true, null));

    status = 204;
    await tester.runAsync(sync.syncNow);
    await tester.runAsync(sync.syncNow);
    expect((sent, interestPending), (2, false));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.textContaining('on the list'), findsOneWidget);
  });
}
