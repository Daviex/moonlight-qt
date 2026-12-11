pragma Singleton
import QtQuick 2.12

QtObject {
    property bool depthAvailable: false
    property bool wifiScanServiceAvailable: false
    function refreshWifiScanService() {}
    property var values: ({})
    signal settingsChanged()
    function getValue(key, fallback) {
        return values[key] === undefined ? fallback : values[key]
    }
    function setValue(key, value) {
        values[key] = value
        settingsChanged()
        return true
    }
    function resetValue(key) {
        delete values[key]
        settingsChanged()
        return true
    }
    function resetValues(keys) {
        for (var i = 0; i < keys.length; ++i) delete values[keys[i]]
        settingsChanged()
        return true
    }
}
