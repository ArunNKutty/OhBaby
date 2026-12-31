import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import '../data/feeding_store.dart';
import '../models/appointment.dart';
import '../models/entry.dart';
import '../models/family.dart';
import '../platform/browser.dart';
import 'api_client.dart';
import 'entry_codec.dart';

class SyncService {
  SyncService(this.store);

  final FeedingStore store;
  bool _running = false;
  bool _again = false;

  /// The people invited to the baby. A member sees who joined; the owner also
  /// sees the pending invites.
  Future<List<FamilyInvite>> family() async {
    final res = await _authed(store.api!, 'GET', '/v1/babies/${store.babyId}/invites');
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    return (data['invites'] as List).cast<Map<String, dynamic>>().map(FamilyInvite.fromJson).toList();
  }

  Future<FamilyInvite> invite(String name, String relationship, bool canEdit) async {
    final res = await _authed(store.api!, 'POST', '/v1/babies/${store.babyId}/invites', body: {
      'name': name,
      'relationship': relationship,
      'can_edit': canEdit,
    });
    return FamilyInvite.fromJson(jsonDecode(res.body) as Map<String, dynamic>);
  }

  Future<void> revokeInvite(String id) async {
    await _authed(store.api!, 'DELETE', '/v1/babies/${store.babyId}/invites/$id');
  }

  Future<void> saveDisplayName(String displayName) async {
    final api = store.api;
    if (api == null || !store.signedIn) return;
    await _authed(api, 'PATCH', '/v1/me', body: {'display_name': displayName});
    await store.setUserProfile(displayName: displayName);
  }

  /// Writes the relationship for the current baby. The baby must already exist on the server.
  Future<void> saveMembershipRelationship(String relationship) async {
    final api = store.api;
    final babyId = store.babyId;
    if (api == null || babyId.isEmpty) return;
    await _authed(api, 'PATCH', '/v1/me', body: {'relationship': relationship, 'baby_id': babyId});
    await store.setUserProfile(relationship: relationship);
  }

  /// Joins the family, and then this phone shows its baby: the same sync that
  /// runs every minute makes the switch, here and now. Returns whether it did;
  /// without a connection it happens at the next sync.
  /// [relationship] is who they say they are, in place of what the inviter chose.
  Future<bool> acceptInvite(String code, {required String relationship}) async {
    final res = await _authed(store.api!, 'POST', '/v1/invites/accept', body: {'code': code});
    final baby = (jsonDecode(res.body) as Map<String, dynamic>)['id'];
    // Not through _authed: a sync may switch to the family's baby meanwhile. If
    // this fails, opening the invite again is safe and tries it again.
    await store.api!.updateProfile(store.accessToken!, relationship: relationship, babyId: baby as String);
    // A sync that is running may not know about the new member yet.
    await syncAfterRunning();
    await store.setUserProfile(relationship: relationship);
    return store.onTeam;
  }

  /// A sync asked for while one runs returns at once, so wait for that one first.
  Future<void> syncAfterRunning() async {
    for (var i = 0; store.syncing && i < 300; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    await (store.performSync ?? syncNow)();
  }

  Future<void> syncNow() async {
    final api = store.api;
    if (api == null || !store.signedIn || store.needsSignIn) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    _again = false;
    var done = false;
    store.setSyncing(true);
    try {
      await _ensureBaby(api);
      // None of these needs another's answer, so they go at once. Each sends
      // before it asks, and a failure still waits for the rest to end.
      await Future.wait([
        _sendInterest(api),
        _push(api).then((_) => _pull(api)),
        _pushAppointments(api).then((_) => _pullAppointments(api)),
        _syncPhoto(api),
        flushEvents(), // Usage events never fail a sync.
      ]);
      store.setSyncResult(at: DateTime.now());
      done = true;
    } on ApiException catch (e) {
      store.track('sync_failed', {'reason': _reason(e)});
      if (store.needsSignIn) return;
      store.setSyncResult(
        error: "Couldn't sync just now. Everything is still saved on this device.",
      );
    } catch (_) {
      store.track('sync_failed', {'reason': 'network'});
      store.setSyncResult(
        error: "Couldn't reach the backup server. Everything is still saved on this device.",
      );
    } finally {
      _running = false;
      store.setSyncing(false);
    }
    // Something changed while this ran and may have missed it. After a failure
    // the timer tries again instead.
    if (done && _again) await syncNow();
  }

  Future<void> _sendInterest(ApiClient api) async {
    if (!interestPending) return;
    try {
      await _authed(api, 'POST', '/v1/interest', ok: const {204});
      finishInterest();
    } on ApiException {
      // It must not hold up the log. The next sync tries again.
    }
  }

  Future<void> flushEvents() async {
    final api = store.api;
    if (api == null) return;
    try {
      await _flushEvents(api);
    } catch (_) {
      // The queue stays on the device until the next flush.
    }
  }

  String _reason(ApiException e) {
    if (e.status == 401) return 'unauthorized';
    if (e.status != null) return 'server';
    return 'network';
  }

  Future<http.Response> _authed(
    ApiClient api,
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Set<int> ok = const {200},
  }) async {
    // Logging out gives the store a new baby. An answer that comes in after that
    // belongs to the old account and must not be stored.
    final baby = store.babyId;
    void checkStillSignedIn() {
      if (store.babyId != baby) throw ApiException('Signed out during the sync.');
    }

    Future<http.Response> once(String token) async {
      final req = http.Request(method, api.uri(path, query));
      req.headers['Authorization'] = 'Bearer $token';
      if (body != null) {
        req.headers['Content-Type'] = 'application/json';
        req.body = jsonEncode(body);
      }
      final res = await api.send(req, ok: ok);
      checkStillSignedIn();
      return res;
    }

    var token = store.accessToken;
    if (store.needsSignIn || token == null || token.isEmpty) {
      throw ApiException('Sign in again to sync.', status: 401);
    }
    try {
      try {
        return await once(token);
      } on ApiException catch (e) {
        checkStillSignedIn();
        final refresh = store.refreshToken;
        if (e.status != 401 || refresh == null || store.needsSignIn) rethrow;
        if (token == store.accessToken) {
          final session = await api.refresh(refresh);
          checkStillSignedIn();
          if (token == store.accessToken) {
            await store.updateAccessToken(session.accessToken, session.refreshToken);
          }
        }
      }
      checkStillSignedIn();
      token = store.accessToken!;
      return await once(token);
    } on ApiException catch (e) {
      if (e.status == 401 && store.babyId == baby && store.accessToken == token) {
        store.requireSignIn();
      }
      rethrow;
    }
  }

  Future<void> _ensureBaby(ApiClient api) async {
    // An account that already has a baby keeps using it, so a new device or a
    // fresh sign-in loads that log instead of starting an empty one.
    final res = await _authed(api, 'GET', '/v1/babies');
    final babies = ((jsonDecode(res.body) as Map<String, dynamic>)['babies'] as List<dynamic>? ?? const [])
        .cast<Map<String, dynamic>>();
    // A family the account joined is its baby: everyone in it shares one log.
    final team = babies.where((b) => b['role'] == 'partner').firstOrNull;
    if (team != null && team['id'] != store.babyId) {
      // Anything on this phone not yet sent belongs to the account's own baby.
      // Send it while that is still the baby, then show the family's. A change
      // made meanwhile is sent too: the switch waits until nothing is left.
      if (!store.onTeam) {
        var onServer = babies.any((b) => b['id'] == store.babyId);
        final own = babies.where((b) => b['role'] == 'owner').firstOrNull;
        if (!onServer && own != null) {
          // The account has a baby already: the unsent changes follow it.
          await store.adoptBaby(own['id'] as String, own['name'] as String? ?? '', birthDate: own['birth_date'] as String?);
          onServer = true;
        }
        if (!onServer && (store.outbox.isNotEmpty || store.babyDirty)) {
          // The baby the unsent changes belong to is not on the server yet.
          await _authed(api, 'POST', '/v1/babies', body: {
            'id': store.babyId,
            'name': store.babyName,
            if (store.birthDate != null) 'birth_date': _isoDate(store.birthDate!),
            if (store.membershipRelationship.isNotEmpty) 'relationship': store.membershipRelationship,
          });
          await store.markBabySynced();
        } else if (onServer && store.babyDirty) {
          await _patchBaby(api);
        }
        for (var i = 0; i < 3 && store.outbox.isNotEmpty; i++) {
          await _push(api);
          await _pushAppointments(api);
        }
        if (store.outbox.isNotEmpty) return; // Try again at the next sync.
      }
      await store.switchBaby(team['id'] as String, team['name'] as String? ?? '',
          birthDate: team['birth_date'] as String?, team: true, canEdit: team['can_edit'] != false);
      return;
    }
    if (team == null && store.onTeam) {
      // Access to the family ended: back to the account's own baby, or a new one.
      final own = babies.firstOrNull;
      await store.switchBaby(own?['id'] as String? ?? store.newId(), own?['name'] as String? ?? '',
          birthDate: own?['birth_date'] as String?, team: false);
    }
    final mine = babies.where((b) => b['id'] == store.babyId).firstOrNull;
    if (mine == null && babies.isNotEmpty) {
      final first = babies.first;
      await store.adoptBaby(first['id'] as String, first['name'] as String? ?? '',
          birthDate: first['birth_date'] as String?);
      return;
    }
    if (mine == null) {
      await _authed(api, 'POST', '/v1/babies', body: {
        'id': store.babyId,
        'name': store.babyName,
        if (store.birthDate != null) 'birth_date': _isoDate(store.birthDate!),
        if (store.membershipRelationship.isNotEmpty) 'relationship': store.membershipRelationship,
      });
      await store.markBabySynced();
      return;
    }
    await store.setBabyAccess(team: mine['role'] == 'partner', canEdit: mine['can_edit'] != false);
    if (store.babyDirty && store.canEdit) {
      await _patchBaby(api);
    } else {
      await store.applyBabyFromServer(
        name: mine['name'] as String? ?? '',
        birthDate: mine['birth_date'] as String?,
      );
      if (store.babyDirty) await store.markBabySynced(); // A viewer's change is never sent.
    }
  }

  Future<void> _patchBaby(ApiClient api) async {
    await _authed(api, 'PATCH', '/v1/babies/${store.babyId}', body: {
      'name': store.babyName,
      // Left out when unknown here: null would erase the one a family member added.
      if (store.birthDate != null) 'birth_date': _isoDate(store.birthDate!),
    });
    await store.markBabySynced();
  }

  String _isoDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _push(ApiClient api) async {
    // [store.outbox] is a copy, so each op is read again at its turn: a delete
    // or an edit made while an earlier one was sent replaces what was waiting.
    for (final id in store.outbox.keys) {
      final op = store.outbox[id];
      if (op == null || (op != 'delete' && !isEntryUpsert(op))) continue;
      final path = '/v1/babies/${store.babyId}/entries/$id';
      try {
        if (op == 'delete') {
          await _authed(api, 'DELETE', path, ok: const {200, 404});
          await store.ackOutbox(id);
          continue;
        }
        Entry? stored() => store.entries.where((e) => e.id == id).firstOrNull;
        final sent = stored();
        if (sent == null) {
          await store.ackOutbox(id);
          continue;
        }
        final res = await _authed(api, 'PUT', path, body: {
          ...entryToApi(sent),
          if (opFields(op) case final fields?) 'fields': fields,
        });
        // Changed again while it was on its way: only what changed since waits.
        if (stored() case final edited when !identical(edited, sent)) {
          if (edited != null) await store.sendOnlyChangedSince(id, 'upsert', changedEntryFields(sent, edited));
          continue;
        }
        await store.ackOutbox(id);
        // What the server keeps: this edit merged with other phones', or the
        // delete that reached it first.
        final row = jsonDecode(res.body);
        if (row is! Map<String, dynamic>) continue;
        if (row['deleted_at'] != null) {
          await store.applyRemote(const [], deletedIds: {id});
          continue;
        }
        final kept = row['id'] == id ? entryFromApi(row) : null;
        if (kept != null) await store.applyRemote([kept], deletedIds: const {});
      } on ApiException catch (e) {
        if (!_refused(e)) rethrow;
        await store.ackOutbox(id);
        await store.applyRemote(const [], deletedIds: {id});
        await store.setSyncToken('0'); // The pull brings back what the server has.
      }
    }
  }

  Future<void> _pull(ApiClient api) async {
    final since = store.syncToken ?? '0';
    final res = await _authed(
      api,
      'GET',
      '/v1/babies/${store.babyId}/entries',
      query: {'since': since},
    );
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final rows = (json['entries'] as List<dynamic>? ?? const []);
    final remote = <Entry>[];
    final deleted = <String>{};
    for (final row in rows) {
      final map = row as Map<String, dynamic>;
      if (map['deleted_at'] != null) {
        deleted.add(map['id'] as String);
      } else {
        final entry = entryFromApi(map);
        if (entry != null) remote.add(entry);
      }
    }
    await store.applyRemote(remote, deletedIds: deleted);
    final token = json['sync_token'];
    if (token != null) await store.setSyncToken(token.toString());
  }

  /// View only now (403), or a record of another baby (409): sending it again
  /// never works, and keeping it would stop every later sync.
  bool _refused(ApiException e) => e.status == 403 || e.status == 409;

  Future<void> _pushAppointments(ApiClient api) async {
    for (final id in store.outbox.keys) {
      final op = store.outbox[id];
      if (op == null) continue;
      final path = '/v1/babies/${store.babyId}/appointments/$id';
      try {
      if (op.startsWith(deleteAppointmentOp)) {
        final res = await _authed(api, 'DELETE', path,
            query: {'at': op.substring(deleteAppointmentOp.length)}, ok: const {200, 404});
        await store.applyAppointments([
          if (res.statusCode == 200) jsonDecode(res.body) as Map<String, dynamic>,
        ], sent: id);
      } else if (isAppointmentSave(op)) {
        Appointment? stored() => store.appointments.where((a) => a.id == id).firstOrNull;
        final sent = stored();
        if (sent == null) continue; // Deleted since the loop began: the next sync sends that.
        final res = await _authed(api, 'PUT', path, body: {
          ...sent.toJson(),
          if (opFields(op) case final fields?) 'fields': fields,
        });
        // Changed again while it was on its way: only what changed since waits.
        if (stored() case final edited when !identical(edited, sent)) {
          if (edited != null) await store.sendOnlyChangedSince(id, saveAppointmentOp, edited.changedFields(sent));
          continue;
        }
        // The server answers with what it keeps: this edit merged with other phones'.
        await store.applyAppointments([jsonDecode(res.body) as Map<String, dynamic>], sent: id);
      }
      } on ApiException catch (e) {
        if (!_refused(e)) rethrow;
        await store.applyAppointments([{'id': id, 'deleted': true}], sent: id, syncToken: '0');
      }
    }
  }

  Future<void> _pullAppointments(ApiClient api) async {
    final res = await _authed(
      api,
      'GET',
      '/v1/babies/${store.babyId}/appointments',
      query: {'since': store.appointmentsSyncToken},
    );
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    await store.applyAppointments(
      (json['appointments'] as List<dynamic>).cast<Map<String, dynamic>>(),
      syncToken: '${json['sync_token']}',
    );
  }

  Future<void> _syncPhoto(ApiClient api) async {
    final path = '/v1/babies/${store.babyId}/photo';
    Future<void> send() async {
      final sent = store.babyPhoto;
      try {
        final res = await _authed(api, 'PUT', path, body: {'photo': sent == null ? null : base64Encode(sent)});
        // Changed again while it was on its way: the new photo still waits.
        if (!identical(store.babyPhoto, sent)) return;
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        await store.markPhotoSynced((json['version'] as num?)?.toInt() ?? 0);
      } on ApiException catch (e) {
        if (!_refused(e)) rethrow;
        await store.markPhotoSynced(-1); // The next sync brings back the server's.
      }
    }

    if (store.photoDirty && store.canEdit) return send();
    final res = await _authed(api, 'GET', path, query: {'have': '${max(store.photoVersion, 0)}'});
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final version = (json['version'] as num?)?.toInt() ?? 0;
    if (store.photoDirty && store.canEdit) return; // Changed meanwhile.
    if (version != store.photoVersion) {
      final photo = json['photo'] as String?;
      await store.applyPhotoFromServer(photo == null ? null : base64Decode(photo), version);
    } else if (version == 0 && store.babyPhoto != null && !store.onTeam) {
      await send(); // Added before photos were shared, so only this phone has it.
    }
  }

  Future<void> _flushEvents(ApiClient api) async {
    final batch = store.takeEvents(50);
    if (batch.isEmpty) return;
    final body = {
      'events': [
        for (final event in batch)
          {
            'event_id': event['event_id'],
            'name': event['name'],
            'client_ts': event['client_ts'],
            'anon_id': store.anonId,
            'session_id': store.sessionId,
            'platform': 'web',
            'app_version': '0.1.0',
            'props': event['props'] ?? const {},
          },
      ],
    };
    final req = http.Request('POST', api.uri('/v1/events'));
    req.headers['Content-Type'] = 'application/json';
    if (store.accessToken != null) {
      req.headers['Authorization'] = 'Bearer ${store.accessToken}';
    }
    req.body = jsonEncode(body);
    await api.send(req);
    await store.ackEvents([for (final event in batch) event['event_id'] as String]);
  }
}
