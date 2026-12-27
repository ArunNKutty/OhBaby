import 'package:flutter/material.dart';

import '../data/feeding_store.dart';
import '../models/entry.dart';
import '../models/live_timer.dart';
import '../models/trends.dart';
import '../sheets/add_entry_sheet.dart';
import '../sheets/entry_sheet_scaffold.dart';
import '../sheets/presets.dart';
import '../theme.dart';
import 'common.dart';

/// The breastfeeding, pumping or sleep timer on Today. The screen repaints it
/// each second while it runs.
class TimerCard extends StatelessWidget {
  const TimerCard({super.key, required this.store, required this.timer});

  /// Sleep has no pause: it runs from falling asleep until Finish.
  TimerCard.sleep({super.key, required this.store, required DateTime since})
      : timer = LiveTimer(type: EntryType.routine, start: since, running: TimerSide.pump, runningSince: since);

  final FeedingStore store;
  final LiveTimer timer;

  bool get _isSleep => timer.type == EntryType.routine;

  Future<void> _discard(BuildContext context) async {
    if (timer.hasTime && await confirmDiscardTimer(context) != true) return;
    _isSleep ? await store.setSleepSince(null) : await store.setLiveTimer(null);
  }

  /// Pauses, then opens the sheet to check and save. The timer goes when it saves.
  Future<void> _finish(BuildContext context) async {
    if (_isSleep) {
      final draft = Entry(id: '', type: EntryType.routine, start: timer.start, end: store.now(), title: sleep);
      if (await openEntrySheet(context, store, EntryType.routine, draft: draft)) await store.setSleepSince(null);
      return;
    }
    await store.setLiveTimer(timer.stop(store.now()));
    if (context.mounted) await openEntrySheet(context, store, timer.type);
  }

  void _toggle(TimerSide side) => store.setLiveTimer(timer.toggle(side, store.now()));

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final now = store.now();
    final breast = timer.type == EntryType.breast;
    final status = switch (timer.running) {
      _ when _isSleep => 'Fell asleep: ${formatWhen(timer.start, now)}',
      TimerSide.left => 'Timing left side',
      TimerSide.right => 'Timing right side',
      TimerSide.pump => 'Timing',
      null when timer.hasTime => 'Paused',
      null => breast ? 'Choose a side to start' : 'Tap Start when you begin',
    };
    return AppCard(
      raised: true,
      padding: const EdgeInsets.fromLTRB(20, 14, 12, 20),
      child: Column(
        children: [
          Row(
            children: [
              TypeIcon(timer.type, size: 28, icon: _isSleep ? presetIcon(sleep, iconFor(timer.type)) : null),
              const SizedBox(width: 10),
              Expanded(child: Text(_isSleep ? sleep : timer.type.label, style: Theme.of(context).textTheme.titleMedium)),
              IconButton(
                tooltip: timer.hasTime ? 'Discard' : 'Cancel',
                onPressed: () => _discard(context),
                icon: Icon(Icons.close_rounded, color: c.muted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Column(
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    formatClock(timer.totalAt(now)),
                    style: TextStyle(
                      fontSize: 56,
                      height: 1.1,
                      letterSpacing: -1,
                      color: timer.hasTime ? c.ink : c.muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(status, textAlign: TextAlign.center, style: TextStyle(color: c.muted, fontSize: 15)),
                const SizedBox(height: 20),
                if (breast)
                  Row(
                    children: [
                      Expanded(child: _side(TimerSide.left, now)),
                      const SizedBox(width: 12),
                      Expanded(child: _side(TimerSide.right, now)),
                    ],
                  )
                else if (!_isSleep)
                  _TimerButton(
                    title: timer.isRunning
                        ? 'Pause'
                        : timer.hasTime
                            ? 'Resume'
                            : 'Start',
                    running: timer.isRunning,
                    onTap: () => _toggle(TimerSide.pump),
                  ),
                const SizedBox(height: 12),
                FilledButton(onPressed: timer.hasTime ? () => _finish(context) : null, child: const Text('Finish')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _side(TimerSide side, DateTime now) => _TimerButton(
        title: side == TimerSide.left ? 'Left' : 'Right',
        detail: timer.hasTime ? formatClock(side == TimerSide.left ? timer.leftAt(now) : timer.rightAt(now)) : 'Start',
        tag: !timer.hasTime && store.lastEndSide?.name == side.name ? 'last side' : null,
        running: timer.running == side,
        onTap: () => _toggle(side),
      );
}

/// Starts or pauses one side, or the pump.
class _TimerButton extends StatelessWidget {
  const _TimerButton({required this.title, this.detail, this.tag, required this.running, required this.onTap});

  final String title;
  final String? detail;
  final String? tag;
  final bool running;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = running ? c.onPrimary : c.ink;
    final icon = Icon(running ? Icons.pause_rounded : Icons.play_arrow_rounded, size: 20, color: color);
    return Semantics(
      container: true,
      button: true,
      selected: running,
      child: Material(
        color: running ? c.primary : c.pill,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: onTap,
          child: Container(
            height: detail == null ? 56 : 76,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Column(
                children: [
                  Row(
                    children: [
                      if (detail == null) ...[icon, const SizedBox(width: 6)],
                      Text(title, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: color)),
                      if (tag != null)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: c.tint(TintKind.diaper).bg, borderRadius: BorderRadius.circular(6)),
                          child: Text(tag!, style: TextStyle(fontSize: 11, color: c.ink)),
                        ),
                    ],
                  ),
                  if (detail != null) ...[
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        icon,
                        const SizedBox(width: 4),
                        Text(detail!, style: TextStyle(fontSize: 15, color: color, fontFeatures: const [FontFeature.tabularFigures()])),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
