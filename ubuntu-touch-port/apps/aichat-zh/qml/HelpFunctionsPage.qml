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

Flickable {
    id: helpFunctionsPage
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

        // Overview
        Label {
            text: i18n.tr("关于工具")
            fontSize: "large"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("工具（函数调用）可让 AI 在对话中运行设备上的小脚本 — 例如检查网络连通性或获取数据。只有当当前助手启用了该工具、且模型支持函数调用时，工具才会运行。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Getting tools
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("工具入门")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("1. Tap \"Deploy Bundled Tools\" to install the ready-made tools that ship with the app.\n2. Open Assistants, edit (or create) an assistant, and enable tools in the Advanced section.\n3. Make sure the model you use supports function calling (flagged in the model's settings).\n4. Chat with that assistant — the AI can now invoke the enabled tools.")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // AppArmor
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("为什么工具还不能运行？")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("Ubuntu Touch 的安全隔离（AppArmor）会阻止应用执行脚本。在应用的策略被修补之前，工具虽然可见但无法运行。当前状态与操作步骤见「工具 → 高级（AppArmor）」。每次应用更新后都需要重新应用补丁。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Tips
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("提示")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("• 在此删除工具会对所有助手生效。
• 高级用户可以在 aichat 的功能目录（~/.local/share/aichat/functions/tools/）中添加自己的 Python 工具。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }
    }
}
