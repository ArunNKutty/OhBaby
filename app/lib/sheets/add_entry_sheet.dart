import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/trends.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'entry_sheet_scaffold.dart';
import 'health_sheets.dart';
import 'presets.dart';
import 'simple_sheets.dart';
import 'timer_sheets.dart';

/// Opens the sheet for [type]: a new entry, or [existing] to edit. Bottles of
/// either kind share one sheet. [kind] says which category of Other a new entry
/// is; [draft] fills in a new routine or Other. Resolves to true when it saved.
Future<bool> openEntrySheet(
  BuildContext context,
  FeedingStore store,
  EntryType type, {
  Entry? existing,
  OtherKind kind = OtherKind.other,
  Entry? draft,
}) {
  final Widget sheet = switch (type) {
    EntryType.breast => BreastfeedingSheet(store: store, existing: existing),
    EntryType.bottle || EntryType.breastMilk => BottleSheet(store: store, existing: existing),
    EntryType.pump => PumpSheet(store: store, existing: existing),
    EntryType.diaper => DiaperSheet(store: store, existing: existing),
    EntryType.routine => LabelledSheet(store: store, type: type, existing: existing, draft: draft),
    EntryType.other => switch (existing == null ? kind : OtherKind.of(existing.title)) {
        OtherKind.medicine => MedicineSheet(store: store, existing: existing, draft: draft),
        OtherKind.measurement => MeasurementSheet(store: store, existing: existing, draft: draft),
        OtherKind.other => LabelledSheet(store: store, type: type, existing: existing, draft: draft),
      },
  };
  final timed = type == EntryType.breast || type == EntryType.pump;
  return showEntrySheet(context, sheet, swipeToClose: existing != null || !timed || !otherTimerCounts(store, type));
}

const _choices = [
  (EntryType.breast, OtherKind.other, 'Breastfeeding', 'Time each side'),
  (EntryType.bottle, OtherKind.other, 'Bottle feeding', 'Formula or breast milk'),
  (EntryType.pump, OtherKind.other, 'Pumping', 'Time and amount pumped'),
  (EntryType.diaper, OtherKind.other, 'Diaper', 'Wet, dirty or dry'),
  (EntryType.routine, OtherKind.other, 'Routine', 'Sleep, bath, tummy time, walks…'),
  (EntryType.other, OtherKind.medicine, 'Medicine and vaccines', 'Name and dose'),
  (EntryType.other, OtherKind.measurement, 'Measurement', 'Weight, height, head size, temperature'),
  (EntryType.other, OtherKind.other, 'Other', 'Baby firsts or anything else'),
];

/// "What do you want to log?", then the chosen kind's sheet.
Future<void> showAddEntry(BuildContext context, FeedingStore store) async {
  final picked = await showModalBottomSheet<(EntryType, OtherKind)>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) {
      final c = context.colors;
      return SafeArea(
        child: SingleChildScrollView(
            child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10),
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: c.selected, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 8),
              child: Text('What do you want to log?', style: Theme.of(context).textTheme.titleLarge),
            ),
            for (final (type, kind, title, subtitle) in _choices)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
                leading: TypeIcon(type, icon: kindIcon(kind), kind: kind),
                title: Text(title, style: Theme.of(context).textTheme.titleMedium),
                subtitle: Text(subtitle),
                trailing: Icon(Icons.chevron_right_rounded, color: c.ink),
                onTap: () => Navigator.pop(context, (type, kind)),
              ),
            const SizedBox(height: 12),
          ],
        )),
      );
    },
  );
  if (picked == null || !context.mounted) return;
  final (type, kind) = picked;
  store.track('feeding_add_started', {'type': type.name});
  await openEntrySheet(context, store, type, kind: kind);
}
