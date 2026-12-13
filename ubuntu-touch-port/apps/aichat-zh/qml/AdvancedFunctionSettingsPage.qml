/*
 * Copyright (C) 2025  Jack MacDougal
 *
 * This program is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation; version 3.
 *
 * aichat is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

import QtQuick 2.7
import Lomiri.Components 1.3
import QtQuick.Layouts 1.3

Item {
    id: advancedPage

    property var python

    Component.onCompleted: {
        checkStatus()
    }

    // Re-check when returning to this page (e.g. after applying the patch)
    onVisibleChanged: if (visible) checkStatus()

    Flickable {
        id: flickable
        anchors.fill: parent
        contentHeight: contentColumn.height + units.gu(4)
        clip: true

        Column {
            id: contentColumn
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: units.gu(2)
            }
            spacing: units.gu(2)

            // Header
            Label {
                text: i18n.tr("AppArmor 策略补丁")
                fontSize: "large"
                font.weight: Font.DemiBold
            }

            // Warning
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: i18n.tr("⚠ 警告")
                    fontSize: "medium"
                    font.weight: Font.Bold
                    color: theme.palette.normal.negative
                }

                Label {
                    text: i18n.tr("运行工具需要为应用修补 AppArmor 安全策略。补丁需在电脑上通过 adb shell 应用。

• 为 python3、env、ping 添加执行权限
• 每次应用更新后都需要重新应用
• 重新安装应用会恢复默认策略")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
            }

            // Status indicator
            ListItem {
                height: statusRow.height + units.gu(2)

                Row {
                    id: statusRow
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        margins: units.gu(1)
                    }
                    spacing: units.gu(1)

                    Label {
                        text: i18n.tr("状态：")
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Label {
                        id: statusIndicator
                        text: i18n.tr("检查中…")
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("检查状态")
                onClicked: checkStatus()
            }

            // Instructions
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("如何应用补丁")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("首先从项目源码页（https://gitlab.com/throwawaymyradiator/aichat，tools/patch-apparmor.sh）下载 patch-apparmor.sh 脚本到电脑。然后用 USB 连接设备，并在脚本所在目录中于电脑上执行以下命令。长按命令可选中并复制：")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                TextEdit {
                    text: "adb push tools/patch-apparmor.sh /tmp/\nadb shell\nsudo bash /tmp/patch-apparmor.sh"
                    font.pixelSize: units.gu(1.5)
                    font.family: "Ubuntu Mono"
                    color: theme.palette.normal.backgroundText
                    wrapMode: Text.Wrap
                    readOnly: true
                    selectByMouse: true
                    selectByKeyboard: true
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Label {
                    text: i18n.tr("执行 sudo 时会要求输入设备密码。")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
            }
        }
    }

    function checkStatus() {
        statusIndicator.text = i18n.tr("检查中…")
        statusIndicator.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.check_apparmor_status', [], function(result) {
            if (result && result.patched) {
                statusIndicator.text = "✓ " + result.message
                statusIndicator.color = theme.palette.normal.positive
            } else {
                statusIndicator.text = "✗ " + (result ? result.message : "Unknown")
                statusIndicator.color = theme.palette.normal.negative
            }
        })
    }
}
