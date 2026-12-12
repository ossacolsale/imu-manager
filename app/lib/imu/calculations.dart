import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import '../assets/holdings.dart';
import '../native/engine.dart';
import '../reports/documents.dart';
import '../reports/f24.dart';
import '../people/people.dart';
import '../storage/db.dart';
import 'presentation.dart';
import '../people/picker.dart';
import 'civil_input.dart';
import 'mef.dart';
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
  'missing_rate': 'Manca un’aliquota per la fattispecie locale.',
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

int defaultYear(DateTime now) => now.year >= 2026 ? 2026 : 2025;
String defaultPhase(DateTime now) =>
    now.year > 2026 || now.month > 6 || (now.month == 6 && now.day > 16)
    ? 'saldo'
    : 'acconto';

class Calculate extends StatefulWidget {
  const Calculate(this.archive, {super.key});
  final Archive archive;
  @override
  State<Calculate> createState() => _CalculateState();
}

class _CalculateState extends State<Calculate> {
  late int year = defaultYear(DateTime.now());
  late String phase = defaultPhase(DateTime.now());
  String? subject;
  String? subjectLabel;
  bool get groupSelected => subject?.startsWith("group:") == true;
  bool complete = false;
  bool paymentsConfirmed = false;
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
            items: const [
              DropdownMenuItem(value: 2026, child: Text('2026')),
              DropdownMenuItem(value: 2025, child: Text('2025')),
            ],
            onChanged: (v) => setState(() => year = v!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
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
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: paymentsConfirmed,
                      title: const Text(
                        'Confermo che i versamenti elencati sono completi.',
                      ),
                      onChanged: busy
                          ? null
                          : (v) =>
                                setState(() => paymentsConfirmed = v == true),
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
          for (final outcome in outcomes) ...[
            const Divider(),
            if (outcome['saved'] != null)
              ListTile(
                title: Text(outcome['name'] as String),
                subtitle: Text(euro(outcome['remaining'] as int)),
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
    if (d['rate'] case final Json rate) {
      final result = await Navigator.push<bool>(
        context,
        MaterialPageRoute(
          builder: (_) =>
              ManualRate(widget.archive, rate['year'] as int, proposal: rate),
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
            paymentsConfirmed,
            attempts,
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
              'remaining': result['remaining_cents'],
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
  Map<(int, String), Json> attempts,
) async {
  var request = await archive.assemble(
    id,
    year,
    phase,
    complete,
    date,
    paymentsConfirmed: paymentsConfirmed,
  );
  var result = await engine('calculate', request);
  while (true) {
    final issue = result['diagnostic'] ?? result['prior_rate_diagnostic'];
    if (issue is! Json) break;
    if (!['missing_rate', 'missing_previous_rate'].contains(issue['code']) ||
        issue['rate'] is! Json)
      break;
    final rate = issue['rate'] as Json;
    final key = (rate['year'] as int, rate['comune'] as String);
    final already = attempts.containsKey(key);
    final mef = attempts[key] ??= await archive.mef.acquire(
      key.$1,
      key.$2,
      date,
    );
    final rates = mef['rates'] as Json?;
    final value = rate['local_case'] == null
        ? rates?.entries
              .where((e) => e.key == rate['scenario'])
              .firstOrNull
              ?.value
        : null;
    final minimum = await archive.municipalityMinimum(key.$1, key.$2);
    if (!already && value != null && minimum != null) {
      request = await archive.assemble(
        id,
        year,
        phase,
        complete,
        date,
        paymentsConfirmed: paymentsConfirmed,
      );
      result = await engine('calculate', request);
      continue;
    }
    rate['mef_status'] = value != null && minimum == null
        ? 'minimum'
        : mef['rates'] != null
        ? 'interpretation'
        : mef['status'];
    rate['mef_source'] = mef['source'] ?? mef['index'];
    if (value != null && minimum == null) rate['mef_rate'] = value;
    break;
  }
  return (request, result);
}

class ManualRate extends StatefulWidget {
  const ManualRate(this.archive, this.year, {super.key, this.proposal});
  final Archive archive;
  final int year;
  final Json? proposal;
  @override
  State<ManualRate> createState() => _ManualRateState();
}

class _ManualRateState extends State<ManualRate> {
  late Json? comune = widget.proposal == null
      ? null
      : {
          'code': widget.proposal!['comune'],
          'name': widget.proposal!['comune'],
        };
  late int year = widget.year;
  late String scenario = widget.proposal?['scenario'] as String? ?? 'ordinary';
  late String category = widget.proposal?['category'] as String? ?? '';
  late final List<String> conditions =
      (widget.proposal?['requires'] as List? ?? []).cast<String>();
  late String localCase = widget.proposal?['local_case'] as String? ?? '';
  String rate = '', minimum = '', source = '';
  int? get officialRate => widget.proposal?['mef_rate'] as int?;
  bool inclusive = true, checked = false, busy = false;
  bool? deferAdvance;
  int key = 0;

  @override
  void initState() {
    super.initState();
    loadMinimum();
  }

  Future<void> loadMinimum() async {
    final code = comune?['code'] as String?;
    final requestedYear = year;
    if (code == null) return;
    final recovered = await widget.archive.municipalityMinimum(
      requestedYear,
      code,
    );
    if (recovered != null &&
        mounted &&
        comune?['code'] == code &&
        year == requestedYear &&
        minimum.isEmpty) {
      setState(() {
        minimum = amountText(recovered['minimum_cents'] as int);
        inclusive = recovered['inclusive'] == 1;
        if (recovered['defer_advance'] case final int value)
          deferAdvance = value == 1;
        key++;
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Aliquota manuale')),
    body: PageBody(
      title: 'Cosa indica il prospetto?',
      caption:
          'Indica l’aliquota deliberata per questa fattispecie e la soglia annuale del regolamento.',
      child: Panel(
        children: [
          OutlinedButton(
            onPressed: widget.proposal == null ? choose : null,
            child: Text(comune?['name'] as String? ?? 'Scegli il Comune'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<int>(
            initialValue: year,
            decoration: const InputDecoration(labelText: 'Anno del prospetto'),
            items: [
              for (final y in [2026, 2025, 2024])
                DropdownMenuItem(value: y, child: Text('$y')),
            ],
            onChanged: widget.proposal == null
                ? (v) {
                    setState(() {
                      year = v!;
                      minimum = '';
                      deferAdvance = null;
                      key++;
                      checked = false;
                    });
                    loadMinimum();
                  }
                : null,
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: scenario,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Fattispecie'),
            items: [
              for (final e in taxScenarios.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: widget.proposal == null
                ? (v) => setState(() => scenario = v!)
                : null,
          ),
          const SizedBox(height: 12),
          if (widget.proposal != null && category.isNotEmpty)
            Text('Categoria $category')
          else if (widget.proposal == null)
            input(
              'Categoria, se richiesta dal prospetto',
              set: (v) => category = v.trim().toUpperCase(),
              help:
                  'Lascia vuoto solo se l’aliquota vale per tutte le categorie della fattispecie.',
            ),
          if (widget.proposal == null)
            input(
              'Riferimento alla condizione comunale (facoltativo)',
              set: (v) => localCase = v.trim().toLowerCase(),
            ),
          if (widget.proposal != null && localCase.isNotEmpty)
            Text('Condizione locale: $localCase'),
          if (conditions.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(conditions.map((k) => fiscalFacts[k] ?? k).join(' · ')),
          ],
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: comune == null ? null : () => openMef(),
              icon: const Icon(Icons.open_in_new),
              label: const Text('Apri prospetto e regolamento sul MEF'),
            ),
          ),
          if (officialRate case final int value)
            Text('Aliquota ufficiale: ${percent(value)}%')
          else
            input(
              'Aliquota in percentuale',
              number: true,
              set: (v) => rate = v,
              help:
                  'Per un’aliquota dell’1,14%, scrivi 1,14. Se il prospetto usa 11,4 per mille, scrivi 1,14.',
            ),
          const SizedBox(height: 12),
          if (widget.proposal?['mef_source'] case final String source)
            TextButton.icon(
              onPressed: () => openMef(Uri.tryParse(source.split(' · ').first)),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: const Text('Apri la fonte usata per l’aliquota'),
            ),
          input(
            'Soglia annua in euro',
            key: ValueKey(key),
            value: minimum,
            number: true,
            set: (v) => minimum = v,
            help:
                'Verifica il regolamento. La soglia si applica al totale annuo, prima degli arrotondamenti.',
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: inclusive,
            title: const Text('Anche un importo pari alla soglia è escluso'),
            onChanged: (v) => setState(() => inclusive = v == true),
          ),
          DropdownButtonFormField<String>(
            key: ValueKey('minimum-$key'),
            initialValue: deferAdvance == null
                ? 'unknown'
                : deferAdvance!
                ? 'yes'
                : 'no',
            decoration: const InputDecoration(
              labelText:
                  'Il regolamento permette di rinviare un piccolo acconto?',
            ),
            isExpanded: true,
            items: const [
              DropdownMenuItem(value: 'unknown', child: Text('Da verificare')),
              DropdownMenuItem(
                value: 'no',
                child: Text('No, soglia solo sul totale annuo'),
              ),
              DropdownMenuItem(
                value: 'yes',
                child: Text('Sì, entro la soglia anche per l’acconto'),
              ),
            ],
            onChanged: (v) => setState(
              () => deferAdvance = v == 'unknown' ? null : v == 'yes',
            ),
          ),
          input(
            officialRate == null
                ? 'Delibera o prospetto, pagina e riferimento'
                : 'Regolamento, articolo sulla soglia',
            set: (v) => source = v.trim(),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: checked,
            title: const Text(
              'Ho verificato aliquota, soglia e condizioni nello stesso anno.',
            ),
            onChanged: (v) => setState(() => checked = v == true),
          ),
        ],
      ),
      action: FilledButton(
        onPressed: busy || !checked ? null : save,
        child: const Text('Salva aliquota'),
      ),
    ),
  );

  Future<void> choose() async {
    final selected = await chooseComune(context, widget.archive);
    if (selected != null && mounted) {
      setState(() {
        comune = selected;
        minimum = '';
        deferAdvance = null;
        key++;
        checked = false;
      });
      await loadMinimum();
    }
  }

  Future<void> openMef([Uri? source]) async {
    final uri =
        source != null &&
            source.scheme == 'https' &&
            ['www1.finanze.gov.it', 'www.finanze.gov.it'].contains(source.host)
        ? source
        : mefIndex(year, comune!['code'] as String);
    try {
      if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
        throw StateError('Browser non disponibile.');
      }
    } catch (e) {
      if (mounted)
        await showDialog<void>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Prospetto ufficiale MEF'),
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
  }

  Future<void> save() async {
    final r = officialRate ?? decimal(rate, precision: 3);
    final m = decimal(minimum);
    final (min, max) = switch (scenario) {
      'productive_d' => (760, 1140),
      'main_home' => (0, 680),
      'rural' => (0, 100),
      'farmland' => (0, 1060),
      _ => (0, 1140),
    };
    if (comune == null ||
        r == null ||
        r < min ||
        r > max ||
        m == null ||
        m > 4294967295 ||
        source.length < 8 ||
        localCase.length > 120 ||
        (category.isNotEmpty &&
            !RegExp(r'^[A-E]/\d{1,2}$').hasMatch(category))) {
      await showProblem(
        context,
        StateError(
          'Controlla Comune, categoria, aliquota, soglia e riferimento.',
        ),
      );
      return;
    }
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
        rate: r,
        minimum: m,
        inclusive: inclusive,
        deferAdvance: deferAdvance,
        source: source,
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
                    for (final y in [2026, 2025])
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
  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Storico',
    caption: 'Riapri i calcoli e registra ciò che hai pagato.',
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
                      subtitle: Text(
                        '${phaseLabel(c['phase'] as String)} · ${(c['created'] as String).substring(0, 10)}',
                      ),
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
  late final rows = (result['rows'] as List).cast<Json>();
  late final f24Rows = rows.where((r) => r['payment_line'] == true).toList();
  bool get fiscalReady => verified && !registered;
  int get payable =>
      (result['payment_total_cents'] ?? result['remaining_cents']) as int;
  bool busy = false;
  bool registered = false;
  bool verified = false;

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
    appBar: AppBar(title: const Text('Calcolo salvato')),
    body: PageBody(
      title: euro(result['remaining_cents'] as int),
      caption:
          'Residuo al ${displayDate(result['as_of'] as String?)} · ${phaseLabel(result['operation'] as String)} ${result['year']}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Panel(
            children: [
              if (rows.isEmpty)
                const Text(
                  'Nessuna imposta dovuta per le fattispecie rilevate.',
                ),
              for (final row in rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${row['comune']} · tributo ${row['tributo']}'),
                  subtitle: Text(
                    [
                      if (row['annual_cents'] is int)
                        'Annuo ${euro(row['annual_cents'] as int)}',
                      if (row['advance_cents'] is int)
                        'Acconto calcolato ${euro(row['advance_cents'] as int)}',
                      'Versato ${euro(row['paid_cents'] as int)}',
                      if ((row['ordinary_balance_cents'] as int? ?? 0) > 0)
                        'Saldo ordinario ${euro(row['ordinary_balance_cents'] as int)}',
                      if ((row['advance_shortage_cents'] as int? ?? 0) > 0)
                        'Acconto carente alla scadenza ${euro(row['advance_shortage_cents'] as int)}',
                      if ((row['advance_outstanding_cents'] as int? ?? 0) > 0)
                        'Capitale acconto residuo ${euro(row['advance_outstanding_cents'] as int)}',
                      if (row['threshold_review'] == true)
                        'Acconto vicino alla soglia: verifica se il regolamento consente il rinvio al saldo',
                      if (row['unallocated_payment'] == true ||
                          row['advance_late_unallocated'] == true)
                        'Verifica l’imputazione alla rata del versamento registrato',
                      if ((row['advance_late_cents'] as int? ?? 0) > 0)
                        'Acconto registrato dopo la scadenza ${euro(row['advance_late_cents'] as int)}',
                      if ((row['excess_cents'] as int? ?? 0) > 0)
                        'Eccedenza ${euro(row['excess_cents'] as int)}',
                      if (row['manual'] == true) 'Aliquota manuale documentata',
                    ].join(' · '),
                  ),
                  trailing: Text(euro(row['remaining_cents'] as int)),
                ),
            ],
          ),
          for (final row in rows) ...[
            if ((row['advance_shortage_cents'] as int? ?? 0) > 0)
              ListTile(
                title: Text(
                  'Regolarizza acconto · ${row['comune']} / ${row['tributo']}',
                ),
                onTap: () => openRavvedimento(row, 'acconto'),
              ),
            if ((row['ordinary_balance_cents'] as int? ?? 0) > 0 &&
                civil(DateTime.now()).compareTo("${result['year']}-12-16") > 0)
              ListTile(
                title: Text(
                  'Regolarizza saldo · ${row['comune']} / ${row['tributo']}',
                ),
                onTap: () => openRavvedimento(row, 'saldo'),
              ),
          ],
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
              title: const Text('Completa le aliquote dell’acconto'),
              subtitle: const Text(
                'Il residuo annuo è disponibile. I righi F24 richiedono la verifica dell’acconto.',
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => priorRate(issue),
            ),
          if (fiscalReady) ...[
            const SizedBox(height: 12),
            Panel(
              children: [
                Text(
                  'Righi F24 da riportare',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const Text(
                  'Copia i dati nella sezione IMU o genera il modello ufficiale se l’anagrafica è completa.',
                ),
                for (final row in f24Rows)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SelectableText(f24Text(row)),
                  ),
                const SizedBox(height: 8),
                Text('Totale a debito ${euro(payable)}'),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: busy ? null : copyF24,
                      icon: const Icon(Icons.copy),
                      label: const Text('Copia righi F24'),
                    ),
                    OutlinedButton.icon(
                      onPressed: busy ? null : officialDocument,
                      icon: const Icon(Icons.picture_as_pdf_outlined),
                      label: const Text('PDF F24 ufficiale'),
                    ),
                  ],
                ),
              ],
            ),
          ] else if ((result['remaining_cents'] as int) > 0)
            const ListTile(
              title: Text('Righi F24 non abilitati'),
              subtitle: Text(
                'Completa la verifica di aliquote e versamenti. Verifica la scadenza della rata e gli eventuali importi da regolarizzare.',
              ),
            ),
          if (registered)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'Versamento registrato. Esegui un nuovo calcolo per vedere il residuo aggiornato.',
              ),
            ),
          const SizedBox(height: 12),
          ExpansionTile(
            title: const Text('Come è stato calcolato?'),
            children: [
              for (final t in result['trace'] as List)
                ListTile(
                  title: Text('${t['months']} mesi · ${t['rule']}'),
                  subtitle: SelectableText(
                    '${t['source']}\n${t['rate_source'] ?? ''}',
                  ),
                ),
            ],
          ),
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
                        _ => 'Prospetto analitico',
                      }),
                      subtitle: Text(doc['created'] as String),
                      trailing: const Icon(Icons.download_outlined),
                      onTap: () => exportPdf(doc['pdf'], doc['kind'] as String),
                    ),
                ],
              );
            },
          ),
        ],
      ),
      action: Wrap(
        spacing: 12,
        runSpacing: 10,
        children: [
          FilledButton.icon(
            onPressed: busy ? null : () => document(false),
            icon: const Icon(Icons.picture_as_pdf_outlined),
            label: const Text('Prospetto PDF'),
          ),
          if ((result['remaining_cents'] as int) > 0)
            OutlinedButton(
              onPressed: busy ? null : () => document(true),
              child: const Text('Anteprima F24'),
            ),
          if (rows.isNotEmpty)
            OutlinedButton(
              onPressed: busy ? null : payment,
              child: const Text('Registra versamento'),
            ),
        ],
      ),
    ),
  );

  Future<void> priorRate(Json issue) async {
    final rate = issue['rate'] as Json;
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

  Future<Json?> recalculate() async {
    final snapshot = jsonDecode(widget.calc['request'] as String) as Json;
    final previous = snapshot['input'] as Json;
    final (request, fresh) = await calculateWithMef(
      widget.archive,
      widget.calc['persona'] as String,
      widget.calc['year'] as int,
      widget.calc['phase'] as String,
      true,
      DateTime.now(),
      previous['payments_confirmed'] == true,
      {},
    );
    if (fresh['status'] != 'ok') {
      if (mounted)
        await showProblem(
          context,
          StateError('Ricalcola dopo aver verificato i dati mancanti.'),
        );
      return null;
    }
    return widget.archive.saveCalculation(request, fresh);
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

  Future<bool> f24IsCurrent() async {
    final snapshot = jsonDecode(widget.calc['request'] as String) as Json;
    final previous = snapshot['input'] as Json;
    final request = await widget.archive.assemble(
      widget.calc['persona'] as String,
      widget.calc['year'] as int,
      widget.calc['phase'] as String,
      true,
      DateTime.now(),
      paymentsConfirmed: previous['payments_confirmed'] == true,
    );
    final fresh = await engine('calculate', request);
    return fresh['status'] == 'ok' &&
        fresh['core'] == result['core'] &&
        fresh['input_digest'] == result['input_digest'] &&
        fresh['payment_candidate'] == true;
  }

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
      var person = (await widget.archive.people()).singleWhere(
        (p) => p['id'] == widget.calc['persona'],
      );
      Uint8List? bytes;
      try {
        bytes = await officialF24([(result, person)]);
      } on StateError catch (problem) {
        if (!mounted) return;
        final amended = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Completa il modello F24'),
            content: Text(problem.message),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Chiudi'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Apri anagrafica'),
              ),
            ],
          ),
        );
        if (amended != true || !mounted) return;
        final updated = await Navigator.push<bool>(
          context,
          MaterialPageRoute(
            builder: (_) => PersonEditor(widget.archive, person: person),
          ),
        );
        if (updated != true) return;
        person = (await widget.archive.people()).singleWhere(
          (p) => p['id'] == widget.calc['persona'],
        );
        bytes = await officialF24([(result, person)]);
      }
      if (!await f24IsCurrent())
        throw StateError('Il calcolo è cambiato. Aggiorna il saldo.');
      await widget.archive.saveDocument(
        widget.calc['id'] as String,
        'f24_official',
        officialF24Version,
        bytes,
      );
      await exportPdf(bytes, 'f24-${result['year']}-${result['operation']}');
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> document(bool preview) async {
    setState(() => busy = true);
    try {
      final snapshot = jsonDecode(widget.calc['request'] as String) as Json;
      final who = snapshot['identity'] as Json;
      final bytes = preview
          ? await f24Preview(result, who)
          : await analytical(
              result,
              who,
              (snapshot['assets'] as List).cast<Json>(),
            );
      final kind = preview ? 'f24_preview' : 'prospetto';
      await widget.archive.saveDocument(
        widget.calc['id'] as String,
        kind,
        preview ? f24Version : '1',
        bytes,
      );
      await exportPdf(bytes, kind);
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
