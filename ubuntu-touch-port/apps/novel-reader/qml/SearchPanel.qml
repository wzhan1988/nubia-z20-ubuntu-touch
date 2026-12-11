import QtQuick 2.12
import Lomiri.Components 1.3

// 网络书搜索 + 书源管理
Item {
    id: panel
    property var theme
    property string baseUrl: "http://127.0.0.1:8812"
    property string mode: "search"      // search | sources
    property bool busy: false
    property bool importOpen: false
    property string statusText: ""
    property string addingBookUrl: ""
    property string sourceFilterId: ""
    property string sourceFilterName: ""
    property bool searching: false
    property bool searched: false
    property bool stopped: false
    property bool exactSearch: false
    property string searchKey: ""
    property int searchSeq: 0
    property int searchDone: 0
    property int searchTotal: 0
    property bool purifyEnabled: true
    property int purifyUsable: 0
    property int searchErrors: 0
    property int activeSearch: 0
    property var searchQueue: []
    property var searchXhrs: []
    property var seenKeys: ({})

    signal closed()
    signal bookAdded(string bookId)

    visible: false
    z: 55

    ListModel { id: resultModel }
    ListModel { id: sourceModel }
    ListModel { id: fileModel }

    function req(method, path, body, cb, timeout) {
        var xhr = new XMLHttpRequest()
        xhr.open(method, panel.baseUrl + path)
        xhr.timeout = timeout || 60000
        xhr.onreadystatechange = function() {
            if (xhr.readyState !== XMLHttpRequest.DONE)
                return
            var data = null
            try { data = JSON.parse(xhr.responseText) } catch (e) { data = null }
            if (cb) cb(xhr.status, data)
        }
        if (body !== null && body !== undefined)
            xhr.setRequestHeader("Content-Type", "application/json")
        xhr.send(body !== null && body !== undefined ? JSON.stringify(body) : null)
        return xhr
    }

    onVisibleChanged: {
        if (!visible)
            panel.cancelSearch(false)
    }

    function open() {
        mode = "search"
        importOpen = false
        statusText = ""
        searched = false
        sourceFilterId = ""
        sourceFilterName = ""
        loadSources()
        loadPurify()
    }

    function loadPurify() {
        req("GET", "/api/purify", null, function(status, data) {
            if (status !== 200 || !data) return
            panel.purifyEnabled = !!data.enabled
            panel.purifyUsable = data.usable || 0
        })
    }

    function togglePurify() {
        req("POST", "/api/purify", { enabled: !panel.purifyEnabled }, function(status, data) {
            if (status !== 200 || !data) {
                statusText = "操作失败"
                return
            }
            panel.purifyEnabled = !!data.enabled
            panel.purifyUsable = data.usable || 0
            statusText = data.enabled
                    ? ("正文净化已开启（内置 + " + (data.usable || 0) + " 条导入规则）")
                    : "正文净化已关闭"
        })
    }

    function searchStatusLabel() {
        var suffix = searchErrors > 0 ? ("（" + searchErrors + " 个书源出错）") : ""
        var head = exactSearch ? "精准搜索" : "搜索"
        if (searching) {
            if (searchTotal <= 0)
                return "正在搜索…"
            return head + "中… " + searchDone + "/" + searchTotal
                + " · 已 " + resultModel.count + " 条"
        }
        if (!searched)
            return ""
        if (stopped)
            return "已停止 · " + resultModel.count + " 条" + suffix
        if (resultModel.count === 0)
            return searchErrors > 0
                ? (head + "完成 · 没有结果" + suffix)
                : (head + "完成 · 没有找到")
        return head + "已完成 · " + resultModel.count + " 条" + suffix
    }

    function toggleExact() {
        exactSearch = !exactSearch
        if (mode === "search" && (input.text || "").trim().length > 0)
            doSearch()
    }

    // 注意：不能用 /\s+/ 正则，Z20 上 Qt 的 \s 会误伤部分汉字
    function normalizeTitle(t) {
        var s = (t || "").toLowerCase()
        var out = ""
        for (var i = 0; i < s.length; i++) {
            var c = s.charAt(i)
            if (c !== " " && c !== "\t" && c !== "\n" && c !== "\r"
                    && c !== "\u3000" && c !== "\u00a0")
                out += c
        }
        return out
    }

    function useSource(id, name) {
        sourceFilterId = id
        sourceFilterName = name
        mode = "search"
        statusText = "只搜索「" + name + "」"
    }

    function loadSources() {
        req("GET", "/api/sources", null, function(status, data) {
            if (status !== 200 || !data) return
            sourceModel.clear()
            for (var i = 0; i < data.length; i++)
                sourceModel.append(data[i])
        })
    }

    // ------------------------------------------------------------ 流式搜索

    function doSearch() {
        var key = (input.text || "").trim()
        if (key.length === 0) {
            statusText = "请输入书名或作者"
            return
        }
        if (busy) return
        cancelSearch(false)
        searchKey = key
        searched = true
        stopped = false
        statusText = ""
        resultModel.clear()
        seenKeys = ({})
        searchErrors = 0
        searchDone = 0
        searchTotal = 0
        searchQueue = []
        var seq = searchSeq
        var ids = collectSearchIds()

        // 书源列表还没加载好：先拉书源，再开始流式搜索
        if (ids.length === 0) {
            searching = true
            var xhr0 = req("GET", "/api/sources", null,
                function(status, data) {
                    if (seq !== panel.searchSeq)
                        return
                    panel.searching = false
                    if (status !== 200 || !data || data.length === 0) {
                        panel.searched = false
                        panel.statusText = "还没有书源，请先在「书源」里导入"
                        return
                    }
                    panel.sourceModel.clear()
                    for (var i = 0; i < data.length; i++)
                        panel.sourceModel.append(data[i])
                    panel.startStreaming(key, seq)
                }, 20000)
            searchXhrs.push(xhr0)
            return
        }

        startStreaming(key, seq)
    }

    function collectSearchIds() {
        var ids = []
        if (sourceFilterId.length > 0) {
            ids.push(sourceFilterId)
            return ids
        }
        for (var i = 0; i < sourceModel.count; i++) {
            var s = sourceModel.get(i)
            if (s.enabled)
                ids.push(s.id)
        }
        return ids
    }

    function startStreaming(key, seq) {
        if (seq !== searchSeq)
            return
        var ids = collectSearchIds()
        if (ids.length === 0) {
            searching = false
            searched = false
            statusText = "没有启用的书源，请先在「书源」里导入并启用"
            return
        }
        searching = true
        searchTotal = ids.length
        searchQueue = ids.slice(0)
        pumpSearch(seq)
    }

    function pumpSearch(seq) {
        while (seq === panel.searchSeq && panel.searchQueue.length > 0
               && panel.activeSearch < 12) {
            var sid = panel.searchQueue.shift()
            var key = (input.text || "").trim()
            panel.activeSearch++
            var xhr = req("GET",
                "/api/search?q=" + encodeURIComponent(key)
                    + "&sourceId=" + encodeURIComponent(sid), null,
                function(status, data) {
                    if (seq !== panel.searchSeq)
                        return
                    panel.activeSearch = Math.max(0, panel.activeSearch - 1)
                    panel.onSourceResult(seq, status, data)
                }, 30000)
            panel.searchXhrs.push(xhr)
        }
    }

    function onSourceResult(seq, status, data) {
        if (seq !== panel.searchSeq)
            return
        searchDone++
        if (status === 200 && data) {
            appendResults(data.results || [])
            searchErrors += (data.errors || []).length
        } else {
            searchErrors++
        }
        if (searchDone >= searchTotal) {
            finishSearch()
            return
        }
        pumpSearch(seq)
    }

    function appendResults(list) {
        for (var i = 0; i < list.length; i++) {
            var it = list[i]
            var keep = !exactSearch
                || (normalizeTitle(it.title) === normalizeTitle(searchKey))
            if (!keep)
                continue
            var dedup = it.bookUrl || (it.title + "|" + it.author)
            if (seenKeys[dedup])
                continue
            seenKeys[dedup] = true
            resultModel.append(it)
        }
    }

    function finishSearch() {
        searching = false
        activeSearch = 0
        searchQueue = []
        searchXhrs = []
        stopped = false
        // 进度和结果数都在搜索框下方的状态行里，底栏不再重复
        statusText = ""
    }

    function stopSearch() {
        if (!searching)
            return
        cancelSearch(false)
        stopped = true
        searched = true
        statusText = ""
    }

    function cancelSearch(resetStatus) {
        searchSeq++
        searching = false
        activeSearch = 0
        searchQueue = []
        for (var i = 0; i < searchXhrs.length; i++) {
            try { searchXhrs[i].abort() } catch (e) {}
        }
        searchXhrs = []
        if (resetStatus === true)
            statusText = ""
    }

    function addResult(index) {
        if (index < 0 || index >= resultModel.count)
            return
        if (panel.addingBookUrl.length > 0) {
            statusText = "正在加入上一本，请稍候"
            return
        }
        var item = resultModel.get(index)
        if (!item.bookUrl) {
            statusText = "这条结果缺少书籍地址，换一个书源试试"
            return
        }
        // 后台抓目录，不遮挡搜索页；成功后才进入阅读
        panel.addingBookUrl = item.bookUrl
        statusText = "正在后台抓取目录…可以继续搜索"
        req("POST", "/api/online", {
            sourceId: item.sourceId,
            bookUrl: item.bookUrl,
            title: item.title,
            author: item.author,
            intro: item.intro,
            coverUrl: item.coverUrl
        }, function(status, data) {
            panel.addingBookUrl = ""
            if (status !== 200 || !data || !data.id) {
                statusText = (data && data.error) ? data.error : "加入书架失败"
                return
            }
            statusText = "已加入《" + (data.title || item.title) + "》，正在打开…"
            panel.bookAdded(data.id)
        })
    }

    function loadImportable() {
        fileModel.clear()
        busy = true
        req("GET", "/api/sources/importable", null, function(status, data) {
            busy = false
            if (status !== 200 || !data) {
                statusText = "扫描失败"
                return
            }
            for (var i = 0; i < data.length; i++)
                fileModel.append(data[i])
        })
    }

    function importSource(path) {
        if (busy) return
        busy = true
        statusText = "正在导入…"
        req("POST", "/api/sources/import", { path: path }, function(status, data) {
            busy = false
            if (status !== 200 || !data) {
                statusText = (data && data.error) ? data.error : "导入失败"
                return
            }
            importOpen = false
            if (data.rules !== undefined) {
                statusText = "已导入净化规则 " + data.rules + " 条，可运行 " + data.usable + " 条"
                loadPurify()
                return
            }
            statusText = "导入 " + data.imported + " 个书源"
                + (data.skipped > 0 ? ("，跳过 " + data.skipped + " 个") : "")
            loadSources()
        })
    }

    function importSourceUrl(url) {
        if (busy) return
        var u = (url || "").trim()
        if (u.length === 0) {
            statusText = "请粘贴书源链接"
            return
        }
        busy = true
        statusText = "正在下载并导入…"
        req("POST", "/api/sources/import_url", { url: u }, function(status, data) {
            busy = false
            if (status !== 200 || !data) {
                statusText = (data && data.error) ? data.error : "链接导入失败"
                return
            }
            importOpen = false
            if (data.rules !== undefined) {
                statusText = "已从链接导入净化规则 " + data.rules + " 条，可运行 " + data.usable + " 条"
                loadPurify()
                return
            }
            statusText = "已从链接导入 " + data.imported + " 个书源，共 " + data.total + " 个"
                + (data.skipped > 0 ? ("（跳过 " + data.skipped + " 个）") : "")
            loadSources()
        }, 600000)
    }

    function toggleSource(index) {
        var src = sourceModel.get(index)
        var next = !src.enabled
        req("POST", "/api/sources/" + src.id, { enabled: next }, function(status, data) {
            if (status !== 200) {
                statusText = "操作失败"
                return
            }
            sourceModel.setProperty(index, "enabled", next)
        })
    }

    function deleteSource(index) {
        var src = sourceModel.get(index)
        req("DELETE", "/api/sources/" + src.id, null, function(status, data) {
            if (status !== 200) {
                statusText = "删除失败"
                return
            }
            sourceModel.remove(index)
            statusText = "已删除书源"
        })
    }

    function sizeText(size) {
        if (size >= 1024 * 1024)
            return (size / 1024 / 1024).toFixed(1) + " MB"
        return Math.max(1, Math.round(size / 1024)) + " KB"
    }

    Rectangle {
        anchors.fill: parent
        color: panel.theme.bg
    }

    // ------------------------------------------------------------ 顶栏

    Item {
        id: head
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: units.dp(46)

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: panel.theme.divider
        }

        Item {
            id: backBtn
            anchors.left: parent.left
            anchors.leftMargin: units.dp(4)
            anchors.verticalCenter: parent.verticalCenter
            width: units.dp(38)
            height: units.dp(38)

            Icon {
                anchors.centerIn: parent
                width: units.dp(20)
                height: units.dp(20)
                name: "close"
                color: panel.theme.text
            }
            MouseArea {
                anchors.fill: parent
                onClicked: panel.closed()
            }
        }

        Text {
            anchors.left: backBtn.right
            anchors.right: modeBtn.left
            anchors.verticalCenter: parent.verticalCenter
            text: panel.mode === "search" ? "搜索书籍" : "书源管理"
            color: panel.theme.text
            font.pixelSize: units.dp(15)
            font.bold: true
            elide: Text.ElideRight
        }

        Item {
            id: modeBtn
            anchors.right: parent.right
            anchors.rightMargin: units.dp(6)
            anchors.verticalCenter: parent.verticalCenter
            width: units.dp(64)
            height: units.dp(34)

            Rectangle {
                anchors.fill: parent
                radius: units.dp(4)
                color: panel.theme.panel

                Text {
                    anchors.centerIn: parent
                    text: panel.mode === "search" ? "书源" : "搜索"
                    color: panel.theme.text
                    font.pixelSize: units.dp(12)
                }
            }
            MouseArea {
                anchors.fill: parent
                onClicked: {
                    panel.cancelSearch(false)
                    panel.statusText = ""
                    panel.mode = panel.mode === "search" ? "sources" : "search"
                    if (panel.mode === "sources")
                        panel.loadSources()
                }
            }
        }
    }

    // ------------------------------------------------------------ 搜索页

    Item {
        id: searchPage
        visible: panel.mode === "search"
        anchors.top: head.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: statusBar.top

        Item {
            id: searchRow
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: units.dp(52)

            Rectangle {
                id: inputBox
                anchors.left: parent.left
                anchors.leftMargin: units.dp(12)
                anchors.right: exactBtn.left
                anchors.rightMargin: units.dp(8)
                anchors.verticalCenter: parent.verticalCenter
                height: units.dp(36)
                radius: units.dp(4)
                color: panel.theme.panel
                border.color: input.activeFocus ? panel.theme.accent : panel.theme.divider
                border.width: 1

                TextInput {
                    id: input
                    anchors.fill: parent
                    anchors.leftMargin: units.dp(10)
                    anchors.rightMargin: units.dp(24)
                    verticalAlignment: TextInput.AlignVCenter
                    color: panel.theme.text
                    selectionColor: panel.theme.accent
                    selectedTextColor: panel.theme.bg
                    font.pixelSize: units.dp(13)
                    clip: true
                    onAccepted: panel.doSearch()

                    Text {
                        visible: input.text.length === 0
                        anchors.verticalCenter: parent.verticalCenter
                        text: "书名 / 作者"
                        color: panel.theme.subtext
                        font.pixelSize: units.dp(13)
                    }
                }

                Item {
                    visible: input.text.length > 0
                    anchors.right: parent.right
                    anchors.rightMargin: units.dp(2)
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.dp(24)
                    height: units.dp(24)

                    Icon {
                        anchors.centerIn: parent
                        width: units.dp(13)
                        height: units.dp(13)
                        name: "close"
                        color: panel.theme.subtext
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: input.text = ""
                    }
                }
            }

            // 精准搜索开关：只保留书名与关键词完全一致的结果
            Rectangle {
                id: exactBtn
                anchors.right: searchBtn.left
                anchors.rightMargin: units.dp(6)
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(44)
                height: units.dp(26)
                radius: units.dp(13)
                color: panel.exactSearch ? panel.theme.accent : "transparent"
                border.color: panel.exactSearch ? panel.theme.accent : panel.theme.divider
                border.width: 1

                Text {
                    anchors.centerIn: parent
                    text: "精准"
                    color: panel.exactSearch ? panel.theme.bg : panel.theme.subtext
                    font.pixelSize: units.dp(11)
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: panel.toggleExact()
                }
            }

            Button {
                id: searchBtn
                anchors.right: parent.right
                anchors.rightMargin: units.dp(12)
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(64)
                text: panel.searching ? "停止" : "搜索"
                enabled: !panel.busy
                onClicked: panel.searching ? panel.stopSearch() : panel.doSearch()
            }
        }

        // 搜索状态：搜索中… x/y · 已 N 条 / 搜索已完成 · N 条
        Item {
            id: searchStatusRow
            anchors.top: searchRow.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: (panel.searching || panel.searched) ? units.dp(26) : 0
            clip: true

            Row {
                anchors.left: parent.left
                anchors.leftMargin: units.dp(14)
                anchors.verticalCenter: parent.verticalCenter
                height: units.dp(16)
                spacing: units.dp(6)

                ActivityIndicator {
                    width: units.dp(14)
                    height: units.dp(14)
                    visible: panel.searching
                    running: panel.searching
                }

                Text {
                    text: panel.searchStatusLabel()
                    color: panel.searching ? panel.theme.accent : panel.theme.subtext
                    font.pixelSize: units.dp(10)
                }
            }
        }

        // 指定书源过滤条
        Item {
            id: filterRow
            anchors.top: searchStatusRow.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            height: panel.sourceFilterId.length > 0 ? units.dp(30) : 0
            clip: true

            Rectangle {
                anchors.left: parent.left
                anchors.leftMargin: units.dp(12)
                anchors.verticalCenter: parent.verticalCenter
                height: units.dp(22)
                width: filterLabel.width + units.dp(40)
                radius: units.dp(11)
                color: panel.theme.panelAlt

                Text {
                    id: filterLabel
                    anchors.left: parent.left
                    anchors.leftMargin: units.dp(10)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "书源：" + panel.sourceFilterName
                    color: panel.theme.subtext
                    font.pixelSize: units.dp(10)
                    elide: Text.ElideRight
                    width: Math.min(implicitWidth, panel.width - units.dp(80))
                }

                Item {
                    anchors.right: parent.right
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.dp(24)
                    height: units.dp(24)

                    Icon {
                        anchors.centerIn: parent
                        width: units.dp(11)
                        height: units.dp(11)
                        name: "close"
                        color: panel.theme.subtext
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: {
                            panel.sourceFilterId = ""
                            panel.sourceFilterName = ""
                            panel.statusText = ""
                        }
                    }
                }
            }
        }

        ListView {
            id: resultList
            anchors.top: filterRow.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true
            model: resultModel

            delegate: Item {
                width: resultList.width
                height: units.dp(78)

                Rectangle {
                    x: units.dp(12)
                    width: parent.width - units.dp(24)
                    height: parent.height - units.dp(8)
                    anchors.verticalCenter: parent.verticalCenter
                    radius: units.dp(4)
                    color: tapArea.pressed ? panel.theme.panelAlt : panel.theme.panel
                }

                Text {
                    x: units.dp(22)
                    y: units.dp(11)
                    width: Math.max(0, parent.width - units.dp(44))
                    text: model.title
                    color: panel.theme.text
                    font.pixelSize: units.dp(14)
                    font.bold: true
                    elide: Text.ElideRight
                }

                Text {
                    x: units.dp(22)
                    y: units.dp(31)
                    width: Math.max(0, parent.width - units.dp(44))
                    text: {
                        var parts = []
                        if (model.author) parts.push(model.author)
                        if (model.sourceName) parts.push(model.sourceName)
                        if (model.lastChapter) parts.push(model.lastChapter)
                        return parts.join("  ·  ")
                    }
                    color: panel.theme.subtext
                    font.pixelSize: units.dp(10)
                    elide: Text.ElideRight
                }

                Text {
                    x: units.dp(22)
                    y: units.dp(46)
                    width: Math.max(0, parent.width - units.dp(44))
                    text: model.intro ? model.intro : ""
                    color: panel.theme.subtext
                    font.pixelSize: units.dp(10)
                    elide: Text.ElideRight
                    maximumLineCount: 1
                }

                Rectangle {
                    anchors.right: parent.right
                    anchors.rightMargin: units.dp(20)
                    anchors.bottom: parent.bottom
                    anchors.bottomMargin: units.dp(20)
                    width: units.dp(52)
                    height: units.dp(24)
                    radius: units.dp(3)
                    color: panel.addingBookUrl === model.bookUrl
                           ? panel.theme.panelAlt : panel.theme.accent

                    Text {
                        anchors.centerIn: parent
                        text: panel.addingBookUrl === model.bookUrl ? "加入中" : "加入"
                        color: panel.addingBookUrl === model.bookUrl
                               ? panel.theme.subtext : "#fdf8ec"
                        font.pixelSize: units.dp(11)
                    }
                }

                MouseArea {
                    id: tapArea
                    anchors.fill: parent
                    enabled: panel.addingBookUrl !== model.bookUrl
                    onClicked: panel.addResult(index)
                }
            }
        }

        Text {
            visible: resultModel.count === 0 && !panel.busy && !panel.searching
            anchors.centerIn: parent
            width: Math.max(0, parent.width - units.dp(64))
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            lineHeight: 1.7
            text: panel.searched
                  ? "没有找到这本书\n换个关键词，或换一个书源再试"
                  : "输入书名搜索网络书城\n记得先在「书源」里导入书源 JSON"
            color: panel.theme.subtext
            font.pixelSize: units.dp(12)
        }
    }

    // ------------------------------------------------------------ 书源页

    Item {
        id: sourcePage
        visible: panel.mode === "sources"
        anchors.top: head.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: statusBar.top

        Item {
            id: srcActions
            anchors.top: parent.top
            anchors.left: parent.left
            anchors.right: parent.right
            height: units.dp(50)

            Button {
                anchors.left: parent.left
                anchors.leftMargin: units.dp(12)
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(116)
                text: "导入书源文件"
                onClicked: {
                    panel.importOpen = true
                    panel.loadImportable()
                }
            }

            Text {
                anchors.left: parent.left
                anchors.leftMargin: units.dp(140)
                anchors.right: purifyBtn.left
                anchors.rightMargin: units.dp(8)
                anchors.verticalCenter: parent.verticalCenter
                text: sourceModel.count + " 个书源 · 点书源只搜它"
                color: panel.theme.subtext
                font.pixelSize: units.dp(10)
            }

            Button {
                id: purifyBtn
                anchors.right: parent.right
                anchors.rightMargin: units.dp(12)
                anchors.verticalCenter: parent.verticalCenter
                width: units.dp(78)
                text: panel.purifyEnabled ? "净化 开" : "净化 关"
                onClicked: panel.togglePurify()
            }
        }

        ListView {
            id: sourceList
            anchors.top: srcActions.bottom
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            clip: true
            model: sourceModel

            delegate: Item {
                width: sourceList.width
                height: units.dp(62)

                MouseArea {
                    anchors.fill: parent
                    onClicked: panel.useSource(model.id, model.name)
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    x: units.dp(12)
                    width: parent.width - units.dp(24)
                    height: 1
                    color: panel.theme.divider
                    opacity: 0.6
                }

                Text {
                    x: units.dp(14)
                    y: units.dp(12)
                    width: Math.max(0, parent.width - units.dp(150))
                    text: model.name
                    color: panel.theme.text
                    font.pixelSize: units.dp(13)
                    elide: Text.ElideRight
                }

                Text {
                    x: units.dp(14)
                    y: units.dp(33)
                    width: Math.max(0, parent.width - units.dp(150))
                    text: {
                        var host = model.url || ""
                        var mark = host.indexOf("://")
                        if (mark >= 0)
                            host = host.substring(mark + 3)
                        var g = model.group ? model.group + "  ·  " : ""
                        return g + host
                    }
                    color: panel.theme.subtext
                    font.pixelSize: units.dp(10)
                    elide: Text.ElideRight
                }

                Item {
                    id: srcSwitch
                    anchors.right: delBtn.left
                    anchors.rightMargin: units.dp(8)
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.dp(42)
                    height: units.dp(24)

                    Rectangle {
                        anchors.fill: parent
                        radius: height / 2
                        color: model.enabled ? panel.theme.accent : panel.theme.panelAlt
                        Behavior on color { ColorAnimation { duration: 120 } }

                        Rectangle {
                            width: parent.height - units.dp(4)
                            height: width
                            radius: width / 2
                            y: units.dp(2)
                            x: model.enabled ? parent.width - width - units.dp(2) : units.dp(2)
                            color: "#fdf8ec"
                            Behavior on x { NumberAnimation { duration: 120 } }
                        }
                    }

                    MouseArea {
                        anchors.fill: parent
                        onClicked: panel.toggleSource(index)
                    }
                }

                Item {
                    id: delBtn
                    anchors.right: parent.right
                    anchors.rightMargin: units.dp(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.dp(34)
                    height: units.dp(34)

                    Icon {
                        anchors.centerIn: parent
                        width: units.dp(16)
                        height: units.dp(16)
                        name: "delete"
                        color: panel.theme.subtext
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: panel.deleteSource(index)
                    }
                }
            }
        }

        Text {
            visible: sourceModel.count === 0 && !panel.busy
            anchors.centerIn: parent
            width: Math.max(0, parent.width - units.dp(64))
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            lineHeight: 1.7
            text: "还没有书源\n把 legado / 阅读 导出的书源 JSON\n放到「文档」或「下载」目录，再点「导入书源文件」"
            color: panel.theme.subtext
            font.pixelSize: units.dp(12)
        }
    }

    // ------------------------------------------------------------ 状态栏

    Rectangle {
        id: statusBar
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: units.dp(30)
        color: panel.theme.toolbar
        visible: panel.mode === "search" || panel.statusText.length > 0

        Rectangle {
            anchors.top: parent.top
            width: parent.width
            height: 1
            color: panel.theme.divider
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: units.dp(14)
            anchors.right: parent.right
            anchors.rightMargin: units.dp(14)
            anchors.verticalCenter: parent.verticalCenter
            text: panel.statusText
            color: panel.theme.subtext
            font.pixelSize: units.dp(10)
            elide: Text.ElideRight
        }
    }

    // ------------------------------------------------------------ 导入书源浮层

    Item {
        id: importLayer
        anchors.fill: parent
        visible: panel.importOpen
        z: 10

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.45)

            MouseArea {
                anchors.fill: parent
                onClicked: if (!panel.busy) panel.importOpen = false
            }
        }

        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - units.dp(28), units.dp(330))
            height: Math.min(parent.height - units.dp(120), units.dp(400))
            radius: units.dp(8)
            color: panel.theme.bg
            border.color: panel.theme.divider
            border.width: 1

            Item {
                id: importHead
                anchors.top: parent.top
                anchors.left: parent.left
                anchors.right: parent.right
                height: units.dp(44)

                Text {
                    anchors.left: parent.left
                    anchors.leftMargin: units.dp(14)
                    anchors.verticalCenter: parent.verticalCenter
                    text: "选择书源 JSON"
                    color: panel.theme.text
                    font.pixelSize: units.dp(14)
                    font.bold: true
                }

                Item {
                    anchors.right: parent.right
                    anchors.rightMargin: units.dp(4)
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.dp(34)
                    height: units.dp(34)

                    Icon {
                        anchors.centerIn: parent
                        width: units.dp(16)
                        height: units.dp(16)
                        name: "close"
                        color: panel.theme.subtext
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (!panel.busy) panel.importOpen = false
                    }
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: panel.theme.divider
                }
            }

            // 链接一键导入
            Item {
                id: urlRow
                anchors.top: importHead.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                height: units.dp(52)

                TextField {
                    id: urlInput
                    anchors.left: parent.left
                    anchors.leftMargin: units.dp(12)
                    anchors.right: urlBtn.left
                    anchors.rightMargin: units.dp(8)
                    anchors.verticalCenter: parent.verticalCenter
                    height: units.dp(36)
                    placeholderText: "粘贴书源链接，如 https://…/full.json"
                    font.pixelSize: units.dp(11)
                    inputMethodHints: Qt.ImhUrlCharactersOnly
                }

                Button {
                    id: urlBtn
                    anchors.right: parent.right
                    anchors.rightMargin: units.dp(12)
                    anchors.verticalCenter: parent.verticalCenter
                    width: units.dp(76)
                    height: units.dp(32)
                    text: "链接导入"
                    enabled: !panel.busy
                    onClicked: panel.importSourceUrl(urlInput.text)
                }

                Rectangle {
                    anchors.bottom: parent.bottom
                    width: parent.width
                    height: 1
                    color: panel.theme.divider
                    opacity: 0.6
                }
            }

            ListView {
                id: fileList
                anchors.top: urlRow.bottom
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: importHint.top
                clip: true
                model: fileModel

                delegate: Item {
                    width: fileList.width
                    height: units.dp(54)

                    Text {
                        x: units.dp(14)
                        y: units.dp(9)
                        width: Math.max(0, parent.width - units.dp(28))
                        text: model.name
                        color: panel.theme.text
                        font.pixelSize: units.dp(12)
                        elide: Text.ElideMiddle
                    }
                    Text {
                        x: units.dp(14)
                        y: units.dp(29)
                        text: panel.sizeText(model.size) + "  ·  " + model.path
                        width: Math.max(0, parent.width - units.dp(28))
                        color: panel.theme.subtext
                        font.pixelSize: units.dp(9)
                        elide: Text.ElideMiddle
                    }
                    Rectangle {
                        anchors.bottom: parent.bottom
                        width: parent.width
                        height: 1
                        color: panel.theme.divider
                        opacity: 0.5
                    }
                    MouseArea {
                        anchors.fill: parent
                        onClicked: if (!panel.busy) panel.importSource(model.path)
                    }
                }
            }

            Text {
                id: importHint
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                anchors.margins: units.dp(10)
                height: units.dp(32)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: panel.busy && panel.importOpen
                      ? "正在下载并导入，合集较大时需要几分钟，请保持页面打开…"
                      : (fileModel.count > 0
                         ? "支持 legado / 阅读 3.0 书源；也可在上方粘贴合集链接"
                         : "没找到本地书源 JSON\n可把文件放到 文档 或 下载 目录，或直接粘贴链接导入")
                color: panel.theme.subtext
                font.pixelSize: units.dp(10)
                wrapMode: Text.Wrap
                lineHeight: 1.2
            }

            ActivityIndicator {
                anchors.centerIn: parent
                running: panel.busy && panel.importOpen
                visible: running
            }
        }
    }

    // 全局忙碌遮罩
    Rectangle {
        anchors.fill: parent
        visible: panel.busy && !panel.importOpen
        color: Qt.rgba(0, 0, 0, 0.25)
        z: 20

        Column {
            anchors.centerIn: parent
            spacing: units.dp(10)

            ActivityIndicator {
                anchors.horizontalCenter: parent.horizontalCenter
                running: panel.busy && !panel.importOpen
            }

            Text {
                anchors.horizontalCenter: parent.horizontalCenter
                text: panel.statusText
                color: "#fdf8ec"
                font.pixelSize: units.dp(12)
            }
        }
    }
}
