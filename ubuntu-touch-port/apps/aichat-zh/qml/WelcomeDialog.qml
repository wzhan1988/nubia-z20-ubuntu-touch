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

Dialog {
    id: welcomeDialog
    title: i18n.tr("欢迎使用 AIChat")
    
    signal setupRequested()
    
    Column {
        spacing: units.gu(2)
        width: parent.width
        
        Label {
            text: i18n.tr("欢迎使用 AIChat！开始之前，需要先配置一个 AI 服务商。")
            wrapMode: Text.WordWrap
            width: parent.width
        }
        
        Label {
            text: i18n.tr("常用选项：")
            font.weight: Font.DemiBold
        }
        
        Column {
            spacing: units.gu(1)
            width: parent.width
            
            Label {
                text: i18n.tr("• Ollama（本地）— 免费，可运行在本机")
                fontSize: "small"
            }
            
            Label {
                text: i18n.tr("• OpenAI — 需要 API 密钥，质量高")
                fontSize: "small"
            }
            
            Label {
                text: i18n.tr("• Anthropic Claude — 需要 API 密钥，推理能力出色")
                fontSize: "small"
            }
        }
        
        Label {
            text: i18n.tr("现在要配置 AI 服务商吗？")
            wrapMode: Text.WordWrap
            width: parent.width
        }
    }
    
    Button {
        text: i18n.tr("配置设置")
        color: theme.palette.normal.positive
        onClicked: {
            setupRequested()
            PopupUtils.close(welcomeDialog)
        }
    }
    
    Button {
        text: i18n.tr("暂不设置")
        onClicked: {
            PopupUtils.close(welcomeDialog)
        }
    }
}
