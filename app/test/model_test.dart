import 'dart:typed_data';

import 'package:baby_feed_tracker/data/feeding_store.dart';
import 'package:baby_feed_tracker/data/memory_repository.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/models/live_timer.dart';
import 'package:baby_feed_tracker/models/trends.dart';
import 'package:baby_feed_tracker/sync/entry_codec.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:flutter/material.dart' show ThemeMode;
import 'package:flutter_test/flutter_test.dart';

import 'helpers.dart';

void main() {
  test('colours: medicines and measurements have their own, other entries none', () {
    TintKind of(String title) => tintKindOf(EntryType.other, OtherKind.of(title));
    expect([of('Medicine'), of('Vaccine'), of('Weight'), of('Baby first')],
        [TintKind.medicine, TintKind.medicine, TintKind.measurement, TintKind.other]);
    expect(AppColors.light.tints.keys, containsAll(TintKind.values));
    expect(AppColors.dark.tints.keys, containsAll(TintKind.values));
  });

  group('codec', () {
    final at = DateTime(2026, 10, 13, 9, 15);
    final samples = [
      entry(EntryType.breast, at, left: const Duration(minutes: 9), right: const Duration(minutes: 4), side: BreastSide.right),
      entry(EntryType.bottle, at, ml: 150),
      entry(EntryType.breastMilk, at, ml: 90),
      Entry(id: 'p', type: EntryType.pump, start: at, end: at.add(const Duration(minutes: 18)), amountMl: 100, leftMl: 50, rightMl: 50),
      Entry(id: 'd', type: EntryType.diaper, start: at, end: at, diaper: DiaperKind.both, rash: true),
      entry(EntryType.routine, at, title: 'Tummy time'),
      Entry(id: 'o', type: EntryType.other, start: at, end: at, title: 'Weight', value: '4.87', unit: 'kg', notes: 'after bath'),
    ];
    for (final e in samples) {
      test('${e.type.name} round-trips', () {
        final json = entryToApi(e)..['id'] = e.id;
        final back = entryFromApi(json)!;
        expect(back.type, e.type);
        expect(back.start, e.start);
        expect(back.end, e.end);
        expect(back.leftDuration, e.leftDuration);
        expect(back.rightDuration, e.rightDuration);
        expect(back.endSide, e.endSide);
        expect(back.amountMl, e.amountMl);
        expect(back.leftMl, e.leftMl);
        expect(back.rightMl, e.rightMl);
        expect(back.diaper, e.diaper);
        expect(back.rash, e.rash);
        expect(back.title, e.title);
        expect(back.value, e.value);
        expect(back.unit, e.unit);
        expect(back.notes, e.notes);
      });
    }

    test('formula is sent as formula', () {
      expect(entryToApi(samples[1])['type'], 'formula');
    });

    test('an unknown type is skipped, not shown as something else', () {
      expect(entryFromApi({'id': 'x', 'type': 'sleep', 'start_utc': '2026-10-13T09:00:00Z', 'end_utc': '2026-10-13T09:00:00Z'}), isNull);
    });
  });

  group('entry text', () {
    final at = DateTime(2026, 10, 13, 9);
    test('timeline detail lines', () {
      expect(entry(EntryType.breast, at, left: const Duration(minutes: 10), right: const Duration(minutes: 6)).detail, '16 m · L 10 m · R 6 m');
      expect(entry(EntryType.breast, at, right: const Duration(minutes: 11)).detail, '11 m · R 11 m');
      expect(
        Entry(id: 'p', type: EntryType.pump, start: at, end: at.add(const Duration(minutes: 18)), amountMl: 100, leftMl: 50, rightMl: 50).detail,
        '100 ml · L 50 ml · R 50 ml · 18 m',
      );
      expect(Entry(id: 'd', type: EntryType.diaper, start: at, end: at, diaper: DiaperKind.both).detail, 'Wet and dirty');
      expect(entry(EntryType.bottle, at, ml: 150).heading, 'Formula (bottle)');
      expect(entry(EntryType.routine, at, title: 'Bath').heading, 'Bath');
      expect(Entry(id: 'o', type: EntryType.other, start: at, end: at, title: 'Weight', value: '4.87', unit: 'kg').detail, '4.87 kg');
    });

    test('a decimal comma reads as a number', () {
      expect(Entry(id: 'o', type: EntryType.other, start: at, end: at, value: '4,87').numericValue, 4.87);
      expect(Entry(id: 'o', type: EntryType.other, start: at, end: at, value: 'Hep B').numericValue, isNull);
    });
  });

  group('trends', () {
    // Tuesday 13 October: the last 7 days are 7 to 13, the 7 before 30 September to 6 October.
    final today = testNow;
    final start = DateTime(2026, 10, 7);
    DateTime at(int day, [int hour = 9, int month = 10]) => DateTime(2026, month, day, hour);
    TrendCard find(List<Entry> all, String title, {DateTime? from}) =>
        trendCards(all, from ?? start, today).firstWhere((c) => c.title == title);

    test('the average leaves today out until it is over', () {
      final all = [
        entry(EntryType.bottle, at(30, 9, 9), ml: 700),
        entry(EntryType.bottle, at(7), ml: 300),
        entry(EntryType.bottle, at(12), ml: 420),
        entry(EntryType.bottle, at(13), ml: 999),
      ];
      final card = find(all, 'Formula');
      expect(card.value, '120 ml a day');
      expect(card.change, 'Up 20% on the 7 days before');
      expect(card.behind, 'the average of 120 ml a day');
      expect([for (final (day, value) in card.days) (day.day, value)],
          [(12, '420 ml'), (11, '0 ml'), (10, '0 ml'), (9, '0 ml'), (8, '0 ml'), (7, '300 ml')]);
      final earlier = find(all, 'Formula', from: DateTime(2026, 9, 30));
      expect(earlier.value, '100 ml a day');
      expect(earlier.days, hasLength(7));
      expect(earlier.change, 'Nothing logged in the 7 days before');
    });

    test('days before the first log do not thin out the average, nor does a backdated vaccine', () {
      final all = [
        entry(EntryType.other, at(1, 9, 9), title: 'Vaccine', value: 'BCG'),
        entry(EntryType.diaper, at(11), diaper: DiaperKind.wet),
        entry(EntryType.diaper, at(12), diaper: DiaperKind.wet),
        entry(EntryType.diaper, at(12, 10), diaper: DiaperKind.dirty),
      ];
      final card = find(all, 'Diapers');
      expect(card.value, '1.5 a day');
      expect(card.days, hasLength(2));
      expect(card.change, 'Nothing logged in the 7 days before');
    });

    test('on the first day there is no average yet', () {
      final card = find([entry(EntryType.bottle, at(13), ml: 90)], 'Formula');
      expect((card.value, card.change, card.days.length), ('–', 'No full day logged yet', 0));
    });

    test('a tiny amount never averages to zero', () {
      final all = [entry(EntryType.diaper, at(7), diaper: DiaperKind.wet), entry(EntryType.pump, at(8), ml: 2)];
      expect(find(all, 'Pumped').value, '<1 ml a day');
    });

    test('routines: timed ones by time a day, others by count, compared per day', () {
      final all = [
        entry(EntryType.routine, at(1), title: 'Bath', length: const Duration(minutes: 10)),
        for (final day in [30, 1, 2, 3, 4, 5, 6])
          entry(EntryType.routine, at(day, 13, day == 30 ? 9 : 10), title: 'Sleep', length: const Duration(hours: 2)),
        for (final day in [7, 8, 9, 10, 11, 12]) entry(EntryType.routine, at(day, 13), title: 'Sleep', length: const Duration(hours: 2)),
        entry(EntryType.routine, at(8), title: 'Bath'),
        entry(EntryType.routine, at(10), title: 'Bath'),
        entry(EntryType.routine, at(13), title: 'Bath'),
        entry(EntryType.routine, at(13), title: 'Walk or outdoor time'),
      ];
      final cards = trendCards(all, start, today);
      expect([for (final c in cards.skip(5)) c.title], ['Sleep', 'Bath'], reason: 'a routine first done today waits until tomorrow');
      final [sleep, bath] = cards.skip(5).toList();
      // 6 finished days of 2 h against 7: the same each day, not fewer.
      expect((sleep.value, sleep.change), ('2 h a day', 'Same as the 7 days before'));
      expect((bath.value, bath.behind), ('2 times', '2 times in 6 days'));
      expect(bath.days[2], (DateTime(2026, 10, 10), '1 time'));
    });

    test('a routine that stops or starts being timed is counted, not shown as 0 m', () {
      List<Entry> walks({required bool timedBefore}) => [
            for (final day in [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12])
              entry(EntryType.routine, at(day), title: 'Walk', length: Duration(minutes: (day < 7) == timedBefore ? 20 : 0)),
          ];
      for (final timedBefore in [true, false]) {
        final card = find(walks(timedBefore: timedBefore), 'Walk');
        expect((card.value, card.change), ('6 times', 'Same as the 7 days before'));
      }
    });

    test('change labels', () {
      expect(changeLabel(290, 281), 'Up 3% on the 7 days before');
      expect(changeLabel(59, 60.2), 'Down 2% on the 7 days before');
      expect(changeLabel(6, 6), 'Same as the 7 days before');
      expect(changeLabel(5, 0), 'New, none in the 7 days before');
      expect(changeLabel(0, 0), 'Same as the 7 days before');
    });

    test('measurements: latest reading and change since the one before', () {
      final readings = measurements([
        entry(EntryType.other, DateTime(2026, 10, 5, 9), title: 'Weight', value: '4.67', unit: 'kg'),
        entry(EntryType.other, DateTime(2026, 10, 12, 9), title: 'Weight', value: '4,87', unit: 'kg'),
        entry(EntryType.other, DateTime(2026, 10, 12, 9), title: 'Vaccine', value: 'Hepatitis B'),
        entry(EntryType.other, DateTime(2026, 10, 11, 9), title: 'Temperature', value: '36.9', unit: '°C'),
      ]);
      expect([for (final m in readings) m.title], ['Weight', 'Temperature']);
      expect(readings.first.latest.value, 4.87);
      expect(formatChange(readings.first.change!, 'kg'), '+0.2 kg');
      expect(formatChange(-0.3, '°C'), '−0.3 °C');
      expect(readings.first.previous!.at, DateTime(2026, 10, 5, 9));
    });

    test('measurements: units are never mixed, and a dose is not one', () {
      final readings = measurements([
        entry(EntryType.other, DateTime(2026, 10, 5), title: 'Weight', value: '4.6', unit: 'kg'),
        entry(EntryType.other, DateTime(2026, 10, 12), title: 'Weight', value: '10.4', unit: 'lb'),
        entry(EntryType.other, DateTime(2026, 10, 12), title: 'Medicine', value: '2.5', unit: 'ml'),
      ]);
      expect([for (final m in readings) (m.unit, m.change)], [('lb', null), ('kg', null)]);
    });

    test('each of the 7 days, newest first, with today', () {
      final rows = dayRows([entry(EntryType.bottle, at(12), ml: 280)], start);
      expect([for (final r in rows) r.day.day], [13, 12, 11, 10, 9, 8, 7]);
      expect(rows[1].totals.formulaMl, 280);
    });
  });

  group('live timer', () {
    test('counts from the wall clock and keeps one side running', () {
      final start = DateTime(2026, 10, 13, 9);
      var t = LiveTimer(type: EntryType.breast, start: start).startSide(TimerSide.left, start);
      final later = start.add(const Duration(minutes: 7));
      expect(t.leftAt(later), const Duration(minutes: 7));
      t = t.startSide(TimerSide.right, later);
      expect(t.leftAt(later.add(const Duration(minutes: 3))), const Duration(minutes: 7));
      expect(t.rightAt(later.add(const Duration(minutes: 3))), const Duration(minutes: 3));
      expect(t.edit(TimerSide.left, const Duration(minutes: 2), later).left, const Duration(minutes: 2));
    });

    test('toggle starts, switches and pauses, and remembers the last side', () {
      final opened = DateTime(2026, 10, 13, 9);
      final start = opened.add(const Duration(minutes: 2));
      var t = LiveTimer(type: EntryType.breast, start: opened).toggle(TimerSide.left, start);
      expect(t.start, start, reason: 'the feed starts with the first side, not when the card opened');
      t = t.toggle(TimerSide.right, start.add(const Duration(minutes: 4)));
      t = t.toggle(TimerSide.right, start.add(const Duration(minutes: 7)));
      expect(t.isRunning, isFalse);
      expect(t.start, start);
      expect(t.left, const Duration(minutes: 4));
      expect(t.right, const Duration(minutes: 3));
      expect(LiveTimer.fromJson(t.toJson())!.lastSide, TimerSide.right);
    });

    test('survives the app being closed and opened again', () async {
      final repo = MemoryFeedingRepository();
      final clock = TestClock();
      final store = FeedingStore(repository: repo)..now = () => clock.now;
      await store.load();
      await store.setLiveTimer(LiveTimer(type: EntryType.pump, start: clock.now).startSide(TimerSide.pump, clock.now));

      clock.advance(const Duration(minutes: 12));
      final reopened = FeedingStore(repository: repo)..now = () => clock.now;
      await reopened.load();
      expect(reopened.liveTimer!.leftAt(clock.now), const Duration(minutes: 12));
      expect(reopened.liveTimer!.isRunning, isTrue);
    });
  });

  group('store', () {
    test('next side, last bottle and last feeding', () async {
      final store = await newStore();
      await store.upsert(entry(EntryType.breast, DateTime(2026, 10, 13, 8), side: BreastSide.left, left: const Duration(minutes: 5)));
      await store.upsert(entry(EntryType.bottle, DateTime(2026, 10, 13, 9), ml: 150));
      await store.upsert(entry(EntryType.diaper, DateTime(2026, 10, 13, 10), diaper: DiaperKind.wet));
      expect(store.nextSide, BreastSide.right);
      expect(store.lastBottle!.amountMl, 150);
      expect(store.lastFeeding!.type, EntryType.bottle);
    });

    test('signing out keeps the appearance but forgets the photo', () async {
      final store = await newStore();
      await store.setThemeMode(ThemeMode.dark);
      await store.setBabyPhoto(Uint8List.fromList([1, 2, 3]));
      await store.signOutLocal();
      expect(store.themeMode, ThemeMode.dark);
      expect(store.babyPhoto, isNull);
      expect(store.signedIn, isFalse);
    });
  });

  group('quick add order', () {
    DateTime ago(int hours) => testNow.subtract(Duration(hours: hours));
    Entry wet(DateTime at) => entry(EntryType.diaper, at, diaper: DiaperKind.wet);
    List<String> ids(List<Entry> entries) => [for (final a in quickAddOrder(entries, testNow)) a.id];
    const usual = ['breast', 'pump', 'bottle', 'wet', 'dirty', 'routine', 'measurement', 'medicine'];

    test('usual order without history', () => expect(ids([]), usual));

    test('each thing logged has its own button, most used first, ties in a fixed order', () {
      final order = ids([
        entry(EntryType.routine, ago(1), title: 'Bath'),
        entry(EntryType.routine, ago(2), title: 'bath'),
        entry(EntryType.routine, ago(3), title: 'Tummy time'),
        entry(EntryType.other, ago(4), title: 'Weight', value: '4.8', unit: 'kg'),
        entry(EntryType.diaper, ago(5), diaper: DiaperKind.both),
        entry(EntryType.diaper, ago(6), diaper: DiaperKind.dry),
        entry(EntryType.breastMilk, ago(7), ml: 90),
        entry(EntryType.bottle, ago(8), ml: 90),
        entry(EntryType.other, ago(9), title: 'Baby first', value: 'smile'),
      ]);
      expect(order.take(8),
          ['bottle', 'routine:bath', 'wet', 'dirty', 'routine:tummy%20time', 'measurement:weight', 'dry', 'other:baby%20first']);
      expect(order.skip(8), ['breast', 'pump', 'routine', 'measurement', 'medicine']);
    });

    test('a medicine is named whatever its dose, however it was logged', () {
      Entry medicine(int hours, String value, String unit, [String title = 'Medicine']) =>
          entry(EntryType.other, ago(hours), title: title, value: value, unit: unit);
      final order = quickAddOrder([
        medicine(1, 'Paracetamol', '2.5 ml'),
        medicine(2, 'paracetamol', ''),
        medicine(3, 'Iron', 'drops'),
        medicine(4, 'BCG', '', 'Vaccine'),
      ], testNow);
      expect([for (final a in order.take(3)) a.name], ['Paracetamol', 'BCG', 'Iron drops']);
    });

    Entry routine(DateTime at, String title) => entry(EntryType.routine, at, title: title);

    test('a quiet day leaves the row as it was', () {
      // Ranked by use, not by time: the bath was logged last.
      final history = [wet(ago(75)), wet(ago(75)), routine(ago(74), 'Bath')];
      expect(ids(history).take(2), ['wet', 'routine:bath']);
    });

    test('counts 24 hours back from the latest entry; older buttons follow, latest first', () {
      final order = ids([
        routine(ago(2), 'Bath'),
        // Used most of all, but more than a day before the latest entry.
        for (var i = 0; i < 3; i++) wet(ago(40)),
        // Later than the wet ones, though a routine sorts after them by kind.
        routine(ago(30), 'Tummy time'),
      ]);
      expect(order.take(3), ['routine:bath', 'routine:tummy%20time', 'wet']);
      // Exactly 24 hours before the latest still counts.
      expect(ids([routine(ago(2), 'Bath'), wet(ago(26)), wet(ago(26))]).first, 'wet');
    });

    test('entries in the future are left out', () {
      expect(ids([wet(testNow.add(const Duration(minutes: 1)))]), usual);
    });
  });

  test('age label', () {
    final now = DateTime(2026, 10, 13);
    // Across a spring clock change; this bites when run with TZ=Europe/London.
    expect(ageLabel(DateTime(2026, 3, 27), DateTime(2026, 4, 10)), '2 weeks old');
    expect(ageLabel(DateTime(2026, 10, 13), now), 'Born today');
    expect(ageLabel(DateTime(2026, 10, 12), now), '1 day old');
    expect(ageLabel(DateTime(2026, 9, 20), now), '3 weeks old');
    expect(ageLabel(DateTime(2026, 9, 1), now), '6 weeks old');
    expect(ageLabel(DateTime(2026, 7, 13), now), '3 months old');
    expect(ageLabel(DateTime(2024, 9, 1), now), '2 years old');
  });
}
