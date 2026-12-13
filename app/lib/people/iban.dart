String normalizedIban(String raw) =>
    raw.replaceAll(RegExp(r'\s+'), '').toUpperCase();

bool validIban(String raw) {
  final iban = normalizedIban(raw);
  if (!RegExp(r'^[A-Z]{2}[0-9]{2}[A-Z0-9]{11,30}$').hasMatch(iban))
    return false;
  final check = int.parse(iban.substring(2, 4));
  if (check < 2 || check > 98) return false;
  final format = _bbanFormats[iban.substring(0, 2)];
  if (format == null || !format.hasMatch(iban.substring(4))) return false;
  var remainder = 0;
  for (final c in (iban.substring(4) + iban.substring(0, 4)).codeUnits) {
    remainder = c >= 65
        ? (remainder * 100 + c - 55) % 97
        : (remainder * 10 + c - 48) % 97;
  }
  return remainder == 1;
}

// SWIFT national structures from schwifty 2026.11.3 (MIT), compacted to
// fixed-length BBAN patterns. See docs/F24-ATTRIBUTION.md.
const _registry = {
  'AD': '4n4n12c',
  'AE': '3n16n',
  'AL': '8n16c',
  'AT': '5n11n',
  'AX': '3n11n',
  'AZ': '4a20c',
  'BA': '3n3n8n2n',
  'BE': '3n7n2n',
  'BG': '4a4n2n8c',
  'BH': '4a14c',
  'BI': '5n5n11n2n',
  'BL': '5n5n11c2n',
  'BR': '8c5n10n1c1c',
  'BY': '4c4n16c',
  'CH': '5n12c',
  'CR': '4n14n',
  'CY': '3n5n16c',
  'CZ': '4n16n',
  'DE': '8n10n',
  'DJ': '5n5n11n2n',
  'DK': '4n9n1n',
  'DO': '4c20n',
  'EE': '2n14n',
  'EG': '4n4n17n',
  'ES': '4n4n1n1n10n',
  'FI': '3n11n',
  'FK': '2a12n',
  'FO': '4n9n1n',
  'FR': '5n5n11c2n',
  'GB': '4a6n8n',
  'GE': '2a16n',
  'GF': '5n5n11c2n',
  'GG': '4a6n8n',
  'GI': '4a15c',
  'GL': '4n9n1n',
  'GP': '5n5n11c2n',
  'GR': '3n4n16c',
  'GT': '4c20c',
  'HN': '4a20n',
  'HR': '7n10n',
  'HU': '3n4n1n15n1n',
  'IE': '4a6n8n',
  'IL': '3n3n13n',
  'IM': '4a6n8n',
  'IQ': '4a3n12n',
  'IS': '4n2n6n10n',
  'IT': '1a5n5n12c',
  'JE': '4a6n8n',
  'JO': '4a4n18c',
  'KW': '4a22c',
  'KZ': '3n13c',
  'LB': '4n20c',
  'LC': '4a24c',
  'LI': '5n12c',
  'LT': '5n11n',
  'LU': '3n13c',
  'LV': '4a13c',
  'LY': '3n3n15n',
  'MC': '5n5n11c2n',
  'MD': '2c18c',
  'ME': '3n13n2n',
  'MF': '5n5n11c2n',
  'MK': '3n10c2n',
  'MN': '4n12n',
  'MQ': '5n5n11c2n',
  'MR': '5n5n11n2n',
  'MT': '4a5n18c',
  'MU': '4a2n2n12n3n3a',
  'NC': '5n5n11c2n',
  'NI': '4a20n',
  'NL': '4a10n',
  'NO': '4n6n1n',
  'OM': '3n16c',
  'PF': '5n5n11c2n',
  'PK': '4a16c',
  'PL': '8n16n',
  'PM': '5n5n11c2n',
  'PS': '4a21c',
  'PT': '4n4n11n2n',
  'QA': '4a21c',
  'RE': '5n5n11c2n',
  'RO': '4a16c',
  'RS': '3n13n2n',
  'RU': '9n5n15c',
  'SA': '2n18c',
  'SC': '4a2n2n16n3a',
  'SD': '2n12n',
  'SE': '3n16n1n',
  'SI': '5n8n2n',
  'SK': '4n6n10n',
  'SM': '1a5n5n12c',
  'SO': '4n3n12n',
  'ST': '4n4n11n2n',
  'SV': '4a20n',
  'TF': '5n5n11c2n',
  'TL': '3n14n2n',
  'TN': '2n3n13n2n',
  'TR': '5n1n16c',
  'UA': '6n19c',
  'VA': '3n15n',
  'VG': '4a16n',
  'WF': '5n5n11c2n',
  'XK': '4n10n2n',
  'YE': '4a4n18c',
  'YT': '5n5n11c2n',
};
final _bbanFormats = _registry.map((country, raw) {
  const ranges = {'n': '[0-9]', 'a': '[A-Z]', 'c': '[A-Z0-9]'};
  final parts = RegExp(r'(\d+)([nac])').allMatches(raw);
  final pattern = parts.map((p) => "${ranges[p[2]]}{${p[1]}}").join();
  return MapEntry(country, RegExp('^$pattern\$'));
});
