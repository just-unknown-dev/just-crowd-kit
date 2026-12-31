// Spots' furniture (benches, bus shelters) and the road cuts that keep
// people's navmesh off the lanes.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_crowd_kit/just_crowd_kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

import 'crowd_sim_test.dart' show road;

void main() {
  group('furniture', () {
    test('a bench for two: a seat at its height just behind its sitters, a back, legs; seat and back solid', () {
      final bench = CrowdSpot3DComponent(capacity: 2, spacing: 0.7, seatHeight: 0.5);
      final boxes = CrowdFurniture.boxesOf(bench);
      expect(boxes, hasLength(4));
      final seat = boxes.first;
      expect(-(seat.at.y - seat.half.y), closeTo(0.5, 1e-9), reason: 'its top at the seat height (+Y down)');
      expect(seat.at.z, greaterThan(0), reason: 'behind where they stand');
      expect(seat.half.x * 2, greaterThan(2 * 0.7), reason: 'room for both');
      expect(CrowdFurniture.solidOf(bench), hasLength(2));
      expect(CrowdFurniture.boxesOf(CrowdSpot3DComponent(kind: CrowdSpotKind.wait, capacity: 4)), hasLength(6), reason: 'roof, glass, two posts, a sign on its pole');
      expect(CrowdFurniture.boxesOf(CrowdSpot3DComponent(kind: CrowdSpotKind.chat)), isEmpty);
      expect(CrowdFurniture.boxesOf(CrowdSpot3DComponent(furniture: false)), isEmpty);
      expect(bench.solidKey, CrowdSpot3DComponent(capacity: 2, spacing: 0.7, seatHeight: 0.5).solidKey);
    });

    test("a box's faces turn their fronts outward (the renderer's winding)", () {
      final m = CrowdFurniture.meshOf([(at: Vector3(1, 2, 3), half: Vector3(0.5, 0.2, 0.3), stuff: FurnitureStuff.wood, solid: true)]);
      expect(m.positions.length ~/ 3, 24);
      expect(m.indices.length, 36);
      for (var t = 0; t < m.indices.length; t += 3) {
        Vector3 at(int k) => Vector3(m.positions[m.indices[t + k] * 3], m.positions[m.indices[t + k] * 3 + 1], m.positions[m.indices[t + k] * 3 + 2]);
        final i = m.indices[t];
        final normal = Vector3(m.normals[i * 3], m.normals[i * 3 + 1], m.normals[i * 3 + 2]);
        final winding = (at(1) - at(0)).cross(at(2) - at(0));
        // The renderer's front: the right-handed normal along the shading
        // one, as the engine's MeshBuilder winds shapes.
        expect(winding.dot(normal), greaterThan(0));
      }
    });
  });

  group('road cuts', () {
    // Two-lane avenues on a 2 x 2 grid under lights, and a curved street
    // off one corner.
    TrafficNetwork city() {
      final roads = <TrafficRoadInput>[];
      final junctions = <TrafficJunctionInput>[];
      Vector3 at(int i, int k) => Vector3(i * 90.0, 0, k * 90.0);
      for (var i = 0; i <= 2; i++) {
        for (var k = 0; k <= 2; k++) {
          junctions.add(TrafficJunctionInput(junction: Junction3DComponent(control: JunctionControl.lights), centre: at(i, k)));
          if (i < 2) roads.add(road(at(i, k), at(i + 1, k), comp: Road3DComponent(lanesForward: 2, lanesBackward: 2)));
          if (k < 2) roads.add(road(at(i, k), at(i, k + 1), comp: Road3DComponent(lanesForward: 2, lanesBackward: 2)));
        }
      }
      // A quarter circle of 60 m from the corner (180, 180) round to (240, 240).
      final arc = [
        for (var k = 0; k <= 24; k++)
          Vector3(180 + 60 * math.sin(k / 24 * math.pi / 2), 0, 240 - 60 * math.cos(k / 24 * math.pi / 2)),
      ];
      // Starting along +X from the corner: a centre at (180, 0, 240).
      roads.add(
        TrafficRoadInput(
          road: Road3DComponent(),
          positions: arc,
          rights: [
            for (var k = 0; k <= 24; k++)
              Vector3(-math.sin(k / 24 * math.pi / 2), 0, math.cos(k / 24 * math.pi / 2)) * -1,
          ],
        ),
      );
      return TrafficNetwork.build(roads: roads, junctions: junctions);
    }

    test('every lane between its crossings is cut; no sidewalk, corner or crossing is', () {
      final net = city();
      final cuts = CrowdRoadCuts.of(net);
      bool cut(Vector3 p, double margin) => cuts.any((c) => CrowdRoadCuts.contains(c, p, margin: margin));
      final failed = <String>[];
      for (final w in net.walkways) {
        for (var d = 0.0; d <= w.length; d += 1) {
          final at = w.positionAt(d, Vector3.zero());
          final t = w.tangentAt(d, Vector3.zero());
          for (final side in [-1.0, 0.0, 1.0]) {
            final q = at + Vector3(t.z, 0, -t.x) * (side * (w.width / 2 - 0.15));
            if (cut(q, 0.05)) failed.add('${w.kind.name} at $q');
          }
        }
      }
      for (final lane in net.lanes) {
        for (var d = 3.2; d <= lane.length - 3.2; d += 1.5) {
          final at = lane.positionAt(d, Vector3.zero());
          if (!cut(at, -0.05)) failed.add('$lane at $at');
        }
      }
      expect(failed.take(8), isEmpty, reason: '${failed.length} wrong');
      // The bend in more than one box, the straight roads in one each.
      final bend = net.roads.last;
      expect(bend.positions(), isNotEmpty);
      expect(cuts.length, greaterThan(net.roads.length + net.junctions.where((j) => j.comp != null).length * 3));
    });
  });
}

extension on TrafficRoad {
  List<double> positions() => [for (var i = 0; i < pointCount; i++) alongAt(i)];
}
