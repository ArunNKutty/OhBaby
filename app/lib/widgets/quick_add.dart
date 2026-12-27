import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/live_timer.dart';
import '../models/trends.dart';
import '../sheets/add_entry_sheet.dart';
import '../sheets/presets.dart';
import '../theme.dart';
import 'common.dart';

/// One button in Quick add.
class _Quick {
  const _Quick(this.action, this.type, this.title, this.subtitle, this.onTap, {this.icon, this.kind = OtherKind.other});

  final QuickAction action;
  final EntryType type;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final IconData? icon;
  final OtherKind kind;
}

/// The row of quick-add buttons on Today, most used first. Each can be closed,
/// and added back from the + at the end.
class QuickAdd extends StatelessWidget {
  const QuickAdd({super.key, required this.store, required this.onLog});

  final FeedingStore store;

  /// Saves an entry straight away. The text says what it was.
  final void Function(Entry entry, String what) onLog;

  /// Null when there is nothing to offer now: a second timer, or a bottle to
  /// repeat before the first one.
  _Quick? _button(BuildContext context, QuickAction action) {
    void open(EntryType type, {OtherKind kind = OtherKind.other, Entry? draft}) => openEntrySheet(context, store, type, kind: kind, draft: draft);
    void startTimer(EntryType type) => store.setLiveTimer(LiveTimer(type: type, start: store.now()));
    void log(EntryType type, String what, {int amountMl = 0, DiaperKind? diaper, String title = ''}) {
      final at = store.now();
      onLog(Entry(id: store.newId(), type: type, start: at, end: at, amountMl: amountMl, diaper: diaper, title: title), what);
    }

    _Quick diaper(DiaperKind kind) =>
        _Quick(action, EntryType.diaper, 'Diaper', kind.label, () => log(EntryType.diaper, 'diaper (${kind.label.toLowerCase()})', diaper: kind));

    final timing = store.liveTimer != null;
    final bottle = store.lastBottle;
    final last = store.lastRoutine;
    // A second sleep makes no sense while one is being timed.
    final routine = last?.title == sleep && store.sleepSince != null ? null : last?.title;

    /// The last timed routine again, as long as last time and ending now, to
    /// check and save. Sleep starts empty, ready for its timer.
    Entry timedDraft() {
      final now = store.now();
      final length = routine == sleep ? Duration.zero : last!.end.difference(last.start);
      return Entry(id: '', type: EntryType.routine, start: now.subtract(length), end: now, title: routine!);
    }

    return switch (action) {
      QuickAction.breast || QuickAction.pump when timing => null,
      QuickAction.breast => _Quick(action, EntryType.breast, 'Breastfeed', 'Next: ${store.nextSide.name} side', () => startTimer(EntryType.breast)),
      QuickAction.pump => _Quick(action, EntryType.pump, 'Pump', 'Timer', () => startTimer(EntryType.pump)),
      QuickAction.bottle when bottle == null => null,
      QuickAction.bottle => _Quick(action, bottle!.type, 'Bottle ${bottle.amountMl} ml', bottle.type.shortLabel,
          () => log(bottle.type, '${bottle.type.shortLabel.toLowerCase()} ${bottle.amountMl} ml', amountMl: bottle.amountMl)),
      QuickAction.wet => diaper(DiaperKind.wet),
      QuickAction.dirty => diaper(DiaperKind.dirty),
      QuickAction.routine when routine == null => _Quick(action, EntryType.routine, 'Routine', 'Bath, walk…', () => open(EntryType.routine)),
      QuickAction.routine when routine == sleep || last!.end.isAfter(last.start) => _Quick(
          action, EntryType.routine, routine!, 'Routine', () => open(EntryType.routine, draft: timedDraft()),
          icon: presetIcon(routine, iconFor(EntryType.routine))),
      QuickAction.routine => _Quick(
          action, EntryType.routine, routine!, 'Routine', () => log(EntryType.routine, routine.toLowerCase(), title: routine),
          icon: presetIcon(routine, iconFor(EntryType.routine))),
      QuickAction.measurement => _Quick(
          action, EntryType.other, 'Measurement', 'Weight, height…', () => open(EntryType.other, kind: OtherKind.measurement),
          icon: kindIcon(OtherKind.measurement), kind: OtherKind.measurement),
      QuickAction.medicine => _Quick(action, EntryType.other, 'Medicine', 'Dose or vaccine', () => open(EntryType.other, kind: OtherKind.medicine),
          icon: kindIcon(OtherKind.medicine), kind: OtherKind.medicine),
    };
  }

  Future<void> _addBack(BuildContext context, List<_Quick> hidden) async {
    final action = await showModalBottomSheet<QuickAction>(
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
              child: Text('Add a quick button', style: Theme.of(context).textTheme.titleLarge),
            ),
            for (final q in hidden)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: TypeIcon(q.type, size: 36, icon: q.icon, kind: q.kind),
                title: Text(q.title, style: Theme.of(context).textTheme.titleMedium),
                subtitle: Text(q.subtitle),
                trailing: Icon(Icons.add_rounded, color: context.colors.ink),
                onTap: () => Navigator.pop(context, q.action),
              ),
          ],
        ),
      ),
    );
    if (action != null) await store.setQuickAddHidden(action, false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final closed = store.hiddenQuickAdd;
    final all = quickAddOrder(store.entries, store.now()).map((a) => _button(context, a)).nonNulls.toList();
    final hidden = all.where((q) => closed.contains(q.action)).toList();
    return SingleChildScrollView(
      // Back to the start when a timer begins or ends and the buttons change.
      key: ValueKey(store.liveTimer?.type),
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          for (final q in all)
            if (!closed.contains(q.action))
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: _QuickButton(q, onHide: () => store.setQuickAddHidden(q.action, true)),
              ),
          if (hidden.isNotEmpty)
            IconButton(
              tooltip: 'Add a quick button (${hidden.length} closed)',
              onPressed: () => _addBack(context, hidden),
              style: IconButton.styleFrom(backgroundColor: c.card, foregroundColor: c.ink, fixedSize: const Size.square(56)),
              icon: const Icon(Icons.add_rounded),
            ),
        ],
      ),
    );
  }
}

class _QuickButton extends StatelessWidget {
  const _QuickButton(this.quick, {required this.onHide});

  final _Quick quick;
  final VoidCallback onHide;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = '${quick.title}, ${quick.subtitle}';
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), boxShadow: softShadow),
      child: Material(
        color: c.card,
        borderRadius: BorderRadius.circular(20),
        clipBehavior: Clip.antiAlias,
        child: Row(
          children: [
            Semantics(
              container: true,
              button: true,
              label: label,
              excludeSemantics: true,
              onTap: quick.onTap,
              child: InkWell(
                onTap: quick.onTap,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
                  child: Row(
                    children: [
                      TypeIcon(quick.type, size: 36, icon: quick.icon, kind: quick.kind),
                      const SizedBox(width: 10),
                      ConstrainedBox(
                        // A routine can have a long name of its own.
                        constraints: const BoxConstraints(maxWidth: 200),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(quick.title,
                                maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontSize: 15)),
                            Text(quick.subtitle, style: TextStyle(color: c.muted, fontSize: 13)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Hide $label',
              onPressed: onHide,
              iconSize: 16,
              color: c.muted,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 48),
              icon: const Icon(Icons.close_rounded),
            ),
          ],
        ),
      ),
    );
  }
}
