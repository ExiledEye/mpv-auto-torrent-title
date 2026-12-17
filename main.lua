--[[
    This file is part of mpv-auto-torrent-title
    https://github.com/ExiledEye/mpv-auto-torrent-title

    main.lua
    Author: Exiled Eye
    Version: 1.0.2
    Description: Main script.

    Copyright (c) 2026 Exiled Eye
    Licensed under the MPL-2.0 License.
    Refer to the LICENSE file for details.
]]

local utils = require("mp.utils")
local script_dir = mp.get_script_directory()

local extra_paths = {}
if script_dir then
    table.insert(extra_paths, utils.join_path(utils.join_path(script_dir, "mpv-helpers"), "?.lua"))
end
table.insert(extra_paths, utils.join_path(mp.command_native({"expand-path", "~~/script-modules"}), "?.lua"))
table.insert(extra_paths, package.path)
package.path = table.concat(extra_paths, ";")

local ok_log, loghelper = pcall(require, "loghelper")
local ok_conf, confhelper = pcall(require, "confhelper")
if not ok_log or not ok_conf then
    mp.msg.error("Missing mpv-helpers modules. Clone with --recursive, run 'git submodule update --init', or install mpv-helpers in script-modules/.")
    mp.osd_message("mpv-auto-torrent-title: Missing mpv-helpers! Check console for details.", 10)
    return
end

local title_setter = require("set_torrent_title")
local server_starter = require("start_torrent_metadata")

local current_version = "1.0.2"

local options = {
    use_stremio_service = true,
    fallback_to_torrentmetadata = false,
    stremio_endpoint = "undefined",

    use_local_server = false,
    fallback_to_local = false,
    skip_local_check = false,
    stop_server_on_exit = true,
    server_path = "undefined",
    local_server_url = "undefined",
    remote_server_url = "undefined",
    torrent_port = "undefined",

    set_title_when = "undefined",
    verbose_infolog = false,
    verbose_debuglog = false,
    verbose_osdlog = false,
    enable_cache = true,
    cache_file_path = "undefined",

    trim = "undefined",
    trim_extension = true,
    trim_spacing = false,
    trim_delete = true,
    trim_suffix_only = true,
    trim_preserve_middle = true,
    trim_protect_prefixes = true,

    check_updates = false,
    update_check_interval = 72
}

local _, options_path = confhelper.run("mpv-auto-torrent-title", options)

local function is_newer_version(remote, local_ver)
    local function parse(v)
        local parts = {}
        for num in v:gsub("^v", ""):gmatch("%d+") do
            table.insert(parts, tonumber(num))
        end
        return parts
    end

    local r, l = parse(remote), parse(local_ver)
    local len = math.max(#r, #l)
    for i = 1, len do
        local rv, lv = r[i] or 0, l[i] or 0
        if rv ~= lv then
            return rv > lv
        end
    end
    return false
end

local function check_for_updates()
    local git_api_url = "https://api.github.com/repos/ExiledEye/mpv-auto-torrent-title/releases/latest"

    local meta = utils.file_info(options_path)
    local last_modified = (meta and meta.mtime) or 0

    if (os.time() - last_modified) < (options.update_check_interval * 3600) then
        loghelper.consolelog_debug(options.verbose_debuglog, "Too soon to check for updates")
        return
    end

    loghelper.consolelog_info(options.verbose_infolog, "Checking for updates on GitHub...")

    mp.command_native_async({
        name = "subprocess",
        args = { "curl", "-s", "-m", "5", git_api_url },
        playback_only = false,
        capture_stdout = true
    }, function(success, res)
        if success and res.status == 0 then
            local json = utils.parse_json(res.stdout)
            if json and json.tag_name then
                if is_newer_version(json.tag_name, current_version) then
                    mp.osd_message("mpv-auto-torrent-title: New version available: " .. json.tag_name, 7)
                    loghelper.consolelog_info(options.verbose_infolog, "New version available: " .. json.tag_name)
                    return
                else
                    loghelper.consolelog_info(options.verbose_infolog, "Script is up to date.")
                end

                local r = io.open(options_path, "rb")
                if r then
                    local content = r:read("*a")
                    r:close()
                    if content then
                        local w = io.open(options_path, "wb")
                        if w then
                            w:write(content)
                            w:close()
                        end
                    end
                end
            end
        else
            mp.msg.warn("Failed to check for updates.")
        end
    end)
end

local function is_torrent_url(path)
    if not path or path == "" then return false, nil end

    if path:match("^magnet:") then
        local hash = path:match("xt=urn:btih:([%x]+)")
        hash = (hash and #hash == 40) and hash:lower() or nil
        loghelper.consolelog_info(options.verbose_infolog, "Detected torrent URL by magnet pattern")
        return true, hash
    end

    if path:match("%.torrent$") or path:match("%.torrent[%?#]") then
        loghelper.consolelog_info(options.verbose_infolog, "Detected torrent URL by .torrent pattern")
        return true, nil
    end

    local hash40 = "(" .. string.rep("%x", 40) .. ")"
    local port_pattern = options.torrent_port ~= "undefined" and (":" .. options.torrent_port) or ":%d+"
    local patterns = {
        "^https?://127%.0%.0%.1" .. port_pattern .. "/" .. hash40 .. "/%S*",
        "^https?://localhost" .. port_pattern .. "/" .. hash40 .. "/%S*",
    }

    for _, pat in ipairs(patterns) do
        local hash = path:match(pat)
        if hash then
            loghelper.consolelog_debug(options.verbose_debuglog, "Detected torrent URL on localhost, hash: " .. hash)
            return true, hash
        end
    end

    return false, nil
end

local function is_server_ready(url)
    local result = mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = { "curl", "-s", "-m", "1", url }
    })
    return result and result.status == 0
end

local function wait_for_server_and_load_title(path, hash, server_url, retry_count)
    retry_count = retry_count or 0
    local max_retries = 15

    if options.skip_local_check then
        loghelper.consolelog_debug(options.verbose_debuglog, "Local server check skipped")
        title_setter.run(options, path, hash, server_url, "torrentmetadata")
        return
    end

    if is_server_ready(server_url) then
        loghelper.consolelog_debug(options.verbose_debuglog, "Server operational, setting title")
        title_setter.run(options, path, hash, server_url, "torrentmetadata")
    elseif retry_count < max_retries then
        mp.add_timeout(0.2, function()
            wait_for_server_and_load_title(path, hash, server_url, retry_count + 1)
        end)
    else
        mp.msg.error("Server not ready after " .. max_retries .. " attempts, trying title lookup anyway")
        title_setter.run(options, path, hash, server_url, "torrentmetadata")
    end
end

local function set_title_local(path, hash, server_url)
    if options.skip_local_check or is_server_ready(server_url) then
        wait_for_server_and_load_title(path, hash, server_url)
    else
        server_starter.start(options)
        wait_for_server_and_load_title(path, hash, server_url)
    end
end

local function execute_standard_logic(path, hash)
    if options.use_local_server then
        set_title_local(path, hash, options.local_server_url)
    elseif options.fallback_to_local then
        if is_server_ready(options.remote_server_url) then
            title_setter.run(options, path, hash, options.remote_server_url, "torrentmetadata")
        else
            set_title_local(path, hash, options.local_server_url)
        end
    else
        title_setter.run(options, path, hash, options.remote_server_url, "torrentmetadata")
    end
end

local function check_and_execute()
    local path = mp.get_property("path", "")
    if path == "" then return end

    loghelper.consolelog_debug(options.verbose_debuglog, "Current path: " .. path)
    local is_torrent, hash = is_torrent_url(path)
    if not is_torrent then return end

    if not hash then
        mp.msg.warn("Torrent detected, but no infohash could be extracted from URL.")
        return
    end

    loghelper.consolelog_info(options.verbose_infolog, "Torrent detected, setting title...")

    if title_setter.try_cached(options, path, hash) then
        return
    end

    if options.use_stremio_service then
        if is_server_ready(options.stremio_endpoint) then
            title_setter.run(options, path, hash, options.stremio_endpoint, "stremio")
        elseif options.fallback_to_torrentmetadata then
            loghelper.consolelog_info(options.verbose_infolog, "Stremio unreachable. Falling back to torrent-metadata...")
            execute_standard_logic(path, hash)
        else
            mp.msg.warn("Stremio service is not reachable or offline.")
        end
    else
        execute_standard_logic(path, hash)
    end
end

if options.check_updates then
    check_for_updates()
end

if options.set_title_when == "file load" then
    mp.register_event("file-loaded", check_and_execute)
elseif options.set_title_when == "path change" then
    mp.observe_property("path", "string", check_and_execute)
else
    mp.msg.error("Invalid set_title_when config, please check mpv-auto-torrent-title.conf")
    mp.osd_message("mpv-auto-torrent-title: Invalid set_title_when config, please check mpv-auto-torrent-title.conf", 10)
end