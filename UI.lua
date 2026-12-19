-- Player Reputation - main window (Dashboard, Players, Categories, Add/Edit, Settings) and Import/Export
local ADDON_NAME, ns = ...
local PR = ns.PR

local UI = {}
ns.UI = UI

local WHITE = "Interface\\Buttons\\WHITE8x8"
local ROW_H = 26
local C = {
    bg      = { 0.055, 0.060, 0.075, 0.97 },
    side    = { 0.080, 0.085, 0.105, 1 },
    panel   = { 0.090, 0.095, 0.115, 1 },
    input   = { 0.030, 0.032, 0.040, 1 },
    btn     = { 0.160, 0.170, 0.200, 1 },
    btnHot  = { 0.240, 0.250, 0.300, 1 },
    accent  = { 0.780, 0.200, 0.200, 1 },
    accentH = { 0.900, 0.280, 0.280, 1 },
    border  = { 0.220, 0.230, 0.270, 1 },
    focus   = { 0.900, 0.350, 0.350, 1 },
    dim     = { 0.550, 0.560, 0.600 },
}

---------------------------------------------------------------------------
-- Widget factory
---------------------------------------------------------------------------
local function flat(f, bg, border)
    f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
    f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4] or 1)
    if border then
        f:SetBackdropBorderColor(border[1], border[2], border[3], border[4] or 1)
    else
        f:SetBackdropBorderColor(0, 0, 0, 0)
    end
end

local function setTooltip(frame, title, text)
    frame:HookScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(title, 1, 1, 1)
        if text then GameTooltip:AddLine(text, 0.8, 0.8, 0.8, true) end
        GameTooltip:Show()
    end)
    frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end
UI.SetTooltip = setTooltip

local function Label(parent, text, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlight")
    fs:SetText(text or "")
    fs:SetJustifyH("LEFT")
    return fs
end

local function Button(parent, text, w, h, onClick, accent)
    local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
    b:SetSize(w or 90, h or 22)
    b.base = accent and C.accent or C.btn
    b.hot = accent and C.accentH or C.btnHot
    flat(b, b.base, C.border)
    b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.text:SetPoint("CENTER")
    b.text:SetText(text)
    b:SetScript("OnEnter", function(self)
        if self:IsEnabled() then self:SetBackdropColor(self.hot[1], self.hot[2], self.hot[3], 1) end
    end)
    b:SetScript("OnLeave", function(self)
        self:SetBackdropColor(self.base[1], self.base[2], self.base[3], 1)
    end)
    b:SetScript("OnClick", onClick)
    b:SetScript("OnDisable", function(self) self.text:SetTextColor(0.45, 0.45, 0.45) end)
    b:SetScript("OnEnable", function(self) self.text:SetTextColor(1, 1, 1) end)
    function b:SetLabel(t) self.text:SetText(t) end
    return b
end

local function EditBox(parent, w, h, placeholder)
    local e = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
    e:SetSize(w or 160, h or 24)
    flat(e, C.input, C.border)
    e:SetFontObject(ChatFontNormal)
    e:SetTextInsets(7, 7, 0, 0)
    e:SetAutoFocus(false)
    e:SetMaxLetters(250)
    e.ph = e:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    e.ph:SetPoint("LEFT", 8, 0)
    e.ph:SetPoint("RIGHT", -8, 0)
    e.ph:SetJustifyH("LEFT")
    e.ph:SetText(placeholder or "")
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(C.focus[1], C.focus[2], C.focus[3], 1) end)
    e:SetScript("OnEditFocusLost", function(self)
        self:SetBackdropBorderColor(C.border[1], C.border[2], C.border[3], 1)
        self:HighlightText(0, 0)
    end)
    e:SetScript("OnTextChanged", function(self)
        self.ph:SetShown(self:GetText() == "")
    end)
    return e
end

local function Check(parent, label, tip)
    local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    if type(c.Text) == "table" and c.Text.SetText then c.Text:SetText("") end
    if type(c.text) == "table" and c.text.SetText then c.text:SetText("") end
    c.label = c:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    c.label:SetPoint("LEFT", c, "RIGHT", 3, 0)
    c.label:SetText(label)
    if tip then setTooltip(c, label, tip) end
    return c
end

local function Section(parent, text)
    local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    fs:SetText(text)
    fs:SetJustifyH("LEFT")
    local line = parent:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(C.border[1], C.border[2], C.border[3], 1)
    line:SetHeight(1)
    line:SetPoint("LEFT", fs, "RIGHT", 8, 0)
    line:SetPoint("RIGHT", parent, "RIGHT", 0, 0)
    fs.line = line
    return fs
end

local function Swatch(parent, size)
    local s = CreateFrame("Button", nil, parent, "BackdropTemplate")
    s:SetSize(size or 16, size or 16)
    flat(s, { 1, 1, 1, 1 }, { 0, 0, 0, 1 })
    function s:SetColor(c) self:SetBackdropColor(c[1], c[2], c[3], 1) end
    return s
end

-- Vertical scroll bar + mouse wheel for virtual lists
local function AttachScroll(list, onScroll)
    local s = CreateFrame("Slider", nil, list)
    s:SetOrientation("VERTICAL")
    s:SetWidth(8)
    s:SetPoint("TOPRIGHT", -3, -3)
    s:SetPoint("BOTTOMRIGHT", -3, 3)
    s:SetThumbTexture(WHITE)
    local thumb = s:GetThumbTexture()
    thumb:SetSize(8, 40)
    thumb:SetVertexColor(0.4, 0.42, 0.48, 1)
    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(0, 0, 0, 0.35)
    s:SetMinMaxValues(0, 0)
    s:SetValueStep(1)
    s:SetObeyStepOnDrag(true)
    s:SetValue(0)
    s:SetScript("OnValueChanged", function(self, v) onScroll(math.floor(v + 0.5)) end)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, delta)
        s:SetValue(s:GetValue() - delta * 3)
    end)
    function s:SetRange(maxOffset)
        maxOffset = math.max(0, maxOffset)
        self:SetMinMaxValues(0, maxOffset)
        self:SetShown(maxOffset > 0)
        if self:GetValue() > maxOffset then self:SetValue(maxOffset) end
    end
    return s
end

UI.Button, UI.EditBox, UI.Check, UI.Label = Button, EditBox, Check, Label

local function pickColor(color, onChange)
    local r, g, b = color[1], color[2], color[3]
    if ColorPickerFrame.SetupColorPickerAndShow then
        ColorPickerFrame:SetupColorPickerAndShow({
            r = r, g = g, b = b, hasOpacity = false,
            swatchFunc = function()
                local nr, ng, nb = ColorPickerFrame:GetColorRGB()
                onChange(nr, ng, nb)
            end,
            cancelFunc = function() onChange(r, g, b) end,
        })
    else
        ColorPickerFrame.hasOpacity = false
        ColorPickerFrame.func = function()
            local nr, ng, nb = ColorPickerFrame:GetColorRGB()
            onChange(nr, ng, nb)
        end
        ColorPickerFrame.cancelFunc = function() onChange(r, g, b) end
        ColorPickerFrame:SetColorRGB(r, g, b)
        ColorPickerFrame:Hide()
        ColorPickerFrame:Show()
    end
end

local function fmtDate(t)
    if not t or t == 0 then return "-" end
    return date("%Y-%m-%d", t)
end

UI.flat, UI.Section, UI.AttachScroll, UI.Swatch, UI.C, UI.fmtDate = flat, Section, AttachScroll, Swatch, C, fmtDate
UI.ROW_H = ROW_H

-- Small icon button used inside list rows
local function IconButton(parent, texture, tipTitle, tipText, onClick)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(18, 18)
    b.tex = b:CreateTexture(nil, "ARTWORK")
    b.tex:SetAllPoints()
    b.tex:SetTexture(texture)
    b.tex:SetVertexColor(0.75, 0.75, 0.75)
    b:SetScript("OnEnter", function(self)
        self.tex:SetVertexColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(tipTitle)
        if tipText then GameTooltip:AddLine(tipText, 0.8, 0.8, 0.8, true) end
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function(self)
        self.tex:SetVertexColor(0.75, 0.75, 0.75)
        GameTooltip:Hide()
    end)
    b:SetScript("OnClick", onClick)
    return b
end
UI.IconButton = IconButton
ns.SHARE_ICON = "Interface\\Icons\\INV_Letter_15"

---------------------------------------------------------------------------
-- Main frame
---------------------------------------------------------------------------
local NAV = {
    { id = "dashboard", label = "Dashboard",   tip = "Overview of tracked players and category statistics." },
    { id = "players",   label = "Players",     tip = "The full database. Search, filter, edit or remove." },
    { id = "categories",label = "Categories",  tip = "Rename, recolor or create your own categories." },
    { id = "edit",      label = "Add Player",  tip = "Quickly add a new player (or edit one)." },
    { id = "sharing",   label = "Sharing",     tip = "Send players to friends who use this addon, and review what they send you." },
    { id = "settings",  label = "Settings",    tip = "Choose when and how warnings are shown. Import / export." },
}

function UI:Init()
    -- created lazily on first open to keep login light
end

function UI:Create()
    if self.frame then return self.frame end
    local saved = ns.db.ui.main or {}
    local f = CreateFrame("Frame", "PlayerReputationFrame", UIParent, "BackdropTemplate")
    f:SetSize(math.max(saved.w or 680, 560), math.max(saved.h or 480, 420))
    if saved.point then
        f:SetPoint(saved.point, UIParent, saved.relPoint, saved.x, saved.y)
    else
        f:SetPoint("CENTER")
    end
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(560, 420, 1400, 1000)
    elseif f.SetMinResize then
        f:SetMinResize(560, 420)
    end
    f:EnableMouse(true)
    flat(f, C.bg, C.border)
    tinsert(UISpecialFrames, "PlayerReputationFrame")

    local function saveGeometry()
        local point, _, relPoint, x, y = f:GetPoint()
        ns.db.ui.main = { point = point, relPoint = relPoint, x = x, y = y, w = f:GetWidth(), h = f:GetHeight() }
    end

    -- title bar
    local title = CreateFrame("Frame", nil, f, "BackdropTemplate")
    title:SetPoint("TOPLEFT", 1, -1)
    title:SetPoint("TOPRIGHT", -1, -1)
    title:SetHeight(30)
    flat(title, C.side)
    title:EnableMouse(true)
    title:RegisterForDrag("LeftButton")
    title:SetScript("OnDragStart", function() f:StartMoving() end)
    title:SetScript("OnDragStop", function() f:StopMovingOrSizing(); saveGeometry() end)
    local ticon = title:CreateTexture(nil, "ARTWORK")
    ticon:SetTexture("Interface\\DialogFrame\\UI-Dialog-Icon-AlertNew")
    ticon:SetSize(18, 18)
    ticon:SetPoint("LEFT", 10, 0)
    local ttext = Label(title, "|cffff5555Player|r Reputation", "GameFontNormalLarge")
    ttext:SetTextColor(1, 1, 1)
    ttext:SetPoint("LEFT", ticon, "RIGHT", 6, 0)
    local tver = Label(title, "v" .. ns.VERSION, "GameFontDisableSmall")
    tver:SetPoint("LEFT", ttext, "RIGHT", 6, -1)
    local close = CreateFrame("Button", nil, title, "UIPanelCloseButton")
    close:SetSize(24, 24)
    close:SetPoint("RIGHT", -3, 0)
    close:SetScript("OnClick", function() f:Hide() end)

    -- sidebar
    local side = CreateFrame("Frame", nil, f, "BackdropTemplate")
    side:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, 0)
    side:SetPoint("BOTTOMLEFT", 1, 1)
    side:SetWidth(132)
    flat(side, C.side)
    f.side = side

    self.navButtons = {}
    for i, item in ipairs(NAV) do
        local b = CreateFrame("Button", nil, side)
        b:SetSize(132, 30)
        b:SetPoint("TOPLEFT", 0, -8 - (i - 1) * 32)
        b.bg = b:CreateTexture(nil, "BACKGROUND")
        b.bg:SetAllPoints()
        b.bg:SetColorTexture(1, 1, 1, 0)
        b.bar = b:CreateTexture(nil, "ARTWORK")
        b.bar:SetPoint("TOPLEFT")
        b.bar:SetPoint("BOTTOMLEFT")
        b.bar:SetWidth(3)
        b.bar:SetColorTexture(C.accent[1], C.accent[2], C.accent[3], 1)
        b.bar:Hide()
        b.text = Label(b, item.label, "GameFontHighlight")
        b.text:SetPoint("LEFT", 16, 0)
        b:SetScript("OnEnter", function(self)
            if not self.selected then self.bg:SetColorTexture(1, 1, 1, 0.05) end
        end)
        b:SetScript("OnLeave", function(self)
            if not self.selected then self.bg:SetColorTexture(1, 1, 1, 0) end
        end)
        b:SetScript("OnClick", function()
            if item.id == "edit" then UI:OpenEdit() else UI:ShowPanel(item.id) end
        end)
        setTooltip(b, item.label, item.tip)
        self.navButtons[item.id] = b
    end
    local hint = Label(side, "/pr add Name ninja\n/pr help", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMLEFT", 12, 12)

    -- content
    local content = CreateFrame("Frame", nil, f)
    content:SetPoint("TOPLEFT", side, "TOPRIGHT", 14, -12)
    content:SetPoint("BOTTOMRIGHT", -14, 14)
    f.content = content

    -- resize grip
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -2, 2)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function() f:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function() f:StopMovingOrSizing(); saveGeometry() end)

    f:SetScript("OnSizeChanged", function()
        local p = UI.current and UI.panels[UI.current]
        if p and p.Layout then p:Layout() end
    end)
    f:SetScript("OnHide", saveGeometry)

    self.frame = f
    self.panels = {}
    self.panels.dashboard = self:BuildDashboard(content)
    self.panels.players = self:BuildPlayers(content)
    self.panels.categories = self:BuildCategories(content)
    self.panels.edit = self:BuildEdit(content)
    self.panels.settings = self:BuildSettings(content)
    self.panels.sharing = self:BuildSharing(content)
    for _, p in pairs(self.panels) do p:Hide() end

    ns.On("DB_CHANGED", function()
        if f:IsShown() and UI.current then
            local p = UI.panels[UI.current]
            if p.Refresh then p:Refresh() end
        end
    end)
    f:Hide()
    return f
end

function UI:ShowPanel(id)
    self:Create()
    for pid, p in pairs(self.panels) do p:SetShown(pid == id) end
    for bid, b in pairs(self.navButtons) do
        b.selected = (bid == id)
        b.bar:SetShown(b.selected)
        b.bg:SetColorTexture(1, 1, 1, b.selected and 0.08 or 0)
    end
    self.current = id
    self.frame:Show()
    local p = self.panels[id]
    if p.Layout then p:Layout() end
    if p.Refresh then p:Refresh() end
end

function UI:Toggle()
    self:Create()
    if self.frame:IsShown() then
        self.frame:Hide()
    else
        self:ShowPanel(self.current or "dashboard")
    end
end

function UI:ShowPlayers(search, catId)
    self:Create()
    local p = self.panels.players
    p.filterCat = catId
    p.search:SetText(search or "")
    self:ShowPanel("players")
end

---------------------------------------------------------------------------
-- Dashboard
---------------------------------------------------------------------------
function UI:BuildDashboard(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()

    local head = Label(p, "Dashboard", "GameFontNormalLarge")
    head:SetPoint("TOPLEFT", 0, 0)

    p.cards = {}
    local cardDefs = {
        { label = "Tracked players" },
        { label = "Categories" },
        { label = "Added last 7 days" },
    }
    for i, def in ipairs(cardDefs) do
        local card = CreateFrame("Frame", nil, p, "BackdropTemplate")
        card:SetHeight(58)
        flat(card, C.panel, C.border)
        card.value = Label(card, "0", "GameFontHighlightHuge")
        card.value:SetPoint("TOPLEFT", 12, -10)
        card.label = Label(card, def.label, "GameFontDisableSmall")
        card.label:SetPoint("BOTTOMLEFT", 12, 9)
        p.cards[i] = card
    end

    p.catHead = Section(p, "By category")
    p.catRows = {}
    p.recentHead = Section(p, "Recently added")
    p.recentRows = {}
    p.tip = Label(p, "", "GameFontDisableSmall")
    p.tip:SetPoint("BOTTOMLEFT", 0, 0)
    p.tip:SetPoint("BOTTOMRIGHT", 0, 0)
    p.tip:SetText("Tip: right-click any player (unit frame or chat name) -> Player Reputation to tag them in one click.")
    p.tip:SetWordWrap(true)

    function p:Layout()
        local w = self:GetWidth()
        local cw = (w - 20) / 3
        for i, card in ipairs(self.cards) do
            card:ClearAllPoints()
            card:SetPoint("TOPLEFT", (i - 1) * (cw + 10), -28)
            card:SetWidth(cw)
        end
        self.catHead:ClearAllPoints()
        self.catHead:SetPoint("TOPLEFT", 0, -102)
        self.halfW = (w - 20) / 2
        self.recentHead:ClearAllPoints()
        self.recentHead:SetPoint("TOPLEFT", self.halfW + 20, -102)
        self.catHead.line:ClearAllPoints()
        self.catHead.line:SetPoint("LEFT", self.catHead, "RIGHT", 8, 0)
        self.catHead.line:SetPoint("RIGHT", self, "LEFT", self.halfW, 0)
        if self:IsShown() then self:Refresh() end
    end

    function p:Refresh()
        local total = PR:Count()
        local cats = PR:GetCategories()
        local week = 0
        local cutoff = time() - 7 * 86400
        for _, e in pairs(ns.db.players) do
            if (e.added or 0) >= cutoff then week = week + 1 end
        end
        self.cards[1].value:SetText(total)
        self.cards[2].value:SetText(#cats)
        self.cards[3].value:SetText(week)

        local halfW = self.halfW or 200
        local maxCount = 1
        for _, c in ipairs(cats) do maxCount = math.max(maxCount, PR:CategoryCount(c.id)) end
        for _, r in ipairs(self.catRows) do r:Hide() end
        for i, c in ipairs(cats) do
            local r = self.catRows[i]
            if not r then
                r = CreateFrame("Button", nil, self)
                r:SetHeight(22)
                r.icon = r:CreateTexture(nil, "ARTWORK")
                r.icon:SetSize(16, 16)
                r.icon:SetPoint("LEFT", 0, 0)
                r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
                r.name = Label(r, "", "GameFontHighlightSmall")
                r.name:SetPoint("LEFT", r.icon, "RIGHT", 6, 0)
                r.name:SetWidth(92)
                r.name:SetWordWrap(false)
                r.barBg = r:CreateTexture(nil, "BACKGROUND")
                r.barBg:SetPoint("LEFT", 120, 0)
                r.barBg:SetPoint("RIGHT", -36, 0)
                r.barBg:SetHeight(10)
                r.barBg:SetColorTexture(1, 1, 1, 0.06)
                r.bar = r:CreateTexture(nil, "ARTWORK")
                r.bar:SetPoint("LEFT", r.barBg, "LEFT")
                r.bar:SetHeight(10)
                r.count = Label(r, "", "GameFontHighlightSmall")
                r.count:SetPoint("RIGHT", 0, 0)
                r.count:SetJustifyH("RIGHT")
                r:SetScript("OnClick", function(btn) UI:ShowPlayers("", btn.catId) end)
                setTooltip(r, "Show players", "Open the player list filtered by this category.")
                self.catRows[i] = r
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", self.catHead, "BOTTOMLEFT", 0, -8 - (i - 1) * 24)
            r:SetWidth(halfW)
            r.catId = c.id
            r.icon:SetTexture(c.icon)
            r.name:SetText(c.name)
            r.name:SetTextColor(c.color[1], c.color[2], c.color[3])
            local n = PR:CategoryCount(c.id)
            r.count:SetText(n)
            r.bar:SetColorTexture(c.color[1], c.color[2], c.color[3], 0.9)
            local bw = math.max(1, (halfW - 156) * n / maxCount)
            r.bar:SetWidth(bw)
            r.bar:SetShown(n > 0)
            r:Show()
        end

        local recent = PR:Recent(8)
        for _, r in ipairs(self.recentRows) do r:Hide() end
        if #recent == 0 then
            self.recentRows.empty = self.recentRows.empty or Label(self, "Nothing yet.", "GameFontDisable")
            self.recentRows.empty:ClearAllPoints()
            self.recentRows.empty:SetPoint("TOPLEFT", self.recentHead, "BOTTOMLEFT", 0, -10)
            self.recentRows.empty:Show()
        elseif self.recentRows.empty then
            self.recentRows.empty:Hide()
        end
        for i, e in ipairs(recent) do
            local r = self.recentRows[i]
            if not r then
                r = CreateFrame("Button", nil, self)
                r:SetHeight(22)
                r.hl = r:CreateTexture(nil, "HIGHLIGHT")
                r.hl:SetAllPoints()
                r.hl:SetColorTexture(1, 1, 1, 0.06)
                r.text = Label(r, "", "GameFontHighlightSmall")
                r.text:SetPoint("LEFT", 4, 0)
                r.text:SetPoint("RIGHT", -70, 0)
                r.text:SetWordWrap(false)
                r.date = Label(r, "", "GameFontDisableSmall")
                r.date:SetPoint("RIGHT", -4, 0)
                r:SetScript("OnClick", function(btn) UI:OpenEditByKey(btn.key) end)
                self.recentRows[i] = r
            end
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", self.recentHead, "BOTTOMLEFT", 0, -8 - (i - 1) * 24)
            r:SetWidth(halfW)
            r.key = e.key
            local icons = ""
            for _, c in ipairs(PR:EntryCategories(e)) do icons = icons .. ns.IconString(c.icon, 13) .. " " end
            r.text:SetText(icons .. ns.DisplayName(e, true))
            r.date:SetText(fmtDate(e.added))
            r:Show()
        end
    end
    return p
end

---------------------------------------------------------------------------
-- Players list
---------------------------------------------------------------------------
function UI:BuildPlayers(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()
    p.offset = 0
    p.rows = {}
    p.data = {}

    p.search = EditBox(p, 220, 24, "Search name, realm or note...")
    p.search:SetPoint("TOPLEFT", 0, 0)
    p.search:HookScript("OnTextChanged", function()
        p.offset = 0
        if p.scroll then p.scroll:SetValue(0) end
        p:Refresh()
    end)
    p.search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)

    p.filter = Button(p, "All categories", 150, 24, function(btn)
        local cats = PR:GetCategories()
        if MenuUtil and MenuUtil.CreateContextMenu then
            MenuUtil.CreateContextMenu(btn, function(owner, root)
                root:CreateRadio("All categories", function() return p.filterCat == nil end,
                    function() p.filterCat = nil; p:Refresh() end)
                for _, c in ipairs(cats) do
                    local id = c.id
                    root:CreateRadio("|c" .. ns.ColorHex(c.color) .. c.name .. "|r",
                        function() return p.filterCat == id end,
                        function() p.filterCat = id; p:Refresh() end)
                end
            end)
        else
            -- fallback: cycle through categories
            local idx = 0
            for i, c in ipairs(cats) do if c.id == p.filterCat then idx = i end end
            idx = idx + 1
            p.filterCat = cats[idx] and cats[idx].id or nil
            p:Refresh()
        end
    end)
    p.filter:SetPoint("LEFT", p.search, "RIGHT", 8, 0)
    setTooltip(p.filter, "Category filter", "Show only players in one category.")

    p.add = Button(p, "+ Add player", 104, 24, function() UI:OpenEdit() end, true)
    p.add:SetPoint("TOPRIGHT", 0, 0)

    p.undo = Button(p, "Undo remove", 96, 24, function()
        local e = PR:UndoRemove()
        if e then ns.Print("Restored " .. ns.DisplayName(e, true) .. ".") end
    end)
    p.undo:SetPoint("RIGHT", p.add, "LEFT", -6, 0)

    -- column header
    p.hName = Label(p, "PLAYER", "GameFontDisableSmall")
    p.hCats = Label(p, "CATEGORIES", "GameFontDisableSmall")
    p.hNote = Label(p, "NOTE", "GameFontDisableSmall")
    p.count = Label(p, "", "GameFontDisableSmall")
    p.count:SetJustifyH("RIGHT")

    p.list = CreateFrame("Frame", nil, p, "BackdropTemplate")
    p.list:SetPoint("TOPLEFT", 0, -50)
    p.list:SetPoint("BOTTOMRIGHT", 0, 0)
    flat(p.list, C.panel, C.border)

    p.empty = Label(p.list, "", "GameFontDisable")
    p.empty:SetPoint("CENTER")
    p.empty:SetJustifyH("CENTER")

    p.scroll = AttachScroll(p.list, function(v)
        p.offset = v
        p:UpdateRows()
    end)

    local function createRow(i)
        local r = CreateFrame("Button", nil, p.list)
        r:SetHeight(ROW_H)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r.zebra = r:CreateTexture(nil, "BACKGROUND")
        r.zebra:SetAllPoints()
        r.zebra:SetColorTexture(1, 1, 1, (i % 2 == 0) and 0.025 or 0)
        r.hl = r:CreateTexture(nil, "HIGHLIGHT")
        r.hl:SetAllPoints()
        r.hl:SetColorTexture(1, 1, 1, 0.07)
        r.stripe = r:CreateTexture(nil, "ARTWORK")
        r.stripe:SetPoint("TOPLEFT")
        r.stripe:SetPoint("BOTTOMLEFT")
        r.stripe:SetWidth(3)
        r.icons = {}
        for k = 1, 4 do
            local t = r:CreateTexture(nil, "ARTWORK")
            t:SetSize(15, 15)
            t:SetPoint("LEFT", 8 + (k - 1) * 16, 0)
            t:SetTexCoord(0.08, 0.92, 0.08, 0.92)
            r.icons[k] = t
        end
        r.name = Label(r, "", "GameFontHighlight")
        r.name:SetWordWrap(false)
        r.cats = Label(r, "", "GameFontHighlightSmall")
        r.cats:SetWordWrap(false)
        r.note = Label(r, "", "GameFontDisableSmall")
        r.note:SetWordWrap(false)
        r.del = CreateFrame("Button", nil, r)
        r.del:SetSize(18, 18)
        r.del:SetPoint("RIGHT", -6, 0)
        r.del.t = r.del:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        r.del.t:SetPoint("CENTER")
        r.del.t:SetText("|cffaa5555x|r")
        r.del:SetScript("OnEnter", function(self)
            self.t:SetText("|cffff3333x|r")
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine("Remove player")
            GameTooltip:AddLine("Use 'Undo remove' if it was a mistake.", 0.8, 0.8, 0.8)
            GameTooltip:Show()
        end)
        r.del:SetScript("OnLeave", function(self)
            self.t:SetText("|cffaa5555x|r")
            GameTooltip:Hide()
        end)
        r.del:SetScript("OnClick", function(self)
            local e = PR:RemovePlayer(self:GetParent().key)
            if e then ns.Print("Removed " .. ns.DisplayName(e, true) .. ". |cffffff00/pr undo|r to restore.") end
        end)
        r.share = IconButton(r, ns.SHARE_ICON, "Share with a friend", "Send this player to a friend who uses Player Reputation.",
            function(self) UI:OpenShareDialog({ self:GetParent().key }) end)
        r.share:SetPoint("RIGHT", r.del, "LEFT", -6, 0)
        r:SetScript("OnClick", function(self) UI:OpenEditByKey(self.key) end)
        r:SetScript("OnEnter", function(self)
            local e = ns.db.players[self.key]
            if not e then return end
            GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
            GameTooltip:AddLine(ns.DisplayName(e), 1, 1, 1)
            GameTooltip:AddLine(PR:CategoryText(e), 1, 1, 1, true)
            if e.note ~= "" then GameTooltip:AddLine(e.note, 0.8, 0.8, 0.8, true) end
            GameTooltip:AddDoubleLine("Added", fmtDate(e.added), 0.6, 0.6, 0.6, 0.9, 0.9, 0.9)
            GameTooltip:AddDoubleLine("Last seen", fmtDate(e.lastSeen), 0.6, 0.6, 0.6, 0.9, 0.9, 0.9)
            for _, line in ipairs(PR:SourceLines(e)) do GameTooltip:AddLine(line, 0.6, 0.8, 1, true) end
            GameTooltip:AddLine("Click to edit", 0.5, 0.5, 0.5)
            GameTooltip:Show()
        end)
        r:SetScript("OnLeave", function() GameTooltip:Hide() end)
        return r
    end

    function p:Layout()
        local w = self.list:GetWidth() - 16
        local nameX = 76
        local nameW = math.floor((w - nameX - 30) * 0.36)
        local catW = math.floor((w - nameX - 30) * 0.30)
        self.colName, self.colNameW = nameX, nameW
        self.colCats, self.colCatsW = nameX + nameW + 8, catW
        self.colNote = self.colCats + catW + 8
        self.colNoteW = w - self.colNote - 50
        self.hName:ClearAllPoints()
        self.hName:SetPoint("BOTTOMLEFT", self.list, "TOPLEFT", nameX, 5)
        self.hCats:ClearAllPoints()
        self.hCats:SetPoint("BOTTOMLEFT", self.list, "TOPLEFT", self.colCats, 5)
        self.hNote:ClearAllPoints()
        self.hNote:SetPoint("BOTTOMLEFT", self.list, "TOPLEFT", self.colNote, 5)
        self.count:ClearAllPoints()
        self.count:SetPoint("BOTTOMRIGHT", self.list, "TOPRIGHT", -4, 5)

        local visible = math.max(1, math.floor((self.list:GetHeight() - 2) / ROW_H))
        self.visible = visible
        for i = 1, visible do
            local r = self.rows[i] or createRow(i)
            self.rows[i] = r
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", self.list, "TOPLEFT", 1, -1 - (i - 1) * ROW_H)
            r:SetPoint("RIGHT", self.list, "RIGHT", -14, 0)
            r.name:ClearAllPoints()
            r.name:SetPoint("LEFT", self.colName, 0)
            r.name:SetWidth(self.colNameW)
            r.cats:ClearAllPoints()
            r.cats:SetPoint("LEFT", self.colCats, 0)
            r.cats:SetWidth(self.colCatsW)
            r.note:ClearAllPoints()
            r.note:SetPoint("LEFT", self.colNote, 0)
            r.note:SetWidth(math.max(10, self.colNoteW))
        end
        for i = visible + 1, #self.rows do self.rows[i]:Hide() end
        if self:IsShown() then self:UpdateRows() end
    end

    function p:Refresh()
        self.data = PR:Search(self.search:GetText(), self.filterCat)
        local c = self.filterCat and PR:GetCategory(self.filterCat)
        self.filter:SetLabel(c and ("|c" .. ns.ColorHex(c.color) .. c.name .. "|r") or "All categories")
        self.undo:SetShown(PR.lastRemoved ~= nil)
        local total = PR:Count()
        if #self.data == total then
            self.count:SetText(total .. " players")
        else
            self.count:SetText(#self.data .. " of " .. total .. " players")
        end
        if total == 0 then
            self.empty:SetText("No players saved yet.\n\nRight-click a player -> Player Reputation,\nor type |cffffff00/pr add Name ninja|r")
        elseif #self.data == 0 then
            self.empty:SetText("No matches.")
        end
        self.empty:SetShown(#self.data == 0)
        self.scroll:SetRange(#self.data - (self.visible or 1))
        self:UpdateRows()
    end

    function p:UpdateRows()
        for i = 1, (self.visible or 0) do
            local r = self.rows[i]
            local e = self.data[i + self.offset]
            if r and e then
                r.key = e.key
                local cats = PR:EntryCategories(e)
                for k = 1, 4 do
                    local cat = cats[k]
                    if cat then
                        r.icons[k]:SetTexture(cat.icon)
                        r.icons[k]:Show()
                    else
                        r.icons[k]:Hide()
                    end
                end
                local first = cats[1]
                if first then
                    r.stripe:SetColorTexture(first.color[1], first.color[2], first.color[3], 1)
                else
                    r.stripe:SetColorTexture(0.4, 0.4, 0.4, 1)
                end
                if ns.IsForever() then
                    r.name:SetText(ns.JoinName(e.name, e.realm))
                else
                    local realm = e.realm == "" and "|cff777777 (any)|r"
                        or (e.realm ~= ns.MyRealm() and ("|cff888888-" .. e.realm .. "|r") or "")
                    r.name:SetText(e.name .. realm)
                end
                r.cats:SetText(PR:CategoryText(e))
                r.note:SetText(e.note or "")
                r:Show()
            elseif r then
                r:Hide()
            end
        end
    end

    return p
end

---------------------------------------------------------------------------
-- Add / Edit player
---------------------------------------------------------------------------
function UI:BuildEdit(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()
    p.checks = {}

    p.head = Label(p, "Add Player", "GameFontNormalLarge")
    p.head:SetPoint("TOPLEFT", 0, 0)

    local lName = Label(p, "Character name", "GameFontNormalSmall")
    lName:SetPoint("TOPLEFT", 0, -34)
    p.name = EditBox(p, 180, 26, "e.g. Arthas")
    p.name:SetPoint("TOPLEFT", lName, "BOTTOMLEFT", 0, -4)
    p.name:SetMaxLetters(48)

    local lRealm = Label(p, "Last Name", "GameFontNormalSmall")
    lRealm:SetPoint("LEFT", lName, "LEFT", 192, 0)
    p.realm = EditBox(p, 170, 26, "empty = any")
    p.realm:SetPoint("TOPLEFT", lRealm, "BOTTOMLEFT", 0, -4)
    p.realm:SetMaxLetters(48)
    setTooltip(p.realm, "Last Name", "The character's second name (WoW Forever names have two parts, e.g. Key Cow). You can also type the full name into the first field. On realm-based WoW versions this field holds the realm.")

    p.fromTarget = Button(p, "From target", 92, 26, function()
        local name, realm = ns.UnitNameRealm("target")
        if name and ns.UnitIsPlayerSafe("target") then
            name, realm = ns.ParseName(name, realm)
            p.name:SetText(name)
            p.realm:SetText(realm)
            p:LoadExisting()
        else
            p.status:SetText("|cffff6666Target a player first.|r")
        end
    end)
    p.fromTarget:SetPoint("LEFT", p.realm, "RIGHT", 8, 0)
    setTooltip(p.fromTarget, "From target", "Fill in the name and last name of your current target.")

    -- typing a name that is already saved loads that entry
    p.name:HookScript("OnTextChanged", function(self, userInput)
        if userInput and not p.editKey then p:LoadExisting(true) end
    end)
    p.realm:HookScript("OnTextChanged", function(self, userInput)
        if userInput and not p.editKey then p:LoadExisting(true) end
    end)

    p.catLabel = Label(p, "Categories (pick one or more)", "GameFontNormalSmall")
    p.catLabel:SetPoint("TOPLEFT", p.name, "BOTTOMLEFT", 0, -16)
    p.catBox = CreateFrame("Frame", nil, p)
    p.catBox:SetPoint("TOPLEFT", p.catLabel, "BOTTOMLEFT", 0, -4)
    p.catBox:SetPoint("RIGHT", p, "RIGHT", 0, 0)
    p.catBox:SetHeight(60)

    p.noteLabel = Label(p, "Personal note", "GameFontNormalSmall")
    p.noteLabel:SetPoint("TOPLEFT", p.catBox, "BOTTOMLEFT", 0, -12)
    p.note = EditBox(p, 400, 26, "What happened? (optional)")
    p.note:SetPoint("TOPLEFT", p.noteLabel, "BOTTOMLEFT", 0, -4)
    p.note:SetPoint("RIGHT", p, "RIGHT", 0, 0)

    p.meta = Label(p, "", "GameFontDisableSmall")
    p.meta:SetPoint("TOPLEFT", p.note, "BOTTOMLEFT", 0, -8)

    p.save = Button(p, "Save", 110, 28, function() p:Save() end, true)
    p.save:SetPoint("TOPLEFT", p.meta, "BOTTOMLEFT", 0, -14)
    p.clear = Button(p, "New / clear", 100, 28, function() UI:OpenEdit() end)
    p.clear:SetPoint("LEFT", p.save, "RIGHT", 8, 0)
    p.delete = Button(p, "Remove player", 110, 28, function()
        if not p.editKey then return end
        local e = PR:RemovePlayer(p.editKey)
        if e then ns.Print("Removed " .. ns.DisplayName(e, true) .. ". |cffffff00/pr undo|r to restore.") end
        UI:ShowPanel("players")
    end)
    p.delete:SetPoint("LEFT", p.clear, "RIGHT", 8, 0)
    p.share = Button(p, "Share...", 80, 28, function()
        if p.editKey and UI.OpenShareDialog then UI:OpenShareDialog({ p.editKey }) end
    end)
    p.share:SetPoint("LEFT", p.delete, "RIGHT", 8, 0)
    p.share:Hide()

    p.status = Label(p, "", "GameFontHighlightSmall")
    p.status:SetPoint("TOPLEFT", p.save, "BOTTOMLEFT", 0, -10)

    p.name:SetScript("OnEnterPressed", function() p:Save() end)
    p.realm:SetScript("OnEnterPressed", function() p:Save() end)
    p.note:SetScript("OnEnterPressed", function() p:Save() end)
    p.name:SetScript("OnTabPressed", function() p.realm:SetFocus() end)
    p.realm:SetScript("OnTabPressed", function() p.note:SetFocus() end)
    p.note:SetScript("OnTabPressed", function() p.name:SetFocus() end)

    function p:BuildChecks()
        local cats = PR:GetCategories()
        for _, c in ipairs(self.checks) do c:Hide() end
        local colW = 170
        local perRow = math.max(1, math.floor(self.catBox:GetWidth() / colW))
        for i, cat in ipairs(cats) do
            local c = self.checks[i]
            if not c then
                c = Check(self.catBox, "")
                self.checks[i] = c
            end
            c.catId = cat.id
            c.label:SetText(ns.IconString(cat.icon, 14) .. " |c" .. ns.ColorHex(cat.color) .. cat.name .. "|r")
            local col = (i - 1) % perRow
            local row = math.floor((i - 1) / perRow)
            c:ClearAllPoints()
            c:SetPoint("TOPLEFT", col * colW, -row * 26)
            c:Show()
        end
        local rows = math.ceil(#cats / perRow)
        self.catBox:SetHeight(math.max(26, rows * 26))
    end

    function p:SetChecks(set)
        for _, c in ipairs(self.checks) do
            if c:IsShown() then c:SetChecked(set and set[c.catId] and true or false) end
        end
    end

    function p:GetChecks()
        local set = {}
        for _, c in ipairs(self.checks) do
            if c:IsShown() and c:GetChecked() then set[c.catId] = true end
        end
        return set
    end

    -- while adding: if the typed name already exists, switch to editing it
    function p:LoadExisting(quiet)
        local name = ns.trim(self.name:GetText())
        if name == "" then return end
        local realm = ns.trim(self.realm:GetText())
        local e = ns.db.players[ns.MakeKey(ns.ParseName(name, realm))]
        if e then
            self:Load(e)
            if not quiet then self.status:SetText("Already in database - editing.") end
        end
    end

    function p:Load(e)
        self.editKey = e and e.key or nil
        self.head:SetText(e and "Edit Player" or "Add Player")
        if e then
            self.name:SetText(e.name)
            self.realm:SetText(e.realm)
            self.note:SetText(e.note or "")
            self:SetChecks(e.cats)
            local meta = "Added " .. fmtDate(e.added) .. "   |   Last seen " .. fmtDate(e.lastSeen)
            for _, line in ipairs(PR:SourceLines(e)) do meta = meta .. "\n" .. line end
            self.meta:SetText(meta)
        else
            self.meta:SetText("")
        end
        self.delete:SetShown(e ~= nil)
        self.share:SetShown(e ~= nil)
    end

    function p:Reset(name, realm)
        self.editKey = nil
        self.head:SetText("Add Player")
        self.name:SetText(name or "")
        self.realm:SetText(realm or "")
        self.note:SetText("")
        self:SetChecks(nil)
        self.meta:SetText("")
        self.status:SetText("")
        self.delete:Hide()
        self.share:Hide()
    end

    function p:Save()
        local name = ns.trim(self.name:GetText())
        local realm = ns.trim(self.realm:GetText())
        name, realm = ns.ParseName(name, realm)
        if name == "" then
            self.status:SetText("|cffff6666Enter a character name.|r")
            self.name:SetFocus()
            return
        end
        local set = self:GetChecks()
        if not next(set) and ns.trim(self.note:GetText()) == "" then
            self.status:SetText("|cffff6666Pick at least one category or write a note.|r")
            return
        end
        local e, err = PR:SavePlayer(self.editKey, name, realm, set, self.note:GetText())
        if not e then
            self.status:SetText("|cffff6666" .. (err or "Error") .. "|r")
            return
        end
        -- success: clear the whole form so the next player can be typed right away
        local savedText = ns.DisplayName(e, true) .. " - " .. PR:CategoryText(e)
        self.realm:ClearFocus()
        self.note:ClearFocus()
        self:Reset()
        self.status:SetText("|cff55ff55Saved|r " .. savedText)
        self.name:SetFocus()
    end

    function p:Layout()
        self:BuildChecks()
    end

    function p:Refresh()
        -- categories may have changed; keep current selection
        local set = self:GetChecks()
        self:BuildChecks()
        self:SetChecks(set)
    end

    return p
end

function UI:OpenEdit(name, realm)
    self:Create()
    local p = self.panels.edit
    self:ShowPanel("edit")
    local e = name and PR:GetPlayer(name, realm)
    p:Reset(name, realm)
    if e then
        p:Load(e)
    end
    if not name then p.name:SetFocus() else p.note:SetFocus() end
end

function UI:OpenEditByKey(key)
    local e = key and ns.db.players[key]
    if not e then return end
    self:Create()
    local p = self.panels.edit
    self:ShowPanel("edit")
    p:Reset()
    p:Load(e)
end

---------------------------------------------------------------------------
-- Categories
---------------------------------------------------------------------------
function UI:BuildCategories(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()
    p.rows = {}

    local head = Label(p, "Categories", "GameFontNormalLarge")
    head:SetPoint("TOPLEFT", 0, 0)
    local sub = Label(p, "Click a color to change it. Edit a name and press Enter to rename.", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -4)

    p.newName = EditBox(p, 200, 26, "New category name")
    p.newName:SetPoint("TOPLEFT", sub, "BOTTOMLEFT", 0, -12)
    p.newName:SetMaxLetters(32)
    p.addBtn = Button(p, "Create", 90, 26, function()
        local id, err = PR:AddCategory(p.newName:GetText())
        if id then
            p.newName:SetText("")
            p.newName:ClearFocus()
            ns.Print("Category created: " .. PR:GetCategory(id).name ..
                " (use |cffffff00/pr add Name " .. id .. "|r)")
        else
            ns.Print("|cffff6666" .. err .. "|r")
        end
    end, true)
    p.addBtn:SetPoint("LEFT", p.newName, "RIGHT", 8, 0)
    p.newName:SetScript("OnEnterPressed", function() p.addBtn:Click() end)

    p.list = CreateFrame("Frame", nil, p, "BackdropTemplate")
    p.list:SetPoint("TOPLEFT", p.newName, "BOTTOMLEFT", 0, -12)
    p.list:SetPoint("BOTTOMRIGHT", 0, 0)
    flat(p.list, C.panel, C.border)
    p.offset = 0
    p.scroll = AttachScroll(p.list, function(v) p.offset = v; p:Refresh() end)

    local RH = 32
    local function createRow()
        local r = CreateFrame("Frame", nil, p.list)
        r:SetHeight(RH)
        r.icon = r:CreateTexture(nil, "ARTWORK")
        r.icon:SetSize(20, 20)
        r.icon:SetPoint("LEFT", 8, 0)
        r.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
        r.swatch = Swatch(r, 18)
        r.swatch:SetPoint("LEFT", r.icon, "RIGHT", 8, 0)
        r.swatch:SetScript("OnClick", function(self)
            local c = PR:GetCategory(self:GetParent().catId)
            if not c then return end
            local id = self:GetParent().catId
            pickColor(c.color, function(nr, ng, nb) PR:SetCategoryColor(id, nr, ng, nb) end)
        end)
        setTooltip(r.swatch, "Category color", "Click to choose a new color.")
        r.name = EditBox(r, 180, 24)
        r.name:SetPoint("LEFT", r.swatch, "RIGHT", 10, 0)
        r.name:SetMaxLetters(32)
        r.name:SetScript("OnEnterPressed", function(self)
            PR:RenameCategory(self:GetParent().catId, self:GetText())
            self:ClearFocus()
        end)
        r.name:HookScript("OnEditFocusLost", function(self)
            local c = PR:GetCategory(self:GetParent().catId)
            if c then self:SetText(c.name) end
        end)
        r.info = Label(r, "", "GameFontDisableSmall")
        r.info:SetPoint("LEFT", r.name, "RIGHT", 12, 0)
        r.del = Button(r, "Delete", 64, 22, function(self)
            local id = self:GetParent().catId
            local c = PR:GetCategory(id)
            if c and PR:DeleteCategory(id) then ns.Print("Deleted category " .. c.name .. ".") end
        end)
        r.del:SetPoint("RIGHT", -18, 0)
        r.share = Button(r, "Share", 58, 22, function(self)
            local id = self:GetParent().catId
            local keys = {}
            for _, e in ipairs(PR:Search("", id)) do table.insert(keys, e.key) end
            if #keys == 0 then
                ns.Print("No players in this category yet.")
                return
            end
            UI:OpenShareDialog(keys, { [id] = true })
        end)
        r.share:SetPoint("RIGHT", r.del, "LEFT", -6, 0)
        setTooltip(r.share, "Share category", "Send every player in this category to a friend.")
        r.line = r:CreateTexture(nil, "BACKGROUND")
        r.line:SetColorTexture(1, 1, 1, 0.04)
        r.line:SetPoint("BOTTOMLEFT", 4, 0)
        r.line:SetPoint("BOTTOMRIGHT", -4, 0)
        r.line:SetHeight(1)
        return r
    end

    function p:Layout()
        self.visible = math.max(1, math.floor((self.list:GetHeight() - 4) / RH))
        if self:IsShown() then self:Refresh() end
    end

    function p:Refresh()
        local cats = PR:GetCategories()
        local visible = self.visible or 6
        self.scroll:SetRange(#cats - visible)
        for _, r in ipairs(self.rows) do r:Hide() end
        for i = 1, visible do
            local c = cats[i + self.offset]
            if not c then break end
            local r = self.rows[i] or createRow()
            self.rows[i] = r
            r:ClearAllPoints()
            r:SetPoint("TOPLEFT", self.list, "TOPLEFT", 2, -2 - (i - 1) * RH)
            r:SetPoint("RIGHT", self.list, "RIGHT", -2, 0)
            r.catId = c.id
            r.icon:SetTexture(c.icon)
            r.swatch:SetColor(c.color)
            if not r.name:HasFocus() then r.name:SetText(c.name) end
            r.name:SetTextColor(c.color[1], c.color[2], c.color[3])
            local n = PR:CategoryCount(c.id)
            local cmd = c.aliases and c.aliases[1] or c.id
            r.info:SetText(n .. (n == 1 and " player" or " players") .. "   |cff666666/pr add Name " .. cmd .. "|r")
            r.del:SetShown(not c.builtin)
            r:Show()
        end
    end
    return p
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------
function UI:BuildSettings(parent)
    local p = CreateFrame("Frame", nil, parent)
    p:SetAllPoints()
    p.checks = {}

    local head = Label(p, "Settings", "GameFontNormalLarge")
    head:SetPoint("TOPLEFT", 0, 0)

    local function addCheck(col, row, key, label, tip, anchor)
        local c = Check(p, label, tip)
        c:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", col, -8 - row * 26)
        c:SetScript("OnClick", function(self)
            ns.settings[key] = self:GetChecked() and true or false
            if key == "warnTarget" and ns.UpdateTargetIndicator then ns.UpdateTargetIndicator() end
        end)
        c.key = key
        table.insert(p.checks, c)
        return c
    end

    local s1 = Section(p, "When to warn")
    s1:SetPoint("TOPLEFT", head, "BOTTOMLEFT", 0, -14)
    addCheck(0, 0, "warnParty", "Joining a party", "Check party members against your database when the group changes.", s1)
    addCheck(0, 1, "warnRaid", "Joining a raid", "Check raid members against your database when the group changes.", s1)
    addCheck(0, 2, "warnWhisper", "Receiving a whisper", "Warn when a tracked player whispers you. Blizzard hides whisper senders from addons during boss encounters and PvP matches.", s1)
    addCheck(220, 0, "warnTarget", "Targeting a player", "Show a small indicator above the target frame for tracked players.", s1)
    addCheck(220, 1, "tooltip", "Mouseover tooltip", "Add the player's categories and note to their tooltip.", s1)
    addCheck(220, 2, "contextMenu", "Right-click menu", "Add a 'Player Reputation' submenu to player right-click menus.", s1)

    local s2 = Section(p, "How to warn")
    s2:SetPoint("TOPLEFT", s1, "BOTTOMLEFT", 0, -96)
    addCheck(0, 0, "outPopup", "Visual pop-up", "Small, movable warning box. Hides automatically.", s2)
    addCheck(0, 1, "outChat", "Chat message", "Print the warning in your chat window.", s2)
    addCheck(220, 0, "outSound", "Play sound", "Play the raid-warning sound.", s2)

    -- popup duration
    local dl = Label(p, "", "GameFontHighlight")
    dl:SetPoint("TOPLEFT", s2, "BOTTOMLEFT", 220 + 4, -8 - 26 - 4)
    local minus = Button(p, "-", 22, 20, function()
        ns.settings.popupDuration = math.max(4, ns.settings.popupDuration - 2)
        p:Refresh()
    end)
    minus:SetPoint("LEFT", dl, "RIGHT", 8, 0)
    local plus = Button(p, "+", 22, 20, function()
        ns.settings.popupDuration = math.min(60, ns.settings.popupDuration + 2)
        p:Refresh()
    end)
    plus:SetPoint("LEFT", minus, "RIGHT", 4, 0)
    p.durLabel = dl

    local test = Button(p, "Test warning", 110, 24, function() ns.TestWarning() end)
    test:SetPoint("TOPLEFT", s2, "BOTTOMLEFT", 0, -72)
    local reset = Button(p, "Reset pop-up position", 150, 24, function() ns.ResetPopupPosition() end)
    reset:SetPoint("LEFT", test, "RIGHT", 8, 0)

    local s3 = Section(p, "Data")
    s3:SetPoint("TOPLEFT", test, "BOTTOMLEFT", 0, -20)
    local exp = Button(p, "Export...", 100, 24, function() UI:ShowIO("export") end)
    exp:SetPoint("TOPLEFT", s3, "BOTTOMLEFT", 0, -10)
    setTooltip(exp, "Export", "Copy your whole database as text (for backup or sharing).")
    local imp = Button(p, "Import...", 100, 24, function() UI:ShowIO("import") end)
    imp:SetPoint("LEFT", exp, "RIGHT", 8, 0)
    setTooltip(imp, "Import", "Paste exported text. Entries are merged; nothing is deleted.")
    p.stats = Label(p, "", "GameFontDisableSmall")
    p.stats:SetPoint("LEFT", imp, "RIGHT", 12, 0)

    function p:Refresh()
        for _, c in ipairs(self.checks) do c:SetChecked(ns.settings[c.key] and true or false) end
        self.durLabel:SetText("Pop-up time: " .. ns.settings.popupDuration .. "s")
        self.stats:SetText(PR:Count() .. " players saved locally (SavedVariables)")
    end
    return p
end

---------------------------------------------------------------------------
-- Import / Export dialog
---------------------------------------------------------------------------
function UI:ShowIO(mode)
    local f = self.io
    if not f then
        f = CreateFrame("Frame", "PlayerReputationIO", UIParent, "BackdropTemplate")
        f:SetSize(560, 380)
        f:SetPoint("CENTER")
        f:SetFrameStrata("FULLSCREEN_DIALOG")
        f:SetToplevel(true)
        f:EnableMouse(true)
        f:SetMovable(true)
        f:RegisterForDrag("LeftButton")
        f:SetScript("OnDragStart", f.StartMoving)
        f:SetScript("OnDragStop", f.StopMovingOrSizing)
        flat(f, C.bg, C.border)
        tinsert(UISpecialFrames, "PlayerReputationIO")

        f.title = Label(f, "", "GameFontNormalLarge")
        f.title:SetPoint("TOPLEFT", 14, -12)
        f.help = Label(f, "", "GameFontDisableSmall")
        f.help:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4)
        local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -3, -3)
        close:SetScript("OnClick", function() f:Hide() end)

        local box = CreateFrame("Frame", nil, f, "BackdropTemplate")
        box:SetPoint("TOPLEFT", 14, -56)
        box:SetPoint("BOTTOMRIGHT", -14, 48)
        flat(box, C.input, C.border)

        local scroll = CreateFrame("ScrollFrame", nil, box, "UIPanelScrollFrameTemplate")
        scroll:SetPoint("TOPLEFT", 6, -6)
        scroll:SetPoint("BOTTOMRIGHT", -28, 6)
        local edit = CreateFrame("EditBox", nil, scroll)
        edit:SetMultiLine(true)
        edit:SetAutoFocus(false)
        edit:SetFontObject(ChatFontNormal)
        edit:SetMaxLetters(0)
        edit:SetWidth(490)
        edit:SetHeight(260)
        edit:SetScript("OnEscapePressed", function() f:Hide() end)
        scroll:SetScrollChild(edit)
        box:EnableMouse(true)
        box:SetScript("OnMouseDown", function() edit:SetFocus() end)
        f.edit = edit

        f.action = Button(f, "", 130, 26, function()
            if f.mode == "export" then
                edit:SetFocus()
                edit:HighlightText()
            else
                local a, u, s = PR:Import(edit:GetText())
                f.result:SetText(string.format("|cff55ff55Imported:|r %d new, %d updated, %d skipped", a, u, s))
                ns.Print(string.format("Import done: %d new, %d updated, %d skipped.", a, u, s))
            end
        end, true)
        f.action:SetPoint("BOTTOMLEFT", 14, 12)
        f.result = Label(f, "", "GameFontHighlightSmall")
        f.result:SetPoint("LEFT", f.action, "RIGHT", 12, 0)
        self.io = f
    end
    f.mode = mode
    f.result:SetText("")
    if mode == "export" then
        f.title:SetText("Export database")
        f.help:SetText("Press Ctrl+C to copy. Keep it as a backup or share it with friends.")
        f.action:SetLabel("Select all")
        f.edit:SetText(PR:Export())
        f:Show()
        f.edit:SetFocus()
        f.edit:HighlightText()
    else
        f.title:SetText("Import players")
        f.help:SetText("Paste exported text (Ctrl+V), then click Import. Existing entries are merged, nothing is deleted.")
        f.action:SetLabel("Import")
        f.edit:SetText("")
        f:Show()
        f.edit:SetFocus()
    end
end

---------------------------------------------------------------------------
-- Addon compartment (minimap addon button) support
---------------------------------------------------------------------------
function PlayerReputation_OnCompartmentClick()
    UI:Toggle()
end
