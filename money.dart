const _bnDigits = ['০', '১', '২', '৩', '৪', '৫', '৬', '৭', '৮', '৯'];

/// '123' -> '১২৩' (শুধু bn হলে)
String digits(String s, String lang) => lang == 'bn'
    ? s.replaceAllMapped(RegExp(r'[0-9]'), (m) => _bnDigits[int.parse(m[0]!)])
    : s;

/// Bangla সংখ্যা ইনপুট -> ASCII (OTP/ফোন নম্বরের জন্য)
String toAsciiDigits(String s) {
  var out = s;
  for (var i = 0; i < 10; i++) {
    out = out.replaceAll(_bnDigits[i], '$i');
  }
  return out;
}

String _lakhGroup(int n) {
  final s = n.toString();
  if (s.length <= 3) return s;
  final last3 = s.substring(s.length - 3);
  var rest = s.substring(0, s.length - 3);
  final parts = <String>[];
  while (rest.length > 2) {
    parts.insert(0, rest.substring(rest.length - 2));
    rest = rest.substring(0, rest.length - 2);
  }
  if (rest.isNotEmpty) parts.insert(0, rest);
  return '${parts.join(',')},$last3';
}

/// 1234500 paisa -> ৳12,345 ; 1234550 -> ৳12,345.50 (লাখ-কোটি grouping)
String taka(int paisa, String lang) {
  final neg = paisa < 0;
  final a = paisa.abs();
  final p = a % 100;
  final body = _lakhGroup(a ~/ 100) + (p == 0 ? '' : '.${p.toString().padLeft(2, '0')}');
  return digits('${neg ? '-' : ''}৳$body', lang);
}

/// 30500 milli-meal -> 30.5
String meals(int milli, String lang) {
  final v = milli / 1000;
  final s = v == v.roundToDouble() ? v.toInt().toString() : v.toStringAsFixed(1);
  return digits(s, lang);
}

String ymd(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
