import 'package:just_game_engine/just_game_engine.dart';

import 'crowd_furniture.dart';
import 'crowd_sim.dart';

/// How many people a platform carries: more, further out, more of them in
/// the navmesh crowd on a desktop than on a phone.
final class CrowdQuality {
  /// A quality.
  const CrowdQuality({this.maxPeople = 120, this.radius = 110, this.crowdRadius = 30, this.maxCrowdAgents = 40, this.shadowDistance = 40});

  /// A phone's: 30 people within 70 m, the nearest 12 within 18 m in the
  /// navmesh crowd, shadows within 20 m.
  static const CrowdQuality phone = CrowdQuality(maxPeople: 30, radius: 70, crowdRadius: 18, maxCrowdAgents: 12, shadowDistance: 20);

  /// A desktop's: 120 people within 110 m, the nearest 40 within 30 m in
  /// the navmesh crowd, shadows within 40 m.
  static const CrowdQuality desktop = CrowdQuality();

  /// The most people at once.
  final int maxPeople;

  /// How far round the player people live, metres.
  final double radius;

  /// How near the player people walk in the navmesh crowd (Detour), metres;
  /// further off they keep to the walkways' lines.
  final double crowdRadius;

  /// The most people in the navmesh crowd at once (the nearest).
  final int maxCrowdAgents;

  /// How near the camera people cast shadows, metres; 0 for all. Posed
  /// people's shadows are dear (each is drawn again for the shadow map) and
  /// small far off.
  final double shadowDistance;
}

/// One way a pedestrian looks: the materials of the model's slots it is
/// drawn with (`JGE_Coral` → a material file, say), a model of its own (a
/// different person with the same clips), or both.
final class CrowdLook {
  /// A look with [materials], on [model] (the settings' when empty).
  const CrowdLook(this.materials, {this.weight = 1, this.model = ''});

  /// Slot name → material file.
  final Map<String, String> materials;

  /// How often it turns up against the others.
  final double weight;

  /// Its own person, in place of `CrowdSettings3DComponent.model`: a
  /// humanoid with the crowd's clips; empty for the settings' model.
  final String model;

  /// As saved.
  Map<String, Object?> toJson() => {if (model.isNotEmpty) 'model': model, 'materials': materials, 'weight': weight};

  /// Read back; null for something that is not one.
  static CrowdLook? fromJson(Object? json) {
    if (json is! Map) return null;
    final m = json['materials'];
    final model = json['model'];
    if (m is! Map && model is! String) return null;
    final w = json['weight'];
    return CrowdLook(
      {if (m is Map) for (final e in m.entries) '${e.key}': '${e.value}'},
      weight: w is num ? w.toDouble() : 1,
      model: model is String ? model : '',
    );
  }
}

/// A level's pedestrians: the person they are drawn as, their looks, and
/// how many round the player. One per level, beside the roads'
/// `TrafficSettings3DComponent`.
class CrowdSettings3DComponent extends Component {
  /// Settings; no model, here or in a look, spawns no one.
  CrowdSettings3DComponent({
    this.model = '',
    List<CrowdLook>? looks,
    this.density = 6,
    this.maxPeople = 0,
    this.radius = 0,
    this.crowdRadius = 0,
    this.walkSpeed = 1.4,
    this.seed = 1,
    this.enabled = true,
  }) : looks = looks ?? [];

  /// The person's model: a humanoid with the crowd's clips (`idle`, `walk`,
  /// `run`, `dodge`, `dodge_back`, `hit`, `sit_enter`, `sit_idle`,
  /// `sit_talk`, `sit_exit`, `talk`, `phone`, `wait_arms`, `get_up`). A look
  /// with a model of its own is drawn with that one: many different people
  /// share the clips and the walking. Empty when every look has its own.
  String model;

  /// The looks they come in.
  List<CrowdLook> looks;

  /// The model look [look] is drawn with: its own, else [model]; [model]
  /// for -1 (no looks).
  String modelOf(int look) {
    final own = look >= 0 && look < looks.length ? looks[look].model : '';
    return own.isNotEmpty ? own : model;
  }

  /// Whether anyone can be drawn: a [model], or a look with its own.
  bool get hasModel => model.isNotEmpty || looks.any((l) => l.model.isNotEmpty);

  /// People per 100 m of sidewalk round the player.
  double density;

  /// The most people at once; 0 for the quality's (`CrowdQuality`).
  int maxPeople;

  /// How far round the player they live, metres; 0 for the quality's.
  double radius;

  /// How near the player they walk in the navmesh crowd, metres; 0 for the
  /// quality's.
  double crowdRadius;

  /// Their usual walking speed, m/s (each a little faster or slower).
  double walkSpeed;

  /// Seeds the choices (looks, routes, moods), so a run repeats.
  int seed;

  /// Whether people spawn at all.
  bool enabled;
}

/// What people do at a [CrowdSpot3DComponent].
enum CrowdSpotKind {
  /// Sit on a bench: side by side along the entity's X, facing its front.
  bench,

  /// Stand chatting in a ring round the spot.
  chat,

  /// Stand waiting (a bus stop, a door), facing the spot's front.
  wait,
}

/// Somewhere people stop a while: a bench, a corner to chat on, a bus stop.
/// Passers-by now and then turn aside to it while it has room. With
/// [furniture], a bench or a stop stands its own bench or bus shelter
/// (`CrowdFurniture`), solid to a `Collider3DComponent` set to match its
/// shape.
class CrowdSpot3DComponent extends Component implements SolidShapeSource {
  /// A spot for [capacity] people of [kind].
  CrowdSpot3DComponent({
    this.kind = CrowdSpotKind.bench,
    this.capacity = 2,
    this.dwell = 25,
    this.seatHeight = 0.5,
    this.spacing = 0.65,
    this.furniture = true,
  });

  /// What they do here.
  CrowdSpotKind kind;

  /// How many at once.
  int capacity;

  /// About how long each stays, seconds.
  double dwell;

  /// A bench's seat height above the ground, metres: the sitting clips sit
  /// at 0.5 m, and someone on a higher or lower seat is drawn that much
  /// higher or lower.
  double seatHeight;

  /// How far apart people sit or stand, metres.
  double spacing;

  /// Whether a bench stands its bench, and a stop its shelter.
  bool furniture;

  /// Equal while its furniture stays the same.
  Object get furnitureKey => (kind, capacity, spacing, seatHeight, furniture);

  @override
  Object get solidKey => furnitureKey;

  @override
  List<SolidPart> get solidParts => CrowdFurniture.solidOf(this);

  /// Who is where now (runtime): a slot each, null while free.
  final List<Pedestrian?> taken = [];
}

/// A pedestrian: the crowd system adds it to each person it spawns.
class Pedestrian3DComponent extends Component {
  /// The person [person], in [look].
  Pedestrian3DComponent(this.person, this.look);

  /// Where they are and what they are doing.
  final Pedestrian person;

  /// Which of the settings' looks they wear.
  final int look;

  /// The clip playing now.
  String clip = '';

  /// Seconds since they were knocked down.
  double downFor = 0;
}

/// Someone was knocked down by a car.
final class PedestrianHitEvent extends GameEvent {
  /// [person] hit by [vehicle] at [speed] m/s.
  PedestrianHitEvent(this.person, this.vehicle, this.speed);

  /// The pedestrian's entity.
  final Entity person;

  /// The vehicle's entity.
  final Entity vehicle;

  /// How fast it hit them.
  final double speed;
}
