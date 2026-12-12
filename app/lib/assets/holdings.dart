import 'package:flutter/material.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../people/people.dart';
import '../storage/db.dart';
import 'holding_change.dart';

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
      MaterialPageRoute(builder: (_) => HoldingDetail(widget.archive, asset)),
    );
    if (mounted) setState(() {});
  }
}

class HoldingDetail extends StatefulWidget {
  const HoldingDetail(
    this.archive,
    this.asset, {
    super.key,
    this.showValuation = false,
  });
  final bool showValuation;
  final Archive archive;
  final Json asset;
  @override
  State<HoldingDetail> createState() => HoldingDetailState();
}

class HoldingDetailState extends State<HoldingDetail> {
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Immobile')),
    body: PageBody(
      title: widget.asset['label'] as String,
      caption: 'Persone, quote e periodi di possesso.',
      action: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            onPressed: change,
            child: const Text('Registra variazione'),
          ),
          OutlinedButton(
            onPressed: () => edit(),
            child: const Text('Aggiungi periodo o titolare'),
          ),
        ],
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
              initiallyExpanded: widget.showValuation,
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

  Future<void> change() async {
    final periods = await widget.archive.titles(widget.asset['id'] as String);
    if (!mounted) return;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HoldingChange(widget.archive, widget.asset, periods),
      ),
    );
    if (saved == true && mounted) setState(() {});
  }

  Future<void> changeState(Json prior) async {
    var category = prior['category'] as String;
    var raw = ((prior['income_cents'] as int) / 100).toString();
    var date = prior['valid_from'] as String;
    var event = 'unknown';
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
                  const SizedBox(height: 8),
                  DropdownButtonFormField<String>(
                    initialValue: event,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Motivo della variazione',
                    ),
                    items: const [
                      DropdownMenuItem(
                        value: 'unknown',
                        child: Text('Da verificare'),
                      ),
                      DropdownMenuItem(
                        value: 'annual',
                        child: Text('Revisione ordinaria della rendita'),
                      ),
                      DropdownMenuItem(
                        value: 'works',
                        child: Text('Ultimazione o primo utilizzo dopo lavori'),
                      ),
                      DropdownMenuItem(
                        value: 'correction',
                        child: Text('Rettifica con decorrenza documentata'),
                      ),
                    ],
                    onChanged: (v) => setDialog(() => event = v!),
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
                          event: event,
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
    this.entryStep,
  });
  final Archive archive;
  final Json? asset;
  final Json? previous;
  final Json? draft;
  final int? entryStep;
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
    ...?widget.previous,
    ...?widget.draft?['title'] as Json?,
  };
  late int step =
      widget.entryStep ??
      (widget.asset == null ? ((widget.draft?['step'] as int?) ?? 0) : 2);
  final form = GlobalKey<FormState>();
  late Future<List<Json>> people = widget.archive.people();
  bool busy = false;
  bool advanced = false;
  String? amount;
  String? numerator;
  String? denominator;
  bool percentage = false;
  String? sharePercent;
  late final Future<List<Json>> homes = widget.archive.properties();
  String get kind => asset['kind'] as String? ?? 'fabbricato';
  List<String> get facts => (title['facts'] as List? ?? []).cast<String>();
  bool get mainLuxury =>
      title['usage'] == 'main_home' &&
      ['A/1', 'A/8', 'A/9'].contains(asset['category']);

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
      DropdownButtonFormField<String>(
        initialValue: kind,
        decoration: const InputDecoration(labelText: 'Tipo di immobile'),
        items: const [
          DropdownMenuItem(value: 'fabbricato', child: Text('Fabbricato')),
          DropdownMenuItem(value: 'terreno', child: Text('Terreno agricolo')),
          DropdownMenuItem(value: 'area', child: Text('Area edificabile')),
        ],
        onChanged: (v) => setState(() {
          asset['kind'] = v;
          asset.remove('category');
          asset.remove('income_cents');
          amount = null;
          title.remove('usage');
          title['confirmed'] = 0;
        }),
      ),
      if (kind == 'fabbricato') ...[
        const SizedBox(height: 12),
        input(
          'Categoria catastale',
          value: asset['category'] as String?,
          required: true,
          set: (v) => asset['category'] = v.trim().toUpperCase(),
          help: 'Copia la categoria indicata sulla visura, per esempio A/2.',
        ),
      ],
      const SizedBox(height: 12),
      input(
        switch (kind) {
          'terreno' => 'Reddito dominicale in euro',
          'area' => 'Valore venale in euro',
          _ => 'Rendita catastale in euro',
        },
        key: ValueKey(kind),
        value:
            amount ??
            (asset['income_cents'] == null
                ? null
                : ((asset['income_cents'] as int) / 100).toString()),
        number: true,
        required: true,
        set: (v) => amount = v,
        help: kind == 'area'
            ? 'Valore complessivo di mercato alla data fiscalmente rilevante.'
            : 'Copia l’importo dalla visura, senza rivalutarlo.',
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
          asset['valid_from'] as String?,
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
      if (widget.asset != null)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Diritto separato su una quota distinta'),
          secondary: info(
            'Usa questa opzione soltanto se l’atto individua una quota diversa da quelle già registrate.',
          ),
          value: title['share_track'] != null,
          onChanged: widget.previous == null
              ? (v) => setState(() {
                  if (v == true) {
                    title['share_track'] = newId();
                  } else {
                    title.remove('share_track');
                  }
                })
              : null,
        ),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: percentage,
        title: const Text('Inserisci la quota in percentuale'),
        onChanged: (v) => setState(() => percentage = v),
      ),
      if (percentage)
        input(
          'Quota in percentuale',
          number: true,
          required: true,
          value: sharePercent,
          set: (v) => sharePercent = v,
          help: 'Per metà scrivi 50. Per un terzo usa la frazione 1/3.',
        )
      else ...[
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
      ],
      dateTile(
        'Primo giorno di possesso',
        title['valid_from'] as String?,
        (v) => title['valid_from'] = v,
      ),
      if (title['valid_from'] != null)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Acquisito con un trasferimento'),
          value: title['transfer_in'] == true,
          onChanged: (v) => setState(() => title['transfer_in'] = v == true),
        ),
      dateTile(
        'Ultimo giorno incluso',
        title['valid_to'] == null
            ? null
            : offsetCivil(title['valid_to'] as String, -1),
        (v) => title['valid_to'] = offsetCivil(v, 1),
      ),
      if (title['valid_to'] != null) ...[
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Ceduto con un trasferimento'),
          value: title['transfer_out'] == true,
          onChanged: (v) => setState(() => title['transfer_out'] = v == true),
        ),
        TextButton(
          onPressed: () => setState(() {
            title['valid_to'] = null;
            title['transfer_out'] = false;
          }),
          child: const Text('Il possesso è in corso'),
        ),
      ],
    ],
    4 => [
      if (title['right_type'] == 'bare')
        const Text('La nuda proprietà da sola non è soggetta a IMU.')
      else ...[
        if (kind == 'fabbricato')
          DropdownButtonFormField<String>(
            initialValue: title['usage'] as String?,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Uso per questo periodo',
            ),
            items: [
              for (final e in usages.entries)
                DropdownMenuItem(value: e.key, child: Text(e.value)),
            ],
            onChanged: (v) => setState(() {
              title['usage'] = v;
              title['confirmed'] = 0;
              title['facts'] = <String>[];
              title.remove('main_home');
              title.remove('included_appurtenances');
            }),
          ),
        if (kind != 'fabbricato' ||
            (title['usage'] != null && title['usage'] != 'other')) ...[
          if (title['usage'] == 'appurtenance')
            FutureBuilder(
              future: homes,
              builder: (context, snapshot) {
                final eligible = (snapshot.data ?? <Json>[])
                    .where(
                      (p) =>
                          p['id'] != asset['id'] &&
                          p['kind'] == 'fabbricato' &&
                          p['comune'] == asset['comune'] &&
                          RegExp(
                            r'^A/(?:[1-9]|11)$',
                          ).hasMatch(p['category'] as String),
                    )
                    .toList();
                return DropdownButtonFormField<String>(
                  initialValue:
                      eligible.any((p) => p['id'] == title['main_home'])
                      ? title['main_home'] as String?
                      : null,
                  decoration: const InputDecoration(
                    labelText: 'Abitazione collegata',
                  ),
                  isExpanded: true,
                  items: [
                    for (final p in eligible)
                      DropdownMenuItem(
                        value: p['id'] as String,
                        child: Text(p['label'] as String),
                      ),
                  ],
                  onChanged: (v) => setState(() => title['main_home'] = v),
                );
              },
            ),
          if (mainLuxury)
            input(
              'Quanti titolari ci vivono e vi risiedono?',
              number: true,
              required: true,
              value: title['occupants']?.toString(),
              set: (v) => title['occupants'] = int.tryParse(v),
              help:
                  'Conta solo i soggetti passivi che la usano come abitazione principale.',
            ),
          if (title['usage'] == 'main_home')
            ExpansionTile(
              title: const Text(
                'Pertinenze già incluse nella visura della casa',
              ),
              children: [
                for (final c in ['C/2', 'C/6', 'C/7'])
                  CheckboxListTile(
                    title: Text(c),
                    value: (title['included_appurtenances'] as List? ?? [])
                        .contains(c),
                    onChanged: (v) => setState(() {
                      final list =
                          (title['included_appurtenances'] as List? ?? [])
                              .cast<String>()
                              .toSet();
                      if (v == true) {
                        list.add(c);
                      } else {
                        list.remove(c);
                      }
                      title['included_appurtenances'] = list.toList()..sort();
                    }),
                  ),
              ],
            ),
          for (final key in [
            if (kind == 'terreno') 'agricultural_exemption',
            if (kind == 'fabbricato' && title['usage'] != 'appurtenance') ...[
              'historic',
              if (title['usage'] == 'available') ...[
                'uninhabitable',
                'occupied_unlawfully',
                'pension_abroad',
              ],
              if (title['usage'] == 'loan') 'qualified_loan',
              if (title['usage'] == 'agreed_rent') 'tenant_main',
            ],
            'local_special',
          ])
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(fiscalFacts[key]!),
              secondary: switch (key) {
                'agricultural_exemption' => info(
                  'Verifica che ricorra una delle esenzioni di legge, per esempio terreno posseduto e condotto da CD o IAP iscritto, oppure terreno in area montana individuata dalla normativa.',
                ),
                'tenant_main' => info(
                  'Il prospetto di Milano richiede entrambe le condizioni per l’aliquota locale agevolata. Per un’altra aliquota applicabile indica la relativa condizione comunale.',
                ),
                'qualified_loan' => info(
                  'Contratto registrato tra genitore e figlio per abitazione principale, con residenza e dimora del comodante nello stesso Comune e rispetto dei limiti sulle abitazioni possedute. A/1, A/8 e A/9 sono escluse.',
                ),
                'pension_abroad' => info(
                  'Una sola abitazione in Italia, non locata né in comodato, posseduta in proprietà o usufrutto. La pensione deve maturare in convenzione internazionale con l’Italia e la residenza deve essere nello Stato estero di assicurazione.',
                ),
                'local_special' => info(
                  'Spunta se trovi una riga specifica nel prospetto, per esempio per accordi locali o categorie. L’app ti chiederà il riferimento e l’aliquota.',
                ),
                _ => null,
              },
              value: facts.contains(key),
              onChanged: (v) => setState(() {
                final updated = facts.toSet();
                if (v == true) {
                  updated.add(key);
                } else {
                  updated.remove(key);
                }
                title['facts'] = updated.toList()..sort();
                if (key == 'local_special' && v != true)
                  title.remove('local_case');
                title['confirmed'] = 0;
              }),
            ),
          if (facts.contains('local_special'))
            input(
              'Riferimento alla condizione del prospetto',
              value: title['local_case'] as String?,
              required: true,
              set: (v) => title['local_case'] = v.trim().toLowerCase(),
              help:
                  'Usa il nome breve della riga, ad esempio “immobile storico in centro”.',
            ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: title['confirmed'] == 1,
            title: Text(switch (title['usage']) {
              'main_home' =>
                'Ci vivo abitualmente e qui ho la residenza anagrafica.',
              'appurtenance' =>
                'È al servizio durevole dell’abitazione che ho selezionato.',
              'agreed_rent' =>
                'Contratto registrato a canone concordato e requisiti del Comune verificati.',
              'free_rent' =>
                'È locata con contratto a canone libero registrato.',
              'loan' =>
                'È concessa in comodato. Ho verificato il contratto e le condizioni applicabili.',
              'rural' =>
                'L’uso è strumentale all’agricoltura e la ruralità è documentata.',
              _ =>
                kind == 'fabbricato'
                    ? 'È a disposizione, senza locazione o comodato.'
                    : 'Confermo tipologia e valore fiscale per questo periodo.',
            }),
            subtitle: const Text(
              'Ho verificato anche le condizioni comunali e segnalato quelle speciali.',
            ),
            onChanged: (v) =>
                setState(() => title['confirmed'] = v == true ? 1 : 0),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: title['changed'] == 1,
            title: const Text('Variazione da indicare nel modello F24'),
            secondary: info(
              'Spunta se la variazione comporta la presentazione della dichiarazione IMU.',
            ),
            onChanged: (v) =>
                setState(() => title['changed'] = v == true ? 1 : 0),
          ),
        ],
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
        subtitle: Text(
          value ?? (label.startsWith('Ultimo') ? 'In corso' : 'Scegli la data'),
        ),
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
            cents < 0 ||
            (kind == 'fabbricato' &&
                !RegExp(
                  r'^[A-F]/\d{1,2}$',
                ).hasMatch(asset['category'] as String? ?? ''))) {
          throw StateError('Controlla categoria e valore fiscale.');
        }
        asset['income_cents'] = cents;
        if (kind != 'fabbricato') {
          asset['category'] = '';
          title['usage'] = 'available';
        }
      }
      if (step == 2 && title['persona'] == null)
        throw StateError('Scegli o aggiungi una persona.');
      if (step == 3) {
        if (title['valid_from'] == null)
          throw StateError('Indica il primo giorno di possesso.');
        final n = percentage
            ? decimal(sharePercent ?? '', precision: 6) ?? 0
            : int.tryParse(numerator ?? title['numerator'].toString()) ?? 0;
        final d = percentage
            ? 100000000
            : int.tryParse(denominator ?? title['denominator'].toString()) ?? 0;
        if (n <= 0 || d < n || d > 1000000000)
          throw StateError(
            'La quota deve essere maggiore di zero e al massimo intera.',
          );
        final divisor = BigInt.from(n).gcd(BigInt.from(d)).toInt();
        title['numerator'] = n ~/ divisor;
        title['denominator'] = d ~/ divisor;
        if (widget.asset == null) asset['valid_from'] ??= title['valid_from'];
      }
      if (step == 4 &&
          title['confirmed'] == 1 &&
          mainLuxury &&
          ((title['occupants'] as int? ?? 0) < 1)) {
        throw StateError(
          'Indica quanti soggetti passivi usano la casa come abitazione principale.',
        );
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
