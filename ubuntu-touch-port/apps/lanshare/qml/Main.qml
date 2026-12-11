import QtQuick 2.12
import Lomiri.Components 1.3

/* 互传 Lanshare —— Ubuntu Touch 端
   后端 server/app.py 提供 state/send/pair 等接口，本文件只做界面与轮询。 */
MainView {
    id: root
    applicationName: "com.example.lanshare"
    backgroundColor: "#f5f2f7"
    width: units.gu(50)
    height: units.gu(90)
    anchorToKeyboard: true

    property string baseUrl: "http://127.0.0.1:8899"

    readonly property var clr: ({
        brand: "#772953",
        brandDark: "#5d1f42",
        bg: "#f5f2f7",
        card: "#ffffff",
        text: "#161616",
        sub: "#6d6870",
        line: "#e6e1e8",
        bubbleIn: "#ffffff",
        bubbleOut: "#772953",
        danger: "#c7162b",
        ok: "#3a8a3f"
    })

    property var me: ({ id: "", name: "", pin: "", inbox: "", ip: "" })
    property bool online: false
    property bool busy: false
    property string page: "devices"      // devices | chat | settings
    property string prevPage: "devices"
    property string chatPeer: ""
    property string toastText: ""

    ListModel { id: peersModel }
    ListModel { id: msgs }

    // 跨文件访问：id 不是属性，子页面通过 app.devList / app.msgList 取模型
    readonly property QtObject devList: peersModel
    readonly property QtObject msgList: msgs

    // ---------------------------------------------------------------- 网络

    function api(method, path, body, cb) {
        var xhr = new XMLHttpRequest()
        xhr.open(method, root.baseUrl + path)
        xhr.timeout = 60000
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE) {
                var data = null
                try { data = JSON.parse(xhr.responseText) } catch (e) { data = null }
                if (cb) cb(xhr.status, data)
            }
        }
        if (method === "POST") {
            xhr.setRequestHeader("Content-Type", "application/json")
            xhr.send(JSON.stringify(body || {}))
        } else {
            xhr.send(null)
        }
    }

    function refresh() {
        api("GET", "/api/state?after=0", null, function(status, d) {
            if (status !== 200 || !d || !d.ok) {
                root.online = false
                return
            }
            root.online = true
            root.me = d.me
            syncPeers(d.peers || [])
            syncMsgs(d.msgs || [])
            root.lastRefresh = Date.now()
        })
    }

    property double lastRefresh: 0

    function syncPeers(list) {
        // 过滤掉「很久没广播过、也没配对」的残留记录，避免设备列表里堆假设备
        var nowTs = Date.now()
        var visible = []
        for (var i = 0; i < (list || []).length; i++) {
            var it = list[i]
            var seen = nowTs - (it.lastSeen || 0)
            if ((it.token || "") === "" && seen > 30 * 60 * 1000) continue
            visible.push(it)
        }
        list = visible
        if (peersModel.count !== list.length) {
            peersModel.clear()
            for (var i = 0; i < list.length; i++) peersModel.append(flatPeer(list[i]))
            return
        }
        for (var j = 0; j < list.length; j++) {
            var p = flatPeer(list[j])
            var old = peersModel.get(j)
            if (old.pid !== p.pid) {
                peersModel.clear()
                for (var k = 0; k < list.length; k++) peersModel.append(flatPeer(list[k]))
                return
            }
            var changed = false
            for (var key in p) {
                if (String(old[key]) !== String(p[key])) changed = true
            }
            if (changed) peersModel.set(j, p)
        }
    }

    function flatPeer(p) {
        var t = p.lastSeen || 0
        return {
            pid: p.id || "",
            pname: p.name || "未命名设备",
            plat: p.plat || "?",
            ip: p.ip || "",
            port: p.port || 0,
            token: p.token || "",
            lastSeen: t,
            seenAgo: Math.max(0, Math.round((Date.now() - t) / 1000))
        }
    }

    function flatMsg(m) {
        var f = m.file || {}
        return {
            mid: m.mid || "",
            seq: m.seq || 0,
            dir: m.dir || "in",
            kind: m.kind || "text",
            text: m.text || "",
            fname: f.name || "",
            fsize: f.size || 0,
            fmime: f.mime || "",
            fpath: f.path || "",
            peerId: (m.peer || {}).id || "",
            peerName: (m.peer || {}).name || "",
            ts: m.ts || 0,
            state: m.state || "ok",
            err: m.err || ""
        }
    }

    function syncMsgs(list) {
        // 服务端全量返回最近 300 条：条数不同就重建，否则原地更新状态
        if (msgs.count !== list.length) {
            msgs.clear()
            for (var i = 0; i < list.length; i++) msgs.append(flatMsg(list[i]))
            return
        }
        for (var j = 0; j < list.length; j++) {
            if (msgs.get(j).seq !== list[j].seq) {
                msgs.clear()
                for (var k = 0; k < list.length; k++) msgs.append(flatMsg(list[k]))
                return
            }
            var nm = flatMsg(list[j])
            if (msgs.get(j).state !== nm.state || msgs.get(j).result !== nm.err) {
                msgs.setProperty(j, "state", nm.state)
            }
        }
    }

    function peerById(id) {
        for (var i = 0; i < peersModel.count; i++) {
            if (peersModel.get(i).pid === id) return peersModel.get(i)
        }
        return null
    }

    function msgCountOf(pid) {
        var n = 0
        for (var i = 0; i < msgs.count; i++) {
            if (msgs.get(i).peerId === pid) n++
        }
        return n
    }

    function lastMsgOf(pid) {
        for (var i = msgs.count - 1; i >= 0; i--) {
            if (msgs.get(i).peerId === pid) return msgs.get(i)
        }
        return null
    }

    // ---------------------------------------------------------------- 操作

    function sendText(pid, text) {
        if (!text || !text.trim()) return
        api("POST", "/api/send", { peer: pid, text: text }, function(status, d) {
            if (!d || !d.ok) {
                root.showToast(d && d.err === "notpaired" ? "请先配对" : "发送失败")
                return
            }
            refresh()
        })
    }

    function sendFile(pid, path) {
        root.busy = true
        api("POST", "/api/sendfile", { peer: pid, path: path }, function(status, d) {
            root.busy = false
            if (!d || !d.ok) {
                root.showToast(d && d.err === "notpaired" ? "请先配对" : "发送失败")
                return
            }
            root.showToast("已开始发送")
            refresh()
        })
    }

    function pairPeer(pid, pin, cb) {
        api("POST", "/api/pair_peer", { peer: pid, pin: pin }, function(status, d) {
            if (d && d.ok) {
                root.showToast("已与 " + d.peer + " 配对")
                refresh()
            } else {
                root.showToast(d && d.err === "badpin" ? "配对码不对" : "配对失败")
            }
            if (cb) cb(d && d.ok)
        })
    }

    function saveSettings(name, pin) {
        api("POST", "/api/settings", { name: name, pin: pin }, function(status, d) {
            if (d && d.ok) {
                root.me = d.me
                root.showToast("已保存")
            } else {
                root.showToast("保存失败：配对码需 4 位数字")
            }
        })
    }

    function clearHistory() {
        api("POST", "/api/clear", {}, function(status, d) {
            msgs.clear()
            root.showToast("记录已清空")
        })
    }

    function openFile(mid) {
        api("POST", "/api/open", { mid: mid }, function(status, d) {
            if (!d || !d.ok) root.showToast("打不开这个文件")
        })
    }

    function showToast(t) {
        root.toastText = t
        toastTimer.restart()
    }

    // 页面栈：设置页返回时回到进入前的页面（会话或设备列表）
    function goPage(p) {
        if (p === root.page) return
        root.prevPage = root.page
        root.page = p
    }

    function backPage() {
        if (root.page === "settings") {
            root.page = root.prevPage
        } else if (root.page === "chat") {
            root.page = "devices"
            root.chatPeer = ""
        } else {
            root.page = "devices"
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        onTriggered: root.toastText = ""
    }

    Timer {
        interval: 1500
        running: true
        repeat: true
        triggeredOnStart: true
        onTriggered: root.refresh()
    }

    // ---------------------------------------------------------------- 布局

    Rectangle {
        id: header
        width: parent.width
        height: units.dp(50)
        color: root.clr.brand
        z: 3

        Row {
            anchors.left: parent.left
            anchors.leftMargin: units.dp(8)
            anchors.verticalCenter: parent.verticalCenter
            spacing: units.dp(4)

            Rectangle {
                visible: root.page !== "devices"
                width: units.dp(38); height: units.dp(38); radius: width / 2
                color: backArea.pressed ? Qt.rgba(1, 1, 1, 0.18) : "transparent"

                Icon {
                    anchors.centerIn: parent
                    width: units.dp(22); height: units.dp(22)
                    name: "back"
                    color: "white"
                }
                MouseArea {
                    id: backArea
                    anchors.fill: parent
                    onClicked: root.backPage()
                }
            }
        }

        Text {
            anchors.centerIn: parent
            text: root.page === "settings" ? "设置"
                                        : (root.page === "chat"
                                           ? ((root.peerById(root.chatPeer) || {}).pname || "会话")
                                           : "互传")
            color: "white"
            font.family: "Ubuntu"
            font.pixelSize: units.dp(17)
            font.bold: true
            elide: Text.ElideRight
            width: parent.width - units.dp(110)
            horizontalAlignment: Text.AlignHCenter
        }

        Row {
            anchors.right: parent.right
            anchors.rightMargin: units.dp(8)
            anchors.verticalCenter: parent.verticalCenter

            Rectangle {
                width: units.dp(38); height: units.dp(38); radius: width / 2
                visible: root.page !== "settings"
                color: setArea.pressed ? Qt.rgba(1, 1, 1, 0.18) : "transparent"

                Icon {
                    anchors.centerIn: parent
                    width: units.dp(21); height: units.dp(21)
                    name: "settings"
                    color: "white"
                }
                MouseArea {
                    id: setArea
                    anchors.fill: parent
                    onClicked: root.goPage("settings")
                }
            }
        }
    }

    // 连接状态条
    Rectangle {
        id: linkBar
        anchors.top: header.bottom
        width: parent.width
        height: root.online ? 0 : units.dp(30)
        color: "#fdf0ef"
        clip: true

        Text {
            anchors.centerIn: parent
            text: "后台服务未就绪，正在重连…"
            color: root.clr.danger
            font.pixelSize: units.dp(12)
        }
    }

    Item {
        id: content
        anchors.top: linkBar.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: parent.bottom

        DevicesPage {
            id: devicesPage
            app: root
            visible: root.page === "devices"
            anchors.fill: parent
        }

        ChatPage {
            id: chatPage
            app: root
            peerId: root.chatPeer
            visible: root.page === "chat"
            anchors.fill: parent
        }

        SettingsPage {
            id: settingsPage
            app: root
            visible: root.page === "settings"
            anchors.fill: parent
        }
    }

    // toast
    Rectangle {
        id: toast
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: units.dp(28)
        width: Math.min(parent.width - units.dp(40), toastLabel.width + units.dp(34))
        height: units.dp(38)
        radius: units.dp(19)
        color: "#e6161616"
        visible: root.toastText !== ""
        opacity: visible ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 160 } }

        Text {
            id: toastLabel
            anchors.centerIn: parent
            text: root.toastText
            color: "white"
            font.pixelSize: units.dp(13)
        }
    }
}
