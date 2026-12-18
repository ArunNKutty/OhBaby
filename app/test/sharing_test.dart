import 'dart:convert';
import 'dart:typed_data';

import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/entry_codec.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

/// A server that keeps one photo, for the account's own baby or a family's.
class PhotoServer {
  String? photo;
  int version = 0;
  bool team = false;
  int puts = 0;

  ApiClient client(FeedingStore store) => ApiClient(httpClient: MockClient((req) async {
        http.Response json(Object data) => http.Response(jsonEncode(data), 200);
        final path = req.url.path;
        if (path == '/v1/babies') {
          return json({
            'babies': [
              {'id': team ? 'family-baby' : store.babyId, 'name': 'Bea', 'role': team ? 'partner' : 'owner', 'can_edit': true},
            ],
          });
        }
        if (path.endsWith('/photo')) {
          if (req.method == 'PUT') {
            puts++;
            photo = (jsonDecode(req.body) as Map<String, dynamic>)['photo'] as String?;
            return json({'version': ++version});
          }
          final same = req.url.queryParameters['have'] == '$version';
          return json({'photo': same ? null : photo, 'version': version});
        }
        if (path.endsWith('/entries')) return json({'entries': [], 'sync_token': 0});
        if (path.endsWith('/appointments')) return json({'appointments': [], 'sync_token': 0});
        return json({});
      }));
}

void main() {
  test('a pulled entry keeps its instant, whatever offset it was logged at', () {
    for (final offset in [-330, 0, 60, 330]) {
      final e = entryFromApi({
        'id': 'e',
        'type': 'formula',
        'start_utc': '2026-12-18T19:00:00Z',
        'end_utc': '2026-12-18T19:00:00Z',
        'utc_offset_min': offset,
      })!;
      expect(e.type, EntryType.bottle);
      expect(e.start.toUtc(), DateTime.utc(2026, 12, 18, 19), reason: 'offset $offset');
      expect(e.start.isUtc, isFalse); // Shown in the phone's zone.
      expect(entryToApi(e)['start_utc'], '2026-12-18T19:00:00.000Z');
    }
  });

  Future<(FeedingStore, PhotoServer, SyncService)> setUpPhoto() async {
    final store = await newStore();
    final server = PhotoServer();
    store.api = server.client(store);
    return (store, server, SyncService(store));
  }

  final bytes = Uint8List.fromList([1, 2, 3]);

  test('the photo goes to the server and on to the family', () async {
    final (store, server, sync) = await setUpPhoto();
    await store.setBabyPhoto(bytes);
    await sync.syncNow();
    expect(server.photo, base64Encode(bytes));
    await sync.syncNow();
    expect(server.puts, 1);

    final (member, other, memberSync) = await setUpPhoto();
    other
      ..team = true
      ..photo = server.photo
      ..version = server.version;
    await memberSync.syncNow();
    expect(member.babyPhoto, bytes);
    expect(other.puts, 0);

    other
      ..photo = null
      ..version = 2;
    await memberSync.syncNow();
    expect(member.babyPhoto, isNull);
  });

  test("a photo added before sharing is sent by the owner, not by a member", () async {
    final (store, server, sync) = await setUpPhoto();
    await store.setBabyPhoto(bytes);
    await store.markPhotoSynced(0); // As an older version left it: never sent.
    await sync.syncNow();
    expect(server.photo, base64Encode(bytes));

    final (member, other, memberSync) = await setUpPhoto();
    other.team = true;
    await memberSync.syncNow(); // Moves to the family's baby.
    await member.setBabyPhoto(bytes);
    await member.markPhotoSynced(0);
    await memberSync.syncNow();
    expect(other.puts, 0);
  });
}
