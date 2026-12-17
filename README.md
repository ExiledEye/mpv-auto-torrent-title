# mpv-auto-torrent-title

![Lua](https://img.shields.io/badge/Lua-2C2D72?style=flat&logo=lua&logoColor=white)
![MPV](https://img.shields.io/badge/MPV-703e79?style=flat&logo=data:image/svg+xml;base64,PD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0idXRmLTgiPz4KPCEtLSBMaWNlbnNlOiBBcGFjaGUuIE1hZGUgYnkgbGF3bmNoYWlybGF1bmNoZXI6IGh0dHBzOi8vZ2l0aHViLmNvbS9sYXduY2hhaXJsYXVuY2hlci9sYXduaWNvbnMgLS0+Cjxzdmcgd2lkdGg9IjgwMHB4IiBoZWlnaHQ9IjgwMHB4IiB2aWV3Qm94PSIwIDAgMTkyIDE5MiIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIiB4bWw6c3BhY2U9InByZXNlcnZlIiBpZD0iTGF5ZXJfMSIgeD0iMCIgeT0iMCIgc3R5bGU9ImVuYWJsZS1iYWNrZ3JvdW5kOm5ldyAwIDAgMTkyIDE5MiIgdmVyc2lvbj0iMS4xIj48c3R5bGU+LnN0MCwuc3Qxe2ZpbGw6bm9uZTtzdHJva2U6IzAwMDAwMDtzdHJva2Utd2lkdGg6MTI7c3Ryb2tlLW1pdGVybGltaXQ6MTB9LnN0MXtzdHJva2Utd2lkdGg6Nn08L3N0eWxlPjxjaXJjbGUgY3g9Ijk2IiBjeT0iOTYiIHI9Ijc0IiBjbGFzcz0ic3QwIi8+PHBhdGggZD0iTTExMi44IDk0LjEgODUuNSA3OC40Yy0xLjQtLjktMy40LjItMy40IDEuOXYzMS41YzAgMS42IDEuOSAyLjggMy40IDEuOUwxMTIuNyA5OGMxLjUtMSAxLjUtMy4xLjEtMy45eiIgY2xhc3M9InN0MCIvPjxjaXJjbGUgY3g9Ijk2IiBjeT0iOTYiIHI9IjM5IiBjbGFzcz0ic3QxIi8+PGNpcmNsZSBjeD0iOTgiIGN5PSI5Mi40IiByPSI1Mi41IiBjbGFzcz0ic3QxIi8+PC9zdmc+)

> **Status: Archived**  
> This project is no longer actively maintained and will not receive further updates. The final release (`v1.0.2`) remains fully functional as-is.

A Lua script for **MPV** that automatically retrieves and sets the correct media title for torrents (magnet links or localhost torrent streams).

It resolves messy filenames (e.g. `announce&tr=dht:...`) into clean, readable titles (e.g. `Media Name (1999)`).

## Features

*   **Automatic Detection**: Instantly detects magnet links and localhost torrent streams.
*   **Dual Backend**: Works with [Stremio service](https://www.stremio.com/download-service) (default) or using either a local instance or the public endpoint of [torrent-metadata](https://github.com/schardev/torrent-metadata).
*   **Fast and Reactive**: Reacts efficiently to requests and solves them quickly.
*   **Smart Recognition**: Automatically detects which file is being played from a torrent with multiple files.
*   **Smart Trimming**: Cleans up titles by removing extensions, spacing, and tags (if configured).
*   **Caching**: Caches infohashes (and file indices) with corresponding titles to disk to avoid repeated lookups.
*   **Async Updates**: Optional GitHub release checker (disabled by default in the final archived release).
*   **Cross-Platform**: Works on Windows, macOS, and Linux.
*   **Highly Customizable**: Customize the script behavior based on your preferences and needs.

## Requirements

1.  [**MPV**](https://mpv.io/): The media player itself.
2.  [**cURL**](https://curl.se/): Required for making API requests.
    *   *Windows 10/11 & macOS*: Pre-installed.
    *   *Linux*: `sudo apt install curl` (or equivalent).
3.  **`mpv-helpers`**: Linked automatically as a Git submodule (or loaded from `mpv/script-modules/` if installed manually).
4.  **[Optional] [torrent-metadata](https://github.com/schardev/torrent-metadata)**: Only required if you do **not** use Stremio/Stremio service **and/or** want a self-hosted fallback. See [Torrent Metadata Local Server](#local).

## Installation

1. **Git (Recommended):** Navigate to your `scripts` directory and clone with `--recursive` so the `mpv-helpers` submodule is included:
   ```bash
   git clone --recursive https://github.com/ExiledEye/mpv-auto-torrent-title