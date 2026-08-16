import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "pumbah.gmail"

  readonly property var gmail: bar && bar.shell && typeof bar.shell.serviceFor === "function"
    ? bar.shell.serviceFor(moduleName) : null
  readonly property bool hasMailService: gmail !== null && gmail !== undefined
  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color accent: bar ? bar.urgent : Color.accent
  readonly property color muted: Qt.darker(foreground, 1.45)
  readonly property string icon: "✉"
  readonly property string badge: gmail && gmail.unreadCount > 0 ? String(gmail.unreadCount) : ""
  readonly property string tooltipText: gmail ? gmail.summaryText() : "Gmail Inbox"

  readonly property bool opened: panelLoader.item ? panelLoader.item.opened === true : false

  function injectPanel() {
    var target = panelLoader.item
    if (!target) return
    if ("bar" in target) target.bar = root.bar
    if ("gmailService" in target) target.gmailService = root.gmail
    if ("hostWidget" in target) target.hostWidget = root
    if ("settings" in target) target.settings = root.settings
    if ("anchorItem" in target) target.anchorItem = button
  }

  function open() {
    if (panelLoader.item) panelLoader.item.open()
  }

  function close() {
    if (panelLoader.item) panelLoader.item.close()
  }

  function togglePanel() {
    if (panelLoader.item) panelLoader.item.toggle()
  }

  function refresh() {
    if (gmail && typeof gmail.refresh === "function") gmail.refresh()
  }

  function login() {
    if (gmail && typeof gmail.login === "function") gmail.login()
  }

  function logout() {
    if (gmail && typeof gmail.logout === "function") gmail.logout()
  }

  function markSelectedRead() {
    if (gmail && gmail.selectedMessageId) gmail.markRead(gmail.selectedMessageId)
  }

  function openInbox() {
    if (gmail && typeof gmail.openInbox === "function") gmail.openInbox()
  }

  function openSelectedInBrowser() {
    if (gmail && typeof gmail.openSelectedInBrowser === "function") gmail.openSelectedInBrowser()
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  onBarChanged: injectPanel()
  onSettingsChanged: injectPanel()

  Loader {
    id: panelLoader
    active: true
    source: Qt.resolvedUrl("Panel.qml")
    visible: false
    onLoaded: {
      root.injectPanel()
      Qt.callLater(root.injectPanel)
    }
  }

  IpcHandler {
    target: "pumbah.gmail"

    function refresh(): void { root.refresh() }
    function login(): void { root.login() }
    function logout(): void { root.logout() }
    function open(): void { root.open() }
    function close(): void { root.close() }
    function show(): void { root.open() }
    function hide(): void { root.close() }
    function toggle(): void { root.togglePanel() }
    function openInbox(): void { root.openInbox() }
    function openSelectedInBrowser(): void { root.openSelectedInBrowser() }
    function markSelectedRead(): void { root.markSelectedRead() }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.badge === "" ? root.icon : (root.icon + " " + root.badge)
    hasVisualContent: text !== ""
    fixedWidth: root.bar && root.bar.vertical ? -1 : Style.space(28)
    fixedHeight: root.bar && root.bar.vertical ? Style.space(26) : -1
    horizontalMargin: 7
    verticalPadding: 7
    foreground: !root.gmail || !root.gmail.authenticated ? root.muted : (root.gmail.unreadCount > 0 ? root.accent : root.foreground)
    tooltipText: root.tooltipText

    onPressed: function(button) {
      if (button === Qt.RightButton) {
        if (!root.gmail || !root.gmail.authenticated) root.login()
        else root.refresh()
      } else if (button === Qt.MiddleButton) {
        root.openInbox()
      } else {
        root.togglePanel()
      }
    }
  }
}
