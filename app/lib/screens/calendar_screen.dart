import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/feeding_store.dart';
import '../models/appointment.dart';
import '../models/entry.dart';
import '../models/trends.dart';
import '../sheets/appointment_sheet.dart';
import '../theme.dart';
import '../widgets/appointments.dart';
import '../widgets/baby_header.dart';
import '../widgets/common.dart';

/// Appointments: the next one, a month to look around in, and past visits.
class CalendarScreen extends StatefulWidget {
  const CalendarScreen({super.key, required this.store, required this.onOpenProfile});

  final FeedingStore store;
  final VoidCallback onOpenProfile;

  @override
  State<CalendarScreen> createState() => _CalendarScreenState();
}

class _CalendarScreenState extends State<CalendarScreen> {
  /// Null until a day is tapped, so an app left open moves on to the new day.
  DateTime? _picked;

  /// Null shows the month of the selected day.
  DateTime? _browsed;

  DateTime get _day => _picked ?? dateOnly(widget.store.now());
  DateTime get _month => _browsed ?? DateTime(_day.year, _day.month);

  void _select(DateTime day) => setState(() {
        _picked = dateOnly(day);
        _browsed = null;
      });

  void _browse(int months) => setState(() => _browsed = DateTime(_month.year, _month.month + months));

  void _edit(Appointment a) => showAppointmentSheet(context, widget.store, existing: a);

  /// A viewer in a family reads the appointment instead of changing it.
  void _open(Appointment a) => widget.store.canEdit ? _edit(a) : _read(a);

  void _read(Appointment a) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(a.title),
          scrollable: true,
          content: Text([
            DateFormat('EEE d MMM · HH:mm').format(a.start),
            withAndPlace(a),
            if (a.notes.isNotEmpty) 'To ask or bring\n${a.notes}',
            if (a.visitNotes.isNotEmpty) 'Visit notes\n${a.visitNotes}',
          ].where((line) => line.isNotEmpty).join('\n\n')),
          actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close'))],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: Colors.transparent,
      floatingActionButton: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) => widget.store.canEdit
            ? FloatingActionButton.extended(
                heroTag: 'add-appointment',
                onPressed: () => showAppointmentSheet(context, widget.store, day: _day),
                backgroundColor: c.primary,
                foregroundColor: c.onPrimary,
                shape: const StadiumBorder(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add appointment', style: TextStyle(fontSize: 16)),
              )
            : const SizedBox.shrink(),
      ),
      body: ListenableBuilder(
        listenable: widget.store,
        builder: (context, _) {
          final now = widget.store.now();
          final all = widget.store.appointments;
          final next = widget.store.nextAppointment;
          final onDay = all.where((a) => isSameDay(a.start, _day)).toList();
          final upcoming = all.where((a) => !a.isOver(now)).take(10).toList();
          final past = all.reversed.where((a) => a.isOver(now)).take(20).toList();
          return CustomScrollView(slivers: [
            BabySliverHeader(store: widget.store, onTap: widget.onOpenProfile),
            SliverPadding(
              padding: const EdgeInsets.only(top: 20, bottom: 120),
              sliver: SliverList.list(children: [
                if (next != null)
                  _Section(label: 'Next up', child: _NextUp(appointment: next, now: now, onTap: () => _select(next.start))),
                _Section(
                  child: AppCard(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _MonthGrid(
                          month: _month,
                          selected: _day,
                          today: now,
                          busy: {for (final a in all) dateOnly(a.start)},
                          onSelect: _select,
                          onBrowse: _browse,
                        ),
                        const SizedBox(height: 12),
                        const Divider(),
                        const SizedBox(height: 16),
                        Text(isSameDay(_day, now) ? 'Today' : DateFormat('EEEE d MMMM').format(_day), style: textTheme.titleMedium),
                        const SizedBox(height: 4),
                        if (onDay.isEmpty)
                          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Nothing planned.', style: textTheme.bodyMedium))
                        else
                          for (final a in onDay) AppointmentRow(appointment: a, now: now, onTap: () => _open(a), readOnly: !widget.store.canEdit),
                      ],
                    ),
                  ),
                ),
                if (upcoming.isNotEmpty)
                  _Section(
                    label: 'Upcoming',
                    child: _Rows([for (final a in upcoming) AppointmentRow(appointment: a, now: now, showDate: true, onTap: () => _open(a), readOnly: !widget.store.canEdit)]),
                  ),
                if (past.isNotEmpty)
                  _Section(
                    label: 'Past visits',
                    child: _Rows([for (final a in past) PastVisitRow(appointment: a, onTap: () => _open(a), readOnly: !widget.store.canEdit)]),
                  ),
              ]),
            ),
          ]);
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({this.label, required this.child});

  final String? label;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (label != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: SectionLabel(label!)),
            child,
          ],
        ),
      );
}

/// A card of rows with a line between them.
class _Rows extends StatelessWidget {
  const _Rows(this.rows);

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) => AppCard(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            for (final (i, row) in rows.indexed) ...[if (i > 0) const Divider(), row],
          ],
        ),
      );
}

class _NextUp extends StatelessWidget {
  const _NextUp({required this.appointment, required this.now, required this.onTap});

  final Appointment appointment;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final a = appointment;
    final details = withAndPlace(a);
    return Material(
      color: c.card,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              TypeIcon(EntryType.pump, icon: a.kind.icon, size: 48),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a.title, style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 2),
                    Text(
                      '${DateFormat('EEE d MMM · HH:mm').format(a.start)} · ${relativeDay(a.start, now)}',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.ink),
                    ),
                    if (details.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text(details, style: TextStyle(fontSize: 13, color: c.muted)),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({
    required this.month,
    required this.selected,
    required this.today,
    required this.busy,
    required this.onSelect,
    required this.onBrowse,
  });

  /// The first of the month.
  final DateTime month;
  final DateTime selected;
  final DateTime today;

  /// The days with an appointment.
  final Set<DateTime> busy;
  final ValueChanged<DateTime> onSelect;
  final ValueChanged<int> onBrowse;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Day 1 sits under its weekday; numbers outside the month stay blank.
    final blanks = month.weekday - DateTime.monday;
    final days = DateTime(month.year, month.month + 1, 0).day;
    return Column(
      children: [
        Row(
          children: [
            const SizedBox(width: 6),
            Expanded(child: Text(DateFormat('MMMM yyyy').format(month), style: Theme.of(context).textTheme.titleLarge)),
            RoundIconButton(icon: Icons.chevron_left_rounded, tooltip: 'Previous month', size: 40, onPressed: () => onBrowse(-1)),
            const SizedBox(width: 8),
            RoundIconButton(icon: Icons.chevron_right_rounded, tooltip: 'Next month', size: 40, onPressed: () => onBrowse(1)),
          ],
        ),
        const SizedBox(height: 12),
        ExcludeSemantics(
          child: Row(
            children: [
              for (final letter in const ['M', 'T', 'W', 'T', 'F', 'S', 'S'])
                Expanded(
                  child: Text(letter, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.muted)),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        for (var first = 1 - blanks; first <= days; first += 7)
          Row(
            children: [
              for (var d = first; d < first + 7; d++)
                Expanded(child: d < 1 || d > days ? const SizedBox.shrink() : _day(context, DateTime(month.year, month.month, d))),
            ],
          ),
      ],
    );
  }

  Widget _day(BuildContext context, DateTime day) {
    final c = context.colors;
    final on = isSameDay(day, selected);
    final isToday = isSameDay(day, today);
    final planned = busy.contains(day);
    return Semantics(
      button: true,
      selected: on,
      label: '${DateFormat('EEEE d MMMM').format(day)}${planned ? ', has appointments' : ''}',
      excludeSemantics: true,
      onTap: () => onSelect(day),
      child: InkWell(
        onTap: () => onSelect(day),
        borderRadius: BorderRadius.circular(22),
        child: SizedBox(
          height: 46,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: on ? c.selected : null,
                  border: isToday && !on ? Border.all(color: c.ink, width: 1.5) : null,
                ),
                child: Text('${day.day}', style: TextStyle(fontSize: 15, color: c.ink, fontWeight: on || isToday ? FontWeight.w700 : FontWeight.w400)),
              ),
              const SizedBox(height: 2),
              Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(shape: BoxShape.circle, color: planned ? c.tint(TintKind.pump).line : null),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
