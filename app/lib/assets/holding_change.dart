import 'dart:convert';

import 'package:flutter/material.dart';

import '../imu/civil_input.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../people/picker.dart';
import '../storage/db.dart';
import 'cadastral_fields.dart';
import 'holdings.dart';
import 'shares.dart';
import 'variations.dart';

const _events = {
  'sale': 'Compravendita',
  'donation': 'Donazione',
  'inheritance': 'Successione con quote definite',
  'home': 'Cambio di abitazione principale',
  'rent': 'Nuova locazione, nuovo conduttore o comodato',
  'rent_existing': 'Variazione del contratto con lo stesso conduttore',
  'cadastral': 'Variazione catastale',
  'right': 'Variazione dei diritti reali',
  'benefit': 'Agevolazioni, esenzioni e altre condizioni',
  'advanced': 'Altre variazioni',
};
const _uses = ['available', 'free_rent', 'agreed_rent', 'loan', 'other'];

Widget _select(
  String label,
  Map<String, String> choices,
  ValueChanged<String?> set, {
  String? value,
  Key? key,
}) => DropdownButtonFormField<String>(
  key: key,
  initialValue: choices.containsKey(value) ? value : null,
  isExpanded: true,
  decoration: InputDecoration(labelText: label),
  items: [
    for (final e in choices.entries)
      DropdownMenuItem(value: e.key, child: Text(e.value)),
  ],
  onChanged: set,
);

Future<T?> _edit<T>(
  BuildContext context,
  String title,
  Widget Function(StateSetter) fields,
  T Function() finish,
) => showDialog<T>(
  context: context,
  builder: (context) => StatefulBuilder(
    builder: (context, update) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 540,
        child: SingleChildScrollView(child: fields(update)),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annulla'),
        ),
        FilledButton(
          onPressed: () {
            try {
              Navigator.pop(context, finish());
            } catch (error) {
              showProblem(context, error);
            }
          },
          child: const Text('Continua'),
        ),
      ],
    ),
  ),
);

class HoldingChange extends StatefulWidget {
  const HoldingChange(
    this.archive, {
    super.key,
    this.asset,
    this.initialEvent,
    this.initialDate,
  });
  final Archive archive;
  final Json? asset;
  final String? initialEvent;
  final String? initialDate;
  @override
  State<HoldingChange> createState() => _HoldingChangeState();
}

class _HoldingChangeState extends State<HoldingChange> {
  late final properties = widget.archive.properties();
  late final subjects = widget.archive.people();
  late final selected = <String>{
    if (widget.asset != null) widget.asset!['id'] as String,
  };
  late String event = widget.initialEvent ?? 'sale';
  late String? day = widget.initialDate;
  String? fiscalDay, home;
  bool busy = false, changed = false;
  final transfers = <ShareTransfer>[];
  final titles = <TitleVariation>[];
  final states = <CadastralVariation>[];
  final moves = <String, ({String residence, String dwelling})>{};
  final annexes = <String>{};
  final included = <String>{};
  int? occupants;

  bool get transfer => ['sale', 'donation', 'inheritance'].contains(event);
  String get effective => fiscalDay ?? day!;
  void clear() {
    transfers.clear();
    titles.clear();
    states.clear();
  }

  Widget dateField(String label, String? value, ValueChanged<String> set) =>
      ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        subtitle: Text(displayDate(value, empty: 'Scegli una data')),
        trailing: const Icon(Icons.calendar_today_outlined),
        onTap: busy
            ? null
            : () async {
                final result = await askDate(context, label, value);
                if (result != null && mounted) setState(() => set(result));
              },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Registra una variazione')),
    body: FutureBuilder(
      future: properties,
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Center(
            child: Text('Archivio immobili non disponibile.'),
          );
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final assets = snapshot.data!;
        return PageBody(
          title: 'Che cosa è cambiato?',
          action: FilledButton(
            onPressed: busy || day == null ? null : () => review(assets),
            child: const Text('Controlla riepilogo'),
          ),
          child: Panel(
            children: [
              _select(
                'Tipo di variazione',
                _events,
                (value) => setState(() {
                  event = value!;
                  fiscalDay = null;
                  clear();
                }),
                value: event,
              ),
              dateField('Data dell’evento', day, (value) {
                day = value;
                clear();
              }),
              if (!transfer && event != 'home')
                dateField(
                  'Decorrenza fiscale documentata, se diversa',
                  fiscalDay,
                  (value) {
                    fiscalDay = value;
                    clear();
                  },
                ),
              if (day != null && event == 'home') ...homeFields(assets),
              if (day != null && event != 'home') ...[
                const Text('Immobili coinvolti'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final asset in assets)
                      FilterChip(
                        label: Text(asset['label'] as String),
                        selected: selected.contains(asset['id']),
                        onSelected: busy
                            ? null
                            : (value) => setState(() {
                                final id = asset['id'] as String;
                                if (value) {
                                  selected.add(id);
                                } else {
                                  selected.remove(id);
                                  transfers.removeWhere(
                                    (line) => line.asset['id'] == id,
                                  );
                                  titles.removeWhere(
                                    (line) => line.asset['id'] == id,
                                  );
                                  states.removeWhere(
                                    (line) => line.before['bene'] == id,
                                  );
                                }
                              }),
                      ),
                  ],
                ),
                for (final asset in assets.where(
                  (p) => selected.contains(p['id']),
                )) ...[
                  ListTile(
                    title: Text(asset['label'] as String),
                    subtitle: Text(
                      [
                        for (final e in titles.where(
                          (e) => e.asset['id'] == asset['id'],
                        ))
                          personName(e.before),
                        if (states.any((e) => e.before['bene'] == asset['id']))
                          'Visura aggiornata',
                      ].join(' · '),
                    ),
                    trailing: Wrap(
                      spacing: 8,
                      children: [
                        if (event != 'cadastral')
                          OutlinedButton(
                            onPressed: busy ? null : () => prepareTitle(asset),
                            child: Text(
                              transfer
                                  ? 'Aggiungi passaggio di quota'
                                  : 'Modifica posizione del titolare',
                            ),
                          ),
                        if (event == 'cadastral' || event == 'advanced')
                          OutlinedButton(
                            onPressed: busy
                                ? null
                                : () => prepareValuation(asset),
                            child: const Text('Modifica visura'),
                          ),
                        if (event == 'right')
                          OutlinedButton(
                            onPressed: busy ? null : () => endUsufruct(asset),
                            child: const Text('Estinzione dell’usufrutto'),
                          ),
                      ],
                    ),
                  ),
                  for (final line in transfers.where(
                    (line) => line.asset['id'] == asset['id'],
                  ))
                    ListTile(
                      title: Text('Quota trasferita · ${line.share.label}'),
                      trailing: IconButton(
                        tooltip: 'Rimuovi passaggio',
                        icon: const Icon(Icons.close),
                        onPressed: busy
                            ? null
                            : () => setState(() => transfers.remove(line)),
                      ),
                    ),
                ],
                if (transfer)
                  CheckboxListTile(
                    value: changed,
                    title: const Text('Variazione da indicare nel modello F24'),
                    onChanged: busy
                        ? null
                        : (value) => setState(() => changed = value == true),
                  ),
              ],
            ],
          ),
        );
      },
    ),
  );

  Iterable<Widget> homeFields(List<Json> assets) sync* {
    final buildings = assets.where((asset) => asset['kind'] == 'fabbricato');
    yield _select(
      'Nuova abitazione',
      {for (final p in buildings) p['id'] as String: p['label'] as String},
      (value) => setState(() {
        home = value;
        annexes.remove(value);
      }),
      value: home,
    );
    yield FutureBuilder(
      future: subjects,
      builder: (_, snapshot) => Column(
        children: [
          for (final person in snapshot.data ?? <Json>[])
            ListTile(
              title: Text(personName(person)),
              subtitle: moves[person['id']] == null
                  ? const Text('Imposta residenza e dimora')
                  : Text(
                      'Residenza ${displayDate(moves[person['id']]!.residence)} · dimora ${displayDate(moves[person['id']]!.dwelling)}',
                    ),
              onTap: busy ? null : () => move(person['id'] as String),
              trailing: moves.containsKey(person['id'])
                  ? IconButton(
                      tooltip: 'Rimuovi soggetto',
                      icon: const Icon(Icons.close),
                      onPressed: busy
                          ? null
                          : () => setState(() => moves.remove(person['id'])),
                    )
                  : null,
            ),
        ],
      ),
    );
    if (home == null) return;
    yield const Text('Pertinenze da collegare');
    yield Wrap(
      spacing: 8,
      children: [
        for (final p in buildings.where((p) => p['id'] != home))
          FilterChip(
            label: Text(p['label'] as String),
            selected: annexes.contains(p['id']),
            onSelected: busy
                ? null
                : (value) => setState(() {
                    final id = p['id'] as String;
                    if (value) {
                      annexes.add(id);
                    } else {
                      annexes.remove(id);
                    }
                  }),
          ),
      ],
    );
    yield const Text('Pertinenze già accatastate insieme all’abitazione');
    yield Wrap(
      spacing: 8,
      children: [
        for (final category in ['C/2', 'C/6', 'C/7'])
          FilterChip(
            label: Text(category),
            selected: included.contains(category),
            onSelected: busy
                ? null
                : (value) => setState(() {
                    if (value) {
                      included.add(category);
                    } else {
                      included.remove(category);
                    }
                  }),
          ),
      ],
    );
    if (buildings.any(
      (p) => p['id'] == home && ['A/1', 'A/8', 'A/9'].contains(p['category']),
    )) {
      yield input(
        'Soggetti passivi che vi risiedono e dimorano',
        number: true,
        value: occupants?.toString(),
        set: (value) => occupants = int.tryParse(value),
      );
    }
  }

  Future<void> move(String id) async {
    final residence = await askDate(
      context,
      'Decorrenza della residenza anagrafica',
      moves[id]?.residence ?? day,
    );
    if (!mounted || residence == null) return;
    final dwelling = await askDate(
      context,
      'Decorrenza della dimora abituale',
      moves[id]?.dwelling ?? residence,
    );
    if (mounted && dwelling != null)
      setState(() => moves[id] = (residence: residence, dwelling: dwelling));
  }

  Future<List<Json>> currentTitles(Json asset) async =>
      (await widget.archive.titles(
        asset['id'] as String,
      )).where((row) => activeOn(row, effective)).toList();

  Future<void> prepareTitle(Json asset) async {
    final available = await currentTitles(asset);
    final people = transfer ? await subjects : <Json>[];
    if (!mounted) return;
    String? seller, buyer;
    var fraction = '';
    if (transfer) {
      final line = await _edit<ShareTransfer>(
        context,
        'Passaggio di quota',
        (_) => Column(
          children: [
            _select('Cedente', {
              '': 'Soggetto esterno',
              for (final row in available)
                row['id'] as String:
                    '${personName(row)} · ${rights[row['right_type']]} · ${Share.of(row).label}',
            }, (value) => seller = value),
            _select('Acquirente o erede', {
              '': 'Soggetto esterno',
              for (final person in people)
                person['id'] as String: personName(person),
            }, (value) => buyer = value),
            input(
              'Quota dell’intero immobile',
              help: 'Per esempio 1/2 oppure 50%.',
              set: (value) => fraction = value.trim(),
            ),
          ],
        ),
        () {
          final ratio = RegExp(r'^([0-9]+)/([0-9]+)$').firstMatch(fraction);
          final n = ratio != null
              ? BigInt.parse(ratio[1]!)
              : BigInt.from(percentageUnits(fraction) ?? 0);
          final d = ratio != null
              ? BigInt.parse(ratio[2]!)
              : BigInt.from(100000000);
          if (seller == null ||
              buyer == null ||
              n <= BigInt.zero ||
              d < n ||
              (seller == '' && buyer == '')) {
            throw StateError(
              'Scegli cedente, destinatario e una quota valida.',
            );
          }
          return (
            asset: asset,
            seller: available.where((row) => row['id'] == seller).firstOrNull,
            buyer: buyer == '' ? null : buyer,
            share: Share(n, d),
          );
        },
      );
      if (line != null && mounted) setState(() => transfers.add(line));
      return;
    }
    final row = available.length == 1
        ? available.single
        : await showDialog<Json>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('Quale periodo cambia?'),
              children: [
                for (final row in available)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, row),
                    child: Text(
                      '${personName(row)} · ${rights[row['right_type']]} · ${Share.of(row).label}',
                    ),
                  ),
                if (available.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('Nessun titolo attivo alla decorrenza.'),
                  ),
              ],
            ),
          );
    if (!mounted || row == null) return;
    final prior =
        titles
            .where((item) => item.before?['id'] == row['id'])
            .firstOrNull
            ?.after ??
        row;
    if (event == 'rent_existing' && !rentalUses.contains(prior['usage'])) {
      await showProblem(
        context,
        StateError('Nel periodo scelto serve un contratto già in essere.'),
      );
      return;
    }
    final next = await editTitle(context, event, asset, prior);
    if (next != null && mounted)
      setState(() {
        titles.removeWhere((item) => item.before?['id'] == row['id']);
        titles.add(reviseTitle(asset, row, next, effective));
      });
  }

  Future<void> endUsufruct(Json asset) async {
    try {
      final positions = await currentTitles(asset);
      if (!mounted) return;
      final groups = {
        for (final row in positions)
          if (row['right_type'] == 'usufruct' &&
              row['complement_group'] is String)
            row['complement_group'] as String: personName(row),
      };
      if (groups.isEmpty)
        throw StateError('Serve un usufrutto collegato alla nuda proprietà.');
      String? group = groups.length == 1 ? groups.keys.single : null;
      final selected = await _edit<String>(
        context,
        'Consolidamento della piena proprietà',
        (_) => _select(
          'Usufrutto estinto alla decorrenza indicata',
          groups,
          (value) => group = value,
          value: group,
        ),
        () => group ?? (throw StateError('Scegli il diritto estinto.')),
      );
      if (selected == null || !mounted) return;
      final plan = await widget.archive.planUsufructEnd(
        asset,
        selected,
        effective,
      );
      final replaced = plan.map((item) => item.before?['id']).toSet();
      if (mounted)
        setState(() {
          titles.removeWhere((item) => replaced.contains(item.before?['id']));
          titles.addAll(plan);
        });
    } catch (error) {
      if (mounted) await showProblem(context, error);
    }
  }

  Future<void> prepareValuation(Json asset) async {
    final history = await widget.archive.cadastralHistory(
      asset['id'] as String,
    );
    if (!mounted) return;
    final existing = states
        .where((line) => line.before['bene'] == asset['id'])
        .firstOrNull;
    final kind = asset['kind'] as String;
    var mode = existing?.event ?? 'correction';
    String? firstUse;
    String date() => switch (mode) {
      'annual' => '${int.parse(day!.substring(0, 4)) + 1}-01-01',
      'works' when firstUse != null && firstUse!.compareTo(day!) < 0 =>
        firstUse!,
      'works' => day!,
      _ => effective,
    };
    Json? previous() =>
        history.where((row) => activeOn(row, date())).firstOrNull;
    Json data() {
      final row = previous();
      return {
        ...?row,
        if (row != null) ...jsonDecode(row['extra'] as String) as Json,
        ...?existing?.after,
      };
    }

    var next = data();
    final pending = await _edit<CadastralVariation>(
      context,
      'Visura · ${asset['label']}',
      (update) => Column(
        children: [
          _select(
            'Motivo della visura',
            {
              'correction': 'Cambio di categoria, destinazione o valore',
              if (kind == 'fabbricato') ...{
                'annual': 'Revisione ordinaria della rendita',
                'works': 'Ultimazione dei lavori',
              },
              'unknown': 'Decorrenza fiscale da verificare',
              'edit': 'Correzione dei dati della visura',
            },
            (value) => update(() {
              mode = value!;
              next = data();
            }),
            value: mode,
          ),
          if (mode == 'works')
            ListTile(
              title: const Text('Data del primo utilizzo, se precedente'),
              subtitle: Text(displayDate(firstUse)),
              onTap: () async {
                final chosen = await askDate(
                  context,
                  'Data del primo utilizzo',
                  firstUse,
                );
                if (chosen != null && mounted)
                  update(() {
                    firstUse = chosen;
                    next = data();
                  });
              },
            ),
          if (previous() == null)
            const Text('Nessuna visura valida alla decorrenza.')
          else
            KeyedSubtree(
              key: ValueKey(previous()!['id']),
              child: Column(
                children: [
                  if (kind == 'fabbricato')
                    input(
                      'Categoria catastale',
                      value: next['category'] as String?,
                      set: (value) =>
                          next['category'] = value.trim().toUpperCase(),
                    ),
                  input(
                    valuationLabel(kind),
                    number: true,
                    value: amountText(next['income_cents'] as int),
                    set: (value) => next['value_text'] = value,
                  ),
                  ...cadastralFields(kind, next),
                ],
              ),
            ),
        ],
      ),
      () {
        final before = previous();
        if (before == null)
          throw StateError(
            'La decorrenza deve ricadere nel periodo di una visura.',
          );
        final cents = next['value_text'] is String
            ? decimal(next['value_text'] as String)
            : next['income_cents'] as int;
        if (cents == null ||
            cents < 0 ||
            kind == 'fabbricato' &&
                !RegExp(
                  r'^[A-F]/\d{1,2}$',
                ).hasMatch(next['category'] as String)) {
          throw StateError('Controlla categoria e valore fiscale.');
        }
        validateCadastralExtras(next);
        next['income_cents'] = cents;
        return (
          before: before,
          after: next,
          event: mode,
          effective: mode == 'edit' ? before['valid_from'] as String : date(),
        );
      },
    );
    if (pending != null && mounted)
      setState(() {
        states.removeWhere((item) => item.before['bene'] == asset['id']);
        states.add(pending);
      });
  }

  Future<List<TitleVariation>> planMove(List<Json> assets) async {
    final building = assets.where((p) => p['id'] == home).firstOrNull;
    if (building == null || moves.isEmpty)
      throw StateError('Scegli nuova abitazione e soggetti interessati.');
    final former = <Json>[];
    for (final entry in moves.entries) {
      final dates = entry.value;
      final date = dates.residence.compareTo(dates.dwelling) <= 0
          ? dates.residence
          : dates.dwelling;
      final active = (await widget.archive.titlesForPerson(
        entry.key,
      )).where((row) => activeOn(row, date));
      final homes = active
          .where((row) => row['usage'] == 'main_home' && row['bene'] != home)
          .map((row) => row['bene'])
          .toSet();
      former.addAll(
        active.where(
          (row) =>
              !annexes.contains(row['bene']) &&
              (homes.contains(row['bene']) && row['usage'] == 'main_home' ||
                  homes.contains(row['main_home']) &&
                      row['usage'] == 'appurtenance'),
        ),
      );
    }
    final destinations = <String, String>{};
    if (former.isNotEmpty && mounted) {
      final ready = await _edit<bool>(
        context,
        'Destinazione della casa precedente e delle pertinenze',
        (_) => Column(
          children: [
            for (final row in former)
              _select(
                '${assets.firstWhere((p) => p['id'] == row['bene'])['label']} · ${personName(row)}',
                {for (final use in _uses) use: usages[use]!},
                (value) => destinations[row['id'] as String] = value!,
              ),
          ],
        ),
        () {
          if (destinations.length != former.length)
            throw StateError('Indica la destinazione di ciascuna posizione.');
          return true;
        },
      );
      if (ready != true) return [];
    }
    return widget.archive.planMainHome(
      home: building,
      appurtenances: assets.where((p) => annexes.contains(p['id'])).toList(),
      dates: moves,
      previousUses: destinations,
      occupants: occupants,
      included: included.toList(),
    );
  }

  Future<void> review(List<Json> assets) async {
    setState(() => busy = true);
    try {
      var plan = event == 'home'
          ? await planMove(assets)
          : transfer
          ? planTransfers(
              transfers,
              {
                for (final id
                    in transfers.map((e) => e.asset['id'] as String).toSet())
                  id: await widget.archive.titles(id),
              },
              effective,
              changed: changed,
            )
          : titles;
      if (!mounted || event == 'home' && plan.isEmpty) return;
      if (plan.isEmpty && states.isEmpty)
        throw StateError('Aggiungi almeno una variazione.');
      final people = {for (final p in await subjects) p['id']: p};
      if (!mounted) return;
      if (transfer) {
        final incoming = plan
            .where(
              (item) =>
                  item.before == null &&
                  item.asset['kind'] == 'fabbricato' &&
                  item.after?['right_type'] != 'bare',
            )
            .toList();
        if (incoming.isNotEmpty) {
          final uses = <(Object?, Object?), String>{};
          final chosen = await _edit<bool>(
            context,
            'Prima destinazione delle quote acquisite',
            (_) => Column(
              children: [
                for (final item in incoming)
                  _select(
                    '${item.asset['label']} · ${personName(people[item.after!['persona']])}',
                    {for (final use in _uses) use: usages[use]!},
                    (value) =>
                        uses[(item.asset['id'], item.after!['persona'])] =
                            value!,
                  ),
              ],
            ),
            () {
              if (uses.length != incoming.length)
                throw StateError('Indica l’uso iniziale di ciascuna quota.');
              return true;
            },
          );
          if (chosen != true || !mounted) return;
          plan = [
            for (final item in plan)
              if (incoming.contains(item))
                (
                  asset: item.asset,
                  before: item.before,
                  after: <String, dynamic>{
                    ...item.after!,
                    'usage': uses[(item.asset['id'], item.after!['persona'])],
                  },
                  effective: item.effective,
                  transferOut: item.transferOut,
                )
              else
                item,
          ];
        }
      }
      String titleText(Json? row) => row == null
          ? '—'
          : [
              personName(people[row['persona']] ?? row),
              rights[row['right_type']],
              Share.of(row).label,
              usages[row['usage']],
              for (final fact in row['facts'] as List? ?? []) fiscalFacts[fact],
            ].nonNulls.join(' · ');
      String stateText(Json row) =>
          '${row['category']} ${euro(row['income_cents'] as int)} · ${[row['sheet'], row['parcel'], row['unit']].nonNulls.join('/')}';
      final save = await _edit<bool>(
        context,
        'Riepilogo · ${_events[event]}',
        (_) => Column(
          children: [
            Text('Evento del ${displayDate(day)}'),
            for (final item in plan)
              ListTile(
                title: Text(
                  '${item.asset['label']} · dal ${displayDate(item.effective)}',
                ),
                subtitle: Text(
                  'Prima  ${titleText(item.before)}\nDopo  ${titleText(item.after)}',
                ),
              ),
            for (final item in states)
              ListTile(
                title: Text(
                  '${assets.firstWhere((p) => p['id'] == item.before['bene'])['label']} · dal ${displayDate(item.effective)}',
                ),
                subtitle: Text(
                  'Prima  ${stateText(item.before)}\nDopo  ${stateText(item.after)}',
                ),
              ),
          ],
        ),
        () => true,
      );
      if (save == true) {
        await widget.archive.registerVariations(
          event: event,
          eventDate: day!,
          titles: plan,
          cadastral: states,
        );
        if (mounted) Navigator.pop(context, true);
      }
    } catch (error) {
      if (mounted) await showProblem(context, error);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}

Future<Json?> editTitle(
  BuildContext context,
  String event,
  Json asset,
  Json prior,
) {
  final newContract = event == 'rent';
  final contractChange = newContract || event == 'rent_existing';
  if (event == 'rent_existing' && !rentalUses.contains(prior['usage'])) {
    throw StateError('Nel periodo scelto serve un contratto già in essere.');
  }
  var next = newContract && prior['contract_facts_reentered'] != true
      ? withoutContractConfirmation(prior)
      : Json.of(prior);
  var facts = (next['facts'] as List? ?? []).cast<String>().toSet();
  void applyFacts(Json updated) {
    next = updated;
    facts = (next['facts'] as List? ?? []).cast<String>().toSet();
  }

  final advanced = event == 'advanced';
  final building = asset['kind'] == 'fabbricato';
  return _edit<Json>(
    context,
    '${asset['label']} · ${personName(prior)}',
    (update) {
      Widget answer(String key, String label) => _select(
        label,
        const {'unknown': 'Da verificare', 'true': 'Sì', 'false': 'No'},
        (value) => update(
          () => next[key] = value == 'unknown' ? null : value == 'true',
        ),
        value: next[key]?.toString() ?? 'unknown',
        key: ValueKey((key, next['usage'], next[key])),
      );
      Widget fact(String key) => CheckboxListTile(
        value: facts.contains(key),
        title: Text(fiscalFacts[key]!),
        onChanged: (value) => update(() {
          if (value == true) {
            facts.add(key);
          } else {
            facts.remove(key);
          }
        }),
      );
      return Column(
        children: [
          if (advanced || event == 'right')
            _select(
              'Diritto reale',
              rights,
              (value) => update(
                () => applyFacts(
                  titleWithRight({...next, 'facts': facts.toList()}, value),
                ),
              ),
              value: next['right_type'] as String?,
            ),
          if (building && (advanced || contractChange)) ...[
            _select(
              'Destinazione successiva',
              {
                for (final use in [
                  ..._uses,
                  if (advanced) 'rural',
                  if (['main_home', 'appurtenance'].contains(prior['usage']))
                    prior['usage'] as String,
                ])
                  use: usages[use]!,
              },
              (value) => update(
                () => applyFacts(
                  titleWithUsage({...next, 'facts': facts.toList()}, value),
                ),
              ),
              value: next['usage'] as String?,
            ),
            if (['agreed_rent', 'free_rent', 'loan'].contains(next['usage']))
              answer('contract_registered', 'Il contratto è registrato?'),
            if (next['usage'] == 'agreed_rent') ...[
              _select(
                'Tipo di contratto',
                const {
                  'art2': 'Ordinario · art. 2, comma 3',
                  'transitory': 'Transitorio · art. 5, comma 1',
                  'student': 'Per studenti · art. 5, commi 2 e 3',
                },
                (value) => update(() {
                  if (next['agreed_contract'] != value) {
                    next['agreed_contract'] = value;
                    next['agreed_documented'] = null;
                  }
                }),
                value: next['agreed_contract'] as String?,
                key: ValueKey(('contract', next['usage'])),
              ),
              answer(
                'agreed_documented',
                'Stipula assistita o attestazione valida?',
              ),
              if (next['agreed_contract'] == 'art2')
                answer(
                  'tenant_main_confirmed',
                  'Il conduttore vi risiede e dimora?',
                ),
            ],
            if (next['usage'] == 'loan') fact('qualified_loan'),
          ],
          if (advanced || event == 'benefit') ...[
            if (asset['kind'] == 'terreno') ...[
              answer(
                'inside_farmland_zone',
                'La particella è nella zona esente?',
              ),
              answer('farmland_exemption', 'È documentata un’altra esenzione?'),
            ],
            if (building) ...[
              for (final key in [
                'historic',
                if (next['usage'] == 'available') ...[
                  'uninhabitable',
                  'occupied_unlawfully',
                  'pension_abroad',
                ],
                if (next['usage'] == 'loan' && event == 'benefit')
                  'qualified_loan',
              ])
                fact(key),
              if (facts.contains('uninhabitable')) ...[
                answer(
                  'former_main_home',
                  'Era l’abitazione principale o una sua pertinenza?',
                ),
                answer('natural_disaster', 'L’evento è una calamità naturale?'),
                answer('force_majeure', 'L’evento è dovuto a forza maggiore?'),
              ],
              if (next['usage'] == 'available')
                answer(
                  'retired_care',
                  'È l’unica abitazione di un ricoverato permanente?',
                ),
            ],
            fact('local_special'),
            if (facts.contains('local_special'))
              input(
                'Condizione comunale documentata',
                value: next['local_case'] as String?,
                set: (value) => next['local_case'] = value.trim(),
              ),
          ],
          CheckboxListTile(
            value: next['changed'] == 1,
            title: const Text('Variazione da indicare nel modello F24'),
            onChanged: (value) =>
                update(() => next['changed'] = value == true ? 1 : 0),
          ),
        ],
      );
    },
    () {
      next['facts'] = facts.toList()..sort();
      if (newContract) next['contract_facts_reentered'] = true;
      if (next['usage'] == 'available' || next['contract_registered'] == true) {
        next['usage_declared'] = true;
      }
      return next;
    },
  );
}
