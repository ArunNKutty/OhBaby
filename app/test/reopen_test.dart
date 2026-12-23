import 'dart:convert';

import 'package:baby_feed_tracker/data/app_database.dart';
import 'package:baby_feed_tracker/data/drift_repository.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:drift/native.dart';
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
          if (path.endsWith('/appointments')) return ok({'appointments': [], 'sync_token': 0});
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
}
