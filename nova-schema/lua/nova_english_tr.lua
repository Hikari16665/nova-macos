-- nova_english_tr -- 中英混输的翻译器：整串是一个英文词时出这个词，排在哪里由 nova_english 过滤器定。
-- 它只是让菜单不空：双拼 will、api 这类解不出中文的输入，没有它菜单是空的，过滤器都不运行。
local english = require("nova_english")

local function func(input, seg, env)
    local ctx = env.engine.context
    if not ctx:get_option("english") or seg.start ~= 0 or seg._end ~= #ctx.input or seg:has_tag("date") then return end
    local word = english.typed(ctx)
    if english.has(word) then
        local cand = Candidate("english", seg.start, seg._end, word, "")
        cand.quality = -100
        yield(cand)
    end
end

return { func = func }
