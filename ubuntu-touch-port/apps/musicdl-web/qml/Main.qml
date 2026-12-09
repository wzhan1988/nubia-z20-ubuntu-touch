import QtQuick 2.12
import Lomiri.Components 1.3
import QtWebEngine 1.10

MainView {
    id: root
    applicationName: "com.example.musicdl"
    // 与 Suru 深色外壳一致：状态栏背后也是深色，避免出现浅色白带
    backgroundColor: "#0f1a26"
    width: units.gu(50)
    height: units.gu(90)
    anchorToKeyboard: false

    // 端口需与 launcher.sh 的默认值一致（MUSICDL_PORT 默认 8808）
    readonly property string backendUrl: "http://127.0.0.1:8808/"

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
            // 与 Suru 深色外壳一致：状态栏背后也是深色，避免出现浅色白带
    backgroundColor: "#0f1a26"

            settings.javascriptEnabled: true
            settings.localStorageEnabled: true
            settings.playbackRequiresUserGesture: false
            settings.autoLoadImages: true
            settings.fullScreenSupportEnabled: true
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
                // 播放器不产生新窗口，忽略
            }
        }

        Rectangle {
            id: loadingOverlay
            anchors.fill: parent
            color: "#0f1a26"
            visible: true

            Column {
                anchors.centerIn: parent
                spacing: units.gu(2)

                Icon {
                    name: "audio-x-generic"
                    width: units.gu(8)
                    height: units.gu(8)
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: Theme.palette.selected.background
                }

                Label {
                    id: loadingLabel
                    text: i18n.tr("正在启动音乐服务…")
                    color: Theme.palette.normal.foreground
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
