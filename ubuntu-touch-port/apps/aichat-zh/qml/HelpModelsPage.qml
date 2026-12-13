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

Flickable {
    id: helpModelsPage
    contentHeight: contentColumn.height + units.gu(4)
    clip: true

    Column {
        id: contentColumn
        anchors {
            left: parent.left
            right: parent.right
            top: parent.top
            margins: units.gu(2)
        }
        spacing: units.gu(2)

        // Overview
        Label {
            text: i18n.tr("关于模型")
            fontSize: "large"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("模型是生成回复的 AI 引擎。不同模型在速度、能力和费用上各不相同。要使用本应用，至少需要配置一个服务商和一个模型。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Providers
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("服务商")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("AIChat 支持多种服务商类型：

• OpenAI — GPT-4o、GPT-4.1、o3 等，需要 OpenAI API 密钥。
• Claude — Anthropic 的 Claude 模型，需要 Anthropic API 密钥。
• Gemini — Google 的 Gemini 模型，需要 Google AI API 密钥。
• Azure OpenAI — 托管在 Azure 上的 OpenAI 模型，需要 Azure 端点与密钥。
• 兼容 OpenAI — 任何实现了 OpenAI API 的服务（Ollama、LM Studio、OpenRouter、Perplexity 等），需要基础地址，密钥可选。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        Label {
            text: i18n.tr("推荐：OpenRouter")
            fontSize: "small"
            font.weight: Font.DemiBold
            color: theme.palette.normal.positive
        }

        Label {
            text: i18n.tr("OpenRouter 是一个兼容 OpenAI 的代理服务，通过单一地址和一个 API 密钥即可访问大多数主流服务商（OpenAI、Claude、Gemini 等）的模型。如果不确定从哪家开始，用 OpenRouter 最省事：无需逐个配置服务商，就能用上大量模型。API 基础地址请填写 https://openrouter.ai/api/v1/。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Common scenarios
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("常见场景")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("Local Ollama server\n1. On the Connections page, tap \"New Connection\".\n2. Choose the provider type \"OpenAI-compatible service\".\n3. Set the connection name (e.g. \"ollama\").\n4. Set the API Base URL to your Ollama server, e.g. http://192.168.1.50:11434/v1.\n5. Leave the API key empty (Ollama usually doesn't need one).\n6. Save the connection, then add a model (e.g. \"llama3.3:70b\").")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        Label {
            text: i18n.tr("Cloud provider (OpenAI, Claude, Gemini)\n1. On the Connections page, tap \"New Connection\".\n2. Select the matching provider type.\n3. Enter your API key.\n4. Save the connection – default models are often loaded automatically.\n5. Add or edit models as needed.")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        Label {
            text: i18n.tr("OpenRouter / proxy\n1. On the Connections page, tap \"New Connection\" and choose \"OpenAI-compatible service\".\n2. Set the base URL to your proxy endpoint (for OpenRouter use https://openrouter.ai/api/v1/).\n3. Enter the API key if required.\n4. Save, then add the models that your proxy exposes.")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Model capabilities
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("模型能力")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("添加模型时可以标注它的能力：

• 支持视觉 — 模型可以分析你附加到消息中的图片。
• 支持函数调用 — 模型可以调用「工具」页中定义的工具。
• 支持联网搜索 — 模型可以联网获取最新信息。
• 强制发送 Max Tokens — 每次请求都附带 max_tokens 参数（部分服务商需要）。

Token 上限与温度是可选项，但有助于应用发送大小合适的请求。")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }

        // Tips
        Rectangle {
            width: parent.width; height: units.dp(1)
            color: theme.palette.normal.base
        }

        Label {
            text: i18n.tr("提示")
            fontSize: "medium"
            font.weight: Font.DemiBold
        }

        Label {
            text: i18n.tr("• Use \"Test Model\" after saving to verify connectivity.\n• Backups are created automatically before each config change; restore them from \"Backup & Restore\" on the Connections page.\n• \"Import Example Configuration\" replaces ALL connections and models with the bundled example (a backup is created first) — a quick way to get a starting point you can edit.\n• Advanced users can also edit ~/.config/aichat/config.yaml manually via SSH.")
            fontSize: "small"
            wrapMode: Text.WordWrap
            anchors { left: parent.left; right: parent.right }
        }
    }
}
