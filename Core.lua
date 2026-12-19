-- Player Reputation - Core: database, name normalization, categories, import/export
local ADDON_NAME, ns = ...

ns.VERSION = "1.2.0"
local PR = {}
ns.PR = PR
_G.PlayerReputation = PR

---------------------------------------------------------------------------
-- Secret value guard (Midnight / WoW Forever API)
-- Values coming from chat events or unit APIs can be "secret" while an
-- encounter / PvP match is active. Addon code must not compare or index
-- them, so every external value is checked with IsSecret() first.
---------------------------------------------------------------------------
function ns.IsSecret(v)
    local check = _G.issecretvalue
    if check and check(v) then return true end
    return false
end

-- Boolean from a unit API that may return a secret value -> false when hidden
function ns.SafeBool(v)
    if ns.IsSecret(v) then return false end
    return v and true or false
end
function ns.UnitIsPlayerSafe(unit) return ns.SafeBool(UnitIsPlayer(unit)) end
function ns.UnitExistsSafe(unit) return ns.SafeBool(UnitExists(unit)) end
function ns.UnitIsUnitSafe(a, b) return ns.SafeBool(UnitIsUnit(a, b)) end

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------
local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
ns.trim = trim

-- Lowercase that also folds Cyrillic and Latin-1 letters (string.lower is ASCII only)
local function ulower(s)
    s = s:lower()
    s = s:gsub("\208([\144-\175])", function(c)
        local b = c:byte()
        if b <= 159 then
            return "\208" .. string.char(b + 32)
        end
        return "\209" .. string.char(b - 32)
    end)
    s = s:gsub("\208([\128-\143])", function(c)
        return "\209" .. string.char(c:byte() + 16)
    end)
    s = s:gsub("\195([\128-\158])", function(c)
        local b = c:byte()
        if b == 151 then return "\195" .. c end
        return "\195" .. string.char(b + 32)
    end)
    return s
end
ns.ulower = ulower

function ns.Capitalize(name)
    return (name:gsub("^%l", string.upper))
end

function ns.MyRealm()
    local r = GetNormalizedRealmName and GetNormalizedRealmName()
    if not r or r == "" then
        r = GetRealmName and GetRealmName() or ""
        r = r:gsub("[%s%-]", "")
    end
    return r
end

function ns.NormRealm(realm)
    if not realm or realm == "" then return "" end
    return (realm:gsub("[%s%-]", ""))
end

-- WoW Forever has no realms: every character has a first name and a last name
-- ("Key Cow"). On Forever the "realm" field of an entry holds the last name.
function ns.IsForever()
    if C_NameUtil and C_NameUtil.ReplaceSurnameSeparatorWithLinkSeparator then return true end
    return ns.MyRealm() == ""
end

-- separator between first and last name: whitespace, "_", "." or Unicode
-- spaces / middle dots (the game may use a special separator character)
local SEP_PATTERNS = { "[%s_%.]+", "\194[\160\183]", "\226\128[\128-\191]", "\226\129[\128-\175]" }

-- "Key Cow" -> "Key", "Cow"; returns full, nil when there is no separator
function ns.SplitFull(full)
    if type(full) ~= "string" then return nil end
    full = trim(full)
    local bestPos, bestEnd
    for _, pat in ipairs(SEP_PATTERNS) do
        local a, b = full:find(pat)
        if a and (not bestPos or a < bestPos) then bestPos, bestEnd = a, b end
    end
    if not bestPos then return full, nil end
    local first = trim(full:sub(1, bestPos - 1))
    local last = full:sub(bestEnd + 1)
    for _, pat in ipairs(SEP_PATTERNS) do last = last:gsub(pat, "") end
    last = trim(last)
    if first == "" or last == "" then return full, nil end
    return first, last
end

-- Letters only, lower case: "Key Cow", "Key-Cow", "KeyCow" all compare equal
local function letters(s)
    s = ulower(s or "")
    for _, pat in ipairs(SEP_PATTERNS) do s = s:gsub(pat, "") end
    return (s:gsub("[%p%c%s]", ""))
end
ns.Letters = letters

-- "Name-Realm" -> "Name", "Realm" (realm may be nil)
function ns.SplitName(full)
    if type(full) ~= "string" then return nil end
    full = trim(full)
    if full == "" then return nil end
    local name, realm = full:match("^([^%-]+)%-(.+)$")
    if not name then return full, nil end
    return name, realm
end

-- Any typed / game-provided name -> first name, last name (or realm)
--   "Arthas-Firemaw" -> "Arthas", "Firemaw";  "Key Cow" -> "Key", "Cow"
function ns.ParseName(name, realm)
    name = trim(tostring(name or ""))
    realm = trim(tostring(realm or ""))
    if realm == "" then
        local n, r = ns.SplitName(name)
        if r then name, realm = n, r end
    end
    if realm == "" then
        local f, l = ns.SplitFull(name)
        if l then name, realm = f, l end
    end
    name = name:gsub("%s", "")
    realm = ns.NormRealm(realm)
    return name, realm
end

function ns.MakeKey(name, realm)
    return letters(name) .. letters(ns.NormRealm(realm))
end

-- How the game writes a full name
function ns.JoinName(name, realm)
    if not realm or realm == "" then return name end
    if ns.IsForever() then return name .. " " .. realm end
    return name .. "-" .. realm
end

-- Remember exactly how the game spells names (needed to whisper / share)
ns.seenNames = {}
local seenCount = 0
function ns.RememberName(raw)
    if type(raw) ~= "string" or ns.IsSecret(raw) or raw == "" or #raw > 80 then return end
    local n, r = ns.ParseName(raw)
    if r == "" and not ns.IsForever() then r = ns.MyRealm() end
    local key = ns.MakeKey(n, r)
    if key == "" then return end
    if not ns.seenNames[key] then
        seenCount = seenCount + 1
        if seenCount > 3000 then wipe(ns.seenNames); seenCount = 0 end
    end
    ns.seenNames[key] = raw
end

function ns.DisplayName(entry, short)
    if ns.IsForever() then return ns.JoinName(entry.name, entry.realm) end
    if entry.realm == "" then
        return short and entry.name or (entry.name .. " |cff888888(any)|r")
    end
    if short and entry.realm == ns.MyRealm() then return entry.name end
    return entry.name .. "-" .. entry.realm
end

function ns.ColorHex(c)
    return string.format("ff%02x%02x%02x", c[1] * 255, c[2] * 255, c[3] * 255)
end

---------------------------------------------------------------------------
-- Simple event bus for UI refreshes
---------------------------------------------------------------------------
local listeners = {}
function ns.On(event, fn)
    listeners[event] = listeners[event] or {}
    table.insert(listeners[event], fn)
end
function ns.Fire(event, ...)
    if listeners[event] then
        for _, fn in ipairs(listeners[event]) do fn(...) end
    end
end

---------------------------------------------------------------------------
-- Defaults
---------------------------------------------------------------------------
ns.DEFAULT_CATEGORIES = {
    ninja  = { name = "Ninja Looter", color = { 1.00, 0.22, 0.22 }, icon = "Interface\\Icons\\INV_Misc_Bag_08",
               builtin = true, order = 1, aliases = { "ninja", "nl", "looter" } },
    noob   = { name = "Noob",         color = { 1.00, 0.90, 0.15 }, icon = "Interface\\AddOns\\PlayerReputation\\Media\\Noob",
               builtin = true, order = 2, aliases = { "noob", "newb" } },
    leaver = { name = "Leaver",       color = { 0.70, 0.38, 1.00 }, icon = "Interface\\Icons\\Ability_Rogue_Sprint",
               builtin = true, order = 3, aliases = { "leaver", "quitter" } },
    toxic  = { name = "Toxic",        color = { 1.00, 0.55, 0.10 }, icon = "Interface\\Icons\\Spell_Nature_CorrosiveBreath",
               builtin = true, order = 4, aliases = { "toxic", "tox" } },
}

ns.CUSTOM_ICON = "Interface\\Icons\\INV_Misc_Note_01"
ns.CUSTOM_COLORS = {
    { 0.25, 0.75, 1.00 }, { 0.30, 0.90, 0.45 }, { 1.00, 0.45, 0.75 },
    { 0.55, 0.85, 0.85 }, { 0.85, 0.65, 0.40 }, { 0.65, 0.65, 0.65 },
}

ns.DEFAULT_SETTINGS = {
    shareEnabled = true,
    shareFriendsOnly = false,
    warnParty = true,
    warnRaid = true,
    warnWhisper = true,
    warnTarget = true,
    tooltip = true,
    contextMenu = true,
    outChat = true,
    outPopup = true,
    outSound = true,
    popupDuration = 12,
    whisperCooldown = 15, -- minutes
}

local function copyTable(t)
    if type(t) ~= "table" then return t end
    local r = {}
    for k, v in pairs(t) do
        r[k] = type(v) == "table" and copyTable(v) or v
    end
    return r
end
ns.CopyTable = copyTable

---------------------------------------------------------------------------
-- Database versioning
--   The saved database is never replaced or reset. On load we only ADD
--   missing tables/fields and run migrations step by step. Before any
--   migration a copy of players + categories is kept in db.backup.
--   A second copy is written per character at logout
--   (PlayerReputationCharBackup) and is used only if the main database
--   is missing entirely (e.g. a damaged SavedVariables file).
---------------------------------------------------------------------------
ns.DB_VERSION = 3

local MIGRATIONS = {
    -- v1 (1.0.0) -> v2 (1.1.0): sharing inbox, received log, source info on entries
    -- v2 -> v3 (1.2.0): two-part names for WoW Forever, letters-only keys
    -- ("Key Cow", "Key-Cow" and "KeyCow" become the same player). Records that
    -- end up with the same key are MERGED, never dropped.
    [3] = function(db)
        local old, new, rename = db.players, {}, {}
        for oldKey, e in pairs(old) do
            if type(e) == "table" and type(e.name) == "string" and e.name ~= "" then
                if (e.realm or "") == "" then
                    local f, l = ns.SplitFull(e.name)
                    if l then e.name, e.realm = f:gsub("%s", ""), l end
                end
                e.realm = e.realm or ""
                local key = ns.MakeKey(e.name, e.realm)
                local x = new[key]
                if x then
                    for id in pairs(e.cats or {}) do x.cats[id] = true end
                    if (e.note or "") ~= "" and e.note ~= x.note then
                        x.note = (x.note or "") ~= "" and (x.note .. " | " .. e.note) or e.note
                    end
                    if e.added and (not x.added or e.added < x.added) then x.added = e.added end
                    if e.lastSeen and (not x.lastSeen or e.lastSeen > x.lastSeen) then x.lastSeen = e.lastSeen end
                    if type(e.sources) == "table" then
                        x.sources = type(x.sources) == "table" and x.sources or {}
                        for _, src in ipairs(e.sources) do table.insert(x.sources, src) end
                    end
                else
                    e.cats = type(e.cats) == "table" and e.cats or {}
                    e.key = key
                    new[key] = e
                end
                rename[oldKey] = key
            else
                if type(db.quarantine) ~= "table" then db.quarantine = {} end
                db.quarantine[oldKey] = e
            end
        end
        db.players = new
        for _, r in ipairs(db.received or {}) do
            if r.key and rename[r.key] then r.key = rename[r.key] end
        end
    end,
    [2] = function(db)
        if type(db.inbox) ~= "table" then db.inbox = {} end
        if type(db.received) ~= "table" then db.received = {} end
        for _, e in pairs(db.players) do
            if type(e) == "table" and e.sources ~= nil and type(e.sources) ~= "table" then
                e.sources = nil
            end
        end
    end,
}

local function ensureTable(t, k)
    if type(t[k]) ~= "table" then t[k] = {} end
    return t[k]
end

function PR:InitDB()
    -- 1. Recover only when the main database does not exist at all
    if type(PlayerReputationDB) ~= "table" then
        local b = PlayerReputationCharBackup
        if type(b) == "table" and type(b.players) == "table" and next(b.players) then
            PlayerReputationDB = {
                version = b.version,
                players = copyTable(b.players),
                categories = type(b.categories) == "table" and copyTable(b.categories) or {},
                settings = type(b.settings) == "table" and copyTable(b.settings) or {},
            }
            self.restoredFromBackup = true
        else
            PlayerReputationDB = {}
        end
    end
    local db = PlayerReputationDB

    -- 2. Detect stored version (v1 databases have version = 1)
    local stored = tonumber(db.version)
    if not stored then stored = (type(db.players) == "table" and next(db.players)) and 1 or ns.DB_VERSION end

    -- 3. Make sure all tables exist without touching existing content
    ensureTable(db, "players")
    ensureTable(db, "categories")
    ensureTable(db, "settings")
    ensureTable(db, "ui")
    ensureTable(db, "inbox")
    ensureTable(db, "received")

    -- 4. Migrate step by step, keeping a copy of the old data first
    if stored < ns.DB_VERSION then
        db.backup = {
            fromVersion = stored,
            date = time(),
            players = copyTable(db.players),
            categories = copyTable(db.categories),
        }
        for v = stored + 1, ns.DB_VERSION do
            if MIGRATIONS[v] then MIGRATIONS[v](db) end
        end
        self.migratedFrom = stored
        db.version = ns.DB_VERSION
    elseif stored > ns.DB_VERSION then
        -- database from a NEWER addon version: use it as is, never downgrade
        self.newerDatabase = stored
    else
        db.version = ns.DB_VERSION
    end

    -- 5. Defaults: only fill what is missing
    for id, def in pairs(ns.DEFAULT_CATEGORIES) do
        local c = db.categories[id]
        if type(c) ~= "table" then
            db.categories[id] = copyTable(def)
        else
            -- keep the user's name/color; refresh static data (icon, aliases)
            c.builtin = true
            c.name = c.name or def.name
            c.color = type(c.color) == "table" and c.color or copyTable(def.color)
            c.icon = def.icon
            c.aliases = copyTable(def.aliases)
            c.order = c.order or def.order
        end
    end
    for id, c in pairs(db.categories) do
        if type(c) ~= "table" then
            db.categories[id] = nil
        else
            c.name = c.name or id
            c.color = type(c.color) == "table" and c.color or copyTable(ns.CUSTOM_COLORS[1])
            c.icon = c.icon or ns.CUSTOM_ICON
        end
    end
    for k, v in pairs(ns.DEFAULT_SETTINGS) do
        if db.settings[k] == nil then db.settings[k] = v end
    end

    -- 6. Repair records; anything unreadable is moved aside, never deleted
    for key, e in pairs(db.players) do
        if type(e) ~= "table" or type(e.name) ~= "string" or e.name == "" then
            ensureTable(db, "quarantine")[key] = e
            db.players[key] = nil
        else
            if type(e.cats) ~= "table" then e.cats = {} end
            e.realm = type(e.realm) == "string" and e.realm or ""
            e.note = type(e.note) == "string" and e.note or ""
            e.added = tonumber(e.added) or time()
            e.key = key
        end
    end

    self.db = db
    ns.db = db
    ns.settings = db.settings
end

-- Per-character safety copy, written at logout
function PR:WriteCharBackup()
    local db = self.db
    if not db or type(db.players) ~= "table" then return end
    PlayerReputationCharBackup = {
        version = db.version,
        date = time(),
        players = db.players,
        categories = db.categories,
        settings = db.settings,
    }
end

-- Undo the last migration (restores players/categories saved before it)
function PR:RestoreMigrationBackup()
    local b = self.db.backup
    if not b or type(b.players) ~= "table" then return false end
    for key, e in pairs(b.players) do
        if not self.db.players[key] then self.db.players[key] = copyTable(e) end
    end
    for id, c in pairs(b.categories or {}) do
        if not self.db.categories[id] then self.db.categories[id] = copyTable(c) end
    end
    ns.Fire("DB_CHANGED")
    return true
end

---------------------------------------------------------------------------
-- Categories
---------------------------------------------------------------------------
function PR:GetCategory(id)
    return self.db.categories[id]
end

function PR:GetCategories()
    local list = {}
    for id, c in pairs(self.db.categories) do
        c.id = id
        table.insert(list, c)
    end
    table.sort(list, function(a, b)
        if (a.order or 99) ~= (b.order or 99) then return (a.order or 99) < (b.order or 99) end
        return a.name < b.name
    end)
    return list
end

-- Resolve a category from user input: id, alias, full name or (optionally) unique name prefix
function PR:FindCategory(token, allowPrefix)
    if not token or token == "" then return nil end
    local t = ulower(token)
    if self.db.categories[t] then return t end
    local prefixHit, prefixCount = nil, 0
    for id, c in pairs(self.db.categories) do
        if c.aliases then
            for _, a in ipairs(c.aliases) do
                if a == t then return id end
            end
        end
        local n = ulower(c.name)
        if n == t or n:gsub("%s", "") == t then return id end
        if n:sub(1, #t) == t then
            prefixHit, prefixCount = id, prefixCount + 1
        end
    end
    if allowPrefix and prefixCount == 1 then return prefixHit end
    return nil
end

function PR:AddCategory(name, color)
    name = trim(name or "")
    if name == "" then return nil, "Category name is empty." end
    if self:FindCategory(name) then
        return nil, "A category with that name already exists."
    end
    local base = "c_" .. ulower(name):gsub("[^%w]", "")
    if base == "c_" then base = "c_custom" end
    local id, n = base, 1
    while self.db.categories[id] do
        n = n + 1
        id = base .. n
    end
    local count = 0
    for _ in pairs(self.db.categories) do count = count + 1 end
    self.db.categories[id] = {
        name = name,
        color = color or copyTable(ns.CUSTOM_COLORS[(count % #ns.CUSTOM_COLORS) + 1]),
        icon = ns.CUSTOM_ICON,
        order = 10 + count,
        aliases = { (ulower(name):gsub("%s", "")) },
    }
    ns.Fire("DB_CHANGED")
    return id
end

function PR:RenameCategory(id, name)
    name = trim(name or "")
    local c = self.db.categories[id]
    if not c or name == "" then return end
    c.name = name
    ns.Fire("DB_CHANGED")
end

function PR:SetCategoryColor(id, r, g, b)
    local c = self.db.categories[id]
    if not c then return end
    c.color = { r, g, b }
    ns.Fire("DB_CHANGED")
end

function PR:DeleteCategory(id)
    local c = self.db.categories[id]
    if not c or c.builtin then return false end
    self.db.categories[id] = nil
    for _, e in pairs(self.db.players) do e.cats[id] = nil end
    ns.Fire("DB_CHANGED")
    return true
end

function PR:CategoryCount(id)
    local n = 0
    for _, e in pairs(self.db.players) do
        if e.cats[id] then n = n + 1 end
    end
    return n
end

-- Sorted list of category tables for an entry
function PR:EntryCategories(entry)
    local list = {}
    for id in pairs(entry.cats) do
        local c = self.db.categories[id]
        if c then
            c.id = id
            table.insert(list, c)
        end
    end
    table.sort(list, function(a, b) return (a.order or 99) < (b.order or 99) end)
    return list
end

function PR:CategoryText(entry, sep)
    local parts = {}
    for _, c in ipairs(self:EntryCategories(entry)) do
        table.insert(parts, "|c" .. ns.ColorHex(c.color) .. c.name .. "|r")
    end
    if #parts == 0 then return "|cff888888(no category)|r" end
    return table.concat(parts, sep or ", ")
end

---------------------------------------------------------------------------
-- Players
---------------------------------------------------------------------------
-- Look up a player. realm nil/"" means "unknown": own realm is tried, then
-- entries saved without a realm ("any realm").
function PR:GetPlayer(name, realm)
    if not name or name == "" then return nil end
    local players = self.db.players
    if realm and realm ~= "" then
        local e = players[ns.MakeKey(name, realm)]
        if e then return e end
    else
        local e = players[ns.MakeKey(name, ns.MyRealm())]
        if e then return e end
    end
    local e = players[ns.MakeKey(name, "")]
    if e then return e end
    -- "Key Cow" also matches an entry saved with the first name only
    local first, last = ns.SplitFull(name)
    if last then return players[ns.MakeKey(first, "")] end
    return nil
end

function PR:Count()
    local n = 0
    for _ in pairs(self.db.players) do n = n + 1 end
    return n
end

-- Add or update a player.
--   cats: set {id=true} or list {id,...}; merged into existing categories
--   note: string or nil (nil = keep existing)
function PR:AddPlayer(name, realm, cats, note)
    name, realm = ns.ParseName(name, realm)
    if name == "" then return nil, "Player name is empty." end
    name = ns.Capitalize(name)
    if ns.IsForever() then realm = ns.Capitalize(realm) end
    local players = self.db.players
    local key = ns.MakeKey(name, realm)
    local entry = players[key]
    local isNew = false

    if not entry then
        if realm ~= "" then
            -- upgrade an "any realm" entry with the same name
            local wild = players[ns.MakeKey(name, "")]
            if wild then
                players[wild.key or ns.MakeKey(name, "")] = nil
                entry = wild
                entry.realm = realm
            end
        else
            -- adding without realm: if exactly one saved entry has this name, use it
            local lname, found, count = letters(name), nil, 0
            for _, e in pairs(players) do
                if letters(e.name) == lname then found, count = e, count + 1 end
            end
            if count == 1 then
                entry = found
                key = entry.key
            end
        end
    end

    if not entry then
        entry = { name = name, realm = realm, cats = {}, note = "", added = time() }
        isNew = true
    end
    entry.key = ns.MakeKey(entry.name, entry.realm)
    players[entry.key] = entry

    if cats then
        if cats[1] then
            for _, id in ipairs(cats) do entry.cats[id] = true end
        else
            for id, v in pairs(cats) do entry.cats[id] = v and true or nil end
        end
    end
    if note then entry.note = trim(note) end
    entry.modified = time()
    ns.Fire("DB_CHANGED")
    return entry, isNew
end

-- Replace an entry entirely (used by the edit form; handles rename/realm change)
function PR:SavePlayer(oldKey, name, realm, catSet, note)
    if ns.ParseName(name, realm) == "" then return nil, "Player name is empty." end
    local old = oldKey and self.db.players[oldKey]
    local added = old and old.added
    local lastSeen = old and old.lastSeen
    if old then self.db.players[oldKey] = nil end
    local entry = self:AddPlayer(name, realm, nil, note)
    entry.cats = {}
    for id, v in pairs(catSet or {}) do
        if v then entry.cats[id] = true end
    end
    if added and added < entry.added then entry.added = added end
    entry.lastSeen = entry.lastSeen or lastSeen
    ns.Fire("DB_CHANGED")
    return entry
end

function PR:RemovePlayer(key)
    local e = self.db.players[key]
    if not e then return nil end
    self.db.players[key] = nil
    self.lastRemoved = e
    ns.Fire("DB_CHANGED")
    return e
end

function PR:UndoRemove()
    local e = self.lastRemoved
    if not e then return nil end
    self.lastRemoved = nil
    e.key = ns.MakeKey(e.name, e.realm)
    self.db.players[e.key] = e
    ns.Fire("DB_CHANGED")
    return e
end

function PR:ToggleCategory(name, realm, catId)
    local e = self:GetPlayer(name, realm)
    if e and e.cats[catId] then
        e.cats[catId] = nil
        e.modified = time()
        ns.Fire("DB_CHANGED")
        return e, false
    end
    e = self:AddPlayer(name, realm, { catId })
    return e, true
end

function PR:Touch(entry)
    entry.lastSeen = time()
end

-- Search by name (substring, case-insensitive) and optional category id
function PR:Search(text, catId)
    local list = {}
    local q = text and ulower(trim(text)) or ""
    local ql = letters(q)
    for _, e in pairs(self.db.players) do
        local ok = true
        if q ~= "" then
            local full = letters(e.name .. e.realm)
            ok = (ql ~= "" and full:find(ql, 1, true) ~= nil) or ulower(e.note):find(q, 1, true) ~= nil
        end
        if ok and catId then ok = e.cats[catId] ~= nil end
        if ok then table.insert(list, e) end
    end
    table.sort(list, function(a, b)
        local an, bn = ulower(a.name), ulower(b.name)
        if an ~= bn then return an < bn end
        return a.realm < b.realm
    end)
    return list
end

function PR:Recent(n)
    local list = {}
    for _, e in pairs(self.db.players) do table.insert(list, e) end
    table.sort(list, function(a, b) return (a.added or 0) > (b.added or 0) end)
    local r = {}
    for i = 1, math.min(n, #list) do r[i] = list[i] end
    return r
end

---------------------------------------------------------------------------
-- Import / Export (plain text, one record per line)
--   PRCAT^id^name^r,g,b
--   PR^name^realm^cat1,cat2^note^added^lastSeen
---------------------------------------------------------------------------
local function esc(s)
    s = tostring(s or "")
    return (s:gsub("%%", "%%25"):gsub("%^", "%%5E"):gsub("|", "%%7C"):gsub("\n", "%%0A")
        :gsub("~", "%%7E"):gsub("#", "%%23"):gsub("\r", "%%0D"))
end
ns.Escape = esc
local function unesc(s)
    return (s:gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end))
end
ns.Unescape = unesc
local function splitCaret(line)
    local out = {}
    for field in (line .. "^"):gmatch("([^%^]*)%^") do table.insert(out, field) end
    return out
end

function PR:Export()
    local lines = { "# Player Reputation export v1 - " .. date("%Y-%m-%d %H:%M") }
    for _, c in ipairs(self:GetCategories()) do
        if not c.builtin then
            table.insert(lines, string.format("PRCAT^%s^%s^%.2f,%.2f,%.2f", esc(c.id), esc(c.name),
                c.color[1], c.color[2], c.color[3]))
        end
    end
    for _, e in ipairs(self:Search("")) do
        local cats = {}
        for id in pairs(e.cats) do table.insert(cats, id) end
        table.sort(cats)
        table.insert(lines, table.concat({ "PR", esc(e.name), esc(e.realm), esc(table.concat(cats, ",")),
            esc(e.note), tostring(e.added or 0), tostring(e.lastSeen or 0) }, "^"))
    end
    return table.concat(lines, "\n")
end

-- Merge import. Returns added, updated, skipped
function PR:Import(text)
    local added, updated, skipped = 0, 0, 0
    text = (text or ""):gsub("||", "|")
    for raw in text:gmatch("[^\r\n]+") do
        local line = trim(raw)
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local f = splitCaret(line)
            if f[1] == "PRCAT" and f[2] and f[3] then
                local id, name = unesc(f[2]), unesc(f[3])
                if not self.db.categories[id] then
                    local r, g, b = (f[4] or ""):match("([%d%.]+),([%d%.]+),([%d%.]+)")
                    local count = 0
                    for _ in pairs(self.db.categories) do count = count + 1 end
                    self.db.categories[id] = {
                        name = name,
                        color = r and { tonumber(r), tonumber(g), tonumber(b) } or copyTable(ns.CUSTOM_COLORS[1]),
                        icon = ns.CUSTOM_ICON,
                        order = 10 + count,
                        aliases = { (ulower(name):gsub("%s", "")) },
                    }
                end
            elseif f[1] == "PR" and f[2] and f[2] ~= "" then
                local name, realm = unesc(f[2]), unesc(f[3] or "")
                local cats = {}
                for id in unesc(f[4] or ""):gmatch("[^,]+") do
                    if self.db.categories[id] then table.insert(cats, id) end
                end
                local existing = self:GetPlayer(name, realm ~= "" and realm or nil)
                local note = unesc(f[5] or "")
                if existing and existing.note ~= "" and note ~= "" and not existing.note:find(note, 1, true) then
                    note = existing.note .. " | " .. note
                elseif existing and note == "" then
                    note = nil
                end
                local e, isNew = self:AddPlayer(name, realm, cats, note)
                if e then
                    local a, ls = tonumber(f[6] or ""), tonumber(f[7] or "")
                    if a and a > 0 and (isNew or a < (e.added or a)) then e.added = a end
                    if ls and ls > 0 and ls > (e.lastSeen or 0) then e.lastSeen = ls end
                    if isNew then added = added + 1 else updated = updated + 1 end
                else
                    skipped = skipped + 1
                end
            else
                skipped = skipped + 1
            end
        end
    end
    ns.Fire("DB_CHANGED")
    return added, updated, skipped
end

---------------------------------------------------------------------------
-- Chat output
---------------------------------------------------------------------------
ns.PREFIX = "|cffff5555Player|r|cffffffffRep|r: "
function ns.Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage(ns.PREFIX .. tostring(msg))
end

function ns.IconString(path, size)
    return "|T" .. path .. ":" .. (size or 14) .. ":" .. (size or 14) .. ":0:0:64:64:5:59:5:59|t"
end

-- "Added by" information for records that came from friends
function PR:SourceLines(entry)
    local lines = {}
    if type(entry.sources) ~= "table" then return lines end
    for _, src in ipairs(entry.sources) do
        local cats = {}
        for _, id in ipairs(src.cats or {}) do
            local c = self.db.categories[id]
            table.insert(cats, c and ("|c" .. ns.ColorHex(c.color) .. c.name .. "|r") or id)
        end
        table.insert(lines, string.format("%s %s, %s%s",
            src.created and "Added by" or "Shared by", src.from or "?", date("%Y-%m-%d", src.date or 0),
            #cats > 0 and (" - " .. table.concat(cats, ", ")) or ""))
    end
    return lines
end
