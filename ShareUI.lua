-- Player Reputation - sharing UI: Sharing panel, Share dialog, Review (import) dialog
local ADDON_NAME, ns = ...
local PR = ns.PR
local UI = ns.UI
local Share = ns.Share

local Button, EditBox, Check, Label = UI.Button, UI.EditBox, UI.Check, UI.Label
local flat, Section, AttachScroll, C, fmtDate = UI.flat, UI.Section, UI.AttachScroll, UI.C, UI.fmtDate
local setTooltip = UI.SetTooltip

local CHECK_OFF = "Interface\\Buttons\\UI-CheckBox-Up"
local CHECK_ON = "Interface\\Buttons\\UI-CheckBox-Check"

local function sortedKeys(set)
    local list = {}
    for key in pairs(set) do
        local e = ns.db.players[key]
        if e then table.insert(list, e) end
    end
    table.sort(list, function(a, b) return ns.ulower(a.name) < ns.ulower(b.name) end)
    local keys = {}
    for i, e in ipairs(list) do keys[i] = e.key end
    return keys
end

local function dialogFrame(name, w, h, title)
    local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
    f:SetSize(w, h)
    f:SetPoint("CENTER")
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:EnableMouse(true)
    f:SetMovable(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    flat(f, C.bg, C.border)
    tinsert(UISpecialFrames, name)
    f.title = Label(f, title, "GameFontNormalLarge")
    f.title:SetPoint("TOPLEFT", 14, -12)
    local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -3, -3)
    close:SetScript("OnClick", function() f:Hide() end)
    return f
end

-- list of online friends + group members for the recipient menu
local function recipientCandidates()
    local list, seen = {}, {}
    local function add(full, label)
        if not full or full == "" then return end
        local k = ns.ulower(full)
        if seen[k] then return end
        seen[k] = true
        table.insert(list, { name = full, label = label })
    end
    if C_FriendList and C_FriendList.GetNumFriends then
        for i = 1, C_FriendList.GetNumFriends() or 0 do
            local info = C_FriendList.GetFriendInfoByIndex(i)
            if info and info.connected and info.name then add(info.name, info.name .. " |cff888888(friend)|r") end
        end
    end
    if IsInGroup() then
        local raid = IsInRaid()
        for i = 1, GetNumGroupMembers() do
            local unit = (raid and "raid" or "party") .. i
            local n, r = ns.UnitNameRealm(unit)
            if n and not ns.UnitIsUnitSafe(unit, "player") then
                local raw = (r ~= "") and (n .. "-" .. r) or n
                add(raw, Share.Short(raw) .. " |cff888888(group)|r")
            end
        end
    end
    return list
end

---------------------------------------------------------------------------
-- Sharing panel (main window)
---------------------------------------------------------------------------
function UI:BuildSharing(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()

    local head = Label(p, "Sharing", "GameFontNormalLarge")
    head:SetPoint("TOPLEFT", 0, 0)

    p.shareBtn = Button(p, "Share players...", 130, 26, function() UI:OpenShareDialog({}) end, true)
    p.shareBtn:SetPoint("TOPRIGHT", 0, 0)
    setTooltip(p.shareBtn, "Share players", "Pick players and send them to a friend who also uses Player Reputation.")

    p.enable = Check(p, "Enable sharing", "Allow friends to offer you players. Nothing is ever imported without your approval.")
    p.enable:SetPoint("TOPLEFT", head, "BOTTOMLEFT", -4, -8)
    p.enable:SetScript("OnClick", function(self) ns.settings.shareEnabled = self:GetChecked() and true or false end)
    p.friends = Check(p, "Only from friends & guild", "Automatically refuse offers from players who are not on your friends list or in your guild.")
    p.friends:SetPoint("LEFT", p.enable, "LEFT", 200, 0)
    p.friends:SetScript("OnClick", function(self) ns.settings.shareFriendsOnly = self:GetChecked() and true or false end)

    local function makeRow()
        local r = CreateFrame("Button", nil, p)
        r:SetHeight(24)
        r.hl = r:CreateTexture(nil, "HIGHLIGHT")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(1, 1, 1, 0.05)
        r.text = Label(r, "", "GameFontHighlightSmall")
        r.text:SetPoint("LEFT", 4, 0)
        r.text:SetWordWrap(false)
        r.status = Label(r, "", "GameFontHighlightSmall")
        r.status:SetWordWrap(false)
        r.b2 = Button(r, "", 62, 20)
        r.b2:SetPoint("RIGHT", 0, 0)
        r.b1 = Button(r, "", 62, 20, nil, true)
        r.b1:SetPoint("RIGHT", r.b2, "LEFT", -4, 0)
        return r
    end

    local function makeList(anchor, count, rowH)
        local rows = {}
        for i = 1, count do
            local r = makeRow()
            r:SetHeight(rowH or 24)
            r:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -6 - (i - 1) * ((rowH or 24) + 2))
            r:SetPoint("RIGHT", p, "RIGHT", 0, 0)
            rows[i] = r
        end
        return rows
    end

    p.inHead = Section(p, "Incoming")
    p.inHead:SetPoint("TOPLEFT", p.enable, "BOTTOMLEFT", 4, -14)
    p.inRows = makeList(p.inHead, 3)
    p.inEmpty = Label(p, "No incoming requests.", "GameFontDisableSmall")
    p.inEmpty:SetPoint("TOPLEFT", p.inHead, "BOTTOMLEFT", 4, -12)

    p.outHead = Section(p, "Outgoing")
    p.outHead:SetPoint("TOPLEFT", p.inHead, "BOTTOMLEFT", 0, -92)
    p.outRows = makeList(p.outHead, 2)
    p.outEmpty = Label(p, "Nothing sent yet.", "GameFontDisableSmall")
    p.outEmpty:SetPoint("TOPLEFT", p.outHead, "BOTTOMLEFT", 4, -12)
    p.clearOut = Button(p, "Clear finished", 96, 18, function() Share.ClearFinished() end)
    p.outHead.line:ClearAllPoints()
    p.outHead.line:SetPoint("LEFT", p.outHead, "RIGHT", 8, 0)
    p.outHead.line:SetPoint("RIGHT", p, "RIGHT", -104, 0)
    p.clearOut:ClearAllPoints()
    p.clearOut:SetPoint("LEFT", p.outHead.line, "RIGHT", 8, 0)

    p.recHead = Section(p, "Recently received players")
    p.recHead:SetPoint("TOPLEFT", p.outHead, "BOTTOMLEFT", 0, -66)
    p.recRows = {}
    for i = 1, 4 do
        local r = CreateFrame("Button", nil, p)
        r:SetHeight(20)
        r:SetPoint("TOPLEFT", p.recHead, "BOTTOMLEFT", 0, -6 - (i - 1) * 20)
        r:SetPoint("RIGHT", p, "RIGHT", 0, 0)
        r.hl = r:CreateTexture(nil, "HIGHLIGHT")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(1, 1, 1, 0.05)
        r.text = Label(r, "", "GameFontHighlightSmall")
        r.text:SetPoint("LEFT", 4, 0)
        r.text:SetPoint("RIGHT", -4, 0)
        r.text:SetWordWrap(false)
        r:SetScript("OnClick", function(self) if self.key then UI:OpenEditByKey(self.key) end end)
        p.recRows[i] = r
    end
    p.recEmpty = Label(p, "Players you import from friends show up here.", "GameFontDisableSmall")
    p.recEmpty:SetPoint("TOPLEFT", p.recHead, "BOTTOMLEFT", 4, -12)

    local function setRow(r, text, status, b1, f1, b2, f2)
        r.text:SetText(text)
        r.status:ClearAllPoints()
        r.status:SetPoint("LEFT", r, "LEFT", 220, 0)
        r.status:SetPoint("RIGHT", (b1 and r.b1) or (b2 and r.b2) or r, b1 and "LEFT" or (b2 and "LEFT" or "RIGHT"), -6, 0)
        r.text:SetWidth(210)
        r.status:SetText(status or "")
        r.b1:SetShown(b1 ~= nil)
        r.b2:SetShown(b2 ~= nil)
        if b1 then r.b1:SetLabel(b1); r.b1:SetScript("OnClick", f1) end
        if b2 then r.b2:SetLabel(b2); r.b2:SetScript("OnClick", f2) end
        r:Show()
    end

    function p:Refresh()
        self.enable:SetChecked(ns.settings.shareEnabled and true or false)
        self.friends:SetChecked(ns.settings.shareFriendsOnly and true or false)

        -- incoming: items ready for review first, then live transfers
        local items = {}
        for _, it in ipairs(Share.InboxList()) do table.insert(items, { inbox = it }) end
        for _, t in ipairs(Share.List(Share.incoming)) do table.insert(items, { live = t }) end
        self.inHead:SetText("Incoming" .. (#items > 0 and (" (" .. #items .. ")") or ""))
        for i, r in ipairs(self.inRows) do
            local it = items[i]
            if not it then
                r:Hide()
            elseif it.inbox then
                local x = it.inbox
                setRow(r, string.format("|cffffffff%s|r - %d player(s), %s", x.fromShort or "?", #x.records, fmtDate(x.date)),
                    "|cff55ff55Ready to review|r",
                    "Review", function() UI:OpenReview(x.key) end,
                    "Discard", function() Share.Discard(x.key) end)
            else
                local t = it.live
                local text = string.format("|cffffffff%s|r - %d player(s)", t.fromShort, t.count)
                if t.status == "asking" then
                    setRow(r, text, Share.IncomingStatus(t), "Accept", function() Share.AcceptOffer(t.key) end,
                        "Decline", function()
                            StaticPopup_Hide("PLAYERREP_SHARE_OFFER", t.key)
                            Share.RejectOffer(t.key)
                        end)
                elseif t.status == "receiving" then
                    setRow(r, text, Share.IncomingStatus(t))
                else
                    setRow(r, text, Share.IncomingStatus(t), nil, nil, "Clear", function()
                        Share.incoming[t.key] = nil
                        ns.Fire("SHARE_CHANGED")
                    end)
                end
            end
        end
        self.inEmpty:SetShown(#items == 0)

        local outs = Share.List(Share.outgoing)
        for i, r in ipairs(self.outRows) do
            local t = outs[i]
            if not t then
                r:Hide()
            else
                local active = t.status == "ping" or t.status == "offer" or t.status == "sending"
                setRow(r, string.format("To |cffffffff%s|r - %d player(s)", Share.Short(t.to), t.count),
                    Share.OutgoingStatus(t), nil, nil,
                    active and "Cancel" or nil, active and function() Share.Cancel(t.id) end or nil)
            end
        end
        self.outEmpty:SetShown(#outs == 0)
        self.clearOut:SetShown(#outs > 0)

        local rec = ns.db.received
        for i, r in ipairs(self.recRows) do
            local x = rec[i]
            local e = x and ns.db.players[x.key]
            if e then
                local icons = ""
                for _, c in ipairs(PR:EntryCategories(e)) do icons = icons .. ns.IconString(c.icon, 12) .. " " end
                r.key = x.key
                r.text:SetText(string.format("%s%s |cff888888from %s, %s%s|r", icons, ns.DisplayName(e, true), x.from or "?",
                    fmtDate(x.date), x.new and "" or " (merged)"))
                r:Show()
            else
                r:Hide()
            end
        end
        self.recEmpty:SetShown(#rec == 0)
    end

    ns.On("SHARE_CHANGED", function()
        if p:IsVisible() then p:Refresh() end
    end)
    return p
end

---------------------------------------------------------------------------
-- Share dialog
---------------------------------------------------------------------------
local ROW = 22

local function buildShareDialog()
    local d = dialogFrame("PlayerReputationShare", 660, 470, "Share players")
    d.sel, d.catSel, d.data = {}, {}, {}
    d.offset = 0

    local sub = Label(d, "Only the categories and notes you choose are sent. Your friend reviews them before importing.", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", d.title, "BOTTOMLEFT", 0, -4)

    -- left: player selection
    d.search = EditBox(d, 300, 24, "Filter players...")
    d.search:SetPoint("TOPLEFT", 14, -58)
    d.search:HookScript("OnTextChanged", function()
        d.offset = 0
        d.scroll:SetValue(0)
        d:Refresh()
    end)

    d.all = Button(d, "All", 52, 22, function()
        for _, e in ipairs(d.data) do d.sel[e.key] = true end
        d:Refresh()
    end)
    d.all:SetPoint("TOPLEFT", d.search, "BOTTOMLEFT", 0, -6)
    setTooltip(d.all, "Select all", "Select every player shown in the list.")
    d.none = Button(d, "None", 52, 22, function()
        wipe(d.sel)
        d:Refresh()
    end)
    d.none:SetPoint("LEFT", d.all, "RIGHT", 4, 0)
    d.byCat = Button(d, "Add a category...", 120, 22, function(btn)
        if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
        MenuUtil.CreateContextMenu(btn, function(owner, root)
            root:CreateTitle("Select all players in")
            for _, c in ipairs(PR:GetCategories()) do
                local id = c.id
                root:CreateButton("|c" .. ns.ColorHex(c.color) .. c.name .. "|r (" .. PR:CategoryCount(id) .. ")", function()
                    for _, e in ipairs(PR:Search("", id)) do d.sel[e.key] = true end
                    d:Refresh()
                end)
            end
        end)
    end)
    d.byCat:SetPoint("LEFT", d.none, "RIGHT", 4, 0)
    d.selCount = Label(d, "", "GameFontDisableSmall")
    d.selCount:SetPoint("LEFT", d.byCat, "RIGHT", 8, 0)

    d.list = CreateFrame("Frame", nil, d, "BackdropTemplate")
    d.list:SetPoint("TOPLEFT", d.all, "BOTTOMLEFT", 0, -6)
    d.list:SetSize(300, 300)
    flat(d.list, C.panel, C.border)
    d.scroll = AttachScroll(d.list, function(v) d.offset = v; d:UpdateRows() end)
    d.visible = math.floor((300 - 4) / ROW)
    d.rows = {}
    for i = 1, d.visible do
        local r = CreateFrame("Button", nil, d.list)
        r:SetHeight(ROW)
        r:SetPoint("TOPLEFT", 2, -2 - (i - 1) * ROW)
        r:SetPoint("RIGHT", d.list, "RIGHT", -14, 0)
        r.hl = r:CreateTexture(nil, "HIGHLIGHT")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(1, 1, 1, 0.06)
        r.box = r:CreateTexture(nil, "ARTWORK")
        r.box:SetSize(20, 20)
        r.box:SetPoint("LEFT", 2, 0)
        r.box:SetTexture(CHECK_OFF)
        r.mark = r:CreateTexture(nil, "OVERLAY")
        r.mark:SetAllPoints(r.box)
        r.mark:SetTexture(CHECK_ON)
        r.text = Label(r, "", "GameFontHighlightSmall")
        r.text:SetPoint("LEFT", r.box, "RIGHT", 4, 0)
        r.text:SetPoint("RIGHT", -4, 0)
        r.text:SetWordWrap(false)
        r:SetScript("OnClick", function(self)
            if not self.key then return end
            d.sel[self.key] = not d.sel[self.key] or nil
            d:Refresh()
        end)
        d.rows[i] = r
    end

    -- right: options
    local x = 330
    local lTo = Label(d, "Send to", "GameFontNormalSmall")
    lTo:SetPoint("TOPLEFT", x, -58)
    d.to = EditBox(d, 180, 24, "Friend's full name")
    d.to:SetPoint("TOPLEFT", lTo, "BOTTOMLEFT", 0, -4)
    d.to:SetMaxLetters(60)
    d.pick = Button(d, "Pick...", 60, 24, function(btn)
        local list = recipientCandidates()
        if not (MenuUtil and MenuUtil.CreateContextMenu) then return end
        MenuUtil.CreateContextMenu(btn, function(owner, root)
            if ns.UnitIsPlayerSafe("target") and not ns.UnitIsUnitSafe("target", "player") then
                local n, r = ns.UnitNameRealm("target")
                if n then
                    local raw = (r ~= "") and (n .. "-" .. r) or n
                    root:CreateButton("Target: " .. Share.Short(raw), function() d.to:SetText(raw) end)
                end
            end
            if #list == 0 then
                root:CreateTitle("No online friends or group members")
            end
            for _, c in ipairs(list) do
                root:CreateButton(c.label, function() d.to:SetText(c.name) end)
            end
        end)
    end)
    d.pick:SetPoint("LEFT", d.to, "RIGHT", 6, 0)
    setTooltip(d.pick, "Pick a recipient", "Your target, online friends and group members.")

    d.notes = Check(d, "Include my personal notes", "Unchecked: only the categories are sent.")
    d.notes:SetPoint("TOPLEFT", d.to, "BOTTOMLEFT", -4, -10)

    local lc = Label(d, "Categories to include", "GameFontNormalSmall")
    lc:SetPoint("TOPLEFT", d.notes, "BOTTOMLEFT", 4, -10)
    d.catBox = CreateFrame("Frame", nil, d)
    d.catBox:SetPoint("TOPLEFT", lc, "BOTTOMLEFT", -4, -2)
    d.catBox:SetSize(300, 160)
    d.catChecks = {}

    d.status = Label(d, "", "GameFontHighlightSmall")
    d.status:SetPoint("BOTTOMLEFT", x, 52)
    d.status:SetWidth(310)
    d.status:SetWordWrap(true)

    d.send = Button(d, "Send", 110, 28, function() d:Send() end, true)
    d.send:SetPoint("BOTTOMLEFT", x, 14)
    d.cancel = Button(d, "Close", 90, 28, function() d:Hide() end)
    d.cancel:SetPoint("LEFT", d.send, "RIGHT", 8, 0)
    d.to:SetScript("OnEnterPressed", function() d:Send() end)

    function d:BuildCatChecks()
        for _, c in ipairs(self.catChecks) do c:Hide() end
        for i, cat in ipairs(PR:GetCategories()) do
            local c = self.catChecks[i]
            if not c then
                c = Check(self.catBox, "")
                c:SetScript("OnClick", function(btn)
                    d.catSel[btn.catId] = btn:GetChecked() and true or nil
                    d:Refresh()
                end)
                self.catChecks[i] = c
            end
            c.catId = cat.id
            c.label:SetText(ns.IconString(cat.icon, 14) .. " |c" .. ns.ColorHex(cat.color) .. cat.name .. "|r")
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", ((i - 1) % 2) * 150, -math.floor((i - 1) / 2) * 24)
            c:SetChecked(self.catSel[cat.id] and true or false)
            c:Show()
        end
    end

    function d:Refresh()
        self.data = PR:Search(self.search:GetText())
        self.scroll:SetRange(#self.data - self.visible)
        local n = 0
        for key in pairs(self.sel) do
            if ns.db.players[key] then n = n + 1 else self.sel[key] = nil end
        end
        self.selCount:SetText(n .. " selected")
        for _, c in ipairs(self.catChecks) do
            if c:IsShown() then c:SetChecked(self.catSel[c.catId] and true or false) end
        end
        self:UpdateRows()
    end

    function d:UpdateRows()
        for i, r in ipairs(self.rows) do
            local e = self.data[i + self.offset]
            if e then
                r.key = e.key
                r.mark:SetShown(self.sel[e.key] == true)
                local icons = ""
                for _, c in ipairs(PR:EntryCategories(e)) do
                    if self.catSel[c.id] then icons = icons .. ns.IconString(c.icon, 13) .. " " end
                end
                r.text:SetText(icons .. ns.DisplayName(e, true))
                r:Show()
            else
                r.key = nil
                r:Hide()
            end
        end
    end

    function d:Send()
        local keys = sortedKeys(self.sel)
        if #keys == 0 then
            self.status:SetText("|cffff6666Select at least one player.|r")
            return
        end
        local all = true
        for _, c in ipairs(PR:GetCategories()) do
            if not self.catSel[c.id] then all = false end
        end
        if not next(self.catSel) and not self.notes:GetChecked() then
            self.status:SetText("|cffff6666Choose at least one category or include notes.|r")
            return
        end
        local t, err = Share.Send(keys, (not all) and self.catSel or nil, self.notes:GetChecked(), self.to:GetText())
        if not t then
            self.status:SetText("|cffff6666" .. err .. "|r")
            return
        end
        self.lastRecipient = self.to:GetText()
        self.status:SetText("|cff55ff55Request sent to " .. Share.Short(t.to) .. ".|r Progress is shown under Sharing.")
        ns.Print(string.format("Offering %d player(s) to %s...", t.count, Share.Short(t.to)))
        C_Timer.After(1.2, function()
            d:Hide()
            UI:ShowPanel("sharing")
        end)
    end

    return d
end

-- keys: list of player keys to preselect; catSet: categories to preselect (nil = all)
function UI:OpenShareDialog(keys, catSet)
    self.shareDialog = self.shareDialog or buildShareDialog()
    local d = self.shareDialog
    wipe(d.sel)
    for _, k in ipairs(keys or {}) do d.sel[k] = true end
    wipe(d.catSel)
    for _, c in ipairs(PR:GetCategories()) do
        if not catSet or catSet[c.id] then d.catSel[c.id] = true end
    end
    d.notes:SetChecked(true)
    d.search:SetText("")
    d.to:SetText(d.lastRecipient or "")
    d.status:SetText("")
    d.offset = 0
    d.scroll:SetValue(0)
    d:BuildCatChecks()
    d:Refresh()
    d:Show()
    if d.to:GetText() == "" then d.to:SetFocus() end
end

---------------------------------------------------------------------------
-- Review dialog: decide what to import from a friend's list
---------------------------------------------------------------------------
local RROW = 30

local function buildReview()
    local d = dialogFrame("PlayerReputationReview", 700, 480, "Review shared players")
    d.offset = 0
    d.choices = {}

    d.sub = Label(d, "", "GameFontDisableSmall")
    d.sub:SetPoint("TOPLEFT", d.title, "BOTTOMLEFT", 0, -4)
    d.sub:SetWidth(660)

    d.list = CreateFrame("Frame", nil, d, "BackdropTemplate")
    d.list:SetPoint("TOPLEFT", 14, -62)
    d.list:SetPoint("BOTTOMRIGHT", -14, 86)
    flat(d.list, C.panel, C.border)
    d.scroll = AttachScroll(d.list, function(v) d.offset = v; d:UpdateRows() end)
    d.rows = {}

    local function modeButton(r, mode, label, tip)
        local b = Button(r, label, 50, 20, function(self)
            local idx = self:GetParent().index
            d.choices[idx].note = mode
            d:UpdateRows()
        end)
        b.mode = mode
        setTooltip(b, label, tip)
        return b
    end

    local function createRow(i)
        local r = CreateFrame("Button", nil, d.list)
        r:SetHeight(RROW)
        r.zebra = r:CreateTexture(nil, "BACKGROUND")
        r.zebra:SetAllPoints()
        r.zebra:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.025 or 0)
        r.box = r:CreateTexture(nil, "ARTWORK")
        r.box:SetSize(20, 20)
        r.box:SetPoint("LEFT", 4, 0)
        r.box:SetTexture(CHECK_OFF)
        r.mark = r:CreateTexture(nil, "OVERLAY")
        r.mark:SetAllPoints(r.box)
        r.mark:SetTexture(CHECK_ON)
        r.name = Label(r, "", "GameFontHighlight")
        r.name:SetPoint("LEFT", r.box, "RIGHT", 4, 0)
        r.name:SetWidth(150)
        r.name:SetWordWrap(false)
        r.cats = Label(r, "", "GameFontHighlightSmall")
        r.cats:SetPoint("LEFT", r.name, "RIGHT", 6, 0)
        r.cats:SetWidth(200)
        r.cats:SetWordWrap(false)
        r.state = Label(r, "", "GameFontHighlightSmall")
        r.state:SetPoint("LEFT", r.cats, "RIGHT", 6, 0)
        r.state:SetWidth(100)
        r.both = modeButton(r, "both", "Both", "Keep your note and add theirs after it.")
        r.both:SetPoint("RIGHT", -16, 0)
        r.theirs = modeButton(r, "theirs", "Theirs", "Replace your note with your friend's note.")
        r.theirs:SetPoint("RIGHT", r.both, "LEFT", -3, 0)
        r.mine = modeButton(r, "mine", "Mine", "Keep only your note.")
        r.mine:SetPoint("RIGHT", r.theirs, "LEFT", -3, 0)
        r:SetScript("OnClick", function(self)
            local ch = d.choices[self.index]
            ch.include = not ch.include
            d:UpdateRows()
        end)
        r:SetScript("OnEnter", function(self)
            local rec = d.item.records[self.index]
            local info = d.infos[self.index]
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:AddLine(ns.JoinName(rec.name, rec.realm), 1, 1, 1)
            local labels = {}
            for _, id in ipairs(rec.cats) do table.insert(labels, Share.CategoryLabel(d.item, id)) end
            GameTooltip:AddLine("Their categories: " .. (#labels > 0 and table.concat(labels, ", ") or "-"), 1, 1, 1, true)
            if rec.note ~= "" then GameTooltip:AddLine("Their note: " .. rec.note, 0.6, 0.8, 1, true) end
            if info.existing then
                GameTooltip:AddLine(" ")
                GameTooltip:AddLine("Already in your list: " .. PR:CategoryText(info.existing), 1, 1, 1, true)
                if info.existing.note ~= "" then GameTooltip:AddLine("Your note: " .. info.existing.note, 0.9, 0.9, 0.6, true) end
            end
            GameTooltip:AddLine("Click to include / skip", 0.5, 0.5, 0.5)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return r
    end

    local allLabel = Label(d, "All note conflicts:", "GameFontNormalSmall")
    allLabel:SetPoint("BOTTOMLEFT", 14, 58)
    local function setAll(mode)
        for i, info in ipairs(d.infos) do
            if info.conflict then d.choices[i].note = mode end
        end
        d:UpdateRows()
    end
    d.allMine = Button(d, "Keep mine", 84, 22, function() setAll("mine") end)
    d.allMine:SetPoint("LEFT", allLabel, "RIGHT", 8, 0)
    d.allTheirs = Button(d, "Keep theirs", 84, 22, function() setAll("theirs") end)
    d.allTheirs:SetPoint("LEFT", d.allMine, "RIGHT", 4, 0)
    d.allBoth = Button(d, "Merge both", 84, 22, function() setAll("both") end)
    d.allBoth:SetPoint("LEFT", d.allTheirs, "RIGHT", 4, 0)

    d.summary = Label(d, "", "GameFontHighlightSmall")
    d.summary:SetPoint("BOTTOMRIGHT", -14, 62)
    d.summary:SetJustifyH("RIGHT")

    d.import = Button(d, "Import selected", 130, 28, function()
        local a, m, s = Share.Import(d.key, d.choices)
        ns.Print(string.format("Imported from %s: %d new, %d merged, %d skipped. Nothing was deleted.", d.item.fromShort, a, m, s))
        d:Hide()
        UI:ShowPanel("sharing")
    end, true)
    d.import:SetPoint("BOTTOMLEFT", 14, 14)
    d.reject = Button(d, "Discard list", 100, 28, function()
        Share.Discard(d.key)
        ns.Print("Discarded the list from " .. d.item.fromShort .. ".")
        d:Hide()
    end)
    d.reject:SetPoint("LEFT", d.import, "RIGHT", 8, 0)
    setTooltip(d.reject, "Discard", "Throw away this shared list. Your own database is not touched.")
    d.later = Button(d, "Decide later", 100, 28, function() d:Hide() end)
    d.later:SetPoint("LEFT", d.reject, "RIGHT", 8, 0)

    function d:Layout()
        self.visible = math.max(1, math.floor((self.list:GetHeight() - 4) / RROW))
        for i = 1, self.visible do
            local r = self.rows[i] or createRow(i)
            self.rows[i] = r
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", self.list, "TOPLEFT", 2, -2 - (i - 1) * RROW)
            r:SetPoint("RIGHT", self.list, "RIGHT", -2, 0)
        end
    end

    local STATE = {
        new = "|cff55ff55NEW|r",
        merge = "|cff66ccffADDS INFO|r",
        same = "|cff888888NO CHANGE|r",
        conflict = "|cffffd100NOTE DIFFERS|r",
    }

    function d:UpdateRows()
        local inc, conflicts = 0, 0
        for i, ch in ipairs(self.choices) do
            if ch.include then inc = inc + 1 end
            if self.infos[i].conflict then conflicts = conflicts + 1 end
        end
        self.summary:SetText(string.format("%d of %d selected%s", inc, #self.choices,
            conflicts > 0 and (" - " .. conflicts .. " note conflict(s)") or ""))
        self.import:SetEnabled(inc > 0)
        for i = 1, self.visible do
            local r = self.rows[i]
            local idx = i + self.offset
            local rec = self.item.records[idx]
            if rec then
                local info, ch = self.infos[idx], self.choices[idx]
                r.index = idx
                r.mark:SetShown(ch.include)
                r.name:SetText(ns.JoinName(rec.name, rec.realm))
                local labels = {}
                for _, id in ipairs(rec.cats) do table.insert(labels, Share.CategoryLabel(self.item, id)) end
                r.cats:SetText(#labels > 0 and table.concat(labels, ", ") or "|cff888888note only|r")
                r.state:SetText(STATE[info.status] or "")
                local showModes = info.conflict and ch.include
                for _, b in ipairs({ r.mine, r.theirs, r.both }) do
                    b:SetShown(showModes)
                    if showModes then
                        local on = (ch.note == b.mode)
                        b.base = on and C.accent or C.btn
                        b:SetBackdropColor(b.base[1], b.base[2], b.base[3], 1)
                    end
                end
                local alpha = ch.include and 1 or 0.4
                r.name:SetAlpha(alpha)
                r.cats:SetAlpha(alpha)
                r.state:SetAlpha(alpha)
                r:Show()
            else
                r:Hide()
            end
        end
    end
    return d
end

function UI:OpenReview(key)
    local item = key and ns.db.inbox[key]
    if not item then
        ns.Print("That shared list is no longer available.")
        return
    end
    self.review = self.review or buildReview()
    local d = self.review
    d.key, d.item = key, item
    d.infos, d.choices = {}, {}
    for i, rec in ipairs(item.records) do
        d.infos[i] = Share.Preview(item, rec)
        d.choices[i] = { include = true, note = "mine" }
    end
    d.title:SetText(string.format("Players shared by %s", item.fromShort or "?"))
    d.sub:SetText(string.format("%d player(s), received %s. Nothing changes until you click Import. Existing categories and notes are never deleted; for different notes choose Mine / Theirs / Both.",
        #item.records, fmtDate(item.date)))
    d.offset = 0
    d:Show()
    d:Layout()
    d.scroll:SetRange(#item.records - d.visible)
    d.scroll:SetValue(0)
    d:UpdateRows()
end
