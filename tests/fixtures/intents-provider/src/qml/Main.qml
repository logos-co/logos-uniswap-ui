import QtQuick

// What the provider was last asked. tests/intents.mjs sets its answers through `backend`.
Rectangle {
    id: root
    objectName: "provider.root"
    color: "white"

    readonly property var backend: logos.module("uniswap_intents_provider")
    property bool ready: false

    Connections {
        target: logos
        function onViewModuleReadyChanged(moduleName, isReady) {
            if (moduleName === "uniswap_intents_provider") root.ready = isReady && root.backend !== null
        }
    }
    Component.onCompleted: root.ready = root.backend !== null && logos.isViewModuleReady("uniswap_intents_provider")

    Text {
        anchors.centerIn: parent
        objectName: "provider.last"
        text: root.ready ? root.backend.delivered + " delivered; last " + root.backend.lastJson : "connecting"
    }
}
