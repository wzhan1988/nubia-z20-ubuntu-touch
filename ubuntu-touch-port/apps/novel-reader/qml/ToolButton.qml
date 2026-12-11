import QtQuick 2.12
import Lomiri.Components 1.3

// 工具栏按钮：图标或文字二选一，active 时用强调色高亮
Item {
    id: btn
    property var theme
    property string iconName: ""
    property string label: ""
    property bool active: false
    signal clicked()

    width: units.dp(38)
    height: units.dp(38)

    Rectangle {
        anchors.fill: parent
        radius: units.dp(6)
        color: btn.active ? Qt.rgba(0.56, 0.37, 0.19, 0.18)
                          : (mouse.pressed ? Qt.rgba(0, 0, 0, 0.08) : "transparent")
    }

    Icon {
        visible: btn.iconName.length > 0
        anchors.centerIn: parent
        width: units.dp(20)
        height: units.dp(20)
        name: btn.iconName
        color: btn.active ? btn.theme.accent : btn.theme.subtext
    }

    Text {
        visible: btn.label.length > 0
        anchors.centerIn: parent
        text: btn.label
        color: btn.active ? btn.theme.accent : btn.theme.text
        font.pixelSize: units.dp(14)
        font.bold: true
    }

    MouseArea {
        id: mouse
        anchors.fill: parent
        onClicked: btn.clicked()
    }
}
