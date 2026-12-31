import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/sheets/entry_sheet_scaffold.dart';
import 'package:baby_feed_tracker/sheets/health_sheets.dart';
import 'package:baby_feed_tracker/sheets/simple_sheets.dart';
import 'package:baby_feed_tracker/sheets/timer_sheets.dart';
import 'package:flutter/cupertino.dart' show CupertinoDatePicker;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

Future<void> save(WidgetTester tester) async {
  await tester.tap(find.text('Save'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('breastfeeding: time a side, then save it', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    final result = await openSheet(tester, BreastfeedingSheet(store: store));

    await save(tester);
    expect(find.text('Start a timer or enter the time for a side.'), findsOneWidget);

    await tester.tap(find.text('Start left'));
    await tester.pump();
    expect(store.liveTimer?.isRunning, isTrue, reason: 'the timer is kept so it survives closing the app');
    clock.advance(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('05:00'), findsOneWidget);
    await tester.tap(find.text('Stop left'));
    await tester.pump();

    await save(tester);
    expect(result, [true]);
    final saved = store.entries.single;
    expect(saved.type, EntryType.breast);
    expect(saved.leftDuration, const Duration(minutes: 5));
    expect(saved.endSide, BreastSide.left);
    expect(saved.start, testNow);
    expect(store.liveTimer, isNull);
  });

  testWidgets('breastfeeding: typed time needs the side it ended on', (tester) async {
    final store = await newStore();
    await openSheet(tester, BreastfeedingSheet(store: store));
    await tester.tap(find.byTooltip('Enter Left time'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '7');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await save(tester);
    expect(find.text('Choose the side you ended on.'), findsOneWidget);
    await tester.tap(find.text('Right'));
    await save(tester);
    expect(store.entries.single.leftDuration, const Duration(minutes: 7));
    expect(store.entries.single.endSide, BreastSide.right);
  });

  testWidgets('closing a running timer asks before discarding it', (tester) async {
    final store = await newStore();
    await openSheet(tester, BreastfeedingSheet(store: store));
    await tester.tap(find.text('Start right'));
    await tester.pump();
    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Discard this timer?'), findsOneWidget);
    await tester.tap(find.text('Discard'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(store.liveTimer, isNull);
    expect(store.entries, isEmpty);
  });

  testWidgets('bottle: amount, kind and last amount', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, testNow.subtract(const Duration(hours: 3)), ml: 150));
    await openSheet(tester, BottleSheet(store: store));
    await save(tester);
    expect(find.text('Add the amount.'), findsOneWidget);
    expect(find.text('Use last amount: 150 ml?'), findsOneWidget);
    await tester.tap(find.text('Yes'));
    await tester.pump();
    expect(find.widgetWithText(TextField, '150'), findsOneWidget);
    await tester.tap(find.byTooltip('More'));
    await tester.pump();
    await tester.tap(find.text('Breast milk'));
    await tester.pump();
    await save(tester);
    final saved = store.entries.firstWhere((e) => e.type == EntryType.breastMilk);
    expect(saved.amountMl, 160);
  });

  testWidgets('bottle: amount can be typed', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    final amount = find.byType(TextField).first;
    await tester.tap(amount);
    await tester.pump();
    var typed = '';
    for (final key in ['9', '0', '.', '5']) {
      typed += key;
      tester.testTextInput.updateEditingValue(TextEditingValue(text: typed, selection: TextSelection.collapsed(offset: typed.length)));
      await tester.pump();
      typed = tester.widget<TextField>(amount).controller!.text;
    }
    await save(tester);
    expect(store.entries.single.amountMl, 90);

    final logged = entry(EntryType.bottle, testNow.subtract(const Duration(hours: 1)), ml: 90);
    await store.upsert(logged);
    await openSheet(tester, BottleSheet(store: store, existing: logged));
    await tester.enterText(find.byType(TextField).first, '.5');
    await tester.pump();
    await save(tester);
    expect(find.text('Add the amount.'), findsOneWidget);
    expect(store.entries.where((e) => e.id == logged.id).single.amountMl, 90);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await openSheet(tester, BottleSheet(store: store));
    await tester.enterText(find.byType(TextField).first, '2001');
    await tester.pump();
    await save(tester);
    expect(store.entries.map((e) => e.amountMl), containsAll([90, 2000]));
  });

  Future<void> openWheels(WidgetTester tester, String row) async {
    await tester.tap(find.text(row));
    await tester.pumpAndSettle();
  }

  /// Turns the first wheel showing [text] by [steps], down to later times.
  Future<void> turn(WidgetTester tester, String text, int steps) async {
    final wheel = find.descendant(of: find.byType(CupertinoDatePicker), matching: find.text(text)).first;
    await tester.drag(wheel, Offset(0, -32.0 * steps), touchSlopY: 0);
    await tester.pumpAndSettle();
  }

  Future<void> done(WidgetTester tester) async {
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  }

  testWidgets('bottle: editing starts on its own day, and changes the time or the day', (tester) async {
    final store = await newStore();
    final logged = entry(EntryType.bottle, DateTime(2026, 10, 10, 9), ml: 90);
    await store.upsert(logged);
    await openSheet(tester, BottleSheet(store: store, existing: logged));
    await openWheels(tester, 'Start time');
    await turn(tester, '9', 2);
    await done(tester);
    expect(find.text('Sat 10 Oct 11:00'), findsOneWidget);
    await openWheels(tester, 'Start time');
    await turn(tester, 'Sat Oct 10', 1);
    await done(tester);
    await save(tester);
    expect(store.entries.single.start, DateTime(2026, 10, 11, 11));
  });

  testWidgets('the wheels stop at now, and closing them changes nothing', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    await openWheels(tester, 'Start time');
    await turn(tester, '21', 2);
    await done(tester);
    expect(find.text('Today 21:20'), findsOneWidget);
    await openWheels(tester, 'Start time');
    await turn(tester, '21', -2);
    await tester.tapAt(const Offset(200, 100));
    await tester.pumpAndSettle();
    expect(find.byType(CupertinoDatePicker), findsNothing);
    expect(find.text('Today 21:20'), findsOneWidget);
  });

  testWidgets('Now goes to the current time, also when the wheels were open a while', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    final logged = entry(EntryType.bottle, DateTime(2026, 10, 10, 9), ml: 90);
    await store.upsert(logged);
    await openSheet(tester, BottleSheet(store: store, existing: logged));
    await openWheels(tester, 'Start time');
    clock.advance(const Duration(minutes: 5));
    await tester.tap(find.text('Now'));
    await tester.pumpAndSettle();
    await done(tester);
    await save(tester);
    expect(store.entries.single.start, DateTime(2026, 10, 13, 21, 25));
  });

  testWidgets('an entry older than the wheels go still opens', (tester) async {
    final store = await newStore();
    final logged = entry(EntryType.bottle, DateTime(2020, 1, 2, 9), ml: 90);
    await store.upsert(logged);
    await openSheet(tester, BottleSheet(store: store, existing: logged));
    await openWheels(tester, 'Start time');
    await done(tester);
    await save(tester);
    expect(store.entries.single.start, DateTime(2020, 1, 2, 9));
  });

  testWidgets('sideways with the keyboard open, the amount stays in view and Save is a scroll away', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    tester.view.physicalSize = const Size(844 * 3, 390 * 3);
    await tester.pumpAndSettle();
    final amount = find.descendant(of: find.byType(AmountStepper), matching: find.byType(TextField));
    await tester.scrollUntilVisible(amount, 50, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(amount);
    await tester.pumpAndSettle();
    await tester.tap(amount);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
    await tester.pumpAndSettle();
    final list = tester.getRect(find.byType(ListView));
    final field = tester.getRect(amount);
    expect(field.top >= list.top && field.bottom <= list.bottom, isTrue, reason: '$field in $list');
    await tester.scrollUntilVisible(find.text('Save'), 50, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('Save')).bottom, lessThanOrEqualTo(190));
  });

  testWidgets('sideways, a tap on Save that closes the keyboard still saves', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    await tester.enterText(find.descendant(of: find.byType(AmountStepper), matching: find.byType(TextField)), '90');
    tester.view.physicalSize = const Size(844 * 3, 390 * 3);
    tester.view.viewInsets = const FakeViewPadding(bottom: 200 * 3);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Save'), 50, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Save'));
    await tester.pumpAndSettle();
    final finger = await tester.startGesture(tester.getCenter(find.text('Save')));
    await tester.pump();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await finger.up();
    await tester.pumpAndSettle();
    expect(store.entries.single.amountMl, 90);
  });

  testWidgets('the amount box grows with large phone text', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    final box = find.descendant(of: find.byType(AmountStepper), matching: find.byType(TextField));
    final normal = tester.getSize(box).width;
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    expect(tester.getSize(box).width, normal + 36);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the whole amount box opens the field', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    final box = find.descendant(of: find.byType(AmountStepper), matching: find.byType(TextField));
    expect(tester.getSize(box).height, greaterThanOrEqualTo(40));
    await tester.tapAt(tester.getRect(box).topLeft + const Offset(4, 4));
    await tester.pump();
    expect(tester.testTextInput.isVisible, isTrue);
  });

  testWidgets('Save is at the bottom and stays above the keyboard', (tester) async {
    final store = await newStore();
    await openSheet(tester, BottleSheet(store: store));
    expect(tester.getBottomLeft(find.widgetWithText(FilledButton, 'Save')).dy, inInclusiveRange(800, 844));
    tester.view.viewInsets = const FakeViewPadding(bottom: 900);
    await tester.pumpAndSettle();
    expect(tester.getBottomLeft(find.widgetWithText(FilledButton, 'Save')).dy, inInclusiveRange(500, 544));
  });

  testWidgets('pumping: a double tap on Save logs one session', (tester) async {
    final store = await newStore();
    await openSheet(tester, PumpSheet(store: store));
    await tester.tap(find.text('Per side'));
    await tester.pump();
    await tester.tap(find.byTooltip('More').first);
    await tester.pump();
    // Both presses land before the first save returns, as on a slow phone.
    final press = tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Save')).onPressed!;
    press();
    press();
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(1));
  });

  testWidgets('pumping: per side adds up', (tester) async {
    final store = await newStore();
    await openSheet(tester, PumpSheet(store: store));
    await save(tester);
    expect(find.text('Add the amount pumped or start the timer.'), findsOneWidget);
    await tester.tap(find.text('Per side'));
    await tester.pump();
    await tester.tap(find.byTooltip('More').first);
    await tester.pump();
    await tester.tap(find.byTooltip('More').last);
    await tester.pump();
    await tester.tap(find.byTooltip('More').last);
    await tester.pump();
    await save(tester);
    final saved = store.entries.single;
    expect(saved.type, EntryType.pump);
    expect(saved.leftMl, 5);
    expect(saved.rightMl, 10);
    expect(saved.amountMl, 15);
  });

  testWidgets('diaper: wet and dirty with a rash', (tester) async {
    final store = await newStore();
    await openSheet(tester, DiaperSheet(store: store));
    await save(tester);
    expect(find.text('Choose wet, dirty or dry.'), findsOneWidget);
    await tester.tap(find.text('Wet'));
    await tester.pump();
    await tester.tap(find.text('Dirty'));
    await tester.pump();
    await tester.tap(find.byType(Switch));
    await tester.pump();
    await save(tester);
    expect(store.entries.single.diaper, DiaperKind.both);
    expect(store.entries.single.rash, isTrue);
  });

  testWidgets('diaper: editing keeps what was logged', (tester) async {
    final store = await newStore();
    final logged = entry(EntryType.diaper, testNow, diaper: DiaperKind.dirty);
    await store.upsert(logged);
    await openSheet(tester, DiaperSheet(store: store, existing: logged));
    await save(tester);
    expect(store.entries.single.id, logged.id);
    expect(store.entries.single.diaper, DiaperKind.dirty);
  });

  testWidgets('routine: a preset or something else', (tester) async {
    final store = await newStore();
    await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine));
    await save(tester);
    expect(find.text('Choose a routine.'), findsOneWidget);
    expect(find.text('Start sleep timer'), findsNothing);
    await tester.tap(find.text('Something else'));
    await tester.pump();
    await save(tester);
    expect(find.text('Type the name of the routine.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Massage');
    await save(tester);
    expect(store.entries.single.title, 'Massage');
    expect(store.entries.single.end, store.entries.single.start);
  });

  testWidgets('routine: a total that would lie ahead ends now', (tester) async {
    final store = await newStore();
    await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine));
    await tester.tap(find.text('Tummy time'));
    await tester.pump();
    await tester.tap(find.text('Total'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '15');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await save(tester);
    final saved = store.entries.single;
    expect(saved.end, testNow);
    expect(saved.start, testNow.subtract(const Duration(minutes: 15)));
    expect(saved.detail, '15 m');
  });

  testWidgets('routine: correcting the start moves a bath, and keeps when a baby woke up', (tester) async {
    for (final (title, end) in [('Bath', DateTime(2026, 10, 13, 20, 50)), ('Sleep', testNow)]) {
      final store = await newStore();
      final logged = entry(EntryType.routine, DateTime(2026, 10, 13, 19, 40), title: title, length: const Duration(minutes: 100));
      await store.upsert(logged);
      await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine, existing: logged));
      tester.widget<TimeRow>(find.widgetWithText(TimeRow, 'Start')).onChanged(DateTime(2026, 10, 13, 19, 10));
      await tester.pump();
      await save(tester);
      expect(store.entries.single.start, DateTime(2026, 10, 13, 19, 10));
      expect(store.entries.single.end, end);
    }
  });

  Future<void> typeTotal(WidgetTester tester, String minutes) async {
    await tester.tap(find.text('Total'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, minutes);
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
  }

  // Each case: what is set, in order, and the start and end that are saved.
  DateTime at(int h, [int m = 0]) => DateTime(2026, 10, 13, h, m);
  for (final (title, steps, start, end) in <(String, List<(String, Object)>, DateTime, DateTime)>[
    ('Sleep', [('Start', at(13))], at(13), testNow),
    ('Sleep', [('Start', at(13)), ('Total', '120')], at(13), at(15)),
    ('Sleep', [('Total', '120'), ('Start', at(13))], at(13), at(15)),
    ('Sleep', [('Start', at(13)), ('End', at(15)), ('Start', at(13, 30))], at(13, 30), at(15)),
    ('Sleep', [('Start', at(13)), ('Tap', 'Bath'), ('Tap', 'Sleep')], at(13), testNow),
    ('Sleep', [('Start', at(13)), ('Tap', 'Bath')], at(13), at(13)),
    ('Bath', [('Start', at(13)), ('Tap', 'Sleep')], at(13), testNow),
    ('Bath', [('Start', at(13)), ('Total', '30'), ('Tap', 'Sleep')], at(13), at(13, 30)),
    ('Bath', [('Start', at(13))], at(13), at(13)),
    ('Bath', [('End', at(15)), ('Total', '30')], at(14, 30), at(15)),
    ('Bath', [('Total', '30'), ('End', at(15))], at(14, 30), at(15)),
    ('Bath', [('End', at(15)), ('Start', at(14))], at(14), at(15)),
    ('Bath', [('Start', at(14)), ('End', at(15)), ('Start', at(14, 30))], at(14, 30), at(15)),
    ('Bath', [('Start', at(14)), ('Total', '30'), ('End', at(15))], at(14), at(15)),
    ('Bath', [('Total', '60'), ('Total', '20')], at(21), testNow),
    ('Bath', [('Start', at(21)), ('Total', '60')], at(20, 20), testNow),
  ]) {
    testWidgets('routine: $title, ${[for (final (field, v) in steps) '$field $v'].join(', ')}', (tester) async {
      final store = await newStore();
      await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine));
      await tester.tap(find.text(title));
      await tester.pump();
      for (final (field, v) in steps) {
        if (field == 'Tap') {
          await tester.tap(find.text(v as String));
          await tester.pump();
        } else if (v is DateTime) {
          // The wide test font pushes a sleep's last rows below the visible part of the list.
          tester.widget<TimeRow>(find.widgetWithText(TimeRow, field, skipOffstage: false)).onChanged(v);
          await tester.pump();
        } else {
          await typeTotal(tester, v as String);
        }
      }
      await save(tester);
      expect((store.entries.single.start, store.entries.single.end), (start, end));
    });
  }

  testWidgets('routine: a shorter total on a draft still ends now', (tester) async {
    final store = await newStore();
    final draft = entry(EntryType.routine, testNow.subtract(const Duration(hours: 1)), title: 'Tummy time', length: const Duration(hours: 1));
    await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine, draft: draft));
    await typeTotal(tester, '20');
    await save(tester);
    expect(store.entries.single.end, testNow);
    expect(store.entries.single.start, testNow.subtract(const Duration(minutes: 20)));
  });

  testWidgets('routine: an earlier end moves a draft as a whole', (tester) async {
    final store = await newStore();
    final draft = entry(EntryType.routine, at(20, 50), title: 'Tummy time', length: const Duration(minutes: 30));
    await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine, draft: draft));
    tester.widget<TimeRow>(find.widgetWithText(TimeRow, 'End')).onChanged(at(18));
    await tester.pump();
    await save(tester);
    expect((store.entries.single.start, store.entries.single.end), (at(17, 30), at(18)));
  });

  testWidgets('routine: a timed sleep keeps when the baby fell asleep', (tester) async {
    for (final byTotal in [true, false]) {
      final store = await newStore();
      await store.setSleepSince(at(19));
      final draft = entry(EntryType.routine, at(19), title: 'Sleep', length: const Duration(minutes: 140));
      await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine, draft: draft));
      if (byTotal) {
        await typeTotal(tester, '120');
      } else {
        tester.widget<TimeRow>(find.widgetWithText(TimeRow, 'End')).onChanged(at(21));
        await tester.pump();
      }
      await save(tester);
      expect((store.entries.single.start, store.entries.single.end), (at(19), at(21)));
    }
  });

  testWidgets('routine: the sleep timer starts now, not at a guessed start', (tester) async {
    for (final picked in [false, true]) {
      final store = await newStore();
      final draft = entry(EntryType.routine, at(20, 20), title: 'Walk or outdoor time', length: const Duration(hours: 1));
      await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine, draft: draft));
      await tester.tap(find.text('Sleep'));
      await tester.pump();
      if (picked) {
        tester.widget<TimeRow>(find.widgetWithText(TimeRow, 'Start')).onChanged(at(21));
        await tester.pump();
      }
      await tester.tap(find.text('Start sleep timer'));
      await tester.pumpAndSettle();
      expect(store.sleepSince, picked ? at(21) : testNow);
    }
  });

  testWidgets('a comma for thousands never makes a number a thousand times smaller', (tester) async {
    final store = await newStore();
    await openSheet(tester, MeasurementSheet(store: store));
    await tester.tap(find.text('Weight'));
    await tester.pump();
    await tester.tap(find.text('g'));
    await tester.enterText(find.widgetWithText(TextField, 'Weight'), '3,450');
    await save(tester);
    expect(store.entries.single.numericValue, 3450);

    await openSheet(tester, MedicineSheet(store: store));
    await tester.tap(find.text('Medicine'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Medicine name'), 'Iron');
    await tester.enterText(find.widgetWithText(TextField, 'Dose'), '1,000');
    await save(tester);
    expect(find.text('Write a thousand as 1000, and decimals with a dot.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Dose'), '0,125');
    await save(tester);
    expect(store.entries.last.unit, '0.125 ml');
  });

  testWidgets('medicine: one dose is written one way', (tester) async {
    final store = await newStore();
    for (final (typed, saved) in [('.5', '0.5 ml'), ('0,50', '0.5 ml'), ('5.0', '5 ml'), ('', '')]) {
      final old = entry(EntryType.other, testNow, title: 'Medicine', value: 'Iron drops');
      await store.upsert(old);
      await openSheet(tester, MedicineSheet(store: store, existing: old));
      await tester.enterText(find.widgetWithText(TextField, 'Dose'), typed);
      await save(tester);
      expect(store.entries.single.unit, saved);
      await store.delete(old.id);
    }
  });

  testWidgets('measurement: tapping the choice again keeps an older unit', (tester) async {
    final store = await newStore();
    final old = entry(EntryType.other, testNow, title: 'Weight', value: '10', unit: 'lbs');
    await store.upsert(old);
    await openSheet(tester, MeasurementSheet(store: store, existing: old));
    await tester.tap(find.widgetWithText(FilterChip, 'Weight'));
    await tester.pump();
    await save(tester);
    expect(store.entries.single.detail, '10 lbs');
  });

  testWidgets('routine: the end cannot be before the start', (tester) async {
    final store = await newStore();
    final odd = Entry(id: 'r', type: EntryType.routine, start: testNow, end: testNow.subtract(const Duration(hours: 1)), title: 'Bath');
    await openSheet(tester, LabelledSheet(store: store, type: EntryType.routine, existing: odd));
    await save(tester);
    expect(find.text('The end is before the start.'), findsOneWidget);
    expect(store.entries, isEmpty);
  });

  testWidgets('medicine: a suggested name and a dose', (tester) async {
    final store = await newStore();
    await openSheet(tester, MedicineSheet(store: store));
    await save(tester);
    expect(find.text('Choose Medicine or Vaccine.'), findsOneWidget);
    await tester.tap(find.text('Medicine'));
    await tester.pump();
    await save(tester);
    expect(find.text('Add the name of the medicine.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Medicine name'), 'para');
    await tester.pumpAndSettle();
    expect(find.text('Ibuprofen'), findsNothing);
    await tester.tap(find.text('Paracetamol'));
    await tester.pumpAndSettle();
    expect(find.text('Add the name of the medicine.'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Dose'), 'two');
    await save(tester);
    expect(find.text('Enter the dose as a number, or leave it empty.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Dose'), '2,5');
    await tester.tap(find.text('mg'));
    await save(tester);
    final saved = store.entries.single;
    expect((saved.type, saved.title, saved.value, saved.unit), (EntryType.other, 'Medicine', 'Paracetamol', '2.5 mg'));

    await openSheet(tester, MedicineSheet(store: store, existing: saved));
    expect(find.text('2.5'), findsOneWidget);
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'mg')).selected, isTrue);
    await tester.tap(find.text('Vaccine'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Dose'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Vaccine name'), 'My own vaccine');
    await save(tester);
    expect(store.entries.single.detail, 'My own vaccine');
  });

  testWidgets('medicine: an older entry keeps all of its text', (tester) async {
    final store = await newStore();
    final old = entry(EntryType.other, testNow, title: 'Vaccine', value: 'Hepatitis B', unit: 'dose 2');
    await store.upsert(old);
    await openSheet(tester, MedicineSheet(store: store, existing: old));
    await save(tester);
    expect(store.entries.single.detail, 'Hepatitis B dose 2');
  });

  testWidgets('measurement: a number in a chosen unit', (tester) async {
    final store = await newStore();
    await openSheet(tester, MeasurementSheet(store: store));
    await save(tester);
    expect(find.text('Choose what you measured.'), findsOneWidget);
    await tester.tap(find.text('Weight'));
    await tester.pump();
    await save(tester);
    expect(find.text('Add the weight as a number.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Weight'), '4,87');
    await save(tester);
    final saved = store.entries.single;
    expect((saved.type, saved.title, saved.unit, saved.numericValue), (EntryType.other, 'Weight', 'kg', 4.87));

    await openSheet(tester, MeasurementSheet(store: store, existing: saved));
    await tester.tap(find.text('Temperature'));
    await tester.pump();
    await tester.tap(find.text('°F'));
    await tester.enterText(find.widgetWithText(TextField, 'Temperature'), '98.6');
    await save(tester);
    expect(store.entries.single.detail, '98.6 °F');
  });

  testWidgets('measurement: an older text reading can stay', (tester) async {
    final store = await newStore();
    final old = entry(EntryType.other, testNow, title: 'Weight', value: '7 lb 4 oz');
    await store.upsert(old);
    await openSheet(tester, MeasurementSheet(store: store, existing: old));
    await tester.enterText(find.widgetWithText(TextField, 'Notes'), 'At birth');
    await save(tester);
    expect(store.entries.single.value, '7 lb 4 oz');
    expect(store.entries.single.notes, 'At birth');

    await openSheet(tester, MeasurementSheet(store: store, existing: store.entries.single));
    await tester.tap(find.text('Temperature'));
    await tester.pump();
    await save(tester);
    expect(find.text('Add the temperature as a number.'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    await openSheet(tester, MeasurementSheet(store: store, existing: store.entries.single));
    await tester.enterText(find.widgetWithText(TextField, 'Weight'), '3.3');
    await save(tester);
    expect(find.text('Choose the unit.'), findsOneWidget);
    await tester.tap(find.text('kg'));
    await save(tester);
    expect(store.entries.single.detail, '3.3 kg');
  });

  testWidgets('other: only a baby first or something else', (tester) async {
    final store = await newStore();
    await openSheet(tester, LabelledSheet(store: store, type: EntryType.other));
    expect(find.text('Weight'), findsNothing);
    expect(find.text('Medicine'), findsNothing);
    await save(tester);
    expect(find.text('Choose Baby first or Something else.'), findsOneWidget);
    await tester.tap(find.text('Something else'));
    await tester.pump();
    await save(tester);
    expect(find.text('Type what you are logging.'), findsOneWidget);
    await tester.tap(find.text('Baby first'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Details'), 'Smiled');
    await save(tester);
    expect(store.entries.single.detail, 'Smiled');
  });
}
