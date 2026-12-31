import 'dart:async';
import 'dart:convert';

import 'package:baby_feed_tracker/auth/session_recovery.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/models/appointment.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/models/family.dart';
import 'package:baby_feed_tracker/models/live_timer.dart';
import 'package:baby_feed_tracker/platform/browser.dart';
import 'package:baby_feed_tracker/screens/login_screen.dart';
import 'package:baby_feed_tracker/screens/main_shell.dart';
import 'package:baby_feed_tracker/screens/profile_screen.dart';
import 'package:baby_feed_tracker/sheets/invite_sheet.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/entry_codec.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:baby_feed_tracker/widgets/family_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// Answers "Who are you to the baby?" on the way into a family.
Future<void> joinAs(WidgetTester tester, String role) async {
  await tester.tap(find.text('Join'));
  await tester.pumpAndSettle();
  expect(find.text('Who are you to the baby?'), findsOneWidget);
  await tester.tap(find.text(role));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Join'));
  await tester.pumpAndSettle();
}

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

/// What the server says about a family baby the account belongs to.
Map<String, Object?> teamBaby({bool canEdit = true}) =>
    {'id': 'owners-baby', 'name': 'Bea', 'birth_date': '2026-09-01', 'role': 'partner', 'can_edit': canEdit};

Map<String, Object?> ownBaby(String id) => {'id': id, 'name': 'My baby', 'birth_date': null, 'role': 'owner', 'can_edit': true};

Map<String, Object?> ownersBottle() => {...entryToApi(entry(EntryType.bottle, DateTime(2026, 10, 13, 8), ml: 250)), 'id': 'owners-entry', 'deleted_at': null};

Map<String, Object?> visitJson() => {
      'id': 'visit-1',
      'kind': 'checkup',
      'title': '2-month check-up',
      'start_utc': '2026-10-16T09:30:00Z',
      'with': 'Dr Patel',
      'place': '',
      'notes': '',
      'visit_notes': '',
      'updated_at': '2026-10-13T10:00:00Z',
      'deleted': false,
    };

/// A server where the account is [member] of the family baby or not, and
/// every call it gets is written to [requests].
ApiClient familyServer(List<String> requests,
    {required bool Function() member,
    required String own,
    bool canEdit = true,
    int? failBabies,
    bool ownOnServer = true,
    Future<void> Function()? onPut}) {
  return ApiClient(httpClient: MockClient((req) async {
    requests.add('${req.method} ${req.url.path}');
    final path = req.url.path;
    if (path == '/v1/auth/firebase/status') return json({'configured': true, 'web': {}});
    if (path == '/v1/babies') {
      if (failBabies != null) return http.Response('', failBabies);
      return json({'babies': [if (member()) teamBaby(canEdit: canEdit), if (ownOnServer) ownBaby(own)]});
    }
    if (path == '/v1/invites/accept') return json(teamBaby(canEdit: canEdit));
    if (path.endsWith('/invites')) return json({'invites': [], 'role': member() ? 'partner' : 'owner'});
    if (req.method == 'PUT') await onPut?.call();
    if (path.contains('/appointments/') && req.method == 'PUT') return json({...jsonDecode(req.body) as Map<String, dynamic>, 'deleted': false});
    if (path.endsWith('/entries') && req.method == 'GET') {
      return json({'entries': path.contains('owners-baby') ? [ownersBottle()] : [], 'sync_token': 4});
    }
    if (path.endsWith('/appointments') && req.method == 'GET') {
      return json({'appointments': path.contains('owners-baby') ? [visitJson()] : [], 'sync_token': 3});
    }
    return json({});
  }));
}

void main() {
  tearDown(() {
    saveInvite(null);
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

  testWidgets('an invite survives the Google redirect, and joining shows the family’s baby', (tester) async {
    phoneSize(tester);
    final store = await newStore(signedIn: false);
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    final personal = store.babyId;
    var joined = false;
    final requests = <String>[];
    store.api = familyServer(requests, member: () => joined, own: personal);
    captureInvite(Uri.parse(FamilyInvite.fromJson({...invite, 'can_edit': true}).link));
    captureInvite(Uri.parse('https://example.org/'));
    await store.rememberSession(accessToken: 'partner', refreshToken: 'refresh', userId: 'partner', email: 'partner@example.org');
    await tester.pumpWidget(MaterialApp(key: UniqueKey(), theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    expect(find.textContaining('partner@example.org'), findsOneWidget);
    expect(find.textContaining('the family’s log'), findsOneWidget);
    joined = true;
    await joinAs(tester, 'Nanny');

    // The same log as the family: its name, its entries and its appointments.
    expect(pendingInvite, isNull);
    expect(find.text('Bea'), findsOneWidget);
    expect(find.text('250 ml'), findsWidgets);
    expect(store.babyId, 'owners-baby');
    expect(store.onTeam, isTrue);
    expect(store.canEdit, isTrue);
    expect(store.birthDate, DateTime(2026, 9, 1));
    expect(store.entries.map((e) => e.amountMl), [250]);
    expect(store.appointments.single.title, '2-month check-up');
    expect(find.textContaining('You joined'), findsOneWidget);

    // What the phone held for its own baby went there first, then was cleared.
    final upload = requests.indexWhere((r) => r.startsWith('PUT /v1/babies/$personal/entries/'));
    expect(upload, isNonNegative);
    expect(upload, lessThan(requests.indexOf('GET /v1/babies/owners-baby/entries')));
    expect(store.outbox, isEmpty);
    expect(requests.where((r) => r == 'POST /v1/invites/accept'), hasLength(1));
  });

  testWidgets('a running shell handles a legacy link once and a stripped link shows the claiming account', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var claims = 0;
    final answer = Completer<void>();
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/invites/accept') {
        expect(jsonDecode(req.body), {'code': code});
        claims++;
        await answer.future;
        return json(teamBaby(canEdit: false));
      }
      if (req.url.path == '/v1/babies') return json({'babies': [if (claims > 0) teamBaby(canEdit: false), ownBaby(store.babyId)]});
      if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
      return json({'entries': [], 'sync_token': 1});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Bea'), findsOneWidget);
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
    await strippedLink();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(claims, 0);
    await strippedLink();
    await tester.tap(find.text('Join'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Nanny'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Join'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1)); // the spinner fades in
    expect(find.bySemanticsLabel('Please wait'), findsOneWidget);
    answer.complete();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Please wait'), findsNothing);
    expect(claims, 1);
    expect(find.text('Bea'), findsOneWidget);
    expect(find.textContaining('View only'), findsOneWidget);
    expect(find.byTooltip('Add an entry'), findsNothing);
  });

  testWidgets('after redirect recovery and joining, Today shows the family’s baby and no separate log', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var joined = false;
    store.api = familyServer([], member: () => joined, own: store.babyId);
    saveRecovery(SessionRecovery(store).encode());
    saveInvite(code);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    await store.rememberSession(accessToken: 'renewed', refreshToken: 'next', userId: 'user-1', email: 'parent@example.com');
    Navigator.pop(tester.element(find.byType(LoginScreen)), true);
    await tester.pumpAndSettle();
    joined = true;
    await joinAs(tester, 'Nanny');
    expect(find.text('Bea'), findsOneWidget);
    expect(find.textContaining('shared log'), findsNothing);
    expect(find.byTooltip('Add an entry'), findsOneWidget);
    expect(store.onTeam, isTrue);
  });

  test('switching babies clears the log of the old one and keeps the account', () async {
    final repo = MemoryFeedingRepository();
    final store = FeedingStore(repository: repo)..now = () => testNow;
    await store.load();
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await store.setThemeMode(ThemeMode.dark);
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    await store.saveAppointment(Appointment(
        id: 'a', kind: AppointmentKind.checkup, title: 'Visit', start: testNow.add(const Duration(days: 1)), updatedAt: testNow));
    await store.dismissAppointment('a');
    await store.setLiveTimer(LiveTimer(type: EntryType.pump, start: testNow));
    await store.setSyncToken('9');
    final anon = store.anonId;

    await store.switchBaby('team', ' Bea ', birthDate: '2026-09-01', team: true, canEdit: false);
    expect(store.babyId, 'team');
    expect(store.babyName, 'Bea');
    expect(store.birthDate, DateTime(2026, 9, 1));
    expect([store.onTeam, store.canEdit], [true, false]);
    expect(store.entries, isEmpty);
    expect(store.appointments, isEmpty);
    expect(store.outbox, isEmpty);
    expect(store.liveTimer, isNull);
    expect(store.syncToken, '0');
    expect(store.appointmentsSyncToken, '0');
    expect(store.babyDirty, isFalse);
    expect(store.signedIn, isTrue);
    expect(store.accessToken, 'access');
    expect(store.themeMode, ThemeMode.dark);
    expect(store.anonId, anon);

    // It is stored: a restart shows the same.
    final reopened = FeedingStore(repository: repo);
    await reopened.load();
    expect([reopened.babyId, reopened.onTeam, reopened.canEdit], ['team', true, false]);
    expect(reopened.entries, isEmpty);

    await store.signOutLocal();
    expect([store.onTeam, store.canEdit], [false, true]);
  });

  testWidgets('an expired session resumes the same join after sign-in', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    final claims = <String>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/auth/firebase/status') return json({'configured': true, 'web': {}});
      if (req.url.path == '/v1/auth/refresh') return http.Response('', 401);
      if (req.headers['Authorization'] != 'Bearer renewed') return http.Response('', 401);
      if (req.url.path == '/v1/invites/accept') {
        claims.add(jsonDecode(req.body)['code'] as String);
        return json(teamBaby());
      }
      if (req.url.path == '/v1/babies') return json({'babies': [teamBaby(), ownBaby(store.babyId)]});
      if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
      return json({'entries': [], 'sync_token': 1});
    }));
    captureInvite(Uri.parse(FamilyInvite.fromJson(invite).link));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    await joinAs(tester, 'Nanny');
    expect(find.text('Welcome back'), findsOneWidget);
    expect(pendingInvite, code);
    await store.rememberSession(accessToken: 'renewed', refreshToken: 'next', userId: 'user-1', email: 'parent@example.com');
    Navigator.pop(tester.element(find.byType(LoginScreen)), true);
    await tester.pumpAndSettle();
    expect(claims, [code]);
    expect(pendingInvite, isNull);
    expect(find.text('Bea'), findsOneWidget);
    expect(store.onTeam, isTrue);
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
      return json({'invites': [if (posts > 0) invite], 'role': 'owner'});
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
    final answer = Completer<void>();
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'DELETE') {
        await answer.future;
        removed = req.url.path;
        return json({'removed': true});
      }
      return json({
        'invites': [if (removed == null) {...invite}..remove('code')],
        'role': 'owner',
      });
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Remove access'));
    await tester.pumpAndSettle();
    expect(removed, isNull);
    await tester.tap(find.text('Remove access'));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1)); // the spinner fades in
    expect(find.bySemanticsLabel('Please wait'), findsOneWidget);
    answer.complete();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Please wait'), findsNothing);
    expect(removed, '/v1/babies/${store.babyId}/invites/invite-1');
    expect(find.text('Nisha'), findsNothing);
  });

  testWidgets('a member who may only look sees everything and can change nothing', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    await store.switchBaby('owners-baby', 'Bea', team: true, canEdit: false);
    await store.applyRemote([entryFromApi(ownersBottle())!], deletedIds: {});
    await store.applyAppointments([{...visitJson(), 'notes': 'Ask about vitamin D'}]);
    store.api = familyServer([], member: () => true, own: store.babyId, canEdit: false);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();

    // Today: the entries are there, the ways to add or change them are not.
    expect(find.text('Bea'), findsOneWidget);
    expect(find.text('250 ml'), findsWidgets);
    expect(find.byTooltip('Add an entry'), findsNothing);
    expect(find.text('QUICK ADD'), findsNothing);
    expect(find.textContaining('View only'), findsOneWidget);
    expect(find.byType(Dismissible), findsNothing);
    expect(find.textContaining('swipe left'), findsNothing);
    await tester.tap(find.text('250 ml').first);
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);

    // An empty today does not ask someone who cannot log to log.
    final old = Entry(id: 'old', type: EntryType.diaper, start: DateTime(2026, 10, 1), end: DateTime(2026, 10, 1), diaper: DiaperKind.wet);
    await store.applyRemote([old], deletedIds: {for (final e in store.entries) e.id});
    await tester.pumpAndSettle();
    expect(find.text('Nothing logged yet today.'), findsOneWidget);

    // Calendar: the appointment is listed, and cannot be opened or added.
    await tester.tap(find.text('Calendar'));
    await tester.pumpAndSettle();
    expect(find.text('Add appointment'), findsNothing);
    expect(find.text('2-month check-up'), findsWidgets);
    await Scrollable.ensureVisible(tester.element(find.text('2-month check-up').last), alignment: 0.5);
    await tester.pumpAndSettle();
    await tester.tap(find.text('2-month check-up').last);
    await tester.pumpAndSettle();
    expect(find.text('Edit appointment'), findsNothing);
    expect(find.textContaining('Ask about vitamin D'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();

    // Profile: the name and birth date cannot be changed, and no one can be invited.
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(find.text("Baby's name"), findsNothing);
    expect(find.text('Not set'), findsOneWidget);
    await tester.scrollUntilVisible(find.textContaining('part of Bea’s family'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('Invite someone'), findsNothing);
    expect(find.text('Got an invite? Join a family'), findsNothing);
  });

  testWidgets('a member who may edit changes the same log everyone sees', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    final requests = <String>[];
    store.api = familyServer(requests, member: () => true, own: store.babyId);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: MainShell(store: store)));
    await tester.pumpAndSettle();
    await SyncService(store).syncNow();
    await tester.pumpAndSettle();
    expect(store.babyId, 'owners-baby');
    expect(find.byTooltip('Add an entry'), findsOneWidget);
    expect(find.textContaining('View only'), findsNothing);

    await tester.tap(find.byTooltip('Add an entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bottle feeding'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(2));
    await SyncService(store).syncNow();
    expect(requests.where((r) => r.startsWith('PUT /v1/babies/owners-baby/entries/')), hasLength(1));
    expect(store.outbox, isEmpty);
  });

  test('a change made while a sync runs is sent straight after it', () async {
    final store = await newStore();
    final sent = <int>[];
    final sync = SyncService(store);
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/babies') return json({'babies': [{'id': store.babyId, 'name': 'Bea', 'role': 'owner'}]});
      if (req.method == 'PUT' && req.url.path.contains('/entries/')) {
        sent.add((jsonDecode(req.body) as Map<String, dynamic>)['amount_ml'] as int);
        if (sent.length == 1) {
          await store.upsert(entry(EntryType.bottle, testNow.add(const Duration(minutes: 1)), ml: 90));
          await sync.syncNow(); // Returns at once: one is running.
        }
        return json(const {});
      }
      if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
      return json({'entries': [], 'sync_token': 1});
    }));
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    await sync.syncNow();
    expect(sent, [120, 90]);
    expect(store.outbox, isEmpty);
  });

  for (final deleting in [true, false]) {
    test('${deleting ? 'a delete' : 'an edit'} made while an earlier entry uploads is not lost', () async {
      final store = await newStore();
      final first = entry(EntryType.bottle, testNow, ml: 120);
      final second = entry(EntryType.bottle, testNow.add(const Duration(minutes: 1)), ml: 90);
      final sent = <String>[];
      store.api = ApiClient(httpClient: MockClient((req) async {
        if (req.url.path == '/v1/babies') return json({'babies': [{'id': store.babyId, 'name': 'Bea', 'role': 'owner'}]});
        if (req.url.path.contains('/entries/')) {
          final id = req.url.pathSegments.last;
          sent.add('${req.method} ${id == first.id ? 'first' : 'second'} ${req.body}');
          if (sent.length == 1) {
            if (deleting) {
              await store.delete(second.id);
            } else {
              await store.upsert(Entry(id: second.id, type: second.type, start: second.start, end: second.end, amountMl: 100, notes: 'Spat up'));
            }
          }
          return json(const {});
        }
        if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
        return json({'entries': [], 'sync_token': 1});
      }));
      await store.upsert(first);
      await store.upsert(second);
      if (!deleting) {
        // The server has both already, so only the changed fields are sent.
        for (final e in [first, second]) {
          await store.ackOutbox(e.id);
          await store.upsert(Entry(id: e.id, type: e.type, start: e.start, end: e.end, amountMl: e.amountMl, notes: 'Spat up'));
        }
      }
      await SyncService(store).syncNow();
      expect(sent, hasLength(2));
      expect(sent.last, deleting ? startsWith('DELETE second') : matches(RegExp(r'"fields":\[[^\]]*amount_ml')));
      expect(store.outbox, isEmpty);
    });
  }

  test('an appointment edit made while an earlier one uploads sends every changed field', () async {
    final store = await newStore();
    Appointment visit(String id, {String title = 'Check-up', String place = ''}) =>
        Appointment(id: id, kind: AppointmentKind.values.first, title: title, place: place, start: testNow, updatedAt: testNow);
    final sent = <Map<String, dynamic>>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/babies') return json({'babies': [{'id': store.babyId, 'name': 'Bea', 'role': 'owner'}]});
      if (req.method == 'PUT' && req.url.path.contains('/appointments/')) {
        sent.add(jsonDecode(req.body) as Map<String, dynamic>);
        if (sent.length == 1) await store.saveAppointment(visit('second', title: 'Vaccines', place: 'Clinic'));
        return json({...sent.last}..remove('fields'));
      }
      if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
      return json({'entries': [], 'sync_token': 1});
    }));
    for (final id in ['first', 'second']) {
      await store.saveAppointment(visit(id));
      await store.ackOutbox(id);
      await store.saveAppointment(visit(id, title: 'Vaccines'));
    }
    await SyncService(store).syncNow();
    expect(sent, hasLength(2));
    expect(sent.last['fields'], containsAll(['title', 'place']));
    expect(store.outbox, isEmpty);
  });

  test('losing access goes back to the account’s own baby', () async {
    final store = await newStore();
    final own = store.babyId;
    var member = true;
    final requests = <String>[];
    store.api = familyServer(requests, member: () => member, own: own);
    await SyncService(store).syncNow();
    expect([store.babyId, store.onTeam, store.entries.length], ['owners-baby', true, 1]);
    await store.setLiveTimer(LiveTimer(type: EntryType.pump, start: testNow));

    member = false;
    await SyncService(store).syncNow();
    expect(store.syncError, isNull);
    expect(store.babyId, own);
    expect([store.onTeam, store.canEdit], [false, true]);
    expect(store.babyName, 'My baby');
    expect(store.entries, isEmpty, reason: 'the family’s entries are not kept');
    expect(store.appointments, isEmpty);
    expect(store.liveTimer, isNull);
    expect(requests, contains('GET /v1/babies/$own/photo'), reason: 'the whole sync goes on with the own baby');
  });

  test('losing access without a baby of its own starts a new one', () async {
    final store = await newStore();
    await store.switchBaby('owners-baby', 'Bea', team: true);
    await store.applyRemote([entryFromApi(ownersBottle())!], deletedIds: {});
    final requests = <String>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      requests.add('${req.method} ${req.url.path}');
      if (req.url.path == '/v1/babies' && req.method == 'GET') return json({'babies': []});
      if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
      return json({'entries': [], 'sync_token': 1});
    }));
    await SyncService(store).syncNow();
    expect(store.syncError, isNull);
    expect(store.babyId, isNot('owners-baby'));
    expect(store.onTeam, isFalse);
    expect(store.entries, isEmpty);
    expect(requests, contains('POST /v1/babies'));
  });

  test('a phone with its own baby, joined later, sends nothing to the family', () async {
    final store = await newStore();
    final own = store.babyId;
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    await store.saveAppointment(Appointment(
        id: 'a', kind: AppointmentKind.checkup, title: 'Mine', start: testNow.add(const Duration(days: 1)), updatedAt: testNow));
    var member = false;
    final requests = <String>[];
    store.api = familyServer(requests, member: () => member, own: own);
    member = true;
    await SyncService(store).syncNow();
    final sentTo = [for (final r in requests.where((r) => r.startsWith('PUT '))) r.split('/')[3]];
    expect(sentTo, [own, own], reason: 'the entry and the appointment go to the account’s own baby');
    expect(store.babyId, 'owners-baby');
    expect(store.entries.map((e) => e.amountMl), [250]);
    expect(store.appointments.map((a) => a.title), ['2-month check-up']);
  });

  test('unsent changes of a baby the server has not seen are sent after creating it, before switching', () async {
    final store = await newStore();
    final own = store.babyId;
    await store.setBabyName('Ada');
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    final requests = <String>[];
    store.api = familyServer(requests, member: () => true, own: own, ownOnServer: false);
    await SyncService(store).syncNow();
    expect(store.syncError, isNull);
    final create = requests.indexOf('POST /v1/babies');
    expect(create, isNonNegative);
    expect(requests.indexWhere((r) => r.startsWith('PUT /v1/babies/$own/entries/')), greaterThan(create));
    expect(store.babyId, 'owners-baby');
    expect(store.outbox, isEmpty);
  });

  test('a name change not yet sent is saved to the own baby before switching', () async {
    final store = await newStore();
    final own = store.babyId;
    await store.setBabyName('Ada');
    final requests = <String>[];
    store.api = familyServer(requests, member: () => true, own: own);
    await SyncService(store).syncNow();
    expect(requests.indexOf('PATCH /v1/babies/$own'), isNonNegative);
    expect(store.babyId, 'owners-baby');
    expect(store.babyName, 'Bea');
  });

  test('the switch waits while changes keep arriving, and happens when they stop', () async {
    final store = await newStore();
    final own = store.babyId;
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    var late = 0;
    final requests = <String>[];
    store.api = familyServer(requests, member: () => true, own: own, onPut: () async {
      // The person keeps logging while the push runs.
      if (late++ < 4) await store.upsert(entry(EntryType.diaper, testNow.add(Duration(minutes: late)), diaper: DiaperKind.wet));
    });
    await SyncService(store).syncNow();
    expect(store.babyId, own, reason: 'nothing may be wiped while something is unsent');
    expect(store.outbox, isNotEmpty);
    await SyncService(store).syncNow();
    expect(store.babyId, 'owners-baby');
    expect(store.outbox, isEmpty);
    // Every entry the person logged went to their own baby.
    final sentTo = {for (final r in requests.where((r) => r.startsWith('PUT '))) r.split('/')[3]};
    expect(sentTo, {own});
  });

  test('the photo stays with its baby, and comes back with it', () async {
    final store = await newStore();
    final own = store.babyId;
    await store.setBabyPhoto(Uint8List.fromList([1, 2, 3]));
    await store.switchBaby('owners-baby', 'Bea', team: true);
    expect(store.babyPhoto, isNull, reason: 'the own baby’s photo is not the family baby’s');
    await store.setBabyPhoto(Uint8List.fromList([9]));
    await store.switchBaby(own, 'My baby', team: false);
    expect(store.babyPhoto, [1, 2, 3]);
    await store.switchBaby('owners-baby', 'Bea', team: true);
    expect(store.babyPhoto, [9]);
    await store.signOutLocal();
    expect(store.babyPhoto, isNull);
  });

  test('unsent changes go to the account’s own baby, not to a second new one', () async {
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    final requests = <String>[];
    store.api = familyServer(requests, member: () => true, own: 'real-own');
    await SyncService(store).syncNow();
    expect(requests, isNot(contains('POST /v1/babies')));
    expect(requests.where((r) => r.startsWith('PUT /v1/babies/real-own/entries/')), hasLength(1));
    expect(store.babyId, 'owners-baby');
  });

  test('a change the server refuses is dropped, and syncing carries on', () async {
    final store = await newStore();
    await store.switchBaby('owners-baby', 'Bea', team: true);
    await store.upsert(entry(EntryType.bottle, testNow, ml: 120));
    await store.saveAppointment(Appointment(
        id: 'a', kind: AppointmentKind.checkup, title: 'Mine', start: testNow.add(const Duration(days: 1)), updatedAt: testNow));
    await store.setBabyName('Ada');
    final requests = <String>[];
    // Now view only: every change is refused.
    store.api = ApiClient(httpClient: MockClient((req) async {
      requests.add('${req.method} ${req.url.path}');
      if (req.url.path == '/v1/babies') return json({'babies': [teamBaby(canEdit: false)]});
      if (req.method != 'GET') return http.Response('', 403);
      if (req.url.path.endsWith('/entries')) return json({'entries': [ownersBottle()], 'sync_token': 4});
      return json({'appointments': [visitJson()], 'sync_token': 3});
    }));
    await SyncService(store).syncNow();
    expect(store.syncError, isNull);
    expect(store.outbox, isEmpty);
    expect(store.babyName, 'Bea');
    expect(store.babyDirty, isFalse);
    expect(store.entries.map((e) => e.amountMl), [250]);
    expect(store.appointments.map((a) => a.title), ['2-month check-up']);
    expect(requests, isNot(contains('PATCH /v1/babies/owners-baby')));
  });

  test('renaming without knowing the birth date does not erase it for the family', () async {
    final store = await newStore();
    await store.switchBaby('owners-baby', 'Bea', team: true);
    await store.setBabyName('Ada');
    final bodies = <Map<String, dynamic>>[];
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.method == 'PATCH') bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
      if (req.url.path == '/v1/babies') return json({'babies': [teamBaby()]});
      if (req.url.path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 1});
      return json({'entries': [], 'sync_token': 1});
    }));
    await SyncService(store).syncNow();
    expect(bodies, [{'name': 'Ada'}]);
  });

  testWidgets('joining without a connection still joins, and says when the log appears', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.api = familyServer([], member: () => false, own: store.babyId, failBabies: 503);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Got an invite? Join a family'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), FamilyInvite.fromJson(invite).link);
    await joinAs(tester, 'Nanny');
    expect(find.textContaining('appears as soon as you are online'), findsOneWidget);
    expect(store.onTeam, isFalse);
    expect(store.babyId, isNot('owners-baby'));
  });

  test('the relationship to the old baby does not carry over to the next', () async {
    final store = await newStore();
    expect(store.membershipRelationship, 'Dad');
    await store.switchBaby('owners-baby', 'Bea', team: true);
    expect(store.membershipRelationship, isEmpty);
  });

  testWidgets('the village card shows until someone is invited', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    var invited = false;
    store.api = ApiClient(httpClient: MockClient((req) async => json({'invites': [if (invited) invite], 'role': 'owner'})));
    Future<void> open() async {
      await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(key: UniqueKey(), store: store))));
      await tester.pumpAndSettle();
    }

    await open();
    expect(find.text('Bring in your village'), findsOneWidget);
    expect(find.text('Dad · parent@example.com'), findsOneWidget);
    invited = true;
    await open();
    expect(find.text('Bring in your village'), findsNothing);
    expect(find.textContaining('Track Bea together'), findsOneWidget);
  });

  testWidgets('a second family is refused with a clear message', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    store.api = ApiClient(httpClient: MockClient((req) async {
      if (req.url.path == '/v1/invites/accept') return http.Response('{}', 409);
      return json({'invites': [], 'role': 'owner'});
    }));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Got an invite? Join a family'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), code);
    await joinAs(tester, 'Nanny');
    expect(find.textContaining('already have a family'), findsOneWidget);
  });

  testWidgets('a member sees who is in the family, without anything to manage', (tester) async {
    phoneSize(tester);
    final store = await newStore();
    await store.switchBaby('owners-baby', 'Bea', team: true, canEdit: false);
    store.api = ApiClient(httpClient: MockClient((req) async => json({
          'invites': [{...invite, 'code': ''}],
          'role': 'partner',
        })));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: FamilyCard(store: store))));
    await tester.pumpAndSettle();
    expect(find.textContaining('part of Bea’s family'), findsOneWidget);
    expect(find.text('View only'), findsWidgets);
    expect(find.text('Nisha'), findsOneWidget);
    expect(find.text('Joined'), findsOneWidget);
    expect(find.text('Owner'), findsOneWidget);
    expect(find.byTooltip('Remove access'), findsNothing);
    expect(find.text('Invite someone'), findsNothing);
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
      return json({'invites': [], 'role': 'owner'});
    }));
    await Future.wait([SyncService(store).family(), SyncService(store).family()]);
    expect(refreshes, 1);
    expect(store.refreshToken, 'next');
  });
}
