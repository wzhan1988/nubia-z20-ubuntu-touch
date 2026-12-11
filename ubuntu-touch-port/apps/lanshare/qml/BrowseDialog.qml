import QtQuick 2.12
import Lomiri.Components 1.3

/* 附件选择：浏览设备上的目录，点文件即发送 */
Rectangle {
    id: dlg
    anchors.fill: parent
    visible: false
    color: "#f5f2f7"
    z: 60

    property var app
    property string peerId: ""
    property string curPath: ""
    property string filter: ""      // "" 全部 | "image" 只看图片
    property bool loading: false

    ListModel { id: rows }

    function openAt(pid) {
        dlg.peerId = pid
        dlg.filter = ""
        dlg.load("")
        dlg.visible = true
    }

    function close() { dlg.visible = false }

    function dirname(p) {
        var i = p.lastIndexOf("/")
        return i <= 0 ? "/" : p.substring(0, i)
    }

    function load(p) {
        dlg.loading = true
        dlg.app.api("GET", "/api/browse?path=" + encodeURIComponent(p)
                    + "&type=" + encodeURIComponent(dlg.filter), null,
                    function(s, d) {
            dlg.loading = false
            if (!d || !d.ok) {
                dlg.app.showToast("读取目录失败")
                return
            }
            dlg.curPath = d.path
            rows.clear()
            var i
            for (i = 0; i < d.dirs.length; i++) {
                rows.append({ kind: "dir", name: d.dirs[i].name, path: d.dirs[i].path,
                              size: 0, mime: "" })
            }
            for (i = 0; i < d.files.length; i++) {
                rows.append({ kind: "file", name: d.files[i].name, path: d.files[i].path,
                              size: d.files[i].size, mime: d.files[i].mime })
            }
        })
    }

    function fmtSize(n) {
        if (n < 1024) return n + " B"
        if (n < 1048576) return (n / 1024).toFixed(0) + " KB"
        if (n < 1073741824) return (n / 1048576).toFixed(1) + " MB"
        return (n / 1073741824).toFixed(2) + " GB"
    }

    function extOf(n) {
        var s = String(n || "")
        var i = s.lastIndexOf(".")
        if (i < 0 || i === s.length - 1) return "FILE"
        var e = s.substring(i + 1).toUpperCase()
        return e.length > 4 ? e.substring(0, 4) : e
    }

    function extColor(n) {
        var e = extOf(n)
        if (e === "PNG" || e === "JPG" || e === "JPEG" || e === "GIF"
                || e === "WEBP" || e === "HEIC" || e === "BMP") return "#2e7d32"
        if (e === "PDF") return "#c62828"
        if (e === "TXT" || e === "MD" || e === "JSON" || e === "LOG"
                || e === "CSV" || e === "XML") return "#1565c0"
        if (e === "ZIP" || e === "RAR" || e === "7Z" || e === "TAR"
                || e === "GZ" || e === "APK") return "#ef6c00"
        if (e === "MP4" || e === "MOV" || e === "MKV" || e === "MP3"
                || e === "WAV" || e === "M4A" || e === "FLAC") return "#6a1b9a"
        return "#772953"
    }

    // ---------------- 顶栏
    Rectangle {
        id: bar
        width: parent.width
        height: units.dp(50)
        color: dlg.app.clr.brandDark
        z: 2

        Row {
            anchors.left: parent.left
            anchors.leftMargin: units.dp(6)
            anchors.verticalCenter: parent.verticalCenter
            spacing: units.dp(2)

            Rectangle {
                width: units.dp(38); height: units.dp(38); radius: width / 2
                color: upArea.pressed ? "#2bffffff" : "transparent"
                Icon {
                    anchors.centerIn: parent
                    width: units.dp(20); height: units.dp(20)
                    name: "back"
                    color: "white"
                }
                MouseArea {
                    id: upArea
                    anchors.fill: parent
                    onClicked: dlg.load(dlg.dirname(dlg.curPath))
                }
            }
        }

        Text {
            anchors.centerIn: parent
            text: "选择文件"
            color: "white"
            font.family: "Ubuntu"
            font.pixelSize: units.dp(16)
            font.bold: true
        }

        Rectangle {
            anchors.right: parent.right
            anchors.rightMargin: units.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            width: units.dp(38); height: units.dp(38); radius: width / 2
            color: closeArea.pressed ? "#2bffffff" : "transparent"
            Icon {
                anchors.centerIn: parent
                width: units.dp(20); height: units.dp(20)
                name: "close"
                color: "white"
            }
            MouseArea {
                id: closeArea
                anchors.fill: parent
                onClicked: dlg.close()
            }
        }
    }

    // ---------------- 快捷入口
    Row {
        id: chips
        anchors.top: bar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: units.dp(12)
        anchors.topMargin: units.dp(10)
        spacing: units.dp(8)

        Repeater {
            model: [
                { label: "图片", path: "/home/phablet/Pictures", type: "image" },
                { label: "下载", path: "/home/phablet/Downloads", type: "" },
                { label: "文档", path: "/home/phablet/Documents", type: "" },
                { label: "主目录", path: "/home/phablet", type: "" }
            ]

            delegate: Rectangle {
                height: units.dp(30)
                width: chipLabel.width + units.dp(22)
                radius: units.dp(15)
                color: (dlg.curPath === modelData.path && dlg.filter === modelData.type)
                       ? dlg.app.clr.brand : "#ffffff"
                border.color: "#e2dbe3"
                border.width: 1

                Text {
                    id: chipLabel
                    anchors.centerIn: parent
                    text: modelData.label
                    color: (dlg.curPath === modelData.path && dlg.filter === modelData.type)
                           ? "white" : dlg.app.clr.text
                    font.pixelSize: units.dp(12)
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: {
                        dlg.filter = modelData.type
                        dlg.load(modelData.path)
                    }
                }
            }
        }
    }

    // ---------------- 当前路径
    Text {
        id: pathLabel
        anchors.top: chips.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.leftMargin: units.dp(14)
        anchors.rightMargin: units.dp(14)
        anchors.topMargin: units.dp(8)
        text: dlg.curPath
        color: dlg.app.clr.sub
        font.pixelSize: units.dp(11)
        elide: Text.ElideLeft
    }

    // ---------------- 文件列表
    ListView {
        id: fileList
        anchors.top: pathLabel.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        anchors.topMargin: units.dp(6)
        clip: true
        model: rows

        delegate: Rectangle {
            width: fileList.width
            height: units.dp(58)
            color: fileArea.pressed ? "#eae3eb" : "transparent"

            Rectangle {
                anchors.bottom: parent.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.leftMargin: units.dp(14)
                height: 1
                color: "#eae5ec"
            }

            Row {
                anchors.fill: parent
                anchors.leftMargin: units.dp(14)
                anchors.rightMargin: units.dp(14)
                spacing: units.dp(12)

                Rectangle {
                        width: units.dp(36); height: units.dp(36)
                        radius: units.dp(8)
                        anchors.verticalCenter: parent.verticalCenter
                        color: model.kind === "dir" ? "#f3e9c9" : "#f1ecf2"

                        Icon {
                            visible: model.kind === "dir"
                            anchors.centerIn: parent
                            width: units.dp(20); height: units.dp(20)
                            name: "folder"
                            color: "#a98520"
                        }

                        Text {
                            visible: model.kind === "file"
                            anchors.centerIn: parent
                            text: dlg.extOf(model.name)
                            color: dlg.extColor(model.name)
                            font.family: "Ubuntu"
                            font.pixelSize: units.dp(9)
                            font.bold: true
                        }
                    }

                Column {
                    width: parent.width - units.dp(52)
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: units.dp(2)

                    Text {
                        text: model.name
                        width: parent.width
                        elide: Text.ElideMiddle
                        color: dlg.app.clr.text
                        font.pixelSize: units.dp(14)
                    }
                    Text {
                        visible: model.kind === "file"
                        text: dlg.fmtSize(model.size)
                        color: dlg.app.clr.sub
                        font.pixelSize: units.dp(11)
                    }
                }
            }

            MouseArea {
                id: fileArea
                anchors.fill: parent
                onClicked: {
                    if (model.kind === "dir") {
                        dlg.load(model.path)
                    } else {
                        dlg.app.sendFile(dlg.peerId, model.path)
                        dlg.close()
                    }
                }
            }
        }
    }

    // 加载中
    Item {
        anchors.centerIn: parent
        width: units.dp(60); height: units.dp(60)
        visible: dlg.loading
        Rectangle {
            anchors.fill: parent
            radius: units.dp(12)
            color: "#ccffffff"
        }
        ActivityIndicator {
            anchors.centerIn: parent
            running: dlg.loading
        }
    }
}
