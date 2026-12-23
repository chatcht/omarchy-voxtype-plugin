import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire
import qs.Commons
import qs.Ui
import "Model.js" as Model

Panel {
  id: root
  moduleName: "duncan.voxtype"
  ipcTarget: "duncan.voxtype"
  manageIpc: false

  implicitWidth: Math.max(Style.bar.iconSlot, chipRow.implicitWidth + Style.space(18))
  implicitHeight: Style.bar.iconSlot

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color dim: Qt.darker(foreground, 1.55)
  readonly property color urgent: bar ? bar.urgent : Color.urgent
  readonly property color accent: Color.accent
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family
  readonly property string historyPath: Quickshell.env("HOME") + "/.local/share/voxtype/history.jsonl"
  readonly property string runtimeDir: {
    var xdg = Quickshell.env("XDG_RUNTIME_DIR")
    return (xdg && xdg.length > 0 ? xdg : "/run/user/1000") + "/voxtype"
  }

  property var status: ({
    state: "idle",
    icon: "",
    tooltip: "Voxtype",
    model: "",
    device: "",
    backend: "",
    online: true
  })
  property var entries: []
  property string notice: ""
  property string liveTranscript: ""
  property string meetingStatus: "idle"
  property string meetingId: ""
  property var wave: []
  readonly property int waveColumns: 96
  property real livePeak: 0
  property bool bridgeLive: false
  property double sessionStartedMs: 0
  property int elapsedSecs: 0

  readonly property string state: String(status.state || "idle")
  readonly property bool meetingRecording: meetingStatus === "recording"
  readonly property bool meetingPaused: meetingStatus === "paused"
  readonly property bool meetingActive: meetingRecording || meetingPaused
  readonly property bool dictating: state === "recording"
  readonly property bool recording: dictating || meetingRecording
  readonly property bool busy: dictating || meetingActive || state === "transcribing" || state === "outputting"
  readonly property string lastText: liveTranscript !== "" ? liveTranscript : Model.lastText(entries)
  readonly property string helperPath: {
    var url = String(Qt.resolvedUrl("voxtype_ctl.py"))
    if (url.indexOf("file://") === 0)
      return decodeURIComponent(url.substring(7))
    return url
  }
  readonly property var pwSource: Pipewire.defaultAudioSource
  property var micInfo: ({ connected: false, name: "", id: "", port: "", muted: true, on: false })
  readonly property bool micConnected: !!micInfo.connected
  readonly property bool micIsMuted: !!micInfo.muted
  readonly property bool micOn: !!micInfo.on
  readonly property string micName: String(micInfo.name || "")
  readonly property string micStatus: Model.micStatusText(micInfo)
  readonly property string barMicText: Model.barMicLabel(micInfo)
  readonly property string elapsedLabel: Model.formatElapsed(elapsedSecs)
  readonly property string heroMeta: {
    if (!root.micConnected) return "No microphone connected"
    if (root.micIsMuted) return "Microphone off"
    if (root.recording) return (meetingActive ? "Longform" : "Recording") + "  " + root.elapsedLabel
    if (meetingPaused) return "Paused  " + root.elapsedLabel
    if (state === "transcribing") return "Transcribing"
    if (state === "outputting") return "Typing"
    return "Microphone on"
  }

  function alpha(c, a) { return Qt.rgba(c.r, c.g, c.b, a) }

  function applyStatus(raw) {
    var parsed = Model.parseStatus(raw)
    if (parsed) root.status = parsed
  }

  function loadHistory(raw) {
    root.entries = Model.parseHistory(raw, 80)
  }

  property double lastWaveMs: 0

  function pushPeak(peak) {
    var value = Model.clampPeak(peak)
    root.livePeak = value
    var now = Date.now()
    if (now - root.lastWaveMs < 32) return
    root.lastWaveMs = now
    root.wave = Model.pushSample(root.wave, value, root.waveColumns)
  }

  function applyMeetingState(raw) {
    var parsed = Model.parseMeetingState(raw)
    var wasActive = root.meetingActive
    root.meetingStatus = parsed.status
    if (parsed.id !== root.meetingId) {
      root.meetingId = parsed.id
      if (parsed.id !== "") {
        root.liveTranscript = ""
        exportProc.refresh()
      }
    }
    if (root.meetingActive && !wasActive && root.sessionStartedMs === 0)
      root.sessionStartedMs = Date.now()
    if (!root.meetingActive && !root.dictating && state !== "transcribing") {
      if (wasActive) exportProc.refresh()
    }
  }

  function requireMic() {
    root.refreshMic()
    if (root.micConnected) return true
    root.notice = "No mic connected"
    noticeTimer.restart()
    return false
  }

  function runRecord(action) {
    recordProc.command = ["python3", root.helperPath, "record", action]
    recordProc.running = true
  }

  function toggleRecord() {
    if (root.meetingActive) {
      root.stopLongform()
      return
    }
    if (!root.requireMic()) return
    runRecord("toggle")
  }

  function stopRecord() {
    if (root.meetingActive) root.stopLongform()
    else runRecord("stop")
  }

  function cancelRecord() {
    if (root.meetingActive) root.stopLongform()
    else runRecord("cancel")
  }

  function startLongform() {
    if (root.meetingActive) return
    if (!root.requireMic()) return
    if (root.dictating) runRecord("stop")
    meetingProc.command = ["python3", root.helperPath, "meeting", "start"]
    meetingProc.running = true
    root.notice = "Longform started"
    noticeTimer.restart()
  }

  function stopLongform() {
    meetingProc.command = ["python3", root.helperPath, "meeting", "stop"]
    meetingProc.running = true
    root.notice = "Stopping longform"
    noticeTimer.restart()
  }

  function pauseLongform() {
    meetingProc.command = ["python3", root.helperPath, "meeting", root.meetingPaused ? "resume" : "pause"]
    meetingProc.running = true
  }

  function toggleLongform() {
    if (root.meetingActive) root.stopLongform()
    else root.startLongform()
  }

  function copyText(value) {
    var text = String(value || "")
    if (text === "") {
      root.notice = "Nothing to copy"
      noticeTimer.restart()
      return
    }
    Quickshell.execDetached(["bash", "-c", "printf %s " + Util.shellQuote(text) + " | wl-copy"])
    root.notice = "Copied"
    noticeTimer.restart()
  }

  function copyLast() {
    copyText(root.lastText)
  }

  function refreshMic() {
    if (!micProc.running) micProc.running = true
  }

  function toggleMic() {
    if (!root.micConnected) {
      root.notice = "No mic connected"
      noticeTimer.restart()
      return
    }
    muteProc.command = ["python3", root.helperPath, "mic-set", root.micOn ? "off" : "on"]
    muteProc.running = true
  }

  onOpenedChanged: if (opened) root.refreshMic()

  function clearHistory() {
    clearProc.command = ["truncate", "-s", "0", root.historyPath]
    clearProc.running = true
    root.entries = []
    root.liveTranscript = ""
    root.notice = "Cleared"
    noticeTimer.restart()
  }

  onDictatingChanged: {
    if (root.dictating && root.sessionStartedMs === 0)
      root.sessionStartedMs = Date.now()
    if (!root.dictating && !root.meetingActive)
      root.sessionStartedMs = 0
  }

  onRecordingChanged: {
    if (!root.recording && !root.meetingPaused) {
      root.bridgeLive = false
      root.livePeak = 0
    }
  }

  IpcHandler {
    enabled: true
    target: root.ipcTarget
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.toggle() }
    function record(): void { root.toggleRecord() }
    function longform(): void { root.toggleLongform() }
    function stop(): void { root.stopRecord() }
    function cancel(): void { root.cancelRecord() }
    function copy(): void { root.copyLast() }
  }

  PwObjectTracker { objects: root.pwSource ? [root.pwSource] : [] }

  PwNodePeakMonitor {
    id: peakMonitor
    node: root.pwSource
    enabled: (root.opened || root.recording) && !!root.pwSource
  }

  Process {
    id: micProc
    command: ["python3", root.helperPath, "mic-status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseMicStatus(text)
        if (parsed) root.micInfo = parsed
      }
    }
  }

  Process {
    id: muteProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseMicStatus(text)
        if (parsed) root.micInfo = parsed
      }
    }
    onExited: root.refreshMic()
  }

  Timer {
    interval: 1000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!micProc.running) micProc.running = true
  }

  Process {
    command: ["voxtype", "status", "--follow", "--extended", "--format", "json"]
    running: true
    stdout: SplitParser {
      onRead: function(data) { root.applyStatus(data) }
    }
  }

  Process {
    id: bridgeProc
    command: ["voxtype-audio-bridge"]
    running: true
    stdout: SplitParser {
      splitMarker: "\n"
      onRead: function(line) {
        var text = String(line || "").trim()
        if (text === "") return
        try {
          var obj = JSON.parse(text)
          if (typeof obj.peak === "number") {
            root.bridgeLive = true
            root.pushPeak(obj.peak)
          } else if (obj.status === "disconnected") {
            root.bridgeLive = false
          }
        } catch (e) {
        }
      }
    }
    onRunningChanged: if (!running) {
      root.bridgeLive = false
      bridgeRestart.restart()
    }
  }

  Timer {
    id: bridgeRestart
    interval: 1000
    onTriggered: if (!bridgeProc.running) bridgeProc.running = true
  }

  Timer {
    interval: 40
    running: (root.opened || root.recording) && !root.bridgeLive
    repeat: true
    onTriggered: root.pushPeak(peakMonitor.peak)
  }

  Timer {
    interval: 1000
    running: root.recording && root.sessionStartedMs > 0
    repeat: true
    triggeredOnStart: true
    onTriggered: root.elapsedSecs = Math.max(0, Math.floor((Date.now() - root.sessionStartedMs) / 1000))
  }

  Timer {
    interval: 2500
    running: root.meetingActive && root.meetingId !== ""
    repeat: true
    onTriggered: exportProc.refresh()
  }

  Process { id: recordProc }
  Process { id: meetingProc; onExited: exportProc.refresh() }

  Process {
    id: exportProc
    command: ["voxtype", "meeting", "export", root.meetingId !== "" ? root.meetingId : "latest", "-f", "text"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var text = String(text || "").trim()
        if (text !== "" && text.indexOf("No meetings") < 0 && text.indexOf("error") !== 0)
          root.liveTranscript = text
      }
    }
    function refresh() {
      if (running) return
      running = true
    }
  }

  Process {
    id: clearProc
    onExited: historyFile.reload()
  }

  FileView {
    id: historyFile
    path: root.historyPath
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.loadHistory(text())
    onLoadFailed: root.entries = []
  }

  FileView {
    id: meetingFile
    path: root.runtimeDir + "/meeting_state"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.applyMeetingState(text())
    onLoadFailed: {
      root.meetingStatus = "idle"
      root.meetingId = ""
    }
  }

  Timer {
    interval: 1500
    running: true
    onTriggered: {
      historyFile.reload()
      meetingFile.reload()
    }
  }

  Timer {
    id: noticeTimer
    interval: 1800
    onTriggered: root.notice = ""
  }

  Item {
    id: button
    anchors.fill: parent

    function triggerPress(buttonCode) {
      if (root.bar) root.bar.hideTooltip(button)
      if (buttonCode === Qt.RightButton) root.toggleLongform()
      else if (buttonCode === Qt.MiddleButton) root.cancelRecord()
      else root.toggle()
    }

    Row {
      id: chipRow
      anchors.centerIn: parent
      spacing: Style.space(6)

      Text {
        text: Model.barIcon(root.recording ? "recording" : root.state, root.micConnected && !root.micIsMuted)
        color: !root.micConnected ? root.urgent : (root.recording ? root.urgent : (root.busy ? root.accent : root.foreground))
        font.family: root.fontFamily
        font.pixelSize: Style.font.body
        anchors.verticalCenter: parent.verticalCenter
      }

      Text {
        text: root.barMicText
        color: !root.micConnected ? root.urgent : root.foreground
        font.family: root.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: !root.micConnected || root.recording
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    MouseArea {
      id: chipMouse
      anchors.fill: parent
      acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
      hoverEnabled: true
      onClicked: function(mouse) { button.triggerPress(mouse.button) }
      onContainsMouseChanged: {
        if (!root.bar) return
        if (containsMouse) root.bar.showTooltip(button, Model.barTooltip(root.status, root.micInfo))
        else root.bar.hideTooltip(button)
      }
      Component.onCompleted: if (root.bar && root.bar.registerClickTarget) root.bar.registerClickTarget(button)
      Component.onDestruction: if (root.bar && root.bar.unregisterClickTarget) root.bar.unregisterClickTarget(button)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(440))
    contentHeight: panel.cappedContentHeight(Style.space(620))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onCloseRequested: root.close()
      onActivateRequested: root.toggleLongform()
      onTextKey: function(t) {
        if (t === "s" || t === "S") root.stopRecord()
        else if (t === "x" || t === "X") root.cancelRecord()
        else if (t === "p" || t === "P") root.pauseLongform()
        else if (t === "d" || t === "D") root.toggleRecord()
        else if (t === "y" || t === "Y" || t === "c" || t === "C") root.copyLast()
      }

      ColumnLayout {
        anchors.fill: parent
        spacing: Style.space(12)

        Text {
          Layout.fillWidth: true
          text: "Voxtype"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Toggle {
          Layout.fillWidth: true
          label: root.micConnected ? "Microphone" : "No microphone"
          description: root.micConnected
            ? ((root.micOn ? "On" : "Off") + " · " + (root.micName || "Connected"))
            : (root.micInfo.port ? (root.micInfo.port + " unplugged") : "No capture device connected")
          checked: root.micOn
          foreground: root.foreground
          fontFamily: root.fontFamily
          opacity: root.micConnected ? 1 : 0.7
          onClicked: root.toggleMic()
        }

        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(72)
          radius: Style.cornerRadius
          color: root.alpha(root.foreground, 0.05)
          border.width: 1
          border.color: root.alpha(!root.micConnected ? root.urgent : (root.recording ? root.urgent : root.accent), root.micConnected ? (root.recording ? 0.55 : 0.18) : 0.45)

          Column {
            anchors.fill: parent
            anchors.margins: Style.space(8)
            spacing: Style.space(6)
            opacity: root.micConnected ? 1 : 0.35

            Waveform {
              width: parent.width
              height: Style.space(44)
              samples: root.wave
              columns: root.waveColumns
              stroke: root.recording ? root.urgent : root.accent
              gain: 9
            }

            Rectangle {
              width: parent.width
              height: Style.space(6)
              radius: height / 2
              color: root.alpha(root.foreground, 0.12)

              Rectangle {
                id: peakFill
                height: parent.height
                width: parent.width * Math.max(0.02, Math.min(1, root.livePeak * 8))
                radius: parent.radius
                color: root.livePeak > 0.25 ? root.urgent : (root.recording ? root.urgent : root.accent)
                Behavior on width { NumberAnimation { duration: 70 } }
              }
            }
          }

          Text {
            visible: !root.micConnected
            anchors.centerIn: parent
            text: "No mic"
            color: root.urgent
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }
        }

        Rectangle {
          Layout.fillWidth: true
          Layout.preferredHeight: Style.space(40)
          radius: Style.cornerRadius
          color: root.alpha(!root.micConnected ? root.urgent : (root.micOn ? root.accent : root.foreground), !root.micConnected ? 0.16 : 0.08)
          border.width: 1
          border.color: root.alpha(!root.micConnected ? root.urgent : (root.micOn ? root.accent : root.foreground), 0.4)

          RowLayout {
            anchors.fill: parent
            anchors.leftMargin: Style.space(12)
            anchors.rightMargin: Style.space(12)
            spacing: Style.space(10)

            Rectangle {
              width: Style.space(10)
              height: Style.space(10)
              radius: width / 2
              color: !root.micConnected ? root.urgent : (root.micOn ? "#10B981" : root.dim)
            }

            Text {
              text: !root.micConnected ? "Not connected" : (root.micOn ? "Connected" : "Connected · off")
              color: !root.micConnected ? root.urgent : root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
            }

            Text {
              Layout.fillWidth: true
              text: root.micConnected ? (root.micName || "Microphone") : (root.micInfo.port ? (root.micInfo.port + " unplugged") : "Plug in a microphone")
              color: root.dim
              font.family: root.fontFamily
              font.pixelSize: Style.font.bodySmall
              elide: Text.ElideRight
              horizontalAlignment: Text.AlignRight
            }
          }
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(6)

          Button {
            Layout.fillWidth: true
            text: root.meetingActive ? "Stop" : "Longform"
            iconText: root.meetingActive ? "󰓛" : "󰍬"
            bordered: true
            active: root.meetingActive
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            enabled: root.micConnected || root.meetingActive
            onClicked: root.toggleLongform()
          }
          Button {
            Layout.fillWidth: true
            text: root.meetingPaused ? "Resume" : (root.meetingRecording ? "Pause" : (root.dictating ? "Stop" : "Dictate"))
            iconText: root.meetingRecording || root.dictating ? "󰓛" : "󰑋"
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            enabled: root.micConnected || root.busy
            onClicked: root.meetingActive ? root.pauseLongform() : root.toggleRecord()
          }
          Button {
            Layout.fillWidth: true
            text: "Copy"
            iconText: "󰆏"
            bordered: true
            foreground: root.foreground
            fontFamily: root.fontFamily
            fontSize: Style.font.bodySmall
            enabled: root.lastText !== ""
            onClicked: root.copyLast()
          }
        }

        PanelSeparator {
          Layout.fillWidth: true
          foreground: root.foreground
        }

        RowLayout {
          Layout.fillWidth: true
          spacing: Style.space(8)

          PanelSectionHeader {
            Layout.fillWidth: true
            text: root.meetingActive ? "LIVE TRANSCRIPT" : "TRANSCRIPT"
            foreground: root.foreground
            fontFamily: root.fontFamily
          }

          Text {
            visible: root.notice !== ""
            text: root.notice
            color: root.accent
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
          }

          PanelActionButton {
            iconText: "󰆴"
            tooltipText: "Clear transcript"
            foreground: root.foreground
            hoverColor: root.urgent
            fontFamily: root.fontFamily
            enabled: root.entries.length > 0 || root.liveTranscript !== ""
            onClicked: root.clearHistory()
          }
        }

        Rectangle {
          Layout.fillWidth: true
          Layout.fillHeight: true
          radius: Style.cornerRadius
          color: root.alpha(root.foreground, 0.05)
          border.width: 1
          border.color: root.alpha(root.foreground, 0.08)

          Text {
            visible: root.entries.length === 0 && root.liveTranscript === ""
            anchors.centerIn: parent
            width: parent.width - Style.space(24)
            text: "Speak to dictate. Longform keeps a live transcript as you go."
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            wrapMode: Text.WordWrap
            horizontalAlignment: Text.AlignHCenter
          }

          Flickable {
            id: liveFlick
            visible: root.liveTranscript !== "" && root.entries.length === 0
            anchors.fill: parent
            anchors.margins: Style.space(10)
            clip: true
            contentWidth: width
            contentHeight: liveText.implicitHeight
            boundsBehavior: Flickable.StopAtBounds
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            Text {
              id: liveText
              width: liveFlick.width
              text: root.liveTranscript
              textFormat: Text.PlainText
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
            }
          }

          ListView {
            id: transcriptList
            visible: root.entries.length > 0
            anchors.fill: parent
            anchors.margins: Style.space(8)
            clip: true
            spacing: Style.space(8)
            boundsBehavior: Flickable.StopAtBounds
            model: root.entries
            header: root.liveTranscript !== "" ? liveHeader : null
            ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }

            delegate: Item {
              required property var modelData
              width: transcriptList.width
              implicitHeight: entryColumn.implicitHeight + Style.space(10)

              Rectangle {
                anchors.fill: parent
                radius: Style.cornerRadius
                color: entryMouse.containsMouse ? root.alpha(root.foreground, 0.10) : root.alpha(root.foreground, 0.04)
              }

              Column {
                id: entryColumn
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                anchors.leftMargin: Style.space(8)
                anchors.rightMargin: Style.space(8)
                spacing: Style.space(4)

                Text {
                  visible: modelData.when !== ""
                  text: modelData.when
                  color: root.dim
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.caption
                }

                Text {
                  width: parent.width
                  text: modelData.text
                  textFormat: Text.PlainText
                  color: root.foreground
                  font.family: root.fontFamily
                  font.pixelSize: Style.font.body
                  wrapMode: Text.Wrap
                }
              }

              MouseArea {
                id: entryMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: root.copyText(modelData.text)
              }
            }
          }

          Component {
            id: liveHeader
            Text {
              width: transcriptList.width
              text: root.liveTranscript
              textFormat: Text.PlainText
              color: root.accent
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.Wrap
              topPadding: Style.space(4)
              bottomPadding: Style.space(10)
            }
          }
        }

        Text {
          Layout.fillWidth: true
          text: "Left panel · Right longform · Middle cancel"
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
