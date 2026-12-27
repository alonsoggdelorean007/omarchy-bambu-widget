import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Commons.Translations
import qs.Ui

// Live Bambu Lab print progress for the bar.
// A small green ring carries the percentage; next to it is the time left.
// Click for details, right-click to reconnect, middle-click for Bambu Studio.
BarWidget {
  id: root
  moduleName: "io.github.omarchyuser.bambu-print"

  property int percent: 0
  property int remainingMinutes: 0
  property string printState: ""
  property string filename: ""
  property int currentLayer: 0
  property int totalLayers: 0
  property real nozzleTemp: 0
  property real bedTemp: 0
  property string errorCode: ""
  property bool connected: false
  property bool popupOpen: false

  readonly property color green: "#4ade80"
  readonly property color popupText: Commons.Color.popups.text
  readonly property real ringSize: Style.spaceReal(20)

  readonly property bool isError: printState === "FAILED" || (errorCode !== "" && errorCode !== "0")
  readonly property bool isFinished: percent >= 100 || printState === "FINISH"
  readonly property bool hasPrint: percent > 0 || printState === "RUNNING"
    || printState === "PAUSE" || printState === "PREPARE" || printState === "FINISH"
    || printState === "FAILED" || filename !== ""
  readonly property color arcColor: isError ? (bar ? bar.urgent : Commons.Color.urgent) : green

  readonly property string ringLabel: Commons.I18n.formatNumber(percent) + "%"

  function formatTime(minutes) {
    if (minutes <= 0) return strings.t("bar.done")
    var hours = Math.floor(minutes / 60)
    var mins = minutes % 60
    if (hours > 0)
      return Commons.I18n.formatNumber(hours) + "h " + (mins < 10 ? "0" : "") + Commons.I18n.formatNumber(mins) + "m"
    return Commons.I18n.formatNumber(mins) + "m"
  }

  readonly property string timeText: !connected ? strings.t("bar.offline")
    : isError ? strings.t("bar.failed")
    : isFinished ? strings.t("bar.done")
    : formatTime(remainingMinutes)

  readonly property string stateLabel: !connected ? strings.t("bar.offline")
    : isError ? strings.t("bar.failed")
    : printState === "PAUSE" ? strings.t("bar.paused")
    : printState === "PREPARE" ? strings.t("bar.prepare")
    : isFinished ? strings.t("bar.finished")
    : printState === "IDLE" ? strings.t("bar.idle")
    : strings.t("bar.printing")

  readonly property string tooltipText: !connected ? strings.t("bar.tooltipOffline")
    : strings.t("bar.tooltip").arg(Commons.I18n.formatNumber(percent)).arg(formatTime(remainingMinutes))

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  visible: hasPrint
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  function close() { popupOpen = false }

  function clampInt(value, fallback, lo, hi) {
    var n = Number(value)
    return isFinite(n) ? Math.max(lo, Math.min(hi, Math.round(n))) : fallback
  }

  function clampNum(value, fallback, lo, hi) {
    var n = Number(value)
    return isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fallback
  }

  function parse(content) {
    var obj
    try { obj = JSON.parse(String(content || "")) } catch (e) { return }
    if (!obj || typeof obj !== "object") return
    percent = clampInt(obj.percent, percent, 0, 100)
    remainingMinutes = clampInt(obj.remaining_minutes, remainingMinutes, 0, 10080)
    printState = String(obj.state || "").slice(0, 24)
    filename = String(obj.filename || "").slice(0, 120)
    currentLayer = clampInt(obj.layer, currentLayer, 0, 100000)
    totalLayers = clampInt(obj.total_layers, totalLayers, 0, 100000)
    nozzleTemp = clampNum(obj.nozzle_temp, nozzleTemp, 0, 500)
    bedTemp = clampNum(obj.bed_temp, bedTemp, 0, 500)
    errorCode = String(obj.error_code || "").slice(0, 32)
    connected = obj.connected === true
  }

  function reconnect() {
    if (root.bar) root.bar.run("systemctl --user restart bambu-print-monitor.service")
    statusFile.reload()
  }

  FileView {
    id: statusFile
    path: (Quickshell.env("XDG_CACHE_HOME") || (Quickshell.env("HOME") + "/.cache")) + "/omarchy-bambu-print.json"
    watchChanges: true
    printErrors: false
    onFileChanged: reload()
    onLoaded: root.parse(text())
  }

  // Fallback for the rare case where inotify stops rearming after a rewrite.
  Timer {
    interval: 3000
    repeat: true
    running: root.hasPrint || !root.connected
    onTriggered: statusFile.reload()
  }

  FontMetrics {
    id: timeMetrics
    font.family: bar ? bar.fontFamily : Style.font.family
    font.pixelSize: Style.font.body
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: ""
    labelVisible: false
    hasVisualContent: true
    keepSpace: true
    dimmed: !root.connected
    fixedWidth: root.vertical ? Style.bar.iconSlot
      : (root.ringSize + 7 + timeMetrics.advanceWidth(root.timeText) + button.scaledHorizontalMargin * 2)
    fixedHeight: root.vertical ? root.ringSize + 10 : -1
    tooltipText: root.tooltipText

    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) root.reconnect()
      else if (mouseButton === Qt.MiddleButton) {
        if (root.bar) root.bar.run("flatpak run com.bambulab.BambuStudio")
      } else root.popupOpen = !root.popupOpen
    }

    Row {
      anchors.centerIn: parent
      spacing: 7
      visible: !root.vertical

      ProgressRing {
        anchors.verticalCenter: parent.verticalCenter
        size: root.ringSize
        stroke: Style.spaceReal(2.3)
        value: root.percent / 100
        color: root.arcColor
        label: root.ringLabel
        labelSize: root.percent >= 100 ? root.ringSize * 0.29 : root.ringSize * 0.36
        labelFont: button.fontFamily
        dimmed: !root.connected
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.timeText
        color: button.foreground
        font.family: button.fontFamily
        font.pixelSize: Style.font.body
        renderType: Text.NativeRendering
      }
    }

    ProgressRing {
      anchors.centerIn: parent
      visible: root.vertical
      size: root.ringSize
      stroke: Style.spaceReal(2.3)
      value: root.percent / 100
      color: root.arcColor
      label: root.ringLabel
      labelSize: root.ringSize * 0.36
      labelFont: button.fontFamily
      dimmed: !root.connected
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(280))
    contentHeight: popup.fittedContentHeight(details.implicitHeight)

    Column {
      id: details
      width: parent.width
      spacing: Style.space(10)

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: "󰆦 " + strings.t("bar.title")
        color: popupText
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Row {
        anchors.horizontalCenter: parent.horizontalCenter
        spacing: Style.space(20)

        ProgressRing {
          anchors.verticalCenter: parent.verticalCenter
          size: Style.spaceReal(68)
          stroke: Style.spaceReal(5)
          value: root.percent / 100
          color: root.arcColor
          label: root.ringLabel
          labelSize: Style.font.title
          labelFont: Style.font.family
          dimmed: !root.connected
        }

        Column {
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(4)

          Text {
            textFormat: Text.PlainText
            text: strings.t("bar.remaining")
            color: Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }

          Text {
            textFormat: Text.PlainText
            text: root.timeText
            color: popupText
            font.family: Style.font.family
            font.pixelSize: Style.font.title
            font.bold: true
          }

          Text {
            textFormat: Text.PlainText
            text: root.stateLabel
            color: root.isError ? root.arcColor : Commons.Color.muted
            font.family: Style.font.family
            font.pixelSize: Style.font.bodySmall
          }
        }
      }

      Text {
        width: parent.width
        visible: root.filename !== ""
        textFormat: Text.PlainText
        text: root.filename
        color: popupText
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        elide: Text.ElideMiddle
        maximumLineCount: 2
        wrapMode: Text.WrapAnywhere
      }

      Text {
        width: parent.width
        visible: root.isError && root.errorCode !== "" && root.errorCode !== "0"
        textFormat: Text.PlainText
        text: strings.t("bar.error").arg(root.errorCode)
        color: root.arcColor
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
      }

      Row {
        width: parent.width
        spacing: Style.space(10)
        visible: root.totalLayers > 0 || root.nozzleTemp > 0

        Text {
          textFormat: Text.PlainText
          text: root.totalLayers > 0
            ? strings.t("bar.layer").arg(Commons.I18n.formatNumber(root.currentLayer)).arg(Commons.I18n.formatNumber(root.totalLayers))
            : ""
          visible: root.totalLayers > 0
          color: Commons.Color.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Text {
          textFormat: Text.PlainText
          text: root.nozzleTemp > 0 ? strings.t("bar.nozzle").arg(Commons.I18n.formatNumber(root.nozzleTemp, 0)) : ""
          visible: root.nozzleTemp > 0
          color: Commons.Color.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }

        Text {
          textFormat: Text.PlainText
          text: root.bedTemp > 0 ? strings.t("bar.bed").arg(Commons.I18n.formatNumber(root.bedTemp, 0)) : ""
          visible: root.bedTemp > 0
          color: Commons.Color.muted
          font.family: Style.font.family
          font.pixelSize: Style.font.bodySmall
        }
      }

      Rectangle {
        width: parent.width
        height: 1
        color: Commons.Color.popups.border
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: strings.t("bar.hint")
        color: Commons.Color.muted
        font.family: Style.font.family
        font.pixelSize: Style.font.bodySmall
        wrapMode: Text.Wrap
      }
    }
  }
}
