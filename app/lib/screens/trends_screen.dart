import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/trends.dart';
import '../sheets/add_entry_sheet.dart';
import '../sheets/presets.dart';
import '../theme.dart';
import '../widgets/baby_header.dart';
import '../widgets/common.dart';
import '../widgets/timeline.dart';

class TrendsScreen extends StatefulWidget {
  const TrendsScreen({super.key, required this.store, required this.onOpenDay, required this.onOpenProfile});

  final FeedingStore store;
  final ValueChanged<DateTime> onOpenDay;
  final VoidCallback onOpenProfile;

  @override
  State<TrendsScreen> createState() => _TrendsScreenState();
}

class _TrendsScreenState extends State<TrendsScreen> {
  /// First of the 7 days shown. Null follows today.
  DateTime? _start;

  FeedingStore get store => widget.store;

  DateTime get _latest => addDays(store.now(), 1 - trendDays);

  DateTime get start => _start ?? _latest;

  void _show(DateTime start) => setState(() => _start = start.isBefore(_latest) ? start : null);

  String _range() {
    final last = addDays(start, trendDays - 1);
    final from = DateFormat(start.month == last.month ? 'd' : 'd MMM').format(start);
    return '$from – ${DateFormat('d MMM y').format(last)}';
  }

  Future<void> _pickLastDay() async {
    final now = store.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: addDays(start, trendDays - 1),
      firstDate: DateTime(now.year - 3),
      lastDate: now,
      helpText: 'Show the 7 days up to',
    );
    if (picked != null) _show(addDays(picked, 1 - trendDays));
  }

  Future<void> _addBack(List<TrendCard> closed) async {
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 20),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Add a card', style: Theme.of(context).textTheme.titleLarge),
            ),
            for (final card in closed)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: _icon(card, 36),
                title: Text(card.title, style: Theme.of(context).textTheme.titleMedium),
                subtitle: Text(card.value),
                trailing: Icon(Icons.add_rounded, color: context.colors.ink),
                onTap: () => Navigator.pop(context, card.id),
              ),
          ],
        ),
      ),
    );
    if (id != null) await store.setTrendClosed(id, false);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final birth = store.birthDate;
        return CustomScrollView(
          slivers: [
            SliverPersistentHeader(
              pinned: true,
              delegate: BabyHeader(
                name: store.babyName,
                age: birth == null ? '' : ageLabel(birth, store.now()),
                photo: store.babyPhoto,
                textScaler: MediaQuery.textScalerOf(context),
                onTap: widget.onOpenProfile,
              ),
            ),
            SliverPadding(
              padding: const EdgeInsets.only(bottom: 40),
              sliver: SliverList.list(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                  child: Text('Trends', style: textTheme.headlineLarge),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: AppCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: store.entries.isEmpty ? _empty(context) : _content(context),
                    ),
                  ),
                ),
              ]),
            ),
          ],
        );
      },
    );
  }

  List<Widget> _empty(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final whose = store.babyName == 'My baby' ? 'your baby' : store.babyName;
    return [
      Text('Your patterns will show up here', style: textTheme.headlineSmall),
      const SizedBox(height: 4),
      Text(
        "Log for a couple of days and Trends shows $whose's daily averages for feeds, sleep and diapers, "
        'and how this week compares with the last.',
        style: textTheme.bodyMedium,
      ),
      if (store.canEdit) ...[
        const SizedBox(height: 20),
        FilledButton(onPressed: () => showAddEntry(context, store), child: const Text('Log the first entry')),
      ],
    ];
  }

  List<Widget> _content(BuildContext context) {
    final c = context.colors;
    final textTheme = Theme.of(context).textTheme;
    final note = TextStyle(color: c.muted, fontSize: 13);
    final now = store.now();
    final isCurrent = start == _latest;
    final closedIds = store.closedTrends;
    final cards = trendCards(store.entries, start, now);
    final open = cards.where((card) => !closedIds.contains(card.id)).toList();
    final closed = cards.where((card) => closedIds.contains(card.id)).toList();
    Widget cell(int i) => Expanded(
          child: i < open.length ? _Card(open[i], onClose: () => store.setTrendClosed(open[i].id, true)) : const SizedBox.shrink(),
        );
    return [
      Row(
        children: [
          Expanded(
            child: InkWell(
              onTap: _pickLastDay,
              borderRadius: BorderRadius.circular(8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isCurrent ? 'Last 7 days' : '7 days to ${DateFormat('d MMM').format(addDays(start, trendDays - 1))}',
                    style: textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 2),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          _range(),
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontWeight: FontWeight.w700, color: c.muted),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Icon(Icons.calendar_month_outlined, size: 18, color: c.muted),
                    ],
                  ),
                ],
              ),
            ),
          ),
          RoundIconButton(
            icon: Icons.chevron_left_rounded,
            tooltip: 'Previous 7 days',
            onPressed: () => _show(addDays(start, -trendDays)),
          ),
          const SizedBox(width: 4),
          RoundIconButton(
            icon: Icons.chevron_right_rounded,
            tooltip: 'Next 7 days',
            onPressed: isCurrent ? null : () => _show(addDays(start, trendDays)),
          ),
        ],
      ),
      const SizedBox(height: 24),
      if (isCurrent) Text("Today is added once it's over.", style: note),
      const SizedBox(height: 12),
      for (var i = 0; i < open.length; i += 2)
        Padding(
          padding: EdgeInsets.only(top: i == 0 ? 0 : 8),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [cell(i), const SizedBox(width: 8), cell(i + 1)],
            ),
          ),
        ),
      if (open.isEmpty) Text('All closed. Add a card to see an average again.', style: note),
      if (closed.isNotEmpty) ...[
        const SizedBox(height: 16),
        OutlinedButton.icon(
          onPressed: () => _addBack(closed),
          style: OutlinedButton.styleFrom(side: BorderSide(color: c.divider, width: 1.5)),
          icon: const Icon(Icons.add_rounded),
          label: Text('Add a card (${closed.length})'),
        ),
      ],
      const SizedBox(height: 24),
      Text('Each day', style: textTheme.titleMedium),
      Text('Tap a day to see its timeline.', style: note),
      const SizedBox(height: 12),
      for (final d in dayRows(store.entries, start)) ...[
        const Divider(),
        _DayRow(
          row: d,
          now: now,
          onTap: () => showDaySheet(context, d, onOpenDay: () => widget.onOpenDay(d.day)),
        ),
      ],
    ];
  }
}

Widget _icon(TrendCard card, double size) => TypeIcon(
      card.type,
      size: size,
      icon: card.type == EntryType.routine ? presetIcon(card.title, iconFor(EntryType.routine)) : null,
    );

/// An average and how it compares. Tapping lists the days behind it.
class _Card extends StatelessWidget {
  const _Card(this.card, {required this.onClose});

  final TrendCard card;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final canOpen = card.days.isNotEmpty;
    return Material(
      color: c.pill,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          InkWell(
            onTap: canOpen ? () => _showDays(context, card) : null,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 6, 4, 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _icon(card, 28),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerLeft,
                          child: Text(card.value, maxLines: 1, style: TextStyle(color: c.ink, fontSize: 20, fontWeight: FontWeight.w800)),
                        ),
                      ),
                      if (canOpen) Icon(Icons.chevron_right_rounded, size: 20, color: c.muted),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(card.title, style: TextStyle(color: c.ink, fontSize: 13, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(card.change, style: TextStyle(color: c.muted, fontSize: 11)),
                ],
              ),
            ),
          ),
          Positioned(
            top: 0,
            right: 0,
            child: IconButton(
              tooltip: 'Close ${card.title}',
              onPressed: onClose,
              iconSize: 16,
              color: c.muted,
              style: IconButton.styleFrom(fixedSize: const Size.square(40), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              icon: const Icon(Icons.close_rounded),
            ),
          ),
        ],
      ),
    );
  }
}

/// "♥ 36m  🍼 360 ml  💧 100 ml  🚼 5": a day's totals, leaving out what is zero.
class DaySummary extends StatelessWidget {
  const DaySummary({super.key, required this.totals, this.oneLine = false});

  final Totals totals;

  /// Keep to one line, shrinking a little if the row is narrow.
  final bool oneLine;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    Widget item(EntryType type, String text) => oneLine
        ? _RowItem(iconFor(type), c.tintFor(type).line, text)
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(iconFor(type), size: 20, color: c.tintFor(type).line),
              const SizedBox(width: 6),
              Text(text, style: TextStyle(color: c.ink, fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          );
    final t = totals;
    final items = [
      if (t.breast > Duration.zero) item(EntryType.breast, formatCompact(t.breast)),
      if (t.bottleMl > 0) item(EntryType.bottle, '${t.bottleMl} ml'),
      if (t.pumpedMl > 0) item(EntryType.pump, '${t.pumpedMl} ml'),
      if (t.diapers > 0) item(EntryType.diaper, '${t.diapers}'),
    ];
    if (oneLine) {
      return FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Row(children: [for (final (i, w) in items.indexed) Padding(padding: EdgeInsets.only(left: i == 0 ? 0 : 14), child: w)]),
      );
    }
    return Wrap(spacing: 16, runSpacing: 6, children: items);
  }
}

/// A small icon and its words in an "Each day" row.
class _RowItem extends StatelessWidget {
  const _RowItem(this.icon, this.color, this.text);

  final IconData icon;
  final Color color;
  final String text;

  @override
  Widget build(BuildContext context) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 4),
          Flexible(
            child: Text(text, overflow: TextOverflow.ellipsis, style: TextStyle(color: context.colors.muted, fontSize: 13)),
          ),
        ],
      );
}

/// What a day had besides feeds, pumping and diapers: one item for each routine,
/// medicine, measurement and so on, routines first.
List<Widget> _otherItems(BuildContext context, List<Entry> entries) {
  final groups = <(EntryType, String), List<Entry>>{};
  for (final type in [EntryType.routine, EntryType.other]) {
    for (final e in entries) {
      if (e.type == type) groups.putIfAbsent((type, e.heading), () => []).add(e);
    }
  }
  return [
    for (final list in groups.values) _groupItem(context, list),
  ];
}

/// "Bath", "Bath ×2", "Sleep 2h 5m", "Weight 4.87 kg".
Widget _groupItem(BuildContext context, List<Entry> list) {
  final first = list.first;
  final time = list.fold(Duration.zero, (total, e) => total + e.routineDuration);
  final text = first.type != EntryType.routine && first.detail.isNotEmpty
      ? '${first.heading} ${first.detail}'
      : time > Duration.zero
          ? '${first.heading} ${formatCompact(time)}'
          : list.length > 1
              ? '${first.heading} ×${list.length}'
              : first.heading;
  return _RowItem(
    presetIcon(first.title, iconFor(first.type)),
    context.colors.tint(tintKindOf(first.type, OtherKind.of(first.title))).line,
    text,
  );
}

class _DayRow extends StatelessWidget {
  const _DayRow({required this.row, required this.now, required this.onTap});

  final DayRow row;
  final DateTime now;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = row.totals;
    final hasTotals = t.breast > Duration.zero || t.bottleMl > 0 || t.pumpedMl > 0 || t.diapers > 0;
    final others = _otherItems(context, row.entries);
    final note = TextStyle(color: c.muted, fontSize: 13);
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            SizedBox(
              width: 58,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(isSameDay(row.day, now) ? 'Today' : DateFormat('EEE').format(row.day), style: TextStyle(color: c.muted, fontSize: 11)),
                  Text(
                    DateFormat('d MMM').format(row.day),
                    style: TextStyle(color: c.ink, fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: !hasTotals && others.isEmpty
                  ? Text('Nothing logged', style: note)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (hasTotals) DaySummary(totals: t, oneLine: true),
                        if (hasTotals && others.isNotEmpty) const SizedBox(height: 6),
                        if (others.isNotEmpty) Wrap(spacing: 12, runSpacing: 4, children: others),
                      ],
                    ),
            ),
            Icon(Icons.chevron_right_rounded, size: 20, color: c.muted),
          ],
        ),
      ),
    );
  }
}

/// A day's timeline in a drawer, from the "Each day" list.
Future<void> showDaySheet(BuildContext context, DayRow row, {required VoidCallback onOpenDay}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, scroll) {
        final c = context.colors;
        final entries = row.entries.reversed.toList();
        return ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
          children: [
            Text(DateFormat('EEEE d MMMM').format(row.day), style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 10),
            DaySummary(totals: row.totals),
            const SizedBox(height: 16),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text('Nothing logged on this day.', style: TextStyle(color: c.muted, fontSize: 16)),
              ),
            for (var i = 0; i < entries.length; i++)
              TimelineRow(entry: entries[i], first: i == 0, last: i == entries.length - 1),
            const SizedBox(height: 16),
            OutlinedButton(
              onPressed: () {
                Navigator.pop(context);
                onOpenDay();
              },
              child: const Text('Open on Today to edit'),
            ),
          ],
        );
      },
    ),
  );
}

/// Each day behind a card's number, newest first.
Future<void> _showDays(BuildContext context, TrendCard card) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      clipBehavior: Clip.antiAlias,
      builder: (context) {
        final c = context.colors;
        final textTheme = Theme.of(context).textTheme;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: c.tintFor(card.type).bg,
              padding: const EdgeInsets.fromLTRB(4, 8, 52, 8),
              child: Row(
                children: [
                  IconButton(tooltip: 'Close', onPressed: () => Navigator.pop(context), icon: Icon(Icons.close_rounded, color: c.ink)),
                  Expanded(child: Text(card.title, textAlign: TextAlign.center, style: textTheme.headlineMedium)),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
                children: [
                  Row(
                    children: [
                      _icon(card, 36),
                      const SizedBox(width: 12),
                      Expanded(child: Text('Each day behind ${card.behind}', style: textTheme.bodyMedium)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  for (final (i, (day, value)) in card.days.indexed) ...[
                    if (i > 0) const Divider(),
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Row(
                        children: [
                          Expanded(child: Text(DateFormat('EEE d MMM').format(day), style: textTheme.bodyLarge)),
                          Text(value, style: textTheme.titleMedium),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
