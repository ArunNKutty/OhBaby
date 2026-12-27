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
  Preset(sleep, Icons.bedtime_outlined),
  Preset('Bath', Icons.bathtub_outlined),
  Preset('Nail trim', Icons.content_cut),
  Preset('Play time', Icons.toys_outlined),
  Preset('Story time', Icons.menu_book_outlined),
  Preset('Tummy time', Icons.child_care),
  Preset('Vitamin or probiotic', Icons.medication_outlined),
  Preset('Walk or outdoor time', Icons.park_outlined),
];

const medicinePresets = [
  Preset('Medicine', Icons.medication_liquid_outlined),
  Preset('Vaccine', Icons.vaccines_outlined),
];

const measurementPresets = [
  Preset('Weight', Icons.monitor_weight_outlined, units: ['kg', 'g', 'lb']),
  Preset('Height', Icons.height, units: ['cm', 'in']),
  Preset('Head size', Icons.face_outlined, units: ['cm', 'in']),
  Preset('Temperature', Icons.thermostat, units: ['°C', '°F']),
];

const otherPresets = [Preset('Baby first', Icons.star_outline)];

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
