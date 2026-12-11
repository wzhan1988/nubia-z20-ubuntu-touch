import QtQuick 2.12
import Lomiri.Components 1.3

/* 设备页：本机信息（名称 / IP / 配对码）+ 附近设备列表 */
Item {
    id: page
    property var app

    function seenText(p) {
        if (p.seenAgo < 8) return "在线"
        if (p.seenAgo < 90) return p.seenAgo + " 秒前"
        if (p.seenAgo < 5400) return Math.round(p.seenAgo / 60) + " 分钟前"
        return Math.round(p.seenAgo / 3600) + " 小时前"
    }

    Flickable {
        anchors.fill: parent
        contentHeight: col.height + units.dp(24)
        clip: true

        Column {
            id: col
            width: parent.width
            topPadding: units.dp(12)
            spacing: units.dp(14)

            // ---------------- 本机卡片
            Rectangle {
                width: parent.width - units.dp(24)
                anchors.horizontalCenter: parent.horizontalCenter
                height: myCol.height + units.dp(24)
                radius: units.dp(12)
                color: page.app.clr.card
                border.color: page.app.clr.line
                border.width: 1

                Column {
                    id: myCol
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: units.dp(14)
                    spacing: units.dp(10)

                    Row {
                        width: parent.width
                        spacing: units.dp(12)

                        Rectangle {
                            width: units.dp(46); height: units.dp(46)
                            radius: width / 2
                            color: page.app.clr.brand
                            Icon {
                                anchors.centerIn: parent
                                width: units.dp(26); height: units.dp(26)
                                name: "phone"
                                color: "white"
                            }
                        }

                        Column {
                            width: parent.width - units.dp(58)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: units.dp(2)

                            Text {
                                text: page.app.me.name || "我的设备"
                                color: page.app.clr.text
                                font.family: "Ubuntu"
                                font.pixelSize: units.dp(16)
                                font.bold: true
                                elide: Text.ElideRight
                                width: parent.width
                            }
                            Text {
                                text: (page.app.me.ip || "0.0.0.0") + " · 端口 "
                                      + (page.app.me.port || "-")
                                color: page.app.clr.sub
                                font.pixelSize: units.dp(12)
                                elide: Text.ElideRight
                                width: parent.width
                            }
                        }
                    }

                    Rectangle {
                        width: parent.width
                        height: 1
                        color: page.app.clr.line
                    }

                    Row {
                        width: parent.width
                        spacing: units.dp(8)

                        Column {
                            width: parent.width - pinBox.width - units.dp(8)
                            spacing: units.dp(2)
                            anchors.verticalCenter: parent.verticalCenter
                            Text {
                                text: "我的配对码"
                                color: page.app.clr.sub
                                font.pixelSize: units.dp(12)
                            }
                            Text {
                                text: "对方连接本机时输入这 4 位数字"
                                color: page.app.clr.text
                                font.pixelSize: units.dp(12)
                                width: parent.width
                                wrapMode: Text.WordWrap
                            }
                        }

                        Rectangle {
                            id: pinBox
                            width: units.dp(96)
                            height: units.dp(42)
                            radius: units.dp(8)
                            color: "#f3eaf3"
                            border.color: "#dcc9dc"

                            Text {
                                anchors.centerIn: parent
                                text: page.app.me.pin || "— — — —"
                                color: page.app.clr.brand
                                font.family: "Ubuntu Mono"
                                font.pixelSize: units.dp(22)
                                font.bold: true
                                font.letterSpacing: units.dp(3)
                            }
                        }
                    }
                }
            }

            // ---------------- 附近设备
            Row {
                width: parent.width - units.dp(24)
                anchors.horizontalCenter: parent.horizontalCenter
                spacing: units.dp(6)

                Text {
                    text: "附近的设备"
                    color: page.app.clr.text
                    font.family: "Ubuntu"
                    font.pixelSize: units.dp(13)
                    font.bold: true
                    anchors.verticalCenter: parent.verticalCenter
                }

                Text {
                    text: page.app.devList.count > 0
                          ? ("· " + page.app.devList.count) : ""
                    color: page.app.clr.sub
                    font.pixelSize: units.dp(12)
                    anchors.verticalCenter: parent.verticalCenter
                }
            }

            // 空状态
            Item {
                width: parent.width
                height: page.app.devList.count === 0 ? units.dp(180) : 0
                visible: page.app.devList.count === 0

                Column {
                    anchors.centerIn: parent
                    spacing: units.dp(10)
                    width: parent.width - units.dp(60)

                    Icon {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: units.dp(44); height: units.dp(44)
                        name: "search"
                        color: "#c9bcc9"
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        text: "正在寻找同一局域网内的设备"
                        color: page.app.clr.sub
                        font.pixelSize: units.dp(13)
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: parent.width
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: "请让鸿蒙手机也打开「互传」并连同一个 WiFi"
                        color: "#9d949d"
                        font.pixelSize: units.dp(12)
                    }
                }
            }

            Repeater {
                model: page.app.devList

                delegate: Rectangle {
                    width: col.width - units.dp(24)
                    anchors.horizontalCenter: parent.horizontalCenter
                    height: units.dp(68)
                    radius: units.dp(12)
                    color: page.app.clr.card
                    border.color: page.app.clr.line
                    border.width: 1

                    Rectangle {
                        anchors.fill: parent
                        radius: parent.radius
                        color: "#0f772953"
                        visible: rowArea.pressed
                    }

                    Row {
                        anchors.fill: parent
                        anchors.leftMargin: units.dp(14)
                        anchors.rightMargin: units.dp(12)
                        spacing: units.dp(12)

                        Rectangle {
                            width: units.dp(40); height: units.dp(40)
                            radius: width / 2
                            anchors.verticalCenter: parent.verticalCenter
                            color: model.plat === "harmony" ? "#1a6ee0" : "#e95420"

                            Text {
                                anchors.centerIn: parent
                                text: model.plat === "harmony" ? "鸿" : "U"
                                color: "white"
                                font.family: "Ubuntu"
                                font.pixelSize: units.dp(16)
                                font.bold: true
                            }
                        }

                        Column {
                            width: parent.width - units.dp(40) - units.dp(70)
                            anchors.verticalCenter: parent.verticalCenter
                            spacing: units.dp(3)

                            Text {
                                text: model.pname
                                color: page.app.clr.text
                                font.family: "Ubuntu"
                                font.pixelSize: units.dp(15)
                                font.bold: true
                                elide: Text.ElideRight
                                width: parent.width
                            }

                            Row {
                                spacing: units.dp(6)
                                Text {
                                    text: (model.plat === "harmony" ? "HarmonyOS"
                                                                    : "Ubuntu Touch")
                                    color: page.app.clr.sub
                                    font.pixelSize: units.dp(11)
                                }
                                Text {
                                    text: "·"
                                    color: "#c3bec4"
                                    font.pixelSize: units.dp(11)
                                }
                                Text {
                                    text: page.seenText(model)
                                    color: model.seenAgo < 8 ? page.app.clr.ok : "#a09aa1"
                                    font.pixelSize: units.dp(11)
                                }
                            }
                        }

                        Item {
                            width: units.dp(56)
                            height: units.dp(24)
                            anchors.verticalCenter: parent.verticalCenter

                            Rectangle {
                                width: units.dp(52); height: units.dp(22)
                                anchors.right: parent.right
                                radius: units.dp(11)
                                color: model.token ? "#eaf4ea" : "#fff2e6"
                                Text {
                                    anchors.centerIn: parent
                                    text: model.token ? "已配对" : "配对"
                                    color: model.token ? page.app.clr.ok : "#b2610a"
                                    font.pixelSize: units.dp(11)
                                }
                            }
                        }
                    }

                    MouseArea {
                        id: rowArea
                        anchors.fill: parent
                        onClicked: {
                            page.app.chatPeer = model.pid
                            if (model.token) {
                                page.app.goPage("chat")
                            } else {
                                pairDialog.peerId = model.pid
                                pairDialog.peerName = model.pname
                                pairDialog.open()
                            }
                        }
                    }
                }
            }

            Item { width: parent.width; height: units.dp(10) }
        }
    }

    PairDialog {
        id: pairDialog
        app: page.app
    }
}
