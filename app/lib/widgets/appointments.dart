import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../models/appointment.dart';
import '../theme.dart';

String _joined(Iterable<String> parts) => parts.where((p) => p.isNotEmpty).join(' · ');

/// "Dr Patel · Riverside clinic", or empty.
String withAndPlace(Appointment a) => _joined([a.withWhom, a.place]);

/// The kind's icon on a soft blue circle.
class KindIcon extends StatelessWidget {
  const KindIcon(this.kind, {super.key, required this.size});

  final AppointmentKind kind;
  final double size;

  @override
  Widget build(BuildContext context) {
    final tint = context.colors.tint(TintKind.pump);
    return CircleAvatar(
      radius: size / 2,
      backgroundColor: tint.bg,
      child: Icon(kind.icon, size: size * 0.5, color: tint.fg),
    );
  }
}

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
                  style: const TextStyle(fontSize: 14),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(tooltip: 'Dismiss', onPressed: onDismiss, icon: Icon(Icons.close, size: 20, color: c.muted)),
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
  const AppointmentRow({super.key, required this.appointment, required this.now, required this.onTap, this.showDate = false});

  final Appointment appointment;
  final DateTime now;
  final VoidCallback onTap;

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
            Opacity(opacity: over ? 0.55 : 1, child: KindIcon(a.kind, size: 36)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(a.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(color: over ? c.muted : null)),
                  Text(_joined([DateFormat(showDate ? 'EEE d MMM · HH:mm' : 'HH:mm').format(a.start), withAndPlace(a)]), style: muted),
                  if (over)
                    if (a.visitNotes.isEmpty)
                      const _AddVisitNotes()
                    else
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(Icons.edit_note, size: 16, color: c.muted),
                            const SizedBox(width: 6),
                            Expanded(child: Text(a.visitNotes, maxLines: 2, overflow: TextOverflow.ellipsis, style: muted)),
                          ],
                        ),
                      ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, color: c.muted),
          ],
        ),
      ),
    );
  }
}

/// A past visit: the notes first, then who and where.
class PastVisitRow extends StatelessWidget {
  const PastVisitRow({super.key, required this.appointment, required this.onTap});

  final Appointment appointment;
  final VoidCallback onTap;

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
            if (a.visitNotes.isEmpty)
              const _AddVisitNotes()
            else
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(a.visitNotes, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: c.ink)),
              ),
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
