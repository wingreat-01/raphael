import '../tools/util/day_range.dart';

/// Spending categories, in the order shown.
const expenseCategories = [
  'Food',
  'Transport',
  'Groceries',
  'Bills',
  'Load & Internet',
  'Shopping',
  'Health',
  'Personal care',
  'Entertainment',
  'Education',
  'Others',
];

const _keywords = <String, List<String>>{
  'Transport': [
    'gas', 'gasoline', 'fuel', 'petrol', 'diesel', 'fare', 'jeep', 'jeepney', 'tricycle',
    'trike', 'grab', 'taxi', 'bus', 'parking', 'toll', 'angkas', 'joyride', 'mrt', 'lrt',
    'ferry', 'plane', 'flight', 'oil change', 'motor', 'motorcycle', 'tire', 'tires',
    'car wash', 'carwash', 'registration', 'lto',
  ],
  'Food': [
    'food', 'lunch', 'dinner', 'breakfast', 'meal', 'snack', 'snacks', 'merienda', 'coffee',
    'milk tea', 'milktea', 'restaurant', 'jollibee', 'mcdo', 'mcdonalds', 'kfc', 'pizza',
    'burger', 'chicken', 'eat', 'ate', 'drinks', 'beer', 'foodpanda', 'grabfood', 'carinderia',
  ],
  'Groceries': ['grocery', 'groceries', 'supermarket', 'palengke', 'market', 'rice', 'eggs', 'sari-sari'],
  'Bills': [
    'electricity', 'electric', 'meralco', 'veco', 'water', 'rent', 'bill', 'bills', 'insurance',
    'loan', 'amortization', 'association dues', 'dues',
  ],
  'Load & Internet': ['load', 'globe', 'smart', 'tnt', 'dito', 'internet', 'wifi', 'pldt', 'converge', 'data', 'promo'],
  'Shopping': ['clothes', 'shirt', 'shoes', 'shopee', 'lazada', 'gadget', 'phone case', 'bag', 'watch', 'shopping'],
  'Health': ['medicine', 'meds', 'pharmacy', 'mercury', 'doctor', 'hospital', 'checkup', 'check-up', 'vitamins', 'dentist', 'lab'],
  'Personal care': ['haircut', 'barber', 'salon', 'shampoo', 'soap', 'toothpaste', 'lotion', 'toiletries'],
  'Entertainment': ['movie', 'movies', 'cinema', 'netflix', 'spotify', 'youtube premium', 'game', 'games', 'concert'],
  'Education': ['tuition', 'school', 'books', 'book', 'course', 'seminar', 'training'],
};

/// Picks a category from what the money was for ("gasoline" -> Transport).
String categorize(String what) {
  final t = ' ${what.toLowerCase().replaceAll(RegExp(r'[^a-z0-9& -]'), ' ')} ';
  for (final e in _keywords.entries) {
    for (final k in e.value) {
      if (t.contains(' $k ') || t.contains(' ${k}s ')) return e.key;
    }
  }
  return 'Others';
}

/// The user's category name matched to a known one ("transportation" ->
/// Transport), or null.
String? knownCategory(String? name) {
  final n = (name ?? '').toLowerCase().trim();
  if (n.isEmpty) return null;
  for (final c in expenseCategories) {
    final l = c.toLowerCase();
    if (n == l || n.startsWith(l) || l.startsWith(n)) return c;
  }
  if (RegExp(r'^(utilit|electric|water|rent)').hasMatch(n)) return 'Bills';
  if (RegExp(r'^(internet|mobile|phone|load)').hasMatch(n)) return 'Load & Internet';
  if (RegExp(r'^(medical|medicine)').hasMatch(n)) return 'Health';
  if (RegExp(r'^(fun|leisure)').hasMatch(n)) return 'Entertainment';
  if (RegExp(r'^(fuel|gas)').hasMatch(n)) return 'Transport';
  return null;
}

/// "250", "1,500", "₱250.50", "PHP 300", "2k", "1.5k" -> centavos.
int? parseAmountCents(String text) {
  final m = RegExp(r'(\d[\d,]*(?:\.\d+)?)\s*(k)?\b', caseSensitive: false)
      .firstMatch(text.replaceAll('₱', ' '));
  if (m == null) return null;
  var v = double.tryParse(m[1]!.replaceAll(',', ''));
  if (v == null) return null;
  if (m[2] != null) v *= 1000;
  final cents = (v * 100).round();
  return cents > 0 ? cents : null;
}

/// All amounts in a message, in centavos (to check the AI did not invent one).
Set<int> amountsIn(String message) => {
      for (final m in RegExp(r'(\d[\d,]*(?:\.\d+)?)\s*(k)?\b', caseSensitive: false)
          .allMatches(message.replaceAll('₱', ' ')))
        ?parseAmountCents(m[0]!),
    };

/// ₱1,500 / ₱250.50
String pesos(int cents) {
  final whole = cents ~/ 100, frac = cents % 100;
  final digits = whole.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+$)'), (_) => ',');
  return frac == 0 ? '₱$digits' : '₱$digits.${frac.toString().padLeft(2, '0')}';
}

const _months = {
  'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
  'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
};
const _monthNames = [
  '', 'January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December',
];

/// A spending period: "today", "this week", "October", "last month",
/// "this year", "Nov 10". Defaults to this month.
DayRange spendingPeriod(String? phrase, DateTime now) {
  final p = (phrase ?? '').toLowerCase().trim().replaceAll(RegExp(r'^(for|in|during|on)\s+'), '');
  if (p.isEmpty || p == 'month' || p == 'monthly') {
    return DayRange(DateTime(now.year, now.month), DateTime(now.year, now.month + 1), 'This month');
  }
  if (p == 'this year' || p == 'year' || p == 'yearly') {
    return DayRange(DateTime(now.year), DateTime(now.year + 1), 'This year');
  }
  if (p == 'last year') return DayRange(DateTime(now.year - 1), DateTime(now.year), 'Last year');
  final mm = RegExp(r'^([a-z]{3})[a-z]*\.?(?:\s+(\d{4}))?$').firstMatch(p);
  if (mm != null && _months.containsKey(mm[1])) {
    final month = _months[mm[1]]!;
    var year = mm[2] == null ? now.year : int.parse(mm[2]!);
    if (mm[2] == null && month > now.month) year--; // "December" in November = last year
    return DayRange(DateTime(year, month), DateTime(year, month + 1),
        '${_monthNames[month]}${year == now.year ? '' : ' $year'}');
  }
  return DayRange.parse(p, now, preferPast: true) ??
      DayRange(DateTime(now.year, now.month), DateTime(now.year, now.month + 1), 'This month');
}

/// Totals for a period.
class SpendingSummary {
  SpendingSummary(this.label, this.start, this.end, List<(int, String)> items)
      : count = items.length,
        total = items.fold(0, (s, e) => s + e.$1),
        byCategory = _group(items);

  final String label;
  final DateTime start, end;
  final int count;
  final int total;

  /// Largest first.
  final List<(String, int)> byCategory;

  static List<(String, int)> _group(List<(int, String)> items) {
    final m = <String, int>{};
    for (final (c, cat) in items) {
      m[cat] = (m[cat] ?? 0) + c;
    }
    return m.entries.map((e) => (e.key, e.value)).toList()..sort((a, b) => b.$2.compareTo(a.$2));
  }

  /// Per day (whole pesos), over the days of the period that have passed.
  int dailyAverage(DateTime now) {
    final until = now.isBefore(end) ? now : end;
    final days = (until.difference(start).inHours / 24).ceil().clamp(1, 100000);
    return (total / days / 100).round() * 100;
  }
}

// ---------------------------------------------------------------- income

/// Sources people name often, spelled the same way every time.
const incomeSources = {
  'loggy': 'Loggy',
  'google ads': 'Google Ads',
  'google adsense': 'Google Ads',
  'adsense': 'Google Ads',
  't-shirt printing': 'T-shirt printing',
  'tshirt printing': 'T-shirt printing',
  't shirt printing': 'T-shirt printing',
  'shirt printing': 'T-shirt printing',
  'printing': 'T-shirt printing',
  'buy and sell': 'Buy & sell profit',
  'buy and sell profit': 'Buy & sell profit',
  'buy & sell': 'Buy & sell profit',
  'sales commission': 'Sales commission',
  'commission': 'Sales commission',
  'repair': 'Repair',
  'repairs': 'Repair',
  'software sales': 'Software sales',
  'software': 'Software sales',
  'delivery fee': 'Delivery fee',
  'delivery fees': 'Delivery fee',
  'delivery': 'Delivery fee',
  'book sales': 'Book sales',
  'books': 'Book sales',
};

/// "google ads" -> "Google Ads"; an unknown source keeps the user's words.
String incomeSource(String said) {
  final s = said.toLowerCase().replaceAll(RegExp(r'\b(income|profit|from|the|my)\b'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ').trim();
  final exact = incomeSources[said.toLowerCase().trim()] ?? incomeSources[s];
  if (exact != null) return exact;
  final t = said.trim();
  return t.isEmpty ? 'Other' : t[0].toUpperCase() + t.substring(1);
}

/// "$5", "5 dollars", "USD 10" -> (500, 'USD'); "P500", "₱500", "500" -> (50000, 'PHP').
(int, String)? parseMoney(String text) {
  final cents = parseAmountCents(text.replaceAll(RegExp(r'^\s*[pP](?=\s?\d)'), ''));
  if (cents == null) return null;
  final usd = RegExp(r'\$|\busd\b|\bdollars?\b|\bus\s?d\b', caseSensitive: false).hasMatch(text);
  return (cents, usd ? 'USD' : 'PHP');
}

/// $5.00 -> "$5", $12.50 -> "$12.50".
String money(int cents, String currency) =>
    currency == 'USD' ? pesos(cents).replaceFirst('₱', r'$') : pesos(cents);

/// A goal's due date: "March 31", "Dec 2027", "December" (end of month),
/// "end of the year".
DateTime? goalDate(String phrase, DateTime now) {
  final p = phrase.toLowerCase().trim().replaceAll(RegExp(r'^(by|before|until|on|in)\s+'), '');
  if (RegExp(r'^(the )?end of (the |this )?year$').hasMatch(p)) return DateTime(now.year, 12, 31);
  if (RegExp(r'^(the )?end of (the |this )?month$').hasMatch(p)) return DateTime(now.year, now.month + 1, 0);
  final m = RegExp(r'^([a-z]{3})[a-z]*\.?(?:\s+(\d{4}))?$').firstMatch(p);
  if (m != null && _months.containsKey(m[1])) {
    final month = _months[m[1]]!;
    var year = m[2] == null ? now.year : int.parse(m[2]!);
    if (m[2] == null && month < now.month) year++;
    return DateTime(year, month + 1, 0); // last day of that month
  }
  return null;
}

/// A whole-year goal: "2027", "for 2027", "this year", "next year",
/// "yearly", "annual". Null when the phrase is not a year.
int? goalYear(String phrase, DateTime now) {
  final p = phrase.toLowerCase().trim().replaceAll(RegExp(r'^(by|for|in|of|the year|year)\s+'), '');
  int? y;
  if (RegExp(r'^(this year|yearly|annual|annually|per year|a year)$').hasMatch(p)) y = now.year;
  if (p == 'next year') y = now.year + 1;
  y ??= int.tryParse(RegExp(r'^(?:end of )?(\d{4})$').firstMatch(p)?[1] ?? '');
  return y != null && y >= now.year && y <= now.year + 50 ? y : null;
}

/// January 1 to December 31 of one year.
bool isYearGoal(DateTime start, DateTime due) =>
    start == DateTime(start.year) && due.year == start.year && due.month == 12 && due.day == 31;

/// Where a goal stands today.
class GoalProgress {
  GoalProgress({
    required this.name,
    required this.target,
    required this.earned,
    required this.start,
    required this.due,
    required DateTime now,
  })  : started = !start.isAfter(now),
        // A goal that starts later (next year's) counts its days from its start.
        daysLeft = DateTime(due.year, due.month, due.day)
            .difference(start.isAfter(now)
                ? DateTime(start.year, start.month, start.day)
                : DateTime(now.year, now.month, now.day))
            .inDays,
        daysSoFar = (now.difference(start).inHours / 24).ceil().clamp(1, 100000);

  final String name;
  final int target, earned;
  final DateTime start, due;
  final int daysLeft, daysSoFar;

  /// False until the goal's first day (a goal for next year).
  final bool started;

  int get remaining => (target - earned).clamp(0, target);
  bool get reached => earned >= target;
  int get percent => target == 0 ? 100 : (earned * 100 / target).floor().clamp(0, 100);

  /// Needed per day from today (whole pesos), counting today.
  int get perDayNeeded => daysLeft < 0 ? remaining : (remaining / (daysLeft + 1) / 100).ceil() * 100;

  /// At the pace so far, would it be reached by the due date?
  bool get onPace {
    if (reached || !started) return true;
    final perDay = earned / daysSoFar;
    return perDay * (daysSoFar + daysLeft + 1) >= target;
  }

  String describe() {
    final head = '$name: ${pesos(earned)} of ${pesos(target)} ($percent%)';
    if (reached) return '$head. Goal reached!';
    if (!started) {
      return '$head. Counting starts January 1, ${start.year}: about ${pesos(perDayNeeded)} a day '
          'through the year.';
    }
    if (daysLeft < 0) return '$head. The due date has passed; ${pesos(remaining)} short.';
    final days = daysLeft == 0 ? 'due today' : '$daysLeft day${daysLeft == 1 ? '' : 's'} left';
    return '$head. ${pesos(remaining)} to go, $days: about ${pesos(perDayNeeded)} a day. '
        '${onPace ? 'On pace.' : 'Behind pace.'}';
  }
}
