--[[
    This file is part of mpv-auto-torrent-title
    https://github.com/ExiledEye/mpv-auto-torrent-title

    set_torrent_title.lua
    Author: Exiled Eye
    Version: 1.0.2
    Description: Title logic module.

    Copyright (c) 2026 Exiled Eye
    Licensed under the MPL-2.0 License.
    Refer to the LICENSE file for details.
]]

local utils = require("mp.utils")
local loghelper = require("loghelper")

local M = {}

local cache = {}
local cache_loaded = false
local last_path = ""

local function get_cache_path(options)
    local dir = options.cache_file_path
    if not dir or dir == "undefined" or dir == "" then
        dir = mp.get_script_directory()
    end
    return utils.join_path(dir, "title_cache.txt")
end

local function cache_load(options)
    if cache_loaded or not options.enable_cache then return end
    cache_loaded = true

    local status, err = pcall(function()
        local full_path = get_cache_path(options)
        local f = io.open(full_path, "r")
        if not f then return end

        for line in f:lines() do
            local key, title = line:match("^(%S+)%s+(.+)$")
            if key and title then
                cache[key] = title
            end
        end
        f:close()
        loghelper.consolelog_debug(options.verbose_debuglog, "Loaded title cache from: " .. full_path)
    end)

    if not status then
        loghelper.consolelog_debug(true, "CACHE ERROR (Read): " .. tostring(err))
    end
end

local function cache_save(options, key, title)
    if not options.enable_cache or not key or not title then return end
    cache[key] = title

    local status, err = pcall(function()
        local full_path = get_cache_path(options)
        local tmp = full_path .. ".tmp"
        local f = io.open(tmp, "w")
        if not f then
            error("Could not write to " .. full_path .. " (Check if directory exists)")
        end

        for k, t in pairs(cache) do
            f:write(k .. "\t" .. t .. "\n")
        end

        f:close()
        os.remove(full_path)
        os.rename(tmp, full_path)
    end)

    if not status then
        loghelper.consolelog_debug(true, "CACHE ERROR (Write): " .. tostring(err))
    end
end

local function get_cache_key(path, hash, mode)
    if mode == "stremio" then
        local file_index = path:match(hash .. "/(%d+)")
        if file_index then
            return hash .. "/" .. file_index
        end
    end
    return hash
end

local function apply_trimming(options, title)
    title = title:gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1")

    if options.trim_extension then
        title = title:gsub("%.[%w%d]+$", "")
    end

    if options.trim_spacing then
        title = title:gsub("%.", " "):gsub("%s+", " ")
    end

    if not options.trim or options.trim == "undefined" then
        return title
    end

    local trim_chars = {}
    for c in options.trim:gmatch("[%S]") do
        trim_chars[c] = true
    end

    local function extract_prefix(str)
        if not options.trim_protect_prefixes then
            return "", str
        end

        local prefix = ""
        local rest = str

        while true do
            local open = rest:match("^%s*([%[%(%{<])")
            if not open then break end

            local esc_open = open:gsub("([%(%)%[%]{}<>])", "%%%1")
            local block = rest:match("^%s*(%" .. open .. ".-%" .. esc_open .. ")")
            if not block then break end

            prefix = prefix .. " " .. block
            rest = rest:gsub("^%s*%" .. open .. ".-%" .. esc_open, "", 1)
        end

        return prefix:gsub("^%s*(.-)%s*$", "%1"), rest:gsub("^%s*(.-)%s*$", "%1")
    end

    local prefix, remainder = extract_prefix(title)
    local esc_trim = options.trim:gsub("(%W)", "%%%1")

    local function remove_suffix(str)
        str = str:gsub("%s+$", "")

        if options.trim_delete then
            local pattern = "%s*[" .. esc_trim .. "][^" .. esc_trim .. "]-[" .. esc_trim .. "]%s*$"
            while str:match(pattern) do
                str = str:gsub(pattern, "")
            end
        else
            local pattern = "%s*[" .. esc_trim .. "](.-)[" .. esc_trim .. "]%s*$"
            while str:match(pattern) do
                str = str:gsub(pattern, " %1")
            end
        end

        return str:gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1")
    end

    local function trim_all(str)
        local class = {}
        for c, _ in pairs(trim_chars) do
            table.insert(class, "%" .. c)
        end

        if #class > 0 then
            str = str:gsub("[" .. table.concat(class) .. "]", "")
        end

        return str:gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1")
    end

    local cleaned
    if options.trim_suffix_only then
        cleaned = remove_suffix(remainder)
    elseif options.trim_preserve_middle then
        cleaned = remove_suffix(remainder)
    else
        cleaned = trim_all(remainder)
    end

    return (prefix .. " " .. cleaned):gsub("%s+", " "):gsub("^%s*(.-)%s*$", "%1")
end

local function apply_title(options, raw_title, label)
    local final_name = apply_trimming(options, raw_title)
    mp.set_property("force-media-title", final_name)
    loghelper.consolelog_info(options.verbose_infolog, label .. ": " .. final_name)
    loghelper.osdlog(options.verbose_osdlog, label .. ": " .. final_name, 1.5)
end

local function set_title_from_torrent_metadata(options, path, hash, server_url, retry)
    retry = retry or 0
    local max_retries = 5

    local result = mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = {
            "curl", "-s", "-X", "POST", server_url,
            "-H", "Content-Type: application/x-www-form-urlencoded",
            "-d", "query=" .. hash
        }
    })

    if result.status == 0 and result.stdout and result.stdout ~= "" then
        local json = utils.parse_json(result.stdout)
        local torrent_name = json and json.data and json.data.name

        if torrent_name then
            apply_title(options, torrent_name, "Title set")
            cache_save(options, hash, torrent_name)
        elseif retry < max_retries then
            mp.msg.warn("Could not extract name, retrying...")
            mp.add_timeout(0.2, function()
                set_title_from_torrent_metadata(options, path, hash, server_url, retry + 1)
            end)
        else
            mp.msg.error("Metadata extract failed after retries.")
        end
    else
        mp.msg.error("API request failed: " .. tostring(result.status) .. " - " .. tostring(result.stderr))
    end
end

local function set_title_from_stremio_service(options, path, hash, server_url, retry)
    retry = retry or 0
    local max_retries = 5

    local file_index = path:match(hash .. "/(%d+)")
    if not file_index then
        mp.msg.warn("Could not find file index in URL")
        return
    end

    local base_url = server_url:gsub("/+$", "") .. "/"
    local stats_url = base_url .. hash .. "/" .. file_index .. "/stats.json"

    local result = mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = { "curl", "-s", stats_url }
    })

    if result.status == 0 and result.stdout and result.stdout ~= "" then
        local json = utils.parse_json(result.stdout)

        if json and json.streamName then
            apply_title(options, json.streamName, "Title set")
            cache_save(options, get_cache_key(path, hash, "stremio"), json.streamName)
        elseif retry < max_retries then
            mp.msg.warn("streamName not found yet, retrying...")
            mp.add_timeout(0.5, function()
                set_title_from_stremio_service(options, path, hash, server_url, retry + 1)
            end)
        else
            mp.msg.error("Failed to extract streamName after retries.")
        end
    else
        mp.msg.error("API request failed: " .. tostring(result.status))
    end
end

function M.try_cached(options, path, hash)
    if last_path == path then return true end
    if not options.enable_cache then return false end

    cache_load(options)

    local mode = options.use_stremio_service and "stremio" or "torrentmetadata"
    local cached = cache[get_cache_key(path, hash, mode)]
    if cached then
        last_path = path
        apply_title(options, cached, "Loaded cached title")
        return true
    end
    return false
end

function M.run(options, path, hash, server_url, mode)
    if last_path == path then return end
    last_path = path

    cache_load(options)
    loghelper.consolelog_debug(options.verbose_debuglog, "Setting title via mode: " .. tostring(mode))

    if mode == "stremio" then
        set_title_from_stremio_service(options, path, hash, server_url)
    else
        set_title_from_torrent_metadata(options, path, hash, server_url)
    end
end

return M