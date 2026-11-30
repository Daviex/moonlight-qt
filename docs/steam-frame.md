# Play PC games on a Steam Frame virtual screen

The Linux ARM64 package uses this fork's Moonlight-Qt launcher for pairing, profiles and the game library. Opening a game starts Moonlight XR for Frame, which displays the ordinary PC stream on a screen in the headset. Use the same Sunshine or Apollo host you normally stream from.

## Install and play

1. Download the **Moonlight-Steam-Frame-AppImage-aarch64** artifact from the latest successful Steam Frame build. Unzip the GitHub download and copy the `.AppImage` and its `.sha256` file into a folder on your headset. [Steam Frame builds](https://github.com/Daviex/moonlight-qt/actions/workflows/build-steam-frame.yml?query=branch%3Afeature%2Fsteam-frame-xr)
2. In that folder, verify the download and make the AppImage executable. Add the `.AppImage` itself to Steam as a non-Steam game and leave the compatibility tool override off.

   ```sh
   sha256sum -c Moonlight-*-aarch64.AppImage.sha256
   chmod +x Moonlight-*-aarch64.AppImage
   ```

3. Open the shortcut, select or create a Moonlight profile, pair with the PC and choose a game. For a first session, use 1920×1080 at 60 FPS, SDR, and the automatic or H.264 codec setting.
4. In the headset, grab the screen's move handle to position it or a corner to resize it. The launcher's **UI scale** setting controls its menus. The gamepad disconnect shortcut is **Start + Select + L1 + R1**. Host settings determine whether the game keeps running after disconnection. [Player controls](https://github.com/simplysanatori/moonlight-xr-steam-frame/blob/v1.3.4/docs/USER_GUIDE.md)

If Steam reports a FUSE mount error, enter `APPIMAGE_EXTRACT_AND_RUN=1 %command%` in the shortcut's **Launch Options**. The runtime extracts the AppImage for that launch. The `.tar.gz` distribution also remains available for manual installations. Extract it and add `Moonlight-Steam-Frame/launch.sh` to Steam. [AppImage runtime options](https://docs.appimage.org/user-guide/troubleshooting/fuse.html#extract-and-run-type-2-appimages)

The launcher passes the selected profile's pairing identity, pinned server certificate, game ID, and effective resolution, frame rate, bitrate, codec and audio setting to the player. A per-game override takes precedence over the profile default. Screen position and size are saved separately for each profile.

The player supports H.264 and 8-bit HEVC in SDR. Selecting HEVC explicitly requires HEVC support on the host. Accepted stream dimensions are 64 to 16384 pixels per side, with a minimum bitrate of 500 kbps. Host requests are capped at 144 FPS and 500 Mbps. The headset's OpenXR runtime controls presentation. This package builds the player with its optional synthetic 2D-to-3D depth effect disabled.

## Build and verification

The **Build Steam Frame ARM64** workflow compiles the launcher and the player. The player uses Moonlight XR for Frame v1.3.4 with a small patch for starting games from Qt. It accepts the selected host-issued game ID directly, including games beyond the first 96 entries. If a different game has started on the PC, the player returns to the launcher so you can choose whether to close it. The runtime assets come from the checksum-verified ARM64 release. [Player release and corresponding source](https://github.com/simplysanatori/moonlight-xr-steam-frame/releases/tag/v1.3.4)

The package includes a `SOURCES` file identifying its inputs. To reproduce it on Linux ARM64, install the packages listed in the workflow and run `bash scripts/build-steam-frame.sh`. The output is under `build/steam-frame/`.

On a Linux development machine, `python3 tests/steam-frame/launcher-smoke.py /path/to/moonlight` exercises both launcher interfaces with a temporary host, certificates and mock player. Use a launcher built with `CONFIG+=steam-frame-xr`. Real-device acceptance includes hardware decoding, audio, gamepad input, moving the virtual screen, and disconnecting and resuming a game on the same host.
