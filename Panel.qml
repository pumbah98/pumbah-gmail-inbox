pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.Commons
import qs.Ui

Panel {
  id: root

  moduleName: "pumbah.gmail"
  ipcTarget: ""
  manageIpc: false

  property var gmailService: null
  property var hostWidget: null
  property var anchorItem: null
  property var settings: ({})
  readonly property var barIdentity: hostWidget || root

  readonly property color foreground: bar ? bar.foreground : Color.foreground
  readonly property color background: bar ? bar.background : Color.background
  readonly property color accent: bar ? bar.urgent : Color.accent
  readonly property color dim: Qt.darker(foreground, 1.5)
  readonly property string fontFamily: bar ? bar.fontFamily : Style.font.family

  readonly property bool authenticated: gmailService ? gmailService.authenticated === true : false
  readonly property int unreadCount: gmailService ? gmailService.unreadCount : 0
  readonly property string accountEmail: gmailService ? String(gmailService.accountEmail || "") : ""
  readonly property string errorText: gmailService ? String(gmailService.lastError || "") : ""
  readonly property bool busy: gmailService ? gmailService.busy === true : false
  readonly property bool messageLoading: gmailService ? gmailService.messageLoading === true : false
  readonly property var messages: gmailService ? gmailService.messages : []
  readonly property var selectedMessage: gmailService ? gmailService.selectedMessage : null
  readonly property string summary: gmailService ? gmailService.summaryText() : "Gmail Inbox"
  readonly property string selectedBody: selectedMessage ? String(selectedMessage.body || selectedMessage.snippet || "") : ""
  readonly property string selectedSubject: selectedMessage ? String(selectedMessage.subject || "Message") : ""
  readonly property string selectedFrom: selectedMessage ? String(selectedMessage.from || "") : ""
  readonly property string selectedDate: selectedMessage ? String(selectedMessage.date || "") : ""
  readonly property bool configured: root.gmailService ? root.gmailService.configured === true : false

  implicitWidth: Style.space(1200)
  implicitHeight: Style.space(460)

  function open() {
    root.controller.show()
  }

  function close() {
    root.controller.hide()
  }

  function toggle() {
    if (root.opened) root.close()
    else root.open()
  }

  function refresh() {
    if (gmailService && typeof gmailService.refresh === "function") gmailService.refresh()
  }

  function login() {
    if (gmailService && typeof gmailService.login === "function") gmailService.login()
  }

  function logout() {
    if (gmailService && typeof gmailService.logout === "function") gmailService.logout()
  }

  function openInbox() {
    if (gmailService && typeof gmailService.openInbox === "function") gmailService.openInbox()
  }

  function openSelectedInBrowser() {
    if (gmailService && typeof gmailService.openSelectedInBrowser === "function") gmailService.openSelectedInBrowser()
  }

  function markSelectedRead() {
    if (gmailService && gmailService.selectedMessageId)
      gmailService.markRead(gmailService.selectedMessageId)
  }

  function selectMessage(message) {
    if (!gmailService || !message) return
    gmailService.selectMessage(message.id)
  }

  function syncCredentialFields() {
    emailField.text = String(settings.email || "")
    passwordField.text = String(settings.appPassword || "")
  }

  function saveCredentials() {
    if (!root.bar || !root.bar.shell || typeof root.bar.shell.updateEntryInline !== "function") {
      if (gmailService) gmailService.lastError = "Could not save Gmail settings."
      return
    }
    var next = {}
    for (var key in settings) if (key !== "id") next[key] = settings[key]
    next.email = String(emailField.text || "").trim()
    next.appPassword = String(passwordField.text || "").trim()
    root.bar.shell.updateEntryInline(root.moduleName, next)
    Qt.callLater(function() { root.refresh() })
  }

  onOpenedChanged: {
    if (opened && gmailService && gmailService.messages && gmailService.messages.length > 0
        && (!gmailService.selectedMessageId || gmailService.selectedMessageId === "")) {
      gmailService.selectMessage(gmailService.messages[0].id)
    }
  }

  onGmailServiceChanged: {
    syncCredentialFields()
    if (opened && gmailService && gmailService.messages && gmailService.messages.length > 0
        && (!gmailService.selectedMessageId || gmailService.selectedMessageId === "")) {
      gmailService.selectMessage(gmailService.messages[0].id)
    }
  }

  onSettingsChanged: syncCredentialFields()

  TextField { id: emailField; visible: false }
  TextField { id: passwordField; visible: false; password: true }

  KeyboardPanel {
    id: panel
    anchorItem: root.anchorItem
    owner: root.barIdentity
    bar: root.bar
    open: root.opened
    centerOnBar: true
    contentWidth: root.bar && root.bar.width > 0
      ? Math.min(root.implicitWidth, root.bar.width - Style.space(20))
      : root.implicitWidth
    contentHeight: root.implicitHeight

    ColumnLayout {
      anchors.fill: parent
      spacing: Style.spacing.md

    RowLayout {
      Layout.fillWidth: true
      spacing: Style.spacing.md

      ColumnLayout {
        Layout.fillWidth: true
        spacing: 2

        Text {
          text: "Gmail Inbox"
          color: root.foreground
          font.family: root.fontFamily
          font.pixelSize: Style.font.title
          font.bold: true
        }

        Text {
          text: root.authenticated
            ? (root.accountEmail !== "" ? root.accountEmail : "Connected")
            : "Not signed in"
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.body
        }
      }

      Item { Layout.fillWidth: true }

      Button {
        text: "Refresh"
        enabled: !root.busy
        onClicked: root.refresh()
      }

      Button {
        text: root.authenticated ? "Logout" : "Login"
        enabled: root.authenticated || !root.busy
        onClicked: root.authenticated ? root.logout() : root.login()
        MouseArea {
          anchors.fill: parent
          enabled: root.authenticated || !root.busy
          onClicked: root.authenticated ? root.logout() : root.login()
        }
      }

      Button {
        text: "Open Gmail"
        onClicked: root.openInbox()
      }
    }

    Frame {
      Layout.fillWidth: true
      visible: !root.configured

      ColumnLayout {
        anchors.fill: parent
        spacing: Style.spacing.sm

        Text {
          text: "First setup: use a Gmail app password (not your normal password)."
          color: root.dim
          font.family: root.fontFamily
          font.pixelSize: Style.font.caption
          wrapMode: Text.WordWrap
        }

        RowLayout {
          Layout.fillWidth: true
          TextField {
            id: visibleEmailField
            Layout.fillWidth: true
            text: emailField.text
            placeholderText: "Gmail address"
            foreground: root.foreground
            font.family: root.fontFamily
            onTextChanged: emailField.text = text
          }
          TextField {
            id: visiblePasswordField
            Layout.fillWidth: true
            text: passwordField.text
            password: true
            placeholderText: "App password"
            foreground: root.foreground
            font.family: root.fontFamily
            onTextChanged: passwordField.text = text
          }
          Button {
            text: "Save"
            onClicked: root.saveCredentials()
            MouseArea {
              anchors.fill: parent
              onClicked: root.saveCredentials()
            }
          }
        }
      }
    }

    Rectangle {
      Layout.fillWidth: true
      Layout.preferredHeight: 1
      color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.15)
    }

    RowLayout {
      Layout.fillWidth: true
      Layout.fillHeight: true
      spacing: Style.spacing.md

      Frame {
        Layout.preferredWidth: Style.space(340)
        Layout.fillHeight: true

        ColumnLayout {
          anchors.fill: parent
          spacing: Style.spacing.sm

          Text {
            text: "Inbox"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            font.bold: true
          }

          ScrollView {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            Column {
              width: parent.width
              spacing: Style.spacing.sm

              Repeater {
                model: root.messages

                delegate: Rectangle {
                  required property var modelData
                  property bool hovered: false
                  width: parent.width
                  height: Style.space(52)
                  radius: Style.cornerRadius
                  color: root.selectedMessageId === String(modelData.id || "")
                    ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.16)
                    : (hovered ? Qt.rgba(root.accent.r, root.accent.g, root.accent.b, 0.10) : "transparent")

                  Column {
                    anchors.fill: parent
                    anchors.margins: Style.spacing.sm
                    spacing: 2

                    Text {
                      width: parent.width
                      text: modelData.from || "Unknown sender"
                      color: root.foreground
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.body
                      elide: Text.ElideRight
                    }

                    Text {
                      width: parent.width
                      text: modelData.subject || "(no subject)"
                      color: root.dim
                      font.family: root.fontFamily
                      font.pixelSize: Style.font.caption
                      elide: Text.ElideRight
                    }
                  }

                  MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    onEntered: parent.hovered = true
                    onExited: parent.hovered = false
                    onClicked: root.selectMessage(modelData)
                    onDoubleClicked: root.openSelectedInBrowser()
                  }

                }
              }

              Text {
                visible: root.messages.length === 0 && root.authenticated
                text: root.busy ? "Loading..." : "No messages matched your query."
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
              }

              Text {
                visible: !root.authenticated
                text: "Configure your Gmail address and app password, then sign in."
                color: root.dim
                font.family: root.fontFamily
                font.pixelSize: Style.font.body
                wrapMode: Text.WordWrap
              }
            }
          }
        }
      }

      Frame {
        Layout.fillWidth: true
        Layout.fillHeight: true

        ColumnLayout {
          anchors.fill: parent
          spacing: Style.spacing.sm

          Text {
            Layout.fillWidth: true
            text: root.selectedSubject !== "" ? root.selectedSubject : "Select a message"
            color: root.foreground
            font.family: root.fontFamily
            font.pixelSize: Style.font.title
            font.bold: true
            wrapMode: Text.WordWrap
            maximumLineCount: 1
            elide: Text.ElideRight
          }

          Text {
            Layout.fillWidth: true
            visible: root.selectedFrom !== ""
            text: root.selectedFrom
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.body
            wrapMode: Text.WordWrap
            maximumLineCount: 1
            elide: Text.ElideRight
          }

          Text {
            Layout.fillWidth: true
            visible: root.selectedDate !== ""
            text: root.selectedDate
            color: root.dim
            font.family: root.fontFamily
            font.pixelSize: Style.font.caption
          }

          Rectangle {
            Layout.fillWidth: true
            Layout.preferredHeight: 1
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.15)
          }

          ScrollView {
            id: bodyScroll
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            contentWidth: availableWidth
            ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
            ScrollBar.vertical.policy: ScrollBar.AsNeeded

            Text {
              id: bodyText
              width: bodyScroll.availableWidth
              text: root.messageLoading ? "Loading message..." : root.selectedBody
              color: root.foreground
              font.family: root.fontFamily
              font.pixelSize: Style.font.body
              wrapMode: Text.WrapAtWordBoundaryOrAnywhere
              textFormat: Text.PlainText
              clip: true
            }
          }

          RowLayout {
            Layout.fillWidth: true

            Text {
              Layout.fillWidth: true
              text: root.errorText
              color: "#ef4444"
              font.family: root.fontFamily
              font.pixelSize: Style.font.caption
              wrapMode: Text.WordWrap
            }

            Button {
              text: "Open"
              enabled: root.selectedBody !== ""
              onClicked: root.openSelectedInBrowser()
            }

            Button {
              text: "Mark read"
              enabled: root.gmailService && root.gmailService.selectedMessageId !== ""
              onClicked: root.markSelectedRead()
            }
          }
        }
      }
    }
    }
  }
}
