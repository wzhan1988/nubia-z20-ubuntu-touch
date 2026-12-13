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
    id: chatHistoryPage
    
    property var python
    
    signal chatSelected(var chatData)
    
    Component.onCompleted: {
        loadChatHistory()
    }
    
    function loadChatHistory() {
        python.call('aichat_backend.get_chat_history', [], function(history) {
            chatHistoryModel.clear()
            for (var i = 0; i < history.length; i++) {
                var session = history[i]
                
                // Flatten the session data for QML ListModel
                var flatSession = {
                    id: session.id || "",
                    title: session.title || "Untitled Chat",
                    timestamp: session.timestamp || "",
                    model: session.model || "unknown",
                    messageCount: session.messages ? session.messages.length : 0,
                    lastMessageContent: "",
                    session_file: session.session_file || ""
                }
                
                // Extract last message content for preview
                if (session.messages && session.messages.length > 0) {
                    var lastMessage = session.messages[session.messages.length - 1]
                    flatSession.lastMessageContent = lastMessage.content || ""
                }
                
                chatHistoryModel.addSession(flatSession)
            }
        })
    }
    
    function deleteChat(chatId) {
        python.call('aichat_backend.delete_chat', [chatId], function(success) {
            if (success) {
                loadChatHistory()
            }
        })
    }
    
    function deleteAllChats() {
        python.call('aichat_backend.delete_all_chats', [], function(success) {
            if (success) {
                loadChatHistory()
            }
        })
    }
    
    Column {
        anchors.fill: parent
        spacing: units.gu(1)
        
        // Header with new chat button
        Row {
            anchors {
                left: parent.left
                right: parent.right
                margins: units.gu(2)
            }
            spacing: units.gu(1)
            height: units.gu(6)
            
            Button {
                text: i18n.tr("新对话")
                color: theme.palette.normal.positive
                anchors.verticalCenter: parent.verticalCenter
                
                onClicked: {
                    // Create new chat and switch to it
                    var newChat = {
                        id: Date.now().toString(),
                        title: i18n.tr("新对话"),
                        messages: [],
                        timestamp: new Date()
                    }
                    chatSelected(newChat)
                }
            }
            
            Button {
                text: i18n.tr("刷新")
                anchors.verticalCenter: parent.verticalCenter
                
                onClicked: {
                    loadChatHistory()
                }
            }
            
            Button {
                text: i18n.tr("全部删除")
                color: theme.palette.normal.negative
                anchors.verticalCenter: parent.verticalCenter
                
                onClicked: {
                    deleteAllChats()
                }
            }
        }
        
        // Chat history list
        ScrollView {
            anchors {
                left: parent.left
                right: parent.right
            }
            height: parent.height - units.gu(8)
            
            ListView {
                id: chatHistoryListView
                model: ListModel {
                    id: chatHistoryModel
                    
                    function addSession(sessionData) {
                        append({
                            "sessionId": sessionData.id || "",
                            "sessionTitle": sessionData.title || "Untitled Chat", 
                            "sessionTimestamp": sessionData.timestamp || "",
                            "sessionModel": sessionData.model || "unknown",
                            "sessionMessageCount": sessionData.messageCount || 0,
                            "sessionLastMessage": sessionData.lastMessageContent || "",
                            "sessionFile": sessionData.session_file || ""
                        })
                    }
                }
                
                delegate: ListItem {
                    height: units.gu(8)
                    
                    leadingActions: ListItemActions {
                        actions: [
                            Action {
                                iconName: "delete"
                                text: i18n.tr("删除")
                                onTriggered: {
                                    deleteChat(sessionId)
                                }
                            }
                        ]
                    }
                    
                    ListItemLayout {
                        
                        title.text: sessionTitle || i18n.tr("未命名对话")
                        subtitle.text: {
                            var messageText = sessionMessageCount > 0 ? 
                                (sessionMessageCount + " " + (sessionMessageCount === 1 ? i18n.tr("条消息") : i18n.tr("条消息"))) :
                                i18n.tr("暂无消息")
                            var date = new Date(sessionTimestamp)
                            var modelInfo = sessionModel && sessionModel !== "unknown" ? " • " + sessionModel : ""
                            return messageText + " • " + Qt.formatDateTime(date, "MMM dd, yyyy hh:mm") + modelInfo
                        }
                        summary.text: {
                            if (sessionLastMessage && sessionLastMessage.length > 0) {
                                var preview = sessionLastMessage
                                return preview.length > 100 ? preview.substring(0, 100) + "..." : preview
                            }
                            return i18n.tr("暂无消息")
                        }
                        
                        Icon {
                            name: "message"
                            width: units.gu(3)
                            height: units.gu(3)
                            SlotsLayout.position: SlotsLayout.Leading
                        }
                        
                        Column {
                            spacing: units.gu(0.2)
                            SlotsLayout.position: SlotsLayout.Trailing
                            
                            Label {
                                text: sessionMessageCount ? sessionMessageCount.toString() : "0"
                                fontSize: "small"
                                color: theme.palette.normal.backgroundSecondaryText
                                anchors.horizontalCenter: parent.horizontalCenter
                            }
                            
                            Label {
                                text: i18n.tr("条消息")
                                fontSize: "x-small"
                                color: theme.palette.normal.backgroundSecondaryText
                                opacity: 0.7
                                anchors.horizontalCenter: parent.horizontalCenter
                            }
                        }
                    }
                    
                    onClicked: {
                        // Fetch full session data with messages from backend
                        python.call('aichat_backend.get_session_data', [sessionId], function(fullSessionData) {
                            if (fullSessionData) {
                                chatSelected(fullSessionData)
                            }
                        })
                    }
                }
            }
        }
        
        // Empty state
        Item {
            anchors {
                left: parent.left
                right: parent.right
            }
            height: units.gu(20)
            visible: chatHistoryModel.count === 0
            
            Column {
                anchors.centerIn: parent
                spacing: units.gu(2)
                
                Icon {
                    name: "message"
                    width: units.gu(8)
                    height: units.gu(8)
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: theme.palette.normal.backgroundSecondaryText
                }
                
                Label {
                    text: i18n.tr("暂无聊天记录")
                    fontSize: "large"
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: theme.palette.normal.backgroundSecondaryText
                }
                
                Label {
                    text: i18n.tr("开始新对话后即可在此查看")
                    fontSize: "medium"
                    anchors.horizontalCenter: parent.horizontalCenter
                    color: theme.palette.normal.backgroundSecondaryText
                    opacity: 0.7
                }
            }
        }
    }
}
