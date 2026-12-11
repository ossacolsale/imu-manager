import 'package:flutter/material.dart';
import '../imu/presentation.dart';
import '../native/engine.dart';
import '../storage/db.dart';

class People extends StatefulWidget {
  const People(this.archive, {super.key});
  final Archive archive;
  @override
  State<People> createState() => _PeopleState();
}

class _PeopleState extends State<People> {
  @override
  Widget build(BuildContext context) => PageBody(
    title: 'Persone',
    caption: 'Aggiungi chi possiede o ha un diritto su un immobile.',
    action: FilledButton.icon(
      onPressed: () => edit(),
      icon: const Icon(Icons.person_add_outlined),
      label: const Text('Aggiungi persona'),
    ),
    child: FutureBuilder(
      future: widget.archive.people(),
      builder: (context, snapshot) {
        if (snapshot.hasError)
          return const Text('Impossibile leggere le persone.');
        if (!snapshot.hasData) return const LinearProgressIndicator();
        final rows = snapshot.data!;
        if (rows.isEmpty)
          return const Panel(
            children: [Text('Non hai ancora aggiunto persone.')],
          );
        return Panel(
          children: [
            for (final person in rows)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text('${person['first']} ${person['last']}'),
                subtitle: person['cf'] == null
                    ? null
                    : Text(person['cf'] as String),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => edit(person),
              ),
          ],
        );
      },
    ),
  );

  Future<void> edit([Json? person]) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonEditor(widget.archive, person: person),
      ),
    );
    if (saved == true && mounted) setState(() {});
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
  final _form = GlobalKey<FormState>();
  late final Json values = {...?widget.person};
  bool busy = false;
  bool details = false;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Anagrafica')),
    body: PageBody(
      title: 'Chi vuoi aggiungere?',
      caption: 'Bastano nome e cognome per iniziare.',
      child: Form(
        key: _form,
        child: Panel(
          children: [
            field('Nome', 'first', required: true),
            const SizedBox(height: 12),
            field('Cognome', 'last', required: true),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: details,
              title: const Text('Dati per il modello F24'),
              onChanged: (v) => setState(() => details = v),
            ),
            if (details) ...[
              field('Codice fiscale', 'cf'),
              field('Data di nascita (AAAA-MM-GG)', 'born'),
              field('Comune o Stato di nascita', 'birth_place'),
              field('Provincia di nascita', 'birth_province'),
              field('Sesso (M o F)', 'sex'),
              field('Comune del domicilio fiscale', 'home'),
              field('Provincia del domicilio', 'home_province'),
              field('Via e numero civico', 'address'),
            ],
          ],
        ),
      ),
      action: FilledButton(
        onPressed: busy ? null : save,
        child: const Text('Salva persona'),
      ),
    ),
  );

  Widget field(String label, String field, {bool required = false}) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: input(
      label,
      key: ValueKey(field),
      value: values[field] as String?,
      required: required,
      set: (v) => values[field] = v.trim(),
    ),
  );

  Future<void> save() async {
    if (!_form.currentState!.validate()) return;
    if ((values['first'] as String? ?? '').isEmpty ||
        (values['last'] as String? ?? '').isEmpty)
      return;
    setState(() => busy = true);
    try {
      await widget.archive.savePerson(values, previous: widget.person);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) await showProblem(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }
}
