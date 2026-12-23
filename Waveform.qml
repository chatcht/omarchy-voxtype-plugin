import QtQuick

Item {
  id: root

  property var samples: []
  property int columns: 96
  property color stroke: "#ffffff"
  property real gain: 8.0
  property real idleAmp: 0.06

  Canvas {
    id: canvas
    anchors.fill: parent
    onPaint: {
      var ctx = getContext("2d")
      ctx.clearRect(0, 0, width, height)
      var ring = root.samples || []
      var cols = Math.max(8, root.columns)
      var cy = height / 2
      var maxHalf = Math.max(1, height / 2 - 1)
      var colW = width / cols
      var startIdx = cols - ring.length
      ctx.strokeStyle = root.stroke
      ctx.lineWidth = Math.max(1, Math.min(3, colW * 0.72))
      ctx.lineCap = "butt"
      ctx.beginPath()
      for (var i = 0; i < cols; i++) {
        var sample = 0
        var src = i - startIdx
        if (src >= 0 && src < ring.length) sample = Number(ring[src]) || 0
        else sample = root.idleAmp * 0.35
        var half = Math.min(maxHalf, Math.max(0.6, sample * maxHalf * root.gain))
        var x = i * colW + colW / 2
        ctx.moveTo(x, cy - half)
        ctx.lineTo(x, cy + half)
      }
      ctx.stroke()
    }
  }

  onSamplesChanged: canvas.requestPaint()
  onStrokeChanged: canvas.requestPaint()
  onWidthChanged: canvas.requestPaint()
  onHeightChanged: canvas.requestPaint()

  function repaint() {
    canvas.requestPaint()
  }
}
