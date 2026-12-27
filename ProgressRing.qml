import QtQuick

// Circular progress indicator drawn with a green arc and a centered label.
Item {
  id: ring

  property real value: 0
  property real size: 20
  property real stroke: 2.4
  property color color: "#4ade80"
  property color trackColor: Qt.rgba(0.55, 0.58, 0.62, 0.32)
  property string label: ""
  property string labelFont: "Sans Serif"
  property real labelSize: size * 0.36
  property bool dimmed: false

  implicitWidth: size
  implicitHeight: size

  Canvas {
    id: canvas
    anchors.fill: parent
    antialiasing: true
    opacity: ring.dimmed ? 0.5 : 1

    property real ratio: Math.max(0, Math.min(1, ring.value))
    property real lineWidth: ring.stroke
    property color arcColor: ring.color
    property color bgColor: ring.trackColor

    onRatioChanged: requestPaint()
    onLineWidthChanged: requestPaint()
    onArcColorChanged: requestPaint()
    onBgColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()

    onPaint: {
      var ctx = getContext("2d")
      ctx.reset()
      var cx = width / 2
      var cy = height / 2
      var radius = (Math.min(width, height) - lineWidth) / 2
      if (radius <= 0) return

      ctx.lineWidth = lineWidth
      ctx.lineCap = "round"
      ctx.strokeStyle = bgColor
      ctx.beginPath()
      ctx.arc(cx, cy, radius, 0, Math.PI * 2)
      ctx.stroke()

      if (ratio > 0.001) {
        ctx.strokeStyle = arcColor
        ctx.beginPath()
        ctx.arc(cx, cy, radius, -Math.PI / 2, -Math.PI / 2 + Math.PI * 2 * ratio)
        ctx.stroke()
      }
    }
  }

  Text {
    anchors.centerIn: parent
    textFormat: Text.PlainText
    text: ring.label
    color: ring.color
    opacity: ring.dimmed ? 0.65 : 1
    font.family: ring.labelFont
    font.pixelSize: ring.labelSize
    font.bold: true
    horizontalAlignment: Text.AlignHCenter
    verticalAlignment: Text.AlignVCenter
  }
}
