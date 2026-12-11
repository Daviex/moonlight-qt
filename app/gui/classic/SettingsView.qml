import QtQuick 2.9
import QtQuick.Controls 2.2
import QtQuick.Layouts 1.3
import QtQuick.Window 2.2

import StreamingPreferences 1.0
import AutoUpdateChecker 1.0
import ComputerManager 1.0
import ComputerModel 1.0
import SdlGamepadKeyNavigation 1.0
import SystemProperties 1.0
import PyroWaveCalibrator 1.0
import NetworkBuffers 1.0

Flickable {
    id: settingsPage
    ComputerModel {
        id: calibrationHosts
        Component.onCompleted: if (!settingsPage.gameMode && !settingsPage.frameLauncher) initialize(ComputerManager)
    }
    CalibrationHostSelection {
        id: calibrationSelection
        hosts: calibrationHosts.calibrationHosts
        testedUuid: calibrationDialog.testedHostUuid
        onTestedHostUnavailable: {
            calibrationDialog.hasStarted = false
            if (PyroWaveCalibrator.running) {
                calibrationDialog.stopRequested = true
                PyroWaveCalibrator.cancel()
            }
        }
    }
    objectName: qsTr("Settings")
    property var preferences: StreamingPreferences
    property bool gameMode: false
    // On Frame the launcher hands the stream to moonlight-xr. Leave preferences
    // for the desktop player intact, including per-game overrides.
    readonly property bool frameLauncher: SystemProperties.steamFrameSession === true
    property var frameControlOptions: []
    property bool manageLifecycle: true
    readonly property var framePane: xrSettings.item
    function showGroup(category) { return !framePane || framePane.launcherCategory === category }
    Loader {
        id: xrSettings
        parent: settingsPage
        anchors.fill: parent
        active: settingsPage.frameLauncher && !settingsPage.gameMode
        focus: active
        source: "SteamFrameSettingsPane.qml"
        onLoaded: {
            item.swapFaceButtons = Qt.binding(function() { return settingsPage.preferences.swapFaceButtons })
            item.activate()
        }
        Connections {
            target: xrSettings.item
            function onDone() { window.goBack() }
        }
    }
    readonly property bool singleColumn: !!framePane || width < 1100
    interactive: !framePane

    signal languageChanged()

    boundsBehavior: Flickable.OvershootBounds

    contentWidth: width
    contentHeight: framePane ? height : singleColumn ? settingsColumn1.height + settingsColumn2.height : Math.max(settingsColumn1.height, settingsColumn2.height)

    ScrollBar.vertical: ScrollBar {
        visible: !settingsPage.framePane
        anchors {
            left: parent.right
            leftMargin: -10
        }
    }

    function isChildOfFlickable(item) {
        while (item) {
            if (item.parent === contentItem) {
                return true
            }

            item = item.parent
        }
        return false
    }

    NumberAnimation on contentY {
        id: autoScrollAnimation
        duration: 100
    }

    Window.onActiveFocusItemChanged: ensureFocusedControlVisible()

    // A live scale change can resize this viewport and switch the columns
    // without changing keyboard focus. Recheck after the layout has settled.
    onWidthChanged: Qt.callLater(ensureFocusedControlVisible)
    onHeightChanged: Qt.callLater(ensureFocusedControlVisible)
    onContentHeightChanged: Qt.callLater(ensureFocusedControlVisible)

    function ensureFocusedControlVisible() {
        if (framePane) return
        var item = Window.activeFocusItem
        if (item) {
            // Ignore non-child elements like the toolbar buttons
            if (!isChildOfFlickable(item)) {
                return
            }

            // Map the focus item's position into our content item's coordinate space
            var pos = item.mapToItem(contentItem, 0, 0)

            // Ensure some extra space is visible around the element we're scrolling to
            var scrollMargin = height > 100 ? 50 : 0

            if (pos.y - scrollMargin < contentY) {
                autoScrollAnimation.from = contentY
                autoScrollAnimation.to = Math.max(pos.y - scrollMargin, 0)
                autoScrollAnimation.restart()
            }
            else if (pos.y + item.height + scrollMargin > contentY + height) {
                autoScrollAnimation.from = contentY
                autoScrollAnimation.to = Math.min(pos.y + item.height + scrollMargin - height, contentHeight - height)
                autoScrollAnimation.restart()
            }
        }
    }

    function activate() {
        if (framePane) { framePane.focusSections(); return }
        // This enables Tab and BackTab based navigation rather than arrow keys.
        // It is required to shift focus between controls on the settings page.
        SdlGamepadKeyNavigation.setUiNavMode(true)

        // Highlight the first item if a gamepad is connected
        if (SdlGamepadKeyNavigation.getConnectedGamepads() > 0) {
            resolutionComboBox.forceActiveFocus(Qt.TabFocusReason)
        }
    }

    function deactivate() {
        SdlGamepadKeyNavigation.setUiNavMode(false)

        // Save the prefs so the Session can observe the changes
        if (!gameMode) preferences.save()
    }

    StackView.onActivated: if (manageLifecycle) activate()
    StackView.onDeactivating: if (manageLifecycle) deactivate()

    Component.onDestruction: {
        // Also save preferences on destruction, since we won't get a
        // deactivating callback if the user just closes Moonlight
        if (!gameMode) preferences.save()
    }

    Column {
        padding: settingsPage.framePane ? 0 : 10
        id: settingsColumn1
        parent: settingsPage.framePane ? settingsPage.framePane.launcherSlot : settingsPage.contentItem
        width: settingsPage.framePane ? parent.width : settingsPage.singleColumn ? settingsPage.width : settingsPage.width / 2
        spacing: 15

        GroupBox {
            id: basicSettingsGroupBox
            visible: settingsPage.showGroup(0)
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: settingsPage.framePane ? "" : "<font color=\"skyblue\">" + (settingsPage.frameLauncher ? qsTr("Video") : qsTr("Basic Settings")) + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                Label {
                    width: parent.width
                    id: resFPStitle
                    text: qsTr("Resolution and FPS")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                Label {
                    width: parent.width
                    id: resFPSdesc
                    text: qsTr("Setting values too high for your PC or network connection may cause lag, stuttering, or errors.")
                    font.pointSize: 9
                    wrapMode: Text.Wrap
                }

                Row {
                    spacing: 5
                    width: parent.width

                    AutoResizingComboBox {
                        property int lastIndexValue

                        function addDetectedResolution(friendlyNamePrefix, rect) {
                            var indexToAdd = 0
                            for (var j = 0; j < resolutionComboBox.count; j++) {
                                var existing_width = parseInt(resolutionListModel.get(j).video_width);
                                var existing_height = parseInt(resolutionListModel.get(j).video_height);

                                if (rect.width === existing_width && rect.height === existing_height) {
                                    // Duplicate entry, skip
                                    indexToAdd = -1
                                    break
                                }
                                else if (rect.width * rect.height > existing_width * existing_height) {
                                    // Candidate entrypoint after this entry
                                    indexToAdd = j + 1
                                }
                            }

                            // Insert this display's resolution if it's not a duplicate
                            if (indexToAdd >= 0) {
                                resolutionListModel.insert(indexToAdd,
                                                           {
                                                               "text": friendlyNamePrefix+" ("+rect.width+"x"+rect.height+")",
                                                               "video_width": ""+rect.width,
                                                               "video_height": ""+rect.height,
                                                               "is_custom": false
                                                           })
                            }
                        }

                        // ignore setting the index at first, and actually set it when the component is loaded
                        Component.onCompleted: {
                            // Refresh display data before using it to build the list
                            SystemProperties.refreshDisplays()

                            // Add native and safe area resolutions for all attached displays
                            var done = false
                            for (var displayIndex = 0; !done; displayIndex++) {
                                var screenRect = SystemProperties.getNativeResolution(displayIndex);
                                var safeAreaRect = SystemProperties.getSafeAreaResolution(displayIndex);

                                if (screenRect.width === 0) {
                                    // Exceeded max count of displays
                                    done = true
                                    break
                                }

                                addDetectedResolution(qsTr("Native"), screenRect)
                                addDetectedResolution(qsTr("Native (Excluding Notch)"), safeAreaRect)
                            }

                            // Prune resolutions that are over the decoder's maximum
                            var max_pixels = SystemProperties.maximumResolution.width * SystemProperties.maximumResolution.height;
                            if (max_pixels > 0) {
                                for (var j = 0; j < resolutionComboBox.count; j++) {
                                    var existing_width = parseInt(resolutionListModel.get(j).video_width);
                                    var existing_height = parseInt(resolutionListModel.get(j).video_height);

                                    if (existing_width * existing_height > max_pixels) {
                                        resolutionListModel.remove(j)
                                        j--
                                    }
                                }
                            }

                            // load the saved width/height, and iterate through the ComboBox until a match is found
                            // and set it to that index.
                            var saved_width = preferences.width
                            var saved_height = preferences.height
                            var index_set = false
                            for (var i = 0; i < resolutionListModel.count; i++) {
                                var el_width = parseInt(resolutionListModel.get(i).video_width);
                                var el_height = parseInt(resolutionListModel.get(i).video_height);

                                if (saved_width === el_width && saved_height === el_height) {
                                    currentIndex = i
                                    index_set = true
                                    break
                                }
                            }

                            if (!index_set) {
                                // We did not find a match. This must be a custom resolution.
                                resolutionListModel.append({
                                                               "text": qsTr("Custom")+" ("+preferences.width+"x"+preferences.height+")",
                                                               "video_width": ""+preferences.width,
                                                               "video_height": ""+preferences.height,
                                                               "is_custom": true
                                                           })
                                currentIndex = resolutionListModel.count - 1
                            }
                            else {
                                resolutionListModel.append({
                                                               "text": qsTr("Custom"),
                                                               "video_width": "",
                                                               "video_height": "",
                                                               "is_custom": true
                                                           })
                            }

                            // Since we don't call activate() here, we need to trigger
                            // width calculation manually
                            recalculateWidth()

                            lastIndexValue = currentIndex
                        }

                        id: resolutionComboBox
                        maximumWidth: parent.width / 2
                        textRole: "text"
                        model: ListModel {
                            id: resolutionListModel
                            // Other elements may be added at runtime
                            // based on attached display resolution
                            ListElement {
                                text: qsTr("720p")
                                video_width: "1280"
                                video_height: "720"
                                is_custom: false
                            }
                            ListElement {
                                text: qsTr("1080p")
                                video_width: "1920"
                                video_height: "1080"
                                is_custom: false
                            }
                            ListElement {
                                text: qsTr("1440p")
                                video_width: "2560"
                                video_height: "1440"
                                is_custom: false
                            }
                            ListElement {
                                text: qsTr("4K")
                                video_width: "3840"
                                video_height: "2160"
                                is_custom: false
                            }
                        }

                        function updateBitrateForSelection() {
                            var selectedWidth = parseInt(resolutionListModel.get(currentIndex).video_width)
                            var selectedHeight = parseInt(resolutionListModel.get(currentIndex).video_height)

                            // Only modify the bitrate if the values actually changed
                            if (preferences.width !== selectedWidth || preferences.height !== selectedHeight) {
                                preferences.width = selectedWidth
                                preferences.height = selectedHeight

                                if (preferences.autoAdjustBitrate) {
                                    preferences.bitrateKbps = slider.defaultBitrate();
                                    slider.value = preferences.bitrateKbps
                                }
                            }

                            lastIndexValue = currentIndex
                        }

                        // ::onActivated must be used, as it only listens for when the index is changed by a human
                        onActivated : {
                            if (resolutionListModel.get(currentIndex).is_custom) {
                                customResolutionDialog.open()
                            }
                            else {
                                updateBitrateForSelection()
                            }
                        }

                        NavigableDialog {
                            id: customResolutionDialog
                            standardButtons: Dialog.Ok | Dialog.Cancel
                            onOpened: {
                                // Force keyboard focus on the textbox so keyboard navigation works
                                widthField.forceActiveFocus()

                                // standardButton() was added in Qt 5.10, so we must check for it first
                                if (customResolutionDialog.standardButton) {
                                    customResolutionDialog.standardButton(Dialog.Ok).enabled = customResolutionDialog.isInputValid()
                                }
                            }

                            onClosed: {
                                widthField.clear()
                                heightField.clear()
                            }

                            onRejected: {
                                resolutionComboBox.currentIndex = resolutionComboBox.lastIndexValue
                            }

                            function isInputValid() {
                                // If we have text in either textbox that isn't valid,
                                // reject the input.
                                if ((!widthField.acceptableInput && widthField.text) ||
                                        (!heightField.acceptableInput && heightField.text)) {
                                    return false
                                }

                                // The textboxes need to have text or placeholder text
                                if ((!widthField.text && !widthField.placeholderText) ||
                                        (!heightField.text && !heightField.placeholderText)) {
                                    return false
                                }

                                return true
                            }

                            onAccepted: {
                                // Reject if there's invalid input
                                if (!isInputValid()) {
                                    reject()
                                    return
                                }

                                var width = widthField.text ? widthField.text : widthField.placeholderText
                                var height = heightField.text ? heightField.text : heightField.placeholderText

                                // Find and update the custom entry
                                for (var i = 0; i < resolutionListModel.count; i++) {
                                    if (resolutionListModel.get(i).is_custom) {
                                        resolutionListModel.setProperty(i, "video_width", width)
                                        resolutionListModel.setProperty(i, "video_height", height)
                                        resolutionListModel.setProperty(i, "text", "Custom ("+width+"x"+height+")")

                                        // Now update the bitrate using the custom resolution
                                        resolutionComboBox.currentIndex = i
                                        resolutionComboBox.updateBitrateForSelection()

                                        // Update the combobox width too
                                        resolutionComboBox.recalculateWidth()
                                        break
                                    }
                                }
                            }

                            ColumnLayout {
                                Label {
                                    text: qsTr("Custom resolutions are not officially supported by GeForce Experience, so it will not set your host display resolution. You will need to set it manually while in game.") + "\n\n" +
                                          qsTr("Resolutions that are not supported by your client or host PC may cause streaming errors.") + "\n"
                                    wrapMode: Label.WordWrap
                                    Layout.maximumWidth: 300
                                }

                                Label {
                                    text: qsTr("Enter a custom resolution:")
                                    font.bold: true
                                }

                                RowLayout {
                                    TextField {
                                        id: widthField
                                        maximumLength: 5
                                        inputMethodHints: Qt.ImhDigitsOnly
                                        placeholderText: resolutionListModel.get(resolutionComboBox.currentIndex).video_width
                                        validator: IntValidator{bottom:256; top:8192}
                                        focus: true

                                        onTextChanged: {
                                            // standardButton() was added in Qt 5.10, so we must check for it first
                                            if (customResolutionDialog.standardButton) {
                                                customResolutionDialog.standardButton(Dialog.Ok).enabled = customResolutionDialog.isInputValid()
                                            }
                                        }

                                        Keys.onReturnPressed: {
                                            customResolutionDialog.accept()
                                        }

                                        Keys.onEnterPressed: {
                                            customResolutionDialog.accept()
                                        }
                                    }

                                    Label {
                                        text: "x"
                                        font.bold: true
                                    }

                                    TextField {
                                        id: heightField
                                        maximumLength: 5
                                        inputMethodHints: Qt.ImhDigitsOnly
                                        placeholderText: resolutionListModel.get(resolutionComboBox.currentIndex).video_height
                                        validator: IntValidator{bottom:256; top:8192}

                                        onTextChanged: {
                                            // standardButton() was added in Qt 5.10, so we must check for it first
                                            if (customResolutionDialog.standardButton) {
                                                customResolutionDialog.standardButton(Dialog.Ok).enabled = customResolutionDialog.isInputValid()
                                            }
                                        }

                                        Keys.onReturnPressed: {
                                            customResolutionDialog.accept()
                                        }

                                        Keys.onEnterPressed: {
                                            customResolutionDialog.accept()
                                        }
                                    }
                                }
                            }
                        }
                    }

                    AutoResizingComboBox {
                        property int lastIndexValue
                        property bool belowRefresh: false

                        function updateBitrateForSelection() {
                            var selectedFps = parseInt(model.get(fpsComboBox.currentIndex).video_fps)
                            var fpsChanged = preferences.fps !== selectedFps
                            preferences.fps = selectedFps
                            preferences.customFps = model.get(fpsComboBox.currentIndex).is_custom
                            var maximum = Math.max.apply(null, getRefreshRates())
                            preferences.fpsPreset = !preferences.customFps &&
                                !settingsPage.frameLauncher && preferences.isMaximumFpsPreset(selectedFps, maximum) ?
                                    StreamingPreferences.MaximumFpsPreset : StreamingPreferences.ExplicitFpsPreset

                            if (fpsChanged && preferences.autoAdjustBitrate) {
                                preferences.bitrateKbps = slider.defaultBitrate();
                                slider.value = preferences.bitrateKbps
                            }

                            lastIndexValue = currentIndex
                        }

                        NavigableDialog {
                            function isInputValid() {
                                // If we have text that isn't valid, reject the input.
                                if (!fpsField.acceptableInput && fpsField.text) {
                                    return false
                                }

                                // The textbox needs to have text or placeholder text
                                if (!fpsField.text && !fpsField.placeholderText) {
                                    return false
                                }

                                return true
                            }

                            id: customFpsDialog
                            standardButtons: Dialog.Ok | Dialog.Cancel
                            onOpened: {
                                // Force keyboard focus on the textbox so keyboard navigation works
                                fpsField.forceActiveFocus()

                                // standardButton() was added in Qt 5.10, so we must check for it first
                                if (customFpsDialog.standardButton) {
                                    customFpsDialog.standardButton(Dialog.Ok).enabled = customFpsDialog.isInputValid()
                                }
                            }

                            onClosed: {
                                fpsField.clear()
                            }

                            onRejected: {
                                fpsComboBox.currentIndex = fpsComboBox.lastIndexValue
                            }

                            onAccepted: {
                                // Reject if there's invalid input
                                if (!isInputValid()) {
                                    reject()
                                    return
                                }

                                var fps = fpsField.text ? fpsField.text : fpsField.placeholderText

                                // Find and update the custom entry
                                for (var i = 0; i < fpsListModel.count; i++) {
                                    if (fpsListModel.get(i).is_custom) {
                                        fpsListModel.setProperty(i, "video_fps", fps)
                                        fpsListModel.setProperty(i, "text", qsTr("Custom (%1 FPS)").arg(fps))

                                        // Now update the bitrate using the custom resolution
                                        fpsComboBox.currentIndex = i
                                        fpsComboBox.updateBitrateForSelection()

                                        // Update the combobox width too
                                        fpsComboBox.recalculateWidth()
                                        break
                                    }
                                }
                            }

                            ColumnLayout {
                                Label {
                                    text: qsTr("Enter a custom frame rate:")
                                    font.bold: true
                                }

                                RowLayout {
                                    TextField {
                                        id: fpsField
                                        maximumLength: 4
                                        inputMethodHints: Qt.ImhDigitsOnly
                                        placeholderText: {
                                            var entry = fpsComboBox.currentIndex >= 0 && fpsComboBox.currentIndex < fpsListModel.count
                                                ? fpsListModel.get(fpsComboBox.currentIndex) : null
                                            return entry ? entry.video_fps : preferences.fps
                                        }
                                        validator: IntValidator{bottom:10; top:9999}
                                        focus: true

                                        onTextChanged: {
                                            // standardButton() was added in Qt 5.10, so we must check for it first
                                            if (customFpsDialog.standardButton) {
                                                customFpsDialog.standardButton(Dialog.Ok).enabled = customFpsDialog.isInputValid()
                                            }
                                        }

                                        Keys.onReturnPressed: {
                                            customFpsDialog.accept()
                                        }

                                        Keys.onEnterPressed: {
                                            customFpsDialog.accept()
                                        }
                                    }
                                }
                            }
                        }

                        function getRefreshRates() {
                            var refreshRates = []
                            for (var displayIndex = 0; ; displayIndex++) {
                                var refreshRate = SystemProperties.getRefreshRate(displayIndex)
                                if (refreshRate === 0) {
                                    break
                                }

                                refreshRates.push(refreshRate)
                            }

                            return refreshRates
                        }

                        function choiceText(choice) {
                            switch (choice.kind) {
                            case "custom":
                                return qsTr("Custom (%1 FPS)").arg(choice.video_fps)
                            default:
                                return qsTr("%1 FPS").arg(choice.video_fps)
                            }
                        }

                        function swapVrrRate(enabled) {
                            if (preferences.customFps || preferences.fpsPreset === StreamingPreferences.ExplicitFpsPreset) return
                            var fastestRefresh = Math.max.apply(null, getRefreshRates())
                            if (!isFinite(fastestRefresh)) return

                            var targetFps = preferences.fpsAfterVrrToggle(fastestRefresh, enabled)
                            if (targetFps === preferences.fps) {
                                if (preferences.fpsPreset === StreamingPreferences.LegacyFpsPreset)
                                    preferences.fpsPreset = StreamingPreferences.ExplicitFpsPreset
                                return
                            }

                            preferences.fpsPreset = StreamingPreferences.MaximumFpsPreset
                            preferences.fps = targetFps
                            if (preferences.autoAdjustBitrate) {
                                preferences.bitrateKbps = slider.defaultBitrate()
                                slider.value = preferences.bitrateKbps
                            }
                            reinitialize()
                        }

                        function reinitialize() {
                            belowRefresh = !settingsPage.frameLauncher && preferences.enableVrr
                            var choices = preferences.getFpsChoices(getRefreshRates(), belowRefresh)
                            model.clear()
                            var hasCustomChoice = false

                            for (var i = 0; i < choices.length; i++) {
                                var choice = choices[i]
                                hasCustomChoice = hasCustomChoice || choice.is_custom
                                model.append({
                                                 "text": choiceText(choice),
                                                 "video_fps": choice.video_fps,
                                                 "is_custom": choice.is_custom
                                             })
                            }

                            var saved_fps = preferences.fps
                            var found = false
                            for (var i = 0; i < model.count; i++) {
                                var el_fps = parseInt(model.get(i).video_fps);

                                // Look for a matching frame rate
                                if (saved_fps === el_fps && (!preferences.customFps || model.get(i).is_custom)) {
                                    currentIndex = i
                                    found = true
                                    break
                                }
                            }

                            // Saved custom and native maximum choices remain visible.
                            if (!found) {
                                currentIndex = model.count > 0 ? 0 : -1
                            }

                            if (!hasCustomChoice) {
                                model.append({
                                                 "text": qsTr("Custom"),
                                                 "video_fps": "",
                                                 "is_custom": true
                                             })
                            }

                            recalculateWidth()

                            lastIndexValue = currentIndex
                        }

                        // ignore setting the index at first, and actually set it when the component is loaded
                        Component.onCompleted: {
                            reinitialize()
                            languageChanged.connect(reinitialize)
                            preferences.enableVrrChanged.connect(reinitialize)
                        }

                        model: ListModel {
                            id: fpsListModel
                        }

                        id: fpsComboBox

                        objectName: "fpsComboBox"
                        maximumWidth: parent.width / 2
                        textRole: "text"
                        // ::onActivated must be used, as it only listens for when the index is changed by a human
                        onActivated : {
                            if (model.get(currentIndex).is_custom) {
                                customFpsDialog.open()
                            }
                            else {
                                updateBitrateForSelection()
                            }
                        }
                    }
                }

                Label {
                    width: parent.width
                    id: resVCCTitle
                    text: qsTr("Video codec")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                AutoResizingComboBox {
                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        if (SystemProperties.steamFrameSession === true &&
                                preferences.videoCodecConfig !== StreamingPreferences.VCC_FORCE_AV1) {
                            for (var i = 0; i < codecListModel.count; ++i) {
                                if (codecListModel.get(i).val === StreamingPreferences.VCC_FORCE_AV1) {
                                    codecListModel.remove(i)
                                    break
                                }
                            }
                        }
                        if (SystemProperties.hasPyroWave) {
                            codecListModel.append({
                                "text": SystemProperties.steamFrameSession ? qsTr("PyroWave (XR, experimental)") : qsTr("PyroWave (wired LAN, experimental)"),
                                "val": StreamingPreferences.VCC_FORCE_PYROWAVE
                            })
                        }

                        var saved_vcc = preferences.videoCodecConfig

                        // Default to Automatic (relevant if HDR is enabled,
                        // where we will match none of the codecs in the list)
                        currentIndex = 0

                        for(var i = 0; i < codecListModel.count; i++) {
                            var el_vcc = codecListModel.get(i).val;
                            if (saved_vcc === el_vcc) {
                                currentIndex = i
                                break
                            }
                        }

                        recalculateWidth()
                    }

                    id: codecComboBox
                    textRole: "text"
                    model: ListModel {
                        id: codecListModel
                        ListElement {
                            text: qsTr("Automatic (Recommended)")
                            val: StreamingPreferences.VCC_AUTO
                        }
                        ListElement {
                            text: qsTr("H.264")
                            val: StreamingPreferences.VCC_FORCE_H264
                        }
                        ListElement {
                            text: qsTr("HEVC (H.265)")
                            val: StreamingPreferences.VCC_FORCE_HEVC
                        }
                        ListElement {
                            text: qsTr("AV1")
                            val: StreamingPreferences.VCC_FORCE_AV1
                        }
                    }
                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated : {
                        if (enabled) {
                            var wasPyroWave = slider.pyroWave
                            preferences.videoCodecConfig = codecListModel.get(currentIndex).val

                            // PyroWave's useful bitrates are an order of magnitude above
                            // the other codecs', so switching in or out resets a default.
                            if (slider.pyroWave !== wasPyroWave && preferences.autoAdjustBitrate) {
                                preferences.bitrateKbps = slider.defaultBitrate()
                                slider.value = preferences.bitrateKbps
                            }
                            else if (preferences.bitrateKbps > slider.to) {
                                preferences.bitrateKbps = slider.to
                                slider.value = preferences.bitrateKbps
                            }
                        }
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 8000
                    ToolTip.visible: hovered && slider.pyroWave
                    ToolTip.text: SystemProperties.steamFrameSession
                        ? qsTr("Experimental Vulkan decoder for SDR 4:2:0. Requires a compatible host and a fast network. Maximum 500 Mbps. Use Automatic if negotiation fails.")
                        : qsTr("PyroWave is a GPU wavelet codec. It needs a wired connection with hundreds of Mbps to spare and a host with PyroWave support; other hosts fall back to H.264. On Linux, GPU readback and upload may limit frame rate.")
                }

                CheckBox {
                    id: enableYUV444
                    visible: !settingsPage.frameLauncher || preferences.enableYUV444
                    width: parent.width
                    text: settingsPage.frameLauncher ? qsTr("Turn off YUV 4:4:4 here to stream with the XR player.") : qsTr("Enable YUV 4:4:4")
                    font.pointSize: 12

                    enabled: SystemProperties.steamFrameSession !== true || preferences.enableYUV444
                    checked: preferences.enableYUV444
                    onToggled: {
                        // This is called on init, so only reset to default bitrate when checked state changes.
                        if (preferences.enableYUV444 != checked) {
                            preferences.enableYUV444 = checked
                            if (preferences.autoAdjustBitrate) {
                                preferences.bitrateKbps = slider.defaultBitrate();
                                slider.value = preferences.bitrateKbps
                            }
                        }
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: enabled ?
                                      qsTr("Good for streaming desktop and text-heavy games, but not recommended for fast-paced games.")
                                    :
                                      qsTr("YUV 4:4:4 is not supported on this PC.")
                }

                Label {
                    width: parent.width
                    id: bitrateTitle
                    text: qsTr("Video bitrate:")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                Label {
                    width: parent.width
                    id: bitrateDesc
                    text: qsTr("Lower the bitrate on slower connections. Raise the bitrate to increase image quality.")
                    font.pointSize: 9
                    wrapMode: Text.Wrap
                }

                Row {
                    width: parent.width
                    spacing: 5

                    Slider {
                        id: slider
                        objectName: "videoBitrateSlider"

                        readonly property bool pyroWave: preferences.videoCodecConfig === StreamingPreferences.VCC_FORCE_PYROWAVE

                        // PyroWave needs several hundred Mbps, up to multi-gigabit LANs
                        function defaultBitrate() {
                            var recommended = preferences.getEffectiveDefaultBitrate()
                            return SystemProperties.steamFrameSession ? Math.min(recommended, 500000) : recommended
                        }

                        value: preferences.bitrateKbps

                        stepSize: pyroWave ? 5000 : 500
                        from : pyroWave ? 5000 : 500
                        to: pyroWave && !SystemProperties.steamFrameSession ? 3000000 : 500000

                        snapMode: "SnapOnRelease"
                        width: Math.min(bitrateDesc.implicitWidth, parent.width - (resetBitrateButton.visible ? resetBitrateButton.width + parent.spacing : 0))

                        onValueChanged: {
                            bitrateTitle.text = qsTr("Video bitrate: %1 Mbps").arg(value / 1000.0)
                        }

                        onMoved: {
                            preferences.bitrateKbps = value
                            preferences.autoAdjustBitrate = false
                        }

                        Component.onCompleted: {
                            // Refresh the text after translations change
                            languageChanged.connect(valueChanged)
                        }
                    }

                    Button {
                        id: resetBitrateButton
                        text: qsTr("Use Default (%1 Mbps)").arg(slider.defaultBitrate() / 1000.0)
                        visible: !preferences.autoAdjustBitrate || preferences.bitrateKbps !== slider.defaultBitrate()
                        onClicked: {
                            var defaultBitrate = slider.defaultBitrate()
                            preferences.bitrateKbps = defaultBitrate
                            preferences.autoAdjustBitrate = true
                            slider.value = defaultBitrate
                        }
                    }
                }

                PyroWavePacketSpeedSettings {
                    width: parent.width
                    visible: !gameMode && !SystemProperties.steamFrameSession && SystemProperties.hasPyroWave && slider.pyroWave
                    paceMbps: preferences.pyroWavePaceMbps
                    onPaceEdited: function(value) { preferences.pyroWavePaceMbps = value }
                }

                Column {
                    width: parent.width
                    spacing: 5
                    visible: !gameMode && slider.pyroWave && Qt.platform.os === "windows"

                    Component.onCompleted: if (!gameMode && Qt.platform.os === "windows") NetworkBuffers.refresh()

                    Label {
                        width: parent.width
                        wrapMode: Text.Wrap
                        visible: NetworkBuffers.needsFix
                        color: "#ffb74d"
                        text: NetworkBuffers.problemText
                    }

                    Row {
                        spacing: 8
                        visible: NetworkBuffers.needsFix

                        Button {
                            text: qsTr("Fix it")
                            enabled: !NetworkBuffers.busy
                            onClicked: NetworkBuffers.apply()

                            ToolTip.delay: 1000
                            ToolTip.timeout: 10000
                            ToolTip.visible: hovered
                            ToolTip.text: NetworkBuffers.fixDescription
                        }

                        Button {
                            text: qsTr("Copy command")
                            onClicked: NetworkBuffers.copyCommand()
                        }
                    }

                    Label {
                        width: parent.width
                        wrapMode: Text.Wrap
                        visible: NetworkBuffers.message !== ""
                        text: NetworkBuffers.message
                    }
                }

                CalibrationButton {
                    objectName: "pyrowaveCalibrationOpen"
                    text: qsTr("Calibrate PyroWave…")
                    visible: !gameMode && !SystemProperties.steamFrameSession && SystemProperties.hasPyroWave && slider.pyroWave
                    enabled: !PyroWaveCalibrator.running
                    onClicked: calibrationDialog.open()
                }

                NavigableDialog {
                    id: calibrationDialog
                    objectName: "pyrowaveCalibrationDialog"
                    property int step: 0
                    property int targetIndex: 1
                    property bool decoderWasRunning: false
                    property int testFps: 60
                    property int testedTarget: -1
                    property string testedHostUuid: ""
                    property bool hasStarted: false
                    property bool stopRequested: false
                    readonly property int selectedTarget: targets[targetIndex].value
                    readonly property string selectedHostUuid: calibrationSelection.selectedUuid
                    readonly property bool resultsMatch: hasStarted && testedTarget === selectedTarget && testedHostUuid === selectedHostUuid
                    readonly property var targets: [
                        { text: qsTr("Minimum"), summary: qsTr("Half recommendation"), value: PyroWaveCalibrator.Minimum,
                          description: qsTr("Half the developer's recommended image bitrate. Uses less bandwidth.") },
                        { text: qsTr("Recommended"), summary: qsTr("Developer choice"), value: PyroWaveCalibrator.Recommended,
                          description: qsTr("The developer's recommended image bitrate for each format.") },
                        { text: qsTr("Moderate"), summary: qsTr("60% of link speed"), value: PyroWaveCalibrator.Moderate,
                          description: qsTr("Aim for 60% of the link speed including overhead, never below Recommended. Calibration lowers it to what the connection sustains.") },
                        { text: qsTr("Maximum"), summary: qsTr("Full measured budget"), value: PyroWaveCalibrator.Maximum,
                          description: qsTr("Find the highest tested bitrate the connection and this device can sustain, with network headroom.") }
                    ]
                    readonly property bool canContinue: resultsMatch && PyroWaveCalibrator.bandwidthReady
                    title: step === 0 ? qsTr("1 of 2 · Connection & quality") : qsTr("2 of 2 · Decoder stress test")
                    width: Math.min(settingsPage.width - 24, step === 0 ? 850 : 1100)
                    height: Math.min(settingsPage.height - 24, step === 0 ? 480 : 760)
                    standardButtons: Dialog.NoButton
                    focus: true
                    background: Rectangle {
                        color: "#303030"
                        radius: 12
                        border.color: "#606060"
                    }
                    onAboutToShow: {
                        PyroWaveCalibrator.reset()
                        step = 0
                        decoderWasRunning = false
                        testFps = preferences.fps
                        testedTarget = -1
                        hasStarted = false
                        stopRequested = false
                    }
                    onOpened: { SdlGamepadKeyNavigation.setUiNavMode(true); focusTarget() }
                    onAboutToHide: PyroWaveCalibrator.reset()

                    function focusTarget() {
                        var card = calibrationTargets.itemAt(targetIndex)
                        if (card) card.forceActiveFocus(Qt.TabFocusReason)
                    }
                    function changeTarget(index) {
                        if (PyroWaveCalibrator.running) return
                        targetIndex = Math.max(0, Math.min(targets.length - 1, index))
                        focusTarget()
                    }
                    function nextStep() {
                        if (!canContinue) return
                        step = 1
                        stopRequested = false
                        PyroWaveCalibrator.startDecoderTest(testedHostUuid, testedTarget)
                        calibrationRunButton.forceActiveFocus(Qt.TabFocusReason)
                    }
                    Connections {
                        target: PyroWaveCalibrator
                        function onChanged() {
                            if (calibrationDialog.step !== 1 || !calibrationDialog.opened) return
                            if (PyroWaveCalibrator.running) calibrationDialog.decoderWasRunning = true
                            else if (calibrationDialog.decoderWasRunning) {
                                calibrationDialog.decoderWasRunning = false
                                Qt.callLater(function() {
                                    if (calibrationDialog.opened && calibrationDialog.step === 1 && !PyroWaveCalibrator.running)
                                        calibrationDialog.focusOption(0, 0, 1)
                                })
                            }
                        }
                    }

                    function testTarget() {
                        if (PyroWaveCalibrator.running || calibrationSelection.currentIndex < 0) return
                        testedTarget = selectedTarget
                        testedHostUuid = selectedHostUuid
                        hasStarted = true
                        stopRequested = false
                        PyroWaveCalibrator.start(ComputerManager,
                                                 testedHostUuid,
                                                 testFps,
                                                 Math.round(Screen.width * Screen.devicePixelRatio),
                                                 Math.round(Screen.height * Screen.devicePixelRatio),
                                                 testedTarget)
                        calibrationRunButton.forceActiveFocus(Qt.TabFocusReason)
                    }

                    function focusOption(row, mode, direction) {
                        // Up/down follows one chroma column; left/right changes
                        // chroma without changing HDR/SDR. Skip unavailable formats.
                        var chroma = mode < 2 ? 0 : 2
                        var position = row * 2 + mode % 2
                        for (var attempt = 0; attempt < rows.length * 2; ++attempt) {
                            if (position < 0) { calibrationRunButton.forceActiveFocus(Qt.TabFocusReason); return }
                            if (position >= rows.length * 2) { calibrationCloseButton.forceActiveFocus(Qt.TabFocusReason); return }
                            var rowItem = calibrationRows.itemAt(Math.floor(position / 2))
                            var columnItem = rowItem ? rowItem.columns.itemAt(chroma / 2) : null
                            var button = columnItem ? columnItem.formats.itemAt(position % 2) : null
                            if (button && button.enabled) { button.forceActiveFocus(Qt.TabFocusReason); return }
                            if (!direction) return
                            position += direction
                        }
                        calibrationCloseButton.forceActiveFocus(Qt.TabFocusReason)
                    }

                    readonly property var rows: (Qt.platform.os === "linux" ? [
                        { name: "4K", width: 3840, height: 2160 },
                        { name: "1440p", width: 2560, height: 1440 },
                        { name: "1080p", width: 1920, height: 1080 },
                        { name: "800p", width: 1280, height: 800 },
                        { name: "720p", width: 1280, height: 720 }
                    ] : [
                        { name: "4K", width: 3840, height: 2160 },
                        { name: "1440p", width: 2560, height: 1440 },
                        { name: "1080p", width: 1920, height: 1080 },
                        { name: "720p", width: 1280, height: 720 }
                    ])
                    readonly property var samples: resultsMatch ? PyroWaveCalibrator.results : []
                    readonly property var tierColors: ({
                        "any": "#66bb6a",
                        "vrr": "#ffca28",
                        "vrrLarge": "#ff9800",
                        "slow": "#ef5350",
                        "error": "#9e9e9e"
                    })

                    // Results arrive in sweep order: per resolution, 4:4:4 HDR,
                    // 4:4:4 SDR, 4:2:0 HDR, 4:2:0 SDR
                    function sample(row, mode) {
                        var offset = row * 4 + mode
                        return offset < samples.length ? samples[offset] : null
                    }

                    function hdrUnavailable(option) {
                        return option && option.hdr && !SystemProperties.supportsHdr
                    }

                    function canApply(option) {
                        return step === 1 && !PyroWaveCalibrator.running && resultsMatch && option && option.valid && !hdrUnavailable(option)
                    }

                    function headline(option, hdr) {
                        var format = hdr ? qsTr("HDR (10-bit)") : qsTr("SDR (8-bit)")
                        if (option && option.valid) return format + " · " + qsTr("%1 Mbps").arg(option.bitrateKbps / 1000)
                        return format
                    }

                    function tierText(option) {
                        if (!option) return PyroWaveCalibrator.running ? qsTr("Testing…") : qsTr("Not tested")
                        if (option.tier === "error") return option.error
                        if (hdrUnavailable(option)) return qsTr("No HDR display")
                        var text = option.tier === "slow" ? qsTr("Can't keep up") : option.tier === "any" ? qsTr("Any display") :
                                   option.tier === "vrr" ? qsTr("Needs VRR") : qsTr("VRR · Smooth")
                        if (option.quality === "reduced") text += " · " + qsTr("Reduced quality")
                        else if (option.quality === "low") text += " · " + qsTr("Low quality")
                        return text
                    }

                    function tierColor(option) {
                        if (!option || hdrUnavailable(option)) return "#9e9e9e"
                        if (option.tier !== "slow" && option.tier !== "error") {
                            var minimum = Math.max(5000, Math.floor(option.guideKbps / 10000) * 5000)
                            var required = selectedTarget === PyroWaveCalibrator.Minimum ? minimum : option.guideKbps
                            if (option.imageKbps < minimum) return tierColors.slow
                            if (option.imageKbps < required && option.tier === "any") return tierColors.vrr
                        }
                        return tierColors[option.tier]
                    }

                    function frameCost(option) {
                        return qsTr("99% of frames take up to %1 ms to decode and draw, %2% of each frame at %3 FPS.")
                                .arg(option.frameMs.toFixed(1)).arg(option.loadPercent).arg(testFps)
                    }

                    function optionDetail(option) {
                        if (!option || !option.valid) return ""
                        var details = [frameCost(option)]
                        if (!option.keepsUp) {
                            details.push(qsTr("A lower bitrate doesn't make this device fast enough, so the stream will stutter or fall behind. You can still use it."))
                        }
                        if (option.tier === "vrr") {
                            details.push(qsTr("With VRR the occasional slow frame is shown slightly late; on a fixed-refresh display it would stutter."))
                        }
                        else if (option.tier === "vrrLarge") {
                            details.push(qsTr("Slow frames use nearly the whole frame, so only the Smooth VRR latency mode's larger buffer hides them; other modes and fixed-refresh displays would stutter."))
                        }
                        details.push(qsTr("%1 Mbps of image data reaches %2 dB on the codec author's quality scale; he recommends %3 Mbps of image data (35 dB) for this format. The applied rate includes FEC and packet overhead.")
                                     .arg(option.imageKbps / 1000).arg(option.qualityDb.toFixed(1))
                                     .arg(option.guideKbps / 1000))
                        if (option.deviceLimited) details.push(qsTr("The bitrate was lowered so this device keeps up."))
                        if (option.linkLimited) details.push(qsTr("The tested network budget limits the image bitrate for this target."))
                        return details.join(" ")
                    }

                    function applyChoice(option) {
                        if (gameMode || !canApply(option)) return
                        preferences.videoCodecConfig = StreamingPreferences.VCC_FORCE_PYROWAVE
                        for (var codecIndex = 0; codecIndex < codecListModel.count; codecIndex++) {
                            if (codecListModel.get(codecIndex).val === StreamingPreferences.VCC_FORCE_PYROWAVE) {
                                codecComboBox.currentIndex = codecIndex
                                break
                            }
                        }
                        preferences.width = option.width
                        preferences.height = option.height
                        preferences.enableYUV444 = option.chroma444
                        preferences.enableHdr = option.hdr
                        preferences.bitrateKbps = option.bitrateKbps
                        // The tested frame pace; 0 lets the host use its default.
                        preferences.pyroWavePaceMbps = PyroWaveCalibrator.paceMbps
                        preferences.autoAdjustBitrate = false
                        slider.value = preferences.bitrateKbps

                        var found = false
                        for (var i = 0; i < resolutionListModel.count; i++) {
                            var entry = resolutionListModel.get(i)
                            if (parseInt(entry.video_width) === option.width &&
                                    parseInt(entry.video_height) === option.height) {
                                resolutionComboBox.currentIndex = i
                                resolutionComboBox.lastIndexValue = i
                                found = true
                                break
                            }
                        }
                        if (!found) {
                            resolutionListModel.append({
                                                           "text": option.height + "p",
                                                           "video_width": "" + option.width,
                                                           "video_height": "" + option.height,
                                                           "is_custom": false
                                                       })
                            resolutionComboBox.currentIndex = resolutionListModel.count - 1
                            resolutionComboBox.lastIndexValue = resolutionComboBox.currentIndex
                        }
                        preferences.save()
                        close()
                    }

                    footer: Pane {
                        padding: 12
                        contentItem: RowLayout {
                            spacing: 8
                            CalibrationButton {
                                id: calibrationRunButton
                                objectName: "pyrowaveCalibrationRun"
                                text: PyroWaveCalibrator.running ? (calibrationDialog.stopRequested ? qsTr("Stopping…") : qsTr("Stop test")) :
                                      calibrationDialog.step === 0 ? qsTr("Test bandwidth") : qsTr("Test decoder again")
                                enabled: PyroWaveCalibrator.running ? !calibrationDialog.stopRequested :
                                         calibrationDialog.step === 0 ? calibrationSelection.currentIndex >= 0 : calibrationDialog.canContinue
                                implicitHeight: 44
                                highlighted: calibrationDialog.step === 0 && !calibrationDialog.canContinue
                                onClicked: {
                                    if (PyroWaveCalibrator.running) {
                                        calibrationDialog.stopRequested = true
                                        PyroWaveCalibrator.cancel()
                                    }
                                    else if (calibrationDialog.step === 0) calibrationDialog.testTarget()
                                    else {
                                        calibrationDialog.stopRequested = false
                                        PyroWaveCalibrator.startDecoderTest(calibrationDialog.testedHostUuid, calibrationDialog.testedTarget)
                                    }
                                }
                                Keys.onPressed: function(event) {
                                    if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Up ||
                                            (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
                                        if (calibrationDialog.step === 0 && !PyroWaveCalibrator.running) calibrationDialog.focusTarget()
                                        else calibrationCloseButton.forceActiveFocus(Qt.TabFocusReason)
                                    }
                                    else if (event.key === Qt.Key_Right && calibrationDialog.step === 1) {
                                        calibrationDetails.forceActiveFocus(Qt.TabFocusReason)
                                    }
                                    else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
                                        if (calibrationDialog.step === 1) calibrationDialog.focusOption(0, 0, 1)
                                        else if (calibrationNextButton.enabled) calibrationNextButton.forceActiveFocus(Qt.TabFocusReason)
                                        else calibrationCloseButton.forceActiveFocus(Qt.TabFocusReason)
                                    }
                                    else return
                                    event.accepted = true
                                }
                            }
                            CalibrationButton {
                                id: calibrationDetails
                                objectName: "pyrowaveCalibrationDetails"
                                visible: calibrationDialog.step === 1
                                text: qsTr("About results")
                                checkable: true
                                implicitHeight: 44
                                KeyNavigation.left: calibrationRunButton
                                KeyNavigation.right: calibrationCloseButton.enabled ? calibrationCloseButton : calibrationRunButton
                                KeyNavigation.backtab: calibrationRunButton
                                Keys.onTabPressed: calibrationDialog.focusOption(0, 0, 1)
                                Keys.onDownPressed: calibrationDialog.focusOption(0, 0, 1)
                            }
                            Item { Layout.fillWidth: true }
                            CalibrationButton {
                                id: calibrationCloseButton
                                objectName: "pyrowaveCalibrationBack"
                                text: calibrationDialog.step === 0 ? qsTr("Cancel") : qsTr("Back")
                                enabled: calibrationDialog.step === 0 || !PyroWaveCalibrator.running
                                implicitHeight: 44
                                onClicked: {
                                    if (calibrationDialog.step === 0) calibrationDialog.close()
                                    else { calibrationDialog.step = 0; calibrationDialog.focusTarget() }
                                }
                                Keys.onTabPressed: {
                                    if (calibrationDialog.step === 0 && !PyroWaveCalibrator.running) calibrationHost.forceActiveFocus(Qt.TabFocusReason)
                                    else calibrationRunButton.forceActiveFocus(Qt.TabFocusReason)
                                }
                            }
                            CalibrationButton {
                                id: calibrationNextButton
                                objectName: "pyrowaveCalibrationNext"
                                text: qsTr("Next →")
                                visible: calibrationDialog.step === 0
                                enabled: calibrationDialog.canContinue
                                implicitHeight: 44
                                highlighted: true
                                onClicked: calibrationDialog.nextStep()
                                KeyNavigation.backtab: calibrationRunButton
                                KeyNavigation.tab: calibrationCloseButton
                                KeyNavigation.left: calibrationRunButton
                            }
                        }
                    }

                    contentItem: StackLayout {
                        currentIndex: calibrationDialog.step
                        ScrollView {
                            id: calibrationConnectionScroll
                            objectName: "pyrowaveCalibrationConnectionScroll"
                            clip: true
                            contentWidth: availableWidth
                            ColumnLayout {
                                width: calibrationConnectionScroll.availableWidth
                                height: Math.max(implicitHeight, calibrationConnectionScroll.availableHeight)
                                spacing: 12
                                RowLayout {
                                    Layout.fillWidth: true
                                    Label { text: qsTr("Host") }
                                    AutoResizingComboBox {
                                        id: calibrationHost
                                        objectName: "pyrowaveCalibrationHost"
                                        Layout.fillWidth: true
                                        model: calibrationSelection.hosts
                                        textRole: "name"
                                        currentIndex: calibrationSelection.currentIndex
                                        onActivated: calibrationSelection.select(index)
                                        displayText: count > 0 ? currentText : qsTr("No online hosts available")
                                        enabled: count > 0 && !PyroWaveCalibrator.running
                                        // Closed selectors use Tab for controller focus traversal.
                                        // An open popup owns arrow keys for selecting a host.
                                        KeyNavigation.backtab: calibrationCloseButton
                                        Keys.onTabPressed: function(event) {
                                            if (popup.visible) {
                                                event.accepted = false
                                                return
                                            }
                                            if (event.modifiers & Qt.ShiftModifier)
                                                calibrationCloseButton.forceActiveFocus(Qt.TabFocusReason)
                                            else calibrationDialog.focusTarget()
                                        }
                                    }
                                    Label { text: qsTr("%1 FPS").arg(calibrationDialog.testFps) }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    font.pointSize: 16
                                    font.bold: true
                                    text: qsTr("Choose your quality target")
                                    wrapMode: Text.Wrap
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    Repeater {
                                        id: calibrationTargets
                                        model: calibrationDialog.targets
                                        delegate: CalibrationButton {
                                            id: targetCard
                                            objectName: "pyrowaveCalibrationTarget" + index
                                            Layout.fillWidth: true
                                            Layout.preferredWidth: 1
                                            Layout.preferredHeight: 82
                                            text: modelData.text
                                            checked: calibrationDialog.targetIndex === index
                                            enabled: !PyroWaveCalibrator.running
                                            activeFocusOnTab: true
                                            Accessible.name: modelData.text
                                            Accessible.description: modelData.description
                                            contentItem: Column {
                                                spacing: 6
                                                Label {
                                                    width: parent.width
                                                    text: (targetCard.checked ? "\u2713 " : "") + targetCard.text
                                                    font.bold: targetCard.checked
                                                    font.pointSize: 11
                                                    horizontalAlignment: Text.AlignHCenter
                                                    elide: Text.ElideRight
                                                    color: "#ffffff"
                                                }
                                                Label {
                                                    width: parent.width
                                                    text: modelData.summary
                                                    font.pointSize: 9
                                                    horizontalAlignment: Text.AlignHCenter
                                                    wrapMode: Text.Wrap
                                                    color: "#c7c7c7"
                                                }
                                            }
                                            opacity: targetCard.enabled ? 1 : 0.6
                                            onClicked: calibrationDialog.changeTarget(index)
                                            Keys.priority: Keys.BeforeItem
                                            Keys.onPressed: function(event) {
                                                if (event.key === Qt.Key_Left) calibrationDialog.changeTarget(index - 1)
                                                else if (event.key === Qt.Key_Right) calibrationDialog.changeTarget(index + 1)
                                                else if (event.key === Qt.Key_Backtab || event.key === Qt.Key_Up ||
                                                         (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier)))
                                                    calibrationHost.forceActiveFocus(Qt.TabFocusReason)
                                                else if (event.key === Qt.Key_Tab || event.key === Qt.Key_Down)
                                                    (calibrationRunButton.enabled ? calibrationRunButton : calibrationCloseButton).forceActiveFocus(Qt.TabFocusReason)
                                                else return
                                                event.accepted = true
                                            }
                                        }
                                    }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    Layout.minimumHeight: 32
                                    wrapMode: Text.Wrap
                                    text: calibrationDialog.targets[calibrationDialog.targetIndex].description
                                }
                                Label {
                                    Layout.fillWidth: true
                                    text: qsTr("Test your connection first, then continue to test this device's decoder.")
                                    wrapMode: Text.Wrap
                                    opacity: 0.7
                                }
                                Item { Layout.fillHeight: true }
                                Pane {
                                    Layout.fillWidth: true
                                    padding: 12
                                    readonly property string grade: calibrationDialog.canContinue ? PyroWaveCalibrator.bandwidthQuality : ""
                                    readonly property bool warning: grade === "reduced"
                                    background: Rectangle {
                                        color: parent.grade === "low" ? "#452b2b" : calibrationDialog.canContinue ? (parent.warning ? "#413824" : "#283b2e") : "#252525"
                                        radius: 8
                                        border.color: parent.grade === "low" ? "#b45c5c" : calibrationDialog.canContinue ? (parent.warning ? "#aa8542" : "#568260") : "#505050"
                                    }
                                    contentItem: RowLayout {
                                        spacing: 12
                                        // Keep the text width stable when the spinner appears.
                                        Item {
                                            Layout.preferredWidth: 28
                                            Layout.preferredHeight: 28
                                            BusyIndicator {
                                                anchors.fill: parent
                                                running: PyroWaveCalibrator.running
                                                visible: running
                                            }
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 4
                                            Label {
                                                id: calibrationStatusText
                                                objectName: "pyrowaveCalibrationStatus"
                                                Layout.fillWidth: true
                                                Layout.minimumHeight: fontMetrics.height * 3
                                                verticalAlignment: Text.AlignTop
                                                wrapMode: Text.Wrap
                                                text: PyroWaveCalibrator.running && !calibrationSelection.testedHostAvailable ? qsTr("Host went offline. Stopping test…") :
                                                      calibrationSelection.currentIndex < 0 ? qsTr("No online hosts available. Waiting for discovery.") :
                                                      !calibrationDialog.hasStarted ? qsTr("Ready to test your connection.") :
                                                      !calibrationDialog.resultsMatch ? qsTr("Selection changed. Test bandwidth again to continue.") : PyroWaveCalibrator.message
                                            }
                                            Label {
                                                Layout.fillWidth: true
                                                Layout.minimumHeight: fontMetrics.height * 2
                                                opacity: calibrationDialog.canContinue ? 1 : 0
                                                verticalAlignment: Text.AlignTop
                                                wrapMode: Text.Wrap
                                                color: PyroWaveCalibrator.bandwidthQuality === "low" ? "#ef9a9a" :
                                                       PyroWaveCalibrator.bandwidthQuality === "reduced" ? "#ffd180" : "#a5d6a7"
                                                text: qsTr("Measured budget: %1 Mbps · Target needs: %2 Mbps including overhead")
                                                    .arg(PyroWaveCalibrator.bandwidthKbps / 1000).arg(PyroWaveCalibrator.bandwidthTargetKbps / 1000)
                                            }
                                            FontMetrics { id: fontMetrics; font: calibrationStatusText.font }
                                        }
                                    }
                                }
                                Label {
                                    Layout.fillWidth: true
                                    font.pointSize: 9
                                    color: "#bdbdbd"
                                    wrapMode: Text.Wrap
                                    text: qsTr("↑↓ Navigate  ·  ←→ Choose target  ·  %1 Select  ·  %2 Back")
                                        .arg(preferences.swapFaceButtons ? "B" : "A")
                                        .arg(preferences.swapFaceButtons ? "A" : "B")
                                }
                            }
                        }
                        ColumnLayout {
                            spacing: 8
                            Label {
                                Layout.fillWidth: true
                                font.pointSize: 14
                                font.bold: true
                                text: calibrationDialog.targets[calibrationDialog.targetIndex].text + " · " + qsTr("%1 FPS").arg(calibrationDialog.testFps)
                            }
                            Label {
                                objectName: "pyrowaveDecoderStatus"
                                Layout.fillWidth: true
                                wrapMode: Text.Wrap
                                text: PyroWaveCalibrator.message
                            }
                            ProgressBar {
                                Layout.fillWidth: true
                                from: 0
                                to: calibrationDialog.rows.length * 4
                                value: calibrationDialog.samples.length
                                visible: PyroWaveCalibrator.running
                            }
                            Row {
                                id: calibrationHeaders
                                Layout.fillWidth: true
                                spacing: 6
                                Label { width: 72; text: qsTr("Resolution") }
                                Label { width: (calibrationHeaders.width - 84) / 2; text: "4:4:4"; horizontalAlignment: Text.AlignHCenter }
                                Label { width: (calibrationHeaders.width - 84) / 2; text: "4:2:0"; horizontalAlignment: Text.AlignHCenter }
                            }
                            Flickable {
                                id: calibrationResults
                                objectName: "pyrowaveCalibrationResults"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                clip: true
                                contentWidth: width
                                contentHeight: calibrationTable.height
                                boundsBehavior: Flickable.StopAtBounds
                                ScrollBar.vertical: ScrollBar {}
                                function ensureFocusedVisible() {
                                    var item = Window.activeFocusItem
                                    if (!item) return
                                    var ancestor = item
                                    while (ancestor && ancestor !== contentItem) ancestor = ancestor.parent
                                    if (!ancestor) return
                                    var position = item.mapToItem(contentItem, 0, 0)
                                    if (position.y < contentY) contentY = position.y
                                    else if (position.y + item.height > contentY + height)
                                        contentY = Math.min(Math.max(0, contentHeight - height), position.y + item.height - height)
                                }
                                Window.onActiveFocusItemChanged: ensureFocusedVisible()
                                onHeightChanged: ensureFocusedVisible()
                                Column {
                                    id: calibrationTable
                                    width: parent.width
                                    spacing: 6
                                    Label {
                                        width: parent.width
                                        visible: calibrationDetails.checked
                                        wrapMode: Text.Wrap
                                        font.pointSize: 9
                                        text: PyroWaveCalibrator.linkSummary + " " +
                                              qsTr("Rates include FEC and packet overhead. Quality is relative to the developer's recommended image bitrate. Every selected target is tested afresh.")
                                    }
                                    Flow {
                                        width: parent.width
                                        spacing: 12
                                        Repeater {
                                            model: [
                                                { tier: "any", text: qsTr("Any display") },
                                                { tier: "vrr", text: qsTr("Needs VRR") },
                                                { tier: "vrrLarge", text: qsTr("VRR · Smooth") },
                                                { tier: "slow", text: qsTr("Can't keep up") }
                                            ]
                                            delegate: Row {
                                                spacing: 5
                                                Rectangle {
                                                    width: 8; height: 8; radius: 4
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    color: calibrationDialog.tierColors[modelData.tier]
                                                }
                                                Label { text: modelData.text; font.pointSize: 9 }
                                            }
                                        }
                                    }
                                    Repeater {
                                        model: calibrationDetails.checked ? [
                                            { tier: "any", text: qsTr("Any display: 99% of frames use at most 60% of each frame, leaving room for a live stream's extra work with or without VRR.") },
                                            { tier: "vrr", text: qsTr("Needs VRR: slow frames use up to 80% of each frame. VRR hides the occasional late one; a fixed-refresh display may stutter.") },
                                            { tier: "vrrLarge", text: qsTr("Needs VRR · Smooth mode: slow frames use nearly the whole frame. Only the Smooth VRR latency mode's larger buffer hides them.") },
                                            { tier: "slow", text: qsTr("Can't keep up: at %1 FPS, more than 1 frame in 100 takes longer than a frame to decode and draw. Expect stutter; it can still be selected.").arg(calibrationDialog.testFps) }
                                        ] : []
                                        delegate: Row {
                                            spacing: 6
                                            Rectangle {
                                                width: 10
                                                height: 10
                                                radius: 5
                                                anchors.verticalCenter: parent.verticalCenter
                                                color: calibrationDialog.tierColors[modelData.tier]
                                            }
                                            Label {
                                                width: calibrationTable.width - 16
                                                wrapMode: Text.Wrap
                                                font.pointSize: 9
                                                text: modelData.text
                                            }
                                        }
                                    }

                                    Label {
                                        width: parent.width
                                        wrapMode: Text.Wrap
                                        font.pointSize: 9
                                        visible: calibrationDetails.checked
                                        text: qsTr("Reduced or low quality means the image bitrate is below the developer's recommendation. This can follow your chosen target, network limits, or device limits.")
                                    }



                                    Repeater {
                                        id: calibrationRows
                                        model: calibrationDialog.rows
                                        delegate: Row {
                                            id: calibrationRow
                                            width: calibrationTable.width
                                            spacing: 6
                                            readonly property int rowIndex: index
                                            readonly property var rowData: modelData
                                            property alias columns: calibrationChroma

                                            Label {
                                                width: 72
                                                text: calibrationRow.rowData.name
                                                anchors.verticalCenter: parent.verticalCenter
                                            }

                                            Repeater {
                                                id: calibrationChroma
                                                // 4:4:4 then 4:2:0, each HDR then SDR
                                                model: [[0, 1], [2, 3]]
                                                delegate: Column {
                                                    id: chromaColumn
                                                    readonly property var modes: modelData
                                                    property alias formats: calibrationFormats
                                                    width: (calibrationTable.width - 84) / 2
                                                    spacing: 2

                                                    Repeater {
                                                        id: calibrationFormats
                                                        model: chromaColumn.modes
                                                        delegate: CalibrationButton {
                                                            id: optionButton
                                                            objectName: "pyrowaveCalibrationOption" + (calibrationRow.rowIndex * 4 + modelData)
                                                            width: parent.width
                                                            height: 44
                                                            padding: 6
                                                            topPadding: 4
                                                            bottomPadding: 4
                                                            topInset: 0
                                                            bottomInset: 0
                                                            leftInset: 0
                                                            rightInset: 0
                                                            readonly property var option: calibrationDialog.sample(calibrationRow.rowIndex, modelData)
                                                            readonly property bool hdr: modelData % 2 === 0
                                                            enabled: calibrationDialog.canApply(option)
                                                            Accessible.name: calibrationDialog.headline(option, hdr)
                                                            Accessible.description: option && option.valid ? calibrationDialog.frameCost(option) : ""
                                                            ToolTip.delay: 400
                                                            ToolTip.visible: hovered && ToolTip.text !== ""
                                                            ToolTip.text: calibrationDialog.optionDetail(option)
                                                            onClicked: calibrationDialog.applyChoice(option)
                                                            Keys.onPressed: function(event) {
                                                                var mode = modelData
                                                                var row = calibrationRow.rowIndex
                                                                if (event.key === Qt.Key_Left || event.key === Qt.Key_Right) {
                                                                    calibrationDialog.focusOption(row, event.key === Qt.Key_Left ? mode % 2 : 2 + mode % 2, 0)
                                                                }
                                                                else if (event.key === Qt.Key_Up || event.key === Qt.Key_Backtab ||
                                                                         (event.key === Qt.Key_Tab && (event.modifiers & Qt.ShiftModifier))) {
                                                                    calibrationDialog.focusOption(mode % 2 ? row : row - 1,
                                                                        mode % 2 ? mode - 1 : mode + 1, -1)
                                                                }
                                                                else if (event.key === Qt.Key_Down || event.key === Qt.Key_Tab) {
                                                                    calibrationDialog.focusOption(mode % 2 ? row + 1 : row,
                                                                        mode % 2 ? mode - 1 : mode + 1, 1)
                                                                }
                                                                else return
                                                                event.accepted = true
                                                            }

                                                            contentItem: Column {
                                                                spacing: 2
                                                                opacity: !optionButton.enabled ? 0.6 : optionButton.activeFocus || optionButton.hovered ? 1.0 : optionButton.option && !optionButton.option.keepsUp ? 0.7 : 1.0

                                                                Label {
                                                                    width: parent.width
                                                                    horizontalAlignment: Text.AlignHCenter
                                                                    elide: Text.ElideRight
                                                                    font.pointSize: 10
                                                                    text: calibrationDialog.headline(optionButton.option, optionButton.hdr)
                                                                }

                                                                Row {
                                                                    anchors.horizontalCenter: parent.horizontalCenter
                                                                    spacing: 6

                                                                    Rectangle {
                                                                        width: 10
                                                                        height: 10
                                                                        radius: 5
                                                                        anchors.verticalCenter: parent.verticalCenter
                                                                        visible: !!optionButton.option
                                                                        color: calibrationDialog.tierColor(optionButton.option)
                                                                    }

                                                                    Label {
                                                                        font.pointSize: 9
                                                                        width: Math.min(implicitWidth, optionButton.width - 30)
                                                                        elide: Text.ElideRight
                                                                        text: calibrationDialog.tierText(optionButton.option)

                                                                        // Untested cells keep the style's text color
                                                                        Binding on color {
                                                                            when: !!optionButton.option
                                                                            value: calibrationDialog.tierColor(optionButton.option)
                                                                        }
                                                                    }
                                                                }
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Label {
                    width: parent.width
                    id: windowModeTitle
                    text: qsTr("Display mode")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: !settingsPage.frameLauncher && SystemProperties.hasDesktopEnvironment
                }

                AutoResizingComboBox {
                    function createModel() {
                        var model = Qt.createQmlObject('import QtQuick 2.0; ListModel {}', parent, '')

                        model.append({
                                         text: qsTr("Fullscreen"),
                                         val: StreamingPreferences.WM_FULLSCREEN
                                     })

                        model.append({
                                         text: qsTr("Borderless windowed"),
                                         val: StreamingPreferences.WM_FULLSCREEN_DESKTOP
                                     })

                        model.append({
                                         text: qsTr("Windowed"),
                                         val: StreamingPreferences.WM_WINDOWED
                                     })


                        // Set the recommended option based on the OS
                        for (var i = 0; i < model.count; i++) {
                            var thisWm = model.get(i).val;
                            if (thisWm === preferences.recommendedFullScreenMode) {
                                model.get(i).text += " " + qsTr("(Recommended)")
                                model.move(i, 0, 1)
                                break
                            }
                        }

                        return model
                    }


                    // This is used on initialization and upon retranslation
                    function reinitialize() {
                        if (!visible) {
                            // Do nothing if the control won't even be visible
                            return
                        }

                        model = createModel()
                        currentIndex = 0

                        // VRR sessions use borderless presentation, but the
                        // saved window-mode preference is never overwritten.
                        var savedWm = vrrForced ?
                                          StreamingPreferences.WM_FULLSCREEN_DESKTOP :
                                          preferences.windowMode
                        for (var i = 0; i < model.count; i++) {
                             var thisWm = model.get(i).val;
                             if (savedWm === thisWm) {
                                 currentIndex = i
                                 break
                             }
                        }

                        // Refresh the disabled control without changing the saved mode.
                        recalculateWidth()
                    }

                    Component.onCompleted: {
                        reinitialize()
                        languageChanged.connect(reinitialize)
                    }

                    id: windowModeComboBox
                    property bool vrrForced: preferences.enableVsync && preferences.enableVrr
                    onVrrForcedChanged: reinitialize()
                    visible: !settingsPage.frameLauncher && SystemProperties.hasDesktopEnvironment
                    enabled: !SystemProperties.rendererAlwaysFullScreen && !vrrForced
                    hoverEnabled: true
                    textRole: "text"
                    onActivated: {
                        preferences.windowMode = model.get(currentIndex).val
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: vrrForced ?
                                      qsTr("Borderless windowed mode is required for active VRR streaming. Your saved display mode will be restored for non-VRR sessions.")
                                    :
                                      qsTr("Fullscreen generally provides the best performance, but borderless windowed may work better with features like macOS Spaces, Alt+Tab, screenshot tools, on-screen overlays, etc.")
                }

                Row {
                    spacing: 5
                    width: parent.width

                    CheckBox {
                        id: vsyncCheck
                        visible: !settingsPage.frameLauncher
                        objectName: "vsyncCheck"
                        hoverEnabled: true
                        text: qsTr("V-Sync")
                        font.pointSize:  12
                        checked: preferences.enableVsync
                        onToggled: {
                            preferences.enableVsync = checked
                        }

                        ToolTip.delay: 1000
                        ToolTip.timeout: 5000
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("Disabling V-Sync allows sub-frame rendering latency, but it can display visible tearing")
                    }

                    CheckBox {
                        id: framePacingCheck
                        visible: !SystemProperties.steamFrameSession
                        objectName: "framePacingRow"
                        hoverEnabled: true
                        text: qsTr("Frame Pacing")
                        font.pointSize: 12
                        checked: preferences.smoothVrrFrameTiming
                        onToggled: preferences.smoothVrrFrameTiming = checked
                        ToolTip.delay: 1000
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("With VRR, smooths small variations in host frame timing. On a fixed-refresh display, shows one frame per refresh and keeps a refresh of buffer only while frames need it; timing inside a refresh is left to the compositor.") + "\n\n" +
                                      qsTr("Off follows host timestamps with VRR and hands each frame to the compositor as soon as it is ready on fixed refresh.")
                    }

                    CheckBox {
                        hoverEnabled: true
                        objectName: "belowRefreshPreset"
                        visible: !settingsPage.frameLauncher
                        text: qsTr("VRR")
                        font.pointSize: 12
                        checked: preferences.enableVrr
                        onToggled: {
                            preferences.enableVrr = checked
                            fpsComboBox.swapVrrRate(checked)
                        }
                        ToolTip.delay: 1000
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("For a VRR display. With V-Sync, frames are presented as they arrive in borderless fullscreen, and the maximum frame rate becomes the below-refresh preset, such as 116 FPS at 120 Hz. Custom rates are preserved.")
                    }

                    Timer {
                        id: gr10Detector
                        property int dockState: !settingsPage.frameLauncher && !gameMode && parent.visible ? SystemProperties.benqGr10State() : SystemProperties.Gr10Absent
                        interval: 2000
                        repeat: true
                        triggeredOnStart: true
                        running: !settingsPage.frameLauncher && !gameMode && Qt.platform.os === "linux" && parent.visible
                        onTriggered: dockState = SystemProperties.benqGr10State()
                    }

                    CheckBox {
                        objectName: "benqGr10VrrRestart"
                        width: parent.width
                        visible: !settingsPage.frameLauncher && !gameMode && gr10Detector.dockState !== SystemProperties.Gr10Absent
                        text: qsTr("Restart BenQ dock to restore VRR")
                        font.pointSize: 12
                        checked: preferences.benqGr10VrrRestart
                        onToggled: preferences.benqGr10VrrRestart = checked
                        hoverEnabled: true
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("On a Steam Deck, when a VRR-capable display connected through a supported BenQ GR10 reports no VRR capability, Moonlight can restart the dock before streaming. USB and Ethernet briefly disconnect. Enable only for a VRR-capable display: Moonlight may restart the dock once if the display reports no VRR support.") +
                                     (gr10Detector.dockState === SystemProperties.Gr10Unavailable ?
                                          "\n\n" + qsTr("Moonlight cannot access this dock directly. Connect a supported GR10 directly to a Steam Deck and ensure the current user has permission to use its USB device.") : "")
                    }

                    CheckBox {
                        width: parent.width
                        objectName: "ultraLowLatencyVrr"
                        visible: !settingsPage.frameLauncher
                        hoverEnabled: true
                        text: qsTr("Ultra Low Latency")
                        checked: preferences.ultraLowLatencyVrr
                        onToggled: preferences.ultraLowLatencyVrr = checked
                        ToolTip.delay: 1000
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("Use native low-latency presentation where supported. With V-Sync off, tearing presentation takes priority on outputs that can show a due frame sooner.")
                    }
                }

                CheckBox {
                    width: parent.width
                    objectName: "steamPerformanceOverlayWarning"
                    text: qsTr("Warn when the Steam Performance Overlay is off")
                    visible: !settingsPage.frameLauncher && SystemProperties.supportsSteamPerformanceOverlayWarning
                    checked: preferences.steamPerformanceOverlayWarning
                    onToggled: preferences.steamPerformanceOverlayWarning = checked

                    ToolTip.delay: 1000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Gamescope bugs can prevent VRR from working with the Steam Performance Overlay off. The warning recommends setting the overlay to level 1 or higher.")
                }

                VrrTimingSettings {
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    bufferPerMille: preferences.vrrBufferPerMille
                    targetHundredths: preferences.vrrTargetHundredths
                    historySeconds: preferences.vrrHistorySeconds
                    toleranceUs: preferences.vrrToleranceUs
                    onPresetPicked: function(mode) { preferences.applyVrrPreset(mode) }
                    onBufferEdited: function(value) { preferences.vrrBufferPerMille = value }
                    onTargetEdited: function(value) { preferences.vrrTargetHundredths = value }
                    onHistoryEdited: function(value) { preferences.vrrHistorySeconds = value }
                    onToleranceEdited: function(value) { preferences.vrrToleranceUs = value }
                }

                CheckBox {
                    hoverEnabled: true
                    text: qsTr("High-performance GPU power while streaming")
                    font.pointSize: 12
                    visible: !settingsPage.frameLauncher && Qt.platform.os === "linux"
                    checked: preferences.highPerformanceGpuPower
                    onCheckedChanged: preferences.highPerformanceGpuPower = checked

                    ToolTip.delay: 1000
                    ToolTip.timeout: 10000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Holds an AMD GPU at its high-performance clocks for the whole stream so it cannot drop its clocks between frames, which can delay when the display shows a frame that was ready on time. Uses more power and reduces battery life. Has no effect if GPU clocks are already set manually.") + "\n\n" +
                                  qsTr("Takes effect at the start of the next stream.")
                }

                CheckBox {
                    id: enableHdr
                    visible: !settingsPage.frameLauncher || preferences.enableHdr
                    width: parent.width
                    text: settingsPage.frameLauncher ? qsTr("Turn off HDR here to stream with the XR player.") : qsTr("Enable HDR")
                    font.pointSize: 12

                    enabled: SystemProperties.supportsHdr || (SystemProperties.steamFrameSession === true && preferences.enableHdr)
                    checked: enabled && preferences.enableHdr
                    onToggled: {
                        if (preferences.enableHdr != checked) {
                            preferences.enableHdr = checked
                            // PyroWave's default bitrate depends on HDR
                            if (slider.pyroWave && preferences.autoAdjustBitrate) {
                                preferences.bitrateKbps = slider.defaultBitrate();
                                slider.value = preferences.bitrateKbps
                            }
                        }
                    }

                    // Updating preferences.videoCodecConfig is handled above

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: enabled ?
                                      qsTr("The stream will be HDR-capable, but some games may require an HDR monitor on your host PC to enable HDR mode.")
                                    :
                                      qsTr("HDR streaming is not supported on this PC.")
                }
            }
        }

        GroupBox {
            width: parent.width - (parent.leftPadding + parent.rightPadding)
            padding: 12
            visible: !settingsPage.frameLauncher && !gameMode
            title: "<font color=\"skyblue\">" + qsTr("Frame pacing diagnostics") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 8

                CheckBox {
                    id: traceVrrFramesCheckBox
                    objectName: "traceVrrFramesCheck"
                    text: qsTr("Trace frame pacing for debugging")
                    font.pointSize: 12
                    checked: preferences.traceVrrFrames
                    onToggled: preferences.traceVrrFrames = checked
                }

                Label {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: qsTr("Saves frame traces and session logs to the vrr-diagnostics folder on your Desktop, with a separate folder for each stream. Does not change your VRR timing settings.")
                }

                Label {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: qsTr("Enable VRR and reconnect the stream to start recording. Tracing can use substantial disk space and add diagnostic overhead. Uncheck this after debugging.")
                }

                Button {
                    text: preferences.exportingDiagnostics ? qsTr("Exporting...") : qsTr("Export latest recording (ZIP)")
                    enabled: !preferences.exportingDiagnostics
                    onClicked: preferences.exportLatestDiagnostics()
                }

                Button {
                    text: qsTr("Open diagnostics folder")
                    onClicked: preferences.openDiagnosticsFolder()
                }

                Label {
                    width: parent.width
                    wrapMode: Text.Wrap
                    text: qsTr("Disconnect before exporting. Logs contain hardware and connection details; review them before sharing. Nothing is uploaded automatically.")
                }

                Label {
                    width: parent.width
                    wrapMode: Text.WrapAnywhere
                    textFormat: Text.PlainText
                    visible: text.length > 0
                    text: preferences.diagnosticsStatus
                }
            }
        }

        GroupBox {

            id: audioSettingsGroupBox
            visible: settingsPage.showGroup(1)
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: settingsPage.framePane ? "" : "<font color=\"skyblue\">" + qsTr("Audio Settings") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                Label {
                    width: parent.width
                    id: resAudioTitle
                    text: qsTr("Audio configuration")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                AutoResizingComboBox {
                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        var saved_audio = preferences.audioConfig
                        currentIndex = 0
                        for (var i = 0; i < audioListModel.count; i++) {
                            var el_audio = audioListModel.get(i).val;
                            if (saved_audio === el_audio) {
                                currentIndex = i
                                break
                            }
                        }
                        recalculateWidth()
                    }

                    id: audioComboBox
                    textRole: "text"
                    model: ListModel {
                        id: audioListModel
                        ListElement {
                            text: qsTr("Stereo")
                            val: StreamingPreferences.AC_STEREO
                        }
                        ListElement {
                            text: qsTr("5.1 surround sound")
                            val: StreamingPreferences.AC_51_SURROUND
                        }
                        ListElement {
                            text: qsTr("7.1 surround sound")
                            val: StreamingPreferences.AC_71_SURROUND
                        }
                    }
                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated : {
                        preferences.audioConfig = audioListModel.get(currentIndex).val
                    }
                }


                CheckBox {
                    id: audioPcCheck
                    width: parent.width
                    text: qsTr("Mute host PC speakers while streaming")
                    font.pointSize: 12
                    checked: !preferences.playAudioOnHost
                    onToggled: {
                        preferences.playAudioOnHost = !checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("You must restart any game currently in progress for this setting to take effect")
                }

                CheckBox {
                    id: muteOnFocusLossCheck
                    width: parent.width
                    text: qsTr("Mute audio stream when Moonlight is not the active window")
                    font.pointSize: 12
                    visible: !settingsPage.frameLauncher && SystemProperties.hasDesktopEnvironment
                    checked: preferences.muteOnFocusLoss
                    onToggled: {
                        preferences.muteOnFocusLoss = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Mutes Moonlight's audio when you Alt+Tab out of the stream or click on a different window.")
                }
            }
        }

        GroupBox {
            id: hostSettingsGroupBox
            visible: settingsPage.showGroup(3)
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: settingsPage.framePane ? "" : "<font color=\"skyblue\">" + qsTr("Host Settings") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                CheckBox {
                    id: optimizeGameSettingsCheck
                    width: parent.width
                    text: qsTr("Optimize game settings for streaming")
                    font.pointSize:  12
                    checked: preferences.gameOptimizations
                    onToggled: {
                        preferences.gameOptimizations = checked
                    }
                }

                CheckBox {
                    id: quitAppAfter
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Quit app on host PC after ending stream")
                    font.pointSize: 12
                    checked: preferences.quitAppAfter
                    onToggled: {
                        preferences.quitAppAfter = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("This will close the app or game you are streaming when you end your stream. You will lose any unsaved progress!")
                }
            }
        }

        GroupBox {
            id: uiSettingsGroupBox
            visible: (!settingsPage.frameLauncher || !gameMode) && settingsPage.showGroup(4)
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: settingsPage.framePane ? "" : "<font color=\"skyblue\">" + qsTr("UI Settings") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                Label {
                    width: parent.width
                    id: languageTitle
                    visible: !gameMode
                    text: qsTr("Language")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                AutoResizingComboBox {
                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        var saved_language = preferences.language
                        currentIndex = 0
                        for (var i = 0; i < languageListModel.count; i++) {
                            var el_language = languageListModel.get(i).val;
                            if (saved_language === el_language) {
                                currentIndex = i
                                break
                            }
                        }

                        recalculateWidth()
                    }

                    id: languageComboBox

                    objectName: "languageComboBox"
                    visible: !gameMode
                    textRole: "text"
                    model: ListModel {
                        id: languageListModel
                        ListElement {
                            text: qsTr("Automatic")
                            val: StreamingPreferences.LANG_AUTO
                        }
                        ListElement {
                            text: "Deutsch" // German
                            val: StreamingPreferences.LANG_DE
                        }
                        ListElement {
                            text: "English"
                            val: StreamingPreferences.LANG_EN
                        }
                        ListElement {
                            text: "Français" // French
                            val: StreamingPreferences.LANG_FR
                        }
                        ListElement {
                            text: "简体中文" // Simplified Chinese
                            val: StreamingPreferences.LANG_ZH_CN
                        }
                        ListElement {
                            text: "Norwegian Bokmål"
                            val: StreamingPreferences.LANG_NB_NO
                        }
                        ListElement {
                            text: "русский" // Russian
                            val: StreamingPreferences.LANG_RU
                        }
                        ListElement {
                            text: "Español" // Spanish
                            val: StreamingPreferences.LANG_ES
                        }
                        ListElement {
                            text: "日本語" // Japanese
                            val: StreamingPreferences.LANG_JA
                        }
                        ListElement {
                            text: "Tiếng Việt" // Vietnamese
                            val: StreamingPreferences.LANG_VI
                        }
                        ListElement {
                            text: "ภาษาไทย" // Thai
                            val: StreamingPreferences.LANG_TH
                        }
                        ListElement {
                            text: "한국어" // Korean
                            val: StreamingPreferences.LANG_KO
                        }
                        ListElement {
                            text: "Magyar" // Hungarian
                            val: StreamingPreferences.LANG_HU
                        }
                        ListElement {
                            text: "Nederlands" // Dutch
                            val: StreamingPreferences.LANG_NL
                        }
                        ListElement {
                            text: "Svenska" // Swedish
                            val: StreamingPreferences.LANG_SV
                        }
                        ListElement {
                            text: "Türkçe" // Turkish
                            val: StreamingPreferences.LANG_TR
                        }
                        /* ListElement {
                            text: "Українська" // Ukrainian
                            val: StreamingPreferences.LANG_UK
                        } */
                        ListElement {
                            text: "繁體中文" // Traditional Chinese
                            val: StreamingPreferences.LANG_ZH_TW
                        }
                        ListElement {
                            text: "Português" // Portuguese
                            val: StreamingPreferences.LANG_PT
                        }
                        ListElement {
                            text: "Português do Brasil" // Brazilian Portuguese
                            val: StreamingPreferences.LANG_PT_BR
                        }
                        ListElement {
                            text: "Ελληνικά" // Greek
                            val: StreamingPreferences.LANG_EL
                        }
                        ListElement {
                            text: "Italiano" // Italian
                            val: StreamingPreferences.LANG_IT
                        }
                        /* ListElement {
                            text: "हिन्दी, हिंदी" // Hindi
                            val: StreamingPreferences.LANG_HI
                        } */
                        ListElement {
                            text: "Język polski" // Polish
                            val: StreamingPreferences.LANG_PL
                        }
                        ListElement {
                            text: "Čeština" // Czech
                            val: StreamingPreferences.LANG_CS
                        }
                        /* ListElement {
                            text: "עִבְרִית" // Hebrew
                            val: StreamingPreferences.LANG_HE
                        } */
                        /* ListElement {
                            text: "کرمانجیی خواروو" // Central Kurdish
                            val: StreamingPreferences.LANG_CKB
                        } */
                        /* ListElement {
                            text: "Lietuvių kalba" // Lithuanian
                            val: StreamingPreferences.LANG_LT
                        } */
                        /* ListElement {
                            text: "Eesti" // Estonian
                            val: StreamingPreferences.LANG_ET
                        } */
                        ListElement {
                            text: "Български" // Bulgarian
                            val: StreamingPreferences.LANG_BG
                        }
                        /* ListElement {
                            text: "Esperanto"
                            val: StreamingPreferences.LANG_EO
                        } */
                        ListElement {
                            text: "தமிழ்" // Tamil
                            val: StreamingPreferences.LANG_TA
                        }
                    }
                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated : {
                        // Retranslating is expensive, so only do it if the language actually changed
                        var new_language = languageListModel.get(currentIndex).val
                        if (preferences.language !== new_language) {
                            preferences.language = languageListModel.get(currentIndex).val
                            if (!preferences.retranslate()) {
                                ToolTip.show(qsTr("You must restart Moonlight for this change to take effect"), 5000)
                            }
                            else {
                                // Force the back operation to pop any AppView pages that exist.
                                // The AppView stops working after retranslate() for some reason.
                                window.clearOnBack = true

                                // Signal other controls to adjust their text
                                languageChanged()
                            }
                        }
                    }
                }

                Label {
                    width: parent.width
                    id: uiDisplayModeTitle
                    text: qsTr("GUI display mode")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: !gameMode && SystemProperties.hasDesktopEnvironment
                }

                AutoResizingComboBox {
                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        if (settingsPage.gameMode || !SystemProperties.hasDesktopEnvironment) return

                        var saved_uidisplaymode = preferences.uiDisplayMode
                        currentIndex = 0
                        for (var i = 0; i < uiDisplayModeListModel.count; i++) {
                            var el_uidisplaymode = uiDisplayModeListModel.get(i).val;
                            if (saved_uidisplaymode === el_uidisplaymode) {
                                currentIndex = i
                                break
                            }
                        }

                        recalculateWidth()
                    }

                    id: uiDisplayModeComboBox

                    objectName: "uiDisplayModeComboBox"
                    visible: !gameMode && SystemProperties.hasDesktopEnvironment
                    textRole: "text"
                    model: ListModel {
                        id: uiDisplayModeListModel
                        ListElement {
                            text: qsTr("Windowed")
                            val: StreamingPreferences.UI_WINDOWED
                        }
                        ListElement {
                            text: qsTr("Maximized")
                            val: StreamingPreferences.UI_MAXIMIZED
                        }   
                        ListElement {
                            text: qsTr("Fullscreen")
                            val: StreamingPreferences.UI_FULLSCREEN
                        }
                    }
                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated : {
                        preferences.uiDisplayMode = uiDisplayModeListModel.get(currentIndex).val
                    }
                }

                Label {
                    width: parent.width
                    visible: !gameMode
                    text: qsTr("Interface scale")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                AutoResizingComboBox {
                    id: uiScaleComboBox
                    objectName: "uiScaleComboBox"
                    visible: !gameMode
                    textRole: "text"
                    currentIndex: gameMode ? 3 : preferences.uiScale / 25 - 1
                    model: ListModel {
                        ListElement { text: "25%"; val: 25 }
                        ListElement { text: "50%"; val: 50 }
                        ListElement { text: "75%"; val: 75 }
                        ListElement { text: qsTr("100% (default)"); val: 100 }
                        ListElement { text: "125%"; val: 125 }
                        ListElement { text: "150%"; val: 150 }
                        ListElement { text: "175%"; val: 175 }
                        ListElement { text: "200%"; val: 200 }
                    }
                    Component.onCompleted: recalculateWidth()
                    onActivated: {
                        preferences.uiScale = model.get(currentIndex).val
                        preferences.save()
                    }
                }

                CheckBox {
                    id: connectionWarningsCheck
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Show connection quality warnings")
                    font.pointSize: 12
                    checked: preferences.connectionWarnings
                    onToggled: {
                        preferences.connectionWarnings = checked
                    }
                }

                CheckBox {
                    id: hideVrrBufferWarningsCheck
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Hide VRR buffer limit warnings")
                    font.pointSize: 12
                    checked: preferences.hideVrrBufferWarnings
                    onCheckedChanged: {
                        preferences.hideVrrBufferWarnings = checked
                    }
                }

                CheckBox {
                    id: configurationWarningsCheck
                    width: parent.width
                    text: qsTr("Show configuration warnings")
                    font.pointSize: 12
                    checked: preferences.configurationWarnings
                    onToggled: {
                        preferences.configurationWarnings = checked
                    }
                }

                CheckBox {
                    visible: !settingsPage.frameLauncher && !gameMode && SystemProperties.hasDiscordIntegration
                    id: discordPresenceCheck
                    width: parent.width
                    text: qsTr("Discord Rich Presence integration")
                    font.pointSize: 12
                    checked: preferences.richPresence
                    onToggled: {
                        preferences.richPresence = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Updates your Discord status to display the name of the game you're streaming.")
                }

                CheckBox {
                    id: keepAwakeCheck
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Keep the display awake while streaming")
                    font.pointSize: 12
                    checked: preferences.keepAwake
                    onToggled: {
                        preferences.keepAwake = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Prevents the screensaver from starting or the display from going to sleep while streaming.")
                }
            }
        }
    }

    Column {
        padding: settingsPage.framePane ? 0 : 10
        rightPadding: settingsPage.framePane ? 0 : 20
        x: settingsPage.singleColumn ? 0 : settingsColumn1.width
        y: settingsPage.framePane ? 0 : settingsPage.singleColumn ? settingsColumn1.height : 0
        id: settingsColumn2
        parent: settingsPage.framePane ? settingsPage.framePane.launcherSlot : settingsPage.contentItem
        width: settingsPage.framePane ? parent.width : settingsPage.singleColumn ? settingsPage.width : settingsPage.width / 2
        spacing: 15

        GroupBox {
            id: inputSettingsGroupBox
            visible: !settingsPage.frameLauncher
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: "<font color=\"skyblue\">" + qsTr("Input Settings") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                CheckBox {
                    id: absoluteMouseCheck
                    hoverEnabled: true
                    width: parent.width
                    text: qsTr("Optimize mouse for remote desktop instead of games")
                    font.pointSize:  12
                    checked: preferences.absoluteMouseMode
                    onToggled: {
                        preferences.absoluteMouseMode = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 10000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("This enables seamless mouse control without capturing the client's mouse cursor. It is ideal for remote desktop usage but will not work in most games.") + " " +
                                  qsTr("You can toggle this while streaming using Ctrl+Alt+Shift+M.") + "\n\n" +
                                  qsTr("NOTE: Due to a bug in GeForce Experience, this option may not work properly if your host PC has multiple monitors.")
                }

                Row {
                    spacing: 5
                    width: parent.width

                    CheckBox {
                        id: captureSysKeysCheck
                        objectName: "captureSysKeysCheck"
                        hoverEnabled: true
                        text: qsTr("Capture system keyboard shortcuts")
                        font.pointSize: 12
                        enabled: SystemProperties.hasDesktopEnvironment
                        checked: preferences.captureSysKeysMode !== StreamingPreferences.CSK_OFF || !SystemProperties.hasDesktopEnvironment
                        onToggled: captureSysKeysModeComboBox.updatePref()
                        width: Math.min(implicitWidth, parent.width - captureSysKeysModeComboBox.width - parent.spacing)

                        ToolTip.delay: 1000
                        ToolTip.timeout: 10000
                        ToolTip.visible: hovered
                        ToolTip.text: qsTr("This enables the capture of system-wide keyboard shortcuts like Alt+Tab that would normally be handled by the client OS while streaming.") + "\n\n" +
                                      qsTr("NOTE: Certain keyboard shortcuts like Ctrl+Alt+Del on Windows cannot be intercepted by any application, including Moonlight.")
                    }

                    AutoResizingComboBox {
                        // ignore setting the index at first, and actually set it when the component is loaded
                        Component.onCompleted: {
                            if (!visible) {
                                // Do nothing if the control won't even be visible
                                return
                            }

                            var saved_syskeysmode = preferences.captureSysKeysMode
                            currentIndex = 0
                            for (var i = 0; i < captureSysKeysModeListModel.count; i++) {
                                var el_syskeysmode = captureSysKeysModeListModel.get(i).val;
                                if (saved_syskeysmode === el_syskeysmode) {
                                    currentIndex = i
                                    break
                                }
                            }

                            recalculateWidth()
                        }

                        id: captureSysKeysModeComboBox
                        maximumWidth: parent.width / 2
                        enabled: captureSysKeysCheck.checked && captureSysKeysCheck.enabled
                        textRole: "text"
                        model: ListModel {
                            id: captureSysKeysModeListModel
                            ListElement {
                                text: qsTr("in fullscreen")
                                val: StreamingPreferences.CSK_FULLSCREEN
                            }
                            ListElement {
                                text: qsTr("always")
                                val: StreamingPreferences.CSK_ALWAYS
                            }
                        }

                        function updatePref() {
                            if (!enabled) {
                                preferences.captureSysKeysMode = StreamingPreferences.CSK_OFF
                            }
                            else {
                                preferences.captureSysKeysMode = captureSysKeysModeListModel.get(currentIndex).val
                            }
                        }

                        // ::onActivated must be used, as it only listens for when the index is changed by a human
                        onActivated: {
                            updatePref()
                        }

                    }
                }

                CheckBox {
                    id: absoluteTouchCheck
                    hoverEnabled: true
                    width: parent.width
                    text: qsTr("Use touchscreen as a virtual trackpad")
                    font.pointSize:  12
                    checked: !preferences.absoluteTouchMode
                    onToggled: {
                        preferences.absoluteTouchMode = !checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("When checked, the touchscreen acts like a trackpad. When unchecked, the touchscreen will directly control the mouse pointer.")
                }

                CheckBox {
                    id: swapMouseButtonsCheck
                    hoverEnabled: true
                    width: parent.width
                    text: qsTr("Swap left and right mouse buttons")
                    font.pointSize:  12
                    checked: preferences.swapMouseButtons
                    onToggled: {
                        preferences.swapMouseButtons = checked
                    }
                }

                CheckBox {
                    id: reverseScrollButtonsCheck
                    hoverEnabled: true
                    width: parent.width
                    text: qsTr("Reverse mouse scrolling direction")
                    font.pointSize: 12
                    checked: preferences.reverseScrollDirection
                    onToggled: {
                        preferences.reverseScrollDirection = checked
                    }
                }
            }
        }

        GroupBox {
            id: gamepadSettingsGroupBox
            visible: settingsPage.showGroup(4)
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: settingsPage.framePane ? qsTr("Menu controls") : "<font color=\"skyblue\">" + qsTr("Gamepad Settings") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                Repeater {
                    model: settingsPage.frameControlOptions
                    delegate: Column {
                        id: frameSetting
                        width: parent.width
                        readonly property var option: modelData
                        Label {
                            width: parent.width
                            text: frameSetting.option.label
                            font.pointSize: 12
                            wrapMode: Text.Wrap
                        }
                        AutoResizingComboBox {
                            objectName: frameSetting.option.field
                            readonly property int step: frameSetting.option.step || 1
                            readonly property int saved: settingsPage.preferences[frameSetting.option.field]
                            model: [qsTr("Use profile")].concat(frameSetting.option.choices)
                            currentIndex: saved < 0 ? 0 : 1 + saved / step
                            onActivated: function(index) {
                                settingsPage.preferences[frameSetting.option.field] = index ? (index - 1) * step : -1
                            }
                            Component.onCompleted: recalculateWidth()
                        }
                    }
                }

                CheckBox {
                    id: swapFaceButtonsCheck
                    visible: !settingsPage.frameLauncher || !gameMode
                    width: parent.width
                    text: settingsPage.frameLauncher ? qsTr("Swap A/B and X/Y in Moonlight menus") : qsTr("Swap A/B and X/Y gamepad buttons")
                    font.pointSize: 12
                    checked: preferences.swapFaceButtons
                    onToggled: {
                        preferences.swapFaceButtons = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("This switches gamepads into a Nintendo-style button layout")
                }

                CheckBox {
                    id: singleControllerCheck
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Force gamepad #1 always connected")
                    font.pointSize:  12
                    checked: !preferences.multiController
                    onToggled: {
                        preferences.multiController = !checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Forces a single gamepad to always stay connected to the host, even if no gamepads are actually connected to this PC.") + " " +
                                  qsTr("Only enable this option when streaming a game that doesn't support gamepads being connected after startup.")
                }

                CheckBox {
                    id: gamepadMouseCheck
                    visible: !settingsPage.frameLauncher
                    hoverEnabled: true
                    width: parent.width
                    text: qsTr("Enable mouse control with gamepads by holding the 'Start' button")
                    font.pointSize: 12
                    checked: preferences.gamepadMouse
                    onToggled: {
                        preferences.gamepadMouse = checked
                    }
                }

                CheckBox {
                    id: backgroundGamepadCheck
                    width: parent.width
                    text: qsTr("Process gamepad input when Moonlight is in the background")
                    font.pointSize: 12
                    visible: !settingsPage.frameLauncher && SystemProperties.hasDesktopEnvironment
                    checked: preferences.backgroundGamepad
                    onToggled: {
                        preferences.backgroundGamepad = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Allows Moonlight to capture gamepad inputs even if it's not the current window in focus")
                }

                CheckBox {
                    id: steamControllerCheck
                    readonly property bool showDetails: visible && checked
                    visible: !settingsPage.frameLauncher
                    hoverEnabled: true
                    width: parent.width
                    text: qsTr("Drive a USB or puck-connected Steam Controller (2026) directly")
                    font.pointSize: 12
                    checked: preferences.steamControllerDriver
                    onCheckedChanged: {
                        preferences.steamControllerDriver = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 10000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Announces a Steam Controller (2026) on a USB cable or the wireless puck to the host as a Steam Controller with both trackpads, gyro, grip sensors, battery and Steam haptics, and relays its firmware attributes.") + " " +
                                  qsTr("A client PC running Steam owns the controller first; close Steam or stop Steam Input for it.") + "\n\n" +
                                  qsTr("NEVER start a controller firmware update from Steam while streaming. The update would target the virtual controller on the host, not the real controller; it cannot succeed and may leave Steam confused. Update firmware with the controller connected directly to a PC running Steam.")
                }

                CheckBox {
                    id: steamControllerMotionCheck
                    hoverEnabled: true
                    width: parent.width
                    visible: steamControllerCheck.showDetails
                    text: qsTr("Steam Controller: gyro and accelerometer")
                    font.pointSize: 12
                    checked: preferences.steamControllerMotion
                    onCheckedChanged: {
                        preferences.steamControllerMotion = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Asks the firmware for the raw IMU and advertises motion to the host; the host decides when it wants the reports.")
                }

                CheckBox {
                    id: steamControllerSplitPadsCheck
                    hoverEnabled: true
                    width: parent.width
                    visible: steamControllerCheck.showDetails
                    text: qsTr("Steam Controller: trackpads as DualShock touchpad halves")
                    font.pointSize: 12
                    checked: preferences.steamControllerSplitPads
                    onCheckedChanged: {
                        preferences.steamControllerSplitPads = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Sends the left pad as finger 0 in the left half and the right pad as finger 1 in the right half of one touchpad, which a DualShock 4 emulation splits back.") + " " +
                                  qsTr("Turn it off only for a host that understands two touchpads.")
                }

                Label {
                    width: parent.width
                    text: qsTr("Steam Controller: grip buttons")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: steamControllerCheck.showDetails
                }

                AutoResizingComboBox {
                    id: steamControllerGripsComboBox
                    visible: steamControllerCheck.showDetails
                    textRole: "text"

                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        var saved_grips = preferences.steamControllerGrips
                        currentIndex = 0
                        for (var i = 0; i < steamControllerGripsListModel.count; i++) {
                            var el_grips = steamControllerGripsListModel.get(i).val;
                            if (saved_grips === el_grips) {
                                currentIndex = i
                                break
                            }
                        }
                        if (!settingsPage.frameLauncher) activated(currentIndex)
                    }

                    model: ListModel {
                        id: steamControllerGripsListModel
                        ListElement {
                            text: qsTr("Paddles 1-4 (Xbox Elite style)")
                            val: StreamingPreferences.SCG_PADDLES
                        }
                        ListElement {
                            text: qsTr("DualShock extras (Share, touchpad click, L3, R3)")
                            val: StreamingPreferences.SCG_DS4
                        }
                        ListElement {
                            text: qsTr("Off")
                            val: StreamingPreferences.SCG_OFF
                        }
                    }

                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated: {
                        preferences.steamControllerGrips = steamControllerGripsListModel.get(currentIndex).val
                    }
                }

                Label {
                    width: parent.width
                    text: qsTr("Steam Controller: hold host rumble for")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: steamControllerCheck.showDetails
                }

                AutoResizingComboBox {
                    id: steamControllerRumbleHoldComboBox
                    visible: steamControllerCheck.showDetails
                    textRole: "text"

                    Component.onCompleted: {
                        var saved_hold = preferences.steamControllerRumbleHold
                        currentIndex = 1
                        for (var i = 0; i < steamControllerRumbleHoldListModel.count; i++) {
                            if (saved_hold === steamControllerRumbleHoldListModel.get(i).val) {
                                currentIndex = i
                                break
                            }
                        }
                        if (!settingsPage.frameLauncher) activated(currentIndex)
                    }

                    model: ListModel {
                        id: steamControllerRumbleHoldListModel
                        ListElement {
                            text: qsTr("250 ms")
                            val: 250
                        }
                        ListElement {
                            text: qsTr("500 ms (default)")
                            val: 500
                        }
                        ListElement {
                            text: qsTr("1 second")
                            val: 1000
                        }
                        ListElement {
                            text: qsTr("2 seconds")
                            val: 2000
                        }
                        ListElement {
                            text: qsTr("Unlimited (the host sends the stop)")
                            val: 0
                        }
                    }

                    onActivated: {
                        preferences.steamControllerRumbleHold = steamControllerRumbleHoldListModel.get(currentIndex).val
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("A rumble from the host is refreshed on the controller every 40 ms until this time passes, then the motors stop; choose Unlimited only when the host reliably sends a stop.")
                }

                CheckBox {
                    id: steamControllerStickStretchCheck
                    hoverEnabled: true
                    width: parent.width
                    visible: steamControllerCheck.showDetails
                    text: qsTr("Steam Controller: stretch the sticks to the rim")
                    font.pointSize: 12
                    checked: preferences.steamControllerStickStretch
                    onCheckedChanged: {
                        preferences.steamControllerStickStretch = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Divides each stick axis by the largest deflection seen this session and clamps to the unit circle. Off by default: Steam's own calibration expects the controller's native range.")
                }

                Label {
                    width: parent.width
                    text: qsTr("Steam Controller over Bluetooth LE: pad click boost")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: steamControllerCheck.showDetails
                }

                AutoResizingComboBox {
                    id: steamControllerHapticBoostComboBox
                    visible: steamControllerCheck.showDetails
                    textRole: "text"

                    Component.onCompleted: {
                        var saved_boost = preferences.steamControllerHapticBoost
                        currentIndex = 0
                        for (var i = 0; i < steamControllerHapticBoostListModel.count; i++) {
                            if (saved_boost === steamControllerHapticBoostListModel.get(i).val) {
                                currentIndex = i
                                break
                            }
                        }
                        if (!settingsPage.frameLauncher) activated(currentIndex)
                    }

                    model: ListModel {
                        id: steamControllerHapticBoostListModel
                        ListElement {
                            text: qsTr("Off (as Steam sends it)")
                            val: 0
                        }
                        ListElement {
                            text: qsTr("+6 dB")
                            val: 6
                        }
                        ListElement {
                            text: qsTr("+12 dB")
                            val: 12
                        }
                        ListElement {
                            text: qsTr("+20 dB (everything at the ceiling)")
                            val: 20
                        }
                    }

                    onActivated: {
                        preferences.steamControllerHapticBoost = steamControllerHapticBoostListModel.get(currentIndex).val
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Bluetooth LE only: added to the gain of Steam's trackpad tick and click commands, clamped to the firmware's +6 dB ceiling. USB and puck links are not affected.")
                }

                Label {
                    width: parent.width
                    text: qsTr("Steam Controller over Bluetooth LE: pad slide pulse length")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: steamControllerCheck.showDetails
                }

                AutoResizingComboBox {
                    id: steamControllerHapticPulseScaleComboBox
                    visible: steamControllerCheck.showDetails
                    textRole: "text"

                    Component.onCompleted: {
                        var saved_scale = preferences.steamControllerHapticPulseScale
                        currentIndex = 0
                        for (var i = 0; i < steamControllerHapticPulseScaleListModel.count; i++) {
                            if (saved_scale === steamControllerHapticPulseScaleListModel.get(i).val) {
                                currentIndex = i
                                break
                            }
                        }
                        if (!settingsPage.frameLauncher) activated(currentIndex)
                    }

                    model: ListModel {
                        id: steamControllerHapticPulseScaleListModel
                        ListElement {
                            text: qsTr("100% (as Steam sends it)")
                            val: 100
                        }
                        ListElement {
                            text: qsTr("150%")
                            val: 150
                        }
                        ListElement {
                            text: qsTr("200%")
                            val: 200
                        }
                        ListElement {
                            text: qsTr("300%")
                            val: 300
                        }
                    }

                    onActivated: {
                        preferences.steamControllerHapticPulseScale = steamControllerHapticPulseScaleListModel.get(currentIndex).val
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Bluetooth LE only: Steam's slide texture is 400 us pulses with no gain field, so this lengthens their on-time instead. Stops are untouched.")
                }

                Label {
                    width: parent.width
                    text: qsTr("Steam Controller over Bluetooth LE: haptic master gain")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: steamControllerCheck.showDetails
                }

                AutoResizingComboBox {
                    id: steamControllerHapticMasterGainComboBox
                    visible: steamControllerCheck.showDetails
                    textRole: "text"

                    Component.onCompleted: {
                        var saved_gain = preferences.steamControllerHapticMasterGain
                        currentIndex = 0
                        for (var i = 0; i < steamControllerHapticMasterGainListModel.count; i++) {
                            if (saved_gain === steamControllerHapticMasterGainListModel.get(i).val) {
                                currentIndex = i
                                break
                            }
                        }
                        if (!settingsPage.frameLauncher) activated(currentIndex)
                    }

                    model: ListModel {
                        id: steamControllerHapticMasterGainListModel
                        ListElement {
                            text: qsTr("Off (not written)")
                            val: 0
                        }
                        ListElement {
                            text: qsTr("+6 dB")
                            val: 6
                        }
                        ListElement {
                            text: qsTr("+12 dB")
                            val: 12
                        }
                    }

                    onActivated: {
                        preferences.steamControllerHapticMasterGain = steamControllerHapticMasterGainListModel.get(currentIndex).val
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Bluetooth LE only: written as the firmware's haptic master gain setting (76) with the link's own settings and cleared at stream end. Steam never writes it; if the firmware honours it, everything gets stronger and the two knobs above are unnecessary.")
                }
            }
        }

        GroupBox {
            id: advancedSettingsGroupBox
            visible: settingsPage.showGroup(6)
            width: (parent.width - (parent.leftPadding + parent.rightPadding))
            padding: 12
            title: settingsPage.framePane ? "" : "<font color=\"skyblue\">" + qsTr("Advanced Settings") + "</font>"
            font.pointSize: 12

            Column {
                anchors.fill: parent
                spacing: 5

                Label {
                    width: parent.width
                    id: resVDSTitle
                    text: qsTr("Video decoder")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                }

                AutoResizingComboBox {
                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        var saved_vds = preferences.videoDecoderSelection
                        // The handoff only distinguishes software from automatic.
                        if (settingsPage.frameLauncher && saved_vds !== StreamingPreferences.VDS_FORCE_HARDWARE)
                            decoderListModel.remove(decoderListModel.count - 1)
                        currentIndex = 0
                        for (var i = 0; i < decoderListModel.count; i++) {
                            var el_vds = decoderListModel.get(i).val;
                            if (saved_vds === el_vds) {
                                currentIndex = i
                                break
                            }
                        }
                        recalculateWidth()
                    }

                    id: decoderComboBox
                    textRole: "text"
                    model: ListModel {
                        id: decoderListModel
                        ListElement {
                            text: qsTr("Automatic (Recommended)")
                            val: StreamingPreferences.VDS_AUTO
                        }
                        ListElement {
                            text: qsTr("Force software decoding")
                            val: StreamingPreferences.VDS_FORCE_SOFTWARE
                        }
                        ListElement {
                            text: qsTr("Force hardware decoding")
                            val: StreamingPreferences.VDS_FORCE_HARDWARE
                        }
                    }
                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated: {
                        if (enabled) {
                            preferences.videoDecoderSelection = decoderListModel.get(currentIndex).val
                        }
                    }
                }

                Label {
                    width: parent.width
                    id: rendererTitle
                    text: qsTr("Renderer")
                    font.pointSize: 12
                    wrapMode: Text.Wrap
                    visible: SystemProperties.isDarwin
                }

                AutoResizingComboBox {
                    // ignore setting the index at first, and actually set it when the component is loaded
                    Component.onCompleted: {
                        var saved_rs = preferences.rendererSelection

                        // Default to Automatic
                        currentIndex = 0

                        for(var i = 0; i < rendererListModel.count; i++) {
                            var el_rs = rendererListModel.get(i).val;
                            if (saved_rs === el_rs) {
                                currentIndex = i
                                break
                            }
                        }

                        recalculateWidth()
                    }

                    id: rendererComboBox
                    visible: SystemProperties.isDarwin
                    textRole: "text"
                    model: ListModel {
                        id: rendererListModel
                        ListElement {
                            text: qsTr("Automatic (Recommended)")
                            val: StreamingPreferences.RS_AUTO
                        }
                        ListElement {
                            text: "Vulkan"
                            val: StreamingPreferences.RS_VULKAN
                        }
                        ListElement {
                            text: "Metal"
                            val: StreamingPreferences.RS_METAL
                        }
                        ListElement {
                            text: "AVSampleBufferDisplayLayer"
                            val: StreamingPreferences.RS_AVSBDL
                        }
                    }
                    // ::onActivated must be used, as it only listens for when the index is changed by a human
                    onActivated : {
                        preferences.rendererSelection = rendererListModel.get(currentIndex).val
                    }
                }

                CheckBox {
                    width: parent.width
                    visible: !settingsPage.frameLauncher && !gameMode
                    text: qsTr("Notify me about prerelease and nightly updates")
                    font.pointSize: 12
                    checked: AutoUpdateChecker.notifyPrereleases
                    onClicked: AutoUpdateChecker.notifyPrereleases = checked
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Enabled by default. Turn off to receive only stable update notifications. Updates are never installed automatically.")
                }

                CheckBox {
                    id: enableMdns
                    objectName: "enableMdns"
                    visible: !gameMode
                    width: parent.width
                    text: qsTr("Automatically find PCs on the local network (Recommended)")
                    font.pointSize: 12
                    checked: preferences.enableMdns
                    onToggled: {
                        // This is called on init, so only do the work if we've
                        // actually changed the value.
                        if (preferences.enableMdns != checked) {
                            preferences.enableMdns = checked

                            // Restart polling so the mDNS change takes effect
                            if (window.pollingActive) {
                                ComputerManager.stopPollingAsync()
                                ComputerManager.startPolling()
                            }
                        }
                    }
                }

                CheckBox {
                    id: detectNetworkBlocking
                    visible: !gameMode
                    width: parent.width
                    text: qsTr("Automatically detect blocked connections (Recommended)")
                    font.pointSize: 12
                    checked: preferences.detectNetworkBlocking
                    onToggled: {
                        preferences.detectNetworkBlocking = checked
                    }
                }

                CheckBox {
                    id: showPerformanceOverlay
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Show performance stats while streaming")
                    font.pointSize: 12
                    checked: preferences.showPerformanceOverlay
                    onToggled: {
                        preferences.showPerformanceOverlay = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 5000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Display real-time stream performance information while streaming.") + "\n\n" +
                                  qsTr("You can toggle it at any time while streaming using Ctrl+Alt+Shift+S or Select+L1+R1+X.") + "\n\n" +
                                  qsTr("The performance overlay is not supported on Steam Link or Raspberry Pi.")
                }

                CheckBox {
                    id: showFrametimeGraph
                    visible: !settingsPage.frameLauncher
                    width: parent.width
                    text: qsTr("Show frametime graph while streaming")
                    font.pointSize: 12
                    checked: preferences.showFrametimeGraph
                    onCheckedChanged: {
                        preferences.showFrametimeGraph = checked
                    }

                    ToolTip.delay: 1000
                    ToolTip.timeout: 10000
                    ToolTip.visible: hovered
                    ToolTip.text: qsTr("Shows planned, submitted and displayed frame intervals in separate lanes during VRR streaming, so you can see where a stutter starts. Variation under 1 ms is drawn flat.") + "\n\n" +
                                  qsTr("You can toggle it at any time while streaming using Ctrl+Alt+Shift+F or Select+L1+R1+Y (Triangle).")
                }
            }
        }
    }
}
