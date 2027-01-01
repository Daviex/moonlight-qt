# Play PC games on a Steam Frame virtual screen

The Linux ARM64 package uses this fork's Moonlight-Qt launcher for pairing, profiles and the game library. Opening a game starts Moonlight XR for Frame, which displays the ordinary PC stream on a screen in the headset. Use the same Sunshine or Apollo host you normally stream from.

## What this branch includes

The branch builds the [Moonlight XR for Frame 1.6.0 player](https://github.com/simplysanatori/moonlight-xr-steam-frame/releases/tag/v1.6.0) with local changes. The [installer](#install-and-play) downloads a specific verified AppImage. Features described here reach that installer when a new package is published and pinned.

* **In Moonlight-Qt**, choose a profile, pair a PC, select games and set defaults for the next stream. The PC check lists advertised capabilities.
* **During a stream**, use the bar below the screen and its gear menu for live adjustments. Some options, including foveated rendering, take effect on the next stream.
* **Scope of this package.** The upstream standalone launcher, its Test Stream benchmark and its flat-window launch mode are outside this build. The [PyroWave probe](#experimental-pyrowave-on-frame) checks the local decoder only. Microphone sharing uses the [Vibepollo extension](#vibepollo-extensions) and requires explicit permission.

## Show Frame controllers

Select **gear → Controls → Show controllers → Frame** in the headset. In passthrough, review the controller visibility prompt first.

On launch, a Python 3 cache manager runs the bundled `mlxr-frame-tools frame-models` converter when needed. It reads both controller models from the headset's SteamVR installation and stores the pair under `$XDG_CACHE_HOME/moonlight-steam-frame/controllers` (normally `~/.cache/moonlight-steam-frame/controllers`). Updated assets, a changed converter or an incomplete pair trigger a rebuild. If the assets are missing, streaming and input still work. Restart Moonlight after restoring the files. The downloadable package contains no Valve controller artwork.

## Text clarity on the headset

The stream resolution and SteamVR's render resolution are independent. With SteamVR running, the installer requests 3408×3408 per eye for the verified Moonlight shortcut if there is no custom resolution. To adjust it manually, open **SteamVR Settings → Video → Per-application video settings → Moonlight for Steam Frame → Render resolution**. Reconnect the stream to recreate the eye textures. A higher resolution costs GPU time and power.

For flat 2D, set **Screen → Curvature** to 0% and turn off **3D video → Enable 3D**. In 1.6 you can leave a depth model selected for later. **Picture → Supersampling** applies when at least 1.3 source pixels fit across each display pixel on the flat screen. Check its status in the in-stream Picture panel. Moving the screen farther away or making it smaller can activate the filter. For curved screens and 3D, try **Sharpen small text on curved or 3D screens**.

## Experimental PyroWave on Frame

In a build from this branch, select **Video codec → PyroWave (XR, experimental)** with Automatic decoding, SDR and 4:2:0. Start at 1920×1080 on a fast network. The player tests two known pictures on the local Vulkan GPU before requesting PyroWave from a compatible host. If the host lacks the capability or the GPU fails the test, it tries H.264 at a reduced bitrate when the host and resolution allow it. If negotiation fails after launch, select Automatic or HEVC. Automatic never requests PyroWave. Desktop calibration and packet pacing controls do not apply to this player.

To check the GPU alone, run `./Moonlight.AppImage --pyrowave-probe`. A pass checks decoded pixels and readback. Real streaming also depends on the host, network, video upload and OpenXR runtime.

### Measure GPU decoding

Run `./Moonlight.AppImage --pyrowave-probe --benchmark 1920 1080 90 --compute` on the headset. An optional final `--fragment` selects the alternate shader path. Five warmup frames precede the samples. The probe alternates two synthetic pictures and verifies all visible pixels outside the timed section.

On one Frame (Turnip Adreno 750), two 90-frame compute runs with direct readback measured 1.90–1.93 ms median at 1080p and 10.53–11.23 ms at 4K. A comparison with the extra plane copy measured 2.11–2.48 ms and 10.98–11.08 ms respectively. Results overlap at 4K. This measures synthetic decoding and CPU readback only. It excludes transport, video upload, depth inference, composition and display. Start at 1080p and check a real game before raising resolution.

## Install and play

1. Leave Steam running on the Frame, signed in to the account that will use Moonlight. Open **+ → Launch a program → Desktop**, then Konsole, or connect to the headset over SSH. Run the installer as your regular user to register Moonlight in **Library → Non-Steam**.

   ```sh
   curl -fsSL https://raw.githubusercontent.com/Daviex/moonlight-qt/feature/steam-frame-xr/scripts/install-steam-frame.sh | bash
   ```

2. Reopen **+ → Launch a program** and select **Moonlight for Steam Frame**. This opens the same shortcut as the Steam library, so both launch paths use Moonlight's Steam Input layout. Run the same install command again to update the AppImage.
3. In the Moonlight menus, use the **D-pad** to move, **A** to select and **B** to go back or dismiss a dialog. Select or create a Moonlight profile, pair with the PC and choose a game. For a first session, use 1920×1080 at 60 FPS, SDR, and the automatic or H.264 codec setting.
4. Once the stream opens, hold **left View + left grip** for half a second to switch between pointer and gamepad mode. In gamepad mode, the XR player sends the two Frame controllers to the host as one Xbox controller by default. [Player controls](https://github.com/simplysanatori/moonlight-xr-steam-frame/blob/v1.6.0/docs/USER_GUIDE.md#gamepad-mode)

Grab the screen's move handle to position it or a corner to resize it. The launcher's **UI scale** setting controls its menus. The gamepad disconnect shortcut is **Start + Select + L1 + R1**. Host settings determine whether the game keeps running after disconnection.

### Configure the active profile

Open **Settings** before starting a game. Moonlight and XR options share one page. Choose resolution, frame rate and base bitrate under **Video**. Set size, placement, aspect ratio, edge fade and corner radius under **Screen**. A room or saved game layout can override that placement.

For an ultrawide stream, use **Screen → Split 2D screen in void or passthrough**. Choose two halves, three thirds or a wide center. The PC still sends one picture. Use a single screen for rooms, 3D, head locking, head following or zoom. To see your real keyboard in a room, try **Environment → Passthrough window in virtual rooms**.

Under **Audio**, select stereo, 5.1 or 7.1 channels. Enable **Virtual surround** to place speakers around the virtual screen using the player's binaural renderer.

Under **Tracking and keyboard**, choose how to point and click. Hand tracking and gaze require runtime support and permission. Head pointing with dwell clicks works without gaze. Enable opentrack only when you want to send head pose to a receiver on your host. Choose Moonlight's keyboard layout here. The optional Steam and Full Keyboard integrations require SteamVR and a controller. Full Keyboard also needs its own app.

In **Frame controllers**, choose **Start stream in → Pointer mode** or **Gamepad mode** and check **Gamepad shortcut** before playing. For automatic gamepad activation, release all buttons once the video appears with both controllers awake and menus closed. Use **Show stick, trigger and rumble calibration** for individual adjustments. If you also use a physical controller, choose what the Frame controllers do under **When using a physical gamepad**.

For mouse and keyboard games, **Start with motion aim** takes priority over the starting mode. Set the aiming hand and sensitivity there. With motion aim enabled, the shortcut switches between aiming and the pointer. To switch to a gamepad, use **gear → Controls → Mode**.

**Gyro mouse in gamepad mode** turns controller motion into mouse movement. Forwarding gyro data to the PC as gamepad motion requires host support for PlayStation motion input. Switch gamepad mode off and on to pick up a new gyro source.

### Uninstall

To remove the installed AppImage and its menu entry while keeping your Moonlight profiles and paired PCs, run:

```sh
curl -fsSL https://raw.githubusercontent.com/Daviex/moonlight-qt/feature/steam-frame-xr/scripts/install-steam-frame.sh | bash -s -- --uninstall
```

If the library shortcut remains, open **Library → Non-Steam → Moonlight for Steam Frame**, select the gear icon, then **Manage → Remove non-Steam game from your library**.

### Manual installation in the Steam library

Download the AppImage and its `.sha256` file from the Steam Frame release, or unzip the **Moonlight-Steam-Frame-AppImage-aarch64** artifact from a successful build. On the headset, run `sha256sum -c Moonlight-*-aarch64.AppImage.sha256` and `chmod +x Moonlight-*-aarch64.AppImage` in that directory. Add the `.AppImage` to Steam as a non-Steam game and leave the compatibility tool override off. [Steam Frame builds](https://github.com/Daviex/moonlight-qt/actions/workflows/build-steam-frame.yml?query=branch%3Afeature%2Fsteam-frame-xr)

If Steam reports a FUSE mount error, enter `APPIMAGE_EXTRACT_AND_RUN=1 %command%` in the shortcut's **Launch Options**. The runtime extracts the AppImage for that launch. The `.tar.gz` distribution also remains available for manual installations. Extract it and add `Moonlight-Steam-Frame/launch.sh` to Steam. [AppImage runtime options](https://docs.appimage.org/user-guide/troubleshooting/fuse.html#extract-and-run-type-2-appimages)

## Overlays and diagnostics

During a stream use **gear → Picture → Stats → Device** to see the Frame battery, charging state and CPU/GPU temperatures. Choose **Off** to hide the overlay. In the launcher, enable **Settings → Picture → Show overlay** and choose **Frame battery and temperatures** under **Overlay content** to start with it visible.

Choose **Performance graphs** in the launcher or **Graphs** during a stream to review up to five minutes of measurements. Set **Overlay position → Screen** to pause the graphs, step through a particular second or switch between network and headset data. **History** lists up to eight previous sessions of at least ten seconds for the same PC and game in the active profile. History is saved locally even with the overlay hidden. To stop saving new entries, turn off **Picture → Save graph history for streams lasting at least 10 seconds** before your next stream.

For a quick glance, choose either wrist or both under **Overlay position**, then select **Watch side** or **Palm side**. Graph controls appear only on the front panel. To move that panel, close the gear menu, point at the panel and hold the side grip. Release to place it. Recentering returns it to the screen.

### Gaze diagnostics

For a 2D stream, open **gear → Picture → Gaze overlay**. The same control
appears in the launcher under **Picture → Show gaze and encoder diagnostics**.
It starts off and is independent of the Stats overlay and gaze sharing.

* The cyan dot marks the currently tracked point on the video. Look inside
  the screen while the player has focus. It can work entirely on the headset.
* The green ring outlines the region reported by a compatible Vibepollo
  encoder. It follows the most recent confirmation, so it can trail the dot.
  The percentage counts completed frames with an active quality map.
  The ring disappears when feedback expires or the map is inactive.
* For host feedback, enable **Vibepollo · experimental → Share gaze region
  for video encoding** and reconnect to a compatible NVENC H.264 or HEVC host.
  The device must allow gaze encoding. Older hosts can still stream without
  reporting a region. Neither marker measures Valve's local rendering density.

### Physical gamepad display

To hide the diagram that lights up when pressing buttons on a physical Steam Controller, open **Settings → Frame controllers → Physical gamepad button display** and select **Off**. Start a new stream to apply the profile setting. Automatic hides it after four seconds without input. This does not affect gamepad input or the tracked controller models.

## Streaming quality and recovery

**Settings → Streaming quality** offers Fast (75% of the resolved bitrate), Balanced (100%) and Quality (125%). Choose **XR frame pacing → Use preset** to follow the preset or select a specific mode. **Effective frame pacing** shows which mode will apply. Enable headset FPS matching only when the PC can supply that rate. Enable per-connection rates to override the preset on Wi-Fi, the wireless adapter, USB or Ethernet. A zero rate inherits the preset.

Use the PC check in the game list to inspect advertised capabilities before connecting. Per-game input settings include rumble strength and distribution, grips, gyro source and activation. Values left at the profile default continue to follow the profile.

**Connection and diagnostics** shows the most recent completed stream's video mode, bitrate, path, per-eye recommendation, Valve layer status, tracking availability and negotiated host features. It also exposes network selection and optional [failover](steam-frame-multilink.md). The per-eye recommendation does not measure optical sharpness.

Compare streams of similar duration. Mean network RTT measures a round trip. The decoder-to-display estimate includes decoding and uses OpenXR's predicted display time. It does not measure input-to-photon latency. Unrecoverable FEC reports and frames discarded while waiting for reference frame recovery can describe the same interruption. Read them separately.

Under **Session**, turn on **Retry a lost connection for about a minute** for longer interruptions. You can also enable **Send Wake-on-LAN if the PC does not respond**. This requires a PC configured to wake over the network. The player attempts to resume the same game. If it offers a lower bitrate and you accept, the reduction applies for the rest of that session. Your normal bitrate returns the next time you start a stream.

## Vibepollo extensions

**Vibepollo · experimental** has two independent switches, off by default. They apply to compatible paired PCs in the current profile from the next connection. Use the [matching Windows host branch](https://github.com/Daviex/Vibepollo/tree/codex/steam-frame-xr). Both extensions require encrypted RTSP and encrypted control v2. Session diagnostics show negotiation, which does not confirm microphone playback or visual quality.

* **Share gaze region for video encoding** sends the normalized point on a 2D video surface to the PC. It requires tracked eyes and native NVENC H.264 or HEVC on this host. Compare the same scene and bitrate with the option off and on. Local Valve foveation is independent. Stereo, looking outside the screen or losing tracking removes the region.
* **Send microphone to PC** captures the default headset input while the XR session has focus and the headset is worn. On the Windows host enable the XR microphone in Audio settings, allow it for the device and game, and provide VB-CABLE. Select **CABLE Output (VB-Audio Virtual Cable)** as the game's recording device. The host writes only to **CABLE Input (VB-Audio Virtual Cable)**. To stop sharing immediately, open the system dashboard or disconnect. Turn the option off before the next stream to keep it disabled. The Qt launcher disables the standalone player's microphone path even if a native configuration file enables it.

Run the interop test in tests/steam-frame/test-xr-interop.py with the Vibepollo checkout as its argument on Linux with Opus and PulseAudio development packages.

## Starting, resuming and closing a session

When Steam automatically opens its dashboard during the switch to XR, Moonlight tries to dismiss it once while you are wearing the headset. Menus opened after the game gains focus stay open. If Steam does not report the automatic transition, choose **Resume** as usual. To keep the startup dashboard, set `MOONLIGHT_KEEP_STEAM_DASHBOARD=1` in the launch environment.

By default, removing the headset releases held input and mutes sound while keeping the connection open. Put the headset back on to continue. This uses battery and network bandwidth. Under **Settings → Session**, set **Headset removed** to a positive number of seconds to disconnect instead. Existing explicit timeouts are respected. After a disconnect use **Resume** in the launcher if the host still has the game open. System sleep or a lost network connection can still interrupt the stream.

To close Moonlight with the controller pointer, select **Exit** in the top right of the launcher and confirm. The button is also available on the profile screen. During a stream, choose **Disconnect** to return to the launcher without asking the PC to close the game. **Quit App** asks the host to end the game.

## Video and compatibility

The launcher passes the selected profile's pairing identity, pinned server certificate, game ID, and effective resolution, frame rate, bitrate, codec and audio setting to the player. A per-game override takes precedence over the profile default. Screen position and size are saved separately for each profile.

On Steam Frame, **Settings** hides controls for the desktop player, including desktop VRR, frame tracing, mouse capture and direct Steam Controller drivers. Their stored values are preserved. The A/B and X/Y swap applies to launcher navigation. The per-game controller options still configure the XR player. If a profile or game already enables HDR or YUV 4:4:4 in the launcher, turn off the marked option before streaming. It then disappears from this view.

Automatic offers H.264 and HEVC. It can also offer AV1 when the headset supports hardware AV1 decoding, hardware decoding is enabled and gaze sharing is off. Selecting HEVC explicitly requires HEVC support on the host. Keep the Qt HDR and YUV 4:4:4 options off. The native player's 10-bit and HDR controls are separate. Accepted stream dimensions are 64 to 16384 pixels per side, with a minimum bitrate of 500 kbps. Host requests are capped at 144 FPS and 500 Mbps. The headset's OpenXR runtime controls presentation.

In **Settings → 3D video**, enable 3D to try local conversion. It starts off. ZipDepth Light is preselected. ZipDepth Full and EdgePad are alternatives. An older MiDaS selection maps to ZipDepth Full. **Depth maps per second** controls inference independently of stream FPS. Reduce it or disable 3D if the headset gets warm. **Stabilize depth** and **Adjust depth to your eye distance** are optional. For a stereo source on the PC, choose side-by-side or top-bottom and check the eye order and per-eye resolution. Models and licenses ship under `app/assets/depth`.

## Navigating settings on Steam Frame

Open **Settings** in the launcher. Wide windows show the
sections down the left side. Compact windows use the selector at the top.
Use **LB / RB** to switch categories from anywhere on the page. In the
category list, **↑ / ↓** moves the highlight and **A** enters the controls.
Use **B** to return to the categories, then **B** again to leave Settings.
The hints at the bottom follow the controller layout and the profile's A/B swap.
With a keyboard, use Page Up / Page Down, Enter or Tab, and Escape.
With the pointer, click a category or open the compact selector directly.
Use **Interface** for the menu language, UI scale and launcher button layout.
Choose **Done** to return to the launcher.

**Reset section** restores the current XR section and keeps saved game layouts.
In **Audio** and **Session**, **Reset XR options** restores only the XR controls.
For example, resetting virtual surround keeps your selected audio channels.
Per-game overrides remain in each game's settings.
The last stream summary appears below the controls in **Connection and diagnostics**.

## Pause periodic Wi-Fi scans during streaming

If you play in one spot on a mesh network, try **Settings → Connection and diagnostics → Pause background Wi-Fi scans during streaming**. It starts off for each profile. Moving between rooms with it enabled may delay switching to a stronger access point. The option applies to the next stream and is independent of the selected connection path.

Install the optional service once on the headset from a trusted checkout of this branch. For a standalone install, copy `scripts/install-steam-frame-bgscan.sh` and all three files from `packaging/steam-frame/bgscan/` into the same directory and run the following command there.

```sh
sudo bash ./install-steam-frame-bgscan.sh
```

Reopen **Settings → Connection and diagnostics** and enable the option. Moonlight runs as your normal user. Only the local `steamos` account and root can access the socket. Any process running as that user can request a pause. The service accepts a fixed request with no network or command arguments. It operates on the current `wlan0` connection with a supported `wpa_supplicant` simple background scan policy. It leaves saved Wi-Fi profiles untouched. If unavailable, streaming continues normally.

After the first picture, check `journalctl -b -u moonlight-frame-bgscan.service` for `Paused background Wi-Fi scans`. After disconnecting, look for `Restored background Wi-Fi scans`. The service also releases the pause if the launcher exits unexpectedly. It leaves newer changes to the policy alone. Manual scans, other applications and firmware can still trigger scans. Compare similar sessions lasting several scan periods before judging the effect on packet loss.

To remove the service, end the stream and run `sudo bash ./install-steam-frame-bgscan.sh --uninstall` from the same directory. Removing the AppImage alone leaves the optional service installed.

## Game layouts and button bindings

In **Settings → Screen**, turn on **Remember layout per game** to keep a screen layout for each game on a PC. Enable **Also remember picture, room and 3D per game** if you want those choices saved separately too. The launcher uses the PC name and numeric game ID for the layout and the server's game title for custom button bindings.

The launcher reads `bindings.ini` and `macros.ini` from `~/.config/moonlight-xr/` (or `$XDG_CONFIG_HOME/moonlight-xr/`). For profile-specific overrides, put either file under `profiles/<profile-id>/` in that directory. Each file overrides its shared counterpart independently. Edits made outside Moonlight take effect on the next stream. [Binding syntax](https://github.com/simplysanatori/moonlight-xr-steam-frame/blob/v1.6.0/docs/BINDINGS.md)

To edit shortcuts in the headset, select **Host** on the bar to open **PC Keys**. When the player closes, Moonlight saves changed macros to the active profile. Editing a shared macro creates a profile override and leaves the shared file intact. If the profile file changed outside Moonlight during the session, the external edit takes priority.

The same profile directory holds graph history (`session-history.txt`), network measurements (`netpath-history.ini`) and whether the host kept a game open after a disconnect (`host-apps.ini`). These files are local to the profile. They contain measurements and identifiers, with no pairing keys, PC addresses or gaze coordinates.

## Build and verification

The manually triggered **Build Steam Frame ARM64** workflow compiles the Qt launcher and the native player with local changes for Qt handoff, rendering, input and streaming. It accepts the selected host-issued game ID directly, including games beyond the first 96 entries. If a different game has started on the PC, the player returns to the launcher so you can choose whether to close it. The runtime assets come from the checksum-verified ARM64 [1.6.0 release](https://github.com/simplysanatori/moonlight-xr-steam-frame/releases/tag/v1.6.0).

This build leaves the upstream reporting endpoint unset, so headset reports can only be saved locally. The package includes a `SOURCES` file identifying its inputs. To reproduce it on Linux ARM64, install the packages listed in the workflow and run `bash scripts/build-steam-frame.sh`. The build verifies the linked ncnn depth runtime and the packaged ZipDepth and EdgePad assets. The output is under `build/steam-frame/`.

The one-line installer selects a tested build by its release URL and SHA-256. To promote a new build, publish its verified AppImage and checksum in a dedicated `steam-frame-<commit>` GitHub prerelease, then update the URL and digest in `scripts/install-steam-frame.sh`. Existing users receive that build when they rerun the install command.

On a Linux development machine, `python3 tests/steam-frame/launcher-smoke.py /path/to/moonlight` exercises both launcher interfaces with a temporary host, certificates and mock player. Use a launcher built with `CONFIG+=steam-frame-xr`. Real-device acceptance includes hardware decoding, audio, gamepad input, moving the virtual screen, and disconnecting and resuming a game on the same host.
