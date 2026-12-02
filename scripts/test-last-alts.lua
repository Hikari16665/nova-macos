-- Run from the repo root: lua scripts/test-last-alts.lua (Lua 5.3+).
-- 开关 last_alts（nova_last_alts.lua）：最后一块的备选怎么放进树、什么时候不动。
package.path = "nova-schema/lua/?.lua;" .. package.path
log = { error = error }
local m = require("nova_last_alts")

local function tree(...) return table.concat({ ... }, "\n") end
local function alt(text, to, from) return text .. "\31\31" .. to .. (from and ("\31" .. from) or "") end
local function prop(input, ...) return table.concat({ input, ... }, "\n") end

local input = "vsgojwrf"
local list = "4:8\t" .. table.concat({ alt("佳人", 8), alt("家人", 8), alt("嫁人", 8), alt("加", 6) }, "\t")

-- 1. 只有最后一块带备选（o），编号从 1 起；橙块原来的备选去掉，标记 o 去掉、u 留着；最后一块的字不进备选。
local before = tree("0ua0\t0\t4\tvsgo\t中过\31\t" .. alt("中国", 4), "0a0\t4\t8\tjwrf\t家人\31")
local after = m._apply(before, prop(input, "0:8\t" .. alt("错", 8), list), input)
assert(after == tree("0ua0\t0\t4\tvsgo\t中过\31", "0oa0\t4\t8\tjwrf\t家人\31\t" ..
    table.concat({ alt("佳人", 8), alt("嫁人", 8), alt("加", 6) }, "\t")), after)

-- 2. 最后一块原有的备选（GPT-2 给的）排在前面，去重；最多 6 个。
local many = "4:8\t" .. table.concat({ alt("a", 8), alt("b", 8), alt("c", 8), alt("d", 8), alt("e", 8), alt("f", 8), alt("g", 8) }, "\t")
after = m._apply(tree("0uoa0\t4\t8\tjwrf\t家人\31\t" .. alt("c", 8)), prop(input, many), input)
assert(after == tree("0uoa0\t4\t8\tjwrf\t家人\31\t" ..
    table.concat({ alt("c", 8), alt("a", 8), alt("b", 8), alt("d", 8), alt("e", 8), alt("f", 8) }, "\t")), after)

-- 3. 别的块上覆盖到末尾的备选（单字组词的整段词）挪到最后一块。
after = m._apply(tree("0oa0\t0\t2\txy\t星\31\t" .. alt("星语", 4, 0), "0a0\t2\t4\tyu\t雨\31"),
                 prop("xyyu", "2:4\t" .. alt("语", 4)), "xyyu")
assert(after == tree("0a0\t0\t2\txy\t星\31", "0oa0\t2\t4\tyu\t雨\31\t" .. alt("星语", 4, 0) .. "\t" .. alt("语", 4)), after)

-- 4. 不动：有焦点、辅助码筛字、打错键的原样字母、最后一块用户选过、输入对不上、范围对不上。
local base = tree("0a0\t0\t4\tvsgo\t中国\31", "0a0\t4\t8\tjwrf\t家人\31")
local p = prop(input, list)
assert(m._apply(base, p, input) ~= nil)
assert(m._apply(tree("0fa0\t0\t4\tvsgo\t中国\31", "0a0\t4\t8\tjwrf\t家人\31"), p, input) == nil)
assert(m._apply(tree("0xoa0\t0\t4\tvsgo\t中国\31\t" .. alt("钟", 2), "0a0\t4\t8\tjwrf\t家人\31"), p, input) == nil)
assert(m._apply(tree("0a0\t0\t4\tvsgo\t中国\31", "0toua0\t4\t8\tjwrf\tjwrf\31\t" .. alt("x", 8)), p, input) == nil)
assert(m._apply(tree("0a0\t0\t4\tvsgo\t中国\31", "1a0\t4\t8\tjwrf\t家人\31"), p, input) == nil)
assert(m._apply(base, prop("vsgojw", list), input) == nil)
assert(m._apply(tree("0a0\t0\t2\tvs\t中\31", "0a0\t2\t8\tgojwrf\t国家人\31"), p, input) == nil)
assert(m._apply(base, "", input) == nil)

print("test-last-alts: ok")
