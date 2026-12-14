import '../native/engine.dart';

String _normalized(String input) => input
    .replaceAll(RegExp(r'Pagina\s+\d+\s+di\s+\d+', caseSensitive: false), '')
    .replaceAll('’', "'")
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

const rentalScenarios = ['free_rent', 'agreed_rent', 'loan'];
const _baseLabels = {
  'main_home':
      r'Abitazione principale di categoria catastale A/1, A/8 e A/9 e relative pertinenze',
  'rural':
      r'Fabbricati rurali ad uso strumentale \(inclusa la categoria catastale D/10\)',
  'productive_d':
      r'Fabbricati appartenenti al gruppo catastale D \(esclusa la categoria catastale D/10\)',
  'farmland': r'Terreni agricoli',
  'building_land': r'Aree fabbricabili',
  'ordinary':
      r"Altri fabbricati \(fabbricati diversi dall'abitazione principale e dai fabbricati appartenenti al gruppo catastale D\)",
};
const _number = r'([0-9]+)(?:,([0-9]{1,3}))?\s*%';

int _percent(RegExpMatch m) =>
    int.parse(m[1]!) * 1000 + int.parse((m[2] ?? '').padRight(3, '0'));

bool _inBounds(String scenario, int rate) => switch (scenario) {
  'main_home' => 0 <= rate && rate <= 680,
  'rural' => 0 <= rate && rate <= 100,
  'productive_d' => 760 <= rate && rate <= 1140,
  'farmland' => 0 <= rate && rate <= 1060,
  _ => 0 <= rate && rate <= 1140,
};

/// Ordinary rates, category selectors and unresolved portions share one parser.
Json? parseMefRates(String raw, int year, String town) {
  final text = _normalized(raw);
  if (!text.toUpperCase().startsWith(
        'PROSPETTO ALIQUOTE IMU - COMUNE DI ${town.toUpperCase()} ',
      ) ||
      !RegExp(
        "ID Prospetto [0-9]+ riferito all'anno $year\\b",
        caseSensitive: false,
      ).hasMatch(text) ||
      !text.contains('aliquote differenziate nei preesistenti comuni: NO')) {
    return null;
  }

  final summary = RegExp(
    r'Elenco esenzioni e/o agevolazioni indicate dal comune\s*:',
    caseSensitive: false,
  );
  final extent = summary.firstMatch(text);
  final listing = extent == null ? text : text.substring(0, extent.start);
  final base = <String, int>{};
  var lastBaseEnd = 0;
  for (final (scenario, title) in _baseLabels.entries.map(
    (e) => (e.key, e.value),
  )) {
    final matches = RegExp(
      '$title $_number',
      caseSensitive: false,
    ).allMatches(listing).toList();
    if (matches.length != 1) continue;
    final value = _percent(matches.single);
    if (_inBounds(scenario, value)) {
      base[scenario] = value;
      if (matches.single.end > lastBaseEnd) lastBaseEnd = matches.single.end;
    }
  }
  if (base.isEmpty) return null;
  for (final scenario in rentalScenarios) {
    if (base['ordinary'] case final int value) base[scenario] = value;
  }
  final ordinaryCount =
      base.length - rentalScenarios.where(base.containsKey).length;
  final variants = <Json>[];
  final restrictions = <Json>[];
  void restrict(
    String scenario,
    String reason, {
    List<String>? categories,
    String? excerpt,
    String? condition,
    bool assimilatesHome = false,
  }) {
    restrictions.add({
      'scenario': scenario,
      'reason': reason,
      if (categories != null) 'categories': categories,
      if (excerpt != null) 'excerpt': excerpt.trim(),
      if (condition != null) 'condition': condition,
      if (assimilatesHome) 'assimilates_home': true,
    });
  }

  final header = listing.substring(0, lastBaseEnd);
  final farmland = RegExp(
    r'\bComune (totalmente|parzialmente) delimitato \((?:TD|PD)\) ai sensi della Circolare del Ministero',
    caseSensitive: false,
  ).firstMatch(header);
  if (RegExp(_number).allMatches(header).length != ordinaryCount) {
    restrict(
      '*',
      'Il prospetto contiene righi non riconosciuti tra le aliquote ordinarie',
    );
  }
  final assimilation = RegExp(
    r'comma 741, lett\. c\), n\. 6\), della legge n\. 160 del 2019 (SI|SÌ|NO)\b',
    caseSensitive: false,
  ).firstMatch(header);
  if (assimilation?[1]?.toUpperCase() != 'NO') {
    restrict(
      'ordinary',
      'Assimilazione comunale per anziani o disabili',
      condition: 'retired_care',
      assimilatesHome: assimilation != null,
      categories: [
        for (final n in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11]) 'A/$n',
      ],
    );
  }

  final labels = RegExp(
    r'Fabbricati appartenenti al gruppo\s+catastale D\b|Altri fabbricati\b|Terreni agricoli\b|Aree fabbricabili\b|Fabbricati rurali\b|Abitazione principale di categoria catastale\b',
    caseSensitive: false,
  );
  final additional = listing.substring(lastBaseEnd).trim();
  if (RegExp(
    r'Fabbricati appartenenti al\s+(?!gruppo)|Altri\s+(?!fabbricati)Categoria catastale:',
    caseSensitive: false,
  ).hasMatch(additional)) {
    restrict('*', 'Il PDF ha disallineato le colonne di un rigo differenziato');
  }
  final headings = labels
      .allMatches(additional)
      .where(
        (m) =>
            m.start == 0 ||
            !additional.substring(0, m.start).endsWith('e dai '),
      )
      .toList();
  if (additional.isNotEmpty &&
      (headings.isEmpty || headings.first.start != 0)) {
    restrict(
      '*',
      'Il prospetto contiene una riga di aliquota senza fattispecie identificabile',
    );
  }
  for (final (i, start) in headings.indexed) {
    final block = additional.substring(
      start.start,
      i + 1 == headings.length ? additional.length : headings[i + 1].start,
    );
    final heading = start[0]!.toLowerCase();
    var applies = heading.startsWith('altri')
        ? rentalScenarios.followedBy(['ordinary']).toList()
        : [
            if (heading.startsWith('terreni'))
              'farmland'
            else if (heading.startsWith('aree'))
              'building_land'
            else if (heading.contains('gruppo'))
              'productive_d'
            else if (heading.startsWith('fabbricati rurali'))
              'rural'
            else
              'main_home',
          ];
    if (heading.startsWith('altri')) {
      final lower = block.toLowerCase();
      if (lower.contains('abitazione locata o in comodato'))
        applies = rentalScenarios;
      if (lower.contains('tipo contratto: locazione a canone libero')) {
        applies = ['free_rent'];
      } else if (RegExp(
        r'tipo contratto:\s*locazione\b.{0,125}\bn\.\s*431/1998',
      ).hasMatch(lower)) {
        applies = ['agreed_rent'];
      } else if (lower.contains('tipo contratto: comodato')) {
        applies = ['loan'];
      }
    }
    final categoryMatches = RegExp(
      r'(?:^|\s)-\s*([A-E]/[0-9]{1,2})\b',
      caseSensitive: false,
    );
    final selectors = RegExp(
      r'\bCategoria catastale\s*:\s*',
      caseSensitive: false,
    ).allMatches(block).toList();
    final selector = selectors.length == 1 ? selectors.single : null;
    final amounts = RegExp(_number).allMatches(block).toList();
    final selection = selector == null
        ? ''
        : block
              .substring(selector.end)
              .split(
                RegExp(
                  r'\s+-\s+(?![A-E]/\d)\S[^:%]{0,80}:',
                  caseSensitive: false,
                ),
              )
              .first
              .trim();
    final categories = categoryMatches
        .allMatches(selection)
        .map((m) => m[1]!.toUpperCase())
        .toSet();
    // The ministerial selector is an explicit list of cadastral categories.
    // Further field labels or unrecognized list entries require review.
    final categoryOnly =
        categories.isNotEmpty &&
        categoryMatches.matchAsPrefix(selection) != null &&
        RegExp(
          r"^(?:\s*|\s*\(fabbricati diversi dall'abitazione principale e dai fabbricati appartenenti al gruppo catastale D\)\s*(?:Immobili di categoria [A-Z0-9/, ]+)?\s*)$",
          caseSensitive: false,
        ).hasMatch(block.substring(start.end - start.start, selector!.start)) &&
        block.substring(selector.end).trim() == selection &&
        !RegExp(
          r':|\s-\s+(?![A-E]/\d)|\b(?:solo se|a condizione|ubicati|locati|destinati)\b',
          caseSensitive: false,
        ).hasMatch(selection);
    if (categoryOnly &&
        amounts.length == 1 &&
        amounts.single.end == block.trimRight().length &&
        applies.every((s) => _inBounds(s, _percent(amounts.single)))) {
      for (final scenario in applies) {
        for (final category in categories) {
          variants.add({
            'scenario': scenario,
            'category': category,
            'per_100000': _percent(amounts.single),
          });
        }
      }
    } else {
      for (final s in applies) {
        restrict(
          s,
          'Aliquota differenziata con condizioni da verificare',
          categories: categories.isEmpty ? null : categories.toList(),
          excerpt: block,
        );
      }
    }
  }

  if (extent == null) {
    restrict(
      '*',
      'La sezione delle agevolazioni del prospetto non è riconoscibile',
    );
  } else {
    final end = RegExp(
      r'\s+Precisazioni\b',
      caseSensitive: false,
    ).firstMatch(text.substring(extent.end));
    final details = text
        .substring(
          extent.end,
          end == null ? text.length : extent.end + end.start,
        )
        .trim();
    if (!RegExp(
      r'^Nessuna esenzione presente\.?$',
      caseSensitive: false,
    ).hasMatch(details)) {
      final entries = details
          .split(RegExp(r'(?:^|\s)-\s+'))
          .where((s) => s.trim().isNotEmpty);
      if (entries.isEmpty || end == null)
        restrict('*', 'Elenco delle agevolazioni incompleto');
      for (final entry in entries) {
        final benefit = entry.toLowerCase();
        // The assessment only supports natural-person taxpayers.
        if (RegExp(
          r'^immobili di propriet[aà] di (?:onlus|enti del terzo settore)\b',
        ).hasMatch(benefit))
          continue;
        if (RegExp(r'comma\s+777,\s*lett\.\s*e\)').hasMatch(benefit)) {
          restrict(
            'loan',
            'Esenzione comunale per immobili concessi in comodato a enti',
            excerpt: entry,
          );
        } else if (RegExp(
          r'comma\s+86,\s*della legge n\.\s*549',
        ).hasMatch(benefit)) {
          for (final s in ['ordinary', 'productive_d']) {
            restrict(
              s,
              'Agevolazione per esercizi commerciali o artigianali interessati da cantieri',
              categories: s == 'ordinary'
                  ? ['C/1', 'C/3']
                  : ['D/1', 'D/7', 'D/8'],
              excerpt: entry,
            );
          }
        } else {
          restrict(
            '*',
            'Agevolazione comunale dal perimetro da verificare',
            excerpt: entry,
          );
        }
      }
    }
  }
  // An interpreted category-only rate remains usable when the unresolved
  // benefit concerns another type of premises.
  return {
    'rates': base,
    'variants': variants,
    'restrictions': restrictions,
    if (farmland != null)
      'farmland_territory': farmland[1]!.toLowerCase() == 'totalmente'
          ? 'entire'
          : 'partial',
  };
}

Json? unresolvedMefRule(Json data, String scenario, String category) {
  final rules = (data['restrictions'] as List? ?? []).cast<Json>();
  return rules
      .where(
        (r) =>
            (r['scenario'] == '*' || r['scenario'] == scenario) &&
            (r['categories'] == null ||
                (r['categories'] as List).contains(category)),
      )
      .firstOrNull;
}

String? unresolvedMef(Json data, String scenario, String category) =>
    unresolvedMefRule(data, scenario, category)?['reason'] as String?;

int? mefRate(Json data, String scenario, String category) {
  if (unresolvedMef(data, scenario, category) != null) return null;
  final variants = (data['variants'] as List? ?? [])
      .cast<Json>()
      .where((r) => r['scenario'] == scenario && r['category'] == category)
      .map((r) => r['per_100000'])
      .toSet();
  if (variants.length > 1) return null;
  if (variants.isNotEmpty) return variants.single as int;
  final rates = data['rates'] as Json?;
  return rates?[scenario] as int?;
}

Json? parseMefMinimum(String raw) {
  final text = _normalized(
    raw.replaceAllMapped(
      RegExp(
        r'^[ \t]*Art(?:\s*icolo|\.)[ \t]*(\d+)(?:[ \t]*[–—-][ \t]+[^\r\n]+|[ \t]*\.?[ \t]*)$',
        caseSensitive: false,
        multiLine: true,
      ),
      (m) => ' @@${m[1]}@@ ',
    ),
  );
  final clauses = RegExp(
    r"(?:non si (?:fa luogo|procede) al versamento(?: dell'imposta| del tributo)?(?: nel caso in cui)?|(?:il )?versamento(?: dell'imposta| in fase di riscossione volontaria)? non (?:è dovuto|deve essere (?:effettuato|eseguito))|non sono dovuti versamenti|l'imposta non (?:è (?:dovuta|versata)|deve essere versata|si versa))"
    r"\s+(?:(?:se|quando|qualora)\s+)?(?:(?:l'imposta|l'importo|l'ammontare|il tributo|essa|esso)\b[^.;:]{0,135}?\s+(?:sia|risulti|è)\s+)?"
    r"(pari o inferiore|inferiore o pari|uguale o inferiore|inferiore o uguale|inferiore)\s+ad?\s*(?:euro\s*|€\s*)?([0-9]+)(?:(?:\s*,\s*|\.)([0-9]{1,3}))?(?!\s*,\s*\d|\.\d|\d)\b",
    caseSensitive: false,
  );
  final values = <(int, bool, String), String>{};
  for (final clause in clauses.allMatches(text)) {
    final window = text.substring(
      clause.start,
      (clause.end + 180).clamp(0, text.length),
    );
    final annual = RegExp(
      r"\bannu(?:[oa]|i|ale|alità)\b|\bper l'anno\b|ammontare complessivo del debito tributario",
      caseSensitive: false,
    );
    final suffix = text.substring(
      clause.end,
      (clause.end + 180).clamp(0, text.length),
    );
    final immediateScope = RegExp(
      r'^\s*(?:(?:euro|€)\s*)?annui\b',
      caseSensitive: false,
    );
    final nextSentence = RegExp(
      r'^\s*(?:euro\s*)?\.\s*(?:tale importo|l\x27importo si intende)\b',
      caseSensitive: false,
    );
    if (!annual.hasMatch(clause[0]!) &&
        !immediateScope.hasMatch(suffix) &&
        !(nextSentence.hasMatch(suffix) && annual.hasMatch(suffix)))
      continue;
    final articles = RegExp(
      r'@@(\d+)@@',
    ).allMatches(text.substring(0, clause.start));
    final amount = int.tryParse(clause[2]!);
    final decimals = clause[3] ?? '';
    if (amount == null || amount > 10000 || decimals.length > 2) continue;
    values[(
      amount * 100 + int.parse(decimals.padRight(2, '0')),
      clause[1]!.toLowerCase() != 'inferiore',
      articles.lastOrNull?[1] ?? '',
    )] = window
        .split(RegExp(r'@@\d+@@'))
        .first
        .trim();
  }
  if (values.length != 1) return null;
  final (cents, inclusive, article) = values.keys.single;
  final defer = RegExp(
    r"(?:prima rata|acconto).{0,180}(?:importo minimo|soglia).{0,100}(?:può|puo) essere versat[oa].{0,60}saldo",
    caseSensitive: false,
  ).hasMatch(text);
  return {
    'minimum_cents': cents,
    'inclusive': inclusive ? 1 : 0,
    if (defer) 'defer_advance': 1,
    if (article.isNotEmpty) 'article': article,
    'excerpt': values.values.single,
  };
}
