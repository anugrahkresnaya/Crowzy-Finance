import 'package:crowzy_finance/data/models/account_model.dart';
import 'package:crowzy_finance/data/models/account_type.dart';
import 'package:crowzy_finance/features/accounts/utils/account_matcher.dart';
import 'package:flutter_test/flutter_test.dart';

AccountModel _account(
  String name,
  AccountType type, {
  bool archived = false,
  bool deleted = false,
}) => AccountModel(
  id: name,
  userId: 'u1',
  name: name,
  type: type,
  isArchived: archived,
  isDeleted: deleted,
  createdAt: DateTime(2026),
  updatedAt: DateTime(2026),
);

void main() {
  final accounts = [
    _account('BCA', AccountType.bank),
    _account('BCA Tahapan', AccountType.bank),
    _account('DANA', AccountType.ewallet),
    _account('Dompet', AccountType.cash),
    _account('Old BNI', AccountType.bank, archived: true),
    _account('Gone', AccountType.cash, deleted: true),
  ];

  List<String> names(String? hint) => matchAccounts(hint, accounts).map((a) => a.name).toList();

  test('an exact name wins, ignoring case', () {
    expect(names('bca'), ['BCA']);
    expect(names(' DANA '), ['DANA']);
  });

  test('a partial name finds the accounts it fits, either way round', () {
    expect(names('tahapan'), ['BCA Tahapan']);
    expect(names('my dana account'), ['DANA']);
  });

  test('a type word finds the accounts of that type', () {
    expect(names('cash'), ['Dompet']);
    expect(names('uang tunai'), ['Dompet']);
    expect(names('e-wallet'), ['DANA']);
    expect(names('my bank'), ['BCA', 'BCA Tahapan']);
  });

  test('archived and deleted accounts are never offered', () {
    expect(names('bni'), ['BCA', 'BCA Tahapan', 'DANA', 'Dompet']);
    expect(names('gone'), ['BCA', 'BCA Tahapan', 'DANA', 'Dompet']);
  });

  test('no hint, or nothing that fits, offers every active account to choose from', () {
    expect(names(null), ['BCA', 'BCA Tahapan', 'DANA', 'Dompet']);
    expect(names(''), ['BCA', 'BCA Tahapan', 'DANA', 'Dompet']);
    expect(names('mandiri'), ['BCA', 'BCA Tahapan', 'DANA', 'Dompet']);
  });

  test('with no accounts there is nothing to offer', () {
    expect(matchAccounts('bca', const []), isEmpty);
  });
}
