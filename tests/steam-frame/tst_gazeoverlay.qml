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
