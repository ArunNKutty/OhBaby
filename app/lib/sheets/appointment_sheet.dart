import 'package:flutter/cupertino.dart' show CupertinoDatePicker, CupertinoTheme, CupertinoThemeData, CupertinoTextThemeData;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../data/feeding_store.dart';
import '../models/appointment.dart';
import '../models/trends.dart';
import '../theme.dart';
import 'entry_sheet_scaffold.dart';

/// Opens the form to change [existing], or to add an appointment on [day].
Future<void> showAppointmentSheet(BuildContext context, FeedingStore store, {Appointment? existing, DateTime? day}) =>
    showEntrySheet(context, AppointmentSheet(store: store, existing: existing, day: day));

class AppointmentSheet extends StatefulWidget {
  const AppointmentSheet({super.key, required this.store, this.existing, this.day});

  final FeedingStore store;
  final Appointment? existing;
  final DateTime? day;

  @override
  State<AppointmentSheet> createState() => _AppointmentSheetState();
}

class _AppointmentSheetState extends State<AppointmentSheet> {
  late final existing = widget.existing;

  /// Made once, so saving again after a failure cannot add a second one.
  late final id = existing?.id ?? widget.store.newId();
  late AppointmentKind kind = existing?.kind ?? AppointmentKind.checkup;
  late DateTime start = existing?.start ?? _defaultStart();
  late final title = TextEditingController(text: existing?.title);
  late final withWhom = TextEditingController(text: existing?.withWhom);
  late final place = TextEditingController(text: existing?.place);
  late final notes = TextEditingController(text: existing?.notes);
  late final visitNotes = TextEditingController(text: existing?.visitNotes);
  bool busy = false;
  bool failed = false;

  /// The next full hour today, or 09:00 on another day.
  DateTime _defaultStart() {
    final now = widget.store.now();
    final day = widget.day ?? now;
    return DateTime(day.year, day.month, day.day, isSameDay(day, now) ? now.hour + 1 : 9);
  }

  @override
  void dispose() {
    for (final field in [title, withWhom, place, notes, visitNotes]) {
      field.dispose();
    }
    super.dispose();
  }

  void _chooseKind(AppointmentKind chosen) => setState(() {
        kind = chosen;
        // Keeps a title the user typed.
        final text = title.text.trim();
        if (text.isEmpty || AppointmentKind.values.any((k) => k.label == text)) title.text = chosen.label;
      });

  Future<void> _pickStart() async {
    FocusScope.of(context).unfocus();
    final picked = await showModalBottomSheet<DateTime>(
      context: context,
      builder: (_) => _StartPicker(initial: start),
    );
    if (picked != null && mounted) setState(() => start = picked);
  }

  /// Runs [change] once and closes, or says that it could not be stored.
  Future<void> _finish(Future<void> Function() change) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      await change();
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          failed = true;
        });
      }
      return;
    }
    // Not when Close was tapped meanwhile: that would close the screen below.
    if (mounted && ModalRoute.of(context)!.isCurrent) Navigator.pop(context, true);
  }

  Future<void> _save() => _finish(() => widget.store.saveAppointment(Appointment(
        id: id,
        kind: kind,
        title: title.text.trim().isEmpty ? kind.label : title.text.trim(),
        start: start,
        withWhom: withWhom.text.trim(),
        place: place.text.trim(),
        notes: notes.text.trim(),
        visitNotes: visitNotes.text.trim(),
        updatedAt: widget.store.now(),
      ), base: existing));

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this appointment?'),
        content: const Text('Its notes are deleted too.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed == true) await _finish(() => widget.store.deleteAppointment(id));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final over = visitIsOver(start, widget.store.now());
    final visit = _VisitNotes(controller: visitNotes, over: over, autofocus: existing != null && over && existing!.visitNotes.isEmpty);
    return Material(
      color: c.card,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: Padding(
        // Keeps Save above the keyboard.
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          children: [
            Container(
              color: c.tint(TintKind.pump).bg,
              padding: const EdgeInsets.fromLTRB(4, 8, 20, 12),
              child: Row(
                children: [
                  IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context, false), icon: Icon(Icons.close_rounded, color: c.ink)),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(existing == null ? 'New appointment' : 'Edit appointment', style: textTheme.headlineSmall),
                  ),
                ],
              ),
            ),
            if (failed)
              Container(
                width: double.infinity,
                color: c.pill,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text("Couldn't save on this device. Try again.", style: TextStyle(color: c.ink, fontWeight: FontWeight.w700)),
                ),
              ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                children: [
                  if (over) ...[
                    visit,
                    const SizedBox(height: 24),
                    Text('Appointment details', style: textTheme.titleLarge),
                    const SizedBox(height: 12),
                  ],
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final k in AppointmentKind.values)
                        PresetChip(label: k.label, icon: k.icon, selected: kind == k, onTap: () => _chooseKind(k)),
                    ],
                  ),
                  const SizedBox(height: 20),
                  _Field(label: 'What', hint: 'e.g. 2-month check-up', controller: title),
                  Semantics(
                    button: true,
                    child: InkWell(
                      onTap: _pickStart,
                      child: InputDecorator(
                        decoration: const InputDecoration(labelText: 'When', floatingLabelBehavior: FloatingLabelBehavior.always),
                        child: Text(DateFormat('EEE d MMM yyyy · HH:mm').format(start), style: textTheme.bodyLarge),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  _Field(label: 'With', hint: 'e.g. Dr Patel, health visitor', controller: withWhom),
                  _Field(label: 'Where', hint: 'e.g. Riverside clinic', controller: place),
                  _Field(label: 'To ask or bring', hint: 'Questions to ask, what to bring', controller: notes, long: true),
                  if (!over) visit,
                  if (existing != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: TextButton.icon(
                        onPressed: busy ? null : _delete,
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: const Text('Delete appointment'),
                      ),
                    ),
                ],
              ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: FilledButton(onPressed: busy ? null : _save, child: Text(existing == null ? 'Save' : 'Save changes')),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The server's limits, counted the way it does: in code points. `maxLength`
/// counts visible letters, and one of those can be several code points.
///
/// Text that does not fit is cut where it was added, so what stands after the
/// cursor stays.
TextInputFormatter _limit(int max) => TextInputFormatter.withFunction((_, value) {
      if (value.text.runes.length <= max) return value;
      final cursor = value.selection.isValid ? value.selection.end : value.text.length;
      final after = value.text.substring(cursor).runes.take(max);
      final before = String.fromCharCodes(value.text.substring(0, cursor).runes.take(max - after.length));
      return TextEditingValue(
        text: before + String.fromCharCodes(after),
        selection: TextSelection.collapsed(offset: before.length),
      );
    });

class _Field extends StatelessWidget {
  const _Field({required this.label, required this.hint, required this.controller, this.long = false});

  final String label;
  final String hint;
  final TextEditingController controller;
  final bool long;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: TextField(
          controller: controller,
          minLines: long ? 3 : 1,
          maxLines: long ? 6 : 1,
          inputFormatters: [_limit(long ? 4000 : 120)],
          textCapitalization: TextCapitalization.sentences,
          decoration: InputDecoration(
            labelText: label,
            hintText: hint,
            floatingLabelBehavior: FloatingLabelBehavior.always,
          ),
        ),
      );
}

class _VisitNotes extends StatelessWidget {
  const _VisitNotes({required this.controller, required this.over, required this.autofocus});

  final TextEditingController controller;
  final bool over;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      decoration: BoxDecoration(color: c.pill, borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.edit_note_rounded, color: c.ink),
              const SizedBox(width: 8),
              Text('Visit notes', style: Theme.of(context).textTheme.titleMedium),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${over ? 'What' : 'Fill in after the visit: what'} the doctor said, advice and next steps.',
            style: TextStyle(fontSize: 13, color: c.muted),
          ),
          TextField(
            controller: controller,
            autofocus: autofocus,
            minLines: 3,
            maxLines: 10,
            inputFormatters: [_limit(4000)],
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'e.g. Weight on track. Next vaccines at 12 weeks.',
              border: InputBorder.none,
            ),
          ),
        ],
      ),
    );
  }
}

/// Date and time wheels in steps of five minutes. Resolves on Done only.
class _StartPicker extends StatefulWidget {
  const _StartPicker({required this.initial});

  final DateTime initial;

  @override
  State<_StartPicker> createState() => _StartPickerState();
}

class _StartPickerState extends State<_StartPicker> {
  // The wheel only accepts a start on one of its steps.
  late DateTime value = widget.initial.copyWith(minute: widget.initial.minute ~/ 5 * 5, second: 0, millisecond: 0, microsecond: 0);

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(
              children: [
                Expanded(child: Text('Date and time', style: textTheme.titleLarge)),
                TextButton(onPressed: () => Navigator.pop(context, value), child: const Text('Done')),
              ],
            ),
          ),
          SizedBox(
            height: 216,
            child: CupertinoTheme(
              data: CupertinoThemeData(
                brightness: Theme.of(context).brightness,
                textTheme: CupertinoTextThemeData(dateTimePickerTextStyle: TextStyle(fontFamily: uiFont, fontSize: 20, color: c.ink)),
              ),
              child: CupertinoDatePicker(
                initialDateTime: value,
                minuteInterval: 5,
                use24hFormat: true,
                onDateTimeChanged: (v) => value = v,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
