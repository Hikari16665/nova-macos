-- Run from the repo root: lua scripts/test-english.lua (Lua 5.3+).
-- Uses the real quanpin table and English dictionaries. Rime's translator is a
-- stub: this checks English routing and preservation of the upstream Chinese tree.
package.path = "nova-schema/lua/?.lua;" .. package.path
rime_api = { get_user_data_dir = function() return "nova-schema" end,
             get_shared_data_dir = function() return "nova-schema" end }
log = { error = error }
Segment = function(a, b) return { _start = a, _end = b } end
Set = function(t) return t end
Candidate = function(kind, a, b, text) return { type = kind, _start = a, _end = b, text = text } end
local function stream(candidates)
    return { iter = function() local i = 0; return function() i = i + 1; return candidates[i] end end }
end
local q = require("nova_quanpin")
q._load()
local english = require("nova_english")
local context = { options = { quanpin = true, english = true }, properties = {} }
function context:get_option(k) return self.options[k] or false end
function context:get_property(k) return self.properties[k] end
function context:set_property(k, v) self.properties[k] = v end
local seg
context.composition = { empty = function() return false end, back = function() return seg end }
local translations = { woys = "我用", vege = "这个", wode = "我的", lldkle = "来到了", mytmkl = "明天开",
                       xxdlma = "写代码", hfhk = "很好" }
Component = { Translator = function() return { query = function(_, code)
    return stream({ { text = translations[code] or "中文", _end = #code, type = "sentence" } })
end } end }
local env = { engine = { context = context } }
english.init(env)
local n = 0
local function run(raw, expected, fuzzy, tree)
    context.options.fuzzy_zcs, context.options.fuzzy_nasal = fuzzy, fuzzy
    local units = q._tokenize(raw, "", false, "quanpin", fuzzy and { zcs = true, nasal = true } or nil)
    local code = ""
    for _, u in ipairs(units) do code = code .. u.code end
    context.input = code
    seg = { _start = 0, _end = #code, has_tag = function(_, tag) return tag == "abc" end }
    context.properties = { nova_qp_raw = raw, nova_tree = tree or "0\n0\n" }
    local original = context.properties.nova_tree
    local candidates = {}
    yield = function(c) candidates[#candidates + 1] = c end
    english.func(stream({ Candidate("sentence", 0, #code, "保留中文树") }), env)
    assert(candidates[1].text == (expected or "保留中文树"), raw .. ": " .. candidates[1].text)
    if not expected then assert(context.properties.nova_tree == original, raw .. ": tree overwritten") end
    n = n + 1
end
for _, raw in ipairs { "fnag", "bifnagshuo", "fnagfa", "zhegefnag", "zhegefnagfa", "zhegezhognwen",
    "shagnhai", "xniagfa", "chnagjian", "gognzuo", "zhegeshagnwu", "qingwnebifnagshuo",
    "fnagzhogn", "fnagshagnzhogn", "fnagzhognshagnchnag", "fnagf", "zhegefnagf", "beij" } do run(raw) end
for _, raw in ipairs { "zuang", "suang", "zhegezuang", "zhegesuang", "zuangsuang", "zuangsuangzuang" } do run(raw, nil, true) end
for _, raw in ipairs { "python", "wifi", "because", "pyth" } do run(raw, raw) end
for raw, text in pairs { woyongpythonxiedaima = "我用python写代码", zhegeprompthenhao = "这个prompt很好",
    wodeiphone = "我的iphone", laidaoletokyo = "来到了tokyo", mingtiankaimeeting = "明天开meeting",
    zhegeqwerty = "这个qwerty", zhegegguf = "这个gguf", woyongvllm = "我用vllm", zhegepytorch = "这个pytorch" } do run(raw, text) end
run("make", nil, false, "0")
run("yigen")
run("lianggen")
run("suoyin")
run("namen")
run("meeting", "meeting", false, "0\n0\n0")
run("python", nil, false, "1\tuser-chosen")
-- 日期（#40 osj：recognizer 先处理 j 时 nova_qp_raw 仍是 os，seg 同时带 abc 和 date 标签）和符号表（osx）不被英文抢首位。
do
    context.input = "osj"
    seg = { _start = 0, _end = 3, has_tag = function(_, tag) return tag == "abc" or tag == "date" end }
    context.properties = { nova_qp_raw = "os", nova_tree = "" }
    local candidates = {}
    yield = function(c) candidates[#candidates + 1] = c end
    english.func(stream({ Candidate("date", 0, 3, "12:34") }), env)
    assert(candidates[1].text == "12:34", "osj date: " .. candidates[1].text)
    assert(context.properties.nova_tree == "", "osj date: tree overwritten")
    n = n + 1
end
do
    context.input = "osx"
    seg = { _start = 0, _end = 3, has_tag = function(_, tag) return tag == "abc" end }
    context.properties = { nova_qp_raw = "osx", nova_tree = "" }
    local candidates = {}
    yield = function(c) candidates[#candidates + 1] = c end
    english.func(stream({ Candidate("nova_phrase", 0, 3, "±") }), env)
    assert(candidates[1].text == "±", "osx symbol: " .. candidates[1].text)
    assert(context.properties.nova_tree == "", "osx symbol: tree overwritten")
    n = n + 1
end
context.options.english = false
run("python")
print("PASS " .. n .. " English routing/tree regression cases")
