const _months = [
  'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
  'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
];

String _two(int v) => v.toString().padLeft(2, '0');

/// "14:05", "Yesterday 14:05", "4 Mar 14:05" or "4 Mar 2025 14:05".
String formatMessageTime(DateTime t, {DateTime? now}) {
  now ??= DateTime.now();
  final time = '${_two(t.hour)}:${_two(t.minute)}';
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return time;
  if (diff == 1) return 'Yesterday $time';
  final date = '${t.day} ${_months[t.month - 1]}';
  return t.year == now.year ? '$date $time' : '$date ${t.year} $time';
}

/// Short label for conversation lists: time today, else the date.
String formatListDate(DateTime t, {DateTime? now}) {
  now ??= DateTime.now();
  final day = DateTime(t.year, t.month, t.day);
  final today = DateTime(now.year, now.month, now.day);
  final diff = today.difference(day).inDays;
  if (diff == 0) return '${_two(t.hour)}:${_two(t.minute)}';
  if (diff == 1) return 'Yesterday';
  final date = '${t.day} ${_months[t.month - 1]}';
  return t.year == now.year ? date : '$date ${t.year}';
}

const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _longWeekdays = [
  'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday',
];
const _longMonths = [
  'January', 'February', 'March', 'April', 'May', 'June', 'July',
  'August', 'September', 'October', 'November', 'December',
];

/// "9:00 AM"
String formatClock(DateTime t) {
  final h = t.hour % 12 == 0 ? 12 : t.hour % 12;
  return '$h:${_two(t.minute)} ${t.hour < 12 ? 'AM' : 'PM'}';
}

/// "Wed 11 Nov, 9:00 AM" (year added when not this year).
String formatWhen(DateTime t, {DateTime? now}) {
  now ??= DateTime.now();
  final year = t.year == now.year ? '' : ' ${t.year}';
  return '${_weekdayNames[t.weekday - 1]} ${t.day} ${_months[t.month - 1]}$year, ${formatClock(t)}';
}

/// "Wednesday, 11 November 2026"
String formatLongDate(DateTime t) =>
    '${_longWeekdays[t.weekday - 1]}, ${t.day} ${_longMonths[t.month - 1]} ${t.year}';
