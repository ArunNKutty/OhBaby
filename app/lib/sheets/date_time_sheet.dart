import 'package:flutter/cupertino.dart' show CupertinoDatePicker, CupertinoTheme, CupertinoThemeData, CupertinoTextThemeData;
import 'package:flutter/material.dart';

import '../theme.dart';

/// Asks for a day and time with wheels, and resolves on Done only.
/// With [now], for something that already happened: nothing later than now, and
/// a Now button.
Future<DateTime?> pickDateTime(
  BuildContext context, {
  required String title,
  required DateTime initial,
  DateTime Function()? now,
  int minuteInterval = 1,
}) {
  FocusScope.of(context).unfocus();
  return showModalBottomSheet<DateTime>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => _DateTimeSheet(title: title, initial: initial, now: now, minuteInterval: minuteInterval),
  );
}

class _DateTimeSheet extends StatefulWidget {
  const _DateTimeSheet({required this.title, required this.initial, required this.now, required this.minuteInterval});

  final String title;
  final DateTime initial;
  final DateTime Function()? now;
  final int minuteInterval;

  @override
  State<_DateTimeSheet> createState() => _DateTimeSheetState();
}

class _DateTimeSheetState extends State<_DateTimeSheet> {
  late DateTime? latest = _step(widget.now?.call());
  late DateTime value = latest != null && widget.initial.isAfter(latest!) ? latest! : _step(widget.initial)!;
  late final DateTime? earliest = _earliest();

  /// The wheels only read their start and limits once, so Now makes new ones.
  Key wheels = UniqueKey();

  /// The wheels only accept a time on one of their steps.
  DateTime? _step(DateTime? t) =>
      t?.copyWith(minute: t.minute ~/ widget.minuteInterval * widget.minuteInterval, second: 0, millisecond: 0, microsecond: 0);

  /// Three years back, or further for an entry that is older.
  DateTime? _earliest() {
    final from = latest?.subtract(const Duration(days: 365 * 3));
    return from != null && value.isBefore(from) ? value : from;
  }

  void _setNow() => setState(() {
        value = latest = _step(widget.now!())!;
        wheels = UniqueKey();
      });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium)),
                if (widget.now != null) TextButton(onPressed: _setNow, child: const Text('Now')),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 200,
              child: CupertinoTheme(
                data: CupertinoThemeData(
                  brightness: Theme.of(context).brightness,
                  textTheme: CupertinoTextThemeData(
                    dateTimePickerTextStyle: TextStyle(fontFamily: uiFont, fontSize: 20, color: context.colors.ink),
                  ),
                ),
                child: CupertinoDatePicker(
                  key: wheels,
                  initialDateTime: value,
                  minimumDate: earliest,
                  maximumDate: latest,
                  minuteInterval: widget.minuteInterval,
                  use24hFormat: true,
                  onDateTimeChanged: (v) => value = v,
                ),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton(onPressed: () => Navigator.pop(context, value), child: const Text('Done')),
          ],
        ),
      ),
    );
  }
}
