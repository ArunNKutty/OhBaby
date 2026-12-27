import 'dart:convert';

import 'package:baby_feed_tracker/auth/session_recovery.dart';
import 'package:baby_feed_tracker/auth/sign_in_flow.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/screens/login_screen.dart';
import 'package:baby_feed_tracker/screens/main_shell.dart';
import 'package:baby_feed_tracker/screens/profile_screen.dart';
import 'package:baby_feed_tracker/sheets/invite_sheet.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

const draft = (name: 'Arun', relationship: 'Partner', canEdit: false);

class RecoveryServer {
  RecoveryServer(this.baby);
  final String baby;
  final uploads = <http.Request>[];
  final posts = <http.Request>[];
  int refreshes = 0;
  int refreshStatus = 401;
  String account = 'user-1';
  bool rejectRetry = false;

  Future<http.Response> respond(http.Request request) async {
    http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
    switch (request.url.path) {
      case '/v1/me':
        return ok({'id': account, 'email': 'parent@example.com', 'display_name': 'Parent'});
      case '/v1/auth/firebase/status':
        return ok({'configured': true, 'web': {}});
      case '/v1/auth/firebase/exchange':
        return ok({
          'access_token': 'renewed',
          'refresh_token': 'next',
          'user': {'id': account, 'email': 'parent@example.com'},
        });
      case '/v1/auth/refresh':
        refreshes++;
        return http.Response('{}', refreshStatus);
    }
    if (request.headers['Authorization'] == 'Bearer renewed') {
      final path = request.url.path;
      if (path == '/v1/babies') {
        return ok({'babies': [{'id': baby, 'name': 'My baby'}]});
      }
      if (request.method == 'PUT' && path.startsWith('/v1/babies/$baby/entries/')) {
        uploads.add(request);
        return ok({});
      }
      if (path.endsWith('/entries')) return ok({'entries': [], 'sync_token': 1});
      if (path.endsWith('/appointments')) return ok({'appointments': [], 'sync_token': 1});
      if (path.endsWith('/photo')) return ok({'photo': null, 'version': 0});
    }
    if (request.method == 'POST' && request.url.path.endsWith('/invites')) {
      posts.add(request);
      if (!rejectRetry && request.headers['Authorization'] == 'Bearer renewed') {
        return ok({
          ...jsonDecode(request.body) as Map<String, dynamic>,
          'id': 'invite',
          'code': 'AbC-0123456789_xyzABCD',
          'created_at': '2026-12-16T12:00:00Z',
        });
      }
    }
    return http.Response('{}', 401);
  }
}

Future<void> openForm(WidgetTester tester, FeedingStore store) async {
  phoneSize(tester);
  await tester.pumpWidget(MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(body: Builder(builder: (context) {
      return TextButton(onPressed: () => showInviteSheet(context, store), child: const Text('Open'));
    })),
  ));
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), draft.name);
  await tester.tap(find.text(draft.relationship));
  await tester.tap(find.text('View only'));
  await tester.tap(find.text('Create invite link'));
  await tester.pumpAndSettle();
}

// Stand in for Google's UI, using the actual exchange and account checks.
Future<void> finishGoogle(WidgetTester tester) async {
  final login = find.byType(LoginScreen);
  final screen = tester.widget<LoginScreen>(login);
  await startSession(screen.store, 'google', recovery: screen.recovery);
  Navigator.pop(tester.element(login), true);
  await tester.pumpAndSettle();
}

void main() {
  late FeedingStore store;
  late RecoveryServer server;
  setUp(() async {
    store = await newStore();
    server = RecoveryServer(store.babyId);
    await store.upsert(entry(EntryType.bottle, testNow, ml: 100));
    store.api = ApiClient(httpClient: MockClient(server.respond));
  });

  testWidgets('401 then rejected refresh: same account resumes sync and retries the exact invite once', (tester) async {
    store.performSync = SyncService(store).syncNow;
    await openForm(tester, store);
    expect(store.needsSignIn, isTrue);
    expect(find.text('Sign in again'), findsOneWidget);
    expect(find.textContaining('parent@example.com'), findsOneWidget);
    expect(server.refreshes, 1);
    expect(store.outbox, hasLength(1));
    expect(server.uploads, isEmpty);
    await finishGoogle(tester);
    expect(store.needsSignIn, isFalse);
    expect(store.syncError, isNull);
    expect(store.outbox, isEmpty);
    expect(store.entries.single.amountMl, 100);
    expect(jsonDecode(server.uploads.single.body)['amount_ml'], 100);
    expect(server.posts, hasLength(2));
    expect(server.posts.last.body, server.posts.first.body);
    expect(server.posts.last.url, server.posts.first.url);
    expect(find.text('Send Arun the invite'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
  });

  testWidgets('cancelling keeps the draft and queued edits, without retrying', (tester) async {
    await openForm(tester, store);
    await tester.tap(find.text('Not now'));
    await tester.pumpAndSettle();
    expect(find.text('Arun'), findsOneWidget);
    expect(find.textContaining('Sign in again to create'), findsOneWidget);
    expect(store.entries.single.amountMl, 100);
    expect(store.outbox, hasLength(1));
    expect(server.posts, hasLength(1));
    await SyncService(store).syncNow();
    expect(server.refreshes, 1);
  });

  test('wrong Google account cannot replace credentials or sync existing entries', () async {
    store.requireSignIn();
    final recovery = SessionRecovery(store, draft: draft);
    server.account = 'different-user';
    var synced = false;
    store.performSync = () async {
      synced = true;
    };
    await expectLater(startSession(store, 'google', recovery: recovery), throwsA(isA<ApiException>()));
    expect(synced, isFalse);
    expect(store.accessToken, 'access');
    expect(store.refreshToken, 'refresh');
    expect(store.userId, 'user-1');
    expect(store.needsSignIn, isTrue);
    expect(store.outbox, hasLength(1));
    expect(store.entries.single.amountMl, 100);
    expect(server.posts, isEmpty);
  });

  testWidgets('home-screen redirect restores draft once and never posts before sign-in succeeds', (tester) async {
    phoneSize(tester);
    saveRecovery(SessionRecovery(store, draft: draft).encode());
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    expect(takeRecovery(), isNull);
    expect(server.posts, isEmpty);
    expect(tester.widget<LoginScreen>(find.byType(LoginScreen)).returning, isTrue);
    await finishGoogle(tester);
    expect(find.text('Send Arun the invite'), findsOneWidget);
    expect(jsonDecode(server.posts.single.body), {'name': 'Arun', 'relationship': 'Partner', 'can_edit': false});
  });

  testWidgets('signing in again from the home screen skips the splash on return', (tester) async {
    phoneSize(tester);
    stubDisplayMode = 'standalone';
    addTearDown(() => stubDisplayMode = 'browser');
    addTearDown(() => saveGoogleReturn(null));
    addTearDown(takeRecovery);
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: LoginScreen(store: store, recovery: SessionRecovery(store)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue with Google'));
    await tester.pumpAndSettle();
    expect(readTabValue('googleReturn'), 'login');
  });

  test('redirect does not follow a different baby or a signed-out account', () async {
    final raw = SessionRecovery(store, draft: draft).encode();
    await store.adoptBaby('different', 'Second baby');
    expect(SessionRecovery.restore(store, raw), isNull);
    await store.signOutLocal();
    expect(SessionRecovery.restore(store, raw), isNull);
  });

  testWidgets('renewal service failure does not prompt for login or replay an invite', (tester) async {
    server.refreshStatus = 503;
    await openForm(tester, store);
    expect(store.needsSignIn, isFalse);
    expect(find.byType(LoginScreen), findsNothing);
    expect(server.posts, hasLength(1));
  });

  testWidgets('a second rejection does not loop back to Google', (tester) async {
    server.rejectRetry = true;
    await openForm(tester, store);
    await finishGoogle(tester);
    expect(server.posts, hasLength(2));
    expect(find.byType(LoginScreen), findsNothing);
    expect(find.textContaining('Sign in again to create'), findsOneWidget);
  });

  testWidgets('background sync rejection offers account recovery without logout', (tester) async {
    phoneSize(tester);
    await SyncService(store).syncNow();
    expect(store.needsSignIn, isTrue);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: ProfileScreen(store: store))));
    await tester.scrollUntilVisible(find.text('Sign in again'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('Log out'), findsNothing);
    expect(find.text('Session expired'), findsOneWidget);
    await tester.tap(find.text('Sign in again'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(store.outbox, hasLength(1));
  });
}
