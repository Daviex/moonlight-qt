// qmltestrunner -input tests/steam-frame/tst_gazeoverlay.qml -import tests/qml/console-mocks -import tests/qml/mocks
import QtQuick
import QtQuick.Controls
import QtTest
import SteamFrameSettings 1.0
import "../../app/gui" as Views

Item {
    width: 960
    height: 540
    Button { id: opener }
    Views.SteamFrameSettingsDialog { id: dialog }
    TestCase {
        name: "GazeOverlay"
        when: windowShown

        function test_independentConsent() {
            dialog.openFor(opener)
            tryCompare(dialog, "opened", true)
            var picker = findChild(dialog.contentItem, "xrSectionPicker")
            picker.currentIndex = 2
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
            dialog.close()
        }
    }
}
