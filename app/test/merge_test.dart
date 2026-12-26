import 'dart:convert';

import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/models/appointment.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/entry_codec.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// Keeps entries and appointments the way the real server does: an edit that
/// lists its fields changes only those, and a delete stays.
class MergingServer {
  final rows = <String, Map<String, dynamic>>{};

  /// The change number of each row, as the real server keeps it.
  final changeOf = <String, int>{};
  int changes = 0;

  /// Another phone changes [key] of [id].
  void change(String id, String key, Object? value) {
    rows[id]![key] = value;
    changeOf[id] = ++changes;
  }

  /// The rows with [kindKey] changed after the request's sync token.
  List<Map<String, dynamic>> since(http.Request req, String kindKey) {
    final after = int.parse(req.url.queryParameters['since'] ?? '0');
    return [
      for (final MapEntry(:key, :value) in rows.entries)
        if (value.containsKey(kindKey) && changeOf[key]! > after) value,
    ];
  }
  final puts = <Map<String, dynamic>>[];

  /// Runs while an upload is on its way.
  Future<void> Function()? duringPut;

  ApiClient client(FeedingStore store) => ApiClient(
        base: 'http://api.test',
        httpClient: MockClient((req) async {
          http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
          final path = req.url.path;
          if (path == '/v1/me') {
            return ok({'id': 'user-1', 'email': 'parent@example.com', 'display_name': 'Parent'});
          }
          if (path == '/v1/babies' && req.method == 'POST') {
            return ok({'id': store.babyId, 'name': store.babyName, 'role': 'owner'});
          }
          if (path == '/v1/babies') {
            return ok({'babies': [{'id': store.babyId, 'name': store.babyName, 'role': 'owner'}]});
          }
          if (path.endsWith('/entries')) {
            return ok({'entries': since(req, 'type'), 'sync_token': changes});
          }
          if (path.endsWith('/appointments')) {
            return ok({'appointments': since(req, 'kind'), 'sync_token': changes});
          }
          if (path.endsWith('/photo')) return ok({'photo': null, 'version': 0});
          final id = path.split('/').last;
          if (req.method == 'PUT') {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            puts.add(body);
            final during = duringPut;
            duringPut = null;
            await during?.call();
            final have = rows[id];
            final fields = (body['fields'] as List?)?.cast<String>();
            if (have == null) {
              rows[id] = {...body, 'id': id, 'deleted': false}..remove('fields');
            } else if (have['deleted_at'] == null && have['deleted'] != true) {
              for (final key in fields ?? body.keys.where((k) => k != 'fields')) {
                have[key] = body[key];
              }
            }
            changeOf[id] = ++changes;
            return ok(rows[id]!);
          }
          return http.Response('{}', 404);
        }),
      );
}

/// A phone whose storage takes a moment to save an entry.
class _SlowRepository extends MemoryFeedingRepository {
  bool slow = false;

  @override
  Future<void> upsertEntry(Entry entry) async {
    if (slow) await Future<void>.delayed(const Duration(milliseconds: 20));
    return super.upsertEntry(entry);
  }
}

void main() {
  Future<(FeedingStore, MergingServer, Entry)> synced() async {
    final store = await newStore();
    final server = MergingServer();
    store.api = server.client(store);
    await store.upsert(entry(EntryType.bottle, testNow, ml: 90));
    await SyncService(store).syncNow();
    server.puts.clear();
    return (store, server, store.entries.single);
  }

  test('an edit sends only the fields it changed, and keeps the other phone\'s', () async {
    final (store, server, feed) = await synced();
    // Another phone changed the amount; this one, which never saw that, adds a note.
    server.change(feed.id, 'amount_ml', 120);
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90, notes: 'Spat up'));
    expect(store.outbox, {feed.id: 'upsert:notes'});
    await SyncService(store).syncNow();
    expect(server.puts.single['fields'], ['notes']);
    expect(store.entries.single.amountMl, 120);
    expect(store.entries.single.notes, 'Spat up');
    expect(store.outbox, isEmpty);
  });

  test('values that belong together are sent together, and a new type sends everything', () async {
    final (store, _, feed) = await synced();
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100));
    expect(store.outbox, {feed.id: 'upsert:amount_ml,left_ml,right_ml'});
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100, notes: 'x'));
    expect(opFields(store.outbox[feed.id]!), unorderedEquals(['amount_ml', 'left_ml', 'right_ml', 'notes']));
    await store.upsert(Entry(id: feed.id, type: EntryType.diaper, start: feed.start, end: feed.end, diaper: DiaperKind.wet));
    expect(store.outbox, {feed.id: 'upsert'});
  });

  test('saving without a change sends nothing', () async {
    final (store, _, feed) = await synced();
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90));
    expect(store.outbox, isEmpty);
  });

  test('an edit made during the upload is kept and sent next', () async {
    final (store, server, feed) = await synced();
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90, notes: 'First'));
    server.duringPut = () => store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90, notes: 'Second'));
    await SyncService(store).syncNow();
    expect(store.entries.single.notes, 'Second');
    expect(store.outbox, {feed.id: 'upsert:notes'});
    await SyncService(store).syncNow();
    expect(server.rows[feed.id]!['notes'], 'Second');
    expect(store.outbox, isEmpty);
  });

  test('an edit made during the upload does not send the earlier fields again', () async {
    final (store, server, feed) = await synced();
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100));
    server.duringPut = () =>
        store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100, notes: 'Burped'));
    await SyncService(store).syncNow();
    expect(store.outbox, {feed.id: 'upsert:notes'});
    // Another phone changes the amount before this one sends its note.
    server.change(feed.id, 'amount_ml', 200);
    server.puts.clear();
    await SyncService(store).syncNow();
    expect(server.puts.single['fields'], ['notes']);
    expect(store.entries.single.amountMl, 200);
    expect(store.entries.single.notes, 'Burped');
  });

  test('an upload answered while the next edit is being stored still narrows it', () async {
    final repo = _SlowRepository();
    final store = FeedingStore(repository: repo)..now = () => testNow;
    await store.load();
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    final server = MergingServer();
    store.api = server.client(store);
    await store.upsert(entry(EntryType.bottle, testNow, ml: 90));
    await SyncService(store).syncNow();
    final feed = store.entries.single;
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100));
    repo.slow = true;
    late Future<void> edit;
    server.duringPut = () async {
      edit = store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100, notes: 'Burped'));
    };
    await SyncService(store).syncNow();
    await edit;
    expect(store.outbox, {feed.id: 'upsert:notes'});
    expect((await repo.load()).outbox, {feed.id: 'upsert:notes'});
  });

  test('an edit undone during the upload leaves nothing to send', () async {
    final (store, server, feed) = await synced();
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100));
    server.duringPut = () async {
      await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 120));
      await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 100));
    };
    await SyncService(store).syncNow();
    expect(store.outbox, isEmpty);
  });

  test('a sheet saved without a change keeps what the sync brought', () async {
    final (store, server, feed) = await synced();
    final opened = store.entries.single;
    server.change(feed.id, 'amount_ml', 120);
    await SyncService(store).syncNow();
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90), base: opened);
    expect(store.outbox, isEmpty);
    expect(store.entries.single.amountMl, 120);
  });

  test('a sheet opened before a sync sends only what the user changed, not the old values', () async {
    final (store, server, feed) = await synced();
    final opened = store.entries.single;
    // While the sheet is open, the sync brings another phone's 120 ml.
    server.change(feed.id, 'amount_ml', 120);
    await SyncService(store).syncNow();
    expect(store.entries.single.amountMl, 120);
    // The sheet saves its 90 ml, unchanged, with a note: offline, this phone
    // already shows the 120 ml with the note.
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90, notes: 'Hiccups'), base: opened);
    expect(store.outbox, {feed.id: 'upsert:notes'});
    expect(store.entries.single.amountMl, 120);
    await SyncService(store).syncNow();
    expect(store.entries.single.amountMl, 120);
    expect(store.entries.single.notes, 'Hiccups');
  });

  test("an appointment sheet opened before a sync keeps the other phone's change", () async {
    final store = await newStore();
    final server = MergingServer();
    store.api = server.client(store);
    final opened = Appointment(id: 'a', kind: AppointmentKind.checkup, title: 'Check-up', start: testNow, updatedAt: testNow);
    await store.saveAppointment(opened);
    await SyncService(store).syncNow();
    server.change('a', 'place', 'Clinic');
    await SyncService(store).syncNow();
    await store.saveAppointment(
        Appointment(id: 'a', kind: AppointmentKind.checkup, title: 'Check-up', start: testNow, notes: 'Bring the book', updatedAt: testNow),
        base: opened);
    expect(store.outbox, {'a': '$saveAppointmentOp:notes'});
    expect(store.appointments.single.place, 'Clinic');
    await store.saveAppointment(
        Appointment(id: 'a', kind: AppointmentKind.checkup, title: 'Check-up', start: testNow, notes: 'Bring the book', updatedAt: testNow),
        base: opened);
    expect(store.appointments.single.place, 'Clinic', reason: 'saving the same sheet again keeps it too');
    await SyncService(store).syncNow();
    expect(store.appointments.single.place, 'Clinic');
    expect(store.appointments.single.notes, 'Bring the book');
  });

  test('an edit of an entry deleted on another phone goes away here too', () async {
    final (store, server, feed) = await synced();
    server.change(feed.id, 'deleted_at', '2026-10-13T20:00:00Z');
    await store.upsert(Entry(id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90, notes: 'Late'));
    await SyncService(store).syncNow();
    expect(store.entries, isEmpty);
    expect(store.outbox, isEmpty);
  });

  test("the server's version wins, even when this phone's clock is ahead", () async {
    final (store, _, feed) = await synced();
    final ahead = Entry(
        id: feed.id, type: feed.type, start: feed.start, end: feed.end, amountMl: 90, updatedAt: DateTime.utc(2030));
    await store.applyRemote([ahead], deletedIds: const {});
    final fromServer = entryFromApi({...entryToApi(feed), 'id': feed.id, 'amount_ml': 150, 'updated_at': '2026-10-13T20:00:00Z'})!;
    await store.applyRemote([fromServer], deletedIds: const {});
    expect(store.entries.single.amountMl, 150);
  });

  test('an appointment edit sends only the fields it changed', () async {
    final store = await newStore();
    final server = MergingServer();
    store.api = server.client(store);
    final visit = Appointment(id: 'a', kind: AppointmentKind.checkup, title: 'Check-up', start: testNow, updatedAt: testNow);
    await store.saveAppointment(visit);
    expect(store.outbox, {'a': saveAppointmentOp});
    await SyncService(store).syncNow();
    server.puts.clear();
    server.change('a', 'place', 'Clinic');
    await store.saveAppointment(Appointment(
        id: 'a', kind: AppointmentKind.checkup, title: 'Check-up', start: testNow, visitNotes: 'All fine', updatedAt: testNow));
    expect(store.outbox, {'a': '$saveAppointmentOp:visit_notes'});
    await SyncService(store).syncNow();
    expect(server.puts.single['fields'], ['visit_notes']);
    expect(store.appointments.single.place, 'Clinic');
    expect(store.appointments.single.visitNotes, 'All fine');
  });
}
