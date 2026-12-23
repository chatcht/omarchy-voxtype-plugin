#!/usr/bin/env python3
"""Capture Voxtype transcripts and report the connected microphone."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from datetime import datetime

HISTORY_PATH = os.path.expanduser("~/.local/share/voxtype/history.jsonl")


def ensure_dir(path: str) -> None:
    directory = os.path.dirname(path)
    if directory:
        os.makedirs(directory, exist_ok=True)


def append_history() -> int:
    data = sys.stdin.read()
    text = data.rstrip("\n")
    if text.strip():
        ensure_dir(HISTORY_PATH)
        record = {
            "ts": datetime.now().astimezone().isoformat(timespec="seconds"),
            "text": text,
        }
        fd = os.open(HISTORY_PATH, os.O_WRONLY | os.O_APPEND | os.O_CREAT | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as handle:
            os.fchmod(handle.fileno(), 0o600)
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")
    sys.stdout.write(data)
    sys.stdout.flush()
    return 0


def _run(args: list[str]) -> str:
    try:
        return subprocess.check_output(args, text=True, stderr=subprocess.DEVNULL).strip()
    except (OSError, subprocess.CalledProcessError):
        return ""


def _port_available(port: dict) -> bool | None:
    avail = str(port.get("availability") or "").strip().lower()
    if avail in ("not available", "unavailable", "no"):
        return False
    if avail in ("available", "yes"):
        return True
    return None  # unknown / no jack detect


def _is_mic_port(port: dict) -> bool:
    blob = " ".join(
        str(port.get(key) or "") for key in ("name", "description", "type")
    ).lower()
    return "mic" in blob or "headset" in blob


def _source_plugged_in(match: dict, is_monitor: bool) -> tuple[bool, str]:
    if is_monitor:
        return False, ""
    ports = match.get("ports") or []
    if not ports:
        return True, ""
    active_name = str(match.get("active_port") or "")
    mic_ports = [port for port in ports if _is_mic_port(port)] or list(ports)
    active = next((port for port in mic_ports if str(port.get("name") or "") == active_name), None)
    available = [port for port in mic_ports if _port_available(port) is True]
    if available:
        chosen = active if active in available else available[0]
        return True, str(chosen.get("description") or chosen.get("name") or "")
    known = [_port_available(port) for port in mic_ports]
    if known and all(value is False for value in known):
        label = ""
        if active:
            label = str(active.get("description") or active.get("name") or "")
        elif mic_ports:
            label = str(mic_ports[0].get("description") or mic_ports[0].get("name") or "")
        return False, label
    # No jack detection: treat the source as present.
    if active:
        return True, str(active.get("description") or active.get("name") or "")
    return True, ""


def _mic_payload() -> dict:
    default = _run(["pactl", "get-default-source"])
    payload = {
        "connected": False,
        "name": "",
        "id": "",
        "port": "",
        "muted": False,
        "on": False,
    }
    if not default or default in ("auto_null", "@DEFAULT_SOURCE@"):
        return payload
    raw = _run(["pactl", "--format=json", "list", "sources"])
    sources = []
    if raw:
        try:
            sources = json.loads(raw)
        except json.JSONDecodeError:
            sources = []
    match = next((source for source in sources if source.get("name") == default), None)
    if match is None:
        return payload
    name = str(match.get("name") or "")
    desc = str(match.get("description") or "").strip()
    props = match.get("properties") or {}
    if not desc:
        desc = str(props.get("device.description") or props.get("node.nick") or name)
    is_monitor = name.endswith(".monitor") or str(props.get("device.class") or "") == "monitor"
    muted = bool(match.get("mute"))
    plugged, port = _source_plugged_in(match, is_monitor)
    return {
        "connected": plugged,
        "name": desc if not is_monitor else "",
        "id": name,
        "port": port,
        "muted": muted,
        "on": plugged and (not muted),
    }


def _write_payload(payload: dict) -> int:
    json.dump(payload, sys.stdout, ensure_ascii=False)
    sys.stdout.write("\n")
    return 0


def mic_status() -> int:
    return _write_payload(_mic_payload())


def mic_set(mode: str) -> int:
    payload = _mic_payload()
    source_id = str(payload.get("id") or "")
    if not source_id or not payload.get("connected"):
        return _write_payload(payload)
    if mode == "on":
        _run(["pactl", "set-source-mute", source_id, "0"])
    elif mode == "off":
        _run(["pactl", "set-source-mute", source_id, "1"])
    else:
        _run(["pactl", "set-source-mute", source_id, "toggle"])
    return _write_payload(_mic_payload())


def _notify(message: str) -> None:
    for args in (
        ["omarchy-notification-send", "-u", "low", message],
        ["notify-send", "-a", "Voxtype", "-u", "low", "Voxtype", message],
    ):
        try:
            subprocess.run(args, check=False, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            return
        except OSError:
            continue


def _require_mic() -> bool:
    if _mic_payload().get("connected"):
        return True
    _notify("No microphone connected")
    return False


def record_cmd(action: str) -> int:
    action = action if action in ("start", "stop", "toggle", "cancel") else "toggle"
    if action in ("start", "toggle") and not _require_mic():
        return 1
    return subprocess.call(["voxtype", "record", action])


def meeting_cmd(action: str) -> int:
    action = action if action in ("start", "stop", "pause", "resume") else "start"
    if action == "start" and not _require_mic():
        return 1
    args = ["voxtype", "meeting", action]
    if action == "start":
        args.extend(["-t", "Longform"])
    return subprocess.call(args)


def main() -> int:
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "append-history":
        return append_history()
    if command == "mic-status":
        return mic_status()
    if command == "mic-set":
        return mic_set(sys.argv[2] if len(sys.argv) > 2 else "toggle")
    if command == "record":
        return record_cmd(sys.argv[2] if len(sys.argv) > 2 else "toggle")
    if command == "meeting":
        return meeting_cmd(sys.argv[2] if len(sys.argv) > 2 else "start")
    sys.stderr.write(
        "usage: voxtype_ctl.py append-history | mic-status | mic-set on|off|toggle | record start|stop|toggle|cancel | meeting start|stop|pause|resume\n"
    )
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
