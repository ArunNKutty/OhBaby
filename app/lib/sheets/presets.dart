import 'package:flutter/material.dart';

import '../models/trends.dart';

class Preset {
  const Preset(this.title, this.icon, {this.units = const []});

  final String title;
  final IconData icon;

  /// The units a measurement can be logged in, the usual one first.
  final List<String> units;
}

const somethingElse = 'Something else';

const sleep = 'Sleep';

const routinePresets = [
  Preset(sleep, Icons.bedtime_rounded),
  Preset('Bath', Icons.bathtub_rounded),
  Preset('Nail trim', Icons.content_cut_rounded),
  Preset('Play time', Icons.toys_rounded),
  Preset('Story time', Icons.menu_book_rounded),
  Preset('Tummy time', Icons.child_care_rounded),
  Preset('Vitamin or probiotic', Icons.medication_rounded),
  Preset('Walk or outdoor time', Icons.park_rounded),
];

const medicinePresets = [
  Preset('Medicine', Icons.medication_liquid_rounded),
  Preset('Vaccine', Icons.vaccines_rounded),
];

const measurementPresets = [
  Preset('Weight', Icons.monitor_weight_rounded, units: ['kg', 'g', 'lb']),
  Preset('Height', Icons.height_rounded, units: ['cm', 'in']),
  Preset('Head size', Icons.face_rounded, units: ['cm', 'in']),
  Preset('Temperature', Icons.thermostat_rounded, units: ['°C', '°F']),
];

const otherPresets = [Preset('Baby first', Icons.star_rounded)];

const doseUnits = ['ml', 'mg', 'drops', 'tablet', 'sachet'];

const medicineNames = [
  'Paracetamol',
  'Ibuprofen',
  'Vitamin D drops',
  'Iron drops',
  'Simethicone drops',
  'Gripe water',
  'Oral rehydration salts',
  'Saline nose drops',
  'Amoxicillin',
  'Antihistamine',
  'Nappy rash cream',
  'Teething gel',
  'Eye drops',
  'Ear drops',
];

const vaccineNames = [
  'BCG',
  'Hepatitis B',
  '6-in-1',
  'Rotavirus',
  'Pneumococcal',
  'MenB',
  'MMR',
  'Hib/MenC',
  'Polio',
  'Chickenpox',
  'Flu',
];

/// The icon for a routine or measurement title, falling back to [fallback].
IconData presetIcon(String title, IconData fallback) {
  for (final p in [...routinePresets, ...medicinePresets, ...measurementPresets, ...otherPresets]) {
    if (p.title == title) return p.icon;
  }
  return fallback;
}

/// The icon for a category of Other. Null leaves the type's own.
IconData? kindIcon(OtherKind kind) => switch (kind) {
      OtherKind.medicine => medicinePresets.first.icon,
      OtherKind.measurement => measurementPresets.first.icon,
      OtherKind.other => null,
    };
