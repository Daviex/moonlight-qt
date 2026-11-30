import QtQuick.Controls 2.5
import StreamingPreferences 1.0

ConsoleSlider {
    property int codec: StreamingPreferences.videoCodecConfig
    readonly property bool pyroWave: codec === StreamingPreferences.VCC_FORCE_PYROWAVE
    from: pyroWave ? 5000 : 500
    to: pyroWave ? 3000000 : 500000
    stepSize: pyroWave ? 5000 : 500
    snapMode: Slider.SnapOnRelease
}
