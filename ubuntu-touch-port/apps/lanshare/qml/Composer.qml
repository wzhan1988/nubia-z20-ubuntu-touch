import QtQuick 2.12
import QtQuick 2.12 as QQ
import Lomiri.Components 1.3

/* 底部输入栏：附件 + 文本 + 发送 */
Item {
    id: composer
    property var app
    property string peerId: ""
    height: units.dp(58)

    signal pickFile()

    Rectangle {
        anchors.fill: parent
        color: "#ffffff"

        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: 1
            color: composer.app.clr.line
        }
    }

    Row {
        anchors.fill: parent
        anchors.leftMargin: units.dp(8)
        anchors.rightMargin: units.dp(8)
        spacing: units.dp(6)

        // 附件
        Rectangle {
            width: units.dp(40); height: units.dp(40)
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            color: attachArea.pressed ? "#efe7f0" : "#f4eef5"

            Icon {
                anchors.centerIn: parent
                width: units.dp(21); height: units.dp(21)
                name: "attachment"
                color: composer.app.clr.brand
            }

            MouseArea {
                id: attachArea
                anchors.fill: parent
                onClicked: composer.pickFile()
            }
        }

        // 输入框：底色与 Lomiri TextField 的自带底色一致（都是白），圆角处才不会露出异色
        Rectangle {
            width: parent.width - units.dp(40) * 2 - units.dp(18)
            height: units.dp(40)
            radius: units.dp(20)
            anchors.verticalCenter: parent.verticalCenter
            color: "#ffffff"

            TextField {
                id: input
                anchors.fill: parent
                anchors.leftMargin: units.dp(12)
                anchors.rightMargin: units.dp(12)
                placeholderText: "发消息…"
                font.pixelSize: units.dp(15)
                hasClearButton: false
                onAccepted: composer.doSend()
            }

            // 边框画在最上层，否则会被 TextField 的背景盖掉
            Rectangle {
                anchors.fill: parent
                color: "transparent"
                radius: parent.radius
                border.color: input.activeFocus ? composer.app.clr.brand : "#e6e1e8"
                border.width: input.activeFocus ? 2 : 1
            }
        }

        // 发送
        Rectangle {
            width: units.dp(40); height: units.dp(40)
            radius: width / 2
            anchors.verticalCenter: parent.verticalCenter
            color: input.text.trim().length > 0 ? composer.app.clr.brand : "#e9e4ea"

            Icon {
                anchors.centerIn: parent
                width: units.dp(20); height: units.dp(20)
                name: "send"
                color: input.text.trim().length > 0 ? "white" : "#b3acb4"
            }

            MouseArea {
                anchors.fill: parent
                onClicked: composer.doSend()
            }
        }
    }

    function doSend() {
        var t = input.text
        if (!t.trim()) return
        composer.app.sendText(composer.peerId, t)
        input.text = ""
        input.forceActiveFocus()
    }
}
