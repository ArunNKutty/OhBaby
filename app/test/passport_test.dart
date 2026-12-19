import 'dart:convert';

import 'package:baby_feed_tracker/models/appointment.dart';
import 'package:baby_feed_tracker/models/entry.dart';
import 'package:baby_feed_tracker/models/passport.dart';
import 'package:baby_feed_tracker/models/passport_pdf.dart';
import 'package:baby_feed_tracker/screens/passport_screen.dart';
import 'package:baby_feed_tracker/screens/profile_screen.dart';
import 'package:baby_feed_tracker/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

import 'helpers.dart';

DateTime day(int d, [int h = 9]) => DateTime(2026, 10, d, h);

Passport passport(List<Entry> entries, {List<Appointment> visits = const [], int window = 7, String name = 'Mia'}) =>
    Passport.of(entries: entries, appointments: visits, name: name, birth: day(1), now: testNow, window: window);

final logged = [
  entry(EntryType.other, day(5), title: 'Weight', value: '3,5', unit: 'kg'),
  entry(EntryType.other, day(12), title: 'Weight', value: '3.8', unit: 'kg'),
  entry(EntryType.other, day(11), title: 'Weight', value: '8', unit: 'lb'),
  entry(EntryType.other, day(6), title: 'Vaccine', value: 'BCG'),
  entry(EntryType.other, day(8), title: 'Medicine', value: 'Paracetamol'),
  entry(EntryType.other, day(9), title: 'Medicine', value: 'paracetamol '),
  entry(EntryType.diaper, day(5), diaper: DiaperKind.wet),
  entry(EntryType.breast, day(11), left: const Duration(minutes: 20)),
  entry(EntryType.bottle, day(12), ml: 140),
  entry(EntryType.diaper, day(12), diaper: DiaperKind.both),
  // Today is not finished, so it is left out of the averages.
  entry(EntryType.bottle, day(13), ml: 999),
];

void main() {
  test('groups readings by unit, merges medicines, averages finished days', () {
    final p = passport(logged);
    expect(p.days, 7);
    expect([for (final m in p.measurements) '${latestReading(m)} ${m.change?.toStringAsFixed(1)}'], ['3.8 kg 0.3', '8 lb null']);
    expect(p.medicines.single.name, 'paracetamol');
    expect(p.medicines.single.count, 2);
    final rows = {for (final a in p.averages) a.label: a.value};
    expect(rows['Formula'], '20 ml a day');
    expect(rows['Breastfeeding'], '2 m a day');
    expect(rows['Feeds'], '0.3 a day');
    expect(rows.containsKey('Pumped'), isFalse);
  });

  test('back-dated records, doses and unlogged kinds do not mislead', () {
    final p = passport([
      entry(EntryType.other, day(1), title: 'Vaccine', value: 'BCG'),
      entry(EntryType.other, day(12), title: 'Medicine', value: '2.5', unit: 'ml'),
      for (var i = 0; i < 8; i++) entry(EntryType.bottle, day(12, i), ml: 50),
    ]);
    expect(p.days, 1);
    expect([for (final a in p.averages) a.label], ['Feeds', 'Formula']);
    expect(p.averages.first.value, '8 a day');
    expect(p.medicines.single.name, '2.5 ml');
    expect(p.measurements, isEmpty);
    expect(passport([entry(EntryType.diaper, day(1), diaper: DiaperKind.wet)]).text, contains('(last 7 days)\nNone logged'));
  });

  test('timed pumping has no amount row, and averages are never 7.0 or 0.0', () {
    final p = passport([
      entry(EntryType.pump, day(6), length: const Duration(minutes: 15)),
      for (var i = 0; i < 209; i++) entry(EntryType.diaper, day(6 + i % 7, i % 24), diaper: DiaperKind.wet),
      entry(EntryType.bottle, day(6), ml: 60),
    ], window: 30);
    expect([for (final a in p.averages) a.label], ['Feeds', 'Formula', 'Diapers']);
    expect(p.averages.last.value, '29.9 a day');
    expect(passport([for (var i = 0; i < 49; i++) entry(EntryType.diaper, day(6 + i % 7, i % 24), diaper: DiaperKind.wet)]).averages.single.value, '7 a day');
    expect(passport([entry(EntryType.bottle, DateTime(2026, 9, 13), ml: 60)], window: 30).averages.first.value, '<0.1 a day');
  });

  test("a vitamin goes by its note, and a newborn is not \"born\" twice", () {
    final p = Passport.of(
      entries: [
        Entry(id: 'v', type: EntryType.routine, start: day(12), end: day(12), title: 'Vitamin or probiotic', notes: 'Vitamin D drops'),
        entry(EntryType.routine, day(11), title: 'Vitamin or probiotic'),
      ],
      appointments: const [],
      name: 'Mia',
      birth: testNow,
      now: testNow,
      window: 7,
    );
    expect([for (final m in p.medicines) m.name], ['Vitamin D drops', 'Vitamin or probiotic']);
    expect(p.born, 'Born 13 Oct 2026');
    expect(p.subtitle, 'Born 13 Oct 2026 · Updated 13 Oct 2026');
  });

  test('a tiny amount that was logged never averages to zero', () {
    final p = passport([
      entry(EntryType.breast, day(6), left: const Duration(minutes: 6)),
      entry(EntryType.bottle, day(6), ml: 3),
    ]);
    final rows = {for (final a in p.averages) a.label: a.value};
    expect(rows['Breastfeeding'], '<1 m a day');
    expect(rows['Formula'], '<1 ml a day');
  });

  test('a vaccine keeps the unit typed with it', () {
    final p = passport([entry(EntryType.other, day(6), title: 'Vaccine', value: 'Hepatitis B', unit: 'dose 2')]);
    expect(vaccineName(p.vaccines.single), 'Hepatitis B dose 2');
  });

  test('one a day is singular', () {
    final p = passport([entry(EntryType.breast, day(12), left: const Duration(minutes: 9)), entry(EntryType.bottle, day(12), ml: 60)]);
    expect([for (final a in p.averages.skip(1)) a.detail], ['1 session a day', '1 bottle a day']);
  });

  test('a longer window stops at the first day logged', () {
    expect(passport(logged, window: 30).days, 8);
    expect(passport([entry(EntryType.diaper, day(13), diaper: DiaperKind.wet)]).days, 0);
  });

  test('the text lists visits with notes and says when nothing is logged', () {
    final visits = [
      for (var i = 1; i <= 7; i++)
        Appointment(id: '$i', kind: AppointmentKind.checkup, title: 'Check $i', start: day(i), updatedAt: day(i), visitNotes: 'Fine\nAll good', withWhom: 'Dr P'),
      Appointment(id: 'later', kind: AppointmentKind.checkup, title: 'Later', start: day(20), updatedAt: day(1), visitNotes: 'x'),
    ];
    final p = passport([], visits: visits);
    expect(p.visits.map((v) => v.title), ['Check 7', 'Check 6', 'Check 5', 'Check 4', 'Check 3']);
    expect(p.text, contains('7 Oct 2026: Check 7 (Dr P)\n  Fine\n  All good'));
    expect(p.text, startsWith('Health passport: Mia\nBorn 1 Oct 2026 (12 days old) · Updated 13 Oct 2026'));
    expect(p.text, contains('VACCINATIONS\nNone logged'));
    expect(p.text, contains('DAILY AVERAGES: not enough logged yet'));
  });

  testWidgets('a date from another year says which', (tester) async {
    phoneSize(tester);
    final store = await newStore(signedIn: false);
    await store.upsert(entry(EntryType.other, DateTime(2025, 10, 8), title: 'Medicine', value: 'Iron'));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: PassportScreen(store: store)));
    await tester.pumpAndSettle();
    expect(find.text('Last 8 Oct 2025'), findsOneWidget);
  });

  testWidgets('a PDF is made even with long notes and letters the font lacks', (tester) async {
    await tester.runAsync(() async {
      final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/Nunito-Regular.ttf'));
      final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Nunito-Bold.ttf'));
      final visit = Appointment(id: 'a', kind: AppointmentKind.doctor, title: 'Visit', start: day(2), updatedAt: day(2), visitNotes: List.filled(3000, 'note').join(' '));
      final pdf = await passportPdf(passport(logged, visits: [visit], name: 'मिया 👶'), regular: regular, bold: bold);
      expect(latin1.decode(pdf.sublist(0, 5)), '%PDF-');
    });
  });

  testWidgets('Profile opens the passport; Share sends a PDF and Copy the text', (tester) async {
    phoneSize(tester);
    final store = await newStore(signedIn: false);
    await store.upsert(entry(EntryType.other, day(12), title: 'Vaccine', value: 'BCG'));
    await tester.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: Scaffold(body: ProfileScreen(store: store))));
    await tester.scrollUntilVisible(find.text('Health passport'), 200);
    await tester.tap(find.text('Health passport'));
    await tester.pumpAndSettle();
    expect(find.text('BCG'), findsOneWidget);
    expect(find.text('No medicines logged yet.'), findsOneWidget);

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    await tester.tap(find.text('Copy'));
    await tester.pumpAndSettle();
    expect(copied, contains('12 Oct 2026: BCG'));

    var tried = false;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: PassportScreen(store: store, sharePdf: (pdf, name) async {
        tried = true;
        throw Exception('no share sheet');
      }),
    ));
    copied = null;
    await tester.runAsync(() async {
      await tester.tap(find.text('Share'));
      // The message follows the copy, so wait for it rather than for the text.
      for (var i = 0; i < 100 && find.byType(SnackBar).evaluate().isEmpty; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    // The PDF was made and reached the share step before falling back.
    expect(tried, isTrue);
    expect(copied, contains('12 Oct 2026: BCG'));
    expect(find.text('The PDF could not be shared. The text was copied instead.'), findsOneWidget);

    String? shared;
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: PassportScreen(store: store, sharePdf: (pdf, name) async => shared = '$name ${latin1.decode(pdf.sublist(0, 5))}'),
    ));
    await tester.runAsync(() async {
      await tester.tap(find.text('Share'));
      // The fonts began loading under the test's clock, so it has to tick too.
      for (var i = 0; i < 100 && shared == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    });
    await tester.pumpAndSettle();
    expect(shared, 'health-passport-2026-10-13.pdf %PDF-');
  });
}
