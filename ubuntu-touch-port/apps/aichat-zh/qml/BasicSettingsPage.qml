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
import Qt.labs.settings 1.0

Flickable {
    id: basicSettingsPage
    
    property var python
    property bool loadingComplete: false
    contentHeight: settingsColumn.height
    
    signal modelChanged()
    signal openAssistants()
    signal openProviders()
    signal openFunctionSettings()
    
    Settings {
        id: settings
        category: "aichat-session"
        fileName: "aichat-session.conf"
        property string selectedClient: ""
        property string selectedModel: ""
        property bool streamResponse: true
        
        onSelectedClientChanged: if (basicSettingsPage.loadingComplete) syncSettingsToBackend()
        onSelectedModelChanged: if (basicSettingsPage.loadingComplete) { syncSettingsToBackend(); modelChanged() }
        onStreamResponseChanged: if (basicSettingsPage.loadingComplete) syncSettingsToBackend()
    }
    
    // Guard to suppress applyDefaultContext() during programmatic selector updates
    property bool updatingSelector: false
    
    property var availableClients: ({})
    property var availableModels: []
    property var availableRoles: []
    property var availableAgents: []
    property string currentAichatModel: ""
    property string defaultContext: ""  // Can be role name, model name, or agent name
    property string defaultContextType: ""  // "role", "model", "agent", or "none"
    
    Component.onCompleted: {
        python.call('aichat_backend.get_config', [], function(result) {
            if (result) {
                availableClients = result.available_clients || {}
                availableModels = result.available_models || []
                currentAichatModel = result.current_aichat_model || ""
                
                if (result.selected_client) {
                    settings.selectedClient = result.selected_client
                }
                if (result.selected_model) {
                    settings.selectedModel = result.selected_model
                } else if (result.current_aichat_model) {
                    settings.selectedModel = result.current_aichat_model
                }
                if (result.hasOwnProperty('streamResponse')) {
                    settings.streamResponse = result.streamResponse
                }
                
                // Load roles and agents in parallel, then finalize
                var rolesLoaded = false
                var agentsLoaded = false
                var availableAgentsList = []
                
                function finalizeLoading() {
                    if (!rolesLoaded || !agentsLoaded) return
                    
                    // Restore default context from the backend (single source of
                    // truth, persisted in ~/.local/share/aichat/aichat-backend-session.conf)
                    if (result.selected_agent) {
                        defaultContext = result.selected_agent
                        defaultContextType = "agent"
                    } else if (result.selected_role) {
                        defaultContext = result.selected_role
                        defaultContextType = "role"
                    } else if (result.selected_model) {
                        defaultContext = result.selected_model
                        defaultContextType = "model"
                    } else {
                        defaultContext = ""
                        defaultContextType = "none"
                    }
                    
                    updateDefaultContextSelector()
                    
                    // Apply the persisted default context to the backend
                    applyDefaultContext()
                    
                    loadingComplete = true
                }
                
                python.call('aichat_backend.get_roles', [], function(rolesResult) {
                    availableRoles = (rolesResult && rolesResult.roles) ? rolesResult.roles : []
                    rolesLoaded = true
                    finalizeLoading()
                })
                
                python.call('aichat_backend.get_agents', [], function(agentsResult) {
                    availableAgentsList = (agentsResult && agentsResult.agents) ? agentsResult.agents : []
                    availableAgents = availableAgentsList
                    agentsLoaded = true
                    finalizeLoading()
                })
            }
        })
    }
    
    Column {
        id: settingsColumn
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: units.gu(2)
        }
        spacing: units.gu(2)
        
        // Default Context Selection (role or model at startup)
        Column {
            anchors {
                left: parent.left
                right: parent.right
            }
            spacing: units.gu(1)
            
            Label {
                text: i18n.tr("默认模型")
                fontSize: "medium"
                font.weight: Font.DemiBold
            }

            Label {
                text: i18n.tr("选择应用启动时以及新对话默认使用的助手或模型：")
                fontSize: "small"
                color: theme.palette.normal.backgroundSecondaryText
                wrapMode: Text.WordWrap
                anchors {
                    left: parent.left
                    right: parent.right
                }
            }
            
            ListItem {
                height: defaultContextSelector.height + units.gu(2)
                
                OptionSelector {
                    id: defaultContextSelector
                    anchors.centerIn: parent
                    
                    onSelectedIndexChanged: {
                        if (selectedIndex < 0) return
                        // Ignore index changes triggered by programmatic model/index
                        // updates (e.g. refreshModels) to avoid clobbering the saved
                        // selection with a transient "None".
                        if (basicSettingsPage.updatingSelector) return
                        
                        var allOptions = buildDefaultContextOptions()
                        if (selectedIndex < allOptions.length) {
                            var option = allOptions[selectedIndex]
                            defaultContext = option.value
                            defaultContextType = option.type
                            
                            if (loadingComplete) {
                                applyDefaultContext()
                            }
                        }
                    }
                }
            }
        }
        
        // Stream Response Toggle
        Column {
            anchors {
                left: parent.left
                right: parent.right
            }
            spacing: units.gu(1)
            
            ListItem {
                height: streamToggle.height + units.gu(2)
                
                Row {
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        margins: units.gu(1)
                    }
                    spacing: units.gu(1)
                    
                    Label {
                        text: i18n.tr("流式回复")
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    
                    Switch {
                        id: streamToggle
                        checked: settings.streamResponse
                        anchors.verticalCenter: parent.verticalCenter
                        
                        onCheckedChanged: {
                            settings.streamResponse = checked
                        }
                    }
                }
            }
        }
        
        // Test Context Button
        Button {
            anchors {
                left: parent.left
                right: parent.right
            }
            text: i18n.tr("测试当前上下文")
            visible: false
            color: theme.palette.normal.positive
            enabled: defaultContext !== ""
            
            onClicked: {
                testConnection()
            }
        }
        
        // Refresh Button
        Button {
            anchors {
                left: parent.left
                right: parent.right
            }
            text: i18n.tr("刷新助手与模型")
            visible: false
            color: theme.palette.normal.base
            
            onClicked: {
                refreshModels()
            }
        }
        
        // Configuration section
        Column {
            anchors {
                left: parent.left
                right: parent.right
            }
            spacing: units.gu(1)

            Label {
                text: i18n.tr("配置")
                fontSize: "medium"
                font.weight: Font.DemiBold
            }

            ListItem {
                height: units.gu(7)
                onClicked: openProviders()

                ListItemLayout {
                    anchors.centerIn: parent
                    padding.leading: units.gu(1)
                    title.text: i18n.tr("服务商与模型")
                    subtitle.text: i18n.tr("AI 服务商、API 密钥与模型")

                    Icon {
                        SlotsLayout.position: SlotsLayout.Trailing
                        name: "next"
                        width: units.gu(2)
                        height: units.gu(2)
                    }
                }
            }

            ListItem {
                height: units.gu(7)
                onClicked: openAssistants()

                ListItemLayout {
                    anchors.centerIn: parent
                    padding.leading: units.gu(1)
                    title.text: i18n.tr("助手")
                    subtitle.text: i18n.tr("已保存的 AI 角色设定（系统提示词/角色与代理）")

                    Icon {
                        SlotsLayout.position: SlotsLayout.Trailing
                        name: "next"
                        width: units.gu(2)
                        height: units.gu(2)
                    }
                }
            }

            ListItem {
                height: units.gu(7)
                onClicked: openFunctionSettings()

                ListItemLayout {
                    anchors.centerIn: parent
                    padding.leading: units.gu(1)
                    title.text: i18n.tr("工具")
                    subtitle.text: i18n.tr("函数调用工具（高级）")

                    Icon {
                        SlotsLayout.position: SlotsLayout.Trailing
                        name: "next"
                        width: units.gu(2)
                        height: units.gu(2)
                    }
                }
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
    
    function syncSettingsToBackend() {
        var config = {
            selected_client: settings.selectedClient,
            selected_model: settings.selectedModel,
            streamResponse: settings.streamResponse
        }
        
        python.call('aichat_backend.sync_settings', [config], function(result) {
            // Settings synced successfully
        })
    }
    
    function testConnection() {
        var testName = defaultContext
        var testType = defaultContextType
        
        if (!testName || testType === "none") {
            statusLabel.text = i18n.tr("未选择要测试的上下文")
            statusLabel.color = theme.palette.normal.negative
            return
        }
        
        statusLabel.text = i18n.tr("正在测试 ") + testType + ": " + testName + "..."
        statusLabel.color = theme.palette.normal.backgroundText
        
        if (testType === "agent") {
            python.call('aichat_backend.test_agent_connection', [testName], function(result) {
                if (result && result.success) {
                    statusLabel.text = i18n.tr("代理测试成功！")
                    statusLabel.color = theme.palette.normal.positive
                } else {
                    statusLabel.text = i18n.tr("代理测试失败：") + (result ? result.error : "Unknown error")
                    statusLabel.color = theme.palette.normal.negative
                }
            })
        } else if (testType === "role") {
            python.call('aichat_backend.test_role_connection', [testName], function(result) {
                if (result && result.success) {
                    statusLabel.text = i18n.tr("角色测试成功！")
                    statusLabel.color = theme.palette.normal.positive
                } else {
                    statusLabel.text = i18n.tr("角色测试失败：") + (result ? result.error : "Unknown error")
                    statusLabel.color = theme.palette.normal.negative
                }
            })
        } else if (testType === "model") {
            python.call('aichat_backend.test_connection', [testName], function(result) {
                if (result && result.success) {
                    statusLabel.text = i18n.tr("模型测试成功！")
                    statusLabel.color = theme.palette.normal.positive
                } else {
                    statusLabel.text = i18n.tr("模型测试失败：") + (result ? result.error : "Unknown error")
                    statusLabel.color = theme.palette.normal.negative
                }
            })
        }
    }
    
    function refreshModels() {
        statusLabel.text = i18n.tr("正在刷新助手与模型…")
        statusLabel.color = theme.palette.normal.backgroundText
        
        python.call('aichat_backend.get_config', [], function(result) {
            if (result) {
                availableClients = result.available_clients || {}
                availableModels = result.available_models || []
                currentAichatModel = result.current_aichat_model || ""
                
                var rolesRefreshed = false
                var agentsRefreshed = false
                
                function finishRefresh() {
                    if (!rolesRefreshed || !agentsRefreshed) return
                    
                    updateDefaultContextSelector()
                    
                    var assistantCount = availableRoles.length + availableAgents.length
                    var total = assistantCount + availableModels.length
                    if (total > 0) {
                        statusLabel.text = i18n.tr("找到 %1 个助手、%2 个模型").arg(assistantCount).arg(availableModels.length)
                        statusLabel.color = theme.palette.normal.positive
                    } else {
                        statusLabel.text = i18n.tr("未找到助手或模型")
                        statusLabel.color = theme.palette.normal.negative
                    }
                }
                
                python.call('aichat_backend.get_roles', [], function(rolesResult) {
                    availableRoles = (rolesResult && rolesResult.roles) ? rolesResult.roles : []
                    rolesRefreshed = true
                    finishRefresh()
                })
                
                python.call('aichat_backend.get_agents', [], function(agentsResult) {
                    availableAgents = (agentsResult && agentsResult.agents) ? agentsResult.agents : []
                    agentsRefreshed = true
                    finishRefresh()
                })
            } else {
                statusLabel.text = i18n.tr("刷新失败")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }
    
    function buildDefaultContextOptions() {
        var options = []
        
        // Add "None" option
        options.push({label: i18n.tr("无"), value: "", type: "none"})
        
        // Add agents
        for (var a = 0; a < availableAgents.length; a++) {
            var agent = availableAgents[a]
            var agentLabel = "⚙ " + agent.name
            if (agent.description) {
                agentLabel += " — " + agent.description
            }
            options.push({label: agentLabel, value: agent.name, type: "agent"})
        }
        
        // Add roles
        for (var i = 0; i < availableRoles.length; i++) {
            var role = availableRoles[i]
            var label = "✎ " + role.name
            if (role.model) {
                label += " (" + role.model + ")"
            }
            options.push({label: label, value: role.name, type: "role"})
        }
        
        // Add models
        for (var j = 0; j < availableModels.length; j++) {
            options.push({label: availableModels[j], value: availableModels[j], type: "model"})
        }
        
        return options
    }
    
    function updateDefaultContextSelector() {
        var options = buildDefaultContextOptions()
        var labels = []
        
        for (var i = 0; i < options.length; i++) {
            labels.push(options[i].label)
        }
        
        // Suppress onSelectedIndexChanged side effects while we rebuild the model
        // and restore the correct index (assigning model resets index to 0).
        updatingSelector = true
        defaultContextSelector.model = labels
        
        // Find and select current default context
        var selectedIndex = 0  // Default to "None"
        for (var j = 0; j < options.length; j++) {
            if (options[j].type === defaultContextType && options[j].value === defaultContext) {
                selectedIndex = j
                break
            }
        }
        
        defaultContextSelector.selectedIndex = selectedIndex
        updatingSelector = false
    }
    
    function applyDefaultContext() {
        // Persistence is handled by the backend (set_selected_agent /
        // set_selected_role / sync_settings), which writes to
        // ~/.local/share/aichat/aichat-backend-session.conf.
        
        if (defaultContextType === "agent") {
            // Set agent (clears role via mutual exclusion in backend)
            python.call('aichat_backend.set_selected_agent', [defaultContext], function(result) {
                if (result && result.success) {
                    if (loadingComplete) {
                        statusLabel.text = i18n.tr("已设置默认代理：") + defaultContext
                        statusLabel.color = theme.palette.normal.positive
                    }
                    modelChanged()
                } else {
                    if (loadingComplete) {
                        statusLabel.text = i18n.tr("设置默认代理失败")
                        statusLabel.color = theme.palette.normal.negative
                    }
                }
            })
        } else if (defaultContextType === "role") {
            // Set role (clears agent via mutual exclusion in backend)
            python.call('aichat_backend.set_selected_role', [defaultContext], function(result) {
                if (result && result.success) {
                    if (loadingComplete) {
                        statusLabel.text = i18n.tr("已设置默认角色：") + defaultContext
                        statusLabel.color = theme.palette.normal.positive
                    }
                    modelChanged()
                } else {
                    if (loadingComplete) {
                        statusLabel.text = i18n.tr("设置默认角色失败")
                        statusLabel.color = theme.palette.normal.negative
                    }
                }
            })
        } else if (defaultContextType === "model") {
            // Clear role/agent and set model
            python.call('aichat_backend.set_selected_agent', [""], function(result1) {
                python.call('aichat_backend.set_selected_role', [""], function(result2) {
                    var config = {
                        selected_model: defaultContext
                    }
                    python.call('aichat_backend.sync_settings', [config], function(syncResult) {
                        if (syncResult && syncResult.success) {
                            if (loadingComplete) {
                                statusLabel.text = i18n.tr("已设置默认模型：") + defaultContext
                                statusLabel.color = theme.palette.normal.positive
                            }
                            modelChanged()
                        } else {
                            if (loadingComplete) {
                                statusLabel.text = i18n.tr("设置默认模型失败")
                                statusLabel.color = theme.palette.normal.negative
                            }
                        }
                    })
                })
            })
        } else {
            // Clear role, agent, and use config.yaml default
            python.call('aichat_backend.set_selected_agent', [""], function(result1) {
                python.call('aichat_backend.set_selected_role', [""], function(result2) {
                    if (loadingComplete) {
                        statusLabel.text = i18n.tr("使用 config.yaml 默认值")
                        statusLabel.color = theme.palette.normal.positive
                    }
                    modelChanged()
                })
            })
        }
    }
}
