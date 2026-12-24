import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:flutter_test/flutter_test.dart';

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
}
