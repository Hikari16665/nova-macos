-- nova_hotkeys -- 输入中改错用的按键，在设置面板里换。
-- 四个动作，每个从一小组预设里选一种：
--   letter   光标逐个字母移动        plain（←/→，默认）、alt（Option/Alt+←/→）、ctrl（Ctrl+←/→）、shift（Shift+←/→）
--   syllable 光标按音节跳            plain、alt、ctrl、shift；默认 alt 和 ctrl 都认（Mac 用 Option，Windows 用 Ctrl）
--   focus    换焦点词块（往后/往前） tab（Tab/Shift+Tab，默认）、shift、alt、ctrl、plain
--   resize   伸缩焦点块（让出/并进） brackets（[ ]，默认）、comma（, .）、shift
-- 前端（Mac NovaSettings.swift、Windows NovaOptions.h）把选中的预设设成 Rime 选项 kb_<动作>_<预设>，
-- 同一动作的其余预设设成假；一个都没设时用默认。两个动作不会选到同一组键，前端负责；万一撞了，按上面的顺序先到先得。
-- nova_quanpin（全拼、别家双拼的拼音光标）和 nova_tree_keys 都用这里判断按的是哪个动作。

local LEFT, RIGHT = 0xff51, 0xff53
local UP, DOWN = 0xff52, 0xff54
local HOME, PAGE_UP, PAGE_DOWN, END = 0xff50, 0xff55, 0xff56, 0xff57
local TAB, ISO_LEFT_TAB = 0xff09, 0xfe20
local RETURN, BACKSPACE, DELETE, ESCAPE, SPACE = 0xff0d, 0xff08, 0xffff, 0xff1b, 0x20
local COMMA, PERIOD, BRACKET_LEFT, BRACKET_RIGHT = 0x2c, 0x2e, 0x5b, 0x5d

local ORDER = { "letter", "syllable", "focus", "resize" }
local PRESETS = {
    letter = { "plain", "alt", "ctrl", "shift" },
    syllable = { "plain", "alt", "ctrl", "shift" },
    focus = { "tab", "shift", "alt", "ctrl", "plain" },
    resize = { "brackets", "comma", "shift" },
}
local PRESET_SET = {}
for name, list in pairs(PRESETS) do
    local set = {}
    for _, p in ipairs(list) do set[p] = true end
    PRESET_SET[name] = set
end

local BINDING_ACTIONS = {
    letter = true,
    syllable = true,
    focus = true,
    resize = true,
    toggle_ascii = true,
    toggle_punct = true,
    toggle_full_shape = true,
    page = true,
    select_char = true,
}

local DEFAULT = {
    letter = { plain = true },
    syllable = { alt = true, ctrl = true },
    focus = { tab = true },
    resize = { brackets = true },
}

local KEY_CODES = {
    left = LEFT, right = RIGHT, up = UP, down = DOWN,
    home = HOME, ["end"] = END,
    page_up = PAGE_UP, pageup = PAGE_UP, pgup = PAGE_UP,
    page_down = PAGE_DOWN, pagedown = PAGE_DOWN, pgdn = PAGE_DOWN,
    tab = TAB, ["return"] = RETURN, enter = RETURN,
    backspace = BACKSPACE, delete = DELETE, del = DELETE,
    escape = ESCAPE, esc = ESCAPE, space = SPACE,
    comma = COMMA, period = PERIOD,
    bracketleft = BRACKET_LEFT, bracket_left = BRACKET_LEFT,
    bracketright = BRACKET_RIGHT, bracket_right = BRACKET_RIGHT,
    semicolon = 0x3b, minus = 0x2d, equal = 0x3d, slash = 0x2f, backslash = 0x5c,
}

local function make_sig(ctrl, alt, shift, code)
    if code == ISO_LEFT_TAB then
        code = TAB
        shift = true
    elseif code >= 0x41 and code <= 0x5a then
        code = code + 0x20
    end
    return (ctrl and "c" or "") .. (alt and "a" or "") .. (shift and "s" or "") .. ":" .. tostring(code)
end

local function key_sig(key)
    return make_sig(key:ctrl() and true or false, key:alt() and true or false, key:shift() and true or false, key.keycode)
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function unquote(s)
    if #s >= 2 then
        local first, last = s:sub(1, 1), s:sub(-1, -1)
        if (first == '"' and last == '"') or (first == "'" and last == "'") then
            return s:sub(2, -2)
        end
    end
    return s
end

local function parse_key_spec(spec)
    spec = trim(spec)
    if spec == "" then return nil end
    local ctrl, alt, shift = false, false, false
    local parts = {}
    if spec == "+" then
        parts[1] = "+"
    else
        local start = 1
        while true do
            local pos = spec:find("+", start, true)
            if not pos then
                parts[#parts + 1] = spec:sub(start)
                break
            end
            parts[#parts + 1] = spec:sub(start, pos - 1)
            start = pos + 1
        end
    end
    if #parts == 0 then return nil end
    for i = 1, #parts - 1 do
        local mod = trim(parts[i]):lower()
        if mod == "ctrl" or mod == "control" then
            ctrl = true
        elseif mod == "alt" or mod == "option" or mod == "opt" or mod == "meta" then
            alt = true
        elseif mod == "shift" then
            shift = true
        else
            return nil
        end
    end
    local key_part = trim(parts[#parts])
    if key_part == "" then return nil end
    local lower = key_part:lower()
    local code = KEY_CODES[lower]
    if not code and lower == "iso_left_tab" then
        code = ISO_LEFT_TAB
    end
    if not code and #key_part == 1 then
        local b = string.byte(key_part)
        if b >= 0x21 and b <= 0x7e then code = b end
    end
    if not code then return nil end
    return make_sig(ctrl, alt, shift, code)
end

local loaded_stamp = nil
local plugin_presets = {}
local plugin_bindings = {}
local pending_punctuation = false

local function load_keys_yaml(path)
    local f = io.open(path, "rb")
    if not f then return end
    local content = f:read("*a")
    f:close()
    if not content then return end
    local in_bindings = false
    for raw_line in content:gmatch("[^\n]+") do
        local line = raw_line:gsub("\r$", "")
        if not line:match("^%s*$") and not line:match("^%s*#") then
            line = line:gsub("%s+#.*$", "")
            local indent, rest = line:match("^(%s*)(.*)$")
            local k, v = rest:match("^([^:]+):(.*)$")
            if k then
                k = unquote(trim(k))
                v = unquote(trim(v))
                if #indent == 0 then
                    if k == "bindings" and v == "" then
                        in_bindings = true
                    else
                        in_bindings = false
                        if k == "pending_punctuation" and v == "true" then
                            pending_punctuation = true
                        end
                        if PRESET_SET[k] and PRESET_SET[k][v] then
                            plugin_presets[k] = v
                        end
                    end
                elseif in_bindings then
                    local sig = parse_key_spec(k)
                    local act, step_str = v:match("^([%w_]+):([+-]?%d+)$")
                    if not act then act = v:match("^([%w_]+)$") end
                    if sig and act and BINDING_ACTIONS[act] then
                        plugin_bindings[sig] = {
                            action = act,
                            step = step_str and tonumber(step_str) or 1,
                        }
                    end
                end
            end
        end
    end
end

local function sync(ctx)
    local dirs = ctx and ctx:get_property("nova_keymap_dirs") or ""
    local gen = ctx and ctx:get_property("nova_plugins_gen") or ""
    local stamp = gen .. "\n" .. dirs
    if stamp == loaded_stamp then return end
    loaded_stamp = stamp
    plugin_presets = {}
    plugin_bindings = {}
    pending_punctuation = false
    if dirs == "" then return end
    for dir in dirs:gmatch("[^\r\n]+") do
        if dir ~= "" then
            local path = dir:match("[/\\]$") and dir or (dir .. "/")
            load_keys_yaml(path .. "keys.yaml")
        end
    end
end

local function punctuation_pending(ctx)
    sync(ctx)
    return pending_punctuation
end

-- 按键属于哪组键（plain shift alt ctrl tab brackets comma），以及方向：往左/往前/让出是 -1。
local function key_class(key)
    local code = key.keycode
    local shift, alt, ctrl = key:shift(), key:alt(), key:ctrl()
    if code == LEFT or code == RIGHT then
        local step = code == LEFT and -1 or 1
        local count = (shift and 1 or 0) + (alt and 1 or 0) + (ctrl and 1 or 0)
        if count == 0 then return "plain", step end
        if count > 1 then return nil end
        return shift and "shift" or alt and "alt" or "ctrl", step
    end
    if code == TAB or code == ISO_LEFT_TAB then
        if alt or ctrl then return nil end
        return "tab", (shift or code == ISO_LEFT_TAB) and -1 or 1
    end
    if shift or alt or ctrl then return nil end
    if code == BRACKET_LEFT or code == BRACKET_RIGHT then return "brackets", code == BRACKET_LEFT and -1 or 1 end
    if code == COMMA or code == PERIOD then return "comma", code == COMMA and -1 or 1 end
    return nil
end

local function assigned(ctx, action, class)
    local any = false
    for _, preset in ipairs(PRESETS[action]) do
        if ctx and ctx:get_option("kb_" .. action .. "_" .. preset) then
            if preset == class then return true end
            any = true
        end
    end
    return not any and DEFAULT[action][class] == true
end

-- 返回 动作, 方向, 键组。键组是上面几组之一、但没分给任何动作时，动作为 nil。
local function action(key, ctx)
    sync(ctx)
    local binding = plugin_bindings[key_sig(key)]
    local class, step = key_class(key)
    if binding then
        return binding.action, binding.step, class or "custom"
    end
    if not class then return nil end
    for _, name in ipairs(ORDER) do
        if plugin_presets[name] == class then return name, step, class end
    end
    for _, name in ipairs(ORDER) do
        if not plugin_presets[name] and assigned(ctx, name, class) then
            return name, step, class
        end
    end
    return nil, step, class
end

return { action = action, pending_punctuation = punctuation_pending }
