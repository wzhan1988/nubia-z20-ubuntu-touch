import QtQuick 2.12
import Lomiri.Components 1.3

/* 设置页：设备名、配对码、收件目录、清空记录 */
Item {
    id: page
    property var app

    Flickable {
        anchors.fill: parent
        contentHeight: col.height + units.dp(30)
        clip: true

        Column {
            id: col
            width: parent.width
            topPadding: units.dp(14)
            spacing: units.dp(12)

            // 分组标题
            Text {
                x: units.dp(16)
                text: "本机"
                color: page.app.clr.sub
                font.pixelSize: units.dp(12)
                font.bold: true
            }

            Rectangle {
                width: parent.width - units.dp(28)
                anchors.horizontalCenter: parent.horizontalCenter
                height: form.height + units.dp(28)
                radius: units.dp(12)
                color: page.app.clr.card
                border.color: page.app.clr.line

                Column {
                    id: form
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: units.dp(14)
                    spacing: units.dp(14)

                    Column {
                        width: parent.width
                        spacing: units.dp(6)
                        Text {
                            text: "设备名称"
                            color: page.app.clr.text
                            font.pixelSize: units.dp(13)
                        }
                        Rectangle {
                            width: parent.width
                            height: units.dp(42)
                            radius: units.dp(8)
                            color: "#f6f3f7"
                            border.color: nameField.activeFocus ? page.app.clr.brand : "#e4dfe6"
                            border.width: 1

                            TextField {
                                id: nameField
                                anchors.fill: parent
                                anchors.margins: units.dp(4)
                                placeholderText: "这台设备在网络里的名字"
                                maximumLength: 32
                                font.pixelSize: units.dp(14)
                            }
                        }
                    }

                    Column {
                        width: parent.width
                        spacing: units.dp(6)
                        Text {
                            text: "配对码（4 位数字，对方首次连接时要输入）"
                            color: page.app.clr.text
                            font.pixelSize: units.dp(13)
                            width: parent.width
                            wrapMode: Text.WordWrap
                        }
                        Rectangle {
                            width: units.dp(120)
                            height: units.dp(42)
                            radius: units.dp(8)
                            color: "#f6f3f7"
                            border.color: pinField.activeFocus ? page.app.clr.brand : "#e4dfe6"
                            border.width: 1

                            TextField {
                                id: pinField
                                anchors.fill: parent
                                anchors.margins: units.dp(4)
                                inputMethodHints: Qt.ImhDigitsOnly
                                maximumLength: 4
                                horizontalAlignment: TextInput.AlignHCenter
                                font.pixelSize: units.dp(20)
                                font.letterSpacing: units.dp(4)
                            }
                        }
                    }

                    Rectangle {
                        width: units.dp(120); height: units.dp(38)
                        radius: units.dp(19)
                        color: page.app.clr.brand
                        Text {
                            anchors.centerIn: parent
                            text: "保存"
                            color: "white"
                            font.pixelSize: units.dp(14)
                            font.bold: true
                        }
                        MouseArea {
                            anchors.fill: parent
                            onClicked: page.app.saveSettings(nameField.text, pinField.text)
                        }
                    }
                }
            }

            Text {
                x: units.dp(16)
                text: "传输"
                color: page.app.clr.sub
                font.pixelSize: units.dp(12)
                font.bold: true
            }

            Rectangle {
                width: parent.width - units.dp(28)
                anchors.horizontalCenter: parent.horizontalCenter
                height: info.height + units.dp(28)
                radius: units.dp(12)
                color: page.app.clr.card
                border.color: page.app.clr.line

                Column {
                    id: info
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: units.dp(14)
                    spacing: units.dp(10)

                    Row {
                        width: parent.width
                        spacing: units.dp(8)
                        Text {
                            text: "收到的文件"
                            color: page.app.clr.text
                            font.pixelSize: units.dp(13)
                            width: units.dp(80)
                        }
                        Text {
                            text: page.app.me.inbox || "~/Downloads/lanshare"
                            color: page.app.clr.sub
                            font.pixelSize: units.dp(12)
                            width: parent.width - units.dp(90)
                            elide: Text.ElideMiddle
                            wrapMode: Text.Wrap
                        }
                    }

                    Row {
                        width: parent.width
                        spacing: units.dp(8)
                        Text {
                            text: "本机地址"
                            color: page.app.clr.text
                            font.pixelSize: units.dp(13)
                            width: units.dp(80)
                        }
                        Text {
                            text: (page.app.me.ip || "-") + " : " + (page.app.me.port || "-")
                            color: page.app.clr.sub
                            font.pixelSize: units.dp(12)
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: page.app.clr.line
                    }

                    Rectangle {
                        width: units.dp(120); height: units.dp(36)
                        radius: units.dp(18)
                        color: clearArea.pressed ? "#fadfe3" : "#fdf0f1"
                        border.color: "#f3ccd1"

                        Text {
                            anchors.centerIn: parent
                            text: "清空传输记录"
                            color: page.app.clr.danger
                            font.pixelSize: units.dp(12)
                        }
                        MouseArea {
                            id: clearArea
                            anchors.fill: parent
                            onClicked: page.app.clearHistory()
                        }
                    }
                }
            }

            Text {
                x: units.dp(16)
                width: parent.width - units.dp(32)
                text: "互传 1.0.0 · 协议 lanshare v1\n"
                      + "同一 WiFi 下自动发现，无需服务器；文件点对点直传，不经过云端。"
                color: "#a8a2aa"
                font.pixelSize: units.dp(11)
                wrapMode: Text.WordWrap
                lineHeight: 1.3
            }

            Item { width: 1; height: units.dp(10) }
        }
    }

    Binding {
        target: nameField
        property: "text"
        value: page.app.me.name || ""
        when: !nameField.activeFocus
    }

    Binding {
        target: pinField
        property: "text"
        value: page.app.me.pin || ""
        when: !pinField.activeFocus
    }
}
