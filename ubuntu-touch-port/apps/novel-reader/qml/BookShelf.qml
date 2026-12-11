import QtQuick 2.12
import Lomiri.Components 1.3

// 书架抽屉：横向卡片（封面 + 书名 + 进度）
Item {
    id: shelf
    property var theme
    property var model
    property string currentId: ""
    signal bookActivated(string bookId)
    signal bookLongPressed(string bookId)

    function coverColor(title) {
        var palette = ["#a5673f", "#7d8f69", "#6d7f99", "#9c6b7a",
                       "#8a7a52", "#5f7d7a", "#8d5c66"]
        var h = 0
        for (var i = 0; i < title.length; i++)
            h = (h * 31 + title.charCodeAt(i)) % 9973
        return palette[h % palette.length]
    }

    Rectangle {
        anchors.fill: parent
        color: shelf.theme.panel
    }

    Text {
        id: caption
        x: units.dp(16)
        y: units.dp(16)
        text: "书架"
        color: shelf.theme.subtext
        font.pixelSize: units.dp(12)
    }

    Text {
        id: countHint
        anchors.right: parent.right
        anchors.rightMargin: units.dp(16)
        y: units.dp(16)
        text: (shelf.model ? shelf.model.count : 0) + " 本"
        color: shelf.theme.subtext
        font.pixelSize: units.dp(11)
    }

    Text {
        visible: !shelf.model || shelf.model.count === 0
        anchors.centerIn: parent
        width: Math.max(0, parent.width - units.dp(40))
        wrapMode: Text.Wrap
        horizontalAlignment: Text.AlignHCenter
        lineHeight: 1.6
        text: "暂无书籍\n点右上 ＋ 导入 TXT\n或点 🔍 导入书源在线搜索"
        color: shelf.theme.subtext
        font.pixelSize: units.dp(12)
    }

    ListView {
        id: list
        anchors.top: caption.bottom
        anchors.topMargin: units.dp(10)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        spacing: units.dp(2)
        model: shelf.model

        delegate: Item {
            width: list.width
            height: units.dp(76)

            Rectangle {
                anchors.fill: parent
                anchors.margins: units.dp(4)
                radius: units.dp(5)
                color: model.id === shelf.currentId ? shelf.theme.panelAlt : "transparent"
            }
            Rectangle {
                visible: model.id === shelf.currentId
                width: units.dp(2)
                height: parent.height - units.dp(20)
                anchors.left: parent.left
                anchors.leftMargin: units.dp(2)
                anchors.verticalCenter: parent.verticalCenter
                radius: 1
                color: shelf.theme.accent
            }

            Rectangle {
                id: cover
                x: units.dp(16)
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(38)
                height: units.dp(52)
                radius: units.dp(2)
                color: shelf.coverColor(model.title)

                Text {
                    anchors.centerIn: parent
                    text: model.title.length > 0 ? model.title.charAt(0) : "书"
                    color: "#f7f0e2"
                    font.pixelSize: units.dp(20)
                    font.bold: true
                }
            }

            Text {
                id: titleText
                anchors.left: cover.right
                anchors.leftMargin: units.dp(12)
                anchors.right: parent.right
                anchors.rightMargin: units.dp(16)
                y: units.dp(16)
                text: model.title
                color: shelf.theme.text
                font.pixelSize: units.dp(14)
                elide: Text.ElideRight
            }

            Text {
                anchors.left: titleText.left
                anchors.right: titleText.right
                anchors.top: titleText.bottom
                anchors.topMargin: units.dp(4)
                text: {
                    var parts = []
                    if (model.author) parts.push(model.author)
                    parts.push(model.chapters + " 章")
                    var total = Math.max(1, model.chapters)
                    var p = (model.chapter + model.percent) / total
                    parts.push(Math.round(Math.min(1, p) * 100) + "%")
                    return parts.join("  ·  ")
                }
                color: shelf.theme.subtext
                font.pixelSize: units.dp(10)
                elide: Text.ElideRight
            }

            Rectangle {
                anchors.left: titleText.left
                anchors.right: titleText.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: units.dp(12)
                height: units.dp(2)
                radius: 1
                color: Qt.rgba(0.5, 0.45, 0.35, 0.22)

                Rectangle {
                    height: parent.height
                    radius: 1
                    color: shelf.theme.accent
                    width: {
                        var total = Math.max(1, model.chapters)
                        var p = (model.chapter + model.percent) / total
                        return parent.width * Math.max(0, Math.min(1, p))
                    }
                }
            }

            MouseArea {
                anchors.fill: parent
                onClicked: shelf.bookActivated(model.id)
                onPressAndHold: shelf.bookLongPressed(model.id)
            }
        }
    }
}
