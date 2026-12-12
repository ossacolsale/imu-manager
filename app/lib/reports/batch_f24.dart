import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' as zip;
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../imu/calculations.dart';
import '../imu/advance_mode.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../people/picker.dart';
import '../storage/db.dart';
import 'f24.dart';

class BatchF24 extends StatefulWidget {
  const BatchF24(this.archive, {super.key});
  final Archive archive;
  @override
  State<BatchF24> createState() => _BatchF24State();
}

class _BatchF24State extends State<BatchF24> {
  final selected = <String, Json>{};
  late int year = defaultYear(DateTime.now());
  late String phase = defaultPhase(DateTime.now());
  String format = 'pdf';
  String? advanceMode;
  bool fresh = false, verified = false, busy = false;
  final outcomes = <String, String>{};

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Esporta più F24')),
    body: PageBody(
      title: 'Quali documenti ti servono?',
      child: Panel(
        children: [
          OutlinedButton.icon(
            onPressed: busy ? null : add,
            icon: const Icon(Icons.person_add_outlined),
            label: const Text('Aggiungi persone o gruppi'),
          ),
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
                      }),
              ),
            ),
          DropdownButtonFormField<int>(
            initialValue: year,
            decoration: const InputDecoration(labelText: 'Anno'),
            items: [
              for (final y in [2026, 2025])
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
            ],
            onChanged: busy ? null : (value) => setState(() => phase = value!),
          ),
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
            ],
            onChanged: busy ? null : (value) => setState(() => format = value!),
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

  Future<void> add() async {
    final choice = await choosePerson(context, widget.archive, all: true);
    if (choice == null) return;
    final id = choice['id'] as String;
    final people = id == '*' || id.startsWith('group:')
        ? await widget.archive.people()
        : [choice];
    if (!mounted) return;
    setState(() {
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

  String fileName(Json person) {
    final raw = '${person['last']}-${person['first']}';
    final label = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_');
    final id = person['id'] as String;
    return 'F24-$year-$phase-$label-${id.substring(0, 8)}.pdf';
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
      final attempts = <(int, String), Json>{};
      final produced = <(Json result, Json person, List<List<Json>> layout)>[];
      for (final person in scope.where((p) => selected.containsKey(p['id']))) {
        final id = person['id'] as String;
        final name =
            '${personName(person)} · ${person['cf'] ?? id.substring(0, 8)}';
        try {
          Json result;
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
              advanceMode: phase == 'saldo'
                  ? advanceMode ??
                        recommendedAdvanceMode(
                          await widget.archive.paymentsFor(id, year),
                          year,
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
            final request = await widget.archive.assemble(
              id,
              year,
              phase,
              true,
              date,
              paymentsConfirmed: prior['payments_confirmed'] == true,
              advanceMode: prior['advance_mode'] as String?,
            );
            final current = await engine('calculate', request);
            if (result['core'] != current['core'] ||
                result['input_digest'] != current['input_digest']) {
              throw StateError('Il calcolo deve essere aggiornato.');
            }
          }
          if (result['status'] != 'ok') {
            final issue = result['diagnostic'] as Json;
            throw StateError(
              diagnostics[issue['code']] ?? 'Calcolo da verificare.',
            );
          }
          produced.add((result, person, f24Layout(result, person)));
        } catch (e) {
          outcomes[name] = e is StateError
              ? e.message
              : 'Documento da verificare.';
        }
      }
      if (!mounted || produced.isEmpty) return;
      if (format == 'pdf') {
        final destination = await getSaveLocation(
          suggestedName: 'F24-$year-$phase.pdf',
        );
        if (destination == null) return;
        final bytes = await officialF24Layouts(
          produced.expand((e) => e.$3).toList(),
        );
        await File(destination.path).writeAsBytes(bytes, flush: true);
      } else {
        final String? directory;
        final FileSaveLocation? zipFile;
        if (format == 'zip') {
          zipFile = await getSaveLocation(
            suggestedName: 'F24-$year-$phase.zip',
          );
          if (zipFile == null) return;
          directory = null;
        } else {
          directory = await getDirectoryPath();
          if (directory == null) return;
          zipFile = null;
        }
        final files = zip.Archive();
        for (final (_, person, layout) in produced) {
          final bytes = await officialF24Layouts(layout);
          final name = fileName(person);
          if (directory != null) {
            final dest = File(p.join(directory, name));
            if (await dest.exists()) {
              outcomes[personName(person)] = 'Esiste già $name.';
              continue;
            }
            await dest.writeAsBytes(bytes, flush: true);
          } else {
            files.addFile(zip.ArchiveFile.bytes(name, bytes));
          }
        }
        if (zipFile != null) {
          final bytes = zip.ZipEncoder().encode(files);
          await File(
            zipFile.path,
          ).writeAsBytes(Uint8List.fromList(bytes), flush: true);
        }
      }
      for (final (_, person, _) in produced) {
        outcomes.putIfAbsent(personName(person), () => 'F24 esportato.');
      }
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
