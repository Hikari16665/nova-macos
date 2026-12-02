-- Run from nova-macos/: lua scripts/test-hotkeys.lua (Lua 5.3+).
package.path = "nova-schema/lua/?.lua;" .. package.path

local hotkeys = require("nova_hotkeys")

local LEFT, RIGHT = 0xff51, 0xff53
local TAB, ISO_LEFT_TAB = 0xff09, 0xfe20
local SPACE = 0x20
local MINUS, EQUAL = 0x2d, 0x3d
local BRACKET_LEFT, BRACKET_RIGHT = 0x5b, 0x5d
local COMMA, PERIOD = 0x2c, 0x2e
local PAGE_UP, PAGE_DOWN = 0xff55, 0xff56

local function make_key(code, mods)
    mods = mods or {}
    return {
        keycode = code,
        shift = function() return mods.shift == true end,
        alt = function() return mods.alt == true end,
        ctrl = function() return mods.ctrl == true end,
    }
end

local function make_ctx()
    local ctx = { properties = {}, options = {} }
    function ctx:get_property(k) return self.properties[k] end
    function ctx:set_property(k, v) self.properties[k] = v end
    function ctx:get_option(k) return self.options[k] == true end
    function ctx:set_option(k, v) self.options[k] = v end
    return ctx
end

local passed = 0
local function check(cond, msg)
    assert(cond, msg)
    passed = passed + 1
end

local function check_action(key, ctx, exp_act, exp_step, exp_class, label)
    local act, step, class = hotkeys.action(key, ctx)
    check(act == exp_act, string.format("%s: expected action=%s got=%s", label, tostring(exp_act), tostring(act)))
    check(step == exp_step, string.format("%s: expected step=%s got=%s", label, tostring(exp_step), tostring(step)))
    check(class == exp_class, string.format("%s: expected class=%s got=%s", label, tostring(exp_class), tostring(class)))
end

local tmp_root = os.tmpname()
os.remove(tmp_root)
local p1_dir = tmp_root .. "/keymap1/"
assert(os.execute('mkdir -p "' .. p1_dir .. '"'))

local function write_file(p, content)
    local f = assert(io.open(p, "wb"))
    f:write(content)
    f:close()
end

-- 1. Default behavior when nova_keymap_dirs is empty
do
    local ctx = make_ctx()
    ctx:set_property("nova_keymap_dirs", "")
    ctx:set_property("nova_plugins_gen", "1")

    check_action(make_key(LEFT), ctx, "letter", -1, "plain", "default left")
    check_action(make_key(RIGHT), ctx, "letter", 1, "plain", "default right")
    check_action(make_key(LEFT, { alt = true }), ctx, "syllable", -1, "alt", "default alt+left")
    check_action(make_key(RIGHT, { ctrl = true }), ctx, "syllable", 1, "ctrl", "default ctrl+right")
    check_action(make_key(TAB), ctx, "focus", 1, "tab", "default tab")
    check_action(make_key(TAB, { shift = true }), ctx, "focus", -1, "tab", "default shift+tab")
    check_action(make_key(ISO_LEFT_TAB), ctx, "focus", -1, "tab", "default iso_left_tab")
    check_action(make_key(BRACKET_LEFT), ctx, "resize", -1, "brackets", "default [")
    check_action(make_key(BRACKET_RIGHT), ctx, "resize", 1, "brackets", "default ]")
    check_action(make_key(string.byte("h"), { ctrl = true }), ctx, nil, nil, nil, "default ctrl+h unbound")
end

-- 2. kb_<action>_<preset> options still work when nova_keymap_dirs is empty
do
    local ctx = make_ctx()
    ctx:set_property("nova_keymap_dirs", "")
    ctx:set_property("nova_plugins_gen", "1")
    ctx:set_option("kb_resize_comma", true)

    check_action(make_key(COMMA), ctx, "resize", -1, "comma", "kb_resize_comma ,")
    check_action(make_key(PERIOD), ctx, "resize", 1, "comma", "kb_resize_comma .")
    check_action(make_key(BRACKET_LEFT), ctx, nil, -1, "brackets", "kb_resize_comma disables [")
end

-- 3. Load temp keys.yaml with preset override + custom bindings
do
    write_file(p1_dir .. "keys.yaml", [[
# custom keymap
focus: alt
bindings:
  ctrl+h: focus:-1
  ctrl+l: focus:1
  alt+left: syllable:-1
]])
    local ctx = make_ctx()
    ctx:set_property("nova_keymap_dirs", p1_dir .. "\n")
    ctx:set_property("nova_plugins_gen", "2")

    -- Preset override: focus: alt
    check_action(make_key(RIGHT, { alt = true }), ctx, "focus", 1, "alt", "plugin focus: alt right")
    -- Tab is no longer focus when focus is overridden
    check_action(make_key(TAB), ctx, nil, 1, "tab", "plugin focus override disables tab")
    -- Explicit bindings take precedence over preset overrides
    check_action(make_key(LEFT, { alt = true }), ctx, "syllable", -1, "alt", "explicit binding beats preset")
    -- Custom bindings
    check_action(make_key(string.byte("h"), { ctrl = true }), ctx, "focus", -1, "custom", "custom ctrl+h")
    check_action(make_key(string.byte("l"), { ctrl = true }), ctx, "focus", 1, "custom", "custom ctrl+l")
    -- Unoverridden defaults still work
    check_action(make_key(LEFT), ctx, "letter", -1, "plain", "plugin keeps default letter")
    check_action(make_key(BRACKET_LEFT), ctx, "resize", -1, "brackets", "plugin keeps default resize")

    -- 4. Hot-reload when nova_plugins_gen changes
    write_file(p1_dir .. "keys.yaml", [[
resize: comma
bindings:
  ctrl+j: focus:1
]])
    -- Without bumping gen, cached bindings remain
    check_action(make_key(string.byte("h"), { ctrl = true }), ctx, "focus", -1, "custom", "cached before gen bump")

    -- Bump nova_plugins_gen -> reloads keys.yaml
    ctx:set_property("nova_plugins_gen", "3")
    check_action(make_key(string.byte("h"), { ctrl = true }), ctx, nil, nil, nil, "reloaded removes ctrl+h")
    check_action(make_key(string.byte("j"), { ctrl = true }), ctx, "focus", 1, "custom", "reloaded adds ctrl+j")
    check_action(make_key(COMMA), ctx, "resize", -1, "comma", "reloaded resize: comma")
    check_action(make_key(TAB), ctx, "focus", 1, "tab", "reloaded restores default focus tab")

    -- Clearing nova_keymap_dirs + bumping gen restores all defaults
    ctx:set_property("nova_keymap_dirs", "")
    ctx:set_property("nova_plugins_gen", "4")
    check_action(make_key(string.byte("j"), { ctrl = true }), ctx, nil, nil, nil, "cleared removes ctrl+j")
    check_action(make_key(BRACKET_LEFT), ctx, "resize", -1, "brackets", "cleared restores [")

    -- 5. Mode switching, paging, and first/last character commit bindings
    write_file(p1_dir .. "keys.yaml", [[
bindings:
  ctrl+space: toggle_ascii
  ctrl+.: toggle_punct
  shift+space: toggle_full_shape
  minus: page:-1
  equal: page:1
  bracketleft: select_char:-1
  bracketright: select_char:1
  pgup: page:-1
  pgdn: page:1
]])
    ctx:set_property("nova_keymap_dirs", p1_dir .. "\n")
    ctx:set_property("nova_plugins_gen", "5")

    check_action(make_key(SPACE, { ctrl = true }), ctx, "toggle_ascii", 1, "custom", "binding ctrl+space")
    check_action(make_key(PERIOD, { ctrl = true }), ctx, "toggle_punct", 1, "custom", "binding ctrl+.")
    check_action(make_key(SPACE, { shift = true }), ctx, "toggle_full_shape", 1, "custom", "binding shift+space")
    check_action(make_key(MINUS), ctx, "page", -1, "custom", "binding minus page:-1")
    check_action(make_key(EQUAL), ctx, "page", 1, "custom", "binding equal page:1")
    check_action(make_key(BRACKET_LEFT), ctx, "select_char", -1, "brackets", "binding bracketleft select_char:-1")
    check_action(make_key(BRACKET_RIGHT), ctx, "select_char", 1, "brackets", "binding bracketright select_char:1")
    check_action(make_key(PAGE_UP), ctx, "page", -1, "custom", "binding pgup page:-1")
    check_action(make_key(PAGE_DOWN), ctx, "page", 1, "custom", "binding pgdn page:1")
end

os.execute('rm -rf "' .. tmp_root .. '"')
print(string.format("PASS %d nova_hotkeys checks", passed))
