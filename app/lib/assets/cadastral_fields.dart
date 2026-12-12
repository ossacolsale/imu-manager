import 'dart:convert';

import '../storage/db.dart';
import '../imu/civil_input.dart';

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

class CadastralEditor extends StatefulWidget {
  const CadastralEditor(this.archive, this.prior, this.kind, {super.key});
  final Archive archive;
  final Json prior;
  final String kind;

  @override
  State<CadastralEditor> createState() => _CadastralEditorState();
}

class _CadastralEditorState extends State<CadastralEditor> {
  late final fields = <String, dynamic>{
    ...widget.prior,
    ...jsonDecode(widget.prior['extra'] as String? ?? '{}') as Json,
  };
  late String amount = amountText(fields['income_cents'] as int);
  late String category = fields['category'] as String;
  String event = 'edit';
  String? effective;
  bool busy = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Dati catastali')),
    body: PageBody(
      title: 'Cosa riporta la visura?',
      child: Panel(
        children: [
          if (widget.kind == 'fabbricato')
            input(
              'Categoria catastale',
              value: category,
              set: (v) => category = v.trim().toUpperCase(),
            ),
          input(
            valuationLabel(widget.kind),
            value: amount,
            number: true,
            set: (v) => amount = v.trim(),
          ),
          ...cadastralFields(widget.kind, fields),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: event,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Che cosa stai registrando?',
            ),
            items: [
              const DropdownMenuItem(
                value: 'edit',
                child: Text('Correggo o completo questi dati'),
              ),
              if (widget.kind == 'fabbricato') ...const [
                DropdownMenuItem(
                  value: 'annual',
                  child: Text('Revisione ordinaria della rendita'),
                ),
                DropdownMenuItem(
                  value: 'works',
                  child: Text('Ultimazione o primo utilizzo dopo lavori'),
                ),
              ],
              const DropdownMenuItem(
                value: 'correction',
                child: Text('Variazione con decorrenza documentata'),
              ),
              const DropdownMenuItem(
                value: 'unknown',
                child: Text('Variazione con decorrenza fiscale da chiarire'),
              ),
            ],
            onChanged: busy ? null : (v) => setState(() => event = v!),
          ),
          if (event != 'edit')
            ListTile(
              title: Text(
                event == 'annual' ? 'Data di annotazione' : 'Da quando?',
              ),
              subtitle: Text(displayDate(effective, empty: 'Scegli una data')),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: busy ? null : chooseDate,
            ),
        ],
      ),
      action: FilledButton(
        onPressed: busy ? null : save,
        child: const Text('Salva dati catastali'),
      ),
    ),
  );

  Future<void> chooseDate() async {
    final date = await askDate(context, 'Data della variazione', effective);
    if (date != null && mounted) setState(() => effective = date);
  }

  Future<void> save() async {
    setState(() => busy = true);
    try {
      final cents = decimal(amount);
      if (cents == null ||
          (widget.kind == 'fabbricato' &&
              !RegExp(r'^[A-F]/\d{1,2}$').hasMatch(category))) {
        throw StateError(
          widget.kind == 'fabbricato'
              ? 'Controlla categoria e rendita.'
              : 'Controlla l’importo fiscale.',
        );
      }
      validateCadastralExtras(fields);
      if (event != 'edit' && effective == null)
        throw StateError('Indica la data della variazione.');
      await widget.archive.changeCadastral(
        widget.prior,
        widget.kind == 'fabbricato' ? category : '',
        cents,
        effective ?? widget.prior['valid_from'] as String,
        event: event,
        values: fields,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
