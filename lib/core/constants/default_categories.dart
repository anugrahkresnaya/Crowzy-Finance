import '../../data/models/category_model.dart';
import '../../data/models/transaction_type.dart';

/// Fixed IDs so these rows line up with the same fixed UUIDs seeded into the
/// `categories` table on Supabase (see the hand-off SQL) — this lets local
/// seeding and remote sync merge into the same rows instead of duplicating.
class DefaultCategories {
  DefaultCategories._();

  /// The two global categories that tag the legs of an account-to-account
  /// transfer: an income on the destination, an expense on the source. They
  /// match the rows on the server, and are never offered as an ordinary
  /// category.
  static const transferInId = '00000000-0000-4000-8000-000000000013';
  static const transferOutId = '00000000-0000-4000-8000-000000000014';

  static bool isTransferCategory(String id) => id == transferInId || id == transferOutId;

  /// The two global categories that tag a balance correction (the entry that
  /// closes the gap when an account's real balance differs from the app's): an
  /// income when the real balance is higher, an expense when it is lower. Like
  /// the transfer categories they match server rows and are never offered as an
  /// ordinary category.
  static const correctionInId = '00000000-0000-4000-8000-000000000015';
  static const correctionOutId = '00000000-0000-4000-8000-000000000016';

  static bool isCorrectionCategory(String id) => id == correctionInId || id == correctionOutId;

  /// Categories only the app itself files things under.
  static bool isSystemCategory(String id) => isTransferCategory(id) || isCorrectionCategory(id);

  static const _defaults = <(String id, String name, String icon, TransactionType type)>[
    ('00000000-0000-4000-8000-000000000001', 'Salary', 'work', TransactionType.income),
    ('00000000-0000-4000-8000-000000000002', 'Business', 'store', TransactionType.income),
    ('00000000-0000-4000-8000-000000000003', 'Gift', 'card_giftcard', TransactionType.income),
    ('00000000-0000-4000-8000-000000000004', 'Other Income', 'attach_money', TransactionType.income),
    ('00000000-0000-4000-8000-000000000005', 'Food', 'restaurant', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000006', 'Transport', 'directions_car', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000007', 'Shopping', 'shopping_bag', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000008', 'Bills', 'receipt_long', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000009', 'Entertainment', 'movie', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000010', 'Health', 'local_hospital', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000011', 'Education', 'school', TransactionType.expense),
    ('00000000-0000-4000-8000-000000000012', 'Other Expense', 'category', TransactionType.expense),
    (transferInId, 'Transfer In', 'swap_horiz', TransactionType.income),
    (transferOutId, 'Transfer Out', 'swap_horiz', TransactionType.expense),
    (correctionInId, 'Balance correction', 'check', TransactionType.income),
    (correctionOutId, 'Balance correction', 'check', TransactionType.expense),
  ];

  /// The defaults whose ids are not in [existingIds], so a default added in a
  /// later version also reaches installs whose box was seeded long ago.
  static List<CategoryModel> missingFrom(Iterable<String> existingIds) {
    final have = existingIds.toSet();
    return build().where((category) => !have.contains(category.id)).toList();
  }

  static List<CategoryModel> build() {
    final now = DateTime.now();
    return _defaults
        .map(
          (entry) => CategoryModel(
            id: entry.$1,
            userId: null,
            name: entry.$2,
            icon: entry.$3,
            type: entry.$4,
            createdAt: now,
            updatedAt: now,
          ),
        )
        .toList();
  }
}
