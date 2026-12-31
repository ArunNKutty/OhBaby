import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import '../models/appointment.dart';
import '../models/entry.dart';
import '../models/live_timer.dart';
import '../models/trends.dart';
import '../sync/api_client.dart';
import '../sync/entry_codec.dart';
import 'feeding_repository.dart';
import 'memory_repository.dart';

/// Outbox operations for appointments. Entries use 'upsert' and 'delete'.
/// A delete is followed by its time: "appointment_delete:2026-12-13T10:00:00Z".
const saveAppointmentOp = 'appointment_save';
const deleteAppointmentOp = 'appointment_delete:';

/// An edit of a record the server has lists the fields it changed, as in
/// "upsert:notes" or "appointment_save:title,place", so the server keeps what
/// another phone changed in the others. Without a list the whole record goes.
bool isEntryUpsert(String op) => op == 'upsert' || op.startsWith('upsert:');
bool isAppointmentSave(String op) => op == saveAppointmentOp || op.startsWith('$saveAppointmentOp:');

/// The fields a save sends, or null for the whole record.
List<String>? opFields(String op) {
  final i = op.indexOf(':');
  return i < 0 ? null : op.substring(i + 1).split(',');
}

/// The op for an edit of [changed] (null: everything) while [pending] waits to
/// be sent. Null when there is nothing to send.
String? _editOp(String save, String? pending, Set<String>? changed) {
  if (changed == null || pending == save) return save;
  final fields = {...?(pending == null ? null : opFields(pending)), ...changed};
  if (fields.isEmpty) return pending;
  return '$save:${fields.join(',')}';
}

/// In-memory view of the log. Every change goes through the repository.
class FeedingStore extends ChangeNotifier {
  FeedingStore({FeedingRepository? repository, this.storageReady = true})
      : _repo = repository ?? MemoryFeedingRepository();

  FeedingRepository _repo;
  bool storageReady;
  bool _storageOpening = false;
  final List<Entry> _entries = [];
  final List<Appointment> _appointments = [];
  final Map<String, String> _outbox = {};
  final Map<String, String> _meta = {};
  final List<Map<String, dynamic>> _events = [];

  final String sessionId = const Uuid().v4();
  String _babyName = 'My baby';
  String _babyId = '';
  Uint8List? _babyPhoto;
  String? syncError;
  DateTime? lastSyncedAt;
  bool syncing = false;
  bool _needsSignIn = false;
  bool analyticsEnabled = false;
  ApiClient? api;
  Future<void> Function()? performSync;

  /// The clock, replaceable in tests.
  DateTime Function() now = DateTime.now;

  List<Entry> get entries => List.unmodifiable(_entries);

  /// Earliest first.
  List<Appointment> get appointments => List.unmodifiable(_appointments);
  String get babyName => _babyName;
  String get babyId => _babyId;

  /// The baby is a family's, and this account joined it by invitation.
  bool get onTeam => _meta['baby_team'] == '1';

  /// Whether this account may change the baby's log. A viewer can only look.
  bool get canEdit => _meta['baby_can_edit'] != '0';

  Uint8List? get babyPhoto => _babyPhoto;
  bool get signedIn => (_meta['access_token'] ?? '').isNotEmpty;
  bool get needsSignIn => _needsSignIn;
  String? get userId => _meta['user_id'];
  String? get userEmail => _meta['user_email'];
  String get userDisplayName => _meta['user_display_name'] ?? '';
  String get membershipRelationship => _meta['membership_relationship'] ?? '';
  bool get onboardingComplete => _meta['onboarding_complete'] == '1';
  String? get accessToken => _meta['access_token'];
  String? get refreshToken => _meta['refresh_token'];
  Map<String, String> get outbox => Map.unmodifiable(_outbox);
  // v2: phones that stored shifted times pull the whole log once more.
  String? get syncToken => _meta['sync_token_v2'];
  int get photoVersion => int.parse(_meta['photo_version'] ?? '0');

  /// The photo changed here and the server has not heard yet.
  bool get photoDirty => _meta['photo_dirty'] == '1';
  String get appointmentsSyncToken => _meta['appointments_sync_token'] ?? '0';

  /// The first appointment that is not over yet.
  Appointment? get nextAppointment => _appointments.where((a) => !a.isOver(now())).firstOrNull;

  /// The appointment for the banner on Today: the first one within a week that
  /// was not dismissed on this device.
  Appointment? get bannerAppointment {
    final at = now();
    final limit = at.add(const Duration(days: 7));
    return _appointments
        .where((a) => !a.isOver(at) && !a.start.isAfter(limit) && !_dismissedAppointments.contains(a.id))
        .firstOrNull;
  }

  List<String> get _dismissedAppointments => (_meta['dismissed_appointments'] ?? '').split(',');

  DateTime? get birthDate {
    final raw = _meta['baby_birth_date'];
    return raw == null || raw.isEmpty ? null : DateTime.tryParse(raw);
  }

  /// The name or birth date changed here and the server has not heard yet.
  bool get babyDirty => _meta['baby_dirty'] == '1';

  ThemeMode get themeMode => switch (_meta['appearance']) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };

  LiveTimer? get liveTimer {
    final raw = _meta['live_timer'];
    if (raw == null || raw.isEmpty) return null;
    try {
      return LiveTimer.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// When the baby fell asleep, while Sleep is being timed. Kept apart from
  /// [liveTimer] so a parent can pump during a nap.
  DateTime? get sleepSince => DateTime.tryParse(_meta['sleep_since'] ?? '')?.toLocal();

  Entry? _latest(bool Function(Entry e) test) {
    Entry? best;
    for (final e in _entries) {
      if (test(e) && (best == null || e.start.isAfter(best.start))) best = e;
    }
    return best;
  }

  Entry? get lastFeeding => _latest((e) => e.isFeed);

  /// The side the last breastfeed ended on.
  BreastSide? get lastEndSide => _latest((e) => e.type == EntryType.breast && e.endSide != null)?.endSide;

  /// The side to offer next: the other one from where the last feed ended.
  BreastSide get nextSide => lastEndSide == BreastSide.left ? BreastSide.right : BreastSide.left;

  /// The last bottle with an amount, for "Use last amount" and quick add.
  Entry? get lastBottle => _latest((e) => e.isBottle && e.amountMl > 0);

  /// Quick-add buttons closed on this phone, by [QuickAction.id].
  Set<String> get hiddenQuickAdd => {...(_meta['hidden_quick_add'] ?? '').split(',').where((id) => id.isNotEmpty)};

  /// The closed buttons that stay when the account or baby changes: an id with a
  /// name in it holds what was logged, which goes with them.
  String get _closedQuickAddToKeep => hiddenQuickAdd.where((id) => !id.contains(':')).join(',');

  Future<void> setQuickAddHidden(String id, bool hidden) async {
    final next = hiddenQuickAdd;
    hidden ? next.add(id) : next.remove(id);
    await _putMeta('hidden_quick_add', next.join(','));
    notifyListeners();
  }

  /// Trends cards closed on this phone, by [TrendCard.id].
  Set<String> get closedTrends => {...(jsonDecode(_meta['closed_trends'] ?? '[]') as List).cast<String>()};

  Future<void> setTrendClosed(String id, bool closed) async {
    final next = closedTrends;
    closed ? next.add(id) : next.remove(id);
    await _putMeta('closed_trends', jsonEncode([...next]));
    notifyListeners();
  }

  /// Opens drift/SQLite on web after the UI is already visible (memory-first).
  Future<void> attachPersistentStorage(Future<FeedingRepository> Function() open) async {
    if (_storageOpening || storageReady) return;
    _storageOpening = true;
    notifyListeners();
    try {
      final repo = await open();
      final stagedEntries = List<Entry>.from(_entries);
      final stagedAppointments = List<Appointment>.from(_appointments);
      final stagedOutbox = Map<String, String>.from(_outbox);
      _repo = repo;
      await load();
      for (final entry in stagedEntries) {
        if (_entries.any((e) => e.id == entry.id)) continue;
        await upsert(entry);
      }
      for (final appointment in stagedAppointments) {
        if (_appointments.any((a) => a.id == appointment.id)) continue;
        await saveAppointment(appointment);
      }
      for (final queued in stagedOutbox.entries) {
        if (_outbox.containsKey(queued.key)) continue;
        await _queue(queued.key, queued.value);
      }
    } catch (e) {
      setSyncResult(error: 'Saved entries could not be read yet. You can still log on this device.');
    } finally {
      storageReady = true;
      _storageOpening = false;
      notifyListeners();
    }
    // The launch sync ran before the sign-in was read from here and skipped.
    unawaited(_afterChange());
  }

  Future<void> load() async {
    final snap = await _repo.load();
    _entries
      ..clear()
      ..addAll(snap.entries);
    _appointments
      ..clear()
      ..addAll(snap.appointments)
      ..sort((a, b) => a.start.compareTo(b.start));
    _babyName = snap.babyName;
    _babyId = snap.babyId;
    _babyPhoto = snap.babyPhoto;
    _meta
      ..clear()
      ..addAll(snap.meta);
    _outbox
      ..clear()
      ..addAll(snap.outbox);
    analyticsEnabled = _meta['analytics_enabled'] == 'true';
    final rawQueue = _meta['analytics_queue'];
    _events.clear();
    if (rawQueue != null && rawQueue.isNotEmpty) {
      final list = jsonDecode(rawQueue) as List<dynamic>;
      _events.addAll(list.cast<Map<String, dynamic>>());
    }
    if ((_meta['anon_id'] ?? '').isEmpty) {
      await _putMeta('anon_id', const Uuid().v4());
    }
    notifyListeners();
  }

  String newId() => const Uuid().v4();
  String get anonId => _meta['anon_id'] ?? '';

  /// Saves [entry]. [base] is the version the edit started from, when that was
  /// a while ago: only the fields the user changed from it are sent and stored,
  /// so a change another phone made meanwhile is kept here and on the server.
  Future<void> upsert(Entry entry, {Entry? base}) async {
    final at = now();
    var stamped = entry.copyWith(updatedAt: at.toUtc(), utcOffsetMin: at.timeZoneOffset.inMinutes);
    final i = _entries.indexWhere((e) => e.id == stamped.id);
    final changed = i < 0 ? null : changedEntryFields(base ?? _entries[i], stamped);
    final op = i < 0 ? 'upsert' : _editOp('upsert', _outbox[stamped.id], changed);
    if (i >= 0 && op == null) return; // Nothing changed.
    if (i >= 0 && base != null && changed != null) {
      final mine = entryToApi(stamped);
      stamped = entryFromApi({
            ...entryToApi(_entries[i]),
            for (final field in changed) field: mine[field],
            'id': stamped.id,
            'updated_at': mine['updated_at'],
          }) ??
          stamped;
    }
    if (i >= 0) {
      _entries[i] = stamped;
    } else {
      _entries.add(stamped);
    }
    // With the entry, before the wait: a sync that answers meanwhile narrows
    // this op, and the narrowed op is the one stored below.
    if (op != null) _outbox[stamped.id] = op;
    await _repo.upsertEntry(stamped);
    final queued = _outbox[stamped.id];
    if (op != null && queued != null) await _repo.setOutbox(stamped.id, queued);
    notifyListeners();
    unawaited(_afterChange()); // Stored here: nobody waits for the backup.
  }

  Future<void> delete(String id) async {
    _entries.removeWhere((e) => e.id == id);
    await _repo.deleteEntry(id);
    await _queue(id, 'delete');
    notifyListeners();
    unawaited(_afterChange());
  }

  /// Returns once the appointment is stored here; the backup follows by itself.
  /// Throws when this device cannot store it.
  /// [base] is the version the edit started from, as for [upsert].
  Future<void> saveAppointment(Appointment appointment, {Appointment? base}) async {
    final before = _appointment(appointment.id);
    final changed = before == null ? null : appointment.changedFields(base ?? before);
    final op = changed == null ? saveAppointmentOp : _editOp(saveAppointmentOp, _outbox[appointment.id], changed);
    if (before != null && op == null) return; // Nothing changed.
    if (before != null && base != null) {
      final mine = appointment.toJson();
      appointment = Appointment.fromJson({
        ...before.toJson(),
        for (final field in changed!) field: mine[field],
        'updated_at': mine['updated_at'],
      });
    }
    await _storeAppointment(appointment.id, appointment, op: op);
    notifyListeners();
    unawaited(_afterChange());
  }

  Future<void> deleteAppointment(String id) async {
    await _storeAppointment(id, null, op: '$deleteAppointmentOp${now().toUtc().toIso8601String()}');
    notifyListeners();
    unawaited(_afterChange());
  }

  /// Hides the Today banner for this appointment, on this device only.
  Future<void> dismissAppointment(String id) async {
    await _putMeta('dismissed_appointments', [..._dismissedAppointments, id].join(','));
    notifyListeners();
  }

  /// Takes the server's versions, except where a change here is still waiting
  /// to be sent. [sent] is the id of a change the server has now. Stops when the
  /// user logs out halfway.
  Future<void> applyAppointments(Iterable<Map<String, dynamic>> rows, {String? sent, String? syncToken}) async {
    final baby = _babyId;
    if (sent != null) await ackOutbox(sent);
    for (final row in rows) {
      if (_babyId != baby) return;
      final id = row['id'] as String;
      if (_outbox.containsKey(id)) continue;
      await _storeAppointment(id, row['deleted'] == true ? null : Appointment.fromJson(row));
    }
    if (_babyId != baby) return;
    if (syncToken != null) await _putMeta('appointments_sync_token', syncToken);
    notifyListeners();
  }

  Appointment? _appointment(String id) => _appointments.where((a) => a.id == id).firstOrNull;

  /// Stores [next] under [id], or removes it when null. Memory changes first, so
  /// a sync that runs meanwhile sees the change, and goes back if the write fails.
  Future<void> _storeAppointment(String id, Appointment? next, {String? op}) async {
    void remember(Appointment? appointment, String? op) {
      _appointments.removeWhere((a) => a.id == id);
      if (appointment != null) {
        _appointments
          ..add(appointment)
          ..sort((a, b) => a.start.compareTo(b.start));
      }
      op == null ? _outbox.remove(id) : _outbox[id] = op;
    }

    final before = _appointment(id);
    final opBefore = _outbox[id];
    remember(next, op ?? opBefore);
    try {
      await (next == null ? _repo.deleteAppointment(id, op: op) : _repo.upsertAppointment(next, op: op));
    } catch (_) {
      remember(before, opBefore);
      rethrow;
    }
  }

  Future<void> setBabyName(String name) async {
    _babyName = name.trim().isEmpty ? 'My baby' : name.trim();
    await _putMeta('baby_name', _babyName);
    await _putMeta('baby_dirty', '1');
    notifyListeners();
    await _afterChange();
  }

  Future<void> setBirthDate(DateTime? date) async {
    await _putMeta('baby_birth_date', date == null ? '' : _isoDate(date));
    await _putMeta('baby_dirty', '1');
    notifyListeners();
    await _afterChange();
  }

  /// The server has the name and birth date now.
  Future<void> markBabySynced() => _putMeta('baby_dirty', '0');

  /// Takes the name and birth date the server has for this baby.
  Future<void> applyBabyFromServer({required String name, String? birthDate}) async {
    if (name.trim().isNotEmpty) {
      _babyName = name.trim();
      await _putMeta('baby_name', _babyName);
    }
    await _putMeta('baby_birth_date', birthDate ?? '');
    notifyListeners();
  }

  Future<void> setBabyPhoto(Uint8List? bytes) async {
    await _storePhoto(bytes);
    await _putMeta('photo_dirty', '1');
    unawaited(_afterChange());
  }

  /// The server has this version of the photo now.
  Future<void> markPhotoSynced(int version) async {
    await _putMeta('photo_version', '$version');
    await _putMeta('photo_dirty', '0');
  }

  Future<void> applyPhotoFromServer(Uint8List? bytes, int version) async {
    await _storePhoto(bytes);
    await markPhotoSynced(version);
  }

  Future<void> _storePhoto(Uint8List? bytes) async {
    _babyPhoto = bytes;
    await _repo.setBlob('baby_photo', bytes);
    notifyListeners();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    await _putMeta('appearance', switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    });
    notifyListeners();
  }

  Future<void> setLiveTimer(LiveTimer? timer) async {
    if (timer == null) {
      _meta.remove('live_timer');
      await _repo.removeMeta('live_timer');
    } else {
      await _putMeta('live_timer', jsonEncode(timer.toJson()));
    }
    notifyListeners();
  }

  Future<void> setSleepSince(DateTime? start) async {
    if (start == null) {
      _meta.remove('sleep_since');
      await _repo.removeMeta('sleep_since');
    } else {
      await _putMeta('sleep_since', start.toUtc().toIso8601String());
    }
    notifyListeners();
  }

  Future<void> setAnalyticsEnabled(bool enabled) async {
    analyticsEnabled = enabled;
    await _putMeta('analytics_enabled', enabled ? 'true' : 'false');
    if (!enabled) {
      _events.clear();
      await _putMeta('analytics_queue', '[]');
    }
    notifyListeners();
  }

  void track(String name, [Map<String, Object?> props = const {}]) {
    if (!analyticsEnabled) return;
    _events.add({
      'event_id': const Uuid().v4(),
      'name': name,
      'client_ts': now().toUtc().toIso8601String(),
      'props': props,
    });
    if (_events.length > 200) {
      _events.removeRange(0, _events.length - 200);
    }
    _putMeta('analytics_queue', jsonEncode(_events));
  }

  List<Map<String, dynamic>> takeEvents(int limit) {
    if (!analyticsEnabled || _events.isEmpty) return const [];
    final n = _events.length < limit ? _events.length : limit;
    return _events.take(n).toList();
  }

  Future<void> ackEvents(List<String> ids) async {
    _events.removeWhere((e) => ids.contains(e['event_id']));
    await _putMeta('analytics_queue', jsonEncode(_events));
  }

  // Keep the account and its outbox attached while Google sign-in is renewed.
  void requireSignIn() {
    if (!signedIn || _needsSignIn) return;
    _needsSignIn = true;
    notifyListeners();
  }

  Future<void> rememberSession({
    required String accessToken,
    required String refreshToken,
    required String userId,
    required String email,
    String? displayName,
  }) async {
    await _putMeta('access_token', accessToken);
    await _putMeta('refresh_token', refreshToken);
    await _putMeta('user_id', userId);
    await _putMeta('user_email', email);
    if (displayName != null && displayName.trim().isNotEmpty) {
      await _putMeta('user_display_name', displayName.trim());
    }
    _needsSignIn = false;
    syncError = null;
    notifyListeners();
  }

  Future<void> setUserProfile({String? displayName, String? relationship}) async {
    if (displayName != null) await _putMeta('user_display_name', displayName.trim());
    if (relationship != null) await _putMeta('membership_relationship', relationship.trim());
    notifyListeners();
  }

  Future<void> markOnboardingComplete() async {
    await _putMeta('onboarding_complete', '1');
    notifyListeners();
  }

  Future<void> updateAccessToken(String accessToken, String? refreshToken) async {
    await _putMeta('access_token', accessToken);
    if (refreshToken != null) await _putMeta('refresh_token', refreshToken);
  }

  Future<void> setSyncToken(String token) => _putMeta('sync_token_v2', token);

  /// Switches to a baby the account already has on the server, so signing in on
  /// another device shows the same log. Entries not yet sent follow the baby,
  /// and the next pull starts from the beginning.
  Future<void> adoptBaby(String id, String name, {String? birthDate}) async {
    _babyId = id;
    if (name.trim().isNotEmpty) _babyName = name.trim();
    await _putMeta('baby_id', _babyId);
    await _putMeta('baby_name', _babyName);
    await _putMeta('baby_birth_date', birthDate ?? '');
    await _putMeta('baby_dirty', '0');
    await _putMeta('sync_token_v2', '0');
    await _putMeta('appointments_sync_token', '0');
    await _putMeta('photo_version', '0');
    await _putMeta('photo_dirty', '0');
    notifyListeners();
  }

  /// The meta that belongs to one baby, not to the account or the phone.
  static const _babyKeys = {
    'baby_id',
    'baby_name',
    'baby_birth_date',
    'baby_dirty',
    'baby_team',
    'baby_can_edit',
    'sync_token_v2',
    'photo_version',
    'photo_dirty',
    'appointments_sync_token',
    'live_timer',
    'sleep_since',
    'dismissed_appointments',
    'membership_relationship',
  };

  /// Whether this phone shows a family's baby, and may change its log.
  Future<void> setBabyAccess({required bool team, required bool canEdit}) async {
    if (onTeam == team && this.canEdit == canEdit) return;
    await _putMeta('baby_team', team ? '1' : '0');
    await _putMeta('baby_can_edit', canEdit ? '1' : '0');
    notifyListeners();
  }

  /// Shows another baby: a family's the account joined, or the account's own
  /// again. What this phone holds belongs to the old baby, which the server
  /// keeps, so it goes. The account, the appearance and the anonymous id stay.
  Future<void> switchBaby(String id, String name, {String? birthDate, required bool team, bool canEdit = true}) async {
    final keep = {..._meta}..removeWhere((key, _) => _babyKeys.contains(key));
    if (keep.containsKey('hidden_quick_add')) keep['hidden_quick_add'] = _closedQuickAddToKeep;
    // A photo not sent yet exists only on this phone, so it is kept for its baby.
    final oldPhoto = _babyPhoto;
    if (oldPhoto != null) keep['photo:$_babyId'] = base64Encode(oldPhoto);
    final photoOfNew = keep.remove('photo:$id');
    // First, so a running sync stops storing what belongs to the old baby.
    _babyId = id;
    _meta
      ..clear()
      ..addAll(keep);
    await _repo.wipe();
    _entries.clear();
    _appointments.clear();
    _outbox.clear();
    _babyPhoto = null;
    _babyName = name.trim().isEmpty ? 'My baby' : name.trim();
    for (final entry in keep.entries) {
      await _repo.setMeta(entry.key, entry.value);
    }
    await _putMeta('baby_id', id);
    await _putMeta('baby_name', _babyName);
    await _putMeta('baby_birth_date', birthDate ?? '');
    await _putMeta('baby_dirty', '0');
    await _putMeta('baby_team', team ? '1' : '0');
    await _putMeta('baby_can_edit', canEdit ? '1' : '0');
    await _putMeta('sync_token_v2', '0');
    await _putMeta('appointments_sync_token', '0');
    if (photoOfNew != null) await _storePhoto(base64Decode(photoOfNew));
    notifyListeners();
  }

  /// The [save] of [id] reached the server while it was edited again. Only
  /// [changed], what differs from the version sent (null: everything), waits
  /// now: sending the rest again would overwrite what another phone changed
  /// since in those fields.
  Future<void> sendOnlyChangedSince(String id, String save, Set<String>? changed) async {
    final op = _outbox[id];
    if (op == null || (op != save && !op.startsWith('$save:'))) return; // Deleted meanwhile.
    if (changed != null && changed.isEmpty) return ackOutbox(id);
    await _queue(id, changed == null ? save : '$save:${changed.join(',')}');
  }

  Future<void> ackOutbox(String id) async {
    _outbox.remove(id);
    await _repo.removeOutbox(id);
  }

  Future<void> applyRemote(List<Entry> remote, {required Set<String> deletedIds}) async {
    _entries.removeWhere((e) => deletedIds.contains(e.id));
    final at = {for (var i = 0; i < _entries.length; i++) _entries[i].id: i};
    final kept = <Entry>[];
    for (final entry in remote) {
      // The server's version wins, unless a change here still waits to be sent.
      if (_outbox.containsKey(entry.id)) continue;
      kept.add(entry);
      final i = at[entry.id];
      if (i != null) {
        _entries[i] = entry;
      } else {
        at[entry.id] = _entries.length;
        _entries.add(entry);
      }
    }
    // One write, queued before a log out can wipe: nothing lands after it.
    if (kept.isNotEmpty || deletedIds.isNotEmpty) await _repo.applyEntries(kept, deletedIds);
    notifyListeners();
  }

  /// Clears everything on this device except the anonymous id, the appearance
  /// choice and the closed quick-add buttons, which belong to the phone rather than the account.
  Future<void> signOutLocal() async {
    final anon = _meta['anon_id'];
    final appearance = _meta['appearance'];
    final closedQuickAdd = _closedQuickAddToKeep;
    // First, so a running sync stops storing what belongs to the old account.
    _babyId = const Uuid().v4();
    _needsSignIn = false;
    _meta.clear();
    await _repo.wipe();
    _entries.clear();
    _appointments.clear();
    _outbox.clear();
    _events.clear();
    _babyName = 'My baby';
    _babyPhoto = null;
    await _repo.setMeta('baby_id', _babyId);
    await _repo.setMeta('baby_name', _babyName);
    if (anon != null) await _putMeta('anon_id', anon);
    if (appearance != null) await _putMeta('appearance', appearance);
    if (closedQuickAdd.isNotEmpty) await _putMeta('hidden_quick_add', closedQuickAdd);
    analyticsEnabled = false;
    syncError = null;
    lastSyncedAt = null;
    notifyListeners();
  }

  void setSyncing(bool value) {
    syncing = value;
    notifyListeners();
  }

  void setSyncResult({String? error, DateTime? at}) {
    syncError = error;
    if (at != null) lastSyncedAt = at;
    notifyListeners();
  }

  Future<void> _queue(String id, String op) async {
    _outbox[id] = op;
    await _repo.setOutbox(id, op);
  }

  Future<void> _putMeta(String key, String value) async {
    _meta[key] = value;
    await _repo.setMeta(key, value);
  }

  Future<void> _afterChange() async {
    if (!signedIn) return;
    final sync = performSync;
    if (sync != null) await sync();
  }
}

String _isoDate(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
