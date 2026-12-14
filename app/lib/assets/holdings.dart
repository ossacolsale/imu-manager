import 'dart:convert';

import 'package:flutter/material.dart';
import '../imu/presentation.dart';
import '../imu/actions_menu.dart';
import '../imu/civil_input.dart';
import 'cadastral_fields.dart';
import 'shares.dart';
import '../native/engine.dart';
import '../people/picker.dart';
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

String startLabel(Json row) => row['start_unspecified'] == true
    ? 'Data non precisata'
    : displayDate(row['valid_from'] as String?);

String usageChoice(String value) => switch (value) {
  'main_home' => 'Abitazione principale · residenza e dimora abituale',
  'agreed_rent' => 'Locazione registrata a canone concordato',
  'free_rent' => 'Locazione registrata a canone libero',
  'rural' => 'Fabbricato rurale strumentale documentato',
  _ => usages[value]!,
};

Future<Json?> chooseComune(
  BuildContext context,
  Archive archive, {
  String? at,
}) => showModalBottomSheet<Json>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  builder: (_) => _ComunePicker(archive, at: at),
);

class _ComunePicker extends StatefulWidget {
  const _ComunePicker(this.archive, {this.at});
  final String? at;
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
              future: widget.archive.comuni(query, at: widget.at),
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
  late Future<List<Json>> index = widget.archive.propertyIndex();
  String query = '';
  bool archived = false;
  int get year => widget.archive.rules.defaultYear(DateTime.now());

  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Immobili',
    action: Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        OutlinedButton.icon(
          onPressed: start,
          icon: const Icon(Icons.add_home_outlined),
          label: const Text('Aggiungi immobile'),
        ),
        FilledButton.icon(
          onPressed: () async {
            final saved = await Navigator.push<bool>(
              context,
              MaterialPageRoute(builder: (_) => HoldingChange(widget.archive)),
            );
            if (saved == true && mounted) {
              setState(() => index = widget.archive.propertyIndex());
            }
          },
          icon: const Icon(Icons.history),
          label: const Text('Registra una variazione'),
        ),
      ],
    ),
    child: Panel(
      children: [
        input(
          'Cerca immobile, Comune, visura, titolare o gruppo',
          set: (v) => setState(() => query = v),
        ),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Mostra archiviati'),
          value: archived,
          onChanged: (v) => setState(() => archived = v == true),
        ),
        FutureBuilder(
          future: index,
          builder: (context, snap) {
            if (snap.hasError)
              return const Text('Impossibile leggere gli immobili.');
            if (!snap.hasData) return const LinearProgressIndicator();
            final groups = <String, (String, List<Json>)>{};
            for (final row in snap.data!) {
              if (!archived && row['archived'] == 1) continue;
              final owners = (row['owners'] as List).cast<Json>();
              final names = <String, String>{
                for (final person in owners)
                  for (final group in personGroups(person))
                    group['id'] as String: group['label'] as String,
              };
              if (!matchesText(query, [
                for (final k in [
                  'label',
                  'comune',
                  'comune_name',
                  'category',
                  'sheet',
                  'parcel',
                  'unit',
                  'extra',
                ])
                  row[k],
                ...owners.expand((p) => [personName(p), p['cf']]),
                ...names.values,
              ]))
                continue;
              if (names.isEmpty || row['archived'] == 1) {
                (groups[row['archived'] == 1 ? 'archive' : 'none'] ??= (
                  row['archived'] == 1 ? 'Archiviati' : 'Senza gruppo',
                  <Json>[],
                )).$2.add(row);
              } else {
                for (final e in names.entries) {
                  (groups[e.key] ??= (e.value, <Json>[])).$2.add(row);
                }
              }
            }
            final sections = groups.values.toList()
              ..sort((a, b) => a.$1.compareTo(b.$1));
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sections.isEmpty)
                  const ListTile(title: Text('Nessun immobile trovato.')),
                for (final (label, rows) in sections) ...[
                  const Divider(),
                  Text(label, style: Theme.of(context).textTheme.titleMedium),
                  for (final row in rows) tile(row),
                ],
              ],
            );
          },
        ),
      ],
    ),
  );

  Widget tile(Json row) {
    final kind = row['kind'];
    final category = row['category'] as String;
    final acquired = (row['rights'] as List)
        .cast<Json>()
        .where(
          (t) => activeOn(t, '$year-12-31') && t['start_unspecified'] != true,
        )
        .toList();
    Share sum(Iterable<Json> rows) =>
        rows.fold(Share.zero, (acc, t) => acc + Share.of(t));
    final taxable = sum(acquired.where((t) => t['right_type'] != 'bare'));
    final underlying = sum(
      acquired.where((t) => ['bare', 'ownership'].contains(t['right_type'])),
    );
    final minimum = taxable.compareTo(underlying) > 0 ? taxable : underlying;
    final upper =
        taxable + sum(acquired.where((t) => t['right_type'] == 'bare'));
    final maximum = upper.compareTo(Share.one) > 0 ? Share.one : upper;
    final haveBoth = minimum.compareTo(maximum) != 0;
    final type = switch (kind) {
      'terreno' => 'Terreno agricolo',
      'area' => 'Area edificabile',
      _ =>
        RegExp(r'^A/(?:[1-9]|11)$').hasMatch(category)
            ? 'Abitazione'
            : 'Fabbricato',
    };
    final icon = switch (type) {
      'Terreno agricolo' => Icons.agriculture_outlined,
      'Area edificabile' => Icons.map_outlined,
      'Abitazione' => Icons.home_outlined,
      _ => Icons.business_outlined,
    };
    final subjects = (row['owners'] as List).length;
    final status = row['imu_status'];
    final date = displayDate('$year-12-31');
    return ListTile(
      leading: Icon(icon),
      title: Text(row['label'] as String),
      subtitle: Text(
        '${row['comune_name'] ?? row['comune']} · $type · $subjects ${subjects == 1 ? 'persona' : 'persone'}',
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Tooltip(
            message:
                'Quota sottostante censita al $date. Le quote complementari possono sovrapporsi.',
            child: Text(haveBoth ? '≥ ${minimum.label}' : minimum.label),
          ),
          const SizedBox(width: 8),
          Tooltip(
            message: switch (status) {
              'due' => 'IMU dovuta nel $year per almeno un titolare censito',
              'exempt' =>
                'Interamente esente nel $year per le quote verificate',
              _ => 'Situazione IMU $year da determinare',
            },
            child: Icon(switch (status) {
              'due' => Icons.euro,
              'exempt' => Icons.money_off,
              _ => Icons.help_outline,
            }),
          ),
        ],
      ),
      onTap: () => open(row),
    );
  }

  Future<void> start() async {
    final initial = await widget.archive.draft();
    if (!mounted) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HoldingWizard(widget.archive, draft: initial),
      ),
    );
    if (mounted)
      setState(() {
        index = widget.archive.propertyIndex();
      });
  }

  Future<void> open(Json asset) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => HoldingDetail(widget.archive, asset)),
    );
    if (mounted)
      setState(() {
        index = widget.archive.propertyIndex();
      });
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
  late final property = Json.of(widget.asset);
  String get assetId => property['id'] as String;
  String get kind => property['kind'] as String? ?? 'fabbricato';

  void saved() {
    setState(() {});
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text('Modifiche salvate.')));
  }

  String useLabel(Json row) {
    if (row['right_type'] == 'bare') return 'Nuda proprietà';
    if (kind == 'terreno') return 'Terreno agricolo';
    if (kind == 'area') return 'Area edificabile';
    return usages[row['usage']] ?? 'Uso da chiarire';
  }

  Widget titleCard(Json t) => ListTile(
    title: Text('${t['first']} ${t['last']} · ${Share.of(t).label}'),
    subtitle: Text(
      [
        '${rights[t['right_type']]} · ${startLabel(t)} → ${displayDate(t['valid_to'] == null ? null : offsetCivil(t['valid_to'] as String, -1), empty: 'in corso')}',
        if (t['right_type'] != 'bare') useLabel(t),
      ].join('\n'),
    ),
    trailing: const Icon(Icons.edit_outlined),
    onTap: () => edit(t),
  );

  List<Widget> titleCards(List<Json> rows) {
    final groups = <String, List<Json>>{};
    final unlinked = <Json>[];
    for (final row in rows) {
      final group = row['complement_group'];
      if (group is String) {
        (groups[group] ??= []).add(row);
      } else {
        unlinked.add(row);
      }
    }
    final bare = unlinked.where((t) => t['right_type'] == 'bare').toList();
    final usufruct = unlinked
        .where((t) => t['right_type'] == 'usufruct')
        .toList();
    if (bare.length == 1 &&
        usufruct.length == 1 &&
        Share.of(bare.single).compareTo(Share.of(usufruct.single)) == 0 &&
        overlaps(bare.single, usufruct.single)) {
      final pair = [bare.single, usufruct.single];
      unlinked.removeWhere(pair.contains);
      groups['possible'] = pair;
    }
    return [
      for (final row in unlinked) titleCard(row),
      for (final group in groups.entries)
        ExpansionTile(
          initiallyExpanded: true,
          title: Text(
            group.key == 'possible'
                ? 'Possibili diritti complementari'
                : 'Diritti sulla stessa quota',
          ),
          children: [
            for (final role in ['bare', 'usufruct'])
              for (final row in group.value.where(
                (t) => t['right_type'] == role,
              ))
                titleCard(row),
          ],
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Immobile'),
      actions: [
        ActionsMenu(
          label: 'Azioni',
          icon: Icons.build_outlined,
          onSelected: propertyAction,
          groups: [
            [
              property['archived'] == 1
                  ? const ActionEntry(
                      'archive',
                      'Riattiva immobile',
                      Icons.unarchive_outlined,
                    )
                  : const ActionEntry(
                      'archive',
                      'Archivia immobile',
                      Icons.archive_outlined,
                    ),
            ],
            const [
              ActionEntry(
                'remove',
                'Rimuovi inserimento accidentale',
                Icons.delete_outline,
                destructive: true,
              ),
            ],
          ],
        ),
      ],
    ),
    body: PageBody(
      title: property['label'] as String,
      titleAction: IconButton(
        tooltip: 'Modifica nome dell’immobile',
        onPressed: () => propertyAction('name'),
        icon: const Icon(Icons.edit_outlined),
      ),
      caption: property['archived'] == 1
          ? 'Archiviato · incluso nei calcoli secondo i periodi di possesso.'
          : 'Persone, quote e periodi di possesso.',
      action: FilledButton(
        onPressed: change,
        child: const Text('Registra una variazione'),
      ),
      child: Column(
        children: [
          FutureBuilder(
            future: widget.archive.titles(widget.asset['id'] as String),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Text('Impossibile leggere i periodi.');
              if (!snapshot.hasData) return const LinearProgressIndicator();
              return Panel(children: [...titleCards(snapshot.data!)]);
            },
          ),
          const SizedBox(height: 12),
          TextButton(
            onPressed: () => edit(),
            child: const Text('Aggiungi un titolo già esistente'),
          ),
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
                      '${kind == 'terreno'
                          ? (jsonDecode(row['extra'] as String)['quality'] ?? 'Terreno agricolo')
                          : kind == 'area'
                          ? 'Area edificabile'
                          : row['category']} · ${euro(row['income_cents'] as int)}',
                    ),
                    subtitle: Text(
                      row['valid_from'] == '1900-01-01'
                          ? 'Decorrenza non precisata'
                          : 'Dal ${displayDate(row['valid_from'] as String?)}',
                    ),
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

  Future<void> change({String? event, String? date}) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HoldingChange(
          widget.archive,
          asset: property,
          initialEvent: event,
          initialDate: date,
        ),
      ),
    );
    if (saved == true && mounted) this.saved();
  }

  Future<void> propertyAction(String action) async {
    try {
      if (action == 'name') {
        var label = property['label'] as String;
        final name = await showDialog<String>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Nome da ricordare'),
            content: input(
              'Nome',
              value: label,
              set: (value) => label = value.trim(),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, label),
                child: const Text('Salva nome'),
              ),
            ],
          ),
        );
        if (name == null || name.isEmpty) return;
        await widget.archive.labelProperty(assetId, name);
        property['label'] = name;
      } else {
        final archived = property['archived'] == 1;
        final remove = action == 'remove';
        final confirm = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(
              remove
                  ? 'Rimuovere l’inserimento?'
                  : archived
                  ? 'Riattivare l’immobile?'
                  : 'Archiviare l’immobile?',
            ),
            content: Text(
              remove
                  ? 'L’immobile può essere rimosso se non ha riferimenti storici.'
                  : 'Questo cambia la posizione nell’elenco. I calcoli continuano a considerare i periodi di possesso registrati.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Annulla'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Conferma'),
              ),
            ],
          ),
        );
        if (confirm != true) return;
        if (remove) {
          await widget.archive.removeAccidentalProperty(assetId);
          if (mounted) Navigator.pop(context);
          return;
        }
        await widget.archive.archiveProperty(assetId, !archived);
        property['archived'] = archived ? 0 : 1;
      }
      if (mounted) saved();
    } catch (e) {
      if (mounted) await showProblem(context, e);
    }
  }

  Future<void> changeState(Json prior) =>
      change(event: 'cadastral', date: prior['valid_from'] as String);

  Future<void> edit([Json? previous]) async {
    final result = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => HoldingWizard(
          widget.archive,
          asset: widget.asset,
          previous: previous,
        ),
      ),
    );
    if (result == true && mounted) saved();
  }
}

class HoldingWizard extends StatefulWidget {
  const HoldingWizard(
    this.archive, {
    super.key,
    this.asset,
    this.previous,
    this.draft,
    this.draftKey = 'holding',
    this.entryStep,
    this.taxYear,
    this.fiscalCondition,
    this.farmlandTerritory,
    this.eventQuestion = false,
  });
  final Archive archive;
  final Json? asset;
  final Json? previous;
  final Json? draft;
  final String draftKey;
  final int? entryStep;
  final int? taxYear;
  final String? fiscalCondition;
  final String? farmlandTerritory;
  final bool eventQuestion;
  @override
  State<HoldingWizard> createState() => _HoldingWizardState();
}

class _HoldingWizardState extends State<HoldingWizard> {
  late final Json asset = {
    ...?widget.asset,
    ...?widget.draft?['asset'] as Json?,
  };
  late Json title = {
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
  late bool percentage = Share.of(title).percentage != null;
  String? sharePercent;
  late final Future<List<Json>> homes = widget.archive.properties();
  String get kind => asset['kind'] as String? ?? 'fabbricato';
  List<String> get facts => (title['facts'] as List? ?? []).cast<String>();
  bool get mainLuxury =>
      title['usage'] == 'main_home' &&
      ['A/1', 'A/8', 'A/9'].contains(asset['category']);

  late final queued = (widget.draft?['titles'] as List? ?? [])
      .cast<Json>()
      .map(Json.of)
      .toList();
  late final reuse = Map<String, String>.of(
    (widget.draft?['reuse'] as Map? ?? {}).cast<String, String>(),
  );
  late int? editIndex = widget.draft?['edit_index'] as int?;
  late Future<List<Json>> existing = widget.asset?['id'] == null
      ? Future.value([])
      : widget.archive.titles(widget.asset!['id'] as String);
  int get referenceYear =>
      widget.taxYear ?? widget.archive.rules.defaultYear(DateTime.now());
  String? get farmlandTerritory =>
      widget.farmlandTerritory ??
      (widget.archive.bundle['farmland_zones'] as List? ?? [])
              .cast<Json>()
              .where(
                (z) =>
                    z['comune'] == asset['comune'] &&
                    z['year'] == referenceYear,
              )
              .firstOrNull?['territory']
          as String?;

  bool asks(String condition) {
    if (widget.fiscalCondition == condition) return true;
    final code = asset['comune'] as String?;
    final category = asset['category'];
    final years = {
      referenceYear,
      if ((title['valid_from'] as String? ?? '').compareTo(
            '$referenceYear-07-01',
          ) <
          0)
        referenceYear - 1,
    };
    bool applies(Json row) =>
        (row['category'] == null || row['category'] == category) &&
        (row['categories'] == null ||
            (row['categories'] as List).contains(category));
    return (widget.archive.bundle['rates'] as List).cast<Json>().any(
          (row) =>
              row['comune'] == code &&
              years.contains(row['year']) &&
              applies(row) &&
              (row['when'] as List? ?? []).contains(condition),
        ) ||
        code != null &&
            years.any((year) {
              final rules =
                  widget.archive.rules.mef[year]?.reviewed(
                        code,
                      )?['restrictions']
                      as List? ??
                  [];
              return rules.cast<Json>().any(
                (row) => row['condition'] == condition && applies(row),
              );
            });
  }

  Widget declaration(
    String field,
    String label, {
    String? help,
    String? historicalFact,
  }) => DropdownButtonFormField<String>(
    key: ValueKey(field),
    initialValue: title[field] == null
        ? (facts.contains(historicalFact) ? 'true' : 'unknown')
        : '${title[field]}',
    isExpanded: true,
    decoration: InputDecoration(
      labelText: label,
      helperText: help,
      helperMaxLines: 3,
    ),
    items: const [
      DropdownMenuItem(value: 'unknown', child: Text('Da verificare')),
      DropdownMenuItem(value: 'true', child: Text('Sì')),
      DropdownMenuItem(value: 'false', child: Text('No')),
    ],
    onChanged: (value) => setState(() {
      if (facts.contains(historicalFact)) {
        title['facts'] = facts.where((f) => f != historicalFact).toList();
      }
      if (value == 'unknown') {
        title.remove(field);
      } else {
        title[field] = value == 'true';
      }
    }),
  );

  List<Json> get entries {
    if (editIndex case final int index) {
      return [...queued.take(index), title, ...queued.skip(index + 1)];
    }
    return [...queued, title];
  }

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
              onPressed: busy ? null : back,
              child: const Text('Indietro'),
            ),
          if (step != 0 || asset['comune'] != null)
            FilledButton(
              onPressed: busy ? null : advance,
              child: Text(step == 5 ? 'Salva immobile e titolari' : 'Continua'),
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
        valuationLabel(kind),
        key: ValueKey(kind),
        value:
            amount ??
            (asset['income_cents'] == null
                ? null
                : amountText(asset['income_cents'] as int)),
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
        ...cadastralFields(kind, asset),
        const SizedBox(height: 8),
        dateTile(
          'Visura valida da',
          asset['valid_from'] as String?,
          (v) => asset['valid_from'] = v,
        ),
      ],
    ],
    2 => [
      OutlinedButton.icon(
        onPressed: selectPerson,
        icon: const Icon(Icons.person_search_outlined),
        label: Text(
          title['person_label'] as String? ??
              (title['first'] == null
                  ? 'Scegli una persona'
                  : personName(title)),
        ),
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
        onChanged: (v) => setState(() {
          if (v != title['right_type']) {
            title.remove('complement_group');
            title['right_type'] = v;
          }
        }),
      ),
    ],
    3 => [
      TextButton(
        onPressed: () => setState(() {
          percentage = !percentage;
          sharePercent = null;
          numerator = null;
          denominator = null;
        }),
        child: Text(
          percentage ? 'Usa una frazione esatta' : 'Usa una percentuale',
        ),
      ),
      if (percentage)
        input(
          'Quota in percentuale',
          number: true,
          required: true,
          value: sharePercent ?? Share.of(title).percentage,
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
      if (title['start_unspecified'] != true)
        dateTile(
          'Primo giorno di possesso',
          title['valid_from'] as String?,
          (v) => title['valid_from'] = v,
        ),
      CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Non ricordo la data di inizio'),
        value: title['start_unspecified'] == true,
        onChanged: (v) => setState(() {
          if (v == true) {
            title['start_unspecified'] = true;
            title['valid_from'] = '1900-01-01';
            title.remove('known_from');
            title.remove('transfer_in');
          } else {
            title.remove('start_unspecified');
            title.remove('valid_from');
            title.remove('known_from');
          }
        }),
      ),
      if (title['start_unspecified'] == true && title['right_type'] != 'bare')
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('Avevi già questo diritto il 01/01/$referenceYear?'),
          value:
              ((title['known_from'] as String?) ?? '9999-12-31').compareTo(
                '$referenceYear-01-01',
              ) <=
              0,
          onChanged: (v) => setState(() {
            if (v == true) {
              title['known_from'] = '$referenceYear-01-01';
            } else {
              title.remove('known_from');
            }
          }),
        ),
      if (widget.eventQuestion &&
          title['valid_from'] != null &&
          title['start_unspecified'] != true)
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text(
            'Quel giorno hai acquisito il diritto da un’altra persona?',
          ),
          value: title['transfer_in'] == true,
          secondary: info(
            'A parità di giorni il mese del trasferimento spetta a chi acquisisce il diritto.',
          ),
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
        if (widget.eventQuestion)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              'Il diritto è passato a un’altra persona dal giorno seguente?',
            ),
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
                DropdownMenuItem(value: e.key, child: Text(usageChoice(e.key))),
            ],
            onChanged: (v) => setState(() {
              title['usage'] = v;
              title['confirmed'] = 0;
              title['usage_declared'] = v != null && v != 'other';
              title.remove('occupants');
              title['facts'] = <String>[];
              for (final field in [
                'agreed_contract',
                'tenant_main_confirmed',
                'contract_registered',
                'agreed_documented',
                'reception_provider',
                'public_housing',
                'commercial_works_zone',
                'retired_care',
                'force_majeure',
                'former_main_home',
                'natural_disaster',
              ]) {
                title.remove(field);
              }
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
          if (kind == 'terreno' && farmlandTerritory != 'entire') ...[
            if (farmlandTerritory == 'partial' &&
                title['farmland_exemption'] != true &&
                !facts.contains('agricultural_exemption'))
              declaration(
                'inside_farmland_zone',
                'La particella ricade nella zona esente?',
                help: 'Verifica la delimitazione ufficiale del Comune.',
              ),
            if (title['inside_farmland_zone'] != true)
              declaration(
                'farmland_exemption',
                farmlandTerritory != null
                    ? 'Ricorre un’altra esenzione agricola?'
                    : 'Il terreno rientra in un’esenzione IMU?',
                help:
                    'Per esempio terreno posseduto e condotto da CD o IAP iscritto, o in area montana delimitata.',
                historicalFact: 'agricultural_exemption',
              ),
          ],
          if (kind == 'fabbricato' &&
              title['usage'] == 'agreed_rent' &&
              (asks('agreed_art2') ||
                  asks('tenant_main') ||
                  asks('student_contract'))) ...[
            DropdownButtonFormField<String>(
              initialValue: title['agreed_contract'] as String?,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Tipo di contratto a canone concordato',
              ),
              items: const [
                DropdownMenuItem(
                  value: 'art2',
                  child: Text('Ordinario · art. 2, comma 3'),
                ),
                DropdownMenuItem(
                  value: 'transitory',
                  child: Text('Transitorio · art. 5, comma 1'),
                ),
                DropdownMenuItem(
                  value: 'student',
                  child: Text('Per studenti · art. 5, commi 2 e 3'),
                ),
              ],
              onChanged: (v) => setState(() => title['agreed_contract'] = v),
            ),
            if (title['agreed_contract'] == 'art2' && asks('tenant_main'))
              declaration(
                'tenant_main_confirmed',
                'Il conduttore vi risiede e dimora abitualmente?',
                historicalFact: 'tenant_main',
              ),
          ],
          if (kind == 'fabbricato' && title['usage'] == 'agreed_rent') ...[
            declaration('contract_registered', 'Il contratto è registrato?'),
            declaration(
              'agreed_documented',
              'La documentazione per il canone concordato è in regola?',
              help:
                  'Verifica la stipula assistita, l’attestazione utilizzabile o la disciplina applicabile al contratto precedente.',
            ),
          ],
          if (kind == 'fabbricato' &&
              title['usage'] == 'available' &&
              asks('retired_care'))
            declaration(
              'retired_care',
              'È l’unica abitazione non locata di un ricoverato permanente?',
              help:
                  'Verifica la residenza anagrafica nell’istituto e i requisiti comunali.',
            ),
          if (kind == 'fabbricato' &&
              ['agreed_rent', 'free_rent', 'loan'].contains(title['usage']) &&
              asks('reception_provider'))
            declaration(
              'reception_provider',
              'L’immobile è concesso a un affidatario di servizi di accoglienza?',
            ),
          if (asks('public_housing'))
            declaration(
              'public_housing',
              'È un alloggio pubblico assegnato da un ente di edilizia residenziale?',
            ),
          if (asks('commercial_works_zone'))
            declaration(
              'commercial_works_zone',
              'L’attività è in una zona chiusa al traffico per lavori pubblici prolungati?',
            ),
          ExpansionTile(
            title: const Text('Condizioni fiscali particolari'),
            subtitle: Text(switch (kind) {
              'terreno' =>
                'Ad esempio un’esenzione per la zona o per chi coltiva il terreno.',
              'area' => 'Ad esempio un’agevolazione prevista dal Comune.',
              _ =>
                'Ad esempio inagibilità documentata, vincolo storico o agevolazioni comunali.',
            }),
            initiallyExpanded:
                facts.isNotEmpty || widget.fiscalCondition != null,
            children: [
              for (final key in [
                if (kind == 'fabbricato' &&
                    title['usage'] != 'appurtenance') ...[
                  'historic',
                  if (title['usage'] == 'available') ...[
                    'uninhabitable',
                    'occupied_unlawfully',
                    'pension_abroad',
                  ],
                  if (title['usage'] == 'loan') 'qualified_loan',
                ],
                'local_special',
              ])
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(fiscalFacts[key]!),
                  secondary: switch (key) {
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
              if (kind == 'fabbricato' &&
                  title['usage'] == 'available' &&
                  facts.contains('uninhabitable')) ...[
                if (asks('former_main_home'))
                  declaration(
                    'former_main_home',
                    'Prima era la tua abitazione principale o una sua pertinenza?',
                    help:
                        'Considera solo abitazioni di categoria diversa da A/1, A/8 e A/9.',
                  ),
                if (asks('natural_disaster'))
                  declaration(
                    'natural_disaster',
                    'L’inagibilità è dovuta a una calamità naturale?',
                  ),
                if (asks('force_majeure'))
                  declaration(
                    'force_majeure',
                    'L’evento è dovuto a forza maggiore?',
                    help:
                        'Per esempio un incendio o un’esplosione non imputabile al possessore.',
                  ),
              ],
            ],
          ),
          if (kind == 'fabbricato' &&
              title['usage'] != 'available' &&
              title['usage_declared'] != true &&
              title['confirmed'] != 1)
            Text(
              'Seleziona di nuovo l’uso solo se la descrizione corrisponde alla situazione effettiva.',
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
      Text('${asset['label']} · ${asset['comune_name'] ?? asset['comune']}'),
      FutureBuilder(
        future: people,
        builder: (context, snapshot) {
          final persons = <String, Json>{
            for (final p in snapshot.data ?? <Json>[]) p['id'] as String: p,
          };
          return Column(
            children: [
              for (final (index, row) in entries.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(personName(persons[row['persona']])),
                  subtitle: Text(
                    '${rights[row['right_type']]} · ${Share.of(row).label} · ${startLabel(row)}',
                  ),
                  onTap: () => editTitle(index),
                  trailing:
                      entries.length > 1 &&
                          (widget.previous == null || index > 0)
                      ? IconButton(
                          tooltip: 'Rimuovi dalla bozza',
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: () => removeTitle(index),
                        )
                      : null,
                ),
            ],
          );
        },
      ),
      FutureBuilder(
        future: existing,
        builder: (context, snapshot) {
          if (!snapshot.hasData) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: complementActions(snapshot.data!),
          );
        },
      ),
      TextButton.icon(
        onPressed: () => addTitle(),
        icon: const Icon(Icons.person_add_outlined),
        label: const Text('Aggiungi un altro titolare'),
      ),
    ],
  };

  List<Widget> complementActions(List<Json> recorded) {
    final available = entries;
    final seen = <String>{};
    return [
      for (final row in available)
        if (complementOf(row['right_type'] as String?) != null &&
            seen.add(
              '${row['complement_group'] ?? row.hashCode}:${row['right_type']}',
            ))
          ...complementFor(row, available, recorded),
    ];
  }

  List<Widget> complementFor(Json row, List<Json> draft, List<Json> recorded) {
    final right = complementOf(row['right_type'] as String?)!;
    final group = row['complement_group'] as String?;
    final compatible = recorded
        .where(
          (t) =>
              t['id'] != widget.previous?['id'] &&
              t['right_type'] == right &&
              overlaps(t, row),
        )
        .toList();
    String? linkOf(Json t) =>
        reuse[t['id']] ?? t['complement_group'] as String?;
    final pool = [
      ...draft,
      ...recorded.where((t) => t['id'] != widget.previous?['id']),
    ];
    final own = group == null
        ? [row]
        : pool
              .where(
                (t) =>
                    t['right_type'] == row['right_type'] && linkOf(t) == group,
              )
              .toList();
    final linked = group == null
        ? <Json>[]
        : pool
              .where((t) => t['right_type'] == right && linkOf(t) == group)
              .toList();
    final dates =
        {...own, ...linked}
            .expand((t) => [t['valid_from'], t['valid_to']])
            .whereType<String>()
            .toSet()
            .toList()
          ..sort();
    Share total(List<Json> rows, String day) => rows
        .where((t) => activeOn(t, day))
        .fold(Share.zero, (sum, t) => sum + Share.of(t));
    (Share, String, String?)? gap;
    for (final (index, day) in dates.indexed) {
      final difference = total(own, day) - total(linked, day);
      if (difference.compareTo(Share.zero) > 0) {
        gap = (
          difference,
          day,
          index + 1 < dates.length ? dates[index + 1] : null,
        );
        break;
      }
    }
    final possible = compatible
        .where((t) => group == null || linkOf(t) == null || linkOf(t) == group)
        .toList();
    return [
      if (gap != null) ...[
        Text(
          '${rights[right]} da censire dal ${displayDate(gap.$2)} · ${gap.$1.label}',
        ),
        TextButton.icon(
          onPressed: () => addTitle(anchor: row, missing: gap),
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: Text(
            right == 'bare'
                ? 'Aggiungi nudo proprietario'
                : 'Aggiungi usufruttuario',
          ),
        ),
      ],
      for (final other in possible)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '${other['first']} ${other['last']} · ${rights[right]} ${Share.of(other).label}',
          ),
          subtitle: Text(
            '${startLabel(other)} · ${displayDate(other['valid_to'] as String?, empty: 'in corso')}',
          ),
          trailing: linkOf(other) != null && linkOf(other) == group
              ? const Icon(Icons.link)
              : TextButton(
                  onPressed: () => setState(() {
                    final id = row['complement_group'] ??=
                        linkOf(other) ?? newId();
                    reuse[other['id'] as String] = id as String;
                  }),
                  child: const Text('Collega'),
                ),
        ),
    ];
  }

  void addTitle({Json? anchor, (Share, String, String?)? missing}) {
    final current = entries;
    String? link;
    if (anchor != null)
      link = (anchor['complement_group'] ??= newId()) as String;
    setState(() {
      queued
        ..clear()
        ..addAll(current);
      editIndex = null;
      final share = missing?.$1 ?? Share.one;
      title = {
        'right_type':
            complementOf(anchor?['right_type'] as String?) ?? 'ownership',
        'numerator': share.n.toInt(),
        'denominator': share.d.toInt(),
        'confirmed': 0,
        'changed': 0,
        if (link != null) 'complement_group': link,
        if (missing != null) ...{
          'valid_from': missing.$2,
          'valid_to': missing.$3,
        },
        if (anchor?['start_unspecified'] == true && missing?.$2 == '1900-01-01')
          'start_unspecified': true,
      };
      resetShare();
      step = 2;
    });
  }

  void editTitle(int index) {
    final current = entries;
    setState(() {
      queued
        ..clear()
        ..addAll(current);
      editIndex = index;
      title = {...queued[index]};
      resetShare();
      step = 2;
    });
  }

  void removeTitle(int index) => setState(() {
    final remaining = entries..removeAt(index);
    title = remaining.removeLast();
    queued
      ..clear()
      ..addAll(remaining);
    editIndex = null;
    resetShare();
  });

  void resetShare() {
    numerator = denominator = sharePercent = null;
    percentage = Share.of(title).percentage != null;
  }

  void back() => setState(() {
    step -= step == 5 && title['right_type'] == 'bare' ? 2 : 1;
  });

  Widget dateTile(String label, String? value, ValueChanged<String> set) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.event_outlined),
        title: Text(label),
        subtitle: Text(
          displayDate(
            value,
            empty: label.startsWith('Ultimo') ? 'In corso' : 'Scegli la data',
          ),
        ),
        onTap: () async {
          final selected = await askDate(context, label, value);
          if (selected != null && mounted) setState(() => set(selected));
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

  Future<void> selectPerson() async {
    final selected = await choosePerson(context, widget.archive);
    if (selected == null || !mounted) return;
    setState(() {
      title['persona'] = selected['id'];
      title['person_label'] = personName(selected);
      people = widget.archive.people();
    });
  }

  Future<void> saveDraft() async {
    if (amount != null) asset['income_cents'] = decimal(amount!);
    if (percentageUnits(sharePercent ?? '') case final int units) {
      final ratio = Share(BigInt.from(units), BigInt.from(100000000));
      title['numerator'] = ratio.n.toInt();
      title['denominator'] = ratio.d.toInt();
    }
    if (numerator != null)
      title['numerator'] = int.tryParse(numerator!) ?? title['numerator'];
    if (denominator != null)
      title['denominator'] = int.tryParse(denominator!) ?? title['denominator'];
    try {
      await widget.archive.saveDraft({
        'asset': asset,
        'title': title,
        'titles': queued,
        'edit_index': editIndex,
        'reuse': reuse,
        'step': step,
      }, key: widget.draftKey);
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
        validateCadastralExtras(asset);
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
            ? percentageUnits(
                    sharePercent ?? Share.of(title).percentage ?? '',
                  ) ??
                  0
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
      if (step == 4 && mainLuxury && ((title['occupants'] as int? ?? 0) < 1)) {
        throw StateError(
          'Indica quanti soggetti passivi usano la casa come abitazione principale.',
        );
      }
      if (step < 5) {
        setState(
          () => step += step == 3 && title['right_type'] == 'bare' ? 2 : 1,
        );
        return;
      }
      if (widget.asset == null &&
          widget.draft?['asset']?['valid_from'] == null &&
          !advanced &&
          entries.any((row) => row['start_unspecified'] == true)) {
        asset['valid_from'] = '1900-01-01';
      }
      setState(() => busy = true);
      await widget.archive.saveHoldings(
        asset,
        entries,
        replace: widget.previous?['id'] as String?,
        reuse: {
          for (final item in reuse.entries)
            if (entries.any((row) => row['complement_group'] == item.value))
              item.key: item.value,
        },
      );
      if (widget.asset == null)
        await widget.archive.clearDraft(key: widget.draftKey);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted && busy) setState(() => busy = false);
    }
  }
}
