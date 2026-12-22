<img src="Icon/logo.png" width="128" alt="Thump logo: a rabbit whose ears are level meters and whose face shows a heartbeat">

# Thump

Native Apple Silicon system monitor for the menu bar, in the spirit of iStat Menus. Sibling of [WindowHop](https://github.com/gfranks/WindowHop).

| Item | Menu bar | Dropdown |
| --- | --- | --- |
| CPU | Usage | History, user/system, every core by type, load, uptime, top processes |
| GPU | Usage | History, memory in use |
| Memory | Used | History, app/wired/compressed/cached, swap, pressure, top processes |
| Network | Upload and download speed | History, totals since startup, interface, local IP |
| Disk | Space used | Read/write history, free space per drive |
| Sensors | CPU or GPU temperature, fan speed or total power | All of those, plus SSD temperature |
| Battery | Charge | Status, time left, health, cycles (only on Macs with a battery) |

## Install

Needs an Apple Silicon Mac on macOS 14 or later.

1. Download `Thump.zip` from the [latest release](https://github.com/gfranks/Thump/releases/latest), unzip it and move the app to Applications.
2. Open it. The app isn't notarized by Apple, so macOS blocks it the first time: go to System Settings → Privacy & Security and click **Open Anyway**.

It needs no special permissions and makes no network requests.

## Settings

Click any item, then the gear. Each item can be a value, graph, bar or a mix, in its own color.
Turn on **Use colors in the menu bar** to show those colors there, on graphs alone or on the text too.
Hold ⌘ and drag to reorder items. If you hide everything, one Thump icon stays so you can get back.

<img src="Icon/settings.png" width="460" alt="Thump settings window">

## Development

- `./build.sh` builds and installs to `~/Applications/Thump.app`. `--build-only` skips the install.
- `./test.sh` checks readings against macOS's own tools. It loads every core for 1.5 seconds. Pass a folder to save screenshots there.
- The logo is drawn by `Icon/make.swift`. To regenerate it:
  `swift Icon/make.swift build/AppIcon.iconset && iconutil -c icns build/AppIcon.iconset -o Icon/AppIcon.icns`

Temperatures, fans and power come from undocumented SMC keys, checked on an M5 Max Mac Studio. Other chips may name them
differently, in which case those rows show "Not available" or are hidden. The battery item is untested on real hardware.

## License

[MIT](LICENSE)
