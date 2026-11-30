pragma Singleton
import QtQuick 2.9
QtObject {
    property string defaultHostUuid: ""
    function setDefaultHost(uuid) { defaultHostUuid = uuid }
    function clearDefaultHost() { defaultHostUuid = "" }
    signal computerAddCompleted(bool success, bool portBlocking)
    signal quitAppCompleted(var error)
    function addNewHostManually(address) {}
    function reloadForActiveProfile() {}
 function startPolling() {} function stopPollingAsync() {} }
