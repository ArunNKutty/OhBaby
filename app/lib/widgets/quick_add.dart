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

/// The most buttons the row shows.
const _limit = 10;

/// The row of quick-add buttons on Today, most used first. Each can be closed,
/// and added back from the + at the end.
class QuickAdd extends StatefulWidget {
  const QuickAdd({super.key, required this.store, required this.onLog});

  final FeedingStore store;

  /// Saves an entry straight away. The text says what it was.
  final void Function(Entry entry, String what) onLog;

  @override
  State<QuickAdd> createState() => _QuickAddState();
}

class _QuickAddState extends State<QuickAdd> {
  FeedingStore get store => widget.store;
  DateTime? _tapped;

  /// A double tap is one tap. The row re-sorts under the finger, so the second
  /// one can land on another button: ignore every button for a moment.
  void _once(VoidCallback tap) {
    final at = store.now();
    if (_tapped != null && at.difference(_tapped!).abs() < const Duration(seconds: 1)) return;
    _tapped = at;
    tap();
  }

  /// Null when there is nothing to offer now: a second timer or sleep, or a
  /// bottle to repeat before the first one.
  _Quick? _button(BuildContext context, QuickAction action) {
    void open(EntryType type, {OtherKind kind = OtherKind.other, Entry? draft}) => openEntrySheet(context, store, type, kind: kind, draft: draft);
    void startTimer(EntryType type) => store.setLiveTimer(LiveTimer(type: type, start: store.now()));
    void log(EntryType type, String what, {int amountMl = 0, DiaperKind? diaper, String title = ''}) {
      final at = store.now();
      widget.onLog(Entry(id: store.newId(), type: type, start: at, end: at, amountMl: amountMl, diaper: diaper, title: title), what);
    }

    final QuickAction(:kind, :name, :last) = action;
    final timing = store.liveTimer != null;
    final bottle = store.lastBottle;

    _Quick diaper(DiaperKind d) =>
        _Quick(action, EntryType.diaper, 'Diaper', d.label, () => log(EntryType.diaper, 'diaper (${d.label.toLowerCase()})', diaper: d));

    /// A routine as long as last time and ending now, to check and save. Sleep
    /// starts empty, ready for its timer. Anything untimed is saved at once.
    _Quick? routine() {
      if (name.isEmpty) return _Quick(action, EntryType.routine, 'Routine', 'Bath, walk…', () => open(EntryType.routine));
      // A second sleep makes no sense while one is being timed.
      if (name == sleep && store.sleepSince != null) return null;
      final length = last!.end.difference(last.start);
      return _Quick(action, EntryType.routine, name, 'Routine', () {
        if (name != sleep && length <= Duration.zero) return log(EntryType.routine, name.toLowerCase(), title: name);
        final now = store.now();
        final start = now.subtract(name == sleep ? Duration.zero : length);
        open(EntryType.routine, draft: Entry(id: '', type: EntryType.routine, start: start, end: now, title: name));
      }, icon: presetIcon(name, iconFor(EntryType.routine)));
    }

    /// The form for [category], with the name filled in: a value or a dose is
    /// only saved once the parent has seen it.
    _Quick other(OtherKind category, String title, String subtitle, IconData? icon) => _Quick(action, EntryType.other, title, subtitle, () {
          final now = store.now();
          open(EntryType.other,
              kind: category,
              draft: last == null
                  ? null
                  : Entry(
                      id: '',
                      type: EntryType.other,
                      start: now,
                      end: now,
                      title: last.title,
                      value: category == OtherKind.medicine ? name : '',
                      unit: category == OtherKind.measurement ? last.unit : '',
                    ));
        }, icon: icon, kind: category);

    return switch (kind) {
      QuickKind.breast || QuickKind.pump when timing => null,
      QuickKind.breast => _Quick(action, EntryType.breast, 'Breastfeed', 'Next: ${store.nextSide.name} side', () => startTimer(EntryType.breast)),
      QuickKind.pump => _Quick(action, EntryType.pump, 'Pump', 'Timer', () => startTimer(EntryType.pump)),
      QuickKind.bottle when bottle == null => null,
      QuickKind.bottle => _Quick(action, bottle!.type, 'Bottle ${bottle.amountMl} ml', bottle.type.shortLabel,
          () => log(bottle.type, '${bottle.type.shortLabel.toLowerCase()} ${bottle.amountMl} ml', amountMl: bottle.amountMl)),
      QuickKind.wet => diaper(DiaperKind.wet),
      QuickKind.dirty => diaper(DiaperKind.dirty),
      QuickKind.dry => diaper(DiaperKind.dry),
      QuickKind.routine => routine(),
      QuickKind.measurement => other(OtherKind.measurement, name.isEmpty ? 'Measurement' : name,
          name.isEmpty ? 'Weight, height…' : 'Measurement', presetIcon(name, kindIcon(OtherKind.measurement)!)),
      QuickKind.medicine => other(OtherKind.medicine, name.isEmpty ? 'Medicine' : name,
          name.isEmpty ? 'Dose or vaccine' : last!.title, presetIcon(last?.title ?? '', kindIcon(OtherKind.medicine)!)),
      QuickKind.other => other(OtherKind.other, name, 'Other', presetIcon(name, iconFor(EntryType.other))),
    };
  }

  Future<void> _addBack(BuildContext context, List<_Quick> hidden) async {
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
              child: Text('Add a quick button', style: Theme.of(context).textTheme.titleLarge),
            ),
            for (final q in hidden)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: 24),
                leading: TypeIcon(q.type, size: 36, icon: q.icon, kind: q.kind),
                title: Text(q.title, style: Theme.of(context).textTheme.titleMedium),
                subtitle: Text(q.subtitle),
                trailing: Icon(Icons.add_rounded, color: context.colors.ink),
                onTap: () => Navigator.pop(context, q.action.id),
              ),
          ],
        ),
      ),
    );
    if (id != null) await store.setQuickAddHidden(id, false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final closed = store.hiddenQuickAdd;
    final all = quickAddOrder(store.entries, store.now()).map((a) => _button(context, a)).nonNulls.toList();
    // A closed button is offered again only while it ranks high enough to show.
    final shown = <_Quick>[];
    final hidden = <_Quick>[];
    for (final q in all) {
      if (shown.length == _limit) break;
      (closed.contains(q.action.id) ? hidden : shown).add(q);
    }
    return SingleChildScrollView(
      // Back to the start when a timer begins or ends and the buttons change.
      key: ValueKey(store.liveTimer?.type),
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          for (final q in shown)
            Padding(
              key: ValueKey(q.action.id),
              padding: const EdgeInsets.only(right: 8),
              child: _QuickButton(q, onTap: () => _once(q.onTap), onHide: () => store.setQuickAddHidden(q.action.id, true)),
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
  const _QuickButton(this.quick, {required this.onTap, required this.onHide});

  final _Quick quick;
  final VoidCallback onTap;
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
              onTap: onTap,
              child: InkWell(
                onTap: onTap,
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
