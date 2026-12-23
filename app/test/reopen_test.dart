import 'dart:async';
import 'dart:convert';

import 'package:baby_feed_tracker/data/app_database.dart';
import 'package:baby_feed_tracker/data/drift_repository.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/main.dart';
import 'package:baby_feed_tracker/models/appointment.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/entry_codec.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// A server that keeps entries the way the real one does: every change gets
/// the next number, and a list answers only what changed after `since`.
class _Server {
  final rows = <String, Map<String, dynamic>>{};
  final changeOf = <String, int>{};
  int changes = 0;
  String baby = '';
  int unauthorized = 0;
  final pulls = <String>[];
  final appointmentPulls = <String>[];
  final visits = <String, Map<String, dynamic>>{};
  final visitChange = <String, int>{};

  ApiClient client(FeedingStore store) => ApiClient(
        base: 'http://api.test',
        httpClient: MockClient((req) async {
          http.Response ok(Object data) => http.Response(jsonEncode(data), 200);
          final path = req.url.path;
          if (unauthorized > 0 && path != '/v1/auth/refresh') {
            unauthorized--;
            return http.Response('{}', 401);
          }
          if (path == '/v1/auth/refresh') return ok({'access_token': 'renewed', 'refresh_token': 'next'});
          if (path == '/v1/babies') return ok({'babies': [if (baby.isNotEmpty) {'id': baby, 'name': 'My baby', 'role': 'owner'}]});
          if (path.endsWith('/entries') && req.method == 'GET') {
            final after = int.parse(req.url.queryParameters['since'] ?? '0');
            pulls.add('${req.url.queryParameters['since']}');
            return ok({
              'entries': [for (final e in rows.entries) if (changeOf[e.key]! > after) e.value],
              'sync_token': changes,
            });
          }
          if (path.endsWith('/appointments') && req.method == 'GET') {
            final after = int.parse(req.url.queryParameters['since'] ?? '0');
            appointmentPulls.add('${req.url.queryParameters['since']}');
            return ok({
              'appointments': [for (final e in visits.entries) if (visitChange[e.key]! > after) e.value],
              'sync_token': changes,
            });
          }
          if (req.method == 'PUT' && path.contains('/appointments/')) {
            final id = path.split('/').last;
            visits[id] = {...jsonDecode(req.body) as Map<String, dynamic>, 'id': id, 'deleted': false};
            visitChange[id] = ++changes;
            return ok(visits[id]!);
          }
          if (path.endsWith('/photo')) return ok({'photo': null, 'version': 0});
          if (req.method == 'POST' && path == '/v1/babies') {
            baby = (jsonDecode(req.body) as Map<String, dynamic>)['id'] as String;
            return ok({});
          }
          final id = path.split('/').last;
          if (req.method == 'PUT' && path.contains('/entries/')) {
            rows[id] = {...jsonDecode(req.body) as Map<String, dynamic>, 'id': id};
            changeOf[id] = ++changes;
            return ok(rows[id]!);
          }
          return ok({});
        }),
      );
}

/// Storage that can fail to store a pull, or log out while it is being stored.
class _PullRepository extends DriftFeedingRepository {
  _PullRepository(super.db);
  bool failNext = false;
  void Function()? whileStoring;

  @override
  Future<void> storeEntries(List<Entry> upserts, Set<String> deletes) {
    if (failNext) {
      failNext = false;
      throw StateError('disk full');
    }
    final done = super.storeEntries(upserts, deletes);
    whileStoring?.call();
    return done;
  }
}

void main() {
  /// One "app run": the store the app builds at start, over the same storage.
  Future<FeedingStore> open(AppDatabase db, _Server server) async {
    final store = FeedingStore(storageReady: false)..now = () => testNow;
    final sync = SyncService(store);
    store
      ..api = server.client(store)
      ..performSync = sync.syncNow;
    await store.attachPersistentStorage(() async => DriftFeedingRepository(db));
    return store;
  }

  test('an entry added in one run is still there in the next, whatever the syncs did', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();

    var store = await open(db, server);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await SyncService(store).syncNow();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 90));
    await SyncService(store).syncNow();
    expect(store.entries, hasLength(1));

    // Close the app, open it again some time later.
    store = await open(db, server);
    expect(store.entries, hasLength(1), reason: 'right after opening');
    await SyncService(store).syncNow();
    expect(store.entries, hasLength(1), reason: 'after the first sync');
    await SyncService(store).syncNow();
    expect(store.entries, hasLength(1), reason: 'after the next sync');
  });

  test('a phone whose sync position is ahead of its log gets the entry back at the next launch', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    var store = await open(db, server);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await SyncService(store).syncNow();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 90));
    await SyncService(store).syncNow();
    expect(server.rows, hasLength(1));

    // However it came about: the log here lost the entry while the position
    // is past it, so asking for "what changed since" never brings it back.
    await db.delete(db.entries).go();
    await db.into(db.metaEntries).insertOnConflictUpdate(MetaEntriesCompanion.insert(key: 'sync_token_v2', value: '9999'));

    store = await open(db, server);
    expect(store.entries, isEmpty);
    server.pulls.clear();
    await SyncService(store).syncNow();
    expect(server.pulls, ['0']);
    expect(store.entries, hasLength(1));
    expect(store.syncToken, '${server.changes}');
  });

  test('the log is downloaded whole once an hour while the app stays open, not at every sync', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final clock = TestClock();
    final store = FeedingStore(storageReady: false)..now = () => clock.now;
    store.api = server.client(store);
    await store.attachPersistentStorage(() async => DriftFeedingRepository(db));
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    final sync = SyncService(store);

    await sync.syncNow();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 90));
    await sync.syncNow();
    clock.advance(const Duration(minutes: 59));
    await sync.syncNow();
    expect(server.pulls, ['0', '0', '${server.changes}'], reason: 'only the first sync downloaded everything');

    clock.advance(const Duration(minutes: 2));
    await sync.syncNow();
    expect(server.pulls.last, '0');
    await sync.syncNow();
    expect(server.pulls.last, '${server.changes}');
  });

  test('a failed sync does not count as the launch download', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final store = await open(db, server);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    server.unauthorized = 100;
    await SyncService(store).syncNow();
    expect(store.fullPullDue(), isTrue);
  });

  test('the appointments are downloaded whole at launch too', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    var store = await open(db, server);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await SyncService(store).syncNow();
    await store.saveAppointment(Appointment(id: 'a', kind: AppointmentKind.checkup, title: 'Check-up', start: testNow, updatedAt: testNow));
    await SyncService(store).syncNow();
    expect(server.visits, hasLength(1));

    await db.delete(db.appointments).go();
    await db.into(db.metaEntries).insertOnConflictUpdate(MetaEntriesCompanion.insert(key: 'appointments_sync_token', value: '9999'));
    store = await open(db, server);
    expect(store.appointments, isEmpty);
    server.appointmentPulls.clear();
    await SyncService(store).syncNow();
    expect(server.appointmentPulls, ['0']);
    expect(store.appointments.single.title, 'Check-up');
  });

  test('a full download leaves alone what still waits to be sent, and what is already here', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final store = await open(db, server);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await SyncService(store).syncNow();
    await store.upsert(entry(EntryType.bottle, testNow, ml: 90));
    await store.upsert(entry(EntryType.diaper, testNow, diaper: DiaperKind.wet));
    await SyncService(store).syncNow();
    final bottle = store.entries.firstWhere((e) => e.type == EntryType.bottle);

    // An edit made here while the download is on its way waits in the outbox.
    store.performSync = null;
    await store.upsert(Entry(id: bottle.id, type: bottle.type, start: bottle.start, end: bottle.end, amountMl: 120));
    expect(store.outbox, hasLength(1));
    final fromServer = server.rows.values.map((r) => entryFromApi(r)!).toList();
    await store.applyRemote(fromServer, deletedIds: const {});
    expect(store.entries.firstWhere((e) => e.id == bottle.id).amountMl, 120);
    expect(store.entries, hasLength(2));
    final disk = await DriftFeedingRepository(db).load();
    expect(disk.entries.firstWhere((e) => e.id == bottle.id).amountMl, 120);
  });

  test('a log out while the download is being stored leaves nothing behind', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final store = await open(db, server);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    final rows = [for (var i = 0; i < 200; i++) entry(EntryType.diaper, testNow.add(Duration(minutes: i)), diaper: DiaperKind.wet, title: '$i')];
    final storing = store.applyRemote(rows, deletedIds: const {});
    await store.signOutLocal();
    expect(await storing, isFalse);
    expect(store.entries, isEmpty);
    expect((await DriftFeedingRepository(db).load()).entries, isEmpty);
  });

  testWidgets('coming back to the app syncs at once', (tester) async {
    final store = await newStore();
    var syncs = 0;
    store.performSync = () async => syncs++;
    await tester.pumpWidget(BabyFeedTrackerApp(store: store, backgroundTasks: true, splashDuration: Duration.zero));
    await tester.pumpAndSettle();
    final atOpen = syncs;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    expect(syncs, atOpen);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(syncs, atOpen + 1);
    await tester.pumpWidget(const SizedBox());
  });

  /// An entry the server has, as the server sends it.
  void serverHas(_Server server, Entry e) {
    server.rows[e.id] = {...entryToApi(e), 'id': e.id};
    server.changeOf[e.id] = ++server.changes;
  }

  test('a pull that could not be stored is applied by the next one, not skipped', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final repo = _PullRepository(db);
    final store = FeedingStore(storageReady: false)..now = () => testNow;
    store
      ..api = server.client(store)
      ..performSync = SyncService(store).syncNow;
    await store.attachPersistentStorage(() async => repo);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await SyncService(store).syncNow();
    serverHas(server, entry(EntryType.bottle, testNow, ml: 90));

    repo.failNext = true;
    await SyncService(store).syncNow();
    expect(store.entries, isEmpty, reason: 'what was not stored is not shown as stored');
    expect(store.syncToken, isNot('${server.changes}'));

    await SyncService(store).syncNow();
    expect(store.entries, hasLength(1));
    expect((await DriftFeedingRepository(db).load()).entries, hasLength(1));
  });

  test('a log out while a pull is stored does not leave the old position behind', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final repo = _PullRepository(db);
    final store = FeedingStore(storageReady: false)..now = () => testNow;
    store
      ..api = server.client(store)
      ..performSync = SyncService(store).syncNow;
    await store.attachPersistentStorage(() async => repo);
    await store.rememberSession(accessToken: 'access', refreshToken: 'refresh', userId: 'user-1', email: 'parent@example.com');
    await SyncService(store).syncNow();
    serverHas(server, entry(EntryType.bottle, testNow, ml: 90));

    repo.whileStoring = () => unawaited(store.signOutLocal());
    await SyncService(store).syncNow();
    await pumpEventQueue();
    expect(store.entries, isEmpty);
    expect(store.syncToken, isNull);
    final disk = await DriftFeedingRepository(db).load();
    expect(disk.entries, isEmpty);
    expect(disk.meta['sync_token_v2'], isNull);
  });

  test("a deleted entry is removed from the device, and an unknown one is ignored", () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final server = _Server();
    final store = await open(db, server);
    store.performSync = null;
    final a = entry(EntryType.bottle, testNow, ml: 90);
    final b = entry(EntryType.diaper, testNow, diaper: DiaperKind.wet);
    await store.upsert(a);
    await store.upsert(b);
    await store.applyRemote(const [], deletedIds: {a.id, 'never-seen'});
    expect(store.entries.map((e) => e.id), [b.id]);
    expect((await DriftFeedingRepository(db).load()).entries.map((e) => e.id), [b.id]);
  });
}
