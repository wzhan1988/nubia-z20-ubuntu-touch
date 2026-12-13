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
import Lomiri.Content 1.3

Item {
    id: contentHubHandler

    // Signal emitted when content is received from another app.
    // - urls: local file URLs/paths (usually file://...)
    // - text: shared text or link
    signal filesReceived(var urls, string text)

    // Active transfer being processed
    property var activeTransfer: null

    // Pending transfer to finalize after the message is sent
    property var pendingTransfer: null

    // Call this after the attachment/message is sent to clean up
    function finalizeTransfer() {
        if (pendingTransfer) {
            console.log("ContentHubHandler: Finalizing transfer")
            pendingTransfer.finalize()
            pendingTransfer = null
        }
    }

    // Process a charged transfer – extract file URLs and text
    function processChargedTransfer(transfer) {
        console.log("ContentHubHandler: Processing charged transfer, items:",
                    transfer.items ? transfer.items.length : "null")

        var urls = []
        var texts = []

        if (transfer.items) {
            for (var i = 0; i < transfer.items.length; i++) {
                var item = transfer.items[i]

                var itemUrl = (item.url !== undefined && item.url !== null) ? item.url.toString() : ""
                var itemText = (item.text !== undefined && item.text !== null) ? item.text.toString() : ""

                if (itemUrl && itemUrl !== "") {
                    if (itemUrl.startsWith("file://") || itemUrl.startsWith("/") || itemUrl.startsWith("content://")) {
                        console.log("ContentHubHandler: Received file url:", itemUrl)
                        urls.push(itemUrl)
                    } else {
                        console.log("ContentHubHandler: Received link url:", itemUrl)
                        texts.push(itemUrl)
                    }
                }

                if (itemText && itemText !== "") {
                    console.log("ContentHubHandler: Received text:", itemText)
                    texts.push(itemText)
                }
            }
        }

        var text = texts.join("\n").trim()
        console.log("ContentHubHandler: Emitting filesReceived –", urls.length, "urls, text length:", text.length)

        if (urls.length > 0 || text.length > 0) {
            pendingTransfer = transfer
            filesReceived(urls, text)
        } else {
            console.log("ContentHubHandler: No usable content in transfer")
            transfer.finalize()
        }
    }

    // Connection to Content Hub for incoming transfers
    Connections {
        target: ContentHub

        onImportRequested: {
            console.log("ContentHubHandler: Import requested, state:", transfer.state)
            activeTransfer = transfer
            if (transfer.state === ContentTransfer.Charged) {
                processChargedTransfer(transfer)
                activeTransfer = null
            }
        }

        onExportRequested: {
            console.log("ContentHubHandler: Export requested, state:", transfer.state)
            activeTransfer = transfer
            if (transfer.state === ContentTransfer.Charged) {
                processChargedTransfer(transfer)
                activeTransfer = null
            }
        }

        onShareRequested: {
            console.log("ContentHubHandler: Share requested, state:", transfer.state)
            activeTransfer = transfer
            if (transfer.state === ContentTransfer.Charged) {
                processChargedTransfer(transfer)
                activeTransfer = null
            }
        }
    }

    // Handle transfer state changes
    Connections {
        target: activeTransfer
        ignoreUnknownSignals: true

        onStateChanged: {
            if (!activeTransfer) return

            console.log("ContentHubHandler: Transfer state changed to:", activeTransfer.state)

            if (activeTransfer.state === ContentTransfer.Charged) {
                processChargedTransfer(activeTransfer)
                activeTransfer = null
            } else if (activeTransfer.state === ContentTransfer.Aborted) {
                console.log("ContentHubHandler: Transfer aborted")
                activeTransfer = null
            }
        }
    }
}
