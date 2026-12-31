# Changelog

## 0.2.0-beta.1

Requires just_game_engine ^2.3.0, just_traffic_kit ^0.2.0-beta.1 and just_navigation_kit ^0.2.0-beta.1.

### Added

- **Different people in one crowd.** A `CrowdLook` can name a `model` of its own: a different person with the crowd's clips (the same humanoid skeleton), drawn in place of `CrowdSettings3DComponent.model`, with its weight. Looks without one keep the settings' model and recolour its slots as before; the settings' model may be empty when every look has its own.
- `CrowdSettings3DComponent.modelOf(look)` (the model a look is drawn with) and `hasModel` (whether anyone can be drawn).

### Changed

- A look that has no model to wear (none of its own, none in the settings) never comes.
- The editor's crowd summary counts the different people.
- A look saves `model` only when it has one: old saves read and write the same.

### Fixed

- Benches and bus shelters are no longer drawn inside out. Their boxes' faces were wound back to front for the renderer (its front is the side a triangle's right-handed normal points to, as the engine's `MeshBuilder` winds shapes), so each box showed its far faces.
- People someone else destroyed (a level cleared) are let go: they were taken out of the pool and spawned again, or walked on, and that threw.
- The people are there as a level begins: their models and materials are read with it, by `SceneLoader.loadAsset` and as the editor opens the scene. They were read once the level played.

## 0.1.0-beta.1

### Added

- **`CrowdSettings3DComponent`**: a level's people: the person's model, its looks (`CrowdLook`: materials for its slots, with weights), density, most people, reach, navmesh crowd distance, walking speed, seed.
- **`CrowdSpot3DComponent`**: a bench, a corner to chat on or a place to wait, with its capacity, dwell, seat height and spacing.
- **`CrowdSim`**, the walking without entities, on the traffic kit's walkways:
  - people keep their own place across a sidewalk, keep right of people coming the other way, and slow behind or pass people ahead;
  - at each corner they choose their next way; at a crossing they wait for the walk signal, or for a gap in the traffic (`gapClear`);
  - they turn aside to spots with room, and sit (enter, sit or talk, leave), chat or wait there;
  - `dodge`, `flee`, `knockDown` and `getUp`; after getting up off the sidewalk they walk back to it;
  - each person's clip, its speed matched to their pace, and where its root is drawn (`Pedestrian.rootOffset`), eased with the clips' cross-fade, so sitting down, getting up and standing from the ground don't jump.
- **`CrowdSystem`** runs a level's people:
  - it spawns them round the player on sidewalks out of view, from a pool, in their looks, and lets them go far off;
  - the nearest walk in the navmesh crowd as `NavAgent3DComponent`s, the rest on the walkway lines; people at spots or on the ground leave the crowd;
  - it finds the cars near people (traffic cars, and anything with a `TrafficObstacle3DComponent` and a body), has people step aside or run, and knocks down whoever a car hits (`Ragdoll3DComponent.goLimp`, `PedestrianHitEvent`), getting them up after `downSeconds`;
  - it reports everyone who may be on the road to the traffic (`TrafficSystem.reportObstacle`), and asks the traffic whether a crossing without lights is clear;
  - people cast shadows only near the camera (`CrowdQuality.shadowDistance`);
  - it follows the world's floating origin.
- `CrowdQuality` (`phone`, `desktop`), `CrowdKit.extension` (installs the traffic kit), `CrowdKit.systems`, `CrowdKit.platformQuality`.
- **Furniture**: a bench spot stands its bench, a stop its shelter and sign (`CrowdSpot3DComponent.furniture`, `CrowdFurniture`, `CrowdFurnitureRenderProvider`), solid as boxes.
- **`CrowdRoadCuts`**: boxes over a city's asphalt between its crossings, for `NavArea3DComponent`s that keep the navmesh crowd off the lanes; never over a walkway.
- Only a car's front half driving into someone knocks them down; someone running into its side or back steps away.
- **The editor** (`package:just_crowd_kit/editor.dart`, `CrowdModule`): palette pieces (Crowd, bench, bus stop, chat spot), spots' places drawn, the crowd's numbers in Play, and Cut the roads out of the navmesh (`CrowdRoadCutter`).
