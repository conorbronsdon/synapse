import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick
import QtQuick.Controls
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The box is only the UI. Every check, send and outbox decision belongs to the
// synapse binary. This file runs it, feeds it the text on stdin, and shows
// what its JSON lines say.
Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string binary: Quickshell.env("HOME") + "/.local/bin/synapse"

  property bool opened: false
  // The file chooser is a normal window. It would sit under this overlay and
  // its keyboard grab, so the overlay hides while the chooser is up.
  property bool picking: false

  // idle | sending | queued | saved | failed
  // saved: not sent, but in the outbox. Sending it again would make a copy.
  property string state: "idle"
  property string notice: ""
  property bool noticeIsError: false
  property bool configOk: false

  // The default inbox, as the config check reports it.
  property string inbox: ""

  property string filePath: ""
  property string fileLabel: ""
  // Attachment from open()'s payload, checked once the config check is done.
  property string prefillFile: ""
  // What was pasted and what was left out. Apart from notice, which every check clears.
  property string note: ""

  readonly property bool busy: root.state === "sending" || root.state === "queued" || root.state === "saved"
  // Not while a file is being checked, or the message would go without it.
  readonly property bool canSend: root.configOk && !root.busy
    && root.prefillFile === "" && !fileCheck.running
    && (root.filePath !== "" || editor.text.trim() !== "")

  property string fontFamily: Style.font.menuFamily
  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color accent: Commons.Color.menu.selectedText
  property color fieldBackground: Commons.Color.menu.selectedBackground
  property color errorColor: Commons.Color.urgent
  property color scrim: Commons.Color.menu.scrim
  property var borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))

  // payloadJson is "{}" or {"text": "...", "file": "/absolute/path", "note": "..."},
  // all optional (synapse popup --text-file --attach; note comes from a capture).
  function open(payloadJson) {
    // Never drop a message that is on its way out.
    if (root.opened && root.state === "sending") return
    var payload = root.parsePayload(payloadJson)
    queuedTimer.stop()
    root.opened = true
    root.picking = false
    root.state = "idle"
    root.notice = ""
    root.noticeIsError = false
    root.filePath = ""
    root.fileLabel = ""
    root.prefillFile = payload.file
    root.note = payload.note
    editor.text = payload.text
    editor.cursorPosition = editor.length
    root.configOk = false
    // Stays up only if the check never starts (binary missing): a Process that
    // fails to start never reports an exit.
    root.say("synapse is not installed at " + root.binary, true)
    configCheck.running = true
    Qt.callLater(function() { editor.forceActiveFocus() })
  }

  function parsePayload(payloadJson) {
    var given = null
    try {
      given = JSON.parse(payloadJson || "{}")
    } catch (e) {
      console.warn("synapse: ignoring a bad payload:", e)
    }
    return {
      text: given && typeof given.text === "string" ? given.text : "",
      file: given && typeof given.file === "string" ? given.file : "",
      note: given && typeof given.note === "string" ? given.note : ""
    }
  }

  // The shell calls this from hide(), so it must not call hide() itself.
  function close() {
    if (root.state === "sending") return
    root.opened = false
    root.picking = false
    queuedTimer.stop()
  }

  function dismiss() {
    if (root.state === "sending") return
    root.close()
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "local.synapse")
  }

  function toggle() {
    if (root.opened) root.dismiss()
    else root.open("{}")
  }

  function say(text, isError) {
    root.notice = text
    root.noticeIsError = !!isError
  }

  // The last JSON line is the outcome. Earlier ones are outbox retries.
  function outcome(out) {
    var lines = String(out || "").trim().split("\n")
    try {
      var last = JSON.parse(lines[lines.length - 1])
      if (last && typeof last === "object") return last
    } catch (e) {}
    return { event: "", reason: "synapse gave no usable answer." }
  }

  function humanSize(bytes) {
    if (bytes < 1024) return bytes + " B"
    if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " KiB"
    return (bytes / 1024 / 1024).toFixed(1) + " MiB"
  }

  function pickFile() {
    if (root.busy) return
    root.picking = true
    picker.running = true
  }

  function pasteFromClipboard() {
    if (root.busy || paster.running) return
    paster.running = true
  }

  function checkFile(path) {
    fileCheck.candidate = path
    fileCheck.command = [root.binary, "check", "--file", path]
    fileCheck.running = true
  }

  function send() {
    if (!root.canSend) return
    root.state = "sending"
    root.say("Sending…", false)
    sender.command = [root.binary, "send"].concat(root.filePath !== "" ? ["--file", root.filePath] : [])
    sender.stdinEnabled = true
    sender.running = true
  }

  Process {
    id: configCheck
    command: [root.binary, "check"]
    stdout: StdioCollector { id: configOut; waitForEnd: true }
    onExited: function(exitCode) {
      var result = root.outcome(configOut.text)
      root.configOk = exitCode === 0
      root.inbox = result.inbox || ""
      root.say(exitCode === 0 ? "" : result.reason, exitCode !== 0)
      // After the config result, so that can't wipe a rejected file's reason.
      if (root.prefillFile !== "") {
        var file = root.prefillFile
        root.prefillFile = ""
        root.checkFile(file)
      }
    }
  }

  Process {
    id: picker
    command: ["omarchy-file-select", "--title", "Attach a file"]
    stdout: StdioCollector { id: pickerOut; waitForEnd: true }
    onExited: function(exitCode) {
      root.picking = false
      Qt.callLater(function() { editor.forceActiveFocus() })
      var path = String(pickerOut.text || "").trim().split("\n")[0]
      if (exitCode !== 0 || path === "") return
      root.note = ""
      root.checkFile(path)
    }
  }

  Process {
    id: paster
    command: [root.binary, "paste"]
    stdout: StdioCollector { id: pasterOut; waitForEnd: true }
    onExited: function(exitCode) {
      var result = root.outcome(pasterOut.text)
      if (exitCode === 0 && result.path) {
        root.note = result.note || ""
        root.checkFile(result.path)
      } else if (result.kind === "no_file") editor.paste() // behave like a normal paste
      else root.say(result.reason, true)
    }
  }

  Process {
    id: fileCheck
    property string candidate: ""
    stdout: StdioCollector { id: fileCheckOut; waitForEnd: true }
    onExited: function(exitCode) {
      var result = root.outcome(fileCheckOut.text)
      var ok = exitCode === 0
      root.filePath = ok ? fileCheck.candidate : ""
      root.fileLabel = ok ? result.name + " · " + root.humanSize(result.size) : ""
      root.say(ok ? "" : result.reason, !ok)
    }
  }

  Process {
    id: sender
    stdinEnabled: true
    stdout: StdioCollector { id: sendOut; waitForEnd: true }
    onStarted: {
      sender.write(editor.text)
      sender.stdinEnabled = false // the end of the text
    }
    onExited: function(exitCode) {
      var result = root.outcome(sendOut.text)
      if (exitCode === 0) {
        root.state = "queued"
        root.say("Queued for " + result.inbox + ".", false)
        queuedTimer.restart()
      } else if (result.event === "saved") {
        root.state = "saved"
        root.say(result.reason + (result.auto_retry
          ? " Saved. It goes out with your next message."
          : " Saved. Send it with: synapse resend"), true)
      } else {
        root.state = "failed"
        root.say(result.reason, true)
        Qt.callLater(function() { editor.forceActiveFocus() })
      }
    }
  }

  Timer {
    id: queuedTimer
    interval: 1500
    onTriggered: root.dismiss()
  }

  OverlayWindow {
    id: panel
    shown: root.opened && !root.picking
    WlrLayershell.namespace: "synapse"

    Rectangle { anchors.fill: parent; color: root.scrim }
    MouseArea { anchors.fill: parent; onClicked: root.dismiss() }

    BorderSurface {
      id: card
      width: Math.min(Style.space(460), panel.width - Style.gapsOut * 2)
      height: column.implicitHeight + card.contentTopInset + card.contentBottomInset
      radius: Style.cornerRadius
      anchors.centerIn: parent
      color: root.background
      borderSpec: root.borderSpec
      padding: Style.spacing.panelPadding

      MouseArea { anchors.fill: parent; onClicked: editor.forceActiveFocus() }

      Column {
        id: column
        anchors.top: parent.top
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.topMargin: card.contentTopInset
        anchors.leftMargin: card.contentLeftInset
        anchors.rightMargin: card.contentRightInset
        spacing: Style.space(10)

        Text {
          text: root.inbox ? "Send to " + root.inbox : "Synapse"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Rectangle {
          width: parent.width
          height: Style.space(140)
          color: root.fieldBackground
          radius: Style.cornerRadius

          ScrollView {
            anchors.fill: parent
            anchors.margins: Style.space(8)
            clip: true

            TextArea {
              id: editor
              wrapMode: TextEdit.Wrap
              color: root.foreground
              selectionColor: root.accent
              selectedTextColor: root.background
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              placeholderText: root.filePath ? "Caption (optional)" : "Message"
              placeholderTextColor: Qt.alpha(root.foreground, 0.45)
              readOnly: root.busy
              background: null
              focus: true

              Keys.priority: Keys.BeforeItem
              Keys.onPressed: function(event) {
                if (event.key === Qt.Key_Escape) {
                  root.dismiss()
                  event.accepted = true
                } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter)
                           && (event.modifiers & Qt.ControlModifier)) {
                  root.send()
                  event.accepted = true
                } else if (event.key === Qt.Key_O && (event.modifiers & Qt.ControlModifier)) {
                  root.pickFile()
                  event.accepted = true
                } else if ((event.key === Qt.Key_V && (event.modifiers & Qt.ControlModifier)
                            && !(event.modifiers & Qt.ShiftModifier))
                           || (event.key === Qt.Key_Insert && (event.modifiers & Qt.ShiftModifier))) {
                  // Text pastes as usual, once the binary says that is what it is.
                  // Anything else on the clipboard becomes the attachment.
                  root.pasteFromClipboard()
                  event.accepted = true
                }
              }
            }
          }
        }

        Text {
          width: parent.width
          visible: root.note !== ""
          text: root.note
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: Qt.alpha(root.foreground, 0.7)
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Text {
          width: parent.width
          visible: root.notice !== ""
          text: root.notice
          textFormat: Text.PlainText
          wrapMode: Text.Wrap
          color: root.noticeIsError ? root.errorColor : root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.bodySmall
        }

        Item {
          width: parent.width
          height: attachButton.height

          PopupButton {
            id: attachButton
            anchors.left: parent.left
            width: Math.min(implicitWidth, parent.width - sendButton.width - cancelButton.width - Style.space(20))
            label: root.fileLabel ? "📎 " + root.fileLabel : "📎 No file"
            enabled: !root.busy
            onClicked: root.pickFile()
          }

          PopupButton {
            id: cancelButton
            anchors.right: sendButton.left
            anchors.rightMargin: Style.space(8)
            label: root.state === "saved" ? "Close" : "Cancel"
            enabled: root.state !== "sending"
            onClicked: root.dismiss()
          }

          PopupButton {
            id: sendButton
            anchors.right: parent.right
            label: root.state === "sending" ? "Sending…" : "Send  ⌃⏎"
            primary: true
            enabled: root.canSend
            onClicked: root.send()
          }
        }
      }
    }
  }

  component PopupButton: Rectangle {
    id: button
    property string label: ""
    property bool primary: false
    signal clicked()

    implicitWidth: buttonText.implicitWidth + Style.space(24)
    height: buttonText.implicitHeight + Style.space(12)
    radius: Style.cornerRadius
    opacity: enabled ? 1 : 0.4
    color: primary ? Qt.alpha(root.accent, mouse.containsMouse && enabled ? 0.35 : 0.22)
                   : (mouse.containsMouse && enabled ? root.fieldBackground : "transparent")
    border.width: 1
    border.color: Qt.alpha(root.foreground, 0.25)

    Text {
      id: buttonText
      anchors.centerIn: parent
      width: Math.min(implicitWidth, button.width - Style.space(16))
      elide: Text.ElideMiddle
      text: button.label
      color: root.foreground
      font.family: root.fontFamily
      font.pixelSize: Style.font.body
    }

    MouseArea {
      id: mouse
      anchors.fill: parent
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: if (button.enabled) button.clicked()
    }
  }
}
