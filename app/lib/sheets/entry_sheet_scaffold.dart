import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../models/trends.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// Opens [sheet] as a tall bottom sheet. Resolves to true when it saved.
/// Swiping down skips [PopScope], so a sheet that must ask first turns it off.
Future<bool> showEntrySheet(BuildContext context, Widget sheet, {bool swipeToClose = true}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: swipeToClose,
    builder: (_) => FractionallySizedBox(heightFactor: 0.94, child: sheet),
  );
  return saved == true;
}

/// "Today 21:20", "Yesterday 06:10", "Mon 12 Oct 18:50".
String formatWhen(DateTime t, DateTime now) {
  final time = DateFormat('HH:mm').format(t);
  final day = dateOnly(t);
  final today = dateOnly(now);
  if (day == today) return 'Today $time';
  if (day == today.subtract(const Duration(days: 1))) return 'Yesterday $time';
  return '${DateFormat('EEE d MMM').format(t)} $time';
}

/// The frame every entry sheet shares: a tinted header with Close and the
/// title, divided rows, and Save at the bottom.
class EntrySheetScaffold extends StatelessWidget {
  const EntrySheetScaffold({
    super.key,
    required this.title,
    required this.tint,
    required this.onClose,
    required this.onSave,
    required this.children,
    this.error,
  });

  final String title;
  final TintKind tint;
  final VoidCallback onClose;
  final VoidCallback onSave;
  final List<Widget> children;
  final String? error;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final media = MediaQuery.of(context);
    // Sideways with the keyboard open, a pinned Save leaves no room for the field being typed in.
    final pinSave = media.size.height - media.viewInsets.bottom >= 360;
    final save = SafeArea(
      // The same button in both places, so a tap that also closes the keyboard still saves.
      key: GlobalObjectKey(context),
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: FilledButton(onPressed: onSave, child: const Text('Save')),
      ),
    );
    final headerColor = tint == TintKind.other ? c.pill : c.tint(tint).bg;
    return Material(
      color: c.card,
      clipBehavior: Clip.antiAlias,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: Column(
        children: [
          Container(
            color: headerColor,
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 8),
            child: Row(
              children: [
                IconButton(tooltip: 'Close', onPressed: onClose, icon: Icon(Icons.close_rounded, color: c.ink)),
                Expanded(
                  child: Text(
                    title,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: c.ink),
                  ),
                ),
                // As wide as Close, so the title stays centred.
                const SizedBox(width: 48),
              ],
            ),
          ),
          if (error != null)
            Container(
              width: double.infinity,
              color: c.pill,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              child: Semantics(
                liveRegion: true,
                child: Text(error!, style: TextStyle(color: c.ink, fontWeight: FontWeight.w700)),
              ),
            ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 32),
              children: [
                for (final child in children) ...[child, const Divider()],
                if (!pinSave) save,
              ],
            ),
          ),
          if (pinSave) ...[const Divider(), save],
          // Keeps Save above the keyboard.
          SizedBox(height: media.viewInsets.bottom),
        ],
      ),
    );
  }
}

/// A label on the left and something on the right.
class SheetRow extends StatelessWidget {
  const SheetRow({super.key, required this.label, required this.trailing, this.onTap});

  final String label;
  final Widget trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        children: [
          Expanded(child: Text(label, style: Theme.of(context).textTheme.titleMedium)),
          trailing,
        ],
      ),
    );
    return onTap == null ? row : InkWell(onTap: onTap, child: row);
  }
}

/// "Start time  Today 21:20". Tapping picks a date, then a time, or only a time
/// when [day] is set.
class TimeRow extends StatelessWidget {
  const TimeRow({super.key, required this.label, required this.value, required this.onChanged, required this.now, this.day});

  final String label;
  final DateTime value;
  final ValueChanged<DateTime> onChanged;
  /// Read again once a time is picked, as the sheet may have been open a while.
  final DateTime Function() now;

  /// The day to keep. A time still to come on it means the day before.
  final DateTime? day;

  Future<void> _pick(BuildContext context) async {
    final today = now();
    final date = day ??
        await showDatePicker(
          context: context,
          initialDate: value,
          firstDate: today.subtract(const Duration(days: 365 * 3)),
          lastDate: today,
        );
    if (date == null || !context.mounted) return;
    final time = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(value));
    if (time == null) return;
    final latest = now();
    var picked = DateTime(date.year, date.month, date.day, time.hour, time.minute);
    if (day != null && picked.isAfter(latest)) picked = DateTime(date.year, date.month, date.day - 1, time.hour, time.minute);
    if (picked.isAfter(latest)) picked = latest;
    onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    return SheetRow(
      label: label,
      onTap: () => _pick(context),
      trailing: Text(formatWhen(value, now()), style: Theme.of(context).textTheme.titleMedium),
    );
  }
}

/// Digits, plus one decimal mark so a typed 90.5 can stay 90.5 until save.
final _wholeMl = TextInputFormatter.withFunction((oldValue, newValue) {
  final text = newValue.text;
  if (text.isEmpty || RegExp(r'^\d*[.,]?\d*$').hasMatch(text)) return newValue;
  return oldValue;
});

/// "−  150 ml  +" in steps of [step]. The number can also be typed.
class AmountStepper extends StatefulWidget {
  const AmountStepper({super.key, required this.value, required this.onChanged, this.step = 10, this.max = 2000});

  final int value;
  final ValueChanged<int> onChanged;
  final int step;
  final int max;

  @override
  State<AmountStepper> createState() => _AmountStepperState();
}

class _AmountStepperState extends State<AmountStepper> {
  late final TextEditingController _text;
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _text = TextEditingController(text: '${widget.value}');
    _focus = FocusNode()..addListener(_onFocus);
  }

  @override
  void didUpdateWidget(AmountStepper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value == oldWidget.value) return;
    // Keep an empty field while the parent is 0 so a new amount can be typed.
    if (_focus.hasFocus && _text.text.isEmpty && widget.value == 0) return;
    if (_parse(_text.text) != widget.value) _show(widget.value);
  }

  @override
  void dispose() {
    _focus.dispose();
    _text.dispose();
    super.dispose();
  }

  void _onFocus() {
    if (_focus.hasFocus) {
      _text.selection = TextSelection(baseOffset: 0, extentOffset: _text.text.length);
    } else {
      _commit(_text.text);
    }
  }

  int? _parse(String raw) {
    if (raw.isEmpty) return 0;
    final whole = raw.split(RegExp(r'[.,]')).first;
    if (whole.isEmpty) return 0;
    return int.tryParse(whole);
  }

  void _show(int value) {
    final next = '$value';
    _text.value = TextEditingValue(text: next, selection: TextSelection.collapsed(offset: next.length));
  }

  void _typed(String raw) {
    final parsed = _parse(raw);
    if (parsed == null) return;
    final clamped = parsed.clamp(0, widget.max);
    if (clamped != parsed) _show(clamped);
    if (clamped != widget.value) widget.onChanged(clamped);
  }

  void _commit(String raw) {
    final clamped = (_parse(raw) ?? widget.value).clamp(0, widget.max);
    if (clamped != widget.value) widget.onChanged(clamped);
    _show(clamped);
  }

  void _step(int next) {
    _focus.unfocus();
    widget.onChanged(next.clamp(0, widget.max));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final style = Theme.of(context).textTheme.titleMedium;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: 'Less',
          onPressed: widget.value <= 0 ? null : () => _step(widget.value - widget.step),
          icon: Icon(Icons.remove_rounded, color: widget.value <= 0 ? c.muted : c.ink),
        ),
        Container(
          // Grows with large phone text, so the number isn't cut off.
          width: 20 + MediaQuery.textScalerOf(context).clamp(maxScaleFactor: 1.5).scale(72),
          margin: const EdgeInsets.only(right: 8),
          child: TextField(
            controller: _text,
            focusNode: _focus,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            textInputAction: TextInputAction.done,
            textAlign: TextAlign.center,
            style: widget.value == 0 ? style?.copyWith(color: c.muted) : style,
            inputFormatters: [_wholeMl, LengthLimitingTextInputFormatter(7)],
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: c.pill,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              suffixText: 'ml',
              suffixStyle: TextStyle(fontSize: 15, color: c.muted),
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
            onChanged: _typed,
            onSubmitted: _commit,
          ),
        ),
        RoundIconButton(icon: Icons.add_rounded, tooltip: 'More', size: 40, onPressed: () => _step(widget.value + widget.step)),
      ],
    );
  }
}

/// A big round choice: "Formula", "Wet".
class ChoiceCircle extends StatelessWidget {
  const ChoiceCircle({super.key, required this.label, required this.selected, required this.onTap, required this.fill});

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Color fill;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: 96,
          height: 96,
          alignment: Alignment.center,
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: selected ? fill : Colors.transparent,
            border: Border.all(color: c.ink, width: selected ? 2.5 : 1.2),
          ),
          child: Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
        ),
      ),
    );
  }
}

/// The free-text Notes row at the bottom of every sheet.
class NotesField extends StatelessWidget {
  const NotesField({super.key, required this.controller});

  final TextEditingController controller;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      child: TextField(
        controller: controller,
        minLines: 1,
        maxLines: 4,
        maxLength: 4000,
        decoration: const InputDecoration(
          hintText: 'Notes',
          border: InputBorder.none,
          counterText: '',
        ),
      ),
    );
  }
}

/// A pill chip with an icon, for routine and measurement choices.
class PresetChip extends StatelessWidget {
  const PresetChip({super.key, required this.label, required this.icon, required this.selected, required this.onTap});

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return FilterChip(
      avatar: Icon(icon, size: 18, color: selected ? context.colors.onChosen : context.colors.ink),
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
    );
  }
}

/// Asks how many minutes a side took. Null when cancelled.
Future<Duration?> askMinutes(BuildContext context, String title, Duration current, {int max = 600}) async {
  final text = await askText(
    context,
    title: title,
    initial: current.inMinutes == 0 ? '' : '${current.inMinutes}',
    hint: '0',
    suffix: 'min',
    maxLength: 3,
    keyboardType: TextInputType.number,
  );
  if (text == null) return null;
  final minutes = int.tryParse(text.trim()) ?? 0;
  return Duration(minutes: minutes.clamp(0, max));
}

/// "Discard this timer?" Resolves to true to discard, false to keep it running.
Future<bool?> confirmDiscardTimer(BuildContext context) => showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Discard this timer?'),
        content: const Text('The time counted so far will not be saved.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Keep timer')),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text('Discard')),
        ],
      ),
    );
