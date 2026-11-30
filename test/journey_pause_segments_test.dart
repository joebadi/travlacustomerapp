import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';
import 'package:travla_customer_app/features/journeys/presentation/journey_map_style.dart';

void main() {
  test('points flagged resumed become segment breaks', () {
    final j = Journey.fromJson({
      'id': 'j1',
      'points': [
        {'lat': 6.50, 'lng': 3.30},
        {'lat': 6.51, 'lng': 3.30},
        {'lat': 6.60, 'lng': 3.30, 'resumed': true},
        {'lat': 6.61, 'lng': 3.30, 'resumed': false},
      ],
    });
    expect(j.trail, hasLength(4));
    expect(j.segmentBreaks, [2]);
  });

  test('a paused gap is drawn dashed, segments solid', () {
    final pts = [
      const LatLng(6.50, 3.30),
      const LatLng(6.51, 3.30),
      const LatLng(6.60, 3.30),
      const LatLng(6.61, 3.30),
    ];
    final lines = segmentedTrailPolylines(pts, {2});
    final dashed = lines
        .where((l) => l.pattern != const StrokePattern.solid())
        .toList();
    expect(dashed, hasLength(1));
    expect(dashed.single.points, [pts[1], pts[2]]);
    // Two segments × (shadow + cased core), none spanning the gap.
    final solid = lines.where((l) => l.pattern == const StrokePattern.solid());
    expect(solid, hasLength(4));
    for (final l in solid) {
      expect(l.points.contains(pts[1]) && l.points.contains(pts[2]), isFalse);
    }
  });

  test('no breaks draws the single trail', () {
    final pts = [const LatLng(6.5, 3.3), const LatLng(6.51, 3.3)];
    expect(segmentedTrailPolylines(pts, const []), hasLength(2));
  });
}
