# mpv-auto-torrent-title

![Lua](https://img.shields.io/badge/Lua-2C2D72?style=flat&logo=lua&logoColor=white)
![MPV](https://img.shields.io/badge/MPV-703e79?style=flat&logo=data:image/svg+xml;base64,PD94bWwgdmVyc2lvbj0iMS4wIiBlbmNvZGluZz0idXRmLTgiPz4KPCEtLSBMaWNlbnNlOiBBcGFjaGUuIE1hZGUgYnkgbGF3bmNoYWlybGF1bmNoZXI6IGh0dHBzOi8vZ2l0aHViLmNvbS9sYXduY2hhaXJsYXVuY2hlci9sYXduaWNvbnMgLS0+Cjxzdmcgd2lkdGg9IjgwMHB4IiBoZWlnaHQ9IjgwMHB4IiB2aWV3Qm94PSIwIDAgMTkyIDE5MiIgeG1sbnM9Imh0dHA6Ly93d3cudzMub3JnLzIwMDAvc3ZnIiB4bWw6c3BhY2U9InByZXNlcnZlIiBpZD0iTGF5ZXJfMSIgeD0iMCIgeT0iMCIgc3R5bGU9ImVuYWJsZS1iYWNrZ3JvdW5kOm5ldyAwIDAgMTkyIDE5MiIgdmVyc2lvbj0iMS4xIj48c3R5bGU+LnN0MCwuc3Qxe2ZpbGw6bm9uZTtzdHJva2U6IzAwMDAwMDtzdHJva2Utd2lkdGg6MTI7c3Ryb2tlLW1pdGVybGltaXQ6MTB9LnN0MXtzdHJva2Utd2lkdGg6Nn08L3N0eWxlPjxjaXJjbGUgY3g9Ijk2IiBjeT0iOTYiIHI9Ijc0IiBjbGFzcz0ic3QwIi8+PHBhdGggZD0iTTExMi44IDk0LjEgODUuNSA3OC40Yy0xLjQtLjktMy40LjItMy40IDEuOXYzMS41YzAgMS42IDEuOSAyLjggMy40IDEuOUwxMTIuNyA5OGMxLjUtMSAxLjUtMy4xLjEtMy45eiIgY2xhc3M9InN0MCIvPjxjaXJjbGUgY3g9Ijk2IiBjeT0iOTYiIHI9IjM5IiBjbGFzcz0ic3QxIi8+PGNpcmNsZSBjeD0iOTgiIGN5PSI5Mi40IiByPSI1Mi41IiBjbGFzcz0ic3QxIi8+PC9zdmc+)

A Lua script for **MPV** that automatically retrieves and sets the correct media title for torrents (magnet links or localhost torrent streams).

It resolves messy filenames (e.g. `announce&tr=dht:...`) into clean, readable titles (e.g. `Media Name (1999)`).

## Features

*   **Automatic Detection**: Instantly detects magnet links and localhost torrent streams.
*   **Dual Backend**: Works with [Stremio service](https://www.stremio.com/download-service) (default) or using either a local instance or the public endpoint of [torrent-metadata](https://github.com/schardev/torrent-metadata).
*   **Fast and Reactive**: Reacts efficiently to requests and solves them quickly.
*   **Smart Recognition**: Automatically detects which file is being played from a torrent with multiple files.
*   **Smart Trimming**: Cleans up titles by removing extensions, spacing, and tags (if configured).
*   **Caching**: Enabled by default; caches infohashes (and file indices) with corresponding titles under `~~/cache/` to avoid repeated lookups.
*   **Async Updates**: Optional GitHub release checker (disabled by default in the final archived release).
*   **Config Updates**: Automatically migrates older config files to new templates while preserving user settings.
*   **Cross-Platform**: Works on Windows, macOS, and Linux.
*   **Highly Customizable**: Customize the script behavior based on your preferences and needs.

## Requirements

1.  [**MPV**](https://mpv.io/): The media player itself.
2.  [**cURL**](https://curl.se/): Required for making API requests.
    *   *Windows 10/11 & macOS*: Pre-installed.
    *   *Linux*: `sudo apt install curl` (or equivalent).
3.  **`mpv-helpers`**: Linked automatically as a Git submodule, or installed manually in `mpv/script-modules/mpv-helpers/` or directly in `mpv/script-modules/`.
4.  **[Optional] [torrent-metadata](https://github.com/schardev/torrent-metadata)**: Only required if you do **not** use Stremio/Stremio service **and/or** want a self-hosted fallback. See [Torrent Metadata Local Server](#local).

## Installation

1. **Git (Recommended):** Navigate to your `scripts` directory and clone with `--recursive` so the `mpv-helpers` submodule is included:
   ```bash
   git clone --recursive https://github.com/ExiledEye/mpv-auto-torrent-title
   ```
   If you already cloned without `--recursive`, initialize the submodule from inside the plugin directory:
   ```bash
   git submodule update --init --recursive
   ```

2. **Manual:** Download the latest release and extract the script folder in your `scripts` directory. Make sure the `mpv-helpers` folder is present inside the plugin folder, or install the helper `.lua` files in either `script-modules/mpv-helpers/` or directly in `script-modules/`.

3. Launch MPV once. The script will automatically install the default configuration file in your `script-opts` directory.

4. Configure `mpv-auto-torrent-title.conf` in your `script-opts` directory.

Usual script directory path:
*   **Windows**: `...\mpv\scripts\`
*   **Linux/macOS**: `~/.config/mpv/scripts/`

**File Structure after installation:**
```text
mpv/
├── scripts/
│   └── mpv-auto-torrent-title/
│       ├── main.lua                    # Main script
│       ├── set_torrent_title.lua       # Title logic module
│       ├── start_torrent_metadata.lua  # Local server starter module
│       ├── mpv-auto-torrent-title.conf # Default config file (keep as it is)
│       ├── mpv-helpers/                # Git submodule with shared helpers
│       │   ├── common.lua
│       │   ├── confhelper.lua
│       │   ├── loghelper.lua
│       │   └── updatehelper.lua
│       ├── LICENSE                     # License file
│       └── README.md                   # The file you are reading
├── cache/
│   └── title_cache.txt                 # Generated at runtime when caching is used (default)
└── script-opts/
    └── mpv-auto-torrent-title.conf     # Configuration file to edit as desired
```

## Updating

If enabled, the script periodically checks for updates and notifies you when a new version is available.

To update:
1. **Git:** Navigate to the script's directory and run `git pull`, then update the submodule with `git submodule update --remote --merge`.
   **Manual:** Download the latest release and replace the script folder in your `scripts` directory.
2. Config updates are applied automatically on launch by `mpv-helpers/confhelper.lua`: if the bundled `mpv-auto-torrent-title.conf` has a newer version, your installed config is updated while preserving your edited settings.

## How It Works

1.  **Detection**: When a file loads, the script checks if the path matches a torrent pattern (magnet link or localhost stream).
2.  **Fetch**: It sends a request with the torrent InfoHash to the configured endpoint.
3.  **Process**: The server returns the metadata and the script outputs the clean title to MPV.
4.  **Set**: The script updates `force-media-title` in MPV and caches the result (if enabled).

## Torrent Metadata Server

If you do not use Stremio, or want a robust fallback when Stremio is closed, this script supports **torrent-metadata**. This is a standalone Node.js server that scrapes metadata for a given InfoHash: you can either remotely use the public endpoint or run the local server on your machine.

### Remote

#### Configure the Script
Edit `mpv-auto-torrent-title.conf` to use the remote server:

```conf
use_stremio_service=no           # Disable Stremio (or keep yes and use fallback below)
use_local_server=no              # Ensures you use the public endpoint only
```

### Local

#### 1. Setup torrent-metadata
Follow the instructions here: https://github.com/schardev/torrent-metadata

**Note**: On Windows you may need [cross-env](https://www.npmjs.com/package/cross-env) to make it work.

#### 2. Configure the Script
Edit `mpv-auto-torrent-title.conf` to point to your local server path:

```conf
use_stremio_service=no                            # Disable Stremio (or keep yes and use fallback below)
use_local_server=yes                              # Enable local server
server_path=...\torrent-metadata\packages\server  # Your torrent-metadata server package directory
server_start_command=pnpm                         # Command used to start the local server
server_start_args=dev                             # Arguments passed to server_start_command
server_start_timeout=10                           # Seconds to wait for local server readiness
local_server_url=http://localhost:3001            # 3001 should be the default port, change it to match if needed
stop_server_on_exit=yes                           # Gracefully stop the server process when MPV exits (falls back to forced kill if needed)
```

**Functionality:**
*   The script will automatically start the Node.js server in the background when MPV launches a torrent.
*   It queries the local torrent-metadata server for title info.
*   It cleanly shuts down the server when MPV exits (if enabled), sending a graceful termination request before forcing it if it does not exit.

**Request tuning:** Metadata API requests run asynchronously and can be tuned in `mpv-auto-torrent-title.conf` with `api_max_retries=5` (retries for transient failures), `api_retry_delay=0.2` (seconds between retries), and `api_timeout=5` (seconds per request). Local server readiness wait is configured with `server_start_timeout=10` seconds. Title caching is enabled by default and stored in `~~/cache/title_cache.txt` (configurable via `cache_file_path`).

## Notes

* Generally using Stremio is faster than the torrent-metadata public endpoint, which is faster than using the local server unless the server is already running.
* The local server shutdown attempts to stop only the tracked PID (or processes matching both `server_path` and `server_start_command`) to avoid killing unrelated Node.js processes, trying graceful termination before a forced kill.
* Transient metadata API request failures are retried asynchronously using `api_max_retries` / `api_retry_delay`; failed cache directory creation or cache writes are logged without affecting title setting.
* Caching defaults to `cache_file_path=~~/cache`; the cache directory is created automatically when needed.
* Trimming functionality is not very consistent right now.

## Support

If you encounter any problems or have suggestions, please [open an issue](https://github.com/ExiledEye/mpv-auto-torrent-title/issues).

## License

Copyright (c) 2026 Exiled Eye  
This project is licensed under the MPL-2.0 License.  
Refer to the [LICENSE](LICENSE) file for details.
