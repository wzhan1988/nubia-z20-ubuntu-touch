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
    id: modelEditorPage

    property var python

    // Set by Main.qml before the page is pushed, then reload() is called.
    // editModel = "" means "create a new model" on editClient.
    property string editClient: ""
    property string editModel: ""

    signal configChanged()
    signal editorDone()

    // Saved identity ("" = not saved yet)
    property string originalModel: ""

    // Field state
    property string fieldName: ""
    property string fieldShortName: ""
    property bool shortNameEdited: false
    property string fieldMaxInputTokens: ""
    property string fieldMaxOutputTokens: ""
    property bool useDefaultTemperature: true
    property real fieldTemperature: 1.0
    property bool fieldSupportsVision: false
    property bool fieldSupportsFunctionCalling: false
    property bool fieldSupportsWebSearch: false
    property bool fieldRequireMaxTokens: false
    property bool fieldSupportsTemperature: true
    property string fieldInputPrice: ""
    property string fieldOutputPrice: ""

    // Model-list fetching
    property bool fetchingModels: false
    property var fetchedModels: []

    // Smart default for the short name: strip date stamps and ':latest'.
    // Mirrors shorten_model_name() in the backend (minus provider prefix,
    // which is not part of the bare model name edited here).
    function suggestShortName(name) {
        var n = (name || "").trim()
        n = n.replace(/-\d{8}$/, "").replace(/:latest$/, "")
        return n
    }

    // Heuristic for models known to reject the temperature parameter.    // Used to pre-set the "Supports Temperature" toggle when picking from a
    // fetched list; the user can always override it.
    function guessSupportsTemperature(name) {
        var n = name.toLowerCase().trim()
        // OpenAI reasoning models (o1/o3/o4...) and the gpt-5 family
        if (/(^|\/)o\d/.test(n)) return false
        if (/(^|\/)gpt-5/.test(n)) return false
        // Claude 5+ (e.g. claude-sonnet-5, claude-opus-6-1)
        var m = n.match(/claude-[a-z]*-?(\d+)/)
        if (m && parseInt(m[1]) >= 5) return false
        return true
    }

    function reload() {
        originalModel = editModel
        fieldName = ""
        fieldShortName = ""
        shortNameEdited = false
        fieldMaxInputTokens = ""
        fieldMaxOutputTokens = ""
        useDefaultTemperature = true
        fieldTemperature = 1.0
        fieldSupportsVision = false
        fieldSupportsFunctionCalling = false
        fieldSupportsWebSearch = false
        fieldRequireMaxTokens = false
        fieldSupportsTemperature = true
        fieldInputPrice = ""
        fieldOutputPrice = ""
        fetchedModels = []
        statusLabel.text = ""

        if (editClient !== "" && editModel !== "") {
            python.call('aichat_backend.get_model_config', [editClient, editModel], function(result) {
                if (result) {
                    fieldName = result.name || ""
                    if (result.short_name) {
                        fieldShortName = result.short_name
                        shortNameEdited = true
                    }
                    fieldMaxInputTokens = result.max_input_tokens ? result.max_input_tokens.toString() : ""
                    fieldMaxOutputTokens = result.max_output_tokens ? result.max_output_tokens.toString() : ""
                    if (result.temperature !== undefined && result.temperature !== null) {
                        useDefaultTemperature = false
                        fieldTemperature = result.temperature
                    }
                    fieldSupportsVision = result.supports_vision || false
                    fieldSupportsFunctionCalling = result.supports_function_calling || false
                    fieldSupportsWebSearch = result.supports_web_search || false
                    fieldRequireMaxTokens = result.require_max_tokens || false
                    fieldSupportsTemperature = (result.supports_temperature !== undefined && result.supports_temperature !== null)
                                               ? result.supports_temperature : true
                    fieldInputPrice = result.input_price ? result.input_price.toString() : ""
                    fieldOutputPrice = result.output_price ? result.output_price.toString() : ""
                }
            })
        }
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
                    text: originalModel === ""
                          ? i18n.tr("新建模型")
                          : i18n.tr("编辑模型")
                    fontSize: "large"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("连接：") + editClient
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }
            }

            // Model name
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(0.5)

                Label {
                    text: i18n.tr("模型名称")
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
                        placeholderText: i18n.tr("例如 gpt-4o、llama3.3:70b")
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

                Button {
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                    text: fetchingModels ? i18n.tr("正在获取模型…") : i18n.tr("获取可用模型")
                    enabled: !fetchingModels
                    onClicked: fetchModels()
                }
            }

            // Capabilities
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: i18n.tr("能力")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }

                Repeater {
                    model: [
                        { label: i18n.tr("支持视觉（图片）"), hint: i18n.tr("可以分析消息中附带的图片"), prop: "fieldSupportsVision" },
                        { label: i18n.tr("支持函数调用"), hint: i18n.tr("可以调用功能设置中的工具"), prop: "fieldSupportsFunctionCalling" },
                        { label: i18n.tr("支持联网搜索"), hint: i18n.tr("可以联网搜索最新信息"), prop: "fieldSupportsWebSearch" },
                        { label: i18n.tr("强制发送 Max Tokens"), hint: i18n.tr("每次都发送 max_tokens 参数（部分服务商需要）"), prop: "fieldRequireMaxTokens" },
                        { label: i18n.tr("支持温度参数"), hint: i18n.tr("对于不接受 temperature 参数的模型请取消勾选（例如 Claude 5+、OpenAI o 系列和 gpt-5）"), prop: "fieldSupportsTemperature" }
                    ]

                    delegate: ListItem {
                        height: capColumn.height + units.gu(1.5)

                        Column {
                            id: capColumn
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                                margins: units.gu(1)
                            }
                            spacing: units.gu(0.5)

                            Row {
                                spacing: units.gu(1)

                                CheckBox {
                                    id: capCheck
                                    checked: modelEditorPage[modelData.prop]
                                    anchors.verticalCenter: parent.verticalCenter
                                    onCheckedChanged: modelEditorPage[modelData.prop] = checked
                                }

                                Label {
                                    text: modelData.label
                                    anchors.verticalCenter: parent.verticalCenter
                                }
                            }

                            Label {
                                text: modelData.hint
                                fontSize: "x-small"
                                color: theme.palette.normal.backgroundSecondaryText
                                wrapMode: Text.WordWrap
                                width: parent.width - capCheck.width - units.gu(1)
                                anchors.right: parent.right
                            }
                        }
                    }
                }
            }

            // Token limits
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: i18n.tr("Token 上限（可选）")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("最大输入 token")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: maxInputField.height + units.gu(1)
                    onClicked: maxInputField.forceActiveFocus()

                    TextField {
                        id: maxInputField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("例如 128000")
                        inputMethodHints: Qt.ImhDigitsOnly
                        text: fieldMaxInputTokens
                        onTextChanged: fieldMaxInputTokens = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !maxInputField.activeFocus
                            onClicked: maxInputField.forceActiveFocus()
                        }
                    }
                }

                Label {
                    text: i18n.tr("最大输出 token")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: maxOutputField.height + units.gu(1)
                    onClicked: maxOutputField.forceActiveFocus()

                    TextField {
                        id: maxOutputField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("例如 4096")
                        inputMethodHints: Qt.ImhDigitsOnly
                        text: fieldMaxOutputTokens
                        onTextChanged: fieldMaxOutputTokens = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !maxOutputField.activeFocus
                            onClicked: maxOutputField.forceActiveFocus()
                        }
                    }
                }
            }

            // Temperature
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: i18n.tr("温度")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }

                Label {
                    anchors {
                        left: parent.left
                        right: parent.right
                    }
                    text: i18n.tr("This model does not accept a temperature parameter (uncheck \"Supports Temperature\" above to change).")
                    fontSize: "x-small"
                    color: theme.palette.normal.backgroundSecondaryText
                    wrapMode: Text.WordWrap
                    visible: !fieldSupportsTemperature
                }

                ListItem {
                    height: units.gu(5)
                    enabled: fieldSupportsTemperature
                    opacity: fieldSupportsTemperature ? 1.0 : 0.5

                    Row {
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(1)
                        }
                        spacing: units.gu(1)

                        CheckBox {
                            checked: useDefaultTemperature
                            anchors.verticalCenter: parent.verticalCenter
                            onCheckedChanged: useDefaultTemperature = checked
                        }

                        Label {
                            text: i18n.tr("使用服务商默认值")
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }

                ListItem {
                    height: tempColumn.height + units.gu(1.5)
                    enabled: fieldSupportsTemperature && !useDefaultTemperature
                    opacity: (fieldSupportsTemperature && !useDefaultTemperature) ? 1.0 : 0.5

                    Column {
                        id: tempColumn
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(1)
                        }
                        spacing: units.gu(0.5)

                        Label {
                            text: i18n.tr("自定义温度：") + fieldTemperature.toFixed(2)
                            fontSize: "small"
                        }

                        Slider {
                            anchors {
                                left: parent.left
                                right: parent.right
                            }
                            minimumValue: 0.0
                            maximumValue: 2.0
                            value: fieldTemperature
                            live: true
                            onValueChanged: fieldTemperature = value
                        }
                    }
                }
            }

            // Pricing
            Column {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                spacing: units.gu(1)

                Label {
                    text: i18n.tr("价格（可选，美元 / 百万 token）")
                    fontSize: "medium"
                    font.weight: Font.DemiBold
                }

                Label {
                    text: i18n.tr("输入价格")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: inputPriceField.height + units.gu(1)
                    onClicked: inputPriceField.forceActiveFocus()

                    TextField {
                        id: inputPriceField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("例如 2.50")
                        text: fieldInputPrice
                        onTextChanged: fieldInputPrice = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !inputPriceField.activeFocus
                            onClicked: inputPriceField.forceActiveFocus()
                        }
                    }
                }

                Label {
                    text: i18n.tr("输出价格")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }

                ListItem {
                    height: outputPriceField.height + units.gu(1)
                    onClicked: outputPriceField.forceActiveFocus()

                    TextField {
                        id: outputPriceField
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(0.5)
                        }
                        placeholderText: i18n.tr("例如 10.00")
                        text: fieldOutputPrice
                        onTextChanged: fieldOutputPrice = text
                        onActiveFocusChanged: if (activeFocus) keyboardScroller.focusedField = this

                        MouseArea {
                            anchors.fill: parent
                            visible: !outputPriceField.activeFocus
                            onClicked: outputPriceField.forceActiveFocus()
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
                text: i18n.tr("保存模型")
                color: theme.palette.normal.positive
                enabled: fieldName.trim() !== ""
                onClicked: saveModel()
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("测试模型")
                enabled: originalModel !== ""
                onClicked: testModel()
            }

            Button {
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: i18n.tr("删除模型")
                color: theme.palette.normal.negative
                visible: originalModel !== ""
                onClicked: PopupUtils.open(deleteModelDialog)
            }

            // Status Label
            Label {
                id: statusLabel
                anchors {
                    left: parent.left
                    right: parent.right
                }
                text: ""
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                wrapMode: Text.WordWrap
                visible: text !== ""
            }
        }
    }

    // Fetched-model picker dialog
    Component {
        id: modelPickerDialog
        Dialog {
            id: pickerDialog
            title: i18n.tr("选择模型")

            property string filter: ""
            property var filteredModels: {
                var f = filter.toLowerCase()
                if (f === "") return fetchedModels
                return fetchedModels.filter(function(m) {
                    return m.toLowerCase().indexOf(f) >= 0
                })
            }

            TextField {
                id: filterField
                placeholderText: i18n.tr("筛选模型…")
                onTextChanged: pickerDialog.filter = text
            }

            ListView {
                width: parent.width
                height: units.gu(35)
                clip: true
                model: pickerDialog.filteredModels

                delegate: ListItem {
                    height: units.gu(4.5)
                    onClicked: {
                        fieldName = modelData
                        fieldSupportsTemperature = guessSupportsTemperature(modelData)
                        PopupUtils.close(pickerDialog)
                    }

                    Label {
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            margins: units.gu(1)
                        }
                        text: modelData
                        textFormat: Text.PlainText
                        elide: Text.ElideRight
                    }
                }
            }

            Button {
                text: i18n.tr("手动输入")
                onClicked: {
                    PopupUtils.close(pickerDialog)
                    nameField.forceActiveFocus()
                }
            }

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(pickerDialog)
            }
        }
    }

    // Delete confirmation dialog
    Component {
        id: deleteModelDialog
        Dialog {
            id: dialog
            title: i18n.tr("删除模型？")
            text: i18n.tr("Are you sure you want to delete the model \"%1\"?").arg(originalModel)

            Button {
                text: i18n.tr("取消")
                onClicked: PopupUtils.close(dialog)
            }

            Button {
                text: i18n.tr("删除")
                color: theme.palette.normal.negative
                onClicked: {
                    PopupUtils.close(dialog)
                    deleteModel()
                }
            }
        }
    }

    function fetchModels() {
        if (fetchingModels) return
        fetchingModels = true
        statusLabel.text = i18n.tr("正在获取可用模型…")
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.fetch_remote_models', [editClient], function(result) {
            fetchingModels = false
            if (result && result.success && result.models && result.models.length > 0) {
                fetchedModels = result.models
                statusLabel.text = ""
                PopupUtils.open(modelPickerDialog)
            } else {
                statusLabel.text = i18n.tr("获取模型失败：") + (result && result.error ? result.error : i18n.tr("未知错误"))
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }

    function saveModel() {
        var name = fieldName.trim()
        if (!name) return

        var modelConfig = { name: name }

        if (fieldShortName.trim() && fieldShortName.trim() !== name) modelConfig.short_name = fieldShortName.trim()
        if (fieldMaxInputTokens) modelConfig.max_input_tokens = parseInt(fieldMaxInputTokens)
        if (fieldMaxOutputTokens) modelConfig.max_output_tokens = parseInt(fieldMaxOutputTokens)
        if (!useDefaultTemperature && fieldSupportsTemperature) modelConfig.temperature = fieldTemperature
        if (fieldInputPrice) modelConfig.input_price = parseFloat(fieldInputPrice)
        if (fieldOutputPrice) modelConfig.output_price = parseFloat(fieldOutputPrice)

        modelConfig.supports_vision = fieldSupportsVision
        modelConfig.supports_function_calling = fieldSupportsFunctionCalling
        modelConfig.supports_web_search = fieldSupportsWebSearch
        modelConfig.require_max_tokens = fieldRequireMaxTokens
        modelConfig.supports_temperature = fieldSupportsTemperature

        statusLabel.text = i18n.tr("正在保存模型…")
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.save_model_config', [editClient, modelConfig], function(result) {
            if (result && result.success) {
                statusLabel.text = result.message || i18n.tr("模型已保存")
                statusLabel.color = theme.palette.normal.positive

                // Renaming a model creates a new entry; remove the old one
                var oldModel = originalModel
                if (oldModel !== "" && oldModel !== name) {
                    python.call('aichat_backend.delete_model_config', [editClient, oldModel], function(deleteResult) {
                        // Best-effort cleanup; the new model is saved either way
                    })
                }

                originalModel = name
                editModel = name
                configChanged()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }

    function testModel() {
        if (originalModel === "") return

        var fullModelName = editClient + ":" + originalModel
        statusLabel.text = i18n.tr("正在测试模型：") + originalModel + "..."
        statusLabel.color = theme.palette.normal.backgroundText

        python.call('aichat_backend.test_connection', [fullModelName], function(result) {
            if (result && result.success) {
                statusLabel.text = i18n.tr("模型测试成功！")
                statusLabel.color = theme.palette.normal.positive
            } else {
                statusLabel.text = i18n.tr("模型测试失败：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }

    function deleteModel() {
        python.call('aichat_backend.delete_model_config', [editClient, originalModel], function(result) {
            if (result && result.success) {
                configChanged()
                editorDone()
            } else {
                statusLabel.text = i18n.tr("错误：") + (result ? result.error : "Unknown error")
                statusLabel.color = theme.palette.normal.negative
            }
        })
    }
}
