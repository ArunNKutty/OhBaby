import 'dart:convert';

import 'package:baby_feed_tracker/data/app_database.dart';
import 'package:baby_feed_tracker/data/drift_repository.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/main.dart';
import 'package:baby_feed_tracker/models/appointment.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

Appointment visit(String id, DateTime start, {String title = '2-month check-up', String visitNotes = '', String withWhom = ''}) => Appointment(
      id: id,
      kind: AppointmentKind.checkup,
      title: title,
      start: start,
      withWhom: withWhom,
      visitNotes: visitNotes,
      updatedAt: testNow,
    );

Future<void> pumpApp(WidgetTester tester, FeedingStore store) async {
  phoneSize(tester);
  await tester.pumpWidget(BabyFeedTrackerApp(store: store));
  await tester.pumpAndSettle();
}

Future<void> openCalendar(WidgetTester tester, FeedingStore store) async {
  await pumpApp(tester, store);
  await tester.tap(find.text('Calendar'));
  await tester.pumpAndSettle();
}

/// The text field under [label].
Finder field(String label) => find.widgetWithText(TextField, label);

Finder banner() => find.textContaining(RegExp(r'^2-month check-up  '), findRichText: true);

/// A repository whose disk is full.
class _BrokenRepository extends MemoryFeedingRepository {
  bool broken = true;

  /// How long a working write takes.
  Duration delay = Duration.zero;

  @override
  Future<void> upsertAppointment(Appointment appointment, {String? op}) async {
    if (broken) throw StateError('disk full');
    if (delay > Duration.zero) await Future<void>.delayed(delay);
    await super.upsertAppointment(appointment, op: op);
  }
}

/// A server that keeps appointments the way the real one does.
class _FakeServer {
  final List<String> requests = [];
  List<Map<String, dynamic>> rows = [];

  /// Runs while an upload is on its way.
  Future<void> Function()? duringPut;

  /// Answers an upload with this instead of what was sent.
  Map<String, dynamic>? newer;

  /// Runs before the list is answered.
  Future<void> Function()? duringGet;

  ApiClient client(FeedingStore store) => ApiClient(
        base: 'http://api.test',
        httpClient: MockClient((req) async {
          final path = req.url.path;
          if (path == '/v1/me') {
            return http.Response(jsonEncode({'id': 'user-1', 'email': 'parent@example.com', 'display_name': 'Parent'}), 200);
          }
          if (path == '/v1/babies' && req.method == 'POST') {
            return http.Response(jsonEncode({'id': store.babyId, 'name': store.babyName, 'role': 'owner'}), 200);
          }
          if (path == '/v1/babies') {
            return http.Response(jsonEncode({'babies': [{'id': store.babyId, 'name': store.babyName, 'role': 'owner'}]}), 200);
          }
          if (path.endsWith('/entries')) return http.Response(jsonEncode({'entries': [], 'sync_token': 0}), 200);
          requests.add('${req.method} ${path.split('/').last}${req.url.hasQuery ? '?${req.url.query}' : ''}');
          switch (req.method) {
            case 'GET':
              await duringGet?.call();
              return http.Response(jsonEncode({'appointments': rows, 'sync_token': 7}), 200);
            case 'PUT':
              final during = duringPut;
              duringPut = null;
              await during?.call();
              return http.Response(jsonEncode(newer ?? {...jsonDecode(req.body) as Map<String, dynamic>, 'deleted': false}), 200);
            default:
              final left = newer;
              return left == null ? http.Response('{}', 404) : http.Response(jsonEncode(left), 200);
          }
        }),
      );
}

void main() {
  group('model', () {
    test('relative days count calendar days, not hours', () {
      final late = DateTime(2026, 10, 13, 23, 50);
      expect(relativeDay(DateTime(2026, 10, 13, 8), late), 'today');
      expect(relativeDay(DateTime(2026, 10, 14, 0, 5), late), 'tomorrow');
      expect(relativeDay(DateTime(2026, 10, 16, 8), late), 'in 3 days');
      expect(relativeDay(DateTime(2026, 10, 12, 8), late), 'yesterday');
      expect(relativeDay(DateTime(2026, 10, 10, 23), late), '3 days ago');
    });

    test('keeps the moment through JSON, and reads an unknown kind as Other', () {
      final a = visit('a', DateTime(2026, 12, 16, 10, 30), withWhom: 'Dr Patel', visitNotes: 'Fine');
      final json = jsonDecode(jsonEncode(a.toJson())) as Map<String, dynamic>;
      final back = Appointment.fromJson(json);
      expect(json['start_utc'], endsWith('Z'));
      expect(back.start, a.start);
      expect(back.start.isUtc, isFalse);
      expect(back.toJson(), a.toJson());
      expect(Appointment.fromJson({...json, 'kind': 'dentist'}).kind, AppointmentKind.other);
    });
  });

  group('banner', () {
    test('next appointment within a week, until it is an hour old', () async {
      final clock = TestClock();
      final store = await newStore(clock: clock);
      await store.saveAppointment(visit('later', testNow.add(const Duration(days: 7, minutes: 1))));
      expect(store.nextAppointment?.id, 'later');
      expect(store.bannerAppointment, isNull, reason: 'more than a week away');

      await store.saveAppointment(visit('soon', testNow.add(const Duration(days: 1))));
      expect(store.bannerAppointment?.id, 'soon');
      clock.advance(const Duration(days: 1, hours: 1));
      expect(store.bannerAppointment?.id, 'soon', reason: 'still there');
      clock.advance(const Duration(minutes: 1));
      expect(store.bannerAppointment?.id, 'later');

      await store.dismissAppointment('later');
      expect(store.bannerAppointment, isNull);
      expect(store.nextAppointment?.id, 'later');
    });

    test('dismissing one shows the next, and each stays dismissed', () async {
      final store = await newStore();
      await store.saveAppointment(visit('a', testNow.add(const Duration(days: 1))));
      await store.saveAppointment(visit('b', testNow.add(const Duration(days: 2))));
      await store.dismissAppointment('a');
      expect(store.bannerAppointment?.id, 'b');
      await store.dismissAppointment('b');
      expect(store.bannerAppointment, isNull);
      await store.load();
      expect(store.bannerAppointment, isNull);
    });

    testWidgets('shows below the name, opens Calendar, and can be dismissed', (tester) async {
      final store = await newStore();
      await store.saveAppointment(visit('a', DateTime(2026, 10, 16, 10, 30)));
      await pumpApp(tester, store);
      expect(find.text('2-month check-up  in 3 days, Fri 16 Oct · 10:30', findRichText: true), findsOneWidget);
      expect(tester.getTopLeft(banner()).dy, greaterThan(tester.getBottomLeft(find.text('Bea')).dy));
      expect(tester.getBottomLeft(banner()).dy, lessThan(tester.getTopLeft(find.text('QUICK ADD')).dy));

      await tester.tap(banner());
      await tester.pumpAndSettle();
      expect(find.text('NEXT UP'), findsOneWidget);

      await tester.tap(find.text('Today').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pumpAndSettle();
      expect(banner(), findsNothing);
      expect(store.appointments, hasLength(1));
    });
  });

  group('calendar', () {
    testWidgets('adds an appointment on the chosen day', (tester) async {
      final store = await newStore();
      await openCalendar(tester, store);
      expect(find.text('October 2026'), findsOneWidget);
      expect(find.text('Nothing planned.'), findsOneWidget);
      expect(find.text('NEXT UP'), findsNothing);

      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      expect(find.text('November 2026'), findsOneWidget);
      await tester.tap(find.bySemanticsLabel('Monday 16 November'));
      await tester.pumpAndSettle();
      expect(find.text('Monday 16 November'), findsOneWidget);

      await tester.tap(find.text('Add appointment'));
      await tester.pumpAndSettle();
      expect(find.text('Mon 16 Nov 2026 · 09:00'), findsOneWidget);
      await tester.tap(find.text('Vaccination'));
      await tester.pump();
      await tester.enterText(field('With'), ' Practice nurse ');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();

      final saved = store.appointments.single;
      expect(saved.kind, AppointmentKind.vaccination);
      expect(saved.title, 'Vaccination');
      expect(saved.withWhom, 'Practice nurse');
      expect(saved.start, DateTime(2026, 11, 16, 9));
      expect(store.outbox, {saved.id: saveAppointmentOp});
      expect(find.text('09:00 · Practice nurse'), findsOneWidget);
      expect(find.bySemanticsLabel('Monday 16 November, has appointments'), findsOneWidget);
    });

    testWidgets('a kind does not replace a typed title; today starts at the next full hour', (tester) async {
      final store = await newStore();
      await openCalendar(tester, store);
      await tester.tap(find.text('Add appointment'));
      await tester.pumpAndSettle();
      expect(find.text('Tue 13 Oct 2026 · 22:00'), findsOneWidget);
      await tester.enterText(field('What'), 'Tongue tie');
      await tester.tap(find.text('Specialist'));
      await tester.pump();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.appointments.single.title, 'Tongue tie');
      expect(store.appointments.single.kind, AppointmentKind.specialist);
    });

    testWidgets('changes the time with the wheels', (tester) async {
      final store = await newStore();
      await openCalendar(tester, store);
      await tester.tap(find.text('Add appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tue 13 Oct 2026 · 22:00'));
      await tester.pumpAndSettle();
      await tester.drag(find.descendant(of: find.byType(CupertinoDatePicker), matching: find.text('00')), const Offset(0, -64));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Tue 13 Oct 2026 · 22:10'), findsOneWidget);
    });

    testWidgets('a past visit asks for notes, which show in the list', (tester) async {
      final store = await newStore();
      await store.saveAppointment(visit('a', DateTime(2026, 10, 5, 10)));
      await openCalendar(tester, store);
      expect(find.text('PAST VISITS'), findsOneWidget);
      expect(find.text('UPCOMING'), findsNothing);
      await tester.ensureVisible(find.text('Add visit notes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add visit notes'));
      await tester.pumpAndSettle();
      expect(find.text('Edit appointment'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Visit notes')).dy, lessThan(tester.getTopLeft(find.text('Appointment details')).dy));
      tester.testTextInput.enterText('Weight on track');
      await tester.tap(find.text('Save changes'));
      await tester.pumpAndSettle();
      expect(store.appointments.single.visitNotes, 'Weight on track');
      expect(store.appointments.single.title, '2-month check-up');
      expect(find.text('Weight on track'), findsOneWidget);
    });

    testWidgets('deletes after asking', (tester) async {
      final store = await newStore();
      await store.saveAppointment(visit('a', DateTime(2026, 10, 16, 10)));
      await openCalendar(tester, store);
      final row = find.text('Fri 16 Oct · 10:00');
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
      await tester.dragUntilVisible(find.text('Delete appointment'), find.byType(ListView).last, const Offset(0, -200));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(store.appointments, hasLength(1));
      await tester.tap(find.text('Delete appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(store.appointments, isEmpty);
      expect(store.outbox, {'a': '$deleteAppointmentOp${testNow.toUtc().toIso8601String()}'});
      expect(find.text('UPCOMING'), findsNothing);
    });

    testWidgets('says when the device cannot store it, and saves on a retry', (tester) async {
      final repo = _BrokenRepository();
      final store = FeedingStore(repository: repo)..now = () => testNow;
      await store.load();
      await store.rememberSession(accessToken: 'a', refreshToken: 'r', userId: 'u', email: 'parent@example.com');
      await store.setUserProfile(displayName: 'Parent', relationship: 'Dad');
      await store.adoptBaby(store.newId(), 'Bea', birthDate: '2026-09-01');
      await store.markOnboardingComplete();
      await openCalendar(tester, store);
      await tester.tap(find.text('Add appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.text("Couldn't save on this device. Try again."), findsOneWidget);
      expect(store.appointments, isEmpty);
      expect(store.outbox, isEmpty);
      repo.broken = false;
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(store.appointments, hasLength(1));
      expect(find.text('New appointment'), findsNothing);

      // Close while the write is still running: only the form goes.
      repo.delay = const Duration(milliseconds: 50);
      await tester.tap(find.text('Add appointment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.tap(find.byTooltip('Close'));
      await tester.pump(const Duration(milliseconds: 60));
      await tester.pumpAndSettle();
      expect(store.appointments, hasLength(2));
      expect(find.text('Add appointment'), findsOneWidget);
    });
  });

  group('sync', () {
    test('sends changes, then takes what other devices changed', () async {
      final store = await newStore();
      final server = _FakeServer();
      store.api = server.client(store);
      await store.saveAppointment(visit('mine', testNow));
      await store.saveAppointment(visit('gone', testNow));
      await store.deleteAppointment('gone');
      server.rows = [
        {...visit('theirs', testNow.add(const Duration(days: 2)), title: 'Eye test').toJson(), 'deleted': false},
      ];
      await SyncService(store).syncNow();
      expect(store.syncError, isNull);
      final sent = server.requests.map(Uri.decodeFull).toList();
      final delete = 'DELETE gone?at=${testNow.toUtc().toIso8601String()}';
      expect(sent, unorderedEquals(['PUT mine', delete, 'GET appointments?since=0', 'GET photo?have=0']));
      final asked = sent.indexOf('GET appointments?since=0');
      expect([sent.indexOf('PUT mine') < asked, sent.indexOf(delete) < asked], [true, true], reason: 'changes go before the list is asked for');
      expect(store.outbox, isEmpty);
      expect(store.appointments.map((a) => a.id), ['mine', 'theirs']);

      server.requests.clear();
      server.rows = [
        {...visit('theirs', testNow).toJson(), 'deleted': true},
      ];
      await SyncService(store).syncNow();
      expect(server.requests, unorderedEquals(['GET appointments?since=7', 'GET photo?have=0']));
      expect(store.appointments.map((a) => a.id), ['mine']);
    });

    test('an edit made during the upload is kept and sent next', () async {
      final store = await newStore();
      final server = _FakeServer();
      store.api = server.client(store);
      await store.saveAppointment(visit('a', testNow, title: 'First'));
      server.duringPut = () => store.saveAppointment(visit('a', testNow, title: 'Second'));
      // The server lists what it has: the first version.
      server.rows = [
        {...visit('a', testNow, title: 'First').toJson(), 'deleted': false},
      ];
      await SyncService(store).syncNow();
      expect(store.appointments.single.title, 'Second');
      expect(store.outbox, {'a': '$saveAppointmentOp:title'});

      server.rows = [];
      await SyncService(store).syncNow();
      expect(store.appointments.single.title, 'Second');
      expect(store.outbox, isEmpty);
    });

    test('takes the newer version the server answers an upload with', () async {
      final store = await newStore();
      final server = _FakeServer()..newer = {...visit('a', testNow, title: 'From the other phone').toJson(), 'deleted': false};
      store.api = server.client(store);
      await store.saveAppointment(visit('a', testNow, title: 'Mine'));
      await SyncService(store).syncNow();
      expect(store.appointments.single.title, 'From the other phone');
    });
  });

  test('a delete that lost to a later change on another phone comes back', () async {
    final store = await newStore();
    final server = _FakeServer();
    store.api = server.client(store);
    await store.saveAppointment(visit('a', testNow));
    await SyncService(store).syncNow();
    await store.deleteAppointment('a');
    server.newer = {...visit('a', testNow, visitNotes: 'Fine').toJson(), 'deleted': false};
    await SyncService(store).syncNow();
    expect(store.appointments.single.visitNotes, 'Fine');
    expect(store.outbox, isEmpty);
  });

  test('an answer that arrives after logging out is dropped', () async {
    final store = await newStore();
    final server = _FakeServer()
      ..rows = [
        {...visit('a', testNow).toJson(), 'deleted': false},
      ]
      ..duringGet = store.signOutLocal;
    store.api = server.client(store);
    await SyncService(store).syncNow();
    expect(server.requests, unorderedEquals(['GET appointments?since=0', 'GET photo?have=0']), reason: 'only what was already on its way');
    expect(store.appointments, isEmpty);
    expect(store.appointmentsSyncToken, '0');
  });

  test('logging out while the answer is being stored leaves nothing behind', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final rows = [
      for (var i = 0; i < 5; i++) {...visit('$i', testNow).toJson(), 'deleted': false},
    ];
    // Log out before the first row is stored, and halfway.
    for (final stored in [0, 2]) {
      final store = FeedingStore(repository: DriftFeedingRepository(db));
      await store.load();
      final applying = store.applyAppointments(rows, syncToken: '9');
      while (store.appointments.length < stored) {
        await Future<void>.delayed(Duration.zero);
      }
      await store.signOutLocal();
      await applying;
      expect(store.appointments, isEmpty);
      expect((await DriftFeedingRepository(db).load()).appointments, isEmpty);
      expect(store.appointmentsSyncToken, '0');
    }
    // Log out while an upload is being confirmed.
    final store = FeedingStore(repository: DriftFeedingRepository(db));
    await store.load();
    await store.saveAppointment(visit('0', testNow));
    final confirming = store.applyAppointments([rows.first], sent: '0');
    await store.signOutLocal();
    await confirming;
    expect(store.appointments, isEmpty);
    expect((await DriftFeedingRepository(db).load()).appointments, isEmpty);
  });

  testWidgets('text is limited the way the server counts it', (tester) async {
    final store = await newStore();
    await openCalendar(tester, store);
    await tester.tap(find.text('Add appointment'));
    await tester.pumpAndSettle();
    // 100 visible letters, 200 code points.
    await tester.enterText(field('Where'), 'നി' * 100);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(store.appointments.single.place.runes.length, 120);
  });

  test('a save while the server answers are stored is kept', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = FeedingStore(repository: DriftFeedingRepository(db))..now = () => testNow;
    await store.load();
    final old = visit('a', testNow, title: 'Old');
    await store.applyAppointments([{...old.toJson(), 'deleted': false}]);
    // The edit is still being written when the list arrives.
    final saving = store.saveAppointment(visit('a', testNow, title: 'New'));
    await store.applyAppointments([{...old.toJson(), 'deleted': false}]);
    await saving;
    final disk = await DriftFeedingRepository(db).load();
    for (final (appointments, outbox) in [(store.appointments, store.outbox), (disk.appointments, disk.outbox)]) {
      expect(appointments.single.title, 'New');
      expect(outbox, {'a': '$saveAppointmentOp:title'});
    }
  });

  testWidgets('text that does not fit is cut where it was added', (tester) async {
    final store = await newStore();
    await openCalendar(tester, store);
    await tester.tap(find.text('Add appointment'));
    await tester.pumpAndSettle();
    await tester.enterText(field('Where'), 'a' * 119 + 'z');
    tester.testTextInput.updateEditingValue(TextEditingValue(text: 'ab${'a' * 118}z', selection: const TextSelection.collapsed(offset: 2)));
    await tester.pump();
    final text = tester.widget<TextField>(field('Where')).controller!;
    expect(text.text, 'a' * 119 + 'z');
    // Pasting over the whole text replaces it, cut at the limit.
    text.selection = const TextSelection(baseOffset: 0, extentOffset: 120);
    await tester.pump();
    await tester.enterText(field('Where'), 'b' * 130);
    expect(text.text, 'b' * 120);
    // Text added in front is cut, not the end of what was there.
    final there = '${'c' * 106}Room 12';
    await tester.enterText(field('Where'), there);
    tester.testTextInput.updateEditingValue(TextEditingValue(text: '2nd floor, $there', selection: const TextSelection.collapsed(offset: 11)));
    await tester.pump();
    expect(text.text, '2nd flo$there');
    expect(text.selection, const TextSelection.collapsed(offset: 7));
  });

  group('on-device database', () {
    test('keeps appointments, and logging out removes them', () async {
      final db = AppDatabase(NativeDatabase.memory());
      addTearDown(db.close);
      final repo = DriftFeedingRepository(db);
      final a = visit('a', DateTime(2026, 12, 16, 10, 30), withWhom: 'Dr Patel');
      await repo.upsertAppointment(visit('a', testNow));
      await repo.upsertAppointment(a);
      await repo.upsertAppointment(visit('b', testNow), op: 'save');
      expect((await repo.load()).outbox, {'b': 'save'});
      await repo.deleteAppointment('b', op: 'delete');
      expect((await repo.load()).appointments.single.toJson(), a.toJson());
      expect((await repo.load()).outbox, {'b': 'delete'});
      await repo.wipe();
      expect((await repo.load()).appointments, isEmpty);
    });

    test('a phone with the previous version keeps its data', () async {
      final db = AppDatabase(NativeDatabase.memory(setup: (raw) {
        raw
          ..execute('CREATE TABLE entries (id TEXT NOT NULL, type TEXT NOT NULL, start_iso TEXT NOT NULL, end_iso TEXT NOT NULL, '
              'left_ms INTEGER NOT NULL DEFAULT 0, right_ms INTEGER NOT NULL DEFAULT 0, end_side TEXT, amount_ml INTEGER NOT NULL DEFAULT 0, '
              'left_ml INTEGER NOT NULL DEFAULT 0, right_ml INTEGER NOT NULL DEFAULT 0, diaper TEXT, rash INTEGER NOT NULL DEFAULT 0, '
              "title TEXT NOT NULL DEFAULT '', value TEXT NOT NULL DEFAULT '', unit TEXT NOT NULL DEFAULT '', notes TEXT NOT NULL DEFAULT '', "
              'updated_at TEXT, utc_offset_min INTEGER, PRIMARY KEY (id))')
          ..execute('CREATE TABLE outbox_entries (entry_id TEXT NOT NULL, op TEXT NOT NULL, PRIMARY KEY (entry_id))')
          ..execute('CREATE TABLE meta_entries ("key" TEXT NOT NULL, value TEXT NOT NULL, PRIMARY KEY ("key"))')
          ..execute('CREATE TABLE local_blobs ("key" TEXT NOT NULL, data BLOB NOT NULL, PRIMARY KEY ("key"))')
          ..execute("INSERT INTO entries (id, type, start_iso, end_iso, amount_ml) VALUES ('e', 'bottle', '2026-10-13T09:00:00', '2026-10-13T09:00:00', 120)")
          ..execute("INSERT INTO meta_entries VALUES ('baby_id', 'baby-1')")
          ..execute('PRAGMA user_version = 1');
      }));
      addTearDown(db.close);
      final repo = DriftFeedingRepository(db);
      await repo.upsertAppointment(visit('a', testNow));
      final snap = await repo.load();
      expect(snap.babyId, 'baby-1');
      expect(snap.entries.single.amountMl, 120);
      expect(snap.appointments.single.id, 'a');
    });
  });
}
