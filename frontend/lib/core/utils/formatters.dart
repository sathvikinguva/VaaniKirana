import 'package:intl/intl.dart';

final _rupee = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
final _dateTime = DateFormat('d MMM yyyy, h:mm a');

/// Parse a decimal value sent by the API (serialised as a string) for display.
num? parseNum(Object? v) {
  if (v == null) return null;
  if (v is num) return v;
  return num.tryParse(v.toString());
}

String formatMoney(num? v) => v == null ? 'Price TBC' : _rupee.format(v);

String formatQty(num v) {
  if (v == v.roundToDouble()) return v.toInt().toString();
  return v.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '').replaceFirst(RegExp(r'\.$'), '');
}

String formatDateTime(DateTime d) => _dateTime.format(d.toLocal());
