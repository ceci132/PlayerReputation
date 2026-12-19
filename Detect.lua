-- Player Reputation - automatic detection: group, whispers, target, tooltip, context menus
local ADDON_NAME, ns = ...
local PR = ns.PR
local IsSecret = ns.IsSecret

local groupWarned = {}   -- key -> true, cleared when you leave the group
local groupKnown = {}    -- member key -> true: already in the group at a previous scan
local groupScanned = false
local whisperWarned = {} -- key -> time() of last whisper warning
local targetWarned = {}  -- key -> true for this login session
local pendingRescan = false

---------------------------------------------------------------------------
-- Warning output: chat + sound + popup
---------------------------------------------------------------------------
local CONTEXT_LABEL = {
    party = "in your party",
    raid = "in your raid",
    whisper = "whispered you",
    target = "targeted",
    test = "test warning",
}

local function chatWarning(entry, context)
    ns.Print("|cffff3333WARNING|r " .. ns.DisplayName(entry, true) .. " |cffaaaaaa(" ..
        (CONTEXT_LABEL[context] or context) .. ")|r - " .. PR:CategoryText(entry))
    if entry.note and entry.note ~= "" then
        DEFAULT_CHAT_FRAME:AddMessage("    |cffccccccNote:|r " .. entry.note)
    end
end

-- Popup -------------------------------------------------------------------
local popup
local MAX_POPUP_ROWS = 6

local function savePopupPos(f)
    local point, _, relPoint, x, y = f:GetPoint()
    ns.db.ui.popup = { point = point, relPoint = relPoint, x = x, y = y }
end

local function createPopup()
    local f = CreateFrame("Button", "PlayerReputationWarning", UIParent, "BackdropTemplate")
    f:SetSize(340, 80)
    f:SetFrameStrata("HIGH")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    f:SetBackdropColor(0.07, 0.05, 0.05, 0.94)
    f:SetBackdropBorderColor(0.9, 0.2, 0.2, 1)

    local p = ns.db.ui.popup
    if p then
        f:SetPoint(p.point, UIParent, p.relPoint, p.x, p.y)
    else
        f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end

    f.accent = f:CreateTexture(nil, "ARTWORK")
    f.accent:SetColorTexture(0.9, 0.2, 0.2, 1)
    f.accent:SetPoint("TOPLEFT", 1, -1)
    f.accent:SetPoint("BOTTOMLEFT", 1, 1)
    f.accent:SetWidth(4)

    f.icon = f:CreateTexture(nil, "ARTWORK")
    f.icon:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
    f.icon:SetSize(26, 26)
    f.icon:SetPoint("TOPLEFT", 12, -8)

    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    f.title:SetPoint("LEFT", f.icon, "RIGHT", 8, 0)
    f.title:SetText("PLAYER WARNING")
    f.title:SetTextColor(1, 0.3, 0.3)

    f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.sub:SetPoint("LEFT", f.title, "RIGHT", 8, -1)

    f.close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    f.close:SetSize(22, 22)
    f.close:SetPoint("TOPRIGHT", -3, -3)
    f.close:SetScript("OnClick", function() f:Hide() end)

    f.body = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.body:SetPoint("TOPLEFT", 14, -40)
    f.body:SetPoint("TOPRIGHT", -14, -40)
    f.body:SetJustifyH("LEFT")
    f.body:SetJustifyV("TOP")
    f.body:SetSpacing(2)

    f.hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    f.hint:SetPoint("BOTTOMRIGHT", -8, 5)
    f.hint:SetText("click: open  |  drag: move")

    f:SetScript("OnDragStart", function(self) self:StartMoving() end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        savePopupPos(self)
    end)
    f:SetScript("OnClick", function(self, button)
        if button == "LeftButton" and self.firstKey and ns.UI then
            ns.UI:OpenEditByKey(self.firstKey)
        end
        self:Hide()
    end)
    f:SetScript("OnEnter", function(self) self.hovered = true end)
    f:SetScript("OnLeave", function(self) self.hovered = false end)
    f:SetScript("OnUpdate", function(self, elapsed)
        if self.hovered or not self.expire then return end
        self.expire = self.expire - elapsed
        if self.expire <= 0 then
            self.expire = nil
            if UIFrameFadeOut then
                UIFrameFadeOut(self, 0.6, 1, 0)
                C_Timer.After(0.65, function()
                    if not self.expire then
                        self:Hide()
                        self:SetAlpha(1)
                    end
                end)
            else
                self:Hide()
            end
        end
    end)
    f:Hide()
    return f
end

function ns.ResetPopupPosition()
    ns.db.ui.popup = nil
    if popup then
        popup:ClearAllPoints()
        popup:SetPoint("TOP", UIParent, "TOP", 0, -140)
    end
end

local function showPopup(entries, context)
    popup = popup or createPopup()
    -- merge with an already visible popup
    if popup:IsShown() and popup.entries then
        local seen = {}
        for _, e in ipairs(popup.entries) do seen[e.key] = true end
        for _, e in ipairs(entries) do
            if not seen[e.key] then table.insert(popup.entries, e) end
        end
        entries = popup.entries
    end
    popup.entries = entries
    popup.firstKey = entries[1] and entries[1].key

    local lines = {}
    for i, e in ipairs(entries) do
        if i > MAX_POPUP_ROWS then
            table.insert(lines, string.format("|cffaaaaaa...and %d more (open /pr)|r", #entries - MAX_POPUP_ROWS))
            break
        end
        local icons = ""
        for _, c in ipairs(PR:EntryCategories(e)) do icons = icons .. ns.IconString(c.icon, 14) .. " " end
        table.insert(lines, icons .. "|cffffffff" .. ns.DisplayName(e, true) .. "|r")
        table.insert(lines, "    " .. PR:CategoryText(e))
        if e.note and e.note ~= "" then
            table.insert(lines, "    |cffbbbbbb\"" .. e.note .. "\"|r")
        end
        local src = PR.SourceLines and PR:SourceLines(e)[1]
        if src then table.insert(lines, "    |cff88bbff" .. src .. "|r") end
    end
    popup.sub:SetText("(" .. (CONTEXT_LABEL[context] or context) .. ")")
    popup.body:SetText(table.concat(lines, "\n"))
    popup:SetHeight(math.max(80, popup.body:GetStringHeight() + 60))
    if UIFrameFadeRemoveFrame then UIFrameFadeRemoveFrame(popup) end
    popup:SetAlpha(1)
    popup.expire = ns.settings.popupDuration
    popup:Show()
end

-- Main entry point for warnings
function ns.Warn(entries, context)
    if #entries == 0 then return end
    local s = ns.settings
    if s.outChat then
        for _, e in ipairs(entries) do chatWarning(e, context) end
    end
    if s.outPopup then showPopup(entries, context) end
    if s.outSound then
        PlaySound(SOUNDKIT and SOUNDKIT.RAID_WARNING or 8959, "Master")
    end
end

function ns.TestWarning()
    local sample = {
        key = "__test", name = "ExamplePlayer", realm = ns.MyRealm(),
        cats = { ninja = true, toxic = true }, note = "Took loot without following the agreed rules.",
    }
    ns.Warn({ sample }, "test")
end

---------------------------------------------------------------------------
-- Unit helpers (secret-safe)
---------------------------------------------------------------------------
-- Returns name, realm for a unit, or nil if unavailable / secret
function ns.UnitNameRealm(unit)
    local name, realm = UnitName(unit)
    if IsSecret(name) or IsSecret(realm) then return nil, nil, true end
    if not name or name == "" or name == UNKNOWNOBJECT then return nil end
    -- remember the exact spelling the game uses (needed for sharing)
    ns.RememberName((realm and realm ~= "") and (name .. "-" .. realm) or name)
    if not realm or realm == "" then realm = ns.MyRealm() end
    return name, realm
end

local unitIsPlayer = ns.UnitIsPlayerSafe

---------------------------------------------------------------------------
-- A. Group scan
---------------------------------------------------------------------------
local function scanGroup(manual)
    if not IsInGroup() then
        wipe(groupWarned)
        wipe(groupKnown)
        groupScanned = false
        return
    end
    local raid = IsInRaid()
    local s = ns.settings
    if not manual and ((raid and not s.warnRaid) or (not raid and not s.warnParty)) then return end

    local hits = {}
    local n = GetNumGroupMembers()
    local prefix, count = "party", n - 1
    if raid then prefix, count = "raid", n end
    for i = 1, count do
        local unit = prefix .. i
        local name, realm, secret = ns.UnitNameRealm(unit)
        if secret then
            pendingRescan = true
        elseif name and not ns.UnitIsUnitSafe(unit, "player") then
            local memberKey = ns.MakeKey(name, realm)
            local isNewMember = not groupKnown[memberKey]
            groupKnown[memberKey] = true
            local e = PR:GetPlayer(name, realm)
            if e then
                PR:Touch(e)
                -- warn for people who join (or who were there when you joined);
                -- someone you tag mid-group is not announced back to you later
                if not groupWarned[e.key] and (manual or not groupScanned or isNewMember) then
                    groupWarned[e.key] = true
                    table.insert(hits, e)
                end
            end
        end
    end
    if not pendingRescan then groupScanned = true end
    ns.Warn(hits, raid and "raid" or "party")
    if manual and #hits == 0 then
        ns.Print(pendingRescan and "Names are hidden by Blizzard right now (encounter/PvP). Try again later."
            or "No tracked players in your group.")
    end
end

local scanQueued = false
local function queueScan(delay)
    if scanQueued then return end
    scanQueued = true
    C_Timer.After(delay or 0.6, function()
        scanQueued = false
        scanGroup()
    end)
end
ns.QueueGroupScan = queueScan

function ns.CheckGroupNow()
    wipe(groupWarned)
    scanGroup(true)
end

-- Players you tag while already grouped with them are not announced back to you;
-- the target indicator and tooltip update right away.
ns.On("DB_CHANGED", function()
    if ns.UpdateTargetIndicator then ns.UpdateTargetIndicator() end
end)

---------------------------------------------------------------------------
-- B. Whispers
---------------------------------------------------------------------------
local function onWhisper(sender)
    if not ns.settings.warnWhisper then return end
    if IsSecret(sender) then return end -- encounter / PvP lockdown: sender hidden by Blizzard
    ns.RememberName(sender)
    local name, realm = ns.SplitName(sender)
    if not name then return end
    local e = PR:GetPlayer(name, realm)
    if not e then return end
    PR:Touch(e)
    local last = whisperWarned[e.key]
    local cooldown = (ns.settings.whisperCooldown or 15) * 60
    if last and time() - last < cooldown then return end
    whisperWarned[e.key] = time()
    ns.Warn({ e }, "whisper")
end

---------------------------------------------------------------------------
-- C. Target indicator
---------------------------------------------------------------------------
local indicator
local function createIndicator()
    local parent = TargetFrame or UIParent
    local f = CreateFrame("Frame", "PlayerReputationTargetIndicator", parent, "BackdropTemplate")
    f:SetSize(24, 24)
    f:SetFrameStrata("HIGH")
    if TargetFrame then
        f:SetPoint("BOTTOMLEFT", TargetFrame, "TOPLEFT", 40, -12)
    else
        f:SetPoint("CENTER", UIParent, "CENTER", 0, 200)
    end
    f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
    f:SetBackdropColor(0, 0, 0, 0.75)
    f.icons = {}
    f.label = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    f:EnableMouse(true)
    f:SetScript("OnEnter", function(self)
        if not self.entry then return end
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Player Reputation", 1, 0.3, 0.3)
        GameTooltip:AddLine(ns.DisplayName(self.entry), 1, 1, 1)
        GameTooltip:AddLine(PR:CategoryText(self.entry), 1, 1, 1, true)
        if self.entry.note ~= "" then GameTooltip:AddLine(self.entry.note, 0.8, 0.8, 0.8, true) end
        for _, line in ipairs(PR:SourceLines(self.entry)) do GameTooltip:AddLine(line, 0.6, 0.8, 1, true) end
        GameTooltip:AddLine("Click to edit", 0.5, 0.5, 0.5)
        GameTooltip:Show()
    end)
    f:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f:SetScript("OnMouseUp", function(self)
        if self.entry and ns.UI then ns.UI:OpenEditByKey(self.entry.key) end
    end)
    f:Hide()
    return f
end

function ns.UpdateTargetIndicator()
    if not ns.settings or not ns.settings.warnTarget or not unitIsPlayer("target") then
        if indicator then indicator:Hide() end
        return
    end
    local name, realm = ns.UnitNameRealm("target")
    local e = name and PR:GetPlayer(name, realm)
    if not e then
        if indicator then indicator:Hide() end
        return
    end
    indicator = indicator or createIndicator()
    indicator.entry = e
    local cats = PR:EntryCategories(e)
    for _, t in ipairs(indicator.icons) do t:Hide() end
    local x = 3
    for i, c in ipairs(cats) do
        local t = indicator.icons[i]
        if not t then
            t = indicator:CreateTexture(nil, "ARTWORK")
            t:SetSize(18, 18)
            t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            indicator.icons[i] = t
        end
        t:SetTexture(c.icon)
        t:ClearAllPoints()
        t:SetPoint("LEFT", indicator, "LEFT", x, 0)
        t:Show()
        x = x + 20
    end
    local first = cats[1]
    indicator.label:ClearAllPoints()
    indicator.label:SetPoint("LEFT", indicator, "LEFT", x + 2, 0)
    indicator.label:SetText(first and ("|c" .. ns.ColorHex(first.color) .. first.name .. (#cats > 1 and " +" .. (#cats - 1) or "") .. "|r") or "Tracked")
    indicator:SetWidth(x + indicator.label:GetStringWidth() + 8)
    if first then
        indicator:SetBackdropBorderColor(first.color[1], first.color[2], first.color[3], 1)
    else
        indicator:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
    end
    indicator:Show()

    PR:Touch(e)
    if not targetWarned[e.key] then
        targetWarned[e.key] = true
        if ns.settings.outChat then chatWarning(e, "target") end
    end
end

---------------------------------------------------------------------------
-- Tooltip line on mouseover
---------------------------------------------------------------------------
local function onTooltipUnit(tooltip)
    if not ns.settings.tooltip then return end
    if tooltip ~= GameTooltip then return end
    local _, unit = tooltip:GetUnit()
    if IsSecret(unit) or not unit or not unitIsPlayer(unit) then return end
    local name, realm = ns.UnitNameRealm(unit)
    local e = name and PR:GetPlayer(name, realm)
    if not e then return end
    local icons = ""
    for _, c in ipairs(PR:EntryCategories(e)) do icons = icons .. ns.IconString(c.icon, 12) .. " " end
    tooltip:AddLine(" ")
    tooltip:AddLine(icons .. "|cffff5555Reputation:|r " .. PR:CategoryText(e), 1, 1, 1, true)
    if e.note ~= "" then tooltip:AddLine(e.note, 0.75, 0.75, 0.75, true) end
end

local function hookTooltip()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip)
            onTooltipUnit(tooltip)
        end)
    elseif GameTooltip:HasScript("OnTooltipSetUnit") then
        GameTooltip:HookScript("OnTooltipSetUnit", onTooltipUnit)
    end
end

---------------------------------------------------------------------------
-- Right-click menus (unit frames and chat names)
---------------------------------------------------------------------------
local MENU_TAGS = {
    "MENU_UNIT_PLAYER", "MENU_UNIT_PARTY", "MENU_UNIT_RAID_PLAYER", "MENU_UNIT_RAID",
    "MENU_UNIT_FRIEND", "MENU_UNIT_ENEMY_PLAYER", "MENU_UNIT_TARGET", "MENU_UNIT_FOCUS",
    "MENU_UNIT_COMMUNITIES_GUILD_MEMBER", "MENU_UNIT_COMMUNITIES_MEMBER", "MENU_UNIT_GUILD",
}

local function menuTarget(contextData)
    if not contextData then return nil end
    local name, server, unit = contextData.name, contextData.server, contextData.unit
    if IsSecret(name) or IsSecret(server) or IsSecret(unit) then return nil end
    if unit and not name then
        name, server = ns.UnitNameRealm(unit)
    end
    if unit and not unitIsPlayer(unit) then return nil end
    if not name or name == "" then return nil end
    local n, r = ns.SplitName(name)
    if r then name, server = n, r end
    if not server or server == "" then server = ns.MyRealm() end
    if ns.MakeKey(name, server) == ns.MakeKey(UnitName("player"), ns.MyRealm()) then return nil end
    return name, server
end

local function addMenuItems(owner, rootDescription, contextData)
    if not ns.settings or not ns.settings.contextMenu then return end
    local name, realm = menuTarget(contextData)
    if not name then return end

    rootDescription:CreateDivider()
    local sub = rootDescription:CreateButton("|cffff5555Player Reputation|r")
    for _, c in ipairs(PR:GetCategories()) do
        local id = c.id
        sub:CreateCheckbox(ns.IconString(c.icon, 14) .. " |c" .. ns.ColorHex(c.color) .. c.name .. "|r",
            function()
                local e = PR:GetPlayer(name, realm)
                return e and e.cats[id] and true or false
            end,
            function()
                local e, added = PR:ToggleCategory(name, realm, id)
                ns.Print((added and "Added " or "Removed ") .. ns.DisplayName(e, true) ..
                    (added and " to " or " from ") .. c.name .. ".")
            end)
    end
    sub:CreateDivider()
    sub:CreateButton("Edit / add note...", function()
        if ns.UI then ns.UI:OpenEdit(name, realm) end
    end)
    local e = PR:GetPlayer(name, realm)
    if e then
        sub:CreateButton("|cffff6666Remove from database|r", function()
            PR:RemovePlayer(e.key)
            ns.Print("Removed " .. ns.DisplayName(e, true) .. ". Type |cffffff00/pr undo|r to restore.")
        end)
    end
end

local function hookMenus()
    if not (Menu and Menu.ModifyMenu) then return end
    for _, tag in ipairs(MENU_TAGS) do
        pcall(Menu.ModifyMenu, tag, addMenuItems)
    end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
ev:RegisterEvent("ADDON_LOADED")
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")

local function safeRegister(event)
    pcall(ev.RegisterEvent, ev, event)
end

ev:SetScript("OnEvent", function(self, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON_NAME then
            PR:InitDB()
            self:UnregisterEvent("ADDON_LOADED")
        end
    elseif event == "PLAYER_LOGIN" then
        hookTooltip()
        hookMenus()
        self:RegisterEvent("GROUP_ROSTER_UPDATE")
        self:RegisterEvent("GROUP_LEFT")
        self:RegisterEvent("CHAT_MSG_WHISPER")
        self:RegisterEvent("PLAYER_TARGET_CHANGED")
        self:RegisterEvent("PLAYER_ENTERING_WORLD")
        self:RegisterEvent("PLAYER_REGEN_ENABLED")
        safeRegister("ENCOUNTER_END")
        safeRegister("ADDON_RESTRICTION_STATE_CHANGED")
        if ns.UI then ns.UI:Init() end
        ns.Print("v" .. ns.VERSION .. " loaded - " .. PR:Count() .. " players saved. Type |cffffff00/pr|r to open, |cffffff00/pr help|r for commands.")
        if PR.migratedFrom then
            ns.Print("Database updated from version " .. PR.migratedFrom .. " to " .. ns.DB_VERSION ..
                ". All your players were kept (a copy of the old data is stored too).")
        end
        if PR.restoredFromBackup then
            ns.Print("|cffffcc00The main database was missing - your players were restored from this character's backup.|r")
        end
        if PR.newerDatabase then
            ns.Print("|cffffcc00Your saved data comes from a newer version of the addon. It was kept unchanged; please update the addon.|r")
        end
    elseif event == "PLAYER_LOGOUT" then
        PR:WriteCharBackup()
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
        queueScan(0.6)
    elseif event == "GROUP_LEFT" then
        wipe(groupWarned)
        wipe(groupKnown)
        groupScanned = false
    elseif event == "CHAT_MSG_WHISPER" then
        local _, sender = ...
        onWhisper(sender)
    elseif event == "PLAYER_TARGET_CHANGED" then
        ns.UpdateTargetIndicator()
    elseif event == "ENCOUNTER_END" or event == "ADDON_RESTRICTION_STATE_CHANGED" or event == "PLAYER_REGEN_ENABLED" then
        if pendingRescan then
            pendingRescan = false
            queueScan(1.0)
        end
    end
end)
