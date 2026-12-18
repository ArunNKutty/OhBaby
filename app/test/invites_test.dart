import 'dart:async';
import 'dart:convert';

import 'package:baby_feed_tracker/auth/session_recovery.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/models/family.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/screens/login_screen.dart';
import 'package:baby_feed_tracker/models/live_timer.dart';
import 'package:baby_feed_tracker/screens/main_shell.dart';
import 'package:baby_feed_tracker/screens/shared_log_screen.dart';
import 'package:baby_feed_tracker/screens/profile_screen.dart';
import 'package:baby_feed_tracker/sheets/invite_sheet.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:baby_feed_tracker/widgets/family_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

const code = 'AbC-0123456789_xyzABCD';
const invite = {
  'id': 'invite-1',
  'name': 'Nisha',
  'relationship': 'Nanny',
  'can_edit': false,
  'created_at': '2026-12-16T12:00:00Z',
  'code': code,
};

http.Response json(Object data) => http.Response(jsonEncode(data), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  tearDown(() {
    saveInvite(null);
    writeTabValue('sharedLog:user-1', null);
    writeTabValue('familyTimer:user-1:bea', null);
  });

  test('both share actions preserve the exact link and non-ASCII message', () {
    final item = FamilyInvite.fromJson(invite);
    final message = item.message('A+B', 'Zoë & Léa');
    expect(message, contains('view only'));
    expect(Uri.parse(item.link).path, '/join');
    expect(Uri.parse(item.link).query, isEmpty);
    expect(message, contains('invite code: $code'));
    expect(inviteCode(item.link), code);
    expect(inviteCode(Uri.parse(item.link).fragment), code);
    expect(inviteCode('bad link'), isNull);
    expect(whatsappInvite(message).host, 'wa.me');
    expect(whatsappInvite(message).queryParameters['text'], message);
    expect(emailInvite(message).scheme, 'mailto');
    expect(emailInvite(message).queryParameters['body'], message);
    expect(emailInvite(message).query, isNot(contains('+')));
  });

  testWidgets('invite survives Google redirect, opens the owner’s baby and restores it without mixing personal entries', (tester) async {
    phoneSize(tester);
    final repo = MemoryFeedingRepository();
    final store = FeedingStore(repository: repo);
    await store.load();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    final personal = store.babyId;
    const baby = {'id': 'owners-baby', 'name': 'Bea', 'can_edit': true};
    var claims = 0;
    var revoked = false;
    final api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/auth/firebase/status') return json({'configured': true, 'web': {}});
      expect(req.headers['Authorization'], 'Bearer partner');
      if (req.url.path == '/v1/invites/accept') {
        expect(jsonDecode(req.body), {'code': code});
        claims++;
        return json(baby);
      }
      if (req.url.path == '/v1/babies/$personal/invites') return json({'invites': [], 'shared': [if (!revoked) baby]});
      expect(req.url.path, '/v1/babies/owners-baby/entries');
      return json({'entries': [], 'sync_token': 1});
    }));
    store.api = api;
    captureInvite(Uri.parse(FamilyInvite.fromJson({...invite, 'can_edit': true}).link));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: LoginScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.textContaining('You’re invited'), findsOneWidget);
    captureInvite(Uri.parse('https://example.org/'));
    await store.rememberSession(accessToken: 'partner', refreshToken: 'refresh', userId: 'partner', email: 'partner@example.org');
    Future<void> launch(FeedingStore account) async {
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: buildTheme(Brightness.light), home: MainShell(store: account)));
      await tester.pumpAndSettle();
    }

    await launch(store);
    expect(claims, 0);
    expect(find.textContaining('partner@example.org'), findsOneWidget);
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(pendingInvite, isNull);
    expect(find.text('Bea'), findsOneWidget);
    expect(find.text('Can add and edit'), findsOneWidget);
    expect(store.activeSharedId, 'owners-baby');
    expect(store.babyId, personal);
    expect(store.outbox, hasLength(1));

    final reopened = FeedingStore(repository: repo)..api = api;
    await reopened.load();
    await launch(reopened);
    expect(find.text('Bea'), findsOneWidget);
    expect(claims, 1);
    await tester.tap(find.byTooltip('My log'));
    await tester.pumpAndSettle();
    expect(reopened.activeSharedId, isNull);
    await tester.tap(find.text('Bea'));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    revoked = true;
    await launch(reopened);
    expect(find.text('My baby'), findsOneWidget);
    expect(find.textContaining('Bea'), findsNothing);
    expect(reopened.activeSharedId, isNull);
    expect(reopened.entries.single.amountMl, 120);
  });

  testWidgets('a running shell handles a legacy link once and a stripped link shows the claiming account', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var claims = 0;
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/invites/accept') {
        expect(jsonDecode(req.body), {'code': code});
        claims++;
        return json({'id': 'shared', 'name': 'Bea', 'can_edit': false});
      }
      if (req.url.path.endsWith('/invites')) return json({'invites': [], 'shared': []});
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('My baby'), findsOneWidget);
    handleHashChange(Uri.parse('https://example.org/#/j/$code'));
    await tester.pumpAndSettle();
    expect(find.text('Join a family?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Join a family?'), findsNothing);
    Future<void> strippedLink() async {
      captureInvite(Uri.parse('https://example.org/join'));
      await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: buildTheme(Brightness.light), home: MainShell(store: store)));
      await tester.pumpAndSettle();
      expect(find.text('Join as parent@example.com?'), findsOneWidget);
      await tester.enterText(find.byType(TextField), code);
    }
    store.selectSharedLog('previous-baby');
    await strippedLink();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(claims, 0);
    expect(store.activeSharedId, isNull);
    store.selectSharedLog('previous-baby');
    await strippedLink();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(claims, 1);
    expect(store.activeSharedId, 'shared');
    expect(find.text('View only'), findsOneWidget);
    expect(find.text('Add an entry'), findsNothing);
  });

  testWidgets('after redirect recovery and joining, Today lists both existing and new babies', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    const joined = {'id': 'joined', 'name': 'Bea', 'can_edit': true};
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/auth/firebase/status') return json({'configured': true, 'web': {}});
      if (req.url.path == '/v1/invites/accept') return json(joined);
      if (req.url.path.endsWith('/invites')) {
        return json({'invites': [], 'shared': [joined, {'id': 'other', 'name': 'Sam', 'can_edit': false}]});
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    saveRecovery(SessionRecovery(store).encode());
    saveInvite(code);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    await store.rememberSession(accessToken: 'renewed', refreshToken: 'next', userId: 'user-1', email: 'parent@example.com');
    Navigator.pop(tester.element(find.byType(LoginScreen)), true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    await tester.tap(find.byTooltip('My log'));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    expect(find.text('Sam'), findsOneWidget);
  });

  test('the shared selection is account-specific, cleared on logout and absent from the personal database', () async {
    final repo = MemoryFeedingRepository();
    final store = FeedingStore(repository: repo);
    await store.load();
    await store.rememberSession(accessToken: 'a', refreshToken: 'b', userId: 'user-1', email: 'parent@example.com');
    store.selectSharedLog('shared-baby');
    expect(store.activeSharedId, 'shared-baby');
    expect(repo.meta.values, isNot(contains('shared-baby')));
    await store.signOutLocal();
    expect(readTabValue('sharedLog:user-1'), isNull);
  });

  testWidgets('an expired session resumes the same join after sign-in', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    final claims = <String>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/auth/firebase/status') return json({'configured': true, 'web': {}});
      if (req.url.path == '/v1/auth/refresh') return http.Response('', 401);
      if (req.url.path == '/v1/invites/accept') {
        claims.add(jsonDecode(req.body)['code'] as String);
        if (req.headers['Authorization'] != 'Bearer renewed') return http.Response('', 401);
        return json({'id': 'shared', 'name': 'Bea', 'can_edit': true});
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    captureInvite(Uri.parse(FamilyInvite.fromJson(invite).link));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in again'), findsOneWidget);
    expect(pendingInvite, code);
    await store.rememberSession(accessToken: 'renewed', refreshToken: 'next', userId: 'user-1', email: 'parent@example.com');
    Navigator.pop(tester.element(find.byType(LoginScreen)), true);
    await tester.pumpAndSettle();
    expect(claims, [code, code]);
    expect(pendingInvite, isNull);
    expect(find.text('Bea'), findsOneWidget);
  });

  testWidgets('signed out profile has no invite action', (tester) async {
    final store = await newStore(signedIn: false)..api = ApiClient();
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: ProfileScreen(store: store))));
    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(find.byType(FamilyCard), findsNothing);
  });

  testWidgets('Profile validates the form, creates, copies and reopens the pending link', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var posts = 0;
    store.api = ApiClient(httpClient: MockClient((req) async {
      expect(req.url.path, '/v1/babies/${store.babyId}/invites');
      expect(req.headers['Authorization'], 'Bearer access');
      if (req.method == 'POST') {
        posts++;
        expect(jsonDecode(req.body), {'name': 'Nisha', 'relationship': 'Nanny', 'can_edit': false});
        return json(invite);
      }
      return json({'invites': [if (posts > 0) invite], 'shared': []});
    }));
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = call.arguments['text'] as String;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.dark), home: Scaffold(body: ProfileScreen(store: store))));
    await tester.scrollUntilVisible(find.text('Invite someone'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Invite someone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Invite someone'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Create invite link'));
    await tester.pumpAndSettle();
    expect(posts, 0);
    expect(find.textContaining('Enter their name'), findsOneWidget);
    await tester.enterText(find.byType(TextField), ' Nisha ');
    await tester.tap(find.text('Nanny'));
    await tester.tap(find.text('View only'));
    await tester.tap(find.text('Create invite link'));
    await tester.pumpAndSettle();
    expect(find.text('Send Nisha the invite'), findsOneWidget);
    expect(find.text('WhatsApp'), findsOneWidget);
    expect(find.text('Email'), findsOneWidget);
    expect(find.text('Messages'), findsNothing);
    expect(find.text('More'), findsNothing);
    await tester.tap(find.byTooltip('Copy link'));
    await tester.pumpAndSettle();
    expect(copied, FamilyInvite.fromJson(invite).link);
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Nisha'));
    await tester.pumpAndSettle();
    expect(find.text('Nanny · View only'), findsOneWidget);
    await tester.tap(find.text('Nisha'));
    await tester.pumpAndSettle();
    expect(find.text('Send Nisha the invite'), findsOneWidget);
    expect(posts, 1);
  });

  testWidgets('owner can confirm removal of a joined member', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    String? removed;
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'DELETE') {
        removed = req.url.path;
        return json({'removed': true});
      }
      return json({
        'invites': [if (removed == null) {...invite}..remove('code')],
        'shared': [],
      });
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove access'));
    await tester.pumpAndSettle();
    expect(removed, isNull);
    await tester.tap(find.text('Remove access'));
    await tester.pumpAndSettle();
    expect(removed, '/v1/babies/${store.babyId}/invites/invite-1');
    expect(find.text('Nisha'), findsNothing);
  });

  testWidgets('accepting a view-only invite leaves personal entries and edits alone', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    final original = store.babyId;
    final requests = <String>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      requests.add('${req.method} ${req.url.path}');
      if (req.url.path == '/v1/invites/accept') {
        expect(jsonDecode(req.body), {'code': code});
        return json({'id': 'shared', 'name': 'Bea', 'can_edit': false});
      }
      if (req.url.path.endsWith('/entries')) return json({'entries': [], 'sync_token': 1});
      return json({'invites': [], 'shared': []});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Got an invite? Join a family'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), FamilyInvite.fromJson(invite).link);
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    expect(find.text('View only'), findsOneWidget);
    expect(find.text('Add an entry'), findsNothing);
    expect(requests, ['GET /v1/babies/$original/invites', 'POST /v1/invites/accept', 'GET /v1/babies/shared/entries']);
    expect(store.babyId, original);
    expect(store.outbox, hasLength(1));
    expect(store.entries.single.amountMl, 120);
  });

  testWidgets('editor can retry a failed save without sending personal entries', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    final writes = <String>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'PUT') {
        writes.add(req.url.path);
        return http.Response('{}', writes.length == 1 ? 503 : 200);
      }
      if (req.url.path.endsWith('/entries')) return json({'entries': [], 'sync_token': 1});
      return json({
        'invites': [],
        'shared': [
          {'id': 'shared', 'name': 'Bea', 'can_edit': true},
        ],
      });
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    for (final label in ['Bea', 'Add an entry', 'Bottle feeding']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsNothing);
    expect(writes, hasLength(2));
    expect(writes.first, startsWith('/v1/babies/shared/entries/'));
    expect(writes.last, writes.first);
    expect(store.outbox, hasLength(1));
    expect(store.entries.single.amountMl, 120);
  });

  testWidgets('opening a second family baby saves on that baby', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.selectSharedLog('bea');
    final writes = <String>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'PUT') {
        writes.add(req.url.path);
        return json({});
      }
      if (req.url.path.endsWith('/invites')) {
        return json({
          'invites': [],
          'shared': [
            {'id': 'bea', 'name': 'Bea', 'can_edit': true},
            {'id': 'sam', 'name': 'Sam', 'can_edit': true},
          ],
        });
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    await openSharedLog(tester.element(find.byType(MainShell)), store, store.sharedLogs.firstWhere((log) => log.id == 'sam'));
    await tester.pumpAndSettle();
    expect(find.text('Sam'), findsOneWidget);
    for (final label in ['Add an entry', 'Bottle feeding']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(writes.single, startsWith('/v1/babies/sam/entries/'));
  });

  testWidgets('a failed reload keeps the family baby selected', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.selectSharedLog('bea');
    var down = true;
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path.endsWith('/invites')) {
        if (down) return http.Response('down', 500);
        return json({
          'invites': [],
          'shared': [
            {'id': 'bea', 'name': 'Bea', 'can_edit': true},
          ],
        });
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pump();
    await tester.pump();
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Add an entry'), findsNothing);
    expect(store.activeSharedId, 'bea');
    down = false;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    expect(store.activeSharedId, 'bea');
  });

  testWidgets('an invite link does not drop an unsaved family entry', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.selectSharedLog('bea');
    var saves = 0;
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'PUT') {
        saves++;
        return http.Response('no', 503);
      }
      if (req.url.path.endsWith('/invites')) {
        return json({
          'invites': [],
          'shared': [
            {'id': 'bea', 'name': 'Bea', 'can_edit': true},
            {'id': 'sam', 'name': 'Sam', 'can_edit': true},
          ],
        });
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    for (final label in ['Add an entry', 'Bottle feeding']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsOneWidget);
    handleHashChange(Uri.parse('https://example.org/#/j/$code'));
    await tester.pumpAndSettle();
    expect(find.text('Join a family?'), findsNothing);
    expect(find.textContaining('Not saved'), findsOneWidget);
    expect(saves, 1);
    expect(pendingInvite, '/j/$code');
    expect(store.activeSharedId, 'bea');
    await openSharedLog(tester.element(find.byType(MainShell)), store, store.sharedLogs.firstWhere((log) => log.id == 'sam'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsOneWidget);
    expect(store.activeSharedId, 'bea');
  });

  testWidgets('a finished refresh from the baby you left does not clear the open unsaved entry', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.selectSharedLog('bea');
    final beaEntries = Completer<void>();
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/babies/bea/entries') {
        await beaEntries.future;
        return json({'entries': [], 'sync_token': 1});
      }
      if (req.method == 'PUT') return http.Response('no', 503);
      if (req.url.path.endsWith('/invites')) {
        return json({
          'invites': [],
          'shared': [
            {'id': 'bea', 'name': 'Bea', 'can_edit': true},
            {'id': 'sam', 'name': 'Sam', 'can_edit': true},
          ],
        });
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pump();
    await tester.pump();
    expect(find.text('Bea'), findsOneWidget);
    await openSharedLog(tester.element(find.byType(MainShell)), store, store.sharedLogs.firstWhere((log) => log.id == 'sam'));
    await tester.pumpAndSettle();
    for (final label in ['Add an entry', 'Bottle feeding']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Not saved'), findsOneWidget);
    beaEntries.complete();
    await tester.pump();
    await tester.pump();
    handleHashChange(Uri.parse('https://example.org/#/j/$code'));
    await tester.pump();
    expect(find.text('Join a family?'), findsNothing);
    expect(find.textContaining('Not saved'), findsOneWidget);
  });

  testWidgets('a kept family timer is still there when that baby opens again', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.selectSharedLog('bea');
    writeTabValue(
      'familyTimer:user-1:bea',
      jsonEncode(LiveTimer(type: EntryType.breast, start: testNow, running: TimerSide.left, runningSince: testNow).toJson()),
    );
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path.endsWith('/invites')) {
        return json({
          'invites': [],
          'shared': [
            {'id': 'bea', 'name': 'Bea', 'can_edit': true},
            {'id': 'sam', 'name': 'Sam', 'can_edit': true},
          ],
        });
      }
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    expect(find.textContaining('Timing'), findsOneWidget);
    await openSharedLog(tester.element(find.byType(MainShell)), store, store.sharedLogs.firstWhere((log) => log.id == 'sam'));
    await tester.pumpAndSettle();
    expect(find.text('Discard this timer?'), findsOneWidget);
    await tester.tap(find.text('Keep timing'));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
    expect(readTabValue('familyTimer:user-1:bea'), isNotNull);
  });

  test('two family calls share a single session refresh', () async {
    final store = await newStore();
    var refreshes = 0;
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/auth/refresh') {
        refreshes++;
        await Future<void>.delayed(Duration.zero);
        return json({'access_token': 'new', 'refresh_token': 'next'});
      }
      if (req.headers['Authorization'] != 'Bearer new') return http.Response('', 401);
      return json({'invites': [], 'shared': []});
    }));
    await Future.wait([SyncService(store).family(), SyncService(store).family()]);
    expect(refreshes, 1);
    expect(store.refreshToken, 'next');
  });
}
