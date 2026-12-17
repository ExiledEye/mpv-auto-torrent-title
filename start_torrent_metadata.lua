--[[
    This file is part of mpv-auto-torrent-title
    https://github.com/ExiledEye/mpv-auto-torrent-title

    start_torrent_metadata.lua
    Author: Exiled Eye
    Version: 1.0.2
    Description: Local server starter module.

    Copyright (c) 2026 Exiled Eye
    Licensed under the MPL-2.0 License.
    Refer to the LICENSE file for details.
]]

local loghelper = require("loghelper")
local M = {}

local server_process = nil
local shutdown_registered = false
local is_windows = package.config:sub(1, 1) == "\\"

local function stop_server(options)
    loghelper.consolelog_debug(options.verbose_debuglog, "Stopping torrent-metadata server...")

    if server_process and server_process.pid then
        local pid = tostring(server_process.pid)
        loghelper.consolelog_debug(options.verbose_debuglog, "Killing server PID " .. pid)

        mp.command_native({
            name = "subprocess",
            playback_only = false,
            args = is_windows
                and { "taskkill", "/PID", pid, "/F", "/T" }
                or { "kill", "-9", pid }
        })

        server_process = nil
        return
    end

    loghelper.consolelog_debug(options.verbose_debuglog, "No tracked PID; attempting fallback to kill 'node'")
    mp.command_native({
        name = "subprocess",
        playback_only = false,
        args = is_windows
            and { "taskkill", "/F", "/IM", "node.exe", "/T" }
            or { "pkill", "-f", "node" }
    })
end

function M.start(options)
    if options.server_path == "undefined" or options.server_path == "" then
        mp.msg.error("Local server path not defined: cannot start local server. Please set server_path in mpv-auto-torrent-title.conf")
        return
    end

    loghelper.consolelog_debug(options.verbose_debuglog, "Starting torrent-metadata server at: " .. options.server_path)

    local args = is_windows
        and { "cmd", "/c", "cd", "/d", options.server_path, "&&", "pnpm", "dev" }
        or { "sh", "-c", "cd '" .. options.server_path .. "' && pnpm dev" }

    local res = mp.command_native({
        name = "subprocess",
        playback_only = false,
        detach = true,
        args = args
    })

    server_process = res or {}
    if server_process.pid then
        loghelper.consolelog_info(options.verbose_infolog, "Server start command executed, PID=" .. tostring(server_process.pid))
    else
        loghelper.consolelog_info(options.verbose_infolog, "Server start command executed (no PID).")
    end

    if options.stop_server_on_exit and not shutdown_registered then
        shutdown_registered = true
        mp.register_event("shutdown", function()
            stop_server(options)
        end)
    end
end

return M