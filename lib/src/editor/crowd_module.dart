import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:just_editor_core/just_editor_core.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_navigation_kit/just_navigation_kit.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

import '../crowd_components.dart';
import '../crowd_road_cuts.dart';
import '../crowd_system.dart';

/// The crowd kit in the editor:
///
/// - palette pieces every 3-D Level Designer offers: the level's Crowd
///   settings, a bench, a bus stop, a corner to chat on;
/// - each spot's places (where people sit or stand, and which way they
///   face) over the scene;
/// - on the Crowd settings' card: what the crowd is doing in Play, and Cut
///   the roads out of the navmesh ([CrowdRoadCutter]);
/// - icons in the scene tree, and markers for spots.
///
/// Design-time only: import `package:just_crowd_kit/editor.dart` from the
/// game's debug entry point.
class CrowdModule extends EditorModule {
  @override
  String get id => 'just_crowd_kit';

  @override
  String get name => 'Crowd';

  @override
  IconData? get icon => Icons.groups;

  static const Color _color = Color(0xFF7E57C2);
  static const String _category = 'Crowd';

  @override
  List<PrefabDefinition> get sharedPrefabs => [
    _prefab('crowd_settings', 'Crowd', Icons.groups, "The level's pedestrians: the person, their looks, how many.", (at) => [
      TransformComponent(),
      CrowdSettings3DComponent(),
    ]),
    _prefab('crowd_bench', 'Bench', Icons.event_seat, 'A bench for two; its front (-Z) faces where they look.', (at) => [
      TransformComponent(position: at.position),
      CrowdSpot3DComponent(capacity: 2, spacing: 0.7, dwell: 30),
      Collider3DComponent(shape: Collider3DShape.matchShape),
      RigidBody3DComponent(bodyType: Body3DType.static),
    ]),
    _prefab('crowd_bus_stop', 'Bus stop', Icons.directions_bus, 'A shelter four wait at, facing its front (-Z).', (at) => [
      TransformComponent(position: at.position),
      CrowdSpot3DComponent(kind: CrowdSpotKind.wait, capacity: 4, spacing: 0.8, dwell: 40),
      Collider3DComponent(shape: Collider3DShape.matchShape),
      RigidBody3DComponent(bodyType: Body3DType.static),
    ]),
    _prefab('crowd_chat', 'Chat spot', Icons.forum, 'Three people stand chatting in a ring here.', (at) => [
      TransformComponent(position: at.position),
      CrowdSpot3DComponent(kind: CrowdSpotKind.chat, capacity: 3, spacing: 0.7, dwell: 35),
    ]),
  ];

  static PrefabDefinition _prefab(
    String id,
    String name,
    IconData icon,
    String description,
    List<Component> Function(SurfacePoint at) buildAt,
  ) => PrefabDefinition(
    id: id,
    name: name,
    category: _category,
    icon: icon,
    color: _color,
    description: description,
    placement: PrefabPlacement.point,
    dimensions: Dimensions.threeD,
    namePrefix: name.replaceAll(RegExp(r'[^A-Za-z]'), ''),
    buildAt: buildAt,
    build: (position, size) => buildAt(SurfacePoint(Vector3(position.dx, 0, position.dy), Vector3(0, -1, 0))),
  );

  @override
  List<ViewportOverlay> get viewportOverlays => [CrowdSpotsOverlay()];

  @override
  List<ComponentEditorExtras> get componentExtras => [
    ComponentEditorExtras(
      type: 'CrowdSettings3DComponent',
      summary: (c) {
        final s = c as CrowdSettings3DComponent;
        if (!s.hasModel) return 'no person chosen';
        final people = {if (s.model.isNotEmpty) s.model, for (final l in s.looks) l.model}..remove('');
        final who = people.length > 1 ? '${people.length} people · ' : '';
        return '$who${s.looks.length} looks · ${s.density.toStringAsFixed(0)} a 100 m';
      },
      actions: [
        InspectorAction(
          id: 'crowd.cutRoads',
          label: 'Cut the roads out of the navmesh',
          icon: Icons.content_cut,
          run: (context, c) async {
            final scope = EditorScopeProvider.maybeOf(context);
            if (scope != null) CrowdRoadCutter.apply(scope);
          },
        ),
      ],
      section: (context, c) => const _CrowdPanel(),
    ),
    ComponentEditorExtras(
      type: 'CrowdSpot3DComponent',
      summary: (c) {
        final s = c as CrowdSpot3DComponent;
        return '${s.kind.name} for ${s.capacity} · ${s.dwell.toStringAsFixed(0)} s';
      },
    ),
  ];

  @override
  List<EntityIcon> get entityIcons => [
    EntityIcon(
      id: 'crowd',
      order: 46,
      of: (e) {
        if (e.hasComponent<CrowdSettings3DComponent>()) return Icons.groups;
        final spot = e.getComponent<CrowdSpot3DComponent>();
        if (spot == null) return null;
        return switch (spot.kind) {
          CrowdSpotKind.bench => Icons.event_seat,
          CrowdSpotKind.wait => Icons.directions_bus,
          CrowdSpotKind.chat => Icons.forum,
        };
      },
    ),
  ];

  @override
  List<EditorMarker> get markers => const [
    EditorMarker(id: 'crowdSpot', components: [CrowdSpot3DComponent], icon: Icons.event_seat, color: _color),
  ];
}

/// Cuts a scene's roads out of its navmesh for the people walking on it:
/// `NavArea3DComponent` boxes of area 0 ([CrowdRoadCuts]) under a "Road
/// Cuts" entity, those from before replaced, as one undo step. Bake the
/// navmesh again after.
abstract final class CrowdRoadCutter {
  /// The name of the entity the cuts go under.
  static const String groupName = 'Road Cuts';

  /// Cuts [scope]'s scene's roads; how many boxes it made (null with no
  /// roads built yet).
  static int? apply(EditorScope scope) {
    final world = scope.world;
    final net = world.getSystem<TrafficSystem>()?.network;
    if (net == null) return null;
    final cuts = CrowdRoadCuts.of(net);
    final codec = scope.codec;
    final old = [
      for (final e in world.entities)
        if (e.name == groupName ||
            (e.name?.startsWith('Road Cut') == true && e.getComponent<NavArea3DComponent>()?.area == 0))
          e,
    ];
    final specs = <EntitySpec>[
      EntitySpec(name: groupName, componentsJson: codec.encodeAll([TransformComponent()]), codec: codec),
      for (final (k, cut) in cuts.indexed)
        EntitySpec(
          name: 'Road Cut ${k + 1}',
          componentsJson: codec.encodeAll([
            TransformComponent(position: Vector3.copy(cut.at))..setRotation(Quaternion.axisAngle(Vector3(0, 1, 0), cut.yaw)),
            NavArea3DComponent(area: 0, size: Vector3.copy(cut.size), cost: 1),
          ]),
          codec: codec,
          parentName: groupName,
        ),
    ];
    scope.history.push(
      CompositeCommand(
        label: 'Cut the roads out of the navmesh',
        commands: [
          if (old.isNotEmpty)
            DeleteEntitiesCommand(label: 'Remove the old cuts', world: world, sceneState: scope.sceneState, entities: old, codec: codec),
          CreateEntitiesCommand(label: 'Cut the roads', world: world, sceneState: scope.sceneState, specs: specs),
        ],
      ),
    );
    scope.sceneState
      ..markDirty()
      ..refresh();
    return cuts.length;
  }
}

/// Under the Crowd settings: what the crowd is doing (in Play), and Cut the
/// roads out of the navmesh. Read again twice a second.
class _CrowdPanel extends StatefulWidget {
  const _CrowdPanel();

  @override
  State<_CrowdPanel> createState() => _CrowdPanelState();
}

class _CrowdPanelState extends State<_CrowdPanel> {
  Timer? _tick;
  String? _done;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = EditorScopeProvider.maybeOf(context);
    final world = scope?.world;
    final crowd = world?.getSystem<CrowdSystem>();
    final body = TextStyle(color: EditorTheme.textSecondary, fontSize: 10.5, height: 1.45);
    final String now;
    if (crowd == null) {
      now = 'The game adds no CrowdSystem: add CrowdKit.systems(engine) to its systems.';
    } else if (crowd.people.isEmpty) {
      now = 'People come in Play.';
    } else {
      final people = [for (final e in crowd.people) e.getComponent<Pedestrian3DComponent>()!.person];
      final ms = (world!.stats['systemTimesMs'] as Map?)?['CrowdSystem'];
      now =
          '${people.length} people · ${people.where((p) => p.inCrowd).length} in the navmesh crowd · '
          '${people.where((p) => p.spot != null).length} at spots${ms is num ? ' · ${ms.toStringAsFixed(2)} ms a step' : ''}';
    }
    final cuts = world?.entities.where((e) => e.getComponent<NavArea3DComponent>()?.area == 0 && (e.name?.startsWith('Road Cut') ?? false)).length ?? 0;
    return Padding(
      padding: EdgeInsets.only(top: EditorMetrics.gapMd, bottom: EditorMetrics.gapSm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(now, style: body),
          SizedBox(height: EditorMetrics.gapMd),
          Align(
            alignment: Alignment.centerLeft,
            child: EditorButton(
              key: const Key('cut-roads'),
              label: cuts == 0 ? 'Cut the roads out of the navmesh' : 'Cut the roads again',
              icon: Icons.content_cut,
              onPressed: scope == null
                  ? null
                  : () {
                      final n = CrowdRoadCutter.apply(scope);
                      setState(() => _done = n == null ? 'No roads built yet.' : '$n cuts made: bake the navmesh again.');
                    },
            ),
          ),
          SizedBox(height: EditorMetrics.gapSm),
          Text(
            _done ??
                (cuts == 0
                    ? 'The navmesh covers the roads: the crowd near the player may step into the lanes. Cut them out (crossings stay), then bake.'
                    : '$cuts road cuts in the scene.'),
            style: body.copyWith(color: EditorTheme.textMuted, fontSize: 10),
          ),
        ],
      ),
    );
  }
}

/// Each crowd spot's places over the scene: where people sit or stand, and
/// a tick the way they face.
final class CrowdSpotsOverlay extends ViewportOverlay {
  @override
  String get id => 'crowd.spots';

  @override
  String get label => 'Crowd spots';

  @override
  Dimensions get dimensions => Dimensions.threeD;

  @override
  void paint(ViewportOverlayContext context) {
    final q = Quaternion.identity();
    for (final e in context.scope.world.query(const [CrowdSpot3DComponent, TransformComponent])) {
      if (!context.isShown(e)) continue;
      final spot = e.getComponent<CrowdSpot3DComponent>()!;
      final t = e.getComponent<TransformComponent>()!;
      t.rotationInto(q);
      final forward = Vector3(0, 0, -1);
      q.rotate(forward);
      forward
        ..y = 0
        ..normalize();
      final right = Vector3(forward.z, 0, -forward.x);
      final selected = context.isSelected(e);
      final dot = Paint()..color = selected ? const Color(0xFFD1C4E9) : const Color(0xAA9575CD);
      final line = Paint()
        ..color = dot.color
        ..strokeWidth = selected ? 2 : 1.2;
      final n = math.max(1, spot.capacity);
      for (var i = 0; i < n; i++) {
        final Vector3 at, face;
        if (spot.kind == CrowdSpotKind.chat) {
          final a = 2 * math.pi * i / n;
          final out = (forward * math.cos(a) + right * math.sin(a)) * math.max(0.55, spot.spacing * n / (2 * math.pi));
          at = t.position + out;
          face = -(out.normalized());
        } else {
          at = t.position + right * ((i - (n - 1) / 2) * spot.spacing);
          face = forward;
        }
        final p = context.project(at), f = context.project(at + face * 0.5);
        if (p == null) continue;
        context.canvas.drawCircle(p, selected ? 4 : 3, dot);
        if (f != null) context.canvas.drawLine(p, f, line);
      }
    }
  }
}
