import 'package:intl/intl.dart';

import 'appointment.dart';
import 'entry.dart';
import 'trends.dart';
import 'trends.dart' as trends show measurements;

/// A medicine or vitamin, however often it was logged.
class MedicineUse {
  const MedicineUse(this.name, this.count, this.first, this.last);

  final String name;
  final int count;
  final DateTime first;
  final DateTime last;
}

class Average {
  const Average(this.type, this.label, this.value, [this.detail = '']);

  /// Null for feeds of every kind together.
  final EntryType? type;
  final String label;
  final String value;
  final String detail;
}

String _day(DateTime d) => DateFormat('d MMM yyyy').format(d);

/// "6", "6.5", and "<0.1" rather than "0" for something that was logged.
String _per(int total, int days) {
  final v = (total / days).toStringAsFixed(1);
  if (v == '0.0') return total == 0 ? '0' : '<0.1';
  return v.endsWith('.0') ? v.substring(0, v.length - 2) : v;
}

/// "1 session a day", "0.5 sessions a day".
String _times(int total, int days, String noun) {
  final n = _per(total, days);
  return '$n $noun${n == '1' ? '' : 's'} a day';
}

/// What the Health passport shows, worked out from what is already logged.
class Passport {
  Passport._({
    required this.name,
    required this.birth,
    required this.now,
    required this.days,
    required this.measurements,
    required this.vaccines,
    required this.medicines,
    required this.averages,
    required this.visits,
  });

  final String name;
  final DateTime? birth;
  final DateTime now;

  /// Finished days the averages are taken over: the chosen number or fewer.
  final int days;
  final List<Measurement> measurements;
  final List<Entry> vaccines;
  final List<MedicineUse> medicines;
  final List<Average> averages;
  final List<Appointment> visits;

  factory Passport.of({
    required Iterable<Entry> entries,
    required Iterable<Appointment> appointments,
    required String name,
    required DateTime? birth,
    required DateTime now,
    required int window,
  }) {
    final newest = entries.toList()..sort((a, b) => b.start.compareTo(a.start));

    // One series per title and unit, so kg is never compared with lb. A dose is
    // not a measurement of the baby, even when it is a number.
    final measured = newest.where((e) => e.title != 'Medicine' && e.title != 'Vaccine');
    final readings = [
      for (final unit in {for (final e in measured) e.unit}) ...trends.measurements(measured.where((e) => e.unit == unit)),
    ]..sort((a, b) {
        final byRank = measurementRank(a.title).compareTo(measurementRank(b.title));
        return byRank != 0 ? byRank : b.latest.at.compareTo(a.latest.at);
      });

    final uses = <String, List<Entry>>{};
    final names = <String, String>{};
    for (final e in newest) {
      final String fallback;
      final String given;
      if (e.type == EntryType.other && e.title == 'Medicine') {
        (fallback, given) = ('Medicine', '${e.value} ${e.unit}'.trim());
      } else if (e.type == EntryType.routine && e.title == 'Vitamin or probiotic') {
        (fallback, given) = ('Vitamin or probiotic', e.notes.trim());
      } else {
        continue;
      }
      final medicine = given.isEmpty ? fallback : given;
      names.putIfAbsent(medicine.toLowerCase(), () => medicine);
      uses.putIfAbsent(medicine.toLowerCase(), () => []).add(e);
    }

    // Finished days only, and none from before the daily log began: a vaccine or
    // weight dated back to birth must not thin out the averages.
    final daily = newest.where((e) => e.isFeed || e.type == EntryType.pump || e.type == EntryType.diaper);
    final today = dateOnly(now);
    var from = DateTime(today.year, today.month, today.day - window);
    final first = daily.isEmpty ? today : dateOnly(daily.last.start);
    if (first.isAfter(from)) from = first;
    // Counted in UTC, where every day has 24 hours.
    final days = DateTime.utc(today.year, today.month, today.day)
        .difference(DateTime.utc(from.year, from.month, from.day))
        .inDays
        .clamp(0, window);

    return Passport._(
      name: name,
      birth: birth,
      now: now,
      days: days,
      measurements: readings,
      vaccines: [
        for (final e in newest)
          if (e.type == EntryType.other && e.title == 'Vaccine') e,
      ],
      medicines: [
        for (final MapEntry(key: key, value: list) in uses.entries)
          MedicineUse(names[key]!, list.length, list.last.start, list.first.start),
      ],
      averages: days == 0 ? const [] : _averages(entriesBetween(newest, from, today), days),
      visits: (appointments.where((a) => a.start.isBefore(now) && a.visitNotes.trim().isNotEmpty).toList()
            ..sort((a, b) => b.start.compareTo(a.start)))
          .take(5)
          .toList(),
    );
  }

  static List<Average> _averages(List<Entry> list, int days) {
    final totals = Totals.of(list);
    List<Entry> of(EntryType t) => list.where((e) => e.type == t).toList();
    final breast = of(EntryType.breast);
    final formula = of(EntryType.bottle);
    final milk = of(EntryType.breastMilk);
    final diapers = of(EntryType.diaper);
    // "<1" rather than "0" for something that was logged, as with the counts.
    String ml(int total) {
      final v = (total / days).round();
      return '${v == 0 && total > 0 ? '<1' : v} ml a day';
    }

    String time(Duration total) {
      final v = Duration(microseconds: total.inMicroseconds ~/ days);
      return '${v.inMinutes == 0 && total > Duration.zero ? '<1 m' : formatDuration(v)} a day';
    }
    final feeds = list.where((e) => e.isFeed).length;
    // Only what was logged: "0 diapers" would read as a warning sign.
    return [
      if (feeds > 0) Average(null, 'Feeds', '${_per(feeds, days)} a day'),
      if (breast.isNotEmpty)
        Average(EntryType.breast, 'Breastfeeding', time(totals.breast), _times(breast.length, days, 'session')),
      if (formula.isNotEmpty)
        Average(EntryType.bottle, 'Formula', ml(totals.formulaMl), _times(formula.length, days, 'bottle')),
      if (milk.isNotEmpty)
        Average(EntryType.breastMilk, 'Breast milk by bottle', ml(totals.breastMilkMl), _times(milk.length, days, 'bottle')),
      if (totals.pumpedMl > 0) Average(EntryType.pump, 'Pumped', ml(totals.pumpedMl)),
      if (diapers.isNotEmpty)
        Average(EntryType.diaper, 'Diapers', '${_per(diapers.length, days)} a day',
            '${_per(diapers.where((e) => e.wet).length, days)} wet, ${_per(diapers.where((e) => e.dirty).length, days)} dirty'),
    ];
  }

  String get title => 'Health passport: $name';

  /// Empty without a date of birth, and on the day itself, which would read "Born … Born today".
  String get _age {
    final b = birth;
    final age = b == null ? '' : ageLabel(b, now);
    return age == 'Born today' ? '' : age;
  }

  /// "Born 3 Oct 2026 · 10 days old", or null without a date of birth.
  String? get born {
    final b = birth;
    if (b == null) return null;
    return ['Born ${_day(b)}', if (_age.isNotEmpty) _age].join(' · ');
  }

  /// The passport in words, for copying and for the PDF.
  List<(String, List<String>)> get sections {
    List<String> orNone(Iterable<String> lines) => lines.isEmpty ? ['None logged'] : lines.toList();
    return [
      (
        'LATEST MEASUREMENTS',
        orNone([
          for (final m in measurements)
            '${m.title}: ${latestReading(m)} (${_day(m.latest.at)})'
                '${m.previous == null ? '' : ', ${formatChange(m.change!, m.unit)} since ${_day(m.previous!.at)}'}',
        ]),
      ),
      ('VACCINATIONS', orNone([for (final e in vaccines) '${_day(e.start)}: ${vaccineName(e)}'])),
      (
        'MEDICINES AND VITAMINS',
        orNone([
          for (final m in medicines)
            '${m.name}: ${m.count == 1 ? 'once' : '${m.count} times'}, last ${_day(m.last)}'
                '${m.count == 1 ? '' : ' (since ${_day(m.first)})'}',
        ]),
      ),
      if (visits.isNotEmpty)
        (
          'RECENT VISITS',
          [
            for (final a in visits) ...[
              '${_day(a.start)}: ${a.title}${_who(a)}',
              for (final line in a.visitNotes.trim().split('\n')) '  $line',
            ],
          ],
        ),
      (
        days == 0 ? 'DAILY AVERAGES: not enough logged yet' : 'DAILY AVERAGES (last ${days == 1 ? 'day' : '$days days'})',
        days == 0 ? const [] : orNone([for (final a in averages) '${a.label}: ${a.value}${a.detail.isEmpty ? '' : ' (${a.detail})'}']),
      ),
    ];
  }

  String get subtitle {
    final b = birth;
    return [
      if (b != null) 'Born ${_day(b)}${_age.isEmpty ? '' : ' ($_age)'}',
      'Updated ${_day(now)}',
    ].join(' · ');
  }

  static const footer = 'Logged by parents in Oh baby baby!. Not a medical record.';

  String get text => [
        title,
        subtitle,
        for (final (heading, lines) in sections) ...['', heading, ...lines],
        '',
        footer,
      ].join('\n');
}

String vaccineName(Entry e) {
  final given = '${e.value} ${e.unit}'.trim();
  return given.isEmpty ? 'Vaccine' : given;
}

/// The latest reading with its unit, "4.9 kg".
String latestReading(Measurement m) {
  final v = m.latest.value;
  final number = v == v.roundToDouble() ? '${v.round()}' : '$v';
  return [number, if (m.unit.isNotEmpty) m.unit].join(' ');
}

/// " (Dr Patel, Riverside clinic)".
String _who(Appointment a) {
  final parts = [a.withWhom, a.place].where((s) => s.isNotEmpty).join(', ');
  return parts.isEmpty ? '' : ' ($parts)';
}
