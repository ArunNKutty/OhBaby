import 'dart:async';
import 'dart:convert';

import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/main.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'helpers.dart';
import 'package:baby_feed_tracker/screens/main_shell.dart';
import 'package:baby_feed_tracker/screens/onboarding_flow.dart';
import 'package:baby_feed_tracker/screens/splash_screen.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

ApiClient firebaseOff() => ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((_) async => http.Response(
            jsonEncode({'configured': false, 'missing': ['FIREBASE_API_KEY'], 'setup': []}),
            200,
          )),
    );

void main() {
  testWidgets('launch goes straight to login when signed out', (tester) async {
    final store = FeedingStore();
    await store.load();
    store.api = firebaseOff();

    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    // Only the fade: no wait on top of loading.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
    expect(find.byType(SplashScreen), findsNothing);
    expect(find.byType(OnboardingFlow), findsOneWidget);
    expect(find.byType(MainShell), findsNothing);
    expect(find.text('Get started'), findsOneWidget);
  });

  testWidgets('splash goes to the log when a session is saved', (tester) async {
    final store = await newStore();
    store.api = firebaseOff();
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    expect(find.byType(MainShell), findsOneWidget);
    expect(find.byType(OnboardingFlow), findsNothing);
  });

  for (final (form, title, button) in [
    ('login', 'Welcome back', 'Sign in'),
    ('signup', 'Create your account', 'Create account'),
  ]) {
    for (final online in [true, false]) {
      testWidgets('back from Google to $form skips the splash and welcome, ${online ? 'online' : 'offline'}', (tester) async {
        phoneSize(tester);
        final store = FeedingStore();
        await store.load();
        final answer = Completer<http.Response>();
        store.api = ApiClient(base: 'http://api.test', httpClient: MockClient((_) => answer.future));
        saveGoogleReturn(form);

        await tester.pumpWidget(BabyFeedTrackerApp(store: store));
        expect(find.text('Every feed, day and night.'), findsNothing);
        await tester.pump(Duration.zero);
        await tester.pump(const Duration(seconds: 1)); // The spinner never settles.
        expect(find.text(title), findsOneWidget);
        expect(find.text('Please wait…'), findsOneWidget);

        answer.complete(online
            ? http.Response(jsonEncode({'configured': true, 'web': {}}), 200)
            : http.Response('down', 503));
        await tester.pumpAndSettle();
        expect(find.text(button), findsOneWidget);
        expect(find.textContaining('did not finish'), online ? findsNothing : findsOneWidget);
        expect(takeGoogleReturn(), isNull, reason: 'the next launch shows its splash');
      });
    }
  }

  testWidgets('back from Google while signed in, setup waits for the sign-in to finish', (tester) async {
    phoneSize(tester);
    final store = FeedingStore();
    await store.load();
    await store.rememberSession(accessToken: 'a', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com');
    final answer = Completer<http.Response>();
    store.api = ApiClient(base: 'http://api.test', httpClient: MockClient((_) => answer.future));
    saveGoogleReturn('login');

    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pump(Duration.zero);
    await tester.pump(const Duration(seconds: 1)); // The spinner never settles.
    expect(find.text('Please wait…'), findsOneWidget);

    answer.complete(http.Response(jsonEncode({'configured': true, 'web': {}}), 200));
    await tester.pumpAndSettle();
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('leaving for Google notes the form, also after the first try was offline', (tester) async {
    phoneSize(tester);
    stubDisplayMode = 'standalone';
    addTearDown(() => stubDisplayMode = 'browser');
    addTearDown(() => saveGoogleReturn(null));
    final store = FeedingStore();
    await store.load();
    var online = false;
    store.api = ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((_) async => online
          ? http.Response(jsonEncode({'configured': true, 'web': {}}), 200)
          : http.Response('down', 503)),
    );
    saveGoogleReturn('login');
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pump(Duration.zero);
    await tester.pumpAndSettle();
    expect(find.textContaining('did not finish'), findsOneWidget);
    expect(readTabValue('googleReturn'), isNull);

    online = true;
    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();
    expect(readTabValue('googleReturn'), 'login');
  });

  for (final (answers, opens) in [(true, 'the log'), (false, 'setup')]) {
    testWidgets('signed in with no baby here, and a launch sync that ${answers ? 'finds one' : 'hangs'}, opens $opens', (tester) async {
      final saved = MemoryFeedingRepository();
      await FeedingStore(repository: saved).rememberSession(accessToken: 'a', refreshToken: 'r', userId: 'user-1', email: 'parent@example.com');
      final store = FeedingStore(storageReady: false);
      var syncs = 0;
      store.performSync = () async {
        syncs++;
        store.setSyncing(true);
        await Future<void>.delayed(const Duration(seconds: 1));
        if (answers) await store.adoptBaby('baby-1', 'Bea', birthDate: '2026-09-01');
        await Future<void>.delayed(const Duration(seconds: 60));
        store.setSyncing(false);
      };
      await tester.pumpWidget(BabyFeedTrackerApp(store: store));
      unawaited(store.attachPersistentStorage(() async => saved));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 900));
      expect(find.byType(SplashScreen), findsOneWidget);
      // Opens as soon as the baby is there, or after 3 seconds.
      for (var i = 0; i < (answers ? 6 : 26); i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(MainShell), answers ? findsOneWidget : findsNothing);
      expect(find.byType(OnboardingFlow), answers ? findsNothing : findsOneWidget);
      expect(syncs, 1);
      await tester.pump(const Duration(seconds: 61));
    });
  }

  testWidgets('splash waits for on-device storage before choosing', (tester) async {
    final store = FeedingStore(storageReady: false);
    await store.load();

    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pump(const Duration(seconds: 5));
    expect(find.byType(SplashScreen), findsOneWidget);

    store.api = firebaseOff();
    store.storageReady = true;
    store.setSyncResult();
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingFlow), findsOneWidget);
  });

  test('signing in on a new device loads the account’s existing baby', () async {
    final store = FeedingStore();
    await store.load();
    await store.rememberSession(
      accessToken: 'a',
      refreshToken: 'r',
      userId: 'user-1',
      email: 'parent@example.com',
    );
    const existing = '11111111-1111-4111-8111-111111111111';
    final requests = <String>[];
    store.api = ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((req) async {
        requests.add('${req.method} ${req.url.path}');
        if (req.url.path == '/v1/babies' && req.method == 'GET') {
          return http.Response(
            jsonEncode({
              'babies': [
                {'id': existing, 'name': 'Bea', 'role': 'owner', 'birth_date': '2026-09-01'},
              ],
            }),
            200,
          );
        }
        if (req.url.path == '/v1/babies/$existing/entries') {
          return http.Response(jsonEncode({'entries': [], 'sync_token': '7'}), 200);
        }
        if (req.url.path == '/v1/babies/$existing/appointments') {
          return http.Response(jsonEncode({'appointments': [], 'sync_token': 7}), 200);
        }
        if (req.url.path == '/v1/babies/$existing/photo') {
          return http.Response(jsonEncode({'photo': null, 'version': 0}), 200);
        }
        return http.Response('unexpected', 500);
      }),
    );

    await SyncService(store).syncNow();

    expect(store.syncError, isNull);
    expect(store.babyId, existing);
    expect(store.babyName, 'Bea');
    expect(store.birthDate, DateTime(2026, 9, 1));
    expect(requests, isNot(contains('POST /v1/babies')));
    expect(requests, contains('GET /v1/babies/$existing/entries'));
  });
}
