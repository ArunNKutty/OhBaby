import 'package:flutter/material.dart';

enum AppointmentKind {
  checkup('Check-up', Icons.child_care_rounded),
  vaccination('Vaccination', Icons.vaccines_rounded),
  doctor('Doctor visit', Icons.medical_services_rounded),
  specialist('Specialist', Icons.medical_information_rounded),
  hearing('Hearing or eye test', Icons.hearing_rounded),
  other('Other', Icons.event_rounded);

  const AppointmentKind(this.label, this.icon);

  /// Also the title of an appointment saved without one.
  final String label;
  final IconData icon;
}

/// A visit planned for the baby, with notes to fill in afterwards.
class Appointment {
  const Appointment({
    required this.id,
    required this.kind,
    required this.title,
    required this.start,
    required this.updatedAt,
    this.withWhom = '',
    this.place = '',
    this.notes = '',
    this.visitNotes = '',
  });

  final String id;
  final AppointmentKind kind;
  final String title;

  /// In this device's time zone.
  final DateTime start;
  final String withWhom;
  final String place;

  /// What to ask or bring.
  final String notes;

  /// What was said, filled in afterwards.
  final String visitNotes;

  /// When it was last changed. The server keeps the change that reaches it
  /// last, field by field, whatever this time says.
  final DateTime updatedAt;

  bool isOver(DateTime now) => visitIsOver(start, now);

  /// The form used both on the server and on this device.
  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'title': title,
        'start_utc': start.toUtc().toIso8601String(),
        'with': withWhom,
        'place': place,
        'notes': notes,
        'visit_notes': visitNotes,
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  /// The fields an edit changed, by their JSON names, so the server keeps what
  /// another phone changed in the others.
  Set<String> changedFields(Appointment before) {
    final a = before.toJson(), b = toJson();
    return {
      for (final key in const ['kind', 'title', 'start_utc', 'with', 'place', 'notes', 'visit_notes'])
        if (a[key] != b[key]) key,
    };
  }

  factory Appointment.fromJson(Map<String, dynamic> json) => Appointment(
        id: json['id'] as String,
        kind: AppointmentKind.values.asNameMap()[json['kind']] ?? AppointmentKind.other,
        title: json['title'] as String,
        start: DateTime.parse(json['start_utc'] as String).toLocal(),
        withWhom: json['with'] as String? ?? '',
        place: json['place'] as String? ?? '',
        notes: json['notes'] as String? ?? '',
        visitNotes: json['visit_notes'] as String? ?? '',
        updatedAt: DateTime.parse(json['updated_at'] as String),
      );
}

/// Over an hour after it starts, so a visit stays "next" while you are there.
bool visitIsOver(DateTime start, DateTime now) => start.add(const Duration(hours: 1)).isBefore(now);

/// "today", "in 3 days", "2 days ago": calendar days, whatever the hour.
String relativeDay(DateTime day, DateTime now) {
  // Counted in UTC, where every day has 24 hours.
  final days = DateTime.utc(day.year, day.month, day.day).difference(DateTime.utc(now.year, now.month, now.day)).inDays;
  return switch (days) {
    0 => 'today',
    1 => 'tomorrow',
    -1 => 'yesterday',
    > 1 => 'in $days days',
    _ => '${-days} days ago',
  };
}
