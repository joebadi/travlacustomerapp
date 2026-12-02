import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';

const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];
const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];
int _lastTitleStamp = 0;

/// A readable timestamp plus a subsecond suffix. Monotonic stamps also avoid
/// duplicate defaults when multiple recordings start in the same clock tick.
String newJourneyTitle({DateTime? now}) {
  final requested = (now ?? DateTime.now()).microsecondsSinceEpoch;
  final stamp = requested > _lastTitleStamp ? requested : _lastTitleStamp + 1;
  _lastTitleStamp = stamp;
  final date = DateTime.fromMicrosecondsSinceEpoch(stamp);
  String two(int value) => value.toString().padLeft(2, '0');
  final suffix = (stamp % 1000000)
      .toRadixString(36)
      .padLeft(4, '0')
      .toUpperCase();
  return 'Journey · ${date.day} ${_months[date.month - 1]} ${date.year}, '
      '${two(date.hour)}:${two(date.minute)}:${two(date.second)} · $suffix';
}

DateTime? journeyDate(Journey journey) =>
    (DateTime.tryParse(journey.recordedAt ?? '') ??
            DateTime.tryParse(journey.createdAt ?? ''))
        ?.toLocal();

String journeyDateLabel(DateTime? date) => date == null
    ? 'Date unavailable'
    : '${_weekdays[date.weekday - 1]}, ${date.day} ${_months[date.month - 1]} ${date.year}';

class JourneyDateGroup {
  const JourneyDateGroup({required this.date, required this.journeys});
  final DateTime? date;
  final List<Journey> journeys;
  String get label => journeyDateLabel(date);
}

/// Newest local calendar day first, then newest journey within each day.
List<JourneyDateGroup> groupJourneysByDate(List<Journey> journeys) {
  final sorted = journeys.indexed.toList()
    ..sort((a, b) {
      final first = journeyDate(a.$2);
      final second = journeyDate(b.$2);
      if (first != null && second != null) {
        final comparison = second.compareTo(first);
        if (comparison != 0) return comparison;
      } else if (first != null) {
        return -1;
      } else if (second != null) {
        return 1;
      }
      return a.$1.compareTo(b.$1);
    });
  final groups = <DateTime?, List<Journey>>{};
  for (final entry in sorted) {
    final date = journeyDate(entry.$2);
    final day = date == null ? null : DateTime(date.year, date.month, date.day);
    (groups[day] ??= []).add(entry.$2);
  }
  return [
    for (final entry in groups.entries)
      JourneyDateGroup(
        date: entry.key,
        journeys: List.unmodifiable(entry.value),
      ),
  ];
}
