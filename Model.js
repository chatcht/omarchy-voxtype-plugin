.pragma library

function parseStatus(raw) {
  var text = String(raw || "").trim()
  if (text === "") return null
  try {
    var data = JSON.parse(text)
    if (!data || typeof data !== "object") return null
    var state = String(data.alt || data.class || "idle")
    return {
      state: state,
      icon: String(data.text || ""),
      tooltip: String(data.tooltip || ""),
      model: String(data.model || ""),
      device: String(data.device || ""),
      backend: String(data.backend || ""),
      online: state !== "stopped" && state !== ""
    }
  } catch (e) {
    return null
  }
}

function parseHistory(raw, limit) {
  var cap = limit > 0 ? limit : 50
  var lines = String(raw || "").split("\n")
  var entries = []
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (line === "") continue
    try {
      var row = JSON.parse(line)
      var text = String(row && row.text ? row.text : "").trim()
      if (text === "") continue
      entries.push({
        ts: String(row.ts || ""),
        text: text,
        when: formatWhen(row.ts)
      })
    } catch (e) {
      entries.push({ ts: "", text: line, when: "" })
    }
  }
  if (entries.length > cap) entries = entries.slice(entries.length - cap)
  entries.reverse()
  return entries
}

function formatWhen(iso) {
  if (!iso) return ""
  var d = new Date(iso)
  if (!isFinite(d.getTime())) return ""
  var h = d.getHours()
  var m = d.getMinutes()
  return (h < 10 ? "0" : "") + h + ":" + (m < 10 ? "0" : "") + m
}

function statusLabel(state) {
  if (state === "recording") return "Recording"
  if (state === "transcribing") return "Transcribing"
  if (state === "outputting") return "Typing"
  if (state === "stopped") return "Stopped"
  if (state === "paused") return "Paused"
  return "Ready"
}

function formatElapsed(secs) {
  var n = Math.max(0, Math.floor(Number(secs) || 0))
  var h = Math.floor(n / 3600)
  var m = Math.floor((n % 3600) / 60)
  var s = n % 60
  var mm = (m < 10 ? "0" : "") + m
  var ss = (s < 10 ? "0" : "") + s
  if (h > 0) return h + ":" + mm + ":" + ss
  return mm + ":" + ss
}

function parseMeetingState(raw) {
  var text = String(raw || "").trim()
  if (text === "") return { status: "idle", id: "" }
  var lines = text.split("\n")
  return {
    status: String(lines[0] || "idle").trim() || "idle",
    id: String(lines[1] || "").trim()
  }
}

function clampPeak(value) {
  var n = Number(value)
  if (!isFinite(n) || n < 0) return 0
  if (n > 1) return 1
  return n
}

function pushSample(ring, peak, columns) {
  var next = (ring && ring.slice) ? ring.slice() : []
  next.push(clampPeak(peak))
  var cap = columns > 0 ? columns : 96
  if (next.length > cap) next = next.slice(next.length - cap)
  return next
}

function micLabel(node) {
  if (!node) return ""
  if (typeof node === "string") return String(node).trim()
  var label = String(node.nickname || node.nick || node.description || node.name || "").trim()
  label = label.replace(/^sof-soundwire\s+/i, "")
  label = label.replace(/^built-?in audio\s+/i, "")
  label = label.replace(/\s+Input$/i, "")
  label = label.replace(/\bMicrophones\b/g, "Microphone")
  return label
}

function parseMicStatus(raw) {
  var text = String(raw || "").trim()
  var fallback = { connected: false, name: "", id: "", port: "", muted: false, on: false }
  if (text === "") return fallback
  try {
    var data = JSON.parse(text)
    if (!data || typeof data !== "object") return fallback
    var connected = !!data.connected
    var muted = !!data.muted
    return {
      connected: connected,
      name: String(data.name || "").trim(),
      id: String(data.id || "").trim(),
      port: String(data.port || "").trim(),
      muted: muted,
      on: data.on !== undefined ? !!data.on : (connected && !muted)
    }
  } catch (e) {
    return fallback
  }
}

function shortMicName(name) {
  var label = String(name || "").trim()
  label = label.replace(/\s+Analog Stereo$/i, "")
  label = label.replace(/^Built-in Audio\s+/i, "Built-in ")
  if (label.length > 18) label = label.substring(0, 16) + "…"
  return label
}

function micStatusText(info) {
  if (!info || !info.connected) {
    var port = info && info.port ? String(info.port) : ""
    return port ? ("Unplugged · " + port) : "No mic connected"
  }
  var name = String(info.name || "").trim()
  if (info.muted) return name ? ("Off · " + name) : "Mic off"
  return name ? ("On · " + name) : "Mic on"
}

function barMicLabel(info) {
  if (!info || !info.connected) return "No mic"
  if (info.muted) return "Off"
  return shortMicName(info.name) || "On"
}

function barIcon(state, hasMic) {
  if (hasMic === false) return "󰍭"
  if (state === "recording") return "󰍬"
  if (state === "transcribing" || state === "outputting") return "󰔟"
  if (state === "stopped") return "󰍭"
  return "󰍬"
}

function barTooltip(status, micInfo) {
  var lines = []
  if (status) lines.push(statusLabel(status.state))
  else lines.push("Voxtype")
  lines.push(micStatusText(micInfo))
  if (status && status.model) lines.push("Model: " + status.model)
  if (status && status.backend) lines.push(status.backend)
  return lines.join("\n")
}

function lastText(entries) {
  if (!entries || entries.length === 0) return ""
  return String(entries[0].text || "")
}
