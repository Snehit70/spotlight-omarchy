import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Logic.js" as Logic

// One search for the desktop. Tab moves between modes; a keybinding can open
// a mode directly with a payload such as {"mode":"books"}.
Item {
  id: root

  property var shell: null
  property var manifest: null
  property bool opened: false
  property bool cut: false   // closed to run something: go at once, no fade

  property int modeIndex: 0
  readonly property var mode: Logic.MODES[modeIndex]
  readonly property bool pane: mode.pane === true
  property string query: ""

  property var rows: []
  property int selected: 0
  property bool moved: false        // the user picked a row, so late results must not shift it
  property bool enterPending: false // Enter came before the results did
  property bool stale: false        // rows answer an earlier query, held only until the next ones come
  property int rowsMode: -1
  readonly property var current: rows[selected] || null

  // Data, loaded on each open and refreshed per query.
  property var clips: []
  property var recent: []
  property var books: []
  property var usage: ({})
  property var webHits: []
  property string webHitsFor: "\n"   // the query webHits answers; never a real query at first
  property var fileHits: []
  property string fileHitsFor: ""
  property string calcText: ""
  property string calcFor: ""
  property bool startReady: false
  property bool clipsReady: false
  property var preview: null
  property string previewFor: ""

  readonly property string helper: decodeURIComponent(String(Qt.resolvedUrl("spotlight.py")).replace(/^file:\/\//, ""))
  readonly property color fg: Commons.Color.menu.text
  readonly property string glyphFace: Style.font.menuFamily
  // The theme font is monospace; names read better in its proportional sibling.
  readonly property string face: Qt.fontFamilies().indexOf("Geist") >= 0 ? "Geist" : glyphFace
  readonly property int rowHeight: Style.space(pane ? 50 : 42)
  readonly property int headingHeight: Style.space(28)
  readonly property int pad: Style.space(18)
  readonly property int maxRows: 9
  // The window has no height until it is up, and the first rows are laid out before that.
  readonly property int maxListHeight: panel.height > 1 ? Math.min(Style.space(470), Math.round(panel.height * 0.62)) : Style.space(470)
  property int listHeight: 0
  readonly property int corner: Math.min(Style.cornerRadius, Style.space(8))   // inside the panel

  // Each kind of result has its own colour, taken from the theme.
  property var palette: ({})
  readonly property var hues: ({ app: "blue", action: "cyan", file: "light_foreground", folder: "cyan", book: "orange", clip: "yellow", url: "magenta", copy: "green" })
  function hue(kind) { return palette[hues[kind]] || fg }
  FileView {
    id: colorFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/current/theme/colors.toml"
    printErrors: false
    onLoaded: root.palette = Logic.parseColors(text())
  }

  function tint(a) { return Qt.rgba(fg.r, fg.g, fg.b, a) }

  // ---- motion ------------------------------------------------------------
  // Size changes glide once the panel is on screen; before that it takes its size at once.
  readonly property bool live: opened && panel.contentRevealed
  component Ease: NumberAnimation { duration: Style.duration(200); easing.type: Easing.OutCubic }

  // ---- open and close ----------------------------------------------------
  // The keybinding reaches the shell through this, so a keypress starts no program.
  GlobalShortcut {
    appid: "snehit"
    name: "spotlight"
    description: "Spotlight"
    onPressed: if (root.shell) root.shell.toggle(root.manifest ? root.manifest.id : "snehit.spotlight", "{}")
  }
  // The first open after login shows its rows at once, like every later one.
  Timer {
    running: true
    interval: 2500
    onTriggered: if (!root.opened && !root.startReady) root.loadStart()
  }
  function loadStart() {
    run("start", ["start"], function(d) {
      startReady = true
      if (d) { recent = d.recent; books = d.books; usage = d.usage }
      if (opened) rebuild()
    })
  }
  function open(payloadJson) {
    var payload = {}
    try { payload = JSON.parse(payloadJson || "{}") || {} } catch (e) {}
    modeIndex = Logic.modeIndex(payload.mode)
    input.text = String(payload.query || "")
    cut = false
    opened = true
    webHitsFor = "\n"
    fileHitsFor = ""
    calcFor = ""
    startReady = false
    clipsReady = false
    clips = []   // rows paste by position, so never offer positions from an older history
    listHeight = 0
    colorFile.reload()
    clipFile.reload()
    loadStart()
    refresh()
    Qt.callLater(function() { input.forceActiveFocus() })
  }
  function close() {
    opened = false
    enterPending = false
    debounce.stop()
    previewDelay.stop()
    for (var lane in jobs) stop(lane)
  }
  function dismiss(now) {
    cut = now === true
    close()
    if (shell) shell.hide(manifest ? manifest.id : "snehit.spotlight")
  }

  // ---- helper processes --------------------------------------------------
  // One job per lane: a new one stops the one it replaces, whose answer is dropped.
  property var jobs: ({})
  Component {
    id: jobComponent
    Process {
      id: job
      property var done: null
      property string output: ""
      property int code: 0
      property int left: 2   // output and exit arrive in either order
      function part() {
        if (--left !== 0) return
        var callback = done
        Qt.callLater(function() { job.destroy() })
        if (callback) callback(code === 0 ? output : "")
      }
      running: true
      stdout: StdioCollector { onStreamFinished: { job.output = text; job.part() } }
      onExited: function(exitCode) { job.code = exitCode; job.part() }
      // A program that is missing reports neither, only that it is not running.
      onRunningChanged: if (!running) Qt.callLater(function() { if (job && job.left === 2) { job.code = 1; job.left = 1; job.part() } })
    }
  }
  function stop(lane) {
    var job = jobs[lane]
    if (!job) return
    delete jobs[lane]
    job.done = null
    job.running = false
  }
  function exec(lane, command, done) {
    stop(lane)
    jobs[lane] = jobComponent.createObject(root, { command: command, done: function(text) { delete jobs[lane]; done(text) } })
  }
  // done gets null when the helper failed.
  function run(lane, args, done) {
    exec(lane, ["python3", helper].concat(args), function(text) {
      var data = null
      try { data = JSON.parse(text) } catch (e) { console.warn("spotlight: no answer from", args[0]) }
      done(data)
    })
  }

  FileView {
    id: clipFile
    path: Quickshell.env("HOME") + "/.local/state/omarchy/clipboard-history.json"
    printErrors: false
    watchChanges: root.opened
    onFileChanged: reload()
    onLoaded: {
      try { root.clips = JSON.parse(text()) } catch (e) { root.clips = [] }
      if (!Array.isArray(root.clips)) root.clips = []
      root.clipsReady = true
      if (root.opened) root.rebuild()
    }
    onLoadFailed: { root.clipsReady = true; if (root.opened) root.rebuild() }
  }

  // ---- query to rows -----------------------------------------------------
  function refresh() {
    moved = false
    enterPending = false
    debounce.restart()
    rebuild()
  }

  function setMode(i) {
    modeIndex = (i + Logic.MODES.length) % Logic.MODES.length
    refresh()
  }

  readonly property bool wantsFiles: query !== "" && (mode.id === "files" || (mode.id === "all" && query.length > 1))
  readonly property bool wantsWeb: mode.id === "web" || (mode.id === "all" && query.length > 2)
  readonly property bool wantsCalc: query !== "" && (mode.id === "calc" || (mode.id === "all" && Logic.looksLikeMath(query)))
  readonly property bool waiting: (wantsFiles && fileHitsFor !== query) || (wantsCalc && calcFor !== query) || (wantsWeb && webHitsFor !== query)
    || (!startReady && (mode.id === "books" || mode.id === "all" || (mode.id === "files" && !query))) || (!clipsReady && mode.id === "clipboard")

  Timer {
    id: debounce
    interval: 60
    onTriggered: {
      var q = root.query
      if (root.wantsFiles && root.fileHitsFor !== q)
        root.run("files", ["files", q], function(d) {
          if (q !== root.query) return
          root.fileHits = d || []; root.fileHitsFor = q; root.rebuild()
        })
      if (root.wantsWeb && root.webHitsFor !== q)
        root.run("web", ["web", q], function(d) {
          if (q !== root.query) return
          root.webHits = d || []; root.webHitsFor = q; root.rebuild()
        })
      if (root.wantsCalc && root.calcFor !== q)
        root.exec("calc", ["qalc", "-t", "-m", "1500", "--", Logic.calcInput(q)], function(text) {
          if (q !== root.query) return
          root.calcText = Logic.calcResult(q, text); root.calcFor = q; root.rebuild()
        })
    }
  }

  // `group` heads a run of rows in All; `tag` is a note at the right edge.
  function fileRow(f, group) {
    return { key: "f" + f.path, group: group || "Files", kind: f.folder ? "folder" : "file", glyph: f.folder ? "󰉋" : "󰈔", thumb: f.image,
      title: f.name, sub: f.dir, type: "file", path: f.path }
  }
  function clipRow(c) {
    return { key: "c" + (c.image || c.text), group: "Clipboard", kind: "clip", glyph: "󰅍", thumb: c.image, title: c.title, sub: c.when, type: "clip", clip: c }
  }
  function bookRow(b) {
    return { key: "b" + b.path, group: "Books", kind: "book", glyph: "󰂺", thumb: b.cover, title: b.title, sub: b.shelf || "Library", tag: b.format, type: "book", path: b.path }
  }
  function webRow(w) {
    return { key: "w" + w.url, group: "Browser", kind: "url", glyph: "󰖟", title: w.title, sub: w.url.replace(/^https?:\/\/(www\.)?/, "").replace(/\/$/, ""),
      tag: w.label === "Bookmark" ? w.label : "", type: "url", url: w.url }
  }
  function calcRows() {
    return wantsCalc && calcFor === query && calcText
      ? [{ key: "calc", group: "Calculator", kind: "copy", glyph: "󰃬", title: calcText, sub: query, type: "copy", text: calcText }] : []
  }

  // Until its own answer comes, a longer query is answered from the shorter one's.
  function filesFor(q) { return Logic.narrow(fileHits, fileHitsFor, q, function(f) { return f.path }) }
  function webFor(q) { return Logic.narrow(webHits, webHitsFor, q, function(w) { return w.title + " " + w.url }) }

  function allRows(q) {
    if (!q) return recent.slice(0, maxRows).map(function(f) { return fileRow(f, "Recent") })
    var out = calcRows()
    var apps = DesktopEntries.applications.values.filter(function(e) { return !e.noDisplay })
    Logic.rankApps(apps, q, usage, 5).forEach(function(e) {
      out.push({ key: "a" + e.id, group: "Apps", kind: "app", icon: e.icon, title: e.name, sub: e.genericName || "", type: "app", entry: e })
    })
    var url = Logic.asUrl(q)
    if (url) out.push({ key: "url", group: "Website", kind: "url", glyph: "󰖟", title: "Open " + url, sub: "", type: "url", url: url })
    Logic.matchActions(q).forEach(function(a) {
      out.push({ key: a.id, group: "Actions", kind: "action", glyph: a.glyph, title: a.title, sub: "", type: "action", cmd: a.cmd })
    })
    if (q.length > 1) {
      out = out.concat(Logic.findBooks(books, q, 3).map(bookRow))
      out = out.concat(webFor(q).slice(0, 3).map(webRow))
      var hits = filesFor(q)
      if (hits.length) {
        var shown = {}
        out.forEach(function(r) { if (r.path) shown[r.path] = true })
        out = out.concat(Logic.trimFiles(hits, shown, 6).map(function(f) { return fileRow(f) }))
      }
      if (q.length > 2) out = out.concat(Logic.findClips(clips, q, 3).map(clipRow))
    }
    return out
  }

  function rebuild() {
    var q = query, out = []
    switch (mode.id) {
      case "all": out = allRows(q); break
      case "files": out = (q ? filesFor(q) : recent).map(function(f) { return fileRow(f) }); break
      case "clipboard": out = Logic.findClips(clips, q, 100).map(clipRow); break
      case "books": out = (q ? Logic.findBooks(books, q, 100) : books).map(bookRow); break
      case "calc": out = calcRows(); break
      case "web": out = webFor(q).map(webRow); break
    }
    // Nothing yet for this query: hold the last rows instead of flashing an empty panel.
    stale = live && waiting && !out.length && rows.length > 0 && rowsMode === modeIndex
    if (stale) return
    rowsMode = modeIndex
    var key = moved && current ? current.key : ""
    hover.reset()
    if (!Logic.sameRows(rows, out)) rows = out   // the same rows again would only make their pictures blink
    var tall = pane ? maxListHeight : 0
    if (!pane) for (var i = 0; i < out.length && tall < maxListHeight; i++) tall += rowHeight + (startsGroup(i) ? headingHeight : 0)
    // While results are still coming in, only grow, so the panel does not jump at every key.
    listHeight = Math.min(maxListHeight, waiting ? Math.max(tall, listHeight) : tall)
    var at = key ? out.findIndex(function(r) { return r.key === key }) : 0
    if (at < 0) { at = 0; moved = false }
    selected = at
    list.positionViewAtIndex(at, ListView.Contain)
    if (enterPending && !waiting) { enterPending = false; activate(selected) }
  }

  function startsGroup(i) {
    return mode.id === "all" && !!rows[i] && (i === 0 || rows[i].group !== rows[i - 1].group)
  }

  function select(i) {
    if (stale) return
    enterPending = false
    if (!rows.length) return
    hover.reset()
    moved = true
    selected = (i + rows.length) % rows.length
    list.positionViewAtIndex(selected, ListView.Contain)
  }

  // ---- preview -----------------------------------------------------------
  readonly property string previewPath: opened && pane && current && current.path ? current.path : ""
  onPreviewPathChanged: if (opened) { preview = null; previewDelay.restart() }   // keeps its picture while fading out
  Timer {
    id: previewDelay
    interval: 80
    onTriggered: {
      var p = root.previewPath
      if (p) root.run("preview", ["preview", p], function(d) { if (p === root.previewPath) root.preview = d })
    }
  }
  readonly property string paneImage: !current ? "" : current.type === "clip" ? current.clip.image : preview ? preview.image : (current.thumb || "")
  readonly property string paneText: !current ? "" : current.type === "clip" ? current.clip.text : preview ? preview.text : ""
  readonly property var details: {
    if (!current || !pane) return []
    if (current.type === "clip") return current.clip.image ? [["Type", "Image"], ["Copied", current.clip.when]] : [["Type", "Text"]]
    if (!current.path) return []
    var ext = /[^\/.]\.([^\/.]{1,8})$/.exec(current.path)
    return [["Type", current.kind === "folder" ? "Folder" : ext ? ext[1].toUpperCase() : "File"],
      ["Folder", current.path.replace(/\/[^\/]*$/, "").replace(Quickshell.env("HOME"), "~") || "/"],
      ["Size", preview ? preview.size : ""], ["Modified", preview ? preview.when : ""]]
  }

  // ---- actions -----------------------------------------------------------
  readonly property string enterHint: !current ? "" : ({ app: "Open", file: "Open", book: "Read", clip: "Paste", copy: "Copy", url: "Open", action: "Run" })[current.type]
  readonly property bool hasPath: !!current && !!current.path

  // Outside the shell's own service, as Omarchy's launcher does it.
  function launchApp(e) {
    if (e.runInTerminal)
      Util.execArgv(["omarchy-launch-tui"].concat(e.command.filter(function(w) { return !/^%[a-zA-Z]$/.test(w) })))
    else Util.execArgv(["uwsm-app", "--", "gtk-launch", "--", e.id + ".desktop"])
    Quickshell.execDetached(["python3", helper, "used", e.id])
  }
  function openPath(p) { Util.execArgv(["uwsm-app", "--", "xdg-open", p]) }

  function activate(i) {
    var r = rows[i]
    // Enter opens the highlighted row. It waits only while there is none for this query yet.
    if (!r || stale) { enterPending = waiting; return }
    if (r.type === "clip") { clip(r.clip, false); return }
    dismiss(true)
    switch (r.type) {
      case "app": launchApp(r.entry); break
      case "file": case "book": openPath(r.path); break
      case "copy": Quickshell.execDetached(["wl-copy", "--", r.text]); break
      case "url": Quickshell.execDetached(["omarchy-launch-browser", r.url]); break
      // The delay lets this overlay unmap so it is not in the shot.
      case "action": Quickshell.execDetached(["sh", "-c", "sleep 0.3; exec " + r.cmd]); break
    }
  }
  function clip(c, copyOnly) {
    dismiss(true)
    var flags = copyOnly ? ["--copy-only"] : []
    if (c.image) Quickshell.execDetached(["omarchy-clipboard-paste-file"].concat(flags, [c.mime, c.image]))
    // Named by its content: a copy made since the list was read moves every position.
    else Quickshell.execDetached(["python3", helper, "clip", String(c.index), Qt.md5(clips[c.index].text)].concat(copyOnly ? ["copy"] : []))
  }
  function copyCurrent() {
    if (!current || stale) return
    if (current.type === "clip") clip(current.clip, true)
    else if (current.type === "copy") activate(selected)
    else if (hasPath) { var p = current.path; dismiss(true); Quickshell.execDetached(["wl-copy", "--", p]) }
  }
  function openFolder() {
    if (!hasPath || stale) return
    var dir = current.path.replace(/\/[^\/]*$/, "") || "/"
    dismiss(true)
    openPath(dir)
  }

  PointerMoveGate { id: hover; referenceItem: card }

  component Label: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: root.face
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  component Glyph: Text {
    textFormat: Text.PlainText
    color: root.fg
    font.family: root.glyphFace
    font.pixelSize: Style.font.iconLarge
  }

  component Line: Rectangle { height: 1; color: root.tint(0.09) }

  // What a key does, then the key: "Open [↵]".
  component Hint: Row {
    id: hint
    property string does: ""
    property var keys: []
    spacing: Style.space(5)
    Label {
      anchors.verticalCenter: parent.verticalCenter
      rightPadding: Style.space(3)
      visible: text !== ""
      text: hint.does
      color: root.tint(0.6)
      font.pixelSize: Style.font.bodySmall
    }
    Repeater {
      model: hint.keys
      Rectangle {
        required property string modelData
        anchors.verticalCenter: parent.verticalCenter
        width: Math.max(height, cap.implicitWidth + Style.space(12))
        height: Style.space(20)
        radius: Math.min(root.corner, Style.space(5))
        color: root.tint(0.07)
        border.width: 1
        border.color: root.tint(0.13)
        Label { id: cap; anchors.centerIn: parent; text: parent.modelData; color: root.tint(0.85); font.pixelSize: Style.font.bodySmall }
      }
    }
  }

  OverlayWindow {
    id: panel
    // Stays up for the fade out, but gives the keyboard and pointer back at once.
    shown: root.opened || (card.shown > 0 && !root.cut)
    shownKeyboardFocus: root.opened ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    mask: root.opened ? null : nothing
    Region { id: nothing }
    WlrLayershell.namespace: "snehit-spotlight"

    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    Rectangle {
      id: card
      // Fades in while growing out of its search line from just under full size.
      property real shown: root.live ? 1 : 0
      Behavior on shown {
        id: showing
        enabled: !root.cut
        Ease { duration: Style.duration(showing.targetValue > 0 ? 200 : 120) }
      }
      opacity: Math.min(1, shown * 1.5)   // solid before it has quite settled
      layer.enabled: shown > 0 && shown < 1   // fades as one picture, not part by part
      layer.smooth: true
      transform: Scale {
        origin.x: card.width / 2
        origin.y: Style.space(29)
        xScale: 0.96 + 0.04 * card.shown
        yScale: xScale
      }

      readonly property int fullWidth: Math.min(Style.space(root.pane ? 880 : 700), panel.width - Style.gapsOut * 2)
      readonly property int innerWidth: fullWidth - border.width * 2
      property real drawnWidth: fullWidth
      Behavior on drawnWidth { enabled: root.live; Ease {} }

      x: Math.round((panel.width - width) / 2)
      y: Math.round(panel.height * 0.16)
      width: Math.round(drawnWidth / 2) * 2   // even, so the centred text never lands between pixels
      height: column.implicitHeight + border.width * 2
      radius: Style.cornerRadius
      color: Commons.Color.menu.background
      border.width: 1
      border.color: root.tint(0.18)
      clip: true

      MouseArea { anchors.fill: parent }

      Column {
        id: column
        x: card.border.width
        y: card.border.width
        width: card.width - card.border.width * 2

        // -- search line
        Item {
          width: parent.width
          height: Style.space(58)

          Glyph {
            id: lens
            x: root.pad
            anchors.verticalCenter: parent.verticalCenter
            text: "󰍉"
            color: root.tint(0.6)
          }
          FilterInput {
            id: input
            anchors.left: lens.right
            anchors.leftMargin: Style.space(12)
            anchors.right: modes.left
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            keyHandler: keys
            color: root.fg
            font.family: root.face
            font.pixelSize: Style.font.heading
            maximumLength: 500
            onTextChanged: {
              if (text.trim() === root.query) return
              root.query = text.trim()
              if (root.opened) root.refresh()
            }

            Label {
              visible: !input.text && !input.preeditText
              x: Style.space(5)
              width: parent.width - x
              anchors.verticalCenter: parent.verticalCenter
              text: root.mode.hint
              color: root.tint(0.55)
              font.pixelSize: Style.font.heading
            }
            Rectangle {
              x: input.cursorRectangle.x
              y: input.cursorRectangle.y
              width: Math.max(1, Style.space(2))
              height: input.cursorRectangle.height
              color: Commons.Color.menu.selectedText
              visible: input.activeFocus
            }
          }
          Row {
            id: modes
            anchors.right: parent.right
            anchors.rightMargin: Style.space(12)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)
            Repeater {
              model: Logic.MODES
              Rectangle {
                id: modeTab
                required property int index
                required property var modelData
                readonly property bool on: index === root.modeIndex
                width: Math.max(height, face.implicitWidth + Style.space(on ? 20 : 0))
                height: Style.space(32)
                Behavior on width { enabled: root.live; Ease {} }
                clip: true
                radius: root.corner
                color: on ? Commons.Color.menu.selectedBackground : tabHit.containsMouse ? root.tint(0.04) : "transparent"
                Accessible.role: Accessible.PageTab
                Accessible.name: modelData.name
                Row {
                  id: face
                  anchors.centerIn: parent
                  spacing: Style.space(7)
                  Glyph {
                    anchors.verticalCenter: parent.verticalCenter
                    text: modeTab.modelData.glyph
                    color: modeTab.on ? Commons.Color.menu.selectedText : root.tint(tabHit.containsMouse ? 0.85 : 0.55)
                    font.pixelSize: Style.font.title
                  }
                  Label { anchors.verticalCenter: parent.verticalCenter; visible: modeTab.on; text: modeTab.modelData.name }
                }
                MouseArea {
                  id: tabHit
                  anchors.fill: parent
                  hoverEnabled: true
                  cursorShape: Qt.PointingHandCursor
                  onClicked: root.setMode(modeTab.index)
                }
              }
            }
          }
          Item {
            id: keys
            Keys.onPressed: function(event) {
              if (event.modifiers & (Qt.AltModifier | Qt.MetaModifier)) return
              var ctrl = event.modifiers & Qt.ControlModifier
              event.accepted = true
              switch (event.key) {
                case Qt.Key_Escape: if (input.text) input.text = ""; else root.dismiss(); return
                case Qt.Key_Tab: root.setMode(root.modeIndex + 1); return
                case Qt.Key_Backtab: root.setMode(root.modeIndex - 1); return
                case Qt.Key_Up: root.select(root.selected - 1); return
                case Qt.Key_Down: root.select(root.selected + 1); return
                case Qt.Key_PageUp: root.select(Math.max(0, root.selected - root.maxRows)); return
                case Qt.Key_PageDown: root.select(Math.min(root.rows.length - 1, root.selected + root.maxRows)); return
                case Qt.Key_Return: case Qt.Key_Enter: ctrl ? root.openFolder() : root.activate(root.selected); return
              }
              if (ctrl && event.key === Qt.Key_C) { root.copyCurrent(); return }
              if (ctrl && event.key >= Qt.Key_1 && event.key < Qt.Key_1 + Logic.MODES.length) { root.setMode(event.key - Qt.Key_1); return }
              event.accepted = false
            }
          }
        }

        Line { width: parent.width }

        // -- results and preview, laid out at full size and uncovered as the panel grows
        Item {
          width: parent.width
          height: Math.round(drawnHeight)
          clip: true
          property real drawnHeight: results.height
          Behavior on drawnHeight { enabled: root.live; Ease {} }
          Item {
            id: results
            width: card.innerWidth
            height: root.listHeight ? Math.min(root.listHeight, root.maxListHeight) + Style.space(14) : emptyText.visible ? Style.space(72) : 0

            Label {
              id: emptyText
              anchors.centerIn: parent
              visible: !root.rows.length && !root.waiting && text !== ""
              color: root.tint(0.6)
              text: root.mode.id === "calc" ? (root.query ? "Not something I can calculate" : "")
                : root.query ? "Nothing matches \"" + root.query + "\"" : ""
            }

            ListView {
              id: list
              x: Style.space(8)
              y: Style.space(7)
              width: (root.pane ? Math.round(parent.width * 0.46) : parent.width) - Style.space(16)
              height: parent.height - Style.space(14)
              model: root.rows
              clip: true
              boundsBehavior: Flickable.StopAtBounds
              // Dimmed only when the wait is long enough to notice.
              property bool dim: false
              Timer { running: root.stale; interval: 150; onTriggered: list.dim = true }
              Connections { target: root; function onStaleChanged() { if (!root.stale) list.dim = false } }
              opacity: dim ? 0.45 : 1
              Behavior on opacity { NumberAnimation { duration: Style.duration(100) } }

              delegate: Item {
                id: row
                required property int index
                required property var modelData
                readonly property bool on: index === root.selected
                readonly property color hue: root.hue(modelData.kind)
                readonly property bool heads: root.startsGroup(index)
                width: list.width
                height: root.rowHeight + (heads ? root.headingHeight : 0)

                Label {
                  visible: row.heads
                  x: Style.space(10)
                  height: root.headingHeight
                  verticalAlignment: Text.AlignVCenter
                  text: row.modelData.group
                  color: root.tint(0.55)
                  font.pixelSize: Style.font.bodySmall
                  font.weight: Font.Medium
                }

                Rectangle {
                  id: body
                  anchors.bottom: parent.bottom
                  width: parent.width
                  height: root.rowHeight
                  radius: root.corner
                  color: row.on ? Commons.Color.menu.selectedBackground : "transparent"

                  ClippingRectangle {
                    id: icon
                    // Apps bring their own shape; everything else sits on a tile of its colour.
                    readonly property bool bare: picture.status === Image.Ready
                    readonly property bool cover: row.modelData.type === "book" && bare
                    x: Style.space(10) + (Style.space(28) - width) / 2
                    width: Style.space(cover ? 23 : 28)
                    height: Style.space(cover ? 32 : 28)
                    anchors.verticalCenter: parent.verticalCenter
                    radius: row.modelData.icon && bare ? 0 : Math.min(root.corner, Style.space(cover ? 2 : 6))
                    color: bare ? "transparent" : Qt.rgba(row.hue.r, row.hue.g, row.hue.b, 0.15)
                    Glyph {
                      anchors.centerIn: parent
                      visible: !icon.bare
                      text: row.modelData.glyph || "󰀻"
                      color: row.hue
                      font.pixelSize: Style.font.title
                    }
                    Image {
                      id: picture
                      anchors.fill: parent
                      asynchronous: true
                      source: row.modelData.thumb ? Util.fileUrl(row.modelData.thumb)
                        : row.modelData.icon ? Quickshell.iconPath(row.modelData.icon, true) : ""
                      // A width of 0 leaves it free, so a crop keeps its proportions.
                      sourceSize: Qt.size(row.modelData.icon ? Style.space(56) : 0, Style.space(56))
                      fillMode: row.modelData.icon ? Image.PreserveAspectFit : Image.PreserveAspectCrop
                    }
                  }

                  // One line in a list, two beside a preview.
                  Item {
                    id: words
                    anchors.left: parent.left
                    anchors.leftMargin: Style.space(50)
                    anchors.right: side.left
                    anchors.rightMargin: Style.space(12)
                    anchors.verticalCenter: parent.verticalCenter
                    height: root.pane && sub.text ? title.height + sub.height + Style.space(1) : title.height
                    // Measured apart: an elided label's own implicit width depends on its width.
                    TextMetrics { id: full; font: title.font; text: title.text }
                    Label {
                      id: title
                      width: root.pane ? parent.width
                        : Math.min(Math.ceil(full.advanceWidth) + 1, sub.text ? Math.max(parent.width * 0.6, parent.width - sub.implicitWidth - Style.space(10)) : parent.width)
                      text: row.modelData.title
                      font.pixelSize: Style.font.title
                      font.weight: Font.Medium
                    }
                    Label {
                      id: sub
                      x: root.pane ? 0 : title.width + Style.space(10)
                      y: root.pane ? title.height + Style.space(1) : title.baselineOffset - baselineOffset
                      width: parent.width - x
                      text: row.modelData.sub || ""
                      color: root.tint(0.55)
                      elide: Text.ElideMiddle
                    }
                  }

                  Item {
                    id: side
                    anchors.right: parent.right
                    anchors.rightMargin: Style.space(10)
                    anchors.verticalCenter: parent.verticalCenter
                    width: enterCap.visible ? enterCap.width : tag.visible ? tag.implicitWidth : 0
                    height: parent.height
                    Hint { id: enterCap; anchors.verticalCenter: parent.verticalCenter; visible: row.on && !root.pane; keys: ["↵"] }
                    Label {
                      id: tag
                      anchors.verticalCenter: parent.verticalCenter
                      visible: !root.pane && !row.on && text !== ""
                      text: row.modelData.tag || ""
                      color: root.tint(0.5)
                      font.pixelSize: Style.font.bodySmall
                    }
                  }

                  MouseArea {
                    id: hit
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onPositionChanged: function(mouse) {
                      if (hover.moved(hit, mouse) && !root.stale) { root.selected = row.index; root.moved = true; root.enterPending = false }
                    }
                    onClicked: if (!root.stale) { root.moved = true; root.activate(row.index) }
                  }
                }
              }
            }

            Item {
              visible: root.pane && root.rows.length > 0
              anchors.left: list.right
              anchors.leftMargin: Style.space(8)
              anchors.right: parent.right
              anchors.top: parent.top
              anchors.bottom: parent.bottom
              clip: true

              Rectangle { width: 1; height: parent.height; color: root.tint(0.09) }
              Image {
                id: big
                anchors.fill: parent
                anchors.margins: root.pad
                anchors.bottomMargin: about.height + root.pad * 2
                visible: root.paneImage !== ""
                source: visible && width > 0 && height > 0 ? Util.fileUrl(root.paneImage) : ""
                sourceSize: Qt.size(width * 2, height * 2)
                asynchronous: true
                fillMode: Image.PreserveAspectFit
                onStatusChanged: show()
                onSourceChanged: show()   // one still in memory is ready at once
                function show() { if (root.live && status === Image.Ready) bigFade.restart() }
                NumberAnimation on opacity { id: bigFade; running: false; from: 0; to: 1; duration: Style.duration(90) }
              }
              Label {
                anchors.fill: big
                visible: !big.visible
                text: root.paneText
                onTextChanged: if (root.live && root.paneText) wordsFade.restart()
                NumberAnimation on opacity { id: wordsFade; running: false; from: 0; to: 1; duration: Style.duration(90) }
                color: root.tint(0.85)
                elide: Text.ElideNone
                wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                clip: true
              }
              Column {
                id: about
                anchors.left: big.left
                anchors.right: big.right
                anchors.bottom: parent.bottom
                anchors.bottomMargin: root.pad
                spacing: Style.space(6)
                Label {
                  width: parent.width
                  bottomPadding: Style.space(4)
                  visible: !!root.current && root.current.type !== "clip"
                  text: root.current ? root.current.title : ""
                  font.pixelSize: Style.font.title
                  font.weight: Font.Medium
                  wrapMode: Text.Wrap
                  maximumLineCount: 2
                }
                Repeater {
                  model: root.details
                  Item {
                    required property var modelData
                    width: about.width
                    height: value.implicitHeight
                    Label { text: parent.modelData[0]; color: root.tint(0.55) }
                    Label {
                      id: value
                      anchors.right: parent.right
                      width: parent.width - Style.space(80)
                      horizontalAlignment: Text.AlignRight
                      text: parent.modelData[1] || " "
                      elide: Text.ElideMiddle
                    }
                  }
                }
              }
            }
          }
        }

        // -- keys for the selected row
        Item {
          width: parent.width
          height: Math.round(drawnHeight)
          clip: true
          // Stays while the next results load, so the panel changes size once, not twice.
          readonly property bool wanted: root.rows.length > 0 || (root.waiting && root.listHeight > 0)
          property real drawnHeight: wanted ? footer.height + 1 : 0
          Behavior on drawnHeight { enabled: root.live; Ease {} }
          Line { width: parent.width }
          Item {
            id: footer
            y: 1
            width: parent.width
            height: Style.space(42)
            visible: parent.wanted
            Hint { x: root.pad; anchors.verticalCenter: parent.verticalCenter; does: "Switch"; keys: ["Tab"] }
            Row {
              anchors.right: parent.right
              anchors.rightMargin: root.pad
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(18)
              Hint { visible: root.hasPath || (!!root.current && root.current.type === "clip"); does: root.hasPath ? "Copy path" : "Copy"; keys: ["Ctrl", "C"] }
              Hint { visible: root.hasPath; does: "Show folder"; keys: ["Ctrl", "↵"] }
              Hint { visible: !!root.current; does: root.enterHint; keys: ["↵"] }
            }
          }
        }
      }
    }
  }
}
