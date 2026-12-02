-- Run from nova-macos: lua scripts/test-phrases.lua (Lua 5.3+).
package.path = "nova-schema/lua/?.lua;" .. package.path

local tmp_root = os.tmpname()
os.remove(tmp_root)
local user_dir = tmp_root .. "/user"
local p1_dir = tmp_root .. "/p1/"
local p2_dir = tmp_root .. "/p2/"
assert(os.execute(string.format('mkdir -p "%s" "%s" "%s"', user_dir, p1_dir, p2_dir)))

local function write_file(path, content)
    local f = assert(io.open(path, "w"))
    f:write(content)
    f:close()
end

rime_api = {
    get_user_data_dir = function() return user_dir end,
    get_shared_data_dir = function() return "nova-schema" end,
}
log = { error = error }
Candidate = function(kind, a, b, text, comment)
    return { type = kind, start = a, _end = b, text = text, comment = comment }
end

write_file(user_dir .. "/nova_phrases.txt", table.concat({
    "# user phrases",
    "用户首选\tabc",
    "重复词\tabc",
    "仅用户\tuonly",
}, "\n") .. "\n")

write_file(p1_dir .. "phrases.tsv", table.concat({
    "# plugin 1",
    "重复词\tabc\t100",
    "插件一词\tabc",
    "仅插件一\tpone",
}, "\n") .. "\n")

write_file(p2_dir .. "phrases.tsv", table.concat({
    "# plugin 2",
    "插件一词\tabc",
    "插件二词\tabc",
    "仅插件二\tptwo",
}, "\n") .. "\n")

local phrases = require("nova_phrases")

local context = { options = { english = false }, properties = {} }
function context:get_option(k) return self.options[k] or false end
function context:get_property(k) return self.properties[k] end
function context:set_property(k, v) self.properties[k] = v end

local env = {
    engine = {
        context = context,
        schema = { config = { get_map = function() return nil end } },
    },
}

local function query(code)
    local seg = { start = 0, _end = #code, has_tag = function(_, tag) return tag == "abc" end }
    local out = {}
    yield = function(c) out[#out + 1] = c.text end
    phrases.func(code, seg, env)
    return out
end

local function assert_list(got, want, label)
    assert(#got == #want, string.format("%s: expected %d items, got %d (%s)",
        label, #want, #got, table.concat(got, ",")))
    for i = 1, #want do
        assert(got[i] == want[i], string.format("%s[%d]: expected %q, got %q", label, i, want[i], got[i]))
    end
end

-- 1. Init with two enabled phrase plugins.
context:set_property("nova_plugins_gen", "1")
context:set_property("nova_phrases_dirs", p1_dir .. "\n" .. p2_dir .. "\n" .. tmp_root .. "/missing/\n")
phrases.init(env)

assert_list(query("abc"), { "用户首选", "重复词", "插件一词", "插件二词" }, "user precedence + dedup")
assert_list(query("uonly"), { "仅用户" }, "user-only phrase")
assert_list(query("pone"), { "仅插件一" }, "plugin 1 phrase")
assert_list(query("ptwo"), { "仅插件二" }, "plugin 2 phrase")

-- 2. Turning plugin 1 off removes its phrases immediately without restart.
context:set_property("nova_plugins_gen", "2")
context:set_property("nova_phrases_dirs", p2_dir .. "\n")
assert_list(query("pone"), {}, "plugin 1 removed immediately")
assert_list(query("ptwo"), { "仅插件二" }, "plugin 2 still active")
assert_list(query("abc"), { "用户首选", "重复词", "插件一词", "插件二词" }, "p2 still has 插件一词 and 插件二词")

-- 3. Turning all plugins off removes all plugin phrases, keeps user phrases.
context:set_property("nova_plugins_gen", "3")
context:set_property("nova_phrases_dirs", "")
assert_list(query("ptwo"), {}, "plugin 2 removed immediately")
assert_list(query("abc"), { "用户首选", "重复词" }, "user phrases preserved")
assert_list(query("uonly"), { "仅用户" }, "user-only preserved")

-- 4. Bumping nova_plugins_gen with updated phrases.tsv reloads immediately.
write_file(p1_dir .. "phrases.tsv", "热更新词\thot\n")
context:set_property("nova_plugins_gen", "4")
context:set_property("nova_phrases_dirs", p1_dir .. "\n")
assert_list(query("hot"), { "热更新词" }, "hot reload on gen bump")
assert_list(query("pone"), {}, "old p1 phrase gone after reload")

os.execute(string.format('rm -rf "%s"', tmp_root))
print("PASS all phrase plugin tests")
