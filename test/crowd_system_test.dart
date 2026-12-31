// The crowd on Jolt with the traffic: people round a player in a city of
// four blocks under lights, crossing with the cars stopping for them, and a
// speeding car among them.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:just_crowd_kit/just_crowd_kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';
import 'package:just_world_builder_kit/just_world_builder_kit.dart';

const _dt = 1 / 60;
final _backend = JoltPhysicsEngine();
const _prefab = 'test/car.prefab.json';

Map<String, Object?> _carPrefab() {
  Map<String, Object?> wheel(String id, int index, double x, double z) => {
    'id': id,
    'name': id,
    'parent': 'car',
    'components': [
      {
        'type': 'TransformComponent',
        'fields': {
          'position': {'x': x, 'y': -0.35, 'z': z},
        },
      },
      {
        'type': 'VehicleWheel3DComponent',
        'fields': {'wheel': index},
      },
    ],
  };
  return {
    'formatVersion': 1,
    'name': 'Test Car',
    'sceneFormat': SceneFormat.current,
    'entities': [
      {
        'id': 'car',
        'name': 'Test Car',
        'components': [
          {'type': 'TransformComponent', 'fields': <String, Object?>{}},
          {
            'type': 'Collider3DComponent',
            'fields': {
              'shape': 'box',
              'size': {'x': 1.9, 'y': 1.0, 'z': 4.2},
              'offset': {'x': 0, 'y': -0.95, 'z': 0},
            },
          },
          {
            'type': 'RigidBody3DComponent',
            'fields': {'mass': 1300.0, 'friction': 0.35, 'angularDamping': 0.3, 'canSleep': false},
          },
          {
            'type': 'WheeledVehicle3DComponent',
            'fields': {
              'frontWheel': {'x': 0.8, 'y': -0.56, 'z': -1.3},
              'rearWheel': {'x': 0.8, 'y': -0.56, 'z': 1.3},
              'frontWheelRadius': 0.35,
              'rearWheelRadius': 0.35,
              'wheelWidth': 0.25,
              'suspensionMaxLength': 0.27,
              'drive': 'front',
              'centerOfMassOffset': {'x': 0, 'y': 0.45, 'z': 0},
            },
          },
        ],
      },
      wheel('wheel_fl', 0, 0.8, -1.3),
      wheel('wheel_fr', 1, -0.8, -1.3),
      wheel('wheel_rl', 2, 0.8, 1.3),
      wheel('wheel_rr', 3, -0.8, 1.3),
    ],
  };
}

(World, Entity) _city({int people = 40, int cars = 16, JunctionControl control = JunctionControl.lights, CrowdSettings3DComponent? settings}) {
  final physics = _backend.createWorld(Physics3DWorldSettings());
  final context = EngineContext(extensions: [BuiltInComponents.extension, Physics3D()])..install(CrowdKit.extension);
  context.prefabs = (path) async => PrefabFile.fromJson(_carPrefab());
  final world = World(context: context)..initialize();
  world
    ..addSystem(Physics3DSystem(physics))
    ..addSystem(TrafficSystem(quality: TrafficQuality(maxCars: cars, spawnRadius: 150, physicsRadius: 0.1, maxPhysicsCars: 0)))
    ..addSystem(CrowdSystem(quality: CrowdQuality(maxPeople: people, radius: 120, crowdRadius: 0, maxCrowdAgents: 0))..downSeconds = 2);
  addTearDown(() {
    world.dispose();
    physics.dispose();
    context.dispose();
  });
  return (world, _streets(world, control: control, settings: settings));
}

/// That city's streets, ground and settings, and the player in it.
Entity _streets(World world, {JunctionControl control = JunctionControl.lights, CrowdSettings3DComponent? settings}) {
  world.createEntityWithComponents([
    TransformComponent(position: Vector3(80, 0.5, 80)),
    Collider3DComponent(size: Vector3(400, 1, 400)),
    RigidBody3DComponent(bodyType: Body3DType.static, friction: 0.2),
  ], name: 'Ground');
  world
    ..createEntityWithComponents([
      TransformComponent(),
      TrafficSettings3DComponent(vehicles: [const TrafficVehicleChoice(_prefab)], density: 20, seed: 4),
    ], name: 'Traffic')
    ..createEntityWithComponents([TransformComponent(), settings ?? CrowdSettings3DComponent(model: 'test/person.glb', density: 10, seed: 2)], name: 'Crowd');
  Vector3 at(int i, int k) => Vector3(i * 80.0, -0.02, k * 80.0);
  for (var i = 0; i <= 2; i++) {
    for (var k = 0; k <= 2; k++) {
      world.createEntityWithComponents([TransformComponent(position: at(i, k)), Junction3DComponent(control: control)], name: 'Junction $i,$k');
      void street(Vector3 a, Vector3 b) => world.createEntityWithComponents([
        TransformComponent(),
        Spline3DComponent(points: [SplinePoint(position: a), SplinePoint(position: b)], interpolation: SplineInterpolation.linear),
        Road3DComponent(lanesForward: 2, lanesBackward: 2),
      ], name: 'Street');
      if (i < 2) street(at(i, k), at(i + 1, k));
      if (k < 2) street(at(i, k), at(i, k + 1));
    }
  }
  return world.createEntityWithComponents([TransformComponent(position: Vector3(80, -1, 80)), StreamingSourceComponent()], name: 'Player');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final control in [JunctionControl.lights, JunctionControl.allWayStop]) {
    test('people walk round the player and cross (${control.name}); cars stop for them', () async {
    final (world, _) = _city(control: control, cars: 24);
    world.update(_dt);
    await TrafficKit.ready(world);
    final crowd = world.getSystem<CrowdSystem>()!;
    final traffic = world.getSystem<TrafficSystem>()!;
    var maxPeople = 0, crossings = 0, closest = double.infinity;
    final crossing = <Pedestrian>{};
    final walked = <Pedestrian, double>{};
    for (var i = 0; i < 60 * 90; i++) {
      world.update(_dt);
      maxPeople = math.max(maxPeople, crowd.people.length);
      final people = [for (final e in crowd.people) e.getComponent<Pedestrian3DComponent>()!.person];
      for (final p in people) {
        walked[p] = (walked[p] ?? 0) + p.v * _dt;
        if (p.mode == PedestrianMode.cross) {
          if (crossing.add(p)) crossings++;
          // How near a car's footprint comes to them.
          for (final e in traffic.cars) {
            final c = e.getComponent<TrafficCar3DComponent>()!;
            final t = e.getComponent<TransformComponent>()!;
            final q = Quaternion.identity();
            t.rotationInto(q);
            final f = Vector3(0, 0, -1);
            q.rotate(f);
            final dx = p.position.x - t.position.x, dz = p.position.z - t.position.z;
            final along = (dx * f.x + dz * f.z).abs() - c.car.agent.halfLength;
            final side = (dx * f.z - dz * f.x).abs() - c.car.agent.halfWidth;
            closest = math.min(closest, math.max(along, side));
          }
        } else {
          crossing.remove(p);
        }
      }
    }
    expect(maxPeople, inInclusiveRange(30, 40));
    expect(crossings, greaterThan(10));
    expect(closest, greaterThan(0.3), reason: 'no car drove into anyone on a crossing');
    expect(walked.values.where((m) => m > 30).length, greaterThan(20), reason: 'people walked on');
  });
  }

  test('people someone destroyed are let go, and a level cleared under the crowd leaves none behind', () async {
    final (world, _) = _city(cars: 0);
    world.update(_dt);
    await TrafficKit.ready(world);
    final crowd = world.getSystem<CrowdSystem>()!;
    for (var i = 0; i < 60 * 3; i++) {
      world.update(_dt);
    }
    final gone = crowd.people.first;
    final person = gone.getComponent<Pedestrian3DComponent>()!.person;
    world.destroyEntity(gone);
    world.update(_dt);
    expect(crowd.people, isNot(contains(gone)));
    expect(crowd.sim!.people, isNot(contains(person)));

    // All of them, those kept for spawning again too.
    crowd.clear();
    world.destroyAllEntities();
    world.update(_dt);
    expect(crowd.people, isEmpty);
    _streets(world);
    for (var i = 0; i < 60 * 3; i++) {
      world.update(_dt);
    }
    expect(crowd.people, isNotEmpty);
    expect(crowd.people.every((e) => e.isAlive), isTrue);
  });

  test('a speeding car: people near run, the one it hits is knocked down and gets up', () async {
    final (world, _) = _city(cars: 0);
    world.update(_dt);
    await TrafficKit.ready(world);
    final crowd = world.getSystem<CrowdSystem>()!;
    for (var i = 0; i < 30; i++) {
      world.update(_dt);
    }
    // Someone walking a sidewalk, and a car 25 m behind them, coming fast.
    final target = crowd.people.map((e) => e.getComponent<Pedestrian3DComponent>()!.person).firstWhere((p) => p.mode == PedestrianMode.walk && p.way!.kind == WalkwayKind.sidewalk);
    final heading = Vector3.copy(target.facing);
    final start = target.position - heading * 25..y = -0.6;
    final car = world.createEntityWithComponents([
      TransformComponent(position: start),
      Collider3DComponent(size: Vector3(1.9, 1.2, 4.2), offset: Vector3(0, -0.6, 0)),
      RigidBody3DComponent(mass: 1300, friction: 0, gravityScale: 0, lockRotation: true, initialVelocity: heading * 14),
      TrafficObstacle3DComponent(),
    ], name: 'Player Car');
    car.getComponent<TransformComponent>()!.setRotation(Quaternion.identity()..setFromRotationElements(-heading.z, 0, -heading.x, 0, 1, 0, heading.x, 0, -heading.z));
    final hits = <PedestrianHitEvent>[];
    world.events.on<PedestrianHitEvent>(hits.add);
    var fled = 0;
    for (var i = 0; i < 60 * 3; i++) {
      // Held to its line and speed.
      car.getComponent<RigidBody3DComponent>()!.pendingVelocity = heading * 14;
      world.update(_dt);
      fled += crowd.people.where((e) => e.getComponent<Pedestrian3DComponent>()!.person.mode == PedestrianMode.flee).length;
    }
    expect(hits, isNotEmpty, reason: 'it hit someone');
    expect(hits.first.speed, greaterThan(10));
    expect(fled, greaterThan(0), reason: 'people ran from it');
    final down = hits.first.person.getComponent<Pedestrian3DComponent>()!.person;
    expect(down.mode, anyOf(PedestrianMode.down, PedestrianMode.getUp));
    world.destroyEntity(car);
    for (var i = 0; i < 60 * 5; i++) {
      world.update(_dt);
    }
    expect(down.mode, isNot(anyOf(PedestrianMode.down, PedestrianMode.getUp)), reason: 'got up and went on');
  });

  test('looks with people of their own: each comes in its own model, a look with none never comes', () async {
    final (world, _) = _city(
      cars: 0,
      settings: CrowdSettings3DComponent(
        density: 10,
        seed: 3,
        looks: [
          const CrowdLook({}, model: 'test/megan.glb'),
          const CrowdLook({}, model: 'test/brian.glb', weight: 2),
          // No model of its own and none in the settings: nothing to wear.
          const CrowdLook({'JGE_Coral': 'test/red.material.json'}),
        ],
      ),
    );
    world.update(_dt);
    await TrafficKit.ready(world);
    final crowd = world.getSystem<CrowdSystem>()!;
    for (var i = 0; i < 30; i++) {
      world.update(_dt);
    }
    expect(crowd.people.length, inInclusiveRange(30, 40));
    final byModel = <String, int>{};
    for (final e in crowd.people) {
      final look = e.getComponent<Pedestrian3DComponent>()!.look;
      final model = e.getComponent<ModelComponent>()!.model;
      expect(look, isNot(2), reason: 'the look with no model never comes');
      expect(model, ['test/megan.glb', 'test/brian.glb'][look]);
      byModel[model] = (byModel[model] ?? 0) + 1;
    }
    expect(byModel.keys, unorderedEquals(['test/megan.glb', 'test/brian.glb']));
    expect(byModel['test/brian.glb']!, greaterThan(byModel['test/megan.glb']!), reason: 'twice the weight');
  });

  test('a look saves its model only when it has one, and reads back old saves', () {
    const plain = CrowdLook({'JGE_Coral': 'a.material.json'}, weight: 2);
    expect(plain.toJson(), {
      'materials': {'JGE_Coral': 'a.material.json'},
      'weight': 2.0,
    });
    const own = CrowdLook({}, model: 'assets/models/people/megan.glb');
    expect(own.toJson()['model'], 'assets/models/people/megan.glb');
    final back = CrowdLook.fromJson(own.toJson())!;
    expect(back.model, own.model);
    expect(back.materials, isEmpty);
    // A model and no materials is a look; neither is not.
    expect(CrowdLook.fromJson({'model': 'x.glb'})!.model, 'x.glb');
    expect(CrowdLook.fromJson({'weight': 1}), isNull);
    expect(CrowdLook.fromJson(plain.toJson())!.model, isEmpty);

    final settings = CrowdSettings3DComponent(looks: [own, plain]);
    expect(settings.hasModel, isTrue);
    expect(settings.modelOf(0), own.model);
    expect(settings.modelOf(1), isEmpty, reason: 'no model of its own, none in the settings');
    settings.model = 'test/person.glb';
    expect(settings.modelOf(1), settings.model);
    expect(settings.modelOf(-1), settings.model);
    expect(CrowdSettings3DComponent().hasModel, isFalse);
  });
}
