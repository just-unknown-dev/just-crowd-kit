// A level's people are read with it: the settings say which models and
// materials the crowd will be drawn with.

import 'package:flutter_test/flutter_test.dart';
import 'package:just_crowd_kit/just_crowd_kit.dart';
import 'package:just_game_engine/just_game_engine.dart';

void main() {
  test('the level needs the people its crowd can spawn', () {
    final context = EngineContext(extensions: [CrowdKit.extension]);
    addTearDown(context.dispose);
    final needs = context.sceneNeeds;
    final settings = CrowdSettings3DComponent(model: 'person.glb');
    expect(needs.of([settings]).models, {'person.glb'});

    settings.looks = const [
      CrowdLook({'Shirt': 'red.material.json'}),
      CrowdLook({}, model: 'other.glb'),
      CrowdLook({'Shirt': 'never.material.json'}, model: 'never.glb', weight: 0),
    ];
    final of = needs.of([settings]);
    expect(of.models, {'person.glb', 'other.glb'});
    expect(of.materials, {'red.material.json'});

    settings.enabled = false;
    expect(needs.of([settings]).isEmpty, isTrue);
  });
}
