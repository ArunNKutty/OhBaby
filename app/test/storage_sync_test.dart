import 'package:baby_feed_tracker/data/app_database.dart';
import 'package:baby_feed_tracker/data/drift_repository.dart';
import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Future<int> syncsAfterOpening({required bool signedIn}) async {
  final saved = MemoryFeedingRepository();
  if (signedIn) await saved.setMeta('access_token', 'token');
  final store = FeedingStore(storageReady: false);
  var syncs = 0;
  store.performSync = () async => syncs++;
  // The app asks for a sync at launch, before the saved sign-in is read.
  expect(store.signedIn, isFalse);
  await store.attachPersistentStorage(() async => saved);
  await pumpEventQueue();
  return syncs;
}

void main() {
  test('a signed-in phone syncs as soon as its saved data is read', () async {
    expect(await syncsAfterOpening(signedIn: true), 1);
  });

  test('a signed-out phone does not sync after its saved data is read', () async {
    expect(await syncsAfterOpening(signedIn: false), 0);
  });

  test('a pull is stored on the device in one go', () async {
    final db = AppDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    final store = FeedingStore(repository: DriftFeedingRepository(db));
    await store.load();
    final old = entry(EntryType.bottle, testNow, ml: 30);
    final kept = entry(EntryType.bottle, testNow.add(const Duration(minutes: 1)), ml: 60);
    await store.applyRemote([old, kept], deletedIds: const {});
    final changed = entry(EntryType.bottle, kept.start, ml: 90);
    await store.applyRemote([changed], deletedIds: {old.id});
    final saved = (await DriftFeedingRepository(db).load()).entries;
    expect([for (final e in saved) (e.id, e.amountMl)], [(kept.id, 90)]);
    expect(store.entries.map((e) => e.amountMl), [90]);
  });
}
