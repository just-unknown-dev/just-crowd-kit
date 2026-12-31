import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_game_engine/just_game_engine_3d.dart';

import 'crowd_components.dart';

/// One box of a spot's furniture, in the spot's own space (-Z its front,
/// +Z behind it, -Y up): its middle, half its size, what it is made of, and
/// whether it is solid.
typedef FurnitureBox = ({Vector3 at, Vector3 half, FurnitureStuff stuff, bool solid});

/// What furniture is made of.
enum FurnitureStuff {
  /// A bench's slats.
  wood(Color(0xFF9A6B45), 0.8),

  /// Legs, posts and roofs.
  metal(Color(0xFF3C4046), 0.5),

  /// A shelter's back.
  glass(Color(0xFF8FB4C8), 0.12),

  /// A stop's sign.
  sign(Color(0xFF1E5FB4), 0.4);

  const FurnitureStuff(this.color, this.roughness);

  /// Its colour.
  final Color color;

  /// How rough it is.
  final double roughness;
}

/// The bench or bus shelter a [CrowdSpot3DComponent] with
/// [CrowdSpot3DComponent.furniture] stands, as boxes: a bench long enough
/// for its [CrowdSpot3DComponent.capacity], its seat at its
/// [CrowdSpot3DComponent.seatHeight] just behind where its sitters stand; a
/// shelter's roof, glass back and posts behind a stop's row, and its sign
/// on a pole at one end. A corner to chat on has none.
abstract final class CrowdFurniture {
  /// [spot]'s boxes.
  static List<FurnitureBox> boxesOf(CrowdSpot3DComponent spot) {
    if (!spot.furniture) return const [];
    final row = spot.capacity * spot.spacing;
    switch (spot.kind) {
      case CrowdSpotKind.bench:
        final seat = spot.seatHeight, half = (row + 0.3) / 2;
        return [
          (at: Vector3(0, -(seat - 0.03), 0.34), half: Vector3(half, 0.03, 0.21), stuff: FurnitureStuff.wood, solid: true),
          (at: Vector3(0, -(seat + 0.26), 0.56), half: Vector3(half, 0.18, 0.025), stuff: FurnitureStuff.wood, solid: true),
          for (final x in [-half + 0.1, half - 0.1])
            (at: Vector3(x, -(seat - 0.06) / 2, 0.36), half: Vector3(0.03, (seat - 0.06) / 2, 0.2), stuff: FurnitureStuff.metal, solid: false),
        ];
      case CrowdSpotKind.wait:
        final half = (row + 0.6) / 2;
        return [
          (at: Vector3(0, -2.5, 0.55), half: Vector3(half, 0.04, 0.65), stuff: FurnitureStuff.metal, solid: false),
          (at: Vector3(0, -1.35, 1.1), half: Vector3(half, 1.1, 0.02), stuff: FurnitureStuff.glass, solid: true),
          for (final x in [-half + 0.05, half - 0.05])
            (at: Vector3(x, -1.25, 1.1), half: Vector3(0.04, 1.25, 0.04), stuff: FurnitureStuff.metal, solid: false),
          // Its sign on a pole at one end, towards the road.
          (at: Vector3(half + 0.4, -1.45, -0.1), half: Vector3(0.035, 1.45, 0.035), stuff: FurnitureStuff.metal, solid: false),
          (at: Vector3(half + 0.4, -2.6, -0.1), half: Vector3(0.02, 0.22, 0.3), stuff: FurnitureStuff.sign, solid: false),
        ];
      case CrowdSpotKind.chat:
        return const [];
    }
  }

  static Vector3 _axis(int axis, double value) => switch (axis) {
    0 => Vector3(value, 0, 0),
    1 => Vector3(0, value, 0),
    _ => Vector3(0, 0, value),
  };

  /// [spot]'s solid boxes, as its collider sees them.
  static List<SolidPart> solidOf(CrowdSpot3DComponent spot) => [
    for (final b in boxesOf(spot))
      if (b.solid) SolidBox(b.half.x, b.half.y, b.half.z, x: b.at.x, y: b.at.y, z: b.at.z),
  ];

  /// [boxes] of one stuff as a mesh: positions, normals and triangle
  /// indices, each face's front out.
  static ({Float32List positions, Float32List normals, Uint32List indices}) meshOf(Iterable<FurnitureBox> boxes) {
    final p = <double>[], n = <double>[];
    final idx = <int>[];
    for (final b in boxes) {
      for (final axis in [0, 1, 2]) {
        for (final sign in [-1.0, 1.0]) {
          final normal = _axis(axis, sign);
          final u = _axis((axis + 1) % 3, 1);
          final v = _axis((axis + 2) % 3, 1);
          final c = b.at + Vector3(normal.x * b.half.x, normal.y * b.half.y, normal.z * b.half.z);
          final hu = Vector3(u.x * b.half.x, u.y * b.half.y, u.z * b.half.z);
          final hv = Vector3(v.x * b.half.x, v.y * b.half.y, v.z * b.half.z);
          final base = p.length ~/ 3;
          for (final corner in [c - hu - hv, c + hu - hv, c + hu + hv, c - hu + hv]) {
            p.addAll([corner.x, corner.y, corner.z]);
            n.addAll([normal.x, normal.y, normal.z]);
          }
          // The renderer's front is the winding whose right-handed normal
          // points along the shading normal, as the engine's MeshBuilder
          // winds shapes (wound the other way, a box draws inside out).
          final g = (hu * 2).cross(hv * 2);
          final flip = g.dot(normal) < 0;
          for (final (a, bb, cc) in [(0, 1, 2), (0, 2, 3)]) {
            idx.addAll(flip ? [base + a, base + cc, base + bb] : [base + a, base + bb, base + cc]);
          }
        }
      }
    }
    return (positions: Float32List.fromList(p), normals: Float32List.fromList(n), indices: Uint32List.fromList(idx));
  }
}

/// Draws the furniture of [CrowdSpot3DComponent]s: benches and bus
/// shelters, one mesh of each stuff a spot.
final class CrowdFurnitureRenderProvider extends RenderProvider<CrowdSpot3DComponent> {
  CrowdFurnitureRenderProvider();

  final Map<FurnitureStuff, GpuMaterial> _materials = {};
  ModelUploader? _uploader;

  @override
  Object? revisionOf(CrowdSpot3DComponent spot) => spot.furnitureKey;

  @override
  void build(RenderProviderContext context, Entity entity, CrowdSpot3DComponent spot, RenderProviderOutput out) {
    final boxes = CrowdFurniture.boxesOf(spot);
    if (boxes.isEmpty) return;
    if (!identical(_uploader, context.uploader)) {
      _materials.clear();
      _uploader = context.uploader;
    }
    for (final stuff in FurnitureStuff.values) {
      final mine = boxes.where((b) => b.stuff == stuff);
      if (mine.isEmpty) continue;
      final m = CrowdFurniture.meshOf(mine);
      final uvs = Float32List(m.positions.length ~/ 3 * 2);
      final primitive = context.uploader.uploadPrimitive(
        Shape3DMesh(positions: m.positions, normals: m.normals, uvs: uvs, indices: m.indices).toPrimitive(),
      );
      final material = _materials[stuff] ??= context.uploader.material(() {
        final (r, g, b) = LinearColor.of(stuff.color);
        return Material3DData(baseColor: (r, g, b, 1), metallic: stuff == FurnitureStuff.metal ? 0.6 : 0, roughness: stuff.roughness);
      }());
      out.addMesh(primitive, material, castShadows: true);
    }
  }
}
