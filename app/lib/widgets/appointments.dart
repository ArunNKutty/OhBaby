import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/appointment.dart';
import '../models/entry.dart';
import '../theme.dart';
import 'common.dart';

String _joined(Iterable<String> parts) => parts.where((p) => p.isNotEmpty).join(' · ');

/// "Dr Patel · Riverside clinic", or empty.
String withAndPlace(Appointment a) => _joined([a.withWhom, a.place]);

/// The next appointment in one line on Today, until it is dismissed.
class AppointmentBanner extends StatelessWidget {
  const AppointmentBanner({super.key, required this.appointment, required this.now, required this.onTap, required this.onDismiss});

  final Appointment appointment;
  final DateTime now;
  final VoidCallback onTap;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final start = appointment.start;
    return Material(
      color: c.card,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 4, 4),
          child: Row(
            children: [
              Icon(appointment.kind.icon, size: 22, color: c.tint(TintKind.pump).line),
              const SizedBox(width: 12),
              Expanded(
                child: Text.rich(
                  TextSpan(children: [
                    TextSpan(text: appointment.title, style: TextStyle(fontWeight: FontWeight.w700, color: c.ink)),
                    TextSpan(
                      text: '  ${relativeDay(start, now)}, ${DateFormat('EEE d MMM · HH:mm').format(start)}',
                      style: TextStyle(color: c.muted),
                    ),
                  ]),
                  // Not cut: a long title would push the date out.
                  style: const TextStyle(fontSize: 14),
                ),
              ),
              IconButton(tooltip: 'Dismiss', onPressed: onDismiss, icon: Icon(Icons.close_rounded, size: 20, color: c.muted)),
            ],
          ),
        ),
      ),
    );
  }
}

/// One appointment in a list. A visit that is over shows its notes, or asks
/// for them.
class AppointmentRow extends StatelessWidget {
  const AppointmentRow(
      {super.key, required this.appointment, required this.now, required this.onTap, this.showDate = false, this.readOnly = false});

  final Appointment appointment;
  final DateTime now;

  final VoidCallback onTap;

  /// For a member who may only look: no prompt to add notes.
  final bool readOnly;

  /// False in a list that is already about one day.
  final bool showDate;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final a = appointment;
    final over = a.isOver(now);
    final muted = TextStyle(fontSize: 13, color: c.muted);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Row(
          children: [
            Opacity(opacity: over ? 0.55 : 1, child: TypeIcon(EntryType.pump, icon: a.kind.icon, size: 36)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: over ? c.muted : null)),
                  Text(_joined([DateFormat(showDate ? 'EEE d MMM · HH:mm' : 'HH:mm').format(a.start), withAndPlace(a)]), style: muted),
                  if (over && a.visitNotes.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(Icons.edit_note_rounded, size: 16, color: c.muted),
                          const SizedBox(width: 6),
                          Expanded(child: Text(a.visitNotes, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted)),
                        ],
                      ),
                    )
                  else if (over && !readOnly)
                    const _AddVisitNotes(),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: c.muted),
          ],
        ),
      ),
    );
  }
}

/// A past visit: the notes first, then who and where.
class PastVisitRow extends StatelessWidget {
  const PastVisitRow({super.key, required this.appointment, required this.onTap, this.readOnly = false});

  final Appointment appointment;
  final VoidCallback onTap;
  final bool readOnly;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final a = appointment;
    final muted = TextStyle(fontSize: 13, color: c.muted);
    final details = withAndPlace(a);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text(a.title, style: Theme.of(context).textTheme.titleMedium)),
                const SizedBox(width: 12),
                Text(DateFormat('d MMM').format(a.start), style: muted),
              ],
            ),
            if (a.visitNotes.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(a.visitNotes, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: c.ink)),
              )
            else if (!readOnly)
              const _AddVisitNotes(),
            if (details.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(details, style: muted)),
          ],
        ),
      ),
    );
  }
}

class _AddVisitNotes extends StatelessWidget {
  const _AddVisitNotes();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          'Add visit notes',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: context.colors.tint(TintKind.pump).line),
        ),
      );
}
