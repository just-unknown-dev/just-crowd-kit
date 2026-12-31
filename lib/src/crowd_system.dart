import 'dart:math' as math;

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

import 'crowd_components.dart';
import 'crowd_sim.dart';

/// Runs a level's pedestrians on the traffic network's walkways: spawns
/// them round the player from [CrowdSettings3DComponent] (out of view, kept
/// in a pool), walks them ([CrowdSim]), hands the nearest to the navigation
/// kit's crowd (with a navmesh), plays their clips, tells the traffic about
/// those on the road, and keeps them out of the cars' way: they dodge, run,
/// and a car that hits one knocks them down (a ragdoll) until they get up.
///
/// Needs the traffic kit's [TrafficSystem] (its network). The player is the
/// first `StreamingSourceComponent`, else [focus]; out of [view] is where
/// people spawn unseen.
class CrowdSystem extends System implements OriginShiftListener {
  /// A system at [quality].
  CrowdSystem({this.focus, this.view, this.quality = CrowdQuality.desktop}) {
    // Before the traffic: people on the road are told to it the same step.
    priority = SystemPriorities.playerControl + 1;
  }

  /// Where the player is, when no entity streams.
  Vector3? Function()? focus;

  /// Where the player looks from and which way.
  TrafficView? Function()? view;

  /// How many people.
  CrowdQuality quality;

  /// How long someone knocked down lies before getting up, seconds.
  double downSeconds = 3.5;

  /// How fast a car must hit someone to knock them down, m/s.
  double knockDownSpeed = 2.5;

  /// The walking, without entities; null before the first update.
  CrowdSim? get sim => _sim;

  CrowdSim? _sim;
  TrafficNetwork? _network;
  final Map<int, List<Entity>> _pool = {};
  final List<Entity> _people = [];
  double _tick = 0, _spotTick = 0;
  int _ids = 0;
  bool _filled = false;
  final Vector3 _p = Vector3.zero(), _q = Vector3.zero();
  final Quaternion _rot = Quaternion.identity();

  /// The people it has spawned and not let go.
  List<Entity> get people => List.unmodifiable(_people);

  @override
  List<Type> get requiredComponents => const [];

  @override
  Iterable<Entity> get entities => const [];

  @override
  void onAddedToWorld() => world.floatingOrigin.addListener(this);

  @override
  void onRemovedFromWorld() {
    world.floatingOrigin.removeListener(this);
    for (final e in [..._people, for (final l in _pool.values) ...l]) {
      if (e.isAlive) world.destroyEntity(e);
    }
    _people.clear();
    _pool.clear();
  }

  @override
  void onOriginShift(Vector3 by) {
    for (final p in _sim?.people ?? const <Pedestrian>[]) {
      p.position.sub(by);
      p.steer.sub(by);
      p.goal?.sub(by);
    }
    for (final s in _sim?.spots ?? const <CrowdSpotPlace>[]) {
      s.position.sub(by);
    }
  }

  CrowdSettings3DComponent? get _settings {
    for (final e in world.query(const [CrowdSettings3DComponent])) {
      return e.getComponent<CrowdSettings3DComponent>();
    }
    return null;
  }

  /// Where the player is now.
  Vector3? get player {
    for (final e in world.query(const [StreamingSourceComponent, TransformComponent])) {
      if (!e.getComponent<StreamingSourceComponent>()!.enabled || !e.isActiveInHierarchy) continue;
      return e.getComponent<TransformComponent>()!.position;
    }
    return focus?.call() ?? view?.call()?.position;
  }

  /// Lets everyone go (kept for spawning again).
  void clear() {
    for (final e in [..._people]) {
      _letGo(e);
    }
    _filled = false;
  }

  @override
  void update(double deltaTime) {
    final traffic = world.getSystem<TrafficSystem>();
    final net = traffic?.network;
    if (traffic == null || net == null) return;
    _forgetDestroyed();
    if (!identical(net, _network)) {
      // The roads were built again: start over on them.
      for (final e in [..._people]) {
        _letGo(e);
      }
      _network = net;
      _sim = CrowdSim(net, random: math.Random(_settings?.seed ?? 1))..gapClear = (w, s) => _gapClear(traffic, w, s);
      _filled = false;
      _spotTick = 0;
    }
    if (deltaTime <= 0) return;
    final sim = _sim!;
    _spotTick -= deltaTime;
    if (_spotTick <= 0) {
      _spotTick = 1;
      _gatherSpots(sim);
    }
    // People in the crowd are where it walked them.
    for (final e in _people) {
      final c = e.getComponent<Pedestrian3DComponent>()!;
      if (c.person.inCrowd) c.person.position.setFrom(e.getComponent<TransformComponent>()!.position);
    }
    _threats(sim, traffic);
    sim.step(deltaTime);
    for (final e in _people) {
      _apply(e, e.getComponent<Pedestrian3DComponent>()!, traffic, deltaTime);
    }
    _tick -= deltaTime;
    if (_tick <= 0) {
      _tick = 0.25;
      _manage(sim);
    }
  }

  // ── Spots ──────────────────────────────────────────────────────────────

  void _gatherSpots(CrowdSim sim) {
    final keep = <CrowdSpotPlace>[];
    for (final e in world.query(const [CrowdSpot3DComponent, TransformComponent])) {
      if (!e.isActiveInHierarchy) continue;
      final spot = e.getComponent<CrowdSpot3DComponent>()!;
      final t = e.getComponent<TransformComponent>()!;
      t.rotationInto(_rot);
      final forward = Vector3(0, 0, -1);
      _rot.rotate(forward);
      forward
        ..y = 0
        ..normalize();
      final right = Vector3(forward.z, 0, -forward.x);
      // Where people stand: on the ground at the spot (before a bench's
      // seat, which they sit back on to).
      keep.add(CrowdSpotPlace(spot, Vector3.copy(t.position), forward, right));
    }
    sim.spots
      ..clear()
      ..addAll(keep);
  }

  // ── Cars ───────────────────────────────────────────────────────────────

  /// People step out of the way of cars coming at them, run from cars off
  /// the road, and are knocked down by cars that hit them.
  void _threats(CrowdSim sim, TrafficSystem traffic) {
    if (sim.people.isEmpty) return;
    // People by 16 m square.
    _grid.clear();
    for (final p in sim.people) {
      (_grid[_cell((p.position.x / 16).floor(), (p.position.z / 16).floor())] ??= []).add(p);
    }
    for (final e in traffic.cars) {
      final c = e.getComponent<TrafficCar3DComponent>()!;
      // A traffic car is on its lanes, unless it is a wreck.
      _threat(sim, e, c.car.speed, c.car.agent.halfLength, c.car.agent.halfWidth, e.getComponent<RigidBody3DComponent>()?.linearVelocity, () => c.wrecked);
    }
    for (final e in world.query(const [TrafficObstacle3DComponent, TransformComponent])) {
      final o = e.getComponent<TrafficObstacle3DComponent>()!;
      final body = e.getComponent<RigidBody3DComponent>();
      if (!o.enabled || body == null) continue;
      final at = e.getComponent<TransformComponent>()!.position;
      _threat(sim, e, body.linearVelocity.length, o.halfLength, o.halfWidth, body.linearVelocity,
          () => traffic.network?.nearestLane(at, maxSide: 3.5, lanesOnly: false) == null);
    }
  }

  final Map<int, List<Pedestrian>> _grid = {};
  static int _cell(int x, int z) => (x & 0xFFFF) << 16 | (z & 0xFFFF);
  final Vector3 _forward = Vector3.zero();

  /// The vehicle [e] at [speed] (its body's [velocity] when it has one
  /// moving), [halfLength] by [halfWidth]: who it hits, who steps aside,
  /// who runs. [offRoad] is asked only when someone is near.
  void _threat(CrowdSim sim, Entity e, double speed, double halfLength, double halfWidth, Vector3? velocity, bool Function() offRoad) {
    final t = e.getComponent<TransformComponent>()!;
    final f = _forward;
    if (velocity != null && velocity.x * velocity.x + velocity.z * velocity.z > 0.25) {
      f.setFrom(velocity);
      speed = velocity.length;
    } else {
      if (speed < 1.0) return;
      t.rotationInto(_rot);
      f.setValues(0, 0, -1);
      _rot.rotate(f);
    }
    if (speed < 1.0) return;
    f
      ..y = 0
      ..normalize();
    final at = t.position;
    final rx = f.z, rz = -f.x;
    final reach = halfLength + speed * 2 + 4;
    final cx = (at.x / 16).floor(), cz = (at.z / 16).floor();
    final r = (reach / 16).ceil();
    bool? off;
    for (var gx = cx - r; gx <= cx + r; gx++) {
      for (var gz = cz - r; gz <= cz + r; gz++) {
        final here = _grid[_cell(gx, gz)];
        if (here == null) continue;
        for (final p in here) {
          if (p.mode == PedestrianMode.down || p.mode == PedestrianMode.getUp) continue;
          final dx = p.position.x - at.x, dz = p.position.z - at.z;
          final along = dx * f.x + dz * f.z;
          final side = dx * rx + dz * rz;
          // Inside its footprint: its front half driving into them fast
          // enough knocks them down; its side or back brushing someone who
          // ran into it, they step away.
          if (along.abs() < halfLength + 0.3 && side.abs() < halfWidth + 0.3) {
            if (speed >= knockDownSpeed && along > -0.2 * halfLength) {
              _knockDown(sim, p, e, f * speed);
            } else if (p.mode != PedestrianMode.dodge) {
              sim.dodge(p, at);
            }
            continue;
          }
          if (along < 0 || along > reach) continue;
          final ttc = (along - halfLength) / speed;
          final ahead = side.abs() < halfWidth + 1.3 && ttc < 1.4;
          if (!ahead && (speed <= 6 || along >= 14 || side.abs() >= 8)) continue;
          off ??= offRoad();
          if (ahead) {
            // Coming right at them.
            if (speed > 9 || off) {
              sim.flee(p, at);
            } else {
              sim.dodge(p, at);
            }
          } else if (off) {
            // A car off the road, fast and near: run.
            sim.flee(p, at);
          }
        }
      }
    }
  }

  void _knockDown(CrowdSim sim, Pedestrian p, Entity vehicle, Vector3 velocity) {
    final e = p.entity;
    if (e == null) return;
    sim.knockDown(p);
    final ragdoll = e.getComponent<Ragdoll3DComponent>();
    // Thrown the way the car went, and up off the ground (+Y is down).
    final impulse = velocity * (70 * 0.7)
      ..y = -velocity.length * 25;
    ragdoll?.goLimp(impulse: impulse, bone: 'hips');
    e.getComponent<Pedestrian3DComponent>()!.downFor = 0;
    world.events.fire(PedestrianHitEvent(e, vehicle, velocity.length));
  }

  /// At a crossing without lights: whether no car will be on it for
  /// [seconds].
  bool _gapClear(TrafficSystem traffic, Walkway crossing, double seconds) {
    final a = crossing.approach;
    if (a == null) return true;
    for (final lane in a.incoming) {
      for (final o in lane.agents) {
        if (o.obstacle) continue;
        final toLine = lane.length - o.s;
        if (toLine < 0) continue;
        if (o.v < 0.5 && toLine > 3) continue; // stopped short
        if (toLine < o.v * (seconds + 1) + 6) return false;
      }
      // In the junction heading out over it.
    }
    for (final lane in a.outgoing) {
      for (final turn in lane.previous) {
        for (final o in turn.agents) {
          if (!o.obstacle) return false;
        }
      }
      for (final o in lane.agents) {
        if (!o.obstacle && o.s < 8) return false;
      }
    }
    return true;
  }

  // ── Spawning ───────────────────────────────────────────────────────────

  void _manage(CrowdSim sim) {
    final settings = _settings;
    final at = player;
    if (settings == null || at == null) return;
    final maxPeople = settings.maxPeople > 0 ? settings.maxPeople : quality.maxPeople;
    final radius = settings.radius > 0 ? settings.radius : quality.radius;
    final crowdRadius = settings.crowdRadius > 0 ? settings.crowdRadius : quality.crowdRadius;
    final eye = view?.call();
    for (final e in [..._people]) {
      final c = e.getComponent<Pedestrian3DComponent>()!;
      final pos = e.getComponent<TransformComponent>()!.position;
      final d = _level(pos, at);
      final lying = c.person.mode == PedestrianMode.down || c.person.mode == PedestrianMode.getUp;
      if (d > radius * 1.15 && !(lying && _seen(eye, pos, radius))) _letGo(e);
    }
    _crowd(sim, at, crowdRadius);
    if (!settings.enabled || !settings.hasModel) return;
    final ways = [
      for (final w in sim.network.walkways)
        if (w.kind != WalkwayKind.crossing && w.length > 4 && _level(w.positionAt(w.length / 2, _p), at) < radius + w.length / 2) w,
    ];
    var length = 0.0;
    for (final w in ways) {
      length += w.length;
    }
    final want = math.min(maxPeople, (settings.density * length / 100).round());
    var budget = _filled ? 3 : want;
    var tries = budget * 6;
    while (_people.length < want && budget > 0 && tries-- > 0 && ways.isNotEmpty) {
      final w = ways[sim.random.nextInt(ways.length)];
      final s = sim.random.nextDouble() * w.length;
      w.positionAt(s, _q);
      final d = _level(_q, at);
      if (d > radius) continue;
      if (_filled && (d < radius * 0.6 || _seen(eye, _q, radius))) continue;
      if (_crowded(sim, w, s)) continue;
      if (_spawn(sim, settings, w, s) != null) budget--;
    }
    if (_people.isNotEmpty || want == 0) _filled = true;
  }

  bool _seen(TrafficView? eye, Vector3 at, double radius) {
    if (eye == null) return false;
    final dx = at.x - eye.position.x, dz = at.z - eye.position.z;
    final d = math.sqrt(dx * dx + dz * dz);
    if (d < 20) return true;
    final f = eye.forward;
    final fl = math.sqrt(f.x * f.x + f.z * f.z);
    if (fl < 1e-6) return true;
    return (dx * f.x + dz * f.z) / (d * fl) > 0.45 && d < radius * 0.95;
  }

  bool _crowded(CrowdSim sim, Walkway w, double s) {
    for (final p in sim.people) {
      if (identical(p.way, w) && (p.s - s).abs() < 2.5) return true;
    }
    return false;
  }

  Entity? _spawn(CrowdSim sim, CrowdSettings3DComponent settings, Walkway w, double s) {
    final look = _pickLook(sim, settings);
    final pooled = _pool[look]?..removeWhere((e) => !e.isAlive);
    Entity e;
    if (pooled != null && pooled.isNotEmpty) {
      e = pooled.removeLast()..isActive = true;
      e.getComponent<Lod3DComponent>()?.shadowDistance = quality.shadowDistance;
    } else {
      final model = settings.modelOf(look);
      if (model.isEmpty) return null;
      final rng = sim.random;
      final materials = look >= 0 && look < settings.looks.length ? Map.of(settings.looks[look].materials) : <String, String>{};
      e = world.createEntityWithComponents([
        TransformComponent(scale: Vector3(1, 1, 1) * (0.93 + rng.nextDouble() * 0.12)),
        ModelComponent(model: model, materials: materials),
        AnimationPlayerComponent(clip: 'idle', loop: true, playing: true, crossfade: sim.crossfade),
        Ragdoll3DComponent(mass: 70, blendIn: 0.06, getUpSeconds: 0.5),
        Lod3DComponent(animationLod: true, shadowDistance: quality.shadowDistance),
      ], name: 'Pedestrian ${_ids + 1}');
      e.addComponent(
        Pedestrian3DComponent(
          Pedestrian(
            id: _ids++,
            entity: e,
            speed: settings.walkSpeed * (0.85 + rng.nextDouble() * 0.3),
            spread: rng.nextDouble() * 2 - 1,
            restless: rng.nextDouble(),
          ),
          look,
        ),
      );
    }
    final c = e.getComponent<Pedestrian3DComponent>()!;
    c.downFor = 0;
    sim.place(c.person, w, s, sim.random.nextBool() ? 1 : -1);
    final t = e.getComponent<TransformComponent>()!;
    _pose(t, c.person);
    t.settlePrevious();
    _people.add(e);
    return e;
  }

  int _pickLook(CrowdSim sim, CrowdSettings3DComponent settings) {
    final looks = settings.looks;
    if (looks.isEmpty) return -1;
    // A look with no model to wear (none of its own, none in the settings)
    // never comes.
    double weight(int i) => settings.modelOf(i).isEmpty ? 0 : math.max(0, looks[i].weight);
    var total = 0.0;
    for (var i = 0; i < looks.length; i++) {
      total += weight(i);
    }
    var r = sim.random.nextDouble() * total;
    var last = looks.length - 1;
    for (var i = 0; i < looks.length; i++) {
      final w = weight(i);
      if (w <= 0) continue;
      last = i;
      r -= w;
      if (r <= 0) return i;
    }
    return last;
  }

  /// Lets go of people whose entities someone destroyed: a level cleared, a
  /// game that took them away.
  void _forgetDestroyed() {
    if (_people.every((e) => e.isAlive)) return;
    _people.removeWhere((e) => !e.isAlive);
    final sim = _sim;
    if (sim == null) return;
    for (final person in [...sim.people]) {
      if (person.entity?.isAlive ?? true) continue;
      sim.remove(person);
    }
  }

  void _letGo(Entity e) {
    final c = e.getComponent<Pedestrian3DComponent>();
    _people.remove(e);
    if (c == null) return;
    _sim?.remove(c.person);
    _leaveCrowd(e, c.person);
    final ragdoll = e.getComponent<Ragdoll3DComponent>();
    if (ragdoll != null && ragdoll.isLimp) ragdoll.recover();
    if (!e.isAlive) return;
    e.isActive = false;
    (_pool[c.look] ??= []).add(e);
  }

  // ── The navmesh crowd near the player ──────────────────────────────────

  bool get _hasNavmesh => world.query(const [NavMesh3DComponent]).isNotEmpty && world.getSystem<NavigationSystem>() != null;

  void _crowd(CrowdSim sim, Vector3 at, double crowdRadius) {
    final navmesh = _hasNavmesh;
    final byDistance = [..._people]..sort((a, b) => _level(a.getComponent<TransformComponent>()!.position, at).compareTo(_level(b.getComponent<TransformComponent>()!.position, at)));
    var n = 0;
    for (final e in byDistance) {
      final p = e.getComponent<Pedestrian3DComponent>()!.person;
      final d = _level(e.getComponent<TransformComponent>()!.position, at);
      // Lying, at a spot or on the few metres to and from one (a seat
      // stands off the navmesh, inside its edge): the sim walks and places
      // them.
      final offWalkways = switch (p.mode) {
        PedestrianMode.down || PedestrianMode.getUp || PedestrianMode.atSpot || PedestrianMode.toSpot || PedestrianMode.leaveSpot => true,
        _ => false,
      };
      final want = navmesh && !offWalkways && d < crowdRadius && n < quality.maxCrowdAgents;
      if (want) n++;
      if (want && !p.inCrowd) {
        e.addComponent(NavAgent3DComponent(speed: p.speed, radius: 0.32, acceleration: 6, separation: 1.5, avoidance: 1, turnSpeed: 8));
        p.inCrowd = true;
      } else if (!want && p.inCrowd) {
        _leaveCrowd(e, p);
      }
    }
  }

  void _leaveCrowd(Entity e, Pedestrian p) {
    if (e.hasComponent<NavAgent3DComponent>()) e.removeComponent<NavAgent3DComponent>();
    p.inCrowd = false;
  }

  // ── Each person ────────────────────────────────────────────────────────

  void _apply(Entity e, Pedestrian3DComponent c, TrafficSystem traffic, double dt) {
    final p = c.person;
    final t = e.getComponent<TransformComponent>()!;
    final ragdoll = e.getComponent<Ragdoll3DComponent>();
    if (p.mode == PedestrianMode.down) {
      c.downFor += dt;
      if (c.downFor > downSeconds) {
        ragdoll?.recover();
        p.position.setFrom(t.position);
        _sim?.getUp(p);
      }
    } else if (p.mode == PedestrianMode.getUp) {
      p.position.setFrom(t.position);
    } else if (p.inCrowd) {
      final agent = e.getComponent<NavAgent3DComponent>();
      if (agent != null) {
        agent.speed = math.max(0.2, switch (p.mode) {
          PedestrianMode.flee => p.speed * 2.6,
          PedestrianMode.wait || PedestrianMode.atSpot => p.speed,
          _ => math.max(p.v, 0.3),
        });
        if (p.mode == PedestrianMode.atSpot || p.mode == PedestrianMode.wait) {
          // At a spot or a kerb: stand where it was going, facing its way.
          if (_level(t.position, p.steer) > 0.35) {
            agent.setDestination(p.steer);
          } else {
            agent.stop();
            _face(t, p.facing);
          }
        } else {
          agent.setDestination(p.steer);
        }
        agent.faceMovement = p.mode != PedestrianMode.atSpot && p.mode != PedestrianMode.wait;
      }
    } else {
      t.capturePrevious();
      _pose(t, p);
    }
    // Its clip.
    final player = e.getComponent<AnimationPlayerComponent>();
    if (player != null && p.mode != PedestrianMode.down) {
      if (player.clip != p.clip) {
        player
          ..clip = p.clip
          ..loop = p.clipLoop
          ..playing = true;
      }
      player.speed = p.clipSpeed;
    }
    // On the road: the traffic must see them. That is anyone on a crossing,
    // lying, getting up, running, stepping aside or walking back to the
    // sidewalk, and anyone the crowd has pushed off their sidewalk (a
    // navmesh without the roads cut out lets it). Only a body's width:
    // someone clear of the kerb stands in no lane.
    final way = p.way;
    if ((p.inCrowd && way != null && p.lateral.abs() > way.width / 2) ||
        way?.kind == WalkwayKind.crossing ||
        p.mode == PedestrianMode.cross ||
        p.mode == PedestrianMode.down ||
        p.mode == PedestrianMode.getUp ||
        p.mode == PedestrianMode.flee ||
        p.mode == PedestrianMode.dodge ||
        p.mode == PedestrianMode.leaveSpot) {
      final pos = p.mode == PedestrianMode.down || p.inCrowd ? t.position : p.position;
      final v = p.facing * p.v;
      final down = p.mode == PedestrianMode.down;
      traffic.reportObstacle(e, pos, v, halfLength: down ? 1.0 : 0.3, halfWidth: 0.3, stuck: down);
    }
  }

  /// [t] where [p] is, facing their way.
  void _pose(TransformComponent t, Pedestrian p) {
    t.position
      ..setFrom(p.position)
      ..add(p.rootOffset);
    _face(t, p.facing);
  }

  /// Turns [t] to face [facing] (level), a glTF character's front (+Z in
  /// its file) being -Z in the engine's axes.
  void _face(TransformComponent t, Vector3 facing) {
    final l = math.sqrt(facing.x * facing.x + facing.z * facing.z);
    if (l < 1e-6) return;
    final fx = facing.x / l, fz = facing.z / l;
    // Right = forward × up (up -Y): (fz, 0, -fx). Columns: X its left
    // (-right), Y its down, Z its back (-forward).
    _rot.setFromRotationElements(-fz, 0, -fx, 0, 1, 0, fx, 0, -fz);
    _rot.normalize();
    t.setRotation(_rot);
  }

  static double _level(Vector3 a, Vector3 b) {
    final dx = a.x - b.x, dz = a.z - b.z;
    return math.sqrt(dx * dx + dz * dz);
  }
}
