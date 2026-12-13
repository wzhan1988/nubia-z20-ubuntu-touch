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

/*
 * Intermediate page shown when content arrives via Content Hub.
 * Lets the user pick a role or model before continuing to the chat
 * with the shared files/text attached.
 *
 * Expected properties set by the caller:
 *   - python          : the PyOtherSide Python object
 *   - pendingUrls     : list of file URL strings to attach
 *   - pendingText     : shared text to insert
 *
 * Emitted signals:
 *   - accepted()  : user made a selection (or kept current); proceed.
 *   - cancelled() : user backed out.
 */

Item {
    id: inboundSharePage

    property var python
    property var pendingUrls: []
    property string pendingText: ""

    // Populated on load from the backend
    property var rolesList: []
    property var modelsList: []
    property string currentModel: ""
    property string currentRole: ""

    signal accepted()
    signal cancelled()

    Component.onCompleted: {
        // Fetch roles and config in parallel-ish via two calls
        python.call('aichat_backend.get_roles', [], function(result) {
            rolesList = (result && result.roles) ? result.roles : []
            currentRole = (result && result.selected_role) ? result.selected_role : ""
        })
        python.call('aichat_backend.get_config', [], function(result) {
            if (result) {
                modelsList = result.available_models || []
                currentModel = result.selected_model || ""
            }
        })
    }

    // Helper: how many files are pending
    function fileCountLabel() {
        var n = pendingUrls.length
        if (n === 0) return ""
        if (n === 1) {
            var url = pendingUrls[0].toString()
            var idx = url.lastIndexOf("/")
            return idx >= 0 ? url.substring(idx + 1) : url
        }
        return n + " " + i18n.tr("个文件")
    }

    Column {
        anchors.fill: parent
        spacing: 0

        // Summary of what is being shared
        Rectangle {
            width: parent.width
            height: summaryCol.implicitHeight + units.gu(3)
            color: theme.palette.normal.base

            Column {
                id: summaryCol
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    margins: units.gu(2)
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("接收分享内容")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    visible: pendingUrls.length > 0
                    text: "📎 " + fileCountLabel()
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    elide: Text.ElideMiddle
                    width: parent.width
                }

                Label {
                    visible: pendingText.length > 0
                    text: "💬 " + (pendingText.length > 80 ? pendingText.substring(0, 77) + "…" : pendingText)
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    elide: Text.ElideRight
                    width: parent.width
                    maximumLineCount: 2
                    wrapMode: Text.Wrap
                }
            }
        }

        // Divider
        Rectangle { width: parent.width; height: units.dp(1); color: theme.palette.normal.base }

        // Scrollable list of choices
        ListView {
            id: choicesView
            width: parent.width
            height: parent.height - summaryCol.parent.height - units.dp(1)
            clip: true

            model: ListModel { id: choicesModel }

            Component.onCompleted: rebuildModel()

            function rebuildModel() {
                choicesModel.clear()

                // "Use current" option (always first)
                var currentLabel = currentRole
                    ? i18n.tr("保留当前角色（%1）").arg(currentRole)
                    : (currentModel
                        ? i18n.tr("保留当前模型（%1）").arg(currentModel)
                        : i18n.tr("使用默认模型"))
                choicesModel.append({ label: currentLabel, kind: "current", value: "" })

                // Section header: Roles
                if (rolesList.length > 0) {
                    choicesModel.append({ label: i18n.tr("角色"), kind: "header", value: "" })
                    for (var r = 0; r < rolesList.length; r++) {
                        choicesModel.append({
                            label: rolesList[r].name || "",
                            kind: "role",
                            value: rolesList[r].name || ""
                        })
                    }
                }

                // Section header: Models
                if (modelsList.length > 0) {
                    choicesModel.append({ label: i18n.tr("模型"), kind: "header", value: "" })
                    for (var m = 0; m < modelsList.length; m++) {
                        choicesModel.append({
                            label: modelsList[m],
                            kind: "model",
                            value: modelsList[m]
                        })
                    }
                }
            }

            // Rebuild when data arrives asynchronously
            Connections {
                target: inboundSharePage
                onRolesListChanged: choicesView.rebuildModel()
                onModelsListChanged: choicesView.rebuildModel()
                onCurrentModelChanged: choicesView.rebuildModel()
                onCurrentRoleChanged: choicesView.rebuildModel()
            }

            delegate: Item {
                width: choicesView.width
                height: model.kind === "header" ? units.gu(4) : units.gu(6)

                // Section header
                Label {
                    visible: model.kind === "header"
                    text: model.label
                    fontSize: "small"
                    font.weight: Font.DemiBold
                    color: theme.palette.normal.backgroundSecondaryText
                    anchors {
                        left: parent.left
                        leftMargin: units.gu(2)
                        bottom: parent.bottom
                        bottomMargin: units.gu(0.5)
                    }
                }

                // Selectable row
                ListItem {
                    visible: model.kind !== "header"
                    anchors.fill: parent
                    height: parent.height

                    ListItemLayout {
                        title.text: model.label
                        title.font.weight: model.kind === "current" ? Font.DemiBold : Font.Normal
                    }

                    onClicked: {
                        if (model.kind === "current") {
                            // Keep whatever is already selected
                            inboundSharePage.accepted()
                        } else if (model.kind === "role") {
                            python.call('aichat_backend.set_selected_role', [model.value], function() {
                                inboundSharePage.accepted()
                            })
                        } else if (model.kind === "model") {
                            // Clear role, set model
                            python.call('aichat_backend.set_selected_role', [""], function() {
                                python.call('aichat_backend.sync_settings', [{ selected_model: model.value }], function() {
                                    inboundSharePage.accepted()
                                })
                            })
                        }
                    }
                }
            }
        }
    }
}
