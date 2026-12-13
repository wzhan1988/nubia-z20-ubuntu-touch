import QtQuick 2.12
import Lomiri.Components 1.3
import QtWebEngine 1.10

MainView {
    id: root
    applicationName: "com.example.musicdl"
    // 与网页底色一致：万一网页还没画上，露出的也是同一种浅色，不会出现色块
    backgroundColor: "#F4F1EC"
    width: units.gu(50)
    height: units.gu(90)
    anchorToKeyboard: false

    // 端口需与 launcher.sh 的默认值一致（MUSICDL_PORT 默认 8808）
    // 加一个启动时间戳：QtWebEngine 会缓存主文档，旧页面（如独立歌词页）在升级后
    // 仍可能被直接复用，导致「明明更新了却没生效」。
    readonly property string backendUrl: "http://127.0.0.1:8808/?t=" + Date.now()

    property int loadAttempts: 0

    // 注意：这里**不能**再包一层 Lomiri 的 Page。
    // 真机颜色探针实测：MainView 自己已按状态栏内缩 63 物理 px，而 Page 又在其
    // 内部额外预留 units.gu(4)（=126 物理 px），于是 WebEngineView 被推到 y≈190，
    // 露出 MainView 底色 —— 那就是屏幕上那块"空白"。
    // 直接把 WebEngineView 挂在 MainView 下：网页从状态栏下沿开始。
    WebEngineView {
        id: webview
        anchors.fill: parent
        url: root.backendUrl
        zoomFactor: 2.0
        backgroundColor: "#F4F1EC"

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
        // 与网页底色一致：启动阶段不出现黑屏，只有同色底 + 图标
        color: "#F4F1EC"
        visible: true

        Column {
            anchors.centerIn: parent
            spacing: units.gu(2)

            Icon {
                name: "audio-x-generic"
                width: units.gu(8)
                height: units.gu(8)
                anchors.horizontalCenter: parent.horizontalCenter
                color: "#2f9fe0"
            }

            Label {
                id: loadingLabel
                text: i18n.tr("正在启动音乐服务…")
                color: "#1b2730"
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
