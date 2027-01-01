import QtQuick 2.12
import QtQuick.Controls 2.5
import QtQuick.Layouts 1.3
import QtQuick.Window 2.2
import SdlGamepadKeyNavigation 1.0
import SteamFrameSettings 1.0
import "ControllerLabels.js" as ControllerLabels

// Shared by the two launcher layouts. The caller supplies its existing Qt
// controls in launcherSlot so native preferences and XR resets stay separate.
Pane {
    id: pane
    objectName: "steamFrameSettingsPane"
    focus: true
    readonly property real unit: Math.max(14, metrics.height)
    readonly property bool wide: availableWidth >= 46 * unit && availableHeight >= 16 * unit
    readonly property real popupScale: (Window.window && Window.window.uiScaleFactor) || 1
    readonly property alias launcherSlot: launcherFields
    readonly property bool selecting: sectionPicker.activeFocus
    readonly property int launcherCategory: currentSection.launcher === undefined ? -1 : currentSection.launcher
    readonly property int sectionIndex: sectionPicker.currentIndex
    property bool consoleLayout: false
    property bool helpAvailable: false
    property bool swapFaceButtons: false
    readonly property bool keyboard: SdlGamepadKeyNavigation.inputMethod === "keyboard"
    readonly property string confirmKey: keyboard ? (selecting ? qsTr("Enter") : qsTr("Space"))
        : ControllerLabels.label("confirm", SdlGamepadKeyNavigation.controllerFamily, swapFaceButtons)
    readonly property string backKey: keyboard ? "Esc"
        : ControllerLabels.label("back", SdlGamepadKeyNavigation.controllerFamily, swapFaceButtons)
    readonly property string sectionKeys: keyboard ? "PgUp / PgDn"
        : ControllerLabels.label("sections", SdlGamepadKeyNavigation.controllerFamily, swapFaceButtons)
    signal done()
    signal enterLauncher()
    padding: Math.min(20, Math.round(unit * 0.8))
    background: Rectangle { color: "#12171f" }
    property int revision: 0
    property string errorMessage
    Timer { id: savedNotice; interval: 4000 }
    FontMetrics { id: metrics; font: pane.font }

    function activate() {
        SteamFrameSettings.refreshWifiScanService()
        savedNotice.stop()
        errorMessage = ""
        revision++
        focusSections()
    }
    function focusSections() {
        var picker = wide ? categories : compactPicker
        picker.forceActiveFocus(Qt.TabFocusReason)
        updateNavigation()
    }
    function selectSection(index) {
        if (index >= 0 && index < sections.length) sectionPicker.currentIndex = index
        focusSections()
    }
    function enterSection() {
        if (launcherCategory < 0) focusAfterLauncher()
        else if (consoleLayout) enterLauncher()
        else launcherFields.nextItemInFocusChain().forceActiveFocus(Qt.TabFocusReason)
    }
    function handleSectionKey(event) {
        // SDL can still be sending Tab/Backtab while focus is returning from
        // an editor. A direction should never confirm a category.
        var controller = SdlGamepadKeyNavigation.inputMethod === "controller"
        switch (event.key) {
        case Qt.Key_Up: case Qt.Key_PageUp: changeSection(-1); break
        case Qt.Key_Down: case Qt.Key_PageDown: changeSection(1); break
        case Qt.Key_Tab: case Qt.Key_Backtab:
            if (controller) changeSection(event.key === Qt.Key_Tab ? 1 : -1)
            else if (event.key === Qt.Key_Tab && !(event.modifiers & Qt.ShiftModifier)) enterSection()
            else return
            break
        case Qt.Key_Left: case Qt.Key_Right: break
        case Qt.Key_Return: case Qt.Key_Enter: case Qt.Key_Space:
            if (!event.isAutoRepeat) enterSection()
            break
        default: return
        }
        event.accepted = true
    }
    function focusAfterLauncher() {
        if (calibration.visible) {
            calibration.forceActiveFocus(Qt.TabFocusReason)
            return
        }
        // Audio and Session continue with player controls after the Qt form.
        for (var i = 0; i < playerRows.count; ++i) {
            var row = playerRows.itemAt(i)
            if (row && row.visible && row.enabled && row.editor) {
                row.editor.forceActiveFocus(Qt.TabFocusReason)
                return
            }
        }
        doneButton.forceActiveFocus(Qt.TabFocusReason)
    }

    // Mirror SteamFrameHandoff's preset fallback without writing an override.
    readonly property string effectivePacingLabel: {
        var mode = read("launcher/pacing", "preset")
        var index = pacingValues.indexOf(mode)
        if (index <= 0) {
            var preset = read("launcher/preset", "balanced")
            index = pacingValues.indexOf(preset === "fast" ? "latency" : preset === "quality" ? "smoothness" : "balanced")
        }
        return pacingLabels[index]
    }
    readonly property var pacingValues: ["preset", "latency", "balanced", "smoothness"]
    readonly property var pacingLabels: [qsTr("Use preset"), qsTr("Lowest latency"), qsTr("Balanced"), qsTr("Smoothest video")]
    function inForm(item) {
        while (item && item !== pane) {
            if (item === launcherFields) return true
            item = item.parent
        }
        return false
    }
    function updateNavigation() {
        // The window signal can precede the update of QML's selecting binding.
        // Read focus directly so the first direction already uses the new mode.
        var tabNavigation = !sectionPicker.activeFocus && !(consoleLayout && inForm(Window.activeFocusItem))
        if (activeFocus && SdlGamepadKeyNavigation.currentUiNavMode() !== tabNavigation)
            SdlGamepadKeyNavigation.setUiNavMode(tabNavigation)
    }
    Window.onActiveFocusItemChanged: {
        var item = Window.activeFocusItem
        if (!activeFocus || !item) return
        updateNavigation()
        if (inForm(item)) Qt.callLater(reveal, item)
    }
    // The classic controls normally only underline the current editor.
    // Give them the same visible focus outline as the category rail.
    Rectangle {
        readonly property Item target: pane.Window.activeFocusItem
        parent: pane.activeFocus && !pane.consoleLayout && pane.inForm(target) ? target : null
        anchors.fill: parent
        anchors.margins: -2
        radius: 5
        color: "transparent"
        border.color: "#8fcbff"
        border.width: 2
    }
    Connections {
        target: SteamFrameSettings
        function onSettingsChanged() { pane.revision++ }
    }

    function read(key, fallback) {
        // Track changes to the singleton without rebuilding the editor model.
        revision
        return SteamFrameSettings.getValue(key, fallback)
    }
    // Only launch arguments and player options sampled at startup need a
    // reminder. In-session controls such as brightness and volume do not.
    function appliesNextStream(key) {
        return key.indexOf("launcher/") === 0 || key.indexOf("stream/bitrate_") === 0 ||
               key === "display/foveated" || key === "stream/network_path" || key === "stream/virtual_surround" ||
               key === "vr/controllers_start" || key === "vr/motion_aim" || key === "display/session_history"
    }
    function write(spec, value) {
        savedNotice.stop()
        var previous = read(spec.key, spec.fallback)
        errorMessage = SteamFrameSettings.setValue(spec.key, value) ? "" : qsTr("Could not save this setting.")
        if (errorMessage) revision++
        else if (appliesNextStream(spec.key) && previous !== read(spec.key, spec.fallback)) savedNotice.start()
    }
    function resetSection() {
        savedNotice.stop()
        var rows = currentSection.rows
        if (!rows.length) return
        var previous = {}
        for (var i = 0; i < rows.length; ++i) {
            var spec = rows[i]
            if (appliesNextStream(spec.key)) previous[spec.key] = read(spec.key, spec.fallback)
        }
        var keys = rows.map(function(row) { return row.key }).concat(currentSection.resetAlso || [])
        if (!SteamFrameSettings.resetValues(keys)) {
            errorMessage = qsTr("Could not reset %1.").arg(currentSection.title)
            return
        }
        errorMessage = ""
        if (rows.some(function(row) { return appliesNextStream(row.key) &&
                                      previous[row.key] !== read(row.key, row.fallback) })) savedNotice.start()
    }

    function toggle(key, label, fallback, available) {
        return { key: key, label: label, fallback: fallback, available: available }
    }
    function number(key, label, fallback, minimum, maximum, step, available, minimumLabel, divisor) {
        return { key: key, label: label, fallback: fallback, minimum: minimum, maximum: maximum,
                 step: step, available: available, minimumLabel: minimumLabel, divisor: divisor }
    }
    function linkRatesEnabled() { return read("launcher/link_rates", false) }
    function showCalibration() { return calibration.checked }
    function motionAimEnabled() { return read("vr/motion_aim", false) }
    function statsEnabled() { return read("display/stats", false) }
    function nativeKeyboard() { return read("vr/keyboard", "moonlight") === "moonlight" }
    function stereoPair() { return read("3d/stereo_source", "depth") !== "depth" }
    function lastStreamSummary() {
        var stats = read("diagnostics/last_stream", null)
        if (!stats || !stats.width || !stats.height) return qsTr("No completed XR stream recorded in this profile yet.")
        var paths = [qsTr("Unknown"), qsTr("Wi-Fi"), qsTr("6 GHz adapter"), qsTr("Ethernet"), qsTr("USB cable")]
        var fdm = [qsTr("Unavailable"), qsTr("Off"), qsTr("Enabled")]
        var result = qsTr("Last stream · %1×%2 at %3 FPS · %4").arg(stats.width).arg(stats.height)
                .arg(stats.fps || "—").arg(paths[stats.path] || paths[0])
        if (stats.bitrate) result += qsTr(" · %1 Mbps").arg(stats.bitrate / 1000)
        if (stats.eye_width && stats.eye_height)
            result += "\n" + qsTr("OpenXR recommendation per eye · %1×%2").arg(stats.eye_width).arg(stats.eye_height)
        result += "\n" + qsTr("Valve foveation layer · %1").arg(fdm[stats.fdm] || qsTr("Unknown"))
        result += "\n" + (stats.gaze ? qsTr("Eye tracking signal received") : qsTr("No eye tracking signal recorded"))
        if (stats.uplink !== undefined) {
            var negotiated = [qsTr("Off"), qsTr("Gaze region"), qsTr("Microphone"), qsTr("Gaze region and microphone")]
            result += "\n" + qsTr("Negotiated with PC · %1").arg(negotiated[stats.uplink])
        }
        if (stats.rtt_mean) result += "\n" + qsTr("Mean network RTT · %1 ms").arg(stats.rtt_mean)
        if (stats.display_ms) result += "\n" + qsTr("Decoder input to predicted display · %1 ms (mean)").arg(stats.display_ms)
        if (stats.fec_events !== undefined && stats.rfi_drops !== undefined)
            result += "\n" + qsTr("Unrecoverable FEC reports · %1 · Frames discarded during RFI recovery · %2")
                    .arg(stats.fec_events).arg(stats.rfi_drops)
        return result
    }
    function choice(key, label, fallback, values, labels, available) {
        return { key: key, label: label, fallback: fallback, values: values, labels: labels, available: available }
    }

    readonly property var qualityLabels: [qsTr("Off"), qsTr("Normal"), qsTr("Quality")]
    readonly property var sections: [
        {
            launcher: 0,
            title: qsTr("Video"),
            help: qsTr("Resolution, frame rate and base bitrate for this profile. Game overrides take priority."),
            rows: []
        },
        {
            streamingQuality: true,
            title: qsTr("Streaming quality"),
            help: qsTr("XR frame pacing is independent of desktop V-Sync. Lowest latency shows the newest frame immediately. Balanced and Smoothest video enable pacing.")
                  + "\n" + qsTr("Fast uses 75% of the game bitrate and the lowest latency. Balanced keeps the game bitrate. Quality uses 125% and favors smooth video. A connection bitrate overrides the preset on the next stream."),
            rows: [
                choice("launcher/preset", qsTr("Preset"), "balanced", ["fast", "balanced", "quality"],
                       [qsTr("Fast"), qsTr("Balanced"), qsTr("Quality")]),
                toggle("launcher/match_fps", qsTr("Match FPS to headset refresh rate"), false),
                choice("launcher/pacing", qsTr("XR frame pacing"), "preset", pacingValues, pacingLabels),
                toggle("launcher/link_rates", qsTr("Set bitrate by connection"), false),
                number("stream/bitrate_wifi", qsTr("Wi-Fi (Mbps)"), 0, 0, 500000, 5000, linkRatesEnabled, qsTr("Use preset"), 1000),
                number("stream/bitrate_adapter", qsTr("6 GHz adapter (Mbps)"), 0, 0, 500000, 5000, linkRatesEnabled, qsTr("Use preset"), 1000),
                number("stream/bitrate_usb", qsTr("USB cable (Mbps)"), 0, 0, 500000, 5000, linkRatesEnabled, qsTr("Use preset"), 1000),
                number("stream/bitrate_wired", qsTr("Ethernet (Mbps)"), 0, 0, 500000, 5000, linkRatesEnabled, qsTr("Use preset"), 1000)
            ]
        },
        {
            title: qsTr("Screen"),
            help: qsTr("These are the starting values for a new game. Saved game layouts and rooms can override placement."),
            // The player stores the horizontal angle and the return position
            // for Bring here alongside the visible placement controls.
            resetAlso: ["screen/azimuth_deg", "screen/back_distance_cm", "screen/back_height_cm",
                        "screen/back_azimuth_deg", "screen/back_tilt_deg", "screen/back_rotate_deg",
                        "screen/back_curve", "screen/back_width_cm", "screen/back_size_cm"],
            rows: [
                number("screen/width_cm", qsTr("Width (cm)"), 300, 80, 800, 5),
                number("screen/distance_cm", qsTr("Distance (cm)"), 300, 20, 800, 5),
                number("screen/height_cm", qsTr("Height offset (cm)"), 0, -200, 200, 5),
                number("screen/tilt_deg", qsTr("Tilt (°)"), 0, -40, 40, 1),
                number("screen/rotate_deg", qsTr("Rotation (°)"), 0, -90, 90, 1),
                number("screen/curve", qsTr("Curvature (%)"), 0, 0, 100, 5),
                toggle("display/head_locked", qsTr("Lock screen to head"), false),
                toggle("display/head_follow", qsTr("Follow head movements"), false,
                       function() { return !read("display/head_locked", false) }),
                toggle("screen/angular_lock", qsTr("Keep apparent size when moving"), true),
                toggle("screen/per_app", qsTr("Remember layout per game"), true),
                toggle("screen/per_app_look", qsTr("Also remember picture, room and 3D per game"), false,
                       function() { return read("screen/per_app", true) }),
                choice("screen/shape", qsTr("Picture aspect ratio"), "auto", ["auto", "4:3", "16:10", "16:9", "21:9", "32:9"],
                       [qsTr("As sent by PC"), "4:3", "16:10", "16:9", "21:9", "32:9"]),
                choice("screen/split", qsTr("Split 2D screen in void or passthrough"), "off", ["off", "two", "three", "wide-centre"],
                       [qsTr("Off"), qsTr("Two halves"), qsTr("Three thirds"), qsTr("Wide center")]),
                number("screen/edge_fade", qsTr("Edge fade (%)"), 0, 0, 100, 5),
                number("screen/corner_radius", qsTr("Corner radius (%)"), 0, 0, 25, 1)
            ]
        },
        {
            title: qsTr("Environment"),
            help: qsTr("Choose the surroundings for your next session. You can also switch rooms from the bar below the video."),
            rows: [
                choice("vr/environment", qsTr("Environment"), "auto",
                       ["auto", "passthrough", "void", "home_theater", "grand_cinema", "synthwave"],
                       [qsTr("Automatic"), qsTr("Passthrough"), qsTr("Black void"), qsTr("Home Theater"), qsTr("Grand Cinema"), qsTr("Synthwave")]),
                choice("vr/env_res", qsTr("Room resolution"), "standard", ["low", "standard", "high", "ultra"],
                       [qsTr("Low"), qsTr("Standard"), qsTr("High"), qsTr("Ultra (experimental)")]),
                number("vr/background_dim", qsTr("Background dimming (%)"), 0, 0, 100, 5),
                toggle("vr/passthrough_window", qsTr("Passthrough window in virtual rooms"), false),
                toggle("display/screen_light", qsTr("Light the room from the screen"), true),
                toggle("display/glow", qsTr("Screen glow outside rooms"), false),
                number("display/glow_level", qsTr("Glow intensity (%)"), 50, 0, 100, 5)
            ]
        },
        {
            title: qsTr("Picture"),
            help: qsTr("Supersampling works only on a flat 2D screen when at least 1.3 video pixels fit into each display pixel across the screen. Reduce the screen size or move it farther away. The XR panel shows when it is active. Foveated rendering takes effect on the next stream."),
            rows: [
                choice("display/sharpening", qsTr("Sharpening"), "normal", ["off", "normal", "quality"], qualityLabels),
                choice("display/supersampling", qsTr("Supersampling"), "normal", ["off", "normal", "quality"], qualityLabels),
                toggle("display/picture_filter", qsTr("Sharpen small text on curved or 3D screens"), true),
                toggle("display/chroma_from_luma", qsTr("Sharpen colored text"), true),
                choice("display/foveated", qsTr("Foveated rendering"), "auto", ["auto", "on", "off"],
                       [qsTr("Automatic"), qsTr("On"), qsTr("Off")]),
                toggle("display/gaze_overlay", qsTr("Show gaze and encoder diagnostics"), false),
                number("vr/picture_brightness", qsTr("Brightness"), 0, -50, 50, 1),
                number("vr/picture_contrast", qsTr("Contrast (%)"), 100, 50, 150, 5),
                number("vr/picture_gamma", qsTr("Gamma (%)"), 100, 50, 200, 5),
                number("vr/picture_saturation", qsTr("Saturation (%)"), 100, 0, 200, 5),
                toggle("display/stats", qsTr("Show overlay"), false),
                choice("display/stats_style", qsTr("Overlay content"), "full", ["full", "hud", "lite", "graphs", "device"],
                       [qsTr("Full"), qsTr("Compact"), qsTr("Minimal"), qsTr("Performance graphs"), qsTr("Frame battery and temperatures")], statsEnabled),
                choice("display/stats_position", qsTr("Overlay position"), "front", ["front", "left", "right", "both"],
                       [qsTr("Screen"), qsTr("Left wrist"), qsTr("Right wrist"), qsTr("Both wrists")], statsEnabled),
                choice("display/stats_wrist_side", qsTr("Wrist display"), "back", ["back", "inside"],
                       [qsTr("Watch side"), qsTr("Palm side")],
                       function() { return statsEnabled() && read("display/stats_position", "front") !== "front" }),
                // The player records summaries even when the overlay is hidden.
                toggle("display/session_history", qsTr("Save graph history for streams lasting at least 10 seconds"), true)
            ]
        },
        {
            title: qsTr("3D video"),
            help: SteamFrameSettings.depthAvailable
                  ? qsTr("The headset converts 2D video to 3D locally. ZipDepth Light uses less GPU time. EdgePad preserves finer outlines. Side-by-side and top-bottom require a stereo picture from the PC.")
                  : qsTr("This build can display side-by-side or top-bottom video from the PC. Local depth conversion is unavailable."),
            rows: [
                choice("3d/stereo_source", qsTr("Video source"), "depth", ["depth", "sbs", "top-bottom"],
                       [SteamFrameSettings.depthAvailable ? qsTr("Local depth model") : qsTr("Flat video"),
                        qsTr("Side-by-side"), qsTr("Top-bottom")]),
                toggle("3d/stereo", qsTr("Enable 3D"), false, function() { return stereoPair() || localDepthEnabled() }),
                toggle("3d/sbs_full", qsTr("Full resolution per eye"), false, stereoPair),
                toggle("3d/swap_eyes", qsTr("Right eye first in stereo pair"), false, stereoPair),
                choice("vr/depth_source", qsTr("Depth model"), "zipdepth-light", ["zipdepth-light", "zipdepth", "edgepad", "off"],
                       [qsTr("ZipDepth Light"), qsTr("ZipDepth Full"), "EdgePad", qsTr("Off")],
                       function() { return SteamFrameSettings.depthAvailable && !stereoPair() }),
                number("debug/depth_rate", qsTr("Depth maps per second"), 20, 5, 45, 1, localDepthEnabled),
                number("3d/separation", qsTr("Depth (0.1% of width)"), -1, -1, 15, 1, localDepthEnabled, qsTr("Default")),
                number("3d/eye_balance", qsTr("Eye balance (%)"), 0, -100, 100, 5, localDepthEnabled),
                number("3d/edge_sharpness", qsTr("Depth edge sharpness (%)"), 0, 0, 100, 5, localDepthEnabled),
                number("3d/depth_scale", qsTr("Depth detail (%)"), 100, 0, 200, 5, localDepthEnabled),
                number("3d/depth_global", qsTr("Overall depth (%)"), 100, 0, 200, 5, localDepthEnabled),
                toggle("3d/steady_depth", qsTr("Stabilize depth"), false, localDepthEnabled),
                toggle("3d/ipd_aware", qsTr("Adjust depth to your eye distance"), false, localDepthEnabled),
                number("3d/convergence", qsTr("Convergence (%)"), -1, -1, 100, 1, null, qsTr("Default")),
                toggle("debug/eye_swap", qsTr("Swap left and right eyes (diagnostic)"), false)
            ]
        },
        {
            launcher: 1,
            title: qsTr("Audio"),
            help: qsTr("Choose the PC audio channels and how sound is played in the headset."),
            rows: [
                toggle("stream/virtual_surround", qsTr("Virtual surround"), false)
            ]
        },
        {
            title: qsTr("Frame controllers"),
            help: qsTr("Use the shortcut to return to the XR pointer. Motion aim starts the stream with mouse and keyboard controls instead of a gamepad."),
            calibration: true,
            rows: [
                choice("vr/controllers_start", qsTr("Start stream in"), "pointer", ["pointer", "gamepad"],
                       [qsTr("Pointer mode"), qsTr("Gamepad mode")], function() { return !motionAimEnabled() }),
                choice("vr/gamepad_toggle", qsTr("Gamepad shortcut"), "menu_grip", ["menu_grip", "sticks", "triggers_grips"],
                       [qsTr("Left View + left grip"), qsTr("Both stick clicks"), qsTr("Both triggers + grips")]),
                toggle("vr/motion_aim", qsTr("Start with motion aim"), false),
                choice("vr/motion_aim_hand", qsTr("Aiming hand"), "right", ["right", "left"],
                       [qsTr("Right"), qsTr("Left")], motionAimEnabled),
                number("vr/motion_aim_speed", qsTr("Aim sensitivity (%)"), 100, 10, 400, 10, motionAimEnabled),
                number("vr/motion_aim_vertical", qsTr("Vertical aim sensitivity (%)"), 100, 10, 200, 5, motionAimEnabled),
                number("vr/motion_aim_accel", qsTr("Aim acceleration (%)"), 0, 0, 200, 5, motionAimEnabled),
                number("vr/motion_aim_deadzone", qsTr("Aim dead zone (°/s)"), 1, 0, 10, 1, motionAimEnabled),
                choice("vr/pad_card", qsTr("Physical gamepad button display"), "auto", ["auto", "on", "off"],
                       [qsTr("Automatic"), qsTr("While in use"), qsTr("Off")]),
                choice("vr/pad_arbitration", qsTr("When using a physical gamepad"), "pointer", ["pointer", "also_gamepad", "sleep"],
                       [qsTr("Return to pointer"), qsTr("Keep both gamepads"), qsTr("Pause pointer")]),
                choice("vr/pad_trackpad", qsTr("Gamepad trackpad"), "gamepad", ["gamepad", "mouse"],
                       [qsTr("Gamepad"), qsTr("Mouse")]),
                choice("vr/pad_grip", qsTr("Grip buttons"), "bumpers", ["bumpers", "none", "stick_clicks"],
                       [qsTr("Bumpers"), qsTr("Disabled"), qsTr("Stick clicks")]),
                toggle("vr/flip_face_buttons", qsTr("Swap A/B and X/Y"), false),
                toggle("vr/back_as_guide", qsTr("Use View as Guide"), false),
                choice("vr/gyro_mouse", qsTr("Gyro mouse in gamepad mode"), "off", ["off", "on", "trigger"],
                       [qsTr("Off"), qsTr("On"), qsTr("Hold left trigger")]),
                number("vr/gyro_mouse_speed", qsTr("Gyro mouse speed (%)"), 100, 10, 400, 10,
                       function() { return read("vr/gyro_mouse", "off") !== "off" }),
                choice("vr/pad_gyro", qsTr("Gamepad gyroscope"), "off", ["off", "controller", "head"],
                       [qsTr("Off"), qsTr("Controller"), qsTr("Head")], function() { return read("vr/gyro_mouse", "off") === "off" }),
                choice("vr/pad_gyro_ratchet", qsTr("Use gyroscope"), "always", ["always", "stick_touch"],
                       [qsTr("Always"), qsTr("Touch right stick")],
                       function() { return read("vr/gyro_mouse", "off") !== "off" || read("vr/pad_gyro", "off") !== "off" }),
                number("vr/rumble_intensity", qsTr("Rumble strength (%)"), 100, 0, 100, 5),
                choice("vr/rumble_mix", qsTr("Rumble distribution"), "both", ["both", "split"],
                       [qsTr("Both hands"), qsTr("Low left, high right")]),
                number("vr/pad_deadzone_left", qsTr("Left stick dead zone (%)"), -1, -1, 30, 1, showCalibration, qsTr("Default")),
                number("vr/pad_deadzone_right", qsTr("Right stick dead zone (%)"), -1, -1, 30, 1, showCalibration, qsTr("Default")),
                choice("vr/pad_curve_left", qsTr("Left stick response"), "linear", ["linear", "precise", "fast"],
                       [qsTr("Linear"), qsTr("Precise"), qsTr("Fast")], showCalibration),
                choice("vr/pad_curve_right", qsTr("Right stick response"), "linear", ["linear", "precise", "fast"],
                       [qsTr("Linear"), qsTr("Precise"), qsTr("Fast")], showCalibration),
                number("vr/pad_trigger_left", qsTr("Left trigger threshold (min. 13%)"), 0, 0, 90, 5, showCalibration, qsTr("Default")),
                number("vr/pad_trigger_right", qsTr("Right trigger threshold (min. 13%)"), 0, 0, 90, 5, showCalibration, qsTr("Default")),
                number("vr/pad_rumble_left", qsTr("Left hand rumble (%)"), 100, 0, 100, 5, showCalibration),
                number("vr/pad_rumble_right", qsTr("Right hand rumble (%)"), 100, 0, 100, 5, showCalibration)
            ]
        },
        {
            title: qsTr("Tracking and keyboard"),
            help: qsTr("Hand and eye tracking depend on the headset runtime and permissions. Steam and Full Keyboard require SteamVR and a controller. Moonlight takes over if either is unavailable."),
            rows: [
                toggle("vr/hand_tracking", qsTr("Hand tracking and pinch clicks"), false),
                toggle("vr/gaze", qsTr("Point with eyes when controllers rest"), false),
                choice("vr/pointer_source", qsTr("Pointer"), "controller", ["controller", "head", "gaze"],
                       [qsTr("Controller"), qsTr("Head"), qsTr("Eyes (experimental)")]),
                choice("vr/head_dwell_ms", qsTr("Dwell click delay"), 0, [0, 600, 900, 1200, 1500],
                       [qsTr("Off"), qsTr("600 ms"), qsTr("900 ms"), qsTr("1200 ms"), qsTr("1500 ms")],
                       function() { return read("vr/pointer_source", "controller") !== "controller" }),
                choice("vr/assist_dwell_style", qsTr("Dwell action"), "simple", ["simple", "radial"],
                       [qsTr("Click"), qsTr("Radial menu")],
                       function() { return read("vr/head_dwell_ms", 0) > 0 && read("vr/pointer_source", "controller") !== "controller" }),
                toggle("vr/opentrack", qsTr("Send head pose to opentrack on the host"), false),
                number("vr/opentrack_port", qsTr("opentrack UDP port"), 4242, 1, 65535, 1,
                       function() { return read("vr/opentrack", false) }),
                choice("vr/mouse_mode", qsTr("Mouse movement"), "absolute", ["absolute", "relative"],
                       [qsTr("Absolute"), qsTr("Relative")]),
                choice("vr/keyboard", qsTr("On-screen keyboard"), "moonlight", ["moonlight", "steam", "full_keyboard"],
                       ["Moonlight", "Steam", qsTr("Full Keyboard app")]),
                choice("vr/keyboard_layout", qsTr("Keyboard size"), "compact", ["compact", "full"],
                       [qsTr("Compact"), qsTr("Full")], nativeKeyboard),
                choice("vr/keyboard_keymap", qsTr("Keyboard layout"), "qwerty", ["qwerty", "azerty", "qwertz", "russian", "ukrainian", "korean", "japanese"],
                       ["QWERTY", "AZERTY", "QWERTZ", qsTr("Russian"), qsTr("Ukrainian"), qsTr("Korean"), qsTr("Japanese")], nativeKeyboard),
                toggle("vr/type_text", qsTr("Send text instead of key codes (Windows apps)"), false, nativeKeyboard),
                number("vr/keyboard_hold_ms", qsTr("Hold to lock modifiers (ms)"), 500, 200, 1500, 50,
                       function() { return nativeKeyboard() && read("vr/keyboard_layout", "compact") === "full" })
            ]
        },
        {
            launcher: 3,
            title: qsTr("Session"),
            help: qsTr("Removing the headset mutes audio and releases held buttons. The stream stays connected by default and resumes when you put the headset back on. Set a timeout to save battery."),
            rows: [
                number("stream/doff_disconnect", qsTr("Headset removed (seconds)"), 0, 0, 3600, 15, null, qsTr("Never")),
                number("stream/idle_disconnect", qsTr("No input (minutes)"), 0, 0, 1440, 1, null, qsTr("Never")),
                toggle("stream/reconnect_longer", qsTr("Retry a lost connection for about a minute"), false),
                toggle("stream/reconnect_wake", qsTr("Send Wake-on-LAN if the PC does not respond"), false,
                       function() { return read("stream/reconnect_longer", false) }),
                toggle("stream/lower_bitrate_offer", qsTr("Offer a lower bitrate if reconnect fails"), true)
            ]
        },
        {
            title: qsTr("Connection and diagnostics"),
            help: qsTr("Automatic picks one connection at a time. Failover can reconnect on another link if video loss persists. Only the last stream summary is saved here, without addresses or gaze coordinates."),
            diagnostics: true,
            rows: [
                choice("stream/network_path", qsTr("Connection"), "auto", ["auto", "home", "adapter", "usb"],
                       [qsTr("Automatic"), qsTr("Home network"), qsTr("6 GHz adapter"), qsTr("USB cable")]),
                choice("stream/failover", qsTr("Automatic failover (experimental)"), "off", ["off", "on"],
                       [qsTr("Off"), qsTr("On")], function() { return read("stream/network_path", "auto") === "auto" }),
                toggle("launcher/pause_wifi_scans", qsTr("Pause background Wi-Fi scans during streaming"), false)
            ]
        },
        {
            title: qsTr("Vibepollo · experimental"),
            help: qsTr("Sharing requires a compatible PC, encryption, focus and a worn headset. Changes apply next stream. The diagnostic overlay in Picture does not enable sharing. Encoder feedback requires gaze sharing and a compatible Vibepollo version."),
            rows: [
                toggle("launcher/gaze_roi", qsTr("Share gaze region for video encoding"), false),
                toggle("launcher/mic_opus", qsTr("Send microphone to PC"), false)
            ]
        },
        {
            launcher: 4,
            title: qsTr("Interface"),
            help: qsTr("These options affect Moonlight menus. Adjust in-game controls under Frame controllers."),
            rows: []
        },
        {
            launcher: 6,
            title: qsTr("Advanced"),
            help: qsTr("Decoder selection, PC discovery and connection checks."),
            rows: []
        }
    ].concat(consoleLayout ? [{ launcher: 7, title: qsTr("About"), help: "", rows: [] }] : [])

    function localDepthEnabled() {
        return SteamFrameSettings.depthAvailable && !stereoPair() && read("vr/depth_source", "zipdepth-light") !== "off"
    }

    readonly property var currentSection: sections[Math.max(0, sectionPicker.currentIndex)]

    function reveal(row) {
        if (!row || !row.visible || !viewport || !fields) return
        var y = row.mapToItem(fields, 0, 0).y
        var next = viewport.contentY
        if (y < next || row.height > viewport.height) next = y
        else if (y + row.height > next + viewport.height) next = y + row.height - viewport.height
        viewport.contentY = Math.max(0, Math.min(next, viewport.contentHeight - viewport.height))
    }
    function changeSection(offset) {
        selectSection((sectionIndex + sections.length + offset) % sections.length)
    }

    component Selector: ComboBox {
        id: selector
        property bool sectionSelector: false
        popup.scale: pane.popupScale
        popup.transformOrigin: Item.TopLeft
        // The popup lives on the unscaled window overlay. Keep long category
        // lists scrollable when the launcher is enlarged.
        popup.height: Math.min(popup.contentItem.implicitHeight + popup.topPadding + popup.bottomPadding,
                               Math.max(0, selector.Window.height - Math.max(0, popup.topMargin) -
                                        Math.max(0, popup.bottomMargin)) / pane.popupScale)
        popup.background: Rectangle { color: "#242f3c"; radius: 5; border.color: "#586879" }
        popup.onAboutToShow: SdlGamepadKeyNavigation.setUiNavMode(false)
        popup.onAboutToHide: Qt.callLater(pane.updateNavigation)
        Keys.onPressed: function(event) {
            if (popup.visible) return
            if (sectionSelector) pane.handleSectionKey(event)
            else if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                if (event.key === Qt.Key_Left) decrementCurrentIndex()
                else incrementCurrentIndex()
                event.accepted = true
            }
        }
    }

    component ShortcutHint: Row {
        id: hint
        property string key
        property string caption
        spacing: 7
        Accessible.role: Accessible.StaticText
        Accessible.name: key + " " + caption
        Rectangle {
            implicitWidth: Math.max(height, glyph.implicitWidth + 14)
            implicitHeight: Math.max(25, glyph.implicitHeight + 8)
            radius: hint.key.length === 1 ? height / 2 : 5
            color: "#203c55"
            border.color: "#507693"
            Label {
                id: glyph
                anchors.centerIn: parent
                text: hint.key
                font.bold: true
                color: "#d8efff"
            }
        }
        Label {
            anchors.verticalCenter: parent.verticalCenter
            text: hint.caption
            color: "#d5e0ec"
        }
    }

    contentItem: ColumnLayout {
        spacing: 10
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_PageUp || event.key === Qt.Key_PageDown) {
                pane.changeSection(event.key === Qt.Key_PageUp ? -1 : 1)
                event.accepted = true
            } else if ((event.key === Qt.Key_Escape || event.key === Qt.Key_Back) && !pane.selecting) {
                pane.focusSections()
                event.accepted = true
            }
        }
        GridLayout {
            Layout.fillWidth: true
            Layout.fillHeight: true
            columns: pane.wide ? 2 : 1
            columnSpacing: pane.unit
            rowSpacing: 8
            FocusScope {
                id: sectionPicker
                objectName: "xrSectionPicker"
                Layout.fillWidth: !pane.wide
                Layout.fillHeight: pane.wide
                Layout.preferredWidth: pane.wide ? Math.min(16 * pane.unit, pane.availableWidth * 0.29) : 0
                Layout.preferredHeight: pane.wide ? 0 : compactPicker.implicitHeight
                readonly property int count: pane.sections.length
                property int currentIndex: 0
                onCurrentIndexChanged: {
                    savedNotice.stop()
                    if (viewport) viewport.contentY = 0
                }
                Selector {
                    id: compactPicker
                    objectName: "xrCompactPicker"
                    sectionSelector: true
                    visible: !pane.wide
                    focus: visible
                    anchors.fill: parent
                    Accessible.name: qsTr("Settings section")
                    model: pane.sections
                    textRole: "title"
                    currentIndex: sectionPicker.currentIndex
                    onActivated: sectionPicker.currentIndex = currentIndex
                    Rectangle {
                        anchors.fill: parent
                        color: "transparent"
                        visible: compactPicker.activeFocus && !compactPicker.popup.visible
                        radius: 5
                        border.color: "#8fcbff"
                        border.width: 2
                    }
                }
                ListView {
                    id: categories
                    objectName: "xrCategories"
                    visible: pane.wide
                    focus: visible
                    activeFocusOnTab: true
                    anchors.fill: parent
                    clip: true
                    spacing: 3
                    boundsBehavior: Flickable.StopAtBounds
                    keyNavigationEnabled: false
                    Accessible.name: qsTr("Settings section")
                    model: pane.sections
                    currentIndex: sectionPicker.currentIndex
                    Keys.onPressed: function(event) { pane.handleSectionKey(event) }
                    ScrollBar.vertical: ScrollBar {
                        id: categoryScroll
                        policy: categories.contentHeight > categories.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                    }
                    delegate: ItemDelegate {
                        id: category
                        width: categories.width - categoryScroll.implicitWidth - 4
                        height: Math.max(pane.unit * 2.22, contentItem.implicitHeight + 14)
                        focusPolicy: Qt.NoFocus
                        Keys.onPressed: function(event) { pane.handleSectionKey(event) }
                        highlighted: ListView.isCurrentItem
                        text: modelData.title
                        leftPadding: pane.unit * 0.65
                        rightPadding: pane.unit * 0.35
                        background: Rectangle {
                            radius: 5
                            color: category.highlighted ? "#203c55"
                                                        : category.hovered ? "#242f3c" : "#18202b"
                            border.color: categories.activeFocus && category.highlighted ? "#8fcbff" : "transparent"
                            border.width: 2
                            Rectangle {
                                visible: category.highlighted
                                color: "#85caff"
                                anchors.verticalCenter: parent.verticalCenter
                                width: 4
                                height: parent.height * 0.6
                                radius: 2
                            }
                        }
                        contentItem: Label {
                            text: category.text
                            color: category.highlighted ? "#ffffff" : "#c2cfde"
                            wrapMode: Text.Wrap
                            verticalAlignment: Text.AlignVCenter
                            font.weight: category.highlighted ? Font.DemiBold : Font.Normal
                        }
                        onClicked: pane.selectSection(index)
                    }
                }
            }
            Flickable {
                id: viewport
                objectName: "xrSettingsViewport"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                contentWidth: width
                contentHeight: fields.height
                boundsBehavior: Flickable.StopAtBounds
                ScrollBar.vertical: ScrollBar {
                    id: scrollBar
                    policy: viewport.contentHeight > viewport.height + 1 ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                }
                Column {
                    id: fields
                    width: Math.max(0, viewport.width - scrollBar.implicitWidth - 5)
                    spacing: 3
                    Label {
                        visible: pane.wide
                        width: fields.width
                        text: pane.currentSection.title
                        wrapMode: Text.Wrap
                        font.pixelSize: Math.round(pane.unit * 1.2)
                        color: "#eef6ff"
                        font.weight: Font.DemiBold
                        bottomPadding: 6
                    }
                    Label {
                        objectName: "xrSectionHelp"
                        visible: text.length > 0
                        color: pane.errorMessage ? "#ffaeaf" : "#cedcea"
                        width: fields.width
                        text: pane.errorMessage || pane.currentSection.help + (pane.currentSection.diagnostics ? "\n" +
                              (SteamFrameSettings.wifiScanServiceAvailable
                               ? qsTr("Wi-Fi scan service available. Pausing scans may delay roaming between access points.")
                               : qsTr("Wi-Fi scan service unavailable. Install it once with sudo to use this option.")) : "")
                        wrapMode: Text.Wrap
                        font.pixelSize: Math.max(14, Math.round(pane.unit * 0.76))
                        opacity: pane.errorMessage ? 1 : 0.8
                        bottomPadding: pane.unit * 0.55
                    }
                    Column {
                        id: launcherFields
                        objectName: "launcherFields"
                        width: fields.width
                        spacing: 12
                        visible: pane.launcherCategory >= 0
                        onWidthChanged: if (pane.inForm(Window.activeFocusItem)) Qt.callLater(pane.reveal, Window.activeFocusItem)
                    }
                    Label {
                        visible: pane.currentSection.streamingQuality === true
                        text: qsTr("Effective frame pacing · %1").arg(pane.effectivePacingLabel)
                        color: "#94cdff"
                        width: fields.width
                        wrapMode: Text.Wrap
                        bottomPadding: 8
                    }
                    CheckBox {
                        id: calibration
                        objectName: "xrShowCalibration"
                        width: fields.width
                        visible: pane.currentSection.calibration === true
                        onVisibleChanged: if (!visible) checked = false
                        onActiveFocusChanged: if (activeFocus) pane.reveal(this)
                        text: qsTr("Show stick, trigger and rumble calibration")
                        contentItem: Label {
                            text: calibration.text
                            color: calibration.activeFocus ? "#94cdff" : "#e5edf6"
                            font.bold: calibration.activeFocus
                            leftPadding: calibration.indicator.width + calibration.spacing
                            wrapMode: Text.Wrap
                            verticalAlignment: Text.AlignVCenter
                        }
                    }
                    Repeater {
                        id: playerRows
                        model: pane.currentSection.rows
                        delegate: RowLayout {
                            id: row
                            readonly property alias editor: field.item
                            width: fields.width
                            spacing: 10
                            Item {
                                Layout.preferredWidth: 3
                                Layout.preferredHeight: pane.unit * 2.25
                                Rectangle {
                                    width: row.width
                                    height: field.activeFocus ? row.height : 1
                                    anchors.verticalCenter: field.activeFocus ? parent.verticalCenter : undefined
                                    radius: field.activeFocus ? 5 : 0
                                    color: field.activeFocus ? "#203c55" : Qt.alpha(pane.palette.text, 0.11)
                                }
                                Rectangle {
                                    width: 3
                                    height: parent.height * 0.65
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: "#85caff"
                                    visible: field.activeFocus
                                }
                            }
                            readonly property var spec: modelData
                            readonly property var saved: pane.read(spec.key, spec.fallback)
                            enabled: !spec.available || spec.available()
                            // Keep the entire section in the reset model. While
                            // calibrating, show just those controls at the top.
                            visible: pane.currentSection.calibration && calibration.checked
                                     ? spec.available === pane.showCalibration
                                     : enabled || spec.key === "3d/stereo"
                            Label {
                                Layout.fillWidth: true
                                text: row.spec.label
                                color: "#e5edf6"
                                wrapMode: Text.Wrap
                                font.bold: field.activeFocus
                            }
                            Loader {
                                id: field
                                onActiveFocusChanged: if (activeFocus) pane.reveal(row)
                                Layout.preferredWidth: row.width * 0.47
                                sourceComponent: row.spec.values ? dropdown : typeof row.spec.fallback === "boolean" ? flag : numeric
                                Component {
                                    id: flag
                                    Switch {
                                        objectName: row.spec.key
                                        Accessible.name: row.spec.label
                                        checked: row.saved
                                        onToggled: pane.write(row.spec, checked)
                                    }
                                }
                                Component {
                                    id: dropdown
                                    Selector {
                                        objectName: row.spec.key
                                        Accessible.name: row.spec.label
                                        model: row.spec.labels
                                        currentIndex: row.spec.values.indexOf(row.saved)
                                        onActivated: pane.write(row.spec, row.spec.values[currentIndex])
                                    }
                                }
                                Component {
                                    id: numeric
                                    SpinBox {
                                        objectName: row.spec.key
                                        Accessible.name: row.spec.label
                                        from: row.spec.minimum
                                        to: row.spec.maximum
                                        stepSize: row.spec.step
                                        editable: to === 65535
                                        value: row.saved
                                        textFromValue: function(value, locale) {
                                            if (row.spec.minimumLabel && value === from) return row.spec.minimumLabel
                                            if (row.spec.divisor) return (value / row.spec.divisor).toLocaleString(locale, "f", value % row.spec.divisor ? 3 : 0)
                                            return value.toLocaleString(locale, "f", 0)
                                        }
                                        onValueModified: pane.write(row.spec, value)
                                        Keys.onLeftPressed: pane.write(row.spec, Math.max(from, value - stepSize))
                                        Keys.onRightPressed: pane.write(row.spec, Math.min(to, value + stepSize))
                                    }
                                }
                            }
                        }
                    }
                    Label {
                        id: summary
                        width: fields.width
                        activeFocusOnTab: visible
                        onActiveFocusChanged: if (activeFocus) pane.reveal(summary)
                        objectName: "xrLastStreamSummary"
                        visible: !!pane.currentSection.diagnostics
                        padding: pane.unit * 0.55
                        background: Rectangle {
                            radius: 5
                            color: Qt.alpha(pane.palette.highlight, 0.09)
                            border.color: summary.activeFocus ? pane.palette.highlight : "transparent"
                        }
                        text: visible ? pane.lastStreamSummary() : ""
                        textFormat: Text.PlainText
                        wrapMode: Text.Wrap
                    }
                }
            }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: Qt.alpha(pane.palette.text, 0.16) }
        Label {
            objectName: "xrNextStreamNotice"
            visible: savedNotice.running
            Layout.fillWidth: true
            color: "#94cdff"
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            text: savedNotice.running ? qsTr("Saved for the next stream.") : ""
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
            Accessible.ignored: !savedNotice.running
        }
        GridLayout {
            Layout.fillWidth: true
            columns: hints.implicitWidth + actions.implicitWidth + columnSpacing <= width ? 2 : 1
            columnSpacing: 12
            rowSpacing: 2
            Item {
                Layout.fillWidth: true
                implicitHeight: hints.implicitHeight
                Row {
                    id: hints
                    objectName: "frameNavigationHints"
                    anchors.verticalCenter: parent.verticalCenter
                    transformOrigin: Item.Left
                    scale: Math.min(1, parent.width / Math.max(1, implicitWidth))
                    spacing: pane.unit * 1.15
                    readonly property var target: pane.Window.activeFocusItem
                    readonly property bool adjusts: target instanceof SpinBox || target instanceof Slider
                    ShortcutHint { key: pane.sectionKeys; caption: qsTr("Category") }
                    ShortcutHint {
                        key: pane.keyboard && !pane.selecting ? "Tab" : "↑↓"
                        caption: pane.selecting ? qsTr("Browse") : qsTr("Move")
                    }
                    ShortcutHint {
                        objectName: "framePrimaryHint"
                        key: hints.adjusts && !pane.selecting ? "←→" : pane.confirmKey
                        caption: pane.selecting ? qsTr("Enter category") : hints.adjusts ? qsTr("Adjust")
                                 : hints.target instanceof ComboBox ? qsTr("Open") : qsTr("Select")
                    }
                    ShortcutHint {
                        objectName: "frameBackHint"
                        key: pane.backKey
                        caption: pane.selecting ? qsTr("Back") : qsTr("Categories")
                    }
                    ShortcutHint {
                        visible: pane.helpAvailable && pane.inForm(hints.target)
                        key: pane.keyboard ? "Menu" : ControllerLabels.label("options", SdlGamepadKeyNavigation.controllerFamily, pane.swapFaceButtons)
                        caption: qsTr("Help")
                    }
                }
            }
            RowLayout {
                id: actions
                Layout.alignment: Qt.AlignRight
                Button {
                    objectName: "xrResetSection"
                    visible: pane.currentSection.rows.length > 0
                    text: pane.launcherCategory >= 0 ? qsTr("Reset XR options") : qsTr("Reset section")
                    onClicked: pane.resetSection()
                }
                Button {
                    id: doneButton
                    text: qsTr("Done")
                    highlighted: true
                    objectName: "frameSettingsDone"
                    onClicked: pane.done()
                }
            }
        }
    }
}
