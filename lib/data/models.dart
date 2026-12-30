import 'package:flutter/material.dart';

/// Every transaction belongs to exactly one category.
enum Cat {
  food,
  transport,
  housing,
  bills,
  insurance,
  entertainment,
  personal,
  health,
  education,
  shopping,
  savings,
  family,
  debt,
  cash,
  people,
  other,
  charges,
  income,
  received,
  transfer,
}

enum TxnType { income, spending, charge, transfer }

extension CatX on Cat {
  TxnType get type => switch (this) {
        Cat.income || Cat.received => TxnType.income,
        Cat.charges => TxnType.charge,
        Cat.transfer => TxnType.transfer,
        _ => TxnType.spending,
      };

  bool get isOutflow => type == TxnType.spending || type == TxnType.charge;

  String get label => const {
        Cat.food: 'Food',
        Cat.transport: 'Transport',
        Cat.housing: 'Housing',
        Cat.bills: 'Bills',
        Cat.insurance: 'Insurance',
        Cat.entertainment: 'Entertainment',
        Cat.personal: 'Personal',
        Cat.health: 'Health',
        Cat.education: 'Education',
        Cat.shopping: 'Shopping',
        Cat.savings: 'Savings',
        Cat.family: 'Family',
        Cat.debt: 'Debt & loans',
        Cat.cash: 'Cash',
        Cat.people: 'Sent to people',
        Cat.other: 'Other',
        Cat.charges: 'Bank charges',
        Cat.income: 'Income',
        Cat.received: 'From people',
        Cat.transfer: 'Transfer',
      }[this]!;

  IconData get icon => const {
        Cat.food: Icons.shopping_basket_outlined,
        Cat.transport: Icons.directions_car_outlined,
        Cat.housing: Icons.home_outlined,
        Cat.bills: Icons.receipt_long_outlined,
        Cat.insurance: Icons.shield_outlined,
        Cat.entertainment: Icons.music_note_outlined,
        Cat.personal: Icons.face_outlined,
        Cat.health: Icons.favorite_border,
        Cat.education: Icons.school_outlined,
        Cat.shopping: Icons.checkroom_outlined,
        Cat.savings: Icons.savings_outlined,
        Cat.family: Icons.family_restroom_outlined,
        Cat.debt: Icons.credit_card_outlined,
        Cat.cash: Icons.local_atm_outlined,
        Cat.people: Icons.people_outline,
        Cat.other: Icons.more_horiz,
        Cat.charges: Icons.account_balance_outlined,
        Cat.income: Icons.south_west,
        Cat.received: Icons.call_received,
        Cat.transfer: Icons.swap_horiz,
      }[this]!;

  Color get color => const {
        Cat.food: Color(0xFF7ED6A5),
        Cat.transport: Color(0xFFA9A3F0),
        Cat.housing: Color(0xFF8FB8DE),
        Cat.bills: Color(0xFF8CC7F0),
        Cat.insurance: Color(0xFF7FC8C0),
        Cat.entertainment: Color(0xFFF2A0C0),
        Cat.personal: Color(0xFFE6A8E0),
        Cat.health: Color(0xFFF2D56E),
        Cat.education: Color(0xFFB5D77A),
        Cat.shopping: Color(0xFFF5B88A),
        Cat.savings: Color(0xFF5FBF9A),
        Cat.family: Color(0xFFF0B6A0),
        Cat.debt: Color(0xFFD99AA0),
        Cat.cash: Color(0xFF9ED0C8),
        Cat.people: Color(0xFFC9B3E6),
        Cat.other: Color(0xFFB8C2D0),
        Cat.charges: Color(0xFFE8857A),
        Cat.income: Color(0xFF2E9E6B),
        Cat.received: Color(0xFF7CC4A0),
        Cat.transfer: Color(0xFF9AA8B8),
      }[this]!;
}

Cat? catFromName(String n) {
  for (final c in Cat.values) {
    if (c.name == n) return c;
  }
  return null;
}

const kNoDescription = 'Bank entry (no description)';

/// Text of a row rebuilt from a gap in the running balance: the amount is
/// known, what it was for is not.
const kUnreadLine = 'Unread line (check your statement)';

enum CatSource { rule, model, user, none }

/// A virtual sub-transaction created when you split a cash withdrawal.
class CashSplit {
  final String id;
  final Cat cat;
  final String sub;
  final double amount; // positive number
  const CashSplit({required this.cat, required this.sub, required this.amount, this.id = ''});

  Map<String, dynamic> toJson() => {'id': id, 'cat': cat.name, 'sub': sub, 'amount': amount};

  factory CashSplit.fromJson(Map<String, dynamic> j) => CashSplit(
        id: j['id'] as String? ?? '',
        cat: catFromName(j['cat'] as String? ?? 'other') ?? Cat.other,
        sub: j['sub'] as String? ?? '',
        amount: (j['amount'] as num?)?.toDouble() ?? 0,
      );

  /// Converts this split into a virtual transaction for the dashboard math.
  Txn toTxn(Txn parent) => Txn(
        parent.name,
        cat,
        sub,
        parent.date,
        -amount, // Negative because it's an expense
        raw: parent.raw,
        source: CatSource.user,
        fee: 0,
        flagged: false,
      );
}

class Txn {
  final String? id;
  final double fee;
  final double? balance;
  final bool flagged;
  final String name;
  final Cat cat;
  final String sub;
  final DateTime date;
  final double amount; // negative = expense
  final String raw;
  final CatSource source;
  final double confidence;
  final List<CashSplit>? splits;

  const Txn(this.name, this.cat, this.sub, this.date, this.amount,
      {this.id,
      this.raw = '',
      this.source = CatSource.rule,
      this.confidence = 1,
      this.fee = 0,
      this.balance,
      this.flagged = false,
      this.splits});

  bool get isIncome => amount > 0;
  TxnType get type => cat.type;

  String get text => raw.isEmpty ? name : raw;

  Txn withCategory(Cat cat, String sub, CatSource source, [double confidence = 1]) =>
      Txn(name, cat, sub, date, amount,
          id: id, raw: raw, source: source, confidence: confidence, fee: fee, balance: balance, flagged: flagged, splits: splits);

  Txn copyWith({Cat? cat, String? sub, CatSource? source, double? confidence, List<CashSplit>? splits}) =>
      Txn(name, cat ?? this.cat, sub ?? this.sub, date, amount,
          id: id, raw: raw, source: source ?? this.source, confidence: confidence ?? this.confidence, fee: fee, balance: balance, flagged: flagged, splits: splits ?? this.splits);
}

String pula(double v, {bool sign = false, bool decimals = true}) {
  final s = v.abs().toStringAsFixed(decimals ? 2 : 0).split('.');
  final whole = s[0].replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  final prefix = v < 0 ? '-' : (sign ? '+' : '');
  return '${prefix}P $whole${decimals ? '.${s[1]}' : ''}';
}

const _monthsShort = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
const _monthsLong = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

String shortDate(DateTime d) => '${d.day} ${_monthsShort[d.month - 1]}';
String monthShort(DateTime d) => _monthsShort[d.month - 1];
String monthYear(DateTime d) => '${_monthsLong[d.month - 1]} ${d.year}';
String monthLong(DateTime d) => _monthsLong[d.month - 1];