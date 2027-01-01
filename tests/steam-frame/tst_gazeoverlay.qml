// qmltestrunner -input tests/steam-frame/tst_gazeoverlay.qml -import tests/qml/console-mocks -import tests/qml/mocks
import QtQuick
import QtQuick.Controls
import QtTest
import SteamFrameSettings 1.0
import "../../app/gui" as Views

Item {
    width: 1280
    height: 800
    Views.SteamFrameSettingsPane { id: dialog; height: parent.height; width: 1240 }
    TestCase {
        name: "GazeOverlay"
        when: windowShown

        function test_responsiveNavigation() {
            dialog.activate()
            var picker = findChild(dialog.contentItem, "xrSectionPicker")
            var categories = findChild(dialog.contentItem, "xrCategories")
            var compact = findChild(dialog.contentItem, "xrCompactPicker")
            picker.currentIndex = 2
            verify(categories.visible && !compact.visible)
            dialog.width = 640
            tryCompare(compact, "visible", true)
            verify(!categories.visible)
            picker.forceActiveFocus()
            keyClick(Qt.Key_PageDown)
            tryCompare(picker, "currentIndex", 3)
            compare(categories.currentIndex, 3)
            compare(compact.currentIndex, 3)
            keyClick(Qt.Key_Tab)
            tryCompare(findChild(dialog.contentItem, "vr/environment"), "activeFocus", true)
            keyClick(Qt.Key_PageUp)
            tryCompare(picker, "currentIndex", 2)
            dialog.width = 1240
            tryCompare(categories, "visible", true)
            picker.forceActiveFocus()
            keyClick(Qt.Key_Down)
            tryCompare(picker, "currentIndex", 3)
            keyClick(Qt.Key_Tab)
            tryCompare(findChild(dialog.contentItem, "vr/environment"), "activeFocus", true)
        }

        function test_connectionBitrates() {
            dialog.activate()
            dialog.selectSection(dialog.sections.findIndex(section => section.streamingQuality))
            var toggle = findChild(dialog.contentItem, "launcher/link_rates")
            var wifi = findChild(dialog.contentItem, "stream/bitrate_wifi")
            verify(!wifi.visible)
            toggle.forceActiveFocus()
            keyClick(Qt.Key_Space)
            tryCompare(wifi, "visible", true)
            dialog.resetSection()
            tryCompare(wifi, "visible", false)
        }

        function test_controllerModesAndCalibration() {
            dialog.activate()
            dialog.selectSection(7)
            dialog.enterSection()
            var tune = findChild(dialog.contentItem, "xrShowCalibration")
            var left = findChild(dialog.contentItem, "vr/pad_deadzone_left")
            var startup = findChild(dialog.contentItem, "vr/controllers_start")
            var aim = findChild(dialog.contentItem, "vr/motion_aim")
            var hand = findChild(dialog.contentItem, "vr/motion_aim_hand")
            verify(tune.activeFocus && startup.visible && !left.visible)
            keyClick(Qt.Key_Space)
            tryCompare(left, "visible", true)
            verify(!startup.visible)
            keyClick(Qt.Key_Tab)
            tryCompare(left, "activeFocus", true)
            keyClick(Qt.Key_Right)
            tryCompare(left, "value", 0)
            tune.forceActiveFocus()
            keyClick(Qt.Key_Space)
            startup.forceActiveFocus()
            keyClick(Qt.Key_Right)
            tryCompare(startup, "currentIndex", 1)
            verify(findChild(dialog.contentItem, "xrNextStreamNotice").visible)
            aim.forceActiveFocus()
            keyClick(Qt.Key_Space)
            tryCompare(hand, "visible", true)
            verify(!startup.visible)
            dialog.resetSection()
            tryCompare(startup, "visible", true)
            compare(startup.currentIndex, 0)
            compare(left.value, -1)
        }

        function test_depthAndOverlay() {
            SteamFrameSettings.depthAvailable = true
            dialog.activate()
            dialog.selectSection(5)
            var model = findChild(dialog.contentItem, "vr/depth_source")
            var swap = findChild(dialog.contentItem, "3d/swap_eyes")
            compare(model.currentIndex, 0)
            verify(!swap.visible)
            SteamFrameSettings.setValue("vr/depth_source", "edgepad")
            compare(model.currentIndex, 2)
            SteamFrameSettings.setValue("3d/stereo_source", "sbs")
            verify(!model.visible && swap.visible)
            dialog.resetSection()
            SteamFrameSettings.depthAvailable = false
            dialog.selectSection(4)
            var style = findChild(dialog.contentItem, "display/stats_style")
            var wrist = findChild(dialog.contentItem, "display/stats_wrist_side")
            verify(!style.visible && !wrist.visible)
            SteamFrameSettings.setValue("display/stats", true)
            SteamFrameSettings.setValue("display/stats_style", "graphs")
            verify(style.visible && !wrist.visible)
            compare(style.currentIndex, 3)
            SteamFrameSettings.setValue("display/stats_position", "left")
            verify(wrist.visible)
            dialog.resetSection()
            verify(!wrist.visible)
        }

        function test_keyboardAndReconnect() {
            dialog.activate()
            dialog.selectSection(8)
            var layout = findChild(dialog.contentItem, "vr/keyboard_keymap")
            SteamFrameSettings.setValue("vr/keyboard", "steam")
            verify(!layout.visible)
            dialog.resetSection()
            verify(layout.visible)
            dialog.selectSection(9)
            var wake = findChild(dialog.contentItem, "stream/reconnect_wake")
            verify(!wake.visible)
            SteamFrameSettings.setValue("stream/reconnect_longer", true)
            verify(wake.visible)
            dialog.resetSection()
            verify(!wake.visible)
        }

        function test_graphHistoryIndependentOfOverlay() {
            dialog.activate()
            dialog.selectSection(4)
            var history = findChild(dialog.contentItem, "display/session_history")
            var overlay = findChild(dialog.contentItem, "display/stats")
            verify(!overlay.checked && history.visible && history.checked)
            history.forceActiveFocus()
            keyClick(Qt.Key_Space)
            tryCompare(history, "checked", false)
            compare(SteamFrameSettings.getValue("display/session_history", true), false)
            verify(findChild(dialog.contentItem, "xrNextStreamNotice").visible)
            dialog.resetSection()
            tryCompare(history, "checked", true)
            compare(SteamFrameSettings.getValue("display/session_history", null), null)
            verify(!overlay.checked)
        }

        function test_pauseWifiScans() {
            dialog.activate()
            var picker = findChild(dialog.contentItem, "xrSectionPicker")
            picker.currentIndex = dialog.sections.findIndex(section => section.diagnostics)
            var toggle = findChild(dialog.contentItem, "launcher/pause_wifi_scans")
            verify(toggle !== null)
            compare(toggle.checked, false)
            var help = findChild(dialog.contentItem, "xrSectionHelp")
            verify(help.text.includes("sudo"))
            SteamFrameSettings.wifiScanServiceAvailable = true
            verify(help.text.includes("roaming"))
            toggle.forceActiveFocus()
            keyClick(Qt.Key_Space)
            tryCompare(toggle, "checked", true)
            compare(SteamFrameSettings.getValue("launcher/pause_wifi_scans", false), true)
            verify(findChild(dialog.contentItem, "xrNextStreamNotice").text.length > 0)
            dialog.resetSection()
            tryCompare(toggle, "checked", false)
            SteamFrameSettings.wifiScanServiceAvailable = false
        }

        function test_independentConsent() {
            dialog.activate()
            var picker = findChild(dialog.contentItem, "xrSectionPicker")
            picker.currentIndex = 4
            var toggle = findChild(dialog.contentItem, "display/gaze_overlay")
            verify(toggle !== null)
            compare(toggle.checked, false)
            toggle.forceActiveFocus()
            keyClick(Qt.Key_Space)
            tryCompare(toggle, "checked", true)
            compare(SteamFrameSettings.getValue("display/gaze_overlay", false), true)
            compare(SteamFrameSettings.getValue("launcher/gaze_roi", false), false)
            compare(SteamFrameSettings.getValue("launcher/mic_opus", false), false)
            SteamFrameSettings.setValue("launcher/gaze_roi", true)
            dialog.resetSection()
            tryCompare(toggle, "checked", false)
            compare(SteamFrameSettings.getValue("launcher/gaze_roi", false), true)
        }
    }
}
