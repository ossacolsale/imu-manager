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
  void restrict(String scenario, String reason, [List<String>? categories]) {
    restrictions.add({
      'scenario': scenario,
      'reason': reason,
      if (categories != null) 'categories': categories,
    });
  }

  final header = listing.substring(0, lastBaseEnd);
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
    for (final s in ['ordinary', 'agreed_rent', 'free_rent', 'loan']) {
      restrict(s, 'Assimilazione comunale per anziani o disabili', [
        for (final n in [1, 2, 3, 4, 5, 6, 7, 8, 9, 11]) 'A/$n',
      ]);
    }
  }

  final labels = RegExp(
    r'Fabbricati appartenenti al gruppo\s+catastale D\b|Altri fabbricati\b|Terreni agricoli\b|Aree fabbricabili\b|Fabbricati rurali\b|Abitazione principale di categoria catastale\b',
    caseSensitive: false,
  );
  final additional = listing.substring(lastBaseEnd).trim();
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
    if (heading.startsWith('altri') &&
        block.toLowerCase().contains('tipo contratto:')) {
      final lower = block.toLowerCase();
      if (lower.contains('locazione a canone libero')) {
        applies = ['free_rent'];
      } else if (lower.contains('n.431/1998') ||
          lower.contains('n. 431/1998')) {
        applies = ['agreed_rent'];
      } else if (lower.contains('tipo contratto: comodato')) {
        applies = ['loan'];
      }
    }
    final categoryMatches = RegExp(
      r'(?:^|\s)-\s*([A-E]/[0-9]{1,2})\b',
      caseSensitive: false,
    ).allMatches(block).map((m) => m[1]!.toUpperCase()).toSet();
    final categoryHeader = RegExp(
      r'Categoria catastale\s*:',
      caseSensitive: false,
    ).allMatches(block).length;
    final categoryOnly =
        applies.length == 1 &&
        applies.single == 'productive_d' &&
        RegExp(
          r'^Fabbricati appartenenti al gruppo catastale D\s+Categoria catastale:\s*-\s*D/3\s+Teatri, cinematografi, sale per concerti e spettacoli e simili\s*\(con fine di lucro\)\s+' +
              _number +
              r'$',
          caseSensitive: false,
        ).hasMatch(block.trim());
    final amounts = RegExp(_number).allMatches(block).toList();
    if (categoryOnly &&
        amounts.length == 1 &&
        _inBounds(applies.single, _percent(amounts.single))) {
      variants.add({
        'scenario': 'productive_d',
        'category': 'D/3',
        'per_100000': _percent(amounts.single),
      });
    } else {
      for (final s in applies) {
        restrict(
          s,
          'Aliquota differenziata con condizioni da verificare',
          categoryHeader == 1 && categoryMatches.isNotEmpty
              ? categoryMatches.toList()
              : null,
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
        if (benefit.startsWith(
          'immobili di proprietà di onlus o enti del terzo settore',
        ))
          continue;
        if (benefit.startsWith('immobili dati in comodato gratuito')) {
          restrict(
            'loan',
            'Esenzione comunale per immobili concessi in comodato a enti',
          );
        } else if (benefit.startsWith(
              'esercizi commerciali e artigianali situati in zone precluse al traffico',
            ) &&
            benefit.contains('opere pubbliche')) {
          for (final s in ['ordinary', 'productive_d']) {
            restrict(
              s,
              'Agevolazione per esercizi commerciali o artigianali interessati da cantieri',
              s == 'ordinary' ? ['C/1', 'C/3'] : ['D/8'],
            );
          }
        } else {
          restrict('*', 'Agevolazione comunale dal perimetro da verificare');
        }
      }
    }
  }
  // An interpreted category-only rate remains usable when the unresolved
  // benefit concerns another type of premises.
  return {'rates': base, 'variants': variants, 'restrictions': restrictions};
}

String? unresolvedMef(Json data, String scenario, String category) {
  final rules = (data['restrictions'] as List? ?? []).cast<Json>();
  return rules
          .where(
            (r) =>
                (r['scenario'] == '*' || r['scenario'] == scenario) &&
                (r['categories'] == null ||
                    (r['categories'] as List).contains(category)),
          )
          .firstOrNull?['reason']
      as String?;
}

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
        r'^\s*Art(?:\s*icolo|\.)\s*(\d+)\s*\.',
        caseSensitive: false,
        multiLine: true,
      ),
      (m) => ' @@${m[1]}@@ ',
    ),
  );
  final clauses = RegExp(
    r"(?:non si fa luogo al versamento(?: del tributo)?(?: nel caso in cui)?|(?:il )?versamento (?:dell'imposta )?non (?:è dovuto|deve essere (?:effettuato|eseguito))|l'imposta non (?:è dovuta|si versa))\s+(?:(?:se|quando|qualora)\s+)?(?:l'imposta (?:dovuta|annua|annuale)\s+(?:sia|risulti|è)\s+)?(pari o inferiore|inferiore o pari|uguale o inferiore|inferiore)\s+(?:ad?|a)\s*(?:euro\s*|€\s*)?([0-9]+)(?:[,.]([0-9]{1,2}))?\b",
    caseSensitive: false,
  );
  final values = <(int, bool, String)>{};
  for (final clause in clauses.allMatches(text)) {
    final window = text.substring(
      clause.start,
      (clause.end + 270).clamp(0, text.length),
    );
    if (!RegExp(
      r"annuale|annuo|ammontare complessivo del debito tributario|complessivamente dovuta",
      caseSensitive: false,
    ).hasMatch(window))
      continue;
    final articles = RegExp(
      r'@@(\d+)@@',
    ).allMatches(text.substring(0, clause.start));
    final amount = int.tryParse(clause[2]!);
    if (amount == null || amount > 10000) continue;
    values.add((
      amount * 100 + int.parse((clause[3] ?? '').padRight(2, '0')),
      clause[1]!.toLowerCase() != 'inferiore',
      articles.lastOrNull?[1] ?? '',
    ));
  }
  if (values.length != 1) return null;
  final (cents, inclusive, article) = values.single;
  final defer = RegExp(
    r"(?:prima rata|acconto).{0,180}(?:importo minimo|soglia).{0,100}(?:può|puo) essere versat[oa].{0,60}saldo",
    caseSensitive: false,
  ).hasMatch(text);
  return {
    'minimum_cents': cents,
    'inclusive': inclusive ? 1 : 0,
    if (defer) 'defer_advance': 1,
    if (article.isNotEmpty) 'article': article,
  };
}
