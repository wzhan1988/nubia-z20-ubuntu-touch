import QtQuick 2.12
import Lomiri.Components 1.3
import QtWebEngine 1.10

MainView {
    id: root
    applicationName: "com.example.recorder"
    backgroundColor: "#f5f6f8"
    width: units.gu(50)
    height: units.gu(90)
    anchorToKeyboard: false

    readonly property string backendUrl: "http://127.0.0.1:8820/"

    property int loadAttempts: 0

    Page {
        id: page
        anchors.fill: parent
        header: null

        WebEngineView {
            id: webview
            anchors.fill: parent
            url: root.backendUrl
            zoomFactor: 2.0
            backgroundColor: "#f5f6f8"

            settings.javascriptEnabled: true
            settings.localStorageEnabled: true
            settings.playbackRequiresUserGesture: false
            settings.autoLoadImages: true
            settings.showScrollBars: false

            onLoadingChanged: {
                if (loadRequest.status === WebEngineView.LoadSucceededStatus) {
                    root.loadAttempts = 0
                    loadingOverlay.visible = false
                }
                if (loadRequest.status === WebEngineView.LoadFailedStatus) {
                    loadingOverlay.visible = true
                    loadingLabel.text = i18n.tr("无法连接本地服务\n%1").arg(loadRequest.errorString)
                    root.loadAttempts += 1
                    if (root.loadAttempts < 15)
                        retryTimer.restart()
                }
            }

            onNewViewRequested: {
            }
        }

        Rectangle {
            id: loadingOverlay
            anchors.fill: parent
            color: "#f5f6f8"
            visible: true

            Column {
                anchors.centerIn: parent
                spacing: units.gu(2)

                Icon {
                    name: "audio-input-microphone"
                    width: units.gu(8)
                    height: units.gu(8)
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: "#e5484d"
                }

                Label {
                    id: loadingLabel
                    text: i18n.tr("正在启动录音服务…")
                    fontSize: "medium"
                    anchors.horizontalCenter: parent.horizontalCenter
                }

                ActivityIndicator {
                    running: loadingOverlay.visible
                    anchors.horizontalCenter: parent.horizontalCenter
                }
            }
        }

        Timer {
            id: retryTimer
            interval: 1500
            repeat: false
            onTriggered: webview.reload()
        }
    }
}
