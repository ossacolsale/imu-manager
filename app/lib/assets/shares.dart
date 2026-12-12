import '../native/engine.dart';

class Share implements Comparable<Share> {
  factory Share(BigInt n, BigInt d) {
    final divisor = n.gcd(d);
    return Share._(n ~/ divisor, d ~/ divisor);
  }
  const Share._(this.n, this.d);
  factory Share.of(Json title) => Share(
    BigInt.from(title['numerator'] as int),
    BigInt.from(title['denominator'] as int),
  );
  static final zero = Share(BigInt.zero, BigInt.one);
  static final one = Share(BigInt.one, BigInt.one);
  final BigInt n, d;
  Share operator +(Share other) =>
      Share(n * other.d + d * other.n, d * other.d);
  Share operator -(Share other) =>
      Share(n * other.d - d * other.n, d * other.d);
  @override
  int compareTo(Share other) => (n * other.d).compareTo(other.n * d);
  String? get percentage {
    final scaled = n * BigInt.from(100000000);
    if (scaled.remainder(d) != BigInt.zero) return null;
    final units = (scaled ~/ d).toInt();
    final remainder = (units % 1000000)
        .toString()
        .padLeft(6, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${units ~/ 1000000}${remainder.isEmpty ? '' : ',$remainder'}';
  }

  String get label => percentage == null ? '$n/$d' : '${percentage!}%';
}

bool overlaps(Json a, Json b) =>
    (a['valid_to'] == null ||
        (a['valid_to'] as String).compareTo(b['valid_from'] as String) > 0) &&
    (b['valid_to'] == null ||
        (b['valid_to'] as String).compareTo(a['valid_from'] as String) > 0);

bool activeOn(Json row, String date) =>
    (row['valid_from'] as String).compareTo(date) <= 0 &&
    (row['valid_to'] == null ||
        (row['valid_to'] as String).compareTo(date) > 0);

String? complementOf(String? right) => switch (right) {
  'bare' => 'usufruct',
  'usufruct' => 'bare',
  _ => null,
};
