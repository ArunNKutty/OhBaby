import 'entry.dart';

DateTime dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

bool isSameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// "3 days old", "5 weeks old", "1 month old", "2 years old".
String ageLabel(DateTime birth, DateTime now) {
  // Counted in UTC, where every day has 24 hours.
  final days = DateTime.utc(now.year, now.month, now.day).difference(DateTime.utc(birth.year, birth.month, birth.day)).inDays;
  if (days < 0) return '';
  if (days == 0) return 'Born today';
  String n(int v, String unit) => '$v $unit${v == 1 ? '' : 's'} old';
  if (days < 14) return n(days, 'day');
  var months = (now.year - birth.year) * 12 + now.month - birth.month;
  if (now.day < birth.day) months--;
  if (months < 2) return n(days ~/ 7, 'week');
  if (months < 24) return n(months, 'month');
  return n(months ~/ 12, 'year');
}

DateTime addDays(DateTime d, int n) => DateTime(d.year, d.month, d.day + n);

/// How many days Trends looks at, and compares with the same number before.
const trendDays = 7;

/// Entries that started on [day], earliest first.
List<Entry> entriesOnDay(Iterable<Entry> all, DateTime day) =>
    all.where((e) => isSameDay(e.start, day)).toList()..sort((a, b) => a.start.compareTo(b.start));

List<Entry> entriesBetween(Iterable<Entry> all, DateTime from, DateTime to) =>
    all.where((e) => !e.start.isBefore(from) && e.start.isBefore(to)).toList();

/// What Quick add can log. Equally used buttons keep this order.
enum QuickKind { breast, pump, bottle, wet, dirty, routine, measurement, medicine, dry, other }

/// One Quick add button: a [kind], and the routine, measurement, medicine,
/// vaccine or other thing it names. Without a name it opens the whole form.
class QuickAction {
  const QuickAction(this.kind, [this.name = '', this.last]);

  final QuickKind kind;
  final String name;

  /// The newest entry it counted.
  final Entry? last;

  /// What closing the button remembers. Encoded, as ids are kept comma separated.
  String get id => name.isEmpty ? kind.name : '${kind.name}:${Uri.encodeComponent(name.toLowerCase())}';

  /// The buttons that logging [e] is a use of.
  static List<QuickAction> of(Entry e) {
    List<QuickAction> named(QuickKind kind, String name) => [if (name.isNotEmpty) QuickAction(kind, name, e)];
    return switch (e.type) {
      EntryType.breast => [QuickAction(QuickKind.breast, '', e)],
      EntryType.pump => [QuickAction(QuickKind.pump, '', e)],
      EntryType.bottle || EntryType.breastMilk => [QuickAction(QuickKind.bottle, '', e)],
      EntryType.diaper => [
          if (e.wet) QuickAction(QuickKind.wet, '', e),
          if (e.dirty) QuickAction(QuickKind.dirty, '', e),
          if (e.diaper == DiaperKind.dry) QuickAction(QuickKind.dry, '', e),
        ],
      EntryType.routine => named(QuickKind.routine, e.title),
      EntryType.other => switch (OtherKind.of(e.title)) {
          OtherKind.measurement => named(QuickKind.measurement, e.title),
          // The name is in the value, and the dose in the unit. An entry from
          // before doses had a field of their own has its name across both.
          OtherKind.medicine => named(
              QuickKind.medicine, RegExp(r'^[0-9.,]+ \S+$').hasMatch(e.unit) ? e.value : '${e.value} ${e.unit}'.trim()),
          OtherKind.other => named(QuickKind.other, e.title),
        },
    };
  }
}

/// Everything ever logged, then the usual buttons that are not among them. Most
/// often used comes first, counted over the 24 hours up to the latest entry, so a
/// quiet day leaves the row as it was. What was not used then follows, latest first.
List<QuickAction> quickAddOrder(Iterable<Entry> all, DateTime now) {
  final logged = all.where((e) => !e.start.isAfter(now)).toList();
  final latest = logged.fold<DateTime?>(null, (d, e) => d == null || e.start.isAfter(d) ? e.start : d);
  final since = latest?.subtract(const Duration(hours: 24));
  final uses = <String, int>{};
  final used = <String, QuickAction>{};
  for (final e in logged) {
    final recent = !e.start.isBefore(since!);
    for (final a in QuickAction.of(e)) {
      if (recent) uses[a.id] = (uses[a.id] ?? 0) + 1;
      final had = used[a.id];
      if (had == null || e.start.isAfter(had.last!.start)) used[a.id] = a;
    }
  }
  return [
    ...used.values.toList()
      ..sort((a, b) {
        final byUse = (uses[b.id] ?? 0).compareTo(uses[a.id] ?? 0);
        if (byUse != 0) return byUse;
        if (!uses.containsKey(a.id)) {
          final byTime = b.last!.start.compareTo(a.last!.start);
          if (byTime != 0) return byTime;
        }
        return a.kind != b.kind ? a.kind.index.compareTo(b.kind.index) : a.id.compareTo(b.id);
      }),
    // The usual buttons fill the row: every kind that does not need a name.
    for (final kind in QuickKind.values)
      if (kind != QuickKind.dry && kind != QuickKind.other && !used.containsKey(kind.name)) QuickAction(kind),
  ];
}

/// What one day (or several) adds up to.
class Totals {
  const Totals({
    this.breast = Duration.zero,
    this.formulaMl = 0,
    this.breastMilkMl = 0,
    this.pumpedMl = 0,
    this.diapers = 0,
  });

  final Duration breast;
  final int formulaMl;
  final int breastMilkMl;
  final int pumpedMl;
  final int diapers;

  int get bottleMl => formulaMl + breastMilkMl;

  factory Totals.of(Iterable<Entry> entries) {
    var breast = Duration.zero;
    var formula = 0, milk = 0, pumped = 0, diapers = 0;
    for (final e in entries) {
      switch (e.type) {
        case EntryType.breast:
          breast += e.breastDuration;
        case EntryType.bottle:
          formula += e.amountMl;
        case EntryType.breastMilk:
          milk += e.amountMl;
        case EntryType.pump:
          pumped += e.amountMl;
        case EntryType.diaper:
          diapers++;
        case EntryType.routine || EntryType.other:
          break;
      }
    }
    return Totals(breast: breast, formulaMl: formula, breastMilkMl: milk, pumpedMl: pumped, diapers: diapers);
  }
}

/// The finished days among the [trendDays] from [start], leaving out those before
/// [first], when nothing was logged yet.
List<DateTime> countedDays(DateTime start, DateTime? first, DateTime now) => [
      if (first != null)
        for (var i = 0; i < trendDays; i++)
          if (addDays(start, i) case final day when !day.isBefore(first) && day.isBefore(dateOnly(now))) day,
    ];

/// "Up 3% on the 7 days before", "Same as the 7 days before".
String changeLabel(double current, double previous) {
  if (previous <= 0) return current > 0 ? 'New, none in the 7 days before' : 'Same as the 7 days before';
  final pct = ((current - previous) / previous * 100).round();
  if (pct == 0) return 'Same as the 7 days before';
  return '${pct > 0 ? 'Up' : 'Down'} ${pct.abs()}% on the 7 days before';
}

/// One small card on Trends.
class TrendCard {
  const TrendCard({required this.type, required this.title, required this.value, required this.change, required this.behind, required this.days});

  final EntryType type;
  final String title;

  /// "360 ml a day", "3 times", or "–" before a day is over.
  final String value;

  /// Against the 7 days before.
  final String change;

  /// What [days] add up to: "the average of 360 ml a day".
  final String behind;

  /// Each counted day with its value, newest first.
  final List<(DateTime, String)> days;

  /// What a closed card is remembered by. A routine may be named "Diapers" too.
  String get id => '${type.name}:$title';
}

/// The cards for the 7 days from [start]: feeds, pumping and diapers always, then
/// the routines done in those days or the 7 before, most frequent first.
List<TrendCard> trendCards(Iterable<Entry> all, DateTime start, DateTime now) {
  // A vaccine or weight dated back to birth must not thin out the averages.
  DateTime? first;
  for (final e in all) {
    if (e.type != EntryType.other && (first == null || e.start.isBefore(first))) first = e.start;
  }
  if (first != null) first = dateOnly(first);
  final days = countedDays(start, first, now);
  final before = countedDays(addDays(start, -trendDays), first, now);
  final recent = entriesBetween(all, addDays(start, -trendDays), addDays(start, trendDays));
  final byDay = {for (final d in [...before, ...days]) d: entriesOnDay(recent, d)};

  TrendCard card(EntryType type, String title, double Function(List<Entry>) of, String Function(double) format, {bool perDay = true}) {
    double sum(List<DateTime> list) => list.fold(0, (total, d) => total + of(byDay[d]!));
    // Always compared per day: the last 7 days have only 6 finished ones.
    final average = days.isEmpty ? 0.0 : sum(days) / days.length;
    final value = perDay ? '${format(average)} a day' : format(sum(days));
    return TrendCard(
      type: type,
      title: title,
      value: days.isEmpty ? '–' : value,
      change: days.isEmpty
          ? 'No full day logged yet'
          : before.isEmpty
              ? 'Nothing logged in the 7 days before'
              : changeLabel(average, sum(before) / before.length),
      behind: perDay ? 'the average of $value' : '$value in ${days.length} ${days.length == 1 ? 'day' : 'days'}',
      days: [for (final d in days.reversed) (d, format(of(byDay[d]!)))],
    );
  }

  // "<1" rather than "0" for something that was logged.
  String whole(double v) => v > 0 && v.round() == 0 ? '<1' : '${v.round()}';
  String ml(double v) => '${whole(v)} ml';
  String minutes(double v) => v.round() == 0 ? '${whole(v)} m' : formatDuration(Duration(minutes: v.round()));
  String count(double v) => v.toStringAsFixed(1).replaceFirst('.0', '');
  String times(double v) => '${v.round()} ${v.round() == 1 ? 'time' : 'times'}';

  final uses = <String, int>{};
  for (final e in byDay.values.expand((list) => list)) {
    if (e.type == EntryType.routine) uses[e.heading] = (uses[e.heading] ?? 0) + 1;
  }
  // Mostly logged with a length in each of the two weeks it was done, or the
  // week without lengths would read as 0 m.
  bool timed(String title) => [days, before].every((week) {
        final done = [for (final d in week) ...byDay[d]!.where((e) => e.type == EntryType.routine && e.heading == title)];
        return done.isEmpty || done.where((e) => e.routineDuration > Duration.zero).length * 2 > done.length;
      });
  final routines = uses.keys.toList()
    ..sort((a, b) {
      final byUse = uses[b]!.compareTo(uses[a]!);
      return byUse != 0 ? byUse : a.compareTo(b);
    });
  return [
    card(EntryType.breast, 'Breastfeeding', (l) => Totals.of(l).breast.inSeconds / 60, minutes),
    card(EntryType.bottle, 'Formula', (l) => Totals.of(l).formulaMl.toDouble(), ml),
    card(EntryType.breastMilk, 'Breast milk by bottle', (l) => Totals.of(l).breastMilkMl.toDouble(), ml),
    card(EntryType.pump, 'Pumped', (l) => Totals.of(l).pumpedMl.toDouble(), ml),
    card(EntryType.diaper, 'Diapers', (l) => Totals.of(l).diapers.toDouble(), count),
    for (final title in routines)
      if (timed(title))
        card(
          EntryType.routine,
          title,
          (l) => l.where((e) => e.heading == title).fold(0, (total, e) => total + e.routineDuration.inSeconds / 60),
          minutes,
        )
      else
        card(
          EntryType.routine,
          title,
          (l) => l.where((e) => e.type == EntryType.routine && e.heading == title).length.toDouble(),
          times,
          perDay: false,
        ),
  ];
}

class Reading {
  const Reading(this.at, this.value);

  final DateTime at;
  final double value;
}

/// The numbers logged for one title and unit, such as weight in kg.
class Measurement {
  const Measurement({required this.title, required this.unit, required this.readings});

  final String title;
  final String unit;

  /// Every reading, oldest first.
  final List<Reading> readings;

  Reading get latest => readings.last;

  /// The reading before the latest, which the change is measured from.
  Reading? get previous => readings.length < 2 ? null : readings[readings.length - 2];

  double? get change => previous == null ? null : latest.value - previous!.value;
}

const measurementOrder = ['Weight', 'Height', 'Head size', 'Temperature'];

/// The categories shown for entries stored as [EntryType.other]. They follow
/// from the title, so entries logged before the categories existed, or by an
/// older version of the app, are sorted too.
enum OtherKind {
  medicine,
  measurement,
  other;

  static OtherKind of(String title) => switch (title) {
        'Medicine' || 'Vaccine' => medicine,
        _ when measurementOrder.contains(title) => measurement,
        _ => other,
      };
}

/// Where a reading sorts: the usual growth readings come first, in this order.
int measurementRank(String title) {
  final i = measurementOrder.indexOf(title);
  return i < 0 ? measurementOrder.length : i;
}

/// Numbers logged as a measurement or under Other, one series per title and
/// unit so kg is never compared with lb. A dose is not a measurement. The usual
/// growth readings come first, then the latest.
List<Measurement> measurements(Iterable<Entry> all) {
  final series = <(String, String), List<Entry>>{};
  for (final e in all) {
    if (e.type != EntryType.other || e.numericValue == null || e.title.isEmpty) continue;
    if (OtherKind.of(e.title) == OtherKind.medicine) continue;
    series.putIfAbsent((e.title, e.unit), () => []).add(e);
  }
  final out = [
    for (final MapEntry(key: (title, unit), value: list) in series.entries)
      Measurement(
        title: title,
        unit: unit,
        readings: [for (final e in list..sort((a, b) => a.start.compareTo(b.start))) Reading(e.start, e.numericValue!)],
      ),
  ];
  return out
    ..sort((a, b) {
      final byRank = measurementRank(a.title).compareTo(measurementRank(b.title));
      return byRank != 0 ? byRank : b.latest.at.compareTo(a.latest.at);
    });
}

class DayRow {
  DayRow(this.day, this.entries) : totals = Totals.of(entries);

  final DateTime day;

  /// What was logged that day, earliest first.
  final List<Entry> entries;
  final Totals totals;
}

/// One row per day of the 7 from [start], newest first.
List<DayRow> dayRows(Iterable<Entry> all, DateTime start) => [
      for (var i = trendDays - 1; i >= 0; i--) DayRow(addDays(start, i), entriesOnDay(all, addDays(start, i))),
    ];

/// "1h 6m", "59m", "0m" for tight rows.
String formatCompact(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  if (h == 0) return '${m}m';
  return m == 0 ? '${h}h' : '${h}h ${m}m';
}

/// "05:07" for a running timer, "1:05:07" from an hour.
String formatClock(Duration d) {
  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return [if (d.inHours > 0) '${d.inHours}', m, s].join(':');
}

/// "+0.2 kg", "−0.3 °C", "+1.5 cm".
String formatChange(double change, String unit) {
  final rounded = (change * 100).round() / 100;
  final abs = rounded.abs();
  final text = abs == abs.roundToDouble() ? abs.toStringAsFixed(0) : abs.toString();
  final sign = rounded < 0 ? '−' : '+';
  return unit.isEmpty ? '$sign$text' : '$sign$text $unit';
}
