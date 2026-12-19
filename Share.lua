-- Player Reputation - sharing players with friends over the addon channel
--
-- Protocol (prefix "PlayerRep", WHISPER only, fields separated by "~"):
--   P~proto~id                           ping: does the friend have the addon / sharing on?
--   Q~proto~id~addonVersion~enabled      ping answer (enabled = 1/0)
--   O~id~count~chunks~bytes~addonVersion offer: "I want to send you <count> players"
--   A~id                                 offer accepted
--   R~id~reason                          offer rejected / refused
--   D~id~seq~payload                     data chunk (seq = 1..chunks)
--   M~id~seq,seq,...                     receiver asks again for missing chunks
--   F~id~ok|err                          receiver finished (data stored for review, or failed)
--   C~id                                 sender cancelled
--
-- Received data is NEVER imported automatically. It is validated, stored in
-- the inbox (SavedVariables) and imported only after the user reviews it.
-- Importing only adds players/categories and never deletes anything.
local ADDON_NAME, ns = ...
local PR = ns.PR
local IsSecret = ns.IsSecret

local Share = {}
ns.Share = Share

local PREFIX = "PlayerRep"
local PROTO = 2
local CHUNK = 200
local LIMITS = {
    records = 500,      -- players per transfer
    bytes = 65536,      -- payload size
    chunks = 400,
    note = 250,
    catName = 32,
    pendingIncoming = 4,
    msgPerWindow = 60,  -- incoming messages per sender per 30 s
}
local TIMEOUT = { ping = 8, answer = 120, idle = 20, finish = 60 }
local SEND_INTERVAL = 1.1 -- seconds between addon messages after the first burst
local BURST = 4

Share.outgoing = {}   -- id -> transfer
Share.expectFail = {} -- whisper target -> time: hide "No player named ..." for spellings we only tried
Share.incoming = {}   -- "sender:id" -> transfer (in progress, this session)
local finishedIds = {} -- duplicate protection for offers already handled

local esc, unesc = ns.Escape, ns.Unescape

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------
local function now() return GetTime() end

local function fire() ns.Fire("SHARE_CHANGED") end

-- Comparison key for any spelling of a character name
--   retail: "Alice" and "Alice-Firemaw" are the same on Firemaw
--   Forever: "Key Cow", "Key-Cow" are the same (no realms)
local function keyOf(full)
    local n, r = ns.ParseName(full or "")
    if n == "" then return "" end
    if r == "" and not ns.IsForever() then r = ns.MyRealm() end
    return ns.MakeKey(n, r)
end
Share.KeyOf = keyOf

-- Name for display: "Key Cow" on Forever, "Alice" / "Alice-Realm" elsewhere
function Share.Short(full)
    if type(full) ~= "string" or full == "" then return "?" end
    local n, r = ns.ParseName(full)
    if ns.IsForever() then return ns.JoinName(n, r) end
    if r == "" or r == ns.MyRealm() then return n end
    return n .. "-" .. r
end
local short = Share.Short

-- Exact spelling the game uses for a typed name, if we have seen it
function Share.LookupGameName(typed)
    local k = keyOf(typed)
    if k == "" then return nil end
    if ns.seenNames[k] then return ns.seenNames[k] end
    if C_FriendList and C_FriendList.GetNumFriends then
        for i = 1, C_FriendList.GetNumFriends() or 0 do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info and info.name and keyOf(info.name) == k then return info.name end
        end
    end
    if IsInGuild and IsInGuild() and GetNumGuildMembers then
        for i = 1, GetNumGuildMembers() or 0 do
            local gname = GetGuildRosterInfo(i)
            if gname and not ns.IsSecret(gname) and keyOf(gname) == k then return gname end
        end
    end
    if IsInGroup() then
        local raid = IsInRaid()
        for i = 1, GetNumGroupMembers() do
            local n, r = UnitName((raid and "raid" or "party") .. i)
            if n and not ns.IsSecret(n) and not ns.IsSecret(r) then
                local raw = (r and r ~= "") and (n .. "-" .. r) or n
                if keyOf(raw) == k then return raw end
            end
        end
    end
    return nil
end

-- Possible whisper targets for a typed name (first one that answers wins)
function Share.TargetCandidates(typed)
    typed = ns.trim(typed or ""):gsub("%s+", " ")
    local list, seen = {}, {}
    local function add(x)
        if x and x ~= "" and not seen[x] then
            seen[x] = true
            table.insert(list, x)
        end
    end
    add(Share.LookupGameName(typed))
    local n, r = ns.ParseName(typed)
    if ns.IsForever() then
        if r ~= "" then
            add(n .. " " .. r)
            add(n .. "-" .. r)
            add(n .. r)
        else
            add(n)
        end
    else
        add(typed)
    end
    return list
end

local function split(msg)
    local out = {}
    for field in (msg .. "~"):gmatch("([^~]*)~") do table.insert(out, field) end
    return out
end

local function newId()
    return string.format("%06x", math.random(0, 0xFFFFFF))
end

-- cut a string to max bytes without breaking a UTF-8 character
local function utf8cut(s, max)
    if #s <= max then return s end
    s = s:sub(1, max)
    local i = #s
    while i > 0 do
        local b = s:byte(i)
        if b < 0x80 then break end
        if b >= 0xC0 then
            local need = b >= 0xF0 and 4 or (b >= 0xE0 and 3 or 2)
            if #s - i + 1 < need then s = s:sub(1, i - 1) end
            break
        end
        i = i - 1
    end
    return s
end

local function cleanText(s, max)
    s = tostring(s or ""):gsub("%c", " "):gsub("|", "/")
    return ns.trim(utf8cut(s, max))
end

local function validName(n)
    return type(n) == "string" and #n >= 2 and #n <= 48 and not n:find("[%s%c%-|%^~#,%%%d]")
end
local function validRealm(r)
    return type(r) == "string" and #r <= 48 and not r:find("[%s%c|%^~#,%%]")
end
local function validCatId(id)
    return type(id) == "string" and #id >= 1 and #id <= 32 and id:match("^[%w_]+$") ~= nil
end

---------------------------------------------------------------------------
-- Outgoing message queue (respects Blizzard's addon message throttle)
---------------------------------------------------------------------------
local controlQueue, dataQueue = {}, {}
local lastSend, burst = 0, BURST

local function inLockdown()
    if C_ChatInfo and C_ChatInfo.InChatMessagingLockdown then
        return ns.SafeBool(C_ChatInfo.InChatMessagingLockdown())
    end
    return false
end
Share.InLockdown = inLockdown

local function rawSend(msg, target)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then return "error" end
    local ok, res = pcall(C_ChatInfo.SendAddonMessage, PREFIX, msg, "WHISPER", target)
    if not ok then return "error" end
    if res == nil or res == true or res == 0 then return "ok" end
    if res == false then return "error" end
    local E = Enum and Enum.SendAddonMessageResult
    if E then
        if res == E.Success then return "ok" end
        if res == E.AddonMessageThrottle or res == E.ChannelThrottle then return "throttle" end
    end
    return "error"
end

local function enqueue(target, msg, isData, transfer)
    table.insert(isData and dataQueue or controlQueue, { target = target, msg = msg, transfer = transfer })
end

local function pump()
    local q = (#controlQueue > 0) and controlQueue or dataQueue
    if #q == 0 then return end
    if inLockdown() then return end
    local t = now()
    if t - lastSend > 5 then burst = BURST end
    if burst <= 0 and t - lastSend < SEND_INTERVAL then return end
    local item = q[1]
    if item.transfer and item.transfer.cancelled then
        table.remove(q, 1)
        return
    end
    local r = rawSend(item.msg, item.target)
    if r == "ok" then
        table.remove(q, 1)
        lastSend = t
        if burst > 0 then burst = burst - 1 end
        local tr = item.transfer
        if tr and tr.status == "sending" then
            tr.sent = (tr.sent or 0) + 1
            tr.lastActivity = t
            fire()
        end
    elseif r == "throttle" then
        lastSend = t
        burst = 0
    else
        table.remove(q, 1)
        local tr = item.transfer
        if tr and tr.status ~= "failed" then
            tr.status, tr.reason = "failed", "Could not send (friend offline or not reachable)"
            fire()
        end
    end
end

local function send(target, ...)
    enqueue(target, table.concat({ ... }, "~"), false)
end

---------------------------------------------------------------------------
-- Payload: build / parse / validate
---------------------------------------------------------------------------
-- keys: list of player keys; catSet: {id=true} or nil for all; includeNotes: bool
function Share.BuildPayload(keys, catSet, includeNotes)
    local lines, used, count = {}, {}, 0
    local seen = {}
    for _, key in ipairs(keys) do
        local e = ns.db.players[key]
        if e and not seen[key] then
            seen[key] = true
            local cats = {}
            for id in pairs(e.cats) do
                if ns.db.categories[id] and (not catSet or catSet[id]) then
                    table.insert(cats, id)
                    used[id] = true
                end
            end
            table.sort(cats)
            local note = includeNotes and (e.note or "") or ""
            if #cats > 0 or note ~= "" then
                count = count + 1
                table.insert(lines, table.concat({ "R", esc(e.name), esc(e.realm), esc(table.concat(cats, ",")),
                    esc(cleanText(note, LIMITS.note)) }, "^"))
            end
        end
    end
    local out = {}
    for id in pairs(used) do
        local c = ns.db.categories[id]
        table.insert(out, string.format("K^%s^%s^%.2f,%.2f,%.2f", esc(id), esc(c.name), c.color[1], c.color[2], c.color[3]))
    end
    table.sort(out)
    for _, l in ipairs(lines) do table.insert(out, l) end
    -- keep the payload pure ASCII so it can be cut into chunks anywhere
    local payload = table.concat(out, "#"):gsub("[\128-\255]", function(c)
        return string.format("%%%02X", c:byte())
    end)
    return payload, count
end

function Share.ParsePayload(text)
    if type(text) ~= "string" or #text > LIMITS.bytes then return nil, "too large" end
    local cats, records, byKey = {}, {}, {}
    for line in text:gmatch("[^#]+") do
        local f = {}
        for field in (line .. "^"):gmatch("([^%^]*)%^") do table.insert(f, field) end
        if f[1] == "K" and #f >= 3 then
            local id, name = unesc(f[2]), cleanText(unesc(f[3]), LIMITS.catName)
            if validCatId(id) and name ~= "" then
                local r, g, b = (f[4] or ""):match("^([%d%.]+),([%d%.]+),([%d%.]+)$")
                r, g, b = tonumber(r), tonumber(g), tonumber(b)
                local color = (r and g and b) and { math.min(1, math.max(0, r)), math.min(1, math.max(0, g)), math.min(1, math.max(0, b)) }
                    or { 0.6, 0.6, 0.6 }
                cats[id] = { name = name, color = color }
            end
        elseif f[1] == "R" and #f >= 4 then
            local name, realm = unesc(f[2]), ns.NormRealm(unesc(f[3] or ""))
            if validName(name) and validRealm(realm) then
                local list = {}
                for id in unesc(f[4] or ""):gmatch("[^,]+") do
                    if validCatId(id) and #list < 20 then table.insert(list, id) end
                end
                local note = cleanText(unesc(f[5] or ""), LIMITS.note)
                local key = ns.MakeKey(name, realm)
                local rec = byKey[key]
                if rec then
                    -- duplicate record in the same transfer: merge
                    for _, id in ipairs(list) do rec.catSet[id] = true end
                    if rec.note == "" then rec.note = note end
                elseif #records < LIMITS.records then
                    rec = { name = ns.Capitalize(name), realm = realm, catSet = {}, note = note }
                    for _, id in ipairs(list) do rec.catSet[id] = true end
                    byKey[key] = rec
                    table.insert(records, rec)
                end
            end
        end
    end
    -- keep only categories that are defined in the payload or exist locally
    for _, rec in ipairs(records) do
        rec.cats = {}
        for id in pairs(rec.catSet) do
            if cats[id] or ns.db.categories[id] then table.insert(rec.cats, id) end
        end
        table.sort(rec.cats)
        rec.catSet = nil
    end
    if #records == 0 then return nil, "no valid players" end
    return { cats = cats, records = records }
end

---------------------------------------------------------------------------
-- Preview and safe import
---------------------------------------------------------------------------
-- Same matching rules as PR:AddPlayer, without changing anything
function Share.FindExisting(name, realm)
    local players = ns.db.players
    if realm ~= "" then
        return players[ns.MakeKey(name, realm)] or players[ns.MakeKey(name, "")]
    end
    local e = players[ns.MakeKey(name, "")]
    if e then return e end
    local lname, found, count = ns.ulower(name), nil, 0
    for _, p in pairs(players) do
        if ns.ulower(p.name) == lname then found, count = p, count + 1 end
    end
    if count == 1 then return found end
    return nil
end

-- their category id -> local id (nil = will be created on import)
local function mapCategory(theirId, def)
    if ns.db.categories[theirId] then return theirId end
    if def then
        local lname = ns.ulower(def.name)
        for id, c in pairs(ns.db.categories) do
            if ns.ulower(c.name) == lname then return id end
        end
    end
    return nil
end

function Share.CategoryLabel(item, theirId)
    local localId = mapCategory(theirId, item.cats[theirId])
    local c = localId and ns.db.categories[localId] or item.cats[theirId]
    if not c then return theirId end
    return "|c" .. ns.ColorHex(c.color) .. c.name .. "|r" .. (localId and "" or " |cff88ff88(new)|r")
end

-- Returns info about what importing a record would do
function Share.Preview(item, rec)
    local e = Share.FindExisting(rec.name, rec.realm)
    local info = { existing = e, newCats = {}, conflict = false }
    for _, id in ipairs(rec.cats) do
        local localId = mapCategory(id, item.cats[id])
        if not e or not localId or not e.cats[localId] then table.insert(info.newCats, id) end
    end
    if not e then
        info.status = "new"
    else
        local mine, theirs = e.note or "", rec.note or ""
        info.conflict = mine ~= "" and theirs ~= "" and mine ~= theirs and not mine:find(theirs, 1, true)
        info.noteAdded = mine == "" and theirs ~= ""
        if info.conflict then
            info.status = "conflict"
        elseif #info.newCats > 0 or info.noteAdded then
            info.status = "merge"
        else
            info.status = "same"
        end
    end
    return info
end

-- choices[i] = { include = true/false, note = "mine" | "theirs" | "both" }
-- Returns added, merged, skipped
function Share.Import(inboxKey, choices)
    local item = ns.db.inbox[inboxKey]
    if not item then return 0, 0, 0 end
    choices = choices or {}
    local added, merged, skipped = 0, 0, 0

    -- categories used by included records
    local catMap = {}
    local function localCat(theirId)
        if catMap[theirId] ~= nil then return catMap[theirId] or nil end
        local def = item.cats[theirId]
        local id = mapCategory(theirId, def)
        if not id and def then
            id = PR:AddCategory(def.name, { def.color[1], def.color[2], def.color[3] })
        end
        catMap[theirId] = id or false
        return id
    end

    for i, rec in ipairs(item.records) do
        local ch = choices[i] or {}
        if ch.include == false then
            skipped = skipped + 1
        else
            local cats = {}
            for _, id in ipairs(rec.cats) do
                local l = localCat(id)
                if l then table.insert(cats, l) end
            end
            local existing = Share.FindExisting(rec.name, rec.realm)
            local note -- nil = keep the current note untouched
            if rec.note ~= "" then
                if not existing or (existing.note or "") == "" then
                    note = rec.note
                elseif existing.note ~= rec.note and not existing.note:find(rec.note, 1, true) then
                    local mode = ch.note or "mine"
                    if mode == "theirs" then
                        note = rec.note
                    elseif mode == "both" then
                        note = utf8cut(existing.note .. " | " .. item.fromShort .. ": " .. rec.note, 500)
                    end
                end
            end
            -- AddPlayer only adds categories and never removes any
            local e, isNew = PR:AddPlayer(rec.name, rec.realm, cats, note)
            if e then
                if type(e.sources) ~= "table" then e.sources = {} end
                table.insert(e.sources, { from = item.fromShort, date = time(), cats = cats, created = isNew or nil })
                while #e.sources > 5 do table.remove(e.sources, 1) end
                table.insert(ns.db.received, 1, { key = e.key, from = item.fromShort, date = time(), new = isNew or nil })
                if isNew then added = added + 1 else merged = merged + 1 end
            else
                skipped = skipped + 1
            end
        end
    end
    while #ns.db.received > 30 do table.remove(ns.db.received) end
    ns.db.inbox[inboxKey] = nil
    ns.Fire("DB_CHANGED")
    fire()
    return added, merged, skipped
end

function Share.Discard(inboxKey)
    ns.db.inbox[inboxKey] = nil
    fire()
end

---------------------------------------------------------------------------
-- Sending
---------------------------------------------------------------------------
function Share.Send(keys, catSet, includeNotes, recipient)
    if not (C_ChatInfo and C_ChatInfo.SendAddonMessage) then
        return nil, "Addon communication is not available."
    end
    local typed = ns.trim(recipient or "")
    local tn, tr = ns.ParseName(typed)
    if typed == "" or not validName(tn) or not validRealm(tr) then
        return nil, "Enter your friend's full character name."
    end
    if ns.IsForever() and tr == "" and not Share.LookupGameName(typed) then
        return nil, "Type the full name with the last name (e.g. Key Cow), or use Pick..."
    end
    if keyOf(typed) == keyOf(UnitName("player")) then
        return nil, "You can't share with yourself."
    end
    local candidates = Share.TargetCandidates(typed)
    local payload, count = Share.BuildPayload(keys, catSet, includeNotes)
    if count == 0 then
        return nil, "Nothing to share with these options (no matching categories or notes)."
    end
    if count > LIMITS.records then return nil, "Too many players (max " .. LIMITS.records .. " per transfer)." end
    if #payload > LIMITS.bytes then return nil, "Too much data for one transfer. Share fewer players." end

    local chunks = {}
    for i = 1, #payload, CHUNK do table.insert(chunks, payload:sub(i, i + CHUNK - 1)) end
    local id = newId()
    while Share.outgoing[id] do id = newId() end
    local t = {
        id = id, to = candidates[1], toKey = keyOf(typed), count = count, chunks = chunks, total = #chunks,
        bytes = #payload, status = "ping", started = time(), lastActivity = now(), sent = 0, resends = 0,
        candidates = candidates,
    }
    Share.outgoing[id] = t
    -- ping every possible spelling; the friend's answer tells us the exact one
    for _, target in ipairs(candidates) do
        Share.expectFail[target] = now()
        send(target, "P", PROTO, id)
    end
    fire()
    if inLockdown() then
        ns.Print("Sharing is paused by Blizzard during encounters / PvP; it will start automatically afterwards.")
    end
    return t
end

function Share.Cancel(id)
    local t = Share.outgoing[id]
    if not t then return end
    if t.status ~= "done" and t.status ~= "failed" and t.status ~= "rejected" then
        t.cancelled = true
        t.status, t.reason = "failed", "Cancelled"
        send(t.to, "C", id)
    end
    fire()
end

function Share.ClearFinished()
    for id, t in pairs(Share.outgoing) do
        if t.status == "done" or t.status == "failed" or t.status == "rejected" then Share.outgoing[id] = nil end
    end
    fire()
end

---------------------------------------------------------------------------
-- Receiving
---------------------------------------------------------------------------
local function isFriendOrGuild(fromFull)
    local fk = keyOf(fromFull)
    if C_FriendList and C_FriendList.GetNumFriends then
        for i = 1, C_FriendList.GetNumFriends() or 0 do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info and info.name and keyOf(info.name) == fk then return true end
        end
    end
    if IsInGuild and IsInGuild() and GetNumGuildMembers then
        for i = 1, GetNumGuildMembers() or 0 do
            local gname = GetGuildRosterInfo(i)
            if gname and keyOf(gname) == fk then return true end
        end
    end
    return false
end

local function countPending()
    local n = 0
    for _, t in pairs(Share.incoming) do
        if t.status == "asking" or t.status == "receiving" then n = n + 1 end
    end
    return n
end

local function failIncoming(t, reason)
    t.status, t.reason = "failed", reason
    finishedIds[t.key] = true
    if StaticPopup_Hide then StaticPopup_Hide("PLAYERREP_SHARE_OFFER", t.key) end
    fire()
end

function Share.AcceptOffer(key)
    local t = Share.incoming[key]
    if not t or t.status ~= "asking" then return end
    t.status = "receiving"
    t.lastActivity = now()
    send(t.from, "A", t.id)
    fire()
end

function Share.RejectOffer(key)
    local t = Share.incoming[key]
    if not t or t.status ~= "asking" then return end
    send(t.from, "R", t.id, "declined")
    t.status, t.reason = "failed", "Declined"
    finishedIds[key] = true
    Share.incoming[key] = nil
    fire()
end

local function completeIncoming(t)
    local parts = {}
    for i = 1, t.total do parts[i] = t.chunks[i] end
    local payload = table.concat(parts)
    t.chunks = nil
    if #payload ~= t.bytes then
        send(t.from, "F", t.id, "err")
        return failIncoming(t, "Data was damaged in transfer")
    end
    local data, err = Share.ParsePayload(payload)
    if not data then
        send(t.from, "F", t.id, "err")
        return failIncoming(t, "Invalid data (" .. tostring(err) .. ")")
    end
    ns.db.inbox[t.key] = {
        from = t.from, fromShort = short(t.from), date = time(), cats = data.cats, records = data.records,
    }
    Share.incoming[t.key] = nil
    finishedIds[t.key] = true
    send(t.from, "F", t.id, "ok")
    fire()
    ns.Print(string.format("%s sent you %d player(s). Nothing is imported until you review it: |cffffff00/pr|r -> Sharing.",
        t.fromShort, #data.records))
    if ns.settings.outSound then PlaySound(SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081, "Master") end
    if StaticPopup_Show then
        StaticPopup_Show("PLAYERREP_SHARE_READY", t.fromShort, tostring(#data.records), t.key)
    end
end

---------------------------------------------------------------------------
-- Message handler
---------------------------------------------------------------------------
local rate = {} -- sender key -> { windowStart, count }

local function onMessage(text, channel, sender)
    if channel ~= "WHISPER" or #text > 255 then return end
    local fromKey = keyOf(sender)
    if fromKey == keyOf(UnitName("player")) then return end
    -- flood protection
    local r = rate[fromKey]
    local t0 = now()
    if not r or t0 - r[1] > 30 then
        r = { t0, 0 }
        rate[fromKey] = r
    end
    r[2] = r[2] + 1
    if r[2] > LIMITS.msgPerWindow then return end

    local f = split(text)
    local kind = f[1]
    local from = sender -- always answer to the exact name the game gave us
    ns.RememberName(sender)

    if kind == "P" then
        send(from, "Q", PROTO, f[3] or "", ns.VERSION, ns.settings.shareEnabled and "1" or "0")

    elseif kind == "Q" then
        local t = Share.outgoing[f[3] or ""]
        if not t or t.toKey ~= fromKey or t.status ~= "ping" then return end
        t.to = from -- exact spelling confirmed by the friend's client
        if f[5] ~= "1" then
            t.status, t.reason = "failed", short(t.to) .. " has sharing turned off"
        elseif tonumber(f[2]) ~= PROTO then
            t.status, t.reason = "failed", "Version mismatch: " .. short(t.to) .. " uses v" .. tostring(f[4]) .. " - both of you need the same addon version"
        else
            t.status = "offer"
            t.lastActivity = now()
            t.friendVersion = f[4]
            send(t.to, "O", t.id, t.count, t.total, t.bytes, ns.VERSION)
        end
        fire()

    elseif kind == "O" then
        local id, count, total, bytes = f[2] or "", tonumber(f[3]), tonumber(f[4]), tonumber(f[5])
        local key = fromKey .. ":" .. id
        if Share.incoming[key] or finishedIds[key] or ns.db.inbox[key] then return end -- duplicate offer
        if not id:match("^%x+$") or #id > 8 then return end
        if not ns.settings.shareEnabled then send(from, "R", id, "disabled"); return end
        if ns.settings.shareFriendsOnly and not isFriendOrGuild(from) then send(from, "R", id, "not a friend"); return end
        if not count or not total or not bytes or count < 1 or count > LIMITS.records or total < 1
            or total > LIMITS.chunks or bytes < 1 or bytes > LIMITS.bytes or total ~= math.ceil(bytes / CHUNK) then
            send(from, "R", id, "invalid")
            return
        end
        if countPending() >= LIMITS.pendingIncoming then send(from, "R", id, "busy"); return end
        local t = {
            key = key, id = id, from = from, fromShort = short(from), count = count, total = total, bytes = bytes,
            chunks = {}, received = 0, status = "asking", lastActivity = now(), retries = 0,
            version = f[6],
        }
        Share.incoming[key] = t
        fire()
        ns.Print(string.format("%s wants to share %d player(s) with you.", t.fromShort, count))
        if ns.settings.outSound then PlaySound(SOUNDKIT and SOUNDKIT.TELL_MESSAGE or 3081, "Master") end
        if StaticPopup_Show then
            StaticPopup_Show("PLAYERREP_SHARE_OFFER", t.fromShort, tostring(count), key)
        end

    elseif kind == "A" then
        local t = Share.outgoing[f[2] or ""]
        if not t or t.toKey ~= fromKey or t.status ~= "offer" then return end
        t.status = "sending"
        t.sent = 0
        t.lastActivity = now()
        for seq, chunk in ipairs(t.chunks) do
            enqueue(t.to, "D~" .. t.id .. "~" .. seq .. "~" .. chunk, true, t)
        end
        fire()

    elseif kind == "R" then
        local t = Share.outgoing[f[2] or ""]
        if not t or t.toKey ~= fromKey then return end
        if t.status == "done" or t.status == "failed" then return end
        local why = f[3] or ""
        t.status = "rejected"
        t.reason = (why == "disabled" and (short(t.to) .. " has sharing turned off"))
            or (why == "busy" and (short(t.to) .. " is busy with other transfers"))
            or (why == "not a friend" and (short(t.to) .. " only accepts players from friends / guild"))
            or (why == "invalid" and "Rejected as invalid")
            or "Declined by " .. short(t.to)
        t.cancelled = true
        fire()

    elseif kind == "D" then
        local key = fromKey .. ":" .. (f[2] or "")
        local t = Share.incoming[key]
        if not t or t.status ~= "receiving" then return end
        local seq = tonumber(f[3])
        local payload = f[4] or ""
        if not seq or seq < 1 or seq > t.total or #payload > CHUNK then return end
        if not t.chunks[seq] then -- duplicate chunks are ignored
            t.chunks[seq] = payload
            t.received = t.received + 1
        end
        t.lastActivity = now()
        if t.received >= t.total then
            completeIncoming(t)
        else
            fire()
        end

    elseif kind == "M" then
        local t = Share.outgoing[f[2] or ""]
        if not t or t.toKey ~= fromKey or t.status ~= "sending" then return end
        for seq in (f[3] or ""):gmatch("%d+") do
            local n = tonumber(seq)
            if t.chunks[n] then enqueue(t.to, "D~" .. t.id .. "~" .. n .. "~" .. t.chunks[n], true, t) end
        end
        t.lastActivity = now()
        t.resends = t.resends + 1

    elseif kind == "F" then
        local t = Share.outgoing[f[2] or ""]
        if not t or t.toKey ~= fromKey then return end
        if f[3] == "ok" then
            t.status = "done"
            t.chunks = nil
            ns.Print(string.format("%d player(s) delivered to %s. They will review them before importing.", t.count, short(t.to)))
        else
            t.status, t.reason = "failed", short(t.to) .. " could not read the data"
        end
        fire()

    elseif kind == "C" then
        local key = fromKey .. ":" .. (f[2] or "")
        local t = Share.incoming[key]
        if t then
            failIncoming(t, "Cancelled by sender")
            Share.incoming[key] = nil
            fire()
        end
    end
end

---------------------------------------------------------------------------
-- Timeouts (checked once per second)
---------------------------------------------------------------------------
local function checkTimeouts()
    local t0 = now()
    local paused = inLockdown()
    for _, t in pairs(Share.outgoing) do
        local idle = t0 - (t.lastActivity or t0)
        if paused then
            t.lastActivity = t0 -- don't time out while Blizzard blocks addon messages
        elseif t.status == "ping" and idle > TIMEOUT.ping then
            t.status, t.reason = "failed", "No answer - " .. short(t.to) .. " is offline, doesn't have the addon (v1.2+), or the name is misspelled"
            fire()
        elseif t.status == "offer" and idle > TIMEOUT.answer then
            t.status, t.reason = "failed", short(t.to) .. " did not answer"
            t.cancelled = true
            send(t.to, "C", t.id)
            fire()
        elseif t.status == "sending" and idle > TIMEOUT.finish then
            t.status, t.reason = "failed", "No confirmation from " .. short(t.to)
            t.cancelled = true
            fire()
        end
    end
    for key, t in pairs(Share.incoming) do
        local idle = t0 - (t.lastActivity or t0)
        if paused then
            t.lastActivity = t0
        elseif t.status == "asking" and idle > TIMEOUT.answer + 10 then
            failIncoming(t, "Offer expired")
            Share.incoming[key] = nil
        elseif t.status == "receiving" and idle > TIMEOUT.idle then
            if t.retries < 3 then
                local missing = {}
                for i = 1, t.total do
                    if not t.chunks[i] then
                        table.insert(missing, i)
                        if #table.concat(missing, ",") > 180 then
                            table.remove(missing)
                            break
                        end
                    end
                end
                t.retries = t.retries + 1
                t.lastActivity = t0
                send(t.from, "M", t.id, table.concat(missing, ","))
            else
                send(t.from, "F", t.id, "err")
                failIncoming(t, "Transfer timed out")
            end
        end
    end
end

---------------------------------------------------------------------------
-- Popups
---------------------------------------------------------------------------
local function setupPopups()
    if not StaticPopupDialogs then return end
    StaticPopupDialogs["PLAYERREP_SHARE_OFFER"] = {
        text = "|cffff5555Player Reputation|r\n\n%s wants to share %s player(s) with you.\n\nYou will see the list before anything is imported.",
        button1 = ACCEPT or "Accept",
        button2 = DECLINE or "Decline",
        OnAccept = function(self, data) Share.AcceptOffer(data) end,
        OnCancel = function(self, data, reason)
            if reason == "clicked" then Share.RejectOffer(data) end
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = false,
        preferredIndex = 3,
    }
    StaticPopupDialogs["PLAYERREP_SHARE_READY"] = {
        text = "|cffff5555Player Reputation|r\n\n%s's %s player(s) arrived.\nReview them now?",
        button1 = "Review",
        button2 = "Later",
        OnAccept = function(self, data) if ns.UI and ns.UI.OpenReview then ns.UI:OpenReview(data) end end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3,
    }
end

---------------------------------------------------------------------------
-- Status text for the UI
---------------------------------------------------------------------------
function Share.OutgoingStatus(t)
    if t.status == "ping" then return "|cffaaaaaaChecking if " .. short(t.to) .. " has the addon...|r" end
    if t.status == "offer" then return "|cffffd100Waiting for " .. short(t.to) .. " to accept...|r" end
    if t.status == "sending" then
        return string.format("|cff66ccffSending %d%%|r", math.floor(100 * math.min(t.sent or 0, t.total) / t.total))
    end
    if t.status == "done" then return "|cff55ff55Delivered|r" end
    if t.status == "rejected" then return "|cffff6666" .. (t.reason or "Declined") .. "|r" end
    return "|cffff6666" .. (t.reason or "Failed") .. "|r"
end

function Share.IncomingStatus(t)
    if t.status == "asking" then return "|cffffd100Waiting for your answer|r" end
    if t.status == "receiving" then
        return string.format("|cff66ccffReceiving %d/%d|r", t.received, t.total)
    end
    return "|cffff6666" .. (t.reason or "Failed") .. "|r"
end

function Share.List(tbl)
    local list = {}
    for _, t in pairs(tbl) do table.insert(list, t) end
    table.sort(list, function(a, b) return (a.started or a.lastActivity or 0) > (b.started or b.lastActivity or 0) end)
    return list
end

function Share.InboxList()
    local list = {}
    for key, item in pairs(ns.db.inbox) do
        item.key = key
        table.insert(list, item)
    end
    table.sort(list, function(a, b) return (a.date or 0) > (b.date or 0) end)
    return list
end

---------------------------------------------------------------------------
-- Hide "No player named 'X' is currently playing." for spellings we only tried
---------------------------------------------------------------------------
local function systemFilter(self, event, msg, ...)
    if type(msg) ~= "string" or ns.IsSecret(msg) or not ERR_CHAT_PLAYER_NOT_FOUND_S then return false end
    local pattern = "^" .. ERR_CHAT_PLAYER_NOT_FOUND_S:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%s", "(.+)") .. "$"
    local who = msg:match(pattern)
    local t = who and Share.expectFail[who]
    if t and now() - t < 10 then return true end
    return false
end

local function hookSystemMessages()
    local add = (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter) or ChatFrame_AddMessageEventFilter
    if add then pcall(add, "CHAT_MSG_SYSTEM", systemFilter) end
end
Share._systemFilter = systemFilter

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function(self, event, prefix, text, channel, sender)
    if event == "PLAYER_LOGIN" then
        if C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix then
            C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
        end
        setupPopups()
        hookSystemMessages()
        self:RegisterEvent("CHAT_MSG_ADDON")
        local acc = 0
        C_Timer.NewTicker(0.25, function()
            pump()
            acc = acc + 0.25
            if acc >= 1 then
                acc = 0
                checkTimeouts()
            end
        end)
        local pending = 0
        for _ in pairs(ns.db.inbox) do pending = pending + 1 end
        if pending > 0 then
            ns.Print(pending .. " shared list(s) from friends are waiting for your review (|cffffff00/pr|r -> Sharing).")
        end
    elseif event == "CHAT_MSG_ADDON" then
        if IsSecret(prefix) or IsSecret(text) or IsSecret(channel) or IsSecret(sender) then return end
        if prefix ~= PREFIX or type(text) ~= "string" or type(sender) ~= "string" then return end
        local ok, err = pcall(onMessage, text, channel, sender)
        if not ok and ns.debug then ns.Print("share error: " .. tostring(err)) end
    end
end)

-- test hooks
Share._onMessage = onMessage
Share._pump = pump
Share._checkTimeouts = checkTimeouts
Share._limits = LIMITS
