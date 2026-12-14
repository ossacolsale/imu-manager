import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../assets/holdings.dart';
import '../native/engine.dart';
import '../reports/documents.dart';
import '../reports/f24.dart';
import '../reports/f24a0.dart';
import '../reports/batch_f24.dart';
import '../reports/file_names.dart';
import '../people/people.dart';
import '../people/identity.dart';
import '../storage/db.dart';
import '../storage/fiscal_rules.dart';
import 'presentation.dart';
import '../people/picker.dart';
import 'civil_input.dart';
import 'calculation_report.dart';
import 'result_grid.dart';
import 'mef.dart';
import 'mef_parser.dart';
import 'municipal_contribution.dart';
import 'municipal_help.dart';
import 'advance_mode.dart';
import 'ravvedimento.dart';

const diagnostics = {
  'incomplete_scope':
      'Aggiungi i periodi di possesso e conferma che il patrimonio è completo.',
  'unsupported_regime':
      'Il Comune e il regime fiscale del periodo richiedono una verifica.',
  'regime_imi': 'Il Comune applica l’IMI, fuori copertura.',
  'regime_imis': 'Il Comune applica l’IMIS, fuori copertura.',
  'regime_ilia': 'Il Comune applica l’ILIA, fuori copertura.',
  'overlapping_main_homes':
      'Due abitazioni principali risultano sovrapposte per la stessa persona.',
  'unsupported_right':
      'Questo diritto richiede una verifica fiscale specifica.',
  'unknown_circumstances':
      'Conferma l’uso e le condizioni del periodo di possesso.',
  'missing_use': 'Indica l’uso dell’immobile.',
  'unsupported_case':
      'Categoria o uso fuori dalla copertura di questa versione.',
  'transfer_tie':
      'I giorni sono pari. Indica se il periodo inizia con un acquisto o termina con una cessione.',
  'disjoint_quota':
      'Una quota risulta ceduta e riacquisita nello stesso mese. Verifica gli atti e registra separatamente le quote distinte.',
  'overlapping_periods': 'Più periodi si sovrappongono per lo stesso immobile.',
  'intra_month_change':
      'Nel mese cambiano quota, valore o condizioni. Serve una verifica della liquidazione del mese.',
  'unknown_possession_start':
      'Indica se il diritto era già in essere all’inizio dell’anno o specifica la data effettiva.',
  'unknown_basis':
      'Manca il dato catastale fiscalmente efficace per il periodo.',
  'missing_local_case':
      'Indica il riferimento alla specifica condizione comunale.',
  'missing_basis': 'Inserisci il valore fiscale dell’immobile.',
  'advance_mode_conflict':
      'I versamenti registrati non corrispondono all’acconto teorico. Scegli di usare gli importi effettivi o indica l’irregolarità.',
  'advance_payments_missing':
      'Registra l’acconto pagato oppure scegli la modalità che corrisponde al tuo caso.',
  'missing_rate': 'Manca un’aliquota per la fattispecie locale.',
  'missing_rate_condition':
      'Completa il dato richiesto dal prospetto comunale.',
  'unverified_rental_contract':
      'Verifica registrazione e documentazione del contratto a canone concordato.',
  'unknown_farmland_exemption': 'Verifica se il terreno agricolo è esente.',
  'unresolved_mef_rule':
      'Il prospetto MEF richiede una verifica per questa fattispecie.',
  'missing_previous_rate':
      'Serve l’aliquota dell’anno precedente per verificare l’acconto.',
  'rate_conflict': 'Le aliquote o le rispettive soglie non concordano.',
  'minimum_conflict':
      'Le soglie di versamento fornite per il Comune sono discordanti.',
  'missing_home_link':
      'Collega la pertinenza all’abitazione principale nello stesso periodo.',
  'appurtenance_limit':
      'Controlla il limite di una pertinenza per C/2, C/6 e C/7, comprese quelle già incluse.',
  'missing_occupants':
      'Indica quanti soggetti passivi usano la casa come abitazione principale.',
  'benefit_conflict':
      'La condizione o la combinazione di benefici richiede una verifica.',
  'rural_confirmation': 'Conferma l’uso rurale strumentale del fabbricato.',
  'unsupported_year': 'Anno fuori copertura.',
  'calculation_failed':
      'Il calcolo di questa persona non è riuscito. Riprova dopo aver riaperto l’archivio.',
  'invalid_input': 'I dati non rispettano i vincoli del motore.',
};

class Calculate extends StatefulWidget {
  const Calculate(this.archive, {super.key});
  final Archive archive;
  @override
  State<Calculate> createState() => _CalculateState();
}

class _CalculateState extends State<Calculate> {
  final contributions = <(int, String), MunicipalContribution>{};
  late int year = widget.archive.rules.defaultYear(DateTime.now());
  late String phase = widget.archive.rules.defaultPhase(DateTime.now());
  String? subject;
  String? subjectLabel;
  bool get groupSelected => subject?.startsWith("group:") == true;
  bool complete = false;
  bool paymentsConfirmed = false;
  String? advanceMode;
  bool busy = false;
  int step = 0;
  Json? diagnostic;
  List<Json> outcomes = [];
  late final Future<List<Json>> people = widget.archive.people();
  static const all = '*';

  @override
  Widget build(BuildContext context) => PageBody(
    title: step == 0
        ? 'Per chi calcoli l’IMU?'
        : 'Hai inserito tutti gli immobili?',
    caption: step == 0
        ? 'Scegli le persone, l’anno e la rata.'
        : 'Verifica patrimonio e versamenti prima di calcolare.',
    child: Panel(
      children: [
        if (step == 0) ...[
          OutlinedButton.icon(
            onPressed: chooseSubject,
            label: Text(subjectLabel ?? 'Scegli una persona o un gruppo'),
            icon: const Icon(Icons.person_search_outlined),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: year,
            decoration: const InputDecoration(labelText: 'Anno'),
            items: [
              for (final y in widget.archive.rules.years)
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: (v) => setState(() {
              year = v!;
              phase = widget.archive.rules.defaultPhase(
                DateTime.now(),
                year: year,
              );
            }),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            key: ValueKey(year),
            initialValue: phase,
            decoration: const InputDecoration(labelText: 'Calcolo'),
            items: [
              for (final option in ['annual', 'acconto', 'saldo'])
                DropdownMenuItem(
                  value: option,
                  child: Text(phaseLabel(option)),
                ),
            ],
            onChanged: (v) => setState(() => phase = v!),
          ),
        ] else ...[
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: complete,
            title: Text(
              subject == all || groupSelected
                  ? 'Confermo di aver incluso tutti gli immobili delle persone selezionate.'
                  : 'Confermo di aver incluso tutti gli immobili della persona.',
            ),
            onChanged: busy
                ? null
                : (v) => setState(() => complete = v == true),
          ),
          if (phase == 'saldo' || phase == 'acconto') ...[
            FutureBuilder(
              future: paymentList(),
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return const Text('Impossibile leggere i versamenti.');
                if (!snapshot.hasData) return const LinearProgressIndicator();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (final payment in snapshot.data!)
                      ListTile(
                        title: Text(
                          '${payment['name']} · ${euro(payment['cents'] as int)}',
                        ),
                        subtitle: Text(
                          '${displayDate(payment['date'] as String?)} · ${payment['comune']} / ${payment['tributo']} · ${phaseLabel(payment['phase'] as String)}',
                        ),
                      ),
                    if (snapshot.data!.isEmpty)
                      const Text('Nessun versamento registrato per l’anno.'),
                    if (phase == 'saldo') ...[
                      AdvanceModeInput(
                        value:
                            advanceMode ??
                            recommendedAdvanceMode(
                              snapshot.data!,
                              widget.archive.rules.deadline(year, 'acconto'),
                              civil(DateTime.now()),
                            ),
                        changed: busy
                            ? null
                            : (value) => setState(() {
                                advanceMode = value;
                                diagnostic = null;
                                outcomes = [];
                              }),
                      ),
                      if (advanceMode == null &&
                          recommendedAdvanceMode(
                                snapshot.data!,
                                widget.archive.rules.deadline(year, 'acconto'),
                                civil(DateTime.now()),
                              ) ==
                              'actual')
                        const Text(
                          'Abbiamo trovato acconti registrati. Il calcolo propone di usarli.',
                        ),
                    ] else
                      CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: paymentsConfirmed,
                        title: const Text(
                          'Confermo che i versamenti elencati sono completi.',
                        ),
                        onChanged: busy
                            ? null
                            : (value) => setState(
                                () => paymentsConfirmed = value == true,
                              ),
                      ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: busy ? null : addPayment,
                        icon: const Icon(Icons.add),
                        label: const Text('Registra acconto già versato'),
                      ),
                    ),
                  ],
                );
              },
            ),
          ],
          if (diagnostic != null) diagnosticTile(diagnostic!),
          if (contributions.isNotEmpty)
            ListTile(
              title: const Text('Simulazione con contributi comunali'),
              trailing: TextButton(
                onPressed: busy ? null : () => setState(contributions.clear),
                child: const Text('Rimuovi contributi'),
              ),
            ),
          for (final outcome in outcomes) ...[
            const Divider(),
            if (outcome['saved'] != null)
              ListTile(
                title: Text(outcome['name'] as String),
                subtitle: Text(
                  (outcome['simulation'] == true ? 'Simulazione · ' : '') +
                      (outcome['remaining'] is int
                          ? euro(outcome['remaining'] as int)
                          : 'Saldo da verificare'),
                ),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => showResult(outcome['saved'] as Json),
              )
            else ...[
              Text(outcome['name'] as String),
              diagnosticTile(outcome['diagnostic'] as Json),
            ],
          ],
        ],
      ],
    ),
    action: Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        if (groupSelected)
          OutlinedButton.icon(
            onPressed: busy
                ? null
                : () => openBatchF24(
                    context,
                    widget.archive,
                    selection: {'id': subject, 'label': subjectLabel},
                    year: year,
                    phase: phase,
                  ),
            icon: const Icon(Icons.folder_zip_outlined),
            label: const Text('Esporta F24 del gruppo'),
          ),
        if (step > 0)
          OutlinedButton(
            onPressed: busy ? null : () => setState(() => step = 0),
            child: const Text('Indietro'),
          ),
        FilledButton(
          onPressed: busy || (step == 0 ? subject == null : !complete)
              ? null
              : step == 0
              ? () => setState(() {
                  step = 1;
                  diagnostic = null;
                  outcomes = [];
                  paymentsConfirmed = false;
                  advanceMode = null;
                })
              : calculate,
          child: Text(
            busy
                ? 'Calcolo e verifica delle aliquote…'
                : step == 0
                ? 'Continua'
                : 'Calcola IMU',
          ),
        ),
      ],
    ),
  );

  Future<void> chooseSubject() async {
    final person = await choosePerson(context, widget.archive, all: true);
    if (person != null && mounted)
      setState(() {
        subject = person['id'] as String;
        subjectLabel = person['label'] as String? ?? personName(person);
      });
  }

  Future<List<Json>> selectedPeople() async => (await people)
      .where(
        (p) =>
            subject == all ||
            p['id'] == subject ||
            (groupSelected &&
                personGroups(p).any((g) => 'group:${g['id']}' == subject)),
      )
      .toList();

  Future<List<Json>> paymentList() async => [
    for (final p in await selectedPeople())
      for (final r in await widget.archive.paymentsFor(p['id'] as String, year))
        {...r, 'name': '${p['first']} ${p['last']}'},
  ];

  Widget diagnosticTile(Json d) => ListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(
      diagnostics[d['code']] ?? 'Calcolo non disponibile per i dati inseriti.',
    ),
    subtitle: Text(
      [
        if (d['label'] case final String label) label,
        if (d['rate'] case {'mef_condition': final String condition}) condition,
        if (d['rate'] case {'mef_status': final String status})
          mefMessages[status] ?? '',
      ].join(' · '),
    ),
    trailing: d['rate'] != null || d['asset'] != null
        ? const Icon(Icons.chevron_right)
        : null,
    onTap: d['rate'] != null || d['asset'] != null ? () => fix(d) : null,
  );

  Future<void> fix(Json d) async {
    if (d['month_evidence'] case final Json month) {
      await resolveMonth(d, month);
      return;
    }
    if (d['rate'] case final Json rate when d['condition'] == null) {
      final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => ManualRate(
            widget.archive,
            rate['year'] as int,
            proposal: rate,
            onSimulation: (data) =>
                contributions[(data.year, data.code)] = data,
          ),
        ),
      );
      if (result == true && mounted) await calculate();
      return;
    }
    final properties = await widget.archive.properties();
    final selected = properties.where((p) => p['id'] == d['asset']).firstOrNull;
    if (selected == null || !mounted) return;
    final code = d['code'];
    final valuation = [
      'unknown_basis',
      'missing_basis',
      'unsupported_case',
    ].contains(code);
    final titles = valuation
        ? <Json>[]
        : (await widget.archive.titles(
            selected['id'] as String,
          )).where((t) => t['persona'] == (d['subject'] ?? subject)).toList();
    if (!mounted) return;
    final period =
        titles.where((t) => t['id'] == d['period_id']).firstOrNull ??
        (titles.length == 1 ? titles.single : null);
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => period == null
            ? HoldingDetail(widget.archive, selected, showValuation: valuation)
            : HoldingWizard(
                widget.archive,
                asset: selected,
                previous: period,
                taxYear: year,
                fiscalCondition: d['condition'] as String?,
                farmlandTerritory: d['territory'] as String?,
                eventQuestion: code == 'transfer_tie',
                entryStep: switch (code) {
                  'unsupported_right' => 2,
                  'unknown_possession_start' => 3,
                  'intra_month_change' ||
                  'transfer_tie' ||
                  'disjoint_quota' ||
                  'overlapping_periods' => 3,
                  _ => 4,
                },
              ),
      ),
    );
  }

  Future<void> resolveMonth(Json diagnostic, Json month) async {
    bool? useAfter;
    var source = '';
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disciplina del mese della variazione'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'La variazione decorre dal ${displayDate(month['effective'] as String)}. Consulta il regolamento vigente o una risposta scritta dell’ufficio tributi e indica quale situazione vale per l’intero mese.',
            ),
            DropdownButtonFormField<bool>(
              items: const [
                DropdownMenuItem(
                  value: false,
                  child: Text('Situazione precedente'),
                ),
                DropdownMenuItem(
                  value: true,
                  child: Text('Situazione successiva'),
                ),
              ],
              onChanged: (value) => useAfter = value,
            ),
            input(
              'Collegamento o estremi del documento',
              set: (value) => source = value.trim(),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annulla'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                if (useAfter == null)
                  throw StateError(
                    'Scegli la situazione prevista dalla fonte.',
                  );
                await widget.archive.saveMonthlyEvidence(
                  (diagnostic['subject'] ?? subject) as String,
                  year,
                  month['key'] as String,
                  useAfter!,
                  source,
                );
                if (context.mounted) Navigator.pop(context, true);
              } catch (error) {
                if (context.mounted) await showProblem(context, error);
              }
            },
            child: const Text('Salva e ricalcola'),
          ),
        ],
      ),
    );
    if (saved == true && mounted) await calculate();
  }

  Future<void> addPayment() async {
    final options = await selectedPeople();
    if (!mounted) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => ActualPayment(widget.archive, year, people: options),
      ),
    );
    if (saved == true && mounted)
      setState(() {
        paymentsConfirmed = false;
        advanceMode = null;
        outcomes = [];
      });
  }

  Future<void> showResult(Json saved) => Navigator.push<void>(
    context,
    MaterialPageRoute(builder: (_) => CalculationDetail(widget.archive, saved)),
  );

  Future<void> calculate() async {
    setState(() {
      busy = true;
      diagnostic = null;
      outcomes = [];
    });
    try {
      final selected = await selectedPeople();
      final date = DateTime.now();
      final properties = await widget.archive.properties();
      final labels = {for (final p in properties) p['id']: p['label']};
      final batch = <Json>[];
      final attempts = <(int, String), Json>{};
      final active = widget.archive.rules;
      for (final p in selected) {
        final id = p['id'] as String;
        final name = '${p['first']} ${p['last']}';
        try {
          final (request, result) = await calculateWithMef(
            widget.archive,
            id,
            year,
            phase,
            complete,
            date,
            phase == 'saldo' || paymentsConfirmed,
            attempts,
            fiscalRules: active,
            contributions: contributions.values,
            advanceMode: phase == 'saldo'
                ? advanceMode ??
                      recommendedAdvanceMode(
                        await widget.archive.paymentsFor(id, year),
                        active.deadline(year, 'acconto'),
                        civil(date),
                      )
                : null,
          );
          if (result['status'] != 'ok') {
            final diag = result['diagnostic'] as Json;
            diag['label'] = labels[diag['asset']];
            diag['subject'] = id;
            final matching = (request['assets'] as List)
                .cast<Json>()
                .where((a) => a['id'] == diag['asset'])
                .map((a) => a['period_id'])
                .toSet();
            if (matching.length == 1) diag['period_id'] = matching.single;
            batch.add({'name': name, 'diagnostic': diag});
          } else {
            final saved = await widget.archive.saveCalculation(request, result);
            batch.add({
              'name': name,
              'saved': saved,
              if (isImuSimulation(result)) 'simulation': true,
              'remaining': phase == 'saldo'
                  ? result['ordinary_balance_total_cents']
                  : result['remaining_cents'],
            });
          }
        } catch (_) {
          batch.add({
            'name': name,
            'diagnostic': {'code': 'calculation_failed'},
          });
        }
      }
      if (!mounted) return;
      if (subject != all && batch.length == 1) {
        if (batch.single['saved'] case final Json saved) {
          await showResult(saved);
        } else {
          setState(() => diagnostic = batch.single['diagnostic'] as Json);
        }
      } else {
        setState(() => outcomes = batch);
      }
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

Future<(Json, Json)> calculateWithMef(
  Archive archive,
  String id,
  int year,
  String phase,
  bool complete,
  DateTime date,
  bool paymentsConfirmed,
  Map<(int, String), Json> attempts, {
  String? advanceMode,
  FiscalRules? fiscalRules,
  Iterable<MunicipalContribution> contributions = const [],
}) async {
  final active = fiscalRules ?? archive.rules;
  final mefSource = archive.mefFor(active);
  Future<Json> assemble() async {
    final request = await archive.assemble(
      id,
      year,
      phase,
      complete,
      date,
      paymentsConfirmed: paymentsConfirmed,
      advanceMode: advanceMode,
      fiscalRules: active,
      acquiredRates: attempts,
    );
    final municipalities = (request['assets'] as List)
        .cast<Json>()
        .map((row) => row['comune'])
        .toSet();
    for (final data in contributions.where(
      (data) =>
          municipalities.contains(data.code) &&
          [year, year - 1].contains(data.year),
    )) {
      request['simulation_only'] = true;
      request['bundle'] = data.apply(request['bundle'] as Json);
      final scenarios = (data.document['rates'] as List? ?? [])
          .cast<Json>()
          .map((row) => row['scenario'])
          .toSet();
      request['rate_reviews'] = (request['rate_reviews'] as List)
          .cast<Json>()
          .where(
            (row) =>
                row['comune'] != data.code ||
                row['year'] != data.year ||
                !scenarios.contains(row['scenario']),
          )
          .toList();
    }
    return request;
  }

  var request = await assemble();
  var result = await engine('calculate', request);
  while (true) {
    final issue =
        (result['diagnostic'] ?? result['prior_rate_diagnostic']) as Json?;
    final rate = issue?['rate'] as Json?;
    final missing =
        [
          'missing_rate',
          'missing_previous_rate',
          'unresolved_mef_rule',
          'missing_rate_condition',
        ].contains(issue?['code']) &&
        rate != null;
    final pending =
        <(int, String)>{
          for (final item
              in (result['unverified_publications'] as List? ?? [])
                  .cast<List>())
            if (phase != 'annual' &&
                mefSource.policy[item[0]]?.publishBy.isBefore(
                      DateTime(date.year, date.month, date.day),
                    ) ==
                    true)
              (item[0] as int, item[1] as String),
          if (missing) (rate['year'] as int, rate['comune'] as String),
          if (issue case {
            'code': 'unknown_farmland_exemption',
            'year': final int edition,
            'comune': final String code,
          } when issue['territory'] == null)
            (edition, code),
        }.where(
          (key) =>
              !attempts.containsKey(key) &&
              mefSource.policy.containsKey(key.$1),
        );
    final keys = pending.toList();
    if (keys.isNotEmpty) {
      final acquisitions = await Future.wait([
        for (final key in keys)
          mefSource.acquire(
            key.$1,
            key.$2,
            date,
            requireDefinitive:
                phase != 'annual' &&
                mefSource.policy[key.$1]!.publishBy.isBefore(
                  DateTime(date.year, date.month, date.day),
                ),
          ),
      ]);
      for (final (index, key) in keys.indexed) {
        attempts[key] = acquisitions[index];
      }
      request = await assemble();
      result = await engine('calculate', request);
      continue;
    }
    if (!missing) break;
    final key = (rate['year'] as int, rate['comune'] as String);
    final mef =
        attempts[key] ??
        await mefSource.cached(key.$1, key.$2) ??
        <String, dynamic>{};
    final scenario = rate['scenario'] as String;
    final category = rate['category'] as String;
    final restriction = unresolvedMefRule(mef, scenario, category);
    final value =
        rate['local_case'] == null && (mef['variants'] as List? ?? []).isEmpty
        ? mefRate(mef, scenario, category)
        : null;
    if (restriction != null) {
      rate['mef_condition'] = restriction['reason'];
      rate['mef_excerpt'] = restriction['excerpt'];
    }
    if (mef['town'] is String) rate['comune_name'] = mef['town'];
    final minimum = await archive.municipalityMinimum(key.$1, key.$2);
    rate['mef_status'] = value != null && minimum == null
        ? 'minimum'
        : mef['rates'] != null
        ? 'partial'
        : mef['status'];
    rate['mef_source'] ??= mef['source'] ?? mef['index'];
    if (minimum != null) rate['mef_minimum'] = minimum;
    if (mef['regulation'] case final Json reg) {
      rate['regulation_source'] = reg['source'];
      rate['regulation_status'] = reg['verified_for_year'] == key.$1
          ? 'usable'
          : reg['status'];
      if (reg['ocr_proposal'] case {'excerpt': final String excerpt}) {
        rate['regulation_excerpt'] = excerpt;
      }
    }
    if (value != null && minimum == null) rate['mef_rate'] = value;
    break;
  }
  return (request, result);
}

class ManualRate extends StatefulWidget {
  const ManualRate(
    this.archive,
    this.year, {
    super.key,
    this.proposal,
    this.onSimulation,
  });
  final Archive archive;
  final int year;
  final Json? proposal;
  final ValueChanged<MunicipalContribution>? onSimulation;
  @override
  State<ManualRate> createState() => _ManualRateState();
}

class _ManualRateState extends State<ManualRate> {
  late Json? comune = widget.proposal == null
      ? null
      : {
          'code': widget.proposal!['comune'],
          'name': widget.proposal!['comune_name'] ?? widget.proposal!['comune'],
        };
  late int year = widget.year;
  late String scenario = widget.proposal?['scenario'] as String? ?? 'ordinary';
  late String category = widget.proposal?['category'] as String? ?? '';
  late final List<String> conditions =
      (widget.proposal?['requires'] as List? ?? []).cast<String>();
  late String localCase = widget.proposal?['local_case'] as String? ?? '';
  late Json? knownMinimum = widget.proposal?['mef_minimum'] as Json?;
  int? get officialRate => widget.proposal?['mef_rate'] as int?;
  bool get needsAdvanceRule => widget.proposal?['threshold_review'] == true;
  String? get prospectSource => widget.proposal?['mef_source'] as String?;
  String? get regulationSource =>
      knownMinimum?['source'] as String? ??
      widget.proposal?['regulation_source'] as String?;
  String? get officialReference {
    final reference = knownMinimum == null || needsAdvanceRule
        ? regulationSource
        : prospectSource;
    final uri = Uri.tryParse(reference?.split(' · ').first ?? '');
    return uri != null &&
            uri.scheme == 'https' &&
            !uri.path.endsWith('/risultato.htm')
        ? reference
        : null;
  }

  String rate = '', minimum = '', source = '';
  String minimumChoice = 'entry';
  bool inclusive = true, checked = false, busy = false;
  bool? deferAdvance;
  final errors = <String, String>{};

  @override
  void initState() {
    super.initState();
    loadSource();
  }

  Future<void> loadSource() async {
    final code = comune?['code'] as String?;
    final requestedYear = year;
    if (code == null) return;
    final sources = await Future.wait([
      widget.archive.municipalityMinimum(requestedYear, code),
      widget.archive.comuni(code),
    ]);
    if (!mounted || comune?['code'] != code || requestedYear != year) return;
    setState(() {
      final match = (sources[1] as List<Json>)
          .where((r) => r['code'] == code)
          .firstOrNull;
      if (match != null) comune = match;
      final found = sources[0] as Json?;
      if (found != null) {
        knownMinimum = found;
        inclusive = found['inclusive'] == 1;
        if (found['defer_advance'] case final int value)
          deferAdvance = value == 1;
      }
    });
  }

  void update(VoidCallback write) => setState(() {
    write();
    checked = false;
    errors.clear();
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Dati IMU del Comune')),
    body: PageBody(
      title: 'Completa il dato mancante',
      caption: widget.proposal == null
          ? null
          : '${comune?['name'] ?? ''} · $year · ${taxScenarios[scenario]}${category.isEmpty ? '' : ' · $category'}',
      child: Panel(
        children: [
          if (widget.proposal == null) ...[
            OutlinedButton(
              onPressed: choose,
              child: Text(comune?['name'] as String? ?? 'Scegli il Comune'),
            ),
            if (errors['comune'] case final String error) fieldError(error),
            const SizedBox(height: 12),
            DropdownButtonFormField<int>(
              initialValue: year,
              decoration: const InputDecoration(labelText: 'Anno'),
              items: [
                for (final y in widget.archive.rules.rateYears)
                  DropdownMenuItem(value: y, child: Text('$y')),
              ],
              onChanged: (v) {
                update(() {
                  year = v!;
                  knownMinimum = null;
                });
                loadSource();
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: scenario,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Fattispecie'),
              items: [
                for (final e in taxScenarios.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: Text(e.value, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: (v) => update(() => scenario = v!),
            ),
            const SizedBox(height: 12),
            input(
              'Categoria, se richiesta dal prospetto',
              set: (v) => update(() => category = v.trim().toUpperCase()),
              error: errors['category'],
            ),
            const SizedBox(height: 12),
            input(
              'Condizione comunale, se presente',
              set: (v) => update(() => localCase = v.trim().toLowerCase()),
              error: errors['condition'],
            ),
          ],
          if (widget.proposal?['mef_condition'] case final String detail)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.info_outline),
              title: Text(detail),
              subtitle: const Text(
                'Verifica quale riga si applica al tuo immobile.',
              ),
            ),
          if (widget.proposal?['mef_excerpt'] case final String excerpt)
            SelectableText(excerpt),
          if (widget.proposal?['regulation_status'] case final String status)
            Text('Regolamento · ${mefMessages[status] ?? status}'),
          if (widget.proposal?['regulation_excerpt'] case final String passage)
            SelectableText(
              'Passaggio rilevato con OCR, da verificare sul PDF\n$passage',
            ),
          if (localCase.isNotEmpty && widget.proposal != null) Text(localCase),
          if (conditions.isNotEmpty)
            Text(conditions.map((k) => fiscalFacts[k] ?? k).join(' · ')),
          if (comune != null)
            TextButton.icon(
              onPressed: () => openSource(prospectSource),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Apri il prospetto MEF'),
            ),
          if (regulationSource != null)
            TextButton.icon(
              onPressed: () => openSource(regulationSource),
              icon: const Icon(Icons.description_outlined),
              label: const Text('Apri il regolamento'),
            ),
          if (widget.proposal?['mef_status'] != null)
            TextButton.icon(
              onPressed: busy ? null : refreshMef,
              icon: const Icon(Icons.refresh),
              label: const Text('Aggiorna i documenti MEF'),
            ),
          if (widget.proposal != null && comune != null)
            OutlinedButton.icon(
              onPressed: busy ? null : municipalHelp,
              icon: const Icon(Icons.help_outline),
              label: const Text('Segnala o proponi regole'),
            ),
          if (officialRate case final int value)
            Text('Aliquota ufficiale ${percent(value)}%')
          else
            input(
              'Qual è l’aliquota in percentuale?',
              number: true,
              set: (v) => update(() => rate = v),
              error: errors['rate'],
              help: 'Per 10,6 per mille, scrivi 1,06.',
            ),
          const SizedBox(height: 12),
          if (knownMinimum case final Json saved)
            Text(
              (saved['minimum_cents'] as int) == 0
                  ? 'Nessuna soglia di versamento'
                  : 'Soglia annua ${euro(saved['minimum_cents'] as int)}${saved['inclusive'] == 1 ? ' inclusi' : ' esclusi'}',
            )
          else ...[
            DropdownButtonFormField<String>(
              initialValue: minimumChoice,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Qual è la soglia per l’intero anno?',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'entry',
                  child: Text('Il regolamento indica un importo'),
                ),
                DropdownMenuItem(
                  value: 'none',
                  child: Text('Ho verificato che non c’è una soglia'),
                ),
              ],
              onChanged: (v) => update(() => minimumChoice = v!),
            ),
            if (minimumChoice == 'entry') ...[
              const SizedBox(height: 12),
              input(
                'Soglia in euro',
                value: minimum,
                number: true,
                set: (v) => update(() => minimum = v),
                error: errors['minimum'],
                help: 'Per un minimo annuo di 12 euro, scrivi 12.',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: inclusive,
                title: const Text('Anche un debito pari alla soglia è escluso'),
                onChanged: (v) => update(() => inclusive = v == true),
              ),
            ],
          ],
          if (needsAdvanceRule)
            DropdownButtonFormField<String>(
              initialValue: deferAdvance == null
                  ? 'unknown'
                  : deferAdvance!
                  ? 'yes'
                  : 'no',
              decoration: InputDecoration(
                labelText: 'Si può rinviare l’acconto al saldo?',
                errorText: errors['advance'],
              ),
              isExpanded: true,
              items: const [
                DropdownMenuItem(
                  value: 'unknown',
                  child: Text('Da verificare'),
                ),
                DropdownMenuItem(
                  value: 'no',
                  child: Text('No, la soglia riguarda solo l’importo annuo'),
                ),
                DropdownMenuItem(
                  value: 'yes',
                  child: Text('Sì, per un acconto entro la soglia'),
                ),
              ],
              onChanged: (v) => update(
                () => deferAdvance = v == 'unknown' ? null : v == 'yes',
              ),
            ),
          const SizedBox(height: 12),
          if (officialReference == null)
            input(
              knownMinimum == null || needsAdvanceRule
                  ? 'Riferimento al regolamento'
                  : 'Riferimento al prospetto',
              set: (v) => update(() => source = v.trim()),
              error: errors['source'],
              help:
                  'Inserisci un articolo, gli estremi dell’atto o il collegamento al documento ufficiale.',
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: checked,
            title: const Text(
              'Ho verificato sulla fonte il dato che sto inserendo',
            ),
            onChanged: (v) => setState(() {
              checked = v == true;
              errors.remove('confirm');
            }),
          ),
          if (errors['confirm'] case final String message) fieldError(message),
        ],
      ),
    ),
    bottomNavigationBar: SafeArea(
      minimum: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Align(
        heightFactor: 1,
        child: FilledButton(
          onPressed: busy ? null : save,
          child: const Text('Salva aliquota'),
        ),
      ),
    ),
  );

  Widget fieldError(String message) => Text(
    message,
    style: TextStyle(color: Theme.of(context).colorScheme.error),
  );

  Future<void> municipalHelp() async {
    final code = comune!['code'] as String;
    final sources = <String>{
      '${mefIndex(year, code)}',
      for (final source in [prospectSource, regulationSource].nonNulls)
        if (Uri.tryParse(source.split(' · ').first)?.scheme == 'https')
          source.split(' · ').first,
    };
    final data = await Navigator.push<MunicipalContribution>(
      context,
      MaterialPageRoute(
        builder: (_) => MunicipalHelp(
          name: comune!['name'] as String,
          code: code,
          year: year,
          gaps: [
            if (widget.proposal?['mef_condition'] case final String reason)
              reason,
            if (widget.proposal?['mef_status'] case final String status)
              mefMessages[status] ?? 'Verifica la copertura della fattispecie.',
            if (knownMinimum == null) 'Soglia di versamento da verificare.',
            if (needsAdvanceRule)
              'Criterio di rinvio dell’acconto da verificare.',
            'Regole per ${taxScenarios[scenario] ?? scenario}.',
          ],
          sources: sources.toList(),
          bundle: widget.archive.bundle,
          allowSimulation: widget.onSimulation != null,
        ),
      ),
    );
    if (data != null && mounted) {
      widget.onSimulation?.call(data);
      Navigator.pop(context, true);
    }
  }

  Future<void> refreshMef() async {
    setState(() => busy = true);
    try {
      await widget.archive.mef.acquire(
        year,
        comune!['code'] as String,
        DateTime.now(),
        refresh: true,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) await showProblem(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> choose() async {
    final selected = await chooseComune(context, widget.archive);
    if (selected == null || !mounted) return;
    update(() {
      comune = selected;
      knownMinimum = null;
      minimum = '';
    });
    await loadSource();
  }

  Future<void> openSource(String? reference) async {
    final parsed = Uri.tryParse(reference?.split(' · ').first ?? '');
    final uri =
        parsed != null &&
            parsed.scheme == 'https' &&
            ['www1.finanze.gov.it', 'www.finanze.gov.it'].contains(parsed.host)
        ? parsed
        : mefIndex(year, comune!['code'] as String);
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // The address remains copyable without a browser.
    }
    if (mounted)
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Fonte ufficiale'),
          content: SelectableText(uri.toString()),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Chiudi'),
            ),
          ],
        ),
      );
  }

  Future<void> save() async {
    final r =
        officialRate ??
        decimal(rate.replaceFirst(RegExp(r'\s*%$'), ''), precision: 3);
    final m =
        knownMinimum?['minimum_cents'] as int? ??
        (minimumChoice == 'none' ? 0 : decimal(minimum));
    final (min, max) = switch (scenario) {
      'productive_d' => (760, 1140),
      'main_home' => (0, 680),
      'rural' => (0, 100),
      'farmland' => (0, 1060),
      _ => (0, 1140),
    };
    final reference = [
      if (officialReference != null) officialReference!,
      if (source.isNotEmpty) source,
    ].join(' · ');
    setState(() {
      errors.clear();
      if (comune == null) errors['comune'] = 'Scegli il Comune dell’immobile.';
      if (r == null || r < min || r > max)
        errors['rate'] =
            'Inserisci una percentuale tra ${percent(min)}% e ${percent(max)}%.';
      if (m == null ||
          m > 4294967295 ||
          (m == 0 && knownMinimum == null && minimumChoice == 'entry')) {
        errors['minimum'] =
            'Inserisci la soglia in euro o indica che il regolamento non ne prevede una.';
      }
      if (reference.isEmpty)
        errors['source'] = 'Indica la fonte ufficiale che hai consultato.';
      if (!checked)
        errors['confirm'] = 'Conferma di aver verificato il dato inserito.';
      if (needsAdvanceRule && deferAdvance == null)
        errors['advance'] = 'Verifica se il regolamento ammette il rinvio.';
      if (category.isNotEmpty &&
          !RegExp(r'^[A-E]/\d{1,2}$').hasMatch(category)) {
        errors['category'] =
            'Inserisci la categoria come in visura, ad esempio C/2.';
      }
      if (localCase.length > 120)
        errors['condition'] = 'Usa un riferimento breve alla condizione.';
    });
    if (errors.isNotEmpty) return;
    setState(() => busy = true);
    try {
      await widget.archive.saveManual(
        year: year,
        comune: comune!['code'] as String,
        scenario: scenario,
        category: category,
        conditions: {
          ...conditions,
          if (localCase.isNotEmpty) 'local_special',
        }.toList(),
        localCase: localCase,
        rate: r!,
        minimum: m!,
        inclusive: knownMinimum == null
            ? inclusive
            : knownMinimum!['inclusive'] == 1,
        deferAdvance: deferAdvance,
        source: reference,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class ActualPayment extends StatefulWidget {
  const ActualPayment(this.archive, this.year, {super.key, this.people});
  final Archive archive;
  final int year;
  final List<Json>? people;
  @override
  State<ActualPayment> createState() => _ActualPaymentState();
}

class _ActualPaymentState extends State<ActualPayment> {
  late final Future<List<Json>> people = widget.people == null
      ? widget.archive.people()
      : Future.value(widget.people);
  late int year = widget.year;
  late String? person = widget.people?.length == 1
      ? widget.people!.single['id'] as String
      : null;
  Json? comune;
  String? tributo;
  String phase = 'acconto', amount = '', receipt = '';
  DateTime? date;
  bool isSettlement = false;
  String principal = '', penalty = '', interest = '';
  bool busy = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Versamento già effettuato')),
    body: PageBody(
      title: 'Cosa riporta la quietanza?',
      caption: 'Inserisci una riga F24 alla volta.',
      child: Panel(
        children: [
          FutureBuilder(
            future: people,
            builder: (_, snap) => OutlinedButton.icon(
              onPressed: busy ? null : pickPerson,
              label: Text(
                personName(
                  snap.data?.where((p) => p['id'] == person).firstOrNull,
                ),
              ),
              icon: const Icon(Icons.person_search_outlined),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton(
            onPressed: choose,
            child: Text(comune?['name'] as String? ?? 'Scegli il Comune'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: tributo,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Codice tributo'),
            items: [
              for (final e in imuTributes.entries)
                DropdownMenuItem(
                  value: e.key,
                  child: Text('${e.key} · ${e.value}'),
                ),
            ],
            onChanged: (v) => setState(() => tributo = v),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  initialValue: year,
                  decoration: const InputDecoration(labelText: 'Anno'),
                  items: [
                    for (final y in widget.archive.rules.years)
                      DropdownMenuItem(value: y, child: Text('$y')),
                  ],
                  onChanged: (v) => setState(() => year = v!),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: phase,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Rata'),
                  items: [
                    for (final n in ['acconto', 'saldo', 'annual'])
                      DropdownMenuItem(value: n, child: Text(phaseLabel(n))),
                  ],
                  onChanged: (v) => setState(() => phase = v!),
                ),
              ),
            ],
          ),
          ListTile(
            leading: const Icon(Icons.event_outlined),
            title: const Text('Data effettiva'),
            subtitle: Text(
              displayDate(
                date == null ? null : civil(date!),
                empty: 'Scegli la data',
              ),
            ),
            onTap: chooseDate,
          ),
          input(
            'Importo effettivo in euro',
            number: true,
            set: (v) => amount = v,
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: isSettlement,
            title: const Text('La quietanza indica un ravvedimento'),
            subtitle: const Text(
              'Usa gli importi documentati del capitale, della sanzione e degli interessi.',
            ),
            onChanged: busy
                ? null
                : (v) => setState(() => isSettlement = v == true),
          ),
          if (isSettlement) ...[
            input('Capitale in euro', number: true, set: (v) => principal = v),
            input('Sanzione in euro', number: true, set: (v) => penalty = v),
            input('Interessi in euro', number: true, set: (v) => interest = v),
          ],
          const SizedBox(height: 12),
          input(
            isSettlement
                ? 'Riferimento quietanza'
                : 'Riferimento quietanza (facoltativo)',
            set: (v) => receipt = v.trim(),
          ),
        ],
      ),
      action: FilledButton(
        onPressed: busy ? null : save,
        child: const Text('Registra'),
      ),
    ),
  );

  Future<void> pickPerson() async {
    final row = await choosePerson(
      context,
      widget.archive,
      people: widget.people,
    );
    if (row != null && mounted) setState(() => person = row['id'] as String);
  }

  Future<void> choose() async {
    final item = await chooseComune(context, widget.archive);
    if (item != null && mounted) setState(() => comune = item);
  }

  Future<void> chooseDate() async {
    final value = await askDate(
      context,
      'Data effettiva',
      date == null ? null : civil(date!),
      first: DateTime(2020),
      last: DateUtils.dateOnly(DateTime.now()),
    );
    if (value != null && mounted) setState(() => date = DateTime.parse(value));
  }

  Future<void> save() async {
    final cents = decimal(amount);
    if (person == null ||
        comune == null ||
        tributo == null ||
        date == null ||
        cents == null ||
        cents <= 0) {
      await showProblem(
        context,
        StateError(
          'Completa persona, Comune, tributo, data e importo effettivo.',
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      await widget.archive.saveActualPayment(
        persona: person!,
        year: year,
        comune: comune!['code'] as String,
        tributo: tributo!,
        cents: cents,
        date: date!,
        phase: phase,
        receipt: receipt,
        settlement: !isSettlement
            ? null
            : {
                'date': civil(date!),
                'payment_total_cents': cents,
                'principal_cents': decimal(principal) ?? 0,
                'penalty_cents': decimal(penalty) ?? -1,
                'interest_cents': decimal(interest) ?? -1,
              },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

class History extends StatefulWidget {
  const History(this.archive, {super.key});
  final Archive archive;
  @override
  State<History> createState() => _HistoryState();
}

class _HistoryState extends State<History> {
  String summary(Json calcolo) {
    final parts = [
      phaseLabel(calcolo['phase'] as String),
      displayDate((calcolo['created'] as String).substring(0, 10)),
    ];
    try {
      final result = jsonDecode(calcolo['result'] as String) as Json;
      if (isImuSimulation(result)) {
        parts.add('Simulazione');
      } else if (result['detail_version'] == 1) {
        parts.add('Calcolo storico');
      }
      if (result['advance_mode'] case final String mode) {
        if (result['ordinary_balance_total_cents'] case final int value) {
          parts.add('Saldo ordinario ${euro(value)}');
        }
        if ((result['rows'] as List? ?? const []).cast<Json>().any(
          (row) => (row['assumed_advance_cents'] as int? ?? 0) > 0,
        )) {
          parts.add('Acconto assunto come versato');
        } else if (advanceModes[mode] case final String label) {
          parts.add(label);
        }
      }
    } on FormatException {
      // Preserve the history even if an old result cannot be previewed.
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Storico',
    caption: 'Riapri i calcoli e registra ciò che hai pagato.',
    action: OutlinedButton.icon(
      onPressed: () => openBatchF24(context, widget.archive),
      icon: const Icon(Icons.folder_zip_outlined),
      label: const Text('Esporta F24 per gruppo'),
    ),
    child: FutureBuilder(
      future: widget.archive.history(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Text('Impossibile leggere lo storico.');
        if (!snapshot.hasData) return const LinearProgressIndicator();
        final rows = snapshot.data!;
        return Panel(
          children: rows.isEmpty
              ? [const Text('I calcoli salvati compariranno qui.')]
              : [
                  for (final c in rows)
                    ListTile(
                      leading: const Icon(Icons.receipt_long_outlined),
                      title: Text('${c['first']} ${c['last']} · ${c['year']}'),
                      subtitle: Text(summary(c)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => open(c),
                    ),
                ],
        );
      },
    ),
  );
  Future<void> open(Json c) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => CalculationDetail(widget.archive, c)),
    );
    if (mounted) setState(() {});
  }
}

class CalculationDetail extends StatefulWidget {
  const CalculationDetail(this.archive, this.calc, {super.key});
  final Archive archive;
  final Json calc;
  @override
  State<CalculationDetail> createState() => _CalculationDetailState();
}

class _CalculationDetailState extends State<CalculationDetail> {
  late final result = jsonDecode(widget.calc['result'] as String) as Json;
  late final snapshot = jsonDecode(widget.calc['request'] as String) as Json;
  late Json detailResult = result;
  late CalculationReport report = CalculationReport(detailResult, snapshot);
  final expandedProperties = <ReportProperty>{};
  late final rows = (result['rows'] as List).cast<Json>();
  late final f24Rows = rows.where((r) => r['payment_line'] == true).toList();
  bool get saldo => result['operation'] == 'saldo';
  String? get advanceMode => result['advance_mode'] as String?;
  int? get mainAmount =>
      saldo && result.containsKey('ordinary_balance_total_cents')
      ? result['ordinary_balance_total_cents'] as int?
      : result['remaining_cents'] as int;
  bool get fiscalReady => verified && !registered;
  bool get historicalAssessment =>
      (snapshot['input'] as Json)['revised_assessment'] != true;
  bool get provisional => isImuSimulation(result);
  int get payable =>
      (result['payment_total_cents'] ?? result['remaining_cents']) as int;
  bool busy = false;
  bool registered = false;
  bool verified = false;
  late bool unpaid = widget.calc['unpaid_confirmed'] != null;

  @override
  void initState() {
    super.initState();
    if (result['payment_candidate'] == true &&
        f24Rows.isNotEmpty &&
        result['as_of'] == civil(DateTime.now()))
      verifyF24();
  }

  Future<void> verifyF24() async {
    try {
      final current = await f24IsCurrent();
      if (mounted) setState(() => verified = current);
    } catch (_) {
      if (mounted) setState(() => verified = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Calcolo salvato'),
      actions: [
        PopupMenuButton<String>(
          tooltip: 'Altre azioni',
          enabled: !busy,
          onSelected: (choice) => switch (choice) {
            'summary' => document(false),
            'details' => document(false, includeDetails: true),
            'preview' => document(true),
            _ => changeAdvanceMode(),
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
              value: 'summary',
              child: Text('Esporta riepilogo PDF'),
            ),
            const PopupMenuItem(
              value: 'details',
              child: Text('Esporta PDF con formule e fonti'),
            ),
            if ((result['remaining_cents'] as int) > 0)
              const PopupMenuItem(
                value: 'preview',
                child: Text('Anteprima F24'),
              ),
            if (saldo)
              const PopupMenuItem(
                value: 'advance',
                child: Text('Cambia modalità dell’acconto'),
              ),
          ],
        ),
      ],
    ),
    body: PageBody(
      title: fiscalReady
          ? 'Da versare ${euro(payable)}'
          : mainAmount == null
          ? 'Saldo da verificare'
          : euro(mainAmount!),
      caption:
          '${saldo ? 'Saldo ordinario' : phaseLabel(result['operation'] as String)} ${result['year']} · situazione al ${displayDate(result['as_of'] as String?)}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (provisional)
            ListTile(
              title: const Text('Simulazione'),
              subtitle: Text(
                result['simulation_only'] == true
                    ? 'La liquidazione usa un contributo comunale da revisionare.'
                    : result['fiscal_recovery_pending'] == true
                    ? 'Ripristina il pacchetto fiscale ufficiale e ricalcola.'
                    : 'Il pagamento richiede la verifica dei documenti MEF dopo il termine di pubblicazione.',
              ),
            )
          else if (historicalAssessment)
            ListTile(
              title: const Text('Calcolo storico'),
              subtitle: const Text(
                'Per esportare un nuovo F24 pagabile, esegui di nuovo il calcolo.',
              ),
              trailing: TextButton(
                onPressed: busy ? null : refreshCalculation,
                child: const Text('Ricalcola'),
              ),
            ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (fiscalReady) ...[
                FilledButton.icon(
                  onPressed: busy ? null : officialDocument,
                  icon: const Icon(Icons.picture_as_pdf_outlined),
                  label: const Text('Genera F24'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : telematicDocument,
                  icon: const Icon(Icons.file_upload_outlined),
                  label: const Text('Esporta F24A0'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : copyF24,
                  icon: const Icon(Icons.copy),
                  label: const Text('Copia righi F24'),
                ),
              ],
              if (rows.isNotEmpty)
                OutlinedButton(
                  onPressed: busy ? null : payment,
                  child: const Text('Registra versamento'),
                ),
            ],
          ),
          if (registered)
            const ListTile(
              leading: Icon(Icons.check_circle_outline),
              title: Text('Versamento registrato'),
              subtitle: Text(
                'Esegui un nuovo calcolo per aggiornare il residuo.',
              ),
            )
          else if (advanceMode case final String mode
              when advanceModes[mode] != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                rows.any(
                      (row) => (row['assumed_advance_cents'] as int? ?? 0) > 0,
                    )
                    ? 'Acconto assunto come versato nel calcolo'
                    : advanceModes[mode]!,
              ),
            ),
          const SizedBox(height: 16),
          _propertySummary(context),
          if (report.f24Rows.isNotEmpty) ...[
            const SizedBox(height: 16),
            _f24Summary(context),
          ] else if (result['operation'] != 'annual' &&
              (result['remaining_cents'] as int) > 0)
            const ListTile(
              title: Text('F24 non disponibile'),
              subtitle: Text(
                'Verifica la scadenza, i versamenti e le eventuali condizioni da completare.',
              ),
            ),
          if (rows.any(
                (row) =>
                    row[saldo ? 'balance_reconciled' : 'advance_reconciled'] ==
                    false,
              ) &&
              result['operation'] != 'annual')
            const ListTile(
              title: Text('Riconcilia i versamenti della rata'),
              subtitle: Text(
                'Registra dalla quietanza gli importi di capitale, sanzioni e interessi per determinare il debito.',
              ),
            ),
          if (result['threshold_diagnostic'] case final Json issue)
            ListTile(
              title: const Text('Verifica la soglia dell’acconto'),
              subtitle: const Text(
                'Controlla se il regolamento consente di rinviare la prima rata al saldo.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => priorRate(issue),
            ),
          if (result['prior_rate_diagnostic'] case final Json issue)
            ListTile(
              title: Text(
                issue['condition'] != null
                    ? 'Completa le condizioni per l’acconto'
                    : 'Completa le aliquote dell’acconto',
              ),
              subtitle: Text(
                (issue['rate'] as Json?)?['mef_condition'] as String? ??
                    'I righi F24 richiedono la verifica dell’acconto.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => priorRate(issue),
            ),
          if (!historicalAssessment && !provisional)
            for (final row in rows) ...[
              if (row['assessment_verified'] == true &&
                  row['advance_reconciled'] == true &&
                  (row['advance_outstanding_cents'] as int? ?? 0) > 0)
                ListTile(
                  title: Text(
                    'Regolarizza acconto ${row['comune']} / ${row['tributo']}',
                  ),
                  onTap: () => openRavvedimento(row, 'acconto'),
                ),
              if (row['assessment_verified'] == true &&
                  row['balance_reconciled'] == true &&
                  (row['ordinary_balance_cents'] as int? ?? 0) > 0 &&
                  civil(
                        DateTime.now(),
                      ).compareTo(FiscalRules.calculationDeadline(result)) >
                      0)
                ListTile(
                  title: Text(
                    'Regolarizza saldo ${row['comune']} / ${row['tributo']}',
                  ),
                  onTap: () => openRavvedimento(row, 'saldo'),
                ),
            ],
          _references(),
          FutureBuilder(
            future: widget.archive.documents(widget.calc['id'] as String),
            builder: (context, snap) {
              if (!snap.hasData || snap.data!.isEmpty)
                return const SizedBox.shrink();
              return ExpansionTile(
                title: const Text('PDF salvati'),
                children: [
                  for (final doc in snap.data!)
                    ListTile(
                      title: Text(switch (doc['kind']) {
                        'f24_preview' => 'Anteprima F24',
                        'f24_official' => 'F24 ufficiale',
                        _ => 'Riepilogo del calcolo',
                      }),
                      subtitle: Text(doc['created'] as String),
                      trailing: const Icon(Icons.download_outlined),
                      onTap: () => exportPdf(
                        doc['pdf'],
                        documentName(
                          doc['kind'] as String,
                          snapshot['identity'] as Json,
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  Widget _propertySummary(BuildContext context) => Panel(
    children: [
      Text(
        'Importi per immobile',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 4),
      const Text('Importi in euro'),
      const SizedBox(height: 8),
      const ResultGrid(headings: reportColumns, rows: []),
      for (final property in report.properties) ...[
        ResultGrid(
          headings: reportColumns,
          showHeadings: false,
          rows: [
            for (final (index, row) in property.rows.indexed)
              reportCells(row, _propertyTitle(property, row, index == 0)),
          ],
        ),
        if (expandedProperties.contains(property))
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final period in property.periods) ...[
                  Text(
                    period.title,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                  ResultGrid(
                    headings: const ['Dato', 'Valore'],
                    showHeadings: false,
                    numericFrom: 2,
                    rows: [
                      for (final fact in period.facts)
                        [Text(fact.label), SelectableText(fact.value)],
                    ],
                  ),
                ],
              ],
            ),
          ),
        const Divider(height: 1),
      ],
      for (final row in report.adjustments)
        ResultGrid(
          headings: reportColumns,
          showHeadings: false,
          rows: [
            reportCells(
              row,
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row.name),
                  if (row.municipality != null) Text(row.municipality!),
                  if (row.note != null) Text(row.note!),
                ],
              ),
            ),
          ],
        ),
      if (report.adjustments.isNotEmpty)
        const Text(CalculationReport.adjustmentNote),
      const Divider(),
      ResultGrid(
        headings: reportColumns,
        showHeadings: false,
        rows: [
          [
            const Text('Totale', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox.shrink(),
            reportCell(report.totals.advance),
            reportCell(report.totals.balance),
            reportCell(report.totals.annual),
          ],
        ],
      ),
      if (report.accontoNote case final String note) Text(note),
      if ([
        report.totals.advance,
        report.totals.balance,
        report.totals.annual,
      ].contains(null))
        const Text(CalculationReport.missingNote),
      if (!report.complete) ...[
        const Text(CalculationReport.legacyNotice),
        if (snapshot['input'] is Json)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: busy ? null : regenerateDetail,
              icon: const Icon(Icons.refresh),
              label: const Text('Rigenera dettaglio dagli input originali'),
            ),
          ),
      ],
    ],
  );

  Widget _propertyTitle(ReportProperty property, ReportRow row, bool first) =>
      Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (first && property.periods.isNotEmpty)
            TextButton(
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                alignment: Alignment.centerLeft,
              ),
              onPressed: () => setState(() {
                if (!expandedProperties.remove(property))
                  expandedProperties.add(property);
              }),
              child: Row(
                children: [
                  Expanded(child: Text(row.name)),
                  Icon(
                    expandedProperties.contains(property)
                        ? Icons.expand_less
                        : Icons.expand_more,
                    size: 18,
                  ),
                ],
              ),
            )
          else if (first)
            Text(row.name, style: const TextStyle(fontWeight: FontWeight.w600)),
          if (row.municipality case final String town)
            Text(town, style: Theme.of(context).textTheme.bodySmall),
          if (row.note case final String note)
            Text(note, style: Theme.of(context).textTheme.bodySmall),
        ],
      );

  Widget _f24Summary(BuildContext context) => Panel(
    children: [
      Text(
        fiscalReady
            ? 'Righi F24 da riportare'
            : 'Righi F24 del calcolo salvato',
        style: Theme.of(context).textTheme.titleLarge,
      ),
      const SizedBox(height: 8),
      ResultGrid(
        headings: const [
          'Comune',
          'Tributo',
          'Immobili',
          'Detrazione',
          'A debito',
        ],
        rows: [
          for (final row in report.f24Rows)
            [
              Text(
                (snapshot['municipalities'] as Json?)?[row['comune']]
                        as String? ??
                    row['comune'] as String,
              ),
              Text(row['tributo'] as String),
              Text('${row['count']}'),
              reportCell(row['deduction_cents'] as int? ?? 0),
              reportCell(row['payment_cents'] as int),
            ],
        ],
      ),
      const Divider(),
      Text('Totale a debito ${euro(payable)}', textAlign: TextAlign.right),
      if (fiscalReady)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Confermo che questo F24 è ancora da pagare'),
          value: unpaid,
          onChanged: busy ? null : (value) => confirmUnpaid(value == true),
        )
      else
        const Padding(
          padding: EdgeInsets.only(top: 8),
          child: Text(
            'Per generare un F24 pagabile, verifica la scadenza e aggiorna il calcolo.',
          ),
        ),
    ],
  );

  Widget _references() => ExpansionTile(
    title: const Text('Liquidazione, fonti e riferimenti'),
    children: [
      for (final (row, facts) in report.settlements)
        ExpansionTile(
          title: Text('${row.name} / ${row.tribute}'),
          children: [
            ResultGrid(
              headings: reportColumns,
              rows: [reportCells(row, Text(row.name))],
            ),
            for (final fact in facts)
              ListTile(title: Text(fact.label), trailing: Text(fact.value)),
          ],
        ),
      for (final source in report.sources)
        ListTile(
          dense: true,
          title: Text(source.label),
          subtitle: source.reference == null ? null : Text(source.reference!),
          trailing: source.link == null ? null : const Icon(Icons.open_in_new),
          onTap: source.link == null
              ? null
              : () => launchUrl(
                  source.link!,
                  mode: LaunchMode.externalApplication,
                ),
        ),
    ],
  );

  Future<void> regenerateDetail() async {
    setState(() => busy = true);
    try {
      final original = snapshot['input'] as Json;
      final rebuilt = await engine('calculate', original);
      final originalRows = (result['rows'] as List).cast<Json>();
      final candidateRows = {
        for (final row in (rebuilt['rows'] as List? ?? const []).cast<Json>())
          row['key']: row,
      };
      if (rebuilt['status'] != 'ok' ||
          rebuilt['input_digest'] != result['input_digest'] ||
          rebuilt['remaining_cents'] != result['remaining_cents'] ||
          candidateRows.length != originalRows.length ||
          originalRows.any(
            (row) => row.entries.any(
              (field) =>
                  jsonEncode(field.value) !=
                  jsonEncode(candidateRows[row['key']]?[field.key]),
            ),
          )) {
        throw StateError(
          'Il motore non può ricostruire il dettaglio con gli input e gli importi originali.',
        );
      }
      if (!mounted) return;
      setState(() {
        detailResult = {
          ...result,
          'detail_version': rebuilt['detail_version'],
          'trace': rebuilt['trace'],
          'rows': [
            for (final row in originalRows)
              {...row, 'settlement': candidateRows[row['key']]?['settlement']},
          ],
        };
        report = CalculationReport(detailResult, snapshot);
        expandedProperties.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Dettaglio ricostruito dagli input originali.'),
        ),
      );
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String documentName(String kind, Json person) => exportName(
    switch (kind) {
      'f24_official' => 'F24',
      'f24_preview' => 'Anteprima_F24',
      _ => 'Dettaglio_IMU',
    },
    personFileLabel(person),
    result['year'] as int,
    result['operation'] as String?,
    'pdf',
  );

  Future<void> confirmUnpaid(bool value) async {
    try {
      if (value && !await f24IsCurrent()) {
        throw StateError(
          'Aggiorna il calcolo prima di confermare lo stato del pagamento.',
        );
      }
      await widget.archive.setF24Unpaid(widget.calc['id'] as String, value);
      if (mounted) setState(() => unpaid = value);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    }
  }

  Future<void> changeAdvanceMode() async {
    var choice = advanceMode ?? 'actual';
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          title: const Text('Come hai versato l’acconto?'),
          content: SizedBox(
            width: 440,
            child: AdvanceModeInput(
              value: choice,
              changed: (value) => update(() => choice = value),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annulla'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, choice),
              child: const Text('Ricalcola saldo'),
            ),
          ],
        ),
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => busy = true);
    try {
      final current = await recalculate(advanceMode: selected);
      if (current != null && mounted) {
        Navigator.pushReplacement<void, void>(
          context,
          MaterialPageRoute(
            builder: (_) => CalculationDetail(widget.archive, current),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> priorRate(Json issue) async {
    if (issue['condition'] case final String condition) {
      final asset = (await widget.archive.properties())
          .where((p) => p['id'] == issue['asset'])
          .firstOrNull;
      if (asset == null || !mounted) return;
      final year = result['year'] as int;
      final items = (await widget.archive.titles(asset['id'] as String))
          .where(
            (t) =>
                t['persona'] == widget.calc['persona'] &&
                (t['valid_from'] as String).compareTo('$year-07-01') < 0 &&
                ((t['valid_to'] as String?) ?? '$year-07-01').compareTo(
                      '$year-01-01',
                    ) >
                    0,
          )
          .toList();
      if (!mounted) return;
      final changed = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) => items.length == 1
              ? HoldingWizard(
                  widget.archive,
                  asset: asset,
                  previous: items.single,
                  taxYear: year,
                  entryStep: 4,
                  fiscalCondition: condition,
                )
              : HoldingDetail(widget.archive, asset),
        ),
      );
      if (changed == true && mounted) await refreshCalculation();
      return;
    }
    final rate = <String, dynamic>{
      ...issue['rate'] as Json,
      if (issue['code'] == 'advance_threshold_review') 'threshold_review': true,
    };
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            ManualRate(widget.archive, rate['year'] as int, proposal: rate),
      ),
    );
    if (saved == true && mounted) {
      final current = await recalculate();
      if (current != null && mounted)
        await Navigator.pushReplacement<void, void>(
          context,
          MaterialPageRoute(
            builder: (_) => CalculationDetail(widget.archive, current),
          ),
        );
    }
  }

  Future<Json?> recalculate({String? advanceMode}) async {
    final snapshot = jsonDecode(widget.calc['request'] as String) as Json;
    final previous = snapshot['input'] as Json;
    final (request, fresh) = await calculateWithMef(
      widget.archive,
      widget.calc['persona'] as String,
      widget.calc['year'] as int,
      widget.calc['phase'] as String,
      true,
      DateTime.now(),
      advanceMode != null || previous['payments_confirmed'] == true,
      {},
      advanceMode: advanceMode ?? previous['advance_mode'] as String?,
    );
    if (fresh['status'] != 'ok') {
      if (mounted)
        await showProblem(
          context,
          StateError(
            diagnostics[(fresh['diagnostic'] as Json)['code']] ??
                'Completa i dati del calcolo.',
          ),
        );
      return null;
    }
    return widget.archive.saveCalculation(request, fresh);
  }

  Future<void> refreshCalculation() async {
    setState(() => busy = true);
    try {
      final current = await recalculate();
      if (current != null && mounted) {
        await Navigator.pushReplacement<void, void>(
          context,
          MaterialPageRoute(
            builder: (_) => CalculationDetail(widget.archive, current),
          ),
        );
      }
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String f24Text(Json row) => f24Line(row);

  Future<void> openRavvedimento(Json row, String installment) async {
    final advance = installment == 'acconto';
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => Ravvedimento(
          widget.archive,
          proposal: {
            ...row,
            'persona': widget.calc['persona'],
            'calculation_id': widget.calc['id'],
            'phase': installment,
            'due_cents': advance
                ? row['advance_cents']
                : row['saldo_due_cents'],
            if (advance) 'count': row['advance_count'] ?? row['count'],
            if (advance) 'deduction_cents': row['advance_deduction_cents'] ?? 0,
          },
        ),
      ),
    );
    if (saved == true && mounted) setState(() => registered = true);
  }

  Future<bool> f24IsCurrent() async =>
      (await widget.archive.currentCalculation(
        widget.calc,
        asOf: DateTime.now(),
      ))?['payment_candidate'] ==
      true;

  Future<void> copyF24() async {
    setState(() => busy = true);
    try {
      if (!await f24IsCurrent()) {
        if (mounted) setState(() => verified = false);
        throw StateError(
          'Il prospetto non è più attuale. Apri Calcolo e conferma di nuovo dati e versamenti.',
        );
      }
      final content = f24Rows.map(f24Text).join('\n\n');
      await Clipboard.setData(
        ClipboardData(text: '$content\n\nTotale a debito ${euro(payable)}'),
      );
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Righi F24 copiati.')));
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> officialDocument() async {
    setState(() => busy = true);
    try {
      if (!await f24IsCurrent())
        throw StateError('Ricalcola l’IMU con i dati e i versamenti correnti.');
      if (!mounted) return;
      final person = await personForF24(
        context,
        widget.archive,
        widget.calc['persona'] as String,
        IdentityUse.pdf,
      );
      if (person == null || !mounted) return;
      final qr = await widget.archive.f24QrEnabled();
      final bytes = await officialF24([(result, person)], qr: qr);
      if (!await f24IsCurrent())
        throw StateError('Il calcolo è cambiato. Aggiorna il saldo.');
      await widget.archive.saveDocument(
        widget.calc['id'] as String,
        'f24_official',
        officialF24Version,
        bytes,
      );
      await exportPdf(bytes, documentName('f24_official', person));
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> telematicDocument() async {
    setState(() => busy = true);
    try {
      if (!await f24IsCurrent())
        throw StateError('Aggiorna il calcolo prima di esportare il file.');
      final id = widget.calc['persona'] as String;
      if (!mounted) return;
      final person = await personForF24(
        context,
        widget.archive,
        id,
        IdentityUse.telematic,
      );
      if (person == null || !mounted) return;
      final accounts = (await widget.archive.bankAccounts(
        id,
      )).where((a) => (a['iban'] as String).startsWith('IT')).toList();
      if (!mounted) return;
      await saveTelematicF24(
        context,
        result,
        person,
        DateTime.parse(result['as_of'] as String),
        accounts: accounts,
        isCurrent: f24IsCurrent,
      );
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> document(bool preview, {bool includeDetails = false}) async {
    setState(() => busy = true);
    try {
      final who = snapshot['identity'] as Json;
      final bytes = preview
          ? await f24Preview(result, who)
          : await analytical(
              detailResult,
              snapshot,
              includeDetails: includeDetails,
            );
      final kind = preview ? 'f24_preview' : 'prospetto';
      await widget.archive.saveDocument(
        widget.calc['id'] as String,
        kind,
        preview ? f24Version : 'riepilogo-2',
        bytes,
      );
      await exportPdf(bytes, documentName(kind, who));
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> payment() async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) => _Payment(widget.archive, widget.calc, rows),
    );
    if (saved == true && mounted) setState(() => registered = true);
  }
}

class _Payment extends StatefulWidget {
  const _Payment(this.archive, this.calc, this.rows);
  final Archive archive;
  final Json calc;
  final List<Json> rows;
  @override
  State<_Payment> createState() => _PaymentState();
}

class _PaymentState extends State<_Payment> {
  late String row = widget.rows.first['key'] as String;
  late String phase = widget.calc['phase'] == 'saldo' ? 'saldo' : 'acconto';
  DateTime date = DateTime.now();
  String amount = '', receipt = '';
  bool busy = false;
  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Quanto hai già pagato?'),
    content: SizedBox(
      width: 420,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: row,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Riga del versamento',
              ),
              items: [
                for (final r in widget.rows)
                  DropdownMenuItem(
                    value: r['key'] as String,
                    child: Text('${r['comune']} · ${r['tributo']}'),
                  ),
              ],
              onChanged: (v) => row = v!,
            ),
            DropdownButtonFormField<String>(
              initialValue: phase,
              decoration: const InputDecoration(labelText: 'Rata pagata'),
              items: [
                for (final x in ['acconto', 'saldo', 'annual'])
                  DropdownMenuItem(value: x, child: Text(phaseLabel(x))),
              ],
              onChanged: (v) => phase = v!,
            ),
            input(
              'Importo effettivo in euro',
              number: true,
              set: (v) => amount = v,
            ),
            input(
              'Riferimento quietanza (facoltativo)',
              set: (v) => receipt = v.trim(),
            ),
            ListTile(
              title: const Text('Data effettiva'),
              subtitle: Text(displayDate(civil(date))),
              onTap: chooseDate,
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: busy ? null : () => Navigator.pop(context),
        child: const Text('Annulla'),
      ),
      FilledButton(
        onPressed: busy ? null : save,
        child: const Text('Registra'),
      ),
    ],
  );
  Future<void> chooseDate() async {
    final value = await askDate(
      context,
      'Data effettiva',
      civil(date),
      first: DateTime(2020),
      last: DateUtils.dateOnly(DateTime.now()),
    );
    if (value != null && mounted) setState(() => date = DateTime.parse(value));
  }

  Future<void> save() async {
    final cents = decimal(amount);
    if (cents == null || cents <= 0) {
      await showProblem(context, StateError('Inserisci un importo positivo.'));
      return;
    }
    setState(() => busy = true);
    try {
      await widget.archive.savePayment(
        widget.calc,
        widget.rows.firstWhere((r) => r['key'] == row),
        cents,
        date,
        phase,
        receipt,
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
