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
    id: functionSettingsPage
    
    property var python
    
    signal openAdvancedSettings()
    
    // Functions state
    property var functions: []
    property string pendingDeleteName: ""
    
    Component.onCompleted: {
        loadFunctions()
    }
    
    Flickable {
        id: flickable
        anchors.fill: parent
        contentHeight: settingsColumn.height + units.gu(4)
        clip: true
        
        Column {
            id: settingsColumn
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
                    text: i18n.tr("工具")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("工具是 AI 在对话中可以调用的小脚本（函数调用）。请在「助手」页面的编辑器「高级」区域为每个助手单独启用工具。")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
                
                Label {
                    text: i18n.tr("⚠ 工具执行当前被 AppArmor 隔离策略阻止。受限策略不允许执行脚本解释器（python3、bash 等）。要启用工具，请通过 adb shell 运行 AppArmor 补丁脚本，或改用非受限模板。")
                    fontSize: "x-small"
                    color: theme.palette.normal.negative
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
            }
            
            // Deploy bundled tools button
            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("部署内置工具")
                color: theme.palette.normal.positive
                
                onClicked: {
                    deployBundledTools()
                }
            }
            
            // Available tools list
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)
                
                Label {
                    text: i18n.tr("可用工具")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }
                
                Label {
                    text: i18n.tr("未找到工具。可以部署内置工具，或自行添加。")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    visible: functions.length === 0
                }
                
                Repeater {
                    model: functions
                    
                    delegate: ListItem {
                        height: toolLayout.height + units.gu(1)
                        
                        trailingActions: ListItemActions {
                            actions: [
                                Action {
                                    iconName: "delete"
                                    text: i18n.tr("删除")
                                    onTriggered: {
                                        pendingDeleteName = modelData.name
                                        PopupUtils.open(deleteToolDialog)
                                    }
                                }
                            ]
                        }
                        
                        Column {
                            id: toolLayout
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                margins: units.gu(1)
                            }
                            spacing: units.gu(0.5)
                            
                            Row {
                                spacing: units.gu(1)
                                
                                Label {
                                    text: modelData.name || ""
                                    fontSize: "medium"
                                    font.weight: Font.DemiBold
                                }
                                
                                Label {
                                    text: modelData.has_bin ? "✓" : "⚠ no bin"
                                    fontSize: "small"
                                    color: modelData.has_bin ? theme.palette.normal.positive : theme.palette.normal.negative
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }
                            
                            Label {
                                text: modelData.description || i18n.tr("无描述")
                                fontSize: "small"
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
            }
            
            // Advanced settings button
            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("高级（AppArmor）")
                onClicked: openAdvancedSettings()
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
    
    // Delete tool confirmation dialog
    Component {
        id: deleteToolDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除工具？")
            text: i18n.tr("Are you sure you want to delete the tool \"%1\"? Assistants that use it will no longer be able to invoke it.").arg(pendingDeleteName)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("删除")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    deleteFunction(pendingDeleteName)
                }
            }
        }
    }

    function loadFunctions() {
        python.call('aichat_backend.get_functions', [], function(result) {
            if (result) {
                var newFunctions = result.functions || []
                // Only reassign when the data actually changed: swapping the
                // array makes the Repeater destroy and recreate all delegates,
                // which crashes if a delegate is mid-press (dangling notifier).
                if (JSON.stringify(newFunctions) !== JSON.stringify(functions))
                    functions = newFunctions
            }
        })
    }
    
    function deployBundledTools() {
        statusLabel.text = i18n.tr("正在部署内置工具…")
        statusLabel.color = theme.palette.normal.backgroundText
        
        python.call('aichat_backend.deploy_bundled_tools', [], function(result) {
            if (result && result.success) {
                statusLabel.text = i18n.tr("内置工具部署成功！")
                statusLabel.color = theme.palette.normal.positive
                loadFunctions()
            } else {
                statusLabel.text = i18n.tr("部署工具失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }
    
    function deleteFunction(funcName) {
        if (!funcName) return
        
        python.call('aichat_backend.delete_function', [funcName], function(result) {
            if (result && result.success) {
                statusLabel.text = i18n.tr("已删除功能：") + funcName
                statusLabel.color = theme.palette.normal.positive
                loadFunctions()
            } else {
                statusLabel.text = i18n.tr("删除功能失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }
}
