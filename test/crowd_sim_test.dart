import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_crowd_kit/just_crowd_kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

const double dt = 1 / 30;

/// A straight road from [a] to [b], sampled every 5 m.
TrafficRoadInput road(Vector3 a, Vector3 b, {Road3DComponent? comp}) {
  final n = (a.distanceTo(b) / 5).ceil() + 1;
  final dir = (b - a)..normalize();
  final right = dir.cross(Vector3(0, -1, 0))..normalize();
  return TrafficRoadInput(
    road: comp ?? Road3DComponent(),
    positions: [for (var i = 0; i < n; i++) a + (b - a) * (i / (n - 1))],
    rights: [for (var i = 0; i < n; i++) Vector3.copy(right)],
  );
}

/// A city of [n] × [n] blocks under lights (two-lane roads cross).
TrafficNetwork city({int n = 2, double block = 80, JunctionControl control = JunctionControl.lights}) {
  final roads = <TrafficRoadInput>[];
  final junctions = <TrafficJunctionInput>[];
  Vector3 at(int i, int k) => Vector3(i * block, 0, k * block);
  for (var i = 0; i <= n; i++) {
    for (var k = 0; k <= n; k++) {
      junctions.add(TrafficJunctionInput(junction: Junction3DComponent(control: control), centre: at(i, k)));
      if (i < n) roads.add(road(at(i, k), at(i + 1, k), comp: Road3DComponent(lanesForward: 2, lanesBackward: 2)));
      if (k < n) roads.add(road(at(i, k), at(i, k + 1), comp: Road3DComponent(lanesForward: 2, lanesBackward: 2)));
    }
  }
  return TrafficNetwork.build(roads: roads, junctions: junctions);
}

/// Whether [p] stands on a road where cars drive: within a lane's or turn's
/// width of its middle.
bool onAsphalt(TrafficNetwork net, Vector3 p) {
  for (final path in net.pathsNear(p.x, p.z, 3)) {
    final n = path.nearest(p);
    final q = path.positionAt(n.distance, Vector3.zero());
    final dx = q.x - p.x, dz = q.z - p.z;
    if (dx * dx + dz * dz < 1.4 * 1.4) return true;
  }
  return false;
}

void main() {
  test('people walk the sidewalks; on the asphalt only over crossings, and only on the walk signal', () {
    final net = city();
    final sim = CrowdSim(net, random: math.Random(3));
    final rng = math.Random(5);
    final sidewalks = net.walkways.where((w) => w.kind == WalkwayKind.sidewalk).toList();
    for (var i = 0; i < 40; i++) {
      final w = sidewalks[rng.nextInt(sidewalks.length)];
      sim.place(Pedestrian(id: i, speed: 1.2 + rng.nextDouble() * 0.4, spread: rng.nextDouble() * 2 - 1), w, rng.nextDouble() * w.length, rng.nextBool() ? 1 : -1);
    }
    var crossings = 0, waited = 0;
    final wasCrossing = <Pedestrian>{};
    for (var t = 0; t < 30 * 240; t++) {
      for (final j in net.junctions) {
        j.signals?.advance(dt);
      }
      sim.step(dt);
      for (final p in sim.people) {
        if (p.mode == PedestrianMode.wait) waited++;
        if (p.mode == PedestrianMode.cross) {
          if (wasCrossing.add(p)) {
            crossings++;
            // Started over: the road it crosses has red.
            final zebra = p.way!;
            final j = zebra.junction!;
            expect(j.signals!.stateOf(zebra.approach!.index), SignalState.red, reason: '$p stepped out on ${j.signals!.stateOf(zebra.approach!.index)}');
          }
        } else {
          wasCrossing.remove(p);
          expect(onAsphalt(net, p.position), isFalse, reason: '$p at ${p.position} (${p.mode.name})');
        }
      }
    }
    expect(crossings, greaterThan(20));
    expect(waited, greaterThan(0), reason: 'some waited at the kerb');
  });

  test('two people coming at each other on a sidewalk pass, each keeping right', () {
    final net = city(n: 1, block: 120);
    final sim = CrowdSim(net);
    final w = net.walkways.firstWhere((w) => w.kind == WalkwayKind.sidewalk);
    final a = Pedestrian(id: 1, speed: 1.4, spread: 0);
    final b = Pedestrian(id: 2, speed: 1.4, spread: 0);
    sim
      ..place(a, w, 10, 1)
      ..place(b, w, w.length - 10, -1);
    var closest = double.infinity;
    for (var t = 0; t < 30 * 40 && identical(a.way, w) && identical(b.way, w); t++) {
      sim.step(dt);
      closest = math.min(closest, a.position.distanceTo(b.position));
    }
    expect(closest, greaterThan(0.6));
  });

  test('a passer-by sits on a bench, maybe chats, and walks on', () {
    final net = city(n: 1, block: 120);
    final sim = CrowdSim(net, random: math.Random(2));
    final w = net.walkways.firstWhere((w) => w.kind == WalkwayKind.sidewalk && w.length > 60);
    final mid = w.positionAt(w.length / 2, Vector3.zero());
    final t = w.tangentAt(w.length / 2, Vector3.zero());
    final out = Vector3(t.z, 0, -t.x);
    // A bench just off the sidewalk, away from the road.
    final side = (mid + out * 2).length > mid.length ? 1.0 : -1.0;
    final bench = CrowdSpot3DComponent(capacity: 2, dwell: 8);
    sim.spots.add(CrowdSpotPlace(bench, mid + out * (2.5 * side), -out * side, t));
    final p = Pedestrian(id: 1, restless: 1);
    sim.place(p, w, w.length / 2 - 15, 1);
    final clips = <String>[];
    var sat = false, left = false;
    for (var i = 0; i < 30 * 120 && !left; i++) {
      sim.step(dt);
      if (clips.isEmpty || clips.last != p.clip) clips.add(p.clip);
      if (p.mode == PedestrianMode.atSpot) sat = true;
      if (sat && p.mode == PedestrianMode.walk) left = true;
    }
    expect(sat, isTrue, reason: 'never sat: ${clips.take(10)}');
    expect(clips, containsAllInOrder(['sit_enter', 'sit_idle', 'sit_exit', 'walk']));
    expect(left, isTrue);
    expect(bench.taken.every((x) => x == null), isTrue, reason: 'its seat freed');
  });

  test('sitting down and getting up, the drawn root eases onto the seat and off it: no jumps', () {
    final net = city(n: 1, block: 120);
    final sim = CrowdSim(net, random: math.Random(2));
    final w = net.walkways.firstWhere((w) => w.kind == WalkwayKind.sidewalk && w.length > 60);
    final mid = w.positionAt(w.length / 2, Vector3.zero());
    final t = w.tangentAt(w.length / 2, Vector3.zero());
    final out = Vector3(t.z, 0, -t.x);
    final side = (mid + out * 2).length > mid.length ? 1.0 : -1.0;
    final place = CrowdSpotPlace(CrowdSpot3DComponent(capacity: 1, dwell: 8), mid + out * (2.5 * side), -out * side, t);
    sim.spots.add(place);
    final p = Pedestrian(id: 1, restless: 1);
    sim.place(p, w, w.length / 2 - 15, 1);
    Vector3 drawn() => p.position + p.rootOffset;
    var last = drawn(), biggest = 0.0, seated = 0, left = false, sat = false;
    for (var i = 0; i < 30 * 120 && !left; i++) {
      sim.step(dt);
      final now = drawn();
      biggest = math.max(biggest, now.distanceTo(last));
      last = now;
      if (p.mode == PedestrianMode.atSpot) sat = true;
      if (sat && p.mode == PedestrianMode.walk) left = true;
      if (p.clip == 'sit_idle' && (p.rootOffset.length - sim.seatBack).abs() < 1e-9) {
        seated++;
        final (at, face) = place.slot(0);
        expect(now.distanceTo(at - face * sim.seatBack), lessThan(0.02), reason: 'drawn on the seat');
      }
    }
    expect(seated, greaterThan(0), reason: 'sat a while');
    expect(left, isTrue);
    expect(biggest, lessThan(0.09), reason: 'no step jumps further than walking and easing');
  });

  test('knocked into the road, a person gets up and walks back to the sidewalk', () {
    final net = city(n: 1, block: 120);
    final sim = CrowdSim(net);
    final w = net.walkways.firstWhere((w) => w.kind == WalkwayKind.sidewalk && w.length > 60);
    final p = Pedestrian(id: 1);
    sim
      ..place(p, w, w.length / 2, 1)
      ..knockDown(p);
    // Thrown 4 m out into the road.
    final mid = w.positionAt(w.length / 2, Vector3.zero());
    final road = net.nearestLane(mid, maxSide: 12, lanesOnly: false)!;
    final lane = road.path.positionAt(road.distance, Vector3.zero());
    p.position.setFrom(mid + (lane - mid).normalized() * 4);
    expect(onAsphalt(net, p.position), isTrue);
    sim.getUp(p);
    Vector3 drawn() => p.position + p.rootOffset;
    var last = drawn(), biggest = 0.0, walkedBack = false;
    for (var i = 0; i < 30 * 10; i++) {
      sim.step(dt);
      final now = drawn();
      biggest = math.max(biggest, now.distanceTo(last));
      last = now;
      if (p.mode == PedestrianMode.leaveSpot) walkedBack = true;
    }
    expect(walkedBack, isTrue, reason: 'walked to the sidewalk');
    expect(p.mode, PedestrianMode.walk);
    expect(onAsphalt(net, p.position), isFalse);
    expect(biggest, lessThan(0.09), reason: 'no jump back onto the sidewalk');
  });

  test('told to flee, a person runs away from the car, then walks on', () {
    final net = city(n: 1, block: 120);
    final sim = CrowdSim(net);
    final w = net.walkways.firstWhere((w) => w.kind == WalkwayKind.sidewalk && w.length > 60);
    final p = Pedestrian(id: 1);
    sim
      ..place(p, w, w.length / 2, 1)
      ..step(dt);
    final car = p.position + p.facing * 6; // ahead of them
    final start = p.position.distanceTo(car);
    sim.flee(p, car);
    expect(p.mode, PedestrianMode.flee);
    for (var i = 0; i < 30 * 2; i++) {
      sim.step(dt);
    }
    expect(p.clip, 'run');
    expect(p.position.distanceTo(car), greaterThan(start + 6), reason: 'ran from it');
    for (var i = 0; i < 30 * 6; i++) {
      sim.step(dt);
    }
    expect(p.mode, PedestrianMode.walk);
  });

  test('knocked down, a person lies until told to get up, then walks on', () {
    final net = city(n: 1, block: 120);
    final sim = CrowdSim(net);
    final w = net.walkways.firstWhere((w) => w.kind == WalkwayKind.sidewalk);
    final p = Pedestrian(id: 1);
    sim
      ..place(p, w, 20, 1)
      ..knockDown(p);
    for (var i = 0; i < 30 * 3; i++) {
      sim.step(dt);
    }
    expect(p.mode, PedestrianMode.down);
    sim.getUp(p);
    expect(p.clip, 'get_up');
    for (var i = 0; i < 30 * 2; i++) {
      sim.step(dt);
    }
    expect(p.mode, PedestrianMode.walk);
    expect(p.way, isNotNull);
  });
}
