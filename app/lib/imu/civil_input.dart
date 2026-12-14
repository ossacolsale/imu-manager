import 'package:flutter/material.dart';

import '../civil_date.dart';
export '../civil_date.dart' show parseDate, documentReference;

String displayDate(String? iso, {String empty = '—'}) {
  if (iso == null || iso.isEmpty) return empty;
  final parts = iso.split('-');
  return parts.length == 3 ? '${parts[2]}/${parts[1]}/${parts[0]}' : iso;
}

Future<String?> askDate(
  BuildContext context,
  String label,
  String? iso, {
  DateTime? first,
  DateTime? last,
}) => showDialog<String>(
  context: context,
  builder: (_) => _CivilDateDialog(
    label,
    iso,
    first ?? DateTime(1900),
    last ?? DateTime(9999, 12, 31),
  ),
);

class _CivilDateDialog extends StatefulWidget {
  const _CivilDateDialog(this.label, this.iso, this.first, this.last);
  final String label;
  final String? iso;
  final DateTime first, last;
  @override
  State<_CivilDateDialog> createState() => _CivilDateDialogState();
}

class _CivilDateDialogState extends State<_CivilDateDialog> {
  late final input = TextEditingController(
    text: displayDate(widget.iso, empty: ''),
  );
  String? error;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  void accept() {
    final date = parseDate(input.text);
    final parsed = date == null ? null : DateTime.parse(date);
    if (parsed == null ||
        parsed.isBefore(widget.first) ||
        parsed.isAfter(widget.last)) {
      setState(() => error = 'Inserisci una data valida nel periodo ammesso.');
      return;
    }
    Navigator.pop(context, date);
  }

  Future<void> calendar() async {
    final candidate =
        DateTime.tryParse(parseDate(input.text) ?? '') ??
        DateUtils.dateOnly(DateTime.now());
    final initial = candidate.isBefore(widget.first)
        ? widget.first
        : candidate.isAfter(widget.last)
        ? widget.last
        : candidate;
    final value = await showDatePicker(
      context: context,
      firstDate: widget.first,
      lastDate: widget.last,
      initialDate: initial,
    );
    if (value != null && mounted) {
      input.text = displayDate(value.toIso8601String().substring(0, 10));
      setState(() => error = null);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.label),
    content: TextField(
      controller: input,
      autofocus: true,
      decoration: InputDecoration(
        hintText: 'GG/MM/AAAA',
        errorText: error,
        suffixIcon: IconButton(
          tooltip: 'Apri calendario',
          icon: const Icon(Icons.calendar_today_outlined),
          onPressed: calendar,
        ),
      ),
      keyboardType: TextInputType.datetime,
      onSubmitted: (_) => accept(),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Annulla'),
      ),
      FilledButton(onPressed: accept, child: const Text('Usa data')),
    ],
  );
}
