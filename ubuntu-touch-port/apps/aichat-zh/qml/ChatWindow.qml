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

Item {
    id: chatWindow
    
    property var python
    property var messages: []
    property string currentSessionId: ""
    property bool isExistingSession: false
    property bool isTyping: false
    // Files pending attachment (list of file:// URL strings)
    property var pendingFiles: []
    
    signal modelContextChanged()
    // Emitted when user requests sharing the full conversation context via Content Hub.
    signal shareContextRequested(string text)
    // Emitted when user taps the "+" button to pick files from another app.
    signal attachmentRequested()

    property int editingMessageIndex: -1
    property string editingOriginalText: ""
    // Track the last model used so we can show a notification when it changes
    property string lastKnownModel: ""
    
    signal messageAdded(var message)

    Component.onCompleted: {
        // Register the Python error handler once, rather than re-registering it
        // on every sendMessage() call.
        if (python) {
            python.setHandler('error', function(traceback) {
                isTyping = false
                var errorMessage = {
                    role: "assistant",
                    content: i18n.tr("错误：") + traceback,
                    timestamp: new Date()
                }
                messages.push(errorMessage)
                messagesModel.append(errorMessage)
                messagesListView.positionViewAtEnd()
            })
        }
    }
    
    // Insert a system info message (model change, tool call, etc.)
    function insertSystemMessage(text) {
        var sysMsg = {
            role: "system",
            content: text,
            timestamp: new Date()
        }
        messages.push(sysMsg)
        messagesModel.append(sysMsg)
    }

    // Process response metadata: insert system messages for model changes and tool calls
    function processResponseMetadata(toolCalls, modelUsed) {
        // Show model change notification
        if (modelUsed && modelUsed !== lastKnownModel) {
            insertSystemMessage(i18n.tr("模型：%1").arg(modelUsed))
            lastKnownModel = modelUsed
        }
        // Show tool call notifications
        if (toolCalls) {
            for (var t = 0; t < toolCalls.length; t++) {
                insertSystemMessage(i18n.tr("已调用工具：%1").arg(toolCalls[t]))
            }
        }
    }

    function sendMessage(text, isEdit, editIndex) {
        if (text.trim() === "" && pendingFiles.length === 0) return
        
        if (isEdit && editIndex >= 0) {
            // Edit existing message
            var editedMessage = {
                role: "user",
                content: text,
                timestamp: messages[editIndex].timestamp
            }
            
            // Update the message in both arrays
            messages[editIndex] = editedMessage
            messagesModel.set(editIndex, editedMessage)
            
            // Remove all messages after the edited one (including AI responses)
            var messagesToRemove = messages.length - editIndex - 1
            for (var i = 0; i < messagesToRemove; i++) {
                messages.pop()
                messagesModel.remove(messagesModel.count - 1)
            }
            
            editingMessageIndex = -1
            editingOriginalText = ""
            messageInput.text = ""
        } else {
            // New message
            var userMessage = {
                role: "user",
                content: text,
                timestamp: new Date()
            }
            
            messages.push(userMessage)
            messagesModel.append(userMessage)
            messageInput.text = ""
        }
        
        isTyping = true
        
        // Snapshot and clear pending files before the async call
        var filesToSend = pendingFiles.slice()
        pendingFiles = []
        
        // Call appropriate backend function based on whether this is a new or existing session
        if (isExistingSession && currentSessionId) {
            python.call('aichat_backend.continue_session', [currentSessionId, text, filesToSend], function(result) {
                isTyping = false

                var responseContent = ""
                var toolCalls = []
                var modelUsed = ""

                if (typeof result === 'object' && result !== null) {
                    responseContent = result.response || i18n.tr("错误：未收到响应")
                    toolCalls = result.tool_calls || []
                    modelUsed = result.model_used || ""
                } else {
                    responseContent = result || i18n.tr("错误：未收到响应")
                }

                // Insert system notifications before the assistant response
                processResponseMetadata(toolCalls, modelUsed)
                
                var aiMessage = {
                    role: "assistant", 
                    content: responseContent,
                    timestamp: new Date()
                }
                messages.push(aiMessage)
                messagesModel.append(aiMessage)
                
                // Scroll to bottom
                messagesListView.positionViewAtEnd()
            })
        } else {
            // New session - send_message will create a new session
            python.call('aichat_backend.send_message', [text, filesToSend], function(result) {
                isTyping = false
                
                var responseText = ""
                var sessionId = ""
                var toolCalls = []
                var modelUsed = ""
                
                // Handle both old string format and new object format
                if (typeof result === 'object' && result !== null) {
                    responseText = result.response || i18n.tr("错误：未收到响应")
                    sessionId = result.session_id || ""
                    toolCalls = result.tool_calls || []
                    modelUsed = result.model_used || ""
                } else {
                    responseText = result || i18n.tr("错误：未收到响应")
                }

                // Insert system notifications before the assistant response
                processResponseMetadata(toolCalls, modelUsed)
                
                var aiMessage = {
                    role: "assistant", 
                    content: responseText,
                    timestamp: new Date()
                }
                messages.push(aiMessage)
                messagesModel.append(aiMessage)
                
                // Scroll to bottom
                messagesListView.positionViewAtEnd()
                
                // After first message in new session, mark as existing session and store session ID
                if (sessionId) {
                    currentSessionId = sessionId
                    isExistingSession = true
                }
            })
        }
    }
    
    function loadChat(chatData) {
        messagesModel.clear()
        messages = chatData.messages || []
        currentSessionId = chatData.id || ""
        isExistingSession = (messages.length > 0)
        
        // Seed lastKnownModel from the loaded chat so we don't show a
        // spurious model-change notification on the next new message.
        if (chatData.model && chatData.model !== 'unknown') {
            lastKnownModel = chatData.model
        }
        
        // Update backend model context if chat has model info
        if (chatData.model && chatData.model !== 'unknown') {
            python.call('aichat_backend.set_current_model_context', [chatData.model], function(result) {
                // Model context updated, signal header to refresh
                modelContextChanged()
            })
        }
        
        for (var i = 0; i < messages.length; i++) {
            var message = messages[i]
            message.messageIndex = i
            messagesModel.append(message)
        }
        
        // Scroll to bottom after loading
        if (messages.length > 0) {
            messagesListView.positionViewAtEnd()
        }
    }
    
    function clearMessages() {
        messagesModel.clear()
        messages = []
        currentSessionId = ""
        isExistingSession = false
        editingMessageIndex = -1
        editingOriginalText = ""
        pendingFiles = []
        lastKnownModel = ""
    }
    
    // Split assistant content into reasoning (<think>...</think>) and the
    // actual answer. Must run on the RAW content, before MarkdownText can
    // swallow the tags as unknown HTML. Handles an unclosed trailing
    // <think> (streamed/cut-off replies). Returns { thinking, answer }.
    function parseThinking(content) {
        var result = { thinking: "", answer: content || "" }
        if (!content) return result

        var remaining = content
        var thinkingParts = []
        var answerParts = []

        while (true) {
            var openIdx = remaining.indexOf("<think>")
            if (openIdx === -1) {
                answerParts.push(remaining)
                break
            }
            answerParts.push(remaining.substring(0, openIdx))
            var closeIdx = remaining.indexOf("</think>", openIdx)
            if (closeIdx === -1) {
                // Unclosed tag: everything after <think> is reasoning
                thinkingParts.push(remaining.substring(openIdx + 7))
                remaining = ""
                break
            }
            thinkingParts.push(remaining.substring(openIdx + 7, closeIdx))
            remaining = remaining.substring(closeIdx + 8)
        }

        result.thinking = thinkingParts.join("\n").trim()
        result.answer = answerParts.join("").trim()
        return result
    }

    // Function to make URLs clickable in user messages
    function makeLinksClickable(text) {
        if (!text) return ""
        var urlRegex = /(https?:\/\/[^\s]+)/g
        return text.replace(urlRegex, '<a href="$1">$1</a>')
    }
    
    function startEditingMessage(index) {
        if (messages[index] && messages[index].role === "user") {
            editingMessageIndex = index
            editingOriginalText = messages[index].content
            messageInput.text = messages[index].content
            messageInput.forceActiveFocus()
        }
    }
    
    function cancelEditing() {
        editingMessageIndex = -1
        editingOriginalText = ""
        messageInput.text = ""
    }

    // Attach files received from Content Hub
    function attachFiles(urls) {
        var current = pendingFiles.slice()
        for (var i = 0; i < urls.length; i++) {
            current.push(urls[i])
        }
        pendingFiles = current
    }

    // Remove a single pending attachment by index
    function removeAttachment(idx) {
        var current = pendingFiles.slice()
        current.splice(idx, 1)
        pendingFiles = current
    }

    // Insert text into the message input (e.g. shared text from Content Hub)
    function insertText(text) {
        if (messageInput.text.length > 0) {
            messageInput.text += "\n"
        }
        messageInput.text += text
        messageInput.forceActiveFocus()
    }

    // Extract a short display name from a file URL
    function fileDisplayName(url) {
        var str = url.toString()
        var idx = str.lastIndexOf("/")
        return idx >= 0 ? str.substring(idx + 1) : str
    }
    
    function buildConversationContextText() {
        var lines = []
        lines.push("AIChat conversation")
        if (currentSessionId && currentSessionId.length > 0) {
            lines.push("Session: " + currentSessionId)
        }
        lines.push("Shared: " + Qt.formatDateTime(new Date(), "yyyy-MM-dd hh:mm"))
        lines.push("")

        for (var i = 0; i < messagesModel.count; i++) {
            var m = messagesModel.get(i)
            var role = m.role || ""
            var ts = m.timestamp ? Qt.formatDateTime(m.timestamp, "yyyy-MM-dd hh:mm") : ""
            var content = m.content || ""
            lines.push("[" + ts + "] " + role + ": " + content)
        }

        return lines.join("\n")
    }

    function shareConversationContext() {
        shareContextRequested(buildConversationContextText())
    }

    function shareMessageText(text) {
        shareContextRequested(text || "")
    }

    // Scroll to bottom when keyboard appears (element-x-native pattern)
    Connections {
        target: Qt.inputMethod
        onVisibleChanged: {
            if (Qt.inputMethod.visible && messagesListView.count > 0) {
                Qt.callLater(function() {
                    messagesListView.positionViewAtEnd()
                })
            }
        }
    }
    
    // Height of the on-screen keyboard when it is currently occluding this
    // view, otherwise 0. Guards against bogus/zero rectangles that Lomiri can
    // briefly report during the show/hide animation.
    readonly property real keyboardOverlap: {
        if (!Qt.inputMethod.visible)
            return 0
        var kb = Qt.inputMethod.keyboardRectangle
        return (kb && kb.height > 0) ? kb.height : 0
    }

    ColumnLayout {
        anchors {
            fill: parent
            // Base gap plus the keyboard height so the input bar rides above
            // the OSK while the PageHeader stays pinned at the top.
            bottomMargin: units.gu(1) + chatWindow.keyboardOverlap
        }
        spacing: 0

        Behavior on anchors.bottomMargin {
            NumberAnimation {
                duration: 175
                easing.type: Easing.OutQuad
            }
        }
        
        
        // Messages area
        ListView {
            id: messagesListView
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: units.gu(1)
            clip: true

            model: ListModel {
                id: messagesModel
            }

            delegate: ListItem {
                id: messageItem
                width: messagesListView.width
                height: model.role === "system"
                    ? systemInfoLabel.height + units.gu(1)
                    : Math.max(messageCard.height + units.gu(1), units.gu(6))
                divider.visible: false

                // Mirror ElementXNative-style swipe actions (reliable Lomiri gesture handling)
                trailingActions: ListItemActions {
                    actions: [
                        Action {
                            iconName: "share"
                            text: i18n.tr("分享")
                            onTriggered: chatWindow.shareMessageText(model.content)
                        }
                    ]
                }

                onClicked: {
                    if (model.role === "user") {
                        chatWindow.startEditingMessage(index)
                    }
                }

                // System info message (model change, tool call)
                Label {
                    id: systemInfoLabel
                    visible: model.role === "system"
                    text: model.role === "system" ? (model.content || "") : ""
                    fontSize: "x-small"
                    font.italic: true
                    color: theme.palette.normal.backgroundSecondaryText
                    anchors.horizontalCenter: parent.horizontalCenter
                    anchors.verticalCenter: parent.verticalCenter
                }

                // Regular message card (user / assistant)
                Rectangle {
                    id: messageCard
                    visible: model.role !== "system"
                    anchors {
                        left: model.role === "user" ? undefined : parent.left
                        right: model.role === "user" ? parent.right : undefined
                        top: parent.top
                        margins: units.gu(0.5)
                        topMargin: units.gu(1)
                    }
                    width: parent.width * 0.8
                    height: messageColumn.height + units.gu(2)
                    color: model.role === "user" ? theme.palette.normal.positive : theme.palette.normal.base
                    radius: units.gu(1)
                    border.width: 0
                    border.color: "transparent"
                    clip: true

                    // Edit icon for user messages
                    Icon {
                        name: "edit"
                        width: units.gu(2)
                        height: units.gu(2)
                        anchors {
                            top: parent.top
                            right: parent.right
                            margins: units.gu(0.5)
                        }
                        color: theme.palette.normal.positiveText
                        visible: model.role === "user"
                    }

                    Column {
                        id: messageColumn
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: units.gu(1)
                            rightMargin: model.role === "user" ? units.gu(3) : units.gu(1)
                        }
                        spacing: units.gu(0.5)

                        // Collapsible "Thinking" section for reasoning models.
                        // Parsed from raw content so the tags aren't swallowed
                        // by MarkdownText's HTML handling.
                        Rectangle {
                            id: thinkingBlock
                            property var parsed: model.role === "assistant"
                                ? chatWindow.parseThinking(model.content)
                                : { thinking: "", answer: model.content || "" }
                            property bool expanded: false
                            visible: parsed.thinking.length > 0
                            width: parent.width
                            height: visible ? thinkingColumn.implicitHeight + units.gu(1) : 0
                            radius: units.gu(0.5)
                            color: theme.palette.normal.background

                            Column {
                                id: thinkingColumn
                                anchors {
                                    left: parent.left
                                    right: parent.right
                                    top: parent.top
                                    margins: units.gu(0.5)
                                }
                                spacing: units.gu(0.5)

                                AbstractButton {
                                    width: parent.width
                                    height: units.gu(3)
                                    onClicked: thinkingBlock.expanded = !thinkingBlock.expanded

                                    Row {
                                        anchors.fill: parent
                                        spacing: units.gu(0.5)

                                        Icon {
                                            name: thinkingBlock.expanded ? "down" : "next"
                                            width: units.gu(2)
                                            height: units.gu(2)
                                            anchors.verticalCenter: parent.verticalCenter
                                            color: theme.palette.normal.backgroundSecondaryText
                                        }

                                        Label {
                                            text: i18n.tr("思考中")
                                            fontSize: "x-small"
                                            font.italic: true
                                            color: theme.palette.normal.backgroundSecondaryText
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                    }
                                }

                                TextEdit {
                                    visible: thinkingBlock.expanded
                                    width: parent.width
                                    text: thinkingBlock.parsed.thinking
                                    wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                                    textFormat: TextEdit.PlainText
                                    font.pointSize: FontUtils.sizeToPixels("x-small")
                                    font.italic: true
                                    color: theme.palette.normal.backgroundSecondaryText
                                    readOnly: true
                                    selectByMouse: false
                                }
                            }
                        }

                        TextEdit {
                            id: messageText
                            property string displayContent: model.role === "assistant"
                                ? thinkingBlock.parsed.answer
                                : makeLinksClickable(model.content || "")

                            text: displayContent
                            wrapMode: TextEdit.WrapAtWordBoundaryOrAnywhere
                            width: parent.width
                            color: model.role === "assistant" ? theme.palette.normal.baseText : theme.palette.normal.positiveText
                            // Use MarkdownText for assistant messages to support tables, RichText for user messages
                            textFormat: model.role === "assistant" ? TextEdit.MarkdownText : TextEdit.RichText
                            font.pointSize: FontUtils.sizeToPixels("small")
                            onLinkActivated: Qt.openUrlExternally(link)
                            readOnly: true
                            // Prevent text selection; keep link activation.
                            selectByMouse: false
                        }

                        Label {
                            text: model.timestamp ? Qt.formatDateTime(model.timestamp, "hh:mm") : ""
                            fontSize: "x-small"
                            color: model.role === "assistant" ? theme.palette.normal.baseText : theme.palette.normal.positiveText
                            opacity: 0.7
                        }
                    }
                }
            }
        }
        
        // Typing indicator
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: isTyping ? units.gu(4) : 0
            visible: isTyping
            
            Row {
                anchors.centerIn: parent
                spacing: units.gu(0.5)
                
                Label {
                    text: i18n.tr("AI 正在输入…")
                    fontSize: "small"
                    color: theme.palette.normal.backgroundSecondaryText
                }
                
                ActivityIndicator {
                    running: isTyping
                }
            }
        }
        
        // Pending attachments indicator
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: units.gu(2)
            Layout.rightMargin: units.gu(2)
            spacing: units.gu(1)
            visible: pendingFiles.length > 0

            Repeater {
                model: pendingFiles

                delegate: Rectangle {
                    width: attachRow.implicitWidth + units.gu(1.5)
                    height: units.gu(3.5)
                    radius: units.gu(1)
                    color: theme.palette.normal.base

                    Row {
                        id: attachRow
                        anchors.centerIn: parent
                        spacing: units.gu(0.5)

                        Icon {
                            name: "attachment"
                            width: units.gu(2)
                            height: units.gu(2)
                            anchors.verticalCenter: parent.verticalCenter
                        }

                        Label {
                            text: fileDisplayName(modelData)
                            fontSize: "x-small"
                            anchors.verticalCenter: parent.verticalCenter
                            elide: Text.ElideMiddle
                            maximumLineCount: 1
                            width: Math.min(implicitWidth, units.gu(20))
                        }

                        AbstractButton {
                            width: units.gu(2)
                            height: units.gu(2)
                            anchors.verticalCenter: parent.verticalCenter
                            Icon {
                                name: "close"
                                anchors.fill: parent
                                color: theme.palette.normal.baseText
                            }
                            onClicked: chatWindow.removeAttachment(index)
                        }
                    }
                }
            }
        }

        // Input area
        Rectangle {
            id: inputContainer
            Layout.alignment: Qt.AlignHCenter
            Layout.preferredWidth: parent.width * 0.93
            Layout.preferredHeight: Math.max(units.gu(5), Math.min(messageInput.paintedHeight + units.gu(4), units.gu(20)))
            color: theme.palette.normal.background
            border.color: theme.palette.normal.base
            border.width: units.dp(1)
            radius: units.gu(2)
            
            Behavior on Layout.preferredHeight {
                NumberAnimation {
                    duration: 150
                    easing.type: Easing.OutQuad
                }
            }
            
            RowLayout {
                anchors {
                    fill: parent
                    margins: units.gu(1.5)
                    leftMargin: units.gu(2)
                    rightMargin: units.gu(2)
                }
                spacing: units.gu(1)
                
                // Attachment button – opens Content Hub source picker
                AbstractButton {
                    Layout.preferredWidth: units.gu(4)
                    Layout.fillHeight: true

                    Icon {
                        name: "add"
                        width: units.gu(2.5)
                        height: units.gu(2.5)
                        anchors.centerIn: parent
                        color: theme.palette.normal.backgroundSecondaryText
                    }

                    onClicked: chatWindow.attachmentRequested()
                }

                TextArea {
                    id: messageInput
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    placeholderText: pendingFiles.length > 0 ? i18n.tr("添加一条消息（可选）…") : i18n.tr("输入消息…")
                    wrapMode: Text.Wrap
                    selectByMouse: true
                    
                    Keys.onReturnPressed: {
                        if (event.modifiers & Qt.ControlModifier) {
                            chatWindow.sendMessage(text)
                        } else {
                            // Allow normal Enter to create new lines
                            event.accepted = false
                        }
                    }
                    
                    onActiveFocusChanged: {
                        if (activeFocus) {
                            // Scroll to bottom when input gets focus to ensure it's visible
                            messagesListView.positionViewAtEnd()
                        }
                    }
                    // NOTE: inputContainer.Layout.preferredHeight is bound to
                    // messageInput.paintedHeight and recomputes automatically as
                    // the text (and thus painted height) changes. Do NOT assign
                    // that property imperatively here — it would destroy the
                    // binding and freeze the input height.
                }
                
                Row {
                    Layout.preferredWidth: editingMessageIndex >= 0 ? units.gu(21) : units.gu(10)
                    Layout.fillHeight: true
                    spacing: units.gu(1)
                    
                    Button {
                        width: units.gu(10)
                        height: parent.height
                        text: editingMessageIndex >= 0 ? i18n.tr("更新") : i18n.tr("发送")
                        color: theme.palette.normal.positive
                        enabled: messageInput.text.trim() !== "" || pendingFiles.length > 0
                        
                        onClicked: {
                            if (editingMessageIndex >= 0) {
                                chatWindow.sendMessage(messageInput.text, true, editingMessageIndex)
                            } else {
                                chatWindow.sendMessage(messageInput.text, false, -1)
                            }
                        }
                    }
                    
                    Button {
                        width: units.gu(10)
                        height: parent.height
                        text: i18n.tr("取消")
                        color: theme.palette.normal.base
                        visible: editingMessageIndex >= 0
                        
                        onClicked: {
                            chatWindow.cancelEditing()
                        }
                    }
                }
            }
        }
    }
}
