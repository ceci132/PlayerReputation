-- Player Reputation - slash commands
local ADDON_NAME, ns = ...
local PR = ns.PR

local function catList()
    local parts = {}
    for _, c in ipairs(PR:GetCategories()) do
        local cmd = c.aliases and c.aliases[1] or c.id
        table.insert(parts, "|c" .. ns.ColorHex(c.color) .. cmd .. "|r")
    end
    return table.concat(parts, ", ")
end

-- Work out the realm / last name for a name typed without one:
-- current target -> group members -> saved players -> unknown ("any")
local function resolveTyped(input)
    if not input or input == "" then return nil end
    local lower = ns.ulower(input)
    if lower == "target" or lower == "%t" then
        if ns.UnitIsPlayerSafe("target") then
            local n, r = ns.UnitNameRealm("target")
            return n, r
        end
        return nil
    end
    local name, realm = ns.ParseName(input)
    if realm ~= "" then return name, realm end
    local lname = ns.Letters(name)
    local units = { "target", "mouseover", "focus" }
    if IsInGroup() then
        local raid = IsInRaid()
        for i = 1, GetNumGroupMembers() do
            table.insert(units, (raid and "raid" or "party") .. i)
        end
    end
    for _, u in ipairs(units) do
        if ns.UnitExistsSafe(u) and ns.UnitIsPlayerSafe(u) then
            local n, r = ns.UnitNameRealm(u)
            if n then
                local un, ur = ns.ParseName(n, r)
                if ns.Letters(un) == lname then return un, ur end
            end
        end
    end
    local found, count = nil, 0
    for _, e in pairs(ns.db.players) do
        if ns.Letters(e.name) == lname then found, count = e, count + 1 end
    end
    if count == 1 then return found.name, found.realm end
    return name, ""
end

-- WoW Forever names have two words ("Key Cow"): take one or two tokens as the name
local function takeName(tokens)
    local t1, t2 = tokens[1], tokens[2]
    if t1 and t2 and ns.ulower(t1) ~= "target" and not PR:FindCategory(t2, true) then
        local two = t1 .. " " .. t2
        if ns.IsForever() or PR:GetPlayer(two) then return two, 3 end
    end
    return t1, 2
end

local function tokenize(rest)
    local tokens = {}
    for t in rest:gmatch("%S+") do table.insert(tokens, t) end
    return tokens
end

local function printEntry(e)
    local line = "  " .. ns.DisplayName(e, true) .. " - " .. PR:CategoryText(e)
    if e.note ~= "" then line = line .. " |cffaaaaaa- " .. e.note .. "|r" end
    DEFAULT_CHAT_FRAME:AddMessage(line)
end

local function help()
    ns.Print("commands:")
    local lines = {
        "|cffffff00/pr|r - open / close the window",
        "|cffffff00/pr add|r - quick-add window (uses your target)",
        "|cffffff00/pr add <name> <category> [more categories] [note]|r",
        "    e.g. /pr add Arthas ninja toxic Rolled need on everything",
        "    <name> can be the full name (Key Cow), Name-Realm or 'target'",
        "|cffffff00/pr remove <name> [category]|r - remove player (or only one category)",
        "|cffffff00/pr undo|r - restore the last removed player",
        "|cffffff00/pr note <name> <text>|r - set a personal note",
        "|cffffff00/pr search <text>|r - search names, realms and notes",
        "|cffffff00/pr list [category]|r - print saved players",
        "|cffffff00/pr check|r - check your current group now",
        "|cffffff00/pr test|r - show a test warning",
        "|cffffff00/pr share [name]|r - share players with a friend who has the addon",
        "|cffffff00/pr export|r / |cffffff00/pr import|r - backup or share your list as text",
        "|cffffff00/pr restorebackup|r - re-add players saved before the last addon update",
        "Categories: " .. catList(),
    }
    for _, l in ipairs(lines) do DEFAULT_CHAT_FRAME:AddMessage("  " .. l) end
end

local function cmdAdd(rest)
    if rest == "" then
        local n, r = nil, nil
        if ns.UnitIsPlayerSafe("target") and not ns.UnitIsUnitSafe("target", "player") then n, r = ns.UnitNameRealm("target") end
        ns.UI:OpenEdit(n, r)
        return
    end
    local tokens = tokenize(rest)
    local nameTok, first = takeName(tokens)
    local name, realm = resolveTyped(nameTok)
    if not name then
        ns.Print("|cffff6666No player target.|r")
        return
    end
    local cats, i = {}, first
    while tokens[i] do
        -- first category may be abbreviated ("lea"), later words must match exactly
        local id = PR:FindCategory(tokens[i], i == first)
        if not id then break end
        table.insert(cats, id)
        i = i + 1
    end
    local note = nil
    if tokens[i] then
        note = table.concat(tokens, " ", i)
        if #cats == 0 then
            ns.Print("|cffff6666Unknown category '" .. tokens[i] .. "'.|r Use: " .. catList())
            return
        end
    end
    if #cats == 0 then
        ns.UI:OpenEdit(name, realm)
        return
    end
    local e, isNew = PR:AddPlayer(name, realm, cats, note)
    if not e then return end
    if note and not isNew then
        -- keep older notes when adding from the command line
        local old = e.note
        if old ~= note and not old:find(note, 1, true) then e.note = note end
    end
    ns.Print((isNew and "Added " or "Updated ") .. ns.DisplayName(e) .. " - " .. PR:CategoryText(e))
    if realm == "" then
        if ns.IsForever() then
            DEFAULT_CHAT_FRAME:AddMessage("  |cff888888No last name given: this entry matches every character with this first name. Type the full name (e.g. Key Cow) to be precise.|r")
        else
            DEFAULT_CHAT_FRAME:AddMessage("  |cff888888Realm unknown: this entry matches the name on any realm. Use Name-Realm to be precise.|r")
        end
    end
end

local function cmdRemove(rest)
    local tokens = tokenize(rest)
    local nameTok, i = takeName(tokens)
    local catTok = tokens[i]
    if not nameTok then
        ns.Print("Usage: /pr remove <name> [category]")
        return
    end
    local name, realm = ns.ParseName(nameTok)
    local e = PR:GetPlayer(name, realm)
    if not e then
        -- try any realm / last name with that name
        local lname = ns.Letters(name)
        for _, m in ipairs(PR:Search(name)) do
            if ns.Letters(m.name) == lname then e = m break end
        end
    end
    if not e then
        ns.Print("Not found: " .. nameTok)
        return
    end
    if catTok and catTok ~= "" then
        local id = PR:FindCategory(catTok, true)
        if not id then
            ns.Print("|cffff6666Unknown category '" .. catTok .. "'.|r")
            return
        end
        e.cats[id] = nil
        ns.Fire("DB_CHANGED")
        ns.Print("Removed " .. PR:GetCategory(id).name .. " from " .. ns.DisplayName(e, true) .. ".")
        return
    end
    PR:RemovePlayer(e.key)
    ns.Print("Removed " .. ns.DisplayName(e, true) .. ". |cffffff00/pr undo|r to restore.")
end

local function cmdNote(rest)
    local tokens = tokenize(rest)
    local nameTok, i = takeName(tokens)
    if not nameTok then
        ns.Print("Usage: /pr note <name> <text>")
        return
    end
    local text = table.concat(tokens, " ", i)
    local name, realm = resolveTyped(nameTok)
    if not name then return end
    local e = PR:AddPlayer(name, realm, nil, text)
    if e then ns.Print("Note saved for " .. ns.DisplayName(e, true) .. ".") end
end

local function cmdList(rest)
    local catId = rest ~= "" and PR:FindCategory(rest, true) or nil
    if rest ~= "" and not catId then
        ns.Print("|cffff6666Unknown category '" .. rest .. "'.|r Use: " .. catList())
        return
    end
    local list = PR:Search("", catId)
    ns.Print(#list .. " player(s)" .. (catId and (" in " .. PR:GetCategory(catId).name) or "") .. ":")
    for i, e in ipairs(list) do
        if i > 40 then
            DEFAULT_CHAT_FRAME:AddMessage("  ...and " .. (#list - 40) .. " more. Type /pr to see all.")
            break
        end
        printEntry(e)
    end
end

local function cmdSearch(rest)
    if rest == "" then
        ns.UI:ShowPlayers("")
        return
    end
    local list = PR:Search(rest)
    if #list == 0 then
        ns.Print("No match for '" .. rest .. "'.")
        return
    end
    ns.Print(#list .. " match(es) for '" .. rest .. "':")
    for i, e in ipairs(list) do
        if i > 20 then
            DEFAULT_CHAT_FRAME:AddMessage("  ...more results in the window.")
            ns.UI:ShowPlayers(rest)
            break
        end
        printEntry(e)
    end
end

SLASH_PLAYERREPUTATION1 = "/pr"
SLASH_PLAYERREPUTATION2 = "/playerrep"
SlashCmdList.PLAYERREPUTATION = function(msg)
    msg = ns.trim(msg or "")
    local cmd, rest = msg:match("^(%S+)%s*(.*)$")
    cmd = cmd and cmd:lower() or ""
    rest = rest or ""

    if cmd == "" then
        ns.UI:Toggle()
    elseif cmd == "add" or cmd == "a" then
        cmdAdd(rest)
    elseif cmd == "remove" or cmd == "rm" or cmd == "del" or cmd == "delete" then
        cmdRemove(rest)
    elseif cmd == "undo" then
        local e = PR:UndoRemove()
        ns.Print(e and ("Restored " .. ns.DisplayName(e, true) .. ".") or "Nothing to undo.")
    elseif cmd == "note" then
        cmdNote(rest)
    elseif cmd == "search" or cmd == "find" or cmd == "s" then
        cmdSearch(rest)
    elseif cmd == "list" or cmd == "ls" then
        cmdList(rest)
    elseif cmd == "check" then
        if not IsInGroup() then
            ns.Print("You are not in a group.")
        else
            ns.CheckGroupNow()
        end
    elseif cmd == "test" then
        ns.TestWarning()
    elseif cmd == "share" then
        local keys = {}
        if rest ~= "" then
            local n, r = ns.ParseName(rest)
            local e = PR:GetPlayer(n, r)
            if e then table.insert(keys, e.key) end
        end
        ns.UI:OpenShareDialog(keys)
    elseif cmd == "sharing" then
        ns.UI:ShowPanel("sharing")
    elseif cmd == "restorebackup" then
        if PR:RestoreMigrationBackup() then
            ns.Print("Backup restored: missing players from before the last update were added back. Nothing was removed.")
        else
            ns.Print("No update backup found.")
        end
    elseif cmd == "export" then
        ns.UI:ShowIO("export")
    elseif cmd == "import" then
        ns.UI:ShowIO("import")
    elseif cmd == "settings" or cmd == "config" or cmd == "options" then
        ns.UI:ShowPanel("settings")
    elseif cmd == "cats" or cmd == "categories" then
        ns.UI:ShowPanel("categories")
    elseif cmd == "help" or cmd == "?" then
        help()
    else
        help()
    end
end
