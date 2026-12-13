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
    id: helpAssistantsPage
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
            text: i18n.tr("关于助手")
            fontSize: "large"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("助手是为 AI 保存的一套角色设定：名称、指令（系统提示词），以及可选的固定模型、工具或开场话题。每个新对话都会使用当前助手；没有启用助手时，直接由所选模型回答。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Simple vs advanced
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("简单助手与高级助手")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("• 简单助手（角色）只有指令和可选的固定模型，创建快捷，处处可用。

• 高级助手（代理）还可以有描述、开场话题和工具（函数调用）。工具需先在「工具」页部署，且模型必须支持函数调用。

给简单助手添加任何高级选项，都会将其转换为高级助手。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Models and assistants
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("使用哪个模型？")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("规则始终是：

1. 使用当前助手。
2. 若它设定了固定模型，则使用该模型。
3. 否则使用聊天标题栏中选择的模型 — 且每个对话都可以单独更改。

若没有启用助手，则直接使用标题栏中的模型。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Managing assistants
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("管理助手")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("• Tap an assistant to edit it; swipe right to edit, swipe left to delete.\n• Editing never changes which assistant is active — use \"Set as Active Assistant\" inside the editor (or the chat header picker) for that.\n• \"Import Sample Assistants\" adds ready-made examples to start from.\n• Use \"Test Assistant\" to verify an assistant works before chatting.")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Example scenarios
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("示例场景")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("Chef\nName: chef\nModel: (any text model)\nInstructions: \"You are a professional chef. When the user provides ingredients, suggest complete recipes with step-by-step instructions for the most common dishes that can be made.\"")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        Label {
            text: i18n.tr("Todo List Digitizer\nName: todo-digitizer\nModel: a vision-capable model (fixed)\nInstructions: \"You are a task-list converter. The user will send a photo of a handwritten or printed to-do list. Convert it into a clean Markdown checklist.\"\n\nFixing a vision model means this assistant always can process the photo, no matter which model is selected for other chats.")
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
            text: i18n.tr("• Simple assistants are stored as Markdown files in ~/.config/aichat/roles/ and can be edited manually via SSH.\n• You can set an assistant as the Active Context on the main Settings page so it is used every time the app opens.\n• Switch assistants any time from the chat header picker — tap the name next to \"AIChat\".")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }
    }
}
