--------------------------------------------------------------------------------
-- nugsSuite
-- Copyright (c) 2026 nugs. All Rights Reserved.
-- Unauthorized copying, distribution, or modification is prohibited. See LICENSE.
--------------------------------------------------------------------------------
-- nugsSuite  -  Options.lua
-- The hub window: every nugs addon as a tile you can open or switch off, your
-- characters and copying settings between them, a string to hand a setup to somebody
-- else, and who made all this.
--
-- Addons that are not installed stay on the page, dimmed. The roster is the point:
-- somebody who was handed one of these should be able to see the rest without being
-- told they exist.
--
-- How a card, a switch or a button looks is nugsUI.lua's business, shared with every
-- addon this window opens. Only the tiles are this window's own.
--------------------------------------------------------------------------------
local ADDON_NAME, NSU = ...
local Kit = NSU.Kit

-- The family's own colours, for the few things drawn here by hand.
local C = {
    accent = { 0.35, 0.72, 1.00, 1.00 },
    text   = { 0.82, 0.82, 0.82 },
    faint  = { 0.50, 0.50, 0.50 },
    gold   = { 1.00, 0.84, 0.42 },
}

local WIDTH, HEIGHT = 960, 650

local window
local pendingImport = nil          -- the last string that passed Inspect

-- Addons switched on or off here this session: folder -> what it will be after a reload.
-- The game keeps reporting them as they were until then - which is true, one switched
-- off is still running - so without remembering the click the switch would jump back and
-- read as broken. Session-only on purpose: after a reload the game's answer is right.
local pending = {}

local function Plural(n, word) return n .. " " .. word .. (n == 1 and "" or "s") end

--------------------------------------------------------------------------------
-- Confirmation popups
--------------------------------------------------------------------------------
-- Importing overwrites settings and enabling an addon needs a reload, so both go
-- through a popup rather than happening under the player's hands.
StaticPopupDialogs["NUGSSUITE_IMPORT"] = {
    text = "Import these nugs settings?\n\n|cffff9f40Your settings for the addons listed are REPLACED with the ones in this profile - anything you changed yourself goes back to default unless the profile sets it. Your interface then reloads.|r\n\nA copy of your current settings is saved first, and \"Undo the last change\" on the Profiles page puts them back.",
    button1 = "Import and reload",
    button2 = CANCEL,
    OnAccept = function()
        if not pendingImport then return end
        NSU.Profiles.TakeBackup()
        local folders = {}
        for _, row in ipairs(pendingImport.rows) do
            if row.installed then folders[row.folder] = true end
        end
        -- includeChar is always true here, not NSU.db.includeChar: that checkbox
        -- governs what YOU put into a string you hand out. What arrives in somebody
        -- else's string was already their choice, and the preview listed it.
        --
        -- preserveExcluded is true because this is somebody else's profile: it must
        -- not be allowed to clear this player's measured caches or minimap angle.
        local n = NSU.Profiles.Apply(pendingImport.payload, folders, true, true)
        NSU.Print("imported settings for " .. n .. " addon" .. (n == 1 and "" or "s") .. ". Reloading.")
        ReloadUI()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

StaticPopupDialogs["NUGSSUITE_UNDO"] = {
    text = "Put back the settings this character had before the last import or copy?\n\nYour interface will reload.",
    button1 = "Restore and reload",
    button2 = CANCEL,
    OnAccept = function()
        local info, err = NSU.Profiles.Inspect(NSU.db.backup, true)
        if not info then
            NSU.Print("the saved backup could not be read: " .. tostring(err))
            return
        end
        local folders = {}
        for _, row in ipairs(info.rows) do
            if row.installed then folders[row.folder] = true end
        end
        -- preserveExcluded = false: the backup is a full snapshot taken from this
        -- player's own settings, so it already holds the true value of every key,
        -- including the ones a shared profile would never carry. Holding any of
        -- them back would leave the post-import value standing.
        NSU.Profiles.Apply(info.payload, folders, true, false)
        NSU.db.backup = false
        ReloadUI()
    end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

StaticPopupDialogs["NUGSSUITE_COPYFROM"] = {
    text = "Copy %s's settings to this character?\n\n|cffff9f40This character's settings in every nugs addon are replaced.|r \"Undo the last change\" on the Profiles page puts them back.",
    button1 = "Copy",
    button2 = CANCEL,
    OnAccept = function(_, data) if data then data() end end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

StaticPopupDialogs["NUGSSUITE_COPYALL"] = {
    text = "Copy this character's settings to all your other characters?\n\n|cffff9f40Their settings in every nugs addon are replaced, and that cannot be undone.|r",
    button1 = "Copy to all",
    button2 = CANCEL,
    OnAccept = function(_, data) if data then data() end end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

StaticPopupDialogs["NUGSSUITE_RELOAD"] = {
    text = "%s\n\nReload your interface now?",
    button1 = "Reload",
    button2 = "Later",
    OnAccept = function() ReloadUI() end,
    timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
}

--------------------------------------------------------------------------------
-- Addons page
--------------------------------------------------------------------------------
local TILE_H, TILE_GAP = 80, 10
local tiles = {}
local addonsPage, minimapToggle, headings

local function SwitchAddon(row, on)
    local folder = row.folder
    if on then
        if not NSU.EnableAddon(folder) then
            NSU.Print("could not enable " .. row.title .. ". Enable it from the character select addon list.")
            return
        end
    elseif not NSU.DisableAddon(folder) then
        NSU.Print("could not disable " .. row.title .. ". Turn it off from the character select addon list.")
        return
    end
    -- Back to how it is running now: nothing is waiting for a reload any more.
    if on == row.loaded then
        pending[folder] = nil
        NSU.RefreshHub()
        return
    end
    pending[folder] = on and "on" or "off"
    NSU.RefreshHub()
    StaticPopup_Show("NUGSSUITE_RELOAD", on and (row.title .. " will load on your next reload.")
        or (row.title .. " is switched off and will stop loading after a reload."
            .. "\n\nIt keeps running until then, and its switch puts it back."))
end

local function TileTip(self)
    local row, lines = self.row, nil
    if row.installed and row.loaded then
        lines = { "Click to open. Typing " .. row.slash .. " does the same." }
        if not row.reg then
            lines[2] = "|cffff9f40This version predates the suite: its settings are shared whole instead of only what you changed, and its minimap button stays. Update it to the current release.|r"
        end
    elseif row.installed then
        lines = { "Installed but switched off. Use its switch to turn it back on." }
    elseif row.comingSoon then
        lines = { row.notes, "Not released yet." }
    else
        lines = { row.notes, "Not installed. You can get it on CurseForge." }
    end
    Kit.ShowTip(self, row.title, lines)
end

local function BuildTile(parent)
    local tile = CreateFrame("Button", nil, parent)
    local box = Kit.Panel(tile, 10, Kit.C.card, Kit.C.cardRim)

    local glow = Kit.Glyph(tile, "glow", 92, C.accent, "BORDER")
    local icon = tile:CreateTexture(nil, "ARTWORK")
    icon:SetPoint("CENTER", tile, "LEFT", 41, 0)
    glow:SetPoint("CENTER", icon)

    local title = Kit.Text(tile, "", 13.5)
    title:SetPoint("TOPLEFT", 76, -14)
    local state = Kit.Text(tile, "", 10.5, Kit.C.sub)
    state:SetPoint("LEFT", title, "RIGHT", 8, -0.5)
    local notes = Kit.Text(tile, "", 11, Kit.C.sub)
    notes:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -7)
    notes:SetPoint("RIGHT", -18, 0)
    notes:SetSpacing(2)
    notes:SetWordWrap(true)

    tile.toggle = Kit.Toggle(tile, function() SwitchAddon(tile.row, not tile.toggle.isOn) end, 16)
    tile.toggle:SetPoint("TOPRIGHT", -14, -14)

    -- Under the mouse the tile lifts: lighter, a brighter rim, and the icon grows a touch.
    tile._hot = 0
    local function Paint(v)
        local a, b = Kit.C.card, Kit.C.control
        local k = 0.5 * v
        box:SetFill(a[1] + (b[1] - a[1]) * k, a[2] + (b[2] - a[2]) * k, a[3] + (b[3] - a[3]) * k, 1)
        local r = Kit.C.cardRim
        box:SetRim(r[1] + (C.accent[1] - r[1]) * 0.7 * v, r[2] + (C.accent[2] - r[2]) * 0.7 * v,
                   r[3] + (C.accent[3] - r[3]) * 0.7 * v, 1)
        icon:SetSize(44 + 4 * v, 44 + 4 * v)
        glow:SetVertexColor(C.accent[1], C.accent[2], C.accent[3], tile.live and 0.13 + 0.25 * v or 0)
    end
    local function Hot(on) Kit.Tween(tile, "_hot", on and tile.live and 1 or 0, on and 0.14 or 0.22, Paint) end
    tile:SetScript("OnEnter", function(self) Hot(true); TileTip(self) end)
    tile:SetScript("OnLeave", function() Hot(false); GameTooltip:Hide() end)
    tile:SetScript("OnClick", function(self)
        if self.live then
            GameTooltip:Hide()
            NSU.OpenAddon(self.row.folder)
        end
    end)
    tile.toggle:SetScript("OnEnter", function(self)
        Hot(true)
        Kit.ShowTip(self, nil, (self.isOn and "Switch off " or "Switch on ") .. tile.row.title)
    end)
    tile.toggle:SetScript("OnLeave", function() Hot(false); GameTooltip:Hide() end)

    function tile:Set(row)
        self.row, self.kitLabel = row, row.title
        self.live = row.installed and row.loaded and true or false
        local waiting = pending[row.folder]
        icon:SetTexture(row.icon)
        icon:SetDesaturated(not self.live)
        icon:SetAlpha(self.live and 1 or row.installed and 0.6 or 0.35)
        title:SetText(row.title)
        title:SetTextColor(unpack(self.live and Kit.C.text or Kit.C.sub))
        notes:SetText(row.notes)
        notes:SetTextColor(unpack(self.live and Kit.C.sub or Kit.C.faint))
        if waiting then
            state:SetText(waiting == "on" and "On after a reload" or "Off after a reload")
            state:SetTextColor(unpack(C.gold))
        else
            state:SetText(row.comingSoon and "Coming soon" or not row.installed and ""
                          or not row.loaded and "Switched off" or row.version or "")
            state:SetTextColor(unpack(row.comingSoon and C.gold or Kit.C.sub))
        end
        self.toggle:SetShown(row.installed)
        local on = row.loaded
        if waiting then on = waiting == "on" end
        self.toggle:SetOn(on)
        Paint(self._hot)
    end
    return tile
end

local function RefreshTiles()
    local rows = NSU.Scan()
    local content = addonsPage.scroll.content
    local tileW = (addonsPage.width - TILE_GAP) / 2
    local y, col, group = 2, 0, nil
    for _, h in ipairs(headings) do h:Hide() end
    for i, row in ipairs(rows) do
        -- Scan puts what you have first, so the heading changes once at most.
        local g = row.installed and not row.comingSoon and 1 or 2
        if g ~= group then
            if group then y = y + (col > 0 and TILE_H + TILE_GAP or 0) + 12 end
            headings[g]:ClearAllPoints()
            headings[g]:SetPoint("TOPLEFT", 3, -y)
            headings[g]:Show()
            y, col, group = y + 21, 0, g
        end
        local tile = tiles[i] or BuildTile(content)
        tiles[i] = tile
        tile:ClearAllPoints()
        tile:SetPoint("TOPLEFT", col * (tileW + TILE_GAP), -y)
        tile:SetSize(tileW, TILE_H)
        tile:Set(row)
        tile:Show()
        col = col + 1
        if col == 2 then col, y = 0, y + TILE_H + TILE_GAP end
    end
    for i = #rows + 1, #tiles do tiles[i]:Hide() end
    content:SetHeight(y + (col > 0 and TILE_H + TILE_GAP or 0) + 14)
    addonsPage.scroll:UpdateBar()
    minimapToggle:SetOn(NSU.db.consolidate)
end

local function SetConsolidate(on)
    NSU.db.consolidate = on
    if NSU.ApplyConsolidation() then
        StaticPopup_Show("NUGSSUITE_RELOAD",
            "One of your addons is an older version that can only hide its button on load.")
    end
    NSU.RefreshHub()
end

local function BuildAddonsPage()
    addonsPage = window:Page({
        key = "addons", label = "Addons", icon = "grid", fill = true,
        subtitle = function()
            local have, all = NSU.CountInstalled()
            return have >= all and "You have the whole family. Click one to open it."
                or have .. " of " .. all .. " installed. Click one to open it."
        end,
    })
    local body = addonsPage.body
    headings = { Kit.Text(body, "Your addons", 12, Kit.C.sub), Kit.Text(body, "More from nugs", 12, Kit.C.sub) }

    -- Kept at the bottom, clear of the list, so the catalog can grow without pushing it
    -- out of the window.
    local bar = CreateFrame("Button", nil, body)
    bar.kitLabel = "One minimap button"
    bar:SetPoint("BOTTOMLEFT")
    bar:SetSize(addonsPage.width, 52)
    Kit.Panel(bar, 10, Kit.C.card, Kit.C.cardRim)
    local pin = Kit.Glyph(bar, "target", 18, C.accent)
    pin:SetPoint("LEFT", 18, 0)
    local name = Kit.Text(bar, "One minimap button", 12.5)
    name:SetPoint("TOPLEFT", 50, -11)
    local hint = Kit.Text(bar, "Hides the others and keeps this one. Right-click it for a menu of your addons.", 11, Kit.C.sub)
    hint:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -4)
    local function Flip() SetConsolidate(not NSU.db.consolidate) end
    minimapToggle = Kit.Toggle(bar, Flip)
    minimapToggle:SetPoint("RIGHT", -16, 0)
    bar:SetScript("OnClick", Flip)

    local scroll = Kit.Scroll(body, addonsPage.width)
    scroll:SetPoint("TOPLEFT")
    scroll:SetPoint("BOTTOMRIGHT", -14, 62)
    Kit.Fade(scroll, Kit.C.window)
    for _, h in ipairs(headings) do h:SetParent(scroll.content) end
    addonsPage.scroll = scroll
    addonsPage.onRefresh = RefreshTiles
end

--------------------------------------------------------------------------------
-- Characters page
--
-- The settings model, in one screen: every character has its own settings, and this is
-- where you copy them about.
--
-- Deliberately not a profile PICKER. A picker implies characters point at a shared thing,
-- and two characters sharing one means editing one edits both. Every control here makes a
-- one-time copy and then gets out of the way.
--------------------------------------------------------------------------------
local CHAR_H = 46

local function CopyFrom(char)
    local who = char.name or char.key
    StaticPopup_Show("NUGSSUITE_COPYFROM", who, nil, function()
        NSU.Profiles.TakeBackup()
        local copied, missing = NSU.CopyEverythingFrom(char.key)
        NSU.Print(("Copied %s's settings into %s."):format(who, Plural(copied, "addon")))
        -- Said out loud rather than swallowed: a skipped addon looks like a copy that
        -- did not work.
        if missing > 0 then
            NSU.Print(("%d had nothing stored for them and were left alone."):format(missing))
        end
        NSU.RefreshHub()
    end)
end

local function CharacterRow(holder, i)
    local row = CreateFrame("Frame", nil, holder)
    row:SetPoint("TOPLEFT", 0, -(i - 1) * CHAR_H)
    row:SetPoint("TOPRIGHT", 0, -(i - 1) * CHAR_H)
    row:SetHeight(CHAR_H - 6)
    local badge = CreateFrame("Frame", nil, row)
    badge:SetSize(34, 34)
    badge:SetPoint("LEFT")
    local box = Kit.Round(badge, 8, Kit.C.control)
    local letter = Kit.Text(badge, "", 15)
    letter:SetPoint("CENTER")
    local name = Kit.Text(row, "", 13)
    name:SetPoint("TOPLEFT", 46, -5)
    local sub = Kit.Text(row, "", 11, Kit.C.sub)
    sub:SetPoint("TOPLEFT", name, "BOTTOMLEFT", 0, -4)
    local copy = Kit.Button(row, "Use their settings", 140, 28, function() CopyFrom(row.char) end)
    copy:SetIcon("copy", 12)
    copy:SetPoint("RIGHT")
    local dot = Kit.Glyph(row, "disc", 7, C.accent)
    local here = Kit.Text(row, "Playing now", 11.5, C.accent)
    here:SetPoint("RIGHT", -4, 0)
    dot:SetPoint("RIGHT", here, "LEFT", -7, 0)

    function row:Set(char)
        self.char = char
        local cc = char.classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[char.classFile]
        local r, g, b = 0.82, 0.82, 0.82
        if cc then r, g, b = cc.r, cc.g, cc.b end
        local who = char.name or char.key
        box:SetColor(r * 0.22, g * 0.22, b * 0.22, 1)
        -- The first letter, whole: a name may start with one that takes several bytes.
        letter:SetText(who:match("^[%z\1-\127\194-\244][\128-\191]*") or "?")
        letter:SetTextColor(r, g, b)
        name:SetText(who)
        name:SetTextColor(r, g, b)
        local bits = {}
        if char.class then bits[1] = char.class end
        if char.realm and char.realm ~= "" then bits[#bits + 1] = char.realm end
        sub:SetText(table.concat(bits, ", "))
        copy:SetShown(not char.current)
        dot:SetShown(char.current)
        here:SetShown(char.current)
    end
    return row
end

local function BuildCharactersPage()
    local page = window:Page({
        key = "characters", label = "Characters", icon = "users",
        subtitle = "Each one keeps its own settings, so a change on one never reaches another.",
    })

    local card = page:Card("Your characters")
    local holder, rows, listRow = CreateFrame("Frame"), {}, nil
    holder.Refresh = function()
        local list = NSU.ProfileCharacters()
        for i, char in ipairs(list) do
            rows[i] = rows[i] or CharacterRow(holder, i)
            rows[i]:Set(char)
            rows[i]:Show()
        end
        for i = #list + 1, #rows do rows[i]:Hide() end
        listRow.controlH = math.max(1, #list) * CHAR_H - 6
        holder:SetHeight(listRow.controlH)
    end
    listRow = card:Custom(holder, CHAR_H - 6)
    card:Note("Log in on another character and it appears here, starting from this one's settings.",
        function() return #NSU.ProfileCharacters() <= 1 end)

    card = page:Card("Use this character's setup elsewhere")
    card:Button({
        label = "On every other character", desc = "Replaces their settings in every nugs addon, once.",
        button = "Copy to all", icon = "users",
        grey = function() return #NSU.ProfileCharacters() <= 1 end,
        func = function()
            StaticPopup_Show("NUGSSUITE_COPYALL", nil, nil, function()
                local addons, characters = NSU.CopyEverythingToAll()
                NSU.Print(("Copied this character's settings across %s to %s.")
                    :format(Plural(addons, "addon"), Plural(characters, "other character")))
                NSU.RefreshHub()
            end)
        end,
    })
    card:Button({
        label = "On new characters", desc = "Characters you have not logged in on yet will start from it.",
        button = "Save as starting point", icon = "star",
        func = function()
            local addons = NSU.ProfileAddons()
            for _, addon in ipairs(addons) do addon.profile:SaveTemplate() end
            NSU.Print(("Saved this character's settings as the starting point for new characters, across %s.")
                :format(Plural(#addons, "addon")))
        end,
    })
    card:Note("Each is a one-time copy, not a link. They go their own way from there.")
end

--------------------------------------------------------------------------------
-- Profiles page
--------------------------------------------------------------------------------
local leftOut = {}        -- addons un-ticked for the next string
local exportArea, importArea, importState

local function IsLoaded(folder)
    return C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded(folder) and true or false
end

-- One addon to put in the string, or to leave out of it.
local CHIP_H, CHIP_GAP = 34, 8
local function Chip(holder, entry, w)
    local chip = CreateFrame("Button", nil, holder)
    chip.kitLabel = entry.title
    chip:SetSize(w, CHIP_H)
    local box = Kit.Panel(chip, 7, Kit.C.well, Kit.C.cardRim)
    local icon = chip:CreateTexture(nil, "ARTWORK")
    icon:SetSize(20, 20)
    icon:SetPoint("LEFT", 9, 0)
    icon:SetTexture(entry.icon)
    local name = Kit.Text(chip, (entry.title:gsub("^nugs", "")), 12)
    name:SetPoint("LEFT", 37, 0)
    name:SetPoint("RIGHT", -26, 0)
    name:SetWordWrap(false)
    local tick = Kit.Glyph(chip, "check", 11, C.accent)
    tick:SetPoint("RIGHT", -10, 0)
    function chip:Refresh()
        self.there = IsLoaded(entry.folder)
        self.selected = self.there and not leftOut[entry.folder]
        box:SetFill(unpack(self.selected and Kit.C.control or Kit.C.well))
        box:SetRim(unpack(self.over and self.there and C.accent or self.selected and Kit.C.rim or Kit.C.cardRim))
        name:SetTextColor(unpack(self.selected and Kit.C.text or Kit.C.sub))
        icon:SetDesaturated(not self.selected)
        tick:SetShown(self.selected)
        self:SetAlpha(self.there and 1 or 0.4)
    end
    chip:SetScript("OnClick", function(self)
        if not self.there then return end
        leftOut[entry.folder] = not leftOut[entry.folder] or nil
        self:Refresh()
    end)
    chip:SetScript("OnEnter", function(self)
        self.over = true
        self:Refresh()
        if not self.there then Kit.ShowTip(self, entry.title, "Not running, so it has no settings to share.") end
    end)
    chip:SetScript("OnLeave", function(self) self.over = false; self:Refresh(); GameTooltip:Hide() end)
    return chip
end

local function MakeString()
    local folders = {}
    for _, entry in ipairs(NSU.catalog) do
        if not entry.comingSoon and IsLoaded(entry.folder) and not leftOut[entry.folder] then
            folders[entry.folder] = true
        end
    end
    local text, err = NSU.Profiles.Export(folders, NSU.db.includeChar)
    if not text then
        exportArea:SetContent("")
        NSU.Print(err or "nothing to export")
        return
    end
    exportArea:SetContent(text)
    exportArea.edit:SetFocus()
    exportArea.edit:HighlightText()
end

-- What the pasted string would do, said before anything is touched.
local function CheckString()
    pendingImport, importState = nil, nil
    local text = importArea:GetContent()
    if text:match("%S") then
        local info, err = NSU.Profiles.Inspect(text)
        if not info then
            importState = { problem = (tostring(err):gsub("^%l", string.upper)) .. "." }
        elseif info.applicable == 0 then
            importState = { problem = "That string is for addons you do not have installed and switched on." }
        else
            local names, skipped = {}, {}
            for _, row in ipairs(info.rows) do
                local list = row.installed and names or skipped
                list[#list + 1] = row.title
            end
            pendingImport = info
            importState = { text = (info.by and "From |cffe6ebf2" .. info.by .. "|r. " or "")
                .. "Will replace your settings in |cff8cd2ff" .. table.concat(names, "|r, |cff8cd2ff") .. "|r."
                .. (#skipped > 0 and " Not running here, so left out: " .. table.concat(skipped, ", ") .. "." or "") }
        end
    end
    window:Refresh()
end

local function BuildProfilesPage()
    local page = window:Page({
        key = "profiles", label = "Profiles", icon = "share",
        subtitle = "Your settings as one string, to hand to somebody or keep safe.",
    })
    local inner = page.width - 32

    local card = page:Card("Share your setup")
    local holder, chips = CreateFrame("Frame"), {}
    local COLS = 4
    local w = (inner - CHIP_GAP * (COLS - 1)) / COLS
    for _, entry in ipairs(NSU.catalog) do
        if not entry.comingSoon then
            local n = #chips
            local chip = Chip(holder, entry, w)
            chip:SetPoint("TOPLEFT", (n % COLS) * (w + CHIP_GAP), -math.floor(n / COLS) * (CHIP_H + CHIP_GAP))
            chips[n + 1] = chip
        end
    end
    holder.Refresh = function() for _, chip in ipairs(chips) do chip:Refresh() end end
    card:Custom(holder, math.ceil(#chips / COLS) * (CHIP_H + CHIP_GAP) - CHIP_GAP, { label = "Which addons" })
    card:Switch({
        label = "Include per-character settings",
        desc = "Such as your list of tracked cooldowns. Off, only the look and layout go along.",
        get = function() return NSU.db.includeChar end,
        set = function(v) NSU.db.includeChar = v end,
    })
    exportArea = card:TextArea({ height = 78, readOnly = true, placeholder = "It appears here.", label = "Your string" }).area
    card:Buttons({ { label = "Create string", icon = "share", kind = "primary", func = MakeString },
                   tight = true })
    card:Note("Only what you changed from the defaults goes in. Press Ctrl+C to copy it once it appears.")

    card = page:Card("Use somebody else's")
    -- Checked a moment after the text stops changing: a long paste can arrive in pieces.
    local change = 0
    importArea = card:TextArea({ height = 78, placeholder = "Paste it here.", label = "The string you were given",
        live = function()
            change = change + 1
            local mine = change
            pendingImport = nil
            C_Timer.After(0.3, function() if mine == change then CheckString() end end)
        end }).area
    card:Note(function() return importState and (importState.text or "|cfff56b66" .. importState.problem .. "|r") or "" end,
        function() return importState ~= nil end)
    card:Buttons({
        { label = "Import and reload", icon = "import", kind = "primary",
          grey = function() return not pendingImport end,
          func = function() if pendingImport then StaticPopup_Show("NUGSSUITE_IMPORT") end end },
        tight = true,
    })

    card = page:Card("Changed your mind?")
    card:Button({
        label = "Undo the last change",
        desc = "Puts back what this character had before the last import or copy.",
        button = "Undo", icon = "revert",
        grey = function() return not NSU.db.backup end,
        func = function() if NSU.db.backup then StaticPopup_Show("NUGSSUITE_UNDO") end end,
    })
end

--------------------------------------------------------------------------------
-- About page
--------------------------------------------------------------------------------
-- The logo is a BLP because WoW will not load a PNG from an addon folder. It is
-- generated from nugsSuite-art/nugs.png by that folder's logo.js, resampled to 256
-- (a power of two, which the source is not) with the flat black backdrop keyed out
-- so the mark's glow fades into the panel instead of sitting on a black square.
local LOGO = "Interface\\AddOns\\nugsSuite\\logo"

local function BuildAboutPage()
    local page = window:Page({
        key = "about", label = "About", icon = "info",
        subtitle = "What this is, and who makes it.",
    })
    local inner = page.width - 32

    local card = page:Card()
    local hero = CreateFrame("Frame")
    local halo = Kit.Glyph(hero, "glow", 300, { C.accent[1], C.accent[2], C.accent[3], 0.16 }, "BORDER")
    local logo = hero:CreateTexture(nil, "ARTWORK")
    logo:SetSize(168, 168)
    logo:SetPoint("LEFT", 4, 0)
    logo:SetTexture(LOGO)
    halo:SetPoint("CENTER", logo)
    halo:SetSize(216, 190)
    local tagline = Kit.Text(hero, "Addons. Elevated.", 21)
    tagline:SetPoint("TOPLEFT", 200, -24)
    local blurb = Kit.Text(hero,
        "One button for every nugs addon. It opens any of them, shows what you have installed, and " ..
        "carries all of their settings between characters or to somebody else.\n\n" ..
        "Every addon stands on its own. The suite only ties them together.", 12, Kit.C.sub)
    blurb:SetPoint("TOPLEFT", tagline, "BOTTOMLEFT", 0, -12)
    blurb:SetWidth(inner - 200)
    blurb:SetSpacing(4)
    blurb:SetWordWrap(true)
    card:Custom(hero, 172)

    card = page:Card("From nugs")
    local letter = CreateFrame("Frame")
    local words = Kit.Text(letter,
        "I am a 22 year WoW veteran, retail almost exclusively, with a real love and " ..
        "passion for the game. I have been a fan of addons since the early days and " ..
        "have watched great ones come and go - some because the developer stopped, " ..
        "others because Blizzard's design closed the door on them. Either way, they " ..
        "have always felt like a core necessity to the game.\n\n" ..
        "Some of them still miss something, though. A finesse. A quality finish. The " ..
        "sense that you understand every decision you are making while you use it. " ..
        "These are built the way I would want them built: limited to no dependencies, " ..
        "a consistent look, and each window doing its job.\n\n" ..
        "It is not that similar addons do not exist. Maybe they just were not for me. " ..
        "I hope you enjoy the suite, and whichever of the addons you have chosen to use.",
        12, Kit.C.text)
    words:SetPoint("TOPLEFT")
    words:SetWidth(inner)
    words:SetSpacing(4)
    words:SetWordWrap(true)
    local letterRow
    letter.Refresh = function()
        letterRow.controlH = math.ceil(words:GetStringHeight() or 200) + 4
        letter:SetHeight(letterRow.controlH)
    end
    letterRow = card:Custom(letter, 200)

    card = page:Card("Say hello")
    card:Note("CurseForge   |cff8cd2ffnugsxD|r          Discord   |cff8cd2ffnug.s|r")
    card:Note("nugsSuite " .. NSU.version .. ". (c) 2026 nugs. All Rights Reserved.")
end

--------------------------------------------------------------------------------
-- Window
--------------------------------------------------------------------------------
local function BuildWindow()
    window = Kit.Window({
        name = "nugsSuiteHub", title = "nugsSuite", version = NSU.version,
        icon = "Interface\\AddOns\\nugsSuite\\icon",
        width = WIDTH, height = HEIGHT,
    })
    BuildAddonsPage()
    BuildCharactersPage()
    BuildProfilesPage()
    BuildAboutPage()

    window:Signature("/nugs help")
    -- There while something switched on or off is waiting for it.
    local reload = window:FootButton("Reload to finish", "revert", function() ReloadUI() end, "primary")
    window.onRefresh[#window.onRefresh + 1] = function() reload:SetShown(next(pending) ~= nil) end
    window:Open("addons")
end

function NSU.RefreshHub()
    if window then window:Refresh() end
end

-- Closes when a fight starts, like the settings of every addon it opens, and does not
-- come back on its own.
local combatWatch = CreateFrame("Frame")
combatWatch:RegisterEvent("PLAYER_REGEN_DISABLED")
combatWatch:SetScript("OnEvent", function()
    if window and window:IsShown() then window:Hide() end
end)

function NSU.ToggleHub(tab)
    if not window then BuildWindow() end
    if window:IsShown() then
        if tab and window.at ~= tab then window:Open(tab) else window:Hide() end
        return
    end
    -- One introduction, then never again: a launcher that opens on its own about page
    -- every time costs a click on the thing people opened it for.
    if not tab and not NSU.db.seenAbout then
        NSU.db.seenAbout = true
        tab = "about"
    end
    window:Show()
    window:Open(tab or window.at)
end

-- An entry in the game's own settings list, so the addon can be found there.
function NSU.InitOptions()
    Kit.GameSettings("nugsSuite", "One button for every nugs addon.", "/nugs", function() NSU.ToggleHub() end)
end
