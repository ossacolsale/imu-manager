import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../civil_date.dart' show requireCurrentRavvedimentoDate;
import '../assets/holdings.dart';
import '../native/engine.dart';
import '../storage/db.dart';
import 'presentation.dart';
import 'civil_input.dart';
import '../people/picker.dart';
import '../people/identity.dart';
import '../people/people.dart';
import '../reports/documents.dart';
import '../reports/f24.dart';
import '../reports/f24a0.dart';
import '../reports/file_names.dart';
import 'result_grid.dart';

String f24Line(Json row) {
  String flag(String key) => row[key] == true ? 'Sì' : 'No';
  final deduction = row['deduction_cents'] as int? ?? 0;
  return [
    'Sezione ${row['section']} · Comune ${row['comune']} · Tributo ${row['tributo']} · Anno ${row['year']}',
    'Beneficiario ${row['beneficiary'] == 'stato' ? 'Stato' : 'Comune'} · Immobili ${row['count']}',
    'Acconto ${flag('acconto')} · Saldo ${flag('saldo')} · Variati ${flag('changed')} · Ravv. ${flag('ravvedimento')}',
    if (deduction > 0) 'Detrazione della rata ${euro(deduction)}',
    'Importo a debito ${euro((row['payment_cents'] ?? row['remaining_cents']) as int)}',
  ].join('\n');
}

const _messages = {
  'not_late':
      'La data scelta è entro la scadenza ordinaria. Verifica la rata e la data.',
  'assessment': 'Verifica l’atto con l’ufficio tributi prima di procedere.',
  'review_ravvedimento':
      'Verifica le condizioni applicabili con l’ufficio tributi.',
  'ravvedimento_boundary_review':
      'Per questa data il criterio comunale e quello dichiarativo danno sanzioni diverse. Chiedi al Comune quale termine applicare.',
  'missing_sanction':
      'Servono regole aggiornate per le sanzioni alla data di pagamento.',
  'unsupported_year':
      'Il pacchetto fiscale non copre il ravvedimento per questo anno.',
  'missing_interest':
      'Il pacchetto non contiene i tassi per tutta la durata del ritardo.',
  'unallocated_late':
      'Hai un versamento tardivo da riconciliare. Chiedi al Comune come imputare capitale, sanzioni e interessi.',
  'overallocated_ravvedimento':
      'I versamenti superano la rata indicata. Verifica gli importi.',
  'ravvedimento_rounding':
      'L’importo arrotondato non è rappresentabile su un rigo F24.',
  'unsupported_regime': 'Verifica il codice catastale e il regime del Comune.',
  'stale_ravvedimento_debt':
      'Ricalcola l’IMU e apri il ravvedimento dalla rata aggiornata.',
  'fiscal_recovery_pending': 'Ripristina il pacchetto fiscale ufficiale.',
  'invalid_input':
      'Verifica importo della rata, numero immobili, tributo e date.',
};

class Ravvedimento extends StatefulWidget {
  const Ravvedimento(this.archive, {super.key, this.proposal = const {}});
  final Archive archive;
  final Json proposal;
  @override
  State<Ravvedimento> createState() => _RavvedimentoState();
}

class _RavvedimentoState extends State<Ravvedimento> {
  late final people = widget.archive.people();
  late String? person = widget.proposal['persona'] as String?;
  late int year =
      widget.proposal['year'] as int? ??
      widget.archive.rules.defaultYear(DateTime.now());
  late String phase =
      widget.proposal['phase'] as String? ??
      widget.archive.rules.defaultPhase(DateTime.now(), year: year);
  late String code = widget.proposal['comune'] as String? ?? '';
  late String tributo = widget.proposal['tributo'] as String? ?? '3918';
  late String principal = widget.proposal['due_cents'] is int
      ? amountText(widget.proposal['due_cents'] as int)
      : '';
  late String count = widget.proposal['count']?.toString() ?? '';
  late String deduction = amountText(
    widget.proposal['deduction_cents'] as int? ?? 0,
  );
  late bool changed = widget.proposal['changed'] == true;
  bool confirmed = false,
      notified = false,
      control = false,
      formal = false,
      busy = false;
  DateTime date = DateTime.now();
  Json? result, entered;
  String receipt = '';
  String? town;
  late int step = widget.proposal['due_cents'] is int ? 1 : 0;

  void edit(VoidCallback update) => setState(() {
    update();
    result = null;
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Regolarizza un versamento')),
    body: PageBody(
      title: switch (step) {
        0 => 'Quale rata vuoi regolarizzare?',
        1 => 'Quanto era dovuto?',
        _ => 'Puoi regolarizzare il versamento?',
      },
      caption: step == 1
          ? 'Parti dalla rata originaria. Sottraiamo il capitale dei versamenti registrati.'
          : null,
      action: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (step > 0)
            OutlinedButton(
              onPressed: busy ? null : () => edit(() => step--),
              child: const Text('Indietro'),
            ),
          if (step < 2)
            FilledButton(
              onPressed:
                  busy ||
                      person == null ||
                      code.isEmpty ||
                      (step == 1 &&
                          ((decimal(principal) ?? 0) < 1 ||
                              (int.tryParse(count) ?? 0) < 1))
                  ? null
                  : () => edit(() => step++),
              child: const Text('Continua'),
            ),
        ],
      ),
      child: Panel(
        children: [
          if (step == 0) ...[
            FutureBuilder(
              future: people,
              builder: (_, snapshot) => OutlinedButton.icon(
                onPressed: busy ? null : pickPerson,
                icon: const Icon(Icons.person_search_outlined),
                label: Text(
                  personName(
                    snapshot.data?.where((p) => p['id'] == person).firstOrNull,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: 145,
                  child: DropdownButtonFormField<int>(
                    initialValue: year,
                    decoration: const InputDecoration(labelText: 'Anno'),
                    items: [
                      for (final y in {...widget.archive.rules.years, year})
                        DropdownMenuItem(value: y, child: Text('$y')),
                    ],
                    onChanged: busy ? null : (v) => edit(() => year = v!),
                  ),
                ),
                SizedBox(
                  width: 145,
                  child: DropdownButtonFormField<String>(
                    initialValue: phase,
                    decoration: const InputDecoration(labelText: 'Rata'),
                    items: const [
                      DropdownMenuItem(
                        value: 'acconto',
                        child: Text('Acconto'),
                      ),
                      DropdownMenuItem(value: 'saldo', child: Text('Saldo')),
                    ],
                    onChanged: busy ? null : (v) => edit(() => phase = v!),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton(
              onPressed: busy ? null : pickComune,
              child: Text(town ?? (code.isEmpty ? 'Scegli il Comune' : code)),
            ),

            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: tributo,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Tributo'),
              items: [
                for (final e in imuTributes.entries)
                  DropdownMenuItem(
                    value: e.key,
                    child: Text('${e.key} · ${e.value}'),
                  ),
              ],
              onChanged: busy ? null : (v) => edit(() => tributo = v!),
            ),
          ],
          if (step == 1) ...[
            input(
              'Rata originaria in euro',
              value: principal,
              number: true,
              help:
                  'Indica la rata al lordo dei versamenti già registrati per quella rata.',
              set: (v) => edit(() => principal = v),
            ),
            input(
              'Numero di immobili per questo tributo',
              value: count,
              number: true,
              set: (v) => edit(() => count = v),
            ),
            if (tributo == '3912')
              input(
                'Detrazione della rata in euro',
                value: deduction,
                number: true,
                set: (v) => edit(() => deduction = v),
              ),
            CheckboxListTile(
              value: changed,
              title: const Text('Immobili variati'),
              onChanged: busy ? null : (v) => edit(() => changed = v!),
            ),
            ListTile(
              title: const Text('Quando paghi?'),
              subtitle: Text(displayDate(civil(date))),
              trailing: const Icon(Icons.calendar_today_outlined),
              onTap: busy ? null : chooseDate,
            ),
          ],
          if (step == 2) ...[
            CheckboxListTile(
              value: notified,
              title: const Text(
                'Ho ricevuto un atto di liquidazione o accertamento',
              ),
              onChanged: busy ? null : (v) => edit(() => notified = v!),
            ),
            CheckboxListTile(
              value: control,
              title: const Text('Sono a conoscenza di un controllo in corso'),
              onChanged: busy ? null : (v) => edit(() => control = v!),
            ),
            CheckboxListTile(
              value: formal,
              title: const Text(
                'Ho ricevuto una constatazione o uno schema d’atto',
              ),
              onChanged: busy ? null : (v) => edit(() => formal = v!),
            ),
            CheckboxListTile(
              value: confirmed,
              title: const Text(
                'Ho verificato rata, versamenti, scadenza e condizioni del Comune',
              ),
              subtitle: const Text(
                'Registra prima i pagamenti già eseguiti. Verifica eventuali proroghe o disposizioni particolari.',
              ),
              onChanged: busy ? null : (v) => edit(() => confirmed = v!),
            ),
            FilledButton(
              onPressed: busy || person == null ? null : calculate,
              child: const Text('Calcola ravvedimento'),
            ),
            if (result case final Json preview) ...[
              const SizedBox(height: 16),
              if (preview['status'] != 'ok')
                Text(
                  _messages[(preview['diagnostic'] as Json)['code']] ??
                      'Verifica i dati con l’ufficio tributi.',
                )
              else if ((preview['rows'] as List).isEmpty)
                const Text('Il capitale della rata risulta già riconciliato.')
              else ...[
                Text(switch (preview['boundary_status']) {
                  'national_verified' => 'Disciplina nazionale verificata',
                  'local_verified' => 'Disciplina comunale verificata',
                  _ => 'Disciplina comunale da verificare',
                }),
                if (preview['boundary_review_required'] == true) ...[
                  Text(
                    'Il criterio nazionale e quello dell’anniversario danno importi diversi. Con l’anniversario il totale è ${euro(preview['alternative_payment_cents'] as int)}.',
                  ),
                  if (preview['boundary_review_source']
                      case final String source)
                    SelectableText(source),
                  OutlinedButton(
                    onPressed: busy ? null : documentBoundary,
                    child: const Text('Indica il criterio verificato'),
                  ),
                ],
                Text(
                  '${preview['payment_candidate'] == true ? 'Da versare' : 'Simulazione'} ${euro(preview['payment_total_cents'] as int)}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                Text(
                  'Scadenza ${displayDate(preview['due_date'] as String?)} · ${preview['days']} giorni di ritardo',
                ),
                const SizedBox(height: 12),
                const Text('Importi in euro'),
                ResultGrid(
                  headings: const [
                    'Comune',
                    'Tributo',
                    'Capitale',
                    'Sanzioni',
                    'Interessi',
                  ],
                  rows: [
                    [
                      Text(town ?? code),
                      Text(tributo),
                      reportCell(preview['principal_cents'] as int),
                      reportCell(preview['penalty_cents'] as int),
                      reportCell(preview['interest_cents'] as int),
                    ],
                  ],
                ),
                if (preview['payment_total_cents'] !=
                    (preview['principal_cents'] as int) +
                        (preview['penalty_cents'] as int) +
                        (preview['interest_cents'] as int))
                  Text(
                    'Arrotondamento sul rigo F24 ${euro((preview['payment_total_cents'] as int) - (preview['principal_cents'] as int) - (preview['penalty_cents'] as int) - (preview['interest_cents'] as int))}',
                  ),
                const SizedBox(height: 8),
                if (preview['payment_date_elapsed'] == true)
                  const Text(
                    'Data di versamento trascorsa. Scegli una nuova data per emettere un F24.',
                  )
                else if (preview['payment_candidate'] != true &&
                    preview['boundary_review_required'] != true)
                  const Text(
                    'Per emettere un F24, apri il ravvedimento dalla rata di una liquidazione aggiornata.',
                  ),
                if (preview['payment_candidate'] == true) ...[
                  FilledButton.icon(
                    onPressed: busy ? null : () => exportRavvedimento(),
                    icon: const Icon(Icons.picture_as_pdf_outlined),
                    label: const Text('Genera F24'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : copy,
                    icon: const Icon(Icons.copy),
                    label: const Text('Copia rigo F24'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy
                        ? null
                        : () => exportRavvedimento(telematic: true),
                    icon: const Icon(Icons.file_upload_outlined),
                    label: const Text('Esporta F24A0'),
                  ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : flagForBatch,
                    icon: const Icon(Icons.folder_zip_outlined),
                    label: const Text(
                      'Conferma da pagare e aggiungi alle esportazioni',
                    ),
                  ),
                ],

                if (preview['boundary_review_required'] != true &&
                    !date.isAfter(DateTime.now())) ...[
                  input(
                    'Riferimento alla quietanza',
                    set: (v) => receipt = v.trim(),
                  ),
                  OutlinedButton(
                    onPressed: busy ? null : register,
                    child: const Text('Registra il pagamento eseguito'),
                  ),
                ],
              ],
            ],
          ],
        ],
      ),
    ),
  );

  Future<void> pickComune() async {
    final comune = await chooseComune(context, widget.archive);
    if (comune == null || !mounted) return;
    edit(() {
      code = comune['code'] as String;
      town = comune['name'] as String;
    });
  }

  Future<void> copy() async {
    setState(() => busy = true);
    try {
      final current = await widget.archive.previewRavvedimento(
        person!,
        entered!,
        requireOrigin: true,
      );
      if (current['payment_candidate'] != true ||
          current['payment_total_cents'] != result?['payment_total_cents'] ||
          current['principal_cents'] != result?['principal_cents']) {
        throw StateError(
          'Il prospetto è cambiato. Calcola di nuovo il ravvedimento.',
        );
      }
      final row = (current['rows'] as List).single as Json;
      requireCurrentRavvedimentoDate(current['date']);
      await Clipboard.setData(
        ClipboardData(
          text: '${f24Line(row)}\nData prevista ${current['date']}',
        ),
      );
      if (mounted)
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Rigo F24 copiato.')));
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> pickPerson() async {
    final selected = await choosePerson(context, widget.archive);
    if (selected != null && mounted)
      edit(() => person = selected['id'] as String);
  }

  Future<void> flagForBatch() async {
    setState(() => busy = true);
    try {
      await widget.archive.flagRavvedimento(person!, entered!, result!);
      if (mounted)
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Ravvedimento da pagare disponibile in Esporta più F24.',
            ),
          ),
        );
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> exportRavvedimento({bool telematic = false}) async {
    setState(() => busy = true);
    try {
      final current = await widget.archive.previewRavvedimento(
        person!,
        entered!,
        requireOrigin: true,
      );
      if (current['payment_candidate'] != true ||
          current['payment_total_cents'] != result?['payment_total_cents'] ||
          current['principal_cents'] != result?['principal_cents']) {
        throw StateError(
          'Il prospetto è cambiato. Calcola di nuovo il ravvedimento.',
        );
      }
      if (!mounted) return;
      final taxpayer = await personForF24(
        context,
        widget.archive,
        person!,
        telematic ? IdentityUse.telematic : IdentityUse.pdf,
      );
      if (!mounted || taxpayer == null) return;
      final fresh = await widget.archive.previewRavvedimento(
        person!,
        entered!,
        requireOrigin: true,
      );
      if (fresh['payment_candidate'] != true ||
          fresh['payment_total_cents'] != current['payment_total_cents'] ||
          fresh['principal_cents'] != current['principal_cents']) {
        throw StateError(
          'Il prospetto è cambiato. Calcola di nuovo il ravvedimento.',
        );
      }
      if (telematic) {
        final accounts = (await widget.archive.bankAccounts(
          person!,
        )).where((a) => (a['iban'] as String).startsWith('IT')).toList();
        if (!mounted) return;
        await saveTelematicF24(
          context,
          current,
          taxpayer,
          DateTime.parse(current['date'] as String),
          accounts: accounts,
          isCurrent: () async {
            final fresh = await widget.archive.previewRavvedimento(
              person!,
              entered!,
              requireOrigin: true,
            );
            return fresh['payment_candidate'] == true &&
                fresh['payment_total_cents'] ==
                    current['payment_total_cents'] &&
                fresh['principal_cents'] == current['principal_cents'];
          },
        );
        return;
      }
      final bytes = await officialF24([
        (current, taxpayer),
      ], qr: await widget.archive.f24QrEnabled());
      await exportPdf(
        bytes,
        exportName(
          'F24',
          personFileLabel(taxpayer),
          year,
          'ravvedimento',
          'pdf',
        ),
        beforeWrite: () => requireCurrentRavvedimentoDate(current['date']),
      );
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> chooseDate() async {
    final selected = await askDate(
      context,
      'Data prevista di pagamento',
      civil(date),
      first: DateTime(widget.archive.rules.years.last),
    );
    if (selected != null && mounted)
      edit(() => date = DateTime.parse(selected));
  }

  Future<void> documentBoundary() async {
    String? criterion;
    var source = '';
    final evidence = await showDialog<Json>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disciplina applicabile alla rata'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Verifica il regolamento vigente alla violazione o una risposta scritta dell’ufficio tributi.',
            ),
            DropdownButtonFormField<String>(
              items: const [
                DropdownMenuItem(
                  value: 'national',
                  child: Text('Termine dichiarativo nazionale'),
                ),
                DropdownMenuItem(
                  value: 'anniversary',
                  child: Text('Anniversario della scadenza'),
                ),
              ],
              onChanged: (value) => criterion = value,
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
            onPressed: () {
              if (criterion == null || !documentReference(source)) {
                showProblem(
                  context,
                  StateError(
                    'Indica il criterio e gli estremi o il collegamento al documento.',
                  ),
                );
                return;
              }
              Navigator.pop(context, {
                'criterion': criterion,
                'source': source,
              });
            },
            child: const Text('Ricalcola'),
          ),
        ],
      ),
    );
    if (evidence == null || !mounted || entered == null) return;
    await calculate(evidence: evidence);
  }

  Future<void> calculate({Json? evidence}) async {
    setState(() => busy = true);
    try {
      final input = <String, dynamic>{
        'year': year,
        'phase': phase,
        'date': civil(date),
        'comune': code,
        'tributo': tributo,
        'count': int.tryParse(count) ?? 0,
        'changed': changed,
        'deduction_cents': tributo == '3912' ? decimal(deduction) ?? -1 : 0,
        'due_cents': decimal(principal) ?? 0,
        'scope_confirmed': confirmed,
        'assessment_notified': notified,
        'control_known': control,
        'formal_stage': formal,
        if (evidence != null) 'boundary_evidence': evidence,
        if (widget.proposal['calculation_id'] != null)
          'calculation_id': widget.proposal['calculation_id'],
      };
      final preview = await widget.archive.previewRavvedimento(person!, input);
      if (mounted)
        setState(() {
          entered = input;
          result = preview;
        });
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> register() async {
    setState(() => busy = true);
    try {
      await widget.archive.registerRavvedimento(
        person!,
        entered!,
        result!,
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
