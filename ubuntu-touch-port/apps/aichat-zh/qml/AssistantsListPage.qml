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
import Lomiri.Components.Popups 1.3
import QtQuick.Layouts 1.3

Item {
    id: assistantsListPage

    property var python

    signal openEditor(string itemType, string itemName)
    signal modelChanged()

    // Merged list of roles and agents: each entry has
    // { name, summary, itemType ("role"|"agent"), hasTools, pinnedModel, isActive }
    property var items: []
    property string pendingDeleteName: ""
    property string pendingDeleteType: ""

    Component.onCompleted: reload()

    // Refresh whenever the user returns to this page (e.g. back from editor)
    onVisibleChanged: if (visible) reload()

    function reload() {
        python.call('aichat_backend.get_roles', [], function(rolesResult) {
            var roles = (rolesResult && rolesResult.roles) ? rolesResult.roles : []
            var selectedRole = (rolesResult && rolesResult.selected_role) || ""

            python.call('aichat_backend.get_agents', [], function(agentsResult) {
                var agents = (agentsResult && agentsResult.agents) ? agentsResult.agents : []
                var selectedAgent = (agentsResult && agentsResult.selected_agent) || ""

                var merged = []
                for (var i = 0; i < agents.length; i++) {
                    merged.push({
                        name: agents[i].name || "",
                        summary: agents[i].description || agents[i].instructions_preview || "",
                        itemType: "agent",
                        hasTools: (agents[i].conversation_starters && agents[i].conversation_starters.length > 0) || agents[i].has_tools,
                        pinnedModel: "",
                        isActive: agents[i].name === selectedAgent
                    })
                }
                for (var j = 0; j < roles.length; j++) {
                    merged.push({
                        name: roles[j].name || "",
                        summary: roles[j].summary || "",
                        itemType: "role",
                        hasTools: false,
                        pinnedModel: roles[j].model || "",
                        isActive: roles[j].name === selectedRole
                    })
                }
                merged.sort(function(a, b) {
                    return a.name.localeCompare(b.name)
                })
                // Only reassign when the data actually changed: swapping the
                // array makes the Repeater destroy and recreate all delegates,
                // which crashes if a delegate is mid-press (dangling notifier).
                if (JSON.stringify(merged) !== JSON.stringify(items))
                    items = merged
            })
        })
    }

    Flickable {
        id: flickable
        anchors.fill: parent
        contentHeight: contentColumn.height + units.gu(4)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: contentColumn
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: units.gu(2)
            }
            spacing: units.gu(2)

            // Section header
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: i18n.tr("助手")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("助手是为 AI 保存的角色设定 — 包含名称、指令，以及可选的固定模型或工具。新对话会使用当前助手；没有启用时，直接使用所选模型。")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Label {
                    text: i18n.tr("点击编辑 · 右滑编辑，左滑删除")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    visible: items.length > 0
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
            }

            // New assistant button
            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("新建助手")
                color: theme.palette.normal.positive
                onClicked: openEditor("", "")
            }

            // Empty state
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)
                visible: items.length === 0

                Label {
                    text: i18n.tr("还没有助手。可以新建一个，或导入现成的示例。")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Button {
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                    text: i18n.tr("导入示例助手")
                    onClicked: PopupUtils.open(importSamplesDialog)
                }
            }

            // Assistants list
            Repeater {
                model: items

                delegate: ListItem {
                    height: units.gu(7)
                    divider.visible: true

                    leadingActions: ListItemActions {
                        actions: [
                            Action {
                                iconName: "edit"
                                text: i18n.tr("编辑")
                                onTriggered: openEditor(modelData.itemType, modelData.name)
                            }
                        ]
                    }

                    trailingActions: ListItemActions {
                        actions: [
                            Action {
                                iconName: "delete"
                                text: i18n.tr("删除")
                                onTriggered: {
                                    pendingDeleteName = modelData.name
                                    pendingDeleteType = modelData.itemType
                                    PopupUtils.open(deleteAssistantDialog)
                                }
                            }
                        ]
                    }

                    onClicked: openEditor(modelData.itemType, modelData.name)

                    ListItemLayout {
                        anchors.centerIn: parent
                        padding.leading: units.gu(1)

                        title.text: modelData.name
                        title.font.weight: modelData.isActive ? Font.DemiBold : Font.Normal
                        title.color: modelData.isActive
                                     ? theme.palette.normal.positive
                                     : theme.palette.normal.backgroundText

                        subtitle.text: {
                            var parts = []
                            if (modelData.itemType === "agent")
                                parts.push(i18n.tr("高级"))
                            if (modelData.pinnedModel)
                                parts.push(i18n.tr("模型：") + modelData.pinnedModel)
                            if (modelData.summary)
                                parts.push(modelData.summary)
                            return parts.join(" · ")
                        }
                        subtitle.maximumLineCount: 1
                        subtitle.elide: Text.ElideRight

                        Icon {
                            SlotsLayout.position: SlotsLayout.Trailing
                            width: units.gu(2)
                            height: units.gu(2)
                            name: "tick"
                            visible: modelData.isActive
                            color: theme.palette.normal.positive
                        }
                    }
                }
            }

            // Import samples (also available when list is non-empty, less prominent)
            Label {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("导入示例助手")
                fontSize: "small"
                color: theme.palette.normal.activity
                visible: items.length > 0

                MouseArea {
                    anchors.fill: parent
                    onClicked: PopupUtils.open(importSamplesDialog)
                }
            }

            // Status Label
            Label {
                id: statusLabel
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: ""
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: text !== ""
            }
        }
    }

    // Delete confirmation dialog
    Component {
        id: deleteAssistantDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除助手？")
            text: i18n.tr("Are you sure you want to delete \"%1\"? This cannot be undone.").arg(pendingDeleteName)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("删除")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    deleteAssistant()
                }
            }
        }
    }

    // Import samples confirmation dialog
    Component {
        id: importSamplesDialog
        Dialog {
            id: dialog
            title: i18n.tr("导入示例助手？")
            text: i18n.tr("这会添加现成的示例助手。同名的现有助手会保留。")

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("导入")
                color: theme.palette.normal.positive
                onClicked: {
                    PopupUtils.close(dialog)
                    importSamples()
                }
            }
        }
    }

    function deleteAssistant() {
        if (!pendingDeleteName) return

        var backendFunc = pendingDeleteType === "agent"
                          ? 'aichat_backend.delete_agent'
                          : 'aichat_backend.delete_role'
        var name = pendingDeleteName

        python.call(backendFunc, [name], function(result) {
            if (result && result.success) {
                statusLabel.text = i18n.tr("已删除助手：") + name
                statusLabel.color = theme.palette.normal.positive
                modelChanged()
            } else {
                statusLabel.text = i18n.tr("删除失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
            pendingDeleteName = ""
            pendingDeleteType = ""
            reload()
        })
    }

    function importSamples() {
        statusLabel.text = i18n.tr("正在导入示例助手…")
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.import_sample_roles', [], function(result) {
            if (result && result.success) {
                var msg = ""
                if (result.imported && result.imported.length > 0) {
                    msg += i18n.tr("已导入：") + result.imported.join(", ")
                }
                if (result.skipped && result.skipped.length > 0) {
                    if (msg) msg += "\n"
                    msg += i18n.tr("已存在（跳过）：") + result.skipped.join(", ")
                }
                statusLabel.text = msg || i18n.tr("示例助手已导入")
                statusLabel.color = theme.palette.normal.positive
            } else {
                statusLabel.text = i18n.tr("导入示例失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
            reload()
        })
    }
}
