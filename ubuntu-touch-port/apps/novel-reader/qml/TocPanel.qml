import QtQuick 2.12
import Lomiri.Components 1.3

// 目录抽屉：书名 + 章节列表
Item {
    id: tocPanel
    property var theme
    property var model
    property int currentIndex: -1
    property string bookTitle: ""
    property int chapterCount: 0
    signal chapterSelected(int chapterIndex)

    Rectangle {
        anchors.fill: parent
        color: tocPanel.theme.panel
    }

    Text {
        id: bookTitleText
        x: units.dp(16)
        y: units.dp(16)
        width: Math.max(0, parent.width - units.dp(32))
        text: tocPanel.bookTitle
        color: tocPanel.theme.text
        font.pixelSize: units.dp(14)
        font.bold: true
        wrapMode: Text.Wrap
        maximumLineCount: 2
        elide: Text.ElideRight
        lineHeight: 1.2
    }

    Text {
        id: countText
        x: units.dp(16)
        anchors.top: bookTitleText.bottom
        anchors.topMargin: units.dp(4)
        text: tocPanel.chapterCount > 0 ? ("共 " + tocPanel.chapterCount + " 章") : " "
        color: tocPanel.theme.subtext
        font.pixelSize: units.dp(11)
    }

    ListView {
        id: list
        anchors.top: countText.bottom
        anchors.topMargin: units.dp(10)
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom
        clip: true
        model: tocPanel.model

        delegate: Item {
            width: list.width
            height: units.dp(46)

            Rectangle {
                anchors.fill: parent
                color: index === tocPanel.currentIndex ? tocPanel.theme.panelAlt : "transparent"
            }
            Rectangle {
                visible: index === tocPanel.currentIndex
                width: units.dp(2)
                height: parent.height - units.dp(12)
                anchors.left: parent.left
                anchors.verticalCenter: parent.verticalCenter
                color: tocPanel.theme.accent
            }

            Text {
                x: units.dp(16)
                width: Math.max(0, parent.width - units.dp(26))
                anchors.verticalCenter: parent.verticalCenter
                text: model.title
                color: index === tocPanel.currentIndex ? tocPanel.theme.accent : tocPanel.theme.text
                font.pixelSize: units.dp(13)
                wrapMode: Text.Wrap
                maximumLineCount: 2
                elide: Text.ElideRight
                lineHeight: 1.15
            }

            MouseArea {
                anchors.fill: parent
                onClicked: tocPanel.chapterSelected(index)
            }
        }
    }

    function scrollToCurrent() {
        if (tocPanel.currentIndex >= 0)
            list.positionViewAtIndex(tocPanel.currentIndex, ListView.Contain)
    }
}
