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

/*
 * Non-visual helper that keeps the currently focused input field visible
 * above the on-screen keyboard inside a Flickable.
 *
 * Usage:
 *   Flickable { id: flick; anchors.fill: parent ... }
 *   KeyboardScroller { id: kbScroller; flick: flick }
 *   TextField { onActiveFocusChanged: if (activeFocus) kbScroller.focusedField = this }
 *
 * Two things happen when the OSK appears:
 *   1. `applyInset` (default true) reactively binds the Flickable's bottom
 *      anchor margin to the keyboard height, shrinking the viewport so its
 *      bottom edge sits just above the keyboard. This is a declarative binding
 *      (not a one-shot signal handler), so it tracks the keyboard geometry
 *      reliably as it animates in/out — the same approach ChatWindow uses.
 *   2. ensureVisible() scrolls contentY so the focused field is fully within
 *      that (now shrunken) viewport, with `padding` of breathing room.
 *
 * Because the viewport is already inset above the keyboard, the scroll math
 * only needs plain viewport geometry and is robust to the platform reporting a
 * transiently-empty keyboardRectangle during the show animation.
 *
 * NOTE: Do NOT combine this with MainView.anchorToKeyboard — that translates
 * the whole MainView (header included) and would double-count with the inset.
 */
Item {
    id: scroller

    // The Flickable whose contentY we adjust (and, if applyInset, whose bottom
    // margin we inset above the keyboard). Must use anchors (e.g. anchors.fill)
    // for the inset to take effect.
    property Flickable flick: null
    // The input Item that should be kept visible.
    property Item focusedField: null
    // Gap to keep between the field and the keyboard / viewport edges.
    property real padding: units.gu(2)
    // Whether to shrink the Flickable above the keyboard via its bottom margin.
    property bool applyInset: true

    // Height of the on-screen keyboard while it is visible, otherwise 0.
    // Guards against bogus/zero rectangles reported during the show/hide
    // animation. Reactive, so bindings on it re-evaluate automatically.
    readonly property real keyboardHeight: {
        if (!Qt.inputMethod.visible)
            return 0
        var kb = Qt.inputMethod.keyboardRectangle
        return (kb && kb.height > 0) ? kb.height : 0
    }

    // Non-visual helper; never takes layout space.
    width: 0
    height: 0
    visible: false

    // Reactively inset the Flickable's bottom margin so its viewport ends at
    // the top of the keyboard. Declarative binding => no signal-timing gaps.
    Binding {
        target: (scroller.applyInset && scroller.flick) ? scroller.flick.anchors : null
        property: "bottomMargin"
        value: scroller.keyboardHeight
        when: scroller.applyInset && scroller.flick !== null
    }

    Connections {
        target: Qt.inputMethod
        onVisibleChanged: {
            if (Qt.inputMethod.visible) Qt.callLater(scroller.ensureVisible)
        }
        onKeyboardRectangleChanged: {
            if (Qt.inputMethod.visible) Qt.callLater(scroller.ensureVisible)
        }
    }

    // Re-run the scroll whenever the keyboard height settles to a new value
    // (covers the case where visibleChanged fires before the rectangle is
    // populated, so the one-shot handlers above would otherwise miss it).
    onKeyboardHeightChanged: {
        if (keyboardHeight > 0) Qt.callLater(ensureVisible)
    }

    onFocusedFieldChanged: {
        if (focusedField && Qt.inputMethod.visible) Qt.callLater(ensureVisible)
    }

    function ensureVisible() {
        if (!flick || !focusedField) return

        var f = focusedField

        // Focused field rectangle in window/scene coordinates.
        var fTopWin = f.mapToItem(null, 0, 0).y
        var fBotWin = fTopWin + f.height

        // Flickable's visible rectangle in window/scene coordinates. With
        // applyInset the Flickable is already shrunk so flBotWin sits at (or
        // above) the keyboard top, making the clamp below a safe no-op.
        var flTopWin = flick.mapToItem(null, 0, 0).y
        var flBotWin = flTopWin + flick.height

        // Clamp the visible bottom to the top of the keyboard, if it is
        // currently occluding part of the Flickable.
        var visibleBottom = flBotWin
        var kb = Qt.inputMethod.keyboardRectangle
        if (kb && kb.height > 0 && kb.y < visibleBottom)
            visibleBottom = kb.y

        var visibleTop = flTopWin
        var maxY = Math.max(0, flick.contentHeight - flick.height)

        var delta = 0
        if (fBotWin + padding > visibleBottom) {
            // Field bottom is below the visible area -> scroll content up.
            delta = (fBotWin + padding) - visibleBottom
        } else if (fTopWin - padding < visibleTop) {
            // Field top is above the visible area -> scroll content down.
            delta = (fTopWin - padding) - visibleTop
        }

        if (delta !== 0) {
            flick.contentY = Math.max(0, Math.min(flick.contentY + delta, maxY))
        }
    }
}
