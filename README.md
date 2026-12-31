# just_crowd_kit

Pedestrians for `just_game_engine` in 3-D, on a `just_traffic_kit` city. People walk its sidewalks and corners, keep right and pass each other, and cross at its crossings: with the walk signal under lights, in a gap in the traffic elsewhere. They stop at benches, bus stops and corners to chat, step aside from a car coming at them, run from one that is fast, and are knocked down by one that hits them, getting up a few seconds later. Far from the player they follow the walkway graph alone; the nearest walk in a Detour navmesh crowd (`just_navigation_kit`), steering round each other.

```dart
final engine = Engine(config: EngineConfig(
  extensions: [TrafficKit.extension, NavigationKit.extension, CrowdKit.extension],
  services: [Graphics3D(), Physics3D()],
));
await engine.initialize();
TrafficKit.systems(engine).forEach(engine.world.addSystem);
NavigationKit.systems(engine).forEach(engine.world.addSystem);
CrowdKit.systems(engine).forEach(engine.world.addSystem);
// Reads the cars and the people the level will spawn with it.
await SceneLoader.loadAsset(engine.world, 'assets/scenes/city.scene.json');
```

The app builds Jolt and Recast (`hooks: user_defines: just_jolt: build: true` and `just_recast: build: true`).

## A city's people

- **Where they walk.** The traffic kit's network has the walkways: each road's sidewalks, the corners round each junction, and a crossing over each road end with a zebra. A crossing under lights shows walk while the road it crosses is red, for long enough to get over.
- **Who they are.** One `CrowdSettings3DComponent` per level:
  - the person's model: a humanoid with the crowd's clips (`idle`, `idle_breathing`, `walk`, `run`, `dodge`, `dodge_back`, `hit`, `sit_enter`, `sit_idle`, `sit_talk`, `sit_exit`, `talk`, `phone`, `wait_arms`, `get_up`);
  - its looks, each with a weight: materials for the model's slots, or a `model` of its own (a different person with the same clips and skeleton), or both. With a model in every look the settings' model can stay empty;
  - density (people per 100 m of sidewalk round the player), most people, reach, how near the player the navmesh crowd starts (0 for the platform's), walking speed, a seed.
- **Where they stop.** A `CrowdSpot3DComponent` on an entity facing its front (-Z):
  - **bench**: up to its capacity sit side by side along its X, with a seat height (the clips sit at 0.5 m; a higher or lower seat draws them that much higher or lower). Sitting down, they stand in front of its entity and sit back 26 cm.
  - **chat**: they stand in a ring round it, talking, idling, on the phone.
  - **wait**: they stand in a row facing its front (a bus stop, a door).

  With `furniture` on (the default), a bench stands its own bench, long enough for its capacity, and a stop its bus shelter and sign (`CrowdFurniture`), drawn by the kit and solid to a `Collider3DComponent` set to **Match shape**. Passers-by within 12 m turn aside to one with room now and then, stay about its dwell time, and walk back to the sidewalk.
- **The navmesh crowd.** With a `NavMesh3DComponent` in the level and the navigation kit's system, the people nearest the player (up to the quality's number) walk as `NavAgent3DComponent`s in its crowd and keep out of each other's way; further off they keep to the walkways' lines. People on their way to a spot, at one, or lying down leave the crowd.
  - **Cut the roads out of the navmesh.** The crowd keeps agents on the navmesh, not on the sidewalks: on a navmesh that covers the roads, avoidance and corners push people into the lanes. `CrowdRoadCuts.of(network)` gives boxes over each road's asphalt between its crossings and over the junctions' arms, curved roads in pieces, and none over a walkway; made `NavArea3DComponent`s of area 0 (the editor's **Cut the roads out of the navmesh** does it), the crossings are the only asphalt left to walk. Bake again after.
  - Set `findCover` off on a city's navmesh: nobody takes cover there.

## Them and the traffic

- **Crossing.** At lights they wait for the walk signal. Elsewhere they cross when no car will reach the crossing for long enough: none coming down the road, none turning into it, none leaving the junction across it.
- **Cars stop for them.** Everyone who may be on the road is reported to the traffic (`TrafficSystem.reportObstacle`) each step: anyone on a crossing, lying there, getting up, running, stepping aside or walking back to the sidewalk, and anyone the crowd has pushed off their sidewalk. Drivers brake for them as for anything in their lane.
- **A car coming.** Someone a car is heading for steps aside; when it is fast they run from it. A car whose front half drives into someone at over 2.5 m/s knocks them down (someone who runs into a car's side or back steps away): their `Ragdoll3DComponent` goes limp with the blow and fires `PedestrianHitEvent`. After `CrowdSystem.downSeconds` (3.5 s) they get up and walk back to the sidewalk.

`CrowdQuality.phone` (Android, iOS) allows 30 people within 70 m, the nearest 12 within 18 m in the navmesh crowd, casting shadows within 20 m. `desktop` allows 120 within 110 m, the nearest 40 within 30 m, shadows within 40 m. Posed people's shadows are the dearest part of drawing them: each is drawn again for the shadow map. `CrowdSim` is the walking without entities, for tools and tests.

Measured on a Windows desktop in the workspace's traffic city (`traffic_city`), with the desktop's 120 people and 80 cars: the crowd system averages about 0.2 to 0.3 ms a step.

## In the editor

`package:just_crowd_kit/editor.dart` gives the editor `CrowdModule`: the level's Crowd, a bench, a bus stop and a chat spot in every 3-D Level Designer's palette; each spot's places (where people sit or stand and which way they face) drawn over the scene; and on the Crowd's card what the crowd is doing in Play and **Cut the roads out of the navmesh** (`CrowdRoadCutter`: the cuts under a "Road Cuts" entity, those from before replaced, one undo step).

## The workspace's pedestrian

The workspace's traffic_city gives each look a person of its own: ten Mixamo characters (`assets/models/people/`), each with the same 15 clips, retargeted with the humanoid-rig-animate tool. Eight are from Quaternius' Universal Animation Library (CC0, quaternius.com): `sit_enter`, `sit_idle`, `sit_talk`, `sit_exit`, `talk`, `phone`, `wait_arms`, `get_up`. The other seven (`idle`, `idle_breathing`, `walk`, `run`, `dodge`, `dodge_back`, `hit`) are Mixamo's, like the characters: they may be used in a finished game, not passed on as files of their own.
