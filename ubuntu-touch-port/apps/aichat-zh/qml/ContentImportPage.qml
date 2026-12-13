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
    id: importPage

    property var contentType: ContentType.Pictures
    property var activeTransfer: null

    // Signal when import completes with file URLs
    signal importCompleted(var urls)
    signal importCancelled()

    // Store for persisting imported files to app's data directory
    ContentStore {
        id: appStore
        scope: ContentScope.App
    }

    // Peer picker – shows available source apps (Gallery, File Manager, etc.)
    ContentPeerPicker {
        id: peerPicker
        anchors.fill: parent

        visible: true
        showTitle: false
        contentType: importPage.contentType
        handler: ContentHandler.Source

        onPeerSelected: {
            console.log("ContentImportPage: Source peer selected:", peer.name)
            activeTransfer = peer.request(appStore)
            console.log("ContentImportPage: Transfer requested, state:",
                        activeTransfer ? activeTransfer.state : "null")
        }

        onCancelPressed: {
            importCancelled()
        }
    }

    // Handle transfer state changes
    Connections {
        target: activeTransfer
        ignoreUnknownSignals: true

        onStateChanged: {
            if (!activeTransfer) return

            console.log("ContentImportPage: Transfer state changed:", activeTransfer.state)

            if (activeTransfer.state === ContentTransfer.Charged) {
                var urls = []
                for (var i = 0; i < activeTransfer.items.length; i++) {
                    var item = activeTransfer.items[i]
                    console.log("ContentImportPage: Imported file:", item.url)
                    urls.push(item.url.toString())
                }

                activeTransfer.finalize()
                activeTransfer = null

                importCompleted(urls)

            } else if (activeTransfer.state === ContentTransfer.Aborted) {
                console.log("ContentImportPage: Transfer aborted")
                activeTransfer = null
                importCancelled()
            }
        }
    }

    // Transfer hint overlay
    ContentTransferHint {
        anchors.fill: parent
        activeTransfer: importPage.activeTransfer
    }
}
