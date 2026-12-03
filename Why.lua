-- DadMode: "why can he not pick up that quest?"
--
-- Two sources, put together on one page:
--   1. The guide's Questie knows what a quest needs: other quests first, a level, a profession,
--      a reputation. The addon of the one being guided says which of those quests he has done.
--      That gives the chain, and the one quest he should start with.
--   2. His own game. When he has Questie too, his addon asks it "can I take this quest?" and
--      sends the answer. That covers what can only be known on his side: his reputation, his
--      professions, his race.
--
--   guide asks     WHY:<quest id>
--   he answers     WY:<quest id>~<text>      text "-" = no Questie on his side, "!" = he does not share his quests
--   and the quests he has done come the usual way: QC:<ids> and QD:<id>=<0|1>

local ADDON, ns = ...
local Usable = ns.Usable

local DEPTH = 6             -- how far back a chain is followed
local FOUND = 8             -- quests shown for a name that was searched

local CLASS_BIT = { WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, DEATHKNIGHT = 32, SHAMAN = 64, MAGE = 128,
    WARLOCK = 256, MONK = 512, DRUID = 1024 }
local SKILL = { [129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy", [182] = "Herbalism",
    [185] = "Cooking", [186] = "Mining", [197] = "Tailoring", [202] = "Engineering", [333] = "Enchanting", [356] = "Fishing",
    [393] = "Skinning", [762] = "Riding" }
local STANDING = { { 42000, "Exalted" }, { 21000, "Revered" }, { 9000, "Honored" }, { 3000, "Friendly" }, { 0, "Neutral" },
    { -3000, "Unfriendly" }, { -6000, "Hostile" }, { -42000, "Hated" } }

---------------------------------------------------------------------------
-- What Questie knows
---------------------------------------------------------------------------

local function QDB()
    if type(QuestieLoader) ~= "table" or type(QuestieLoader.ImportModule) ~= "function" then return nil end
    local ok, db = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieDB")
    if ok and type(db) == "table" and type(db.QueryQuestSingle) == "function" then return db end
end

local function F(id, field)
    local db = QDB()
    if not db then return nil end
    local ok, v = pcall(db.QueryQuestSingle, id, field)
    if ok then return v end
end

local function Name(id)
    local n = F(id, "name")
    return (type(n) == "string" and n ~= "") and n or ("quest " .. id)
end

local function Level(id)
    local l = F(id, "questLevel")
    return (type(l) == "number" and l > 0) and l or 0
end

local function List(v)
    local out = {}
    if type(v) == "table" then
        for _, id in ipairs(v) do
            if type(id) == "number" and id ~= 0 then out[#out + 1] = math.abs(id) end
        end
    elseif type(v) == "number" and v ~= 0 then
        out[1] = math.abs(v)
    end
    return out
end

-- Every quest name, and for every quest the quests that lead to it. Built once, the first time
-- somebody searches or a quest has nothing else to go on.
local index
local function Index()
    if index then return index end
    local db = QDB()
    if not db or type(db.QuestPointers) ~= "table" then return nil end
    index = { names = {}, before = {} }
    for id in pairs(db.QuestPointers) do
        if type(id) == "number" then
            local name = F(id, "name")
            if type(name) == "string" and name ~= "" then
                index.names[#index.names + 1] = { id = id, name = name, low = name:lower() }
            end
            local nxt = F(id, "nextQuestInChain")
            if type(nxt) == "number" and nxt > 0 then
                index.before[nxt] = index.before[nxt] or {}
                table.insert(index.before[nxt], id)
            end
        end
    end
    table.sort(index.names, function(a, b)
        if a.low ~= b.low then return a.low < b.low end
        return a.id < b.id
    end)
    return index
end

-- Quests whose name holds the words that were typed. The ones that start with them come first.
function DadMode_FindQuests(words)
    words = tostring(words or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if #words < 3 then return {} end
    local idx = Index()
    if not idx then return {} end
    local first, rest = {}, {}
    for _, e in ipairs(idx.names) do
        local at = e.low:find(words, 1, true)
        if at == 1 then first[#first + 1] = e elseif at then rest[#rest + 1] = e end
    end
    local out = {}
    for _, e in ipairs(first) do if #out < FOUND then out[#out + 1] = e end end
    for _, e in ipairs(rest) do if #out < FOUND then out[#out + 1] = e end end
    return out, #first + #rest
end

-- The quests that have to be done before this one:
--   all   every one of them        any   one of them is enough
local function Before(id)
    local all, any = List(F(id, "preQuestGroup")), List(F(id, "preQuestSingle"))
    if #all == 0 and #any == 0 then
        -- nothing written on the quest itself: then the quests that lead to it
        local idx = Index()
        any = idx and idx.before[id] or {}
    end
    return all, any
end

---------------------------------------------------------------------------
-- What he has done
---------------------------------------------------------------------------

-- "log" (in his log), "done", "open" (not done), "unknown" (not asked yet: it is asked for)
local function His(d, id, want)
    for _, q in ipairs(d.list or {}) do
        if q.id == id then return "log", q end
    end
    local c = d.check and d.check[id]
    if c == true then return "done" end
    if c == false then return "open" end
    if want then want[id] = true end
    return "unknown"
end

-- The quests in front of this one that he has not done. Empty = nothing known stops him.
-- A second value tells that something is still being checked.
local function Missing(d, id, want)
    local all, any = Before(id)
    local out, waiting = {}, false
    for _, pre in ipairs(all) do
        local how = His(d, pre, want)
        if how == "unknown" then waiting = true end
        if how ~= "done" then out[#out + 1] = { id = pre, how = how } end
    end
    if #any > 0 then
        local one = false
        for _, pre in ipairs(any) do
            local how = His(d, pre, want)
            if how == "done" then one = true end
            if how == "unknown" then waiting = true end
        end
        if not one then
            for _, pre in ipairs(any) do
                out[#out + 1] = { id = pre, how = His(d, pre), oneOf = #any > 1 }
            end
        end
    end
    return out, waiting
end

-- Follows the chain back to the quest he can take now: the first one he has not done whose
-- own quests in front are all done. Returns that quest, or nil while something is unknown.
local function StartWith(d, id, want, depth, seen)
    depth, seen = depth or 0, seen or {}
    if seen[id] or depth > DEPTH then return id end
    seen[id] = true
    local missing, waiting = Missing(d, id, want)
    if waiting then return nil end
    for _, m in ipairs(missing) do
        if m.how == "log" then return m.id, "log" end           -- he is on it: finish that one
    end
    if #missing == 0 then return id end
    return StartWith(d, missing[1].id, want, depth + 1, seen)
end

---------------------------------------------------------------------------
-- Asking him
---------------------------------------------------------------------------

local asked = {}            -- name -> { [id] = time }

local function AskDone(name, want)
    local d = ns.questData[name]
    asked[name] = asked[name] or {}
    local now, ids = GetTime(), {}
    for id in pairs(want) do
        if not (d.check and d.check[id] ~= nil) and now - (asked[name][id] or -999) > 5 then
            asked[name][id] = now
            ids[#ids + 1] = id
        end
    end
    if #ids == 0 then return end
    table.sort(ids)
    local cur = ""
    for _, id in ipairs(ids) do
        if #cur + #tostring(id) + 1 > 230 then
            DadMode_TellPerson(name, "QC:" .. cur)
            cur = ""
        end
        cur = (cur == "" and "" or (cur .. ",")) .. id
    end
    if cur ~= "" then DadMode_TellPerson(name, "QC:" .. cur) end
end

-- Opens the page about one quest for one person
function DadMode_OpenWhy(name, id)
    local win = ns.questWin
    if not win then return end
    win.why = { name = name, id = id }
    local d = ns.questData[name]
    if d then
        d.why = d.why or {}
        if not d.why[id] or GetTime() - (d.why[id].at or 0) > 20 then
            d.why[id] = { at = GetTime() }
            DadMode_TellPerson(name, "WHY:" .. id, true)
        end
    end
    if win.view ~= "missing" then win.SetView("missing") else DadMode_RenderQuests() end
    if C_Timer and C_Timer.After then C_Timer.After(5, function() DadMode_RenderQuests() end) end
end

function DadMode_CloseWhy()
    if ns.questWin then ns.questWin.why = false end
    DadMode_RenderQuests()
end

-- His side: ask his own Questie whether he can take the quest
local function Answer(m, id, sender)
    local text = "-"
    if ns.db.perm and ns.db.perm.quests == false then
        text = "!"
    else
        local db = QDB()
        if db and type(db.IsDoableVerbose) == "function" then
            local ok, said = pcall(db.IsDoableVerbose, id, false, true, true)
            if ok and Usable(said, "string") and said ~= "" then text = said:gsub("[~^]", " "):sub(1, 200) end
        end
    end
    -- to the one who asked alone, unless sending to one person does not reach him
    local alone = m.remote or not (DadMode_PartyOnly and DadMode_PartyOnly(sender))
    ns.Tell("WY:" .. id .. "~" .. text, alone and sender or nil)
end

-- Returns true when the message belonged to this feature
function DadMode_WhyMessage(text, sender)
    local isAsk, isAnswer = text:sub(1, 4) == "WHY:", text:sub(1, 3) == "WY:"
    if not isAsk and not isAnswer then return false end
    local m = (not ns.IsMe(sender)) and ns.Member(sender) or nil
    if not m then return true end
    if isAsk then
        local id = tonumber(text:sub(5))
        if id and not ns.db.helper then Answer(m, id, sender) end
    elseif ns.db.helper then
        local id, said = text:match("^WY:(%d+)~(.*)$")
        local d = ns.questData[m.name]
        if id and d then
            d.why = d.why or {}
            d.why[tonumber(id)] = { at = GetTime(), said = said }
            DadMode_RenderQuests()
        end
    end
    return true
end

---------------------------------------------------------------------------
-- The page
---------------------------------------------------------------------------

local function StatusChip(name, how, q)
    if how == "log" then return { text = (q and q.done) and "in his log, ready to hand in" or "in his log", kind = "good" } end
    if how == "done" then return { text = "done", kind = "good" } end
    if how == "open" then return { text = "not done", kind = "bad" } end
    return { text = "checking...", kind = "dim" }
end

local function QuestRow(name, d, id, want, button)
    local how, q = His(d, id, want)
    local sub = {}
    if how == "open" or how == "unknown" then
        local from = DadMode_StartsAt and DadMode_StartsAt(id)
        if from then sub[#sub + 1] = ns.GREY .. "starts at: " .. from .. "|r" end
    end
    local row = { row = true, slot = (Level(id) > 0) and tostring(Level(id)) or "", title = Name(id), chipsTop = true,
        chips = { StatusChip(name, how, q) }, sub = table.concat(sub, "\n") }
    if button and how ~= "done" and how ~= "log" then
        row.button = { text = "Why?", kind = "action", onClick = function() DadMode_OpenWhy(name, id) end }
    end
    return row, how
end

local function Standing(value)
    for _, s in ipairs(STANDING) do
        if value >= s[1] then return s[2] end
    end
    return "Hated"
end

local function FactionName(id)
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local ok, data = pcall(C_Reputation.GetFactionDataByID, id)
        if ok and type(data) == "table" and Usable(data.name, "string") then return data.name end
    end
    if type(GetFactionInfoByID) == "function" then
        local ok, name = pcall(GetFactionInfoByID, id)
        if ok and Usable(name, "string") then return name end
    end
    return "faction " .. id
end

-- The whole page about one quest: blocks for the window
function DadMode_WhyBlocks(name, d, id, lines)
    local want = {}
    lines[#lines + 1] = { bar = true, items = { { text = "Back to the list", onClick = function() DadMode_CloseWhy() end } } }
    if not QDB() then
        lines[#lines + 1] = "|cffffd100" .. name .. " and quest " .. id .. "|r"
        lines[#lines + 1] = ns.GREY .. "This needs the Questie addon on this computer.|r"
        return
    end
    local level = Level(id)
    lines[#lines + 1] = "|cffffd100Why can " .. name .. " not pick up|r " .. Name(id) .. (level > 0 and (ns.GREY .. "  level " .. level .. "|r") or "") .. "|cffffd100?|r"

    -- he has it, or is done with it: that is the answer
    local how, q = His(d, id, want)
    if how == "log" then
        lines[#lines + 1] = ns.GOOD .. "He has it. It is in his quest log" .. ((q and q.done) and ", ready to hand in" or "") .. ".|r"
        return
    elseif how == "done" then
        lines[#lines + 1] = ns.GOOD .. "He has already done this quest. A quest can only be done once.|r"
        return
    end

    -- 1. the one thing to do next
    local start, startHow = StartWith(d, id, want)
    local found = {}                -- what stands in the way, counted for the last lines
    if start and start ~= id then
        lines[#lines + 1] = " "
        lines[#lines + 1] = "|cffffd100" .. (startHow == "log" and "He is on it: finish this one first" or "Start here") .. "|r"
        local row = QuestRow(name, d, start, want, false)
        lines[#lines + 1] = row
        found[#found + 1] = "quests"
    end

    -- 2. what the quest needs besides other quests
    local facts = {}
    local hisLevel = d.st and d.st.lv
    local need = F(id, "requiredLevel")
    if type(need) == "number" and need > 0 then
        local ok = hisLevel and hisLevel >= need
        facts[#facts + 1] = { label = "Level", value = "needs " .. need .. (hisLevel and (ns.GREY .. ", he is " .. hisLevel .. "|r") or ""),
            kind = (hisLevel == nil and "plain") or (ok and "good" or "bad") }
        if hisLevel and not ok then found[#found + 1] = "level" end
    end
    local top = F(id, "requiredMaxLevel")
    if type(top) == "number" and top > 0 and hisLevel and hisLevel > top then
        facts[#facts + 1] = { label = "Level", value = "only up to " .. top .. ", he is " .. hisLevel, kind = "bad" }
        found[#found + 1] = "level"
    end
    local classes = F(id, "requiredClasses")
    local token = d.st and d.st.cl
    if type(classes) == "number" and classes > 0 and type(token) == "string" and CLASS_BIT[token] then
        local ok = bit and bit.band(classes, CLASS_BIT[token]) ~= 0
        if not ok then
            facts[#facts + 1] = { label = "Class", value = "not for his class", kind = "bad" }
            found[#found + 1] = "class"
        end
    end
    local skill = F(id, "requiredSkill")
    if type(skill) == "table" and type(skill[1]) == "number" then
        facts[#facts + 1] = { label = "Profession", wide = true,
            value = "needs " .. (SKILL[skill[1]] or ("skill " .. skill[1])) .. ((type(skill[2]) == "number" and skill[2] > 1) and (" " .. skill[2]) or "") }
    end
    local rep = F(id, "requiredMinRep")
    if type(rep) == "table" and type(rep[1]) == "number" then
        facts[#facts + 1] = { label = "Reputation", wide = true,
            value = "needs " .. FactionName(rep[1]) .. ((type(rep[2]) == "number") and (": " .. Standing(rep[2]) .. " or better") or "") }
    end
    if #facts > 0 then
        lines[#lines + 1] = " "
        lines[#lines + 1] = "|cffffd100What the quest needs|r"
        lines[#lines + 1] = { tiles = facts }
    end

    -- 3. the quests in front of it
    local all, any = Before(id)
    if #all > 0 or #any > 0 then
        lines[#lines + 1] = " "
        lines[#lines + 1] = "|cffffd100Quests that come first|r"
            .. ((#any > 1 and #all == 0) and (ns.GREY .. "  one of these is enough|r") or "")
        for _, pre in ipairs(all) do lines[#lines + 1] = QuestRow(name, d, pre, want, true) end
        for _, pre in ipairs(any) do lines[#lines + 1] = QuestRow(name, d, pre, want, true) end
    end

    -- 4. quests that shut this one out
    for _, other in ipairs(List(F(id, "exclusiveTo"))) do
        local oh = His(d, other, want)
        if oh == "done" or oh == "log" then
            lines[#lines + 1] = " "
            lines[#lines + 1] = "|cffffd100Only one of these can be taken|r"
            lines[#lines + 1] = QuestRow(name, d, other, want, false)
            lines[#lines + 1] = ns.BAD .. "He has " .. (oh == "done" and "done" or "taken") .. " this one, so the other is closed for him.|r"
            found[#found + 1] = "exclusive"
        end
    end

    -- 5. what his own game says
    lines[#lines + 1] = " "
    lines[#lines + 1] = "|cffffd100What his own game says|r"
    local said = d.why and d.why[id] and d.why[id].said
    if said == nil then
        local waited = GetTime() - ((d.why and d.why[id] and d.why[id].at) or GetTime())
        lines[#lines + 1] = (waited > 4) and (ns.GREY .. "No answer. " .. name .. " needs DadMode 1.36 or newer for this.|r") or (ns.GREY .. "Asking...|r")
    elseif said == "-" then
        lines[#lines + 1] = ns.GREY .. name .. " does not have the Questie addon, so his game can not be asked. With Questie on his computer this line also tells about his reputation and professions.|r"
    elseif said == "!" then
        lines[#lines + 1] = ns.GREY .. name .. " does not share his quests with guides.|r"
    else
        lines[#lines + 1] = said
    end

    -- 6. nothing found
    if #found == 0 and start == id then
        lines[#lines + 1] = " "
        lines[#lines + 1] = ns.WARN .. "Questie knows of nothing that stops him.|r"
        lines[#lines + 1] = ns.GREY .. "Then it is something Questie has no record of, which happens with quests that are new in this game. Things to try: a quest from the same quest giver or the same place that he has not done, and the line from his own game above.|r"
        local from = DadMode_StartsAt and DadMode_StartsAt(id)
        if from then lines[#lines + 1] = ns.GREY .. "The quest starts at: " .. from .. "|r" end
    end
    AskDone(name, want)
end

-- Under the list on the Missing tab: any quest in the game by name, with his status
function DadMode_FoundQuestBlocks(name, d, words, lines)
    if not words or #words < 3 then return end
    local found, total = DadMode_FindQuests(words)
    if #found == 0 then return end
    local want = {}
    lines[#lines + 1] = " "
    lines[#lines + 1] = "|cffffd100Any quest named \"" .. words .. "\"|r" .. ns.GREY .. "  how it stands for " .. name
        .. ((total > #found) and (", the first " .. #found .. " of " .. total) or "") .. "|r"
    for _, e in ipairs(found) do
        lines[#lines + 1] = QuestRow(name, d, e.id, want, true)
    end
    AskDone(name, want)
end
