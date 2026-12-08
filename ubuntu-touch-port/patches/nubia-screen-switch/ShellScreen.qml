/*
* Copyright (C) 2016 Canonical Ltd.
*
* This program is free software; you can redistribute it and/or modify
* it under the terms of the GNU General Public License as published by
* the Free Software Foundation; version 3.
*
* This program is distributed in the hope that it will be useful,
* but WITHOUT ANY WARRANTY; without even the implied warranty of
* MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
* GNU General Public License for more details.
*
* You should have received a copy of the GNU General Public License
* along with this program.  If not, see <http://www.gnu.org/licenses/>.
*/

import QtQuick 2.15
import Lomiri.Components 1.3
import WindowManager 1.0
import Cursor 1.1
import GSettings 1.0
import "Components"

ScreenWindow {
    id: screenWindow

    color: "black"
    title: "Lomiri Shell"

    property int screenIndex: -1

    GSettings {
        id: nubiaScreen
        schema.id: "com.nubia.screen"
    }

    readonly property string nubiaMode: nubiaScreen.mode !== undefined ? nubiaScreen.mode : "auto"
    readonly property bool multiScreen: Screens.count > 1
    readonly property bool isBackScreen: {
        var n = screenWindow.screen ? ("" + screenWindow.screen.name) : "";
        return n.indexOf("DisplayPort") >= 0 || n.indexOf("DSI-2") >= 0 || n.indexOf("HDMI") >= 0;
    }

    // Which physical screen should host the phone shell.
    readonly property bool wantShell: {
        if (!multiScreen)
            return true;
        if (nubiaMode === "both")
            return true;
        if (nubiaMode === "back")
            return isBackScreen;
        if (nubiaMode === "front")
            return !isBackScreen;
        // auto: keep Lomiri convergence behavior (second screen primary)
        return screenIndex === 1;
    }

    readonly property bool primary: {
        if (!multiScreen)
            return true;
        if (nubiaMode === "both")
            return true;
        if (nubiaMode === "back")
            return isBackScreen;
        if (nubiaMode === "front")
            return !isBackScreen;

        if ((deviceConfiguration.category == "phone" || deviceConfiguration.category == "tablet")
             && Screens.count > 1 && screenIndex === 1)
            return true;

        return (Screens.count > 1 && screenIndex === 0)
    }

    Component.onCompleted: {
        console.log("[nubia-screen] loaded index=" + screenIndex
                    + " name=" + (screenWindow.screen ? screenWindow.screen.name : "?")
                    + " mode=" + nubiaMode
                    + " back=" + isBackScreen
                    + " wantShell=" + wantShell);
        activateTimer.start();
    }

    onNubiaModeChanged: {
        console.log("[nubia-screen] mode changed: " + nubiaMode
                    + " index=" + screenIndex
                    + " name=" + (screenWindow.screen ? screenWindow.screen.name : "?")
                    + " back=" + isBackScreen
                    + " wantShell=" + wantShell);
        activateTimer.start();
    }

    onWantShellChanged: {
        if (wantShell)
            activateTimer.start();
    }

    function updateActiveScreen() {
        if (!screenWindow.screen || Screens.count < 2)
            return;
        if (nubiaMode === "both")
            return;
        if (wantShell)
            screenWindow.screen.active = true;
    }

    Timer {
        id: activateTimer
        interval: 200
        repeat: false
        onTriggered: updateActiveScreen()
    }

    DeviceConfiguration {
        id: deviceConfiguration
    }

    Loader {
        id: loader
        width: screenWindow.width
        height: screenWindow.height

        sourceComponent: {
            if (wantShell)
                return shellComponent;

            if ((deviceConfiguration.category == "phone" || deviceConfiguration.category == "tablet")
                 && Screens.count > 1 && screenIndex === 0 && nubiaMode === "auto")
                return disabledScreenComponent;

            return blackScreenComponent;
        }
    }

    Component {
        id: shellComponent
        OrientedShell {
            implicitWidth: screenWindow.width
            implicitHeight: screenWindow.height
            screen: screenWindow.screen
            visible: true
            screenIndex: screenWindow.screenIndex

            deviceConfiguration {
                overrideName: (Screens.count > 1 && nubiaMode === "auto") ? "desktop" : false
            }
        }
    }

    Component {
        id: blackScreenComponent
        Rectangle {
            anchors.fill: parent
            color: "black"
        }
    }

    Component {
        id: disabledScreenComponent
        DisabledScreenNotice {
            screen: screenWindow.screen
            oskEnabled: Screens.count > 1
        }
    }
}
