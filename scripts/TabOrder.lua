--[[
    FS25_TabOrder
    In-game list to set the order Tab cycles through your vehicles.
    The order is remembered per savegame and survives vehicle customization.

    How it works
    - The game cycles Tab through the mission's enterable-vehicle list
      (vehicleSystem.enterables). This mod re-sorts that list in place to match
      your saved order, every half second and right before each Tab press, so the
      base game's own switching code does the actual work.
    - Skipped vehicles report "not tabbable", which the game's Tab code already
      checks, and are also sorted to the end of the list.
    - Vehicles are identified by their savegame unique ID.
    - Customizing a vehicle in the shop can replace it with a new vehicle object
      (sometimes with a new ID). When an ordered vehicle disappears and a vehicle
      of the same model for the same farm appears within a short window, the new
      one inherits the old one's slot and skip setting.
    - While the list is open, mouse look and scroll-wheel zoom are ignored so the
      camera stays still. A gamepad can still move the camera.
]]

TabOrder = {}
TabOrder.MOD_NAME = g_currentModName
TabOrder.MOD_DIR = g_currentModDirectory

TabOrder.POLL_INTERVAL_MS = 500
TabOrder.REPLACE_WINDOW_MS = 45000   -- how long a removed vehicle's slot waits for its customized replacement
TabOrder.MAX_ROWS = 18

TabOrder.LAYOUT = {
    x = 0.70,          -- default left edge (0 = left of screen, 1 = right)
    top = 0.88,        -- default top edge (0 = bottom of screen, 1 = top)
    w = 0.27,
    pad = 0.008,
    headerH = 0.034,
    rowH = 0.024,
    hintLineH = 0.018,
    titleSize = 0.018,
    textSize = 0.0145,
    hintSize = 0.0115,
}

-- English fallbacks, used if a translation text is missing
TabOrder.TEXTS = {
    taborder_title = "Tab Order",
    taborder_count = "%d vehicles",
    taborder_countSkipped = "%d vehicles, %d skipped",
    taborder_current = "(current)",
    taborder_skipTag = "[skip]",
    taborder_empty = "No vehicles owned by your farm yet.",
    taborder_scroll = "%d-%d of %d (scroll)",
    taborder_hintDrag = "Drag a row to change its place",
    taborder_hintSkip = "Middle-click: skip / unskip when tabbing",
    taborder_hintEnter = "Right-click: enter vehicle",
    taborder_hintMove = "Drag the title bar to move, right-click it to reset",
}
TabOrder.HINT_KEYS = { "taborder_hintDrag", "taborder_hintSkip", "taborder_hintEnter", "taborder_hintMove" }

local MOUSE_LEFT = (Input ~= nil and Input.MOUSE_BUTTON_LEFT) or 1
local MOUSE_RIGHT = (Input ~= nil and Input.MOUSE_BUTTON_RIGHT) or 3
local MOUSE_MIDDLE = (Input ~= nil and Input.MOUSE_BUTTON_MIDDLE) or 2
local MOUSE_WHEEL_UP = (Input ~= nil and Input.MOUSE_BUTTON_WHEEL_UP) or 4
local MOUSE_WHEEL_DOWN = (Input ~= nil and Input.MOUSE_BUTTON_WHEEL_DOWN) or 5

local function log(fmt, ...)
    print(string.format("[TabOrder] " .. fmt, ...))
end

local function clamp(v, lo, hi)
    if v < lo then
        return lo
    elseif v > hi then
        return hi
    end
    return v
end

function TabOrder.getText(key)
    if g_i18n ~= nil and g_i18n.hasText ~= nil and g_i18n:hasText(key) then
        return g_i18n:getText(key)
    end
    return TabOrder.TEXTS[key] or key
end

-- Shortens text with "..." so it fits in maxW
local function fitText(size, text, maxW)
    if getTextWidth(size, text) <= maxW then
        return text
    end
    while string.len(text) > 1 and getTextWidth(size, text .. "...") > maxW do
        -- step back one whole UTF-8 character
        local cut = string.len(text)
        repeat
            cut = cut - 1
            local b = string.byte(text, cut + 1)
        until b == nil or b < 128 or b >= 192
        text = string.sub(text, 1, cut)
    end
    return text .. "..."
end

---------------------------------------------------------------------------
-- Lifecycle
---------------------------------------------------------------------------

function TabOrder:loadMap(name)
    self.order = {}        -- array of vehicle keys, in tab order
    self.index = {}        -- key -> position in self.order
    self.meta = {}         -- key -> { name, config, farmId }
    self.skipped = {}      -- key -> true for vehicles Tab should skip
    self.seen = {}         -- vehicle object -> key (vehicles currently in the game)
    self.pending = {}      -- removed vehicles waiting for a replacement: { key, config, farmId, time }
    self.recentNew = {}    -- key -> { config, farmId, time } for vehicles we just appended
    self.clock = 0
    self.pollTimer = 0
    self.eventIds = {}     -- action name -> list of event ids

    self.hud = {
        isOpen = false,
        selected = nil,
        hover = nil,
        hoverHeader = false,
        drag = nil,        -- dragging a row: { from }
        move = nil,        -- dragging the window: { offX, offTop }
        scroll = 0,
        rows = {},
        hits = {},
        x = TabOrder.LAYOUT.x,
        top = TabOrder.LAYOUT.top,
        panelH = 0.3,
    }

    self:loadSettings()
    self:loadOrder()
    self.isReady = true
    log("Loaded (%d saved entries).", #self.order)
end

function TabOrder:deleteMap()
    if self.hud ~= nil and self.hud.isOpen then
        self:setHudOpen(false)
    end
    self.isReady = false
end

function TabOrder:update(dt)
    if not self.isReady then
        return
    end

    self.clock = self.clock + dt
    self.pollTimer = self.pollTimer + dt
    if self.pollTimer >= TabOrder.POLL_INTERVAL_MS then
        self.pollTimer = 0
        self:poll()
        self:applySort()
    end

    if self.hud.isOpen and self:isGuiBlocking() then
        self:setHudOpen(false)
    end
end

function TabOrder:draw()
    if not self.isReady or not self.hud.isOpen or self:isGuiBlocking() then
        return
    end
    self:drawHud()
end

-- True while the list is open: mouse look and zoom are ignored then
function TabOrder.isCameraLocked()
    return TabOrder.isReady == true and TabOrder.hud ~= nil and TabOrder.hud.isOpen
end

---------------------------------------------------------------------------
-- Vehicle helpers
---------------------------------------------------------------------------

function TabOrder:getVehicleSystem()
    local m = g_currentMission
    if m ~= nil then
        return m.vehicleSystem
    end
    return nil
end

function TabOrder:getEnterableList()
    local m = g_currentMission
    if m == nil then
        return nil
    end
    if m.vehicleSystem ~= nil and m.vehicleSystem.enterables ~= nil then
        return m.vehicleSystem.enterables
    end
    return m.enterables
end

function TabOrder.getVehicleKey(vehicle)
    local id
    if vehicle.getUniqueId ~= nil then
        id = vehicle:getUniqueId()
    end
    if id == nil then
        id = vehicle.uniqueId
    end
    if id == nil or id == "" then
        return nil
    end
    return tostring(id)
end

function TabOrder.getVehicleName(vehicle)
    local name
    if vehicle.getFullName ~= nil then
        name = vehicle:getFullName()
    end
    if (name == nil or name == "") and vehicle.getName ~= nil then
        name = vehicle:getName()
    end
    if name ~= nil and name ~= "" then
        return tostring(name)
    end
    local cfg = vehicle.configFileName or "Vehicle"
    return cfg:match("([^/]+)%.xml$") or cfg
end

function TabOrder.getOwnerFarm(vehicle)
    if vehicle.getOwnerFarmId ~= nil then
        return vehicle:getOwnerFarmId()
    end
    return nil
end

function TabOrder:getPlayerFarmId()
    local m = g_currentMission
    if m ~= nil and m.getFarmId ~= nil then
        return m:getFarmId()
    end
    return nil
end

function TabOrder:getControlledVehicle()
    if g_localPlayer ~= nil and g_localPlayer.getCurrentVehicle ~= nil then
        return g_localPlayer:getCurrentVehicle()
    end
    local m = g_currentMission
    return m ~= nil and m.controlledVehicle or nil
end

-- Vehicles that show in the HUD: enterable, tabbable, owned by the player's farm.
function TabOrder:isListable(vehicle)
    if vehicle == nil or vehicle.isDeleted or vehicle.isDeleting then
        return false
    end
    if vehicle.spec_enterable == nil then
        return false
    end
    -- use the game's own answer here, not our skip override
    local tabbableFn = vehicle.tabOrderOrigGetIsTabbable or vehicle.getIsTabbable
    if tabbableFn ~= nil and tabbableFn(vehicle) == false then
        return false
    end
    local farmId = self:getPlayerFarmId()
    local owner = TabOrder.getOwnerFarm(vehicle)
    if farmId ~= nil and owner ~= nil and owner ~= farmId then
        return false
    end
    return true
end

function TabOrder:isGuiBlocking()
    if g_gui ~= nil and g_gui.getIsGuiVisible ~= nil then
        return g_gui:getIsGuiVisible() == true
    end
    return false
end

function TabOrder:isSkippedVehicle(vehicle)
    local key = self.seen ~= nil and self.seen[vehicle] or nil
    if key == nil then
        key = TabOrder.getVehicleKey(vehicle)
    end
    return key ~= nil and self.skipped ~= nil and self.skipped[key] == true
end

-- Wraps this vehicle's getIsTabbable so Tab passes over skipped vehicles.
function TabOrder:installSkipOverride(vehicle)
    if vehicle.tabOrderOrigGetIsTabbable ~= nil then
        return
    end
    local original = vehicle.getIsTabbable
    if original == nil then
        if not self.warnedNoTabbable then
            self.warnedNoTabbable = true
            log("Vehicles have no getIsTabbable in this game version; skipped vehicles are only moved to the end of Tab order.")
        end
        return
    end
    vehicle.tabOrderOrigGetIsTabbable = original
    vehicle.getIsTabbable = function(v, ...)
        if TabOrder.isReady and TabOrder:isSkippedVehicle(v) then
            return false
        end
        return original(v, ...)
    end
end

function TabOrder:setSkipped(key, skip)
    if key == nil then
        return
    end
    self.skipped[key] = skip and true or nil
    self:saveOrder()
    self:applySort()
end

---------------------------------------------------------------------------
-- Order bookkeeping
---------------------------------------------------------------------------

function TabOrder:rebuildIndex()
    self.index = {}
    for i, key in ipairs(self.order) do
        self.index[key] = i
    end
end

function TabOrder:insertAfter(anchorKey, key)
    -- remove key if already present, then place it right after the anchor
    local existing = self.index[key]
    if existing ~= nil then
        table.remove(self.order, existing)
        self:rebuildIndex()
    end
    local pos = self.index[anchorKey]
    if pos == nil then
        table.insert(self.order, key)
    else
        table.insert(self.order, pos + 1, key)
    end
    self:rebuildIndex()
end

-- Detects added/removed vehicles and handles customization replacements.
function TabOrder:poll()
    local list = self:getEnterableList()
    if list == nil then
        return
    end

    local current = {}
    for _, vehicle in ipairs(list) do
        if vehicle ~= nil and not vehicle.isDeleted then
            local key = TabOrder.getVehicleKey(vehicle)
            if key ~= nil then
                current[vehicle] = key
            end
        end
    end

    -- removals first, so a same-poll swap can match
    for vehicle, key in pairs(self.seen) do
        if current[vehicle] == nil then
            self.seen[vehicle] = nil
            self:onVehicleRemoved(key)
        end
    end

    -- additions, in list order so new vehicles append predictably
    for _, vehicle in ipairs(list) do
        local key = current[vehicle]
        if key ~= nil and self.seen[vehicle] == nil then
            self.seen[vehicle] = key
            self:onVehicleAppeared(vehicle, key)
        end
    end

    -- expire stale entries
    for i = #self.pending, 1, -1 do
        if self.clock - self.pending[i].time > TabOrder.REPLACE_WINDOW_MS then
            table.remove(self.pending, i)
        end
    end
    for key, info in pairs(self.recentNew) do
        if self.clock - info.time > TabOrder.REPLACE_WINDOW_MS then
            self.recentNew[key] = nil
        end
    end
end

function TabOrder:onVehicleRemoved(key)
    local meta = self.meta[key] or {}

    -- Case A: the replacement already appeared (new-before-old). Move it into the old slot.
    if self.index[key] ~= nil and meta.config ~= nil then
        for newKey, info in pairs(self.recentNew) do
            if newKey ~= key and info.config == meta.config
                and (info.farmId == nil or meta.farmId == nil or info.farmId == meta.farmId) then
                self.recentNew[newKey] = nil
                self:insertAfter(key, newKey)
                if self.skipped[key] then
                    self.skipped[newKey] = true
                end
                self:saveOrder()
                log("Kept tab slot for customized vehicle '%s'.", tostring(meta.name))
                return
            end
        end
    end

    -- Case B: wait for the replacement to show up.
    table.insert(self.pending, {
        key = key,
        config = meta.config,
        farmId = meta.farmId,
        time = self.clock,
    })
end

function TabOrder:onVehicleAppeared(vehicle, key)
    self:installSkipOverride(vehicle)

    local config = vehicle.configFileName
    local farmId = TabOrder.getOwnerFarm(vehicle)
    self.meta[key] = {
        name = TabOrder.getVehicleName(vehicle),
        config = config,
        farmId = farmId,
    }

    -- Same vehicle came back (e.g. ID kept through customization): nothing to do.
    for i = #self.pending, 1, -1 do
        if self.pending[i].key == key then
            table.remove(self.pending, i)
        end
    end
    if self.index[key] ~= nil then
        return
    end

    -- Case B: a removed vehicle of the same model is waiting -> take its slot.
    if config ~= nil then
        for i = #self.pending, 1, -1 do
            local p = self.pending[i]
            if p.config == config and self.index[p.key] ~= nil
                and (p.farmId == nil or farmId == nil or p.farmId == farmId) then
                table.remove(self.pending, i)
                self:insertAfter(p.key, key)
                if self.skipped[p.key] then
                    self.skipped[key] = true
                end
                self:saveOrder()
                log("Kept tab slot for customized vehicle '%s'.", tostring(self.meta[key].name))
                return
            end
        end
    end

    -- Brand-new vehicle: append to the end of the order.
    if self:isListable(vehicle) then
        table.insert(self.order, key)
        self:rebuildIndex()
        self.recentNew[key] = { config = config, farmId = farmId, time = self.clock }
        self:saveOrder()
    end
end

-- Re-sorts the game's enterable list to match our order. Unknown vehicles go last.
function TabOrder:applySort()
    if not self.isReady then
        return
    end
    local list = self:getEnterableList()
    if list == nil or #list < 2 then
        return
    end

    local rank = {}
    for i, vehicle in ipairs(list) do
        local key = self.seen[vehicle] or TabOrder.getVehicleKey(vehicle)
        local idx = key ~= nil and self.index[key] or nil
        rank[vehicle] = idx or (100000 + i)
        if key ~= nil and self.skipped[key] then
            rank[vehicle] = rank[vehicle] + 200000
        end
    end

    local sorted = true
    for i = 2, #list do
        if rank[list[i - 1]] > rank[list[i]] then
            sorted = false
            break
        end
    end
    if sorted then
        return
    end

    -- On foot, Tab jumps to the last vehicle you were in, stored as a position in
    -- this list. Remember which vehicle that is so it still points to it after sorting.
    local vs = self:getVehicleSystem()
    local lastVehicle
    if vs ~= nil and vs.enterables == list and vs.lastEnteredVehicleIndex ~= nil then
        lastVehicle = list[vs.lastEnteredVehicleIndex]
    end

    table.sort(list, function(a, b)
        return rank[a] < rank[b]
    end)

    if lastVehicle ~= nil then
        for i, vehicle in ipairs(list) do
            if vehicle == lastVehicle then
                vs.lastEnteredVehicleIndex = i
                break
            end
        end
    end
end

---------------------------------------------------------------------------
-- Persistence
--   modSettings/FS25_TabOrder/<savegame>.xml  - vehicle order and skips
--   modSettings/FS25_TabOrder/settings.xml    - list position on screen
---------------------------------------------------------------------------

function TabOrder:getSettingsDir()
    if getUserProfileAppPath == nil then
        return nil
    end
    local base = getUserProfileAppPath() .. "modSettings/"
    local dir = base .. "FS25_TabOrder/"
    createFolder(base)
    createFolder(dir)
    return dir
end

function TabOrder:getSavePath()
    local m = g_currentMission
    local dir = self:getSettingsDir()
    if m == nil or dir == nil then
        return nil
    end

    local name
    local dyn = m.missionDynamicInfo
    local isClientOnly = dyn ~= nil and dyn.isMultiplayer and m.getIsServer ~= nil and not m:getIsServer()
    if isClientOnly then
        local server = tostring(dyn.serverName or "server"):gsub("[^%w%-_]", "_")
        name = "mp_" .. server
    else
        local idx = m.missionInfo ~= nil and m.missionInfo.savegameIndex or 0
        name = "savegame" .. tostring(idx)
    end
    return dir .. name .. ".xml"
end

function TabOrder:saveOrder()
    local path = self:getSavePath()
    if path == nil then
        return
    end
    local xml = createXMLFile("TabOrderXML", path, "tabOrder")
    if xml == nil or xml == 0 then
        log("Could not write %s", path)
        return
    end
    setXMLInt(xml, "tabOrder#version", 1)
    for i, key in ipairs(self.order) do
        local base = string.format("tabOrder.vehicle(%d)", i - 1)
        setXMLString(xml, base .. "#key", key)
        if self.skipped[key] then
            setXMLBool(xml, base .. "#skip", true)
        end
        local meta = self.meta[key]
        if meta ~= nil then
            if meta.name ~= nil then
                setXMLString(xml, base .. "#name", meta.name)
            end
            if meta.config ~= nil then
                setXMLString(xml, base .. "#config", meta.config)
            end
        end
    end
    saveXMLFile(xml)
    delete(xml)
end

function TabOrder:loadOrder()
    self.order = {}
    self.skipped = {}
    local path = self:getSavePath()
    if path == nil or not fileExists(path) then
        self:rebuildIndex()
        return
    end
    local xml = loadXMLFile("TabOrderXML", path)
    if xml == nil or xml == 0 then
        self:rebuildIndex()
        return
    end
    local i = 0
    while true do
        local base = string.format("tabOrder.vehicle(%d)", i)
        if not hasXMLProperty(xml, base) then
            break
        end
        local key = getXMLString(xml, base .. "#key")
        if key ~= nil and key ~= "" then
            table.insert(self.order, key)
            if getXMLBool(xml, base .. "#skip") == true then
                self.skipped[key] = true
            end
            self.meta[key] = {
                name = getXMLString(xml, base .. "#name"),
                config = getXMLString(xml, base .. "#config"),
            }
        end
        i = i + 1
    end
    delete(xml)
    self:rebuildIndex()
end

function TabOrder:saveSettings()
    local dir = self:getSettingsDir()
    if dir == nil then
        return
    end
    local xml = createXMLFile("TabOrderSettingsXML", dir .. "settings.xml", "tabOrderSettings")
    if xml == nil or xml == 0 then
        return
    end
    setXMLFloat(xml, "tabOrderSettings.hud#x", self.hud.x)
    setXMLFloat(xml, "tabOrderSettings.hud#top", self.hud.top)
    saveXMLFile(xml)
    delete(xml)
end

function TabOrder:loadSettings()
    local dir = self:getSettingsDir()
    if dir == nil or not fileExists(dir .. "settings.xml") then
        return
    end
    local xml = loadXMLFile("TabOrderSettingsXML", dir .. "settings.xml")
    if xml == nil or xml == 0 then
        return
    end
    local x = getXMLFloat(xml, "tabOrderSettings.hud#x")
    local top = getXMLFloat(xml, "tabOrderSettings.hud#top")
    delete(xml)
    if x ~= nil and top ~= nil then
        self.hud.x = clamp(x, 0, 1 - TabOrder.LAYOUT.w)
        self.hud.top = clamp(top, 0.1, 1)
    end
end

---------------------------------------------------------------------------
-- HUD
---------------------------------------------------------------------------

function TabOrder:buildRows()
    local keyToVehicle = {}
    for vehicle, key in pairs(self.seen) do
        keyToVehicle[key] = vehicle
    end
    local rows, used = {}, {}
    for _, key in ipairs(self.order) do
        local vehicle = keyToVehicle[key]
        if vehicle ~= nil and not used[key] and self:isListable(vehicle) then
            used[key] = true
            table.insert(rows, { key = key, vehicle = vehicle })
        end
    end
    return rows
end

-- Writes the HUD's row order back into the saved order.
function TabOrder:commitRows(rows)
    local newOrder, inNew = {}, {}
    for _, row in ipairs(rows) do
        table.insert(newOrder, row.key)
        inNew[row.key] = true
    end
    -- keep vehicles that exist but aren't shown (e.g. currently not tabbable)
    local present = {}
    for _, key in pairs(self.seen) do
        present[key] = true
    end
    for _, key in ipairs(self.order) do
        if present[key] and not inNew[key] then
            table.insert(newOrder, key)
            inNew[key] = true
        end
    end
    self.order = newOrder
    self.recentNew = {}
    self:rebuildIndex()
    self:saveOrder()
    self:applySort()
end

function TabOrder:moveRow(from, to)
    local rows = self:buildRows()
    if from == nil or to == nil or from == to or from < 1 or to < 1 or from > #rows or to > #rows then
        return
    end
    local row = table.remove(rows, from)
    table.insert(rows, to, row)
    self.hud.selected = to
    self:commitRows(rows)
    self:ensureVisible(to, #rows)
end

function TabOrder:ensureVisible(index, total)
    local h = self.hud
    local maxRows = TabOrder.MAX_ROWS
    if index <= h.scroll then
        h.scroll = index - 1
    elseif index > h.scroll + maxRows then
        h.scroll = index - maxRows
    end
    h.scroll = math.max(0, math.min(h.scroll, math.max(0, total - maxRows)))
end

function TabOrder:setHudOpen(open)
    local h = self.hud
    if h.move ~= nil then
        self:saveSettings()
    end
    h.isOpen = open
    h.drag = nil
    h.move = nil
    h.hover = nil
    h.hoverHeader = false
    if open then
        self:poll()
        local rows = self:buildRows()
        local current = self:getControlledVehicle()
        h.selected = nil
        for i, row in ipairs(rows) do
            if row.vehicle == current then
                h.selected = i
                break
            end
        end
        self:ensureVisible(h.selected or 1, #rows)
    end
    if g_inputBinding ~= nil and g_inputBinding.setShowMouseCursor ~= nil then
        g_inputBinding:setShowMouseCursor(open)
    end
    self:setMoveHelpVisible(open)
end

function TabOrder:enterVehicle(vehicle)
    if vehicle == nil then
        return
    end
    if g_localPlayer ~= nil and g_localPlayer.requestToEnterVehicle ~= nil then
        g_localPlayer:requestToEnterVehicle(vehicle)
    else
        log("Could not enter vehicle from the list in this game version.")
    end
end

-- Keeps the whole window on screen
function TabOrder:clampPosition()
    local h = self.hud
    local w = TabOrder.LAYOUT.w
    h.x = clamp(h.x, 0, 1 - w)
    h.top = clamp(h.top, math.min(h.panelH, 1), 1)
end

function TabOrder:drawHud()
    local h = self.hud
    local L = TabOrder.LAYOUT
    local rows = self:buildRows()
    h.rows = rows
    h.hits = {}

    local total = #rows
    h.scroll = math.max(0, math.min(h.scroll, math.max(0, total - TabOrder.MAX_ROWS)))
    local visible = math.min(total, TabOrder.MAX_ROWS)
    local bodyRows = math.max(visible, 1)
    local scrollLineH = total > TabOrder.MAX_ROWS and L.hintLineH or 0
    local footerH = L.pad + #TabOrder.HINT_KEYS * L.hintLineH

    h.panelH = L.pad * 2 + L.headerH + bodyRows * L.rowH + scrollLineH + footerH
    self:clampPosition()

    local x, top = h.x, h.top
    local bottom = top - h.panelH
    local innerW = L.w - L.pad * 2

    -- background, header bar and top accent line
    drawFilledRect(x, bottom, L.w, h.panelH, 0.02, 0.03, 0.02, 0.82)
    local headerBottom = top - L.pad - L.headerH
    h.header = { x = x, y = headerBottom, w = L.w, h = top - headerBottom }
    if h.move ~= nil then
        drawFilledRect(x, headerBottom, L.w, top - headerBottom, 0.47, 0.73, 0.18, 0.30)
    elseif h.hoverHeader then
        drawFilledRect(x, headerBottom, L.w, top - headerBottom, 1, 1, 1, 0.06)
    end
    drawFilledRect(x, top - 0.002, L.w, 0.002, 0.47, 0.73, 0.18, 1)

    -- count text (right) and title (left, gets the rest of the width)
    local numSkipped = 0
    for _, row in ipairs(rows) do
        if self.skipped[row.key] then
            numSkipped = numSkipped + 1
        end
    end
    local countText
    if numSkipped > 0 then
        countText = string.format(TabOrder.getText("taborder_countSkipped"), total, numSkipped)
    else
        countText = string.format(TabOrder.getText("taborder_count"), total)
    end
    countText = fitText(L.hintSize, countText, innerW * 0.55)
    local countW = getTextWidth(L.hintSize, countText)
    local textY = top - L.pad - L.headerH * 0.70

    setTextAlignment(RenderText.ALIGN_RIGHT)
    setTextBold(false)
    setTextColor(0.75, 0.75, 0.75, 1)
    renderText(x + L.w - L.pad, textY, L.hintSize, countText)

    setTextAlignment(RenderText.ALIGN_LEFT)
    setTextBold(true)
    setTextColor(1, 1, 1, 1)
    renderText(x + L.pad, textY, L.titleSize,
        fitText(L.titleSize, TabOrder.getText("taborder_title"), innerW - countW - 0.01))
    setTextBold(false)

    -- rows
    local rowTop = headerBottom
    local current = self:getControlledVehicle()

    if total == 0 then
        setTextColor(0.8, 0.8, 0.8, 1)
        renderText(x + L.pad, rowTop - L.rowH * 0.72, L.textSize,
            fitText(L.textSize, TabOrder.getText("taborder_empty"), innerW))
    end

    local skipTag = TabOrder.getText("taborder_skipTag")
    local currentTag = TabOrder.getText("taborder_current")

    for i = 1, visible do
        local ri = i + h.scroll
        local row = rows[ri]
        local ry = rowTop - i * L.rowH
        h.hits[i] = { index = ri, x = x, y = ry, w = L.w, h = L.rowH }

        if h.drag ~= nil and ri == h.drag.from then
            drawFilledRect(x + 0.002, ry, L.w - 0.004, L.rowH, 0.85, 0.45, 0.10, 0.55)
        elseif ri == h.selected then
            drawFilledRect(x + 0.002, ry, L.w - 0.004, L.rowH, 0.47, 0.73, 0.18, 0.45)
        elseif ri == h.hover then
            drawFilledRect(x + 0.002, ry, L.w - 0.004, L.rowH, 1, 1, 1, 0.08)
        end

        if h.drag ~= nil and h.hover ~= nil and ri == h.hover and h.hover ~= h.drag.from then
            local lineY = (h.hover > h.drag.from) and ry or (ry + L.rowH - 0.002)
            drawFilledRect(x + 0.002, lineY, L.w - 0.004, 0.002, 1, 0.75, 0.2, 1)
        end

        local isCurrent = row.vehicle == current
        local isSkipped = self.skipped[row.key] == true
        setTextBold(isCurrent)
        if isSkipped then
            setTextColor(0.55, 0.55, 0.55, 1)
        else
            setTextColor(1, 1, 1, 1)
        end
        local label
        if isSkipped then
            label = string.format(" --   %s %s", skipTag, TabOrder.getVehicleName(row.vehicle))
        else
            label = string.format("%2d.  %s", ri, TabOrder.getVehicleName(row.vehicle))
        end
        if isCurrent then
            label = label .. "   " .. currentTag
        end
        renderText(x + L.pad, ry + L.rowH * 0.28, L.textSize, fitText(L.textSize, label, innerW))
        setTextBold(false)
    end

    local y = rowTop - bodyRows * L.rowH

    if scrollLineH > 0 then
        setTextColor(0.75, 0.75, 0.75, 1)
        setTextAlignment(RenderText.ALIGN_RIGHT)
        local scrollText = string.format(TabOrder.getText("taborder_scroll"), h.scroll + 1, h.scroll + visible, total)
        renderText(x + L.w - L.pad, y - L.hintLineH + 0.004, L.hintSize, fitText(L.hintSize, scrollText, innerW))
        setTextAlignment(RenderText.ALIGN_LEFT)
    end

    -- hints, bottom up
    setTextColor(0.75, 0.75, 0.75, 1)
    local n = #TabOrder.HINT_KEYS
    for i, key in ipairs(TabOrder.HINT_KEYS) do
        local hy = bottom + L.pad + (n - i) * L.hintLineH
        renderText(x + L.pad, hy, L.hintSize, fitText(L.hintSize, TabOrder.getText(key), innerW))
    end

    setTextColor(1, 1, 1, 1)
    setTextBold(false)
    setTextAlignment(RenderText.ALIGN_LEFT)
end

function TabOrder:rowAt(posX, posY)
    for _, hit in ipairs(self.hud.hits) do
        if posX >= hit.x and posX <= hit.x + hit.w and posY >= hit.y and posY <= hit.y + hit.h then
            return hit.index
        end
    end
    return nil
end

function TabOrder:isOverHeader(posX, posY)
    local hd = self.hud.header
    return hd ~= nil and posX >= hd.x and posX <= hd.x + hd.w and posY >= hd.y and posY <= hd.y + hd.h
end

function TabOrder:mouseEvent(posX, posY, isDown, isUp, button)
    if not self.isReady or not self.hud.isOpen or self:isGuiBlocking() then
        return
    end
    local h = self.hud

    -- moving the window
    if h.move ~= nil then
        h.x = posX - h.move.offX
        h.top = posY - h.move.offTop
        self:clampPosition()
        if isUp and button == MOUSE_LEFT then
            h.move = nil
            self:saveSettings()
        end
        return
    end

    h.hover = self:rowAt(posX, posY)
    h.hoverHeader = self:isOverHeader(posX, posY)

    if isDown and button == MOUSE_WHEEL_UP then
        h.scroll = math.max(0, h.scroll - 1)
    elseif isDown and button == MOUSE_WHEEL_DOWN then
        h.scroll = math.min(math.max(0, #h.rows - TabOrder.MAX_ROWS), h.scroll + 1)
    elseif isDown and button == MOUSE_LEFT then
        if h.hoverHeader then
            h.move = { offX = posX - h.x, offTop = posY - h.top }
        elseif h.hover ~= nil then
            h.selected = h.hover
            h.drag = { from = h.hover }
        end
    elseif isUp and button == MOUSE_LEFT then
        if h.drag ~= nil and h.hover ~= nil and h.hover ~= h.drag.from then
            self:moveRow(h.drag.from, h.hover)
        end
        h.drag = nil
    elseif isDown and button == MOUSE_MIDDLE then
        if h.hover ~= nil and h.rows[h.hover] ~= nil then
            h.selected = h.hover
            local key = h.rows[h.hover].key
            self:setSkipped(key, not self.skipped[key])
        end
    elseif isDown and button == MOUSE_RIGHT then
        if h.hoverHeader then
            h.x = TabOrder.LAYOUT.x
            h.top = TabOrder.LAYOUT.top
            self:clampPosition()
            self:saveSettings()
        elseif h.hover ~= nil and h.rows[h.hover] ~= nil then
            self:enterVehicle(h.rows[h.hover].vehicle)
        end
    end
end

function TabOrder:keyEvent(unicode, sym, modifier, isDown)
end

---------------------------------------------------------------------------
-- Input actions
---------------------------------------------------------------------------

function TabOrder:onActionToggleHud(actionName, inputValue)
    if not self.isReady then
        return
    end
    self:setHudOpen(not self.hud.isOpen)
end

function TabOrder:onActionMoveUp(actionName, inputValue)
    local h = self.hud
    if self.isReady and h.isOpen and h.selected ~= nil and h.selected > 1 then
        self:moveRow(h.selected, h.selected - 1)
    end
end

function TabOrder:onActionMoveDown(actionName, inputValue)
    local h = self.hud
    if self.isReady and h.isOpen and h.selected ~= nil then
        self:moveRow(h.selected, h.selected + 1)
    end
end

function TabOrder:onActionToggleSkip(actionName, inputValue)
    local h = self.hud
    if self.isReady and h.isOpen and h.selected ~= nil and h.rows[h.selected] ~= nil then
        local key = h.rows[h.selected].key
        self:setSkipped(key, not self.skipped[key])
    end
end

function TabOrder:setMoveHelpVisible(visible)
    if g_inputBinding == nil or g_inputBinding.setActionEventTextVisibility == nil then
        return
    end
    for _, action in ipairs({ "TABORDER_MOVE_UP", "TABORDER_MOVE_DOWN", "TABORDER_TOGGLE_SKIP" }) do
        for _, eventId in ipairs(self.eventIds[action] or {}) do
            g_inputBinding:setActionEventTextVisibility(eventId, visible)
        end
    end
end

function TabOrder.registerActionEvents()
    local self = TabOrder
    if g_inputBinding == nil or InputAction == nil or InputAction.TABORDER_TOGGLE_HUD == nil then
        return
    end
    self.eventIds = self.eventIds or {}

    local function register(actionName, callback, showText)
        local ok, eventId = g_inputBinding:registerActionEvent(InputAction[actionName], self, callback,
            false, true, false, true)
        if ok and eventId ~= nil then
            self.eventIds[actionName] = self.eventIds[actionName] or {}
            table.insert(self.eventIds[actionName], eventId)
            if GS_PRIO_VERY_LOW ~= nil and g_inputBinding.setActionEventTextPriority ~= nil then
                g_inputBinding:setActionEventTextPriority(eventId, GS_PRIO_VERY_LOW)
            end
            if g_inputBinding.setActionEventTextVisibility ~= nil then
                g_inputBinding:setActionEventTextVisibility(eventId, showText)
            end
        end
    end

    local hudOpen = self.hud ~= nil and self.hud.isOpen
    register("TABORDER_TOGGLE_HUD", TabOrder.onActionToggleHud, true)
    register("TABORDER_MOVE_UP", TabOrder.onActionMoveUp, hudOpen)
    register("TABORDER_MOVE_DOWN", TabOrder.onActionMoveDown, hudOpen)
    register("TABORDER_TOGGLE_SKIP", TabOrder.onActionToggleSkip, hudOpen)
end

---------------------------------------------------------------------------
-- Hooks (installed when the script is sourced)
---------------------------------------------------------------------------

-- Global (on foot) input context
if FSBaseMission ~= nil and FSBaseMission.registerActionEvents ~= nil then
    FSBaseMission.registerActionEvents = Utils.appendedFunction(FSBaseMission.registerActionEvents,
        function() TabOrder.registerActionEvents() end)
end
if PlayerInputComponent ~= nil and PlayerInputComponent.registerGlobalPlayerActionEvents ~= nil then
    PlayerInputComponent.registerGlobalPlayerActionEvents = Utils.appendedFunction(
        PlayerInputComponent.registerGlobalPlayerActionEvents,
        function() TabOrder.registerActionEvents() end)
end
-- Vehicle input context
if Enterable ~= nil and Enterable.onRegisterActionEvents ~= nil then
    Enterable.onRegisterActionEvents = Utils.appendedFunction(Enterable.onRegisterActionEvents,
        function(vehicle, isActiveForInput, isActiveForInputIgnoreSelection)
            if vehicle.isClient and isActiveForInputIgnoreSelection then
                TabOrder.registerActionEvents()
            end
        end)
end

-- Re-apply the order right before each Tab press
local function hookToggle(class)
    if class ~= nil and rawget(class, "toggleVehicle") ~= nil then
        class.toggleVehicle = Utils.prependedFunction(class.toggleVehicle, function()
            TabOrder:applySort()
        end)
        return true
    end
    return false
end
if not hookToggle(FSBaseMission) then
    hookToggle(BaseMission)
end

-- Keep the camera still while the list is open.
-- Mouse look is ignored (a gamepad stick still works); scroll-wheel zoom is ignored
-- so the wheel only scrolls the list.
local function blockMouseLook(class, fnName)
    if class == nil or class[fnName] == nil then
        return
    end
    local original = class[fnName]
    class[fnName] = function(self, actionName, inputValue, callbackState, isAnalog, isMouse, ...)
        if isMouse and TabOrder.isCameraLocked() then
            return
        end
        return original(self, actionName, inputValue, callbackState, isAnalog, isMouse, ...)
    end
end
local function blockZoom(class, fnName)
    if class == nil or class[fnName] == nil then
        return
    end
    local original = class[fnName]
    class[fnName] = function(...)
        if TabOrder.isCameraLocked() then
            return
        end
        return original(...)
    end
end
blockMouseLook(VehicleCamera, "actionEventLookUpDown")
blockMouseLook(VehicleCamera, "actionEventLookLeftRight")
blockMouseLook(PlayerInputComponent, "onInputLookUpDown")
blockMouseLook(PlayerInputComponent, "onInputLookLeftRight")
blockZoom(Enterable, "actionEventCameraZoomInOut")
blockZoom(PlayerInputComponent, "onInputZoomInOut")

addModEventListener(TabOrder)
