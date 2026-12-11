import QtQuick 2.12
import Lomiri.Components 1.3

/* 配对弹层：输入对方设备上显示的 4 位配对码 */
Rectangle {
    id: dlg
    anchors.fill: parent
    color: "#99000000"
    visible: false
    z: 50

    property var app
    property string peerId: ""
    property string peerName: ""

    function open() {
        field.text = ""
        visible = true
        field.forceActiveFocus()
    }
    function close() {
        visible = false
        Qt.inputMethod.hide()
    }

    MouseArea {
        anchors.fill: parent
        onClicked: dlg.close()
    }

    Rectangle {
        id: card
        width: Math.min(parent.width - units.dp(40), units.dp(320))
        height: inner.height + units.dp(36)
        anchors.centerIn: parent
        radius: units.dp(14)
        color: "#ffffff"

        MouseArea { anchors.fill: parent }   // 挡住穿透

        Column {
            id: inner
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            anchors.margins: units.dp(18)
            spacing: units.dp(12)

            Text {
                text: "与「" + dlg.peerName + "」配对"
                color: dlg.app.clr.text
                font.family: "Ubuntu"
                font.pixelSize: units.dp(16)
                font.bold: true
                width: parent.width
                wrapMode: Text.WordWrap
            }

            Text {
                text: "在对方设备的「互传」首页查看我的配对码，输入下面 4 位数字即可。只需配对一次。"
                color: dlg.app.clr.sub
                font.pixelSize: units.dp(12)
                width: parent.width
                wrapMode: Text.WordWrap
            }

            Rectangle {
                width: parent.width
                height: units.dp(54)
                radius: units.dp(10)
                color: "#f7f3f8"
                border.color: field.activeFocus ? dlg.app.clr.brand : "#e2dbe3"
                border.width: field.activeFocus ? 2 : 1

                TextField {
                    id: field
                    anchors.fill: parent
                    anchors.margins: units.dp(6)
                    placeholderText: "4 位数字"
                    inputMethodHints: Qt.ImhDigitsOnly
                    maximumLength: 4
                    horizontalAlignment: TextInput.AlignHCenter
                    font.pixelSize: units.dp(22)
                    font.letterSpacing: units.dp(6)
                    onAccepted: dlg.confirm()
                }
            }

            Row {
                width: parent.width
                spacing: units.dp(10)
                layoutDirection: Qt.RightToLeft

                Rectangle {
                    width: units.dp(96); height: units.dp(38); radius: units.dp(19)
                    color: dlg.app.clr.brand
                    opacity: (field.text.length === 4 && !dlg.app.busy) ? 1 : 0.45

                    Text {
                        anchors.centerIn: parent
                        text: "配对"
                        color: "white"
                        font.family: "Ubuntu"
                        font.pixelSize: units.dp(14)
                        font.bold: true
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: dlg.confirm()
                    }
                }

                Rectangle {
                    width: units.dp(84); height: units.dp(38); radius: units.dp(19)
                    color: "#f0edf1"
                    Text {
                        anchors.centerIn: parent
                        text: "取消"
                        color: dlg.app.clr.text
                        font.pixelSize: units.dp(14)
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: dlg.close()
                    }
                }
            }
        }
    }

    function confirm() {
        if (field.text.length !== 4) return
        dlg.app.busy = true
        dlg.app.pairPeer(dlg.peerId, field.text, function(ok) {
            dlg.app.busy = false
            if (ok) {
                dlg.close()
                dlg.app.goPage("chat")
            }
        })
    }
}
