import '../models/entry.dart';

String apiTypeFor(EntryType type) => switch (type) {
      EntryType.breast => 'breast',
      EntryType.bottle => 'formula',
      EntryType.breastMilk => 'breast_milk',
      EntryType.pump => 'pump',
      EntryType.diaper => 'diaper',
      EntryType.routine => 'routine',
      EntryType.other => 'other',
    };

/// Null for a type this version of the app does not know, so it is skipped
/// instead of shown as something else.
EntryType? entryTypeFromApi(String type) => switch (type) {
      'breast' => EntryType.breast,
      'formula' => EntryType.bottle,
      'breast_milk' => EntryType.breastMilk,
      'pump' => EntryType.pump,
      'diaper' => EntryType.diaper,
      'routine' => EntryType.routine,
      'other' => EntryType.other,
      _ => null,
    };

Map<String, dynamic> entryToApi(Entry e) {
  final offset = e.utcOffsetMin ?? e.start.timeZoneOffset.inMinutes;
  return {
    'type': apiTypeFor(e.type),
    'start_utc': e.start.toUtc().toIso8601String(),
    'end_utc': e.end.toUtc().toIso8601String(),
    'utc_offset_min': offset,
    'left_ms': e.leftDuration.inMilliseconds,
    'right_ms': e.rightDuration.inMilliseconds,
    'end_side': e.endSide?.name,
    'amount_ml': e.amountMl,
    'left_ml': e.leftMl,
    'right_ml': e.rightMl,
    'diaper': e.diaper?.name,
    'rash': e.rash,
    'title': e.title,
    'value': e.value,
    'unit': e.unit,
    'notes': e.notes,
    'updated_at': (e.updatedAt ?? e.end).toUtc().toIso8601String(),
  };
}

/// Null when the server sends a type this app does not know.
Entry? entryFromApi(Map<String, dynamic> json) {
  final type = entryTypeFromApi(json['type'] as String? ?? '');
  if (type == null) return null;
  final offset = (json['utc_offset_min'] as num?)?.toInt() ?? 0;
  // The instant is already UTC. The offset only says where it was logged.
  DateTime local(String raw) => DateTime.parse(raw).toLocal();

  int n(String key) => (json[key] as num?)?.toInt() ?? 0;
  String s(String key) => json[key] as String? ?? '';
  final endSide = json['end_side'] as String?;
  final diaper = json['diaper'] as String?;
  return Entry(
    id: json['id'] as String,
    type: type,
    start: local(json['start_utc'] as String),
    end: local(json['end_utc'] as String),
    leftDuration: Duration(milliseconds: n('left_ms')),
    rightDuration: Duration(milliseconds: n('right_ms')),
    endSide: endSide == null ? null : BreastSide.values.asNameMap()[endSide],
    amountMl: n('amount_ml'),
    leftMl: n('left_ml'),
    rightMl: n('right_ml'),
    diaper: diaper == null ? null : DiaperKind.values.asNameMap()[diaper],
    rash: json['rash'] == true,
    title: s('title'),
    value: s('value'),
    unit: s('unit'),
    notes: s('notes'),
    updatedAt: json['updated_at'] == null ? null : DateTime.parse(json['updated_at'] as String),
    utcOffsetMin: offset,
  );
}

/// Fields that travel together, so a merge never mixes halves of two edits.
const _entryGroups = [
  {'start_utc', 'end_utc', 'utc_offset_min'},
  {'left_ms', 'right_ms', 'end_side'},
  {'amount_ml', 'left_ml', 'right_ml'},
  {'diaper', 'rash'},
  {'title', 'value', 'unit'},
  {'notes'},
];

/// The API fields an edit changed, so the server keeps what another phone
/// changed in the others. Null when the type changed: then the whole entry goes.
Set<String>? changedEntryFields(Entry before, Entry after) {
  final a = entryToApi(before), b = entryToApi(after);
  if (a['type'] != b['type']) return null;
  // Every save stamps the phone's offset: only a new time is a change.
  bool changed(String key) => key != 'utc_offset_min' && a[key] != b[key];
  return {
    for (final group in _entryGroups)
      if (group.any(changed)) ...group,
  };
}
