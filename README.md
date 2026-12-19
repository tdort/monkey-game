# Monkey Game

A gorilla-style VR game for Meta Quest (made for the Quest 3S), built with
[Godot 4.7](https://godotengine.org) and OpenXR. There's no thumbstick walking:
you push off the ground and walls with your hands, like in Gorilla Tag.

No watermark and no royalties. Godot is MIT-licensed, and the Godot logo splash
screen is turned off in `project.godot`.

## Controls

| Action | How |
|---|---|
| Move | Push your hands against the ground or a wall and the body moves the other way |
| Jump | Swing your arms down and back hard, then let go |
| Climb | Pull down on branches and tree trunks, hand over hand |
| Turn | Right thumbstick left/right (45° snap turn) |
| Higher / lower | Left thumbstick up/down (5 cm steps between 0.35 m and 1.0 m, remembered; a strong buzz means you hit the limit) |
| Reset height | Stand up straight and press **Y** |
| Ragdoll on / off | **B** (can be switched off on the computer) |
| Punch | Swing a hand into another gorilla's head or body |
| Respawn | Automatic if you fall off the map |

## Playing on PC

There's also a PC version, so friends without a headset can play with Quest players in
the same rooms. Get `MonkeyGame-PC-Windows.zip` (or `-Linux.zip`) from Releases, unzip
it and run `MonkeyGame.exe`. Windows may warn that the app is unrecognised; choose
**More info → Run anyway**.

| Action | PC controls |
|---|---|
| Move | WASD or arrow keys (Shift to run) |
| Jump | Space |
| Look | Mouse |
| Reach with a hand | Hold left mouse (left hand) or right mouse (right hand) |
| Climb / swing like VR | Hold a hand against the ground or a wall, move the mouse to drag yourself, then let go to launch. A quick pull flies further |
| Type on the computer | Walk up to it and click its keys |
| Free the mouse | Esc (click to grab it again) |
| Ragdoll on / off | F (can be switched off on the computer) |
| Punch | Swing a held-out hand into another gorilla |
| Hide the help text | F1 |

## Playing together

There's a computer in front of where you spawn. Tap its keys with your hands, like in
Gorilla Tag:

1. Type a room code (for example `F8V6S`) and tap **JOIN**.
2. If nobody is using that code yet, you get a new room. Anyone who types the same code
   joins you (up to 10 players).
3. **NAME** lets you type your name, **COLOR** changes your fur, **DEL** deletes a letter,
   **LEAVE** leaves the room.
4. **WEAR** puts on the next accessory that's out, **RAGDOLL** allows or blocks ragdoll,
   **COMFORT** turns the VR comfort vignette on or off.

## Voice chat

Open mic: just talk, and players near you hear you from your gorilla's head, quieter
with distance. Nothing is sent while you're quiet. Names turn green while someone talks.
Mute yourself with **MIC** on the computer (or **M** on PC). On Quest, allow the microphone
when the game asks the first time.

## Map

Three areas joined by lit tunnels with beams to swing on: the **Forest** (spawn and
computer), the **Canyon** to the north (mesas, arches, ramps) and the **Caves** to the
east (boulders, a rock roof, glowing crystals). Signs over each tunnel say where it goes.

## Accessories

The sign next to the computer counts down to accessory drops. When one drops it goes on
sale at the **ruby shop**, the stand to the left of spawn. Press its button once (it says
**SURE?**), then again to buy it. Bought accessories are yours forever, even after they
leave the shop: press their button, or **WEAR** on the computer, to put them on or take
them off. Other players see them on your gorilla. VR: push the button down with a hand.
PC: click it.

**Rubies:** you start with 500 and get 100 more every day you play (UTC days, using the
server's clock). Prices come from the `price` field in the drop list (250 if not set).
Rubies and bought accessories are saved on the device, so reinstalling resets them.

The drop list is downloaded from `https://api.monkeygame.cc.cd/v1/accessoriesdropdata.json`
(served by the game server's API port, see the `monkey-game-gs` README). To use another
address, set the repository variable `ACCESSORIES_URL`.

## Comfort

In VR the edges of your view darken while you move fast (swinging, flying, being punched,
ragdolling), which cuts motion sickness a lot. Your own view never tilts when you ragdoll;
only other players see you tumble. Turn the vignette off with **COMFORT** on the computer.

The rooms run on the Monkey Game server, which lives in the private `monkey-game-gs` repo.
To tell the game where your server is:

1. Run the server and put it behind Cloudflare (see that repo's README). You'll get an
   address like `wss://monkey.yourdomain.com`.
2. In this repo on GitHub, go to **Settings → Secrets and variables → Actions → Variables**
   and add a variable named `SERVER_URL` with that address.
3. Push something, or run the workflow. Every build after that connects to your server.

Until `SERVER_URL` is set, the computer shows **NO SERVER SET**.

## Getting the APK

GitHub Actions builds the APK (`.github/workflows/build-quest.yml`, about 5 minutes).
Download `MonkeyGame.apk` from the **Releases** page.

### Versions

The `VERSION` file holds the version being worked on (for example `0.0.4`).

| What you do | What you get |
|---|---|
| Push to `main` | Pre-release **Monkey Game 0.0.4 build 1**, then **build 2**, and so on |
| **Actions** → **Build Quest APK** → **Run workflow**, then choose **release** | Release **Monkey Game 0.0.4**. `VERSION` moves to `0.0.5` and the build number starts again at 1 |

To jump to a bigger version (say `0.1.0`), edit `VERSION` before the next push.

## Sideloading onto the Quest 3S

You only do steps 1–3 once.

1. **Get a developer account.** Go to <https://developers.meta.com/horizon/>,
   sign in with the same Meta account that's on your headset, create an
   organization (any name), and verify your account. Meta asks for a phone
   number or a payment method to verify.
2. **Turn on Developer Mode.** On your phone, open the **Meta Horizon** app.
   Go to **Devices**, select your Quest 3S, then **Headset settings** →
   **Developer mode**, and turn it on. Restart the headset.
3. **Install a sideloading tool on your PC:**
   - **SideQuest** (easiest): <https://sidequestvr.com/setup-howto>, the
     *Advanced Installer* version.
   - Or **Meta Quest Developer Hub** (official, Windows/Mac).
   - Or plain `adb` from Android platform-tools.
   - On Windows, also install the **Oculus ADB Drivers** if your Quest isn't
     detected.
4. **Connect the headset** to your PC with a USB-C data cable (a charge-only cable won't
   work). Put the headset on and accept **Allow USB debugging**. Tick
   *Always allow from this computer*.
5. **Install the APK:**
   - SideQuest: drag `MonkeyGame.apk` onto the SideQuest window, or click
     the "Install APK" button at the top.
   - adb: `adb install -r MonkeyGame.apk`
6. **Play.** On the headset, open the **App Library**, open the filter
   dropdown at the top right, and choose **Unknown sources**.
   **Monkey Game** is listed there.

Every build is signed with the same key (`tools/sideload.keystore`), so new
builds install over the old one with `adb install -r`. You don't need to uninstall first.

> That key is only for sideloading. If you ever publish to the Meta Horizon
> Store, make a new private key and keep it out of the repo.

## Unity version (alpha)

A Unity port lives in `unity/`. It runs next to the Godot version until 0.5.0, when the
game moves to Unity only. It's built with Unity 6 (Unity Personal can turn off the
"Made with Unity" splash since Unity 6, and it's off).

The Unity version has everything the Godot version has: VR arm movement, the same map
(exported from Godot by `tools/export_map.gd`), the computer with every key (WEAR, RAGDOLL,
COMFORT, MIC), the accessory drop board, online rooms, voice chat, punching, ragdoll (B),
the comfort vignette, and a PC version for Windows and Linux with the same controls as the
Godot PC client. Text uses Open Sans SemiBold, Godot's default font (SIL Open Font License,
`unity/Assets/Resources/MonkeyGame/OpenSans-LICENSE.txt`). Unity and Godot players share
the same rooms.

It installs as **Monkey Game (Unity Alpha)**, next to the Godot version.

### Building it on GitHub

GitHub needs your Unity account to build Unity. Add these in **Settings → Secrets and
variables → Actions → Secrets**:

| Secret | What |
|---|---|
| `UNITY_EMAIL` | The email of your Unity account |
| `UNITY_PASSWORD` | Its password |
| `UNITY_LICENSE` | The contents of your Unity license file (`Unity_lic.ulf`) |

To get the license file: install Unity Hub, sign in, and activate a free Personal license
(**Preferences → Licenses → Add → Get a free personal license**). The file is at
`C:\ProgramData\Unity\Unity_lic.ulf` on Windows, `/Library/Application Support/Unity/Unity_lic.ulf`
on Mac, or `~/.local/share/unity3d/Unity/Unity_lic.ulf` on Linux. Open it in a text editor
and paste everything into the secret.

Without these secrets the Unity build is skipped and only the Godot builds are made.
With them, every build also has `MonkeyGame-Unity.apk`, `MonkeyGame-Unity-PC-Windows.zip`
and `MonkeyGame-Unity-PC-Linux.zip`. The first Unity build takes
about 30–40 minutes; later ones are faster because the Unity Library folder is cached.

If you change the map in `scripts/level.gd`, run
`godot --headless -s res://tools/export_map.gd` so Unity gets the same map.

## Building on your own PC (optional)

On Linux, with Java 17+ and an Android SDK (`ANDROID_HOME`) that includes
`platforms;android-36`, `build-tools;36.1.0` and `platform-tools`:

```bash
./tools/build_apk.sh        # -> build/MonkeyGame.apk
```

To edit the game, install Godot 4.7.2 and open this folder. Then install the
**Godot OpenXR Vendors plugin v5** from the AssetLib tab (the build script
downloads it automatically).

## Project layout

| Path | What it is |
|---|---|
| `scripts/player.gd` | The arm locomotion. Speed, jump strength, hand size and `gorilla_head_height` (0.6 m) are exported variables at the top |
| `scripts/level.gd` | Builds the forest map out of boxes and cylinders. Change `map_seed` for a different layout |
| `scripts/main.gd` | Starts OpenXR and sets up the lighting |
| `scripts/computer.gd` | The in-game computer and its keyboard |
| `scripts/network.gd` | WebSocket connection to the server |
| `scripts/remote_players.gd` | Draws the other players' gorillas |
| `scripts/server_config.gd` | The server address (GitHub fills it in from `SERVER_URL`) |
| `scenes/main.tscn` | The main scene: player rig, controllers and level |
| `export_presets.cfg` | Android/Quest export settings |
| `tools/build_apk.sh` | Downloads Godot and the Quest plugin, then exports the APK |

## Ideas for next steps

- Tag mode: whoever is "it" tags others by touching them.
- Real models for the map and a gorilla body that other players can see.
- Settings for turn style (smooth or snap) and player height.
