--[[
    This file is part of mpv-auto-torrent-title
    https://github.com/ExiledEye/mpv-auto-torrent-title

    start_torrent_metadata.lua
    Author: Exiled Eye
    Version: 1.0.3
    Description: Local server starter module.

    Copyright (c) 2026 Exiled Eye
    Licensed under the MPL-2.0 License.
    Refer to the LICENSE file for details.
]]

local common = require("common")
local loghelper = require("loghelper")
local M = {}

local STOP_GRACE_SECONDS = 1

local server_started = false
local server_pid = nil
local active_server_path = nil
local active_start_command = nil
local active_start_args = nil
local shutdown_registered = false
local shutdown_options = nil

local function shell_quote(value)
    return "'" .. (tostring(value):gsub("'", "'\\''")) .. "'"
end

local function ps_quote(value)
    return "'" .. (tostring(value):gsub("'", "''")) .. "'"
end

local function win_quote_arg(value)
    local text = tostring(value)
    if text == "" then
        return '""'
    end
    if not text:find('[%s"]') then
        return text
    end

    local out = { '"' }
    local backslashes = 0
    for i = 1, #text do
        local ch = text:sub(i, i)
        if ch == "\\" then
            backslashes = backslashes + 1
        elseif ch == '"' then
            table.insert(out, string.rep("\\", backslashes * 2 + 1))
            table.insert(out, '"')
            backslashes = 0
        else
            if backslashes > 0 then
                table.insert(out, string.rep("\\", backslashes))
                backslashes = 0
            end
            table.insert(out, ch)
        end
    end
    if backslashes > 0 then
        table.insert(out, string.rep("\\", backslashes * 2))
    end
    table.insert(out, '"')
    return table.concat(out)
end

local ERE_SPECIAL = {
    ["^"] = true,
    ["$"] = true,
    ["."] = true,
    ["*"] = true,
    ["+"] = true,
    ["?"] = true,
    ["("] = true,
    [")"] = true,
    ["["] = true,
    ["]"] = true,
    ["{"] = true,
    ["}"] = true,
    ["|"] = true,
    ["\\"] = true,
}

local function escape_ere(value)
    return (tostring(value):gsub(".", function(ch)
        if ERE_SPECIAL[ch] then
            return "\\" .. ch
        end
        return ch
    end))
end

local function parse_pid(stdout)
    if type(stdout) ~= "string" then
        return nil
    end
    local pid = stdout:match("(%d+)")
    return pid and tonumber(pid) or nil
end

local function parse_start_args(value)
    if value == nil or value == "undefined" then
        return { "dev" }
    end
    if type(value) == "table" then
        local args = {}
        for _, arg in ipairs(value) do
            table.insert(args, tostring(arg))
        end
        return args
    end
    if type(value) ~= "string" or value == "" then
        return {}
    end

    local args = {}
    local current = {}
    local quote = nil
    local has_token = false
    for i = 1, #value do
        local ch = value:sub(i, i)
        if quote then
            if ch == quote then
                quote = nil
            else
                table.insert(current, ch)
            end
        elseif ch == '"' or ch == "'" then
            quote = ch
            has_token = true
        elseif ch:match("%s") then
            if has_token then
                table.insert(args, table.concat(current))
                current = {}
                has_token = false
            end
        else
            table.insert(current, ch)
            has_token = true
        end
    end
    if has_token then
        table.insert(args, table.concat(current))
    end
    return args
end

local function is_pid_alive(pid)
    if not pid then
        return false
    end
    local pid_str = tostring(pid)

    if common.is_windows() then
        local res = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "tasklist", "/FI", "PID eq " .. pid_str, "/FO", "CSV", "/NH" }
        })
        if type(res) ~= "table" or res.status ~= 0 or type(res.stdout) ~= "string" then
            return false
        end
        for line in res.stdout:gmatch("[^\r\n]+") do
            local pid_field = line:match('^"[^"]*","([^"]*)"')
            if pid_field and tonumber(pid_field) == tonumber(pid) then
                return true
            end
        end
        return false
    end

    local res = mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = { "kill", "-0", pid_str }
    })
    return type(res) == "table" and res.status == 0
end

local function find_matching_pids(path, command)
    local pids = {}
    if type(path) ~= "string" or path == "" then
        return pids
    end
    if type(command) ~= "string" or command == "" then
        command = "pnpm"
    end

    if common.is_windows() then
        local target = path:gsub("/", "\\")
        local command_target = command:gsub("/", "\\")
        local ps_cmd =
            "$ErrorActionPreference = 'SilentlyContinue'; " ..
            "$target = " .. ps_quote(target) .. "; " ..
            "$commandName = " .. ps_quote(command_target) .. "; " ..
            "Get-CimInstance Win32_Process | Where-Object { " ..
            "$_.ProcessId -ne $PID -and $_.CommandLine -and " ..
            "$_.CommandLine.IndexOf($target, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 -and " ..
            "$_.CommandLine.IndexOf($commandName, [System.StringComparison]::OrdinalIgnoreCase) -ge 0 " ..
            "} | ForEach-Object { $_.ProcessId }"
        local res = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "powershell.exe", "-NoProfile", "-NonInteractive", "-Command", ps_cmd }
        })
        if type(res) == "table" and res.status == 0 and type(res.stdout) == "string" then
            for pid in res.stdout:gmatch("%d+") do
                table.insert(pids, pid)
            end
        end
    else
        local escaped_path = escape_ere(path)
        local escaped_cmd = escape_ere(command)
        local pattern = "(" .. escaped_path .. ".*" .. escaped_cmd ..
            "|" .. escaped_cmd .. ".*" .. escaped_path .. ")"
        local res = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "pgrep", "-f", pattern }
        })
        if type(res) == "table" and res.status == 0 and type(res.stdout) == "string" then
            for pid in res.stdout:gmatch("%d+") do
                table.insert(pids, pid)
            end
        end
    end

    return pids
end

local function stop_pid_graceful(pid)
    if common.is_windows() then
        return mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "taskkill", "/PID", tostring(pid), "/T" }
        })
    end
    return mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = { "kill", "-TERM", tostring(pid) }
    })
end

local function stop_pid_force(pid)
    if common.is_windows() then
        return mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "taskkill", "/PID", tostring(pid), "/T", "/F" }
        })
    end
    return mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = { "kill", "-KILL", tostring(pid) }
    })
end

local function force_stop_if_alive(pid, reason)
    if is_pid_alive(pid) then
        if reason then
            loghelper.consolelog_debug(reason)
        end
        stop_pid_force(pid)
    end
end

local function schedule_force_kill(pid)
    local pid_str = tostring(pid)
    local args
    if common.is_windows() then
        local ps_cmd =
            "Start-Sleep -Seconds " .. STOP_GRACE_SECONDS .. "; " ..
            "if (Get-Process -Id " .. pid_str .. " -ErrorAction SilentlyContinue) { " ..
            "& taskkill.exe /PID " .. pid_str .. " /T /F | Out-Null }"
        args = {
            "powershell.exe", "-NoProfile", "-NonInteractive",
            "-WindowStyle", "Hidden", "-Command", ps_cmd
        }
    else
        local sh_cmd = "sleep " .. STOP_GRACE_SECONDS .. "; " ..
            "if kill -0 " .. pid_str .. " 2>/dev/null; then kill -KILL " .. pid_str .. " 2>/dev/null; fi"
        args = { "sh", "-c", sh_cmd }
    end

    local res = mp.command_native({
        name = "subprocess",
        playback_only = false,
        detach = true,
        args = args
    })
    if type(res) ~= "table" or res.status ~= 0 then
        force_stop_if_alive(pid,
            "Could not schedule graceful-stop escalation for PID " .. pid_str .. "; forcing termination")
    end
end

local function stop_server(options)
    loghelper.consolelog_debug("Stopping torrent-metadata server...")

    local pids = {}
    local seen = {}
    local function add_pid(pid)
        local numeric = tonumber(pid)
        if not numeric then
            return
        end
        local key = tostring(numeric)
        if not seen[key] then
            seen[key] = true
            table.insert(pids, key)
        end
    end

    if server_pid then
        if is_pid_alive(server_pid) then
            add_pid(server_pid)
        else
            loghelper.consolelog_debug(
                "Tracked server PID " .. tostring(server_pid) .. " is no longer running")
        end
    end

    if #pids == 0 and active_server_path then
        local matching = find_matching_pids(active_server_path, active_start_command)
        for _, pid in ipairs(matching) do
            add_pid(pid)
        end
        if #pids == 0 then
            loghelper.consolelog_debug(
                "No live tracked PID and no matching server process found for: " .. active_server_path)
        end
    elseif #pids == 0 then
        loghelper.consolelog_debug("No tracked PID or server_path; skipping stop")
    end

    for _, pid in ipairs(pids) do
        loghelper.consolelog_debug("Requesting graceful stop for server PID " .. pid)
        local graceful = stop_pid_graceful(pid)
        local graceful_failed = type(graceful) ~= "table" or graceful.status ~= 0
        if graceful_failed then
            force_stop_if_alive(pid,
                "Graceful stop failed for PID " .. pid .. "; forcing termination")
        else
            schedule_force_kill(pid)
        end
    end

    server_pid = nil
    server_started = false
    active_server_path = nil
    active_start_command = nil
    active_start_args = nil
end

function M.start(options)
    if type(options.server_path) ~= "string" or
        options.server_path == "" or options.server_path == "undefined" then
        loghelper.consolelog_error(
            "Local server path not defined: cannot start local server. Please set server_path in mpv-auto-torrent-title.conf")
        return
    end

    if server_started then
        if server_pid and is_pid_alive(server_pid) then
            loghelper.consolelog_debug("Local server start already triggered; skipping duplicate launch.")
            return
        end
        if server_pid then
            loghelper.consolelog_debug(
                "Tracked server PID " .. tostring(server_pid) .. " is no longer running; clearing state")
        end

        local existing = active_server_path and
            find_matching_pids(active_server_path, active_start_command) or {}
        if #existing > 0 then
            server_pid = tonumber(existing[1])
            loghelper.consolelog_debug("Local server start already triggered; skipping duplicate launch.")
            return
        end

        if not server_pid then
            loghelper.consolelog_debug(
                "Previously started local server is no longer running; clearing state")
        end
        server_started = false
        server_pid = nil
        active_server_path = nil
        active_start_command = nil
        active_start_args = nil
    end

    local command = options.server_start_command
    if command == nil or command == "" or command == "undefined" then
        command = "pnpm"
    end
    command = tostring(command)
    local start_args = parse_start_args(options.server_start_args)

    loghelper.consolelog_debug("Starting torrent-metadata server at: " .. options.server_path)

    local res
    if common.is_windows() then
        local ps_args = {}
        for _, arg in ipairs(start_args) do
            table.insert(ps_args, ps_quote(win_quote_arg(arg)))
        end
        local ps_cmd =
            "$ErrorActionPreference = 'Stop'; " ..
            "$targetCommand = " .. ps_quote(command) .. "; " ..
            "$workingDir = " .. ps_quote(options.server_path) .. "; " ..
            "$argTokens = @(" .. table.concat(ps_args, ", ") .. "); " ..
            "$resolved = $null; " ..
            "if (-not [System.IO.Path]::IsPathRooted($targetCommand)) { " ..
                "$candidate = Join-Path $workingDir $targetCommand; " ..
                "if (Test-Path -LiteralPath $candidate -PathType Leaf) { " ..
                    "$resolved = (Resolve-Path -LiteralPath $candidate).Path } " ..
            "}; " ..
            "if (-not $resolved -and (Test-Path -LiteralPath $targetCommand -PathType Leaf)) { " ..
                "$resolved = (Resolve-Path -LiteralPath $targetCommand).Path }; " ..
            "if (-not $resolved) { " ..
                "foreach ($c in @(Get-Command $targetCommand -All -ErrorAction SilentlyContinue)) { " ..
                    "if ($c.Source) { " ..
                        "$ext = [System.IO.Path]::GetExtension($c.Source).ToLowerInvariant(); " ..
                        "if ($ext -eq '.exe' -or $ext -eq '.com' -or $ext -eq '.cmd' -or $ext -eq '.bat') { " ..
                            "$resolved = $c.Source; break } } } " ..
            "}; " ..
            "if (-not $resolved) { " ..
                "foreach ($c in @(Get-Command $targetCommand -All -ErrorAction SilentlyContinue)) { " ..
                    "if ($c.Source -and [System.IO.Path]::GetExtension($c.Source).ToLowerInvariant() -eq '.ps1') { " ..
                        "$resolved = $c.Source; break } } } " ..
            "if (-not $resolved) { throw ('Command not found: ' + $targetCommand) }; " ..
            "$effectiveFilePath = $resolved; $effectiveArgs = $argTokens; " ..
            "if ([System.IO.Path]::GetExtension($resolved).ToLowerInvariant() -eq '.ps1') { " ..
                "$effectiveFilePath = 'powershell.exe'; " ..
                "$effectiveArgs = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('\"' + $resolved + '\"')) + $argTokens " ..
            "}; " ..
            "if ($effectiveArgs.Count -gt 0) { " ..
                "$p = Start-Process -FilePath $effectiveFilePath -ArgumentList $effectiveArgs " ..
                "-WorkingDirectory $workingDir -WindowStyle Hidden -PassThru " ..
            "} else { " ..
                "$p = Start-Process -FilePath $effectiveFilePath " ..
                "-WorkingDirectory $workingDir -WindowStyle Hidden -PassThru " ..
            "}; " ..
            "Write-Output $p.Id"
        res = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "powershell.exe", "-NoProfile", "-NonInteractive", "-Command", ps_cmd }
        })
    else
        local command_line = shell_quote(command)
        for _, arg in ipairs(start_args) do
            command_line = command_line .. " " .. shell_quote(arg)
        end
        local sh_cmd = "cd " .. shell_quote(options.server_path) ..
            " || exit 1; nohup " .. command_line .. " >/dev/null 2>&1 & echo $!"
        res = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            capture_stderr = true,
            args = { "sh", "-c", sh_cmd }
        })
    end

    if type(res) ~= "table" or res.status ~= 0 or
        (res.error_string and res.error_string ~= "") then
        local details = "unknown error"
        if type(res) == "table" then
            if type(res.error_string) == "string" and res.error_string ~= "" then
                details = res.error_string
            elseif type(res.stderr) == "string" and res.stderr ~= "" then
                details = res.stderr
            elseif res.status ~= nil then
                details = "exit code " .. tostring(res.status)
            end
        end
        loghelper.consolelog_error("Failed to start local server: " .. tostring(details))
        return
    end

    server_started = true
    server_pid = parse_pid(res.stdout)
    active_server_path = options.server_path
    active_start_command = command
    active_start_args = start_args
    shutdown_options = options

    if server_pid then
        loghelper.consolelog_info("Server start command executed, PID=" .. tostring(server_pid))
    else
        loghelper.consolelog_info("Server start command executed (PID unavailable).")
    end

    if options.stop_server_on_exit and not shutdown_registered then
        shutdown_registered = true
        mp.register_event("shutdown", function()
            stop_server(shutdown_options)
        end)
    end
end

return M
