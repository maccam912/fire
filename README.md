# Afterlight

A dusk campfire study for Godot 4.7.2 Mobile, with an ARM64 Rust GDExtension. The default fire starts with four hot sticks of kindling and five logs about a foot long.

[Download the latest signed Android APK](https://github.com/maccam912/fire/releases/latest/download/Afterlight.apk) · [All builds and checksums](https://github.com/maccam912/fire/releases)

The public APK uses a dedicated release key. If an older local development build is installed with a different key, remove that build once before installing the public APK. Later public versions can update in place.

![Afterlight at dusk, with smoke rising between the flames at the edges of a stack of logs](.github/afterlight.png)

## Use

Open the APK in landscape. Drag to orbit and pinch to zoom. Tap to open the controls. Both tabs let you pause and mute the fire. Close the panel with × to return to the quiet view.

**Fire** changes the running simulation.

| Setting | Range | Effect |
| --- | --- | --- |
| Wind | −6 to +6 m/s | Blows along the world's X axis. Direction on screen depends on the camera. |
| Oxygen | 0–42% | Controls combustion in the air and oxidation of char. Ordinary air is modeled at 21%. |
| Flammability | 0.25–2× | Changes the ignition threshold and rate of wood gas release for all wood. |
| Fuel speed | 0.1–12× | Changes drying, burning and ember cooling independently of air motion. Use − and + for 0.1× steps. |
| Playback | 0.25×, 0.5×, 1× | Watch the fire, drifting smoke, falling wood and fire sounds in slow motion. The camera, controls and forest ambience stay at normal speed. |

To see the airflow, try 0.25× playback with the wind set to Still. Watch the gaps around the kindling, then raise the wind to about 2 m/s. Smoke drifts to one side and flames can take hold where fresh air reaches the wood gas. At 1× fuel speed, the wood's drying, burning and cooling clock now runs at a quarter of its original rate.

**Wood** tilts the camera down so you can tend the fire, even while paused.

* Tap a log to select it or drag it into a new position. Drag empty ground to orbit. Turn the selection in 15° steps or delete it. Moving a log preserves its heat and burn pattern.
* Set the next log's length (6–30 inches) and moisture (0–60%), then tap **Add log**. The new piece starts cold in a low spot near the center. Add **Lit kindling** to start another fire on a cold bed. Kindling starts dry.
* To try a balancing act, pause, lay a log across two supports, and take one support away. Resume at quarter speed to see the loose end drop. Logs can also roll off a parallel piece or shift as a supporting log burns through.
* The header reports the hottest wood, the share of fuel spent and the deepest ash in millimeters. Ash stays where it falls through edits and repeated burns in the same session. Restarting with **Small** or **Large** clears the pit and applies the moisture setting to the new stack. Large restores the original roughly 2½-foot logs.

On desktop, click, drag and scroll with the mouse. Space pauses, S cycles playback speed, Tab or Esc toggles the panel, W opens Wood and R restarts the current size. In Wood, A adds a log, Q and E rotate the selected piece, and Delete or Backspace removes it.

## Android releases

[GitHub Actions](https://github.com/maccam912/fire/actions/workflows/android.yml) tests and exports each commit in a branch push. A separate job checks the package, signs the ARM64 APK, verifies its signature and publishes a full release with a SHA-256 checksum. The highest successful build is marked Latest. Pull requests and tag pushes do not publish.

The build number is 1,000 times the workflow run number plus the commit's one-based position in the push. Build 1001 has Android version code 1001 and version name `0.3.1001`. A retry keeps its number. A manual run allocates a new one. Each push supports up to 256 commits.

To publish from a fork, configure the Actions secrets `ANDROID_KEYSTORE_BASE64` (base64 of a JKS file with alias `afterlight`) and `ANDROID_KEY_PASSWORD` (the shared key and store password). Keep a private backup of the signing key for future updates.

## Build on an Apple Silicon Mac

Use Rust 1.94 or newer with cargo-ndk and the aarch64-linux-android target, Android SDK with NDK 28.2.13676358, Java 17 and Godot 4.7.2 with matching export templates. Set GODOT_BIN and ANDROID_NDK_HOME if the tools are elsewhere. Have the Android SDK and Java paths configured in Godot's editor settings. The Rust target directory and native binaries are generated locally.

```sh
./tools/native.sh desktop
./tools/godot.sh --headless --import
./tools/godot.sh
cargo test --release --manifest-path native/Cargo.toml
./tools/godot.sh --headless --fixed-fps 30 --script res://tools/interaction_test.gd
./tools/apk.sh
```

The sideload build uses the release template and a local development key by default. It writes build/Afterlight.apk. To use another signing key, set GODOT_ANDROID_KEYSTORE_RELEASE_PATH, GODOT_ANDROID_KEYSTORE_RELEASE_USER and GODOT_ANDROID_KEYSTORE_RELEASE_PASSWORD in the environment. Keep signing keys out of the project. For a 64-second accelerated flyaround with sound, run ./tools/film.sh with ffmpeg installed. The desktop capture is independent of device frame rate.

## What is simulated

* **Air and fire** — native/src/flow.rs advects velocity, heat, wood gas, oxygen deficit, visible smoke and a short-lived reaction tracer on a 56 × 56 × 48 grid with 31.25 mm spacing. Each 1/36-second step includes buoyancy, wind, heat loss, vorticity confinement, reaction and six pressure iterations. Once a pocket runs short of oxygen, its flame fades, it produces more smoke and the remaining fuel can ignite where it meets fresh air. Wind transports air and increases mixing across open cell faces. Solid cells block flow and supply no oxygen.
* **Wood** — native/src/fuel.rs solves 24 axial by 12 angular elements per piece. Heating comes from local gas, neighboring wood, conduction and approximate radiative exchange. Evaporation consumes heat, pyrolysis releases volatile fuel and leaves char, then oxygen-dependent char oxidation releases heat. A portion of the smoke and condensed vapor vents preferentially through nearby cooler cut ends. Radius and support geometry change as the stack burns down.
* **Motion and breakage** — native/src/fuel/mechanics.rs resolves gravity, contact forces and friction at 144 Hz. As the 24 cross sections thin, the center of mass moves and the contacts carrying the stack's weight change. A weakened log snaps at midspan when its estimated bending load exceeds the remaining strength there. Both halves inherit their share of the original material and motion, then settle independently. Slow motion interpolates the gas volume, lights and log poses between simulation steps.
* **Ash** — native/src/ash.rs accumulates loose residue from oxidizing char on a 96 × 96 ground grid. Steep piles spread, glowing flecks cool, and the accumulated bed supports new wood and displaces air. Its display volume uses an approximate loose yield and compacts at 16 cm.
* **Light** — shaders/plume.gdshader integrates a 3D volume up to the opaque scene depth. A narrow emitting layer approximates glowing soot and a weaker blue region on the air side. A periodic noise texture supplies unresolved detail as flow clears the logs. The two lights follow combustion and incandescent wood. The scene uses internal HDR, ACES tone mapping and SDR display output on Android.
* **Sound** — the mix follows flame activity, hot char, evaporation and wind. Source credits are in [sound](sound/CREDITS.md), [wood](wood/CREDITS.md) and [scenery](scenery/CREDITS.md).

## Limits

The grid, surface heat capacities, strength, rates, color model and local mixing are approximations for interactive use. Burn timing is tuned for viewing. Wood temperature is capped at 945 °C. The spent percentage weights oxidation progress by original wood volume, including burned-out pieces. Adding or deleting wood changes the total. Radiation uses four segments per log without inter-log occlusion. Pieces at least 21 cm long can split once. The solver allows up to 32 pieces including space reserved for future halves and limits placements to the ring and simulation height. Contacts use sampled cylinders and a circular boundary inside the stones. Fine bark displacement differs slightly from the collision surface. Smoke dissipates at the domain boundary.

The native tests cover air, heat, moisture, fuel, picking, fracture, live edits, ash and rekindling. The Godot interaction test drives the panel and camera with simulated touch and keyboard input. Omit `--headless` to also save screenshots in `build/`. Android checks used an ARM64 API 35 emulator. Physical-phone frame rate and sustained thermal behavior remain unmeasured.
