/// A named time zone for iCalendar files: writes the `VTIMEZONE` that a
/// `TZID` refers to.
///
/// Dart knows the device's offset at any moment but not the rules behind it,
/// so the daylight-saving rules are worked out from [offsetAt].
class ICalTimeZone {
  ICalTimeZone(this.id, {Duration Function(DateTime utc)? offsetAt})
    : _offsetAt = offsetAt ?? _deviceOffsetAt;

  /// IANA name, e.g. `Europe/Copenhagen`.
  final String id;
  final Duration Function(DateTime utc) _offsetAt;

  static Duration _deviceOffsetAt(DateTime utc) => utc.toLocal().timeZoneOffset;

  static final RegExp _ianaId = RegExp(r'^[A-Za-z_]+(/[A-Za-z0-9_+-]+)*$');

  /// Null when [id] is no IANA name (e.g. `GMT+01:00`), which calendar apps
  /// would not recognise.
  static ICalTimeZone? tryParse(String? id) =>
      id != null && _ianaId.hasMatch(id) ? ICalTimeZone(id) : null;

  /// Years for which the rules are checked (and listed, if they follow no
  /// simple yearly rule).
  static const int _years = 8;

  /// The `VTIMEZONE` component, valid for events from [firstYear] on.
  List<String> lines({required int firstYear}) {
    // One year earlier, so that a rule is in effect when the events start.
    final base = firstYear - 1;
    final byYear = [for (var i = 0; i < _years; i++) _transitionsIn(base + i)];
    final lines = ['BEGIN:VTIMEZONE', 'TZID:$id'];
    if (byYear.every((transitions) => transitions.isEmpty)) {
      final offset = _offsetAt(DateTime.utc(base));
      lines.addAll(_observance('19700101T000000', offset, offset));
    } else {
      final rules = _yearlyRules(byYear);
      if (rules != null) {
        for (final (i, transition) in byYear.first.indexed) {
          lines.addAll(transition.observance(rule: rules[i]));
        }
      } else {
        final offset = _offsetAt(DateTime.utc(base));
        lines.addAll(_observance('19700101T000000', offset, offset));
        for (final transition in byYear.expand((t) => t)) {
          lines.addAll(transition.observance());
        }
      }
    }
    return lines..add('END:VTIMEZONE');
  }

  List<_Transition> _transitionsIn(int year) {
    final result = <_Transition>[];
    var from = DateTime.utc(year);
    final end = DateTime.utc(year + 1);
    while (from.isBefore(end)) {
      final to = from.add(const Duration(days: 1));
      final before = _offsetAt(from);
      final after = _offsetAt(to);
      if (before != after) {
        // Narrow the change down to the minute.
        var low = 0, high = to.difference(from).inMinutes;
        while (high - low > 1) {
          final middle = (low + high) ~/ 2;
          if (_offsetAt(from.add(Duration(minutes: middle))) == before) {
            low = middle;
          } else {
            high = middle;
          }
        }
        result.add(
          _Transition(from.add(Duration(minutes: high)), before, after),
        );
      }
      from = to;
    }
    return result;
  }

  /// One `RRULE` per transition of the first year if every checked year
  /// follows them, otherwise null.
  static List<String>? _yearlyRules(List<List<_Transition>> byYear) {
    final first = byYear.first;
    final rules = <String>[];
    for (var i = 0; i < first.length; i++) {
      String? match;
      for (final rule in first[i].candidateRules) {
        final holds = byYear.every(
          (year) =>
              year.length == first.length &&
              year[i].hasSameClockChange(first[i]) &&
              year[i].candidateRules.contains(rule),
        );
        if (holds) {
          match = rule;
          break;
        }
      }
      if (match == null) return null;
      rules.add(match);
    }
    return rules.isEmpty ? null : rules;
  }
}

/// A change of the UTC offset at [utc].
class _Transition {
  _Transition(this.utc, this.before, this.after) : wall = utc.add(before);

  final DateTime utc;
  final Duration before;
  final Duration after;

  /// Clock time (as UTC fields) shown when the change happens.
  final DateTime wall;

  static const _weekdays = ['MO', 'TU', 'WE', 'TH', 'FR', 'SA', 'SU'];

  /// "Last Sunday of March", "second Sunday of March": what the date could
  /// mean as a yearly rule.
  List<String> get candidateRules {
    final day = _weekdays[wall.weekday - 1];
    final daysInMonth = DateTime.utc(wall.year, wall.month + 1, 0).day;
    String rule(int ordinal) =>
        'FREQ=YEARLY;BYMONTH=${wall.month};BYDAY=$ordinal$day';
    return [
      if (wall.day > daysInMonth - 7) rule(-1),
      rule((wall.day - 1) ~/ 7 + 1),
    ];
  }

  bool hasSameClockChange(_Transition other) =>
      before == other.before &&
      after == other.after &&
      wall.hour == other.wall.hour &&
      wall.minute == other.wall.minute;

  List<String> observance({String? rule}) {
    String two(int n) => n.toString().padLeft(2, '0');
    return _observance(
      '${wall.year}${two(wall.month)}${two(wall.day)}'
      'T${two(wall.hour)}${two(wall.minute)}00',
      before,
      after,
      rule: rule,
    );
  }
}

List<String> _observance(
  String start,
  Duration from,
  Duration to, {
  String? rule,
}) {
  final kind = to > from ? 'DAYLIGHT' : 'STANDARD';
  return [
    'BEGIN:$kind',
    'DTSTART:$start',
    'TZOFFSETFROM:${_formatOffset(from)}',
    'TZOFFSETTO:${_formatOffset(to)}',
    if (rule != null) 'RRULE:$rule',
    'END:$kind',
  ];
}

String _formatOffset(Duration offset) {
  final minutes = offset.inMinutes.abs();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${offset.isNegative ? '-' : '+'}${two(minutes ~/ 60)}'
      '${two(minutes % 60)}';
}
