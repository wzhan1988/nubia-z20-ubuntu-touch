import QtQuick 2.15
import QtQuick.Window 2.15
import Lomiri.Components 1.3
import GSettings 1.0

MainView {
    id: root
    applicationName: "nubia-screen-switch"

    // Lomiri's stage does not always maximize this legacy (unconfined) app,
    // which leaves a small window parked in the top-left corner. Fill the
    // screen explicitly and request fullscreen so the UI is always centered
    // and covers the active panel (front 1080x2340 or back 720x1520).
    width: Screen.width > 0 ? Screen.width : units.gu(40)
    height: Screen.height > 0 ? Screen.height : units.gu(70)

    Component.onCompleted: {
        if (window) {
            window.visibility = Window.FullScreen;
            window.showFullScreen();
        }
    }

    property bool switching: false

    GSettings {
        id: settings
        schema.id: "com.nubia.screen"
    }

    function modeText(mode) {
        if (mode === "back")
            return "副屏（背面）";
        return "主屏（正面）";
    }

    function switchTo(mode) {
        if (settings.mode === mode)
            return;
        switching = true;
        settings.mode = mode;
    }

    Page {
        header: PageHeader {
            title: "屏幕切换"
        }

        Column {
            id: buttons
            anchors {
                top: parent.top
                topMargin: units.gu(4)
                left: parent.left
                right: parent.right
                leftMargin: units.gu(3)
                rightMargin: units.gu(3)
            }
            spacing: units.gu(2)

            Button {
                width: parent.width
                text: (settings.mode === "front" ? "✓ " : "") + "主屏（正面 1080x2340）"
                enabled: !root.switching
                onClicked: root.switchTo("front")
            }

            Button {
                width: parent.width
                text: (settings.mode === "back" ? "✓ " : "") + "副屏（背面 720x1520）"
                enabled: !root.switching
                onClicked: root.switchTo("back")
            }
        }

        Label {
            anchors {
                top: buttons.bottom
                topMargin: units.gu(3)
                horizontalCenter: parent.horizontalCenter
            }
            text: "当前：" + root.modeText(settings.mode)
            fontSize: "large"
        }

        Label {
            anchors {
                top: buttons.bottom
                topMargin: units.gu(7)
                left: parent.left
                right: parent.right
                leftMargin: units.gu(3)
                rightMargin: units.gu(3)
            }
            text: root.switching ? "正在切换，图形界面将重启…"
                                 : "切换时图形界面会重启一次，未使用的屏幕将熄灭。"
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
        }
    }
}
