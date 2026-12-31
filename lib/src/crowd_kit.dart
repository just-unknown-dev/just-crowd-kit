import 'dart:ui' show Color;

import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart' show Icons;
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';
import 'package:just_traffic_kit/just_traffic_kit.dart';

import 'crowd_components.dart';
import 'crowd_furniture.dart';
import 'crowd_system.dart';

/// Pedestrians in 3-D on a traffic kit city: people walk its sidewalks and
/// corners, cross at its crossings with the lights (or in a gap), stop at
/// [CrowdSpot3DComponent]s, and keep out of the cars' way.
///
/// ```dart
/// final engine = Engine(config: EngineConfig(
///   extensions: [TrafficKit.extension, NavigationKit.extension, CrowdKit.extension],
///   services: [Graphics3D(), Physics3D()],
/// ));
/// await engine.initialize();
/// TrafficKit.systems(engine).forEach(engine.world.addSystem);
/// NavigationKit.systems(engine).forEach(engine.world.addSystem);
/// CrowdKit.systems(engine).forEach(engine.world.addSystem);
/// ```
///
/// With a `NavMesh3DComponent` in the level, the people nearest the player
/// walk in its Detour crowd (proper avoidance); without one everyone keeps
/// to the walkways' lines.
abstract final class CrowdKit {
  /// Give it to the engine: the components (saved, loaded, shown in the
  /// editor).
  static const ContextExtension extension = _CrowdExtension();

  /// The id its extension installs under.
  static const String id = 'just_crowd_kit';

  /// The quality for the platform it runs on: a phone's on Android and iOS.
  static CrowdQuality get platformQuality =>
      !kIsWeb && (defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS) ? CrowdQuality.phone : CrowdQuality.desktop;

  /// The crowd system, following [engine]'s camera (when nothing streams)
  /// at [quality] (the platform's when null).
  static List<System> systems(Engine engine, {CrowdQuality? quality}) => [
    CrowdSystem(
      quality: quality ?? platformQuality,
      view: () {
        final c = engine.rendering.camera;
        final q = Quaternion.identity();
        c.orientationInto(q);
        final forward = Vector3(0, 0, 1);
        q.rotate(forward);
        return (position: Vector3(c.position.dx, c.position.dy, c.z), forward: forward);
      },
    ),
  ];

  // The people a level's crowd will spawn, read as the level loads.
  static void _needs(CrowdSettings3DComponent settings, SceneNeeds needs) {
    if (!settings.enabled) return;
    if (settings.looks.isEmpty && settings.model.isNotEmpty) needs.models.add(settings.model);
    for (var i = 0; i < settings.looks.length; i++) {
      final look = settings.looks[i], model = settings.modelOf(i);
      if (look.weight <= 0 || model.isEmpty) continue;
      needs.models.add(model);
      needs.materials.addAll(look.materials.values);
    }
  }

  /// How they are saved, loaded and shown.
  static List<ComponentDefinition> get definitions => [settings, spot];

  /// The field types they save through beyond the engine's own.
  static List<FieldType> get fieldTypes => const [_kind];

  static const String _group = 'Crowd';
  static const Color _accent = Color(0xFF7E57C2);
  static const _kind = EnumFieldType(CrowdSpotKind.values, fallback: CrowdSpotKind.bench, id: 'crowd.spotKind');

  static FieldHint _num(String label, String suffix, {double step = 0.05, int digits = 2, String? description}) =>
      FieldHint(label: label, description: description, scrub: ScrubHint(step: step, fractionDigits: digits, suffix: suffix));

  static FieldDefinition _decimal<T extends Component>(String name, double Function(T c) read, void Function(T c, double v) write, {double? min = 0}) =>
      FieldDefinition(name: name, kind: FieldTypes.decimal, read: (c) => read(c as T), write: (c, v) => write(c as T, (v as num).toDouble()), min: min);

  static FieldDefinition _int<T extends Component>(String name, int Function(T c) read, void Function(T c, int v) write, {int? min = 0}) =>
      FieldDefinition(name: name, kind: FieldTypes.integer, read: (c) => read(c as T), write: (c, v) => write(c as T, (v as num).toInt()), min: min?.toDouble());

  /// [CrowdSettings3DComponent].
  static ComponentDefinition<CrowdSettings3DComponent> get settings => ComponentDefinition<CrowdSettings3DComponent>(
    type: 'CrowdSettings3DComponent',
    id: 'crowd_settings_3d_4e8a1b73',
    create: CrowdSettings3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'Crowd',
      group: _group,
      description: "The level's pedestrians: the person they are drawn as, their looks, and how many walk round the player.",
      icon: Icons.groups,
      accentColor: _accent,
      fields: {
        'model': const FieldHint(label: 'Person', description: 'A humanoid model with the crowd clips; empty when every look has its own.'),
        'looks': const FieldHint(label: 'Looks', description: 'Materials for its slots or a person of their own, and how often each comes.'),
        'density': _num('Density', '/100 m', step: 0.5, digits: 1, description: 'People per 100 m of sidewalk.'),
        'maxPeople': const FieldHint(label: 'Most people', description: "0: the platform's."),
        'radius': _num('Reach', 'm', step: 1, digits: 0, description: "How far round the player people live; 0: the platform's."),
        'crowdRadius': _num('Crowd within', 'm', step: 1, digits: 0, description: "Navmesh crowd near the player; 0: the platform's."),
        'walkSpeed': _num('Walk', 'm/s', step: 0.05, digits: 2),
        'seed': const FieldHint(label: 'Seed'),
        'enabled': const FieldHint(label: 'Spawning'),
      },
    ),
    fields: [
      FieldDefinition(name: 'model', kind: FieldTypes.text, read: (c) => (c as CrowdSettings3DComponent).model, write: (c, v) => (c as CrowdSettings3DComponent).model = v as String),
      FieldDefinition(
        name: 'looks',
        kind: FieldTypes.list,
        read: (c) => [for (final l in (c as CrowdSettings3DComponent).looks) l.toJson()],
        write: (c, v) => (c as CrowdSettings3DComponent).looks = [for (final item in v as List) ?CrowdLook.fromJson(item)],
      ),
      _decimal<CrowdSettings3DComponent>('density', (c) => c.density, (c, v) => c.density = v),
      _int<CrowdSettings3DComponent>('maxPeople', (c) => c.maxPeople, (c, v) => c.maxPeople = v),
      _decimal<CrowdSettings3DComponent>('radius', (c) => c.radius, (c, v) => c.radius = v),
      _decimal<CrowdSettings3DComponent>('crowdRadius', (c) => c.crowdRadius, (c, v) => c.crowdRadius = v),
      _decimal<CrowdSettings3DComponent>('walkSpeed', (c) => c.walkSpeed, (c, v) => c.walkSpeed = v.clamp(0.3, 3.0)),
      _int<CrowdSettings3DComponent>('seed', (c) => c.seed, (c, v) => c.seed = v, min: null),
      FieldDefinition(name: 'enabled', kind: FieldTypes.boolean, read: (c) => (c as CrowdSettings3DComponent).enabled, write: (c, v) => (c as CrowdSettings3DComponent).enabled = v as bool),
    ],
  );

  /// [CrowdSpot3DComponent].
  static ComponentDefinition<CrowdSpot3DComponent> get spot => ComponentDefinition<CrowdSpot3DComponent>(
    type: 'CrowdSpot3DComponent',
    id: 'crowd_spot_3d_93c0d5ae',
    create: CrowdSpot3DComponent.new,
    hints: ComponentHints(
      dimensions: Dimensions.threeD,
      name: 'Crowd Spot',
      group: _group,
      description: 'Somewhere people stop a while: a bench to sit on (side by side along X, facing its front), a corner to chat on, a stop to wait at.',
      icon: Icons.event_seat,
      accentColor: _accent,
      fields: {
        'kind': const FieldHint(label: 'Kind'),
        'capacity': const FieldHint(label: 'Room for'),
        'dwell': _num('Stay', 's', step: 1, digits: 0, description: 'About how long each stays.'),
        'seatHeight': _num('Seat', 'm', step: 0.01, description: "A bench seat's height; the sitting clips sit at 0.5 m."),
        'spacing': _num('Spacing', 'm'),
        'furniture': const FieldHint(label: 'Furniture', description: 'A bench stands its bench, a stop its shelter.'),
      },
    ),
    fields: [
      FieldDefinition(name: 'kind', kind: _kind, read: (c) => (c as CrowdSpot3DComponent).kind, write: (c, v) => (c as CrowdSpot3DComponent).kind = v as CrowdSpotKind),
      _int<CrowdSpot3DComponent>('capacity', (c) => c.capacity, (c, v) => c.capacity = v.clamp(1, 8)),
      _decimal<CrowdSpot3DComponent>('dwell', (c) => c.dwell, (c, v) => c.dwell = v),
      _decimal<CrowdSpot3DComponent>('seatHeight', (c) => c.seatHeight, (c, v) => c.seatHeight = v),
      _decimal<CrowdSpot3DComponent>('spacing', (c) => c.spacing, (c, v) => c.spacing = v),
      FieldDefinition(name: 'furniture', kind: FieldTypes.boolean, read: (c) => (c as CrowdSpot3DComponent).furniture, write: (c, v) => (c as CrowdSpot3DComponent).furniture = v as bool),
    ],
  );
}

final class _CrowdExtension implements RefreshableExtension {
  const _CrowdExtension();

  @override
  String get id => CrowdKit.id;

  @override
  void install(EngineContext context) {
    // Its city is the traffic kit's.
    context.install(TrafficKit.extension);
    context.fieldTypes.registerAll(CrowdKit.fieldTypes, ifAbsent: true);
    context.definitions.registerAll(CrowdKit.definitions, ifAbsent: true);
    context.renderProviders.register(CrowdFurnitureRenderProvider());
    context.sceneNeeds.register<CrowdSettings3DComponent>(CrowdKit._needs);
  }

  @override
  void refresh(EngineContext context) {
    context.fieldTypes.registerAll(CrowdKit.fieldTypes, override: true);
    context.definitions.refresh(CrowdKit.definitions);
  }
}
