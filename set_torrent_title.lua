--[[
    This file is part of mpv-auto-torrent-title
    https://github.com/ExiledEye/mpv-auto-torrent-title

    set_torrent_title.lua
    Author: Exiled Eye
    Version: 1.0.3
    Description: Title logic module.

    Copyright (c) 2026 Exiled Eye
    Licensed under the MPL-2.0 License.
    Refer to the LICENSE file for details.
]]

local utils = require("mp.utils")
local common = require("common")
local loghelper = require("loghelper")

local M = {}

local cache = {}
local cache_loaded = false
local last_path = ""
local active_request = nil

local closing_brackets = { ["["] = "]", ["("] = ")", ["{"] = "}", ["<"] = ">" }

local function get_cache_path(options)
    local dir = options.cache_file_path
    if not dir or dir == "undefined" or dir == "" then
        dir = "~~/cache"
    end
    dir = common.resolve_path(dir)
    if not dir or dir == "" then
        return nil
    end
    return utils.join_path(dir, "title_cache.txt")
end

local function ensure_cache_dir(full_path)
    local dir = full_path:match("^(.*)[/\\][^/\\]+$")
    if not dir or dir == "" then
        return true
    end
    local ok, err = common.ensure_dir(dir)
    if not ok then
        return false, err or ("could not create directory: " .. dir)
    end
    return true
end

local function cache_load(options)
    if cache_loaded or not options.enable_cache then return end
    cache_loaded = true

    local status, err = pcall(function()
        local full_path = get_cache_path(options)
        if not full_path then return end
        local content = common.read_file(full_path, "r")
        if not content then return end

        for line in content:gmatch("[^\r\n]+") do
            local key, title = line:match("^(%S+)%s+(.+)$")
            if key and title then
                cache[key] = title
            end
        end
        loghelper.consolelog_debug("Loaded title cache from: " .. full_path)
    end)

    if not status then
        loghelper.consolelog_error("CACHE ERROR (Read): " .. tostring(err))
    end
end

local function cache_save(options, key, title)
    if not options.enable_cache or not key or not title then return false end
    cache[key] = title

    local status, result = pcall(function()
        local full_path = get_cache_path(options)
        if not full_path then
            loghelper.consolelog_error("CACHE ERROR (Write): Could not determine cache directory")
            return false
        end

        local dir_ok, dir_err = ensure_cache_dir(full_path)
        if not dir_ok then
            loghelper.consolelog_error(
                "CACHE ERROR (Write): Could not create cache directory for " .. full_path ..
                " (" .. tostring(dir_err) .. ")")
            return false
        end

        local tmp = full_path .. ".tmp"
        local lines = {}
        for k, t in pairs(cache) do
            table.insert(lines, k .. "\t" .. t .. "\n")
        end

        local ok, write_err = common.write_file(tmp, table.concat(lines), "wb")
        if not ok then
            os.remove(tmp)
            loghelper.consolelog_error(
                "CACHE ERROR (Write): Could not write to " .. full_path .. " (" .. tostring(write_err) .. ")")
            return false
        end

        local renamed, rename_err = os.rename(tmp, full_path)
        if not renamed then
            local removed, remove_err = os.remove(full_path)
            if not removed then
                os.remove(tmp)
                loghelper.consolelog_error(
                    "CACHE ERROR (Write): Could not replace " .. full_path .. " (" .. tostring(rename_err or remove_err) .. ")")
                return false
            end
            renamed, rename_err = os.rename(tmp, full_path)
            if not renamed then
                os.remove(tmp)
                loghelper.consolelog_error(
                    "CACHE ERROR (Write): Could not rename temp cache for " .. full_path .. " (" .. tostring(rename_err) .. ")")
                return false
            end
        end

        return true
    end)

    if not status then
        loghelper.consolelog_error("CACHE ERROR (Write): " .. tostring(result))
        return false
    end
    return result
end

local function extract_file_index(path, hash)
    if not path or not hash then return nil end
    return path:lower():match(hash:lower() .. "/(%d+)")
end

local function get_cache_key(path, hash, mode)
    if mode == "stremio" then
        local file_index = extract_file_index(path, hash)
        if file_index then
            return hash .. "/" .. file_index
        end
    end
    return hash
end

local function collapse_spaces(s)
    return (s:gsub("%s+", " "))
end

local function trim(s)
    return (collapse_spaces(s):gsub("^%s*(.-)%s*$", "%1"))
end

local function apply_trimming(options, title)
    title = trim(title)

    if options.trim_extension then
        title = title:gsub("%.[%w%d]+$", "")
    end

    if options.trim_spacing then
        title = collapse_spaces(title:gsub("%.", " "))
    end

    if not options.trim or options.trim == "undefined" or options.trim == "" then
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

            local close = closing_brackets[open]
            local block = rest:match("^%s*(%" .. open .. ".-%" .. close .. ")")
            if not block then break end

            prefix = prefix .. " " .. block
            rest = rest:gsub("^%s*%" .. open .. ".-%" .. close, "", 1)
        end

        return trim(prefix), trim(rest)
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
            local unwrapped = {}
            local pattern = "^(.-)%s*[" .. esc_trim .. "]([^" .. esc_trim .. "]-)[" .. esc_trim .. "]%s*$"
            while true do
                local head, inner = str:match(pattern)
                if not head then break end
                table.insert(unwrapped, 1, inner)
                str = head
            end
            if #unwrapped > 0 then
                str = str .. " " .. table.concat(unwrapped, " ")
            end
        end

        return trim(str)
    end

    local function remove_edges(str)
        str = str:gsub("^%s+", "")

        local prefix_unwrapped = {}
        if options.trim_delete then
            local leading = "^%s*[" .. esc_trim .. "][^" .. esc_trim .. "]-[" .. esc_trim .. "]%s*"
            while str:match(leading) do
                str = str:gsub(leading, "")
            end
        else
            local leading = "^%s*[" .. esc_trim .. "]([^" .. esc_trim .. "]-)[" .. esc_trim .. "]%s*(.*)$"
            while true do
                local inner, tail = str:match(leading)
                if not inner then break end
                table.insert(prefix_unwrapped, inner)
                str = tail
            end
        end

        local result = remove_suffix(str)
        if #prefix_unwrapped > 0 then
            result = table.concat(prefix_unwrapped, " ") .. " " .. result
        end

        return trim(result)
    end

    local function trim_all(str)
        for c, _ in pairs(trim_chars) do
            local escaped = c:gsub("(%W)", "%%%1")
            str = str:gsub(escaped, "")
        end

        return trim(str)
    end

    local cleaned
    if options.trim_suffix_only then
        cleaned = remove_suffix(remainder)
    elseif options.trim_preserve_middle then
        cleaned = remove_edges(remainder)
    else
        cleaned = trim_all(remainder)
    end

    return trim(prefix .. " " .. cleaned)
end

local function get_retry_limit(options)
    local value = tonumber(options.api_max_retries)
    if not value or value < 0 then value = 5 end
    return math.floor(value)
end

local function get_retry_delay(options)
    local value = tonumber(options.api_retry_delay)
    if not value or value < 0 then value = 0.2 end
    return value
end

local function get_api_timeout(options)
    local value = tonumber(options.api_timeout)
    if not value or value <= 0 then value = 5 end
    return tostring(value)
end

local function format_request_failure(result)
    local status = result and result.status ~= nil and tostring(result.status) or "no result"
    local detail = result and (
        (type(result.error_string) == "string" and result.error_string ~= "" and result.error_string) or
        (type(result.stderr) == "string" and result.stderr ~= "" and result.stderr) or
        nil
    )
    return "API request failed: " .. status .. (detail and (" - " .. detail) or "")
end

local function parse_json_safe(text)
    local ok, json = pcall(utils.parse_json, text)
    if not ok then return nil end
    return json
end

local function apply_title(options, raw_title, label)
    local final_name = apply_trimming(options, raw_title)
    mp.set_property("force-media-title", final_name)
    loghelper.consolelog_info(label .. ": " .. final_name)
    loghelper.osdlog(label .. ": " .. final_name, 1.5)
end

local function cancel_active_request()
    if active_request ~= nil then
        if type(mp.abort_async_command) == "function" then
            pcall(mp.abort_async_command, active_request)
        end
        active_request = nil
    end
end

local function is_stale_path(path)
    return last_path ~= path or not common.is_current_path(path)
end

local function start_async_request(path, args, on_result)
    if is_stale_path(path) then
        return
    end

    local completed = false
    local handle
    handle = mp.command_native_async({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        capture_stderr = true,
        args = args
    }, function(success, result)
        completed = true
        if active_request == handle then
            active_request = nil
        end
        if is_stale_path(path) then
            return
        end
        on_result(success, result)
    end)

    if not completed then
        active_request = handle
    end
end

local function schedule_retry(path, delay, callback)
    mp.add_timeout(delay, function()
        if is_stale_path(path) then
            return
        end
        callback()
    end)
end

local function set_title_from_torrent_metadata(options, path, hash, server_url, retry)
    if is_stale_path(path) then return end

    retry = retry or 0
    local max_retries = get_retry_limit(options)
    local retry_delay = get_retry_delay(options)
    local timeout = get_api_timeout(options)

    start_async_request(path, {
        "curl", "-s", "-m", timeout, "-X", "POST", server_url,
        "-H", "Content-Type: application/x-www-form-urlencoded",
        "-d", "query=" .. hash
    }, function(success, result)
        local request_ok = success and type(result) == "table" and result.status == 0 and
            type(result.stdout) == "string" and result.stdout ~= ""
        if request_ok then
            local json = parse_json_safe(result.stdout)
            local torrent_name
            if type(json) == "table" and type(json.data) == "table" then
                torrent_name = json.data.name
            end

            if type(torrent_name) == "string" and torrent_name ~= "" then
                apply_title(options, torrent_name, "Title set")
                cache_save(options, hash, torrent_name)
                return
            end

            if retry < max_retries then
                loghelper.consolelog_warn("Could not extract name, retrying...")
                schedule_retry(path, retry_delay, function()
                    set_title_from_torrent_metadata(options, path, hash, server_url, retry + 1)
                end)
            else
                loghelper.consolelog_error("Metadata extract failed after retries.")
            end
            return
        end

        local failure = format_request_failure(result)
        if retry < max_retries then
            loghelper.consolelog_warn(failure .. " Retrying...")
            schedule_retry(path, retry_delay, function()
                set_title_from_torrent_metadata(options, path, hash, server_url, retry + 1)
            end)
        else
            loghelper.consolelog_error(failure)
        end
    end)
end

local function set_title_from_stremio_service(options, path, hash, server_url, retry)
    if is_stale_path(path) then return end

    retry = retry or 0
    local max_retries = get_retry_limit(options)
    local retry_delay = get_retry_delay(options)
    local timeout = get_api_timeout(options)

    local file_index = extract_file_index(path, hash)
    if not file_index then
        loghelper.consolelog_warn("Could not find file index in URL")
        return
    end

    local base_url = server_url:gsub("/+$", "") .. "/"
    local stats_url = base_url .. hash .. "/" .. file_index .. "/stats.json"

    start_async_request(path, { "curl", "-s", "-m", timeout, stats_url }, function(success, result)
        local request_ok = success and type(result) == "table" and result.status == 0 and
            type(result.stdout) == "string" and result.stdout ~= ""
        if request_ok then
            local json = parse_json_safe(result.stdout)
            local stream_name = type(json) == "table" and json.streamName or nil

            if type(stream_name) == "string" and stream_name ~= "" then
                apply_title(options, stream_name, "Title set")
                cache_save(options, get_cache_key(path, hash, "stremio"), stream_name)
                return
            end

            if retry < max_retries then
                loghelper.consolelog_warn("streamName not found yet, retrying...")
                schedule_retry(path, retry_delay, function()
                    set_title_from_stremio_service(options, path, hash, server_url, retry + 1)
                end)
            else
                loghelper.consolelog_error("Failed to extract streamName after retries.")
            end
            return
        end

        local failure = format_request_failure(result)
        if retry < max_retries then
            loghelper.consolelog_warn(failure .. " Retrying...")
            schedule_retry(path, retry_delay, function()
                set_title_from_stremio_service(options, path, hash, server_url, retry + 1)
            end)
        else
            loghelper.consolelog_error(failure)
        end
    end)
end

function M.try_cached(options, path, hash)
    if last_path == path then
        if common.is_current_path(path) then
            return true
        end
        last_path = ""
        cancel_active_request()
    end
    if not options.enable_cache then return false end

    cache_load(options)

    local mode = options.use_stremio_service and "stremio" or "torrentmetadata"
    local cached = cache[get_cache_key(path, hash, mode)]
    if not cached and mode == "stremio" then
        cached = cache[hash]
    end
    if cached then
        last_path = path
        cancel_active_request()
        apply_title(options, cached, "Loaded cached title")
        return true
    end
    return false
end

function M.reset()
    last_path = ""
    cancel_active_request()
end

function M.run(options, path, hash, server_url, mode)
    if last_path == path then
        if common.is_current_path(path) then
            return
        end
        last_path = ""
        cancel_active_request()
    end
    last_path = path
    cancel_active_request()

    cache_load(options)
    loghelper.consolelog_debug("Setting title via mode: " .. tostring(mode))

    if mode == "stremio" then
        set_title_from_stremio_service(options, path, hash, server_url)
    else
        set_title_from_torrent_metadata(options, path, hash, server_url)
    end
end

return M