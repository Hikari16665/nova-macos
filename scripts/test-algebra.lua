-- Run from nova-macos root: lua scripts/test-algebra.lua (Lua 5.3+).
package.path = "nova-schema/lua/?.lua;" .. package.path
rime_api = {
    get_user_data_dir = function() return "nova-schema" end,
    get_shared_data_dir = function() return "nova-schema" end,
}
log = { error = error }
local q = require("nova_quanpin")
local T = q._load()

local context = {
    options = { quanpin = true },
    properties = {},
}
function context:get_option(k) return self.options[k] or false end
function context:get_property(k) return self.properties[k] end
function context:set_property(k, v) self.properties[k] = v end

local function has_code(alts, target_code, expected_cost)
    for _, a in ipairs(alts) do
        if a.code == target_code then
            if expected_cost then
                assert(math.abs(a.cost - expected_cost) < 1e-6,
                    string.format("expected cost %.2f for %s, got %.2f", expected_cost, target_code, a.cost))
            end
            return true
        end
    end
    return false
end

local tmp = os.tmpname()
os.remove(tmp)
assert(os.execute("mkdir -p " .. tmp))

local function write_rules(content)
    local f = assert(io.open(tmp .. "/rules.tsv", "w"))
    f:write(content)
    f:close()
end

-- 1. Initially disabled: no algebra fuzzy variants.
local groups0, sig0 = q._groups(context)
assert(not groups0.algebra, "algebra should be off initially")
assert(sig0 == "", "signature should be empty initially")
local alts0 = q._alternates({ raw = "zhan", code = T.code["zhan"], kind = "s" }, groups0)
assert(not has_code(alts0, T.code["zan"]), "zan should not appear without algebra or fuzzy_zcs")

-- 2. Enable algebra plugin with initial (zh/z, n/l), final (an/ang), and syllable (shui/sui).
write_rules([[
# Test algebra rules

initial	zh	z
initial	n	l	1.5
final	an	ang	2
syllable	shui	sui
]])
context.properties.nova_plugins_gen = "1"
context.properties.nova_algebra_dirs = tmp .. "/\n"

local groups1, sig1 = q._groups(context)
assert(groups1.algebra, "algebra group should be enabled")
assert(sig1:find("algebra:", 1, true), "signature should include algebra")

-- initial zh <-> z (cost 1 -> 2.5) and final an <-> ang (cost 2 -> 5.0)
local alts_zhan = q._alternates({ raw = "zhan", code = T.code["zhan"], kind = "s" }, groups1)
assert(has_code(alts_zhan, T.code["zan"], 2.5), "zhan should alternate to zan")
assert(has_code(alts_zhan, T.code["zhang"], 5.0), "zhan should alternate to zhang")
assert(has_code(alts_zhan, T.code["zang"], 7.5), "zhan should alternate to zang")

-- initial n <-> l (cost 1.5 -> 3.75)
local alts_ni = q._alternates({ raw = "ni", code = T.code["ni"], kind = "s" }, groups1)
assert(has_code(alts_ni, T.code["li"], 3.75), "ni should alternate to li")

-- pending initial n -> l
local alts_pend_n = q._alternates({ raw = "n", code = "n", kind = "p" }, groups1)
assert(has_code(alts_pend_n, "l", 3.75), "pending n should alternate to l")

-- syllable shui <-> sui
local alts_shui = q._alternates({ raw = "shui", code = T.code["shui"], kind = "s" }, groups1)
assert(has_code(alts_shui, T.code["sui"], 2.5), "shui should alternate to sui")

-- invalid fuzzy spelling "zuang" -> "zhuang" via zh<->z
local units_zuang = q._tokenize("zuang", "", false, "quanpin", groups1)
assert(#units_zuang == 1 and units_zuang[1].syl == "zhuang", "zuang should segment as zhuang")

-- 3. Hot-reload with updated rules.tsv and bumped nova_plugins_gen.
write_rules("initial\tf\th\n")
context.properties.nova_plugins_gen = "2"
local groups2, sig2 = q._groups(context)
assert(groups2.algebra and sig2 ~= sig1, "signature should change on reload")
local alts_fa = q._alternates({ raw = "fa", code = T.code["fa"], kind = "s" }, groups2)
assert(has_code(alts_fa, T.code["ha"], 2.5), "fa should alternate to ha after reload")
local alts_ni2 = q._alternates({ raw = "ni", code = T.code["ni"], kind = "s" }, groups2)
assert(not has_code(alts_ni2, T.code["li"]), "ni->li should be gone after reload")

-- 4. Disable algebra plugins.
context.properties.nova_plugins_gen = "3"
context.properties.nova_algebra_dirs = ""
local groups3, sig3 = q._groups(context)
assert(not groups3.algebra and sig3 == "", "algebra should be disabled when dirs empty")
local alts_fa3 = q._alternates({ raw = "fa", code = T.code["fa"], kind = "s" }, groups3)
assert(not has_code(alts_fa3, T.code["ha"]), "fa->ha should be gone when disabled")

os.execute("rm -rf " .. tmp)
print("PASS algebra hot-reload and fuzzy matching tests")
