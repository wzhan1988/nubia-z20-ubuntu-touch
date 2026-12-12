import QtQuick 2.12
import Lomiri.Components 1.3

// 小说阅读器：单栏分页阅读，书架/目录为滑出抽屉
MainView {
    id: root
    applicationName: "com.example.novel"
    backgroundColor: root.palette.bg
    width: units.gu(50)
    height: units.gu(90)
    anchorToKeyboard: false

    readonly property string baseUrl: "http://127.0.0.1:8812"

    readonly property var paperTheme: ({
        bg: "#f4eddd",
        panel: "#ebe2cf",
        panelAlt: "#ded2b9",
        text: "#31291d",
        subtext: "#8a7a60",
        accent: "#8a5a2b",
        divider: "#d7c9ae",
        toolbar: "#efe7d5"
    })
    readonly property var nightTheme: ({
        bg: "#15191b",
        panel: "#1d2225",
        panelAlt: "#2a3136",
        text: "#c8c2b4",
        subtext: "#8b8576",
        accent: "#c79a66",
        divider: "#2c3338",
        toolbar: "#1a1f22"
    })

    property string themeName: "paper"
    // 注意：不能叫 theme —— MainView 的 theme 是 FINAL 属性
    readonly property var palette: themeName === "night" ? nightTheme : paperTheme

    property int fontSize: 17
    property string lastBookId: ""

    property bool shelfOpen: false
    property bool tocOpen: false
    property bool toolbarHidden: true
    property bool searchOpen: false

    property var currentBook: null
    property int currentChapter: -1
    property int totalChapters: 0
    property real restorePercent: 0
    property real pendingPercent: 0
    property string pendingBookId: ""
    property int pendingChapter: -1
    property int chapterSeq: 0
    property bool chapterPending: false
    property int loadingChapterNo: -1

    property bool importBusy: false
    property string toastText: ""

    ListModel { id: booksModel }
    ListModel { id: tocModel }
    ListModel { id: importModel }

    // ------------------------------------------------------------ 网络

    function api(method, path, body, cb) {
        var xhr = new XMLHttpRequest()
        xhr.open(method, root.baseUrl + path)
        xhr.timeout = 45000
        xhr.onreadystatechange = function() {
            if (xhr.readyState === XMLHttpRequest.DONE) {
                var data = null
                try { data = JSON.parse(xhr.responseText) } catch (e) { data = null }
                if (cb) cb(xhr.status, data)
            }
        }
        if (body !== null && body !== undefined)
            xhr.setRequestHeader("Content-Type", "application/json")
        xhr.send(body !== null && body !== undefined ? JSON.stringify(body) : null)
    }

    function showToast(msg) {
        root.toastText = msg
        toastTimer.restart()
    }

    // ------------------------------------------------------------ 设置

    function loadSettings() {
        api("GET", "/api/settings", null, function(status, data) {
            if (status === 200 && data) {
                root.fontSize = Math.max(13, Math.min(28, data.fontSize || 17))
                root.themeName = data.theme === "night" ? "night" : "paper"
                root.lastBookId = data.lastBookId || ""
            }
            root.loadBooks(true)
        })
    }

    function saveSettings() {
        api("POST", "/api/settings", {
            fontSize: root.fontSize,
            theme: root.themeName,
            lastBookId: root.lastBookId
        }, null)
    }

    function changeFont(delta) {
        var p = reader.pagePercent()
        root.fontSize = Math.max(13, Math.min(28, root.fontSize + delta))
        root.saveSettings()
        reader.restorePercent(p)
    }

    function toggleTheme() {
        root.themeName = root.themeName === "night" ? "paper" : "night"
        root.saveSettings()
    }

    function closeDrawers() {
        root.shelfOpen = false
        root.tocOpen = false
    }

    function openSearch() {
        root.closeDrawers()
        root.toolbarHidden = true
        root.searchOpen = true
        searchPanel.open()
    }

    // ------------------------------------------------------------ 书架 / 阅读

    function loadBooks(openLast, openId) {
        api("GET", "/api/books", null, function(status, data) {
            if (status !== 200 || !data) return
            booksModel.clear()
            for (var i = 0; i < data.length; i++)
                booksModel.append(data[i])
            if (openId) {
                root.activateBookById(openId)
                return
            }
            if (openLast && root.lastBookId.length > 0) {
                for (var j = 0; j < data.length; j++) {
                    if (data[j].id === root.lastBookId) {
                        root.openBook(data[j])
                        return
                    }
                }
            }
        })
    }

    function activateBookById(bookId) {
        for (var i = 0; i < booksModel.count; i++) {
            var b = booksModel.get(i)
            if (b.id === bookId) {
                root.openBook(b)
                return
            }
        }
    }

    function openBook(book) {
        if (!book) return
        root.saveProgressNow()
        root.closeDrawers()
        root.toolbarHidden = true
        root.currentBook = book
        root.currentChapter = -1
        root.totalChapters = 0
        reader.loading = true
        reader.chapterTitle = ""
        reader.chapterText = ""
        root.lastBookId = book.id
        root.saveSettings()
        root.restorePercent = book.percent > 0.01 ? book.percent : 0
        tocModel.clear()
        tocPanel.currentIndex = -1
        api("GET", "/api/book/" + book.id + "/toc", null, function(status, data) {
            if (status !== 200 || !data) return
            tocModel.clear()
            for (var i = 0; i < data.length; i++)
                tocModel.append(data[i])
        })
        root.loadChapter(book.chapter >= 0 ? book.chapter : 0, "restore")
    }

    // mode: "restore" 恢复进度 | "start" 章节首页 | "end" 章节末页
    function loadChapter(n, mode) {
        if (!root.currentBook || n < 0) return
        if (root.totalChapters > 0 && n >= root.totalChapters) return
        var book = root.currentBook
        var seq = ++root.chapterSeq
        if (mode === "start" || mode === "end") {
            // 跳章时立刻记下目标章节，避免马上切书时把旧章节存回去
            root.pendingBookId = book.id
            root.pendingChapter = n
            root.pendingPercent = mode === "end" ? 0.99 : 0
            progressTimer.restart()
        }
        root.chapterPending = false
        chapterLoadingTimer.stop()
        if (book.type === "online") {
            // 预抓缓存命中会很快返回，0.6s 后才提示加载，避免闪一下
            root.chapterPending = true
            root.loadingChapterNo = n
            chapterLoadingTimer.restart()
        }
        api("GET", "/api/book/" + book.id + "/chapter/" + n, null, function(status, data) {
            if (seq !== root.chapterSeq || !root.currentBook || root.currentBook.id !== book.id)
                return
            root.chapterPending = false
            chapterLoadingTimer.stop()
            if (status !== 200 || !data) {
                reader.loading = false
                root.showToast("章节加载失败")
                return
            }
            root.currentChapter = data.index
            root.totalChapters = data.total
            reader.chapterTitle = data.title
            reader.chapterText = data.text
            reader.loading = false
            tocPanel.currentIndex = data.index
            tocPanel.scrollToCurrent()
            if (mode === "end") {
                reader.gotoChapterEnd()
            } else if (mode === "restore") {
                if (root.restorePercent > 0.01)
                    reader.restorePercent(root.restorePercent)
                else
                    reader.gotoChapterStart()
                root.restorePercent = 0
            } else {
                reader.gotoChapterStart()
            }
        })
    }

    function onReaderProgress(percent) {
        if (!root.currentBook || root.currentChapter < 0) return
        root.pendingBookId = root.currentBook.id
        root.pendingChapter = root.currentChapter
        root.pendingPercent = percent
        progressTimer.restart()
    }

    function updateBookProgress(bid, ch, pct) {
        if (root.currentBook && root.currentBook.id === bid) {
            root.currentBook.chapter = ch
            root.currentBook.percent = pct
        }
        for (var i = 0; i < booksModel.count; i++) {
            if (booksModel.get(i).id === bid) {
                booksModel.setProperty(i, "chapter", ch)
                booksModel.setProperty(i, "percent", pct)
                break
            }
        }
    }

    function saveProgressNow() {
        progressTimer.stop()
        if (root.pendingBookId.length === 0 || root.pendingChapter < 0)
            return
        var bid = root.pendingBookId
        var ch = root.pendingChapter
        var pct = root.pendingPercent
        root.pendingBookId = ""
        root.api("POST", "/api/book/" + bid + "/progress", { chapter: ch, percent: pct }, null)
        root.updateBookProgress(bid, ch, pct)
    }

    // ------------------------------------------------------------ 导入 / 删除

    function openImport() {
        root.closeDrawers()
        root.toolbarHidden = true
        importDialog.visible = true
        refreshImportable()
    }

    function refreshImportable() {
        importModel.clear()
        root.importBusy = true
        api("GET", "/api/importable", null, function(status, data) {
            root.importBusy = false
            if (status !== 200 || !data) {
                root.showToast("扫描失败")
                return
            }
            for (var i = 0; i < data.length; i++)
                importModel.append(data[i])
        })
    }

    function importFile(path) {
        root.importBusy = true
        api("POST", "/api/import", { path: path }, function(status, data) {
            root.importBusy = false
            if (status !== 200 || !data || !data.id) {
                root.showToast(data && data.error ? data.error : "导入失败")
                return
            }
            importDialog.visible = false
            root.showToast("已导入《" + data.title + "》")
            root.loadBooks(false)
            root.openBook(data)
        })
    }

    function askDelete(bookId) {
        for (var i = 0; i < booksModel.count; i++) {
            var b = booksModel.get(i)
            if (b.id === bookId) {
                confirmLayer.targetId = b.id
                confirmLayer.targetTitle = b.title
                confirmLayer.visible = true
                return
            }
        }
    }

    function performDelete(bookId) {
        api("DELETE", "/api/book/" + bookId, null, function(status, data) {
            if (status !== 200) {
                root.showToast("删除失败")
                return
            }
            if (root.currentBook && root.currentBook.id === bookId) {
                root.currentBook = null
                root.currentChapter = -1
                root.totalChapters = 0
                root.lastBookId = ""
                tocModel.clear()
                tocPanel.currentIndex = -1
                reader.chapterTitle = ""
                reader.chapterText = ""
            }
            root.showToast("已删除")
            root.loadBooks(false)
        })
    }

    Component.onCompleted: root.loadSettings()

    // ------------------------------------------------------------ 界面

    Item {
        anchors.fill: parent

        // 顶部浮动菜单：默认隐藏，点正文中间唤出/收起
        Rectangle {
            id: toolbar
            width: parent.width - units.dp(16)
            height: units.dp(44)
            x: units.dp(8)
            y: root.toolbarHidden ? -height - units.dp(10) : units.dp(8)
            radius: units.dp(6)
            color: root.palette.toolbar
            border.color: root.palette.divider
            border.width: 1
            opacity: root.toolbarHidden ? 0 : 1
            visible: opacity > 0.01
            z: 30

            Behavior on y {
                NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                NumberAnimation { duration: 150 }
            }

            Row {
                anchors.left: parent.left
                anchors.leftMargin: units.dp(4)
                anchors.verticalCenter: parent.verticalCenter
                spacing: units.dp(1)

                ToolButton {
                    theme: root.palette
                    iconName: "home"
                    onClicked: {
                        root.toolbarHidden = true
                        root.tocOpen = false
                        root.shelfOpen = !root.shelfOpen
                    }
                }
            }

            Text {
                id: titleText
                anchors.left: parent.left
                anchors.leftMargin: units.dp(46)
                anchors.right: buttonsRow.left
                anchors.rightMargin: units.dp(4)
                anchors.verticalCenter: parent.verticalCenter
                text: root.currentBook ? root.currentBook.title : "小说阅读器"
                color: root.palette.text
                font.pixelSize: units.dp(15)
                font.bold: true
                elide: Text.ElideRight

                MouseArea {
                    anchors.fill: parent
                    anchors.margins: units.dp(-4)
                    onClicked: {
                        root.toolbarHidden = true
                        if (root.currentBook) {
                            root.shelfOpen = false
                            root.tocOpen = !root.tocOpen
                        } else {
                            root.shelfOpen = true
                        }
                    }
                }
            }

            Row {
                id: buttonsRow
                anchors.right: parent.right
                anchors.rightMargin: units.dp(4)
                anchors.verticalCenter: parent.verticalCenter
                spacing: units.dp(1)

                ToolButton {
                    theme: root.palette
                    label: "目录"
                    active: root.tocOpen
                    onClicked: {
                        root.toolbarHidden = true
                        root.shelfOpen = false
                        root.tocOpen = !root.tocOpen
                    }
                }
                ToolButton {
                    theme: root.palette
                    label: "A-"
                    onClicked: root.changeFont(-1)
                }
                ToolButton {
                    theme: root.palette
                    label: "A+"
                    onClicked: root.changeFont(1)
                }
                ToolButton {
                    theme: root.palette
                    iconName: "night-mode"
                    active: root.themeName === "night"
                    onClicked: root.toggleTheme()
                }
                ToolButton {
                    theme: root.palette
                    iconName: "search"
                    onClicked: root.openSearch()
                }
                ToolButton {
                    theme: root.palette
                    iconName: "add"
                    onClicked: root.openImport()
                }
            }
        }

        // 正文 + 抽屉（铺满全屏）
        Item {
            id: body
            anchors.fill: parent

            ReaderPane {
                id: reader
                anchors.fill: parent
                theme: root.palette
                fontSize: root.fontSize
                chapterIndex: root.currentChapter
                chapterTotal: root.totalChapters
                onProgressChanged: root.onReaderProgress(percent)
                onPrevChapterRequested: root.loadChapter(root.currentChapter - 1, "end")
                onNextChapterRequested: root.loadChapter(root.currentChapter + 1, "start")
                onCenterTapped: root.toolbarHidden = !root.toolbarHidden
            }

            Rectangle {
                id: shade
                anchors.fill: parent
                color: "#000000"
                opacity: (root.shelfOpen || root.tocOpen) ? 0.4 : 0
                visible: opacity > 0.01
                Behavior on opacity { NumberAnimation { duration: 180 } }

                MouseArea {
                    anchors.fill: parent
                    onClicked: root.closeDrawers()
                }
            }

            BookShelf {
                id: shelf
                width: Math.min(body.width - units.dp(48), units.dp(310))
                height: parent.height
                x: root.shelfOpen ? 0 : -width
                Behavior on x { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                theme: root.palette
                model: booksModel
                currentId: root.currentBook ? root.currentBook.id : ""
                onBookActivated: root.activateBookById(bookId)
                onBookLongPressed: root.askDelete(bookId)
            }

            TocPanel {
                id: tocPanel
                width: Math.min(body.width - units.dp(56), units.dp(330))
                height: parent.height
                x: body.width - width + (root.tocOpen ? 0 : width)
                Behavior on x { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
                theme: root.palette
                model: tocModel
                bookTitle: root.currentBook ? root.currentBook.title : ""
                chapterCount: root.currentBook ? root.currentBook.chapters : 0
                onChapterSelected: {
                    root.tocOpen = false
                    root.loadChapter(chapterIndex, "start")
                }
            }
        }
    }

    ImportDialog {
        id: importDialog
        anchors.fill: parent
        theme: root.palette
        model: importModel
        busy: root.importBusy
        onFileChosen: root.importFile(path)
        onRefreshRequested: root.refreshImportable()
        onClosed: importDialog.visible = false
    }

    SearchPanel {
        id: searchPanel
        anchors.fill: parent
        visible: root.searchOpen
        theme: root.palette
        baseUrl: root.baseUrl
        onClosed: root.searchOpen = false
        onBookAdded: {
            root.searchOpen = false
            root.loadBooks(false, bookId)
        }
    }

    // 删除确认
    Item {
        id: confirmLayer
        anchors.fill: parent
        visible: false
        z: 60

        property string targetId: ""
        property string targetTitle: ""

        Rectangle {
            anchors.fill: parent
            color: Qt.rgba(0, 0, 0, 0.45)

            MouseArea {
                anchors.fill: parent
                onClicked: confirmLayer.visible = false
            }
        }

        Rectangle {
            width: Math.min(parent.width - units.dp(48), units.dp(300))
            height: units.dp(152)
            anchors.centerIn: parent
            radius: units.dp(8)
            color: root.palette.bg
            border.color: root.palette.divider
            border.width: 1

            Column {
                anchors.centerIn: parent
                width: parent.width - units.dp(28)
                spacing: units.dp(16)

                Text {
                    width: parent.width
                    text: "删除《" + confirmLayer.targetTitle + "》？"
                    color: root.palette.text
                    font.pixelSize: units.dp(14)
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.Wrap
                    maximumLineCount: 2
                    elide: Text.ElideRight
                }

                Row {
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: units.dp(12)

                    Button {
                        text: "取消"
                        width: units.dp(96)
                        onClicked: confirmLayer.visible = false
                    }
                    Button {
                        text: "删除"
                        width: units.dp(96)
                        onClicked: {
                            confirmLayer.visible = false
                            root.performDelete(confirmLayer.targetId)
                        }
                    }
                }
            }
        }
    }

    // 轻提示
    Rectangle {
        id: toast
        z: 70
        visible: root.toastText.length > 0
        anchors.horizontalCenter: parent.horizontalCenter
        y: parent.height - units.dp(90)
        height: units.dp(34)
        width: toastLabel.width + units.dp(28)
        radius: units.dp(4)
        color: "#d92c2820"

        Text {
            id: toastLabel
            anchors.centerIn: parent
            text: root.toastText
            color: "#fdf8ec"
            font.pixelSize: units.dp(12)
        }
    }

    Timer {
        id: toastTimer
        interval: 2200
        onTriggered: root.toastText = ""
    }

    Timer {
        id: progressTimer
        interval: 1200
        onTriggered: root.saveProgressNow()
    }

    // 网络章节超过 0.6s 还没返回才提示，缓存命中/预抓命中时不打扰
    Timer {
        id: chapterLoadingTimer
        interval: 600
        repeat: true
        onTriggered: {
            if (root.chapterPending)
                root.showToast("正在加载第 " + (root.loadingChapterNo + 1) + " 章…")
        }
    }
}
