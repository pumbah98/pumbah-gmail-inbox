pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io

Item {
  id: root

  property var shell: null
  property var manifest: null

  readonly property string moduleName: "pumbah.gmail"
  readonly property string helperPath: localPath("scripts/gmail.py")
  readonly property string stateFile: runtimeStatePath()

  property var pluginSettings: ({})
  property bool configured: false
  property bool busy: false
  property bool authenticated: false
  property bool initialSyncComplete: false
  property bool notifyNewMail: true
  property int pollIntervalSec: 300
  property int maxMessages: 10
  property string query: "in:inbox is:unread"
  property string clientId: ""
  property string clientSecret: ""
  property string accountEmail: ""
  property string lastError: ""
  property int unreadCount: 0
  property var messages: []
  property var selectedMessage: null
  property string selectedMessageId: ""
  property bool messageLoading: false
  property var lastKnownIds: []

  function localPath(relativePath) {
    return Qt.resolvedUrl(relativePath).toString().replace(/^file:\/\//, "")
  }

  function runtimeStatePath() {
    var stateHome = Quickshell.env("XDG_STATE_HOME")
    if (!stateHome || stateHome === "") {
      var home = Quickshell.env("HOME")
      stateHome = (home && home !== "") ? (home + "/.local/state") : "/tmp"
    }
    return stateHome + "/omarchy/gmail-inbox/state.json"
  }

  function boolValue(value, fallback) {
    if (value === true || value === false) return value
    if (value === undefined || value === null) return fallback
    var text = String(value).toLowerCase()
    return text === "true" || text === "1" || text === "yes" || text === "on"
  }

  function intValue(value, fallback, minimum, maximum) {
    var parsed = parseInt(String(value), 10)
    if (!isFinite(parsed)) parsed = fallback
    return Math.max(minimum, Math.min(maximum, parsed))
  }

  function settingsFromConfig(config) {
    if (!config || !config.bar || !config.bar.layout) return null
    var sections = ["left", "center", "right"]
    for (var s = 0; s < sections.length; s++) {
      var entries = config.bar.layout[sections[s]]
      if (!Array.isArray(entries)) continue
      for (var i = 0; i < entries.length; i++) {
        if (entries[i] && String(entries[i].id || "") === moduleName)
          return entries[i]
      }
    }
    if (Array.isArray(config.plugins)) {
      for (var p = 0; p < config.plugins.length; p++) {
        if (config.plugins[p] && String(config.plugins[p].id || "") === moduleName)
          return config.plugins[p]
      }
    }
    return null
  }

  function shellSettings() {
    return shell ? settingsFromConfig(shell.shellConfig) : null
  }

  function applySettings(settings) {
    var merged = {
      pollIntervalSec: 300,
      maxMessages: 10,
      query: "in:inbox is:unread",
      notifyNewMail: true,
      clientId: "",
      clientSecret: ""
    }
    if (settings) {
      for (var key in settings) {
        if (key !== "id") merged[key] = settings[key]
      }
    }

    pluginSettings = merged
    pollIntervalSec = intValue(merged.pollIntervalSec, 300, 30, 3600)
    maxMessages = intValue(merged.maxMessages, 10, 5, 50)
    query = String(merged.query || "in:inbox is:unread")
    notifyNewMail = boolValue(merged.notifyNewMail, true)
    clientId = String(merged.clientId || "")
    clientSecret = String(merged.clientSecret || "")
    configured = clientId !== ""

    if (timer.running)
      timer.interval = pollIntervalSec * 1000
  }

  function refreshSettings() {
    var found = shellSettings()
    if (found) applySettings(found)
  }

  function runHelper(args, targetProcess) {
    if (!targetProcess) return
    targetProcess.command = ["python3", helperPath].concat(args)
    targetProcess.running = true
  }

  function notify(title, body, urgency) {
    notifyProc.command = [
      "notify-send",
      "-a",
      "Gmail Inbox",
      "-u",
      urgency || "normal",
      title,
      body
    ]
    notifyProc.running = true
  }

  function handleStatus(payload) {
    busy = false
    var parsed = null
    try { parsed = JSON.parse(String(payload || "")) } catch (e) {
      lastError = "Could not parse Gmail status output."
      return
    }

    if (parsed.error) {
      lastError = String(parsed.error)
      authenticated = parsed.authenticated === true
      accountEmail = String(parsed.accountEmail || "")
      unreadCount = parsed.unreadCount ? Number(parsed.unreadCount) : 0
      messages = Array.isArray(parsed.messages) ? parsed.messages : []
      return
    }

    lastError = ""
    authenticated = parsed.authenticated === true
    accountEmail = String(parsed.accountEmail || "")
    unreadCount = parsed.unreadCount ? Number(parsed.unreadCount) : 0
    messages = Array.isArray(parsed.messages) ? parsed.messages : []

    var ids = Array.isArray(parsed.messageIds) ? parsed.messageIds : []
    if (initialSyncComplete && notifyNewMail) {
      var newIds = Array.isArray(parsed.newIds) ? parsed.newIds : []
      if (newIds.length > 0) {
        var sample = []
        for (var i = 0; i < messages.length && sample.length < 3; i++) {
          if (newIds.indexOf(messages[i].id) >= 0) {
            var label = String(messages[i].from || messages[i].subject || "New mail")
            sample.push(label)
          }
        }
        notify("New Gmail mail", sample.length > 0
          ? sample.join(" · ")
          : (String(newIds.length) + " new message(s)"), "normal")
      }
    }

    if (!initialSyncComplete) initialSyncComplete = true
    lastKnownIds = ids
  }

  function handleMessage(payload) {
    messageLoading = false
    var parsed = null
    try { parsed = JSON.parse(String(payload || "")) } catch (e) {
      lastError = "Could not parse message output."
      return
    }
    if (parsed.error) {
      lastError = String(parsed.error)
      return
    }
    lastError = ""
    selectedMessage = parsed
  }

  function handleAction(payload) {
    var parsed = null
    try { parsed = JSON.parse(String(payload || "")) } catch (e) { parsed = null }
    if (parsed && parsed.error) lastError = String(parsed.error)
    else lastError = ""
    busy = false
    Qt.callLater(refresh)
  }

  function refresh() {
    if (busy) return
    busy = true
    runHelper([
      "status",
      "--state-file", stateFile,
      "--client-id", clientId,
      "--client-secret", clientSecret,
      "--query", query,
      "--max-messages", String(maxMessages)
    ], statusProc)
  }

  function login() {
    if (busy) return
    busy = true
    runHelper([
      "login",
      "--state-file", stateFile,
      "--client-id", clientId,
      "--client-secret", clientSecret
    ], actionProc)
  }

  function logout() {
    if (busy) return
    busy = true
    runHelper([
      "logout",
      "--state-file", stateFile
    ], actionProc)
    authenticated = false
    accountEmail = ""
    unreadCount = 0
    messages = []
    selectedMessage = null
    selectedMessageId = ""
  }

  function selectMessage(messageId) {
    var id = String(messageId || "")
    if (id === "") return
    if (selectedMessageId === id && selectedMessage) return
    selectedMessageId = id
    messageLoading = true
    runHelper([
      "message",
      "--state-file", stateFile,
      "--client-id", clientId,
      "--client-secret", clientSecret,
      "--message-id", id
    ], messageProc)
  }

  function markRead(messageId) {
    var id = String(messageId || "")
    if (id === "") return
    busy = true
    runHelper([
      "mark-read",
      "--state-file", stateFile,
      "--client-id", clientId,
      "--client-secret", clientSecret,
      "--message-id", id
    ], actionProc)
  }

  function openInbox() {
    Qt.openUrlExternally("https://mail.google.com/mail/u/0/#inbox")
  }

  function openSelectedInBrowser() {
    if (!selectedMessage) return
    var threadId = String(selectedMessage.threadId || "")
    if (threadId === "") {
      openInbox()
      return
    }
    Qt.openUrlExternally("https://mail.google.com/mail/u/0/#all/" + encodeURIComponent(threadId))
  }

  function summaryText() {
    if (!authenticated) return "Sign in to Gmail"
    if (unreadCount <= 0) return "Inbox is clear"
    if (!messages.length) return unreadCount + " unread"
    var first = messages[0]
    return unreadCount + " unread · " + String(first.from || first.subject || "New mail")
  }

  onShellChanged: refreshSettings()
  onAuthenticatedChanged: {
    if (authenticated && !initialSyncComplete) Qt.callLater(refresh)
  }
  onPollIntervalSecChanged: timer.interval = pollIntervalSec * 1000

  Component.onCompleted: {
    refreshSettings()
    timer.interval = pollIntervalSec * 1000
    timer.running = true
    Qt.callLater(refresh)
  }

  Timer {
    id: timer
    interval: root.pollIntervalSec * 1000
    running: true
    repeat: true
    onTriggered: root.refresh()
  }

  Process {
    id: statusProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleStatus(text)
    }
  }

  Process {
    id: messageProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleMessage(text)
    }
  }

  Process {
    id: actionProc
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.handleAction(text)
    }
  }

  Process { id: notifyProc }

  FileView {
    id: shellConfigProbe
    path: root.shell ? root.shell.userConfigPath : ""
    preload: false
    blockLoading: true
    blockAllReads: true
    watchChanges: true
    printErrors: false
    onLoaded: root.refreshSettings()
    onFileChanged: reload()
  }
}
