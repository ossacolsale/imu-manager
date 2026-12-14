import 'package:flutter/material.dart';

import '../imu/presentation.dart';
import '../native/engine.dart';

String valuationLabel(String kind) => switch (kind) {
  'terreno' => 'Reddito dominicale in euro',
  'area' => 'Valore venale in euro',
  _ => 'Rendita catastale in euro',
};

List<Widget> cadastralFields(String kind, Json fields) => [
  if (kind == 'terreno') ...[
    input(
      'Qualità colturale',
      value: fields['quality'] as String?,
      set: (v) => fields['quality'] = v.trim().toUpperCase(),
      help: 'Ad esempio AGRUMETO.',
    ),
    input(
      'Classe',
      value: fields['class'] as String?,
      set: (v) => fields['class'] = v.trim(),
    ),
    input(
      'Reddito agrario in euro',
      number: true,
      value: fields['agrarian_cents'] is int
          ? amountText(fields['agrarian_cents'] as int)
          : fields['agrarian_text'] as String?,
      set: (v) => fields['agrarian_text'] = v.trim(),
      help:
          'Dato facoltativo di visura. L’IMU dei terreni usa il reddito dominicale.',
    ),
    input(
      'Superficie in metri quadrati',
      number: true,
      value: fields['surface_m2']?.toString(),
      set: (v) => fields['surface_text'] = v.trim(),
    ),
  ],
  for (final (key, label) in [
    ('sheet', 'Foglio'),
    ('parcel', 'Particella'),
    ('unit', 'Subalterno, se presente'),
  ])
    input(
      label,
      value: fields[key] as String?,
      set: (v) => fields[key] = v.trim(),
    ),
];

void validateCadastralExtras(Json fields) {
  for (final (text, key, scale) in [
    ('agrarian_text', 'agrarian_cents', 2),
    ('surface_text', 'surface_m2', 0),
  ]) {
    if (fields[text] case final String raw) {
      final number = raw.isEmpty ? null : decimal(raw, precision: scale);
      if (raw.isNotEmpty && number == null) {
        throw StateError('Controlla reddito agrario e superficie.');
      }
      fields[key] = number;
    }
  }
}
