import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:travla_customer_app/features/journeys/domain/journey_models.dart';

/// Shared look for journey maps (record, detail, follow) so a trail reads the
/// same everywhere: a navigation-style route line with a white casing and a
/// soft shadow, clean start/finish markers, the live "you" puck and dropped
/// road-tag pins.
abstract final class JourneyMapStyle {
  /// Route line. Deep emerald contrasts with the basemap's cream roads and
  /// orange trunk roads (the old orange trail blended into them).
  static const route = Color(0xFF0B8F62);
  static const routeCasing = Color(0xFFFFFFFF);
  static const routeShadow = Color(0x33062A1D);

  /// The live position puck.
  static const live = Color(0xFF2F6BFF);
}

/// The polylines for one trail: shadow, then casing + core.
List<Polyline> trailPolylines(
  List<LatLng> points, {
  Color color = JourneyMapStyle.route,
  double width = 5,
}) {
  if (points.length < 2) return const [];
  return [
    Polyline(
      points: points,
      strokeWidth: width + 7,
      color: JourneyMapStyle.routeShadow,
      strokeCap: StrokeCap.round,
      strokeJoin: StrokeJoin.round,
    ),
    Polyline(
      points: points,
      strokeWidth: width,
      color: color,
      borderStrokeWidth: 2.2,
      borderColor: JourneyMapStyle.routeCasing,
      strokeCap: StrokeCap.round,
      strokeJoin: StrokeJoin.round,
    ),
  ];
}

/// A trail that was paused and resumed: each recorded segment is drawn as a
/// normal route line, and the gap between them (wherever the user went while
/// paused) as a faint dashed connector, so it never reads as a driven road.
/// [breaks] are indexes into [points] where a new segment starts.
List<Polyline> segmentedTrailPolylines(
  List<LatLng> points,
  Iterable<int> breaks, {
  Color color = JourneyMapStyle.route,
  double width = 5,
  bool smooth = false,
}) {
  if (points.length < 2) return const [];
  final cuts = breaks.where((i) => i > 0 && i < points.length).toSet().toList()
    ..sort();
  if (cuts.isEmpty) {
    return trailPolylines(
      smooth ? smoothTrail(points) : points,
      color: color,
      width: width,
    );
  }
  final gaps = <Polyline>[];
  final lines = <Polyline>[];
  var from = 0;
  for (final cut in [...cuts, points.length]) {
    final seg = points.sublist(from, cut);
    lines.addAll(
      trailPolylines(
        smooth ? smoothTrail(seg) : seg,
        color: color,
        width: width,
      ),
    );
    if (cut < points.length) {
      gaps.add(
        Polyline(
          points: [points[cut - 1], points[cut]],
          strokeWidth: 3,
          color: const Color(0xFF7C8A84),
          pattern: StrokePattern.dashed(segments: const [6, 7]),
          strokeCap: StrokeCap.round,
        ),
      );
    }
    from = cut;
  }
  // Gaps underneath so a resumed segment's line sits on top of them.
  return [...gaps, ...lines];
}

/// Rounds off GPS zig-zags for display (Chaikin corner cutting). Endpoints
/// are kept exactly. Road-snapped paths shouldn't be smoothed — they already
/// follow real road geometry.
List<LatLng> smoothTrail(List<LatLng> points, {int iterations = 2}) {
  if (points.length < 3 || points.length > 5000) return points;
  var current = points;
  for (var it = 0; it < iterations; it++) {
    final next = <LatLng>[current.first];
    for (var i = 0; i < current.length - 1; i++) {
      final a = current[i], b = current[i + 1];
      next
        ..add(
          LatLng(
            a.latitude * .75 + b.latitude * .25,
            a.longitude * .75 + b.longitude * .25,
          ),
        )
        ..add(
          LatLng(
            a.latitude * .25 + b.latitude * .75,
            a.longitude * .25 + b.longitude * .75,
          ),
        );
    }
    next.add(current.last);
    current = next;
  }
  return current;
}

/// Start (ring) or finish (chequered flag) marker.
Marker journeyEndpointMarker(LatLng at, {required bool start}) => Marker(
  point: at,
  width: start ? 22 : 30,
  height: start ? 22 : 30,
  rotate: true,
  child: start
      ? Container(
          decoration: BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
            border: Border.all(color: JourneyMapStyle.route, width: 5),
            boxShadow: const [
              BoxShadow(color: Color(0x40000000), blurRadius: 5),
            ],
          ),
        )
      : Container(
          decoration: BoxDecoration(
            color: const Color(0xFF14211C),
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: const [
              BoxShadow(color: Color(0x40000000), blurRadius: 5),
            ],
          ),
          child: const Icon(
            Icons.sports_score_rounded,
            color: Colors.white,
            size: 16,
          ),
        ),
);

({Color color, IconData icon}) _pinLook(NearbyRoadReport r) {
  if (r.isDirectional) {
    return (
      color: const Color(0xFF55657F),
      icon: Icons.do_not_disturb_on_outlined,
    );
  }
  switch (r.category?.toUpperCase()) {
    case 'RESTRICTION':
      return (color: const Color(0xFF55657F), icon: Icons.block_rounded);
    case 'NAVIGATION':
      return (color: const Color(0xFF0E7490), icon: Icons.place_rounded);
    case 'TEMPORARY':
      return (color: const Color(0xFFB45309), icon: Icons.construction_rounded);
    default: // CONDITION — potholes, floods, bad road…
      return (
        color: const Color(0xFFE5484D),
        icon: Icons.warning_amber_rounded,
      );
  }
}

/// A dropped road-tag pin (teardrop), upright regardless of map rotation.
Marker roadPinMarker(NearbyRoadReport r, {VoidCallback? onTap}) {
  final look = _pinLook(r);
  return Marker(
    point: LatLng(r.latitude, r.longitude),
    width: 34,
    height: 42,
    rotate: true,
    alignment: Alignment.topCenter,
    child: GestureDetector(
      onTap: onTap,
      child: CustomPaint(
        painter: _PinPainter(look.color),
        child: Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 15),
          child: Align(
            alignment: Alignment.topCenter,
            child: Icon(look.icon, color: Colors.white, size: 17),
          ),
        ),
      ),
    ),
  );
}

class _PinPainter extends CustomPainter {
  const _PinPainter(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final r = w / 2 - 2;
    final c = Offset(w / 2, r + 2);
    final tail = Path()
      ..moveTo(c.dx - r * .62, c.dy + r * .62)
      ..lineTo(w / 2, h - 1.5)
      ..lineTo(c.dx + r * .62, c.dy + r * .62)
      ..close();
    final path = Path.combine(
      PathOperation.union,
      Path()..addOval(Rect.fromCircle(center: c, radius: r)),
      tail,
    );
    canvas.drawShadow(path, Colors.black, 2.5, false);
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_PinPainter old) => old.color != color;
}

/// The live "you" puck: a heading arrow when the direction is known, a dot
/// otherwise. Rotates with the map, so [bearing] is degrees from north.
class LivePuck extends StatelessWidget {
  const LivePuck({super.key, this.bearing, this.color = JourneyMapStyle.live});

  final double? bearing;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final b = bearing;
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            color: Color(0x55000000),
            blurRadius: 8,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: const EdgeInsets.all(3),
      child: DecoratedBox(
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        child: b == null
            ? const SizedBox.expand()
            : Transform.rotate(
                angle: b * math.pi / 180,
                child: const Icon(
                  Icons.navigation_rounded,
                  color: Colors.white,
                  size: 19,
                ),
              ),
      ),
    );
  }
}

/// Degrees from north from [a] to [b].
double bearingBetween(LatLng a, LatLng b) {
  final lat1 = a.latitudeInRad, lat2 = b.latitudeInRad;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final y = math.sin(dLng) * math.cos(lat2);
  final x =
      math.cos(lat1) * math.sin(lat2) -
      math.sin(lat1) * math.cos(lat2) * math.cos(dLng);
  return (math.atan2(y, x) * 180 / math.pi + 360) % 360;
}

/// Interpolates between two bearings along the shorter way round.
double lerpBearing(double from, double to, double t) {
  final delta = ((to - from + 540) % 360) - 180;
  return (from + delta * t + 360) % 360;
}
