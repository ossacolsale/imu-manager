import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../civil_date.dart' show requireCurrentRavvedimentoDate;
import '../imu/civil_input.dart';
import '../native/engine.dart';
import '../people/iban.dart';
import '../storage/db.dart' show civil;
import '../storage/fiscal_rules.dart';
import 'f24.dart';
import 'file_names.dart';

Future<Uint8List> telematicF24(
  Json result,
  Json person,
  DateTime date, {
  String? iban,
  DateTime? now,
}) {
  final model = f24Data(result, person, telematic: true, now: now);
  final asOf = civil(date);
  if (result['operation'] == null) {
    if (result['date'] != asOf) {
      throw StateError(
        'Ricalcola il ravvedimento per la data prevista di versamento.',
      );
    }
  } else {
    final deadline = FiscalRules.calculationDeadline(result);
    if (asOf.compareTo(result['as_of'] as String) < 0 ||
        asOf.compareTo(deadline) > 0) {
      throw StateError(
        'La data del versamento deve rientrare nella rata calcolata.',
      );
    }
  }
  if (iban != null && (!iban.startsWith('IT') || !validIban(iban))) {
    throw StateError(
      'Per File Internet serve un IBAN italiano formalmente valido.',
    );
  }
  return f24a0Bytes({
    'person': model.person,
    'rows': model.rows,
    'date': asOf,
    if (iban != null) 'iban': iban,
  });
}

const telematicGuide =
    'Controlla il file in Desktop Telematico con File Internet. '
    'Predisponi il file per l’invio e indica o conferma il conto di addebito. '
    'Trasmetti il file predisposto dal portale dell’Agenzia delle Entrate, '
    'poi verifica la ricevuta e l’addebito. Il controllo ministeriale verifica il tracciato.';

Future<void> saveTelematicF24(
  BuildContext context,
  Json result,
  Json taxpayer,
  DateTime date, {
  List<Json> accounts = const [],
  required Future<bool> Function() isCurrent,
}) async {
  final operation = result['operation'] as String? ?? 'ravvedimento';
  final year =
      (result['year'] ?? (result['rows'] as List).first['year']) as int;
  final deadline = operation == 'ravvedimento'
      ? date
      : DateTime.parse(FiscalRules.calculationDeadline(result));
  var paymentDate = deadline;
  String? iban;
  var proceeding = false;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => AlertDialog(
        title: const Text('Esporta F24A0 per File Internet'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(telematicGuide),
                ListTile(
                  title: Text(
                    'Versamento previsto il ${displayDate(civil(paymentDate))}',
                  ),
                  trailing: operation == 'ravvedimento'
                      ? null
                      : const Icon(Icons.event_outlined),
                  onTap: operation == 'ravvedimento'
                      ? null
                      : () async {
                          final picked = await showDatePicker(
                            context: context,
                            initialDate: paymentDate,
                            firstDate: DateTime.parse(
                              result['as_of'] as String,
                            ),
                            lastDate: deadline,
                          );
                          if (picked != null)
                            update(() => paymentDate = picked);
                        },
                ),
                if (accounts.isNotEmpty)
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Conto di addebito',
                    ),
                    items: [
                      const DropdownMenuItem(
                        value: '',
                        child: Text('Indica il conto in File Internet'),
                      ),
                      for (final account in accounts)
                        DropdownMenuItem(
                          value: account['iban'] as String,
                          child: Text(
                            (account['label'] as String?) ??
                                account['iban'] as String,
                          ),
                        ),
                    ],
                    initialValue: '',
                    onChanged: (v) => update(() {
                      iban = v == '' ? null : v;
                      proceeding = false;
                    }),
                  ),
                if (iban != null)
                  CheckboxListTile(
                    value: proceeding,
                    onChanged: (v) => update(() => proceeding = v == true),
                    title: const Text(
                      'Confermo che il contribuente è intestatario del conto scelto',
                    ),
                    subtitle: const Text(
                      'Usa un conto abilitato agli addebiti F24 presso una banca convenzionata.',
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: iban != null && !proceeding
                ? null
                : () => Navigator.pop(context, true),
            child: const Text('Scegli dove salvare'),
          ),
        ],
      ),
    ),
  );
  if (accepted != true || !await isCurrent()) {
    if (accepted == true)
      throw StateError('Il calcolo è cambiato. Aggiorna il prospetto.');
    return;
  }
  final bytes = await telematicF24(result, taxpayer, paymentDate, iban: iban);
  final location = await getSaveLocation(
    suggestedName: exportName(
      'F24A0',
      personFileLabel(taxpayer),
      year,
      operation,
      'f24',
    ),
    acceptedTypeGroups: const [
      XTypeGroup(label: 'File F24A0', extensions: ['f24']),
    ],
  );
  if (location != null && !await isCurrent()) {
    throw StateError('Il calcolo è cambiato. Aggiorna il prospetto.');
  }
  if (location != null) {
    if (operation == 'ravvedimento')
      requireCurrentRavvedimentoDate(result['date']);
    await File(location.path).writeAsBytes(bytes, flush: true);
  }
}
