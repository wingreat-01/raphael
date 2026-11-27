/// Turns everyday time phrases into a [DateTime], deterministically.
///
/// Handles: "in 10 minutes / 2 hours / 3 days / 1 week", "now",
/// "today / tonight / tomorrow / day after tomorrow", weekdays ("friday",
/// "next monday"), dates ("25 december", "dec 25 2026", "2026-12-25",
/// "12/25"), and times ("9", "9am", "9:30 pm", "21:00", "noon", "morning",
/// "afternoon", "evening", "night"). A date without a time uses 9:00 AM.
/// A time-only phrase that has already passed today means tomorrow.
abstract final class WhenParser {
  static const defaultHour = 9;

  static const _months = {
    'jan': 1, 'feb': 2, 'mar': 3, 'apr': 4, 'may': 5, 'jun': 6,
    'jul': 7, 'aug': 8, 'sep': 9, 'oct': 10, 'nov': 11, 'dec': 12,
  };
  static const _weekdays = {
    'monday': 1, 'tuesday': 2, 'wednesday': 3, 'thursday': 4,
    'friday': 5, 'saturday': 6, 'sunday': 7,
    'mon': 1, 'tue': 2, 'tues': 2, 'wed': 3, 'thu': 4, 'thur': 4,
    'thurs': 4, 'fri': 5, 'sat': 6, 'sun': 7,
  };
  static const _numberWords = {
    'a': 1, 'an': 1, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5,
    'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'fifteen': 15,
    'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50, 'half an': 30,
  };

  /// Null when nothing usable is found.
  static DateTime? parse(String phrase, DateTime now) {
    var t = ' ${phrase.toLowerCase().replaceAll(RegExp(r'[,]'), ' ')} '
        .replaceAll(RegExp(r'\s+'), ' ');
    if (t.trim() == 'now' || t.trim() == 'right now') return now;

    // Relative offsets: "in 10 minutes", "in an hour", "in half an hour".
    final rel = RegExp(
      r'\bin (\d+(?:\.\d+)?|a|an|one|two|three|four|five|six|seven|eight|nine|ten|fifteen|twenty|thirty|forty|fifty|half an) '
      r'(minute|min|hour|hr|day|week)s?\b',
    ).firstMatch(t);
    if (rel != null) {
      final n = double.tryParse(rel[1]!) ?? _numberWords[rel[1]!]!.toDouble();
      final unit = rel[2]!;
      final minutes = switch (unit) {
        'minute' || 'min' => n,
        'hour' || 'hr' => rel[1] == 'half an' ? 30.0 : n * 60,
        'day' => n * 1440,
        _ => n * 10080,
      };
      return now.add(Duration(seconds: (minutes * 60).round()));
    }

    DateTime? day;
    final today = DateTime(now.year, now.month, now.day);

    if (RegExp(r'\b(day after tomorrow)\b').hasMatch(t)) {
      day = today.add(const Duration(days: 2));
    } else if (RegExp(r'\b(tomorrow|tmrw|tmr)\b').hasMatch(t)) {
      day = today.add(const Duration(days: 1));
    } else if (RegExp(r'\b(today|tonight|this (morning|afternoon|evening))\b').hasMatch(t)) {
      day = today;
    }

    // ISO date.
    final iso = RegExp(r'\b(\d{4})-(\d{1,2})-(\d{1,2})\b').firstMatch(t);
    if (day == null && iso != null) {
      day = _date(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
      t = t.replaceRange(iso.start, iso.end, ' ');
    }
    // Month name dates: "25 december [2026]", "dec 25[th] [2026]".
    if (day == null) {
      final mName = r'(jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*\.?';
      final dm = RegExp('\\b(\\d{1,2})(?:st|nd|rd|th)? (?:of )?$mName(?: (\\d{4}))?\\b').firstMatch(t);
      final md = RegExp('\\b$mName (\\d{1,2})(?:st|nd|rd|th)?(?: (\\d{4}))?\\b').firstMatch(t);
      if (dm != null) {
        day = _withYear(int.parse(dm[1]!), _months[dm[2]!]!, dm[3], today);
        t = t.replaceRange(dm.start, dm.end, ' ');
      } else if (md != null) {
        day = _withYear(int.parse(md[2]!), _months[md[1]!]!, md[3], today);
        t = t.replaceRange(md.start, md.end, ' ');
      }
    }
    // Numeric month/day ("12/25" or "12/25/2026", US order).
    if (day == null) {
      final slash = RegExp(r'\b(\d{1,2})/(\d{1,2})(?:/(\d{4}))?\b').firstMatch(t);
      if (slash != null) {
        day = _withYear(int.parse(slash[2]!), int.parse(slash[1]!), slash[3], today);
        t = t.replaceRange(slash.start, slash.end, ' ');
      }
    }
    // Weekdays: "friday", "next friday", "this friday".
    if (day == null) {
      final wd = RegExp(r'\b(next |this |on )?(monday|tuesday|wednesday|thursday|friday|saturday|sunday|mon|tues?|wed|thu(?:rs?)?|fri|sat|sun)\b')
          .firstMatch(t);
      if (wd != null) {
        final target = _weekdays[wd[2]!]!;
        var ahead = (target - now.weekday) % 7;
        if (ahead == 0) ahead = 7; // "friday" said on a Friday = next week
        day = today.add(Duration(days: ahead));
      } else if (RegExp(r'\bnext week\b').hasMatch(t)) {
        day = today.add(Duration(days: 8 - now.weekday)); // next Monday
      }
    }

    final time = _time(t);
    if (day == null && time == null) return null;
    if (day == null) {
      var dt = DateTime(today.year, today.month, today.day, time!.$1, time.$2);
      if (!dt.isAfter(now)) dt = dt.add(const Duration(days: 1));
      return dt;
    }
    final (h, m) = time ?? (_partOfDay(t) ?? (defaultHour, 0));
    return DateTime(day.year, day.month, day.day, h, m);
  }

  static (int, int)? _partOfDay(String t) {
    if (t.contains('morning')) return (9, 0);
    if (t.contains('noon') || t.contains('lunch')) return (12, 0);
    if (t.contains('afternoon')) return (15, 0);
    if (t.contains('evening')) return (19, 0);
    if (t.contains('tonight') || t.contains('night')) return (21, 0);
    if (t.contains('midnight')) return (0, 0);
    return null;
  }

  static (int, int)? _time(String t) {
    if (RegExp(r'\bnoon\b').hasMatch(t)) return (12, 0);
    if (RegExp(r'\bmidnight\b').hasMatch(t)) return (0, 0);
    final m = RegExp(r'\b(?:at |@ ?)?(\d{1,2})(?::(\d{2}))? ?(am|pm|a\.m\.|p\.m\.)?\b').allMatches(t);
    for (final x in m) {
      final hasAt = x[0]!.startsWith('at') || x[0]!.startsWith('@');
      final mer = x[3];
      final minutes = x[2];
      // A bare number counts as a time only with "at", am/pm or minutes.
      if (!hasAt && mer == null && minutes == null) continue;
      var h = int.parse(x[1]!);
      final min = minutes == null ? 0 : int.parse(minutes);
      if (h > 23 || min > 59) continue;
      if (mer != null) {
        if (h > 12) continue;
        final pm = mer.startsWith('p');
        if (pm && h < 12) h += 12;
        if (!pm && h == 12) h = 0;
      } else if (hasAt && minutes == null && h <= 7) {
        h += 12; // "at 5" in casual speech means 5 PM
      }
      return (h, min);
    }
    return null;
  }

  static DateTime? _date(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return null;
    final dt = DateTime(y, m, d);
    return dt.month == m ? dt : null; // rejects 31 Feb etc.
  }

  static DateTime? _withYear(int d, int m, String? year, DateTime today) {
    if (year != null) return _date(int.parse(year), m, d);
    final thisYear = _date(today.year, m, d);
    if (thisYear == null) return null;
    return thisYear.isBefore(today) ? _date(today.year + 1, m, d) : thisYear;
  }
}
