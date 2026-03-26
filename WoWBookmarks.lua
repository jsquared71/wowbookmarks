----------------------------------------------------------------------
-- WoWBookmarks - Bookmark NPC and player locations
----------------------------------------------------------------------
local addonName, ns = ...

-- Defaults
local DEFAULT_PROFILE = { bookmarks = {} }
local DEFAULT_DB = { profiles = { Default = CopyTable(DEFAULT_PROFILE) }, minimapPos = 220 }
local DEFAULT_CHAR_DB = { activeProfile = "Default" }

----------------------------------------------------------------------
-- Saved-variable init
----------------------------------------------------------------------
local frame = CreateFrame("Frame")
frame:RegisterEvent("ADDON_LOADED")
frame:SetScript("OnEvent", function(self, event, arg1)
    if arg1 == addonName then
        -- Global DB
        if not WoWBookmarksDB then
            WoWBookmarksDB = CopyTable(DEFAULT_DB)
        end
        if not WoWBookmarksDB.profiles then
            -- Migration from old flat format
            WoWBookmarksDB.profiles = {}
            if WoWBookmarksDB.bookmarks then
                WoWBookmarksDB.profiles["Default"] = { bookmarks = WoWBookmarksDB.bookmarks }
                WoWBookmarksDB.bookmarks = nil
            else
                WoWBookmarksDB.profiles["Default"] = CopyTable(DEFAULT_PROFILE)
            end
        end
        if not WoWBookmarksDB.minimapPos then
            WoWBookmarksDB.minimapPos = 220
        end

        -- Per-character DB
        if not WoWBookmarksCharDB then
            WoWBookmarksCharDB = CopyTable(DEFAULT_CHAR_DB)
        end
        if not WoWBookmarksCharDB.activeProfile then
            WoWBookmarksCharDB.activeProfile = "Default"
        end
        -- Ensure the active profile exists
        if not WoWBookmarksDB.profiles[WoWBookmarksCharDB.activeProfile] then
            WoWBookmarksCharDB.activeProfile = "Default"
            if not WoWBookmarksDB.profiles["Default"] then
                WoWBookmarksDB.profiles["Default"] = CopyTable(DEFAULT_PROFILE)
            end
        end

        ns.db = WoWBookmarksDB
        ns.charDb = WoWBookmarksCharDB
        ns:InitUI()
        ns:InitMinimapButton()
        ns:RefreshList()
        self:UnregisterEvent("ADDON_LOADED")
    end
end)

----------------------------------------------------------------------
-- Profile helpers
----------------------------------------------------------------------
function ns:GetActiveProfileName()
    return self.charDb.activeProfile or "Default"
end

function ns:GetActiveProfile()
    local name = self:GetActiveProfileName()
    return self.db.profiles[name]
end

function ns:GetBookmarks()
    local profile = self:GetActiveProfile()
    return profile and profile.bookmarks or {}
end

function ns:SetActiveProfile(name)
    if self.db.profiles[name] then
        self.charDb.activeProfile = name
        self:RefreshList()
        self:RefreshProfileList()
        self:UpdateProfileLabel()
        print("|cff00ccffWoWBookmarks:|r Switched to profile: " .. name)
    end
end

function ns:CreateProfile(name)
    if not name or name == "" then return false, "Name is empty." end
    if self.db.profiles[name] then return false, "Profile already exists." end
    self.db.profiles[name] = CopyTable(DEFAULT_PROFILE)
    self:RefreshProfileList()
    print("|cff00ccffWoWBookmarks:|r Created profile: " .. name)
    return true
end

function ns:CopyProfile(srcName, dstName)
    if not dstName or dstName == "" then return false, "Name is empty." end
    if not self.db.profiles[srcName] then return false, "Source profile not found." end
    if self.db.profiles[dstName] then return false, "Destination profile already exists." end
    local src = self.db.profiles[srcName]
    local copy = { bookmarks = {} }
    for _, bm in ipairs(src.bookmarks) do
        table.insert(copy.bookmarks, CopyTable(bm))
    end
    self.db.profiles[dstName] = copy
    self:RefreshProfileList()
    print("|cff00ccffWoWBookmarks:|r Copied profile " .. srcName .. " -> " .. dstName)
    return true
end

function ns:DeleteProfile(name)
    if name == "Default" then return false, "Cannot delete the Default profile." end
    if not self.db.profiles[name] then return false, "Profile not found." end
    self.db.profiles[name] = nil
    -- If the active profile was deleted, switch to Default
    if self:GetActiveProfileName() == name then
        self.charDb.activeProfile = "Default"
        if not self.db.profiles["Default"] then
            self.db.profiles["Default"] = CopyTable(DEFAULT_PROFILE)
        end
        self:RefreshList()
        self:UpdateProfileLabel()
    end
    self:RefreshProfileList()
    print("|cff00ccffWoWBookmarks:|r Deleted profile: " .. name)
    return true
end

function ns:RenameProfile(oldName, newName)
    if not newName or newName == "" then return false, "Name is empty." end
    if oldName == newName then return false, "Same name." end
    if self.db.profiles[newName] then return false, "A profile with that name already exists." end
    if not self.db.profiles[oldName] then return false, "Profile not found." end
    self.db.profiles[newName] = self.db.profiles[oldName]
    self.db.profiles[oldName] = nil
    -- Update any characters using the old name
    if self:GetActiveProfileName() == oldName then
        self.charDb.activeProfile = newName
        self:UpdateProfileLabel()
    end
    self:RefreshProfileList()
    print("|cff00ccffWoWBookmarks:|r Renamed profile: " .. oldName .. " -> " .. newName)
    return true
end

function ns:GetSortedProfileNames()
    local names = {}
    for name in pairs(self.db.profiles) do
        table.insert(names, name)
    end
    table.sort(names, function(a, b)
        if a == "Default" then return true end
        if b == "Default" then return false end
        return a:lower() < b:lower()
    end)
    return names
end

----------------------------------------------------------------------
-- Helpers
----------------------------------------------------------------------
local function GetPlayerPosition()
    local mapID = C_Map.GetBestMapForUnit("player")
    if not mapID then return nil end
    local pos = C_Map.GetPlayerMapPosition(mapID, "player")
    if not pos then return nil end
    local x, y = pos:GetXY()
    local info = C_Map.GetMapInfo(mapID)
    local zone = info and info.name or "Unknown"
    return mapID, x, y, zone
end

local function FormatCoord(val)
    return string.format("%.1f", val * 100)
end

----------------------------------------------------------------------
-- Map pin
----------------------------------------------------------------------
function ns:SetMapPin(bm)
    if not bm then return end
    C_Map.ClearUserWaypoint()
    local uiMapPoint = UiMapPoint.CreateFromCoordinates(bm.mapID, bm.x, bm.y)
    C_Map.SetUserWaypoint(uiMapPoint)
    C_SuperTrack.SetSuperTrackedUserWaypoint(true)
    print("|cff00ccffWoWBookmarks:|r Map pin set for: " .. (bm.label or "Bookmark"))
end

----------------------------------------------------------------------
-- Core bookmark operations
----------------------------------------------------------------------
function ns:AddBookmark(label, mapID, x, y, zone, btype)
    local profile = self:GetActiveProfile()
    if not profile then return end
    table.insert(profile.bookmarks, {
        label = label,
        mapID = mapID,
        x = x,
        y = y,
        zone = zone,
        type = btype or "player",
    })
    self:RefreshList()
    print("|cff00ccffWoWBookmarks:|r Saved bookmark: " .. label)
end

function ns:DeleteBookmark(index)
    local profile = self:GetActiveProfile()
    if not profile then return end
    local bm = profile.bookmarks[index]
    if bm then
        print("|cff00ccffWoWBookmarks:|r Deleted bookmark: " .. bm.label)
        table.remove(profile.bookmarks, index)
        self:RefreshList()
    end
end

function ns:RenameBookmark(index, newLabel)
    local profile = self:GetActiveProfile()
    if not profile then return end
    local bm = profile.bookmarks[index]
    if bm and newLabel and newLabel ~= "" then
        local old = bm.label
        bm.label = newLabel
        self:RefreshList()
        print("|cff00ccffWoWBookmarks:|r Renamed bookmark: " .. old .. " -> " .. newLabel)
    end
end

----------------------------------------------------------------------
-- Label prompt (custom dialog)
----------------------------------------------------------------------
local function CreateLabelDialog()
    local d = CreateFrame("Frame", "WoWBookmarksLabelDialog", UIParent, "BackdropTemplate")
    d:SetSize(320, 140)
    d:SetPoint("CENTER", 0, 100)
    d:SetFrameStrata("DIALOG")
    d:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    d:SetBackdropColor(0, 0, 0, 1)
    d:EnableMouse(true)
    d:SetMovable(true)
    d:RegisterForDrag("LeftButton")
    d:SetScript("OnDragStart", d.StartMoving)
    d:SetScript("OnDragStop", d.StopMovingOrSizing)
    d:SetClampedToScreen(true)

    local title = d:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -16)
    title:SetText("Enter a label for this bookmark:")

    local editBox = CreateFrame("EditBox", "WoWBookmarksLabelEditBox", d, "InputBoxTemplate")
    editBox:SetSize(260, 22)
    editBox:SetPoint("TOP", title, "BOTTOM", 0, -12)
    editBox:SetAutoFocus(true)
    editBox:SetFontObject("ChatFontNormal")

    local saveBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    saveBtn:SetSize(100, 22)
    saveBtn:SetPoint("BOTTOMRIGHT", d, "BOTTOM", -4, 14)
    saveBtn:SetText("Save")

    local cancelBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    cancelBtn:SetSize(100, 22)
    cancelBtn:SetPoint("BOTTOMLEFT", d, "BOTTOM", 4, 14)
    cancelBtn:SetText("Cancel")

    d.title = title

    local function DoSave()
        local text = editBox:GetText() or ""
        if ns.editingIndex then
            local idx = ns.editingIndex
            local label = (text ~= "") and text or (ns.pending and ns.pending.defaultLabel or "Bookmark")
            ns:RenameBookmark(idx, label)
            ns.editingIndex = nil
            ns.pending = nil
        elseif ns.pending then
            local p = ns.pending
            local label = (text ~= "") and text or p.defaultLabel
            ns:AddBookmark(label, p.mapID, p.x, p.y, p.zone, p.btype)
            ns.pending = nil
        end
        d:Hide()
    end

    local function DoCancel()
        ns.pending = nil
        ns.editingIndex = nil
        d:Hide()
    end

    saveBtn:SetScript("OnClick", DoSave)
    cancelBtn:SetScript("OnClick", DoCancel)
    editBox:SetScript("OnEnterPressed", DoSave)
    editBox:SetScript("OnEscapePressed", DoCancel)

    d.editBox = editBox
    d:Hide()
    return d
end

local function PromptLabel(defaultLabel, mapID, x, y, zone, btype)
    ns.pending = {
        defaultLabel = defaultLabel,
        mapID = mapID,
        x = x,
        y = y,
        zone = zone,
        btype = btype,
    }
    if not ns.labelDialog then
        ns.labelDialog = CreateLabelDialog()
    end
    ns.editingIndex = nil
    ns.labelDialog.title:SetText("Enter a label for this bookmark:")
    ns.labelDialog.editBox:SetText(defaultLabel or "")
    ns.labelDialog.editBox:HighlightText()
    ns.labelDialog:Show()
    ns.labelDialog.editBox:SetFocus()
end

local function PromptEdit(index)
    local profile = ns:GetActiveProfile()
    if not profile then return end
    local bm = profile.bookmarks[index]
    if not bm then return end
    if not ns.labelDialog then
        ns.labelDialog = CreateLabelDialog()
    end
    ns.editingIndex = index
    ns.pending = { defaultLabel = bm.label }
    ns.labelDialog.title:SetText("Edit bookmark label:")
    ns.labelDialog.editBox:SetText(bm.label or "")
    ns.labelDialog.editBox:HighlightText()
    ns.labelDialog:Show()
    ns.labelDialog.editBox:SetFocus()
end

----------------------------------------------------------------------
-- Generic text input dialog (reusable for profiles)
----------------------------------------------------------------------
local function CreateTextInputDialog()
    local d = CreateFrame("Frame", "WoWBookmarksTextDialog", UIParent, "BackdropTemplate")
    d:SetSize(320, 140)
    d:SetPoint("CENTER", 0, 100)
    d:SetFrameStrata("DIALOG")
    d:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    d:SetBackdropColor(0, 0, 0, 1)
    d:EnableMouse(true)
    d:SetMovable(true)
    d:RegisterForDrag("LeftButton")
    d:SetScript("OnDragStart", d.StartMoving)
    d:SetScript("OnDragStop", d.StopMovingOrSizing)
    d:SetClampedToScreen(true)

    local title = d:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -16)
    d.title = title

    local editBox = CreateFrame("EditBox", "WoWBookmarksTextEditBox", d, "InputBoxTemplate")
    editBox:SetSize(260, 22)
    editBox:SetPoint("TOP", title, "BOTTOM", 0, -12)
    editBox:SetAutoFocus(true)
    editBox:SetFontObject("ChatFontNormal")

    local okBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    okBtn:SetSize(100, 22)
    okBtn:SetPoint("BOTTOMRIGHT", d, "BOTTOM", -4, 14)
    okBtn:SetText("OK")

    local cancelBtn = CreateFrame("Button", nil, d, "UIPanelButtonTemplate")
    cancelBtn:SetSize(100, 22)
    cancelBtn:SetPoint("BOTTOMLEFT", d, "BOTTOM", 4, 14)
    cancelBtn:SetText("Cancel")

    local function DoCancel()
        d.callback = nil
        d:Hide()
    end

    local function DoOK()
        local text = editBox:GetText() or ""
        if d.callback then
            d.callback(text)
        end
        d.callback = nil
        d:Hide()
    end

    okBtn:SetScript("OnClick", DoOK)
    cancelBtn:SetScript("OnClick", DoCancel)
    editBox:SetScript("OnEnterPressed", DoOK)
    editBox:SetScript("OnEscapePressed", DoCancel)

    d.editBox = editBox
    d:Hide()
    return d
end

local function ShowTextInput(titleText, defaultText, callback)
    if not ns.textDialog then
        ns.textDialog = CreateTextInputDialog()
    end
    ns.textDialog.title:SetText(titleText)
    ns.textDialog.editBox:SetText(defaultText or "")
    ns.textDialog.editBox:HighlightText()
    ns.textDialog.callback = callback
    ns.textDialog:Show()
    ns.textDialog.editBox:SetFocus()
end

----------------------------------------------------------------------
-- Bookmark Target (NPC)
----------------------------------------------------------------------
function ns:BookmarkTarget()
    if not UnitExists("target") then
        print("|cff00ccffWoWBookmarks:|r No target selected.")
        return
    end
    local name = UnitName("target")
    local mapID, x, y, zone = GetPlayerPosition()
    if not mapID then
        print("|cff00ccffWoWBookmarks:|r Cannot determine position.")
        return
    end
    PromptLabel(name or "Unknown NPC", mapID, x, y, zone, "npc")
end

----------------------------------------------------------------------
-- Bookmark Player Location
----------------------------------------------------------------------
function ns:BookmarkPlayer(defaultLabel)
    local mapID, x, y, zone = GetPlayerPosition()
    if not mapID then
        print("|cff00ccffWoWBookmarks:|r Cannot determine position.")
        return
    end
    PromptLabel(defaultLabel or zone, mapID, x, y, zone, "player")
end

----------------------------------------------------------------------
-- TomTom import:  /way x y label  OR  /way mapID x y label
----------------------------------------------------------------------
function ns:ImportTomTom(input)
    if not input or input == "" then
        print("|cff00ccffWoWBookmarks:|r Usage: /wbm way <x> <y> [label]  or  /wbm way <mapID> <x> <y> [label]")
        return
    end

    local mapID, x, y, label = input:match("^(%d+)%s+([%d%.]+)%s+([%d%.]+)%s*(.*)")
    if mapID then
        mapID = tonumber(mapID)
        x = tonumber(x)
        y = tonumber(y)
        if mapID and x and y then
            if x > 1 then x = x / 100 end
            if y > 1 then y = y / 100 end
            local info = C_Map.GetMapInfo(mapID)
            local zone = info and info.name or "Unknown"
            label = (label and label ~= "") and label or zone
            PromptLabel(label, mapID, x, y, zone, "tomtom")
            return
        end
    end

    x, y, label = input:match("^([%d%.]+)%s+([%d%.]+)%s*(.*)")
    if x and y then
        x = tonumber(x)
        y = tonumber(y)
        if x and y then
            if x > 1 then x = x / 100 end
            if y > 1 then y = y / 100 end
            local currentMapID = C_Map.GetBestMapForUnit("player")
            if not currentMapID then
                print("|cff00ccffWoWBookmarks:|r Cannot determine current map.")
                return
            end
            local info = C_Map.GetMapInfo(currentMapID)
            local zone = info and info.name or "Unknown"
            label = (label and label ~= "") and label or zone
            PromptLabel(label, currentMapID, x, y, zone, "tomtom")
            return
        end
    end

    print("|cff00ccffWoWBookmarks:|r Could not parse TomTom command. Use: /wbm way <x> <y> [label]")
end

----------------------------------------------------------------------
-- Slash commands
----------------------------------------------------------------------
SLASH_WOWBOOKMARKS1 = "/wbm"
SLASH_WOWBOOKMARKS2 = "/wowbookmarks"
SlashCmdList["WOWBOOKMARKS"] = function(msg)
    local cmd, rest = msg:match("^(%S+)%s*(.*)")
    if not cmd then
        if ns.mainFrame then
            if ns.mainFrame:IsShown() then
                ns.mainFrame:Hide()
            else
                ns.mainFrame:Show()
            end
        end
        return
    end
    cmd = cmd:lower()
    if cmd == "npc" or cmd == "target" then
        ns:BookmarkTarget()
    elseif cmd == "save" or cmd == "loc" or cmd == "here" then
        ns:BookmarkPlayer(rest ~= "" and rest or nil)
    elseif cmd == "way" or cmd == "tomtom" then
        ns:ImportTomTom(rest)
    elseif cmd == "delete" or cmd == "remove" then
        local idx = tonumber(rest)
        if idx then
            ns:DeleteBookmark(idx)
        else
            print("|cff00ccffWoWBookmarks:|r Usage: /wbm delete <number>")
        end
    elseif cmd == "profile" then
        local sub, arg = rest:match("^(%S+)%s*(.*)")
        if sub then
            sub = sub:lower()
            if sub == "list" then
                print("|cff00ccffWoWBookmarks profiles:|r")
                for _, name in ipairs(ns:GetSortedProfileNames()) do
                    local active = (name == ns:GetActiveProfileName()) and " |cff00ff00(active)|r" or ""
                    print("  " .. name .. active)
                end
            elseif sub == "use" or sub == "switch" then
                ns:SetActiveProfile(arg)
            elseif sub == "create" or sub == "new" then
                local ok, err = ns:CreateProfile(arg)
                if not ok then print("|cff00ccffWoWBookmarks:|r " .. err) end
            elseif sub == "delete" then
                local ok, err = ns:DeleteProfile(arg)
                if not ok then print("|cff00ccffWoWBookmarks:|r " .. err) end
            else
                print("|cff00ccffWoWBookmarks:|r Unknown profile command.")
            end
        else
            print("|cff00ccffWoWBookmarks:|r /wbm profile list|use|create|delete <name>")
        end
    elseif cmd == "help" then
        print("|cff00ccffWoWBookmarks commands:|r")
        print("  /wbm - Toggle the bookmark window")
        print("  /wbm npc - Bookmark your target's location")
        print("  /wbm save [label] - Bookmark your current location")
        print("  /wbm way <x> <y> [label] - Import TomTom waypoint")
        print("  /wbm way <mapID> <x> <y> [label] - Import with map ID")
        print("  /wbm delete <#> - Delete bookmark by number")
        print("  /wbm profile list - List all profiles")
        print("  /wbm profile use <name> - Switch profile")
        print("  /wbm profile create <name> - Create new profile")
        print("  /wbm profile delete <name> - Delete a profile")
    else
        print("|cff00ccffWoWBookmarks:|r Unknown command. Type /wbm help")
    end
end

----------------------------------------------------------------------
-- UI Constants
----------------------------------------------------------------------
local FRAME_WIDTH = 420
local FRAME_HEIGHT = 480
local ROW_HEIGHT = 28
local VISIBLE_ROWS = 10
local BUTTON_HEIGHT = 22
local PROFILE_ROW_HEIGHT = 28
local PROFILE_VISIBLE_ROWS = 10

----------------------------------------------------------------------
-- Tab helper (custom, no Blizzard tab templates)
----------------------------------------------------------------------
local function CreateTab(parent, id, text, onClick)
    local tab = CreateFrame("Button", "WoWBookmarksTab" .. id, parent, "BackdropTemplate")
    tab:SetSize(90, 26)
    tab:SetID(id)

    tab:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        tile = true, tileSize = 16, edgeSize = 12,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })

    local label = tab:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    label:SetPoint("CENTER", 0, 1)
    label:SetText(text)
    tab.label = label

    tab:SetScript("OnClick", function(self)
        onClick(self:GetID())
    end)

    function tab:SetSelected(selected)
        if selected then
            tab:SetBackdropColor(0.15, 0.15, 0.15, 1)
            tab:SetBackdropBorderColor(0.6, 0.6, 0.6, 1)
            tab.label:SetFontObject("GameFontNormal")
        else
            tab:SetBackdropColor(0.05, 0.05, 0.05, 0.8)
            tab:SetBackdropBorderColor(0.3, 0.3, 0.3, 1)
            tab.label:SetFontObject("GameFontNormalSmall")
        end
    end

    return tab
end

----------------------------------------------------------------------
-- Main Frame
----------------------------------------------------------------------
function ns:InitUI()
    if self.mainFrame then return end

    local f = CreateFrame("Frame", "WoWBookmarksFrame", UIParent, "BackdropTemplate")
    f:SetSize(FRAME_WIDTH, FRAME_HEIGHT)
    f:SetPoint("CENTER")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:SetClampedToScreen(true)
    f:SetFrameStrata("MEDIUM")
    f:SetBackdrop({
        bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
        edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
        tile = true, tileSize = 32, edgeSize = 32,
        insets = { left = 11, right = 12, top = 12, bottom = 11 },
    })
    f:SetBackdropColor(0, 0, 0, 1)

    -- Title bar
    local titleRegion = f:CreateTexture(nil, "ARTWORK")
    titleRegion:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header")
    titleRegion:SetSize(256, 64)
    titleRegion:SetPoint("TOP", 0, 12)

    local titleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    titleText:SetPoint("TOP", 0, 4)
    titleText:SetText("WoWBookmarks")

    -- Close button
    local closeBtn = CreateFrame("Button", nil, f, "UIPanelCloseButton")
    closeBtn:SetPoint("TOPRIGHT", -5, -5)

    -- Minimize button
    local minBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
    minBtn:SetSize(22, 22)
    minBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)
    minBtn:SetText("\226\128\147")
    minBtn:SetNormalFontObject("GameFontNormalSmall")
    minBtn:SetScript("OnClick", function() f:Hide() end)
    minBtn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOP")
        GameTooltip:SetText("Minimize to minimap button")
        GameTooltip:Show()
    end)
    minBtn:SetScript("OnLeave", GameTooltip_Hide)

    ----------------------------------------------------------------
    -- Active profile label (shown next to tabs)
    ----------------------------------------------------------------
    local profileLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    profileLabel:SetPoint("TOPRIGHT", f, "TOPRIGHT", -40, -44)
    profileLabel:SetJustifyH("RIGHT")
    profileLabel:SetTextColor(0.5, 0.8, 1)
    self.profileLabel = profileLabel

    ----------------------------------------------------------------
    -- TAB SYSTEM
    ----------------------------------------------------------------
    local bookmarksTab = CreateTab(f, 1, "Bookmarks", function(id) ns:ShowTab(id) end)
    bookmarksTab:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -36)

    local profilesTab = CreateTab(f, 2, "Profiles", function(id) ns:ShowTab(id) end)
    profilesTab:SetPoint("LEFT", bookmarksTab, "RIGHT", 4, 0)

    self.tabs = { bookmarksTab, profilesTab }

    ----------------------------------------------------------------
    -- BOOKMARKS TAB CONTENT
    ----------------------------------------------------------------
    local bContent = CreateFrame("Frame", nil, f)
    bContent:SetPoint("TOPLEFT", 0, -62)
    bContent:SetPoint("BOTTOMRIGHT", 0, 0)
    self.bookmarksContent = bContent

    -- Action buttons
    local btnTarget = CreateFrame("Button", nil, bContent, "UIPanelButtonTemplate")
    btnTarget:SetSize(110, BUTTON_HEIGHT)
    btnTarget:SetPoint("TOPLEFT", 16, -6)
    btnTarget:SetText("Bookmark Target")
    btnTarget:SetScript("OnClick", function() ns:BookmarkTarget() end)

    local btnPlayer = CreateFrame("Button", nil, bContent, "UIPanelButtonTemplate")
    btnPlayer:SetSize(120, BUTTON_HEIGHT)
    btnPlayer:SetPoint("LEFT", btnTarget, "RIGHT", 4, 0)
    btnPlayer:SetText("Bookmark Location")
    btnPlayer:SetScript("OnClick", function() ns:BookmarkPlayer() end)

    -- TomTom input
    local wayLabel = bContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    wayLabel:SetPoint("TOPLEFT", 16, -34)
    wayLabel:SetText("TomTom:")

    local wayBox = CreateFrame("EditBox", "WoWBookmarksWayInput", bContent, "InputBoxTemplate")
    wayBox:SetSize(230, 20)
    wayBox:SetPoint("LEFT", wayLabel, "RIGHT", 6, 0)
    wayBox:SetAutoFocus(false)
    wayBox:SetFontObject("ChatFontNormal")

    local wayBtn = CreateFrame("Button", nil, bContent, "UIPanelButtonTemplate")
    wayBtn:SetSize(60, BUTTON_HEIGHT)
    wayBtn:SetPoint("LEFT", wayBox, "RIGHT", 4, 0)
    wayBtn:SetText("Add")
    wayBtn:SetScript("OnClick", function()
        local text = wayBox:GetText()
        if text and text ~= "" then
            ns:ImportTomTom(text)
            wayBox:SetText("")
        end
    end)
    wayBox:SetScript("OnEnterPressed", function(self)
        local text = self:GetText()
        if text and text ~= "" then
            ns:ImportTomTom(text)
            self:SetText("")
        end
        self:ClearFocus()
    end)
    wayBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

    -- Search box
    local searchLabel = bContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    searchLabel:SetPoint("TOPLEFT", 16, -58)
    searchLabel:SetText("Search:")

    local searchBox = CreateFrame("EditBox", "WoWBookmarksSearchInput", bContent, "InputBoxTemplate")
    searchBox:SetSize(290, 20)
    searchBox:SetPoint("LEFT", searchLabel, "RIGHT", 6, 0)
    searchBox:SetAutoFocus(false)
    searchBox:SetFontObject("ChatFontNormal")
    searchBox:HookScript("OnTextChanged", function(self, userInput)
        ns:RefreshList()
    end)
    searchBox:SetScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    self.searchBox = searchBox

    -- Column headers
    local headerY = -84
    local hdrLabel = bContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrLabel:SetPoint("TOPLEFT", 20, headerY)
    hdrLabel:SetText("#  Label")
    hdrLabel:SetTextColor(1, 0.82, 0)

    local hdrZone = bContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrZone:SetPoint("TOPLEFT", 175, headerY)
    hdrZone:SetText("Zone")
    hdrZone:SetTextColor(1, 0.82, 0)

    local hdrCoord = bContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    hdrCoord:SetPoint("TOPLEFT", 275, headerY)
    hdrCoord:SetText("Coords")
    hdrCoord:SetTextColor(1, 0.82, 0)

    -- Scroll frame for bookmarks
    local scrollFrame = CreateFrame("ScrollFrame", "WoWBookmarksScrollFrame", bContent, "FauxScrollFrameTemplate")
    scrollFrame:SetPoint("TOPLEFT", 14, -98)
    scrollFrame:SetPoint("BOTTOMRIGHT", -36, 14)
    self.scrollFrame = scrollFrame
    self.rows = {}

    for i = 1, VISIBLE_ROWS do
        local row = CreateFrame("Button", nil, bContent)
        row:SetSize(FRAME_WIDTH - 52, ROW_HEIGHT)
        row:SetPoint("TOPLEFT", scrollFrame, "TOPLEFT", 2, -((i - 1) * ROW_HEIGHT))

        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.1)

        row.labelText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.labelText:SetPoint("LEFT", 4, 0)
        row.labelText:SetWidth(150)
        row.labelText:SetJustifyH("LEFT")
        row.labelText:SetTextColor(1, 1, 1)

        row.zoneText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.zoneText:SetPoint("LEFT", 161, 0)
        row.zoneText:SetWidth(95)
        row.zoneText:SetJustifyH("LEFT")
        row.zoneText:SetTextColor(0.7, 0.7, 0.7)

        row.coordText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.coordText:SetPoint("LEFT", 261, 0)
        row.coordText:SetWidth(60)
        row.coordText:SetJustifyH("LEFT")
        row.coordText:SetTextColor(0.6, 0.8, 1)

        row.editBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.editBtn:SetSize(18, 18)
        row.editBtn:SetPoint("RIGHT", -24, 0)
        row.editBtn:SetText("E")
        row.editBtn:SetNormalFontObject("GameFontNormalSmall")
        row.editBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Edit bookmark label")
            GameTooltip:Show()
        end)
        row.editBtn:SetScript("OnLeave", GameTooltip_Hide)

        row.deleteBtn = CreateFrame("Button", nil, row, "UIPanelButtonTemplate")
        row.deleteBtn:SetSize(18, 18)
        row.deleteBtn:SetPoint("LEFT", row.editBtn, "RIGHT", 2, 0)
        row.deleteBtn:SetText("X")
        row.deleteBtn:SetNormalFontObject("GameFontNormalSmall")
        row.deleteBtn:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:SetText("Delete this bookmark")
            GameTooltip:Show()
        end)
        row.deleteBtn:SetScript("OnLeave", GameTooltip_Hide)

        row:Hide()
        self.rows[i] = row
    end

    scrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, ROW_HEIGHT, function() ns:RefreshList() end)
    end)

    ----------------------------------------------------------------
    -- PROFILES TAB CONTENT
    ----------------------------------------------------------------
    local pContent = CreateFrame("Frame", nil, f)
    pContent:SetPoint("TOPLEFT", 0, -62)
    pContent:SetPoint("BOTTOMRIGHT", 0, 0)
    self.profilesContent = pContent

    -- Profile action buttons
    local pBtnCreate = CreateFrame("Button", nil, pContent, "UIPanelButtonTemplate")
    pBtnCreate:SetSize(80, BUTTON_HEIGHT)
    pBtnCreate:SetPoint("TOPLEFT", 16, -6)
    pBtnCreate:SetText("New")
    pBtnCreate:SetScript("OnClick", function()
        ShowTextInput("Enter new profile name:", "", function(name)
            if name and name ~= "" then
                local ok, err = ns:CreateProfile(name)
                if not ok then print("|cff00ccffWoWBookmarks:|r " .. err) end
            end
        end)
    end)

    local pBtnCopy = CreateFrame("Button", nil, pContent, "UIPanelButtonTemplate")
    pBtnCopy:SetSize(80, BUTTON_HEIGHT)
    pBtnCopy:SetPoint("LEFT", pBtnCreate, "RIGHT", 4, 0)
    pBtnCopy:SetText("Copy")
    pBtnCopy:SetScript("OnClick", function()
        if not ns.selectedProfile then
            print("|cff00ccffWoWBookmarks:|r Select a profile first.")
            return
        end
        ShowTextInput("Name for the copy of '" .. ns.selectedProfile .. "':", ns.selectedProfile .. " Copy", function(name)
            if name and name ~= "" then
                local ok, err = ns:CopyProfile(ns.selectedProfile, name)
                if not ok then print("|cff00ccffWoWBookmarks:|r " .. err) end
            end
        end)
    end)

    local pBtnRename = CreateFrame("Button", nil, pContent, "UIPanelButtonTemplate")
    pBtnRename:SetSize(80, BUTTON_HEIGHT)
    pBtnRename:SetPoint("LEFT", pBtnCopy, "RIGHT", 4, 0)
    pBtnRename:SetText("Rename")
    pBtnRename:SetScript("OnClick", function()
        if not ns.selectedProfile then
            print("|cff00ccffWoWBookmarks:|r Select a profile first.")
            return
        end
        ShowTextInput("Rename profile '" .. ns.selectedProfile .. "' to:", ns.selectedProfile, function(name)
            if name and name ~= "" then
                local ok, err = ns:RenameProfile(ns.selectedProfile, name)
                if ok then ns.selectedProfile = name end
                if not ok then print("|cff00ccffWoWBookmarks:|r " .. err) end
            end
        end)
    end)

    local pBtnDelete = CreateFrame("Button", nil, pContent, "UIPanelButtonTemplate")
    pBtnDelete:SetSize(80, BUTTON_HEIGHT)
    pBtnDelete:SetPoint("LEFT", pBtnRename, "RIGHT", 4, 0)
    pBtnDelete:SetText("Delete")
    pBtnDelete:SetScript("OnClick", function()
        if not ns.selectedProfile then
            print("|cff00ccffWoWBookmarks:|r Select a profile first.")
            return
        end
        local name = ns.selectedProfile
        if name == "Default" then
            print("|cff00ccffWoWBookmarks:|r Cannot delete the Default profile.")
            return
        end
        -- Confirm deletion
        ShowTextInput("Type DELETE to confirm deleting '" .. name .. "':", "", function(text)
            if text == "DELETE" then
                ns.selectedProfile = nil
                ns:DeleteProfile(name)
            else
                print("|cff00ccffWoWBookmarks:|r Deletion cancelled.")
            end
        end)
    end)

    -- Switch button
    local pBtnSwitch = CreateFrame("Button", nil, pContent, "UIPanelButtonTemplate")
    pBtnSwitch:SetSize(160, BUTTON_HEIGHT)
    pBtnSwitch:SetPoint("TOPLEFT", 16, -34)
    pBtnSwitch:SetText("Switch to Selected")
    pBtnSwitch:SetScript("OnClick", function()
        if ns.selectedProfile then
            ns:SetActiveProfile(ns.selectedProfile)
        else
            print("|cff00ccffWoWBookmarks:|r Select a profile first.")
        end
    end)

    -- Info label
    local pInfoLabel = pContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pInfoLabel:SetPoint("LEFT", pBtnSwitch, "RIGHT", 8, 0)
    pInfoLabel:SetTextColor(0.7, 0.7, 0.7)
    pInfoLabel:SetText("Click a profile to select it")

    -- Column headers
    local pHdrY = -62
    local pHdrName = pContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pHdrName:SetPoint("TOPLEFT", 20, pHdrY)
    pHdrName:SetText("Profile Name")
    pHdrName:SetTextColor(1, 0.82, 0)

    local pHdrCount = pContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pHdrCount:SetPoint("TOPLEFT", 240, pHdrY)
    pHdrCount:SetText("Bookmarks")
    pHdrCount:SetTextColor(1, 0.82, 0)

    local pHdrActive = pContent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    pHdrActive:SetPoint("TOPLEFT", 320, pHdrY)
    pHdrActive:SetText("Active")
    pHdrActive:SetTextColor(1, 0.82, 0)

    -- Profile scroll frame
    local pScrollFrame = CreateFrame("ScrollFrame", "WoWBookmarksProfileScrollFrame", pContent, "FauxScrollFrameTemplate")
    pScrollFrame:SetPoint("TOPLEFT", 14, -76)
    pScrollFrame:SetPoint("BOTTOMRIGHT", -36, 14)
    self.profileScrollFrame = pScrollFrame
    self.profileRows = {}

    for i = 1, PROFILE_VISIBLE_ROWS do
        local row = CreateFrame("Button", nil, pContent)
        row:SetSize(FRAME_WIDTH - 52, PROFILE_ROW_HEIGHT)
        row:SetPoint("TOPLEFT", pScrollFrame, "TOPLEFT", 2, -((i - 1) * PROFILE_ROW_HEIGHT))

        local highlight = row:CreateTexture(nil, "HIGHLIGHT")
        highlight:SetAllPoints()
        highlight:SetColorTexture(1, 1, 1, 0.1)

        row.selectedBg = row:CreateTexture(nil, "BACKGROUND")
        row.selectedBg:SetAllPoints()
        row.selectedBg:SetColorTexture(0.2, 0.4, 0.8, 0.3)
        row.selectedBg:Hide()

        row.nameText = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        row.nameText:SetPoint("LEFT", 8, 0)
        row.nameText:SetWidth(210)
        row.nameText:SetJustifyH("LEFT")
        row.nameText:SetTextColor(1, 1, 1)

        row.countText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.countText:SetPoint("LEFT", 230, 0)
        row.countText:SetWidth(70)
        row.countText:SetJustifyH("CENTER")
        row.countText:SetTextColor(0.7, 0.7, 0.7)

        row.activeText = row:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        row.activeText:SetPoint("LEFT", 315, 0)
        row.activeText:SetWidth(50)
        row.activeText:SetJustifyH("CENTER")

        row:Hide()
        self.profileRows[i] = row
    end

    pScrollFrame:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, PROFILE_ROW_HEIGHT, function() ns:RefreshProfileList() end)
    end)

    ----------------------------------------------------------------
    -- Init tab state
    ----------------------------------------------------------------
    f:Hide()
    self.mainFrame = f
    self:ShowTab(1) -- start on bookmarks tab
    self:UpdateProfileLabel()
end

----------------------------------------------------------------------
-- Tab switching
----------------------------------------------------------------------
function ns:ShowTab(id)
    if not self.mainFrame then return end
    for i, tab in ipairs(self.tabs) do
        tab:SetSelected(i == id)
    end
    if id == 1 then
        self.bookmarksContent:Show()
        self.profilesContent:Hide()
    elseif id == 2 then
        self.bookmarksContent:Hide()
        self.profilesContent:Show()
        self:RefreshProfileList()
    end
    self.activeTab = id
end

----------------------------------------------------------------------
-- Update profile label
----------------------------------------------------------------------
function ns:UpdateProfileLabel()
    if self.profileLabel then
        self.profileLabel:SetText("Profile: " .. self:GetActiveProfileName())
    end
end

----------------------------------------------------------------------
-- Refresh bookmark list
----------------------------------------------------------------------
function ns:GetFilteredBookmarks()
    local query = ""
    if self.searchBox then
        query = (self.searchBox:GetText() or ""):lower()
    end
    local bookmarks = self:GetBookmarks()
    if query == "" then
        local result = {}
        for i, bm in ipairs(bookmarks) do
            table.insert(result, { index = i, bookmark = bm })
        end
        return result
    end
    local result = {}
    for i, bm in ipairs(bookmarks) do
        local label = (bm.label or ""):lower()
        local zone = (bm.zone or ""):lower()
        local coords = FormatCoord(bm.x) .. ", " .. FormatCoord(bm.y)
        if label:find(query, 1, true) or zone:find(query, 1, true) or coords:find(query, 1, true) then
            table.insert(result, { index = i, bookmark = bm })
        end
    end
    return result
end

function ns:RefreshList()
    if not self.mainFrame or not self.scrollFrame then return end

    local filtered = self:GetFilteredBookmarks()
    local total = #filtered
    FauxScrollFrame_Update(self.scrollFrame, total, VISIBLE_ROWS, ROW_HEIGHT)
    local offset = FauxScrollFrame_GetOffset(self.scrollFrame)

    for i = 1, VISIBLE_ROWS do
        local fi = offset + i
        local row = self.rows[i]
        if fi <= total then
            local entry = filtered[fi]
            local bm = entry.bookmark
            local idx = entry.index
            row.labelText:SetText(idx .. ".  " .. (bm.label or ""))
            row.zoneText:SetText(bm.zone or "")
            row.coordText:SetText(FormatCoord(bm.x) .. ", " .. FormatCoord(bm.y))
            row.editBtn:SetScript("OnClick", function() PromptEdit(idx) end)
            row.deleteBtn:SetScript("OnClick", function() ns:DeleteBookmark(idx) end)
            row:SetScript("OnClick", function() ns:SetMapPin(bm) end)
            row:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                GameTooltip:AddLine(bm.label or "Bookmark", 1, 1, 1)
                GameTooltip:AddLine(bm.zone .. "  (" .. FormatCoord(bm.x) .. ", " .. FormatCoord(bm.y) .. ")", 0.6, 0.8, 1)
                GameTooltip:AddLine("Map ID: " .. (bm.mapID or "?"), 0.5, 0.5, 0.5)
                GameTooltip:AddLine("Type: " .. (bm.type or "player"), 0.5, 0.5, 0.5)
                GameTooltip:AddLine("Click to set map pin", 0, 1, 0)
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", GameTooltip_Hide)
            row:Show()
        else
            row:Hide()
        end
    end
end

----------------------------------------------------------------------
-- Refresh profile list
----------------------------------------------------------------------
function ns:RefreshProfileList()
    if not self.profileScrollFrame then return end

    local names = self:GetSortedProfileNames()
    local total = #names
    FauxScrollFrame_Update(self.profileScrollFrame, total, PROFILE_VISIBLE_ROWS, PROFILE_ROW_HEIGHT)
    local offset = FauxScrollFrame_GetOffset(self.profileScrollFrame)
    local activeName = self:GetActiveProfileName()

    for i = 1, PROFILE_VISIBLE_ROWS do
        local fi = offset + i
        local row = self.profileRows[i]
        if fi <= total then
            local name = names[fi]
            local profile = self.db.profiles[name]
            local bmCount = profile and #profile.bookmarks or 0
            local isActive = (name == activeName)

            row.nameText:SetText(name)
            row.countText:SetText(tostring(bmCount))

            if isActive then
                row.activeText:SetText("|cff00ff00Yes|r")
            else
                row.activeText:SetText("")
            end

            -- Selection highlight
            if name == ns.selectedProfile then
                row.selectedBg:Show()
            else
                row.selectedBg:Hide()
            end

            row:SetScript("OnClick", function()
                ns.selectedProfile = name
                ns:RefreshProfileList()
            end)

            row:SetScript("OnEnter", function(self)
                GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                GameTooltip:AddLine(name, 1, 1, 1)
                GameTooltip:AddLine(bmCount .. " bookmarks", 0.7, 0.7, 0.7)
                if isActive then
                    GameTooltip:AddLine("Currently active", 0, 1, 0)
                end
                GameTooltip:AddLine("Click to select", 0.5, 0.5, 0.5)
                GameTooltip:Show()
            end)
            row:SetScript("OnLeave", GameTooltip_Hide)
            row:Show()
        else
            row:Hide()
        end
    end
end

----------------------------------------------------------------------
-- Minimap Button
----------------------------------------------------------------------
function ns:InitMinimapButton()
    local btn = CreateFrame("Button", "WoWBookmarksMinimapButton", Minimap)
    btn:SetSize(32, 32)
    btn:SetFrameStrata("MEDIUM")
    btn:SetFrameLevel(8)
    btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    btn:SetClampedToScreen(true)

    local overlay = btn:CreateTexture(nil, "OVERLAY")
    overlay:SetSize(54, 54)
    overlay:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    overlay:SetPoint("TOPLEFT")

    local icon = btn:CreateTexture(nil, "BACKGROUND")
    icon:SetSize(22, 22)
    icon:SetTexture("Interface\\Icons\\INV_Misc_Map_01")
    icon:SetPoint("CENTER", -1, 1)
    btn.icon = icon

    local function UpdatePosition()
        local angle = math.rad(ns.db.minimapPos or 220)
        local x = math.cos(angle) * 80
        local y = math.sin(angle) * 80
        btn:SetPoint("CENTER", Minimap, "CENTER", x, y)
    end

    btn:RegisterForDrag("LeftButton")
    btn:SetScript("OnDragStart", function(self) self.isDragging = true end)
    btn:SetScript("OnDragStop", function(self)
        self.isDragging = false
        local mx, my = Minimap:GetCenter()
        local bx, by = GetCursorPosition()
        local scale = Minimap:GetEffectiveScale()
        bx, by = bx / scale, by / scale
        local angle = math.deg(math.atan2(by - my, bx - mx))
        ns.db.minimapPos = angle
        UpdatePosition()
    end)
    btn:SetScript("OnUpdate", function(self)
        if self.isDragging then
            local mx, my = Minimap:GetCenter()
            local bx, by = GetCursorPosition()
            local scale = Minimap:GetEffectiveScale()
            bx, by = bx / scale, by / scale
            local angle = math.deg(math.atan2(by - my, bx - mx))
            ns.db.minimapPos = angle
            UpdatePosition()
        end
    end)

    btn:SetScript("OnClick", function()
        if ns.mainFrame then
            if ns.mainFrame:IsShown() then
                ns.mainFrame:Hide()
            else
                ns.mainFrame:Show()
            end
        end
    end)

    btn:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("WoWBookmarks", 1, 1, 1)
        GameTooltip:AddLine("Click to toggle bookmarks window.", 0.7, 0.7, 0.7)
        GameTooltip:AddLine("Drag to move this button.", 0.7, 0.7, 0.7)
        GameTooltip:Show()
    end)
    btn:SetScript("OnLeave", GameTooltip_Hide)

    UpdatePosition()
    self.minimapButton = btn
end
