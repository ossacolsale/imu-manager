import 'dart:convert';
import 'package:flutter/material.dart';
import '../assets/holdings.dart';
import '../native/engine.dart';
import '../reports/documents.dart';
import '../storage/db.dart';
import 'presentation.dart';

const diagnostics = {
  'incomplete_scope':
      'Aggiungi i periodi di possesso e conferma che il patrimonio è completo.',
  'unsupported_regime':
      'Il Comune applica un altro regime o il dato territoriale e catastale non copre il periodo.',
  'regime_imi': 'Il Comune applica l’IMI, fuori copertura.',
  'regime_imis': 'Il Comune applica l’IMIS, fuori copertura.',
  'regime_ilia': 'Il Comune applica l’ILIA, fuori copertura.',
  'overlapping_main_homes':
      'Due abitazioni principali risultano sovrapposte per la stessa persona.',
  'unsupported_right':
      'Questo diritto richiede una verifica fiscale specifica.',
  'unknown_circumstances':
      'Apri il periodo di possesso e verifica come è utilizzato l’immobile.',
  'missing_use': 'Indica l’uso dell’immobile.',
  'unsupported_case':
      'Categoria o uso fuori dalla copertura di questa versione.',
  'transfer_tie':
      'Il possesso copre esattamente metà di un mese. Occorre verificare il trasferimento.',
  'multiple_periods':
      'Ci sono più periodi o stati catastali nello stesso anno. Il calcolo richiede una verifica.',
  'missing_rate': 'Manca l’aliquota del Comune per l’anno scelto.',
  'missing_previous_rate':
      'Serve l’aliquota del Comune dell’anno precedente per l’acconto.',
  'rate_conflict': 'L’aliquota manuale contrasta con quella ufficiale.',
  'minimum_conflict':
      'Le soglie di versamento fornite per il Comune sono discordanti.',
  'unsupported_year': 'Anno fuori copertura.',
  'invalid_input': 'I dati non rispettano i vincoli del motore.',
};

class Calculate extends StatefulWidget {
  const Calculate(this.archive, {super.key});
  final Archive archive;
  @override
  State<Calculate> createState() => _CalculateState();
}

class _CalculateState extends State<Calculate> {
  int year = 2026;
  String phase = 'annual';
  String? subject;
  bool complete = false;
  bool busy = false;
  int step = 0;
  Json? diagnostic;

  @override
  Widget build(BuildContext context) => PageBody(
    title: step == 0
        ? 'Per chi calcoli l’IMU?'
        : 'Hai inserito tutti gli immobili?',
    caption: step == 0
        ? 'Scegli la persona, l’anno e il tipo di calcolo.'
        : 'Il totale considera tutti i periodi presenti nell’archivio per questa persona.',
    child: Panel(
      children: [
        if (step == 0) ...[
          FutureBuilder(
            future: widget.archive.people(),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('Impossibile leggere le persone.');
              if (!snapshot.hasData) return const LinearProgressIndicator();
              if (snapshot.data!.isEmpty)
                return const Text('Aggiungi prima una persona in Persone.');
              return DropdownButtonFormField<String>(
                initialValue: subject,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Persona'),
                items: [
                  for (final person in snapshot.data!)
                    DropdownMenuItem(
                      value: person['id'] as String,
                      child: Text('${person['first']} ${person['last']}'),
                    ),
                ],
                onChanged: (v) => setState(() => subject = v),
              );
            },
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
            title: const Text(
              'Confermo di aver incluso tutti gli immobili della persona.',
            ),
            subtitle: const Text(
              'Per il saldo registra anche l’acconto già pagato. Puoi farlo da un calcolo precedente.',
            ),
            onChanged: busy
                ? null
                : (v) => setState(() => complete = v == true),
          ),
          if (diagnostic != null) ...[
            const Divider(),
            Semantics(
              liveRegion: true,
              child: Text(
                diagnostics[diagnostic!['code']] ??
                    'Calcolo non disponibile per i dati inseriti.',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
            if (diagnostic!['label'] != null)
              Text(diagnostic!['label'] as String),
            if ([
              'missing_rate',
              'missing_previous_rate',
              'rate_conflict',
            ].contains(diagnostic!['code']))
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: manual,
                  child: const Text('Inserisci aliquota documentata'),
                ),
              ),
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
                })
              : calculate,
          child: Text(
            busy
                ? 'Calcolo in corso…'
                : step == 0
                ? 'Continua'
                : 'Calcola IMU',
          ),
        ),
      ],
    ),
  );

  Future<void> calculate() async {
    setState(() {
      busy = true;
      diagnostic = null;
    });
    try {
      final request = await widget.archive.assemble(
        subject!,
        year,
        phase,
        complete,
        DateTime.now(),
      );
      final result = await engine('calculate', request);
      if (!mounted) return;
      if (result['status'] != 'ok') {
        final diag = result['diagnostic'] as Json;
        final id = diag['asset'];
        final properties = await widget.archive.properties();
        for (final a in properties) {
          if (a['id'] == id) diag['label'] = a['label'];
        }
        if (mounted) setState(() => diagnostic = diag);
        return;
      }
      final saved = await widget.archive.saveCalculation(request, result);
      if (mounted)
        await Navigator.push<void>(
          context,
          MaterialPageRoute(
            builder: (_) => CalculationDetail(widget.archive, saved),
          ),
        );
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> manual() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => ManualRate(
          widget.archive,
          diagnostic?['code'] == 'missing_previous_rate' ? year - 1 : year,
        ),
      ),
    );
  }
}

class ManualRate extends StatefulWidget {
  const ManualRate(this.archive, this.year, {super.key});
  final Archive archive;
  final int year;
  @override
  State<ManualRate> createState() => _ManualRateState();
}

class _ManualRateState extends State<ManualRate> {
  Json? comune;
  late int year = widget.year;
  String usage = 'available', rate = '', minimum = '', source = '';
  bool busy = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Aliquota manuale')),
    body: PageBody(
      title: 'Cosa indica il Comune?',
      caption:
          'Usa il prospetto ufficiale e il regolamento dell’anno indicato.',
      child: Panel(
        children: [
          OutlinedButton(
            onPressed: choose,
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
            onChanged: (v) => setState(() => year = v!),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: usage,
            decoration: const InputDecoration(labelText: 'Uso'),
            items: [
              for (final u in ['available', 'agreed_rent', 'free_rent'])
                DropdownMenuItem(value: u, child: Text(usages[u]!)),
            ],
            onChanged: (v) => setState(() => usage = v!),
          ),
          const SizedBox(height: 12),
          input(
            'Aliquota in percentuale',
            number: true,
            set: (v) => rate = v,
            help: 'Per 1,14% scrivi 1,14.',
          ),
          const SizedBox(height: 12),
          input(
            'Fino a quanti euro non si versa?',
            number: true,
            set: (v) => minimum = v,
          ),
          const SizedBox(height: 12),
          input(
            'Delibera, pagina e riferimento ufficiale',
            set: (v) => source = v.trim(),
          ),
        ],
      ),
      action: FilledButton(
        onPressed: busy ? null : save,
        child: const Text('Salva aliquota'),
      ),
    ),
  );

  Future<void> choose() async {
    final selected = await chooseComune(context, widget.archive);
    if (selected != null && mounted) setState(() => comune = selected);
  }

  Future<void> save() async {
    final r = decimal(rate, precision: 3);
    final m = int.tryParse(minimum);
    if (comune == null ||
        r == null ||
        r > 1140 ||
        m == null ||
        m < 0 ||
        m > 1000 ||
        source.isEmpty) {
      await showProblem(
        context,
        StateError(
          'Completa Comune, aliquota, soglia e riferimento alla fonte.',
        ),
      );
      return;
    }
    setState(() => busy = true);
    try {
      await widget.archive.saveManual(
        year,
        comune!['code'] as String,
        usage,
        r,
        m,
        source,
      );
      if (mounted) Navigator.pop(context);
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
  bool busy = false;
  bool registered = false;
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Calcolo salvato')),
    body: PageBody(
      title: euro(result['remaining_cents'] as int),
      caption:
          'Residuo al ${result['as_of']} · ${phaseLabel(result['operation'] as String)} ${result['year']}',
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
                    'Annuo ${euro(row['annual_cents'] as int)} · Versato ${euro(row['paid_cents'] as int)}'
                    '${row['manual'] == true ? ' · Aliquota manuale' : ''}'
                    '${(row['excess_cents'] as int) > 0 ? ' · Eccedenza ${euro(row['excess_cents'] as int)}' : ''}',
                  ),
                  trailing: Text(euro(row['remaining_cents'] as int)),
                ),
            ],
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
                      title: Text(
                        doc['kind'] == 'f24_preview'
                            ? 'Anteprima F24'
                            : 'Prospetto analitico',
                      ),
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
              subtitle: Text(civil(date)),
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
    final chosen = await showDatePicker(
      context: context,
      initialDate: date,
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
    );
    if (chosen != null && mounted) setState(() => date = chosen);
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
