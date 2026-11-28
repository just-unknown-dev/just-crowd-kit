import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

/// A box over a road's asphalt that people's navmesh leaves out: its middle,
/// its turn about the up axis (its +Z along the road), and its size (x
/// across, y tall, z along).
typedef CrowdRoadCut = ({Vector3 at, double yaw, Vector3 size});

/// Where the cars drive, as boxes to cut out of the navmesh people near the
/// player walk on (`NavArea3DComponent`s of area 0): each road's asphalt
/// between its crossings, and each junction's arms out to its box. The
/// crossings stay, so the navmesh is the sidewalks joined by the zebras.
///
/// Without them the Detour crowd steers people across corners and round one
/// another onto the lanes: the navmesh covers the roads too.
abstract final class CrowdRoadCuts {
  /// The cuts for [net].
  static List<CrowdRoadCut> of(TrafficNetwork net) {
    final out = <CrowdRoadCut>[];
    final sg = net.side == DrivingSide.right ? 1.0 : -1.0;
    (double, double) band(Road3DComponent c) {
      final f = sg * (c.median / 2 + c.laneWidth * c.lanesForward);
      final b = -sg * (c.median / 2 + c.laneWidth * c.lanesBackward);
      return (math.min(f, b), math.max(f, b));
    }

    final p = Vector3.zero(), r = Vector3.zero(), q = Vector3.zero(), s = Vector3.zero();
    // A box from [d0] to [d1] along [road], across its asphalt.
    void piece(TrafficRoad road, double d0, double d1) {
      if (d1 - d0 < 0.3) return;
      final (lo, hi) = band(road.comp);
      road.frameAt(d0, p, r);
      road.frameAt(d1, q, s);
      final along = Vector3(q.x - p.x, 0, q.z - p.z);
      final length = along.length;
      if (length < 0.3) return;
      along.scale(1 / length);
      final right = Vector3(r.x + s.x, 0, r.z + s.z)..normalize();
      final mid = (p + q)..scale(0.5);
      out.add((
        at: mid + right * ((lo + hi) / 2) + Vector3(0, -0.5, 0),
        yaw: math.atan2(along.x, along.z),
        size: Vector3(hi - lo, 3, length + 0.1),
      ));
    }

    double crossing(TrafficRoad road, {required bool atEnd}) {
      final j = atEnd ? road.endJunction : road.startJunction;
      if (j == null) return 0;
      for (final a in j.approaches) {
        if (identical(a.road, road) && a.atRoadEnd == atEnd) return a.crosswalkTo - a.crosswalkFrom;
      }
      return 0;
    }

    for (final road in net.roads) {
      if (road.end - road.start < 1) continue;
      final from = road.start + crossing(road, atEnd: false), to = road.end - crossing(road, atEnd: true);
      if (to - from < 0.5) continue;
      // Straight runs one box; round a bend, a box wherever the road has
      // turned 2° from where the box began.
      final cuts = <double>[from];
      final turn = math.cos(2 * math.pi / 180);
      Vector3? first;
      var previous = from;
      for (var i = 0; i < road.pointCount; i++) {
        final d = road.alongAt(i);
        if (d <= from + 0.5 || d >= to - 0.5) continue;
        road.frameAt(cuts.last, p, r);
        road.frameAt(d, q, s);
        final towards = Vector3(q.x - p.x, 0, q.z - p.z);
        if (towards.lengthSquared < 1e-6) continue;
        towards.normalize();
        if (first == null) {
          first = towards;
        } else if (first.dot(towards) < turn) {
          cuts.add(previous);
          road.frameAt(previous, p, r);
          first = Vector3(q.x - p.x, 0, q.z - p.z)..normalize();
        }
        previous = d;
      }
      cuts.add(to);
      for (var k = 0; k + 1 < cuts.length; k++) {
        piece(road, cuts[k], cuts[k + 1]);
      }
    }
    // Each junction's arms, from its middle out along each road to its box.
    for (final j in net.junctions) {
      if (j.comp == null || j.deadEnd) continue;
      for (final a in j.approaches) {
        final road = a.road;
        final (lo, hi) = band(road.comp);
        road.frameAt(a.atRoadEnd ? road.end : road.start, p, r);
        final dir = Vector3(a.direction.x, 0, a.direction.z)..normalize();
        final right = Vector3(r.x, 0, r.z)..normalize();
        final mid = j.centre + dir * (a.box / 2);
        mid.y = p.y;
        out.add((
          at: mid + right * ((lo + hi) / 2) + Vector3(0, -0.5, 0),
          yaw: math.atan2(dir.x, dir.z),
          size: Vector3(hi - lo, 3, a.box + 0.1),
        ));
      }
    }
    return _clearOfWalkways(out, net);
  }

  /// [cuts], each made smaller where a walkway runs into it: a junction's
  /// arm reaching past the straight side of a T, an arm's corner over a
  /// curved road's crossing. People's ways are never cut.
  static List<CrowdRoadCut> _clearOfWalkways(List<CrowdRoadCut> cuts, TrafficNetwork net) {
    const cell = 12.0, clearance = 0.35;
    int key(double x, double z) => ((x / cell).floor() & 0xFFFF) << 16 | ((z / cell).floor() & 0xFFFF);
    final grid = <int, List<Vector3>>{};
    final at = Vector3.zero(), t = Vector3.zero();
    for (final w in net.walkways) {
      for (var d = 0.0; d <= w.length; d += 0.75) {
        w.positionAt(d, at);
        w.tangentAt(d, t);
        for (final side in [-1.0, 0.0, 1.0]) {
          final p = at + Vector3(t.z, 0, -t.x) * (side * w.width / 2);
          (grid[key(p.x, p.z)] ??= []).add(p);
        }
      }
    }
    final out = <CrowdRoadCut>[];
    for (final cut in cuts) {
      final c = math.cos(cut.yaw), s = math.sin(cut.yaw);
      // Its extent in its own axes (x across, z along), shrunk as needed.
      var x0 = -cut.size.x / 2, x1 = cut.size.x / 2, z0 = -cut.size.z / 2, z1 = cut.size.z / 2;
      final reach = math.sqrt(x1 * x1 + z1 * z1);
      final r = (reach / cell).ceil();
      final cx = (cut.at.x / cell).floor(), cz = (cut.at.z / cell).floor();
      for (var gx = cx - r; gx <= cx + r; gx++) {
        for (var gz = cz - r; gz <= cz + r; gz++) {
          for (final p in grid[(gx & 0xFFFF) << 16 | (gz & 0xFFFF)] ?? const <Vector3>[]) {
            final dx = p.x - cut.at.x, dz = p.z - cut.at.z;
            final lx = dx * c - dz * s, lz = dx * s + dz * c;
            // On its edge (a sidewalk's kerb along a road's asphalt) is no
            // matter; well inside is.
            const inside = 0.1;
            if (lx <= x0 + inside || lx >= x1 - inside || lz <= z0 + inside || lz >= z1 - inside) continue;
            // Off whichever side it is nearest.
            final options = [(lx - clearance - x0, 0), (x1 - (lx + clearance), 1), (lz - clearance - z0, 2), (z1 - (lz + clearance), 3)];
            // The cut that keeps the most of it.
            var best = options.first;
            var bestKeep = -1.0;
            for (final o in options) {
              final keep = o.$2 < 2 ? o.$1 * (z1 - z0) : o.$1 * (x1 - x0);
              if (keep > bestKeep) {
                bestKeep = keep;
                best = o;
              }
            }
            switch (best.$2) {
              case 0:
                x1 = lx - clearance;
              case 1:
                x0 = lx + clearance;
              case 2:
                z1 = lz - clearance;
              case _:
                z0 = lz + clearance;
            }
          }
        }
      }
      if (x1 - x0 < 0.5 || z1 - z0 < 0.5) continue;
      // Its new middle, back in the world.
      final mx = (x0 + x1) / 2, mz = (z0 + z1) / 2;
      out.add((
        at: Vector3(cut.at.x + mx * c + mz * s, cut.at.y, cut.at.z - mx * s + mz * c),
        yaw: cut.yaw,
        size: Vector3(x1 - x0, cut.size.y, z1 - z0),
      ));
    }
    return out;
  }

  /// Whether [point] lies in [cut], level, [margin] metres in from its
  /// sides (out from them, negative).
  static bool contains(CrowdRoadCut cut, Vector3 point, {double margin = 0}) {
    final dx = point.x - cut.at.x, dz = point.z - cut.at.z;
    final c = math.cos(cut.yaw), s = math.sin(cut.yaw);
    // Into its own axes: x across, z along.
    final lx = dx * c - dz * s, lz = dx * s + dz * c;
    return lx.abs() < cut.size.x / 2 - margin && lz.abs() < cut.size.z / 2 - margin;
  }
}
