import QtQuick 2.12
import Lomiri.Components 1.3

// 导入 TXT：列出可导入文件（文档 / 下载 / 桌面 / 主目录 / 外接存储）
Item {
    id: dlg
    property var theme
    property var model
    property bool busy: false
    signal fileChosen(string path)
    signal refreshRequested()
    signal closed()

    visible: false
    z: 50

    function sizeText(size) {
        if (size >= 1024 * 1024)
            return (size / 1024 / 1024).toFixed(1) + " MB"
        return Math.max(1, Math.round(size / 1024)) + " KB"
    }

    function dateText(mtime) {
        var d = new Date(mtime * 1000)
        function two(n) { return n < 10 ? "0" + n : "" + n }
        return (d.getMonth() + 1) + "-" + two(d.getDate())
    }

    Rectangle {
        anchors.fill: parent
        color: Qt.rgba(0, 0, 0, 0.45)

        MouseArea {
            anchors.fill: parent
            onClicked: if (!dlg.busy) dlg.closed()
        }
    }

    Rectangle {
        id: card
        anchors.centerIn: parent
        width: Math.min(parent.width - units.dp(24), units.dp(330))
        height: Math.min(parent.height - units.dp(150), units.dp(430))
        radius: units.dp(8)
        color: dlg.theme.bg
        border.color: dlg.theme.divider
        border.width: 1

        Item {
            id: head
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: units.dp(46)

            Text {
                anchors.left: parent.left
                anchors.leftMargin: units.dp(14)
                anchors.verticalCenter: parent.verticalCenter
                text: "导入 TXT"
                color: dlg.theme.text
                font.pixelSize: units.dp(15)
                font.bold: true
            }

            Item {
                id: closeBtn
                anchors.right: parent.right
                anchors.rightMargin: units.dp(6)
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(34)
                height: units.dp(34)

                Icon {
                    anchors.centerIn: parent
                    width: units.dp(18)
                    height: units.dp(18)
                    name: "close"
                    color: dlg.theme.subtext
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: if (!dlg.busy) dlg.closed()
                }
            }

            Item {
                id: reloadBtn
                anchors.right: closeBtn.left
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(34)
                height: units.dp(34)

                Icon {
                    id: reloadIcon
                    anchors.centerIn: parent
                    width: units.dp(18)
                    height: units.dp(18)
                    name: "reload"
                    color: dlg.theme.subtext

                    RotationAnimation on rotation {
                        running: dlg.busy
                        from: 0
                        to: 360
                        duration: 900
                        loops: Animation.Infinite
                    }
                }
                MouseArea {
                    anchors.fill: parent
                    onClicked: if (!dlg.busy) dlg.refreshRequested()
                }
            }

            Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                height: 1
                color: dlg.theme.divider
            }
        }

        ListView {
            id: fileList
            anchors.top: head.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: hint.top
            clip: true
            model: dlg.model

            delegate: Item {
                width: fileList.width
                height: units.dp(56)

                Text {
                    x: units.dp(14)
                    y: units.dp(9)
                    width: Math.max(0, parent.width - units.dp(28))
                    text: model.name
                    color: dlg.theme.text
                    font.pixelSize: units.dp(13)
                    elide: Text.ElideMiddle
                }
                Text {
                    x: units.dp(14)
                    y: units.dp(30)
                    text: dlg.sizeText(model.size) + "  ·  " + dlg.dateText(model.mtime) + " 修改"
                    color: dlg.theme.subtext
                    font.pixelSize: units.dp(10)
                }
                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: dlg.theme.divider
                    opacity: 0.5
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: if (!dlg.busy) dlg.fileChosen(model.path)
                }
            }
        }

        Text {
            id: hint
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            anchors.margins: units.dp(10)
            height: units.dp(28)
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            text: dlg.model && dlg.model.count > 0
                  ? "长按书架里的书可删除"
                  : "未找到 .txt 文件\n把小说放进 文档 或 下载 目录后点刷新"
            color: dlg.theme.subtext
            font.pixelSize: units.dp(10)
            wrapMode: Text.Wrap
            lineHeight: 1.2
        }

        ActivityIndicator {
            anchors.centerIn: parent
            running: dlg.busy
            visible: dlg.busy
        }
    }
}
