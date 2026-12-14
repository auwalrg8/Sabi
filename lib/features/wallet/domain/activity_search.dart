/// Offline Activity search over local data only: the payment's note, the
/// verified payee name saved at send time, the shown title and the amount.
library;

/// True when [query] matches a payment. Empty queries match everything.
bool activityMatchesQuery({
  required String query,
  required String title,
  required int amountSats,
  String description = '',
  String? payeeName,
}) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return true;
  final digits = q.replaceAll(RegExp(r'[,\s]'), '');
  if (digits.isNotEmpty &&
      RegExp(r'^\d+$').hasMatch(digits) &&
      amountSats.toString().contains(digits)) {
    return true;
  }
  return [title, description, payeeName ?? '']
      .any((field) => field.toLowerCase().contains(q));
}
