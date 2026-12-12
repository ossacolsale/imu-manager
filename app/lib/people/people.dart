import 'package:flutter/material.dart';

import '../assets/holdings.dart';
import '../imu/civil_input.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../storage/db.dart';
import 'picker.dart';

class People extends StatefulWidget {
  const People(this.archive, {super.key});
  final Archive archive;
  @override
  State<People> createState() => _PeopleState();
}

class _PeopleState extends State<People> {
  late Future<List<Json>> rows = widget.archive.people();
  String query = '';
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
      ],
    ),
    child: Panel(
      children: [
        input(
          'Cerca per nome, codice fiscale o gruppo',
          set: (v) => setState(() => query = v),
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
            return Column(
              children: [
                if (found.isEmpty)
                  const ListTile(title: Text('Nessuna persona trovata.')),
                for (final p in found)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.person_outline),
                    title: Text(personName(p)),
                    subtitle: Text(personSubtitle(p)),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => edit(p),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );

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

class PersonEditor extends StatefulWidget {
  const PersonEditor(this.archive, {super.key, this.person});
  final Archive archive;
  final Json? person;
  @override
  State<PersonEditor> createState() => _PersonEditorState();
}

class _PersonEditorState extends State<PersonEditor> {
  final form = GlobalKey<FormState>();
  late final Json values = {...?widget.person};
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
      caption: 'Bastano nome e cognome per iniziare.',
      child: Form(
        key: form,
        child: Panel(
          children: [
            field('Nome', 'first', required: true),
            field('Cognome', 'last', required: true),
            ExpansionTile(
              title: const Text('Dati anagrafici'),
              children: [
                field(
                  'Codice fiscale',
                  'cf',
                  help: 'Controllo formale e anagrafico sul dispositivo.',
                ),
                ListTile(
                  title: const Text('Data di nascita'),
                  subtitle: Text(
                    displayDate(
                      values['born'] as String?,
                      empty: 'Facoltativa',
                    ),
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
                  decoration: const InputDecoration(
                    labelText: 'Sesso anagrafico',
                  ),
                  items: const [
                    DropdownMenuItem(value: '', child: Text('Non indicato')),
                    DropdownMenuItem(value: 'F', child: Text('F')),
                    DropdownMenuItem(value: 'M', child: Text('M')),
                  ],
                  onChanged: (v) => values['sex'] = v == '' ? null : v,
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
      set: (v) {
        final raw = v.trim();
        values[key] = raw.isEmpty && !required ? null : raw;
        onChanged?.call();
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
    if (selected != null && mounted) setState(() => values['born'] = selected);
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
      if (data['birth_province'] is String)
        data['birth_province'] = (data['birth_province'] as String)
            .toUpperCase();
      await widget.archive.savePerson(data, previous: widget.person);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
