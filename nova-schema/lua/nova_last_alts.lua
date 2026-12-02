-- nova_last_alts -- 开关 last_alts（默认关，nova-macos#33、nova-windows#10）：没有焦点时，最后一个词的备选
-- 总列在它下面，数字键直接选，不用先按 Tab 移过去。
--
-- 数字键只对一组备选：开关打开、没有焦点时，只有最后一块带备选（标记 o），编号总是从 1 起；
-- 别的橙、紫块照旧上色，但不再列备选，要改它们按 Tab 移过去（有焦点时一切照旧，数字键选焦点块）。
-- 1 是第一个备选，不是块里现在的字（和焦点块的备选一样；空格上屏的是块里现在的字）。
--
-- 备选由 nova_sentences 算好写在 nova_last_alts（格式见那里的 last_alts_property），这里只按最后一块的范围取用：
-- 排在 nova_lm_filter、nova_pairs_filter 后面，这时最后一块的字和范围已经定了（GPT-2 可能重选了字）。
-- 先放块原有的备选（GPT-2 给橙块的备选、单字组词学到的词），再接 nova_sentences 的，去掉和块里的字相同的，
-- 最多 MAX_ALTS 个。别的块上一直覆盖到末尾的备选（单字组词学到的整段词）挪到最后一块，仍能用数字选。
--
-- 不动的情况：开关关着；有焦点（f）；有辅助码筛字的块（x）或打错键的原样字母块（t），这时数字键归它们；
-- 最后一块是用户选过的；首选是英文（nova_english 换了树）；nova_last_alts 不是这次输入的。

local MAX_ALTS = 6  -- 和 nova_sentences 焦点块一页的个数一样

local function split(s, sep)
    local parts = {}
    for part in (s .. sep):gmatch("(.-)" .. sep) do parts[#parts + 1] = part end
    return parts
end

-- 标记里 a（块的年龄）之前的部分，和从 a 起的部分。
local function head_of(flags)
    local at = flags:find("a", 1, true)
    return at and flags:sub(1, at - 1) or flags, at and flags:sub(at) or ""
end

local function text_of(f)
    return f:match("^[^\31]*")
end

-- 备选的止（第 3 段）。
local function end_of(f)
    return tonumber(split(f, "\31")[3] or "")
end

-- 返回新树；不该改时返回 nil。
local function apply(tree, prop, input)
    if tree == "" or tree == "\n" or prop == "" then return nil end
    local lines = split(prop, "\n")
    if lines[1] ~= input then return nil end
    local lists = {}
    for i = 2, #lines do
        local fields = split(lines[i], "\t")
        lists[fields[1]] = { table.unpack(fields, 2) }
    end
    local blocks = {}
    for _, line in ipairs(split(tree, "\n")) do
        local fields = split(line, "\t")
        if #fields < 5 then return nil end
        if head_of(fields[1]):find("[ftx]") then return nil end
        blocks[#blocks + 1] = fields
    end
    if #blocks == 0 then return nil end
    local last = blocks[#blocks]
    if head_of(last[1]):sub(1, 1) == "1" then return nil end
    local list = lists[last[2] .. ":" .. last[3]]
    if not list then return nil end
    local stop = tonumber(last[3])
    local alts, seen = {}, { [text_of(last[5])] = true }
    local function add(f)
        local text = text_of(f)
        if text and text ~= "" and not seen[text] and #alts < MAX_ALTS then
            seen[text] = true
            alts[#alts + 1] = f
        end
    end
    for k = 6, #last do add(last[k]) end
    for i = 1, #blocks - 1 do
        for k = 6, #blocks[i] do
            if end_of(blocks[i][k]) == stop then add(blocks[i][k]) end
        end
    end
    for _, f in ipairs(list) do add(f) end
    if #alts == 0 then return nil end
    local out = {}
    for i, fields in ipairs(blocks) do
        local head, tail = head_of(fields[1])
        head = head:gsub("o", "")
        local kept = { head .. (i == #blocks and "o" or "") .. tail, table.unpack(fields, 2, 5) }
        if i == #blocks then
            for _, f in ipairs(alts) do kept[#kept + 1] = f end
        end
        out[i] = table.concat(kept, "\t")
    end
    return table.concat(out, "\n")
end

local function func(input, env)
    local ctx = env.engine.context
    if not ctx:get_option("last_alts") then
        for cand in input:iter() do yield(cand) end
        return
    end
    -- 等到第二条候选（或候选出完）再改：nova_pairs_filter 先交出首选、再写树，写完才交出第二条。
    local count, english = 0, false
    local function run()
        if english then return end
        local ok, tree = pcall(apply, ctx:get_property("nova_tree") or "", ctx:get_property("nova_last_alts") or "", ctx.input)
        if ok and tree then
            ctx:set_property("nova_tree", tree)
        elseif not ok then
            log.error("nova_last_alts: " .. tostring(tree))
        end
    end
    for cand in input:iter() do
        count = count + 1
        if count == 1 then english = cand.type == "english" end
        if count == 2 then run() end
        yield(cand)
    end
    if count == 1 then run() end
end

return { func = func, _apply = apply }
