import QtQuick 2.12
import Lomiri.Components 1.3

// 单栏分页阅读：左右滑动/点击两侧翻页，可跨章
Item {
    id: pane
    property var theme
    property string chapterTitle: ""
    property string chapterText: ""
    property string bodyText: ""
    property int chapterIndex: -1
    property int chapterTotal: 0
    property int fontSize: 17
    property bool loading: false

    property int linesPerPage: 1
    property int totalLines: 0
    property real linePx: 0
    property int pageIndex: 0
    property int pageCount: 1
    property real slide: 0
    property bool animating: false
    property int pendingPage: 0
    property int pendingGoto: 0        // 1=章节首页 2=章节末页
    property real pendingRestore: -1
    property bool dragging: false
    property int dragDir: 0            // 0=无 1=下一页 -1=上一页
    property bool commitOnStop: true
    property real contentOpacity: 1
    property bool fadeReset: false

    readonly property real marginH: units.dp(22)
    readonly property real textWidth: Math.max(0, width - marginH * 2)

    signal progressChanged(real percent)
    signal prevChapterRequested()
    signal nextChapterRequested()
    signal centerTapped()

    Rectangle {
        anchors.fill: parent
        color: pane.theme.bg
    }

    // 隐藏测量文本：只用来算总行数与行高
    Text {
        id: measure
        visible: false
        width: pane.textWidth
        text: pane.bodyText
        textFormat: Text.PlainText
        wrapMode: Text.Wrap
        font.pixelSize: units.dp(pane.fontSize)
        font.family: "WenQuanYi Micro Hei"
        lineHeight: 1.75
        lineHeightMode: Text.ProportionalHeight

        onContentHeightChanged: repaginateTimer.restart()
    }

    Timer {
        id: repaginateTimer
        interval: 30
        onTriggered: pane.repaginate()
    }

    Timer {
        id: fadeTimer
        interval: 40
        onTriggered: pane.contentOpacity = 1
    }

    // 章节切换时正文淡入
    Behavior on contentOpacity {
        enabled: !pane.fadeReset
        NumberAnimation { duration: 200; easing.type: Easing.OutCubic }
    }

    // 顶部章节名
    Rectangle {
        id: head
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        height: units.dp(30)
        color: pane.theme.bg

        Rectangle {
            anchors.bottom: parent.bottom
            width: parent.width
            height: 1
            color: pane.theme.divider
            opacity: 0.6
        }

        Text {
            anchors.left: parent.left
            anchors.leftMargin: pane.marginH
            anchors.right: parent.right
            anchors.rightMargin: pane.marginH
            anchors.verticalCenter: parent.verticalCenter
            text: pane.chapterTitle
            color: pane.theme.subtext
            font.pixelSize: units.dp(12)
            elide: Text.ElideRight
        }
    }

    // 页面区域
    Item {
        id: pages
        anchors.top: head.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.bottom: status.top
        clip: true

        onHeightChanged: repaginateTimer.restart()

        // 分页视口：高度取「整行 × 每页行数」，避免页底露出半行
        Item {
            id: pageViewport
            width: pages.width
            height: Math.min(pages.height,
                             Math.max(0, pane.linesPerPage * pane.linePx))
            clip: true
            opacity: pane.contentOpacity

            Text {
                id: curPage
                x: pane.marginH + pane.slide * pane.width
                width: pane.textWidth
                y: -pane.pageIndex * pane.linesPerPage * pane.linePx
                text: pane.bodyText
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: pane.theme.text
                font.pixelSize: units.dp(pane.fontSize)
                font.family: "WenQuanYi Micro Hei"
                lineHeight: 1.75
                lineHeightMode: Text.ProportionalHeight
            }

            Text {
                id: ghostPage
                visible: pane.animating || (pane.dragging && pane.dragDir !== 0)
                x: pane.marginH + (pane.slide < 0 ? 1 + pane.slide : pane.slide - 1) * pane.width
                width: pane.textWidth
                y: -pane.pendingPage * pane.linesPerPage * pane.linePx
                text: pane.bodyText
                textFormat: Text.PlainText
                wrapMode: Text.Wrap
                color: pane.theme.text
                font.pixelSize: units.dp(pane.fontSize)
                font.family: "WenQuanYi Micro Hei"
                lineHeight: 1.75
                lineHeightMode: Text.ProportionalHeight
            }

            // 两页交界的投影，翻页/拖动时跟随接缝移动
            Rectangle {
                visible: pane.animating || (pane.dragging && pane.dragDir !== 0)
                width: units.dp(28)
                height: pageViewport.height
                x: (pane.slide < 0 ? 1 + pane.slide : pane.slide) * pageViewport.width - width / 2
                gradient: Gradient {
                    orientation: Gradient.Horizontal
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: 0.5; color: Qt.rgba(0, 0, 0, 0.14) }
                    GradientStop { position: 1.0; color: "transparent" }
                }
            }
        }

        Text {
            visible: pane.bodyText.length === 0
            anchors.centerIn: parent
            width: Math.max(0, pane.width - units.dp(56))
            text: pane.loading
                  ? "正在加载…"
                  : "点击屏幕中间显示菜单\n选择一本小说，或点 ＋ 导入 TXT"
            color: pane.theme.subtext
            font.pixelSize: units.dp(13)
            horizontalAlignment: Text.AlignHCenter
            wrapMode: Text.Wrap
            lineHeight: 1.7
        }

        MouseArea {
            id: gesture
            anchors.fill: parent
            property real startX: 0

            onPressed: {
                startX = mouse.x
                pane.beginDrag()
            }
            onPositionChanged: {
                if (gesture.pressed)
                    pane.dragTo(mouse.x - startX)
            }
            onReleased: {
                var dx = mouse.x - startX
                if (pane.dragging) {
                    var dir = pane.dragDir
                    pane.finishDrag()
                    if (dir === 0) {
                        if (dx <= -units.dp(30))
                            pane.nextPage()
                        else if (dx >= units.dp(30))
                            pane.prevPage()
                        else if (mouse.x < width * 0.3)
                            pane.prevPage()
                        else if (mouse.x > width * 0.7)
                            pane.nextPage()
                        else
                            pane.centerTapped()
                    }
                    return
                }
                if (dx <= -units.dp(30))
                    pane.nextPage()
                else if (dx >= units.dp(30))
                    pane.prevPage()
                else if (mouse.x < width * 0.3)
                    pane.prevPage()
                else if (mouse.x > width * 0.7)
                    pane.nextPage()
                else
                    pane.centerTapped()
            }
        }
    }

    // 底部状态：章节位置 + 页码 + 全书进度
    Rectangle {
        id: status
        anchors.bottom: parent.bottom
        anchors.left: parent.left
        anchors.right: parent.right
        height: units.dp(34)
        color: pane.theme.bg

        Text {
            anchors.left: parent.left
            anchors.leftMargin: pane.marginH
            anchors.verticalCenter: parent.verticalCenter
            text: pane.chapterIndex >= 0
                  ? ("第 " + (pane.chapterIndex + 1) + "/" + pane.chapterTotal + " 章")
                  : ""
            color: pane.theme.subtext
            font.pixelSize: units.dp(10)
        }

        Text {
            id: pageText
            anchors.centerIn: parent
            text: pane.bodyText.length > 0
                  ? ((pane.pageIndex + 1) + " / " + pane.pageCount)
                  : ""
            color: pane.theme.subtext
            font.pixelSize: units.dp(11)
        }

        Text {
            anchors.right: parent.right
            anchors.rightMargin: pane.marginH
            anchors.verticalCenter: parent.verticalCenter
            text: pane.chapterIndex >= 0
                  ? (Math.round(pane.overallPercent() * 100) + "%")
                  : ""
            color: pane.theme.subtext
            font.pixelSize: units.dp(10)
        }
    }

    NumberAnimation {
        id: slideAnim
        target: pane
        property: "slide"
        duration: 230
        easing.type: Easing.OutCubic

        onStopped: {
            if (!pane.animating)
                return
            if (pane.commitOnStop && pane.pendingPage !== pane.pageIndex)
                pane.pageIndex = pane.pendingPage
            pane.slide = 0
            pane.animating = false
            pane.notifyProgress()
        }
    }

    // ------------------------------------------------------------ 分页 / 翻页

    function overallPercent() {
        if (chapterTotal <= 0)
            return 0
        var inChapter = pageCount > 1 ? pageIndex / pageCount : 0
        return Math.max(0, Math.min(1, (chapterIndex + inChapter) / chapterTotal))
    }

    function pagePercent() {
        return pageCount > 1 ? pageIndex / pageCount : 0
    }

    function notifyProgress() {
        progressChanged(pagePercent())
    }

    // 段落处理：去空行、去掉原有缩进，再统一加两个全角空格首行缩进
    // 注意：Z20 的 Qt 里 \s 正则会误伤汉字，这里逐字符判断
    function isSpaceChar(c) {
        return c === " " || c === "\t" || c === "\r" || c === "\n"
            || c === "\u3000" || c === "\u00a0"
    }

    function trimSpace(s) {
        var a = 0
        var b = s.length
        while (a < b && isSpaceChar(s.charAt(a)))
            a++
        while (b > a && isSpaceChar(s.charAt(b - 1)))
            b--
        return s.substring(a, b)
    }

    function formatParagraphs(t) {
        if (!t)
            return ""
        var src = t.split("\r\n").join("\n").split("\r").join("\n")
        var lines = src.split("\n")
        var out = []
        for (var i = 0; i < lines.length; i++) {
            var s = trimSpace(lines[i])
            if (s.length === 0)
                continue
            out.push("\u3000\u3000" + s)
        }
        return out.join("\n")
    }

    function repaginate() {
        if (bodyText.length === 0) {
            totalLines = 0
            pageCount = 1
            pageIndex = 0
            return
        }
        if (measure.lineCount <= 0 || pages.height <= 0)
            return

        totalLines = Math.max(1, measure.lineCount)
        var lh = measure.contentHeight / totalLines
        if (lh <= 0)
            return
        linePx = lh

        linesPerPage = Math.max(1, Math.floor(pages.height / lh))
        var newCount = Math.max(1, Math.ceil(totalLines / linesPerPage))
        pageCount = newCount

        if (pendingRestore >= 0) {
            pageIndex = Math.min(newCount - 1, Math.round(pendingRestore * newCount))
            pendingRestore = -1
        } else if (pendingGoto === 1) {
            pageIndex = 0
            pendingGoto = 0
        } else if (pendingGoto === 2) {
            pageIndex = newCount - 1
            pendingGoto = 0
        } else if (pageIndex > newCount - 1) {
            pageIndex = newCount - 1
        }
        notifyProgress()
    }

    function nextPage() {
        if (animating)
            return
        if (pageIndex < pageCount - 1) {
            startSlide(pageIndex + 1)
            return
        }
        if (chapterIndex >= 0 && chapterIndex < chapterTotal - 1)
            nextChapterRequested()
    }

    function prevPage() {
        if (animating)
            return
        if (pageIndex > 0) {
            startSlide(pageIndex - 1)
            return
        }
        if (chapterIndex > 0)
            prevChapterRequested()
    }

    function startSlide(target) {
        pendingPage = target
        animating = true
        commitOnStop = true
        slideAnim.stop()
        slideAnim.from = slide
        slideAnim.to = target > pageIndex ? -1 : 1
        slideAnim.start()
    }

    // ------------------------------------------------------------ 手势拖动翻页

    function beginDrag() {
        if (animating)
            return
        dragging = true
        dragDir = 0
        slide = 0
    }

    function dragTo(dx) {
        if (!dragging)
            return
        if (dragDir === 0) {
            if (Math.abs(dx) < units.dp(8))
                return
            if (dx < 0 && pageIndex < pageCount - 1) {
                dragDir = 1
                pendingPage = pageIndex + 1
            } else if (dx > 0 && pageIndex > 0) {
                dragDir = -1
                pendingPage = pageIndex - 1
            } else {
                return
            }
        }
        var ratio = dx / Math.max(1, width)
        if (dragDir === 1)
            slide = Math.max(-1, Math.min(0, ratio))
        else
            slide = Math.max(0, Math.min(1, ratio))
    }

    function finishDrag() {
        if (!dragging)
            return
        dragging = false
        var commit = dragDir !== 0 && Math.abs(slide) >= 0.1
        if (commit || dragDir !== 0) {
            animating = true
            commitOnStop = commit
            slideAnim.stop()
            slideAnim.from = slide
            slideAnim.to = commit ? (dragDir === 1 ? -1 : 1) : 0
            slideAnim.start()
        } else {
            slide = 0
        }
        dragDir = 0
    }

    function gotoChapterStart() {
        pendingGoto = 1
        pendingRestore = -1
        repaginateTimer.restart()
    }

    function gotoChapterEnd() {
        pendingGoto = 2
        pendingRestore = -1
        repaginateTimer.restart()
    }

    function restorePercent(p) {
        pendingRestore = Math.max(0, Math.min(1, p))
        pendingGoto = 0
        repaginateTimer.restart()
    }

    onChapterTextChanged: {
        bodyText = formatParagraphs(chapterText)
        pendingGoto = 1
        dragging = false
        dragDir = 0
        if (animating) {
            animating = false
            slide = 0
        }
        fadeReset = true
        contentOpacity = 0
        fadeReset = false
        fadeTimer.restart()
        repaginateTimer.restart()
    }

    onFontSizeChanged: repaginateTimer.restart()
}
