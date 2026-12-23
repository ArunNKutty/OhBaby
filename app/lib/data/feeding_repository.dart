import 'dart:typed_data';

import '../models/appointment.dart';
import '../models/entry.dart';

class RepoSnapshot {
  const RepoSnapshot({
    required this.entries,
    required this.babyName,
    required this.babyId,
    required this.meta,
    required this.outbox,
    this.appointments = const [],
    this.babyPhoto,
  });

  final List<Entry> entries;
  final List<Appointment> appointments;
  final String babyName;
  final String babyId;
  final Map<String, String> meta;
  final Map<String, String> outbox;
  final Uint8List? babyPhoto;
}

/// Local log. The UI talks to [FeedingStore], which talks to this.
abstract class FeedingRepository {
  Future<RepoSnapshot> load();
  Future<void> upsertEntry(Entry entry);
  Future<void> deleteEntry(String id);

  /// What a pull brought, stored together: a log downloaded whole is thousands
  /// of rows, and one write is much quicker than one per row.
  Future<void> storeEntries(List<Entry> upserts, Set<String> deletes);

  /// With [op], also queues it for the server: both are stored, or neither.
  Future<void> upsertAppointment(Appointment appointment, {String? op});
  Future<void> deleteAppointment(String id, {String? op});
  Future<void> setMeta(String key, String value);
  Future<void> removeMeta(String key);
  Future<void> setOutbox(String entryId, String op);
  Future<void> removeOutbox(String entryId);

  /// Device-only files, such as the baby's photo. Null removes it.
  Future<void> setBlob(String key, Uint8List? data);
  Future<void> wipe();
}
