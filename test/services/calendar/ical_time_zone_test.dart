import 'package:event_snap_2/services/calendar/ical_time_zone.dart';
import 'package:flutter_test/flutter_test.dart';

/// Last Sunday of [month] at 01:00 UTC (EU clock changes).
DateTime _lastSunday(int year, int month) {
  final last = DateTime.utc(year, month + 1, 0, 1);
  return last.subtract(Duration(days: last.weekday % 7));
}

/// The [n]th Sunday of [month] at [hour] UTC.
DateTime _nthSunday(int year, int month, int n, int hour) {
  final first = DateTime.utc(year, month, 1, hour);
  return first.add(Duration(days: (7 - first.weekday) % 7 + 7 * (n - 1)));
}

Duration copenhagen(DateTime utc) =>
    !utc.isBefore(_lastSunday(utc.year, 3)) &&
        utc.isBefore(_lastSunday(utc.year, 10))
    ? const Duration(hours: 2)
    : const Duration(hours: 1);

Duration newYork(DateTime utc) =>
    !utc.isBefore(_nthSunday(utc.year, 3, 2, 7)) &&
        utc.isBefore(_nthSunday(utc.year, 11, 1, 6))
    ? const Duration(hours: -4)
    : const Duration(hours: -5);

void main() {
  test('Europe: last Sundays of March and October', () {
    expect(
      ICalTimeZone(
        'Europe/Copenhagen',
        offsetAt: copenhagen,
      ).lines(firstYear: 2027),
      [
        'BEGIN:VTIMEZONE',
        'TZID:Europe/Copenhagen',
        'BEGIN:DAYLIGHT',
        'DTSTART:20260329T020000',
        'TZOFFSETFROM:+0100',
        'TZOFFSETTO:+0200',
        'RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=-1SU',
        'END:DAYLIGHT',
        'BEGIN:STANDARD',
        'DTSTART:20261025T030000',
        'TZOFFSETFROM:+0200',
        'TZOFFSETTO:+0100',
        'RRULE:FREQ=YEARLY;BYMONTH=10;BYDAY=-1SU',
        'END:STANDARD',
        'END:VTIMEZONE',
      ],
    );
  });

  test('US: second Sunday of March, first Sunday of November', () {
    final lines = ICalTimeZone(
      'America/New_York',
      offsetAt: newYork,
    ).lines(firstYear: 2026);
    expect(lines, contains('RRULE:FREQ=YEARLY;BYMONTH=3;BYDAY=2SU'));
    expect(lines, contains('RRULE:FREQ=YEARLY;BYMONTH=11;BYDAY=1SU'));
    expect(lines, contains('TZOFFSETFROM:-0500'));
    expect(lines, contains('TZOFFSETTO:-0400'));
  });

  test('no daylight saving: one standard offset', () {
    expect(
      ICalTimeZone(
        'Asia/Kolkata',
        offsetAt: (_) => const Duration(hours: 5, minutes: 30),
      ).lines(firstYear: 2026),
      [
        'BEGIN:VTIMEZONE',
        'TZID:Asia/Kolkata',
        'BEGIN:STANDARD',
        'DTSTART:19700101T000000',
        'TZOFFSETFROM:+0530',
        'TZOFFSETTO:+0530',
        'END:STANDARD',
        'END:VTIMEZONE',
      ],
    );
  });

  test('changes without a yearly rule are listed one by one', () {
    final change = DateTime.utc(2027, 5, 4, 12);
    final lines = ICalTimeZone(
      'Test/Zone',
      offsetAt: (utc) => Duration(hours: utc.isBefore(change) ? 3 : 4),
    ).lines(firstYear: 2026);
    expect(lines, contains('DTSTART:20270504T150000'));
    expect(lines.where((l) => l.startsWith('RRULE')), isEmpty);
    expect(lines.where((l) => l.startsWith('BEGIN:')), hasLength(3));
  });

  test('tryParse accepts only IANA names', () {
    expect(ICalTimeZone.tryParse('Europe/Copenhagen'), isNotNull);
    expect(ICalTimeZone.tryParse('America/Argentina/Buenos_Aires'), isNotNull);
    expect(ICalTimeZone.tryParse('Etc/GMT+3'), isNotNull);
    expect(ICalTimeZone.tryParse('UTC'), isNotNull);
    expect(ICalTimeZone.tryParse('GMT+01:00'), isNull);
    expect(ICalTimeZone.tryParse(''), isNull);
    expect(ICalTimeZone.tryParse(null), isNull);
  });
}
