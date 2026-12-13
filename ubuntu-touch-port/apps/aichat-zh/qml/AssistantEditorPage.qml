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
    id: editorPage

    property var python

    // Set by Main.qml before the page is pushed, then reload() is called.
    // editType: "" (new), "role" (simple assistant) or "agent" (advanced).
    property string editType: ""
    property string editName: ""

    signal editorDone()
    signal modelChanged()

    // What is currently saved on disk ("" = not saved yet)
    property string originalType: ""
    property string originalName: ""
    property bool isActive: false

    property var availableModels: []
    property var availableTools: []
    property bool updatingSelectors: false

    // Field state
    property string fieldName: ""
    property string fieldShortName: ""
    property bool shortNameEdited: false
    property string fieldDescription: ""
    property string fieldInstructions: ""
    property string fieldModel: ""        // "" = no fixed model
    property string fieldStarters: ""     // one per line
    property var selectedTools: []
    property bool advancedVisible: false

    // Smart default for the short name: keep if short enough, otherwise
    // truncate at a word boundary with an ellipsis. Mirrors
    // shorten_display_name() in the backend.
    function suggestShortName(name) {
        var n = (name || "").trim()
        if (n.length <= 16) return n
        var cut = n.substring(0, 16)
        var sp = cut.lastIndexOf(" ")
        if (sp > 0) cut = cut.substring(0, sp)
        return cut.replace(/\s+$/, "") + "…"
    }

    function reload() {
        originalType = editType
        originalName = editName
        isActive = false
        fieldName = ""
        fieldShortName = ""
        shortNameEdited = false
        fieldDescription = ""
        fieldInstructions = ""
        fieldModel = ""
        fieldStarters = ""
        selectedTools = []
        advancedVisible = false
        statusLabel.text = ""

        python.call('aichat_backend.get_config', [], function(configResult) {
            availableModels = (configResult && configResult.available_models) || []
            var selectedRole = (configResult && configResult.selected_role) || ""
            var selectedAgent = (configResult && configResult.selected_agent) || ""

            python.call('aichat_backend.get_functions', [], function(toolsResult) {
                availableTools = (toolsResult && toolsResult.functions) || []

                if (editType === "role" && editName !== "") {
                    isActive = (editName === selectedRole)
                    python.call('aichat_backend.get_roles', [], function(rolesResult) {
                        var roles = (rolesResult && rolesResult.roles) || []
                        for (var i = 0; i < roles.length; i++) {
                            if (roles[i].name === editName) {
                                fieldName = roles[i].name || ""
                                if (roles[i].short_name) {
                                    fieldShortName = roles[i].short_name
                                    shortNameEdited = true
                                }
                                fieldInstructions = roles[i].prompt || ""
                                fieldModel = roles[i].model || ""
                                break
                            }
                        }
                        updateModelSelector()
                    })
                } else if (editType === "agent" && editName !== "") {
                    isActive = (editName === selectedAgent)
                    python.call('aichat_backend.get_agent_detail', [editName], function(detail) {
                        if (detail) {
                            fieldName = detail.name || ""
                            fieldDescription = detail.description || ""
                            fieldInstructions = detail.instructions || ""
                            var starters = detail.conversation_starters || []
                            fieldStarters = starters.join("\n")
                            var overrides = detail.config_overrides || {}
                            if (overrides.short_name) {
                                fieldShortName = overrides.short_name
                                shortNameEdited = true
                            }
                            fieldModel = overrides.model || ""
                            var toolsStr = overrides.use_tools || ""
                            selectedTools = toolsStr ? toolsStr.split(',').map(function(t) { return t.trim() }).filter(function(t) { return t !== "" }) : []
                            advancedVisible = fieldDescription !== "" || fieldStarters !== "" || selectedTools.length > 0
                        }
                        updateModelSelector()
                    })
                } else {
                    // New assistant
                    updateModelSelector()
                }
            })
        })
    }

    function updateModelSelector() {
        updatingSelectors = true
        var labels = [i18n.tr("（无 — 使用默认模型）")]
        for (var i = 0; i < availableModels.length; i++) {
            labels.push(availableModels[i])
        }
        modelSelector.model = labels
        var idx = 0
        if (fieldModel) {
            var mi = availableModels.indexOf(fieldModel)
            if (mi >= 0) idx = mi + 1
        }
        modelSelector.selectedIndex = idx
        updatingSelectors = false
    }

    function hasAdvancedContent() {
        return fieldDescription.trim() !== ""
               || fieldStarters.trim() !== ""
               || selectedTools.length > 0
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
                    text: originalName === ""
                          ? i18n.tr("新建助手")
                          : i18n.tr("编辑助手")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: {
                        if (originalType === "agent")
                            return i18n.tr("高级助手 — 可使用工具与开场话题。")
                        if (originalType === "role")
                            return i18n.tr("简单助手 — 包含名称、指令和可选的固定模型。")
                        return i18n.tr("简单助手由名称、指令和可选的固定模型组成。若在下方添加工具或开场话题，就会变成高级助手。")
                    }
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Label {
                    text: i18n.tr("✓ 当前正在使用此助手")
                    fontSize: "small"
                    color: theme.palette.normal.positive
                    visible: isActive
                }
            }

            // Name
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("名称")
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
                        placeholderText: i18n.tr("例如 编程助手、厨师、家教")
                        text: fieldName
                        onTextChanged: {
                            fieldName = text
                            if (!shortNameEdited) fieldShortName = suggestShortName(text)
                        }
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !nameField.activeFocus
                            onClicked: nameField.forceActiveFocus()
                        }
                    }
                }

                Label {
                    text: i18n.tr("短名称（用于聊天窗口）")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: shortNameField.height + units.gu(1)
                    onClicked: shortNameField.forceActiveFocus()

                    TextField {
                        id: shortNameField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("自动")
                        text: fieldShortName
                        onTextChanged: {
                            fieldShortName = text
                            // Only mark user-edited on real typing, not on
                            // programmatic updates from the auto-suggestion.
                            if (shortNameField.activeFocus) shortNameEdited = true
                        }
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !shortNameField.activeFocus
                            onClicked: shortNameField.forceActiveFocus()
                        }
                    }
                }
            }

            // Fixed model (optional)
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("固定模型（可选）")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                Label {
                    text: i18n.tr("设置后，该助手始终使用这个模型；未设置时，可在聊天标题栏中选择模型。")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                ListItem {
                    height: modelSelector.height + units.gu(2)

                    OptionSelector {
                        id: modelSelector
                        anchors.centerIn: parent

                        onSelectedIndexChanged: {
                            if (updatingSelectors) return
                            if (selectedIndex <= 0) {
                                fieldModel = ""
                            } else if (selectedIndex - 1 < availableModels.length) {
                                fieldModel = availableModels[selectedIndex - 1]
                            }
                        }
                    }
                }
            }

            // Instructions
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("指令（系统提示词）")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: instructionsArea.height + units.gu(1)
                    onClicked: instructionsArea.forceActiveFocus()

                    TextArea {
                        id: instructionsArea
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        height: units.gu(16)
                        text: fieldInstructions
                        wrapMode: Text.Wrap
                        onTextChanged: fieldInstructions = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !instructionsArea.activeFocus
                            onClicked: instructionsArea.forceActiveFocus()
                        }
                    }
                }
            }

            // Advanced section toggle
            ListItem {
                height: units.gu(5)
                onClicked: advancedVisible = !advancedVisible

                Row {
                    anchors {
                        left: parent.left
                        right: parent.right
                        verticalCenter: parent.verticalCenter
                        margins: units.gu(1)
                    }
                    spacing: units.gu(1)

                    Icon {
                        name: advancedVisible ? "down" : "next"
                        width: units.gu(2)
                        height: units.gu(2)
                        anchors.verticalCenter: parent.verticalCenter
                    }

                    Label {
                        text: i18n.tr("高级：工具与开场话题")
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }

            // Advanced section
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)
                visible: advancedVisible

                Label {
                    text: i18n.tr("使用以下任一选项都会保存为高级助手（代理）。")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Label {
                    text: i18n.tr("描述")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: descriptionField.height + units.gu(1)
                    onClicked: descriptionField.forceActiveFocus()

                    TextField {
                        id: descriptionField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("列表中显示的简短描述")
                        text: fieldDescription
                        onTextChanged: fieldDescription = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !descriptionField.activeFocus
                            onClicked: descriptionField.forceActiveFocus()
                        }
                    }
                }

                Label {
                    text: i18n.tr("开场话题（每行一个）")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: startersArea.height + units.gu(1)
                    onClicked: startersArea.forceActiveFocus()

                    TextArea {
                        id: startersArea
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        height: units.gu(8)
                        text: fieldStarters
                        wrapMode: Text.Wrap
                        onTextChanged: fieldStarters = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !startersArea.activeFocus
                            onClicked: startersArea.forceActiveFocus()
                        }
                    }
                }

                Label {
                    text: i18n.tr("已启用的工具")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                Label {
                    text: i18n.tr("暂无可用工具。请先在功能设置中部署工具。")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    visible: availableTools.length === 0
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                }

                Repeater {
                    model: availableTools

                    delegate: ListItem {
                        height: units.gu(5)

                        Row {
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                margins: units.gu(1)
                            }
                            spacing: units.gu(1)

                            CheckBox {
                                id: toolCheck
                                checked: selectedTools.indexOf(modelData.name) >= 0
                                anchors.verticalCenter: parent.verticalCenter

                                onCheckedChanged: {
                                    var tools = selectedTools.slice()
                                    var idx = tools.indexOf(modelData.name)
                                    if (checked && idx < 0) {
                                        tools.push(modelData.name)
                                    } else if (!checked && idx >= 0) {
                                        tools.splice(idx, 1)
                                    }
                                    selectedTools = tools
                                }
                            }

                            Column {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width - toolCheck.width - units.gu(1)

                                Label {
                                    text: modelData.name || ""
                                    fontSize: "small"
                                }

                                Label {
                                    text: modelData.description || ""
                                    fontSize: "x-small"
                                    color: theme.palette.normal.backgroundSecondaryText
                                    wrapMode: Text.WordWrap
                                    width: parent.width
                                    visible: text !== ""
                                }
                            }
                        }
                    }
                }
            }

            // Action buttons
            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("保存助手")
                color: theme.palette.normal.positive
                enabled: fieldName.trim() !== "" && fieldInstructions.trim() !== ""
                onClicked: saveAssistant()
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: isActive ? i18n.tr("停用（直接使用模型）") : i18n.tr("设为当前助手")
                enabled: originalName !== ""
                onClicked: toggleActive()
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("测试助手")
                enabled: originalName !== ""
                onClicked: testAssistant()
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("删除助手")
                color: theme.palette.normal.negative
                visible: originalName !== ""
                onClicked: PopupUtils.open(deleteDialog)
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
        id: deleteDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除助手？")
            text: i18n.tr("Are you sure you want to delete \"%1\"? This cannot be undone.").arg(originalName)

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

    // Conversion confirmation dialog (simple -> advanced)
    Component {
        id: convertDialog
        Dialog {
            id: dialog
            title: i18n.tr("转换为高级助手？")
            text: i18n.tr("Adding tools, a description, or conversation starters will convert \"%1\" into an advanced assistant (agent). Continue?").arg(fieldName.trim())

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("转换")
                color: theme.palette.normal.positive
                onClicked: {
                    PopupUtils.close(dialog)
                    doSave("agent")
                }
            }
        }
    }

    function saveAssistant() {
        var name = fieldName.trim()
        if (!name || fieldInstructions.trim() === "") return

        var targetType = (originalType === "agent" || hasAdvancedContent()) ? "agent" : "role"

        // Confirm conversion from simple role to advanced agent
        if (originalType === "role" && targetType === "agent") {
            PopupUtils.open(convertDialog)
            return
        }

        doSave(targetType)
    }

    function doSave(targetType) {
        var name = fieldName.trim()
        statusLabel.text = i18n.tr("保存中…")
        statusLabel.color = theme.palette.normal.backgroundText

        if (targetType === "agent") {
            var agent = {
                name: name,
                description: fieldDescription.trim(),
                instructions: fieldInstructions,
                conversation_starters: fieldStarters,
                model: fieldModel || null,
                use_tools: selectedTools.length > 0 ? selectedTools.join(',') : null,
                short_name: (fieldShortName.trim() && fieldShortName.trim() !== name) ? fieldShortName.trim() : ""
            }
            python.call('aichat_backend.save_agent', [agent], function(result) {
                handleSaveResult(result, targetType, name)
            })
        } else {
            var role = {
                name: name,
                model: fieldModel || null,
                prompt: fieldInstructions
            }
            if (fieldShortName.trim() && fieldShortName.trim() !== name) role.short_name = fieldShortName.trim()
            python.call('aichat_backend.save_role', [role], function(result) {
                handleSaveResult(result, targetType, name)
            })
        }
    }

    function handleSaveResult(result, targetType, name) {
        if (!result || !result.success) {
            statusLabel.text = i18n.tr("保存失败：") + (result ? result.error : "Unknown error")
            statusLabel.color = theme.palette.normal.negative
            return
        }

        var renamed = originalName !== "" && originalName !== name
        var converted = originalType !== "" && originalType !== targetType

        function finishSave() {
            var wasActive = isActive
            originalType = targetType
            originalName = name
            editType = targetType
            editName = name

            if (wasActive && (renamed || converted)) {
                // Re-activate under the new identity
                var backendFunc = targetType === "agent"
                                  ? 'aichat_backend.set_selected_agent'
                                  : 'aichat_backend.set_selected_role'
                python.call(backendFunc, [name], function(activeResult) {
                    isActive = true
                    statusLabel.text = i18n.tr("已保存助手：") + name
                    statusLabel.color = theme.palette.normal.positive
                    modelChanged()
                })
            } else {
                statusLabel.text = i18n.tr("已保存助手：") + name
                statusLabel.color = theme.palette.normal.positive
                if (wasActive) modelChanged()
            }
        }

        if (renamed || converted) {
            // Remove the old definition so a rename/convert doesn't leave a copy
            var deleteFunc = originalType === "agent"
                             ? 'aichat_backend.delete_agent'
                             : 'aichat_backend.delete_role'
            python.call(deleteFunc, [originalName], function(deleteResult) {
                if (!deleteResult || !deleteResult.success) {
                    statusLabel.text = i18n.tr("Saved, but the old entry \"%1\" could not be removed.").arg(originalName)
                    statusLabel.color = theme.palette.normal.negative
                }
                finishSave()
            })
        } else {
            finishSave()
        }
    }

    function toggleActive() {
        if (originalName === "") return

        if (isActive) {
            // Deactivate: clear role and agent selection
            python.call('aichat_backend.set_selected_agent', [""], function(r1) {
                python.call('aichat_backend.set_selected_role', [""], function(r2) {
                    isActive = false
                    statusLabel.text = i18n.tr("已停用助手")
                    statusLabel.color = theme.palette.normal.backgroundText
                    modelChanged()
                })
            })
        } else {
            var backendFunc = originalType === "agent"
                              ? 'aichat_backend.set_selected_agent'
                              : 'aichat_backend.set_selected_role'
            python.call(backendFunc, [originalName], function(result) {
                if (result && result.success) {
                    isActive = true
                    statusLabel.text = i18n.tr("当前助手：") + originalName
                    statusLabel.color = theme.palette.normal.positive
                    modelChanged()
                } else {
                    statusLabel.text = i18n.tr("激活失败：") + (result ? result.error : "Unknown error")
                    statusLabel.color = theme.palette.normal.negative
                }
            })
        }
    }

    function testAssistant() {
        if (originalName === "") return

        statusLabel.text = i18n.tr("正在测试 ") + originalName + "..."
        statusLabel.color = theme.palette.normal.backgroundText

        var backendFunc = originalType === "agent"
                          ? 'aichat_backend.test_agent_connection'
                          : 'aichat_backend.test_role_connection'
        python.call(backendFunc, [originalName], function(result) {
            if (result && result.success) {
                statusLabel.text = i18n.tr("助手测试成功！")
                statusLabel.color = theme.palette.normal.positive
            } else {
                statusLabel.text = i18n.tr("助手测试失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }

    function deleteAssistant() {
        if (originalName === "") return

        var deleteFunc = originalType === "agent"
                         ? 'aichat_backend.delete_agent'
                         : 'aichat_backend.delete_role'
        var wasActive = isActive
        python.call(deleteFunc, [originalName], function(result) {
            if (result && result.success) {
                if (wasActive) modelChanged()
                editorDone()
            } else {
                statusLabel.text = i18n.tr("删除失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }
}
