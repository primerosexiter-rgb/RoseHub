--[[
    ROSE XITER - Studio Training & Diagnostics Edition
    Install as a LocalScript in StarterPlayer > StarterPlayerScripts.

    This is for a Roblox experience you own/control. It is NOT an executor
    payload and does not hook, inject into, or modify live Blox Fruits.

    NPC training setup:
      1. Create NPC Models in Workspace with a Humanoid and HumanoidRootPart.
      2. Tag each NPC Model with CollectionService tag: "TrainingTarget".
      3. The Combat tab can then aim-assist toward those tagged NPCs only.

    Players/NPC/Both in Diagnostics changes the diagnostic population filter.
    Player characters are never aim-assist targets and are never highlighted.
]]

local Players = game:GetService("Players")
local UIS = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local CollectionService = game:GetService("CollectionService")
local Debris = game:GetService("Debris")
local HttpService = game:GetService("HttpService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui = LocalPlayer:WaitForChild("PlayerGui")

local GUI_NAME = "RoseXiter"
local previous = PlayerGui:FindFirstChild(GUI_NAME)
if previous then previous:Destroy() end

local C = {
    bg = Color3.fromRGB(14, 13, 20),
    panel = Color3.fromRGB(23, 21, 32),
    panel2 = Color3.fromRGB(31, 28, 43),
    line = Color3.fromRGB(62, 53, 82),
    purple = Color3.fromRGB(157, 105, 242),
    purple2 = Color3.fromRGB(112, 72, 186),
    white = Color3.fromRGB(244, 240, 250),
    muted = Color3.fromRGB(164, 156, 181),
    green = Color3.fromRGB(105, 220, 153),
    red = Color3.fromRGB(240, 105, 125),
    blue = Color3.fromRGB(100, 170, 255),
}

local settings = {
    aimEnabled = false,
    fovVisible = true,
    fovRadius = 140,
    aimRange = 500,
    prediction = 0.12,
    smoothness = 8,
    normalSpeed = 16,
    dashSpeed = 85,
    dashDuration = 0.18,
    targetMode = "NPC",
    npcHighlights = false,
    showPing = true,
}

local savedPreset = nil
local keybinds = {
    menu = Enum.KeyCode.RightShift,
    aim = Enum.KeyCode.Q,
    dash = Enum.KeyCode.E,
    fov = Enum.KeyCode.F,
}
local capturingBind = nil
local alive = true
local currentTab = "Combat"
local npcHighlights = {}
local currentCharacter, humanoid, rootPart

local function make(className, props, parent)
    local obj = Instance.new(className)
    for key, value in pairs(props or {}) do
        obj[key] = value
    end
    obj.Parent = parent
    return obj
end

local function corner(obj, radius)
    make("UICorner", {CornerRadius = UDim.new(0, radius or 8)}, obj)
end

local function stroke(obj, color, thickness, transparency)
    make("UIStroke", {
        Color = color or C.line,
        Thickness = thickness or 1,
        Transparency = transparency or 0,
    }, obj)
end

local function label(parent, text, size, color, font)
    return make("TextLabel", {
        BackgroundTransparency = 1,
        Text = text,
        TextColor3 = color or C.white,
        Font = font or Enum.Font.Gotham,
        TextSize = size or 13,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Center,
        TextWrapped = false,
    }, parent)
end

local gui = make("ScreenGui", {
    Name = GUI_NAME,
    ResetOnSpawn = false,
    IgnoreGuiInset = false,
    DisplayOrder = 50,
    ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, PlayerGui)

local main = make("Frame", {
    Name = "Main",
    Size = UDim2.fromOffset(700, 510),
    Position = UDim2.new(0.5, -350, 0.5, -255),
    BackgroundColor3 = C.bg,
    BorderSizePixel = 0,
}, gui)
corner(main, 13)
stroke(main, C.line, 1.4)

local top = make("Frame", {
    Name = "TopBar",
    Size = UDim2.new(1, 0, 0, 64),
    BackgroundColor3 = C.panel,
    BorderSizePixel = 0,
}, main)
corner(top, 13)

local logo = make("Frame", {
    Size = UDim2.fromOffset(38, 38),
    Position = UDim2.fromOffset(16, 13),
    BackgroundColor3 = C.purple2,
    BorderSizePixel = 0,
}, top)
corner(logo, 10)
label(logo, "R", 22, C.white, Enum.Font.GothamBlack).Size = UDim2.fromScale(1, 1)

local title = label(top, "ROSE XITER", 18, C.white, Enum.Font.GothamBold)
title.Position = UDim2.fromOffset(64, 10)
title.Size = UDim2.fromOffset(240, 24)
local subtitle = label(top, "STUDIO TRAINING  /  DIAGNOSTICS", 9, C.muted, Enum.Font.GothamMedium)
subtitle.Position = UDim2.fromOffset(65, 34)
subtitle.Size = UDim2.fromOffset(260, 16)

local pingLabel = label(top, "PING: --", 11, C.green, Enum.Font.GothamBold)
pingLabel.AnchorPoint = Vector2.new(1, 0)
pingLabel.Position = UDim2.new(1, -58, 0, 23)
pingLabel.Size = UDim2.fromOffset(100, 20)
pingLabel.TextXAlignment = Enum.TextXAlignment.Right

local closeButton = make("TextButton", {
    Size = UDim2.fromOffset(30, 30),
    Position = UDim2.new(1, -42, 0, 17),
    BackgroundColor3 = Color3.fromRGB(66, 43, 80),
    Text = "×",
    TextColor3 = C.white,
    Font = Enum.Font.GothamBold,
    TextSize = 21,
    AutoButtonColor = true,
}, top)
corner(closeButton, 8)
closeButton.MouseButton1Click:Connect(function() main.Visible = false end)

local sidebar = make("Frame", {
    Name = "Sidebar",
    Position = UDim2.fromOffset(12, 77),
    Size = UDim2.new(0, 150, 1, -90),
    BackgroundColor3 = C.panel,
    BorderSizePixel = 0,
}, main)
corner(sidebar, 10)

local sideLayout = make("UIListLayout", {
    Padding = UDim.new(0, 7),
    SortOrder = Enum.SortOrder.LayoutOrder,
}, sidebar)
sideLayout.Padding = UDim.new(0, 7)
make("UIPadding", {
    PaddingTop = UDim.new(0, 12),
    PaddingLeft = UDim.new(0, 10),
    PaddingRight = UDim.new(0, 10),
}, sidebar)

local content = make("Frame", {
    Name = "Content",
    Position = UDim2.fromOffset(174, 77),
    Size = UDim2.new(1, -186, 1, -90),
    BackgroundTransparency = 1,
}, main)

local pages = {}
local tabButtons = {}
local function makePage(name)
    local page = make("ScrollingFrame", {
        Name = name,
        Size = UDim2.fromScale(1, 1),
        BackgroundColor3 = C.panel,
        BorderSizePixel = 0,
        ScrollBarThickness = 4,
        ScrollBarImageColor3 = C.purple,
        CanvasSize = UDim2.new(0, 0, 0, 0),
        AutomaticCanvasSize = Enum.AutomaticSize.Y,
        Visible = name == currentTab,
    }, content)
    corner(page, 10)
    make("UIPadding", {
        PaddingTop = UDim.new(0, 13),
        PaddingBottom = UDim.new(0, 14),
        PaddingLeft = UDim.new(0, 13),
        PaddingRight = UDim.new(0, 13),
    }, page)
    make("UIListLayout", {
        Padding = UDim.new(0, 9),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, page)
    pages[name] = page
    return page
end

local function switchTab(name)
    currentTab = name
    for tabName, page in pairs(pages) do
        page.Visible = tabName == name
        local button = tabButtons[tabName]
        if button then
            button.BackgroundColor3 = tabName == name and C.purple2 or C.panel2
            button.TextColor3 = tabName == name and C.white or C.muted
        end
    end
end

local function makeTab(name, iconText, order)
    local button = make("TextButton", {
        Name = name .. "Tab",
        Size = UDim2.new(1, 0, 0, 39),
        BackgroundColor3 = name == currentTab and C.purple2 or C.panel2,
        Text = iconText .. "   " .. name,
        TextColor3 = name == currentTab and C.white or C.muted,
        Font = Enum.Font.GothamSemibold,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        LayoutOrder = order,
        AutoButtonColor = true,
    }, sidebar)
    corner(button, 8)
    make("UIPadding", {PaddingLeft = UDim.new(0, 11)}, button)
    tabButtons[name] = button
    button.MouseButton1Click:Connect(function() switchTab(name) end)
end

makeTab("Combat", "◎", 1)
makeTab("Movement", "↗", 2)
makeTab("Diagnostics", "⌁", 3)
makeTab("Keybinds", "⌨", 4)
makeTab("Settings", "⚙", 5)

local combatPage = makePage("Combat")
local movementPage = makePage("Movement")
local diagnosticsPage = makePage("Diagnostics")
local keybindPage = makePage("Keybinds")
local settingsPage = makePage("Settings")

local function section(parent, text)
    local holder = make("Frame", {
        Size = UDim2.new(1, 0, 0, 28),
        BackgroundTransparency = 1,
    }, parent)
    local t = label(holder, text:upper(), 10, C.purple, Enum.Font.GothamBold)
    t.Size = UDim2.fromScale(1, 1)
    return holder
end

local function row(parent, height)
    local holder = make("Frame", {
        Size = UDim2.new(1, 0, 0, height or 52),
        BackgroundColor3 = C.panel2,
        BorderSizePixel = 0,
    }, parent)
    corner(holder, 8)
    return holder
end

local function addDescription(parent, text)
    local t = label(parent, text, 10, C.muted)
    t.Position = UDim2.fromOffset(12, 27)
    t.Size = UDim2.new(1, -150, 0, 16)
    return t
end

local function addToggle(parent, name, description, initial, callback)
    local holder = row(parent, 54)
    local nameLabel = label(holder, name, 12, C.white, Enum.Font.GothamSemibold)
    nameLabel.Position = UDim2.fromOffset(12, 6)
    nameLabel.Size = UDim2.new(1, -120, 0, 20)
    if description then addDescription(holder, description) end
    local value = initial == true
    local button = make("TextButton", {
        Size = UDim2.fromOffset(66, 28),
        Position = UDim2.new(1, -78, 0.5, -14),
        BackgroundColor3 = value and C.purple or Color3.fromRGB(64, 60, 74),
        Text = value and "ON" or "OFF",
        TextColor3 = C.white,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
    }, holder)
    corner(button, 7)
    local function setValue(newValue, silent)
        value = newValue == true
        button.Text = value and "ON" or "OFF"
        button.BackgroundColor3 = value and C.purple or Color3.fromRGB(64, 60, 74)
        if callback and not silent then callback(value) end
    end
    button.MouseButton1Click:Connect(function() setValue(not value, false) end)
    return setValue, function() return value end
end

local function addSlider(parent, name, description, minValue, maxValue, initial, step, decimals, callback)
    local holder = row(parent, 67)
    local nameLabel = label(holder, name, 12, C.white, Enum.Font.GothamSemibold)
    nameLabel.Position = UDim2.fromOffset(12, 5)
    nameLabel.Size = UDim2.new(1, -160, 0, 19)
    if description then
        local d = label(holder, description, 9, C.muted)
        d.Position = UDim2.fromOffset(12, 25)
        d.Size = UDim2.new(1, -170, 0, 15)
    end
    local box = make("TextBox", {
        Size = UDim2.fromOffset(76, 28),
        Position = UDim2.new(1, -88, 0, 8),
        BackgroundColor3 = C.bg,
        TextColor3 = C.white,
        PlaceholderColor3 = C.muted,
        Text = tostring(initial),
        ClearTextOnFocus = false,
        Font = Enum.Font.GothamBold,
        TextSize = 11,
    }, holder)
    corner(box, 6)
    stroke(box, C.line, 1)
    local minus = make("TextButton", {
        Size = UDim2.fromOffset(27, 22),
        Position = UDim2.new(1, -148, 0, 11),
        BackgroundColor3 = C.purple2,
        Text = "−",
        TextColor3 = C.white,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
    }, holder)
    corner(minus, 5)
    local plus = make("TextButton", {
        Size = UDim2.fromOffset(27, 22),
        Position = UDim2.new(1, -117, 0, 11),
        BackgroundColor3 = C.purple2,
        Text = "+",
        TextColor3 = C.white,
        Font = Enum.Font.GothamBold,
        TextSize = 15,
    }, holder)
    corner(plus, 5)
    local value = initial
    local function formatValue(v)
        if decimals == 0 then return tostring(math.floor(v + 0.5)) end
        return string.format("%." .. tostring(decimals or 2) .. "f", v)
    end
    local function setValue(v, silent)
        v = tonumber(v)
        if not v then
            box.Text = formatValue(value)
            return
        end
        v = math.clamp(v, minValue, maxValue)
        if step and step > 0 then v = math.floor((v / step) + 0.5) * step end
        value = math.clamp(v, minValue, maxValue)
        box.Text = formatValue(value)
        if callback and not silent then callback(value) end
    end
    box.FocusLost:Connect(function() setValue(box.Text, false) end)
    minus.MouseButton1Click:Connect(function() setValue(value - (step or 1), false) end)
    plus.MouseButton1Click:Connect(function() setValue(value + (step or 1), false) end)
    return setValue, function() return value end
end

local function addChoice(parent, name, description, options, initial, callback)
    local holder = row(parent, 66)
    local nameLabel = label(holder, name, 12, C.white, Enum.Font.GothamSemibold)
    nameLabel.Position = UDim2.fromOffset(12, 6)
    nameLabel.Size = UDim2.new(1, -20, 0, 18)
    local d = label(holder, description or "", 9, C.muted)
    d.Position = UDim2.fromOffset(12, 27)
    d.Size = UDim2.new(1, -20, 0, 14)
    local buttonHolder = make("Frame", {
        BackgroundTransparency = 1,
        Size = UDim2.new(1, -20, 0, 25),
        Position = UDim2.fromOffset(10, 38),
    }, holder)
    local layout = make("UIListLayout", {
        FillDirection = Enum.FillDirection.Horizontal,
        Padding = UDim.new(0, 6),
        SortOrder = Enum.SortOrder.LayoutOrder,
    }, buttonHolder)
    local setters = {}
    local value = initial
    for i, option in ipairs(options) do
        local b = make("TextButton", {
            Size = UDim2.new(1 / #options, -6, 1, 0),
            BackgroundColor3 = option == value and C.purple2 or C.bg,
            Text = option,
            TextColor3 = option == value and C.white or C.muted,
            Font = Enum.Font.GothamSemibold,
            TextSize = 10,
            LayoutOrder = i,
        }, buttonHolder)
        corner(b, 6)
        setters[option] = function()
            value = option
            for opt, update in pairs(setters) do update(opt == value) end
            if callback then callback(value) end
        end
        b.MouseButton1Click:Connect(setters[option])
        local oldSetter = setters[option]
        setters[option] = function(active)
            b.BackgroundColor3 = active and C.purple2 or C.bg
            b.TextColor3 = active and C.white or C.muted
        end
        if option == value then oldSetter() end
    end
    return function(v)
        if table.find(options, v) then
            value = v
            for opt, update in pairs(setters) do update(opt == value) end
            if callback then callback(value) end
        end
    end, function() return value end
end

local settingSetters = {}

section(combatPage, "NPC training aim assist")
local aimToggleSet
local fovToggleSet
local npcAimInfo = row(combatPage, 46)
local infoText = label(npcAimInfo, "Aim assist only tracks Workspace NPC models tagged 'TrainingTarget'.", 10, C.muted)
infoText.Position = UDim2.fromOffset(12, 0)
infoText.Size = UDim2.new(1, -24, 1, 0)
infoText.TextWrapped = true

section(combatPage, "Assist controls")
aimToggleSet = addToggle(combatPage, "NPC aim assist", "Camera assistance for tagged training NPCs only.", false, function(v)
    settings.aimEnabled = v
end)
fovToggleSet = addToggle(combatPage, "Show FOV circle", "Visual radius guide around the screen centre.", true, function(v)
    settings.fovVisible = v
end)
settingSetters.fovRadius = addSlider(combatPage, "FOV radius", "Screen radius in pixels.", 40, 450, settings.fovRadius, 10, 0, function(v)
    settings.fovRadius = v
end)
settingSetters.aimRange = addSlider(combatPage, "Aim range", "Maximum distance to a training NPC, in studs.", 25, 2000, settings.aimRange, 25, 0, function(v)
    settings.aimRange = v
end)
settingSetters.prediction = addSlider(combatPage, "Prediction", "Lead time in seconds, based on NPC velocity.", 0, 0.5, settings.prediction, 0.01, 2, function(v)
    settings.prediction = v
end)
settingSetters.smoothness = addSlider(combatPage, "Smoothness", "Higher values make camera movement slower.", 1, 30, settings.smoothness, 1, 0, function(v)
    settings.smoothness = v
end)

section(movementPage, "Local character movement")
local moveNote = row(movementPage, 48)
local moveText = label(moveNote, "For movement testing in your own Studio experience. Server scripts may enforce their own values.", 10, C.muted)
moveText.Position = UDim2.fromOffset(12, 4)
moveText.Size = UDim2.new(1, -24, 1, -8)
moveText.TextWrapped = true
settingSetters.normalSpeed = addSlider(movementPage, "Normal walk speed", "Applied to your own test character.", 0, 100, settings.normalSpeed, 1, 0, function(v)
    settings.normalSpeed = v
    if humanoid and humanoid.Parent then humanoid.WalkSpeed = v end
end)
settingSetters.dashSpeed = addSlider(movementPage, "Dash speed", "Horizontal dash velocity in studs per second.", 10, 180, settings.dashSpeed, 5, 0, function(v)
    settings.dashSpeed = v
end)
settingSetters.dashDuration = addSlider(movementPage, "Dash duration", "Dash length in seconds.", 0.05, 0.8, settings.dashDuration, 0.05, 2, function(v)
    settings.dashDuration = v
end)
local dashHint = row(movementPage, 45)
local dashHintText = label(dashHint, "Press the configured Dash key to perform a short test dash.", 10, C.muted)
dashHintText.Position = UDim2.fromOffset(12, 0)
dashHintText.Size = UDim2.new(1, -24, 1, 0)

section(diagnosticsPage, "Population filter")
local targetModeSet = addChoice(diagnosticsPage, "Target category", "Filters diagnostic counts only; it does not target players.", {"NPC", "Players", "Both"}, settings.targetMode, function(v)
    settings.targetMode = v
end)
section(diagnosticsPage, "Live diagnostics")
local npcCountRow = row(diagnosticsPage, 43)
local npcCountLabel = label(npcCountRow, "Tagged training NPCs: 0", 12, C.white, Enum.Font.GothamSemibold)
npcCountLabel.Position = UDim2.fromOffset(12, 0)
npcCountLabel.Size = UDim2.new(1, -24, 1, 0)
local playerCountRow = row(diagnosticsPage, 43)
local playerCountLabel = label(playerCountRow, "Other players: 0", 12, C.white, Enum.Font.GothamSemibold)
playerCountLabel.Position = UDim2.fromOffset(12, 0)
playerCountLabel.Size = UDim2.new(1, -24, 1, 0)
local totalCountRow = row(diagnosticsPage, 43)
local totalCountLabel = label(totalCountRow, "Selected population: 0", 12, C.purple, Enum.Font.GothamBold)
totalCountLabel.Position = UDim2.fromOffset(12, 0)
totalCountLabel.Size = UDim2.new(1, -24, 1, 0)
local speedReadRow = row(diagnosticsPage, 43)
local speedReadLabel = label(speedReadRow, "Your current speed: --", 12, C.white, Enum.Font.GothamSemibold)
speedReadLabel.Position = UDim2.fromOffset(12, 0)
speedReadLabel.Size = UDim2.new(1, -24, 1, 0)
local diagnosticWarning = row(diagnosticsPage, 54)
local warningText = label(diagnosticWarning, "Player characters are counted only. No player ESP or player aiming is implemented.", 10, C.muted)
warningText.Position = UDim2.fromOffset(12, 4)
warningText.Size = UDim2.new(1, -24, 1, -8)
warningText.TextWrapped = true

section(keybindPage, "Keyboard shortcuts")
local keybindRows = {}
local function keyName(code)
    return code and code.Name or "Unbound"
end
local function addKeybindRow(id, titleText, description)
    local holder = row(keybindPage, 58)
    local nameLabel = label(holder, titleText, 12, C.white, Enum.Font.GothamSemibold)
    nameLabel.Position = UDim2.fromOffset(12, 5)
    nameLabel.Size = UDim2.new(1, -140, 0, 19)
    local d = label(holder, description, 9, C.muted)
    d.Position = UDim2.fromOffset(12, 28)
    d.Size = UDim2.new(1, -145, 0, 15)
    local b = make("TextButton", {
        Size = UDim2.fromOffset(108, 30),
        Position = UDim2.new(1, -120, 0.5, -15),
        BackgroundColor3 = C.purple2,
        Text = keyName(keybinds[id]),
        TextColor3 = C.white,
        Font = Enum.Font.GothamBold,
        TextSize = 10,
    }, holder)
    corner(b, 7)
    keybindRows[id] = b
    b.MouseButton1Click:Connect(function()
        capturingBind = id
        b.Text = "Press a key..."
        b.BackgroundColor3 = C.purple
    end)
end
addKeybindRow("menu", "Open / close menu", "Toggle the Rose Xiter window.")
addKeybindRow("aim", "NPC aim assist", "Enable or disable training NPC aim assist.")
addKeybindRow("dash", "Dash", "Perform a test dash with your configured speed.")
addKeybindRow("fov", "FOV circle", "Show or hide the FOV guide.")
local keyHelp = row(keybindPage, 47)
local keyHelpText = label(keyHelp, "Click a key button, then press any keyboard key to rebind it.", 10, C.muted)
keyHelpText.Position = UDim2.fromOffset(12, 0)
keyHelpText.Size = UDim2.new(1, -24, 1, 0)

section(settingsPage, "Configuration")
local showPingToggleSet
showPingToggleSet = addToggle(settingsPage, "Show ping", "Display your local network ping in the title bar.", settings.showPing, function(v)
    settings.showPing = v
    pingLabel.Visible = v
end)
local configNote = row(settingsPage, 52)
local configText = label(configNote, "Save stores a preset for this play session. It does not persist after leaving the game.", 10, C.muted)
configText.Position = UDim2.fromOffset(12, 3)
configText.Size = UDim2.new(1, -24, 1, -6)
configText.TextWrapped = true
local configButtons = make("Frame", {
    Size = UDim2.new(1, 0, 0, 38),
    BackgroundTransparency = 1,
}, settingsPage)
local saveButton = make("TextButton", {
    Size = UDim2.new(0.5, -5, 1, 0),
    BackgroundColor3 = C.purple2,
    Text = "SAVE PRESET",
    TextColor3 = C.white,
    Font = Enum.Font.GothamBold,
    TextSize = 10,
}, configButtons)
corner(saveButton, 7)
local loadButton = make("TextButton", {
    Size = UDim2.new(0.5, -5, 1, 0),
    Position = UDim2.new(0.5, 5, 0, 0),
    BackgroundColor3 = C.panel2,
    Text = "LOAD PRESET",
    TextColor3 = C.white,
    Font = Enum.Font.GothamBold,
    TextSize = 10,
}, configButtons)
corner(loadButton, 7)
local presetStatus = label(settingsPage, "No preset saved yet.", 10, C.muted)
presetStatus.Size = UDim2.new(1, 0, 0, 20)

local resetButton = make("TextButton", {
    Size = UDim2.new(1, 0, 0, 36),
    BackgroundColor3 = Color3.fromRGB(77, 42, 62),
    Text = "RESET SETTINGS",
    TextColor3 = C.white,
    Font = Enum.Font.GothamBold,
    TextSize = 10,
}, settingsPage)
corner(resetButton, 7)

-- FOV ring, deliberately visual-only.
local fovCircle = make("Frame", {
    Name = "FOVCircle",
    AnchorPoint = Vector2.new(0.5, 0.5),
    Position = UDim2.fromScale(0.5, 0.5),
    Size = UDim2.fromOffset(settings.fovRadius * 2, settings.fovRadius * 2),
    BackgroundTransparency = 1,
    Visible = settings.fovVisible,
    ZIndex = 2,
}, gui)
corner(fovCircle, 1000)
stroke(fovCircle, C.purple, 1.5, 0.08)

local function getModelRoot(model)
    if not model or not model:IsA("Model") then return nil end
    return model:FindFirstChild("HumanoidRootPart") or model.PrimaryPart or model:FindFirstChild("Head")
end

local function getNpcHumanoid(model)
    if not model or not model:IsA("Model") then return nil end
    return model:FindFirstChildOfClass("Humanoid")
end

local function isLiveTrainingNpc(model)
    if not model or not model:IsDescendantOf(workspace) then return false end
    if Players:GetPlayerFromCharacter(model) then return false end
    local h = getNpcHumanoid(model)
    local r = getModelRoot(model)
    return h ~= nil and h.Health > 0 and r ~= nil
end

local function clearHighlights()
    for model, h in pairs(npcHighlights) do
        if h and h.Parent then h:Destroy() end
        npcHighlights[model] = nil
    end
end

local function refreshNpcHighlights()
    if not settings.npcHighlights then
        clearHighlights()
        return
    end
    local seen = {}
    for _, model in ipairs(CollectionService:GetTagged("TrainingTarget")) do
        if isLiveTrainingNpc(model) then
            seen[model] = true
            if not npcHighlights[model] then
                local h = Instance.new("Highlight")
                h.Name = "RoseXiterTrainingHighlight"
                h.Adornee = model
                h.FillColor = C.purple
                h.OutlineColor = C.white
                h.FillTransparency = 0.82
                h.OutlineTransparency = 0.08
                h.DepthMode = Enum.HighlightDepthMode.Occluded
                h.Parent = gui
                npcHighlights[model] = h
            end
        end
    end
    for model, h in pairs(npcHighlights) do
        if not seen[model] then
            if h then h:Destroy() end
            npcHighlights[model] = nil
        end
    end
end

section(combatPage, "Training visualisation")
local npcHighlightToggleSet
npcHighlightToggleSet = addToggle(combatPage, "Highlight tagged NPCs", "Outline TrainingTarget models for test debugging.", false, function(v)
    settings.npcHighlights = v
    refreshNpcHighlights()
end)

local function refreshMovementCharacter(character)
    currentCharacter = character
    humanoid = character and character:WaitForChild("Humanoid", 8) or nil
    rootPart = character and character:WaitForChild("HumanoidRootPart", 8) or nil
    if humanoid then
        humanoid.WalkSpeed = settings.normalSpeed
    end
end

if LocalPlayer.Character then
    task.spawn(refreshMovementCharacter, LocalPlayer.Character)
end
LocalPlayer.CharacterAdded:Connect(refreshMovementCharacter)

local dashBusy = false
local function performDash()
    if dashBusy or not humanoid or not rootPart or humanoid.Health <= 0 then return end
    dashBusy = true
    local direction = humanoid.MoveDirection
    if direction.Magnitude < 0.05 then
        local camera = workspace.CurrentCamera
        if camera then
            direction = Vector3.new(camera.CFrame.LookVector.X, 0, camera.CFrame.LookVector.Z)
        end
    end
    if direction.Magnitude < 0.05 then
        dashBusy = false
        return
    end
    direction = direction.Unit
    local attachment = Instance.new("Attachment")
    attachment.Name = "RoseXiterDashAttachment"
    attachment.Parent = rootPart
    local velocity = Instance.new("LinearVelocity")
    velocity.Name = "RoseXiterDashVelocity"
    velocity.Attachment0 = attachment
    velocity.RelativeTo = Enum.ActuatorRelativeTo.World
    velocity.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
    velocity.VectorVelocity = direction * settings.dashSpeed
    velocity.MaxForce = 100000
    velocity.Parent = rootPart
    task.delay(settings.dashDuration, function()
        if velocity then velocity:Destroy() end
        if attachment then attachment:Destroy() end
        dashBusy = false
    end)
end

local function findBestTrainingNpc()
    local camera = workspace.CurrentCamera
    if not camera or not rootPart then return nil end
    local viewport = camera.ViewportSize
    local screenCenter = Vector2.new(viewport.X / 2, viewport.Y / 2)
    local bestModel, bestScore = nil, math.huge
    for _, model in ipairs(CollectionService:GetTagged("TrainingTarget")) do
        if isLiveTrainingNpc(model) then
            local targetRoot = getModelRoot(model)
            local worldDistance = (targetRoot.Position - rootPart.Position).Magnitude
            if worldDistance <= settings.aimRange then
                local screenPoint, onScreen = camera:WorldToViewportPoint(targetRoot.Position)
                if onScreen and screenPoint.Z > 0 then
                    local screenDistance = (Vector2.new(screenPoint.X, screenPoint.Y) - screenCenter).Magnitude
                    if screenDistance <= settings.fovRadius and screenDistance < bestScore then
                        bestModel = model
                        bestScore = screenDistance
                    end
                end
            end
        end
    end
    return bestModel
end

RunService.RenderStepped:Connect(function()
    if not alive then return end
    fovCircle.Size = UDim2.fromOffset(settings.fovRadius * 2, settings.fovRadius * 2)
    fovCircle.Visible = settings.fovVisible
    if settings.aimEnabled then
        local camera = workspace.CurrentCamera
        local model = findBestTrainingNpc()
        if camera and model then
            local targetRoot = getModelRoot(model)
            if targetRoot then
                local predictedPosition = targetRoot.Position + targetRoot.AssemblyLinearVelocity * settings.prediction
                local desired = CFrame.lookAt(camera.CFrame.Position, predictedPosition)
                local alpha = 1 / math.max(settings.smoothness, 1)
                camera.CFrame = camera.CFrame:Lerp(desired, alpha)
            end
        end
    end
end)

local function getCounts()
    local npcCount = 0
    for _, model in ipairs(CollectionService:GetTagged("TrainingTarget")) do
        if isLiveTrainingNpc(model) then npcCount += 1 end
    end
    local playerCount = math.max(0, #Players:GetPlayers() - 1)
    return npcCount, playerCount
end

local function updateDiagnostics()
    local npcCount, playerCount = getCounts()
    npcCountLabel.Text = "Tagged training NPCs: " .. tostring(npcCount)
    playerCountLabel.Text = "Other players: " .. tostring(playerCount)
    local selected = 0
    if settings.targetMode == "NPC" then selected = npcCount
    elseif settings.targetMode == "Players" then selected = playerCount
    else selected = npcCount + playerCount end
    totalCountLabel.Text = "Selected population (" .. settings.targetMode .. "): " .. tostring(selected)
    if humanoid and humanoid.Parent then
        speedReadLabel.Text = string.format("Your current speed: %.1f studs/s setting", humanoid.WalkSpeed)
    else
        speedReadLabel.Text = "Your current speed: character unavailable"
    end
end

local function setKeybindLabel(id)
    local b = keybindRows[id]
    if b then
        b.Text = keyName(keybinds[id])
        b.BackgroundColor3 = C.purple2
    end
end

local function handleBoundAction(id)
    if id == "menu" then
        main.Visible = not main.Visible
    elseif id == "aim" then
        settings.aimEnabled = not settings.aimEnabled
        aimToggleSet(settings.aimEnabled, true)
    elseif id == "dash" then
        performDash()
    elseif id == "fov" then
        settings.fovVisible = not settings.fovVisible
        fovToggleSet(settings.fovVisible, true)
    end
end

UIS.InputBegan:Connect(function(input, processed)
    if processed then return end
    if input.UserInputType ~= Enum.UserInputType.Keyboard then return end
    if capturingBind then
        local id = capturingBind
        capturingBind = nil
        keybinds[id] = input.KeyCode
        setKeybindLabel(id)
        return
    end
    for id, keyCode in pairs(keybinds) do
        if input.KeyCode == keyCode then
            handleBoundAction(id)
            break
        end
    end
end)

-- Draggable header
local dragging = false
local dragInput, dragStart, startPosition
 top.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        dragging = true
        dragStart = input.Position
        startPosition = main.Position
        input.Changed:Connect(function()
            if input.UserInputState == Enum.UserInputState.End then dragging = false end
        end)
    end
end)
top.InputChanged:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch then
        dragInput = input
    end
end)
UIS.InputChanged:Connect(function(input)
    if dragging and (input == dragInput or input.UserInputType == Enum.UserInputType.Touch) then
        local delta = input.Position - dragStart
        main.Position = UDim2.new(
            startPosition.X.Scale, startPosition.X.Offset + delta.X,
            startPosition.Y.Scale, startPosition.Y.Offset + delta.Y
        )
    end
end)

local function snapshotSettings()
    local s = {}
    for k, v in pairs(settings) do s[k] = v end
    local binds = {}
    for k, v in pairs(keybinds) do binds[k] = v.Name end
    return {settings = s, keybinds = binds}
end

local function applySnapshot(snapshot)
    if type(snapshot) ~= "table" or type(snapshot.settings) ~= "table" then return false end
    for k, v in pairs(snapshot.settings) do
        if settings[k] ~= nil and type(v) == type(settings[k]) then settings[k] = v end
    end
    if type(snapshot.keybinds) == "table" then
        for k, v in pairs(snapshot.keybinds) do
            if keybinds[k] and typeof(v) == "string" and Enum.KeyCode[v] then
                keybinds[k] = Enum.KeyCode[v]
                setKeybindLabel(k)
            end
        end
    end
    for key, setter in pairs(settingSetters) do
        if settings[key] ~= nil then setter(settings[key], true) end
    end
    if humanoid and humanoid.Parent then humanoid.WalkSpeed = settings.normalSpeed end
    aimToggleSet(settings.aimEnabled, true)
    fovToggleSet(settings.fovVisible, true)
    fovCircle.Visible = settings.fovVisible
    targetModeSet(settings.targetMode)
    showPingToggleSet(settings.showPing, true)
    npcHighlightToggleSet(settings.npcHighlights, true)
    pingLabel.Visible = settings.showPing
    refreshNpcHighlights()
    return true
end

saveButton.MouseButton1Click:Connect(function()
    savedPreset = snapshotSettings()
    presetStatus.Text = "Preset saved for this play session."
    presetStatus.TextColor3 = C.green
end)
loadButton.MouseButton1Click:Connect(function()
    if savedPreset and applySnapshot(savedPreset) then
        presetStatus.Text = "Preset loaded."
        presetStatus.TextColor3 = C.green
    else
        presetStatus.Text = "Save a preset first."
        presetStatus.TextColor3 = C.red
    end
end)
resetButton.MouseButton1Click:Connect(function()
    settings.aimEnabled = false
    settings.fovVisible = true
    settings.fovRadius = 140
    settings.aimRange = 500
    settings.prediction = 0.12
    settings.smoothness = 8
    settings.normalSpeed = 16
    settings.dashSpeed = 85
    settings.dashDuration = 0.18
    settings.targetMode = "NPC"
    settings.npcHighlights = false
    settings.showPing = true
    keybinds.menu = Enum.KeyCode.RightShift
    keybinds.aim = Enum.KeyCode.Q
    keybinds.dash = Enum.KeyCode.E
    keybinds.fov = Enum.KeyCode.F
    for id in pairs(keybindRows) do setKeybindLabel(id) end
    aimToggleSet(false, true)
    fovToggleSet(true, true)
    targetModeSet("NPC")
    for key, setter in pairs(settingSetters) do
        if settings[key] ~= nil then setter(settings[key], true) end
    end
    showPingToggleSet(true, true)
    npcHighlightToggleSet(false, true)
    pingLabel.Visible = true
    if humanoid and humanoid.Parent then humanoid.WalkSpeed = settings.normalSpeed end
    refreshNpcHighlights()
    presetStatus.Text = "Settings reset to defaults."
    presetStatus.TextColor3 = C.muted
end)

-- Keep diagnostics and ping up to date without blocking the UI.
task.spawn(function()
    while gui.Parent do
        updateDiagnostics()
        if settings.showPing then
            local ok, pingSeconds = pcall(function() return LocalPlayer:GetNetworkPing() end)
            if ok and type(pingSeconds) == "number" then
                pingLabel.Text = "PING: " .. tostring(math.floor(pingSeconds * 1000 + 0.5)) .. " ms"
            else
                pingLabel.Text = "PING: N/A"
            end
        else
            pingLabel.Text = ""
        end
        task.wait(0.75)
    end
end)

-- Close button hides; menu key reopens it. Keep FOV independent of menu visibility.
main.Visible = true
switchTab("Combat")
print("[Rose Xiter] Studio Training & Diagnostics UI loaded.")
