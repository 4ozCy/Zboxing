# Zboxing

3D MMA striking for Android, built in Godot 4.7 (Mobile renderer, Jolt physics). One five-minute round in an octagon cage, player vs CPU, with KO by ragdoll. Punches, kicks and a clinch game: grab, then slam, throw or choke. No ground fighting.

All animation is procedural: two-bone IK arms and legs, planted feet with stepping, hips-lead-shoulders punch curves, chambered roundhouse kicks, spring-driven hit reactions. Leg kicks add up and make a fighter limp. A skin shader shows bruises and swelling where shots land; heavy shots on a swollen brow cut it, and cuts bleed down the face, spray on impact and spatter the canvas. A KO hits with a long freeze, a flash and colour split, then switches the fighter to a jointed Jolt ragdoll that keeps the momentum of the strike, followed by a slow-motion replay (tap to skip). No mocap: the fighter mesh (CC0) is skinned onto the procedural rig; everything else, including sounds, is generated in code.

## Controls

| Action | Touch | Keyboard | Gamepad |
|---|---|---|---|
| Move | fixed stick, bottom left | WASD / arrows | left stick |
| Jab / Cross | JAB / CROSS | J / K | X / Y |
| Hook / Uppercut | HOOK / UPPER | L / I | B / A |
| Leg kick | LOW KICK | U | D-pad down |
| Head kick (hold BODY for a body kick) | KICK | O | D-pad up |
| Body shot (hold + punch or kick) | BODY | F | LB |
| Block (hold) | BLOCK | Space | RB |
| Slip left / right | SLIP buttons | Q / E | LT / RT |
| Grab (up close) | GRAB | G | D-pad left |
| While holding: slam / throw / choke | SLAM / THROW / CHOKE (the JAB / CROSS / HOOK buttons) | J / K / L | X / Y / B |

Counters (punching right after a block or slip, or into a whiff) hit harder. Big hits rock a fighter; enough damage is a KO. Slams and throws put the opponent on the canvas (they get back up unless it finishes them). A choke is a race against their escape: a fresh opponent fights out, a hurt one gets choked out for a submission win.

## Run

Open the folder in Godot 4.7, press Play. The main scene is `scenes/main.tscn`.

## Build the APK

Needs the Godot 4.7.2 export templates, an Android SDK (platform-tools + build-tools), JDK 17+, and the SDK/JDK paths set in Editor Settings → Export → Android. Then:

```sh
# release keystore via env vars (never commit it)
GODOT_ANDROID_KEYSTORE_RELEASE_PATH=/path/release.keystore \
GODOT_ANDROID_KEYSTORE_RELEASE_USER=alias \
GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD=pass \
godot --headless --path . --export-release "Android" build/zboxing.apk
adb install -r build/zboxing.apk
```

Use `--export-debug` to sign with the editor's debug keystore instead.

## Tests

```sh
godot --headless --path . --fixed-fps 60 -- --selftest      # 75 gameplay/rig/damage/grappling/ragdoll/replay checks
godot --path . --fixed-fps 60 -- --shots=/tmp/shots         # scripted screenshots
godot --path . --fixed-fps 60 -- --perf                     # draw calls, triangles and where they come from
```

`scripts/harness.gd` drives both; it is only loaded when one of those flags is passed.

## Layout

- `scripts/boxer.gd`: fighter state, punches and kicks, IK pose, hit detection, bruises and cuts, KO
- `scripts/boxer_body.gd`: glove meshes, skin shader, materials, ragdoll bodies and joints
- `scripts/fighter_model.gd`: skins the fighter mesh onto the rig (every bone follows its segment)
- `scripts/main.gd`: fight director (round, hit-stop, slow-mo, blood, KO replay, HUD wiring)
- `scripts/ko_replay.gd`: records bone transforms and plays the knockout back
- `scripts/ai_brain.gd`: CPU fighter
- `scripts/arena.gd`, `fight_camera.gd`, `hud.gd`, `sfx.gd`, `fx.gd`: octagon cage, camera, UI, synthesized audio, particles and blood decals

## Credits

Fighter model: Ultimate Modular Males by Quaternius, CC0 (`assets/fighter/LICENSE.txt`).
