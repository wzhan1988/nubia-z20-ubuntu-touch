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
import Lomiri.Content 1.3
import QtQuick.Controls 2.2 as QQC2
import QtQuick.Layouts 1.3
import QtQuick.Window 2.2
import Qt.labs.settings 1.0
import io.thp.pyotherside 1.4

    MainView {
        id: root
        objectName: 'mainView'
        applicationName: 'aichat'
        automaticOrientation: true
        // NOTE: anchorToKeyboard is intentionally NOT used. On Lomiri it
        // translates the whole MainView (header included) up above the OSK,
        // pushing the PageHeader off-screen. Keyboard avoidance is handled
        // locally: ChatWindow shifts only its input bar (see its bottomMargin
        // binding), and settings pages use KeyboardScroller.

        width: units.gu(45)
        height: units.gu(75)

        property int currentPageIndex: 0
        property var chatHistory: []
        property var pastChats: []
        property string currentModelName: ""
        property string currentModelShort: ""  // short display name (falls back to heuristic)
        property string currentRoleName: ""
        property string currentRoleShort: ""
        property string currentRoleModel: ""   // model pinned by the active role ("" = unpinned)
        property string currentAgentName: ""
        property string currentAgentShort: ""
        // Roles, agents, and models available for quick switching in the chat header
        property var availableRoles: []
        property var availableAgents: []
        property var availableModels: []
        property var rolePickerPopover: null
        property string pendingShareText: ""
        // Pending inbound share data (held while the role/model picker is shown)
        property var inboundShareUrls: []
        property string inboundShareText: ""

    // Content Hub handler for receiving shared content from other apps
    ContentHubHandler {
        id: contentHubHandler

        onFilesReceived: {
            var sharedText = (text !== undefined && text !== null) ? ("" + text) : ""
            console.log("Main.qml: Content received via Content Hub - urls:", urls.length, "text length:", sharedText.length)

            // Stash the data and show the role/model picker first
            root.inboundShareUrls = urls
            root.inboundShareText = sharedText
            pageStack.push(inboundSharePage)
        }
    }

    QQC2.StackView {
        id: pageStack
        anchors.fill: parent
        initialItem: chatPage
    }

    Page {
            id: chatPage
            objectName: "chatPage"
            
            header: PageHeader {
                id: chatHeader
                
                contents: Row {
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: units.gu(1)
                    
                    Label {
                        text: i18n.tr('AIChat')
                        fontSize: "large"
                        font.weight: Font.DemiBold
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    
                    Label {
                        id: contextLabel
                        // Short names keep this compact; cap + elide as a
                        // safety net so it can never overflow behind the
                        // trailing action bar (+, history, settings).
                        property string modelLabel: currentModelShort || shortModelName(currentRoleModel || currentModelName)
                        text: currentAgentName
                              ? "⚙ (" + (currentAgentShort || currentAgentName) + ") ▾"
                              : (currentRoleName
                                 ? "✎ (" + (currentRoleShort || currentRoleName) + " · " + modelLabel + ") ▾"
                                 : (currentModelName ? "✎ (" + modelLabel + ") ▾" : "▾"))
                        fontSize: "medium"
                        color: theme.palette.normal.backgroundSecondaryText
                        anchors.verticalCenter: parent.verticalCenter
                        textFormat: Text.PlainText
                        width: Math.min(implicitWidth, units.gu(28))
                        elide: Text.ElideRight
                        maximumLineCount: 1

                        MouseArea {
                            anchors.fill: parent
                            onClicked: root.openRolePicker()
                            hoverEnabled: true
                        }
                    }
                }
                
                trailingActionBar {
                    actions: [
                        Action {
                            iconName: "settings"
                            text: i18n.tr("设置")
                            onTriggered: pageStack.push(settingsPage)
                        },
                        Action {
                            iconName: "history"
                            text: i18n.tr("聊天记录")
                            onTriggered: pageStack.push(historyPage)
                        },
                        Action {
                            iconName: "add"
                            text: i18n.tr("新对话")
                            onTriggered: chatWindow.clearMessages()
                        }
                    ]
                }
            }

            ChatWindow {
                id: chatWindow
                anchors {
                    top: chatHeader.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onModelContextChanged: updateCurrentContext()
                onShareContextRequested: {
                    root.pendingShareText = text
                    pageStack.push(sharePage)
                }
                onAttachmentRequested: {
                    pageStack.push(importPage)
                }
            }
        }

        Page {
            id: settingsPage
            objectName: "settingsPage"
            visible: false
            
            header: PageHeader {
                title: i18n.tr('设置')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            BasicSettingsPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onModelChanged: updateCurrentContext()
                onOpenAssistants: pageStack.push(assistantsListPage)
                onOpenProviders: pageStack.push(providersListPage)
                onOpenFunctionSettings: pageStack.push(functionSettingsPage)
            }
        }

        Page {
            id: assistantsListPage
            objectName: "assistantsListPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('助手')
                flickable: null
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
                trailingActionBar {
                    actions: [
                        Action {
                            iconName: "add"
                            text: i18n.tr("新建助手")
                            onTriggered: openAssistantEditor("", "")
                        },
                        Action {
                            iconName: "help"
                            text: i18n.tr("帮助")
                            onTriggered: pageStack.push(helpAssistantsPage)
                        }
                    ]
                }
            }

            AssistantsListPage {
                id: assistantsListContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onOpenEditor: openAssistantEditor(itemType, itemName)
                onModelChanged: updateCurrentContext()
            }
        }

        Page {
            id: assistantEditorPage
            objectName: "assistantEditorPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('助手')
                flickable: null
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            AssistantEditorPage {
                id: assistantEditorContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onEditorDone: pageStack.pop()
                onModelChanged: updateCurrentContext()
            }
        }

        Page {
            id: functionSettingsPage
            objectName: "functionSettingsPage"
            visible: false
            
            header: PageHeader {
                title: i18n.tr('工具')
                flickable: null
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
                trailingActionBar {
                    actions: [
                        Action {
                            iconName: "help"
                            text: i18n.tr("帮助")
                            onTriggered: pageStack.push(helpFunctionsPage)
                        }
                    ]
                }
            }

            FunctionSettingsPage {
                id: functionSettingsContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onOpenAdvancedSettings: pageStack.push(advancedFunctionSettingsPage)
            }
        }

        Page {
            id: advancedFunctionSettingsPage
            objectName: "advancedFunctionSettingsPage"
            visible: false
            
            header: PageHeader {
                title: i18n.tr('高级：AppArmor')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            AdvancedFunctionSettingsPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
            }
        }

        Page {
            id: providersListPage
            objectName: "providersListPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('连接')
                flickable: null
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
                trailingActionBar {
                    actions: [
                        Action {
                            iconName: "add"
                            text: i18n.tr("新建连接")
                            onTriggered: openProviderEditor("")
                        },
                        Action {
                            iconName: "help"
                            text: i18n.tr("帮助")
                            onTriggered: pageStack.push(helpModelsPage)
                        }
                    ]
                }
            }

            ProvidersListPage {
                id: providersListContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                // NOTE: must be qualified with root. — an unqualified call
                // resolves to the ProvidersListPage signal itself, which
                // re-emits itself recursively until the stack overflows.
                onOpenProviderEditor: root.openProviderEditor(clientName)
                onConfigChanged: updateCurrentContext()
            }
        }

        Page {
            id: providerEditorPage
            objectName: "providerEditorPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('连接')
                flickable: null
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            ProviderEditorPage {
                id: providerEditorContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                // NOTE: root.-qualified for the same shadowing reason as above.
                onOpenModelEditor: root.openModelEditor(clientName, modelName)
                onConfigChanged: updateCurrentContext()
                onEditorDone: pageStack.pop()
            }
        }

        Page {
            id: modelEditorPage
            objectName: "modelEditorPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('模型')
                flickable: null
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            ModelEditorPage {
                id: modelEditorContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onConfigChanged: updateCurrentContext()
                onEditorDone: pageStack.pop()
            }
        }

        Page {
            id: sharePage
            objectName: "sharePage"
            visible: false
            
            header: PageHeader {
                title: i18n.tr('分享到…')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("取消")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            ContentSharePage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                textContent: pendingShareText
                onShareCompleted: pageStack.pop()
                onShareCancelled: pageStack.pop()
            }
        }

        Page {
            id: inboundSharePage
            objectName: "inboundSharePage"
            visible: false

            header: PageHeader {
                title: i18n.tr('选择角色 / 模型')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("取消")
                            onTriggered: {
                                root.inboundShareUrls = []
                                root.inboundShareText = ""
                                pageStack.pop()
                            }
                        }
                    ]
                }
            }

            InboundSharePage {
                id: inboundShareContent
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                pendingUrls: root.inboundShareUrls
                pendingText: root.inboundShareText

                onAccepted: {
                    // Apply the shared content to the chat
                    chatWindow.clearMessages()
                    updateCurrentContext()
                    if (root.inboundShareUrls.length > 0) {
                        chatWindow.attachFiles(root.inboundShareUrls)
                    }
                    if (root.inboundShareText.length > 0) {
                        chatWindow.insertText(root.inboundShareText)
                    }
                    root.inboundShareUrls = []
                    root.inboundShareText = ""
                    pageStack.pop()
                }
                onCancelled: {
                    root.inboundShareUrls = []
                    root.inboundShareText = ""
                    pageStack.pop()
                }
            }
        }

        Page {
            id: importPage
            objectName: "importPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('添加文件…')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("取消")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            ContentImportPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                onImportCompleted: {
                    chatWindow.attachFiles(urls)
                    pageStack.pop()
                }
                onImportCancelled: {
                    pageStack.pop()
                }
            }
        }

        Page {
            id: helpModelsPage
            objectName: "helpModelsPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('模型帮助')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            HelpModelsPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
            }
        }

        Page {
            id: helpAssistantsPage
            objectName: "helpAssistantsPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('助手帮助')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            HelpAssistantsPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
            }
        }

        Page {
            id: helpFunctionsPage
            objectName: "helpFunctionsPage"
            visible: false

            header: PageHeader {
                title: i18n.tr('工具帮助')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            HelpFunctionsPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
            }
        }

        Page {
            id: historyPage
            objectName: "historyPage"
            visible: false
            
            header: PageHeader {
                title: i18n.tr('聊天记录')
                leadingActionBar {
                    actions: [
                        Action {
                            iconName: "back"
                            text: i18n.tr("返回")
                            onTriggered: pageStack.pop()
                        }
                    ]
                }
            }

            ChatHistoryPage {
                anchors {
                    top: parent.header.bottom
                    left: parent.left
                    right: parent.right
                    bottom: parent.bottom
                }
                python: python
                onChatSelected: {
                    // Load selected chat
                    chatWindow.loadChat(chatData)
                    pageStack.pop()
                }
            }
        }

    Python {
        id: python

    Component.onCompleted: {
            addImportPath(Qt.resolvedUrl('../src/'));

            importModule('aichat_backend', function() {
                // Module imported successfully
            });
        }

        onError: {
            // Handle Python errors silently
        }
    }

    // Persisted cache of the last-known header selection so the label can be
    // shown instantly on launch, before Python finishes importing.
    Settings {
        id: headerCache
        category: "aichat-header-cache"
        property string modelName: ""
        property string roleName: ""
        property string agentName: ""
        property string modelShort: ""
        property string roleShort: ""
        property string agentShort: ""
    }

    function openAssistantEditor(itemType, itemName) {
        assistantEditorContent.editType = itemType
        assistantEditorContent.editName = itemName
        assistantEditorContent.reload()
        pageStack.push(assistantEditorPage)
    }

    function openProviderEditor(clientName) {
        providerEditorContent.editClient = clientName
        providerEditorContent.reload()
        pageStack.push(providerEditorPage)
    }

    function openModelEditor(clientName, modelName) {
        modelEditorContent.editClient = clientName
        modelEditorContent.editModel = modelName
        modelEditorContent.reload()
        pageStack.push(modelEditorPage)
    }

    function shortModelName(modelId) {
        // Display only the part after the provider prefix: "ollama:zephyr" -> "zephyr"
        if (!modelId) return ""
        var idx = modelId.indexOf(":")
        return idx >= 0 ? modelId.substring(idx + 1) : modelId
    }

    function updateCurrentContext() {
        // Lightweight lookup - reads only the current model/role/agent from the
        // backend's in-memory session_config (no config.yaml parse).
        python.call('aichat_backend.get_current_context', [], function(result) {
            if (result && result.selected_model) {
                currentModelName = result.selected_model
            } else {
                currentModelName = ""
            }

            if (result && result.selected_role) {
                currentRoleName = result.selected_role
            } else {
                currentRoleName = ""
            }

            currentRoleModel = (result && result.selected_role_model) || ""
            currentModelShort = (result && result.selected_model_short) || ""
            currentRoleShort = (result && result.selected_role_short) || ""
            currentAgentShort = (result && result.selected_agent_short) || ""

            if (result && result.selected_agent) {
                currentAgentName = result.selected_agent
            } else {
                currentAgentName = ""
            }

            // Persist for an instant header paint on the next launch
            headerCache.modelName = currentModelName
            headerCache.roleName = currentRoleName
            headerCache.agentName = currentAgentName
            headerCache.modelShort = currentModelShort
            headerCache.roleShort = currentRoleShort
            headerCache.agentShort = currentAgentShort
        })
    }

    function openRolePicker() {
        // Load latest roles, agents, and models from backend each time the picker is opened
        python.call('aichat_backend.get_roles', [], function(rolesResult) {
            availableRoles = (rolesResult && rolesResult.roles) ? rolesResult.roles : []
            
            python.call('aichat_backend.get_agents', [], function(agentsResult) {
                availableAgents = (agentsResult && agentsResult.agents) ? agentsResult.agents : []
                
                python.call('aichat_backend.get_config', [], function(configResult) {
                    availableModels = (configResult && configResult.available_models) ? configResult.available_models : []
                    
                    if (rolePickerPopover) {
                        PopupUtils.close(rolePickerPopover)
                        rolePickerPopover = null
                    }
                    rolePickerPopover = PopupUtils.open(rolePickerComponent, chatHeader)
                })
            })
        })
    }
    
    Component.onCompleted: {
        // Show the last-known selection instantly from the persisted cache so
        // the header isn't blank while Python imports; updateCurrentContext()
        // below confirms/updates it once the backend is ready.
        currentModelName = headerCache.modelName
        currentRoleName = headerCache.roleName
        currentAgentName = headerCache.agentName
        currentModelShort = headerCache.modelShort
        currentRoleShort = headerCache.roleShort
        currentAgentShort = headerCache.agentShort

        // Load current role/model context
        updateCurrentContext()
        
        // Load app config and check first run
        python.call('aichat_backend.get_app_config', [], function(result) {
            if (result && result.firstRun) {
                PopupUtils.open(welcomeDialogComponent)
                // Update app config to mark first run as complete
                python.call('aichat_backend.update_app_config', [{'firstRun': false}], function(updateResult) {
                    // First run setup completed
                })
            }
        })
    }
    
    Component {
        id: welcomeDialogComponent
        WelcomeDialog {
            onSetupRequested: {
                pageStack.push(settingsPage)
            }
        }
    }

    Component {
        id: rolePickerComponent
        Popover {
            id: rolePicker

            Flickable {
                width: units.gu(40)
                height: Math.min(contentHeight, units.gu(55))
                contentHeight: pickerColumn.height
                clip: true

                Column {
                    id: pickerColumn
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                    }
                    spacing: 0

                    // "None" option to clear agent/role
                    ListItem {
                        height: units.gu(6)
                        visible: availableAgents.length > 0 || availableRoles.length > 0
                        divider.visible: true

                        ListItemLayout {
                            anchors.centerIn: parent

                            title.text: i18n.tr("无（仅使用模型）")
                            title.color: currentRoleName === "" && currentAgentName === ""
                                         ? theme.palette.normal.positive
                                         : theme.palette.normal.backgroundTertiaryText

                            Icon {
                                SlotsLayout.position: SlotsLayout.Leading
                                width: units.gu(2.5)
                                height: units.gu(2.5)
                                name: "clear"
                                color: title.color
                            }

                            Icon {
                                SlotsLayout.position: SlotsLayout.Trailing
                                width: units.gu(2)
                                height: units.gu(2)
                                name: "tick"
                                visible: currentRoleName === "" && currentAgentName === ""
                                color: theme.palette.normal.positive
                            }
                        }

                        onClicked: {
                            python.call('aichat_backend.set_selected_agent', [""], function(result) {
                                python.call('aichat_backend.set_selected_role', [""], function(result2) {
                                    updateCurrentContext()
                                    chatWindow.clearMessages()
                                })
                            })
                            PopupUtils.close(rolePicker)
                            rolePickerPopover = null
                        }
                    }

                    // ── Agents section ──
                    Item {
                        width: parent.width
                        height: units.gu(4)
                        visible: availableAgents.length > 0

                        Row {
                            anchors {
                                left: parent.left
                                leftMargin: units.gu(2)
                                verticalCenter: parent.verticalCenter
                            }
                            spacing: units.gu(1)

                            Icon {
                                name: "settings"
                                width: units.gu(2)
                                height: units.gu(2)
                                color: theme.palette.normal.backgroundSecondaryText
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Label {
                                text: i18n.tr("代理")
                                fontSize: "small"
                                font.weight: Font.DemiBold
                                color: theme.palette.normal.backgroundSecondaryText
                                font.capitalization: Font.AllUppercase
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    Repeater {
                        model: availableAgents

                        delegate: ListItem {
                            height: units.gu(6)
                            divider.visible: false

                            property bool isActive: currentAgentName === (modelData.name || "")

                            // Subtle highlight for the active item
                            Rectangle {
                                anchors.fill: parent
                                color: isActive ? Qt.rgba(theme.palette.normal.positive.r,
                                                          theme.palette.normal.positive.g,
                                                          theme.palette.normal.positive.b, 0.12)
                                               : "transparent"
                            }

                            ListItemLayout {
                                anchors.centerIn: parent
                                padding.leading: units.gu(4)

                                title.text: modelData.name || ""
                                title.font.weight: isActive ? Font.DemiBold : Font.Normal
                                subtitle.text: modelData.description || ""
                                subtitle.maximumLineCount: 1
                                subtitle.elide: Text.ElideRight

                                Icon {
                                    SlotsLayout.position: SlotsLayout.Trailing
                                    width: units.gu(2)
                                    height: units.gu(2)
                                    name: "tick"
                                    visible: isActive
                                    color: theme.palette.normal.positive
                                }
                            }

                            onClicked: {
                                var agentName = modelData.name
                                if (agentName && agentName !== "") {
                                    python.call('aichat_backend.set_selected_agent', [agentName], function(result) {
                                        updateCurrentContext()
                                        chatWindow.clearMessages()
                                    })
                                }
                                PopupUtils.close(rolePicker)
                                rolePickerPopover = null
                            }
                        }
                    }

                    // ── Roles section ──
                    Item {
                        width: parent.width
                        height: units.gu(4)
                        visible: availableRoles.length > 0

                        Row {
                            anchors {
                                left: parent.left
                                leftMargin: units.gu(2)
                                verticalCenter: parent.verticalCenter
                            }
                            spacing: units.gu(1)

                            Icon {
                                name: "contact"
                                width: units.gu(2)
                                height: units.gu(2)
                                color: theme.palette.normal.backgroundSecondaryText
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Label {
                                text: i18n.tr("角色")
                                fontSize: "small"
                                font.weight: Font.DemiBold
                                color: theme.palette.normal.backgroundSecondaryText
                                font.capitalization: Font.AllUppercase
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    Repeater {
                        model: availableRoles

                        delegate: ListItem {
                            height: units.gu(6)
                            divider.visible: false

                            property bool isActive: currentRoleName === (modelData.name || "")

                            Rectangle {
                                anchors.fill: parent
                                color: isActive ? Qt.rgba(theme.palette.normal.positive.r,
                                                          theme.palette.normal.positive.g,
                                                          theme.palette.normal.positive.b, 0.12)
                                               : "transparent"
                            }

                            ListItemLayout {
                                anchors.centerIn: parent
                                padding.leading: units.gu(4)

                                title.text: modelData.name || ""
                                title.font.weight: isActive ? Font.DemiBold : Font.Normal
                                subtitle.text: modelData.model
                                               ? i18n.tr("固定模型：") + shortModelName(modelData.model)
                                               : i18n.tr("使用你选择的模型")
                                subtitle.maximumLineCount: 1
                                subtitle.elide: Text.ElideRight

                                Icon {
                                    SlotsLayout.position: SlotsLayout.Trailing
                                    width: units.gu(2)
                                    height: units.gu(2)
                                    name: "tick"
                                    visible: isActive
                                    color: theme.palette.normal.positive
                                }
                            }

                            onClicked: {
                                var roleName = modelData.name
                                if (roleName && roleName !== "") {
                                    python.call('aichat_backend.set_selected_role', [roleName], function(result) {
                                        updateCurrentContext()
                                        chatWindow.clearMessages()
                                    })
                                }
                                PopupUtils.close(rolePicker)
                                rolePickerPopover = null
                            }
                        }
                    }

                    // ── Models section ──
                    Item {
                        width: parent.width
                        height: units.gu(4)
                        visible: availableModels.length > 0

                        Row {
                            anchors {
                                left: parent.left
                                leftMargin: units.gu(2)
                                verticalCenter: parent.verticalCenter
                            }
                            spacing: units.gu(1)

                            Icon {
                                name: "computer-symbolic"
                                width: units.gu(2)
                                height: units.gu(2)
                                color: theme.palette.normal.backgroundSecondaryText
                                anchors.verticalCenter: parent.verticalCenter
                            }
                            Label {
                                text: i18n.tr("模型")
                                fontSize: "small"
                                font.weight: Font.DemiBold
                                color: theme.palette.normal.backgroundSecondaryText
                                font.capitalization: Font.AllUppercase
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    // Caption explaining role/model interaction
                    Item {
                        width: parent.width
                        height: roleModelCaption.height + units.gu(1.5)
                        visible: currentRoleName !== ""

                        Label {
                            id: roleModelCaption
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                leftMargin: units.gu(4)
                                rightMargin: units.gu(2)
                            }
                            text: currentRoleModel !== ""
                                  ? i18n.tr("\"%1\" fixes its model — picking a model here leaves the role.").arg(currentRoleName)
                                  : i18n.tr("Used together with \"%1\".").arg(currentRoleName)
                            fontSize: "x-small"
                            color: theme.palette.normal.backgroundSecondaryText
                            wrapMode: Text.WordWrap
                        }
                    }

                    Repeater {
                        model: availableModels

                        delegate: ListItem {
                            height: units.gu(6)
                            divider.visible: false

                            // A model is "in use" when it matches the selected model and
                            // no agent is active, and either no role is active or the
                            // active role doesn't pin its own model.
                            property bool isActive: currentModelName === (modelData || "")
                                                    && currentAgentName === ""
                                                    && (currentRoleName === "" || currentRoleModel === "")

                            Rectangle {
                                anchors.fill: parent
                                color: isActive ? Qt.rgba(theme.palette.normal.positive.r,
                                                          theme.palette.normal.positive.g,
                                                          theme.palette.normal.positive.b, 0.12)
                                               : "transparent"
                            }

                            ListItemLayout {
                                anchors.centerIn: parent
                                padding.leading: units.gu(4)

                                title.text: shortModelName(modelData || "")
                                title.font.weight: isActive ? Font.DemiBold : Font.Normal
                                subtitle.text: {
                                    var idx = (modelData || "").indexOf(":")
                                    return idx >= 0 ? modelData.substring(0, idx) : ""
                                }
                                subtitle.maximumLineCount: 1
                                subtitle.elide: Text.ElideRight

                                Icon {
                                    SlotsLayout.position: SlotsLayout.Trailing
                                    width: units.gu(2)
                                    height: units.gu(2)
                                    name: "tick"
                                    visible: isActive
                                    color: theme.palette.normal.positive
                                }
                            }

                            onClicked: {
                                var modelName = modelData
                                if (!modelName || modelName === "") {
                                    PopupUtils.close(rolePicker)
                                    rolePickerPopover = null
                                    return
                                }

                                if (currentRoleName !== "" && currentRoleModel === "") {
                                    // Unpinned role stays active: switch only the model
                                    // used together with the role.
                                    python.call('aichat_backend.sync_settings', [{selected_model: modelName}], function(syncResult) {
                                        updateCurrentContext()
                                        chatWindow.clearMessages()
                                    })
                                } else {
                                    // Model-only mode (also entered when leaving a
                                    // pinned-model role or an agent).
                                    python.call('aichat_backend.set_selected_agent', [""], function(result0) {
                                        python.call('aichat_backend.set_selected_role', [""], function(result) {
                                            python.call('aichat_backend.sync_settings', [{selected_model: modelName}], function(syncResult) {
                                                updateCurrentContext()
                                                chatWindow.clearMessages()
                                            })
                                        })
                                    })
                                }
                                PopupUtils.close(rolePicker)
                                rolePickerPopover = null
                            }
                        }
                    }
                }
            }
        }
    }
}
