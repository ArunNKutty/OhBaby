import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/main.dart';
import 'package:baby_feed_tracker/models/appointment.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/models/live_timer.dart';
import 'package:baby_feed_tracker/models/trends.dart';
import 'package:baby_feed_tracker/screens/onboarding_flow.dart';
import 'package:baby_feed_tracker/screens/profile_screen.dart';
import 'package:baby_feed_tracker/sync/api_client.dart';
import 'package:baby_feed_tracker/sync/sync_service.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:baby_feed_tracker/widgets/timeline.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'helpers.dart';

Future<void> pumpApp(WidgetTester tester, FeedingStore store) async {
  phoneSize(tester);
  await tester.pumpWidget(BabyFeedTrackerApp(store: store));
  await tester.pumpAndSettle();
}

/// Scrolls the quick-add row sideways until [text] shows.
Future<void> showQuickAdd(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.pumpAndSettle();
}

/// Lets a snackbar run out by itself.
Future<void> waitOutSnackBar(WidgetTester tester) async {
  await tester.pump(const Duration(seconds: 6));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Today: the baby header does not overflow part way through shrinking', (tester) async {
    phoneSize(tester);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = await newStore();
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    for (final scale in [1.0, 1.6, 2.0, 2.35]) {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      await tester.pumpAndSettle();
      final day = tester.state<ScrollableState>(find.byType(Scrollable).first).position;
      // An overflow on any of these frames fails the test.
      for (var offset = 0.0; offset <= 100; offset += 3) {
        day.jumpTo(min(offset, day.maxScrollExtent));
        await tester.pump();
      }
      day.jumpTo(0);
      await tester.pump();
    }
  });

  testWidgets('Today: the baby header shrinks and stays as the day scrolls, at large text too', (tester) async {
    phoneSize(tester);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final store = await newStore();
    for (var i = 1; i <= 12; i++) {
      await store.upsert(entry(EntryType.bottle, testNow.subtract(Duration(minutes: i * 30)), ml: 60));
    }
    for (var i = 1; i <= 5; i++) {
      await store.saveAppointment(Appointment(id: 'a$i', kind: AppointmentKind.checkup, title: 'Visit $i', start: testNow.add(Duration(days: i)), updatedAt: testNow));
    }
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    final name = find.text('Bea');
    final age = find.text('6 weeks old');
    expect(find.text('Oh baby baby!'), findsNothing);
    final bigName = tester.getSize(name).height;
    expect(age, findsOneWidget);

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
    await tester.pumpAndSettle();
    expect(age, findsNothing);
    expect(tester.getSize(name).height, lessThan(bigName));
    expect(tester.getTopLeft(name).dy, inInclusiveRange(0, 40));

    await tester.drag(find.byType(CustomScrollView), const Offset(0, 2000));
    await tester.pumpAndSettle();
    expect(tester.getSize(name).height, bigName);

    // Trends and Calendar have the same header, and no title besides the tab.
    for (final tab in ['Trends', 'Calendar']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(find.text(tab), findsOneWidget);
      // No strip of another colour behind the status bar.
      expect(tester.widget<Scaffold>(find.byType(Scaffold).first).backgroundColor, AppColors.light.panel);
      expect(tester.getSize(name).height, bigName);
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(age, findsNothing);
      expect(tester.getTopLeft(name).dy, inInclusiveRange(0, 40));
    }
    await tester.tap(name);
    await tester.pumpAndSettle();
    expect(find.text('Profile'), findsOneWidget);
    expect(find.text('Date of birth'), findsOneWidget);
  });

  testWidgets('Today: add a bottle from "Add an entry"', (tester) async {
    final store = await newStore();
    await pumpApp(tester, store);
    expect(find.text('Today'), findsWidgets);
    expect(find.text('Start with the next feed'), findsOneWidget);

    await tester.tap(find.byTooltip('Add an entry'));
    await tester.pumpAndSettle();
    expect(find.text('What do you want to log?'), findsOneWidget);
    await tester.tap(find.text('Bottle feeding'));
    await tester.pumpAndSettle();
    for (var i = 0; i < 12; i++) {
      await tester.tap(find.byTooltip('More'));
      await tester.pump();
    }
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(store.entries.single.amountMl, 120);
    expect(find.text('Formula (bottle)'), findsOneWidget);
    expect(find.text('120 ml'), findsWidgets);
    expect(find.textContaining('Last feeding'), findsOneWidget);
  });

  testWidgets('Today: quick add a diaper, then undo it', (tester) async {
    final store = await newStore();
    await pumpApp(tester, store);
    await showQuickAdd(tester, 'Wet');
    await tester.tap(find.text('Wet'));
    await tester.pumpAndSettle();
    expect(store.entries.single.diaper, DiaperKind.wet);
    expect(find.text('Logged diaper (wet)'), findsOneWidget);
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(store.entries, isEmpty);
  });

  testWidgets('Today: Save closes without waiting for the backup, and a double tap logs once', (tester) async {
    final store = await newStore();
    var backups = 0;
    store.performSync = () {
      backups++;
      return Completer<void>().future; // A server that never answers.
    };
    await pumpApp(tester, store);
    await tester.tap(find.byTooltip('Add an entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Diaper').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Wet').last);
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Save'), findsNothing);
    expect(store.entries, hasLength(1));
    expect(backups, 1);
  });

  testWidgets('Today: a double tap on a quick button logs once', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await pumpApp(tester, store);
    await showQuickAdd(tester, 'Wet');
    final wet = find.bySemanticsLabel('Diaper, Wet');
    await tester.tap(wet);
    await tester.tap(wet);
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(1));

    // The row has re-sorted, so the same spot now holds another button.
    clock.advance(const Duration(seconds: 2));
    await tester.ensureVisible(wet);
    await tester.pumpAndSettle();
    final spot = tester.getCenter(wet);
    await tester.tap(wet);
    await tester.pumpAndSettle();
    clock.advance(const Duration(milliseconds: 200));
    await tester.tapAt(spot);
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(2));
    expect(store.liveTimer, isNull);

    clock.advance(const Duration(seconds: 2));
    // It moved to the front of the row after the first tap.
    await tester.ensureVisible(wet);
    await tester.pumpAndSettle();
    await tester.tap(wet);
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(3));
  });

  testWidgets('Today: quick add repeats the last bottle', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, testNow.subtract(const Duration(hours: 2)), ml: 150));
    await pumpApp(tester, store);
    expect(find.text('Next: left side'), findsOneWidget);
    await showQuickAdd(tester, 'Bottle 150 ml');
    await tester.tap(find.text('Bottle 150 ml'));
    await tester.pumpAndSettle();
    expect(store.entries.where((e) => e.amountMl == 150), hasLength(2));
  });

  testWidgets('Today: quick add puts the most used first, and has no second timer while one is open', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.diaper, testNow.subtract(const Duration(days: 1)), diaper: DiaperKind.dirty));
    await pumpApp(tester, store);
    double left(String text) => tester.getTopLeft(find.text(text)).dx;
    expect(left('Dirty'), lessThan(left('Next: left side')));

    await store.setLiveTimer(LiveTimer(type: EntryType.pump, start: testNow));
    await tester.pumpAndSettle();
    expect(find.text('Pumping'), findsOneWidget);
    expect(find.text('Pump'), findsNothing);
    expect(find.text('Breastfeed'), findsNothing);
  });

  testWidgets('Today: a breastfeed is timed on the card, checked in the sheet, then saved', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await store.upsert(entry(EntryType.breast, testNow.subtract(const Duration(hours: 3)), left: const Duration(minutes: 9)));
    await pumpApp(tester, store);

    await tester.tap(find.text('Breastfeed'));
    await tester.pumpAndSettle();
    expect(find.text('Choose a side to start'), findsOneWidget);
    expect(find.text('last side'), findsOneWidget);
    expect(store.liveTimer!.hasTime, isFalse, reason: 'nothing counts before a side is chosen');
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Finish')).onPressed, isNull);

    clock.advance(const Duration(minutes: 1));
    await tester.tap(find.text('Right'));
    await tester.pump();
    clock.advance(const Duration(minutes: 5));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Timing right side'), findsOneWidget);
    expect(find.text('05:00'), findsNWidgets(2));

    await tester.tap(find.text('Right'));
    await tester.pumpAndSettle();
    expect(find.text('Paused'), findsOneWidget);

    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(store.liveTimer, isNotNull, reason: 'kept until the sheet saves');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = store.entries.last;
    expect(saved.start, testNow.add(const Duration(minutes: 1)));
    expect(saved.rightDuration, const Duration(minutes: 5));
    expect(saved.endSide, BreastSide.right);
    expect(store.liveTimer, isNull);
    expect(find.text('Finish'), findsNothing);
  });

  testWidgets('Today: discarding a timer asks first once it has time', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await pumpApp(tester, store);
    await showQuickAdd(tester, 'Pump');
    await tester.tap(find.text('Pump'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Cancel'));
    await tester.pumpAndSettle();
    expect(store.liveTimer, isNull);

    clock.advance(const Duration(seconds: 2)); // a second tap, not a double tap
    await showQuickAdd(tester, 'Pump');
    await tester.tap(find.text('Pump'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start'));
    clock.advance(const Duration(minutes: 2));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Discard'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Keep timer'));
    await tester.pump(const Duration(seconds: 1));
    expect(store.liveTimer!.isRunning, isTrue);
    await tester.tap(find.byTooltip('Discard'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(store.liveTimer, isNull);
  });

  testWidgets('Today: a pump session saved during a breastfeed leaves its timer running', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await store.setLiveTimer(LiveTimer(type: EntryType.breast, start: testNow).startSide(TimerSide.left, testNow));
    phoneSize(tester);
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    Future<void> tap(Finder finder) async {
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tap(find.byTooltip('Add an entry'));
    await tap(find.text('Pumping'));
    await tap(find.text('Start timer'));
    clock.advance(const Duration(minutes: 3));
    for (final leave in [
      () => tap(find.byTooltip('Close')),
      () => tester.binding.handlePopRoute(),
      () => tester.tapAt(const Offset(195, 10)),
    ]) {
      await leave();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tap(find.text('Keep timer'));
      expect(find.text('Stop timer'), findsOneWidget, reason: 'there is no room to keep it outside the sheet');
    }
    await tester.fling(find.text('Pumping').last, const Offset(0, 600), 2000);
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Stop timer'), findsOneWidget);
    await tap(find.text('Save'));
    expect(store.entries.single.type, EntryType.pump);
    expect(store.liveTimer!.type, EntryType.breast);
    expect(store.liveTimer!.running, TimerSide.left);
  });

  testWidgets('Today: a timer card never started does not date a later feed', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await pumpApp(tester, store);
    await tester.tap(find.text('Breastfeed'));
    await tester.pumpAndSettle();
    clock.advance(const Duration(hours: 5));
    await tester.tap(find.byTooltip('Add an entry'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Breastfeeding').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Enter Left time'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '7');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Left'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(store.entries.single.start, testNow.add(const Duration(hours: 5)));
    expect(store.liveTimer, isNull);
  });

  testWidgets('Today: a quick button can be hidden and added back, also after logging out', (tester) async {
    final store = await newStore();
    await pumpApp(tester, store);
    expect(find.textContaining('Bottle'), findsNothing, reason: 'no bottle to repeat yet');
    await showQuickAdd(tester, 'Pump');
    await tester.tap(find.byTooltip('Hide Pump, Timer'));
    await tester.pumpAndSettle();
    expect(find.text('Pump'), findsNothing);
    await store.signOutLocal();
    expect(store.hiddenQuickAdd, {'pump'});

    final again = await newStore();
    await again.setQuickAddHidden('pump', true);
    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, again);
    await tester.ensureVisible(find.byTooltip('Add a quick button (1 closed)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add a quick button (1 closed)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Pump'));
    await tester.pumpAndSettle();
    expect(again.hiddenQuickAdd, isEmpty);
    expect(find.text('Pump'), findsOneWidget);
  });

  testWidgets('Today: with every button closed, the list scrolls to bring the last one back', (tester) async {
    final store = await newStore();
    for (final kind in QuickKind.values) {
      await store.setQuickAddHidden(kind.name, true);
    }
    phoneSize(tester);
    tester.view.physicalSize = const Size(1170, 1200);
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add a quick button (7 closed)'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Medicine'), 100, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Medicine'));
    await tester.pumpAndSettle();
    expect(store.hiddenQuickAdd, isNot(contains('medicine')));
  });

  testWidgets('Today: quick add gives a routine its own button, and opens Measurement and Medicine', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await pumpApp(tester, store);
    await showQuickAdd(tester, 'Routine');
    await tester.tap(find.text('Routine'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bath'));
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final button = find.bySemanticsLabel('Bath, Routine');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    clock.advance(const Duration(seconds: 2));
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(store.entries.map((e) => e.title), ['Bath', 'Bath']);
    expect(find.text('Logged bath'), findsOneWidget);
    await waitOutSnackBar(tester);

    for (final (name, shown) in [('Measurement', 'Head size'), ('Medicine', 'Vaccine')]) {
      clock.advance(const Duration(seconds: 2));
      await showQuickAdd(tester, name);
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
      expect(find.text(shown), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Today: ten quick buttons at most, and closing one lets the next in', (tester) async {
    final store = await newStore();
    // Eleven routines, the first logged most.
    for (var i = 0; i < 11; i++) {
      for (var n = 0; n < 12 - i; n++) {
        await store.upsert(entry(EntryType.routine, testNow.subtract(Duration(minutes: i * 20 + n)), title: 'Routine ${i + 1}'));
      }
    }
    await pumpApp(tester, store);
    expect(find.byTooltip(RegExp('^Hide ')), findsNWidgets(10));
    expect(find.byTooltip('Hide Routine 11, Routine'), findsNothing);

    await tester.tap(find.byTooltip('Hide Routine 1, Routine'));
    await tester.pumpAndSettle();
    expect(find.byTooltip(RegExp('^Hide ')), findsNWidgets(10));
    expect(find.byTooltip('Hide Routine 11, Routine'), findsOneWidget);
    // Ten others now rank above it, so + does not offer what could not show.
    await store.setQuickAddHidden('medicine', true);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Add a quick button (1 closed)'), findsOneWidget);

    await store.switchBaby('baby-2', 'Sam', team: true);
    expect(store.hiddenQuickAdd, {'medicine'}, reason: 'a name that was logged stays with its baby');
    await store.setQuickAddHidden('routine:bath', true);
    await store.signOutLocal();
    expect(store.hiddenQuickAdd, {'medicine'}, reason: 'nor does it outlive the account');
  });

  testWidgets('Today: a named medicine or measurement opens filled in, without a dose or value', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await store.upsert(entry(EntryType.other, testNow.subtract(const Duration(hours: 1)), title: 'Medicine', value: 'Paracetamol', unit: '2.5 ml'));
    await store.upsert(entry(EntryType.other, testNow.subtract(const Duration(hours: 2)), title: 'Weight', value: '10.6', unit: 'lb'));
    await pumpApp(tester, store);
    for (final (button, field, saved) in [('Paracetamol, Medicine', 'Dose', 2), ('Weight, Measurement', 'Weight', 3)]) {
      final found = find.bySemanticsLabel(button);
      await tester.ensureVisible(found);
      await tester.pumpAndSettle();
      clock.advance(const Duration(seconds: 2));
      await tester.tap(found);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(find.widgetWithText(TextField, field)).controller!.text, isEmpty);
      expect(store.entries, hasLength(saved), reason: 'nothing is saved before it is checked');
      if (field == 'Weight') {
        await tester.enterText(find.widgetWithText(TextField, 'Weight'), '11');
      }
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }
    expect([for (final e in store.entries.where((e) => e.start.isAfter(testNow.subtract(const Duration(minutes: 1))))) (e.title, e.value, e.unit)],
        unorderedEquals([('Medicine', 'Paracetamol', ''), ('Weight', '11', 'lb')]));
  });

  testWidgets('Today: a button for something else opens with its name, and saves nothing yet', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.other, testNow.subtract(const Duration(hours: 1)), title: 'First smile', value: 'at Dad'));
    await pumpApp(tester, store);
    final button = find.bySemanticsLabel('First smile, Other');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'First smile'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'at Dad'), findsNothing);
    expect(store.entries, hasLength(1));
  });

  testWidgets('Today: a timed routine opens a draft as long as last time', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.routine, testNow.subtract(const Duration(days: 1)), title: 'Tummy time', length: const Duration(minutes: 10)));
    await pumpApp(tester, store);
    await showQuickAdd(tester, 'Tummy time');
    await tester.tap(find.text('Tummy time').first);
    await tester.pumpAndSettle();
    expect(store.entries, hasLength(1), reason: 'nothing is saved before it is checked');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final saved = store.entries.last;
    expect(saved.title, 'Tummy time');
    expect(saved.end, testNow);
    expect(saved.start, testNow.subtract(const Duration(minutes: 10)));
  });

  testWidgets('Today: sleep is timed on its own card, beside a feed', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    phoneSize(tester);
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    await tap(find.text('Routine'));
    await tap(find.text('Sleep'));
    await tap(find.text('Start sleep timer'));
    expect(store.sleepSince, testNow);
    expect(find.text('Fell asleep: Today 21:20'), findsOneWidget);
    clock.advance(const Duration(seconds: 2));
    await tap(find.text('Pump'));
    expect(store.liveTimer!.type, EntryType.pump);
    expect(store.sleepSince, testNow);
    await store.setLiveTimer(null);

    clock.advance(const Duration(minutes: 100) - const Duration(seconds: 2));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('1:40:00'), findsOneWidget);
    await tap(find.text('Finish'));
    await tap(find.byTooltip('Close'));
    expect(store.sleepSince, testNow, reason: 'closing the sheet keeps the timer');
    await tap(find.text('Finish'));
    await tap(find.text('Save'));
    expect(store.sleepSince, isNull);
    expect(store.entries.single.title, 'Sleep');
    expect(store.entries.single.detail, '1 h 40 m');
  });

  testWidgets('Today: an older weight logged under Other opens as a measurement', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.other, testNow, title: 'Weight', value: '4.87', unit: 'kg'));
    await pumpApp(tester, store);
    await tester.tap(find.text('4.87 kg'));
    await tester.pumpAndSettle();
    expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'kg')).selected, isTrue);
  });

  testWidgets('Add an entry: every category can be reached on a small phone', (tester) async {
    final store = await newStore();
    phoneSize(tester);
    tester.view.physicalSize = const Size(1080, 1500);
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Add an entry'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Medicine and vaccines'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Medicine and vaccines'));
    await tester.pumpAndSettle();
    expect(find.text('Vaccine'), findsOneWidget);
  });

  testWidgets('Today: asks for a missing birthday, and the name opens Profile', (tester) async {
    final store = await newStore();
    await pumpApp(tester, store);
    expect(find.text('6 weeks old'), findsWidgets);
    expect(find.text('Add details'), findsNothing);
    await store.setBirthDate(null);
    await tester.pumpAndSettle();
    expect(find.text("Add Bea's date of birth"), findsOneWidget);
    await tester.tap(find.text('Bea').first);
    await tester.pumpAndSettle();
    expect(find.text('Health passport'), findsOneWidget);
  });

  testWidgets('Today: fits a narrow phone with large text, in the dark', (tester) async {
    final store = await newStore();
    await store.setThemeMode(ThemeMode.dark);
    await store.upsert(entry(EntryType.breast, testNow, left: const Duration(hours: 1, minutes: 20)));
    await store.setLiveTimer(LiveTimer(type: EntryType.breast, start: testNow));
    phoneSize(tester);
    tester.view.physicalSize = const Size(1080, 2000);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(BabyFeedTrackerApp(store: store));
    await tester.pumpAndSettle();
    expect(find.text('Choose a side to start'), findsOneWidget);
  });

  testWidgets('Today: quick add goes back to the start for a timer', (tester) async {
    final clock = TestClock();
    final store = await newStore(clock: clock);
    await store.upsert(entry(EntryType.diaper, testNow, diaper: DiaperKind.dirty));
    await pumpApp(tester, store);
    double left(String text) => tester.getTopLeft(find.text(text).first).dx;
    expect(left('Dirty'), lessThan(left('Next: left side')), reason: 'today counts');

    await showQuickAdd(tester, 'Wet');
    await store.setLiveTimer(LiveTimer(type: EntryType.pump, start: clock.now));
    await tester.pumpAndSettle();
    expect(left('Dirty'), inInclusiveRange(0, 390));
  });

  testWidgets('Today: swipe to delete waits for Undo', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.diaper, testNow.subtract(const Duration(hours: 1)), diaper: DiaperKind.dirty));
    await pumpApp(tester, store);

    await tester.drag(find.text('Diaper').last, const Offset(-500, 0));
    await tester.pumpAndSettle();
    expect(find.text('Entry deleted'), findsOneWidget);
    expect(store.entries, hasLength(1), reason: 'nothing is deleted until the snackbar goes');
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.byType(TimelineRow), findsOneWidget);
    expect(store.entries, hasLength(1));

    await tester.drag(find.text('Diaper').last, const Offset(-500, 0));
    await tester.pumpAndSettle();
    await waitOutSnackBar(tester);
    expect(store.entries, isEmpty);
    expect(store.outbox.values, contains('delete'));
  });

  testWidgets('Today: the last feeding line ignores diapers', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, testNow.subtract(const Duration(hours: 2, minutes: 29)), ml: 150));
    await store.upsert(entry(EntryType.diaper, testNow.subtract(const Duration(minutes: 10)), diaper: DiaperKind.wet));
    await pumpApp(tester, store);
    expect(find.textContaining('2 h 29 m ago'), findsOneWidget);
    expect(find.textContaining('Formula 150 ml'), findsOneWidget);
  });

  testWidgets('Trends: a card lists its days, closes, and comes back from a list that scrolls', (tester) async {
    final store = await newStore();
    await store.upsert(entry(EntryType.bottle, DateTime(2026, 10, 11, 9), ml: 280));
    await store.upsert(entry(EntryType.bottle, DateTime(2026, 10, 12, 9), ml: 320));
    await store.upsert(entry(EntryType.other, DateTime(2026, 10, 12, 9), title: 'Weight', value: '4.87', unit: 'kg'));
    for (final routine in ['Bath', 'Sleep', 'Tummy time', 'Story time', 'Play time', 'Nail trim']) {
      await store.upsert(entry(EntryType.routine, DateTime(2026, 10, 12, 18), title: routine));
    }
    await pumpApp(tester, store);
    await tester.tap(find.text('Trends'));
    await tester.pumpAndSettle();
    expect(find.text('Last 7 days'), findsOneWidget);
    expect(find.text('Month'), findsNothing);
    await tester.tap(find.text('300 ml a day'));
    await tester.pumpAndSettle();
    expect(find.text('Each day behind the average of 300 ml a day'), findsOneWidget);
    expect(find.text('Mon 12 Oct'), findsOneWidget);
    expect(find.text('Tue 13 Oct'), findsNothing);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();

    final page = find.byType(Scrollable).first;
    await tester.scrollUntilVisible(find.byTooltip('Close Diapers'), 100, scrollable: page);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Close Diapers'));
    await tester.pumpAndSettle();
    expect(find.text('Diapers'), findsNothing);
    for (final card in trendCards(store.entries, DateTime(2026, 10, 7), testNow)) {
      await store.setTrendClosed(card.id, true);
    }
    tester.view.physicalSize = const Size(1170, 1500);
    await tester.pumpAndSettle();
    await tester.drag(page, const Offset(0, 3000));
    await tester.pumpAndSettle();
    expect(find.text('Weight'), findsNothing);
    await tester.scrollUntilVisible(find.text('Add a card (11)'), 100, scrollable: page);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a card (11)'));
    await tester.pumpAndSettle();
    final last = find.widgetWithText(ListTile, 'Tummy time');
    await tester.scrollUntilVisible(last, 100, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(last);
    await tester.pumpAndSettle();
    expect(find.text('Add a card (10)'), findsOneWidget);
    expect(find.byTooltip('Close Tummy time'), findsOneWidget);
  });

  testWidgets('Trends: earlier days, and a day opens in a drawer', (tester) async {
    final store = await newStore();
    await pumpApp(tester, store);
    await tester.tap(find.text('Trends'));
    await tester.pumpAndSettle();
    expect(find.text('Your patterns will show up here'), findsOneWidget);
    await store.upsert(entry(EntryType.bottle, DateTime(2026, 10, 12, 9), ml: 280));
    await store.upsert(entry(EntryType.routine, DateTime(2026, 10, 12, 18), title: 'Bath'));
    await store.upsert(entry(EntryType.routine, DateTime(2026, 10, 12, 19), title: 'Bath'));
    await tester.pumpAndSettle();
    // The 7 days up to today, a Tuesday, not a calendar week.
    expect(find.text('7 – 13 Oct 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Previous 7 days'));
    await tester.pumpAndSettle();
    expect(find.text('7 days to 6 Oct'), findsOneWidget);
    expect(find.text('30 Sep – 6 Oct 2026'), findsOneWidget);
    await tester.tap(find.byTooltip('Next 7 days'));
    await tester.pumpAndSettle();
    expect(find.text('Last 7 days'), findsOneWidget);

    // The "Each day" row for Monday 12 October.
    final monday = find.text('12 Oct');
    await tester.scrollUntilVisible(monday, 300, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(monday);
    await tester.pumpAndSettle();
    expect(find.text('Bath ×2'), findsOneWidget);
    await tester.tap(monday);
    await tester.pumpAndSettle();
    // The day opens in a drawer with its timeline.
    expect(find.text('Monday 12 October'), findsOneWidget);
    expect(find.text('Formula (bottle)'), findsOneWidget);
    expect(find.text('Bath'), findsWidgets);
    await tester.ensureVisible(find.text('Open on Today to edit'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Open on Today to edit'));
    await tester.pumpAndSettle();
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Formula (bottle)'), findsOneWidget);
  });

  testWidgets('Profile: appearance switches the theme and is kept', (tester) async {
    final store = await newStore();
    await pumpApp(tester, store);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Dark'), 200, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.text('Dark'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(store.themeMode, ThemeMode.dark);
    expect(tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode, ThemeMode.dark);
    expect(find.text('parent@example.com'), findsOneWidget);
  });

  testWidgets('Profile: the relationship can be changed, and a failed save keeps the page open', (tester) async {
    final store = await newStore();
    var online = false;
    final saved = <Object?>[];
    store.api = ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((req) async {
        if (req.url.path == '/v1/auth/refresh') {
          return http.Response(jsonEncode({'access_token': 'new', 'refresh_token': 'next'}), 200);
        }
        if (req.method != 'PATCH') return http.Response(jsonEncode({'invites': []}), 200);
        if (!online) throw http.ClientException('offline');
        // An expired session is refreshed on the way.
        if (req.headers['Authorization'] != 'Bearer new') return http.Response('', 401);
        saved.add(jsonDecode(req.body));
        return http.Response('{}', 200);
      }),
    );
    phoneSize(tester);
    await store.setBabyAccess(team: true, canEdit: false);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: ProfileScreen(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Relationship'));
    await tester.pumpAndSettle();
    expect(find.text('Who are you to the baby?'), findsOneWidget);
    await tester.tap(find.text('Grandparent'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Could not save'), findsOneWidget);
    expect(store.membershipRelationship, 'Dad');

    online = true;
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Who are you to the baby?'), findsNothing);
    expect(find.text('Grandparent'), findsOneWidget);
    expect(saved, [{'relationship': 'Grandparent', 'baby_id': store.babyId}]);
  });

  testWidgets('Profile: going back while the relationship saves leaves Profile open', (tester) async {
    final store = await newStore();
    final answer = Completer<http.Response>();
    store.api = ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((req) async => req.method == 'PATCH' ? answer.future : http.Response(jsonEncode({'invites': []}), 200)),
    );
    phoneSize(tester);
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: ProfileScreen(store: store))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Relationship'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.tap(find.byTooltip('Back'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    // The answer comes in while the page is still closing.
    answer.complete(http.Response('{}', 200));
    await tester.pumpAndSettle();
    expect(find.text('Date of birth'), findsOneWidget);
  });

  testWidgets('Profile: log out waits for a backup that is running', (tester) async {
    final store = await newStore();
    store.performSync = () async {};
    await pumpApp(tester, store);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Log out'), 200, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(find.text('Log out'));
    await tester.pumpAndSettle();
    store.setSyncing(true);
    // The page animates while a backup runs, so it never settles until the end.
    await tester.tap(find.text('Log out'));
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Log out').last);
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1)); // the spinner fades in
    expect(store.signedIn, isTrue);
    expect(find.bySemanticsLabel('Please wait'), findsOneWidget);

    store.setSyncing(false);
    await tester.pumpAndSettle();
    expect(store.signedIn, isFalse);
  });

  testWidgets('Profile: log out ends the session and goes back to login', (tester) async {
    final store = await newStore();
    final asked = <String>[];
    store.api = ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((req) async {
        asked.add('${req.url.path} ${req.body}');
        if (req.url.path == '/v1/auth/logout') return http.Response('', 204);
        return http.Response(jsonEncode({'configured': false, 'missing': [], 'setup': []}), 200);
      }),
    );
    await pumpApp(tester, store);
    await tester.tap(find.text('Profile'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Log out'), 300, scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.text('Log out?'), findsOneWidget);
    await tester.tap(find.text('Log out').last);
    await tester.pumpAndSettle();
    expect(find.byType(OnboardingFlow), findsOneWidget);
    expect(store.signedIn, isFalse);
    expect(asked, contains('/v1/auth/logout {"refresh_token":"refresh"}'));
  });

  test('a name or birth date change reaches the server', () async {
    final store = await newStore();
    final requests = <String>[];
    store.api = ApiClient(
      base: 'http://api.test',
      httpClient: MockClient((req) async {
        requests.add('${req.method} ${req.url.path} ${req.body}');
        if (req.method == 'GET' && req.url.path == '/v1/babies') {
          return http.Response(jsonEncode({
            'babies': [
              {'id': store.babyId, 'name': 'My baby', 'birth_date': null},
            ],
          }), 200);
        }
        if (req.url.path.endsWith('/entries')) return http.Response(jsonEncode({'entries': [], 'sync_token': 0}), 200);
        return http.Response('{}', 200);
      }),
    );
    await store.setBabyName('Ada');
    await store.setBirthDate(DateTime(2026, 9, 1));
    expect(store.babyDirty, isTrue);
    await SyncService(store).syncNow();
    final patch = requests.firstWhere((r) => r.startsWith('PATCH'));
    expect(patch, contains('"name":"Ada"'));
    expect(patch, contains('"birth_date":"2026-09-01"'));
    expect(store.babyDirty, isFalse);

    // Without a local change, the server's values win.
    requests.clear();
    await SyncService(store).syncNow();
    expect(requests.where((r) => r.startsWith('PATCH')), isEmpty);
    expect(store.babyName, 'My baby');
  });
}
