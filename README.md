# Zboxing

3D boxing for Android, built in Godot 4.7 (Mobile renderer, Jolt physics). One round, player vs CPU, with KO by ragdoll.

All animation is procedural: two-bone IK arms and legs, planted feet with stepping, hips-lead-shoulders punch curves, spring-driven hit reactions. A KO switches the fighter to a jointed Jolt ragdoll that keeps the momentum of the punch. No mocap or imported art; meshes and sounds are generated in code.

## Controls

| Action | Touch | Keyboard | Gamepad |
|---|---|---|---|
| Move | left-side stick | WASD / arrows | left stick |
| Jab / Cross | JAB / CROSS | J / K | X / Y |
| Hook / Uppercut | HOOK / UPPER | L / I | B / A |
| Body shot (hold + punch) | BODY | F | LB |
| Block (hold) | BLOCK | Space | RB |
| Slip left / right | SLIP buttons | Q / E | LT / RT |

Counters (punching right after a block or slip, or into a whiff) hit harder. Big hits rock a fighter; enough damage is a KO.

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
godot --headless --path . --fixed-fps 60 -- --selftest      # 40 gameplay/rig/ragdoll checks
godot --path . --fixed-fps 60 -- --shots=/tmp/shots         # scripted screenshots
```

`scripts/harness.gd` drives both; it is only loaded when one of those flags is passed.

## Layout

- `scripts/boxer.gd`: fighter state, punches, IK pose, hit detection, KO
- `scripts/boxer_body.gd`: meshes, materials, ragdoll bodies and joints
- `scripts/main.gd`: fight director (rounds, hit-stop, slow-mo, FX, HUD wiring)
- `scripts/ai_brain.gd`: CPU fighter
- `scripts/arena.gd`, `fight_camera.gd`, `hud.gd`, `sfx.gd`, `fx.gd`: ring, camera, UI, synthesized audio, particles
