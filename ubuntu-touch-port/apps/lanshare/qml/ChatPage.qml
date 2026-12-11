import QtQuick 2.12
import QtQuick 2.12 as QQ
import Lomiri.Components 1.3

/* 会话页：消息流（文本 / 图片 / 文件）+ 输入栏 + 图片全屏预览 */
Item {
    id: chat
    property var app
    property string peerId: ""

    readonly property real maxBubble: width * 0.74

    ListModel { id: chatModel }

    Connections {
        target: chat.app ? chat.app.msgList : null
        onCountChanged: chat.rebuild(false)
        onDataChanged: chat.rebuild(false)
    }

    onPeerIdChanged: rebuild(true)

    function fileUrl(p) {
        if (!p) return ""
        if (p.charAt(0) !== "/") return p
        var parts = p.split("/")
        for (var i = 0; i < parts.length; i++) parts[i] = encodeURIComponent(parts[i])
        return "file://" + parts.join("/")
    }

    function fmtSize(n) {
        if (n < 1024) return n + " B"
        if (n < 1048576) return (n / 1024).toFixed(0) + " KB"
        if (n < 1073741824) return (n / 1048576).toFixed(1) + " MB"
        return (n / 1073741824).toFixed(2) + " GB"
    }

    function fmtTime(ts) {
        if (!ts) return ""
        var d = new Date(ts)
        var h = d.getHours(), m = d.getMinutes()
        return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
    }

    function isImage(m) {
        return m.kind === "file" && String(m.fmime).indexOf("image/") === 0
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

    function rebuild(forceBottom) {
        if (!chat.app) return
        var atBottom = forceBottom
        if (!atBottom) atBottom = (list.contentHeight - (list.contentY + list.height)) < units.dp(60)
        chatModel.clear()
        var ms = chat.app.msgList
        for (var i = 0; i < ms.count; i++) {
            var m = ms.get(i)
            if (m.peerId === chat.peerId) chatModel.append(m)
        }
        if (atBottom) Qt.callLater(function() { list.positionViewAtEnd() })
    }

    property string previewSource: ""
    property string previewName: ""

    // 长按菜单 / 文字选择状态
    property int menuSeq: -1
    property string menuText: ""
    property string menuPath: ""
    property bool menuIsText: false
    property int selectSeq: -1

    function openMenu(seq, text, path, isText) {
        chat.menuSeq = seq
        chat.menuText = text || ""
        chat.menuPath = path || ""
        chat.menuIsText = isText
    }

    function closeMenu() {
        chat.menuSeq = -1
    }

    function copyAll() {
        if (chat.menuText.length === 0) return
        clipHelper.put(chat.menuText)
        chat.closeMenu()
        chat.app.showToast("已复制")
    }

    function copyPath() {
        if (chat.menuPath.length === 0) return
        clipHelper.put(chat.menuPath)
        chat.closeMenu()
        chat.app.showToast("已复制路径")
    }

    function startSelect() {
        chat.selectSeq = chat.menuSeq
        chat.closeMenu()
    }

    function endSelect() {
        chat.selectSeq = -1
    }

    Item {
        id: listArea
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: composer.top

        ListView {
            id: list
            anchors.fill: parent
            clip: true
            topMargin: units.dp(10)
            bottomMargin: units.dp(10)
            spacing: units.dp(4)
            model: chatModel
            boundsBehavior: Flickable.StopAtBounds

            delegate: Item {
                id: row
                width: list.width
                height: stack.height

                Column {
                    id: stack
                    width: parent.width
                    spacing: units.dp(3)

                    // ---------- 气泡行
                    Row {
                        id: line1
                        width: parent.width
                        layoutDirection: model.dir === "out" ? Qt.RightToLeft : Qt.LeftToRight

                        Item { width: units.dp(12); height: 1 }

                        // 文本
                        Rectangle {
                            visible: model.kind === "text"
                            width: txt.width + units.dp(26)
                            height: txt.height + units.dp(16)
                            radius: units.dp(15)
                            color: model.dir === "out" ? chat.app.clr.bubbleOut : chat.app.clr.card
                            border.color: model.dir === "out" ? "transparent" : chat.app.clr.line
                            border.width: model.dir === "out" ? 0 : 1

                            // 本机 Qt 的 Text 没有 selectByMouse，用只读 TextEdit 才能拖选
                            QQ.TextEdit {
                                id: txt
                                x: units.dp(13)
                                y: units.dp(8)
                                text: model.text
                                readOnly: true
                                selectByMouse: chat.selectSeq === model.seq
                                enabled: chat.selectSeq === model.seq
                                activeFocusOnPress: false
                                color: model.dir === "out" ? "white" : chat.app.clr.text
                                font.family: "Ubuntu"
                                font.pixelSize: units.dp(15)
                                wrapMode: TextEdit.Wrap
                                padding: 0
                                width: Math.min(chat.maxBubble, txtMetrics.width + units.dp(4))
                                height: Math.max(contentHeight, units.dp(20))
                            }

                            TextMetrics {
                                id: txtMetrics
                                font: txt.font
                                text: model.text
                            }

                            TapHandler {
                                acceptedButtons: Qt.LeftButton
                                longPressThreshold: 0.45
                                enabled: chat.selectSeq !== model.seq
                                onLongPressed: chat.openMenu(model.seq, model.text, "", true)
                            }

                            Connections {
                                target: chat
                                onSelectSeqChanged: {
                                    if (chat.selectSeq === model.seq) {
                                        // 等 enabled/selectByMouse 生效后再全选，否则选中为空
                                        Qt.callLater(function() {
                                            txt.selectAll()
                                            txt.forceActiveFocus()
                                        })
                                    }
                                }
                            }
                        }

                        // 图片
                        Rectangle {
                            id: picBox
                            visible: chat.isImage(model)
                            readonly property real maxPx: units.dp(196)
                            readonly property real iw: (pic.status === Image.Ready
                                                        && pic.implicitWidth > 0)
                                                       ? pic.implicitWidth : maxPx
                            readonly property real ih: (pic.status === Image.Ready
                                                        && pic.implicitHeight > 0)
                                                       ? pic.implicitHeight : maxPx
                            readonly property real fitScale: Math.min(1, maxPx / Math.max(iw, ih))
                            width: Math.max(units.dp(96), iw * fitScale)
                            height: Math.max(units.dp(96), ih * fitScale)
                            radius: units.dp(15)
                            color: model.dir === "out" ? "#5d1f42" : "#eee9ef"
                            border.color: model.dir === "out" ? "transparent" : chat.app.clr.line
                            border.width: model.dir === "out" ? 0 : 1

                            Image {
                                id: pic
                                anchors.fill: parent
                                anchors.margins: units.dp(3)
                                source: chat.isImage(model) ? chat.fileUrl(model.fpath) : ""
                                fillMode: Image.PreserveAspectFit
                                asynchronous: true
                                sourceSize.width: 760
                                smooth: true
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    chat.previewSource = pic.source
                                    chat.previewName = model.fname
                                }
                            }
                        }

                        // 普通文件
                        Rectangle {
                            visible: model.kind === "file" && !chat.isImage(model)
                            width: units.dp(252)
                            height: units.dp(64)
                            radius: units.dp(13)
                            color: model.dir === "out" ? chat.app.clr.bubbleOut : chat.app.clr.card
                            border.color: model.dir === "out" ? "transparent" : chat.app.clr.line
                            border.width: model.dir === "out" ? 0 : 1

                            Row {
                                anchors.fill: parent
                                anchors.leftMargin: units.dp(12)
                                anchors.rightMargin: units.dp(10)
                                spacing: units.dp(10)

                                Rectangle {
                                    width: units.dp(36); height: units.dp(44)
                                    radius: units.dp(6)
                                    anchors.verticalCenter: parent.verticalCenter
                                    color: model.dir === "out" ? "#33ffffff" : "#f1ecf2"

                                    Text {
                                        anchors.centerIn: parent
                                        text: chat.extOf(model.fname)
                                        color: model.dir === "out" ? "white"
                                                                   : chat.extColor(model.fname)
                                        font.family: "Ubuntu"
                                        font.pixelSize: units.dp(9)
                                        font.bold: true
                                    }
                                }

                                Column {
                                    width: parent.width - units.dp(58)
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: units.dp(2)

                                    Text {
                                        text: model.fname
                                        width: parent.width
                                        elide: Text.ElideMiddle
                                        color: model.dir === "out" ? "white" : chat.app.clr.text
                                        font.pixelSize: units.dp(13)
                                        font.bold: true
                                    }
                                    Text {
                                        text: chat.fmtSize(model.fsize)
                                              + (model.state === "pending" ? " · 发送中…"
                                                 : model.state === "failed" ? " · 发送失败" : "")
                                        color: model.dir === "out" ? "#e8d3e2" : chat.app.clr.sub
                                        font.pixelSize: units.dp(11)
                                    }
                                }
                            }

                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    if (model.dir === "in") chat.app.openFile(model.mid)
                                }
                                onPressAndHold: chat.openMenu(model.seq, "", model.fpath, false)
                            }
                        }

                        Item { width: units.dp(12); height: 1 }
                    }

                    // ---------- 选择工具条
                    Row {
                        visible: chat.selectSeq === model.seq
                        width: parent.width
                        layoutDirection: model.dir === "out" ? Qt.RightToLeft : Qt.LeftToRight
                        spacing: units.dp(8)

                        Item { width: units.dp(12); height: 1 }

                        Rectangle {
                            width: units.dp(86); height: units.dp(30)
                            radius: units.dp(15)
                            color: chat.app.clr.brand

                            Text {
                                anchors.centerIn: parent
                                text: "复制选中"
                                color: "white"
                                font.pixelSize: units.dp(12)
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: {
                                    if (!txt.selectedText) {
                                        chat.app.showToast("先拖动选择要复制的文字")
                                        return
                                    }
                                    txt.copy()
                                    chat.app.showToast("已复制")
                                    chat.endSelect()
                                }
                            }
                        }

                        Rectangle {
                            width: units.dp(56); height: units.dp(30)
                            radius: units.dp(15)
                            color: "#efebf0"

                            Text {
                                anchors.centerIn: parent
                                text: "取消"
                                color: chat.app.clr.text
                                font.pixelSize: units.dp(12)
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: chat.endSelect()
                            }
                        }

                        Item { width: units.dp(12); height: 1 }
                    }

                    // ---------- 时间行
                    Row {
                        width: parent.width
                        layoutDirection: model.dir === "out" ? Qt.RightToLeft : Qt.LeftToRight

                        Item { width: units.dp(16); height: 1 }
                        Text {
                            text: chat.fmtTime(model.ts)
                                  + (model.state === "failed" ? " · 未送达" : "")
                            color: model.state === "failed" ? chat.app.clr.danger : "#a8a2aa"
                            font.pixelSize: units.dp(10)
                        }
                        Item { width: units.dp(16); height: 1 }
                    }
                }
            }

            // 空态
            Column {
                anchors.centerIn: parent
                visible: chatModel.count === 0
                spacing: units.dp(8)
                width: parent.width - units.dp(80)
                Icon {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: units.dp(40); height: units.dp(40)
                    name: "message"
                    color: "#cec5cf"
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    text: "还没有消息"
                    color: chat.app.clr.sub
                    font.pixelSize: units.dp(13)
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: parent.width
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    text: "发文字、图片或任意文件，对方会直接收到"
                    color: "#a8a2aa"
                    font.pixelSize: units.dp(11)
                }
            }
        }
    }

    Composer {
        id: composer
        app: chat.app
        peerId: chat.peerId
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        onPickFile: browse.openAt(chat.peerId)
    }

    BrowseDialog {
        id: browse
        app: chat.app
    }

    // ---------------- 长按菜单
    Rectangle {
        id: sheet
        anchors.fill: parent
        visible: chat.menuSeq >= 0
        color: "#66000000"
        z: 45

        MouseArea {
            anchors.fill: parent
            onClicked: chat.closeMenu()
        }

        Rectangle {
            id: sheetCard
            width: parent.width - units.dp(48)
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottom: parent.bottom
            anchors.bottomMargin: units.dp(96)
            height: sheetCol.height
            radius: units.dp(14)
            color: "#ffffff"
            clip: true

            MouseArea { anchors.fill: parent }   // 挡住背景点击

            Column {
                id: sheetCol
                width: parent.width

                Item {
                    visible: chat.menuIsText
                    width: parent.width
                    height: units.dp(50)
                    Text {
                        anchors.centerIn: parent
                        text: "复制全文"
                        color: chat.app.clr.text
                        font.pixelSize: units.dp(15)
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width - units.dp(28)
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 1
                        color: "#efebf0"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: chat.copyAll()
                    }
                }

                Item {
                    visible: chat.menuIsText
                    width: parent.width
                    height: units.dp(50)
                    Text {
                        anchors.centerIn: parent
                        text: "选择文字"
                        color: chat.app.clr.text
                        font.pixelSize: units.dp(15)
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width - units.dp(28)
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 1
                        color: "#efebf0"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: chat.startSelect()
                    }
                }

                Item {
                    visible: !chat.menuIsText
                    width: parent.width
                    height: units.dp(50)
                    Text {
                        anchors.centerIn: parent
                        text: "复制文件路径"
                        color: chat.app.clr.text
                        font.pixelSize: units.dp(15)
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width - units.dp(28)
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: 1
                        color: "#efebf0"
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: chat.copyPath()
                    }
                }

                Item {
                    width: parent.width
                    height: units.dp(50)
                    Text {
                        anchors.centerIn: parent
                        text: "取消"
                        color: chat.app.clr.text
                        font.pixelSize: units.dp(15)
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: chat.closeMenu()
                    }
                }
            }
        }
    }

    // 剪贴板中转：只有 TextEdit 能通过 selectAll()+copy() 写入系统剪贴板
    QQ.TextEdit {
        id: clipHelper
        width: 1
        height: 1
        opacity: 0
        enabled: false
        readOnly: true

        function put(s) {
            clipHelper.text = s
            clipHelper.selectAll()
            clipHelper.copy()
            clipHelper.deselect()
            clipHelper.text = ""
        }
    }

    // 图片全屏预览
    Rectangle {
        anchors.fill: parent
        visible: chat.previewSource !== ""
        color: "#000000"
        z: 40

        Image {
            anchors.fill: parent
            anchors.margins: units.dp(6)
            source: chat.previewSource
            fillMode: Image.PreserveAspectFit
            asynchronous: true
        }

        Icon {
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.margins: units.dp(14)
            width: units.dp(26); height: units.dp(26)
            name: "close"
            color: "white"
        }

        MouseArea {
            anchors.fill: parent
            onClicked: chat.previewSource = ""
        }

        Text {
            anchors.bottom: parent.bottom
            anchors.horizontalCenter: parent.horizontalCenter
            anchors.bottomMargin: units.dp(18)
            text: chat.previewName
            color: "#dddddd"
            font.pixelSize: units.dp(12)
        }
    }
}
