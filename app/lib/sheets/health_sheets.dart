import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../theme.dart';
import 'entry_sheet_scaffold.dart';
import 'presets.dart';
import 'simple_sheets.dart';

/// The number in [text], accepting a decimal comma. Null unless above zero.
double? _amount(String text) {
  final n = double.tryParse(text.trim().replaceAll(',', '.'));
  return n == null || !n.isFinite || n <= 0 ? null : n;
}

/// One of a few units, as chips.
class _UnitChips extends StatelessWidget {
  const _UnitChips({required this.units, required this.selected, required this.onChanged});

  final List<String> units;
  final String selected;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final u in units) ChoiceChip(label: Text(u), selected: u == selected, onSelected: (_) => onChanged(u)),
        ],
      );
}

/// A medicine with an optional dose, or a vaccine. The name is kept in the
/// entry's value and the dose in its unit.
class MedicineSheet extends StatefulWidget {
  const MedicineSheet({super.key, required this.store, this.existing, this.draft});

  final FeedingStore store;
  final Entry? existing;

  /// Fills in a new entry to check before saving.
  final Entry? draft;

  @override
  State<MedicineSheet> createState() => _MedicineSheetState();
}

class _MedicineSheetState extends State<MedicineSheet> with MomentSheet {
  @override
  FeedingStore get store => widget.store;
  @override
  Entry? get existing => widget.existing;

  static final _dose = RegExp('^([0-9.,]+) (${doseUnits.join('|')})\$');

  String? chosen;
  final name = TextEditingController();
  final nameFocus = FocusNode();
  final dose = TextEditingController();
  String doseUnit = doseUnits.first;

  @override
  void initState() {
    super.initState();
    initMoment();
    final e = existing ?? widget.draft;
    if (e == null) return;
    chosen = e.title;
    final match = e.title == 'Medicine' ? _dose.firstMatch(e.unit) : null;
    if (match != null) {
      name.text = e.value;
      dose.text = match[1]!;
      doseUnit = match[2]!;
    } else {
      // Logged before doses had a field of their own: keep all of it.
      name.text = '${e.value} ${e.unit}'.trim();
    }
  }

  @override
  void dispose() {
    name.dispose();
    nameFocus.dispose();
    dose.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (chosen == null) return fail('Choose Medicine or Vaccine.');
    final medicine = chosen == 'Medicine';
    if (name.text.trim().isEmpty) return fail('Add the name of the ${medicine ? 'medicine' : 'vaccine'}.');
    final typed = medicine ? dose.text.trim() : '';
    final amount = _amount(typed);
    if (typed.isNotEmpty && amount == null) return fail('Enter the dose as a number, or leave it empty.');
    // 1,000 is a thousand to some and one to others: ask, never guess a dose.
    if (RegExp(r'^[1-9]\d*,\d{3}$').hasMatch(typed)) return fail('Write a thousand as 1000, and decimals with a dot.');
    // Written one way, so 2,5 and 2.50 ml are the same dose in the passport.
    final number = amount == amount?.roundToDouble() ? '${amount?.round()}' : '$amount';
    await finish(Entry(
      id: existing?.id ?? store.newId(),
      type: EntryType.other,
      start: time,
      end: time,
      title: chosen!,
      value: name.text.trim(),
      unit: amount == null ? '' : '$number $doseUnit',
      notes: notes.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final medicine = chosen == 'Medicine';
    final names = medicine ? medicineNames : vaccineNames;
    return EntrySheetScaffold(
      title: 'Medicine and vaccines',
      tint: TintKind.medicine,
      error: error,
      onClose: close,
      onSave: _save,
      children: [
        TimeRow(label: 'Time', value: time, now: store.now, onChanged: (t) => change(() => time = t)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              PresetChips(presets: medicinePresets, chosen: chosen, onChoose: (t) => change(() => chosen = t)),
              if (chosen != null) ...[
                const SizedBox(height: 16),
                Autocomplete<String>(
                  // New suggestions when the choice changes.
                  key: ValueKey(chosen),
                  textEditingController: name,
                  focusNode: nameFocus,
                  onSelected: (_) => change(() {}),
                  optionsBuilder: (typed) {
                    final q = typed.text.trim().toLowerCase();
                    return names.where((n) => n.toLowerCase().contains(q) && n.toLowerCase() != q);
                  },
                  fieldViewBuilder: (context, controller, focus, submit) => TextField(
                    controller: controller,
                    focusNode: focus,
                    maxLength: 200,
                    decoration: InputDecoration(
                      labelText: medicine ? 'Medicine name' : 'Vaccine name',
                      hintText: 'Search or type',
                      counterText: '',
                    ),
                    onChanged: (_) => setState(() => error = null),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (medicine)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: dose,
                  maxLength: 8,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Dose', hintText: 'Optional', counterText: ''),
                  onChanged: (_) => setState(() => error = null),
                ),
                const SizedBox(height: 12),
                _UnitChips(units: doseUnits, selected: doseUnit, onChanged: (u) => change(() => doseUnit = u)),
              ],
            ),
          ),
        NotesField(controller: notes),
      ],
    );
  }
}

/// Weight, height, head size or temperature.
class MeasurementSheet extends StatefulWidget {
  const MeasurementSheet({super.key, required this.store, this.existing, this.draft});

  final FeedingStore store;
  final Entry? existing;

  /// Fills in a new entry to check before saving.
  final Entry? draft;

  @override
  State<MeasurementSheet> createState() => _MeasurementSheetState();
}

class _MeasurementSheetState extends State<MeasurementSheet> with MomentSheet {
  @override
  FeedingStore get store => widget.store;
  @override
  Entry? get existing => widget.existing;

  Preset? chosen;
  final value = TextEditingController();
  String unit = '';

  @override
  void initState() {
    super.initState();
    initMoment();
    final e = existing ?? widget.draft;
    if (e == null) return;
    chosen = measurementPresets.firstWhere((p) => p.title == e.title);
    value.text = e.value;
    unit = e.unit;
  }

  @override
  void dispose() {
    value.dispose();
    super.dispose();
  }

  void _choose(String title) => change(() {
        // Tapping it again keeps the unit of an older entry.
        if (title == chosen?.title) return;
        chosen = measurementPresets.firstWhere((p) => p.title == title);
        if (!chosen!.units.contains(unit)) unit = chosen!.units.first;
      });

  Future<void> _save() async {
    final p = chosen;
    if (p == null) return fail('Choose what you measured.');
    final typed = value.text.trim();
    // Nobody weighs a part of a gram, so the mark in 3,450 g is for thousands.
    final reading = unit == 'g' ? typed.replaceFirst(RegExp(r'[.,](?=\d{3}$)'), '') : typed;
    // "7 lb 4 oz", typed before this was a number field, may stay as it was.
    final e = existing;
    final kept = reading.isNotEmpty && (reading, p.title, unit) == (e?.value, e?.title, e?.unit);
    if (!kept && _amount(reading) == null) return fail('Add the ${p.title.toLowerCase()} as a number.');
    if (unit.isEmpty && !kept) return fail('Choose the unit.');
    await finish(Entry(
      id: existing?.id ?? store.newId(),
      type: EntryType.other,
      start: time,
      end: time,
      title: p.title,
      value: reading,
      unit: unit,
      notes: notes.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final p = chosen;
    return EntrySheetScaffold(
      title: 'Measurement',
      tint: TintKind.measurement,
      error: error,
      onClose: close,
      onSave: _save,
      children: [
        TimeRow(label: 'Time', value: time, now: store.now, onChanged: (t) => change(() => time = t)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: PresetChips(presets: measurementPresets, chosen: p?.title, onChoose: _choose),
        ),
        if (p != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: value,
                  maxLength: 200,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: p.title, counterText: ''),
                  onChanged: (_) => setState(() => error = null),
                ),
                const SizedBox(height: 12),
                _UnitChips(
                  // An older entry can have a unit of its own.
                  units: [...p.units, if (unit.isNotEmpty && !p.units.contains(unit)) unit],
                  selected: unit,
                  onChanged: (u) => change(() => unit = u),
                ),
              ],
            ),
          ),
        NotesField(controller: notes),
      ],
    );
  }
}
