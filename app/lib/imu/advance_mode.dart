import 'package:flutter/material.dart';

import '../native/engine.dart';

const advanceModes = {
  'regular': 'Acconto versato regolarmente per l’importo dovuto',
  'actual': 'Usa gli importi effettivamente versati',
  'irregular': 'Acconto omesso, insufficiente o tardivo',
};

String recommendedAdvanceMode(
  Iterable<Json> payments,
  String advanceDeadline,
  String asOf,
) =>
    payments.any(
      (row) =>
          (row['date'] as String).compareTo(asOf) <= 0 &&
          (row['phase'] == 'acconto' ||
              (row['phase'] == 'annual' &&
                  (row['date'] as String).compareTo(advanceDeadline) <= 0)),
    )
    ? 'actual'
    : 'regular';

class AdvanceModeInput extends StatelessWidget {
  const AdvanceModeInput({
    super.key,
    required this.value,
    required this.changed,
  });
  final String value;
  final ValueChanged<String>? changed;

  @override
  Widget build(BuildContext context) => DropdownButtonFormField<String>(
    key: ValueKey(value),
    initialValue: value,
    isExpanded: true,
    decoration: const InputDecoration(labelText: 'Come hai versato l’acconto?'),
    items: [
      for (final entry in advanceModes.entries)
        DropdownMenuItem(
          value: entry.key,
          child: Text(entry.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: changed == null ? null : (value) => changed!(value!),
  );
}
