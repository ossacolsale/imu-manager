import 'package:flutter/material.dart';

import '../assets/holdings.dart';
import '../assets/shares.dart';
import '../imu/civil_input.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../reports/batch_f24.dart';
import '../storage/db.dart';
import 'picker.dart';
import 'bank_accounts.dart';
import 'identity.dart';

class People extends StatefulWidget {
  const People(this.archive, {super.key});
  final Archive archive;
  @override
  State<People> createState() => _PeopleState();
}

class _PeopleState extends State<People> {
  late Future<List<Json>> rows = widget.archive.people();
  String query = '';
  bool grouped = true;
  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Persone',
    action: Wrap(
      spacing: 12,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed: () => edit(),
          icon: const Icon(Icons.person_add_outlined),
          label: const Text('Aggiungi persona'),
        ),
        OutlinedButton.icon(
          onPressed: groups,
          icon: const Icon(Icons.group_outlined),
          label: const Text('Gestisci gruppi'),
        ),
        OutlinedButton.icon(
          onPressed: () => openBatchF24(context, widget.archive),
          icon: const Icon(Icons.folder_zip_outlined),
          label: const Text('Esporta F24 per gruppo'),
        ),
      ],
    ),
    child: Panel(
      children: [
        input(
          'Cerca per nome, codice fiscale o gruppo',
          set: (v) => setState(() => query = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Raggruppa per appartenenza'),
          value: grouped,
          onChanged: (value) => setState(() => grouped = value),
        ),
        FutureBuilder(
          future: rows,
          builder: (context, snapshot) {
            if (snapshot.hasError)
              return const Text('Impossibile leggere le persone.');
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final found = snapshot.data!
                .where((p) => matchesPerson(p, query))
                .toList();
            final sections = <String, (String, List<Json>)>{};
            for (final person in found) {
              final memberships = personGroups(person);
              if (!grouped || memberships.isEmpty) {
                (sections[''] ??= ('Senza gruppo', <Json>[])).$2.add(person);
              } else {
                for (final group in memberships) {
                  (sections[group['id'] as String] ??= (
                    group['label'] as String,
                    <Json>[],
                  )).$2.add(person);
                }
              }
            }
            final entries = sections.entries.toList()
              ..sort((a, b) {
                if (a.key.isEmpty) return 1;
                if (b.key.isEmpty) return -1;
                return a.value.$1.toLowerCase().compareTo(
                  b.value.$1.toLowerCase(),
                );
              });
            return Column(
              children: [
                if (found.isEmpty)
                  const ListTile(title: Text('Nessuna persona trovata.')),
                for (final entry in entries) ...[
                  if (grouped)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        entry.value.$1,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      trailing: entry.key.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Esporta F24 di ${entry.value.$1}',
                              icon: const Icon(Icons.folder_zip_outlined),
                              onPressed: () => openBatchF24(
                                context,
                                widget.archive,
                                selection: {
                                  'id': 'group:${entry.key}',
                                  'label': entry.value.$1,
                                },
                              ),
                            ),
                    ),
                  for (final p in entry.value.$2)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_outline),
                      title: Text(personName(p)),
                      subtitle: Text(personSubtitle(p)),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => view(p),
                    ),
                ],
              ],
            );
          },
        ),
      ],
    ),
  );

  Future<void> view(Json person) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => PersonDetail(widget.archive, person)),
    );
    if (mounted) setState(() => rows = widget.archive.people());
  }

  Future<void> edit([Json? person]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonEditor(widget.archive, person: person),
      ),
    );
    if (saved == true && mounted)
      setState(() {
        rows = widget.archive.people();
      });
  }

  Future<void> groups() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => Groups(widget.archive)),
    );
    if (mounted)
      setState(() {
        rows = widget.archive.people();
      });
  }
}

class PersonDetail extends StatefulWidget {
  const PersonDetail(this.archive, this.person, {super.key});
  final Archive archive;
  final Json person;
  @override
  State<PersonDetail> createState() => _PersonDetailState();
}

class _PersonDetailState extends State<PersonDetail> {
  late Json person = widget.person;
  String get id => person['id'] as String;
  late Future<List<Json>> holdings = load();

  Future<List<Json>> load() async {
    final titles = await widget.archive.titlesForPerson(id);
    return [
      for (final asset in await widget.archive.properties())
        if (titles.any((title) => title['bene'] == asset['id']))
          {
            ...asset,
            'titles': titles
                .where((title) => title['bene'] == asset['id'])
                .toList(),
          },
    ];
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(personName(person))),
    body: PageBody(
      title: 'Immobili e diritti',
      caption: personSubtitle(person),
      action: Wrap(
        spacing: 10,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            icon: const Icon(Icons.add_home_outlined),
            label: const Text('Aggiungi immobile'),
            onPressed: addHolding,
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Modifica anagrafica'),
            onPressed: edit,
          ),
          OutlinedButton.icon(
            icon: const Icon(Icons.account_balance_outlined),
            label: const Text('Conti bancari'),
            onPressed: () => Navigator.push<void>(
              context,
              MaterialPageRoute(
                builder: (_) => BankAccounts(widget.archive, person),
              ),
            ),
          ),
        ],
      ),
      child: FutureBuilder(
        future: holdings,
        builder: (context, snap) {
          if (snap.hasError) return const Text('Impossibile leggere i titoli.');
          if (!snap.hasData) return const LinearProgressIndicator();
          return Panel(
            children: [
              if (snap.data!.isEmpty) const Text('Nessun immobile associato.'),
              for (final asset in snap.data!)
                ListTile(
                  title: Text(asset['label'] as String),
                  subtitle: Text(
                    (asset['titles'] as List<Json>)
                        .map(
                          (t) =>
                              '${rights[t['right_type']] ?? t['right_type']} · ${Share.of(t).label} · ${startLabel(t)} → '
                              '${displayDate(t['valid_to'] == null ? null : offsetCivil(t['valid_to'] as String, -1), empty: 'in corso')}',
                        )
                        .join('\n'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openHolding(asset),
                ),
            ],
          );
        },
      ),
    ),
  );

  Future<void> openHolding(Json asset) async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => HoldingDetail(widget.archive, asset)),
    );
    if (mounted) setState(() => holdings = load());
  }

  Future<void> addHolding() async {
    final key = 'holding:$id';
    final stored = await widget.archive.draft(key: key);
    final draft =
        stored ??
        {
          'title': {'persona': id, 'person_label': personName(person)},
        };
    if (!mounted) return;
    await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) =>
            HoldingWizard(widget.archive, draft: draft, draftKey: key),
      ),
    );
    if (mounted) setState(() => holdings = load());
  }

  Future<void> edit() async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonEditor(widget.archive, person: person),
      ),
    );
    if (saved != true || !mounted) return;
    final updated = (await widget.archive.people())
        .where((p) => p['id'] == id)
        .firstOrNull;
    if (!mounted) return;
    if (updated == null)
      Navigator.pop(context);
    else
      setState(() => person = updated);
  }
}

class Groups extends StatefulWidget {
  const Groups(this.archive, {super.key});
  final Archive archive;
  @override
  State<Groups> createState() => _GroupsState();
}

class _GroupsState extends State<Groups> {
  late Future<List<Json>> groups = widget.archive.groups();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Gruppi')),
    body: PageBody(
      title: 'Come vuoi organizzare le persone?',
      child: FutureBuilder(
        future: groups,
        builder: (context, snap) => Panel(
          children: [
            if (!snap.hasData) const LinearProgressIndicator(),
            for (final g in snap.data ?? <Json>[])
              ListTile(
                title: Text(g['label'] as String),
                onTap: () => edit(g),
                trailing: IconButton(
                  tooltip: 'Elimina gruppo',
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => remove(g),
                ),
              ),
          ],
        ),
      ),
      action: FilledButton(
        onPressed: () => edit(),
        child: const Text('Nuovo gruppo'),
      ),
    ),
  );

  Future<void> edit([Json? group]) async {
    var name = group?['label'] as String? ?? '';
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(group == null ? 'Nuovo gruppo' : 'Rinomina gruppo'),
        content: input(
          'Nome del gruppo',
          value: name,
          set: (v) => name = v.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, name),
            child: const Text('Salva'),
          ),
        ],
      ),
    );
    if (label != null && label.isNotEmpty)
      await update(group?['id'] as String?, label);
  }

  Future<void> remove(Json group) async {
    final answer = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Eliminare ${group['label']}?'),
        content: const Text('Le persone restano nell’archivio.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Elimina gruppo'),
          ),
        ],
      ),
    );
    if (answer == true) await update(group['id'] as String, null);
  }

  Future<void> update(String? id, String? label) async {
    try {
      await widget.archive.changeGroup(id, label);
      if (mounted)
        setState(() {
          groups = widget.archive.groups();
        });
    } catch (e) {
      if (mounted)
        await showProblem(
          context,
          StateError(
            'Il nome del gruppo è già in uso o l’archivio non è accessibile.',
          ),
        );
    }
  }
}

Future<Json?> personForF24(
  BuildContext context,
  Archive archive,
  String id,
  IdentityUse use,
) async {
  Future<Json> current() async =>
      (await archive.people()).singleWhere((person) => person['id'] == id);
  final person = await current();
  try {
    validatedIdentity(person, use: use);
    return person;
  } on IdentityIssue catch (issue) {
    if (!context.mounted) return null;
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonEditor(
          archive,
          person: person,
          documentUse: use,
          initialIssue: issue,
        ),
      ),
    );
    return saved == true ? await current() : null;
  }
}

class PersonEditor extends StatefulWidget {
  const PersonEditor(
    this.archive, {
    super.key,
    this.person,
    this.documentUse = IdentityUse.archive,
    this.initialIssue,
  });
  final Archive archive;
  final Json? person;
  final IdentityUse documentUse;
  final IdentityIssue? initialIssue;
  @override
  State<PersonEditor> createState() => _PersonEditorState();
}

class _PersonEditorState extends State<PersonEditor> {
  final form = GlobalKey<FormState>();
  late final Json values = normalizeIdentity({...?widget.person});
  late IdentityIssue? issue = widget.initialIssue;
  final birthSection = ExpansibleController();

  String? errorFor(String key) => issue?.field == key ? issue?.message : null;

  @override
  void dispose() {
    birthSection.dispose();
    super.dispose();
  }

  void highlight(IdentityIssue problem) {
    setState(() => issue = problem);
    if (problem.field != 'first' && problem.field != 'last')
      birthSection.expand();
  }

  late final groupIds = personGroups(
    values,
  ).map((g) => g['id'] as String).toSet();
  bool busy = false;
  late Future<List<Json>> groups = widget.archive.groups();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Anagrafica')),
    body: PageBody(
      title: widget.person == null
          ? 'Chi vuoi aggiungere?'
          : personName(widget.person),
      caption: widget.documentUse == IdentityUse.archive
          ? 'Bastano nome e cognome per iniziare.'
          : 'Completa il campo evidenziato. Al salvataggio riprenderà la generazione del documento.',
      child: Form(
        key: form,
        child: Panel(
          children: [
            field('Nome', 'first', required: true),
            field('Cognome', 'last', required: true),
            ExpansionTile(
              title: const Text('Dati anagrafici'),
              controller: birthSection,
              initiallyExpanded: widget.initialIssue != null,
              children: [
                field(
                  'Codice fiscale',
                  'cf',
                  help: 'Controllo formale e anagrafico sul dispositivo.',
                ),
                ListTile(
                  title: const Text('Data di nascita'),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        displayDate(
                          values['born'] as String?,
                          empty: 'Facoltativa',
                        ),
                      ),
                      if (errorFor('born') case final String error)
                        Text(
                          error,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                  trailing: const Icon(Icons.calendar_today_outlined),
                  onTap: born,
                ),
                field(
                  'Comune o Stato estero di nascita',
                  'birth_place',
                  onChanged: () => values.remove('birth_code'),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.search),
                  label: const Text('Cerca Comune di nascita'),
                  onPressed: () => pickComune(
                    'birth_place',
                    'birth_province',
                    at: values['born'] as String?,
                  ),
                ),
                field(
                  'Provincia di nascita',
                  'birth_province',
                  help: 'Per la nascita all’estero inserisci EE.',
                ),
                DropdownButtonFormField<String>(
                  initialValue: ['M', 'F'].contains(values['sex'])
                      ? values['sex'] as String
                      : '',
                  decoration: InputDecoration(
                    labelText: 'Sesso anagrafico',
                    errorText: errorFor('sex'),
                  ),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Non indicato')),
                    DropdownMenuItem(value: 'F', child: Text('F')),
                    DropdownMenuItem(value: 'M', child: Text('M')),
                  ],
                  onChanged: (v) => setState(() {
                    values['sex'] = v == '' ? null : v;
                    if (issue?.field == 'sex') issue = null;
                  }),
                ),
              ],
            ),
            ExpansionTile(
              title: const Text('Residenza'),
              children: [
                field('Comune di residenza', 'residence'),
                TextButton.icon(
                  icon: const Icon(Icons.search),
                  label: const Text('Cerca Comune di residenza'),
                  onPressed: () =>
                      pickComune('residence', 'residence_province'),
                ),
                field('Provincia di residenza', 'residence_province'),
                field('Via e numero civico', 'residence_address'),
                field('CAP', 'post_code'),
              ],
            ),
            ExpansionTile(
              title: const Text('Domicilio fiscale'),
              children: [
                CheckboxListTile(
                  title: const Text('Coincide con la residenza'),
                  value: values['same_domicile'] == true,
                  onChanged: (v) => setState(() => values['same_domicile'] = v),
                ),
                if (values['same_domicile'] != true) ...[
                  field('Comune del domicilio fiscale', 'home'),
                  TextButton.icon(
                    icon: const Icon(Icons.search),
                    label: const Text('Cerca Comune del domicilio'),
                    onPressed: () => pickComune('home', 'home_province'),
                  ),
                  field('Provincia del domicilio', 'home_province'),
                  field('Via e numero civico del domicilio', 'address'),
                ],
              ],
            ),
            ExpansionTile(
              title: const Text('Gruppi'),
              children: [
                FutureBuilder(
                  future: groups,
                  builder: (context, snapshot) => Column(
                    children: [
                      for (final group in snapshot.data ?? <Json>[])
                        CheckboxListTile(
                          value: groupIds.contains(group['id']),
                          title: Text(group['label'] as String),
                          onChanged: (v) => setState(() {
                            if (v == true) {
                              groupIds.add(group['id'] as String);
                            } else {
                              groupIds.remove(group['id']);
                            }
                          }),
                        ),
                    ],
                  ),
                ),
                TextButton(
                  onPressed: editGroups,
                  child: const Text('Gestisci gruppi'),
                ),
              ],
            ),
          ],
        ),
      ),
      action: FilledButton(
        onPressed: busy ? null : save,
        child: const Text('Salva persona'),
      ),
    ),
  );

  Widget field(
    String label,
    String key, {
    bool required = false,
    String? help,
    VoidCallback? onChanged,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: input(
      label,
      key: ValueKey('$key-${chooseRevision[key] ?? 0}'),
      value: values[key] as String?,
      required: required,
      help: help,
      error: errorFor(key),
      set: (v) {
        final raw = v.trim();
        values[key] = raw.isEmpty && !required ? null : raw;
        onChanged?.call();
        if (issue?.field == key) setState(() => issue = null);
      },
    ),
  );

  final chooseRevision = <String, int>{};

  Future<void> pickComune(String name, String province, {String? at}) async {
    final result = await chooseComune(context, widget.archive, at: at);
    if (result == null || !mounted) return;
    setState(() {
      values[name] = result['name'];
      values[province] = result['province'];
      if (name == 'birth_place') values['birth_code'] = result['code'];
      for (final k in [name, province]) {
        chooseRevision[k] = (chooseRevision[k] ?? 0) + 1;
      }
    });
  }

  Future<void> born() async {
    final selected = await askDate(
      context,
      'Data di nascita',
      values['born'] as String?,
      last: DateUtils.dateOnly(DateTime.now()),
    );
    if (selected != null && mounted)
      setState(() {
        values['born'] = selected;
        if (issue?.field == 'born') issue = null;
      });
  }

  Future<void> editGroups() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(builder: (_) => Groups(widget.archive)),
    );
    final rows = await widget.archive.groups();
    if (mounted)
      setState(() {
        groupIds.retainAll(rows.map((g) => g['id']));
        groups = Future.value(rows);
      });
  }

  Future<void> save() async {
    if (!form.currentState!.validate()) return;
    setState(() => busy = true);
    try {
      final data = {...values, 'group_ids': groupIds.toList()};
      if (data['same_domicile'] == true) {
        data.addAll({
          'home': data['residence'],
          'home_province': data['residence_province'],
          'address': data['residence_address'],
        });
      }
      if (data['post_code'] != null &&
          !RegExp(r'^\d{5}$').hasMatch(data['post_code'] as String)) {
        throw StateError('Il CAP italiano deve avere cinque cifre.');
      }
      validatedIdentity(data, use: widget.documentUse);
      await widget.archive.savePerson(data, previous: widget.person);
      if (mounted) Navigator.pop(context, true);
    } on IdentityIssue catch (problem) {
      if (mounted) highlight(problem);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
