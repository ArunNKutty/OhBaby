import 'dart:convert';

import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/models/family.dart';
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
  test('both share actions preserve the exact link and non-ASCII message', () {
    final item = FamilyInvite.fromJson(invite);
    final message = item.message('A+B', 'Zoë & Léa');
    expect(message, contains('view only'));
    expect(inviteCode(item.link), code);
    expect(inviteCode(Uri.parse(item.link).fragment), code);
    expect(inviteCode('bad link'), isNull);
    expect(whatsappInvite(message).host, 'wa.me');
    expect(whatsappInvite(message).queryParameters['text'], message);
    expect(emailInvite(message).scheme, 'mailto');
    expect(emailInvite(message).queryParameters['body'], message);
    expect(emailInvite(message).query, isNot(contains('+')));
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
