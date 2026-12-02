-- nova_hooks -- 沙盒化 Lua 钩子插件运行时（type: hook）。
--
-- 会话属性 nova_hooks 列出当前启用的钩子插件目录（每行一个，以 / 或 \ 结尾），
-- nova_plugins_gen 变化时热重载，无需重启 Rime。
-- 每个插件目录下有 hook.lua，返回包含可选回调的表：
--   on_key(key, ctx)            -> true / kAccepted(1) 吃掉按键；0(kRejected) 拒绝；nil/false/kNoop(2) 放行
--   on_translate(input, seg, ctx) -> 返回候选列表（字符串、{ text, comment, type, ... } 表或 Candidate）
--   on_filter(cands, ctx)       -> 原地修改或返回新的候选列表
--   on_commit(text, ctx)        -> 上屏通知
--
-- 沙盒与熔断：
--   - 仅暴露安全全局变量与只读 nova 表（id, dir, read_file）。
--   - 每次调用受 debug.sethook 指令数上限（25,000）与 pcall 保护；超时或报错则记日志并在本代内禁用。

local M = {}

local INSTRUCTION_LIMIT = 25000
local kRejected, kAccepted, kNoop = 0, 1, 2

local loaded_stamp = nil
local plugins = {}
local active_timed_out = false

local function copy_table(src)
    if type(src) ~= "table" then return nil end
    local dst = {}
    for k, v in pairs(src) do dst[k] = v end
    return dst
end

local function make_nova_api(id, dir)
    local function read_file(rel)
        if type(rel) ~= "string" or rel == "" then
            return nil, "invalid path"
        end
        if rel:sub(1, 1) == "/" or rel:sub(1, 1) == "\\" or rel:match("^%a:") or rel:find("\0", 1, true) then
            return nil, "absolute path not allowed"
        end
        for seg in rel:gmatch("[^/\\]+") do
            if seg == ".." then
                return nil, "path traversal not allowed"
            end
        end
        local f, err = io.open(dir .. rel, "rb")
        if not f then return nil, err end
        local data = f:read("a")
        f:close()
        return data
    end

    local backing = {
        id = id,
        dir = dir,
        read_file = read_file,
    }
    return setmetatable({}, {
        __index = backing,
        __newindex = function()
            error("nova is read-only", 2)
        end,
        __metatable = false,
    })
end

local function make_sandbox_env(id, dir)
    local function safe_pcall(f, ...)
        local res = { pcall(f, ...) }
        if not res[1] and active_timed_out then
            error(res[2], 0)
        end
        return table.unpack(res)
    end

    local function safe_xpcall(f, msgh, ...)
        local res = { xpcall(f, msgh, ...) }
        if not res[1] and active_timed_out then
            error(res[2], 0)
        end
        return table.unpack(res)
    end

    return {
        math = copy_table(math),
        string = copy_table(string),
        table = copy_table(table),
        utf8 = copy_table(utf8),
        ipairs = ipairs,
        pairs = pairs,
        next = next,
        tonumber = tonumber,
        tostring = tostring,
        type = type,
        select = select,
        pcall = safe_pcall,
        xpcall = safe_xpcall,
        error = error,
        assert = assert,
        nova = make_nova_api(id, dir),
    }
end

local function call_sandboxed(plugin, hook_name, fn, ...)
    active_timed_out = false
    local prev_hook, prev_mask, prev_count = debug.gethook()
    local function timeout_hook()
        active_timed_out = true
        error("hook instruction limit exceeded (" .. INSTRUCTION_LIMIT .. ")", 2)
    end
    debug.sethook(timeout_hook, "", INSTRUCTION_LIMIT)
    local ok, r1, r2 = pcall(fn, ...)
    if prev_hook then
        debug.sethook(prev_hook, prev_mask, prev_count)
    else
        debug.sethook()
    end
    local timed_out = active_timed_out
    active_timed_out = false
    if timed_out then
        ok = false
        r1 = "hook instruction limit exceeded (" .. INSTRUCTION_LIMIT .. ")"
    end
    if not ok then
        plugin.disabled = true
        if log and log.error then
            log.error(string.format("nova_hooks: disabled '%s' (%s): %s", plugin.id, hook_name, tostring(r1)))
        end
        return false, nil
    end
    return true, r1, r2
end

local function plugin_id_from_dir(dir)
    local trimmed = dir:gsub("[/\\]+$", "")
    return trimmed:match("([^/\\]+)$") or trimmed
end

local function load_plugin(raw_dir)
    local dir = raw_dir:match("[/\\]$") and raw_dir or (raw_dir .. "/")
    local path = dir .. "hook.lua"
    local f = io.open(path, "rb")
    if not f then return nil end
    local code = f:read("a")
    f:close()

    local id = plugin_id_from_dir(dir)
    local plugin = { id = id, dir = dir, hooks = nil, disabled = false }
    local env = make_sandbox_env(id, dir)
    local chunk, load_err = load(code, "@" .. path, "t", env)
    if not chunk then
        plugin.disabled = true
        if log and log.error then
            log.error(string.format("nova_hooks: failed to load '%s': %s", id, tostring(load_err)))
        end
        return nil
    end

    local ok, hooks = call_sandboxed(plugin, "load", chunk)
    if not ok or type(hooks) ~= "table" then
        if ok and log and log.error then
            log.error(string.format("nova_hooks: '%s' hook.lua must return a table", id))
        end
        return nil
    end
    plugin.hooks = hooks
    return plugin
end

function M.sync(ctx)
    local dirs = ctx:get_property("nova_hooks") or ""
    local gen = ctx:get_property("nova_plugins_gen") or ""
    local stamp = gen .. "\n" .. dirs
    if stamp == loaded_stamp then return false end
    loaded_stamp = stamp
    plugins = {}
    if dirs == "" then return true end
    for dir in dirs:gmatch("[^\r\n]+") do
        if dir ~= "" then
            local p = load_plugin(dir)
            if p then
                plugins[#plugins + 1] = p
            end
        end
    end
    return true
end

function M._plugins()
    return plugins
end

local function emit_candidate(item, default_start, default_end)
    if type(item) == "string" then
        yield(Candidate("hook", default_start, default_end, item, ""))
    elseif type(item) == "table" and item._start == nil and item.text ~= nil then
        local cand = Candidate(
            item.type or "hook",
            item.start or default_start,
            item["end"] or item._end or default_end,
            item.text,
            item.comment or ""
        )
        if item.quality then cand.quality = item.quality end
        yield(cand)
    else
        yield(item)
    end
end

-- Processor
local processor = {}

function processor.init(env)
    local ctx = env.engine and env.engine.context
    if ctx and ctx.commit_notifier then
        env.commit_conn = ctx.commit_notifier:connect(function(c)
            M.sync(c)
            if #plugins == 0 then return end
            local text = c:get_commit_text()
            for _, p in ipairs(plugins) do
                if not p.disabled and type(p.hooks.on_commit) == "function" then
                    call_sandboxed(p, "on_commit", p.hooks.on_commit, text, c)
                end
            end
        end)
    end
end

function processor.fini(env)
    if env.commit_conn then
        env.commit_conn:disconnect()
        env.commit_conn = nil
    end
end

function processor.func(key, env)
    local ctx = env.engine.context
    M.sync(ctx)
    if #plugins == 0 then return kNoop end
    for _, p in ipairs(plugins) do
        if not p.disabled and type(p.hooks.on_key) == "function" then
            local ok, res = call_sandboxed(p, "on_key", p.hooks.on_key, key, ctx)
            if ok then
                if res == true or res == kAccepted then
                    return kAccepted
                elseif res == kRejected then
                    return kRejected
                end
            end
        end
    end
    return kNoop
end

-- Translator
local translator = {}

function translator.init(env)
end

function translator.func(input, seg, env)
    local ctx = env.engine.context
    M.sync(ctx)
    if #plugins == 0 then return end
    for _, p in ipairs(plugins) do
        if not p.disabled and type(p.hooks.on_translate) == "function" then
            local ok, res = call_sandboxed(p, "on_translate", p.hooks.on_translate, input, seg, ctx)
            if ok and type(res) == "table" then
                for _, item in ipairs(res) do
                    emit_candidate(item, seg._start, seg._end)
                end
            end
        end
    end
end

-- Filter
local filter = {}

function filter.init(env)
end

function filter.func(translation, env)
    local ctx = env.engine.context
    M.sync(ctx)
    local has_filter = false
    for _, p in ipairs(plugins) do
        if not p.disabled and type(p.hooks.on_filter) == "function" then
            has_filter = true
            break
        end
    end
    if not has_filter then
        for cand in translation:iter() do
            yield(cand)
        end
        return
    end

    local cands = {}
    for cand in translation:iter() do
        cands[#cands + 1] = cand
    end

    for _, p in ipairs(plugins) do
        if not p.disabled and type(p.hooks.on_filter) == "function" then
            local ok, res = call_sandboxed(p, "on_filter", p.hooks.on_filter, cands, ctx)
            if ok and type(res) == "table" then
                cands = res
            end
        end
    end

    for _, cand in ipairs(cands) do
        emit_candidate(cand, 0, 0)
    end
end

M.processor = processor
M.translator = translator
M.filter = filter

return M
