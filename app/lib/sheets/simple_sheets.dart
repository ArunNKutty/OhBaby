import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../theme.dart';
import 'entry_sheet_scaffold.dart';
import 'presets.dart';

/// State shared by the sheets that log a moment: the time, notes, an error,
/// and saving.
mixin MomentSheet<T extends StatefulWidget> on State<T> {
  FeedingStore get store;
  Entry? get existing;

  late DateTime time;
  final notes = TextEditingController();
  String? error;

  void initMoment() {
    time = existing?.start ?? store.now();
    notes.text = existing?.notes ?? '';
  }

  void fail(String message) => setState(() => error = message);

  void change(void Function() update) => setState(() {
        update();
        error = null;
      });

  bool _saving = false;

  Future<void> finish(Entry entry) async {
    if (_saving) return; // A second tap on Save would log it twice.
    _saving = true;
    try {
      await store.upsert(entry, base: existing);
    } catch (_) {
      _saving = false;
      rethrow;
    }
    store.track('entry_saved', {'type': entry.type.name, 'edit': existing != null});
    if (mounted) Navigator.pop(context, true);
  }

  void close() => Navigator.pop(context, false);

  @override
  void dispose() {
    notes.dispose();
    super.dispose();
  }
}

class BottleSheet extends StatefulWidget {
  const BottleSheet({super.key, required this.store, this.existing});

  final FeedingStore store;
  final Entry? existing;

  @override
  State<BottleSheet> createState() => _BottleSheetState();
}

class _BottleSheetState extends State<BottleSheet> with MomentSheet {
  @override
  FeedingStore get store => widget.store;
  @override
  Entry? get existing => widget.existing;

  late EntryType kind;
  late int amount;

  @override
  void initState() {
    super.initState();
    initMoment();
    kind = existing?.type ?? store.lastBottle?.type ?? EntryType.bottle;
    amount = existing?.amountMl ?? 0;
  }

  Future<void> _save() async {
    if (amount <= 0) return fail('Add the amount.');
    await finish(Entry(
      id: existing?.id ?? store.newId(),
      type: kind,
      start: time,
      end: time,
      amountMl: amount,
      notes: notes.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final last = existing == null ? store.lastBottle?.amountMl : null;
    return EntrySheetScaffold(
      title: 'Bottle feeding',
      tint: TintKind.feed,
      error: error,
      onClose: close,
      onSave: _save,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              ChoiceCircle(
                label: 'Breast milk',
                selected: kind == EntryType.breastMilk,
                fill: c.tint(TintKind.feed).bg,
                onTap: () => change(() => kind = EntryType.breastMilk),
              ),
              const SizedBox(width: 20),
              ChoiceCircle(
                label: 'Formula',
                selected: kind == EntryType.bottle,
                fill: c.tint(TintKind.feed).bg,
                onTap: () => change(() => kind = EntryType.bottle),
              ),
            ],
          ),
        ),
        TimeRow(label: 'Start time', value: time, now: store.now, onChanged: (t) => change(() => time = t)),
        Column(
          children: [
            SheetRow(label: 'Amount', trailing: AmountStepper(value: amount, onChanged: (v) => change(() => amount = v))),
            if (last != null && last != amount)
              Container(
                color: c.pill,
                padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
                child: Row(
                  children: [
                    Expanded(child: Text('Use last amount: $last ml?', style: TextStyle(color: c.ink))),
                    OutlinedButton(
                      onPressed: () => change(() => amount = last),
                      style: OutlinedButton.styleFrom(side: BorderSide(color: c.divider, width: 1.5)),
                      child: const Text('Yes'),
                    ),
                  ],
                ),
              ),
          ],
        ),
        NotesField(controller: notes),
      ],
    );
  }
}

class DiaperSheet extends StatefulWidget {
  const DiaperSheet({super.key, required this.store, this.existing});

  final FeedingStore store;
  final Entry? existing;

  @override
  State<DiaperSheet> createState() => _DiaperSheetState();
}

class _DiaperSheetState extends State<DiaperSheet> with MomentSheet {
  @override
  FeedingStore get store => widget.store;
  @override
  Entry? get existing => widget.existing;

  bool wet = false;
  bool dirty = false;
  bool dry = false;
  bool rash = false;

  @override
  void initState() {
    super.initState();
    initMoment();
    final e = existing;
    if (e != null) {
      wet = e.wet;
      dirty = e.dirty;
      dry = e.diaper == DiaperKind.dry;
      rash = e.rash;
    }
  }

  DiaperKind? get kind => dry
      ? DiaperKind.dry
      : wet && dirty
          ? DiaperKind.both
          : wet
              ? DiaperKind.wet
              : dirty
                  ? DiaperKind.dirty
                  : null;

  Future<void> _save() async {
    if (kind == null) return fail('Choose wet, dirty or dry.');
    await finish(Entry(
      id: existing?.id ?? store.newId(),
      type: EntryType.diaper,
      start: time,
      end: time,
      diaper: kind,
      rash: rash,
      notes: notes.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final fill = context.colors.tint(TintKind.diaper).bg;
    return EntrySheetScaffold(
      title: 'Diaper',
      tint: TintKind.diaper,
      error: error,
      onClose: close,
      onSave: _save,
      children: [
        TimeRow(label: 'Time', value: time, now: store.now, onChanged: (t) => change(() => time = t)),
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 12),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              // Wet and dirty can go together; dry is on its own.
              ChoiceCircle(label: 'Wet', selected: wet, fill: fill, onTap: () => change(() {
                wet = !wet;
                dry = false;
              })),
              ChoiceCircle(label: 'Dirty', selected: dirty, fill: fill, onTap: () => change(() {
                dirty = !dirty;
                dry = false;
              })),
              ChoiceCircle(label: 'Dry', selected: dry, fill: fill, onTap: () => change(() {
                dry = !dry;
                wet = false;
                dirty = false;
              })),
            ],
          ),
        ),
        SheetRow(
          label: 'Diaper rash',
          onTap: () => change(() => rash = !rash),
          trailing: Switch(value: rash, onChanged: (v) => change(() => rash = v)),
        ),
        NotesField(controller: notes),
      ],
    );
  }
}

/// Routine and Other: pick a preset chip, or "Something else" and type a name.
class LabelledSheet extends StatefulWidget {
  const LabelledSheet({super.key, required this.store, required this.type, this.existing, this.draft});

  final FeedingStore store;

  /// [EntryType.routine] or [EntryType.other].
  final EntryType type;
  final Entry? existing;

  /// Fills in a new entry to check before saving.
  final Entry? draft;

  @override
  State<LabelledSheet> createState() => _LabelledSheetState();
}

class _LabelledSheetState extends State<LabelledSheet> with MomentSheet {
  @override
  FeedingStore get store => widget.store;
  @override
  Entry? get existing => widget.existing;

  bool get isOther => widget.type == EntryType.other;
  List<Preset> get presets => isOther ? otherPresets : routinePresets;

  /// The chosen preset title, or [somethingElse].
  String? chosen;

  /// A routine's end; [time] is its start.
  late DateTime end;

  /// What the parent set. A picked time stays when the other one is picked, and
  /// the total follows; a typed total moves a time that was not picked. The
  /// start is also known for a saved entry and for a sleep that was timed.
  late bool startPicked = existing != null || (widget.draft?.title == sleep && store.sleepSince != null);
  bool endPicked = false;
  bool totalTyped = false;
  final custom = TextEditingController();
  final value = TextEditingController();
  final unit = TextEditingController();

  @override
  void initState() {
    super.initState();
    initMoment();
    final e = existing ?? widget.draft;
    if (e != null) {
      time = e.start;
      final known = presets.any((p) => p.title == e.title);
      chosen = known ? e.title : somethingElse;
      if (!known) custom.text = e.title;
      value.text = e.value;
      unit.text = e.unit;
    }
    end = e?.end ?? time;
  }

  @override
  void dispose() {
    custom.dispose();
    value.dispose();
    unit.dispose();
    super.dispose();
  }

  Duration get total => end.isAfter(time) ? end.difference(time) : Duration.zero;

  /// With only a start picked, a sleep lasts until now and anything else is a
  /// moment, whichever was tapped first.
  void _choose(String title) => change(() {
        chosen = title;
        final draft = widget.draft;
        final hasLength = existing != null || (draft != null && draft.end.isAfter(draft.start));
        if (startPicked && !endPicked && !totalTyped && !hasLength) end = title == sleep ? store.now() : time;
      });

  void _setStart(DateTime t) => change(() {
        // For Sleep the end is when the baby woke up, so it stays as well.
        final keepEnd = endPicked || (chosen == sleep && !totalTyped && end.isAfter(t));
        if (!keepEnd) end = _notAfterNow(t.add(total));
        time = t;
        startPicked = true;
      });

  void _setEnd(DateTime t) => change(() {
        if (!startPicked && total > Duration.zero) time = t.subtract(total);
        end = t;
        endPicked = true;
      });

  DateTime _notAfterNow(DateTime t) => t.isAfter(store.now()) ? store.now() : t;

  /// An end that would lie ahead becomes now, with an earlier start.
  Future<void> _askTotal() async {
    final picked = await askMinutes(context, 'Total', total, max: 999);
    if (picked == null || !mounted) return;
    change(() {
      if (startPicked) end = _notAfterNow(time.add(picked));
      time = end.subtract(picked);
      totalTyped = true;
    });
  }

  Future<void> _startSleep() async {
    // A draft's own start is a guess from last time, so then it starts now.
    await store.setSleepSince(startPicked || totalTyped ? time : store.now());
    if (mounted) Navigator.pop(context, false);
  }

  Future<void> _save() async {
    final title = chosen == somethingElse ? custom.text.trim() : chosen ?? '';
    if (chosen == null) return fail(isOther ? 'Choose Baby first or Something else.' : 'Choose a routine.');
    if (title.isEmpty) return fail(isOther ? 'Type what you are logging.' : 'Type the name of the routine.');
    // Picked times have no seconds, so the same minute counts as equal.
    if (!isOther && time.difference(end) >= const Duration(minutes: 1)) return fail('The end is before the start.');
    await finish(Entry(
      id: existing?.id ?? store.newId(),
      type: widget.type,
      start: time,
      end: isOther ? time : time.add(total),
      title: title,
      value: isOther ? value.text.trim() : '',
      unit: isOther ? unit.text.trim() : '',
      notes: notes.text.trim(),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return EntrySheetScaffold(
      title: isOther ? 'Other' : 'Routine',
      tint: isOther ? TintKind.other : TintKind.routine,
      error: error,
      onClose: close,
      onSave: _save,
      children: [
        if (isOther) TimeRow(label: 'Time', value: time, now: store.now, onChanged: (t) => change(() => time = t)),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(isOther ? 'What are you logging?' : 'Routine', style: textTheme.titleMedium),
              const SizedBox(height: 12),
              PresetChips(presets: presets, chosen: chosen, onChoose: _choose, orElse: somethingElse),
              if (chosen == somethingElse) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: custom,
                  autofocus: existing == null && widget.draft == null,
                  maxLength: 80,
                  decoration: InputDecoration(
                    labelText: isOther ? 'What are you logging?' : 'Routine',
                    hintText: isOther ? null : 'e.g. Massage',
                    counterText: '',
                  ),
                  onChanged: (_) => setState(() => error = null),
                ),
              ],
            ],
          ),
        ),
        if (!isOther) ...[
          if (chosen == sleep && existing == null && store.sleepSince == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
              child: OutlinedButton(onPressed: _startSleep, child: const Text('Start sleep timer')),
            ),
          SheetRow(
            label: 'Total',
            onTap: _askTotal,
            trailing: Text(formatDuration(total), style: textTheme.titleMedium),
          ),
          TimeRow(label: 'Start', value: time, now: store.now, onChanged: _setStart),
          TimeRow(label: 'End', value: end, now: store.now, onChanged: _setEnd),
        ],
        if (isOther && chosen != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
            child: Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: value,
                    maxLength: 200,
                    decoration: InputDecoration(
                      labelText: 'Details',
                      hintText: chosen == somethingElse ? null : 'What happened',
                      counterText: '',
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: TextField(
                    controller: unit,
                    maxLength: 16,
                    decoration: const InputDecoration(labelText: 'Unit', hintText: 'Optional', counterText: ''),
                  ),
                ),
              ],
            ),
          ),
        NotesField(controller: notes),
      ],
    );
  }
}

/// The choices of a sheet as chips, with [orElse] as the last one.
class PresetChips extends StatelessWidget {
  const PresetChips({super.key, required this.presets, required this.chosen, required this.onChoose, this.orElse});

  final List<Preset> presets;
  final String? chosen;
  final ValueChanged<String> onChoose;
  final String? orElse;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final p in [...presets, if (orElse != null) Preset(orElse!, Icons.add_rounded)])
            PresetChip(label: p.title, icon: p.icon, selected: chosen == p.title, onTap: () => onChoose(p.title)),
        ],
      );
}
