import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../civil_date.dart' show requireCurrentRavvedimentoDate;
import '../imu/calculations.dart';
import '../imu/advance_mode.dart';
import '../imu/civil_input.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../people/picker.dart';
import '../storage/db.dart';
import 'f24.dart';
import 'f24a0.dart';
import 'file_names.dart';

Future<void> openBatchF24(
  BuildContext context,
  Archive archive, {
  Json? selection,
  int? year,
  String? phase,
}) => Navigator.push<void>(
  context,
  MaterialPageRoute(
    builder: (_) =>
        BatchF24(archive, selection: selection, year: year, phase: phase),
  ),
);

class BatchF24 extends StatefulWidget {
  const BatchF24(
    this.archive, {
    super.key,
    this.selection,
    this.year,
    this.phase,
  });
  final Archive archive;
  final Json? selection;
  final int? year;
  final String? phase;
  @override
  State<BatchF24> createState() => _BatchF24State();
}

class _BatchF24State extends State<BatchF24> {
  final selected = <String, Json>{};
  late int year =
      widget.year ?? widget.archive.rules.defaultYear(DateTime.now());
  late String phase = ['acconto', 'saldo'].contains(widget.phase)
      ? widget.phase!
      : widget.archive.rules.defaultPhase(DateTime.now(), year: year);
  String format = 'zip';
  String? groupName;
  DateTime? deadline;
  String? advanceMode;
  bool fresh = false, verified = false, busy = false;
  bool includeUnknown = false;
  final outcomes = <String, String>{};

  @override
  void initState() {
    super.initState();
    if (widget.selection case final Json selection) add(selection: selection);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Esporta più F24')),
    body: PageBody(
      title: 'Quali documenti ti servono?',
      child: Panel(
        children: [
          OutlinedButton.icon(
            onPressed: busy ? null : () => add(),
            icon: const Icon(Icons.person_add_outlined),
            label: const Text('Aggiungi persone o gruppi'),
          ),
          if (groupName != null) Text(groupName!),
          for (final entry in selected.entries)
            ListTile(
              title: Text(personName(entry.value)),
              trailing: IconButton(
                tooltip: 'Rimuovi dalla selezione',
                icon: const Icon(Icons.close),
                onPressed: busy
                    ? null
                    : () => setState(() {
                        selected.remove(entry.key);
                        groupName = null;
                      }),
              ),
            ),
          DropdownButtonFormField<int>(
            initialValue: year,
            decoration: const InputDecoration(labelText: 'Anno'),
            items: [
              for (final y in widget.archive.rules.years)
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: busy ? null : (value) => setState(() => year = value!),
          ),
          DropdownButtonFormField<String>(
            initialValue: phase,
            decoration: const InputDecoration(labelText: 'Rata'),
            items: const [
              DropdownMenuItem(value: 'acconto', child: Text('Acconto')),
              DropdownMenuItem(value: 'saldo', child: Text('Saldo')),
              DropdownMenuItem(
                value: 'ravvedimento',
                child: Text('Ravvedimento'),
              ),
            ],
            onChanged: busy
                ? null
                : (value) => setState(() {
                    phase = value!;
                    deadline = null;
                    if (phase == 'ravvedimento') fresh = false;
                  }),
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(
              deadline == null
                  ? 'Tutte le scadenze della rata'
                  : 'Scadenza ${displayDate(civil(deadline!))}',
            ),
            subtitle: Text(
              phase == 'ravvedimento'
                  ? 'Filtra per data prevista di versamento'
                  : 'Filtra per data di scadenza',
            ),
            onTap: busy ? null : chooseDeadline,
            trailing: deadline == null
                ? const Icon(Icons.event_outlined)
                : IconButton(
                    tooltip: 'Rimuovi filtro per scadenza',
                    icon: const Icon(Icons.clear),
                    onPressed: busy
                        ? null
                        : () => setState(() => deadline = null),
                  ),
          ),
          if (phase != 'ravvedimento')
            CheckboxListTile(
              title: const Text(
                'Includi F24 con stato del pagamento sconosciuto',
              ),
              subtitle: const Text(
                'Controlla i pagamenti di questi F24 prima di usarli.',
              ),
              value: includeUnknown,
              onChanged: busy
                  ? null
                  : (value) => setState(() => includeUnknown = value == true),
            ),
          if (phase != 'ravvedimento')
            SwitchListTile(
              title: const Text('Esegui nuovi calcoli'),
              subtitle: Text(
                fresh
                    ? 'Useremo i dati e i versamenti correnti.'
                    : 'Useremo i calcoli salvati ancora validi.',
              ),
              value: fresh,
              onChanged: busy ? null : (v) => setState(() => fresh = v),
            ),
          if (fresh && phase == 'saldo') ...[
            AdvanceModeInput(
              value: advanceMode ?? 'regular',
              changed: busy
                  ? null
                  : (value) => setState(() => advanceMode = value),
            ),
            if (advanceMode == null)
              const Text(
                'Quando sono presenti acconti registrati, vengono usati gli importi effettivi.',
              ),
          ],
          if (fresh)
            CheckboxListTile(
              title: const Text(
                'Immobili, condizioni e versamenti sono completi per le persone selezionate',
              ),
              value: verified,
              onChanged: busy
                  ? null
                  : (v) => setState(() => verified = v == true),
            ),
          DropdownButtonFormField<String>(
            initialValue: format,
            decoration: const InputDecoration(
              labelText: 'Formato di esportazione',
            ),
            items: const [
              DropdownMenuItem(
                value: 'directory',
                child: Text('PDF individuali in una cartella'),
              ),
              DropdownMenuItem(
                value: 'zip',
                child: Text('PDF individuali in un file ZIP'),
              ),
              DropdownMenuItem(
                value: 'pdf',
                child: Text('Un solo PDF multipagina'),
              ),
              DropdownMenuItem(
                value: 'f24a0',
                child: Text('File F24A0 individuali in uno ZIP'),
              ),
            ],
            onChanged: busy ? null : (value) => setState(() => format = value!),
          ),
          if (format == 'f24a0')
            const Text(
              'Ogni file è destinato al contribuente indicato. $telematicGuide',
            ),
          for (final entry in outcomes.entries)
            ListTile(title: Text(entry.key), subtitle: Text(entry.value)),
        ],
      ),
      action: FilledButton(
        onPressed: busy || selected.isEmpty || fresh && !verified ? null : run,
        child: Text(busy ? 'Preparazione in corso…' : 'Esporta documenti'),
      ),
    ),
  );

  Future<void> add({Json? selection}) async {
    final choice =
        selection ?? await choosePerson(context, widget.archive, all: true);
    if (choice == null) return;
    final id = choice['id'] as String;
    final people = id == '*' || id.startsWith('group:')
        ? await widget.archive.people()
        : [choice];
    if (!mounted) return;
    setState(() {
      groupName = selected.isEmpty && id.startsWith('group:')
          ? choice['label'] as String?
          : null;
      for (final row in people) {
        if (id == '*' ||
            row['id'] == id ||
            personGroups(row).any((g) => 'group:${g['id']}' == id)) {
          selected[row['id'] as String] = row;
        }
      }
      verified = false;
      outcomes.clear();
    });
  }

  Future<void> chooseDeadline() async {
    final selected = await showDatePicker(
      context: context,
      initialDate:
          deadline ??
          (phase == 'ravvedimento'
              ? DateTime.now()
              : DateTime.parse(widget.archive.rules.deadline(year, phase))),
      firstDate: DateTime(widget.archive.rules.years.last),
      lastDate: DateTime(9999, 12, 31),
    );
    if (selected != null && mounted) setState(() => deadline = selected);
  }

  Future<void> run() async {
    setState(() {
      busy = true;
      outcomes.clear();
    });
    try {
      final scope = await widget.archive.people();
      final history = fresh ? <Json>[] : await widget.archive.history();
      final date = DateTime.now();
      final active = widget.archive.rules;
      final due = DateTime.parse(active.deadline(year, phase));
      if (phase != 'ravvedimento' && deadline != null && deadline != due) {
        throw StateError('Nessuna rata corrisponde alla scadenza selezionata.');
      }
      final attempts = <(int, String), Json>{};
      final qr = format != 'f24a0' && await widget.archive.f24QrEnabled();
      final produced = <(Json result, Json person, Uint8List? bytes)>[];
      Future<void> produce(
        Json result,
        Json person,
        DateTime paymentDate,
      ) async {
        final bytes = switch (format) {
          'f24a0' => await telematicF24(result, person, paymentDate),
          'pdf' => null,
          _ => await officialF24([(result, person)], qr: qr),
        };
        if (format == 'pdf') f24Layout(result, person);
        produced.add((result, person, bytes));
      }

      for (final person in scope.where((p) => selected.containsKey(p['id']))) {
        final id = person['id'] as String;
        final name = personName(person);
        final outcomeKey = outcomes.containsKey(name)
            ? '$name · ${displayDate(person['born'] as String?)} · ${id.substring(0, 8)}'
            : name;
        try {
          if (phase == 'ravvedimento') {
            final items = await widget.archive.pendingRavvedimenti(id, year);
            for (final item in items) {
              final label =
                  "$outcomeKey · ${item['comune']}/${item['tributo']} · ${phaseLabel(item['phase'] as String?)}";
              try {
                final input = jsonDecode(item['request'] as String) as Json;
                final planned = DateTime.parse(input['date'] as String);
                if (deadline != null && deadline != planned) continue;
                final current = await widget.archive.previewRavvedimento(
                  id,
                  input,
                  fiscalRules: active,
                  requireOrigin: true,
                );
                if (current['status'] == 'ok' &&
                    (current['rows'] as List).isEmpty) {
                  outcomes[label] =
                      'Già pagato secondo i versamenti registrati.';
                  continue;
                }
                if (current['payment_candidate'] != true ||
                    jsonEncode(current) != item['result']) {
                  outcomes[label] = 'Aggiorna data e importo del ravvedimento.';
                  continue;
                }
                await produce(current, person, planned);
                outcomes[label] = 'Da pagare · confermato';
              } catch (e) {
                outcomes[label] = e is StateError
                    ? e.message
                    : 'Documento da verificare.';
              }
            }
            if (items.isEmpty)
              outcomes[outcomeKey] =
                  'Nessun ravvedimento confermato per l’anno.';
            continue;
          }
          Json result;
          var unpaid = false;
          if (fresh) {
            final (request, calculated) = await calculateWithMef(
              widget.archive,
              id,
              year,
              phase,
              true,
              date,
              true,
              attempts,
              fiscalRules: active,
              advanceMode: phase == 'saldo'
                  ? advanceMode ??
                        recommendedAdvanceMode(
                          await widget.archive.paymentsFor(id, year),
                          active.deadline(year, 'acconto'),
                          civil(date),
                        )
                  : null,
            );
            result = calculated;
            if (result['status'] == 'ok')
              await widget.archive.saveCalculation(request, result);
          } else {
            final saved = history
                .where(
                  (r) =>
                      r['persona'] == id &&
                      r['year'] == year &&
                      r['phase'] == phase,
                )
                .firstOrNull;
            if (saved == null)
              throw StateError('Manca un calcolo salvato per la rata.');
            result = jsonDecode(saved['result'] as String) as Json;
            final stored = jsonDecode(saved['request'] as String) as Json;
            final prior = stored['input'] as Json;
            if (prior['revised_assessment'] != true) {
              throw StateError(
                'Ricalcola la rata con la disciplina fiscale corrente.',
              );
            }
            final before = (prior['payments'] as List? ?? const [])
                .cast<Json>();
            final now = await widget.archive.paymentsFor(id, year);
            final lines = (result['rows'] as List)
                .cast<Json>()
                .where((r) => r['payment_line'] == true)
                .toList();
            int total(
              List<Json> payments,
              Json row, {
              required bool archived,
            }) => payments
                .where(
                  (p) =>
                      p['comune'] == row['comune'] &&
                      p['tributo'] == row['tributo'] &&
                      p['phase'] == phase,
                )
                .fold<int>(
                  0,
                  (sum, p) =>
                      sum +
                      ((archived
                              ? p['cents']
                              : p['principal_cents'] ?? p['cents'])
                          as int),
                );
            if (lines.isNotEmpty &&
                lines.every(
                  (r) =>
                      total(now, r, archived: false) -
                          total(before, r, archived: true) >=
                      (r['payment_cents'] as int),
                )) {
              outcomes[outcomeKey] =
                  'Già pagato secondo i versamenti registrati.';
              continue;
            }
            unpaid = saved['unpaid_confirmed'] != null;
            final current = await widget.archive.currentCalculation(
              saved,
              fiscalRules: active,
            );
            if (current?['payment_candidate'] != true) {
              throw StateError('Il calcolo deve essere aggiornato.');
            }
          }
          if (result['status'] != 'ok') {
            final issue = result['diagnostic'] as Json;
            throw StateError(
              diagnostics[issue['code']] ?? 'Calcolo da verificare.',
            );
          }
          if (date.year != year || civil(date).compareTo(civil(due)) > 0) {
            throw StateError('Scadenza trascorsa. Verifica il ravvedimento.');
          }
          if (result['payment_candidate'] != true) {
            throw StateError(
              'Il calcolo non contiene un F24 fiscalmente utilizzabile.',
            );
          }
          if (!unpaid && !includeUnknown) {
            outcomes[outcomeKey] = 'Stato sconosciuto. Escluso dal pacchetto.';
            continue;
          }
          await produce(result, person, due);
          outcomes[outcomeKey] = unpaid
              ? 'Da pagare · confermato'
              : 'Stato sconosciuto · incluso esplicitamente';
        } catch (e) {
          outcomes[outcomeKey] = e is StateError
              ? e.message
              : 'Documento da verificare.';
        }
      }
      if (!mounted || produced.isEmpty) return;
      final packageLabel =
          groupName ??
          (produced.length == 1
              ? personFileLabel(produced.single.$2)
              : 'Selezione');
      void checkPaymentDates() {
        if (phase != 'ravvedimento') return;
        for (final (result, _, _) in produced) {
          requireCurrentRavvedimentoDate(result['date']);
        }
      }

      if (format == 'pdf') {
        final destination = await getSaveLocation(
          suggestedName: exportName('F24', packageLabel, year, phase, 'pdf'),
        );
        if (destination == null) return;
        final bytes = await officialF24([
          for (final (result, person, _) in produced) (result, person),
        ], qr: qr);
        checkPaymentDates();
        await File(destination.path).writeAsBytes(bytes, flush: true);
      } else {
        final String? directory;
        final FileSaveLocation? zipFile;
        if (format == 'zip' || format == 'f24a0') {
          zipFile = await getSaveLocation(
            suggestedName: exportName(
              format == 'f24a0' ? 'F24A0' : 'F24',
              packageLabel,
              year,
              phase,
              'zip',
            ),
          );
          if (zipFile == null) return;
          directory = null;
        } else {
          directory = await getDirectoryPath();
          if (directory == null) return;
          zipFile = null;
        }
        final files = zip.Archive();
        final names = <String>{};
        for (final (result, person, bytes) in produced) {
          final name = uniqueExportName(
            exportName(
              format == 'f24a0' ? 'F24A0' : 'F24',
              personFileLabel(person),
              year,
              phase,
              format == 'f24a0' ? 'f24' : 'pdf',
            ),
            names,
          );
          if (directory != null) {
            final dest = File(p.join(directory, name));
            if (await dest.exists()) {
              outcomes[personName(person)] = 'Esiste già $name.';
              continue;
            }
            if (phase == 'ravvedimento') {
              requireCurrentRavvedimentoDate(result['date']);
            }
            await dest.writeAsBytes(bytes!, flush: true);
          } else {
            files.addFile(zip.ArchiveFile.bytes(name, bytes!));
          }
        }
        if (zipFile != null) {
          final bytes = zip.ZipEncoder().encode(files);
          checkPaymentDates();
          await File(
            zipFile.path,
          ).writeAsBytes(Uint8List.fromList(bytes), flush: true);
        }
      }
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
