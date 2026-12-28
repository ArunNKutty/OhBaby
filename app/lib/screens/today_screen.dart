import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/trends.dart';
import '../sheets/add_entry_sheet.dart';
import '../theme.dart';
import '../widgets/appointments.dart';
import '../widgets/common.dart';
import '../widgets/quick_add.dart';
import '../widgets/timeline.dart';
import '../widgets/timer_card.dart';

class TodayScreen extends StatefulWidget {
  const TodayScreen({
    super.key,
    required this.store,
    required this.day,
    required this.onOpenCalendar,
    required this.onOpenProfile,
  });

  final FeedingStore store;
  final VoidCallback onOpenCalendar;
  final VoidCallback onOpenProfile;

  /// The day shown. Trends sets it when a day is tapped.
  final ValueNotifier<DateTime> day;

  @override
  State<TodayScreen> createState() => _TodayScreenState();
}

class _TodayScreenState extends State<TodayScreen> {
  /// Swiped away but not deleted yet: the delete happens when the Undo
  /// snackbar closes, so an undo never races a delete on the server.
  final Set<String> _pendingDelete = {};

  /// Repaints each second while a timer runs, so its card counts.
  /// Also repaints when the date changes, so Quick add does not reorder under
  /// the first tap of the new day.
  Timer? _tick;

  /// The date on screen was last drawn for.
  late DateTime _painted;

  FeedingStore get store => widget.store;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted && (store.liveTimer?.isRunning == true || store.sleepSince != null || !isSameDay(store.now(), _painted))) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  void _swiped(Entry entry) {
    setState(() => _pendingDelete.add(entry.id));
    final messenger = ScaffoldMessenger.of(context)..hideCurrentSnackBar();
    messenger
        .showSnackBar(SnackBar(
          content: const Text('Entry deleted'),
          action: SnackBarAction(label: 'Undo', onPressed: () {}),
          duration: const Duration(seconds: 5),
          // A snackbar with an action stays until dismissed unless told
          // otherwise, and the delete only happens once this one goes.
          persist: false,
        ))
        .closed
        .then((reason) async {
      if (reason == SnackBarClosedReason.action) {
        if (mounted) setState(() => _pendingDelete.remove(entry.id));
        return;
      }
      await store.delete(entry.id);
      store.track('entry_deleted', {'type': entry.type.name});
      _pendingDelete.remove(entry.id);
    });
  }

  /// Saves a quick-add entry straight away, with Undo.
  Future<void> _quickSave(Entry entry, String what) async {
    await store.upsert(entry);
    store.track('quick_add', {'type': entry.type.name});
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text('Logged $what'),
        action: SnackBarAction(label: 'Undo', onPressed: () => store.delete(entry.id)),
        persist: false,
      ));
  }

  Future<void> _pickDay() async {
    final now = store.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: widget.day.value,
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      helpText: 'Go to a day',
    );
    if (picked != null) widget.day.value = dateOnly(picked);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: Listenable.merge([store, widget.day]),
      builder: (context, _) {
        final now = _painted = store.now();
        final day = widget.day.value;
        final isToday = isSameDay(day, now);
        final appointment = store.bannerAppointment;
        final entries = entriesOnDay(store.entries, day).where((e) => !_pendingDelete.contains(e.id)).toList().reversed.toList();
        final timer = store.liveTimer;
        final sleepSince = store.sleepSince;
        final birth = store.birthDate;
        final age = birth == null ? '' : ageLabel(birth, now);
        return Material(
            color: context.colors.bg,
            child: CustomScrollView(slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _BabyHeader(
                  name: store.babyName,
                  age: age,
                  photo: store.babyPhoto,
                  textScaler: MediaQuery.textScalerOf(context),
                  onTap: widget.onOpenProfile,
                ),
              ),
              SliverList.list(children: [
                ClipPath(
                  clipper: const _PanelCurve(),
                  child: Material(
                    color: context.colors.panel,
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (store.canEdit && (birth == null || store.babyName == 'My baby'))
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                              child: _BabyDetailsCard(name: store.babyName, needsBirthDate: birth == null, onAdd: widget.onOpenProfile),
                            ),
                          if (appointment != null)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                              child: AppointmentBanner(
                                appointment: appointment,
                                now: now,
                                onTap: widget.onOpenCalendar,
                                onDismiss: () => store.dismissAppointment(appointment.id),
                              ),
                            ),
                          if (store.canEdit) ...[
                            if (timer != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                                child: TimerCard(store: store, timer: timer),
                              ),
                            if (sleepSince != null)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
                                child: TimerCard.sleep(store: store, since: sleepSince),
                              ),
                            const Padding(padding: EdgeInsets.fromLTRB(20, 22, 20, 10), child: SectionLabel('Quick add')),
                            QuickAdd(store: store, onLog: _quickSave),
                          ] else
                            Padding(
                              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                              child: Text('View only: you see the same log as the family, but cannot add or change entries.',
                                  style: textTheme.bodyMedium),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (store.entries.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _FirstEntryCard(
                      babyName: store.babyName,
                      onAdd: store.canEdit ? () => showAddEntry(context, store) : null,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: AppCard(
                      raised: true,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _DayHeader(
                            day: day,
                            now: now,
                            onPick: _pickDay,
                            onPrevious: () => widget.day.value = DateTime(day.year, day.month, day.day - 1),
                            onNext: isToday ? null : () => widget.day.value = DateTime(day.year, day.month, day.day + 1),
                          ),
                          if (isToday) ...[
                            const SizedBox(height: 14),
                            _LastFeeding(store: store, now: now),
                          ],
                          const SizedBox(height: 14),
                          _Pills(totals: Totals.of(entries)),
                          const SizedBox(height: 22),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.baseline,
                            textBaseline: TextBaseline.alphabetic,
                            children: [
                              Text('Timeline', style: textTheme.titleLarge),
                              const SizedBox(width: 10),
                              Flexible(
                                child: Text(entries.length == 1 ? '1 entry' : '${entries.length} entries',
                                    maxLines: 1, overflow: TextOverflow.ellipsis, style: textTheme.bodyMedium),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (entries.isEmpty)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 16),
                              child: Text(
                                switch ((isToday, store.canEdit)) {
                                  (false, _) => 'Nothing was logged on this day.',
                                  (true, true) => 'A fresh new day. Log the first feed when it happens.',
                                  (true, false) => 'Nothing logged yet today.',
                                },
                                style: textTheme.bodyMedium,
                              ),
                            )
                          else ...[
                            for (var i = 0; i < entries.length; i++)
                              if (!store.canEdit)
                                TimelineRow(entry: entries[i], first: i == 0, last: i == entries.length - 1)
                              else
                                Dismissible(
                                  key: ValueKey(entries[i].id),
                                  direction: DismissDirection.endToStart,
                                  background: Container(
                                    alignment: Alignment.centerRight,
                                    padding: const EdgeInsets.only(right: 16),
                                    decoration: BoxDecoration(color: context.colors.danger, borderRadius: BorderRadius.circular(12)),
                                    child: const Icon(Icons.delete_outline_rounded, color: Colors.white),
                                  ),
                                  onDismissed: (_) => _swiped(entries[i]),
                                  child: TimelineRow(
                                    entry: entries[i],
                                    first: i == 0,
                                    last: i == entries.length - 1,
                                    onTap: () => openEntrySheet(context, store, entries[i].type, existing: entries[i]),
                                  ),
                                ),
                            if (store.canEdit) ...[
                              const SizedBox(height: 12),
                              Text('Tap to edit · swipe left to delete', style: textTheme.bodySmall?.copyWith(color: context.colors.muted)),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
              ]),
              // Clear of the add button.
              const SliverToBoxAdapter(child: SizedBox(height: 120)),
            ]));
      },
    );
  }
}

/// The baby's photo and name at the top of Today. They shrink into a bar that
/// stays put as the day scrolls under it.
class _BabyHeader extends SliverPersistentHeaderDelegate {
  const _BabyHeader({required this.name, required this.age, required this.photo, required this.textScaler, required this.onTap});

  final String name;
  final String age;
  final Uint8List? photo;
  final TextScaler textScaler;
  final VoidCallback onTap;

  // Sizes are scaled here once, so the heights below match what is drawn.
  double get _bigName => textScaler.scale(30);
  double get _smallName => textScaler.scale(20);
  double get _ageSize => textScaler.scale(14);

  static const _nameLine = 1.25;
  static const _ageLine = 1.45;

  // Each drawn line rounds up to whole pixels, part way through the shrink too.
  static const _slack = 2.0;

  @override
  double get maxExtent => 16 + max(72, (_bigName * _nameLine + _ageSize * _ageLine).ceilToDouble() + _slack) + 8;

  @override
  double get minExtent => 8 + max(40, (_smallName * _nameLine).ceilToDouble() + _slack) + 8;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final textTheme = Theme.of(context).textTheme;
    final t = (shrinkOffset / (maxExtent - minExtent)).clamp(0.0, 1.0);
    return Material(
      color: context.colors.panel,
      surfaceTintColor: Colors.transparent,
      elevation: t == 1 ? 2 : 0,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.fromLTRB(20, lerpDouble(16, 8, t)!, 20, 8),
          child: Row(
            children: [
              BabyAvatar(photo: photo, size: lerpDouble(72, 40, t)!),
              SizedBox(width: lerpDouble(16, 12, t)),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textScaler: TextScaler.noScaling,
                      style: textTheme.headlineLarge?.copyWith(fontSize: lerpDouble(_bigName, _smallName, t), height: _nameLine),
                    ),
                    if (age.isNotEmpty && t < 1)
                      ClipRect(
                        child: Align(
                          alignment: Alignment.topLeft,
                          heightFactor: 1 - t,
                          child: Opacity(
                            opacity: (1 - 2 * t).clamp(0.0, 1.0),
                            child: Text(
                              age,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textScaler: TextScaler.noScaling,
                              style: textTheme.bodyMedium?.copyWith(fontSize: _ageSize, height: _ageLine),
                            ),
                          ),
                        ),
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

  @override
  bool shouldRebuild(_BabyHeader old) => true;
}

/// A bottom edge that dips in the middle.
class _PanelCurve extends CustomClipper<Path> {
  const _PanelCurve();

  @override
  Path getClip(Size size) => Path()
    ..lineTo(0, size.height - 10)
    ..quadraticBezierTo(size.width / 2, size.height + 10, size.width, size.height - 10)
    ..lineTo(size.width, 0)
    ..close();

  @override
  bool shouldReclip(_PanelCurve old) => false;
}

/// Asks for the name or birthday that is still missing.
class _BabyDetailsCard extends StatelessWidget {
  const _BabyDetailsCard({required this.name, required this.needsBirthDate, required this.onAdd});

  final String name;
  final bool needsBirthDate;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AppCard(
      raised: true,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name == 'My baby' ? 'Tell us about your little one' : "Add $name's date of birth", style: textTheme.titleMedium),
          if (needsBirthDate) ...[
            const SizedBox(height: 4),
            Text('Today and the health passport can then show how old they are.', style: textTheme.bodyMedium),
          ],
          const SizedBox(height: 12),
          FilledButton(onPressed: onAdd, child: const Text('Add details')),
        ],
      ),
    );
  }
}

/// Instead of an empty day, until anything has been logged.
class _FirstEntryCard extends StatelessWidget {
  const _FirstEntryCard({required this.babyName, this.onAdd});

  final String babyName;

  /// Null for a member who may only look.
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final whose = babyName == 'My baby' ? 'your baby' : babyName;
    return AppCard(
      raised: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const TypeIcon(EntryType.bottle, size: 52),
          const SizedBox(height: 16),
          Text(onAdd == null ? 'Nothing logged yet' : 'Start with the next feed', style: textTheme.headlineSmall),
          const SizedBox(height: 4),
          Text(
            onAdd == null
                ? 'The day fills in here once the family logs something.'
                : 'Tap when a feed or diaper change happens, or add one from earlier. '
                    "Each one fills in $whose's day, so there's nothing to remember.",
            style: textTheme.bodyMedium,
          ),
          if (onAdd != null) ...[
            const SizedBox(height: 20),
            FilledButton(onPressed: onAdd, child: const Text('Log the first entry')),
          ],
        ],
      ),
    );
  }
}

class _DayHeader extends StatelessWidget {
  const _DayHeader({required this.day, required this.now, required this.onPick, required this.onPrevious, this.onNext});

  final DateTime day;
  final DateTime now;
  final VoidCallback onPick;
  final VoidCallback onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final title = isSameDay(day, now)
        ? 'Today'
        : isSameDay(day, yesterday)
            ? 'Yesterday'
            : DateFormat('EEEE').format(day);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: textTheme.headlineMedium),
              Semantics(
                button: true,
                hint: 'Go to a day',
                child: InkWell(
                  onTap: onPick,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: Text(
                            DateFormat('d MMMM y').format(day),
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontWeight: FontWeight.w700, color: c.muted, fontSize: 15),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(Icons.calendar_month_outlined, size: 18, color: c.muted),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        RoundIconButton(icon: Icons.chevron_left_rounded, tooltip: 'Previous day', onPressed: onPrevious),
        const SizedBox(width: 6),
        RoundIconButton(icon: Icons.chevron_right_rounded, tooltip: 'Next day', onPressed: onNext),
      ],
    );
  }
}

/// "Last feeding 2 h 29 m ago · Formula 150 ml".
class _LastFeeding extends StatelessWidget {
  const _LastFeeding({required this.store, required this.now});

  final FeedingStore store;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final last = store.lastFeeding;
    if (last == null) return Text('No feeding logged yet.', style: TextStyle(color: c.muted, fontSize: 15));
    final ago = now.difference(last.end.isAfter(now) ? now : last.end);
    final what =
        last.type == EntryType.breast ? 'Breastfeeding ${formatDuration(last.breastDuration)}' : '${last.type.shortLabel} ${last.amountMl} ml';
    return Text.rich(
      TextSpan(children: [
        const TextSpan(text: 'Last feeding '),
        TextSpan(text: '${formatDuration(ago)} ago', style: TextStyle(fontWeight: FontWeight.w700, color: c.ink)),
        TextSpan(text: ' · $what'),
      ]),
      style: TextStyle(color: c.muted, fontSize: 15),
    );
  }
}

class _Pills extends StatelessWidget {
  const _Pills({required this.totals});

  final Totals totals;

  @override
  Widget build(BuildContext context) {
    final pills = [
      if (totals.breast > Duration.zero) SummaryPill(type: EntryType.breast, value: formatDuration(totals.breast), label: 'breastfed'),
      if (totals.bottleMl > 0) SummaryPill(type: EntryType.bottle, value: '${totals.bottleMl} ml', label: 'bottle'),
      if (totals.pumpedMl > 0) SummaryPill(type: EntryType.pump, value: '${totals.pumpedMl} ml', label: 'pumped'),
      if (totals.diapers > 0) SummaryPill(type: EntryType.diaper, value: '${totals.diapers}', label: totals.diapers == 1 ? 'diaper' : 'diapers'),
    ];
    if (pills.isEmpty) return const SizedBox.shrink();
    // Two to a row.
    return LayoutBuilder(
      builder: (context, box) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [for (final pill in pills) SizedBox(width: (box.maxWidth - 8) / 2, child: pill)],
      ),
    );
  }
}
