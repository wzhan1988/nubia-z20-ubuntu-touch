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
    id: providersListPage

    property var python

    signal openProviderEditor(string clientName)
    signal configChanged()

    // Each entry: { name, type, friendlyType, modelCount }
    property var providers: []
    property var availableBackups: []
    property bool backupSectionVisible: false
    property string pendingDeleteName: ""

    Component.onCompleted: reload()

    // Refresh when returning from an editor page
    onVisibleChanged: if (visible) reload()

    readonly property var friendlyTypeNames: ({
        "openai-compatible": i18n.tr("兼容 OpenAI 的服务"),
        "openai": i18n.tr("OpenAI"),
        "claude": i18n.tr("Anthropic Claude"),
        "gemini": i18n.tr("Google Gemini"),
        "azure-openai": i18n.tr("Azure OpenAI")
    })

    function friendlyType(type) {
        return friendlyTypeNames[type] || type
    }

    function reload() {
        python.call('aichat_backend.get_config', [], function(result) {
            var list = []
            if (result) {
                var clients = result.available_clients || {}
                var types = result.client_types || {}
                var names = Object.keys(clients)
                for (var i = 0; i < names.length; i++) {
                    var type = types[names[i]] || ""
                    list.push({
                        name: names[i],
                        type: type,
                        friendlyType: friendlyType(type),
                        modelCount: (clients[names[i]] || []).length
                    })
                }
                list.sort(function(a, b) { return a.name.localeCompare(b.name) })
            }
            // Only reassign when the data actually changed: swapping the array
            // makes the Repeater destroy and recreate all delegates, which can
            // destroy a delegate while it is being interacted with.
            if (JSON.stringify(list) !== JSON.stringify(providers))
                providers = list
        })

        python.call('aichat_backend.list_config_backups', [], function(result) {
            var backups = result || []
            if (JSON.stringify(backups) !== JSON.stringify(availableBackups))
                availableBackups = backups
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
                    text: i18n.tr("连接")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("连接是一个 AI 服务账号（接口地址 + API 密钥），用于提供模型。修改会立即生效。")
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
                    visible: providers.length > 0
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
            }

            // New connection button
            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("新建连接")
                color: theme.palette.normal.positive
                onClicked: openProviderEditor("")
            }

            // Empty state
            Label {
                text: i18n.tr("还没有配置连接。添加一个即可开始使用。")
                fontSize: "small"
                color: theme.palette.normal.backgroundSecondaryText
                wrapMode: Text.WordWrap
                visible: providers.length === 0
                anchors {
                    left: parent.left
                    right: parent.right
                }
            }

            // Providers list
            Repeater {
                model: providers

                delegate: ListItem {
                    height: units.gu(7)
                    divider.visible: true

                    leadingActions: ListItemActions {
                        actions: [
                            Action {
                                iconName: "edit"
                                text: i18n.tr("编辑")
                                onTriggered: openProviderEditor(modelData.name)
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
                                    PopupUtils.open(deleteProviderDialog)
                                }
                            }
                        ]
                    }

                    onClicked: openProviderEditor(modelData.name)

                    ListItemLayout {
                        anchors.centerIn: parent
                        padding.leading: units.gu(1)

                        title.text: modelData.name
                        subtitle.text: modelData.friendlyType + " · " +
                                       (modelData.modelCount === 1
                                        ? i18n.tr("1 个模型")
                                        : i18n.tr("%1 个模型").arg(modelData.modelCount))
                        subtitle.maximumLineCount: 1
                        subtitle.elide: Text.ElideRight
                    }
                }
            }

            // Backup & restore (collapsed)
            ListItem {
                height: units.gu(5)
                onClicked: backupSectionVisible = !backupSectionVisible

                Row {
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        margins: units.gu(1)
                    }
                    spacing: units.gu(1)

                    Icon {
                        name: backupSectionVisible ? "down" : "next"
                        width: units.gu(2)
                        height: units.gu(2)
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Label {
                        text: i18n.tr("备份与恢复")
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)
                visible: backupSectionVisible

                Label {
                    text: i18n.tr("导入会用内置的示例配置替换全部连接与模型。导入前会自动备份当前配置。")
                    fontSize: "x-small"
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
                    text: i18n.tr("导入示例配置")
                    onClicked: PopupUtils.open(importConfigDialog)
                }

                Button {
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                    text: i18n.tr("从备份恢复")
                    enabled: availableBackups.length > 0
                    onClicked: {
                        python.call('aichat_backend.list_config_backups', [], function(result) {
                            availableBackups = result || []
                            if (availableBackups.length > 0) {
                                PopupUtils.open(restoreBackupDialog)
                            }
                        })
                    }
                }

                Label {
                    text: i18n.tr("可用备份：") + availableBackups.length
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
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

    // Delete provider confirmation dialog
    Component {
        id: deleteProviderDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除连接？")
            text: i18n.tr("Are you sure you want to delete \"%1\"? All its models will be deleted too. This cannot be undone.").arg(pendingDeleteName)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("删除")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    deleteProvider()
                }
            }
        }
    }

    // Import config confirmation dialog
    Component {
        id: importConfigDialog
        Dialog {
            id: dialog
            title: i18n.tr("导入示例配置？")
            text: i18n.tr("这会用内置的示例配置替换全部现有连接与模型。替换前会先备份当前配置。")

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("导入")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    importModelsConfig()
                }
            }
        }
    }

    // Restore backup picker dialog
    Component {
        id: restoreBackupDialog
        Dialog {
            id: dialog
            title: i18n.tr("从备份恢复")
            text: i18n.tr("选择一个备份。恢复前会先备份当前配置。")

            ListView {
                width: parent.width
                height: Math.min(units.gu(30), availableBackups.length * units.gu(6))
                model: availableBackups
                clip: true

                delegate: ListItem {
                    height: units.gu(6)

                    ListItemLayout {
                        anchors.centerIn: parent
                        title.text: modelData
                        title.fontSize: "small"
                    }

                    onClicked: {
                        PopupUtils.close(dialog)
                        confirmRestore(modelData)
                    }
                }
            }

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }
        }
    }

    // Restore confirmation dialog
    Component {
        id: confirmRestoreDialog
        Dialog {
            id: dialog
            property string backupFile: ""
            title: i18n.tr("恢复备份？")
            text: i18n.tr("Replace the current configuration with \"%1\"?").arg(backupFile)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("恢复")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    restoreFromBackup(dialog.backupFile)
                }
            }
        }
    }

    function confirmRestore(filename) {
        // Pass the filename via the dialog instance's property
        var dlg = PopupUtils.open(confirmRestoreDialog)
        dlg.backupFile = filename
    }

    function deleteProvider() {
        if (!pendingDeleteName) return
        var name = pendingDeleteName

        python.call('aichat_backend.delete_client_config', [name], function(result) {
            if (result && result.success) {
                statusLabel.text = result.message || i18n.tr("连接已删除")
                statusLabel.color = theme.palette.normal.positive
                configChanged()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
            pendingDeleteName = ""
            reload()
        })
    }

    function importModelsConfig() {
        statusLabel.text = i18n.tr("正在导入示例配置…")
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.import_models_config', [], function(result) {
            if (result && result.success) {
                statusLabel.text = result.message || i18n.tr("配置已导入")
                statusLabel.color = theme.palette.normal.positive
                configChanged()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
            reload()
        })
    }

    function restoreFromBackup(filename) {
        statusLabel.text = i18n.tr("正在恢复备份…")
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.restore_config_from_backup', [filename], function(result) {
            if (result && result.success) {
                statusLabel.text = result.message || i18n.tr("备份已恢复")
                statusLabel.color = theme.palette.normal.positive
                configChanged()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
            reload()
        })
    }
}
