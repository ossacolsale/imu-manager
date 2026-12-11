import 'package:flutter/material.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../people/people.dart';
import '../storage/db.dart';

const rights = {
  'ownership': 'Piena proprietà',
  'usufruct': 'Usufrutto',
  'habitation': 'Diritto di abitazione',
  'use': 'Diritto d’uso',
  'surface': 'Diritto di superficie',
  'emphyteusis': 'Enfiteusi',
  'bare': 'Nuda proprietà',
  'other': 'Altro diritto',
};

Future<Json?> chooseComune(BuildContext context, Archive archive) =>
    showModalBottomSheet<Json>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ComunePicker(archive),
    );

class _ComunePicker extends StatefulWidget {
  const _ComunePicker(this.archive);
  final Archive archive;
  @override
  State<_ComunePicker> createState() => _ComunePickerState();
}

class _ComunePickerState extends State<_ComunePicker> {
  String query = '';
  @override
  Widget build(BuildContext context) => SizedBox(
    height: MediaQuery.sizeOf(context).height * .65,
    child: Padding(
      padding: EdgeInsets.fromLTRB(
        20,
        0,
        20,
        MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        children: [
          TextField(
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'Cerca per nome o codice',
              prefixIcon: Icon(Icons.search),
            ),
            onChanged: (v) => setState(() => query = v.trim()),
          ),
          Expanded(
            child: FutureBuilder(
              future: widget.archive.comuni(query),
              builder: (context, snapshot) {
                if (snapshot.hasError)
                  return const Center(
                    child: Text('Archivio Comuni non disponibile.'),
                  );
                if (!snapshot.hasData)
                  return const Center(child: CircularProgressIndicator());
                final rows = snapshot.data!;
                if (rows.isEmpty)
                  return const Center(child: Text('Nessun Comune trovato.'));
                return ListView(
                  children: [
                    for (final row in rows)
                      ListTile(
                        title: Text('${row['name']} (${row['province']})'),
                        subtitle: Text(row['code'] as String),
                        onTap: () => Navigator.pop(context, row),
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class Holdings extends StatefulWidget {
  const Holdings(this.archive, {super.key});
  final Archive archive;
  @override
  State<Holdings> createState() => _HoldingsState();
}

class _HoldingsState extends State<Holdings> {
  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Immobili',
    caption:
        'Una scheda per immobile, con i periodi e le quote di ciascuna persona.',
    action: FilledButton.icon(
      onPressed: () => start(),
      icon: const Icon(Icons.add_home_outlined),
      label: const Text('Aggiungi immobile'),
    ),
    child: FutureBuilder(
      future: widget.archive.properties(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Text('Impossibile leggere gli immobili.');
        if (!snapshot.hasData) return const LinearProgressIndicator();
        final rows = snapshot.data!;
        return Panel(
          children: rows.isEmpty
              ? [const Text('Nessun immobile in archivio.')]
              : [
                  for (final row in rows)
                    ListTile(
                      leading: const Icon(Icons.home_outlined),
                      title: Text(row['label'] as String),
                      subtitle: Text(
                        '${row['comune']} · ${row['category']} · rendita ${euro(row['income_cents'] as int)}',
                      ),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => open(row),
                    ),
                ],
        );
      },
    ),
  );

  Future<void> start() async {
    final initial = await widget.archive.draft();
    if (!mounted) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HoldingWizard(widget.archive, draft: initial),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> open(Json asset) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => _HoldingDetail(widget.archive, asset)),
    );
    if (mounted) setState(() {});
  }
}

class _HoldingDetail extends StatefulWidget {
  const _HoldingDetail(this.archive, this.asset);
  final Archive archive;
  final Json asset;
  @override
  State<_HoldingDetail> createState() => _HoldingDetailState();
}

class _HoldingDetailState extends State<_HoldingDetail> {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Immobile')),
    body: PageBody(
      title: widget.asset['label'] as String,
      caption: 'Persone, quote e periodi di possesso.',
      action: FilledButton(
        onPressed: () => edit(),
        child: const Text('Aggiungi periodo o titolare'),
      ),
      child: Column(
        children: [
          FutureBuilder(
            future: widget.archive.titles(widget.asset['id'] as String),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('Impossibile leggere i periodi.');
              if (!snapshot.hasData) return const LinearProgressIndicator();
              return Panel(
                children: [
                  for (final t in snapshot.data!)
                    ListTile(
                      title: Text(
                        '${t['first']} ${t['last']} · ${t['numerator']}/${t['denominator']}',
                      ),
                      subtitle: Text(
                        '${rights[t['right_type']]} · ${t['valid_from']} → ${t['valid_to'] ?? 'in corso'}'
                        '\n${usages[t['usage']] ?? 'Uso da chiarire'}',
                      ),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => edit(t),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          FutureBuilder(
            future: widget.archive.cadastralHistory(
              widget.asset['id'] as String,
            ),
            builder: (context, snapshot) => ExpansionTile(
              title: const Text('Visure e variazioni'),
              children: [
                if (snapshot.hasError)
                  const Text('Impossibile leggere le visure.'),
                for (final row in snapshot.data ?? <Json>[])
                  ListTile(
                    title: Text(
                      '${row['category']} · ${euro(row['income_cents'] as int)}',
                    ),
                    subtitle: Text('Dal ${row['valid_from']}'),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => changeState(row),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );

  Future<void> changeState(Json prior) async {
    var category = prior['category'] as String;
    var raw = ((prior['income_cents'] as int) / 100).toString();
    var date = prior['valid_from'] as String;
    var busy = false;
    await showDialog<void>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: const Text('Cosa riporta la visura?'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  input(
                    'Categoria catastale',
                    value: category,
                    set: (v) => category = v.trim().toUpperCase(),
                  ),
                  const SizedBox(height: 12),
                  input(
                    'Rendita in euro',
                    value: raw,
                    number: true,
                    set: (v) => raw = v,
                  ),
                  ListTile(
                    title: const Text('Valida da'),
                    subtitle: Text(date),
                    onTap: () async {
                      final start = DateTime.parse(
                        prior['valid_from'] as String,
                      );
                      final end = prior['valid_to'] == null
                          ? DateTime(2100)
                          : DateTime.parse(
                              offsetCivil(prior['valid_to'] as String, -1),
                            );
                      final chosen = await showDatePicker(
                        context: context,
                        initialDate: DateTime.parse(date),
                        firstDate: start,
                        lastDate: end,
                      );
                      if (chosen != null && context.mounted)
                        setDialog(() => date = civil(chosen));
                    },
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
              onPressed: busy
                  ? null
                  : () async {
                      final cents = decimal(raw);
                      if (cents == null ||
                          cents <= 0 ||
                          !RegExp(r'^[A-F]/\d{1,2}$').hasMatch(category)) {
                        await showProblem(
                          context,
                          StateError('Controlla categoria e rendita.'),
                        );
                        return;
                      }
                      setDialog(() => busy = true);
                      try {
                        await widget.archive.changeCadastral(
                          prior,
                          category,
                          cents,
                          date,
                        );
                        if (context.mounted) Navigator.pop(context);
                      } catch (e) {
                        if (context.mounted) {
                          await showProblem(context, e);
                          if (context.mounted) setDialog(() => busy = false);
                        }
                      }
                    },
              child: const Text('Salva visura'),
            ),
          ],
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> edit([Json? previous]) async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HoldingWizard(
          widget.archive,
          asset: widget.asset,
          previous: previous,
        ),
      ),
    );
    if (mounted) setState(() {});
  }
}

class HoldingWizard extends StatefulWidget {
  const HoldingWizard(
    this.archive, {
    super.key,
    this.asset,
    this.previous,
    this.draft,
  });
  final Archive archive;
  final Json? asset;
  final Json? previous;
  final Json? draft;
  @override
  State<HoldingWizard> createState() => _HoldingWizardState();
}

class _HoldingWizardState extends State<HoldingWizard> {
  late final Json asset = {
    ...?widget.asset,
    ...?widget.draft?['asset'] as Json?,
  };
  late final Json title = {
    'right_type': 'ownership',
    'numerator': 1,
    'denominator': 1,
    'confirmed': 0,
    'changed': 0,
    'valid_from': '2025-01-01',
    ...?widget.previous,
    ...?widget.draft?['title'] as Json?,
  };
  late int step = widget.asset == null
      ? ((widget.draft?['step'] as int?) ?? 0)
      : 2;
  final form = GlobalKey<FormState>();
  late Future<List<Json>> people = widget.archive.people();
  bool busy = false;
  bool advanced = false;
  String? amount;
  String? numerator;
  String? denominator;

  static const labels = [
    'In quale Comune si trova?',
    'Cosa dice la visura?',
    'Chi ha un diritto?',
    'Quale quota e da quando?',
    'Come usi l’immobile?',
    'Controlla i dati',
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text('Immobile · ${step + 1} di ${labels.length}'),
      actions: [
        if (widget.asset == null)
          TextButton(
            onPressed: busy ? null : saveDraft,
            child: const Text('Salva bozza'),
          ),
      ],
    ),
    body: PageBody(
      title: labels[step],
      child: Form(
        key: form,
        child: Panel(children: [...fields()]),
      ),
      action: Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          if (step > (widget.asset == null ? 0 : 2))
            OutlinedButton(
              onPressed: busy ? null : () => setState(() => step--),
              child: const Text('Indietro'),
            ),
          if (step != 0 || asset['comune'] != null)
            FilledButton(
              onPressed: busy ? null : advance,
              child: Text(step == 5 ? 'Salva immobile e periodo' : 'Continua'),
            ),
        ],
      ),
    ),
  );

  List<Widget> fields() => switch (step) {
    0 => [
      if (asset['comune'] != null)
        Text('${asset['comune_name'] ?? asset['comune']}'),
      OutlinedButton.icon(
        onPressed: selectComune,
        icon: const Icon(Icons.search),
        label: const Text('Cerca Comune'),
      ),
    ],
    1 => [
      input(
        'Nome da ricordare',
        value: asset['label'] as String?,
        required: true,
        set: (v) => asset['label'] = v.trim(),
        help:
            'Per esempio “Casa al mare”. Il nome resta su questo dispositivo.',
      ),
      const SizedBox(height: 12),
      input(
        'Categoria catastale',
        value: asset['category'] as String?,
        required: true,
        set: (v) => asset['category'] = v.trim().toUpperCase(),
        help: 'È indicata sulla visura, per esempio A/2.',
      ),
      const SizedBox(height: 12),
      input(
        'Rendita catastale in euro',
        value:
            amount ??
            (asset['income_cents'] == null
                    ? null
                    : (asset['income_cents'] as int) / 100)
                .toStringOrNull(),
        number: true,
        required: true,
        set: (v) => amount = v,
        help: 'Copia la rendita dalla visura, senza rivalutarla.',
      ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: advanced,
        title: const Text('Dettagli catastali'),
        onChanged: (v) => setState(() => advanced = v),
      ),
      if (advanced) ...[
        for (final key in ['sheet', 'parcel', 'unit'])
          input(
            const {
              'sheet': 'Foglio',
              'parcel': 'Particella',
              'unit': 'Subalterno',
            }[key]!,
            value: asset[key] as String?,
            set: (v) => asset[key] = v.trim(),
          ),
        const SizedBox(height: 8),
        dateTile(
          'Visura valida da',
          asset['valid_from'] as String? ?? '2025-01-01',
          (v) => asset['valid_from'] = v,
        ),
      ],
    ],
    2 => [
      FutureBuilder(
        future: people,
        builder: (context, snapshot) {
          if (snapshot.hasError)
            return const Text('Impossibile leggere le persone.');
          if (!snapshot.hasData) return const LinearProgressIndicator();
          return Column(
            children: [
              if (snapshot.data!.isNotEmpty)
                DropdownButtonFormField<String>(
                  initialValue: title['persona'] as String?,
                  decoration: const InputDecoration(labelText: 'Persona'),
                  items: [
                    for (final p in snapshot.data!)
                      DropdownMenuItem(
                        value: p['id'] as String,
                        child: Text('${p['first']} ${p['last']}'),
                      ),
                  ],
                  onChanged: (v) => setState(() => title['persona'] = v),
                ),
              TextButton.icon(
                onPressed: addPerson,
                icon: const Icon(Icons.person_add_outlined),
                label: const Text('Aggiungi una persona'),
              ),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        initialValue: title['right_type'] as String,
        decoration: InputDecoration(
          labelText: 'Diritto',
          suffixIcon: info('Controlla il rogito o l’atto costitutivo.'),
        ),
        items: [
          for (final entry in rights.entries)
            DropdownMenuItem(value: entry.key, child: Text(entry.value)),
        ],
        onChanged: (v) => setState(() => title['right_type'] = v),
      ),
    ],
    3 => [
      input(
        'Quota posseduta',
        number: true,
        required: true,
        value: numerator ?? title['numerator'].toString(),
        set: (v) => numerator = v,
        help: 'Per metà scrivi 1 qui e 2 sotto. Per l’intero lascia 1 e 1.',
      ),
      const SizedBox(height: 12),
      input(
        'Su quante parti?',
        number: true,
        required: true,
        value: denominator ?? title['denominator'].toString(),
        set: (v) => denominator = v,
      ),
      const SizedBox(height: 8),
      dateTile(
        'Primo giorno di possesso',
        title['valid_from'] as String,
        (v) => title['valid_from'] = v,
      ),
      dateTile(
        'Ultimo giorno incluso',
        title['valid_to'] == null
            ? null
            : offsetCivil(title['valid_to'] as String, -1),
        (v) => title['valid_to'] = offsetCivil(v, 1),
      ),
      if (title['valid_to'] != null)
        TextButton(
          onPressed: () => setState(() => title['valid_to'] = null),
          child: const Text('Il possesso è in corso'),
        ),
    ],
    4 => [
      DropdownButtonFormField<String>(
        initialValue: title['usage'] as String?,
        decoration: const InputDecoration(labelText: 'Uso per questo periodo'),
        isExpanded: true,
        items: [
          for (final e in usages.entries)
            DropdownMenuItem(value: e.key, child: Text(e.value)),
        ],
        onChanged: (v) => setState(() {
          title['usage'] = v;
          title['confirmed'] = 0;
        }),
      ),
      if (title['usage'] != null && title['usage'] != 'other') ...[
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: title['confirmed'] == 1,
          title: Text(switch (title['usage']) {
            'main_home' =>
              'Ci vivo abitualmente e qui ho la residenza anagrafica.',
            'agreed_rent' =>
              'Contratto registrato ex art. 2, c. 3, L. 431/1998. L’inquilino vi risiede e vi dimora. Ho verificato la conformità all’accordo locale.',
            'free_rent' => 'È locata con contratto a canone libero registrato.',
            _ => 'È a disposizione, senza locazione o comodato.',
          }),
          subtitle: const Text(
            'Confermo per tutto il periodo: nessuna condizione speciale, assimilazione o pertinenza da collegare.',
          ),
          onChanged: (v) =>
              setState(() => title['confirmed'] = v == true ? 1 : 0),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          value: title['changed'] == 1,
          title: const Text('Variazione da dichiarare nel modello F24'),
          secondary: info(
            'Spunta se sei tenuto a presentare la dichiarazione IMU per una variazione.',
          ),
          onChanged: (v) =>
              setState(() => title['changed'] = v == true ? 1 : 0),
        ),
      ],
    ],
    _ => [
      Text(
        '${asset['label']} · ${asset['comune_name'] ?? asset['comune']} · ${asset['category']}',
      ),
      Text(
        '${rights[title['right_type']]} · ${title['numerator']}/${title['denominator']}',
      ),
      Text(
        'Dal ${title['valid_from']} · ${usages[title['usage']] ?? 'Uso da chiarire'}',
      ),
      if (title['confirmed'] != 1)
        const Text(
          'Potrai salvare il periodo e completare i dati prima del calcolo.',
        ),
    ],
  };

  Widget dateTile(String label, String? value, ValueChanged<String> set) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.event_outlined),
        title: Text(label),
        subtitle: Text(value ?? 'In corso'),
        onTap: () async {
          final date = await showDatePicker(
            context: context,
            initialDate: DateTime.tryParse(value ?? '') ?? DateTime.now(),
            firstDate: DateTime(1900),
            lastDate: DateTime(2100),
          );
          if (date != null && mounted) setState(() => set(civil(date)));
        },
      );

  Future<void> selectComune() async {
    final selected = await chooseComune(context, widget.archive);
    if (selected != null && mounted)
      setState(() {
        asset['comune'] = selected['code'];
        asset['comune_name'] = selected['name'];
      });
  }

  Future<void> addPerson() async {
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(builder: (_) => PersonEditor(widget.archive)),
    );
    if (mounted) {
      final refreshed = widget.archive.people();
      setState(() {
        people = refreshed;
      });
    }
  }

  Future<void> saveDraft() async {
    if (amount != null) asset['income_cents'] = decimal(amount!);
    if (numerator != null)
      title['numerator'] = int.tryParse(numerator!) ?? title['numerator'];
    if (denominator != null)
      title['denominator'] = int.tryParse(denominator!) ?? title['denominator'];
    try {
      await widget.archive.saveDraft({
        'asset': asset,
        'title': title,
        'step': step,
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    }
  }

  Future<void> advance() async {
    if (!form.currentState!.validate()) return;
    try {
      if (step == 1) {
        final cents = amount == null
            ? asset['income_cents'] as int?
            : decimal(amount!);
        if (cents == null ||
            cents <= 0 ||
            !RegExp(
              r'^[A-F]/\d{1,2}$',
            ).hasMatch(asset['category'] as String? ?? '')) {
          throw StateError(
            'Inserisci la categoria come A/2 e una rendita positiva.',
          );
        }
        asset['income_cents'] = cents;
        asset['valid_from'] ??= '2025-01-01';
      }
      if (step == 2 && title['persona'] == null)
        throw StateError('Scegli o aggiungi una persona.');
      if (step == 3) {
        final n = int.tryParse(numerator ?? title['numerator'].toString()) ?? 0;
        final d =
            int.tryParse(denominator ?? title['denominator'].toString()) ?? 0;
        if (n <= 0 || d < n || d > 1000000000)
          throw StateError(
            'La quota deve essere maggiore di zero e al massimo intera.',
          );
        final gcd = BigInt.from(n).gcd(BigInt.from(d)).toInt();
        title['numerator'] = n ~/ gcd;
        title['denominator'] = d ~/ gcd;
      }
      if (step < 5) {
        setState(() => step++);
        return;
      }
      setState(() => busy = true);
      await widget.archive.saveHolding(
        asset,
        title,
        replace: widget.previous?['id'] as String?,
      );
      if (widget.asset == null) await widget.archive.clearDraft();
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted && busy) setState(() => busy = false);
    }
  }
}

extension on Object? {
  String? toStringOrNull() => this?.toString();
}
