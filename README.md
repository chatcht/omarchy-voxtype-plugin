# Voxtype for Omarchy · Voice dictation bar plugin

Start dictation from the Omarchy bar, watch your microphone level and copy the last transcript without opening a terminal. The side panel supports longform recording and optional transcript history. A microphone check catches unplugged inputs when the audio system reports their state.

## Install

First set up [Voxtype](https://github.com/codylundgren/voxtype) and confirm that dictation works on its own. The plugin needs Omarchy with bar plugin support, Python 3, and `pactl` for audio device status. Copy uses `wl-copy` from wl-clipboard. The waveform uses `voxtype-audio-bridge`.

```bash
omarchy plugin add https://github.com/chatcht/omarchy-voxtype-plugin.git --enable
```

Place it on the right if the prompt asks. To do it non-interactively:

```bash
omarchy plugin add https://github.com/chatcht/omarchy-voxtype-plugin.git --enable --yes
omarchy bar move duncan.voxtype --section right --index 1
```

Open the panel with `omarchy shell duncan.voxtype toggle`. The plugin ID is `duncan.voxtype`. Install only one copy with this ID.

Update later with:

```bash
omarchy plugin update duncan.voxtype
```

## Optional: transcript history

To tee typed transcripts into the panel, add this to `~/.config/voxtype/config.toml`:

```toml
[output.post_process]
command = "/home/YOU/.config/omarchy/plugins/duncan.voxtype/voxtype_ctl.py append-history"
timeout_ms = 3000
```

Replace `YOU` with your Linux username and restart Voxtype. Merge the setting into any existing post-process section.

Transcripts are stored as plain text in `~/.local/share/voxtype/history.jsonl`. The helper restricts the file to your user. Clear history from the panel and remove the hook to stop logging. Keep transcripts out of bug reports.

## Optional: block hotkeys with no mic

Omarchy’s default Super+Ctrl+X and F9 call `voxtype record` directly. To make them respect jack presence, put this in `~/.config/hypr/bindings.lua`:

```lua
hl.unbind("SUPER + CTRL + X")
hl.unbind("F9")
o.bind("SUPER + CTRL + X", "Toggle dictation", "python3 " .. os.getenv("HOME") .. "/.config/omarchy/plugins/duncan.voxtype/voxtype_ctl.py record toggle")
o.bind("F9", "Start dictation (push-to-talk)", "python3 " .. os.getenv("HOME") .. "/.config/omarchy/plugins/duncan.voxtype/voxtype_ctl.py record start")
o.bind("F9", "Stop dictation (push-to-talk)", "python3 " .. os.getenv("HOME") .. "/.config/omarchy/plugins/duncan.voxtype/voxtype_ctl.py record stop", { release = true })
```

## Shell controls

Run one command at a time. These are also useful for custom keybindings.

```sh
omarchy shell duncan.voxtype toggle
omarchy shell duncan.voxtype record
omarchy shell duncan.voxtype stop
omarchy shell duncan.voxtype copy
```

Other actions include `open`, `close`, `longform` and `cancel`.

## Troubleshooting

- **No microphone** — Run `pactl get-default-source`, then `python3 ~/.config/omarchy/plugins/duncan.voxtype/voxtype_ctl.py mic-status`. Check that the selected input is connected.
- **Empty waveform** — Check `command -v voxtype-audio-bridge`. The audio meter needs the bridge on your session PATH.
- **No transcript history** — Check the absolute hook path and confirm the Voxtype service restarted after editing the TOML file.

[MIT license](LICENSE)
