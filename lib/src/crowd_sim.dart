import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

import 'crowd_components.dart';

/// What a pedestrian is doing.
enum PedestrianMode {
  /// Walking a sidewalk or round a corner.
  walk,

  /// Waiting at a crossing's kerb for the lights or a gap.
  wait,

  /// Walking over a crossing.
  cross,

  /// Going to a spot (a bench, a chat, a stop).
  toSpot,

  /// At a spot: sitting, chatting, waiting.
  atSpot,

  /// Leaving a spot, back to a walkway.
  leaveSpot,

  /// Running away from a car.
  flee,

  /// Stepping out of a car's way.
  dodge,

  /// Knocked down (a ragdoll).
  down,

  /// Getting up again.
  getUp,
}

/// A spot as the crowd sees it: its component and where its slots are.
final class CrowdSpotPlace {
  /// [spot] at [position], its front [forward] and its side [right] (level,
  /// unit).
  CrowdSpotPlace(this.spot, this.position, this.forward, this.right);

  /// The spot.
  final CrowdSpot3DComponent spot;

  /// Where it is, and which ways it faces.
  final Vector3 position, forward, right;

  /// Where slot [i] is and which way someone there faces.
  (Vector3, Vector3) slot(int i) {
    final n = math.max(1, spot.capacity);
    switch (spot.kind) {
      case CrowdSpotKind.bench:
      case CrowdSpotKind.wait:
        final x = (i - (n - 1) / 2) * spot.spacing;
        return (position + right * x, Vector3.copy(forward));
      case CrowdSpotKind.chat:
        // A ring, each facing its middle.
        final a = 2 * math.pi * i / n;
        final out = (forward * math.cos(a) + right * math.sin(a)) * math.max(0.55, spot.spacing * n / (2 * math.pi));
        return (position + out, -(out.normalized()));
    }
  }
}

/// A pedestrian: where they are on the walkways (or off them, going to or
/// from a spot), how fast they walk and what they are doing.
final class Pedestrian {
  /// A pedestrian walking at about [speed] m/s, [spread] across walkways
  /// (-1 their left edge, 1 their right).
  Pedestrian({this.entity, this.id = 0, this.speed = 1.4, this.spread = 0, this.restless = 0.5});

  /// Their entity.
  final Entity? entity;

  /// Their number.
  final int id;

  /// Their walking speed, m/s.
  double speed;

  /// Where across a walkway they like to be (-1..1).
  double spread;

  /// How often they stop at spots (0..1).
  double restless;

  /// The walkway they are on, how far along, and which way (1 its way, -1
  /// back).
  Walkway? way;

  /// See [way].
  double s = 0;

  /// See [way].
  int dir = 1;

  /// How far right of the walkway's middle they are (its own right).
  double lateral = 0;

  /// What they are doing.
  PedestrianMode mode = PedestrianMode.walk;

  /// Their speed now, m/s.
  double v = 0;

  /// Seconds into what they are doing (or left of it).
  double timer = 0;

  /// Where they are, and the way they face (level, unit).
  final Vector3 position = Vector3.zero(), facing = Vector3(0, 0, 1);

  /// Where they walk to off the walkways.
  Vector3? goal;

  /// The crossing they wait for, or the walkway they will take next.
  Walkway? next;

  /// The spot they are at or going to, and their slot there.
  CrowdSpotPlace? spot;

  /// See [spot].
  int slot = -1;

  /// Whether the navmesh crowd moves them now (near the player): their
  /// [position] is then the crowd's, and the crowd steers to [steer].
  bool inCrowd = false;

  /// Where the crowd should take them (in the crowd).
  final Vector3 steer = Vector3.zero();

  /// How far from [position] their clip's root is drawn (level, metres):
  /// back on the seat while sitting, easing as the clips cross-fade.
  final Vector3 rootOffset = Vector3.zero();

  /// The clip they should play, whether it loops and how fast.
  String clip = 'idle';

  /// See [clip].
  bool clipLoop = true;

  /// See [clip].
  double clipSpeed = 1;

  /// The way they run from, while fleeing or dodging.
  final Vector3 away = Vector3.zero();

  double _spotCheckIn = 0, _spotTime = 0;
  int _idleKind = 0;

  @override
  String toString() => 'ped$id(${mode.name} on $way at ${s.toStringAsFixed(1)})';
}

/// The crowd's walking, without entities: people walk the walkways, keep
/// right and out of each other's way, choose their turns at corners, wait
/// at crossings for the lights (or a gap), stop at spots, and dodge, flee,
/// fall and get up when told to.
final class CrowdSim {
  /// People on [network]'s walkways.
  CrowdSim(this.network, {math.Random? random}) : random = random ?? math.Random(1);

  /// The roads (and their walkways).
  TrafficNetwork network;

  /// Its choices.
  final math.Random random;

  /// The people.
  final List<Pedestrian> people = [];

  /// The spots people may stop at.
  final List<CrowdSpotPlace> spots = [];

  /// Whether a crossing without lights is clear of traffic for [seconds]
  /// (the system asks the traffic); always, when not given.
  bool Function(Walkway crossing, double seconds)? gapClear;

  /// The natural speeds of the walk and run clips, m/s.
  double walkClipSpeed = 1.82, runClipSpeed = 5.9;

  /// How far back `sit_enter` takes the hips (the sitting clips sit over
  /// their root, so it is drawn this far behind where they stood), and how
  /// far on `get_up` ends (a step forward), metres.
  double seatBack = 0.263, getUpStep = 0.163;

  /// The seat height the sitting clips sit at, metres: someone on a higher
  /// or lower bench (`CrowdSpot3DComponent.seatHeight`) is drawn that much
  /// higher or lower.
  double seatHeight = 0.5;

  /// How long the clips cross-fade, seconds: [Pedestrian.rootOffset] moves
  /// over the same time, so the hips stay put.
  double crossfade = 0.25;

  /// Seconds run.
  double time = 0;

  final Map<Walkway, List<Pedestrian>> _on = {};

  /// Puts [p] on [way] at [s], walking [dir].
  void place(Pedestrian p, Walkway way, double s, int dir) {
    p
      ..way = way
      ..s = s.clamp(0.0, way.length)
      ..dir = dir
      ..mode = PedestrianMode.walk
      ..v = p.speed
      ..timer = 0
      ..goal = null
      ..next = null
      ..spot = null
      ..slot = -1
      ..clip = 'walk'
      ..clipLoop = true
      .._spotCheckIn = random.nextDouble() * 3
      .._idleKind = random.nextInt(3);
    p.lateral = _lateralTarget(p);
    p.rootOffset.setZero();
    _pose(p);
    if (!people.contains(p)) people.add(p);
  }

  /// Takes [p] away.
  void remove(Pedestrian p) {
    _leaveSpot(p);
    people.remove(p);
  }

  /// Tells [p] to step out of the way of something coming from [from].
  void dodge(Pedestrian p, Vector3 from) {
    if (!_canReact(p) || p.mode == PedestrianMode.dodge) return;
    _leaveSpot(p);
    p
      ..mode = PedestrianMode.dodge
      ..timer = 0.9
      ..away.setFrom(p.position - from);
    p.away.y = 0;
    if (p.away.length2Safe > 1e-6) p.away.normalize();
  }

  /// Tells [p] to run from something at [from] for a few seconds.
  void flee(Pedestrian p, Vector3 from) {
    if (!_canReact(p)) return;
    _leaveSpot(p);
    p
      ..mode = PedestrianMode.flee
      ..timer = 3 + random.nextDouble() * 2.5
      ..away.setFrom(p.position - from);
    p.away.y = 0;
    if (p.away.length2Safe > 1e-6) p.away.normalize();
    final way = p.way;
    if (way != null) {
      // Along their walkway, the way that takes them from it.
      final t = way.tangentAt(p.s, Vector3.zero());
      p.dir = t.dot(p.away) >= 0 ? 1 : -1;
    }
  }

  /// [p] was knocked down: the system lets them lie, then [getUp].
  void knockDown(Pedestrian p) {
    _leaveSpot(p);
    p
      ..mode = PedestrianMode.down
      ..timer = 0
      ..v = 0
      ..clip = 'hit'
      ..clipLoop = false;
  }

  /// [p] gets up where they lie: [getUpSeconds], then back on their way.
  void getUp(Pedestrian p, {double getUpSeconds = 1.5}) {
    p
      ..mode = PedestrianMode.getUp
      ..timer = getUpSeconds
      ..clip = 'get_up'
      ..clipLoop = false
      ..clipSpeed = 1;
  }

  bool _canReact(Pedestrian p) => p.mode != PedestrianMode.down && p.mode != PedestrianMode.getUp;

  /// One step of [dt] seconds.
  void step(double dt) {
    time += dt;
    _on.clear();
    for (final p in people) {
      final w = p.way;
      if (w != null && _onWay(p)) (_on[w] ??= []).add(p);
    }
    for (final list in _on.values) {
      list.sort((a, b) => a.s.compareTo(b.s));
    }
    for (final p in people) {
      _stepOne(p, dt);
    }
  }

  static bool _onWay(Pedestrian p) =>
      p.mode == PedestrianMode.walk || p.mode == PedestrianMode.cross || p.mode == PedestrianMode.flee || p.mode == PedestrianMode.dodge;

  void _stepOne(Pedestrian p, double dt) {
    // In the crowd, its position is the crowd's: find it on its walkway.
    if (p.inCrowd && _onWay(p)) _reproject(p);
    switch (p.mode) {
      case PedestrianMode.walk:
      case PedestrianMode.cross:
        _walk(p, dt, p.mode == PedestrianMode.cross ? 1.12 : 1);
        if (p.mode == PedestrianMode.walk) _maybeSpot(p, dt);
      case PedestrianMode.flee:
        _walk(p, dt, 0, run: true);
        p.timer -= dt;
        if (p.timer <= 0) p.mode = _onFoot(p);
      case PedestrianMode.dodge:
        p.timer -= dt;
        // A quick sidestep, out across the walkway.
        final way = p.way;
        if (way != null) {
          final t = way.tangentAt(p.s, Vector3.zero());
          final right = Vector3(t.z, 0, -t.x);
          final side = right.dot(p.away) >= 0 ? 1.0 : -1.0;
          p.lateral = (p.lateral + side * 2.2 * dt).clamp(-way.width / 2 - 0.6, way.width / 2 + 0.6);
        }
        p
          ..v = 0.3
          ..clip = 'dodge'
          ..clipLoop = false
          ..clipSpeed = 1;
        if (!p.inCrowd) _pose(p);
        if (p.timer <= 0) p.mode = _onFoot(p);
      case PedestrianMode.wait:
        _wait(p, dt);
      case PedestrianMode.toSpot:
        _goTo(p, dt, arrived: () => _arriveAtSpot(p));
      case PedestrianMode.atSpot:
        _atSpot(p, dt);
      case PedestrianMode.leaveSpot:
        _goTo(p, dt, arrived: () => _backOnWalkway(p));
      case PedestrianMode.down:
        p.timer += dt;
      case PedestrianMode.getUp:
        p.timer -= dt;
        if (p.timer <= 0) _stoodUp(p);
    }
    // Where the clip's root is drawn: back on the seat while sitting.
    final bench = p.spot?.spot;
    final sitting = bench != null && (p.clip == 'sit_idle' || p.clip == 'sit_talk' || p.clip == 'sit_exit');
    final wantX = sitting ? -p.facing.x * seatBack : 0.0, wantZ = sitting ? -p.facing.z * seatBack : 0.0;
    // +Y is down: a higher seat lifts them.
    final wantY = sitting ? seatHeight - bench.seatHeight : 0.0;
    final dx = wantX - p.rootOffset.x, dy = wantY - p.rootOffset.y, dz = wantZ - p.rootOffset.z;
    final d = math.sqrt(dx * dx + dy * dy + dz * dz);
    if (d > 0) {
      final rate = math.max(seatBack, (dy).abs()) / math.max(crossfade, 1e-3) * dt;
      final k = math.min(1.0, rate / d);
      p.rootOffset
        ..x += dx * k
        ..y += dy * k
        ..z += dz * k;
    }
  }

  // ── Walking ────────────────────────────────────────────────────────────

  double _lateralTarget(Pedestrian p) {
    final way = p.way;
    if (way == null) return 0;
    final usable = math.max(0.0, way.width / 2 - 0.4);
    // Their own place, and to their right of anyone coming the other way.
    return (p.spread * usable * 0.7 + p.dir * usable * 0.3).clamp(-usable, usable);
  }

  void _walk(Pedestrian p, double dt, double pace, {bool run = false}) {
    final way = p.way;
    if (way == null) return;
    var want = run ? p.speed * 2.6 : p.speed * pace;
    var lateral = _lateralTarget(p);
    // Out of others' way on this walkway.
    final here = _on[way];
    if (here != null) {
      for (final o in here) {
        if (identical(o, p)) continue;
        final ds = (o.s - p.s) * p.dir;
        if (ds <= 0 || ds > 3.5) continue;
        final dl = (o.lateral - p.lateral).abs();
        if (o.dir == p.dir) {
          // Someone slower just ahead: slow, or pass on the left.
          if (ds < 1.6 && dl < 0.6 && o.v < want) {
            want = math.min(want, math.max(o.v, 0.2));
            lateral -= p.dir * 0.6;
          }
        } else if (dl < 0.75) {
          // Coming the other way: keep further right.
          lateral += p.dir * 0.55;
        }
      }
    }
    final usable = math.max(0.0, way.width / 2 - 0.3);
    lateral = lateral.clamp(-usable, usable);
    p.v += (want - p.v).clamp(-3 * dt, 2 * dt);
    p.lateral += (lateral - p.lateral).clamp(-0.8 * dt, 0.8 * dt);
    p
      ..clip = run ? 'run' : 'walk'
      ..clipLoop = true
      ..clipSpeed = math.max(0.3, p.v / (run ? runClipSpeed : walkClipSpeed));
    if (p.inCrowd) {
      // The crowd walks them; aim it a little way on. Not far: the navmesh
      // covers the roads too, and a far point round a corner is a short cut
      // over the asphalt.
      _ahead(p, 1.2 + p.v * 0.6, p.steer);
      final atEnd = p.dir > 0 ? p.s >= way.length - 0.6 : p.s <= 0.6;
      if (atEnd) _arrive(p);
      return;
    }
    p.s += p.dir * p.v * dt;
    if (p.s > way.length || p.s < 0) {
      _arrive(p);
    }
    _pose(p);
  }

  /// At the end of their walkway: on along another, or wait to cross.
  void _arrive(Pedestrian p) {
    final way = p.way!;
    final node = p.dir > 0 ? way.end : way.start;
    final overshoot = p.dir > 0 ? p.s - way.length : -p.s;
    if (p.mode == PedestrianMode.cross) p.mode = PedestrianMode.walk;
    final options = node.ways.where((w) => !identical(w, way)).toList();
    final fleeing = p.mode == PedestrianMode.flee;
    Walkway? pick;
    if (options.isEmpty) {
      // A dead end: back the way they came.
      pick = way;
    } else {
      double weight(Walkway w) => switch (w.kind) {
        WalkwayKind.crossing => fleeing ? 0 : 0.6,
        WalkwayKind.corner => 1,
        WalkwayKind.sidewalk => 1,
      };
      final total = options.fold(0.0, (a, w) => a + weight(w));
      var r = random.nextDouble() * total;
      for (final w in options) {
        r -= weight(w);
        if (r <= 0) {
          pick = w;
          break;
        }
      }
      pick ??= options.firstWhere((w) => w.kind != WalkwayKind.crossing, orElse: () => options.first);
    }
    if (pick.kind == WalkwayKind.crossing && !fleeing) {
      p
        ..next = pick
        ..mode = PedestrianMode.wait
        ..timer = 0
        ..v = 0
        ..s = p.dir > 0 ? way.length : 0;
      _pose(p);
      return;
    }
    _onto(p, pick, node, math.max(0, overshoot));
  }

  /// Onto [way] from [node], [into] metres along.
  void _onto(Pedestrian p, Walkway way, WalkNode node, double into) {
    final fromStart = identical(way.start, node);
    p
      ..way = way
      ..dir = fromStart ? 1 : -1
      ..s = fromStart ? math.min(into, way.length) : math.max(0, way.length - into);
    // Its own walkway's right may flip: keep the same side of the person.
    p.lateral = _lateralTarget(p);
  }

  void _wait(Pedestrian p, double dt) {
    final crossing = p.next!;
    final way = p.way!;
    final node = p.dir > 0 ? way.end : way.start;
    p.timer += dt;
    final seconds = crossing.length / (p.speed * 1.12) + 1;
    final go = p.timer > 0.6 + (p.id % 5) * 0.15 &&
        crossing.walkSignal(seconds) &&
        (crossing.signalled || (gapClear?.call(crossing, seconds) ?? true));
    if (go) {
      p.mode = PedestrianMode.cross;
      _onto(p, crossing, node, 0);
      p.v = p.speed * 0.6;
      return;
    }
    // Waited long at a crossing without lights: go another way.
    if (!crossing.signalled && p.timer > 40) {
      final other = node.ways.where((w) => !identical(w, crossing) && !identical(w, way)).toList();
      if (other.isNotEmpty) {
        p.mode = PedestrianMode.walk;
        _onto(p, other[random.nextInt(other.length)], node, 0);
        return;
      }
    }
    p
      ..v = 0
      ..clip = (p._idleKind == 0 ? 'idle_breathing' : 'idle')
      ..clipLoop = true
      ..clipSpeed = 1;
    // At the kerb, facing over the road; spread along it.
    final t = crossing.tangentAt(identical(crossing.start, node) ? 0.5 : crossing.length - 0.5, Vector3.zero());
    if (!identical(crossing.start, node)) t.scale(-1);
    final along = Vector3(t.z, 0, -t.x);
    final target = node.position + t * 0.2 + along * (p.spread * 1.1);
    if (p.inCrowd) {
      p.steer.setFrom(target);
    } else {
      p.position.setFrom(target);
    }
    p.facing.setFrom(t);
  }

  // ── Spots ──────────────────────────────────────────────────────────────

  void _maybeSpot(Pedestrian p, double dt) {
    p._spotCheckIn -= dt;
    if (p._spotCheckIn > 0) return;
    p._spotCheckIn = 2 + random.nextDouble() * 2;
    if (spots.isEmpty || random.nextDouble() > 0.12 * p.restless * 2) return;
    for (final place in spots) {
      final spot = place.spot;
      if (place.position.distanceTo(p.position) > 12) continue;
      while (spot.taken.length < spot.capacity) {
        spot.taken.add(null);
      }
      final free = [for (var i = 0; i < spot.capacity; i++) if (spot.taken[i] == null) i];
      if (free.isEmpty) continue;
      final i = free[random.nextInt(free.length)];
      spot.taken[i] = p;
      final (at, _) = place.slot(i);
      p
        ..spot = place
        ..slot = i
        ..goal = at
        ..mode = PedestrianMode.toSpot;
      return;
    }
  }

  void _goTo(Pedestrian p, double dt, {required void Function() arrived}) {
    final goal = p.goal;
    if (goal == null) {
      arrived();
      return;
    }
    final to = Vector3(goal.x - p.position.x, 0, goal.z - p.position.z);
    final d = to.length;
    if (d < (p.inCrowd ? 0.3 : 0.02)) {
      arrived();
      return;
    }
    p.v += (p.speed - p.v).clamp(-3 * dt, 2 * dt);
    p
      ..clip = 'walk'
      ..clipLoop = true
      ..clipSpeed = math.max(0.3, p.v / walkClipSpeed);
    to.scale(1 / d);
    p.facing.setFrom(to);
    if (p.inCrowd) {
      p.steer.setFrom(goal);
      return;
    }
    final stepLen = math.min(d, p.v * dt);
    p.position
      ..x += to.x * stepLen
      ..z += to.z * stepLen
      ..y += (goal.y - p.position.y) * math.min(1, stepLen / math.max(d, 1e-6));
  }

  void _arriveAtSpot(Pedestrian p) {
    final place = p.spot!;
    final (at, face) = place.slot(p.slot);
    p
      ..mode = PedestrianMode.atSpot
      ..v = 0
      ..timer = place.spot.dwell * (0.6 + random.nextDouble() * 0.8)
      .._spotTime = 0;
    if (!p.inCrowd) p.position.setFrom(at);
    p.facing.setFrom(face);
    if (place.spot.kind == CrowdSpotKind.bench) {
      p
        ..clip = 'sit_enter'
        ..clipLoop = false
        ..clipSpeed = 1;
      p.goal = null;
    }
  }

  void _atSpot(Pedestrian p, double dt) {
    final place = p.spot!;
    final kind = place.spot.kind;
    p
      ..timer -= dt
      .._spotTime += dt;
    final (at, face) = place.slot(p.slot);
    if (p.inCrowd) {
      p.steer.setFrom(at);
    } else {
      // Settled where the crowd left them, onto their slot.
      p.position.add((at - p.position) * math.min(1.0, dt * 6));
    }
    p.facing.setFrom(face);
    switch (kind) {
      case CrowdSpotKind.bench:
        // Sit down (1.3 s), sit or chat, get up (1 s) near the end.
        if (p.timer < 1.05) {
          p
            ..clip = 'sit_exit'
            ..clipLoop = false;
        } else if (p._spotTime < 1.3) {
          p
            ..clip = 'sit_enter'
            ..clipLoop = false;
        } else {
          final talking = place.spot.taken.where((x) => x != null).length > 1 && p._idleKind != 2;
          p
            ..clip = talking ? 'sit_talk' : 'sit_idle'
            ..clipLoop = true;
        }
      case CrowdSpotKind.chat:
        p
          ..clip = switch (p._idleKind) {
            0 => 'talk',
            1 => 'idle',
            _ => 'phone',
          }
          ..clipLoop = true;
      case CrowdSpotKind.wait:
        p
          ..clip = switch (p._idleKind) {
            0 => 'wait_arms',
            1 => 'phone',
            _ => 'idle_breathing',
          }
          ..clipLoop = true;
    }
    p.clipSpeed = 1;
    if (p.timer <= 0) {
      final near = network.nearestWalkway(p.position, reach: 30);
      _leaveSpot(p);
      if (near == null) {
        p.mode = PedestrianMode.walk;
        return;
      }
      final back = Vector3.zero();
      near.way.positionAt(near.distance, back);
      p
        ..goal = back
        ..mode = PedestrianMode.leaveSpot;
    }
  }

  void _leaveSpot(Pedestrian p) {
    final place = p.spot;
    if (place != null && p.slot >= 0 && p.slot < place.spot.taken.length && identical(place.spot.taken[p.slot], p)) {
      place.spot.taken[p.slot] = null;
    }
    p
      ..spot = null
      ..slot = -1;
  }

  /// Up on their feet (the clip ended a step on): back to the walkway,
  /// walking there first when they lie off it (in the road).
  void _stoodUp(Pedestrian p) {
    p.position.add(p.facing * getUpStep);
    p.rootOffset.sub(p.facing * getUpStep);
    final near = network.nearestWalkway(p.position, reach: 40);
    if (near == null || near.side.abs() <= near.way.width / 2 + 0.3) {
      _backOnWalkway(p);
      return;
    }
    final back = Vector3.zero();
    near.way.positionAt(near.distance, back);
    final t = near.way.tangentAt(near.distance, Vector3.zero());
    final lateral = near.side.clamp(-near.way.width / 2, near.way.width / 2);
    back
      ..x += t.z * lateral
      ..z += -t.x * lateral;
    p
      ..goal = back
      ..mode = PedestrianMode.leaveSpot;
  }

  /// Walking on after a dodge or a run: still crossing, on a crossing.
  static PedestrianMode _onFoot(Pedestrian p) => p.way?.kind == WalkwayKind.crossing ? PedestrianMode.cross : PedestrianMode.walk;

  /// Back on the nearest walkway, walking on.
  void _backOnWalkway(Pedestrian p) {
    final near = network.nearestWalkway(p.position, reach: 40);
    p.goal = null;
    if (near == null) {
      p.mode = PedestrianMode.walk;
      return;
    }
    final way = near.way;
    final t = way.tangentAt(near.distance, Vector3.zero());
    p
      ..way = way
      ..mode = way.kind == WalkwayKind.crossing ? PedestrianMode.cross : PedestrianMode.walk
      ..s = near.distance
      ..dir = t.dot(p.facing) >= 0 ? 1 : -1
      // Where they are: walking eases them in to their own place.
      ..lateral = near.side.clamp(-way.width / 2 - 1, way.width / 2 + 1)
      ..v = 0;
  }

  // ── Where they are ─────────────────────────────────────────────────────

  /// Their place from their walkway, and the way they face.
  void _pose(Pedestrian p) {
    final way = p.way;
    if (way == null) return;
    way.positionAt(p.s, p.position);
    final t = way.tangentAt(p.s, Vector3.zero());
    // Right of the walkway's own way: (tz, 0, -tx) for up -Y.
    p.position
      ..x += t.z * p.lateral
      ..z += -t.x * p.lateral;
    if (p.mode != PedestrianMode.dodge) p.facing.setFrom(t * p.dir.toDouble());
  }

  /// The point [distance] ahead of [p] along their way, into [out].
  void _ahead(Pedestrian p, double distance, Vector3 out) {
    final way = p.way!;
    final s = (p.s + p.dir * distance).clamp(0.0, way.length);
    way.positionAt(s, out);
    final t = way.tangentAt(s, Vector3.zero());
    out
      ..x += t.z * p.lateral
      ..z += -t.x * p.lateral;
  }

  /// In the crowd: where along their walkway the crowd has put them.
  void _reproject(Pedestrian p) {
    final way = p.way;
    if (way == null) return;
    final n = way.nearest(p.position);
    p
      ..s = n.distance
      ..lateral = n.side.clamp(-way.width, way.width);
    final t = way.tangentAt(p.s, Vector3.zero());
    if (p.mode != PedestrianMode.dodge) p.facing.setFrom(t * p.dir.toDouble());
  }
}

extension on Vector3 {
  double get length2Safe => x * x + y * y + z * z;
}
