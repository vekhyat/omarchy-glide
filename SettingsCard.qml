import Quickshell
import Quickshell.Io
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// The settings card: grouped rows, each a label and hint on the left and its
// control on the right. Reads and changes the settings held by the plugin's
// service (Switcher.qml), which applies them at once and saves them. Hosted
// by Settings.qml, and kept free of the layer window so it can be rendered
// on its own.
Item {
  id: root

  // This plugin's running service (Switcher.qml).
  property var service: null
  readonly property var settings: root.service ? root.service.settings : ({})
  readonly property bool swipeOn: !!root.settings.swipeEnabled

  signal closeRequested()

  property color background: Commons.Color.menu.background
  property color foreground: Commons.Color.menu.text
  property color accent: Commons.Color.accent
  property color muted: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.6)
  property color faint: Qt.rgba(foreground.r, foreground.g, foreground.b, 0.08)
  property string fontFamily: Style.font.menuFamily
  readonly property int cornerRadius: Style.cornerRadius
  readonly property int pad: Style.spacing.panelPadding
  readonly property int rowPadX: Style.spacing.rowPaddingX
  readonly property int rowPadY: Style.space(12)

  // Two columns side by side once the host has this much width.
  readonly property int narrowWidth: Style.space(540)
  readonly property int wideWidth: Style.space(1040)
  property bool twoColumns: false
  implicitWidth: twoColumns ? wideWidth : narrowWidth
  implicitHeight: content.implicitHeight + root.pad * 2

  Commons.Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  function set(key, value) {
    if (root.service) root.service.setSetting(key, value)
  }

  // Before the catalog loads, t() returns the key, which has no %1 to fill.
  function withNumber(key, value) {
    var text = strings.t(key)
    var number = Commons.I18n.formatNumber(value, 0)
    return text.indexOf("%1") >= 0 ? text.arg(number) : number
  }

  readonly property string status: root.service ? root.service.readerStatus : ""
  readonly property color statusColor: {
    if (root.status === "reading") return root.accent
    if (root.status === "off" || root.status === "starting" || root.status === "") return root.muted
    return Commons.Color.warning
  }

  // Whether the user's Hyprland bindings send Alt+Tab here.
  readonly property bool altTabBound: root.service ? root.service.altTabBound : false
  readonly property bool altTabFailed: !!root.service && root.service.fixError !== ""
    && root.service.fixErrorWhat === "alttab"

  readonly property string fixing: root.service ? root.service.fixing : ""
  readonly property var conflicts: root.service ? root.service.conflicts : []

  function conflictText() {
    if (root.conflicts.length === 0) return ""
    var c = root.conflicts[0]
    var file = String(c.file).replace(Quickshell.env("HOME"), "~")
    return strings.t("setup.gesture.hint").arg(file).arg(Commons.I18n.formatNumber(c.line, 0))
  }

  component PlainText: Text {
    textFormat: Text.PlainText
    color: root.foreground
    font.family: root.fontFamily
    font.pixelSize: Style.font.body
    wrapMode: Text.WordWrap
  }

  component SectionTitle: PlainText {
    color: root.muted
    font.pixelSize: Style.font.caption
    font.bold: true
    font.capitalization: Font.AllUppercase
    font.letterSpacing: 0.6
    leftPadding: root.rowPadX
    topPadding: Style.space(6)
  }

  // A rounded box of rows, divided by hairlines.
  component Group: Rectangle {
    default property alias rows: groupColumn.data
    width: parent.width
    height: groupColumn.implicitHeight
    radius: root.cornerRadius
    color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.035)
    border.width: Style.spacing.hairline
    border.color: root.faint

    Column {
      id: groupColumn
      width: parent.width
    }
  }

  component Divider: Rectangle {
    x: root.rowPadX
    width: parent.width - root.rowPadX * 2
    height: Style.spacing.hairline
    color: root.faint
  }

  // Label and hint on the left, the control (the row's children) on the
  // right. A clickable row toggles from anywhere on it, and from Space or
  // Enter when Tab reaches it.
  component Row_: FocusScope {
    id: row
    property string label: ""
    property string hint: ""
    property bool clickable: false
    default property alias trailing: trailingSlot.data
    signal activated()

    width: parent.width
    height: Math.max(texts.implicitHeight, trailingSlot.childrenRect.height) + root.rowPadY * 2
    activeFocusOnTab: clickable && enabled
    opacity: enabled ? 1 : 0.4
    Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

    Keys.onSpacePressed: if (row.clickable) row.activated()
    Keys.onReturnPressed: if (row.clickable) row.activated()

    Rectangle {
      anchors.fill: parent
      anchors.margins: Style.spacing.hairline
      radius: Math.max(0, root.cornerRadius - 1)
      visible: row.clickable && (hover.containsMouse || row.activeFocus)
      color: root.faint
    }

    Column {
      id: texts
      x: root.rowPadX
      anchors.verticalCenter: parent.verticalCenter
      width: parent.width - root.rowPadX * 3 - trailingSlot.childrenRect.width
      spacing: Style.spacing.labelGap

      PlainText {
        width: parent.width
        text: row.label
        font.pixelSize: Style.font.subtitle
      }
      PlainText {
        width: parent.width
        visible: row.hint !== ""
        text: row.hint
        color: root.muted
        font.pixelSize: Style.font.caption
      }
    }

    Item {
      id: trailingSlot
      anchors.right: parent.right
      anchors.rightMargin: root.rowPadX
      anchors.verticalCenter: parent.verticalCenter
      width: childrenRect.width
      height: childrenRect.height
    }

    MouseArea {
      id: hover
      anchors.fill: parent
      enabled: row.clickable
      hoverEnabled: true
      cursorShape: Qt.PointingHandCursor
      onClicked: row.activated()
    }
  }

  component SwitchRow: Row_ {
    id: switchRow
    property bool checked: false
    clickable: true
    ToggleSwitch {
      checked: switchRow.checked
      interactive: false
      foreground: root.foreground
      accent: root.accent
    }
  }

  component Choice: ButtonGroup {
    foreground: root.foreground
    background: root.background
    accent: root.accent
    fontFamily: root.fontFamily
  }

  // Label and value on one line, the slider full width beneath, the hint
  // under it.
  component SliderRow: Item {
    id: sliderRow
    property string label: ""
    property string valueText: ""
    property string hint: ""
    property real value: 0
    property real minimum: 0
    property real maximum: 1
    property real stepSize: 1
    signal moved(real value)

    width: parent.width
    height: sliderColumn.implicitHeight + root.rowPadY * 2
    opacity: enabled ? 1 : 0.4
    Behavior on opacity { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

    Column {
      id: sliderColumn
      x: root.rowPadX
      y: root.rowPadY
      width: parent.width - root.rowPadX * 2
      spacing: Style.spacing.md

      Item {
        width: parent.width
        height: Math.max(sliderLabel.implicitHeight, sliderValue.implicitHeight)
        PlainText {
          id: sliderLabel
          width: parent.width - sliderValue.implicitWidth - Style.spacing.lg
          text: sliderRow.label
          font.pixelSize: Style.font.subtitle
        }
        PlainText {
          id: sliderValue
          anchors.right: parent.right
          text: sliderRow.valueText
          color: root.accent
          font.pixelSize: Style.font.subtitle
          wrapMode: Text.NoWrap
        }
      }

      PanelSlider {
        width: parent.width
        height: Style.space(22)
        value: sliderRow.value
        minimum: sliderRow.minimum
        maximum: sliderRow.maximum
        step: sliderRow.stepSize
        integer: true
        trackColor: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.15)
        fillColor: root.accent
        knobColor: root.foreground
        onMoved: function(v) { sliderRow.moved(v) }
      }

      PlainText {
        width: parent.width
        visible: sliderRow.hint !== ""
        text: sliderRow.hint
        color: root.muted
        font.pixelSize: Style.font.caption
      }
    }
  }

  // Three made-up windows (full screen, half width, a small floating one) at
  // the chosen preview size, scaled down to fit the card, to show how the
  // previews keep the windows' sizes.
  component PreviewSample: Item {
    id: sample
    property real previewHeight: 170
    readonly property real k: 0.24
    readonly property real full: previewHeight * k
    readonly property var shapes: [[1.6, 1], [0.8, 1], [0.55, 0.5]]

    width: parent.width
    // Room for the largest size, so the card does not jump while dragging.
    height: Style.space(360) * k + root.rowPadY

    Row {
      anchors.horizontalCenter: parent.horizontalCenter
      y: (parent.height - root.rowPadY - height) / 2
      spacing: Style.space(8)
      Repeater {
        model: sample.shapes
        Rectangle {
          required property var modelData
          required property int index
          anchors.verticalCenter: parent.verticalCenter
          width: sample.full * modelData[0]
          height: sample.full * modelData[1]
          radius: Math.min(Style.space(4), root.cornerRadius)
          color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, index === 0 ? 0.14 : 0.08)
          border.width: index === 0 ? Math.max(2, Style.space(2)) : Style.spacing.hairline
          border.color: index === 0 ? root.accent : root.faint
          Behavior on width { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }
          Behavior on height { NumberAnimation { duration: Style.duration(120); easing.type: Easing.OutCubic } }

          // A title bar strip, so the shapes read as windows.
          Rectangle {
            x: parent.border.width + Style.space(3)
            y: parent.border.width + Style.space(3)
            width: Math.max(0, parent.width * 0.45)
            height: Math.max(2, Style.space(3))
            radius: height / 2
            color: Qt.rgba(root.foreground.r, root.foreground.g, root.foreground.b, 0.25)
          }
        }
      }
    }
  }

  Column {
    id: content
    x: root.pad
    y: root.pad
    width: parent.width - root.pad * 2
    spacing: Style.spacing.lg

    // Title, and whether the touchpad is being read.
    Item {
      width: parent.width
      height: Math.max(titleColumn.implicitHeight, closeButton.height)

      Column {
        id: titleColumn
        width: parent.width - closeButton.width - Style.spacing.lg
        spacing: Style.spacing.sm

        PlainText {
          text: strings.t("title")
          font.pixelSize: Style.font.heading
          font.bold: true
        }

        Row {
          spacing: Style.spacing.md
          Rectangle {
            anchors.verticalCenter: parent.verticalCenter
            width: Style.space(7)
            height: width
            radius: width / 2
            color: root.statusColor
          }
          PlainText {
            anchors.verticalCenter: parent.verticalCenter
            width: titleColumn.width - Style.space(20)
            text: root.status ? strings.t("status." + root.status) : ""
            color: root.muted
            font.pixelSize: Style.font.caption
          }
        }
      }

      Button {
        id: closeButton
        anchors.right: parent.right
        anchors.top: parent.top
        iconText: "\u{F0156}"
        tooltipText: strings.t("close")
        foreground: root.foreground
        accent: root.accent
        fontFamily: root.fontFamily
        onClicked: root.closeRequested()
      }
    }

    Item { width: 1; height: Style.spacing.xs }

    // What a fresh install still needs, each with a one-click fix. Gone once
    // everything is in place.
    Column {
      width: parent.width
      spacing: Style.spacing.lg
      visible: !!root.service && root.service.setupNeeded

      SectionTitle { text: strings.t("section.setup") }

      Group {
        Row_ {
          visible: !!root.service && root.service.needsAccess
          label: strings.t("setup.access")
          hint: strings.t("setup.access.hint")
          Button {
            text: root.fixing === "access" ? strings.t("setup.working") : strings.t("setup.access.fix")
            bordered: true
            selected: true
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            onClicked: if (root.service) root.service.fixAccess()
          }
        }
        Divider { visible: !!root.service && root.service.needsAccess && root.conflicts.length > 0 }
        Row_ {
          visible: root.conflicts.length > 0
          label: strings.t("setup.gesture")
          hint: root.conflictText()
          Button {
            text: root.fixing === "gesture" ? strings.t("setup.working") : strings.t("setup.gesture.fix")
            bordered: true
            selected: true
            foreground: root.foreground
            accent: root.accent
            fontFamily: root.fontFamily
            onClicked: if (root.service) root.service.fixConflicts()
          }
        }
      }

      PlainText {
        width: parent.width
        visible: !!root.service && root.service.fixError !== ""
        leftPadding: root.rowPadX
        text: root.service && root.service.fixError ? strings.t("setup.error." + root.service.fixError) : ""
        color: Commons.Color.warning
        font.pixelSize: Style.font.caption
      }
    }

    // Swipe settings, then previews and Alt+Tab: side by side when there
    // is room, one under the other otherwise.
    Grid {
      id: columnsGrid
      width: parent.width
      columns: root.twoColumns ? 2 : 1
      columnSpacing: Style.spacing.huge
      rowSpacing: Style.spacing.lg
      readonly property real columnWidth: root.twoColumns ? (width - columnSpacing) / 2 : width

      Column {
        width: columnsGrid.columnWidth
        spacing: Style.spacing.lg

        SectionTitle { text: strings.t("section.swipe") }

        Group {
          SwitchRow {
            label: strings.t("swipe.enabled")
            checked: root.swipeOn
            onActivated: root.set("swipeEnabled", !root.swipeOn)
          }
          Divider {}
          Row_ {
            enabled: root.swipeOn
            label: strings.t("swipe.fingers")
            hint: strings.t("swipe.fingers.hint")
            Choice {
              options: [{ value: "3", label: "3" }, { value: "4", label: "4" }]
              value: String(root.settings.swipeFingers || 3)
              onChanged: function(v) { root.set("swipeFingers", parseInt(v)) }
            }
          }
          Divider {}
          SliderRow {
            enabled: root.swipeOn
            label: strings.t("swipe.distance")
            valueText: root.withNumber("swipe.distance.value", root.settings.stepDistance || 105)
            hint: strings.t("swipe.distance.hint")
            value: root.settings.stepDistance || 105
            minimum: 30
            maximum: 300
            stepSize: 5
            onMoved: function(v) { root.set("stepDistance", Math.round(v)) }
          }
          Divider {}
          SwitchRow {
            enabled: root.swipeOn
            label: strings.t("swipe.reverse")
            hint: strings.t("swipe.reverse.hint")
            checked: !!root.settings.reverseSwipe
            onActivated: root.set("reverseSwipe", !root.settings.reverseSwipe)
          }
        }

        SectionTitle { text: strings.t("section.switching") }

        Group {
          Row_ {
            enabled: root.swipeOn
            label: strings.t("swipe.order")
            hint: strings.t("order.hint." + (root.settings.swipeOrder || "position"))
            Choice {
              options: [
                { value: "position", label: strings.t("swipe.order.position") },
                { value: "recent", label: strings.t("swipe.order.recent") },
                { value: "mixed", label: strings.t("swipe.order.mixed") }
              ]
              value: root.settings.swipeOrder || "position"
              onChanged: function(v) { root.set("swipeOrder", v) }
            }
          }
          Divider {}
          SwitchRow {
            enabled: root.swipeOn
            label: strings.t("swipe.wrap")
            hint: strings.t("swipe.wrap.hint")
            checked: !!root.settings.wrapSwipe
            onActivated: root.set("wrapSwipe", !root.settings.wrapSwipe)
          }
        }
      }

      Column {
        width: columnsGrid.columnWidth
        spacing: Style.spacing.lg

        SectionTitle { text: strings.t("section.previews") }

        Group {
          SliderRow {
            label: strings.t("previews.height")
            valueText: root.withNumber("previews.height.value", root.settings.previewHeight || 170)
            hint: strings.t("previews.height.hint")
            value: root.settings.previewHeight || 170
            minimum: 80
            maximum: 360
            stepSize: 10
            onMoved: function(v) { root.set("previewHeight", Math.round(v)) }
          }
          PreviewSample {
            previewHeight: root.settings.previewHeight || 170
          }
        }

        SectionTitle { text: strings.t("section.alttab") }

        Group {
          SwitchRow {
            label: strings.t("alttab.label")
            hint: root.fixing === "alttab" ? strings.t("setup.working")
              : root.altTabFailed ? strings.t("alttab.error")
              : root.altTabBound ? strings.t("alttab.bound") : strings.t("alttab.hint")
            checked: root.altTabBound
            onActivated: {
              if (!root.service || root.fixing !== "") return
              if (root.altTabBound) root.service.removeAltTab()
              else root.service.setUpAltTab()
            }
          }
          Divider {}
          Row_ {
            enabled: root.altTabBound
            label: strings.t("alttab.previews")
            hint: strings.t("alttab.previews.hint")
            Choice {
              options: [
                { value: "always", label: strings.t("alttab.previews.always") },
                { value: "fullscreen", label: strings.t("alttab.previews.fullscreen") }
              ]
              value: root.settings.altTabPreviews || "always"
              onChanged: function(v) { root.set("altTabPreviews", v) }
            }
          }
          Divider {}
          Row_ {
            label: strings.t("swipe.order")
            enabled: root.altTabBound
            hint: strings.t("order.hint." + (root.settings.altTabOrder || "recent"))
            Choice {
              options: [
                { value: "recent", label: strings.t("swipe.order.recent") },
                { value: "position", label: strings.t("swipe.order.position") },
                { value: "mixed", label: strings.t("swipe.order.mixed") }
              ]
              value: root.settings.altTabOrder || "recent"
              onChanged: function(v) { root.set("altTabOrder", v) }
            }
          }
          Divider {}
          Row_ {
            enabled: root.altTabBound
            label: strings.t("alttab.scope")
            Choice {
              options: [
                { value: "workspace", label: strings.t("alttab.scope.workspace") },
                { value: "all", label: strings.t("alttab.scope.all") }
              ]
              value: root.settings.altTabScope || "workspace"
              onChanged: function(v) { root.set("altTabScope", v) }
            }
          }
          Divider {}
          SliderRow {
            enabled: root.altTabBound
            label: strings.t("alttab.delay")
            valueText: root.withNumber("alttab.delay.value", root.settings.altTabDelay === undefined ? 140 : root.settings.altTabDelay)
            hint: strings.t("alttab.delay.hint")
            value: root.settings.altTabDelay === undefined ? 140 : root.settings.altTabDelay
            minimum: 0
            maximum: 500
            stepSize: 10
            onMoved: function(v) { root.set("altTabDelay", Math.round(v)) }
          }
        }
      }
    }

    Item { width: 1; height: Style.spacing.xs }

    Item {
      width: parent.width
      height: Math.max(resetButton.height, doneButton.height)

      Button {
        id: resetButton
        text: strings.t("reset")
        foreground: root.muted
        accent: root.accent
        fontFamily: root.fontFamily
        onClicked: if (root.service) root.service.resetSettings()
      }

      Button {
        id: doneButton
        anchors.right: parent.right
        text: strings.t("done")
        bordered: true
        selected: true
        foreground: root.foreground
        accent: root.accent
        fontFamily: root.fontFamily
        onClicked: root.closeRequested()
      }
    }
  }
}
