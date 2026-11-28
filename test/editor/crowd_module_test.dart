// The crowd kit in the editor: cutting a city's roads out of its navmesh,
// and its palette's furniture.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_crowd_kit/editor.dart';
import 'package:just_crowd_kit/just_crowd_kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_game_engine_editor/just_game_engine_editor.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';
import 'package:just_world_builder_kit/just_world_builder_kit.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the roads cut out of the navmesh: boxes under Road Cuts, cut again in place, one undo step each', () {
    final world = World()..initialize();
    Graphics3D.registerDefinitions(world.context);
    world.context
      ..install(Physics3D())
      ..install(NavigationKit.extension)
      ..install(CrowdKit.extension);
    world.addSystem(TrafficSystem(quality: TrafficQuality.desktop));
    void road(Vector3 a, Vector3 b) => world.createEntityWithComponents([
      TransformComponent(),
      Spline3DComponent(points: [SplinePoint(position: a), SplinePoint(position: b)], interpolation: SplineInterpolation.linear),
      Road3DComponent(lanesForward: 2, lanesBackward: 2),
    ], name: 'Road');
    road(Vector3(-80, 0, 0), Vector3.zero());
    road(Vector3.zero(), Vector3(80, 0, 0));
    road(Vector3(0, 0, -80), Vector3.zero());
    world.createEntityWithComponents([TransformComponent(), Junction3DComponent(control: JunctionControl.lights)], name: 'Junction');
    world.update(0);
    final scope = EditorScope(world: world, modules: [CrowdModule()], builtIns: const [BuiltInEditorModule.new]);
    addTearDown(scope.dispose);
    scope.sceneState.openScene(EditorScene(name: 'city', mode: SceneMode.threeD));
    List<Entity> cuts() => [for (final e in world.entities) if (e.getComponent<NavArea3DComponent>()?.area == 0) e];
    final made = CrowdRoadCutter.apply(scope)!;
    expect(made, greaterThan(5), reason: 'three roads and three arms');
    expect(cuts(), hasLength(made));
    final group = world.entities.singleWhere((e) => e.name == CrowdRoadCutter.groupName);
    expect(cuts().every((e) => e.getComponent<ParentComponent>()?.parentId == group.id), isTrue);
    // Turned along their roads: the one along X turned a quarter.
    final turned = cuts().where((e) {
      final q = Quaternion.identity();
      e.getComponent<TransformComponent>()!.rotationInto(q);
      final z = Vector3(0, 0, 1);
      q.rotate(z);
      return z.x.abs() > 0.99;
    });
    expect(turned, isNotEmpty);
    expect(CrowdRoadCutter.apply(scope), made);
    expect(cuts(), hasLength(made), reason: 'the old ones replaced');
    expect(world.entities.where((e) => e.name == CrowdRoadCutter.groupName), hasLength(1));
    expect(scope.history.undoEntries, hasLength(2));
    scope.history.undo();
    expect(cuts(), hasLength(made));
    scope.history.undo();
    expect(cuts(), isEmpty);
    world.dispose();
  });

  test("the palette's bench and bus stop stand their furniture, solid", () {
    final module = CrowdModule();
    final at = SurfacePoint(Vector3(3, 0, 4), Vector3(0, -1, 0));
    for (final id in ['crowd_bench', 'crowd_bus_stop']) {
      final parts = module.sharedPrefabs.firstWhere((p) => p.id == id).buildAt!(at);
      final spot = parts.whereType<CrowdSpot3DComponent>().single;
      expect(spot.furniture, isTrue);
      expect(spot.solidParts, isNotEmpty);
      expect(parts.whereType<Collider3DComponent>().single.shape, Collider3DShape.matchShape);
    }
    final chat = module.sharedPrefabs.firstWhere((p) => p.id == 'crowd_chat').buildAt!(at);
    expect(chat.whereType<Collider3DComponent>(), isEmpty);
  });
}
