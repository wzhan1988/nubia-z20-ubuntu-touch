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
    id: providerEditorPage

    property var python

    // Set by Main.qml before the page is pushed, then reload() is called.
    // "" means "create a new connection".
    property string editClient: ""

    signal openModelEditor(string clientName, string modelName)
    signal configChanged()
    signal editorDone()

    // Saved identity ("" = not saved yet)
    property string originalClient: ""

    // Provider type state
    readonly property var providerTypes: ["openai-compatible", "openai", "claude", "gemini", "azure-openai"]
    readonly property var friendlyTypeNames: ({
        "openai-compatible": i18n.tr("兼容 OpenAI 的服务"),
        "openai": i18n.tr("OpenAI"),
        "claude": i18n.tr("Anthropic Claude"),
        "gemini": i18n.tr("Google Gemini"),
        "azure-openai": i18n.tr("Azure OpenAI")
    })
    readonly property var nativeProviders: ["openai", "claude", "gemini", "azure-openai"]
    property var existingNativeTypes: []

    // Field state
    property string fieldType: "openai-compatible"
    property string fieldName: ""
    property string fieldApiBase: ""
    property string fieldApiKey: ""
    property bool apiKeyVisible: false
    property bool updatingSelectors: false

    // Models of this connection (names without the client prefix)
    property var clientModels: []
    property string pendingDeleteModel: ""

    readonly property bool showNameField: fieldType === "openai-compatible"
    readonly property bool showApiBaseField: fieldType === "openai-compatible" || fieldType === "azure-openai"
    readonly property bool nativeTypeAlreadyConfigured: originalClient === ""
                                                          && nativeProviders.indexOf(fieldType) >= 0
                                                          && existingNativeTypes.indexOf(fieldType) >= 0

    function friendlyType(type) {
        return friendlyTypeNames[type] || type
    }

    // Refresh when returning from the model editor so the models list is
    // up to date. (Unsaved edits to the connection fields are reloaded.)
    onVisibleChanged: if (visible) reload()

    function reload() {
        originalClient = editClient
        fieldType = "openai-compatible"
        fieldName = ""
        fieldApiBase = ""
        fieldApiKey = ""
        apiKeyVisible = false
        statusLabel.text = ""

        python.call('aichat_backend.get_config', [], function(result) {
            var newModels = []
            if (result) {
                var types = result.client_types || {}
                var clients = result.available_clients || {}

                // Track which native provider types are already configured
                var existing = []
                var names = Object.keys(types)
                for (var i = 0; i < names.length; i++) {
                    if (nativeProviders.indexOf(types[names[i]]) >= 0) {
                        existing.push(types[names[i]])
                    }
                }
                existingNativeTypes = existing

                // Load this connection's models
                if (editClient !== "") {
                    var models = clients[editClient] || []
                    newModels = models.map(function(m) {
                        var parts = m.split(':')
                        return parts.length > 1 ? parts.slice(1).join(':') : m
                    })
                }
            }
            // Only reassign when the data actually changed: swapping the array
            // makes the Repeater destroy and recreate all delegates, which can
            // destroy a delegate while it is being interacted with.
            if (JSON.stringify(newModels) !== JSON.stringify(clientModels))
                clientModels = newModels

            if (editClient !== "") {
                python.call('aichat_backend.get_client_config', [editClient], function(clientResult) {
                    if (clientResult) {
                        fieldType = clientResult.type || "openai-compatible"
                        fieldName = clientResult.name || ""
                        fieldApiBase = clientResult.api_base || ""
                        fieldApiKey = clientResult.api_key || ""
                    }
                    updateTypeSelector()
                })
            } else {
                updateTypeSelector()
            }
        })
    }

    function updateTypeSelector() {
        updatingSelectors = true
        var labels = []
        for (var i = 0; i < providerTypes.length; i++) {
            labels.push(friendlyType(providerTypes[i]))
        }
        typeSelector.model = labels
        var idx = providerTypes.indexOf(fieldType)
        typeSelector.selectedIndex = idx >= 0 ? idx : 0
        updatingSelectors = false
    }

    KeyboardScroller {
        id: keyboardScroller
        flick: flickable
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

            // Header
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: originalClient === ""
                          ? i18n.tr("新建连接")
                          : i18n.tr("编辑连接")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("编辑中：") + originalClient
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    visible: originalClient !== ""
                }
            }

            // Provider type (selector when creating, fixed label when editing)
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("服务商类型")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                Label {
                    text: friendlyType(fieldType)
                    fontSize: "medium"
                    visible: originalClient !== ""
                }

                ListItem {
                    height: typeSelector.height + units.gu(2)
                    visible: originalClient === ""

                    OptionSelector {
                        id: typeSelector
                        anchors.centerIn: parent

                        onSelectedIndexChanged: {
                            if (updatingSelectors) return
                            if (selectedIndex >= 0 && selectedIndex < providerTypes.length) {
                                fieldType = providerTypes[selectedIndex]
                            }
                        }
                    }
                }

                Label {
                    text: i18n.tr("此服务商已配置过 — 保存将更新现有连接。")
                    fontSize: "x-small"
                    color: theme.palette.normal.activity
                    wrapMode: Text.WordWrap
                    visible: nativeTypeAlreadyConfigured
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Label {
                    text: i18n.tr("适用于 OpenRouter、Ollama 或自定义代理等服务。")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    visible: originalClient === "" && fieldType === "openai-compatible"
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }
            }

            // Connection name (openai-compatible only)
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)
                visible: showNameField

                Label {
                    text: i18n.tr("连接名称")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: nameField.height + units.gu(1)
                    onClicked: nameField.forceActiveFocus()

                    TextField {
                        id: nameField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("例如 openrouter、ollama-local")
                        text: fieldName
                        onTextChanged: fieldName = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !nameField.activeFocus
                            onClicked: nameField.forceActiveFocus()
                        }
                    }
                }
            }

            // API base URL (openai-compatible / azure-openai)
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)
                visible: showApiBaseField

                Label {
                    text: i18n.tr("API 基础地址")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: apiBaseField.height + units.gu(1)
                    onClicked: apiBaseField.forceActiveFocus()

                    TextField {
                        id: apiBaseField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: "https://api.example.com/v1"
                        text: fieldApiBase
                        onTextChanged: fieldApiBase = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !apiBaseField.activeFocus
                            onClicked: apiBaseField.forceActiveFocus()
                        }
                    }
                }
            }

            // API key
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("API 密钥")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: apiKeyRow.height + units.gu(1)

                    Row {
                        id: apiKeyRow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        spacing: units.gu(1)

                        TextField {
                            id: apiKeyField
                            width: parent.width - showKeyButton.width - units.gu(1)
                            echoMode: apiKeyVisible ? TextInput.Normal : TextInput.Password
                            placeholderText: i18n.tr("API 密钥")
                            text: fieldApiKey
                            onTextChanged: fieldApiKey = text
                            onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this
                        }

                        Button {
                            id: showKeyButton
                            text: apiKeyVisible ? i18n.tr("隐藏") : i18n.tr("显示")
                            width: units.gu(9)
                            onClicked: apiKeyVisible = !apiKeyVisible
                        }
                    }
                }

                Label {
                    text: i18n.tr("以明文形式保存在本机。")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                }
            }

            // Save / Delete buttons
            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("保存连接")
                color: theme.palette.normal.positive
                onClicked: saveClient()
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("删除连接")
                color: theme.palette.normal.negative
                visible: originalClient !== ""
                onClicked: PopupUtils.open(deleteClientDialog)
            }

            // Models section (only for a saved connection)
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)
                visible: originalClient !== ""

                Label {
                    text: i18n.tr("模型")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("点击编辑 · 左滑删除")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    visible: clientModels.length > 0
                }

                Label {
                    text: i18n.tr("此连接下还没有模型。")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    visible: clientModels.length === 0
                }

                Repeater {
                    model: clientModels

                    delegate: ListItem {
                        height: units.gu(6)
                        divider.visible: true

                        trailingActions: ListItemActions {
                            actions: [
                                Action {
                                    iconName: "delete"
                                    text: i18n.tr("删除")
                                    onTriggered: {
                                        pendingDeleteModel = modelData
                                        PopupUtils.open(deleteModelDialog)
                                    }
                                }
                            ]
                        }

                        onClicked: openModelEditor(originalClient, modelData)

                        ListItemLayout {
                            anchors.centerIn: parent
                            padding.leading: units.gu(1)
                            title.text: modelData
                        }
                    }
                }

                Button {
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                    text: i18n.tr("新建模型")
                    onClicked: openModelEditor(originalClient, "")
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

    // Delete connection confirmation dialog
    Component {
        id: deleteClientDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除连接？")
            text: i18n.tr("Are you sure you want to delete \"%1\"? All its models will be deleted too. This cannot be undone.").arg(originalClient)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("删除")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    deleteClient()
                }
            }
        }
    }

    // Delete model confirmation dialog
    Component {
        id: deleteModelDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除模型？")
            text: i18n.tr("Are you sure you want to delete the model \"%1\"?").arg(pendingDeleteModel)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("删除")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    deleteModel(pendingDeleteModel)
                }
            }
        }
    }

    function saveClient() {
        if (showNameField && !fieldName.trim()) {
            statusLabel.text = i18n.tr("此服务商类型需要填写名称")
            statusLabel.color = theme.palette.normal.negative
            return
        }
        if (showApiBaseField && !fieldApiBase.trim()) {
            statusLabel.text = i18n.tr("此服务商类型需要填写 API 基础地址")
            statusLabel.color = theme.palette.normal.negative
            return
        }

        var clientConfig = {
            type: fieldType,
            name: showNameField ? (fieldName.trim() || null) : null,
            api_base: showApiBaseField ? (fieldApiBase.trim() || null) : null,
            api_key: fieldApiKey.trim() || null
        }

        statusLabel.text = i18n.tr("正在保存连接…")
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.save_client_config', [clientConfig], function(result) {
            if (result && result.success) {
                statusLabel.text = result.message || i18n.tr("连接已保存")
                statusLabel.color = theme.palette.normal.positive
                var identifier = showNameField ? fieldName.trim() : fieldType

                // Renaming an openai-compatible connection creates a new entry;
                // remove the old one so no stale copy remains.
                var oldClient = originalClient
                if (oldClient !== "" && oldClient !== identifier && showNameField) {
                    python.call('aichat_backend.delete_client_config', [oldClient], function(deleteResult) {
                        // Best-effort cleanup; the new connection is saved either way
                    })
                }

                originalClient = identifier
                editClient = identifier
                configChanged()
                reload()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }

    function deleteClient() {
        python.call('aichat_backend.delete_client_config', [originalClient], function(result) {
            if (result && result.success) {
                configChanged()
                editorDone()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }

    function deleteModel(modelName) {
        if (!modelName) return

        python.call('aichat_backend.delete_model_config', [originalClient, modelName], function(result) {
            if (result && result.success) {
                statusLabel.text = result.message || i18n.tr("模型已删除")
                statusLabel.color = theme.palette.normal.positive
                configChanged()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
            pendingDeleteModel = ""
            reload()
        })
    }
}
