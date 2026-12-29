--[[
    This file is part of mpv-auto-torrent-title
    https://github.com/ExiledEye/mpv-auto-torrent-title

    main.lua
    Author: Exiled Eye
    Version: 1.0.3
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
local script_modules_dir = mp.command_native({"expand-path", "~~/script-modules"})
if script_modules_dir and script_modules_dir ~= "" then
    table.insert(extra_paths, utils.join_path(utils.join_path(script_modules_dir, "mpv-helpers"), "?.lua"))
    table.insert(extra_paths, utils.join_path(script_modules_dir, "?.lua"))
end
table.insert(extra_paths, package.path)
package.path = table.concat(extra_paths, ";")

local ok_common, common = pcall(require, "common")
local ok_log, loghelper = pcall(require, "loghelper")
local ok_conf, confhelper = pcall(require, "confhelper")
local ok_update, updatehelper = pcall(require, "updatehelper")
if not ok_common or not ok_log or not ok_conf or not ok_update then
    local error_msg = "Missing mpv-helpers modules. Clone with --recursive, run 'git submodule update --init', or install mpv-helpers in script-modules/mpv-helpers/ or script-modules/."
    local osd_msg = "mpv-auto-torrent-title: Missing mpv-helpers! Check console for details."
    if ok_log and loghelper then
        loghelper.consolelog_error(error_msg)
        loghelper.osdlog(osd_msg, 10)
    else
        mp.msg.error(error_msg)
        mp.osd_message(osd_msg, 10)
    end
    return
end

local title_setter = require("set_torrent_title")
local server_starter = require("start_torrent_metadata")

local current_version = "1.0.3"

local options = {
    use_stremio_service = true,
    fallback_to_torrentmetadata = true,
    stremio_endpoint = "http://127.0.0.1:11470/",

    use_local_server = false,
    fallback_to_local = false,
    skip_local_check = false,
    stop_server_on_exit = true,
    server_path = "undefined",
    server_start_command = "pnpm",
    server_start_args = "dev",
    server_start_timeout = 10,
    local_server_url = "http://localhost:3001",
    remote_server_url = "https://torrentmeta.fly.dev",
    torrent_port = "undefined",

    api_max_retries = 5,
    api_retry_delay = 0.2,
    api_timeout = 5,

    set_title_when = "file load",
    verbose_infolog = true,
    verbose_debuglog = false,
    verbose_warnlog = true,
    verbose_errorlog = true,
    verbose_osdlog = true,
    enable_cache = true,
    cache_file_path = "~~/cache",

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

confhelper.run("mpv-auto-torrent-title", options, {
    preserve_settings = true,
})
loghelper.set_levels(options)

local function is_torrent_url(path)
    if not path or path == "" then return false, nil end

    if path:match("^magnet:") then
        local hash = path:match("xt=urn:btih:([%x]+)")
        hash = (hash and #hash == 40) and hash:lower() or nil
        loghelper.consolelog_info("Detected torrent URL by magnet pattern")
        return true, hash
    end

    if path:match("%.torrent$") or path:match("%.torrent[%?#]") then
        loghelper.consolelog_info("Detected torrent URL by .torrent pattern")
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
            hash = hash:lower()
            loghelper.consolelog_debug("Detected torrent URL on localhost, hash: " .. hash)
            return true, hash
        end
    end

    return false, nil
end

local function is_server_ready_async(url, callback)
    if not common.is_valid_url(url) then
        callback(false)
        return
    end

    mp.command_native_async({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = { "curl", "-s", "-m", "1", url }
    }, function(success, result)
        callback(success and result ~= nil and result.status == 0)
    end)
end

local SERVER_READY_CHECK_INTERVAL = 0.2

local function wait_for_server_and_load_title(path, hash, server_url, retry_count)
    if not common.is_current_path(path) then return end

    retry_count = retry_count or 0
    local timeout = tonumber(options.server_start_timeout)
    if not timeout or timeout < 0 then
        timeout = 10
    end
    local max_retries = math.ceil(timeout / SERVER_READY_CHECK_INTERVAL)

    if options.skip_local_check then
        loghelper.consolelog_debug("Local server check skipped")
        title_setter.run(options, path, hash, server_url, "torrentmetadata")
        return
    end

    is_server_ready_async(server_url, function(ready)
        if not common.is_current_path(path) then return end

        if ready then
            loghelper.consolelog_debug("Server operational, setting title")
            title_setter.run(options, path, hash, server_url, "torrentmetadata")
        elseif retry_count < max_retries then
            mp.add_timeout(SERVER_READY_CHECK_INTERVAL, function()
                wait_for_server_and_load_title(path, hash, server_url, retry_count + 1)
            end)
        else
            loghelper.consolelog_error(
                "Server not ready after " .. tostring(timeout) .. " seconds, trying title lookup anyway")
            title_setter.run(options, path, hash, server_url, "torrentmetadata")
        end
    end)
end

local function set_title_local(path, hash, server_url)
    if options.skip_local_check then
        wait_for_server_and_load_title(path, hash, server_url)
        return
    end

    is_server_ready_async(server_url, function(ready)
        if not common.is_current_path(path) then return end

        if not ready then
            server_starter.start(options)
        end
        wait_for_server_and_load_title(path, hash, server_url)
    end)
end

local function execute_standard_logic(path, hash)
    if options.use_local_server then
        set_title_local(path, hash, options.local_server_url)
    elseif options.fallback_to_local then
        is_server_ready_async(options.remote_server_url, function(ready)
            if not common.is_current_path(path) then return end

            if ready then
                title_setter.run(options, path, hash, options.remote_server_url, "torrentmetadata")
            else
                set_title_local(path, hash, options.local_server_url)
            end
        end)
    else
        title_setter.run(options, path, hash, options.remote_server_url, "torrentmetadata")
    end
end

local function check_and_execute()
    local path = mp.get_property("path", "")
    if path == "" then
        title_setter.reset()
        return
    end

    loghelper.consolelog_debug("Current path: " .. path)
    local is_torrent, hash = is_torrent_url(path)
    if not is_torrent then
        title_setter.reset()
        return
    end

    if not hash then
        loghelper.consolelog_warn("Torrent detected, but no infohash could be extracted from URL.")
        title_setter.reset()
        return
    end

    loghelper.consolelog_info("Torrent detected, setting title...")

    if title_setter.try_cached(options, path, hash) then
        return
    end

    if options.use_stremio_service then
        is_server_ready_async(options.stremio_endpoint, function(ready)
            if not common.is_current_path(path) then return end

            if ready then
                title_setter.run(options, path, hash, options.stremio_endpoint, "stremio")
            elseif options.fallback_to_torrentmetadata then
                loghelper.consolelog_info("Stremio unreachable. Falling back to torrent-metadata...")
                execute_standard_logic(path, hash)
            else
                loghelper.consolelog_warn("Stremio service is not reachable or offline.")
            end
        end)
    else
        execute_standard_logic(path, hash)
    end
end

if options.check_updates then
    updatehelper.check({
        repo = "ExiledEye/mpv-auto-torrent-title",
        current_version = current_version,
        interval_hours = options.update_check_interval,
        state_path = "~~/cache/mpv-auto-torrent-title-update-check.txt",
        label = "mpv-auto-torrent-title",
        verbose_log = options.verbose_infolog,
        debug_log = options.verbose_debuglog,
        warn_log = options.verbose_warnlog,
        error_log = options.verbose_errorlog,
        osd_log = options.verbose_osdlog,
    })
end

if options.set_title_when == "file load" then
    mp.register_event("file-loaded", check_and_execute)
elseif options.set_title_when == "path change" then
    mp.observe_property("path", "string", check_and_execute)
else
    loghelper.consolelog_error("Invalid set_title_when config, please check mpv-auto-torrent-title.conf")
    loghelper.osdlog("mpv-auto-torrent-title: Invalid set_title_when config, please check mpv-auto-torrent-title.conf", 10)
end