import Quickshell
import Quickshell.Wayland
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Settings window: the card from SettingsCard.qml over a dimmed screen.
// Open it with `omarchy-shell shell toggle io.github.vekhyat.glide`
// or `omarchy-shell io.github.vekhyat.glide settings`.
Item {
  id: root

  property var shell: null
  property var manifest: null

  property bool opened: false
  // This plugin's running service (Switcher.qml), handed in by the shell.
  property var service: null

  property var borderSpec: Border.surfaceSpec("menu", "border", Commons.Color.menu.border, Math.max(1, Style.space(2)))

  function open(payloadJson) {
    root.opened = true
    Qt.callLater(function() { keyCatcher.forceActiveFocus() })
  }

  function close() {
    root.opened = false
  }

  function dismiss() {
    root.opened = false
    if (root.shell && typeof root.shell.hide === "function")
      root.shell.hide((root.manifest && root.manifest.id) || "io.github.vekhyat.glide")
  }

  OverlayWindow {
    id: panel
    shown: root.opened
    WlrLayershell.namespace: "glide-settings"

    onContentRevealedChanged: if (contentRevealed) enter.restart()

    ParallelAnimation {
      id: enter
      NumberAnimation { target: frame; property: "opacity"; from: 0; to: 1; duration: Style.duration(180); easing.type: Easing.OutCubic }
      NumberAnimation { target: frame; property: "scale"; from: 0.97; to: 1; duration: Style.duration(180); easing.type: Easing.Bezier; easing.bezierCurve: Style.easeOut }
    }

    Rectangle {
      anchors.fill: parent
      color: Commons.Color.menu.scrim
    }

    MouseArea {
      anchors.fill: parent
      onClicked: root.dismiss()
    }

    BorderSurface {
      id: frame
      anchors.centerIn: parent
      width: Math.min(card.implicitWidth, panel.width - Style.gapsOut * 2)
      height: Math.min(card.implicitHeight, panel.height - Style.gapsOut * 2)
      radius: Style.cornerRadius
      color: Commons.Color.menu.background
      borderSpec: root.borderSpec

      // Swallow clicks so they do not reach the dismiss area behind.
      MouseArea { anchors.fill: parent }

      // Escape closes; Tab walks the rows from here.
      FocusScope {
        id: keyCatcher
        anchors.fill: parent
        focus: true
        Keys.onEscapePressed: root.dismiss()

        // Scrolls only when the screen is shorter than the card.
        Flickable {
          anchors.fill: parent
          contentHeight: card.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          interactive: contentHeight > height

          SettingsCard {
            id: card
            width: parent.width
            twoColumns: panel.width - Style.gapsOut * 2 >= card.wideWidth
            service: root.service
            onCloseRequested: root.dismiss()
          }
        }
      }
    }
  }
}
