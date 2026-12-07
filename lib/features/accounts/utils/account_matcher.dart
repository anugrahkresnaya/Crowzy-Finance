import '../../../data/models/account_model.dart';
import '../../../data/models/account_type.dart';

/// The accounts a name from a chat message may mean, among the active ones
/// (not archived, not deleted), oldest first as the app lists them.
///
/// An exact name (ignoring case) wins; then a name that contains the hint or is
/// contained in it ("bca" finds "BCA Tahapan", "my bca account" finds "BCA");
/// then the type ("cash", "tunai", "bank", "e-wallet"). With no hint, or
/// nothing that fits, every active account is a candidate, for the user to
/// choose from.
List<AccountModel> matchAccounts(String? hint, List<AccountModel> accounts) {
  final active = accounts.where((a) => !a.isDeleted && !a.isArchived).toList();
  final wanted = hint?.trim().toLowerCase() ?? '';
  if (wanted.isEmpty) return active;

  String norm(String name) => name.trim().toLowerCase();

  final exact = active.where((a) => norm(a.name) == wanted).toList();
  if (exact.isNotEmpty) return exact;

  final partial = active.where((a) {
    final name = norm(a.name);
    return name.isNotEmpty && (name.contains(wanted) || wanted.contains(name));
  }).toList();
  if (partial.isNotEmpty) return partial;

  final type = _typeFor(wanted);
  if (type != null) {
    final byType = active.where((a) => a.type == type).toList();
    if (byType.isNotEmpty) return byType;
  }

  return active;
}

AccountType? _typeFor(String hint) {
  bool says(List<String> words) => words.any(hint.contains);
  if (says(['e-wallet', 'ewallet', 'e wallet', 'dompet digital'])) return AccountType.ewallet;
  if (says(['cash', 'tunai', 'wallet', 'dompet'])) return AccountType.cash;
  if (says(['bank', 'rekening'])) return AccountType.bank;
  return null;
}
