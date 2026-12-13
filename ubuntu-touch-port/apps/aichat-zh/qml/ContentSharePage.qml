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
    id: sharePage

    property string textContent: ""
    property var activeTransfer: null
    property bool transferCharged: false

    signal shareCompleted()
    signal shareCancelled()

    function chargeTransferIfPossible() {
        if (!activeTransfer || transferCharged) return
        if (activeTransfer.state !== ContentTransfer.InProgress) return

        // Charge the transfer only once it's actually in progress (known-good pattern).
        var item = contentItemComponent.createObject(sharePage)
        item.text = sharePage.textContent || ""

        activeTransfer.items = [item]
        activeTransfer.state = ContentTransfer.Charged
        transferCharged = true

        // Don't wait for Collected; it often never arrives for Share transfers.
        closeTimer.restart()
    }

    Timer {
        id: closeTimer
        interval: 800
        repeat: false
        onTriggered: {
            // Many share handlers never transition back to Collected/Finalized for the source app.
            // Drop our reference so ContentTransferHint goes away and let the hub continue.
            activeTransfer = null
            transferCharged = false
            shareCompleted()
        }
    }

    ContentPeerPicker {
        id: peerPicker
        anchors.fill: parent
        
        visible: true
        showTitle: false
        // We are sharing plain text (which can contain Markdown syntax).
        // Using ContentType.All can make some destinations treat it as a file (url) and ignore `text`.
        contentType: ContentType.Text
        handler: ContentHandler.Share
        
        onPeerSelected: {
            console.log("Share peer selected:", peer.name)
            console.log("Text to share:", sharePage.textContent)

            transferCharged = false

            peer.selectionType = ContentTransfer.Single
            activeTransfer = peer.request()

            // Be explicit about the transfer; some handlers rely on these.
            activeTransfer.selectionType = ContentTransfer.Single
            activeTransfer.direction = ContentTransfer.Share
            activeTransfer.contentType = ContentType.Text

            // Kick the transfer off (moves it to Initiated, then InProgress).
            activeTransfer.start()

            // In some cases the transfer reaches InProgress immediately; don't miss it.
            Qt.callLater(chargeTransferIfPossible)
        }
        
        onCancelPressed: {
            shareCancelled()
        }
    }
    
    Component {
        id: contentItemComponent
        ContentItem {}
    }
    
    Connections {
        target: activeTransfer
        ignoreUnknownSignals: true
        
        onStateChanged: {
            if (!activeTransfer) return

            console.log("Content transfer state changed:", activeTransfer.state)

            if (activeTransfer.state === ContentTransfer.InProgress) {
                chargeTransferIfPossible()
            } else if (activeTransfer.state === ContentTransfer.Collected) {
                // Clean up any temporary data created by the hub.
                activeTransfer.finalize()
                activeTransfer = null
                transferCharged = false
                shareCompleted()
            } else if (activeTransfer.state === ContentTransfer.Finalized) {
                activeTransfer = null
                transferCharged = false
                shareCompleted()
            } else if (activeTransfer.state === ContentTransfer.Aborted) {
                activeTransfer = null
                transferCharged = false
                shareCancelled()
            }
        }
    }
    
    ContentTransferHint {
        anchors.fill: parent
        activeTransfer: sharePage.activeTransfer
    }
}
