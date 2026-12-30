import 'package:intl/intl.dart';

final _money = NumberFormat('#,##0', 'en_US');
final _dateTime = DateFormat('dd MMM yyyy  HH:mm');
final _time = DateFormat('HH:mm');

/// "UGX 12,500"
String ugx(num amount) => 'UGX ${_money.format(amount.round())}';

/// "12,500"
String plain(num amount) => _money.format(amount.round());

String whenText(int timestampMs, [String fallback = '']) {
  if (timestampMs <= 0) return fallback;
  return _dateTime.format(DateTime.fromMillisecondsSinceEpoch(timestampMs));
}

String clock(DateTime t) => _time.format(t);

/// Same rules as the portal and the old app, so the same number always maps to
/// the same record: +256XXXXXXXXX.
String normalizeUg(String raw) {
  final digits = raw.trim().replaceAll(RegExp(r'[^0-9+]'), '');
  if (digits.isEmpty) return '';
  if (digits.startsWith('+256')) return digits;
  if (digits.startsWith('256')) return '+$digits';
  if (digits.startsWith('0') && digits.length == 10) {
    return '+256${digits.substring(1)}';
  }
  if (digits.length == 9) return '+256$digits';
  return digits.startsWith('+') ? digits : '+$digits';
}

/// "+256 772 123 456" — easier to read back than an unbroken run of digits.
String prettyPhone(String phone) {
  final p = phone.replaceAll(RegExp(r'\s'), '');
  final m = RegExp(r'^\+?256(\d{3})(\d{3})(\d{3})$').firstMatch(p);
  if (m != null) return '+256 ${m[1]} ${m[2]} ${m[3]}';
  return phone;
}

/// Compares dotted versions number by number ("1.10.0" is newer than "1.9.0").
/// Returns <0 when [a] is older, 0 when equal, >0 when newer.
int compareVersions(String a, String b) {
  List<int> parts(String v) => v
      .split('+')
      .first
      .split('.')
      .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
      .toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final xi = i < x.length ? x[i] : 0;
    final yi = i < y.length ? y[i] : 0;
    if (xi != yi) return xi - yi;
  }
  return 0;
}

String initialsOf(String name) {
  final parts = name
      .trim()
      .split(RegExp(r'\s+'))
      .where((p) => p.isNotEmpty)
      .toList();
  if (parts.isEmpty) return '?';
  if (parts.length == 1) return parts.first.substring(0, 1).toUpperCase();
  return (parts.first.substring(0, 1) + parts.last.substring(0, 1))
      .toUpperCase();
}
