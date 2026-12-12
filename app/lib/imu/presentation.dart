import 'package:flutter/material.dart';

String euro(int cents) {
  final whole = (cents.abs() ~/ 100).toString().replaceAllMapped(
    RegExp(r'\B(?=(\d{3})+(?!\d))'),
    (_) => '.',
  );
  return '${cents < 0 ? '−' : ''}€ $whole,${(cents.abs() % 100).toString().padLeft(2, '0')}';
}

String amountText(int cents) => euro(cents).replaceFirst('€ ', '');

int? decimal(String raw, {int precision = 2}) {
  final text = raw.trim();
  final italian = RegExp(
    r'^([0-9]{1,3}(?:\.[0-9]{3})+),([0-9]+)$',
  ).firstMatch(text);
  final groups = RegExp(r'^[0-9]{1,3}(?:\.[0-9]{3})+$');
  final normalized = italian != null
      ? '${italian[1]!.replaceAll('.', '')},${italian[2]}'
      : groups.hasMatch(text) &&
            (precision < 3 || text.indexOf('.') != text.lastIndexOf('.'))
      ? text.replaceAll('.', '')
      : text;
  final match = RegExp(r'^(\d+)(?:[,.](\d+))?$').firstMatch(normalized);
  if (match == null || (match[2]?.length ?? 0) > precision) return null;
  return int.tryParse(
    '${match[1]}${(match[2] ?? '').padRight(precision, '0')}',
  );
}

int? percentageUnits(String raw) {
  final value = raw.trim();
  final number = value.endsWith('%')
      ? value.substring(0, value.length - 1).trim()
      : value;
  if (!RegExp(r'^\d+(?:[,.]\d{1,6})?$').hasMatch(number)) return null;
  return decimal(number, precision: 6);
}

String phaseLabel(String? value) => switch (value) {
  'acconto' => 'Acconto',
  'saldo' => 'Saldo',
  _ => 'Imposta annuale',
};

const usages = {
  'available': 'A disposizione',
  'main_home': 'Abitazione principale',
  'agreed_rent': 'Locazione a canone concordato',
  'appurtenance': 'Pertinenza di un’abitazione principale',
  'loan': 'Comodato',
  'rural': 'Fabbricato rurale strumentale',
  'free_rent': 'Locazione a canone libero',
  'other': 'Altro o non so',
};

const taxScenarios = {
  'ordinary': 'Altri fabbricati',
  'main_home': 'Abitazione principale imponibile e pertinenze',
  'agreed_rent': 'Canone concordato',
  'free_rent': 'Canone libero',
  'loan': 'Comodato',
  'rural': 'Fabbricato rurale strumentale',
  'productive_d': 'Fabbricato produttivo del gruppo D',
  'farmland': 'Terreno agricolo',
  'building_land': 'Area edificabile',
};

const fiscalFacts = {
  'historic': 'Vincolo storico o artistico ai sensi del D.Lgs. 42/2004',
  'uninhabitable':
      'Inagibile o inabitabile, inutilizzato e documentato come richiesto dal Comune',
  'qualified_loan': 'Comodato con riduzione nazionale del 50%',
  'agricultural_exemption': 'Terreno esente ai sensi del comma 758',
  'occupied_unlawfully':
      'Immobile indisponibile per occupazione abusiva denunciata',
  'tenant_main': 'L’inquilino ha qui residenza anagrafica e dimora abituale',
  'pension_abroad':
      'Pensione in convenzione internazionale e residenza nello Stato di assicurazione',
  'local_special': 'Condizione comunale con aliquota specifica',
};

String percent(int per100000) {
  final right = (per100000 % 1000)
      .toString()
      .padLeft(3, '0')
      .replaceFirst(RegExp(r'0+$'), '');
  return '${per100000 ~/ 1000}${right.isEmpty ? '' : ',$right'}';
}

Future<void> showProblem(
  BuildContext context,
  Object error,
) => showDialog<void>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Controlla i dati'),
    content: Text(
      error is StateError
          ? error.message
          : 'Operazione non riuscita. Controlla il file o i dati e riprova.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Chiudi'),
      ),
    ],
  ),
);

class PageBody extends StatelessWidget {
  const PageBody({
    super.key,
    required this.title,
    required this.child,
    this.caption,
    this.titleAction,
    this.action,
  });
  final String title;
  final String? caption;
  final Widget? titleAction;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    title,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (titleAction != null) titleAction!,
              ],
            ),
            if (caption != null) ...[
              const SizedBox(height: 8),
              Text(caption!, style: theme.textTheme.bodyLarge),
            ],
            const SizedBox(height: 24),
            child,
            if (action != null) ...[
              const SizedBox(height: 24),
              Align(alignment: Alignment.centerLeft, child: action!),
            ],
          ],
        ),
      ),
    );
  }
}

class Panel extends StatelessWidget {
  const Panel({super.key, required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Card(
    margin: EdgeInsets.zero,
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: children,
      ),
    ),
  );
}

Widget info(String text) {
  final key = GlobalKey<TooltipState>();
  return Focus(
    skipTraversal: true,
    onFocusChange: (focused) {
      if (focused) key.currentState?.ensureTooltipVisible();
    },
    child: Tooltip(
      key: key,
      message: text,
      triggerMode: TooltipTriggerMode.manual,
      child: IconButton(
        onPressed: () => key.currentState?.ensureTooltipVisible(),
        icon: const Icon(Icons.info_outline, size: 20),
        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
      ),
    ),
  );
}

TextFormField input(
  String label, {
  String? value,
  required ValueChanged<String> set,
  bool required = false,
  bool number = false,
  String? help,
  String? error,
  Key? key,
}) => TextFormField(
  key: key,
  initialValue: value,
  onChanged: set,
  validator: required
      ? (s) => (s ?? '').trim().isEmpty ? 'Inserisci un valore' : null
      : null,
  keyboardType: number
      ? const TextInputType.numberWithOptions(decimal: true)
      : TextInputType.text,
  decoration: InputDecoration(
    labelText: label,
    errorText: error,
    errorMaxLines: 3,
    suffixIcon: help == null ? null : info(help),
  ),
);
