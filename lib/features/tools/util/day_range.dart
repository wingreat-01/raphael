import '../../../core/time_format.dart';
import 'when_parser.dart';

/// A span of whole days, e.g. "tomorrow", "last week", "Nov 10".
class DayRange {
  const DayRange(this.from, this.to, this.label);

  /// Start of the first day (inclusive).
  final DateTime from;

  /// Start of the day after the last day (exclusive).
  final DateTime to;
  final String label;

  bool contains(DateTime t) => !t.isBefore(from) && t.isBefore(to);

  /// Parses everyday day phrases. [preferPast] reads ambiguous dates
  /// backwards ("Nov 10" in December, "monday" → the last Monday), as when
  /// looking up notes; otherwise forwards, as for a schedule.
  static DayRange? parse(String phrase, DateTime now, {bool preferPast = false}) {
    final p = phrase.toLowerCase().trim().replaceAll(RegExp(r'^(on|for|from|in)\s+'), '');
    final today = DateTime(now.year, now.month, now.day);
    DayRange day(DateTime d, [String? label]) {
      final start = DateTime(d.year, d.month, d.day);
      return DayRange(start, start.add(const Duration(days: 1)), label ?? formatLongDate(start));
    }

    DateTime monday(DateTime d) => d.subtract(Duration(days: d.weekday - 1));
    switch (p) {
      case '' || 'today':
        return day(today, 'Today');
      case 'yesterday':
        return day(today.subtract(const Duration(days: 1)), 'Yesterday');
      case 'tomorrow':
        return day(today.add(const Duration(days: 1)), 'Tomorrow');
      case 'this week':
        final m = monday(today);
        return DayRange(m, m.add(const Duration(days: 7)), 'This week');
      case 'next week':
        final m = monday(today).add(const Duration(days: 7));
        return DayRange(m, m.add(const Duration(days: 7)), 'Next week');
      case 'last week':
        final m = monday(today).subtract(const Duration(days: 7));
        return DayRange(m, m.add(const Duration(days: 7)), 'Last week');
      case 'this month':
        return DayRange(DateTime(now.year, now.month), DateTime(now.year, now.month + 1), 'This month');
      case 'last month':
        return DayRange(DateTime(now.year, now.month - 1), DateTime(now.year, now.month), 'Last month');
      case 'next 7 days' || 'the next 7 days' || 'week':
        return DayRange(today, today.add(const Duration(days: 7)), 'Next 7 days');
    }

    // "last monday", "monday" (past when preferPast).
    final wd = RegExp(r'^(last |this |next )?(monday|tuesday|wednesday|thursday|friday|saturday|sunday)$')
        .firstMatch(p);
    if (wd != null && (preferPast || wd[1] == 'last ')) {
      const names = ['monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday', 'sunday'];
      final target = names.indexOf(wd[2]!) + 1;
      var back = (today.weekday - target) % 7;
      if (back == 0 && wd[1] == 'last ') back = 7;
      return day(today.subtract(Duration(days: back)));
    }

    final parsed = WhenParser.parse(p, now);
    if (parsed == null) return null;
    var d = DateTime(parsed.year, parsed.month, parsed.day);
    // WhenParser moves past dates to next year; notes live in the past.
    if (preferPast && d.isAfter(today) && RegExp(r'[a-z]{3}|\d+[/-]\d+').hasMatch(p) &&
        !RegExp(r'\b(tomorrow|next|in \d)').hasMatch(p)) {
      d = DateTime(d.year - 1, d.month, d.day);
    }
    return day(d);
  }
}
