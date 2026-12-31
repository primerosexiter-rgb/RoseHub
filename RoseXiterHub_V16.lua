-- VindUI Reborn (NullUI v2.7.7) inlined from vendor/vindui.luau (no runtime fetch/loadstring).
local VindUI = (function()
--[=[
    VindUI-Reborn
    A reusable Roblox UI library with acrylic-style windows, tabs, sub-tabs,
    searchable controls, notifications, modals, cards, sliders, dropdowns,
    textboxes, color pickers, keybinds, config helpers, and optional panels.

    Public entry point:
        local VindUI = loadstring(game:HttpGet(URL))()
        local window = VindUI:CreateWindow({ Size = UDim2.fromOffset(720, 520) })

    Original attribution: Vind UI by @s_e6.
]=]
local TweenService      = game:GetService("TweenService")
local Players           = game:GetService("Players")
local UserInputService  = game:GetService("UserInputService")
local RunService        = game:GetService("RunService")
local TextService       = game:GetService("TextService")
local Lighting          = game:GetService("Lighting")
local HttpService       = game:GetService("HttpService")
local GuiService        = game:GetService("GuiService")

local LocalPlayer = Players.LocalPlayer
local PlayerGui   = LocalPlayer:WaitForChild("PlayerGui")

local IsMobileDevice = UserInputService.TouchEnabled and not UserInputService.MouseEnabled

local NullUI = {}
NullUI.__index = NullUI
NullUI.Version = "2.7.7"
NullUI.Flags = {}
NullUI._Windows = {}

local function GetGlobalTable()
	local ok, g = pcall(function()
		if getgenv then return getgenv() end
		return _G
	end)
	return (ok and g) or _G
end

do
	local globalTable = GetGlobalTable()
	local previousUnload = globalTable.__NullUI_Unload
	globalTable.__NullUI_Unload = nil
	if type(previousUnload) == "function" then
		pcall(previousUnload)
	end
end

local Janitor = {}
Janitor.__index = Janitor

function Janitor.new()
	return setmetatable({ _items = {}, _dead = false }, Janitor)
end

function Janitor:Add(item)
	if self._dead then
		if typeof(item) == "RBXScriptConnection" then
			item:Disconnect()
		elseif typeof(item) == "Instance" then
			item:Destroy()
		end
		return item
	end
	table.insert(self._items, item)
	return item
end

function Janitor:Destroy()
	if self._dead then return end
	self._dead = true
	for i = #self._items, 1, -1 do
		local item = self._items[i]
		self._items[i] = nil
		local t = typeof(item)
		if t == "RBXScriptConnection" then
			pcall(function() item:Disconnect() end)
		elseif t == "Instance" then
			pcall(function() item:Destroy() end)
		elseif t == "function" then
			pcall(item)
		elseif t == "table" and type(item.Destroy) == "function" then
			pcall(function() item:Destroy() end)
		end
	end
end

local LibJanitor = Janitor.new()

local function MakeSignal()
	local listeners = {}
	return {
		Fire = function(...)
			for _, fn in ipairs(table.clone(listeners)) do
				task.spawn(fn, ...)
			end
		end,
		Connect = function(fn)
			table.insert(listeners, fn)
			return {
				Disconnect = function()
					local i = table.find(listeners, fn)
					if i then table.remove(listeners, i) end
				end,
			}
		end,
		Clear = function()
			table.clear(listeners)
		end,
	}
end

local function SafeClamp(value, lo, hi)
	if hi < lo then return lo end
	return math.clamp(value, lo, hi)
end

local function SafeAlpha(value, min, max)
	local range = max - min
	if range == 0 then return 0 end
	return math.clamp((value - min) / range, 0, 1)
end

local function SnapToIncrement(raw, min, max, increment)
	if increment <= 0 then increment = 1 end
	local snapped = math.floor((raw - min) / increment + 0.5) * increment + min
	snapped = math.clamp(snapped, min, max)
	local decimals = 0
	local probe = increment
	while decimals < 6 and math.abs(probe - math.floor(probe + 0.5)) > 1e-9 do
		probe = probe * 10
		decimals = decimals + 1
	end
	local factor = 10 ^ decimals
	return math.floor(snapped * factor + (snapped >= 0 and 0.5 or -0.5)) / factor
end

local function FormatNumber(v)
	if math.abs(v - math.floor(v + 0.5)) < 1e-9 then
		return tostring(math.floor(v + 0.5))
	end
	return string.format("%.4g", v)
end

local BLUR_NAME = "NullUI_Blur"
local ACRYLIC_DOF_NAME = "NullUI_AcrylicDOF"
local ACRYLIC_DISTANCE = 0.001
local ACRYLIC_TRANSPARENCY = 0.98

local BlurEffect = nil
local AcrylicDOF = nil
local AcrylicControllers = {}
local BlurTarget = false
local VisibleWindows = 0
local SavedLightingBrightness = nil
local SunSuppressed = false

local function RemoveLegacyBlur()
	local stale = Lighting:FindFirstChild(BLUR_NAME)
	if stale and stale:IsA("BlurEffect") then stale:Destroy() end
	BlurEffect = nil
end

local function EnsureAcrylicDOF()
	RemoveLegacyBlur()
	if AcrylicDOF and AcrylicDOF.Parent then return AcrylicDOF end

	local stale = Lighting:FindFirstChild(ACRYLIC_DOF_NAME)
	if stale then stale:Destroy() end

	local dof = Instance.new("DepthOfFieldEffect")
	dof.Name = ACRYLIC_DOF_NAME
	dof.FarIntensity = 0
	dof.FocusDistance = 0.05
	dof.InFocusRadius = 0.1
	dof.NearIntensity = 1
	dof.Enabled = false
	dof.Parent = Lighting
	AcrylicDOF = dof
	LibJanitor:Add(dof)
	return dof
end

local function SetGlassSunSuppressed(enabled)
	enabled = enabled and true or false
	if enabled == SunSuppressed then return end
	SunSuppressed = enabled
	if enabled then
		SavedLightingBrightness = Lighting.Brightness
		Lighting.Brightness = 0
	elseif SavedLightingBrightness ~= nil then
		Lighting.Brightness = SavedLightingBrightness
		SavedLightingBrightness = nil
	end
end

local function RefreshAcrylicEffect()
	local dof = EnsureAcrylicDOF()
	local active = BlurTarget and #AcrylicControllers > 0
	dof.Enabled = active
	SetGlassSunSuppressed(active)
end

local function IsAcrylicQualityLow()
	local ok, value = pcall(function()
		return UserSettings().GameSettings.SavedQualityLevel.Value
	end)
	return ok and value > 0 and value < 8
end

local function CreateWindowAcrylic(guiObject)
	local folder = Instance.new("Folder")
	folder.Name = "NullUI_AcrylicWindow"

	local part = Instance.new("Part")
	part.Name = "Glass"
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Locked = true
	part.Material = Enum.Material.Glass
	part.Color = Color3.new(0, 0, 0)
	part.Reflectance = 0
	part.Size = Vector3.new(1, 1, 0.001)
	part.Transparency = 1
	part.Parent = folder

	local mesh = Instance.new("SpecialMesh")
	mesh.Name = "AcrylicMesh"
	mesh.MeshType = Enum.MeshType.Brick
	mesh.Offset = Vector3.new(0, 0, -0.000001)
	mesh.Scale = Vector3.new(1, 1, 0.001)
	mesh.Parent = part

	local fallback = Instance.new("Frame")
	fallback.Name = "AcrylicFallback"
	fallback.BackgroundColor3 = Color3.fromRGB(27, 38, 34)
	fallback.BackgroundTransparency = 0.88
	fallback.BorderSizePixel = 0
	fallback.Size = UDim2.fromScale(1, 1)
	fallback.ZIndex = 0
	fallback.Visible = false
	fallback.Parent = guiObject

	local fallbackCorner = Instance.new("UICorner")
	fallbackCorner.CornerRadius = UDim.new(0, 16)
	fallbackCorner.Parent = fallback

	local fallbackGradient = Instance.new("UIGradient")
	fallbackGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(42, 55, 50)),
		ColorSequenceKeypoint.new(0.55, Color3.fromRGB(25, 36, 32)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(18, 28, 25)),
	})
	fallbackGradient.Rotation = 118
	fallbackGradient.Parent = fallback

	local controller = {
		Gui = guiObject,
		Folder = folder,
		Part = part,
		Mesh = mesh,
		Fallback = fallback,
		Alpha = 0,
		Destroyed = false,
	}
	table.insert(AcrylicControllers, controller)
	RefreshAcrylicEffect()

	function controller:Destroy()
		if self.Destroyed then return end
		self.Destroyed = true
		local index = table.find(AcrylicControllers, self)
		if index then table.remove(AcrylicControllers, index) end
		if self.Folder then self.Folder:Destroy() end
		if self.Fallback then self.Fallback:Destroy() end
		RefreshAcrylicEffect()
	end

	return controller
end

LibJanitor:Add(RunService.RenderStepped:Connect(function(deltaTime)
	local camera = workspace.CurrentCamera
	local dof = AcrylicDOF
	if not camera or not dof then return end

	for index = #AcrylicControllers, 1, -1 do
		local acrylic = AcrylicControllers[index]
		local gui = acrylic.Gui
		if acrylic.Destroyed or not gui or not gui.Parent then
			if not acrylic.Destroyed then acrylic:Destroy() end
			continue
		end

		if acrylic.Folder.Parent ~= camera then
			acrylic.Folder.Parent = camera
		end

		local size = gui.AbsoluteSize
		local visible = BlurTarget and gui.Visible and size.X > 2 and size.Y > 2
		local lowQuality = IsAcrylicQualityLow()
		if acrylic.Fallback and acrylic.Fallback.Parent then
			acrylic.Fallback.Visible = visible
			acrylic.Fallback.BackgroundTransparency = lowQuality and 0.88 or 0.94
		end
		local targetAlpha = visible and 1 or 0
		acrylic.Alpha = acrylic.Alpha + (targetAlpha - acrylic.Alpha)
			* math.clamp(deltaTime * (targetAlpha > acrylic.Alpha and 9 or 12), 0, 1)
		acrylic.Part.Transparency = 1 - ((1 - ACRYLIC_TRANSPARENCY) * acrylic.Alpha)

		if acrylic.Alpha > 0.001 then
			local edgeInset = math.clamp(camera.ViewportSize.Y * 0.012, 8, 18)
			local position = gui.AbsolutePosition + Vector2.new(edgeInset, edgeInset)
			local blurSize = Vector2.new(
				math.max(1, size.X - edgeInset * 2),
				math.max(1, size.Y - edgeInset * 2)
			)

			local topLeft3D = camera:ScreenPointToRay(
				position.X, position.Y, ACRYLIC_DISTANCE
			).Origin
			local topRight3D = camera:ScreenPointToRay(
				position.X + blurSize.X, position.Y, ACRYLIC_DISTANCE
			).Origin
			local bottomRight3D = camera:ScreenPointToRay(
				position.X + blurSize.X, position.Y + blurSize.Y, ACRYLIC_DISTANCE
			).Origin
			local width = (topRight3D - topLeft3D).Magnitude
			local height = (bottomRight3D - topRight3D).Magnitude

			acrylic.Part.CFrame = CFrame.fromMatrix(
				(topLeft3D + bottomRight3D) / 2,
				camera.CFrame.XVector,
				camera.CFrame.YVector,
				camera.CFrame.ZVector
			)
			acrylic.Mesh.Scale = Vector3.new(width, height, 0.001)
		end
	end
end))

local function SetBlur(enabled, _duration)
	BlurTarget = enabled and true or false
	RefreshAcrylicEffect()
end

local function UpdateBlur()
	SetBlur((not NullUI.Config or NullUI.Config.Blur ~= false) and VisibleWindows > 0)
end

NullUI.Config = { Blur = true, MaxNotifications = 5 }

function NullUI:SetBlurEnabled(enabled)
	NullUI.Config.Blur = enabled and true or false
	UpdateBlur()
end

local ASSETS_FOLDER = "NullUI/Assets"

local function hasFn(name)
	local ok, fn = pcall(function()
		if getgenv then
			local v = getgenv()[name]
			if type(v) == "function" then return v end
		end
		if getfenv then
			local v = getfenv(1)[name]
			if type(v) == "function" then return v end
		end
		return _G[name]
	end)
	if ok and type(fn) == "function" then return fn end
	return nil
end

local fn_isfolder    = hasFn("isfolder")
local fn_makefolder  = hasFn("makefolder")
local fn_isfile      = hasFn("isfile")
local fn_writefile   = hasFn("writefile")
local fn_readfile    = hasFn("readfile")
local fn_delfile     = hasFn("delfile")
local fn_listfiles   = hasFn("listfiles")
local fn_customasset = hasFn("getcustomasset") or hasFn("getsynasset")

local function EnsureAssetsFolder()
	if not (fn_isfolder and fn_makefolder) then return false end
	local ok = pcall(function()
		if not fn_isfolder("NullUI") then fn_makefolder("NullUI") end
		if not fn_isfolder(ASSETS_FOLDER) then fn_makefolder(ASSETS_FOLDER) end
	end)
	return ok
end

local function PrivateTabFlagPath(name)
	local safe = tostring(name or ""):gsub("[^%w_%-]", "_")
	return "NullUI/PrivateTab_" .. safe .. ".remember"
end

local function IsPrivateTabRemembered(name)
	if not fn_isfile then return false end
	local ok, exists = pcall(fn_isfile, PrivateTabFlagPath(name))
	return ok and exists == true
end

local function SetPrivateTabRemembered(name, remember)
	local path = PrivateTabFlagPath(name)
	if remember then
		if not fn_writefile then return end
		EnsureAssetsFolder()
		pcall(fn_writefile, path, "1")
	else
		if not (fn_isfile and fn_delfile) then return end
		local ok, exists = pcall(fn_isfile, path)
		if ok and exists then pcall(fn_delfile, path) end
	end
end

local RunCountPath = "NullUI/RunCount.txt"

local function BumpRunCount()
	local count = 1
	if fn_isfile and fn_readfile and fn_isfile(RunCountPath) then
		local ok, data = pcall(fn_readfile, RunCountPath)
		local n = ok and tonumber(data)
		if n then count = math.floor(n) + 1 end
	end
	if fn_writefile then
		EnsureAssetsFolder()
		pcall(fn_writefile, RunCountPath, tostring(count))
	end
	return count
end

local function GetExecutorName()
	local ok, name, version = pcall(function()
		if identifyexecutor then return identifyexecutor() end
		if getexecutorname then return getexecutorname() end
		if syn and syn.get_executor_name then return syn.get_executor_name() end
		return nil
	end)
	if ok and name and name ~= "" then
		return version and version ~= "" and (tostring(name) .. " " .. tostring(version)) or tostring(name)
	end
	return "Unknown"
end

local function FormatClock(minutesAfterMidnight)
	minutesAfterMidnight = minutesAfterMidnight or 0
	local h = math.floor(minutesAfterMidnight / 60) % 24
	local m = math.floor(minutesAfterMidnight % 60)
	local suffix = h >= 12 and "PM" or "AM"
	local h12 = h % 12
	if h12 == 0 then h12 = 12 end
	return string.format("%02d:%02d %s", h12, m, suffix)
end

local function LooksLikeFontFile(data)
	if type(data) ~= "string" or #data < 4096 then return false end
	local sig = data:sub(1, 4)
	return sig == "\0\1\0\0"
		or sig == "OTTO"
		or sig == "true"
		or sig == "ttcf"
		or sig == "wOFF"
		or sig == "wOF2"
end

local function DownloadFontFile(path, url)
	if not (fn_isfile and fn_writefile) then return false end

	local cached = nil
	if fn_isfile(path) and fn_readfile then
		local ok, data = pcall(fn_readfile, path)
		if ok and LooksLikeFontFile(data) then
			return true
		end
		cached = ok and data or nil
	end

	if cached ~= nil and fn_delfile then
		pcall(fn_delfile, path)
	end

	local ok, body = pcall(function() return game:HttpGet(url) end)
	if not ok or not LooksLikeFontFile(body) then
		return false
	end

	local wrote = pcall(fn_writefile, path, body)
	return wrote
end

local function LoadCustomFigtree()
	if not (fn_customasset and fn_writefile) then return nil end

	local okFolder = EnsureAssetsFolder()
	if not okFolder then return nil end

	local base = "https://raw.githubusercontent.com/Skinny-yz/NullUI-Assets/main/fonts/"
	local semiPath = ASSETS_FOLDER .. "/Figtree-SemiBold.ttf"
	local regPath  = ASSETS_FOLDER .. "/Figtree-Medium.ttf"

	if not DownloadFontFile(semiPath, base .. "Figtree-SemiBold.ttf") then
		return nil
	end
	local hasRegular = DownloadFontFile(regPath, base .. "Figtree-Medium.ttf")
	if not hasRegular then regPath = semiPath end

	local result = nil
	pcall(function()
		local family = {
			name = "Figtree",
			faces = {
				{ name = "Regular",  weight = 400, style = "normal", assetId = fn_customasset(regPath) },
				{ name = "SemiBold", weight = 600, style = "normal", assetId = fn_customasset(semiPath) },
			},
		}
		local familyPath = ASSETS_FOLDER .. "/Figtree.font"
		fn_writefile(familyPath, HttpService:JSONEncode(family))

		local asset = fn_customasset(familyPath)
		result = {
			Regular  = Font.new(asset, Enum.FontWeight.Regular,  Enum.FontStyle.Normal),
			SemiBold = Font.new(asset, Enum.FontWeight.SemiBold, Enum.FontStyle.Normal),
		}
	end)

	return result
end

local function LoadFonts()
	local custom = LoadCustomFigtree()
	if custom and custom.Regular and custom.SemiBold then
		return custom
	end

	local ok, native = pcall(function()
		return {
			Regular  = Font.new("rbxasset://fonts/families/Figtree.json", Enum.FontWeight.Regular,  Enum.FontStyle.Normal),
			SemiBold = Font.new("rbxasset://fonts/families/Figtree.json", Enum.FontWeight.SemiBold, Enum.FontStyle.Normal),
		}
	end)
	if ok and native then return native end

	return {
		Regular  = Font.fromEnum(Enum.Font.Gotham),
		SemiBold = Font.fromEnum(Enum.Font.GothamSemibold),
	}
end

local Fonts = LoadFonts()

NullUI.Theme = {
	Background     = Color3.fromRGB(13, 10, 19),
	Surface        = Color3.fromRGB(25, 18, 33),
	Text           = Color3.fromRGB(246, 240, 248),
	TextDim        = Color3.fromRGB(174, 158, 183),
	Accent         = Color3.fromRGB(255, 92, 153),
	Danger         = Color3.fromRGB(205, 205, 210),

	Font           = Fonts.SemiBold,
	FontRegular    = Fonts.Regular,

	MeasureFont    = Enum.Font.GothamSemibold,

	CornerRadius   = 16,
	CornerRadiusSm = 8,
	Margin         = 14,
	AnimFast       = 0.15,
	AnimSlow       = 0.32,
}

local Z = {
	Glass    = 0,
	Window   = 1,
	Content  = 2,
	Backdrop = 390,
	Popup    = 400,
	PopupTop = 410,
	Toast    = 600,
	Modal    = 800,
	ModalTop = 810,
}

local function Tween(instance, props, duration, style, direction)
	local t = TweenService:Create(
		instance,
		TweenInfo.new(
			math.max(duration or 0.25, 0),
			style or Enum.EasingStyle.Quint,
			direction or Enum.EasingDirection.Out
		),
		props
	)
	t:Play()
	return t
end

local function Corner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or NullUI.Theme.CornerRadius)
	c.Parent = parent
	return c
end

local function Stroke(parent, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or Color3.new(1, 1, 1)
	s.Thickness = thickness or 1
	s.Transparency = transparency or 0.9
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function GlassLayer(parent, radius, transparency)
	local glass = Instance.new("Frame")
	glass.Name = "Glass"
	glass.Size = UDim2.fromScale(1, 1)
	glass.BackgroundColor3 = Color3.new(1, 1, 1)
	glass.BackgroundTransparency = transparency or 0.985
	glass.BorderSizePixel = 0
	glass.ZIndex = Z.Glass
	glass.Parent = parent
	Corner(glass, radius)
	return glass
end

local function AddScrollbar(scroll)
	scroll.ScrollBarThickness = 0
	scroll.ScrollBarImageTransparency = 1
	scroll.VerticalScrollBarInset = Enum.ScrollBarInset.None
	scroll.HorizontalScrollBarInset = Enum.ScrollBarInset.None
end

local function AddContentScrollThumb(scroll, listLayout, thumbParent, janitor)
	local thumb = Instance.new("Frame")
	thumb.Name = "ContentScrollThumb"
	thumb.BackgroundColor3 = NullUI.Theme.TextDim
	thumb.BackgroundTransparency = 0.35
	thumb.BorderSizePixel = 0
	thumb.AnchorPoint = Vector2.new(1, 0)
	thumb.Size = UDim2.new(0, 3, 0, 40)
	thumb.Visible = false
	thumb.ZIndex = (scroll.ZIndex or 0) + 6
	thumb.Parent = thumbParent
	Corner(thumb, 2)

	local MARGIN = 4

	janitor:Add(RunService.Heartbeat:Connect(function()
		if not thumbParent.Visible then
			thumb.Visible = false
			return
		end
		local windowH = scroll.AbsoluteWindowSize.Y
		local canvasH = scroll.AbsoluteCanvasSize.Y
		local overflow = canvasH - windowH
		if overflow <= 8 or windowH <= 0 then
			thumb.Visible = false
			return
		end
		local trackH = windowH - MARGIN * 2
		if trackH <= 0 then
			thumb.Visible = false
			return
		end
		local parentPos, parentSize = thumbParent.AbsolutePosition, thumbParent.AbsoluteSize
		if parentSize.X <= 0 or parentSize.Y <= 0 then
			thumb.Visible = false
			return
		end
		local thumbH = math.max(30, trackH * (windowH / canvasH))
		local maxThumbY = trackH - thumbH
		local ratio = math.clamp(scroll.CanvasPosition.Y / overflow, 0, 1)
		local topY = (scroll.AbsolutePosition.Y - parentPos.Y) + MARGIN + maxThumbY * ratio
		local rightX = (scroll.AbsolutePosition.X + scroll.AbsoluteSize.X) - parentPos.X
		thumb.Visible = true
		thumb.Size = UDim2.new(0, 3, 0, thumbH)
		thumb.Position = UDim2.new(rightX / parentSize.X, 0, topY / parentSize.Y, 0)
	end))

	return thumb
end

local MEASURE_FUDGE = 1.06
local MeasureCache = {}

local function MeasureText(text, size, maxWidth)
	text = tostring(text or "")
	maxWidth = maxWidth or 10000
	local key = text .. "\1" .. size .. "\1" .. math.floor(maxWidth)
	local cached = MeasureCache[key]
	if cached then return cached.X, cached.Y end

	local ok, bounds = pcall(function()
		return TextService:GetTextSize(
			text, size, NullUI.Theme.MeasureFont,
			Vector2.new(maxWidth, 100000)
		)
	end)
	local w, h
	if ok and bounds then
		w = math.ceil(bounds.X * MEASURE_FUDGE)
		h = math.ceil(bounds.Y)
	else
		w = math.ceil(#text * size * 0.55)
		h = size + 2
	end
	MeasureCache[key] = Vector2.new(w, h)
	return w, h
end

local IconSources = {
	Material = "https://raw.githubusercontent.com/Skinny-yz/NullUI-Assets/main/icons/MaterialIcons.luau",
	Lucide   = "https://raw.githubusercontent.com/Skinny-yz/NullUI-Assets/main/icons/LucideIcons.luau",
	Phosphor = "https://raw.githubusercontent.com/Skinny-yz/NullUI-Assets/main/icons/Phosphor.luau",
	["Phosphor-Filled"] = "https://raw.githubusercontent.com/Skinny-yz/NullUI-Assets/main/icons/Phosphor%20Filled.luau",
	SF       = "https://raw.githubusercontent.com/Skinny-yz/NullUI-Assets/main/icons/SFSymbols.luau",
}

local IconCache = {}
local IconLoading = {}

local function LoadIconSource(source)
	if IconCache[source] ~= nil then
		return IconCache[source] or nil
	end

	if IconLoading[source] then
		local t0 = os.clock()
		while IconLoading[source] and os.clock() - t0 < 10 do
			task.wait()
		end
		return IconCache[source] or nil
	end

	local url = IconSources[source]
	if not url then
		IconCache[source] = false
		return nil
	end

	IconLoading[source] = true
	local ok, data = pcall(function()
		return loadstring(game:HttpGet(url))()
	end)
	IconLoading[source] = nil

	if ok and type(data) == "table" then
		IconCache[source] = data
		return data
	end

	IconCache[source] = false
	return nil
end

function NullUI:GetIcon(name, source)
	source = source or "Lucide"
	local set = LoadIconSource(source)
	local iconId = set and set[name]
	if not iconId then return "" end
	return "rbxassetid://" .. tostring(iconId)
end

local function ResolveIcon(icon)
	if icon == nil or icon == "" then return "" end
	if type(icon) ~= "string" then return icon end
	if icon:match("^%a[%w%+%-%.]*://") then return icon end
	if icon:match("^%d+$") then return "rbxassetid://" .. icon end
	local source, name = icon:match("^(%a[%w%-]*):(.+)$")
	if source and name then
		return NullUI:GetIcon(name, source)
	end
	return NullUI:GetIcon(icon, "Lucide")
end

function NullUI:PreloadIcons(sources)
	for _, src in ipairs(sources or { "Lucide" }) do
		task.spawn(LoadIconSource, src)
	end
end

local function GetRoot()
	local parent = PlayerGui
	local hidden = hasFn("gethui")
	if hidden then
		local ok, container = pcall(hidden)
		if ok and container then parent = container end
	end

	local stale = parent:FindFirstChild("NullUI")
	if stale then stale:Destroy() end

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "NullUI"
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = false
	screenGui.DisplayOrder = 9999
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.Parent = parent
	return screenGui
end

NullUI._Root = GetRoot()

local function ViewportSize()
	local root = NullUI._Root
	if root and root.AbsoluteSize.X > 0 then
		return root.AbsoluteSize
	end
	local cam = workspace.CurrentCamera
	return cam and cam.ViewportSize or Vector2.new(1280, 720)
end

local UI_SCALE_BASELINE = IsMobileDevice and 380 or 720
local UI_SCALE_MIN = IsMobileDevice and 1.0 or 0.75
local UI_SCALE_MAX = IsMobileDevice and 1.5 or 1.35

local function ComputeUIScale()
	return SafeClamp(ViewportSize().Y / UI_SCALE_BASELINE, UI_SCALE_MIN, UI_SCALE_MAX)
end

local GlobalScale = Instance.new("UIScale")
GlobalScale.Name = "GlobalScale"
GlobalScale.Scale = ComputeUIScale()
GlobalScale.Parent = NullUI._Root

local function GetUIScale()
	return GlobalScale.Scale
end

local function RefreshUIScale()
	GlobalScale.Scale = ComputeUIScale()
end

local function WatchCamera(cam)
	if not cam then return end
	LibJanitor:Add(cam:GetPropertyChangedSignal("ViewportSize"):Connect(RefreshUIScale))
end

WatchCamera(workspace.CurrentCamera)
LibJanitor:Add(workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
	WatchCamera(workspace.CurrentCamera)
	RefreshUIScale()
end))

function NullUI:SetScaleRange(minScale, maxScale)
	UI_SCALE_MIN = minScale or UI_SCALE_MIN
	UI_SCALE_MAX = maxScale or UI_SCALE_MAX
	RefreshUIScale()
end

local ActivePopupClose = nil

local function RegisterPopupOpen(closeFn)
	if ActivePopupClose and ActivePopupClose ~= closeFn then
		local previous = ActivePopupClose
		ActivePopupClose = nil
		previous()
	end
	ActivePopupClose = closeFn
end

local function RegisterPopupClose(closeFn)
	if ActivePopupClose == closeFn then
		ActivePopupClose = nil
	end
end

local function CloseAnyOpenPopup()
	if ActivePopupClose then
		local fn = ActivePopupClose
		ActivePopupClose = nil
		fn()
	end
end

local function MakePopupBackdrop(onClose)
	local backdrop = Instance.new("TextButton")
	backdrop.Name = "PopupBackdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.ZIndex = Z.Backdrop
	backdrop.Parent = NullUI._Root
	backdrop.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			onClose()
		end
	end)
	return backdrop
end

LibJanitor:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if input.KeyCode == Enum.KeyCode.Escape and ActivePopupClose then
		CloseAnyOpenPopup()
	end
end))

local KeybindCapturing = false

local function GetNotifyHolder()
	local root = NullUI._Root
	local holder = root:FindFirstChild("NotificationHolder")
	if holder then return holder end

	holder = Instance.new("Frame")
	holder.Name = "NotificationHolder"
	holder.AnchorPoint = Vector2.new(1, 1)
	holder.Position = UDim2.new(1, -20, 1, -20)
	holder.Size = UDim2.new(0, 280, 1, -40)
	holder.BackgroundTransparency = 1
	holder.ZIndex = Z.Toast
	holder.Parent = root

	local layout = Instance.new("UIListLayout")
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Bottom
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.Padding = UDim.new(0, 10)
	layout.Parent = holder

	return holder
end

NullUI._NotifyCounter = 0

local NotifyIcons = {
	info    = "info",
	success = "check",
	warning = "triangle-alert",
	error   = "circle-x",
}

local NotifyColors = {
	info    = Color3.fromRGB(120, 170, 255),
	success = Color3.fromRGB(110, 220, 140),
	warning = Color3.fromRGB(255, 190, 90),
	error   = Color3.fromRGB(255, 105, 105),
}

function NullUI:Notify(opts)
	opts = opts or {}
	local title      = opts.Title or "Notification"
	local text       = opts.Text or ""
	local duration   = opts.Duration or 4
	local notifyType = opts.Type or "info"
	local color      = opts.Color or NotifyColors[notifyType] or NullUI.Theme.Accent
	local iconName   = opts.Icon or NotifyIcons[notifyType] or NotifyIcons.info

	VisibleWindows = VisibleWindows + 1
	UpdateBlur()

	local holder = GetNotifyHolder()
	NullUI._NotifyCounter = NullUI._NotifyCounter + 1

	local dismiss

	local card = Instance.new("Frame")
	card.Name = "Notification"
	card.BackgroundColor3 = NullUI.Theme.Surface
	card.BackgroundTransparency = 1
	card.BorderSizePixel = 0
	card.ClipsDescendants = true
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.Size = UDim2.new(1, 0, 0, 0)
	card.LayoutOrder = NullUI._NotifyCounter
	card.ZIndex = Z.Toast
	card.Parent = holder
	Corner(card, 12)
	local stroke = Stroke(card, Color3.new(1, 1, 1), 1, 1)
	local notificationAcrylic = CreateWindowAcrylic(card)
	if notificationAcrylic.Fallback then
		notificationAcrylic.Fallback:Destroy()
		notificationAcrylic.Fallback = nil
	end
	UpdateBlur()

	local scale = Instance.new("UIScale")
	scale.Scale = 0.88
	scale.Parent = card

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 10)
	padding.PaddingBottom = UDim.new(0, 10)
	padding.PaddingLeft = UDim.new(0, 10)
	padding.PaddingRight = UDim.new(0, 10)
	padding.Parent = card

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = card

	local headerRow = Instance.new("Frame")
	headerRow.BackgroundTransparency = 1
	headerRow.AutomaticSize = Enum.AutomaticSize.XY
	headerRow.Size = UDim2.new(0, 0, 0, 0)
	headerRow.LayoutOrder = 1
	headerRow.ZIndex = Z.Toast + 1
	headerRow.Parent = card

	local headerLayout = Instance.new("UIListLayout")
	headerLayout.FillDirection = Enum.FillDirection.Horizontal
	headerLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	headerLayout.Padding = UDim.new(0, 7)
	headerLayout.SortOrder = Enum.SortOrder.LayoutOrder
	headerLayout.Parent = headerRow

	local icon = Instance.new("ImageLabel")
	icon.BackgroundTransparency = 1
	icon.Image = ResolveIcon(iconName)
	icon.ImageColor3 = color
	icon.ImageTransparency = 1
	icon.Size = UDim2.fromOffset(14, 14)
	icon.LayoutOrder = 1
	icon.ZIndex = Z.Toast + 1
	icon.Parent = headerRow

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextTransparency = 1
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.AutomaticSize = Enum.AutomaticSize.XY
	titleLabel.Size = UDim2.fromOffset(0, 14)
	titleLabel.LayoutOrder = 2
	titleLabel.ZIndex = Z.Toast + 1
	titleLabel.Parent = headerRow

	local textLabel
	if text ~= "" then
		textLabel = Instance.new("TextLabel")
		textLabel.BackgroundTransparency = 1
		textLabel.FontFace = NullUI.Theme.FontRegular
		textLabel.Text = text
		textLabel.TextColor3 = NullUI.Theme.TextDim
		textLabel.TextTransparency = 1
		textLabel.TextSize = 12
		textLabel.TextWrapped = true
		textLabel.TextXAlignment = Enum.TextXAlignment.Left
		textLabel.AutomaticSize = Enum.AutomaticSize.Y
		textLabel.LayoutOrder = 2
		textLabel.Size = UDim2.new(1, 0, 0, 14)
		textLabel.ZIndex = Z.Toast + 1
		textLabel.Parent = card
	end

	local actionButtons = {}
	if type(opts.Actions) == "table" and #opts.Actions > 0 then
		local actionsRow = Instance.new("Frame")
		actionsRow.Name = "Actions"
		actionsRow.BackgroundTransparency = 1
		actionsRow.AutomaticSize = Enum.AutomaticSize.Y
		actionsRow.Size = UDim2.new(1, 0, 0, 0)
		actionsRow.LayoutOrder = 3
		actionsRow.ZIndex = Z.Toast + 1
		actionsRow.Parent = card

		local actionsLayout = Instance.new("UIListLayout")
		actionsLayout.FillDirection = Enum.FillDirection.Horizontal
		actionsLayout.Padding = UDim.new(0, 6)
		actionsLayout.SortOrder = Enum.SortOrder.LayoutOrder
		actionsLayout.Parent = actionsRow

		for i, action in ipairs(opts.Actions) do
			local btn = Instance.new("TextButton")
			btn.AutoButtonColor = false
			btn.BackgroundColor3 = color
			btn.BackgroundTransparency = 1
			btn.BorderSizePixel = 0
			btn.Text = ""
			btn.AutomaticSize = Enum.AutomaticSize.X
			btn.Size = UDim2.fromOffset(0, 22)
			btn.LayoutOrder = i
			btn.ZIndex = Z.Toast + 1
			btn.Parent = actionsRow
			Corner(btn, 6)
			local btnStroke = Stroke(btn, color, 1, 1)

			local btnPad = Instance.new("UIPadding")
			btnPad.PaddingLeft = UDim.new(0, 8)
			btnPad.PaddingRight = UDim.new(0, 8)
			btnPad.Parent = btn

			local lbl = Instance.new("TextLabel")
			lbl.BackgroundTransparency = 1
			lbl.FontFace = NullUI.Theme.Font
			lbl.Text = action.Text or "Action"
			lbl.TextColor3 = color
			lbl.TextTransparency = 1
			lbl.TextSize = 12
			lbl.AutomaticSize = Enum.AutomaticSize.X
			lbl.Size = UDim2.fromOffset(0, 22)
			lbl.ZIndex = Z.Toast + 2
			lbl.Parent = btn

			Tween(btn, { BackgroundTransparency = 0.85 }, 0.28)
			Tween(btnStroke, { Transparency = 0.6 }, 0.28)
			Tween(lbl, { TextTransparency = 0 }, 0.28)

			btn.MouseEnter:Connect(function() Tween(btn, { BackgroundTransparency = 0.7 }, 0.12) end)
			btn.MouseLeave:Connect(function() Tween(btn, { BackgroundTransparency = 0.85 }, 0.12) end)
			btn.MouseButton1Click:Connect(function()
				if action.Callback then task.spawn(action.Callback) end
				if action.DismissOnClick ~= false then dismiss() end
			end)

			table.insert(actionButtons, { Button = btn, Stroke = btnStroke, Label = lbl })
		end
	end

	local barHolder = Instance.new("Frame")
	barHolder.BackgroundColor3 = Color3.new(1, 1, 1)
	barHolder.BackgroundTransparency = 1
	barHolder.BorderSizePixel = 0
	barHolder.Size = UDim2.new(1, 0, 0, 3)
	barHolder.LayoutOrder = 4
	barHolder.ZIndex = Z.Toast + 1
	barHolder.Parent = card
	Corner(barHolder, 2)

	local bar = Instance.new("Frame")
	bar.BackgroundColor3 = color
	bar.BackgroundTransparency = 1
	bar.BorderSizePixel = 0
	bar.AnchorPoint = Vector2.new(0, 0.5)
	bar.Position = UDim2.new(0, 0, 0.5, 0)
	bar.Size = UDim2.fromScale(1, 1)
	bar.ZIndex = Z.Toast + 2
	bar.Parent = barHolder
	Corner(bar, 2)

	local barGradient = Instance.new("UIGradient")
	barGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, color:Lerp(Color3.new(1, 1, 1), 0.4)),
		ColorSequenceKeypoint.new(1, color),
	})
	barGradient.Parent = bar

	Tween(card, { BackgroundTransparency = 0.25 }, 0.28)
	Tween(stroke, { Transparency = 0.82 }, 0.28)
	Tween(scale, { Scale = 1 }, 0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	Tween(icon, { ImageTransparency = 0 }, 0.28)
	Tween(titleLabel, { TextTransparency = 0 }, 0.28)
	Tween(barHolder, { BackgroundTransparency = 0.88 }, 0.28)
	Tween(bar, { BackgroundTransparency = 0 }, 0.28)
	if textLabel then
		Tween(textLabel, { TextTransparency = 0 }, 0.28)
	end

	task.delay(0.05, function()
		if bar and bar.Parent then
			Tween(bar, { Size = UDim2.new(0, 0, 1, 0) }, duration - 0.05,
				Enum.EasingStyle.Linear, Enum.EasingDirection.Out)
		end
	end)

	local dismissed = false
	function dismiss()
		if dismissed or not card.Parent then return end
		dismissed = true

		VisibleWindows = math.max(0, VisibleWindows - 1)
		UpdateBlur()

		local currentHeight = card.AbsoluteSize.Y / GetUIScale()
		card.AutomaticSize = Enum.AutomaticSize.None
		card.Size = UDim2.new(1, 0, 0, currentHeight)

		Tween(card, { BackgroundTransparency = 1 }, 0.16)
		Tween(stroke, { Transparency = 1 }, 0.16)
		Tween(scale, { Scale = 0.9 }, 0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		Tween(icon, { ImageTransparency = 1 }, 0.16)
		Tween(titleLabel, { TextTransparency = 1 }, 0.16)
		if textLabel then Tween(textLabel, { TextTransparency = 1 }, 0.16) end

		task.delay(0.1, function()
			if card and card.Parent then
				Tween(card, { Size = UDim2.new(1, 0, 0, 0) }, 0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			end
		end)

		task.delay(0.34, function()
			if notificationAcrylic then
				notificationAcrylic:Destroy()
				notificationAcrylic = nil
			end
			if card then card:Destroy() end
		end)
	end

	task.delay(duration, dismiss)

	return {
		Instance = card,
		Dismiss = dismiss,
	}
end

local function ComputeDialogCenter(anchorFrame)
	local view = ViewportSize()
	if not anchorFrame or anchorFrame.AbsoluteSize.X <= 0 then
		return view.X / 2, view.Y / 2
	end
	local pos, size = anchorFrame.AbsolutePosition, anchorFrame.AbsoluteSize
	local cx = SafeClamp(pos.X + size.X / 2, 190, math.max(190, view.X - 190))
	local cy = SafeClamp(pos.Y + size.Y / 2, 110, math.max(110, view.Y - 110))
	return cx, cy
end

function NullUI:Confirm(opts)
	opts = opts or {}
	local title       = opts.Title or "Confirm"
	local text        = opts.Text or ""
	local confirmText = opts.ConfirmText or "Confirm"
	local cancelText  = opts.CancelText or "Cancel"
	local danger      = opts.Danger == true
	local anchorFrame = opts.Window
	if type(anchorFrame) == "table" then
		anchorFrame = anchorFrame._gui
	end

	local root = NullUI._Root
	local jan = Janitor.new()

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "ConfirmBackdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.ZIndex = Z.Modal
	backdrop.Parent = root

	local dialog = Instance.new("Frame")
	dialog.Name = "ConfirmDialog"
	dialog.AnchorPoint = Vector2.new(0.5, 0.5)
	do
		local cx, cy = ComputeDialogCenter(anchorFrame)
		local s = GetUIScale()
		dialog.Position = UDim2.fromOffset(math.round(cx / s), math.round(cy / s))
	end
	dialog.BackgroundColor3 = NullUI.Theme.Surface
	dialog.BackgroundTransparency = 1
	dialog.BorderSizePixel = 0
	dialog.Active = true
	dialog.ClipsDescendants = true
	dialog.AutomaticSize = Enum.AutomaticSize.Y
	dialog.Size = UDim2.new(0, 340, 0, 0)
	dialog.ZIndex = Z.ModalTop
	dialog.Parent = backdrop
	Corner(dialog, 16)
	local dialogStroke = Stroke(dialog, Color3.new(1, 1, 1), 1, 1)

	local scale = Instance.new("UIScale")
	scale.Scale = 0.9
	scale.Parent = dialog

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 20)
	padding.PaddingBottom = UDim.new(0, 18)
	padding.PaddingLeft = UDim.new(0, 20)
	padding.PaddingRight = UDim.new(0, 20)
	padding.Parent = dialog

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 10)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = dialog

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = danger and NullUI.Theme.Danger or NullUI.Theme.Text
	titleLabel.TextTransparency = 1
	titleLabel.TextSize = 18
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextWrapped = true
	titleLabel.AutomaticSize = Enum.AutomaticSize.Y
	titleLabel.Size = UDim2.new(1, 0, 0, 20)
	titleLabel.LayoutOrder = 1
	titleLabel.ZIndex = Z.ModalTop + 1
	titleLabel.Parent = dialog

	local textLabel
	if text ~= "" then
		textLabel = Instance.new("TextLabel")
		textLabel.BackgroundTransparency = 1
		textLabel.FontFace = NullUI.Theme.FontRegular
		textLabel.Text = text
		textLabel.TextColor3 = NullUI.Theme.TextDim
		textLabel.TextTransparency = 1
		textLabel.TextSize = 14
		textLabel.TextWrapped = true
		textLabel.TextXAlignment = Enum.TextXAlignment.Left
		textLabel.LineHeight = 1.25
		textLabel.AutomaticSize = Enum.AutomaticSize.Y
		textLabel.Size = UDim2.new(1, 0, 0, 14)
		textLabel.LayoutOrder = 2
		textLabel.ZIndex = Z.ModalTop + 1
		textLabel.Parent = dialog
	end

	local buttonsRow = Instance.new("Frame")
	buttonsRow.BackgroundTransparency = 1
	buttonsRow.Size = UDim2.new(1, 0, 0, 38)
	buttonsRow.LayoutOrder = 3
	buttonsRow.ZIndex = Z.ModalTop + 1
	buttonsRow.Parent = dialog

	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingTop = UDim.new(0, 6)
	rowPad.Parent = buttonsRow

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = buttonsRow

	local function makeButton(text_, order, filled)
		local tint = (filled and danger) and NullUI.Theme.Danger or Color3.new(1, 1, 1)

		local btn = Instance.new("TextButton")
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = tint
		btn.BackgroundTransparency = filled and (danger and 0.55 or 0.82) or 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.new(0.5, -4, 1, 0)
		btn.LayoutOrder = order
		btn.ZIndex = Z.ModalTop + 1
		btn.Parent = buttonsRow
		Corner(btn, 10)
		local btnStroke = Stroke(btn, tint, 1, filled and 0.7 or 0.85)

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.FontFace = NullUI.Theme.Font
		lbl.Text = text_
		lbl.TextColor3 = (filled and danger) and NullUI.Theme.Danger or NullUI.Theme.Text
		lbl.TextSize = 14
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.ZIndex = Z.ModalTop + 2
		lbl.Parent = btn

		local baseBg = btn.BackgroundTransparency
		local baseStroke = btnStroke.Transparency

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = math.max(baseBg - 0.1, 0) }, 0.12)
			Tween(btnStroke, { Transparency = math.max(baseStroke - 0.15, 0) }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = baseBg }, 0.12)
			Tween(btnStroke, { Transparency = baseStroke }, 0.12)
		end))

		return btn
	end

	local cancelBtn  = makeButton(cancelText, 1, false)
	local confirmBtn = makeButton(confirmText, 2, true)

	local closed = false
	local function close(confirmed)
		if closed then return end
		closed = true

		Tween(scale, { Scale = 0.94 }, 0.15, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		Tween(dialog, { BackgroundTransparency = 1 }, 0.15)
		Tween(dialogStroke, { Transparency = 1 }, 0.15)
		Tween(backdrop, { BackgroundTransparency = 1 }, 0.15)
		Tween(titleLabel, { TextTransparency = 1 }, 0.12)
		if textLabel then Tween(textLabel, { TextTransparency = 1 }, 0.12) end

		task.delay(0.18, function()
			jan:Destroy()
			if backdrop then backdrop:Destroy() end
		end)

		if opts.Callback then task.spawn(opts.Callback, confirmed) end
	end

	jan:Add(backdrop.MouseButton1Click:Connect(function() close(false) end))
	jan:Add(cancelBtn.MouseButton1Click:Connect(function() close(false) end))
	jan:Add(confirmBtn.MouseButton1Click:Connect(function() close(true) end))

	jan:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or closed then return end
		if input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.KeypadEnter then
			close(true)
		elseif input.KeyCode == Enum.KeyCode.Escape then
			close(false)
		end
	end))

	Tween(backdrop, { BackgroundTransparency = 0.5 }, 0.18)
	Tween(dialog, { BackgroundTransparency = 0 }, 0.18)
	Tween(dialogStroke, { Transparency = 0.8 }, 0.18)
	Tween(titleLabel, { TextTransparency = 0 }, 0.2)
	if textLabel then Tween(textLabel, { TextTransparency = 0 }, 0.2) end
	Tween(scale, { Scale = 1 }, 0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

	return { Close = close }
end

function NullUI:Modal(opts)
	opts = opts or {}
	local title       = opts.Title or "Modal"
	local text        = opts.Text or ""
	local confirmText = opts.ConfirmText or "Confirm"
	local cancelText  = opts.CancelText or "Cancel"
	local danger      = opts.Danger == true
	local fields      = opts.Fields or {}
	local anchorFrame = opts.Window
	if type(anchorFrame) == "table" then
		anchorFrame = anchorFrame._gui
	end

	local root = NullUI._Root
	local jan = Janitor.new()

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "ModalBackdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.ZIndex = Z.Modal
	backdrop.Parent = root

	local dialog = Instance.new("Frame")
	dialog.Name = "ModalDialog"
	dialog.AnchorPoint = Vector2.new(0.5, 0.5)
	do
		local cx, cy = ComputeDialogCenter(anchorFrame)
		local s = GetUIScale()
		dialog.Position = UDim2.fromOffset(math.round(cx / s), math.round(cy / s))
	end
	dialog.BackgroundColor3 = NullUI.Theme.Surface
	dialog.BackgroundTransparency = 1
	dialog.BorderSizePixel = 0
	dialog.Active = true
	dialog.ClipsDescendants = true
	dialog.AutomaticSize = Enum.AutomaticSize.Y
	dialog.Size = UDim2.new(0, 360, 0, 0)
	dialog.ZIndex = Z.ModalTop
	dialog.Parent = backdrop
	Corner(dialog, 16)
	local dialogStroke = Stroke(dialog, Color3.new(1, 1, 1), 1, 1)

	local scale = Instance.new("UIScale")
	scale.Scale = 0.9
	scale.Parent = dialog

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 20)
	padding.PaddingBottom = UDim.new(0, 18)
	padding.PaddingLeft = UDim.new(0, 20)
	padding.PaddingRight = UDim.new(0, 20)
	padding.Parent = dialog

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 14)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = dialog

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = danger and NullUI.Theme.Danger or NullUI.Theme.Text
	titleLabel.TextTransparency = 1
	titleLabel.TextSize = 18
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextWrapped = true
	titleLabel.AutomaticSize = Enum.AutomaticSize.Y
	titleLabel.Size = UDim2.new(1, 0, 0, 20)
	titleLabel.LayoutOrder = 1
	titleLabel.ZIndex = Z.ModalTop + 1
	titleLabel.Parent = dialog

	local textLabel
	if text ~= "" then
		textLabel = Instance.new("TextLabel")
		textLabel.BackgroundTransparency = 1
		textLabel.FontFace = NullUI.Theme.FontRegular
		textLabel.Text = text
		textLabel.TextColor3 = NullUI.Theme.TextDim
		textLabel.TextTransparency = 1
		textLabel.TextSize = 13
		textLabel.TextWrapped = true
		textLabel.TextXAlignment = Enum.TextXAlignment.Left
		textLabel.LineHeight = 1.25
		textLabel.AutomaticSize = Enum.AutomaticSize.Y
		textLabel.Size = UDim2.new(1, 0, 0, 14)
		textLabel.LayoutOrder = 2
		textLabel.ZIndex = Z.ModalTop + 1
		textLabel.Parent = dialog
	end

	local fieldsHolder = Instance.new("Frame")
	fieldsHolder.BackgroundTransparency = 1
	fieldsHolder.AutomaticSize = Enum.AutomaticSize.Y
	fieldsHolder.Size = UDim2.new(1, 0, 0, 0)
	fieldsHolder.LayoutOrder = 3
	fieldsHolder.ZIndex = Z.ModalTop + 1
	fieldsHolder.Parent = dialog

	local fieldsLayout = Instance.new("UIListLayout")
	fieldsLayout.Padding = UDim.new(0, 10)
	fieldsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	fieldsLayout.Parent = fieldsHolder

	local fieldBoxes = {}

	for i, field in ipairs(fields) do
		local isTextarea = field.Type == "textarea"
		local labelH = field.Label and field.Label ~= "" and 16 or 0
		local boxH = isTextarea and 60 or 34

		local holder = Instance.new("Frame")
		holder.BackgroundTransparency = 1
		holder.AutomaticSize = Enum.AutomaticSize.Y
		holder.Size = UDim2.new(1, 0, 0, 0)
		holder.LayoutOrder = i
		holder.ZIndex = Z.ModalTop + 1
		holder.Parent = fieldsHolder

		local holderLayout = Instance.new("UIListLayout")
		holderLayout.Padding = UDim.new(0, 4)
		holderLayout.SortOrder = Enum.SortOrder.LayoutOrder
		holderLayout.Parent = holder

		if labelH > 0 then
			local lbl = Instance.new("TextLabel")
			lbl.BackgroundTransparency = 1
			lbl.FontFace = NullUI.Theme.FontRegular
			lbl.Text = string.upper(field.Label)
			lbl.TextColor3 = danger and NullUI.Theme.Danger or NullUI.Theme.TextDim
			lbl.TextSize = 11
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.Size = UDim2.new(1, 0, 0, labelH)
			lbl.LayoutOrder = 1
			lbl.ZIndex = Z.ModalTop + 2
			lbl.Parent = holder
		end

		local fieldFrame = Instance.new("Frame")
		fieldFrame.BackgroundColor3 = Color3.new(1, 1, 1)
		fieldFrame.BackgroundTransparency = 0.93
		fieldFrame.BorderSizePixel = 0
		fieldFrame.Size = UDim2.new(1, 0, 0, boxH)
		fieldFrame.LayoutOrder = 2
		fieldFrame.ZIndex = Z.ModalTop + 2
		fieldFrame.Parent = holder
		Corner(fieldFrame, 9)
		local fieldStroke = Stroke(fieldFrame, Color3.new(1, 1, 1), 1, 0.88)

		local fieldPad = Instance.new("UIPadding")
		fieldPad.PaddingLeft = UDim.new(0, 10)
		fieldPad.PaddingRight = UDim.new(0, 10)
		fieldPad.PaddingTop = UDim.new(0, isTextarea and 8 or 0)
		fieldPad.Parent = fieldFrame

		local box = Instance.new("TextBox")
		box.ClearTextOnFocus = false
		box.MultiLine = isTextarea
		box.FontFace = NullUI.Theme.FontRegular
		box.PlaceholderText = field.Placeholder or ""
		box.PlaceholderColor3 = Color3.fromRGB(120, 120, 122)
		box.Text = tostring(field.Default or "")
		box.TextColor3 = NullUI.Theme.Text
		box.TextSize = 13
		box.TextXAlignment = Enum.TextXAlignment.Left
		box.TextYAlignment = isTextarea and Enum.TextYAlignment.Top or Enum.TextYAlignment.Center
		box.TextWrapped = isTextarea
		box.ClipsDescendants = true
		box.BackgroundTransparency = 1
		box.Size = UDim2.fromScale(1, 1)
		box.ZIndex = Z.ModalTop + 3
		box.Parent = fieldFrame

		if field.MaxLength then
			jan:Add(box:GetPropertyChangedSignal("Text"):Connect(function()
				if utf8.len(box.Text) and utf8.len(box.Text) > field.MaxLength then
					box.Text = string.sub(box.Text, 1, field.MaxLength)
				end
			end))
		end

		jan:Add(box.Focused:Connect(function()
			Tween(fieldStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
			Tween(fieldFrame, { BackgroundTransparency = 0.85 }, 0.15)
		end))
		jan:Add(box.FocusLost:Connect(function()
			Tween(fieldStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, 0.15)
			Tween(fieldFrame, { BackgroundTransparency = 0.93 }, 0.15)
		end))

		fieldBoxes[field.Key or i] = { Type = field.Type, Box = box }
	end

	local buttonsRow = Instance.new("Frame")
	buttonsRow.BackgroundTransparency = 1
	buttonsRow.Size = UDim2.new(1, 0, 0, 38)
	buttonsRow.LayoutOrder = 4
	buttonsRow.ZIndex = Z.ModalTop + 1
	buttonsRow.Parent = dialog

	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingTop = UDim.new(0, 4)
	rowPad.Parent = buttonsRow

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = buttonsRow

	local function makeButton(text_, order, filled)
		local tint = (filled and danger) and NullUI.Theme.Danger or Color3.new(1, 1, 1)

		local btn = Instance.new("TextButton")
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = tint
		btn.BackgroundTransparency = filled and (danger and 0.55 or 0.82) or 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.new(0.5, -4, 1, 0)
		btn.LayoutOrder = order
		btn.ZIndex = Z.ModalTop + 1
		btn.Parent = buttonsRow
		Corner(btn, 10)
		local btnStroke = Stroke(btn, tint, 1, filled and 0.7 or 0.85)

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.FontFace = NullUI.Theme.Font
		lbl.Text = text_
		lbl.TextColor3 = (filled and danger) and NullUI.Theme.Danger or NullUI.Theme.Text
		lbl.TextSize = 14
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.ZIndex = Z.ModalTop + 2
		lbl.Parent = btn

		local baseBg = btn.BackgroundTransparency
		local baseStroke = btnStroke.Transparency

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = math.max(baseBg - 0.1, 0) }, 0.12)
			Tween(btnStroke, { Transparency = math.max(baseStroke - 0.15, 0) }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = baseBg }, 0.12)
			Tween(btnStroke, { Transparency = baseStroke }, 0.12)
		end))

		return btn
	end

	local cancelBtn  = makeButton(cancelText, 1, false)
	local confirmBtn = makeButton(confirmText, 2, true)

	local function collectValues()
		local values = {}
		for key, entry in pairs(fieldBoxes) do
			if entry.Type == "tags" then
				local list = {}
				for piece in string.gmatch(entry.Box.Text, "[^,]+") do
					local trimmed = piece:gsub("^%s+", ""):gsub("%s+$", "")
					if trimmed ~= "" then table.insert(list, trimmed) end
				end
				values[key] = list
			else
				values[key] = entry.Box.Text
			end
		end
		return values
	end

	local closed = false
	local function close(confirmed)
		if closed then return end
		closed = true

		Tween(scale, { Scale = 0.94 }, 0.15, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		Tween(dialog, { BackgroundTransparency = 1 }, 0.15)
		Tween(dialogStroke, { Transparency = 1 }, 0.15)
		Tween(backdrop, { BackgroundTransparency = 1 }, 0.15)
		Tween(titleLabel, { TextTransparency = 1 }, 0.12)
		if textLabel then Tween(textLabel, { TextTransparency = 1 }, 0.12) end

		task.delay(0.18, function()
			jan:Destroy()
			if backdrop then backdrop:Destroy() end
		end)

		if opts.Callback then
			task.spawn(opts.Callback, confirmed, confirmed and collectValues() or nil)
		end
	end

	jan:Add(backdrop.MouseButton1Click:Connect(function() close(false) end))
	jan:Add(cancelBtn.MouseButton1Click:Connect(function() close(false) end))
	jan:Add(confirmBtn.MouseButton1Click:Connect(function() close(true) end))

	jan:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or closed then return end
		if input.KeyCode == Enum.KeyCode.Escape then
			close(false)
		end
	end))

	Tween(backdrop, { BackgroundTransparency = 0.5 }, 0.18)
	Tween(dialog, { BackgroundTransparency = 0 }, 0.18)
	Tween(dialogStroke, { Transparency = 0.8 }, 0.18)
	Tween(titleLabel, { TextTransparency = 0 }, 0.2)
	if textLabel then Tween(textLabel, { TextTransparency = 0 }, 0.2) end
	Tween(scale, { Scale = 1 }, 0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

	return { Close = close }
end

local DRAG_SMOOTH_SPEED = 22

local function SetupSmoothDrag(frame, handle, janitor)
	handle = handle or frame

	local detector = handle:FindFirstChildWhichIsA("UIDragDetector")
	if detector then detector.Enabled = false end

	local dragging = false
	local settling = false
	local mouseOffset = Vector2.zero
	local activeInput = nil

	local function frameOffset()
		local pos = frame.Position
		local parentSize = ViewportSize()
		if frame.Parent and frame.Parent:IsA("GuiObject") and frame.Parent.AbsoluteSize.X > 0 then
			parentSize = frame.Parent.AbsoluteSize
		end
		local s = GetUIScale()
		return Vector2.new(
			pos.X.Scale * parentSize.X + pos.X.Offset * s,
			pos.Y.Scale * parentSize.Y + pos.Y.Offset * s
		)
	end

	local currentPosition = frameOffset()
	local targetPosition = currentPosition

	local function clampToScreen(pos)
		local view = ViewportSize()
		local size = frame.AbsoluteSize
		local anchor = frame.AnchorPoint
		local minVisible = 60
		local left = pos.X - size.X * anchor.X
		local top  = pos.Y - size.Y * anchor.Y
		left = SafeClamp(left, -size.X + minVisible, view.X - minVisible)
		top  = SafeClamp(top, -GuiService:GetGuiInset().Y, view.Y - minVisible)
		return Vector2.new(left + size.X * anchor.X, top + size.Y * anchor.Y)
	end

	local api = {}

	function api.Sync()
		currentPosition = frameOffset()
		targetPosition = currentPosition
		settling = false
	end

	janitor:Add(handle.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		dragging = true
		settling = true
		activeInput = input
		currentPosition = frameOffset()
		targetPosition = currentPosition
		mouseOffset = Vector2.new(input.Position.X, input.Position.Y) - currentPosition
	end))

	janitor:Add(UserInputService.InputChanged:Connect(function(input)
		if not dragging then return end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if input.UserInputType == Enum.UserInputType.Touch
			and activeInput and input ~= activeInput then
			return
		end
		targetPosition = clampToScreen(
			Vector2.new(input.Position.X, input.Position.Y) - mouseOffset
		)
	end))

	janitor:Add(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = false
			activeInput = nil
		end
	end))

	janitor:Add(RunService.RenderStepped:Connect(function(dt)
		if not dragging and not settling then return end
		if not frame.Parent then return end

		local alpha = 1 - math.exp(-DRAG_SMOOTH_SPEED * dt)
		currentPosition = currentPosition:Lerp(targetPosition, alpha)

		if not dragging and (currentPosition - targetPosition).Magnitude < 0.5 then
			currentPosition = targetPosition
			settling = false
		end

		local s = GetUIScale()
		frame.Position = UDim2.fromOffset(
			math.round(currentPosition.X / s),
			math.round(currentPosition.Y / s)
		)
	end))

	return api
end

local function SetupResize(frame, handle, janitor, opts)
	opts = opts or {}
	local minSize = opts.MinSize or Vector2.new(420, 300)
	local onResize = opts.OnResize

	local resizing = false
	local startSize, startTopLeft, startInput, activeInput

	janitor:Add(handle.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		resizing = true
		activeInput = input
		startSize = frame.AbsoluteSize
		startTopLeft = frame.AbsolutePosition
		startInput = Vector2.new(input.Position.X, input.Position.Y)
	end))

	janitor:Add(UserInputService.InputChanged:Connect(function(input)
		if not resizing then return end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if input.UserInputType == Enum.UserInputType.Touch
			and activeInput and input ~= activeInput then
			return
		end

		local view = ViewportSize()
		local delta = Vector2.new(input.Position.X, input.Position.Y) - startInput
		local maxW = math.max(view.X - startTopLeft.X - 8, 100)
		local maxH = math.max(view.Y - startTopLeft.Y - 8, 100)
		local newW = SafeClamp(startSize.X + delta.X, math.min(minSize.X, maxW), maxW)
		local newH = SafeClamp(startSize.Y + delta.Y, math.min(minSize.Y, maxH), maxH)

		local s = GetUIScale()
		frame.Size = UDim2.fromOffset(math.round(newW / s), math.round(newH / s))

		local centerX = startTopLeft.X + newW / 2
		local centerY = startTopLeft.Y + newH / 2
		frame.Position = UDim2.fromOffset(math.round(centerX / s), math.round(centerY / s))

		if onResize then onResize(frame.Size, false) end
	end))

	janitor:Add(UserInputService.InputEnded:Connect(function(input)
		if not resizing then return end
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			resizing = false
			activeInput = nil
			if onResize then onResize(frame.Size, true) end
		end
	end))
end

local DRAG_THRESHOLD = 6

local function BaseCard(parent, height)
	local card = Instance.new("Frame")
	card.BackgroundColor3 = Color3.new(1, 1, 1)
	card.BackgroundTransparency = 0.96
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, 0, 0, height or 44)
	card.ZIndex = Z.Content
	card.Parent = parent
	Corner(card, NullUI.Theme.CornerRadiusSm)
	Stroke(card, Color3.new(1, 1, 1), 1, 0.95)
	return card
end

local function AddLeadingIcon(card, icon, height)
	local asset = icon and ResolveIcon(icon) or ""
	if asset == "" then return 14, nil end

	local img = Instance.new("ImageLabel")
	img.Name = "LeadingIcon"
	img.BackgroundTransparency = 1
	img.Image = asset
	img.ImageColor3 = NullUI.Theme.TextDim
	img.Size = UDim2.fromOffset(16, 16)
	img.AnchorPoint = Vector2.new(0, 0.5)
	img.Position = UDim2.new(0, 14, 0.5, 0)
	img.ZIndex = Z.Content + 1
	img.Parent = card
	return 14 + 16 + 10, img
end

local function AddTitleDesc(card, x, rightReserve, title, description, baseHeight, extraBottom)
	extraBottom = extraBottom or 0
	local hasDesc = description ~= nil and description ~= ""
	local titleH, descH, gap = 16, 14, 3

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextYAlignment = Enum.TextYAlignment.Center
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Size = UDim2.new(1, -(x + rightReserve), 0, titleH)
	titleLabel.Position = UDim2.fromOffset(x, 0)
	titleLabel.ZIndex = Z.Content + 1
	titleLabel.Parent = card

	local descLabel
	if hasDesc then
		descLabel = Instance.new("TextLabel")
		descLabel.Name = "Description"
		descLabel.BackgroundTransparency = 1
		descLabel.FontFace = NullUI.Theme.FontRegular
		descLabel.Text = description
		descLabel.TextColor3 = NullUI.Theme.TextDim
		descLabel.TextSize = 12
		descLabel.TextWrapped = true
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextYAlignment = Enum.TextYAlignment.Top
		descLabel.Size = UDim2.new(1, -(x + rightReserve), 0, descH)
		descLabel.Position = UDim2.fromOffset(x, titleH + gap)
		descLabel.ZIndex = Z.Content + 1
		descLabel.Parent = card
	end

	local lastWidth = -1

	local function relayout()
		local cardW = card.AbsoluteSize.X / GetUIScale()
		if cardW <= 0 then return end
		if math.abs(cardW - lastWidth) < 1 then return end
		lastWidth = cardW

		local avail = math.max(cardW - x - rightReserve, 40)
		local realDescH = descH
		if hasDesc then
			local _, h = MeasureText(description, 12, avail)
			realDescH = math.max(descH, h)
			descLabel.Size = UDim2.new(1, -(x + rightReserve), 0, realDescH)
		end

		local blockH = hasDesc and (titleH + gap + realDescH) or titleH
		local topPortion = math.max(baseHeight, blockH + 18)
		card.Size = UDim2.new(1, 0, 0, topPortion + extraBottom)

		local top = math.floor((topPortion - blockH) / 2)
		titleLabel.Position = UDim2.fromOffset(x, top)
		if hasDesc then
			descLabel.Position = UDim2.fromOffset(x, top + titleH + gap)
		end
	end

	card:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
	task.defer(relayout)

	return titleLabel, descLabel, relayout
end

local function AddEmptyState(scroll, overlayParent, janitor)
	local emptyState = Instance.new("Frame")
	emptyState.Name = "EmptyState"
	emptyState.BackgroundTransparency = 1
	emptyState.Size = UDim2.fromScale(1, 1)
	emptyState.ZIndex = (scroll.ZIndex or 0) + 5
	emptyState.Parent = overlayParent

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 6)
	layout.Parent = emptyState

	local icon = Instance.new("ImageLabel")
	icon.BackgroundTransparency = 1
	icon.Image = ResolveIcon("frown")
	icon.ImageColor3 = NullUI.Theme.TextDim
	icon.Size = UDim2.fromOffset(26, 26)
	icon.LayoutOrder = 1
	icon.ZIndex = emptyState.ZIndex + 1
	icon.Parent = emptyState

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.FontFace = NullUI.Theme.FontRegular
	label.Text = "There's nothing here yet"
	label.TextColor3 = NullUI.Theme.TextDim
	label.TextSize = 13
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.Size = UDim2.fromOffset(0, 16)
	label.LayoutOrder = 2
	label.ZIndex = emptyState.ZIndex + 1
	label.Parent = emptyState

	local function update()
		local hasContent = false
		for _, child in ipairs(scroll:GetChildren()) do
			local cn = child.ClassName
			if cn ~= "UIListLayout" and cn ~= "UIPadding" then
				hasContent = true
				break
			end
		end
		emptyState.Visible = not hasContent
	end

	janitor:Add(scroll.ChildAdded:Connect(update))
	janitor:Add(scroll.ChildRemoved:Connect(update))
	update()

	return emptyState
end

local Window = {}
Window.__index = Window

local Tab = {}
Tab.__index = Tab

function NullUI:CreateWindow(opts)
	opts = opts or {}
	local size = opts.Size or UDim2.fromOffset(605, 405)

	if IsMobileDevice then
		local vp = ViewportSize()
		local s  = GetUIScale()
		size = UDim2.fromOffset(
			math.floor(math.min(size.X.Offset, (vp.X / s) * 0.88)),
			math.floor(math.min(size.Y.Offset, (vp.Y / s) * 0.78))
		)
	end
	local margin = NullUI.Theme.Margin

	local root = NullUI._Root
	local jan = Janitor.new()

	local main = Instance.new("Frame")
	main.Name = "Window"
	main.AnchorPoint = Vector2.new(0.5, 0.5)
	main.Position = UDim2.fromScale(0.5, 0.55)
	main.Size = size
	main.BackgroundColor3 = NullUI.Theme.Background
	main.BackgroundTransparency = 1
	main.BorderSizePixel = 0
	main.ClipsDescendants = true
	main.ZIndex = Z.Window
	main.Parent = root
	Corner(main, NullUI.Theme.CornerRadius)
	Stroke(main, Color3.new(1, 1, 1), 1, 0.92)
	GlassLayer(main, NullUI.Theme.CornerRadius, 0.985)

	local topbar = Instance.new("Frame")
	topbar.Name = "TopBar"
	topbar.BackgroundTransparency = 1
	topbar.Size = UDim2.new(1, 0, 0, 52)
	topbar.ZIndex = Z.Content
	topbar.Parent = main

	local controlsHolder = Instance.new("Frame")
	controlsHolder.Name = "WindowControls"
	controlsHolder.AnchorPoint = Vector2.new(1, 0.5)
	controlsHolder.Position = UDim2.new(1, -margin, 0.5, 0)
	controlsHolder.Size = UDim2.fromOffset(120, 26)
	controlsHolder.BackgroundTransparency = 1
	controlsHolder.ZIndex = Z.Content + 1
	controlsHolder.Parent = topbar

	local controlsLayout = Instance.new("UIListLayout")
	controlsLayout.FillDirection = Enum.FillDirection.Horizontal
	controlsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	controlsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	controlsLayout.Padding = UDim.new(0, 4)
	controlsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	controlsLayout.Parent = controlsHolder

	local function addControl(icon, name, order, hoverColor)
		local btn = Instance.new("TextButton")
		btn.Name = name
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = Color3.new(1, 1, 1)
		btn.BackgroundTransparency = 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.fromOffset(26, 26)
		btn.LayoutOrder = order
		btn.ZIndex = Z.Content + 1
		btn.Parent = controlsHolder
		Corner(btn, 8)

		local ic = Instance.new("ImageLabel")
		ic.BackgroundTransparency = 1
		ic.Image = ResolveIcon(icon)
		ic.ImageColor3 = NullUI.Theme.TextDim
		ic.Size = UDim2.fromOffset(14, 14)
		ic.AnchorPoint = Vector2.new(0.5, 0.5)
		ic.Position = UDim2.fromScale(0.5, 0.5)
		ic.ZIndex = Z.Content + 2
		ic.Parent = btn

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = 0.9 }, 0.12)
			Tween(ic, { ImageColor3 = hoverColor or NullUI.Theme.Text }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = 1 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
		end))
		return btn
	end

	local searchBtn = addControl("search",   "SearchButton",     1)
	local minBtn    = addControl("minus",    "MinimizeButton",   2)
	local fullBtn   = addControl("maximize", "FullscreenButton", 3)
	local closeBtn  = addControl("x",        "CloseButton",      4)

	local titleStartX  = margin + 5
	local titleTextPad = 146

	local hasIcon = opts.Icon and opts.Icon ~= ""
	if hasIcon then
		local windowIcon = Instance.new("ImageLabel")
		windowIcon.Name = "WindowIcon"
		windowIcon.BackgroundTransparency = 1
		windowIcon.Image = ResolveIcon(opts.Icon)
		windowIcon.ImageColor3 = NullUI.Theme.Text
		windowIcon.Size = UDim2.fromOffset(20, 20)
		windowIcon.AnchorPoint = Vector2.new(0, 0.5)
		windowIcon.Position = UDim2.new(0, titleStartX, 0.5, 0)
		windowIcon.ZIndex = Z.Content
		windowIcon.Parent = topbar
		titleStartX += 20 + 8
	end

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "Title"
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = opts.Title or "Window"
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 16
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextYAlignment = Enum.TextYAlignment.Center
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Position = UDim2.fromOffset(titleStartX, opts.Subtitle and 8 or 0)
	titleLabel.Size = UDim2.new(1, -titleStartX - titleTextPad, 0, 20)
	titleLabel.ZIndex = Z.Content
	titleLabel.Parent = topbar

	local subLabel
	if opts.Subtitle then
		subLabel = Instance.new("TextLabel")
		subLabel.Name = "Subtitle"
		subLabel.BackgroundTransparency = 1
		subLabel.FontFace = NullUI.Theme.FontRegular
		subLabel.Text = opts.Subtitle
		subLabel.TextColor3 = NullUI.Theme.TextDim
		subLabel.TextSize = 13
		subLabel.TextXAlignment = Enum.TextXAlignment.Left
		subLabel.TextYAlignment = Enum.TextYAlignment.Center
		subLabel.TextTruncate = Enum.TextTruncate.AtEnd
		subLabel.Position = UDim2.fromOffset(titleStartX, 28)
		subLabel.Size = UDim2.new(1, -titleStartX - titleTextPad, 0, 14)
		subLabel.ZIndex = Z.Content
		subLabel.Parent = topbar
	end

	local tabBar = Instance.new("ScrollingFrame")
	tabBar.Name = "TabBar"
	tabBar.BackgroundTransparency = 1
	tabBar.BorderSizePixel = 0
	tabBar.Position = UDim2.fromOffset(margin, 58)
	tabBar.Size = UDim2.new(0, 130, 1, -(58 + margin))
	tabBar.ScrollBarThickness = 0
	tabBar.ScrollingDirection = Enum.ScrollingDirection.Y
	tabBar.AutomaticCanvasSize = Enum.AutomaticSize.Y
	tabBar.CanvasSize = UDim2.new(0, 0, 0, 0)
	tabBar.ZIndex = Z.Content
	tabBar.Parent = main

	local tabBarLayout = Instance.new("UIListLayout")
	tabBarLayout.Padding = UDim.new(0, 4)
	tabBarLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tabBarLayout.Parent = tabBar

	AddScrollbar(tabBar)

	local tabIndicatorLayer = Instance.new("Frame")
	tabIndicatorLayer.Name = "TabIndicatorLayer"
	tabIndicatorLayer.BackgroundTransparency = 1
	tabIndicatorLayer.ClipsDescendants = true
	tabIndicatorLayer.ZIndex = Z.Window
	tabIndicatorLayer.Position = tabBar.Position
	tabIndicatorLayer.Size = tabBar.Size
	tabIndicatorLayer.Parent = main

	local tabIndicator = Instance.new("Frame")
	tabIndicator.Name = "Indicator"
	tabIndicator.BackgroundColor3 = Color3.new(1, 1, 1)
	tabIndicator.BackgroundTransparency = 1
	tabIndicator.BorderSizePixel = 0
	tabIndicator.ZIndex = Z.Window
	tabIndicator.Size = UDim2.new(1, 0, 0, 34)
	tabIndicator.Position = UDim2.new(0, 0, 0, 0)
	tabIndicator.Parent = tabIndicatorLayer
	Corner(tabIndicator, 10)

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.94
	divider.BorderSizePixel = 0
	divider.Position = UDim2.new(0, margin + 144, 0, 58)
	divider.Size = UDim2.new(0, 1, 1, -(58 + margin))
	divider.ZIndex = Z.Content
	divider.Parent = main

	local contentX = margin + 144 + 16
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Position = UDim2.new(0, contentX, 0, 58)
	content.Size = UDim2.new(1, -contentX - margin, 1, -(58 + margin))
	content.ZIndex = Z.Content
	content.Parent = main

	local resizeHandle = Instance.new("ImageButton")
	resizeHandle.Name = "ResizeHandle"
	resizeHandle.BackgroundTransparency = 1
	resizeHandle.AutoButtonColor = false
	resizeHandle.Image = "rbxassetid://120997033468887"
	resizeHandle.ImageColor3 = NullUI.Theme.TextDim
	resizeHandle.ImageTransparency = 0.35
	resizeHandle.AnchorPoint = Vector2.new(1, 1)
	resizeHandle.Position = UDim2.new(1, -4, 1, -4)
	resizeHandle.Size = UDim2.fromOffset(16, 16)
	resizeHandle.ZIndex = Z.Content + 4
	resizeHandle.Parent = main

	jan:Add(resizeHandle.MouseEnter:Connect(function()
		Tween(resizeHandle, { ImageTransparency = 0 }, 0.12)
	end))
	jan:Add(resizeHandle.MouseLeave:Connect(function()
		Tween(resizeHandle, { ImageTransparency = 0.35 }, 0.12)
	end))

	Tween(main, { BackgroundTransparency = 0.15 }, 0.6, Enum.EasingStyle.Exponential)

	local self = setmetatable({
		_gui            = main,
		_content        = content,
		_tabBar         = tabBar,
		_tabIndicatorLayer = tabIndicatorLayer,
		_tabIndicator   = tabIndicator,
		_titleLabel     = titleLabel,
		_subLabel       = subLabel,
		_tabs           = {},
		_currentTab     = nil,
		_normalSize     = size,
		_fullscreen     = false,
		_janitor        = jan,
		_state          = "open",
		_busy           = false,
		_destroyed      = false,
		_searchIndex    = {},
		_useBlur        = opts.UseBlur ~= false,
		_defaultTabName = opts.DefaultTab,
		_tabChangeListeners = {},
	}, Window)

	table.insert(NullUI._Windows, self)

	if opts.Draggable ~= false then
		self._drag = SetupSmoothDrag(main, topbar, jan)
	end

	if opts.Resizable ~= false then
		SetupResize(main, resizeHandle, jan, {
			MinSize = Vector2.new(
				math.min((opts.MinSize or Vector2.new(420, 300)).X, size.X.Offset),
				math.min((opts.MinSize or Vector2.new(420, 300)).Y, size.Y.Offset)
			),
			OnResize = function(newSize, finished)
				if self._fullscreen then return end
				if finished then
					self._normalSize = newSize
					self._sizeBeforeMinimize = newSize
				end
			end,
		})
	else
		resizeHandle.Visible = false
	end

	if opts.UseBlur ~= false then
		self._acrylic = CreateWindowAcrylic(main)
		jan:Add(self._acrylic)
		VisibleWindows = VisibleWindows + 1
		UpdateBlur()
	end

	jan:Add(closeBtn.MouseButton1Click:Connect(function()
		NullUI:Confirm({
			Title = "Close Window",
			Text = "Do you want to close this window? You will not be able to open it again. "
				.. "If you just want to hide it, use the minimize button instead.",
			ConfirmText = "Close Window",
			CancelText = "Cancel",
			Danger = true,
			Window = self,
			Callback = function(confirmed)
				if confirmed then self:Destroy() end
			end,
		})
	end))

	jan:Add(minBtn.MouseButton1Click:Connect(function() self:Toggle() end))
	jan:Add(fullBtn.MouseButton1Click:Connect(function() self:ToggleFullscreen() end))
	jan:Add(searchBtn.MouseButton1Click:Connect(function() self:_OpenSearch() end))

	jan:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or KeybindCapturing then return end
		if self._state ~= "open" then return end
		local ctrlDown = UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
			or UserInputService:IsKeyDown(Enum.KeyCode.LeftMeta)
			or UserInputService:IsKeyDown(Enum.KeyCode.RightMeta)
		if ctrlDown and input.KeyCode == Enum.KeyCode.K then
			self:_OpenSearch()
		end
	end))

	local toggleKey = opts.ToggleKeybind
	if toggleKey == nil then
		toggleKey = Enum.KeyCode.RightShift
	end

	if toggleKey then
		jan:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
			if gameProcessed or KeybindCapturing then return end
			if UserInputService:GetFocusedTextBox() then return end
			if input.UserInputType == Enum.UserInputType.Keyboard and input.KeyCode == toggleKey then
				self:Toggle()
			end
		end))
	end

	if IsMobileDevice then
		local mobileToggle = Instance.new("ImageButton")
		mobileToggle.Name = "MobileToggleButton"
		mobileToggle.BackgroundColor3 = Color3.fromRGB(1, 1, 1)
		mobileToggle.BackgroundTransparency = 1
		mobileToggle.BorderSizePixel = 0
		local topInset  = GuiService:GetGuiInset().Y
		local toggleSize = 45
		local bandY = -(topInset / GetUIScale()) + ((topInset / GetUIScale()) - toggleSize) / 2

		mobileToggle.AnchorPoint = Vector2.new(0, 0)
		mobileToggle.Position = opts.TogglePosition or UDim2.fromOffset(300, math.floor(bandY))
		mobileToggle.Size = UDim2.fromOffset(toggleSize, toggleSize)
		mobileToggle.Image = "rbxassetid://136834285051667"
		mobileToggle.ZIndex = Z.Toast
		mobileToggle.Parent = root

		local mobileToggleCorner = Instance.new("UICorner")
		mobileToggleCorner.CornerRadius = UDim.new(1, 0)
		mobileToggleCorner.Parent = mobileToggle

		local DRAG_SLOP = 8
		local dragInput, dragStart, startPos, dragged

		jan:Add(mobileToggle.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.Touch
				and input.UserInputType ~= Enum.UserInputType.MouseButton1 then
				return
			end
			dragInput = input
			dragStart = input.Position
			startPos  = mobileToggle.Position
			dragged   = false
		end))

		jan:Add(UserInputService.InputChanged:Connect(function(input)
			if input ~= dragInput or not dragStart then return end
			local delta = input.Position - dragStart
			if not dragged and delta.Magnitude > DRAG_SLOP then dragged = true end
			if not dragged then return end
			local s = GetUIScale()
			mobileToggle.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X / s,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y / s
			)
		end))

		jan:Add(UserInputService.InputEnded:Connect(function(input)
			if input ~= dragInput then return end
			dragInput, dragStart = nil, nil
			if not dragged then
				self:Toggle()
			end
		end))

		jan:Add(mobileToggle)
	elseif toggleKey then
		NullUI:Notify({
			Title = "Minimize Keybind",
			Text  = "Press " .. toggleKey.Name .. " to minimize or open this panel.",
			Type  = "info",
			Duration = 15,
		})
	end

	return self
end

function Window:SetTitle(title, subtitle)
	if self._titleLabel then self._titleLabel.Text = title or self._titleLabel.Text end
	if subtitle and self._subLabel then self._subLabel.Text = subtitle end
end

function Window:IsOpen()
	return self._state == "open"
end

function Window:Destroy()
	if self._destroyed then return end
	self._destroyed = true

	local idx = table.find(NullUI._Windows, self)
	if idx then table.remove(NullUI._Windows, idx) end

	CloseAnyOpenPopup()

	if self._state == "open" and self._useBlur then
		VisibleWindows = math.max(0, VisibleWindows - 1)
	end
	UpdateBlur()

	local gui = self._gui

	Tween(gui, {
		Size = UDim2.new(gui.Size.X.Scale, gui.Size.X.Offset, 0, 0),
	}, 0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
	Tween(gui, { BackgroundTransparency = 1 }, 0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.In)

	task.delay(0.34, function()
		self._janitor:Destroy()
		if gui then gui:Destroy() end
	end)
end

function Window:Toggle()
	if self._destroyed or self._busy then return end
	if self._state == "open" then
		self:Close()
	else
		self:Open()
	end
end

function Window:Close()
	if self._destroyed or self._busy or self._state ~= "open" then return end
	self._busy = true
	self._state = "closed"

	CloseAnyOpenPopup()

	if self._useBlur then
		VisibleWindows = math.max(0, VisibleWindows - 1)
		UpdateBlur()
	end

	local gui = self._gui
	self._sizeBeforeMinimize = self._fullscreen
		and UDim2.new(0.94, 0, 0.9, 0)
		or (self._normalSize or gui.Size)

	Tween(gui, {
		Size = UDim2.new(gui.Size.X.Scale, gui.Size.X.Offset, 0, 0),
	}, 0.28, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
	Tween(gui, { BackgroundTransparency = 1 }, 0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.In)

	task.delay(0.28, function()
		if self._destroyed then return end
		if self._state == "closed" and gui and gui.Parent then
			gui.Visible = false
		end
		self._busy = false
	end)

end

function Window:Open()
	if self._destroyed or self._busy or self._state ~= "closed" then return end
	self._busy = true
	self._state = "open"

	local gui = self._gui
	gui.Visible = true

	if self._useBlur then
		VisibleWindows = VisibleWindows + 1
		UpdateBlur()
	end

	local targetSize = self._sizeBeforeMinimize or self._normalSize
	Tween(gui, {
		Size = targetSize,
		BackgroundTransparency = 0.15,
	}, 0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

	task.delay(0.33, function()
		self._busy = false
		if self._drag then self._drag.Sync() end
	end)
end

function Window:ToggleFullscreen()
	if self._destroyed then return end
	local gui = self._gui
	self._fullscreen = not self._fullscreen

	CloseAnyOpenPopup()

	if self._fullscreen then
		self._preFullscreenPosition = gui.Position
		Tween(gui, {
			Size = UDim2.new(0.94, 0, 0.9, 0),
			Position = UDim2.fromScale(0.5, 0.5),
		}, 0.35, Enum.EasingStyle.Quint)
	else
		Tween(gui, {
			Size = self._normalSize,
			Position = self._preFullscreenPosition or UDim2.fromScale(0.5, 0.55),
		}, 0.35, Enum.EasingStyle.Quint)
	end

	task.delay(0.36, function()
		if self._drag then self._drag.Sync() end
	end)
end

function Window:AddTabLine()
	local holder = Instance.new("Frame")
	holder.Name = "TabLine"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.new(1, 0, 0, 9)
	holder.ZIndex = Z.Content
	holder.Parent = self._tabBar

	local line = Instance.new("Frame")
	line.AnchorPoint = Vector2.new(0, 0.5)
	line.Position = UDim2.new(0, 4, 0.5, 0)
	line.Size = UDim2.new(1, -8, 0, 1)
	line.BackgroundColor3 = Color3.new(1, 1, 1)
	line.BackgroundTransparency = 0.92
	line.BorderSizePixel = 0
	line.ZIndex = Z.Content
	line.Parent = holder

	return holder
end

local DOCK_ICON_SIZE = 30
local DOCK_HEIGHT    = 34

function Window:AddDockButton(opts)
	opts = opts or {}
	local jan = self._janitor
	local margin = NullUI.Theme.Margin

	if not self._dock then
		local shrunkSize = UDim2.new(0, 130, 1, -(58 + margin + DOCK_HEIGHT + 10))
		self._tabBar.Size = shrunkSize
		self._tabIndicatorLayer.Size = shrunkSize

		local dock = Instance.new("Frame")
		dock.Name = "Dock"
		dock.BackgroundTransparency = 1
		dock.AnchorPoint = Vector2.new(0, 1)
		dock.Position = UDim2.new(0, margin, 1, -margin)
		dock.Size = UDim2.new(0, 130, 0, DOCK_HEIGHT)
		dock.ZIndex = Z.Content
		dock.Parent = self._gui

		local dockLayout = Instance.new("UIListLayout")
		dockLayout.FillDirection = Enum.FillDirection.Horizontal
		dockLayout.Padding = UDim.new(0, 6)
		dockLayout.SortOrder = Enum.SortOrder.LayoutOrder
		dockLayout.Parent = dock

		self._dock = dock
	end

	local btn = Instance.new("TextButton")
	btn.Name = opts.Name or "DockButton"
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BackgroundColor3 = Color3.new(1, 1, 1)
	btn.BackgroundTransparency = 0.95
	btn.BorderSizePixel = 0
	btn.Size = UDim2.fromOffset(DOCK_ICON_SIZE, DOCK_ICON_SIZE)
	btn.LayoutOrder = #self._dock:GetChildren()
	btn.ZIndex = Z.Content + 1
	btn.Parent = self._dock
	Corner(btn, 8)

	local icon = Instance.new("ImageLabel")
	icon.BackgroundTransparency = 1
	icon.Image = opts.Icon and ResolveIcon(opts.Icon) or ""
	icon.ImageColor3 = NullUI.Theme.TextDim
	icon.Size = UDim2.fromOffset(15, 15)
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.ZIndex = Z.Content + 2
	icon.Parent = btn

	local active = false

	jan:Add(btn.MouseEnter:Connect(function()
		if active then return end
		Tween(btn, { BackgroundTransparency = 0.85 }, 0.12)
		Tween(icon, { ImageColor3 = NullUI.Theme.Text }, 0.12)
	end))
	jan:Add(btn.MouseLeave:Connect(function()
		if active then return end
		Tween(btn, { BackgroundTransparency = 0.95 }, 0.12)
		Tween(icon, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
	end))
	jan:Add(btn.MouseButton1Click:Connect(function()
		if opts.Callback then task.spawn(opts.Callback) end
	end))

	return {
		Instance = btn,
		Icon = icon,
		SetActive = function(_, isActive)
			active = isActive and true or false
			Tween(btn, { BackgroundTransparency = active and 0.8 or 0.95 }, 0.12)
			Tween(icon, { ImageColor3 = active and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.12)
		end,
	}
end

local CHAT_CODE_FONT = "rbxasset://fonts/families/RobotoMono.json"

local function EscapeRichText(text)
	text = text:gsub("&", "&amp;")
	text = text:gsub("<", "&lt;")
	text = text:gsub(">", "&gt;")
	return text
end

local function MarkdownToRichText(text)
	text = EscapeRichText(text)

	text = text:gsub("`([^`\n]+)`", "<font family=\"" .. CHAT_CODE_FONT .. "\">%1</font>")

	text = text:gsub("%*%*(.-)%*%*", "<b>%1</b>")
	text = text:gsub("__(.-)__", "<b>%1</b>")

	text = text:gsub("%*([^%s*][^*]-)%*", "<i>%1</i>")
	text = text:gsub("_([^%s_][^_]-)_", "<i>%1</i>")

	return text
end

local function SplitMessageSegments(text)
	local segments = {}
	local pos = 1
	while true do
		local s, e, lang, code = text:find("```(%w*)\n?(.-)```", pos)
		if not s then
			local rest = text:sub(pos)
			if rest ~= "" then table.insert(segments, { kind = "text", content = rest }) end
			break
		end
		if s > pos then
			local before = text:sub(pos, s - 1)
			if before:match("%S") then
				table.insert(segments, { kind = "text", content = before })
			end
		end
		code = code:gsub("^%s+", ""):gsub("%s+$", "")
		table.insert(segments, { kind = "code", lang = lang ~= "" and lang or "lua", content = code })
		pos = e + 1
	end
	if #segments == 0 then
		table.insert(segments, { kind = "text", content = text })
	end
	return segments
end

local LUA_KEYWORDS = {
	["and"] = true, ["break"] = true, ["do"] = true, ["else"] = true, ["elseif"] = true,
	["end"] = true, ["false"] = true, ["for"] = true, ["function"] = true, ["if"] = true,
	["in"] = true, ["local"] = true, ["nil"] = true, ["not"] = true, ["or"] = true,
	["repeat"] = true, ["return"] = true, ["then"] = true, ["true"] = true,
	["until"] = true, ["while"] = true, ["continue"] = true,
}

local function HighlightLua(code)
	local out = {}
	local n = #code
	local i = 1

	while i <= n do
		local c = code:sub(i, i)

		if code:sub(i, i + 3) == "--[[" then
			local closeEnd = select(2, code:find("%]%]", i + 4))
			local stop = closeEnd or n
			out[#out + 1] = "<font color=\"#6A9955\">" .. code:sub(i, stop) .. "</font>"
			i = stop + 1
		elseif code:sub(i, i + 1) == "--" then
			local nl = code:find("\n", i, true)
			local stop = (nl or (n + 1)) - 1
			out[#out + 1] = "<font color=\"#6A9955\">" .. code:sub(i, stop) .. "</font>"
			i = stop + 1
		elseif c == '"' or c == "'" then
			local quote = c
			local j = i + 1
			while j <= n do
				local jc = code:sub(j, j)
				if jc == "\\" then
					j = j + 2
				elseif jc == quote or jc == "\n" then
					break
				else
					j = j + 1
				end
			end
			j = math.min(j, n)
			out[#out + 1] = "<font color=\"#CE9178\">" .. code:sub(i, j) .. "</font>"
			i = j + 1
		elseif c:match("%a") or c == "_" then
			local j = i
			while j <= n and code:sub(j, j):match("[%w_]") do j = j + 1 end
			local word = code:sub(i, j - 1)
			out[#out + 1] = LUA_KEYWORDS[word] and ("<font color=\"#C586C0\">" .. word .. "</font>") or word
			i = j
		elseif c:match("%d") then
			local j = i
			while j <= n and code:sub(j, j):match("[%d%.]") do j = j + 1 end
			out[#out + 1] = "<font color=\"#B5CEA8\">" .. code:sub(i, j - 1) .. "</font>"
			i = j
		else
			out[#out + 1] = c
			i = i + 1
		end
	end

	return table.concat(out)
end

function Window:AddPanelTab(opts)
	opts = opts or {}
	local self_ = self
	local tabObj = self:AddTab({
		Name   = opts.Name,
		Icon   = opts.Icon,
		Hidden = opts.Hidden ~= false,
	})
	tabObj._page.Visible = false
	local staleEmptyState = tabObj._group:FindFirstChild("EmptyState")
	if staleEmptyState then staleEmptyState.Visible = false end

	if opts.OnToggle then
		table.insert(self._tabChangeListeners, function(selected)
			task.spawn(opts.OnToggle, selected == tabObj)
		end)
	end

	local lastRealTab = nil
	local function openPanel()
		if self_._currentTab == tabObj then return end
		if self_._currentTab and not self_._currentTab.Hidden then
			lastRealTab = self_._currentTab
		end
		tabObj._select()
	end
	local function closePanel()
		if self_._currentTab ~= tabObj then return end
		if lastRealTab and not lastRealTab.Hidden then
			lastRealTab._select()
		elseif self_._tabs[1] and self_._tabs[1] ~= tabObj then
			self_._tabs[1]._select()
		end
	end

	return {
		Instance = tabObj._group,
		Tab = tabObj,
		Open = openPanel,
		Close = closePanel,
		Toggle = function()
			if self_._currentTab == tabObj then closePanel() else openPanel() end
		end,
		IsOpen = function() return self_._currentTab == tabObj end,
	}
end

function Window:AddDefaultCreditsPanel()
	return {
		Instance = nil,
		Tab = nil,
		Open = function() end,
		Close = function() end,
		Toggle = function() end,
		IsOpen = function() return false end,
		Destroy = function() end,
	}
end

function Window:AddSpotifyPanel(opts)
	opts = opts or {}
	local jan = self._janitor
	local dockBtn
	local connectBridge
	local hasOpenedSpotify = false
	local panel
	panel = self:AddPanelTab({
		Name = opts.Name or "Spotify",
		Icon = opts.Icon or "Lucide:music-2",
		OnToggle = function(isOpen)
			if dockBtn then dockBtn:SetActive(isOpen) end
			if isOpen and not hasOpenedSpotify then
				hasOpenedSpotify = true
				if opts.AutoConnect == true and opts.BridgeUrl ~= "" then
					task.defer(function()
						if connectBridge then connectBridge() end
					end)
				end
			end
			if opts.OnToggle then task.spawn(opts.OnToggle, isOpen) end
		end,
	})

	local function websocketConnect()
		local candidates = {}
		pcall(function()
			if WebSocket and type(WebSocket.connect) == "function" then
				table.insert(candidates, WebSocket.connect)
			end
		end)
		pcall(function()
			if websocket and type(websocket.connect) == "function" then
				table.insert(candidates, websocket.connect)
			end
		end)
		pcall(function()
			if syn and syn.websocket and type(syn.websocket.connect) == "function" then
				table.insert(candidates, syn.websocket.connect)
			end
		end)
		return candidates[1]
	end

	local HEADER_H = 0
	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.ZIndex = Z.Content + 1
	header.Parent = panel.Instance
	header.Visible = false

	local headerPad = Instance.new("UIPadding")
	headerPad.PaddingLeft = UDim.new(0, 14)
	headerPad.PaddingRight = UDim.new(0, 8)
	headerPad.Parent = header

	local titleIcon = Instance.new("ImageLabel")
	titleIcon.BackgroundTransparency = 1
	titleIcon.Image = ResolveIcon(opts.Icon or "Lucide:music-2")
	titleIcon.ImageColor3 = Color3.fromRGB(30, 215, 96)
	titleIcon.AnchorPoint = Vector2.new(0, 0.5)
	titleIcon.Position = UDim2.new(0, 0, 0.5, 0)
	titleIcon.Size = UDim2.fromOffset(15, 15)
	titleIcon.ZIndex = Z.Content + 2
	titleIcon.Parent = header

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = opts.Title or "Spotify Player"
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.AnchorPoint = Vector2.new(0, 0.5)
	titleLabel.Position = UDim2.new(0, 22, 0.5, 0)
	titleLabel.Size = UDim2.new(1, -62, 0, 18)
	titleLabel.ZIndex = Z.Content + 2
	titleLabel.Parent = header

	local closeBtn = Instance.new("TextButton")
	closeBtn.Text = ""
	closeBtn.AutoButtonColor = false
	closeBtn.BackgroundTransparency = 1
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Position = UDim2.new(1, 0, 0.5, 0)
	closeBtn.Size = UDim2.fromOffset(26, 26)
	closeBtn.ZIndex = Z.Content + 2
	closeBtn.Parent = header

	local closeIcon = Instance.new("ImageLabel")
	closeIcon.BackgroundTransparency = 1
	closeIcon.Image = ResolveIcon("x")
	closeIcon.ImageColor3 = NullUI.Theme.TextDim
	closeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	closeIcon.Position = UDim2.fromScale(0.5, 0.5)
	closeIcon.Size = UDim2.fromOffset(13, 13)
	closeIcon.ZIndex = Z.Content + 3
	closeIcon.Parent = closeBtn
	jan:Add(closeBtn.MouseButton1Click:Connect(function() panel.Close() end))

	local divider = Instance.new("Frame")
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.94
	divider.BorderSizePixel = 0
	divider.Position = UDim2.fromOffset(0, HEADER_H)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.ZIndex = Z.Content + 1
	divider.Parent = panel.Instance
	divider.Visible = false

	local subTabHost = Instance.new("ScrollingFrame")
	subTabHost.Name = "SpotifySubTabs"
	subTabHost.BackgroundTransparency = 1
	subTabHost.BorderSizePixel = 0
	subTabHost.Position = UDim2.fromOffset(0, HEADER_H)
	subTabHost.Size = UDim2.new(1, 0, 1, -HEADER_H)
	subTabHost.ScrollBarThickness = 0
	subTabHost.ZIndex = Z.Content + 1
	subTabHost.Parent = panel.Instance

	local subTabRoot = setmetatable({
		Name = "Spotify Player",
		_page = subTabHost,
		_window = self,
		_janitor = jan,
		_group = panel.Instance,
	}, Tab)
	local playerSubTab = subTabRoot:AddSubTab({ Name = "Spotify Player", Icon = "Lucide:music-2" })
	local favoritesSubTab = subTabRoot:AddSubTab({ Name = "Favorites", Icon = "Lucide:heart" })
	local scroll = playerSubTab._page
	local list = scroll:FindFirstChild("PageLayout")
	local scrollPad = scroll:FindFirstChild("PagePadding")
	if scrollPad then
		scrollPad.PaddingTop = UDim.new(0, 0)
		scrollPad.PaddingLeft = UDim.new(0, 0)
		scrollPad.PaddingRight = UDim.new(0, 12)
		scrollPad.PaddingBottom = UDim.new(0, 6)
	end
	local favoritesPad = favoritesSubTab._page:FindFirstChild("PagePadding")
	if favoritesPad then
		favoritesPad.PaddingTop = UDim.new(0, 0)
		favoritesPad.PaddingLeft = UDim.new(0, 0)
		favoritesPad.PaddingRight = UDim.new(0, 12)
		favoritesPad.PaddingBottom = UDim.new(0, 6)
	end

	local function makeCard(height, order, parent)
		local card = Instance.new("Frame")
		card.BackgroundColor3 = Color3.new(1, 1, 1)
		card.BackgroundTransparency = 0.96
		card.BorderSizePixel = 0
		card.Size = UDim2.new(1, 0, 0, height)
		card.LayoutOrder = order
		card.ZIndex = Z.Content + 2
		card.Parent = parent or scroll
		Corner(card, 10)
		Stroke(card, Color3.new(1, 1, 1), 1, 0.94)
		return card
	end

	local guideParagraph = playerSubTab:AddParagraph({
		Title = "Quick setup",
		Icon = "Lucide:link-2",
		Text = "Copy the player link, keep it open in your browser, load a playlist and press Play once.",
	})
	guideParagraph.Instance.LayoutOrder = 1

	local statusCard = makeCard(30, 6)
	local statusDot = Instance.new("Frame")
	statusDot.BackgroundColor3 = Color3.fromRGB(125, 130, 128)
	statusDot.BorderSizePixel = 0
	statusDot.AnchorPoint = Vector2.new(0, 0.5)
	statusDot.Position = UDim2.new(0, 11, 0.5, 0)
	statusDot.Size = UDim2.fromOffset(7, 7)
	statusDot.ZIndex = Z.Content + 3
	statusDot.Parent = statusCard
	Corner(statusDot, 4)

	local statusLabel = Instance.new("TextLabel")
	statusLabel.BackgroundTransparency = 1
	statusLabel.FontFace = NullUI.Theme.FontRegular
	statusLabel.Text = "Bridge disconnected"
	statusLabel.TextColor3 = NullUI.Theme.TextDim
	statusLabel.TextSize = 12
	statusLabel.TextXAlignment = Enum.TextXAlignment.Left
	statusLabel.Position = UDim2.fromOffset(27, 0)
	statusLabel.Size = UDim2.new(1, -38, 1, 0)
	statusLabel.ZIndex = Z.Content + 3
	statusLabel.Parent = statusCard

	local nowCard = makeCard(164, 7)
	nowCard.ClipsDescendants = true
	local art = Instance.new("ImageLabel")
	art.BackgroundColor3 = Color3.fromRGB(30, 215, 96)
	art.BackgroundTransparency = 0.84
	art.BorderSizePixel = 0
	art.Image = ""
	art.ImageColor3 = Color3.new(1, 1, 1)
	art.ScaleType = Enum.ScaleType.Crop
	art.AnchorPoint = Vector2.new(0, 0)
	art.Position = UDim2.fromOffset(0, 12)
	art.Size = UDim2.fromOffset(88, 88)
	art.ZIndex = Z.Content + 3
	art.Parent = nowCard
	Corner(art, 12)
	Stroke(art, Color3.new(1, 1, 1), 1, 0.9)

	local artIcon = Instance.new("ImageLabel")
	artIcon.BackgroundTransparency = 1
	artIcon.Image = ResolveIcon("music-2")
	artIcon.ImageColor3 = Color3.fromRGB(30, 215, 96)
	artIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	artIcon.Position = UDim2.fromScale(0.5, 0.5)
	artIcon.Size = UDim2.fromOffset(28, 28)
	artIcon.ZIndex = Z.Content + 4
	artIcon.Parent = art

	local coverToken = 0
	local coverCache = {}
	local function showCover(url)
		coverToken += 1
		local token = coverToken
		url = type(url) == "string" and url or ""
		if url == "" then
			art.BackgroundTransparency = 0.84
			art.Image = ""
			artIcon.Visible = true
			artIcon.Image = ResolveIcon("music-2")
			artIcon.ImageColor3 = Color3.fromRGB(30, 215, 96)
			artIcon.BackgroundTransparency = 1
			artIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			artIcon.Size = UDim2.fromOffset(28, 28)
			artIcon.Position = UDim2.fromScale(0.5, 0.5)
			return
		end
		task.spawn(function()
			local asset = coverCache[url]
			if not asset and fn_customasset and fn_writefile and EnsureAssetsFolder() then
				local hash = 7
				for index = 1, #url do hash = (hash * 31 + url:byte(index)) % 2147483647 end
				local path = ASSETS_FOLDER .. "/spotify-cover-" .. tostring(hash) .. ".jpg"
				if not (fn_isfile and fn_isfile(path)) then
					local ok, body = pcall(function() return game:HttpGet(url) end)
					if ok and type(body) == "string" and #body > 256 then pcall(fn_writefile, path, body) end
				end
				if not fn_isfile or fn_isfile(path) then
					local ok, result = pcall(fn_customasset, path)
					if ok then asset = result; coverCache[url] = result end
				end
			end
			if token ~= coverToken or not asset then return end
			art.BackgroundTransparency = 1
			art.Image = asset
			artIcon.Visible = false
		end)
	end

	local nowPlayingTag = Instance.new("TextLabel")
	nowPlayingTag.BackgroundTransparency = 1
	nowPlayingTag.FontFace = NullUI.Theme.Font
	nowPlayingTag.Text = "NOW PLAYING"
	nowPlayingTag.TextColor3 = Color3.fromRGB(30, 215, 96)
	nowPlayingTag.TextSize = 9
	nowPlayingTag.TextXAlignment = Enum.TextXAlignment.Left
	nowPlayingTag.Position = UDim2.fromOffset(100, 9)
	nowPlayingTag.Size = UDim2.new(1, -100, 0, 12)
	nowPlayingTag.ZIndex = Z.Content + 3
	nowPlayingTag.Parent = nowCard

	local trackLabel = Instance.new("TextLabel")
	trackLabel.BackgroundTransparency = 1
	trackLabel.FontFace = NullUI.Theme.Font
	trackLabel.Text = "Nothing playing"
	trackLabel.TextColor3 = NullUI.Theme.Text
	trackLabel.TextSize = 15
	trackLabel.TextXAlignment = Enum.TextXAlignment.Left
	trackLabel.TextTruncate = Enum.TextTruncate.AtEnd
	trackLabel.Position = UDim2.fromOffset(100, 25)
	trackLabel.Size = UDim2.new(1, -100, 0, 20)
	trackLabel.ZIndex = Z.Content + 3
	trackLabel.Parent = nowCard

	local artistLabel = Instance.new("TextLabel")
	artistLabel.BackgroundTransparency = 1
	artistLabel.FontFace = NullUI.Theme.FontRegular
	artistLabel.Text = "Connect your Spotify bridge"
	artistLabel.TextColor3 = NullUI.Theme.TextDim
	artistLabel.TextSize = 12
	artistLabel.TextXAlignment = Enum.TextXAlignment.Left
	artistLabel.TextTruncate = Enum.TextTruncate.AtEnd
	artistLabel.Position = UDim2.fromOffset(100, 47)
	artistLabel.Size = UDim2.new(1, -100, 0, 16)
	artistLabel.ZIndex = Z.Content + 3
	artistLabel.Parent = nowCard

	local progressTrack = Instance.new("Frame")
	progressTrack.BackgroundColor3 = Color3.fromRGB(95, 100, 98)
	progressTrack.BackgroundTransparency = 0.45
	progressTrack.BorderSizePixel = 0
	progressTrack.Position = UDim2.fromOffset(100, 76)
	progressTrack.Size = UDim2.new(1, -100, 0, 5)
	progressTrack.ZIndex = Z.Content + 3
	progressTrack.Parent = nowCard
	Corner(progressTrack, 2)

	local progressFill = Instance.new("Frame")
	progressFill.BackgroundColor3 = Color3.fromRGB(30, 215, 96)
	progressFill.BorderSizePixel = 0
	progressFill.Size = UDim2.new(0, 0, 1, 0)
	progressFill.ZIndex = Z.Content + 4
	progressFill.Parent = progressTrack
	Corner(progressFill, 2)

	local progressKnob = Instance.new("Frame")
	progressKnob.BackgroundColor3 = Color3.fromRGB(235, 239, 237)
	progressKnob.BorderSizePixel = 0
	progressKnob.AnchorPoint = Vector2.new(0.5, 0.5)
	progressKnob.Position = UDim2.new(0, 0, 0.5, 0)
	progressKnob.Size = UDim2.fromOffset(9, 9)
	progressKnob.ZIndex = Z.Content + 6
	progressKnob.Parent = progressTrack
	Corner(progressKnob, 5)

	local seekBubble = Instance.new("Frame")
	seekBubble.BackgroundColor3 = Color3.fromRGB(21, 26, 24)
	seekBubble.BackgroundTransparency = 0.04
	seekBubble.BorderSizePixel = 0
	seekBubble.AnchorPoint = Vector2.new(0.5, 1)
	seekBubble.Position = UDim2.new(0, 0, 0, -8)
	seekBubble.Size = UDim2.fromOffset(48, 25)
	seekBubble.Visible = false
	seekBubble.ZIndex = Z.Content + 8
	seekBubble.Parent = progressTrack
	Corner(seekBubble, 7)
	Stroke(seekBubble, Color3.new(1, 1, 1), 1, 0.9)
	local seekBubbleLabel = Instance.new("TextLabel")
	seekBubbleLabel.BackgroundTransparency = 1
	seekBubbleLabel.FontFace = NullUI.Theme.Font
	seekBubbleLabel.Text = "0:00"
	seekBubbleLabel.TextColor3 = NullUI.Theme.Text
	seekBubbleLabel.TextSize = 10
	seekBubbleLabel.Size = UDim2.fromScale(1, 1)
	seekBubbleLabel.ZIndex = Z.Content + 9
	seekBubbleLabel.Parent = seekBubble

	local progressHitbox = Instance.new("TextButton")
	progressHitbox.Text = ""
	progressHitbox.AutoButtonColor = false
	progressHitbox.BackgroundTransparency = 1
	progressHitbox.BorderSizePixel = 0
	progressHitbox.Position = UDim2.fromOffset(100, 68)
	progressHitbox.Size = UDim2.new(1, -100, 0, 21)
	progressHitbox.ZIndex = Z.Content + 7
	progressHitbox.Parent = nowCard

	local timeLabel = Instance.new("TextLabel")
	timeLabel.BackgroundTransparency = 1
	timeLabel.FontFace = NullUI.Theme.FontRegular
	timeLabel.Text = "0:00"
	timeLabel.TextColor3 = NullUI.Theme.TextDim
	timeLabel.TextSize = 10
	timeLabel.TextXAlignment = Enum.TextXAlignment.Left
	timeLabel.Position = UDim2.fromOffset(100, 87)
	timeLabel.Size = UDim2.new(0.5, -50, 0, 14)
	timeLabel.ZIndex = Z.Content + 3
	timeLabel.Parent = nowCard

	local durationLabel = Instance.new("TextLabel")
	durationLabel.BackgroundTransparency = 1
	durationLabel.FontFace = NullUI.Theme.FontRegular
	durationLabel.Text = "0:00"
	durationLabel.TextColor3 = NullUI.Theme.TextDim
	durationLabel.TextSize = 10
	durationLabel.TextXAlignment = Enum.TextXAlignment.Right
	durationLabel.Position = UDim2.new(0.5, 50, 0, 87)
	durationLabel.Size = UDim2.new(0.5, -50, 0, 14)
	durationLabel.ZIndex = Z.Content + 3
	durationLabel.Parent = nowCard

	local controlsDivider = Instance.new("Frame")
	controlsDivider.BackgroundColor3 = Color3.new(1, 1, 1)
	controlsDivider.BackgroundTransparency = 0.93
	controlsDivider.BorderSizePixel = 0
	controlsDivider.Position = UDim2.fromOffset(0, 111)
	controlsDivider.Size = UDim2.new(1, 0, 0, 1)
	controlsDivider.ZIndex = Z.Content + 3
	controlsDivider.Parent = nowCard

	local controls = Instance.new("Frame")
	controls.BackgroundTransparency = 1
	controls.BorderSizePixel = 0
	controls.Position = UDim2.fromOffset(0, 114)
	controls.Size = UDim2.new(1, 0, 0, 44)
	controls.ZIndex = Z.Content + 3
	controls.Parent = nowCard
	local controlsLayout = Instance.new("UIListLayout")
	controlsLayout.FillDirection = Enum.FillDirection.Horizontal
	controlsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	controlsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	controlsLayout.Padding = UDim.new(0, 12)
	controlsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	controlsLayout.Parent = controls

	local controlRefs = {}
	local function makeControl(name, icon, order, primary)
		local button = Instance.new("TextButton")
		button.Name = name
		button.Text = ""
		button.AutoButtonColor = false
		button.BackgroundColor3 = primary and Color3.fromRGB(30, 215, 96) or Color3.new(1, 1, 1)
		button.BackgroundTransparency = primary and 0.05 or 0.94
		button.BorderSizePixel = 0
		button.Size = UDim2.fromOffset(primary and 36 or 32, primary and 36 or 32)
		button.LayoutOrder = order
		button.ZIndex = Z.Content + 3
		button.Parent = controls
		Corner(button, primary and 18 or 10)

		local image = Instance.new("ImageLabel")
		image.BackgroundTransparency = 1
		image.Image = ResolveIcon(icon)
		image.ImageColor3 = primary and Color3.fromRGB(12, 28, 18) or NullUI.Theme.TextDim
		image.AnchorPoint = Vector2.new(0.5, 0.5)
		image.Position = UDim2.fromScale(0.5, 0.5)
		image.Size = UDim2.fromOffset(primary and 17 or 15, primary and 17 or 15)
		image.ZIndex = Z.Content + 4
		image.Parent = button
		controlRefs[name] = { Button = button, Icon = image }
		return button
	end

	local shuffleBtn = makeControl("Shuffle", "shuffle", 1, false)
	local previousBtn = makeControl("Previous", "skip-back", 2, false)
	local playBtn = makeControl("PlayPause", "play", 3, true)
	local nextBtn = makeControl("Next", "skip-forward", 4, false)
	local repeatBtn = makeControl("Repeat", "repeat", 5, false)

	local function makeInputCard(order, title, placeholder, buttonIcon)
		local card = makeCard(66, order)
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.FontFace = NullUI.Theme.Font
		label.Text = title
		label.TextColor3 = NullUI.Theme.Text
		label.TextSize = 12
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.Position = UDim2.fromOffset(11, 6)
		label.Size = UDim2.new(1, -22, 0, 16)
		label.ZIndex = Z.Content + 3
		label.Parent = card

		local pill = Instance.new("Frame")
		pill.BackgroundColor3 = Color3.new(1, 1, 1)
		pill.BackgroundTransparency = 0.94
		pill.BorderSizePixel = 0
		pill.Position = UDim2.fromOffset(10, 27)
		pill.Size = UDim2.new(1, -20, 0, 30)
		pill.ZIndex = Z.Content + 3
		pill.Parent = card
		Corner(pill, 8)

		local button = Instance.new("TextButton")
		button.Text = ""
		button.AutoButtonColor = false
		button.BackgroundColor3 = Color3.new(1, 1, 1)
		button.BackgroundTransparency = 0.91
		button.BorderSizePixel = 0
		button.AnchorPoint = Vector2.new(1, 0)
		button.Position = UDim2.new(1, -3, 0, 3)
		button.Size = UDim2.fromOffset(34, 24)
		button.ZIndex = Z.Content + 5
		button.Parent = pill
		Corner(button, 7)
		Stroke(button, Color3.new(1, 1, 1), 1, 0.94)
		local buttonImage = Instance.new("ImageLabel")
		buttonImage.BackgroundTransparency = 1
		buttonImage.Image = ResolveIcon(buttonIcon)
		buttonImage.ImageColor3 = NullUI.Theme.Text
		buttonImage.AnchorPoint = Vector2.new(0.5, 0.5)
		buttonImage.Position = UDim2.fromScale(0.5, 0.5)
		buttonImage.Size = UDim2.fromOffset(14, 14)
		buttonImage.ZIndex = Z.Content + 6
		buttonImage.Parent = button

		local box = Instance.new("TextBox")
		box.ClearTextOnFocus = false
		box.FontFace = NullUI.Theme.FontRegular
		box.PlaceholderText = placeholder
		box.PlaceholderColor3 = Color3.fromRGB(115, 120, 118)
		box.Text = ""
		box.TextColor3 = NullUI.Theme.Text
		box.TextSize = 11
		box.TextXAlignment = Enum.TextXAlignment.Left
		box.BackgroundTransparency = 1
		box.Position = UDim2.fromOffset(9, 0)
		box.Size = UDim2.new(1, -52, 1, 0)
		box.ZIndex = Z.Content + 4
		box.Parent = pill
		return box, button, card, label, pill
	end

	local searchBox, searchBtn, searchCard, searchTitle, searchPill = makeInputCard(3, "", "Search this playlist...", "search")
	local pairBox, connectBtn, pairCard = makeInputCard(3, "Spotify Connect", "Pairing code", "link-2")
	local connectBtnIcon = connectBtn:FindFirstChildOfClass("ImageLabel")
	pairBox.TextEditable = false
	pairBox.Text = HttpService:GenerateGUID(false):gsub("%-", ""):sub(1, 8):upper()
	local playlistBox, loadBtn, playlistCard, playlistTitle, playlistPill = makeInputCard(4, "", "Paste a Spotify playlist link...", "play")

	local connectSection = playerSubTab:AddLineText("Spotify Connect")
	connectSection.Instance.LayoutOrder = 2
	local playerSection = playerSubTab:AddLineText("Player")
	playerSection.Instance.LayoutOrder = 4
	local playerShell = makeCard(286, 5)
	local function flattenIntoPlayer(card, y, height)
		card.Parent = playerShell
		card.BackgroundTransparency = 1
		card.Position = UDim2.fromOffset(12, y)
		card.Size = UDim2.new(1, -24, 0, height)
		for _, child in ipairs(card:GetChildren()) do
			if child:IsA("UIStroke") then child.Transparency = 1 end
		end
	end
	flattenIntoPlayer(searchCard, 12, 40)
	searchTitle.Visible = false
	searchPill.Position = UDim2.fromOffset(0, 0)
	searchPill.Size = UDim2.fromScale(1, 1)
	searchPill.BackgroundTransparency = 0.92
	searchBtn.AnchorPoint = Vector2.zero
	searchBtn.Position = UDim2.fromOffset(4, 4)
	searchBtn.Size = UDim2.fromOffset(32, 32)
	searchBtn.BackgroundTransparency = 1
	for _, child in ipairs(searchBtn:GetChildren()) do
		if child:IsA("UIStroke") then child.Transparency = 1 end
	end
	searchBox.Position = UDim2.fromOffset(38, 0)
	searchBox.Size = UDim2.new(1, -46, 1, 0)
	searchBox.TextSize = 13

	flattenIntoPlayer(playlistCard, 60, 40)
	playlistTitle.Visible = false
	playlistPill.Position = UDim2.fromOffset(0, 0)
	playlistPill.Size = UDim2.fromScale(1, 1)
	playlistPill.BackgroundTransparency = 0.92
	loadBtn.Position = UDim2.new(1, -4, 0, 4)
	loadBtn.Size = UDim2.fromOffset(32, 32)
	playlistBox.Position = UDim2.fromOffset(12, 0)
	playlistBox.Size = UDim2.new(1, -56, 1, 0)

	statusCard.Parent = playerShell
	statusCard.Position = UDim2.fromOffset(12, 108)
	statusCard.Size = UDim2.new(1, -24, 0, 30)
	statusCard.Visible = false
	nowCard.Parent = playerShell
	nowCard.Position = UDim2.fromOffset(12, 108)
	nowCard.Size = UDim2.new(1, -24, 0, 164)
	nowCard.BackgroundTransparency = 1
	for _, child in ipairs(nowCard:GetChildren()) do
		if child:IsA("UIStroke") then child.Transparency = 1 end
	end

	local favoritesSection = favoritesSubTab:AddLineText("Saved Playlists")
	favoritesSection.Instance.LayoutOrder = 1
	local favoritesHeader = makeCard(137, 2, favoritesSubTab._page)
	local favoritesTitle = Instance.new("TextLabel")
	favoritesTitle.BackgroundTransparency = 1
	favoritesTitle.FontFace = NullUI.Theme.Font
	favoritesTitle.Text = "Favorite playlists"
	favoritesTitle.TextColor3 = NullUI.Theme.Text
	favoritesTitle.TextSize = 14
	favoritesTitle.TextXAlignment = Enum.TextXAlignment.Left
	favoritesTitle.Position = UDim2.fromOffset(12, 8)
	favoritesTitle.Size = UDim2.new(1, -112, 0, 20)
	favoritesTitle.ZIndex = Z.Content + 3
	favoritesTitle.Parent = favoritesHeader
	favoritesTitle.Visible = false
	local favoritesHint = Instance.new("TextLabel")
	favoritesHint.BackgroundTransparency = 1
	favoritesHint.FontFace = NullUI.Theme.FontRegular
	favoritesHint.Text = "Save and load your playlists with one tap"
	favoritesHint.TextColor3 = NullUI.Theme.TextDim
	favoritesHint.TextSize = 10
	favoritesHint.TextXAlignment = Enum.TextXAlignment.Left
	favoritesHint.Position = UDim2.fromOffset(12, 29)
	favoritesHint.Size = UDim2.new(1, -112, 0, 16)
	favoritesHint.ZIndex = Z.Content + 3
	favoritesHint.Parent = favoritesHeader
	favoritesHint.Visible = false
	local favoritesSearchPill = Instance.new("Frame")
	favoritesSearchPill.BackgroundColor3 = Color3.new(1, 1, 1)
	favoritesSearchPill.BackgroundTransparency = 0.94
	favoritesSearchPill.BorderSizePixel = 0
	favoritesSearchPill.Position = UDim2.fromOffset(8, 7)
	favoritesSearchPill.Size = UDim2.new(1, -16, 0, 36)
	favoritesSearchPill.ZIndex = Z.Content + 3
	favoritesSearchPill.Parent = favoritesHeader
	Corner(favoritesSearchPill, 9)
	local favoritesSearchIcon = Instance.new("ImageLabel")
	favoritesSearchIcon.BackgroundTransparency = 1
	favoritesSearchIcon.Image = ResolveIcon("search")
	favoritesSearchIcon.ImageColor3 = NullUI.Theme.TextDim
	favoritesSearchIcon.AnchorPoint = Vector2.new(0, 0.5)
	favoritesSearchIcon.Position = UDim2.new(0, 11, 0.5, 0)
	favoritesSearchIcon.Size = UDim2.fromOffset(15, 15)
	favoritesSearchIcon.ZIndex = Z.Content + 4
	favoritesSearchIcon.Parent = favoritesSearchPill
	local favoritesSearchBox = Instance.new("TextBox")
	favoritesSearchBox.BackgroundTransparency = 1
	favoritesSearchBox.ClearTextOnFocus = false
	favoritesSearchBox.FontFace = NullUI.Theme.FontRegular
	favoritesSearchBox.PlaceholderText = "Search favorite playlists..."
	favoritesSearchBox.PlaceholderColor3 = Color3.fromRGB(115, 120, 118)
	favoritesSearchBox.Text = ""
	favoritesSearchBox.TextColor3 = NullUI.Theme.Text
	favoritesSearchBox.TextSize = 11
	favoritesSearchBox.TextXAlignment = Enum.TextXAlignment.Left
	favoritesSearchBox.Position = UDim2.fromOffset(36, 0)
	favoritesSearchBox.Size = UDim2.new(1, -44, 1, 0)
	favoritesSearchBox.ZIndex = Z.Content + 4
	favoritesSearchBox.Parent = favoritesSearchPill
	local addFavoriteBtn = Instance.new("TextButton")
	addFavoriteBtn.Text = ""
	addFavoriteBtn.AutoButtonColor = false
	addFavoriteBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	addFavoriteBtn.BackgroundTransparency = 0.96
	addFavoriteBtn.BorderSizePixel = 0
	addFavoriteBtn.Position = UDim2.fromOffset(8, 113)
	addFavoriteBtn.Size = UDim2.new(1, -16, 0, 56)
	addFavoriteBtn.ZIndex = Z.Content + 4
	addFavoriteBtn.Parent = favoritesHeader
	Corner(addFavoriteBtn, 10)
	Stroke(addFavoriteBtn, Color3.new(1, 1, 1), 1, 0.94)
	local addFavoriteIcon = Instance.new("ImageLabel")
	addFavoriteIcon.BackgroundTransparency = 1
	addFavoriteIcon.Image = ResolveIcon("heart-plus")
	addFavoriteIcon.ImageColor3 = NullUI.Theme.Text
	addFavoriteIcon.AnchorPoint = Vector2.new(0, 0.5)
	addFavoriteIcon.Position = UDim2.new(0, 16, 0.5, 0)
	addFavoriteIcon.Size = UDim2.fromOffset(17, 17)
	addFavoriteIcon.ZIndex = Z.Content + 5
	addFavoriteIcon.Parent = addFavoriteBtn
	local saveFavoriteTitle = Instance.new("TextLabel")
	saveFavoriteTitle.BackgroundTransparency = 1
	saveFavoriteTitle.FontFace = NullUI.Theme.Font
	saveFavoriteTitle.Text = "Save current playlist"
	saveFavoriteTitle.TextColor3 = NullUI.Theme.Text
	saveFavoriteTitle.TextSize = 12
	saveFavoriteTitle.TextXAlignment = Enum.TextXAlignment.Left
	saveFavoriteTitle.Position = UDim2.fromOffset(44, 7)
	saveFavoriteTitle.Size = UDim2.new(1, -84, 0, 20)
	saveFavoriteTitle.ZIndex = Z.Content + 5
	saveFavoriteTitle.Parent = addFavoriteBtn
	local saveFavoriteHint = Instance.new("TextLabel")
	saveFavoriteHint.BackgroundTransparency = 1
	saveFavoriteHint.FontFace = NullUI.Theme.FontRegular
	saveFavoriteHint.Text = "Add the playlist loaded in the player to Favorites"
	saveFavoriteHint.TextColor3 = NullUI.Theme.TextDim
	saveFavoriteHint.TextSize = 9
	saveFavoriteHint.TextXAlignment = Enum.TextXAlignment.Left
	saveFavoriteHint.Position = UDim2.fromOffset(44, 27)
	saveFavoriteHint.Size = UDim2.new(1, -84, 0, 17)
	saveFavoriteHint.ZIndex = Z.Content + 5
	saveFavoriteHint.Parent = addFavoriteBtn
	local saveFavoriteChevron = Instance.new("ImageLabel")
	saveFavoriteChevron.BackgroundTransparency = 1
	saveFavoriteChevron.Image = ResolveIcon("chevron-right")
	saveFavoriteChevron.ImageColor3 = NullUI.Theme.TextDim
	saveFavoriteChevron.AnchorPoint = Vector2.new(1, 0.5)
	saveFavoriteChevron.Position = UDim2.new(1, -16, 0.5, 0)
	saveFavoriteChevron.Size = UDim2.fromOffset(14, 14)
	saveFavoriteChevron.ZIndex = Z.Content + 5
	saveFavoriteChevron.Parent = addFavoriteBtn
	local saveFavoriteDivider = Instance.new("Frame")
	saveFavoriteDivider.BackgroundColor3 = Color3.new(1, 1, 1)
	saveFavoriteDivider.BackgroundTransparency = 0.92
	saveFavoriteDivider.BorderSizePixel = 0
	saveFavoriteDivider.Position = UDim2.fromOffset(8, 103)
	saveFavoriteDivider.Size = UDim2.new(1, -16, 0, 1)
	saveFavoriteDivider.ZIndex = Z.Content + 3
	saveFavoriteDivider.Parent = favoritesHeader

	local favoritesList = Instance.new("Frame")
	favoritesList.BackgroundTransparency = 1
	favoritesList.BorderSizePixel = 0
	favoritesList.Position = UDim2.fromOffset(8, 51)
	favoritesList.Size = UDim2.new(1, -16, 0, 78)
	favoritesList.ZIndex = Z.Content + 2
	favoritesList.Parent = favoritesHeader
	local favoriteRows = {}
	local favorites = {}
	local currentPlaylistName = "Spotify playlist"
	local favoritesPath = ASSETS_FOLDER .. "/spotify-favorites.json"
	if fn_readfile and fn_isfile and fn_isfile(favoritesPath) then
		pcall(function()
			local decoded = HttpService:JSONDecode(fn_readfile(favoritesPath))
			if type(decoded) == "table" then favorites = decoded end
		end)
	end
	local function saveFavorites()
		if not (fn_writefile and EnsureAssetsFolder()) then return end
		pcall(fn_writefile, favoritesPath, HttpService:JSONEncode(favorites))
	end

	local socket
	local socketConnections = {}
	local isConnected = false
	local isPlaying = false
	local shuffle = false
	local repeatMode = "off"
	local durationMs = 0
	local progressMs = 0
	local lastStateClock = os.clock()
	local seekDragging = false
	local seekPreviewMs = 0

	local function setStatus(text, color)
		statusLabel.Text = tostring(text or "")
		statusDot.BackgroundColor3 = color or Color3.fromRGB(125, 130, 128)
	end

	local notifyTimes = {}
	local function spotifyNotify(key, title, text, notifyType, icon, duration, actions)
		if not panel.IsOpen() then return end
		local now = os.clock()
		if notifyTimes[key] and now - notifyTimes[key] < 2.5 then return end
		notifyTimes[key] = now
		NullUI:Notify({
			Title = title,
			Text = text,
			Type = notifyType or "info",
			Icon = icon,
			Duration = duration or 5,
			Actions = actions,
		})
	end

	local function formatTime(ms)
		local seconds = math.max(0, math.floor((tonumber(ms) or 0) / 1000))
		return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
	end

	local function renderProgress()
		local shownProgress = progressMs
		if isPlaying and durationMs > 0 then
			shownProgress = math.min(durationMs, progressMs + (os.clock() - lastStateClock) * 1000)
		end
		local alpha = durationMs > 0 and math.clamp(shownProgress / durationMs, 0, 1) or 0
		if not seekDragging then
			progressFill.Size = UDim2.new(alpha, 0, 1, 0)
			progressKnob.Position = UDim2.new(alpha, 0, 0.5, 0)
			timeLabel.Text = formatTime(shownProgress)
		end
		durationLabel.Text = formatTime(durationMs)
	end
	jan:Add(RunService.Heartbeat:Connect(renderProgress))

	local function send(action, extra)
		if not (isConnected and socket) then
			setStatus("Connect the bridge first", Color3.fromRGB(255, 190, 90))
			return false
		end
		local payload = extra or {}
		payload.type = "command"
		payload.action = action
		local ok, err = pcall(function()
			socket:Send(HttpService:JSONEncode(payload))
		end)
		if not ok then
			setStatus("Could not send command: " .. tostring(err), Color3.fromRGB(255, 105, 105))
		end
		return ok
	end

	local function setView(name)
		subTabRoot:SelectSubTabByName(name)
	end

	local function renderFavorites()
		for _, row in ipairs(favoriteRows) do row:Destroy() end
		table.clear(favoriteRows)
		local query = favoritesSearchBox.Text:lower():gsub("^%s+", ""):gsub("%s+$", "")
		local filtered = {}
		for originalIndex, favorite in ipairs(favorites) do
			local searchable = (tostring(favorite.name or "") .. " " .. tostring(favorite.url or "")):lower()
			if query == "" or searchable:find(query, 1, true) then
				table.insert(filtered, { Favorite = favorite, Index = originalIndex })
			end
		end
		local count = math.min(#filtered, 8)
		local listHeight = count == 0 and 52 or count * 64
		favoritesList.Size = UDim2.new(1, -16, 0, listHeight)
		local dividerY = 51 + listHeight + 7
		saveFavoriteDivider.Position = UDim2.fromOffset(8, dividerY)
		addFavoriteBtn.Position = UDim2.fromOffset(8, dividerY + 10)
		favoritesHeader.Size = UDim2.new(1, 0, 0, dividerY + 74)
		if count == 0 then
			local empty = Instance.new("TextLabel")
			empty.BackgroundTransparency = 1
			empty.FontFace = NullUI.Theme.FontRegular
			empty.Text = query ~= "" and "No saved playlist matches your search" or "No saved playlists yet"
			empty.TextColor3 = NullUI.Theme.TextDim
			empty.TextSize = 11
			empty.Size = UDim2.fromScale(1, 1)
			empty.ZIndex = Z.Content + 3
			empty.Parent = favoritesList
			table.insert(favoriteRows, empty)
		else
		for visibleIndex = 1, count do
			local entry = filtered[visibleIndex]
			local favorite = entry.Favorite
			local originalIndex = entry.Index
			local row = Instance.new("Frame")
			row.BackgroundColor3 = Color3.new(1, 1, 1)
			row.BackgroundTransparency = 0.96
			row.BorderSizePixel = 0
			row.Position = UDim2.fromOffset(0, (visibleIndex - 1) * 64)
			row.Size = UDim2.new(1, 0, 0, 58)
			row.ZIndex = Z.Content + 3
			row.Parent = favoritesList
			Corner(row, 10)
			Stroke(row, Color3.new(1, 1, 1), 1, 0.94)
			local playlistIconBox = Instance.new("Frame")
			playlistIconBox.BackgroundColor3 = Color3.new(1, 1, 1)
			playlistIconBox.BackgroundTransparency = 0.91
			playlistIconBox.BorderSizePixel = 0
			playlistIconBox.Position = UDim2.fromOffset(10, 9)
			playlistIconBox.Size = UDim2.fromOffset(40, 40)
			playlistIconBox.ZIndex = Z.Content + 4
			playlistIconBox.Parent = row
			Corner(playlistIconBox, 8)
			local playlistIcon = Instance.new("ImageLabel")
			playlistIcon.BackgroundTransparency = 1
			playlistIcon.Image = ResolveIcon("list-music")
			playlistIcon.ImageColor3 = NullUI.Theme.Text
			playlistIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			playlistIcon.Position = UDim2.fromScale(0.5, 0.5)
			playlistIcon.Size = UDim2.fromOffset(15, 15)
			playlistIcon.ZIndex = Z.Content + 5
			playlistIcon.Parent = playlistIconBox
			local name = Instance.new("TextLabel")
			name.BackgroundTransparency = 1
			name.FontFace = NullUI.Theme.Font
			name.Text = tostring(favorite.name or "Spotify playlist")
			name.TextColor3 = NullUI.Theme.Text
			name.TextSize = 11
			name.TextXAlignment = Enum.TextXAlignment.Left
			name.TextTruncate = Enum.TextTruncate.AtEnd
			name.Position = UDim2.fromOffset(60, 8)
			name.Size = UDim2.new(1, -152, 0, 20)
			name.ZIndex = Z.Content + 4
			name.Parent = row
			local subtitle = Instance.new("TextLabel")
			subtitle.BackgroundTransparency = 1
			subtitle.FontFace = NullUI.Theme.FontRegular
			subtitle.Text = "Spotify playlist"
			subtitle.TextColor3 = NullUI.Theme.TextDim
			subtitle.TextSize = 9
			subtitle.TextXAlignment = Enum.TextXAlignment.Left
			subtitle.Position = UDim2.fromOffset(60, 30)
			subtitle.Size = UDim2.new(1, -152, 0, 16)
			subtitle.ZIndex = Z.Content + 4
			subtitle.Parent = row
			local loadFavorite = Instance.new("TextButton")
			loadFavorite.Text = ""
			loadFavorite.AutoButtonColor = false
			loadFavorite.BackgroundColor3 = Color3.new(1, 1, 1)
			loadFavorite.BackgroundTransparency = 0.91
			loadFavorite.BorderSizePixel = 0
			loadFavorite.Position = UDim2.new(1, -76, 0, 13)
			loadFavorite.Size = UDim2.fromOffset(32, 32)
			loadFavorite.ZIndex = Z.Content + 5
			loadFavorite.Parent = row
			Corner(loadFavorite, 8)
			local loadFavoriteIcon = Instance.new("ImageLabel")
			loadFavoriteIcon.BackgroundTransparency = 1
			loadFavoriteIcon.Image = ResolveIcon("play")
			loadFavoriteIcon.ImageColor3 = NullUI.Theme.Text
			loadFavoriteIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			loadFavoriteIcon.Position = UDim2.fromScale(0.5, 0.5)
			loadFavoriteIcon.Size = UDim2.fromOffset(13, 13)
			loadFavoriteIcon.ZIndex = Z.Content + 6
			loadFavoriteIcon.Parent = loadFavorite
			local removeFavorite = Instance.new("TextButton")
			removeFavorite.Text = ""
			removeFavorite.BackgroundColor3 = Color3.new(1, 1, 1)
			removeFavorite.BackgroundTransparency = 0.94
			removeFavorite.Position = UDim2.new(1, -38, 0, 13)
			removeFavorite.Size = UDim2.fromOffset(30, 32)
			removeFavorite.ZIndex = Z.Content + 5
			removeFavorite.Parent = row
			Corner(removeFavorite, 8)
			local removeFavoriteIcon = Instance.new("ImageLabel")
			removeFavoriteIcon.BackgroundTransparency = 1
			removeFavoriteIcon.Image = ResolveIcon("trash-2")
			removeFavoriteIcon.ImageColor3 = Color3.fromRGB(220, 125, 125)
			removeFavoriteIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			removeFavoriteIcon.Position = UDim2.fromScale(0.5, 0.5)
			removeFavoriteIcon.Size = UDim2.fromOffset(13, 13)
			removeFavoriteIcon.ZIndex = Z.Content + 6
			removeFavoriteIcon.Parent = removeFavorite
			jan:Add(loadFavorite.MouseButton1Click:Connect(function()
				playlistBox.Text = tostring(favorite.url or "")
				setView("Spotify Player")
				if send("load_playlist", { url = playlistBox.Text }) then
					setStatus("Loading favorite playlist...", Color3.fromRGB(30, 215, 96))
					spotifyNotify("favorite_load", "Open Spotify Bridge", "Open the browser site, wait for the playlist and press Play once. Then return to Roblox to control it here.", "warning", "external-link", 8)
				end
			end))
			jan:Add(removeFavorite.MouseButton1Click:Connect(function()
				local removedName = tostring(favorite.name or "Spotify playlist")
				table.remove(favorites, originalIndex)
				saveFavorites()
				renderFavorites()
				spotifyNotify("favorite_removed", "Favorite removed", removedName, "success", "trash-2", 3)
			end))
			table.insert(favoriteRows, row)
		end
		end
	end
	jan:Add(favoritesSearchBox:GetPropertyChangedSignal("Text"):Connect(renderFavorites))

	jan:Add(addFavoriteBtn.MouseButton1Click:Connect(function()
		local url = playlistBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if url == "" then
			spotifyNotify("favorite_missing", "Nothing to save", "Paste or load a Spotify playlist first.", "warning", "heart", 4)
			return
		end
		for _, favorite in ipairs(favorites) do
			if favorite.url == url then
				spotifyNotify("favorite_duplicate", "Already saved", "This playlist is already in your favorites.", "warning", "heart", 4)
				return
			end
		end
		table.insert(favorites, 1, { name = currentPlaylistName, url = url })
		saveFavorites()
		renderFavorites()
		spotifyNotify("favorite_saved", "Playlist saved", currentPlaylistName .. " was added to Favorites.", "success", "heart", 4)
	end))
	renderFavorites()

	local function paintModes()
		controlRefs.PlayPause.Icon.Image = ResolveIcon(isPlaying and "pause" or "play")
		controlRefs.Shuffle.Icon.ImageColor3 = shuffle and Color3.fromRGB(30, 215, 96) or NullUI.Theme.TextDim
		controlRefs.Repeat.Icon.ImageColor3 = repeatMode ~= "off" and Color3.fromRGB(30, 215, 96) or NullUI.Theme.TextDim
	end

	local function applyState(data)
		local track = data.track or data.item or {}
		local artists = track.artist or track.artists or data.artist
		if type(artists) == "table" then
			local names = {}
			for _, artist in ipairs(artists) do
				table.insert(names, type(artist) == "table" and tostring(artist.name or "") or tostring(artist))
			end
			artists = table.concat(names, ", ")
		end
		trackLabel.Text = tostring(track.name or data.trackName or "Nothing playing")
		artistLabel.Text = tostring(artists or "Spotify")
		showCover(track.image or track.imageUrl or track.albumArt or data.image or data.imageUrl)
		isPlaying = data.isPlaying == true or data.playing == true
		shuffle = data.shuffle == true or data.shuffleState == true
		repeatMode = tostring(data.repeatMode or data.repeat_state or "off")
		durationMs = tonumber(track.durationMs or track.duration_ms or data.durationMs or data.duration_ms) or 0
		progressMs = tonumber(data.progressMs or data.progress_ms or data.positionMs or data.position_ms) or 0
		lastStateClock = os.clock()
		paintModes()
		renderProgress()
		if trackLabel.Text ~= "Playlist ready" and trackLabel.Text ~= "Nothing playing" then
			setStatus(isPlaying and "Playing — controls synced" or "Paused — controls synced", Color3.fromRGB(30, 215, 96))
		end
	end

	local function clearSocketConnections()
		for _, connection in ipairs(socketConnections) do
			pcall(function() connection:Disconnect() end)
		end
		table.clear(socketConnections)
	end

	local function disconnectBridge(silent)
		clearSocketConnections()
		local oldSocket = socket
		socket = nil
		isConnected = false
		if connectBtnIcon then connectBtnIcon.Image = ResolveIcon("link-2") end
		if oldSocket then pcall(function() oldSocket:Close() end) end
		if not silent then setStatus("Bridge disconnected", Color3.fromRGB(125, 130, 128)) end
	end

	local function bindSocketEvent(event, callback)
		if event and type(event.Connect) == "function" then
			local ok, connection = pcall(function() return event:Connect(callback) end)
			if ok and connection then table.insert(socketConnections, connection) end
		end
	end

	connectBridge = function()
		if isConnected then
			local pageUrl = tostring(opts.ConnectUrl or "")
			local pairUrl = pageUrl .. (pageUrl:find("?", 1, true) and "&" or "?") .. "code=" .. pairBox.Text
			local copy = hasFn("setclipboard")
			if copy then
				pcall(copy, pairUrl)
				setStatus("Player link copied — open it in your browser", Color3.fromRGB(30, 215, 96))
				spotifyNotify("link_copied", "Player link copied", "Open the link in your browser and keep that tab running.", "success", "external-link", 6, {
					{ Text = "Copy again", Callback = function() pcall(copy, pairUrl) end },
				})
			else
				setStatus("Open the player page and enter code " .. pairBox.Text, Color3.fromRGB(255, 190, 90))
				spotifyNotify("manual_code", "Open Spotify Bridge", "Clipboard is unavailable. Open the player page and enter code " .. pairBox.Text .. ".", "warning", "monitor-up", 7)
			end
			return
		end
		local bridgeUrl = tostring(opts.BridgeUrl or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if not bridgeUrl:match("^wss?://") then
			setStatus("Spotify bridge is not configured by the script owner", Color3.fromRGB(255, 105, 105))
			return
		end
		local url = bridgeUrl
			.. (bridgeUrl:find("?", 1, true) and "&" or "?")
			.. "code=" .. pairBox.Text .. "&role=game"
		local connect = websocketConnect()
		if not connect then
			setStatus("This executor has no WebSocket support", Color3.fromRGB(255, 105, 105))
			return
		end
		setStatus("Connecting...", Color3.fromRGB(255, 190, 90))
		if connectBtnIcon then connectBtnIcon.Image = ResolveIcon("loader-circle") end
		task.spawn(function()
			local ok, result = pcall(connect, url)
			if not ok or not result then
				if connectBtnIcon then connectBtnIcon.Image = ResolveIcon("link-2") end
				setStatus("Connection failed: " .. tostring(result), Color3.fromRGB(255, 105, 105))
				return
			end
			socket = result
			isConnected = true
			if connectBtnIcon then connectBtnIcon.Image = ResolveIcon("copy") end
			local pageUrl = tostring(opts.ConnectUrl or "")
			local pairUrl = pageUrl .. (pageUrl:find("?", 1, true) and "&" or "?") .. "code=" .. pairBox.Text
			local copy = hasFn("setclipboard")
			if copy then pcall(copy, pairUrl) end
			setStatus(copy and "Player link copied — open it in your browser" or ("Open player page; code " .. pairBox.Text), Color3.fromRGB(30, 215, 96))
			if copy then
				spotifyNotify("initial_link", "Spotify Connect ready", "The player link was copied. Open it now and keep the browser tab running.", "success", "copy-check", 7, {
					{ Text = "Copy again", Callback = function() pcall(copy, pairUrl) end },
				})
			else
				spotifyNotify("manual_code", "Open Spotify Bridge", "Enter pairing code " .. pairBox.Text .. " on the player page.", "warning", "monitor-up", 7)
			end

			bindSocketEvent(socket.OnMessage, function(raw)
				local decoded
				local decodedOk = pcall(function() decoded = HttpService:JSONDecode(tostring(raw)) end)
				if not decodedOk or type(decoded) ~= "table" then return end
				if decoded.type == "state" or decoded.event == "state" then
					applyState(decoded)
				elseif decoded.type == "queue" then
					local playlist = decoded.playlist or {}
					currentPlaylistName = tostring(playlist.name or "Spotify playlist")
					local trackCount = tonumber(decoded.count) or 0
					setStatus(string.format("%s — %d tracks ready", currentPlaylistName, trackCount), Color3.fromRGB(30, 215, 96))
					spotifyNotify("queue_ready_" .. currentPlaylistName, "Playlist ready", string.format("%s loaded with %d tracks.", currentPlaylistName, trackCount), "success", "list-music", 4)
				elseif decoded.type == "ready" or decoded.event == "ready" then
					local message = tostring(decoded.message or "Spotify ready")
					setStatus(message, Color3.fromRGB(30, 215, 96))
					local lower = message:lower()
					if lower:find("press", 1, true) or lower:find("open", 1, true) or lower:find("tap", 1, true) then
						spotifyNotify("browser_action", "Browser action needed", "Open Spotify Bridge and press Play once to unlock remote controls.", "warning", "monitor-play", 7)
					end
				elseif decoded.type == "needs_browser" then
					local message = tostring(decoded.message or "Open the Spotify player tab once to continue playback")
					setStatus(message, Color3.fromRGB(255, 190, 90))
					spotifyNotify("browser_attention", "Spotify needs attention", message, "warning", "external-link", 7)
				elseif decoded.type == "error" or decoded.event == "error" then
					local message = tostring(decoded.message or decoded.error or "Spotify bridge error")
					setStatus(message, Color3.fromRGB(255, 105, 105))
					spotifyNotify("spotify_error_" .. message, "Spotify error", message, "error", "circle-x", 6)
				end
			end)
			bindSocketEvent(socket.OnClose, function()
				disconnectBridge(false)
			end)
			send("hello", { client = "NullUI", protocol = 1 })
		end)
	end

	jan:Add(connectBtn.MouseButton1Click:Connect(connectBridge))
	jan:Add(loadBtn.MouseButton1Click:Connect(function()
		local url = playlistBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if url == "" then
			setStatus("Paste a Spotify playlist link", Color3.fromRGB(255, 190, 90))
			return
		end
		if send("load_playlist", { url = url }) then
			setStatus("Playlist sent to Spotify", Color3.fromRGB(30, 215, 96))
			spotifyNotify("playlist_sent", "Open Spotify Bridge", "Open the browser site, wait for the playlist and press Play once. Then return to Roblox to control it here.", "warning", "external-link", 8)
		end
	end))
	local function searchPlaylist()
		local query = searchBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if query == "" then setStatus("Type a song or artist to search", Color3.fromRGB(255, 190, 90)); return end
		if send("search", { query = query }) then setStatus("Searching this playlist...", Color3.fromRGB(30, 215, 96)) end
	end
	jan:Add(searchBtn.MouseButton1Click:Connect(searchPlaylist))
	jan:Add(searchBox.FocusLost:Connect(function(enterPressed) if enterPressed then searchPlaylist() end end))
	jan:Add(shuffleBtn.MouseButton1Click:Connect(function() send("toggle_shuffle") end))
	jan:Add(previousBtn.MouseButton1Click:Connect(function() send("previous") end))
	jan:Add(playBtn.MouseButton1Click:Connect(function() send("play_pause") end))
	jan:Add(nextBtn.MouseButton1Click:Connect(function() send("next") end))
	jan:Add(repeatBtn.MouseButton1Click:Connect(function() send("cycle_repeat") end))
	local seekInput
	local function updateSeekPreview(screenX)
		if durationMs <= 0 or progressTrack.AbsoluteSize.X <= 0 then return end
		local alpha = math.clamp((screenX - progressTrack.AbsolutePosition.X) / progressTrack.AbsoluteSize.X, 0, 1)
		seekPreviewMs = math.floor(durationMs * alpha)
		progressFill.Size = UDim2.new(alpha, 0, 1, 0)
		progressKnob.Position = UDim2.new(alpha, 0, 0.5, 0)
		seekBubble.Position = UDim2.new(math.clamp(alpha, 0.04, 0.96), 0, 0, -8)
		seekBubbleLabel.Text = formatTime(seekPreviewMs)
		timeLabel.Text = formatTime(seekPreviewMs)
	end
	jan:Add(progressHitbox.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then return end
		if durationMs <= 0 then return end
		seekDragging = true
		seekInput = input
		seekBubble.Visible = true
		updateSeekPreview(input.Position.X)
	end))
	jan:Add(UserInputService.InputChanged:Connect(function(input)
		if not seekDragging then return end
		if input == seekInput or input.UserInputType == Enum.UserInputType.MouseMovement then
			updateSeekPreview(input.Position.X)
		end
	end))
	jan:Add(UserInputService.InputEnded:Connect(function(input)
		if not seekDragging then return end
		if input ~= seekInput and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
		updateSeekPreview(input.Position.X)
		seekDragging = false
		seekInput = nil
		seekBubble.Visible = false
		if send("seek", { positionMs = seekPreviewMs }) then
			progressMs = seekPreviewMs
			lastStateClock = os.clock()
		end
		renderProgress()
	end))

	jan:Add(function() disconnectBridge(true) end)
	dockBtn = self:AddDockButton({
		Icon = opts.Icon or "Lucide:music-2",
		Callback = function() panel.Toggle() end,
	})

	panel.Connect = connectBridge
	panel.Disconnect = disconnectBridge
	panel.Send = send
	panel.SetState = applyState
	if opts.BridgeUrl == nil or opts.BridgeUrl == "" then
		setStatus("Spotify bridge is not configured by the script owner", Color3.fromRGB(255, 190, 90))
	else
		setStatus("Tap Connect, then open the copied browser link", Color3.fromRGB(125, 130, 128))
	end
	return panel
end

function Window:_BuildDefaultChatTools()
	local windowSelf = self

	return {
		{
			Name = "list_ui_elements",
			Description = "Lists every UI element that has a Flag, with its kind and current value.",
			Parameters = { type = "object", properties = {}, required = {} },
			Handler = function()
				return NullUI:ListUIElements()
			end,
		},
		{
			Name = "set_ui_element_value",
			Description = "Sets a UI element's value by its flag name. Use list_ui_elements first to find valid flags.",
			Parameters = {
				type = "object",
				properties = {
					flag  = { type = "string", description = "The Flag of the UI element to change." },
					value = { description = "The new value: true/false for a Toggle, a number for a Slider, a string for a Textbox/Dropdown." },
				},
				required = { "flag", "value" },
			},
			Handler = function(args)
				local ok, err = NullUI:SetUIElementValue(args.flag, args.value)
				if not ok then error(err, 0) end
				return true
			end,
		},
		{
			Name = "select_tab",
			Description = "Switches the panel to one of its top-level sidebar tabs.",
			Parameters = {
				type = "object",
				properties = {
					tab = { type = "string", description = "The tab's name." },
				},
				required = { "tab" },
			},
			Handler = function(args)
				local tabObj = windowSelf:SelectTab(args.tab)
				if not tabObj then error("No tab named '" .. tostring(args.tab) .. "'", 0) end
				return "Switched to " .. tabObj.Name
			end,
		},
		{
			Name = "select_subtab",
			Description = "Switches to a sub-tab nested under one of the top-level tabs. Selects the "
				.. "parent tab first automatically -- no need to call select_tab beforehand.",
			Parameters = {
				type = "object",
				properties = {
					tab    = { type = "string", description = "The top-level tab that contains the sub-tab." },
					subtab = { type = "string", description = "The sub-tab's name." },
				},
				required = { "tab", "subtab" },
			},
			Handler = function(args)
				local tabObj = windowSelf:SelectTab(args.tab)
				if not tabObj then error("No tab named '" .. tostring(args.tab) .. "'", 0) end
				local sub = tabObj:SelectSubTabByName(args.subtab)
				if not sub then
					error("No sub-tab named '" .. tostring(args.subtab) .. "' under " .. tabObj.Name, 0)
				end
				return "Switched to " .. tabObj.Name .. " > " .. sub.Name
			end,
		},
		{
			Name = "find_and_highlight_element",
			Description = "Finds a UI element (button, toggle, card, slider, etc.) by its visible label, "
				.. "jumps to whichever tab or sub-tab it lives on, scrolls to it, and flashes a highlight "
				.. "on it -- the same thing Ctrl+K search does when you click a result.",
			Parameters = {
				type = "object",
				properties = {
					query = { type = "string", description = "The element's visible text. Partial matches are fine." },
				},
				required = { "query" },
			},
			Handler = function(args)
				local ok, titleOrErr = windowSelf:JumpToElement(args.query)
				if not ok then error(titleOrErr, 0) end
				return "Highlighted: " .. titleOrErr
			end,
		},
	}
end

function Window:_BuildDefaultSystemPrompt()
	local names = {}
	for _, t in ipairs(self._tabs) do
		if not t.Hidden then table.insert(names, t.Name) end
	end

	return "You are a helpful assistant embedded in a Roblox UI panel built with NullUI. Your tools "
		.. "only affect THIS PANEL -- they inspect/adjust the panel's own toggles/sliders/etc, switch "
		.. "between its top-level tabs (" .. table.concat(names, ", ") .. "), switch to a specific "
		.. "sub-tab within one of those, and jump to/highlight a specific UI element on the panel by "
		.. "its visible label. Only use select_tab, select_subtab, or find_and_highlight_element when "
		.. "the user is asking to be taken somewhere IN THIS PANEL, or to interact with a control "
		.. "that's actually on it. If the user asks you to write a script, explain something, or "
		.. "anything else that isn't about navigating this panel, just answer directly in chat -- do "
		.. "not call a tool just because the message happens to mention a word that sounds like a "
		.. "setting. When you write a Luau script for the user, put it in a normal ```lua fenced block "
		.. "-- the panel automatically adds a Run button to it that the user can click themselves, so "
		.. "you don't need to explain how to run it or tell them you can't execute code; you're just "
		.. "not the one who decides to run it -- they click Run after reading it. Keep answers short "
		.. "and to the point. None of your tools execute anything outside this panel, and you have no "
		.. "way to trigger the Run button yourself."
end

function Window:AddChatPanel(opts)
	opts = opts or {}
	opts.Tools = opts.Tools or self:_BuildDefaultChatTools()
	local jan = self._janitor

	local tabObj = self:AddTab({
		Name   = opts.Name or "Assistant",
		Icon   = opts.Icon or "bot",
		Hidden = true,
	})
	tabObj._page.Visible = false

	local staleEmptyState = tabObj._group:FindFirstChild("EmptyState")
	if staleEmptyState then staleEmptyState.Visible = false end

	local toolByName = {}
	for _, tool in ipairs(opts.Tools or {}) do
		if tool.Name then toolByName[tool.Name] = tool end
	end

	local INPUT_H = 38
	local HEADER_H = 38

	local panel = Instance.new("Frame")
	panel.Name = "ChatPanel"
	panel.BackgroundTransparency = 1
	panel.ClipsDescendants = true
	panel.Size = UDim2.fromScale(1, 1)
	panel.ZIndex = Z.Content
	panel.Parent = tabObj._group

	local BASE_Z = panel.ZIndex + 1

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.fromScale(1, 1)
	content.ZIndex = panel.ZIndex
	content.Parent = panel

	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.Active = true
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.ZIndex = BASE_Z
	header.Parent = content

	local headerPad = Instance.new("UIPadding")
	headerPad.PaddingLeft = UDim.new(0, 14)
	headerPad.PaddingRight = UDim.new(0, 8)
	headerPad.Parent = header

	local titleRow = Instance.new("Frame")
	titleRow.BackgroundTransparency = 1
	titleRow.Size = UDim2.new(1, -84, 1, 0)
	titleRow.ZIndex = BASE_Z + 1
	titleRow.Parent = header

	local titleLayout = Instance.new("UIListLayout")
	titleLayout.FillDirection = Enum.FillDirection.Horizontal
	titleLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	titleLayout.Padding = UDim.new(0, 7)
	titleLayout.Parent = titleRow

	local titleIcon = Instance.new("ImageLabel")
	titleIcon.BackgroundTransparency = 1
	titleIcon.Image = ResolveIcon(opts.Icon or "bot")
	titleIcon.ImageColor3 = NullUI.Theme.Text
	titleIcon.Size = UDim2.fromOffset(14, 14)
	titleIcon.LayoutOrder = 1
	titleIcon.ZIndex = BASE_Z + 2
	titleIcon.Parent = titleRow

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = opts.Title or "Assistant"
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.AutomaticSize = Enum.AutomaticSize.X
	titleLabel.Size = UDim2.fromOffset(0, 16)
	titleLabel.LayoutOrder = 2
	titleLabel.ZIndex = BASE_Z + 2
	titleLabel.Parent = titleRow

	local controls = Instance.new("Frame")
	controls.BackgroundTransparency = 1
	controls.AnchorPoint = Vector2.new(1, 0.5)
	controls.Position = UDim2.new(1, 0, 0.5, 0)
	controls.Size = UDim2.fromOffset(100, 22)
	controls.ZIndex = BASE_Z + 1
	controls.Parent = header

	local controlsLayout = Instance.new("UIListLayout")
	controlsLayout.FillDirection = Enum.FillDirection.Horizontal
	controlsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	controlsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	controlsLayout.Padding = UDim.new(0, 4)
	controlsLayout.Parent = controls

	local function headerIconButton(icon, layoutOrder)
		local btn = Instance.new("TextButton")
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = Color3.new(1, 1, 1)
		btn.BackgroundTransparency = 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.fromOffset(22, 22)
		btn.LayoutOrder = layoutOrder
		btn.ZIndex = BASE_Z + 1
		btn.Parent = controls
		Corner(btn, 6)

		local ic = Instance.new("ImageLabel")
		ic.BackgroundTransparency = 1
		ic.Image = ResolveIcon(icon)
		ic.ImageColor3 = NullUI.Theme.TextDim
		ic.Size = UDim2.fromOffset(13, 13)
		ic.AnchorPoint = Vector2.new(0.5, 0.5)
		ic.Position = UDim2.fromScale(0.5, 0.5)
		ic.ZIndex = BASE_Z + 2
		ic.Parent = btn

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = 0.9 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.Text }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = 1 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
		end))

		return btn, ic
	end

	local copyBtn, copyIcon = headerIconButton("copy", 1)
	local regenBtn, regenIcon = headerIconButton("refresh-cw", 2)
	local clearBtn = headerIconButton("trash-2", 3)
	local closeBtn = headerIconButton("x", 4)

	local headerDivider = Instance.new("Frame")
	headerDivider.BackgroundColor3 = Color3.new(1, 1, 1)
	headerDivider.BackgroundTransparency = 0.94
	headerDivider.BorderSizePixel = 0
	headerDivider.Position = UDim2.fromOffset(0, HEADER_H)
	headerDivider.Size = UDim2.new(1, 0, 0, 1)
	headerDivider.ZIndex = BASE_Z
	headerDivider.Parent = content

	local contentPad = Instance.new("UIPadding")
	contentPad.PaddingLeft = UDim.new(0, 14)
	contentPad.PaddingRight = UDim.new(0, 14)
	contentPad.PaddingBottom = UDim.new(0, 12)
	contentPad.Parent = content

	local inputRow = Instance.new("Frame")
	inputRow.BackgroundTransparency = 1
	inputRow.Active = true
	inputRow.AnchorPoint = Vector2.new(0, 1)
	inputRow.Position = UDim2.new(0, 0, 1, 0)
	inputRow.Size = UDim2.new(1, 0, 0, INPUT_H)
	inputRow.ZIndex = BASE_Z
	inputRow.Parent = content

	local pill = Instance.new("Frame")
	pill.BackgroundColor3 = Color3.new(1, 1, 1)
	pill.BackgroundTransparency = 0.95
	pill.BorderSizePixel = 0
	pill.Size = UDim2.new(1, -(INPUT_H + 6), 1, 0)
	pill.ZIndex = BASE_Z + 1
	pill.Parent = inputRow
	Corner(pill, 9)
	local pillStroke = Stroke(pill, Color3.new(1, 1, 1), 1, 0.9)

	local pillPad = Instance.new("UIPadding")
	pillPad.PaddingLeft = UDim.new(0, 10)
	pillPad.PaddingRight = UDim.new(0, 10)
	pillPad.Parent = pill

	local inputBox = Instance.new("TextBox")
	inputBox.BackgroundTransparency = 1
	inputBox.ClearTextOnFocus = false
	inputBox.FontFace = NullUI.Theme.FontRegular
	inputBox.PlaceholderText = opts.Placeholder or "Ask me anything..."
	inputBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 122)
	inputBox.Text = ""
	inputBox.TextColor3 = NullUI.Theme.Text
	inputBox.TextSize = 13
	inputBox.TextXAlignment = Enum.TextXAlignment.Left
	inputBox.TextYAlignment = Enum.TextYAlignment.Center
	inputBox.ClipsDescendants = true
	inputBox.Size = UDim2.fromScale(1, 1)
	inputBox.ZIndex = BASE_Z + 2
	inputBox.Parent = pill

	jan:Add(inputBox.Focused:Connect(function()
		Tween(pillStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
	end))
	jan:Add(inputBox.FocusLost:Connect(function()
		Tween(pillStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.9 }, 0.15)
	end))

	local sendBtn = Instance.new("TextButton")
	sendBtn.Name = "Send"
	sendBtn.Text = ""
	sendBtn.AutoButtonColor = false
	sendBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	sendBtn.BackgroundTransparency = 0.9
	sendBtn.BorderSizePixel = 0
	sendBtn.AnchorPoint = Vector2.new(1, 0)
	sendBtn.Position = UDim2.new(1, 0, 0, 0)
	sendBtn.Size = UDim2.fromOffset(INPUT_H, INPUT_H)
	sendBtn.ZIndex = BASE_Z + 1
	sendBtn.Parent = inputRow
	Corner(sendBtn, 9)

	local sendIcon = Instance.new("ImageLabel")
	sendIcon.BackgroundTransparency = 1
	sendIcon.Image = ResolveIcon("send")
	sendIcon.ImageColor3 = NullUI.Theme.Text
	sendIcon.Size = UDim2.fromOffset(14, 14)
	sendIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	sendIcon.Position = UDim2.fromScale(0.5, 0.5)
	sendIcon.ZIndex = BASE_Z + 2
	sendIcon.Parent = sendBtn

	jan:Add(sendBtn.MouseEnter:Connect(function() Tween(sendBtn, { BackgroundTransparency = 0.8 }, 0.12) end))
	jan:Add(sendBtn.MouseLeave:Connect(function() Tween(sendBtn, { BackgroundTransparency = 0.9 }, 0.12) end))

	local msgScroll = Instance.new("ScrollingFrame")
	msgScroll.BackgroundTransparency = 1
	msgScroll.BorderSizePixel = 0
	msgScroll.Position = UDim2.fromOffset(0, HEADER_H + 9)
	msgScroll.Size = UDim2.new(1, 0, 1, -(HEADER_H + 9 + INPUT_H + 10))
	msgScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	msgScroll.ScrollBarThickness = 0
	msgScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	msgScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	msgScroll.ZIndex = BASE_Z
	msgScroll.Parent = content

	local msgPad = Instance.new("UIPadding")
	msgPad.PaddingRight = UDim.new(0, 18)
	msgPad.Parent = msgScroll

	local msgLayout = Instance.new("UIListLayout")
	msgLayout.Padding = UDim.new(0, 8)
	msgLayout.SortOrder = Enum.SortOrder.LayoutOrder
	msgLayout.Parent = msgScroll

	AddScrollbar(msgScroll)
	AddContentScrollThumb(msgScroll, msgLayout, panel, jan)

	local order = 0
	local transcript = {}

	local pinnedToBottom = true
	jan:Add(msgScroll:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(function()
		if pinnedToBottom then
			msgScroll.CanvasPosition = Vector2.new(0, msgScroll.AbsoluteCanvasSize.Y)
		end
	end))
	jan:Add(msgScroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		local atBottom = msgScroll.CanvasPosition.Y
			>= msgScroll.AbsoluteCanvasSize.Y - msgScroll.AbsoluteWindowSize.Y - 20
		pinnedToBottom = atBottom
	end))

	local function scrollToBottom()
		pinnedToBottom = true
		task.defer(function()
			if msgScroll and msgScroll.Parent then
				msgScroll.CanvasPosition = Vector2.new(0, msgScroll.AbsoluteCanvasSize.Y)
			end
		end)
	end

	local AVATAR = 26

	local function addBubble(text, role)
		local isUser = role == "user"
		order = order + 1

		text = text:gsub("^%s+", ""):gsub("%s+$", ""):gsub("\n\n\n+", "\n\n")

		local row = Instance.new("Frame")
		row.Name = "MessageRow"
		row.BackgroundTransparency = 1
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.Size = UDim2.new(1, 0, 0, 0)
		row.LayoutOrder = order
		row.ZIndex = BASE_Z + 1
		row.Parent = msgScroll

		local rowScale = Instance.new("UIScale")
		rowScale.Scale = 0.92
		rowScale.Parent = row

		local rowLayout = Instance.new("UIListLayout")
		rowLayout.FillDirection = Enum.FillDirection.Horizontal
		rowLayout.HorizontalAlignment = isUser and Enum.HorizontalAlignment.Right or Enum.HorizontalAlignment.Left
		rowLayout.VerticalAlignment = Enum.VerticalAlignment.Top
		rowLayout.Padding = UDim.new(0, 8)
		rowLayout.Parent = row

		local avatarFinalTransparency = isUser and 0.85 or 0.82
		local avatar = Instance.new("Frame")
		avatar.Name = "Avatar"
		avatar.BackgroundColor3 = isUser and Color3.new(1, 1, 1) or NullUI.Theme.Accent
		avatar.BackgroundTransparency = 1
		avatar.BorderSizePixel = 0
		avatar.Size = UDim2.fromOffset(AVATAR, AVATAR)
		avatar.LayoutOrder = isUser and 2 or 1
		avatar.ZIndex = BASE_Z + 2
		avatar.Parent = row
		Corner(avatar, AVATAR / 2)

		local avatarIcon
		if isUser then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.ImageTransparency = 1
			img.ScaleType = Enum.ScaleType.Crop
			img.Size = UDim2.fromScale(1, 1)
			img.ZIndex = BASE_Z + 3
			img.Parent = avatar
			Corner(img, AVATAR / 2)
			avatarIcon = img
			task.spawn(function()
				local ok, content = pcall(
					Players.GetUserThumbnailAsync,
					Players,
					LocalPlayer.UserId,
					Enum.ThumbnailType.HeadShot,
					Enum.ThumbnailSize.Size100x100
				)
				if ok and content and img.Parent then
					img.Image = content
				end
			end)
		else
			local botIcon = Instance.new("ImageLabel")
			botIcon.BackgroundTransparency = 1
			botIcon.ImageTransparency = 1
			botIcon.Image = ResolveIcon("bot")
			botIcon.ImageColor3 = NullUI.Theme.Accent
			botIcon.Size = UDim2.fromOffset(14, 14)
			botIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			botIcon.Position = UDim2.fromScale(0.5, 0.5)
			botIcon.ZIndex = BASE_Z + 3
			botIcon.Parent = avatar
			avatarIcon = botIcon
		end

		local segments = SplitMessageSegments(text)
		local hasCode = false
		for _, seg in ipairs(segments) do
			if seg.kind == "code" then hasCode = true end
		end

		local H_PAD, V_PAD = 10, 8
		local BUBBLE_MAX_WIDTH = hasCode and 380 or 260
		local bubbleWidth
		if hasCode then
			bubbleWidth = BUBBLE_MAX_WIDTH
		else
			local naturalW = MeasureText(segments[1].content, 13, 10000)
			bubbleWidth = math.min(naturalW, BUBBLE_MAX_WIDTH - H_PAD * 2) + H_PAD * 2
		end
		if msgScroll.AbsoluteSize.X > 0 then
			bubbleWidth = math.min(bubbleWidth, math.max(200, msgScroll.AbsoluteSize.X - 20))
		end

		local bubbleFinalTransparency = isUser and 0.72 or 0.9
		local bubble = Instance.new("Frame")
		bubble.Name = "Bubble"
		bubble.BackgroundColor3 = isUser and NullUI.Theme.Accent or Color3.new(1, 1, 1)
		bubble.BackgroundTransparency = 1
		bubble.BorderSizePixel = 0
		bubble.AutomaticSize = Enum.AutomaticSize.Y
		bubble.Size = UDim2.fromOffset(bubbleWidth, 0)
		bubble.LayoutOrder = isUser and 1 or 2
		bubble.ZIndex = BASE_Z + 2
		bubble.Parent = row
		Corner(bubble, 12)
		local strokeFinalTransparency = isUser and 0.8 or 0.9
		local bubbleStroke = Stroke(bubble, Color3.new(1, 1, 1), 1, 1)

		local bubblePad = Instance.new("UIPadding")
		bubblePad.PaddingTop = UDim.new(0, V_PAD)
		bubblePad.PaddingBottom = UDim.new(0, V_PAD)
		bubblePad.PaddingLeft = UDim.new(0, H_PAD)
		bubblePad.PaddingRight = UDim.new(0, H_PAD)
		bubblePad.Parent = bubble

		local bubbleLayout = Instance.new("UIListLayout")
		bubbleLayout.FillDirection = Enum.FillDirection.Vertical
		bubbleLayout.Padding = UDim.new(0, 8)
		bubbleLayout.SortOrder = Enum.SortOrder.LayoutOrder
		bubbleLayout.Parent = bubble

		Tween(avatar, { BackgroundTransparency = avatarFinalTransparency }, 0.16)
		Tween(avatarIcon, { ImageTransparency = 0 }, 0.16)
		Tween(bubble, { BackgroundTransparency = bubbleFinalTransparency }, 0.16)
		Tween(bubbleStroke, { Transparency = strokeFinalTransparency }, 0.16)
		Tween(rowScale, { Scale = 1 }, 0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

		local TYPE_START_DELAY = 0.08
		local maxTypeDuration = 0

		for i, seg in ipairs(segments) do
			if seg.kind == "code" then
				local card = Instance.new("Frame")
				card.Name = "CodeBlock"
				card.BackgroundColor3 = NullUI.Theme.Background
				card.BackgroundTransparency = 0.1
				card.BorderSizePixel = 0
				card.ClipsDescendants = true
				card.AutomaticSize = Enum.AutomaticSize.Y
				card.Size = UDim2.new(1, 0, 0, 0)
				card.LayoutOrder = i
				card.ZIndex = BASE_Z + 3
				card.Parent = bubble
				Corner(card, 8)
				Stroke(card, Color3.new(1, 1, 1), 1, 0.92)

				local cardLayout = Instance.new("UIListLayout")
				cardLayout.FillDirection = Enum.FillDirection.Vertical
				cardLayout.SortOrder = Enum.SortOrder.LayoutOrder
				cardLayout.Parent = card

				local header = Instance.new("Frame")
				header.BackgroundTransparency = 1
				header.Size = UDim2.new(1, 0, 0, 24)
				header.LayoutOrder = 1
				header.ZIndex = BASE_Z + 4
				header.Parent = card

				local langLabel = Instance.new("TextLabel")
				langLabel.BackgroundTransparency = 1
				langLabel.FontFace = NullUI.Theme.FontRegular
				langLabel.Text = seg.lang
				langLabel.TextColor3 = NullUI.Theme.TextDim
				langLabel.TextSize = 11
				langLabel.TextXAlignment = Enum.TextXAlignment.Left
				langLabel.Position = UDim2.fromOffset(10, 0)
				langLabel.Size = UDim2.new(1, -70, 1, 0)
				langLabel.ZIndex = BASE_Z + 5
				langLabel.Parent = header

				local function codeHeaderButton(icon, rightOffset)
					local btn = Instance.new("TextButton")
					btn.Text = ""
					btn.AutoButtonColor = false
					btn.BackgroundColor3 = Color3.new(1, 1, 1)
					btn.BackgroundTransparency = 1
					btn.BorderSizePixel = 0
					btn.AnchorPoint = Vector2.new(1, 0.5)
					btn.Position = UDim2.new(1, -rightOffset, 0.5, 0)
					btn.Size = UDim2.fromOffset(20, 20)
					btn.ZIndex = BASE_Z + 5
					btn.Parent = header
					Corner(btn, 5)

					local ic = Instance.new("ImageLabel")
					ic.BackgroundTransparency = 1
					ic.Image = ResolveIcon(icon)
					ic.ImageColor3 = NullUI.Theme.TextDim
					ic.Size = UDim2.fromOffset(12, 12)
					ic.AnchorPoint = Vector2.new(0.5, 0.5)
					ic.Position = UDim2.fromScale(0.5, 0.5)
					ic.ZIndex = BASE_Z + 6
					ic.Parent = btn

					jan:Add(btn.MouseEnter:Connect(function()
						Tween(btn, { BackgroundTransparency = 0.85 }, 0.12)
						Tween(ic, { ImageColor3 = NullUI.Theme.Text }, 0.12)
					end))
					jan:Add(btn.MouseLeave:Connect(function()
						Tween(btn, { BackgroundTransparency = 1 }, 0.12)
						Tween(ic, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
					end))

					return btn, ic
				end

				local copyBtn, copyIcon = codeHeaderButton("copy", 8)
				jan:Add(copyBtn.MouseButton1Click:Connect(function()
					local setclipboard = hasFn("setclipboard")
					if not setclipboard then return end
					pcall(setclipboard, seg.content)
					Tween(copyIcon, { ImageColor3 = Color3.fromRGB(120, 220, 140) }, 0.1)
					task.delay(0.4, function()
						if copyIcon.Parent then
							Tween(copyIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.15)
						end
					end)
				end))

				if opts.OnRunCode then
					local runBtn, runIcon = codeHeaderButton("play", 32)
					jan:Add(runBtn.MouseButton1Click:Connect(function()
						NullUI:Confirm({
							Title = "Run this code?",
							Text = "This runs exactly what's shown above, right now, in this game.",
							ConfirmText = "Run",
							CancelText = "Cancel",
							Danger = true,
							Window = self,
							Callback = function(confirmed)
								if not confirmed then return end
								local ok, err = pcall(opts.OnRunCode, seg.content, seg.lang)
								NullUI:Notify({
									Title = ok and "Ran" or "Run failed",
									Text = ok and "Code executed." or tostring(err),
									Type = ok and "success" or "error",
									Duration = 3,
								})
							end,
						})
					end))
				end

				local headerDivider = Instance.new("Frame")
				headerDivider.BackgroundColor3 = Color3.new(1, 1, 1)
				headerDivider.BackgroundTransparency = 0.92
				headerDivider.BorderSizePixel = 0
				headerDivider.Size = UDim2.new(1, 0, 0, 1)
				headerDivider.LayoutOrder = 2
				headerDivider.ZIndex = BASE_Z + 4
				headerDivider.Parent = card

				local codeContainer = Instance.new("Frame")
				codeContainer.BackgroundTransparency = 1
				codeContainer.AutomaticSize = Enum.AutomaticSize.Y
				codeContainer.Size = UDim2.new(1, 0, 0, 0)
				codeContainer.LayoutOrder = 3
				codeContainer.ZIndex = BASE_Z + 4
				codeContainer.Parent = card

				local codePad = Instance.new("UIPadding")
				codePad.PaddingTop = UDim.new(0, 8)
				codePad.PaddingBottom = UDim.new(0, 8)
				codePad.PaddingLeft = UDim.new(0, 10)
				codePad.PaddingRight = UDim.new(0, 10)
				codePad.Parent = codeContainer

				local codeLabel = Instance.new("TextLabel")
				codeLabel.BackgroundTransparency = 1
				codeLabel.FontFace = Font.new(CHAT_CODE_FONT, Enum.FontWeight.Regular, Enum.FontStyle.Normal)
				codeLabel.RichText = true
				codeLabel.Text = HighlightLua(EscapeRichText(seg.content))
				codeLabel.TextColor3 = NullUI.Theme.Text
				codeLabel.TextSize = 12
				codeLabel.TextWrapped = true
				codeLabel.TextXAlignment = Enum.TextXAlignment.Left
				codeLabel.TextYAlignment = Enum.TextYAlignment.Top
				codeLabel.LineHeight = 1.3
				codeLabel.AutomaticSize = Enum.AutomaticSize.Y
				codeLabel.Size = UDim2.new(1, 0, 0, 16)
				codeLabel.ZIndex = BASE_Z + 5
				codeLabel.Parent = codeContainer
			else
				local label = Instance.new("TextLabel")
				label.Name = "Prose"
				label.BackgroundTransparency = 1
				label.FontFace = NullUI.Theme.FontRegular
				label.RichText = true
				label.Text = MarkdownToRichText(seg.content)
				label.TextColor3 = NullUI.Theme.Text
				label.TextTransparency = 1
				label.TextSize = 13
				label.TextWrapped = true
				label.TextXAlignment = Enum.TextXAlignment.Left
				label.TextYAlignment = Enum.TextYAlignment.Top
				label.LineHeight = 1.3
				label.AutomaticSize = Enum.AutomaticSize.Y
				label.Size = UDim2.new(1, 0, 0, 16)
				label.LayoutOrder = i
				label.ZIndex = BASE_Z + 3

				label.MaxVisibleGraphemes = 0
				label.Parent = bubble

				Tween(label, { TextTransparency = 0 }, 0.16)

				local graphemeCount = utf8.len(seg.content) or #seg.content
				local typeDuration = math.clamp(graphemeCount * 0.014, 0.12, 1.6)
				maxTypeDuration = math.max(maxTypeDuration, typeDuration)
				task.delay(TYPE_START_DELAY, function()
					if label and label.Parent then
						TweenService:Create(
							label,
							TweenInfo.new(typeDuration, Enum.EasingStyle.Linear),
							{ MaxVisibleGraphemes = graphemeCount }
						):Play()
					end
				end)
			end
		end

		scrollToBottom()
		table.insert(transcript, (isUser and "You" or "Assistant") .. ": " .. text)

		return TYPE_START_DELAY + maxTypeDuration
	end

	local bumpTypingToBottom

	local function addToolLine(name)
		order = order + 1
		local row = Instance.new("Frame")
		row.Name = "ToolCall"
		row.BackgroundTransparency = 1
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.Size = UDim2.new(1, 0, 0, 18)
		row.LayoutOrder = order
		row.ZIndex = BASE_Z + 1
		row.Parent = msgScroll

		local rowLayout = Instance.new("UIListLayout")
		rowLayout.FillDirection = Enum.FillDirection.Horizontal
		rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		rowLayout.Padding = UDim.new(0, 6)
		rowLayout.Parent = row

		local toolIcon = Instance.new("ImageLabel")
		toolIcon.BackgroundTransparency = 1
		toolIcon.Image = ResolveIcon("wrench")
		toolIcon.ImageColor3 = NullUI.Theme.Accent
		toolIcon.Size = UDim2.fromOffset(11, 11)
		toolIcon.LayoutOrder = 1
		toolIcon.ZIndex = BASE_Z + 2
		toolIcon.Parent = row

		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.FontFace = NullUI.Theme.FontRegular
		label.Text = "Called tool: " .. tostring(name)
		label.TextColor3 = NullUI.Theme.TextDim
		label.TextSize = 11
		label.AutomaticSize = Enum.AutomaticSize.XY
		label.Size = UDim2.fromOffset(0, 14)
		label.LayoutOrder = 2
		label.ZIndex = BASE_Z + 2
		label.Parent = row

		scrollToBottom()
		table.insert(transcript, "[Called tool: " .. tostring(name) .. "]")
		if bumpTypingToBottom then bumpTypingToBottom() end
	end

	local typingRow, typingTweens, typingActive = nil, nil, false

	local function destroyTypingRow()
		if not typingRow then return end
		for _, tw in ipairs(typingTweens) do tw:Cancel() end
		local row = typingRow
		typingRow, typingTweens = nil, nil
		row:Destroy()
	end

	local function buildTypingRow()
		order = order + 1

		local row = Instance.new("Frame")
		row.Name = "TypingRow"
		row.BackgroundTransparency = 1
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.Size = UDim2.new(1, 0, 0, 0)
		row.LayoutOrder = order
		row.ZIndex = BASE_Z + 1
		row.Parent = msgScroll

		local rowLayout = Instance.new("UIListLayout")
		rowLayout.FillDirection = Enum.FillDirection.Horizontal
		rowLayout.VerticalAlignment = Enum.VerticalAlignment.Top
		rowLayout.Padding = UDim.new(0, 8)
		rowLayout.Parent = row

		local avatar = Instance.new("Frame")
		avatar.BackgroundColor3 = NullUI.Theme.Accent
		avatar.BackgroundTransparency = 1
		avatar.BorderSizePixel = 0
		avatar.Size = UDim2.fromOffset(AVATAR, AVATAR)
		avatar.LayoutOrder = 1
		avatar.ZIndex = BASE_Z + 2
		avatar.Parent = row
		Corner(avatar, AVATAR / 2)

		local botIcon = Instance.new("ImageLabel")
		botIcon.BackgroundTransparency = 1
		botIcon.ImageTransparency = 1
		botIcon.Image = ResolveIcon("bot")
		botIcon.ImageColor3 = NullUI.Theme.Accent
		botIcon.Size = UDim2.fromOffset(14, 14)
		botIcon.AnchorPoint = Vector2.new(0.5, 0.5)
		botIcon.Position = UDim2.fromScale(0.5, 0.5)
		botIcon.ZIndex = BASE_Z + 3
		botIcon.Parent = avatar

		local bubble = Instance.new("Frame")
		bubble.BackgroundColor3 = Color3.new(1, 1, 1)
		bubble.BackgroundTransparency = 1
		bubble.BorderSizePixel = 0
		bubble.Size = UDim2.fromOffset(38, AVATAR)
		bubble.LayoutOrder = 2
		bubble.ZIndex = BASE_Z + 2
		bubble.Parent = row
		Corner(bubble, 12)
		local bubbleStroke = Stroke(bubble, Color3.new(1, 1, 1), 1, 1)

		local tweens = {}
		for i = 1, 3 do
			local baseX = 10 + (i - 1) * 9
			local dot = Instance.new("Frame")
			dot.BackgroundColor3 = NullUI.Theme.TextDim
			dot.BackgroundTransparency = 1
			dot.BorderSizePixel = 0
			dot.AnchorPoint = Vector2.new(0.5, 0.5)
			dot.Position = UDim2.new(0, baseX, 0.5, 0)
			dot.Size = UDim2.fromOffset(4, 4)
			dot.ZIndex = BASE_Z + 3
			dot.Parent = bubble
			Corner(dot, 2)
			Tween(dot, { BackgroundTransparency = 0 }, 0.15)

			tweens[i] = TweenService:Create(
				dot,
				TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true, (i - 1) * 0.15),
				{ Position = UDim2.new(0, baseX, 0.5, -3) }
			)
			tweens[i]:Play()
		end

		Tween(avatar, { BackgroundTransparency = 0.82 }, 0.15)
		Tween(botIcon, { ImageTransparency = 0 }, 0.15)
		Tween(bubble, { BackgroundTransparency = 0.9 }, 0.15)
		Tween(bubbleStroke, { Transparency = 0.9 }, 0.15)

		typingRow, typingTweens = row, tweens
		scrollToBottom()
	end

	local function showTyping()
		if typingRow then return end
		typingActive = true
		buildTypingRow()
	end

	function bumpTypingToBottom()
		if not typingRow then return end
		destroyTypingRow()
		buildTypingRow()
	end

	local function hideTyping()
		if not typingActive then return end
		typingActive = false
		destroyTypingRow()
	end

	local function addMessage(role, text)
		text = tostring(text or "")
		if text == "" then return end
		hideTyping()
		if role == "tool" then
			addToolLine(text)
			return nil
		end
		return addBubble(text, role)
	end

	local function handleToolCall(name, args)
		local tool = toolByName[name]
		addToolLine(name)
		if not tool or not tool.Handler then
			addMessage("assistant", "Unknown tool: " .. tostring(name))
			return nil
		end
		local ok, result = pcall(tool.Handler, args)
		if not ok then
			addMessage("assistant", "Tool error: " .. tostring(result))
			return nil
		end
		return result
	end

	local api

	local sending = false
	local lastUserText = nil

	local function setSending(value)
		sending = value
		sendIcon.Image = ResolveIcon(value and "square" or "send")
	end

	local function trySend(overrideText)
		local text = overrideText or inputBox.Text
		if sending or text == "" then return end
		setSending(true)
		if not overrideText then inputBox.Text = "" end
		lastUserText = text
		local revealTime = addMessage("user", text)
		if opts.OnSend then
			local finished = false

			task.spawn(function()

				if revealTime and revealTime > 0 then task.wait(revealTime) end
				local ok, err = pcall(opts.OnSend, api, text)
				if not ok then
					addMessage("assistant", "Error: " .. tostring(err))
				end
				finished = true
				setSending(false)
			end)

			task.delay(opts.SendTimeout or 30, function()
				if not finished and sending then
					setSending(false)
					hideTyping()
					addMessage("assistant", "(Taking too long -- you can try sending again.)")
				end
			end)
		else
			setSending(false)
		end
	end

	local function tryRegenerate()
		if sending or not lastUserText then return end
		if opts.OnRegenerate then
			task.spawn(opts.OnRegenerate, api, lastUserText)
		else
			trySend(lastUserText)
		end
	end

	local lastRealTab = nil

	local function openChat()
		if self._currentTab == tabObj then return end
		if self._currentTab and not self._currentTab.Hidden then
			lastRealTab = self._currentTab
		end
		tabObj._select()
	end

	local function closeChat()
		if self._currentTab ~= tabObj then return end
		if lastRealTab and not lastRealTab.Hidden then
			lastRealTab._select()
		elseif self._tabs[1] and self._tabs[1] ~= tabObj then
			self._tabs[1]._select()
		end
	end

	table.insert(self._tabChangeListeners, function(selected)
		if opts.OnToggle then task.spawn(opts.OnToggle, selected == tabObj) end
	end)

	local function clearChat()
		hideTyping()
		for _, child in ipairs(msgScroll:GetChildren()) do
			if child.Name == "MessageRow" or child.Name == "ToolCall" then
				child:Destroy()
			end
		end
		table.clear(transcript)
		if opts.OnClear then task.spawn(opts.OnClear) end
	end

	jan:Add(sendBtn.MouseButton1Click:Connect(function()
		if sending then
			if opts.OnStop then task.spawn(opts.OnStop, api) end
		else
			trySend()
		end
	end))
	jan:Add(inputBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then trySend() end
	end))
	jan:Add(closeBtn.MouseButton1Click:Connect(closeChat))

	jan:Add(copyBtn.MouseButton1Click:Connect(function()
		local setclipboard = hasFn("setclipboard")
		if not setclipboard or #transcript == 0 then return end
		pcall(setclipboard, table.concat(transcript, "\n\n"))
		Tween(copyIcon, { ImageColor3 = Color3.fromRGB(120, 220, 140) }, 0.1)
		task.delay(0.4, function()
			if copyIcon.Parent then
				Tween(copyIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.15)
			end
		end)
	end))
	jan:Add(regenBtn.MouseButton1Click:Connect(function()
		if sending or not lastUserText then return end
		Tween(regenIcon, { Rotation = regenIcon.Rotation + 180 }, 0.25)
		tryRegenerate()
	end))
	jan:Add(clearBtn.MouseButton1Click:Connect(function()
		clearChat()
		lastUserText = nil
	end))

	api = {
		Instance = panel,
		Tab = tabObj,
		Open = openChat,
		Close = closeChat,
		Toggle = function()
			if self._currentTab == tabObj then closeChat() else openChat() end
		end,
		IsOpen = function() return self._currentTab == tabObj end,
		AddMessage = function(_, role, text) addMessage(role, text) end,
		LogToolCall = function(_, name) addToolLine(name) end,
		HandleToolCall = function(_, name, args) return handleToolCall(name, args) end,
		ShowTyping = function() showTyping() end,
		HideTyping = function() hideTyping() end,
		IsSending = function() return sending end,
		Clear = function() clearChat() end,
		Destroy = function() panel:Destroy() end,
	}

	return api
end

function Window:AddCloudPanel(opts)
	opts = opts or {}
	local service = opts.Service

	local tabObj = self:AddTab({
		Name   = opts.Name or "Cloud",
		Icon   = opts.Icon or "cloud",
		Hidden = opts.Hidden ~= false,
	})

	table.insert(self._tabChangeListeners, function(selected)
		if opts.OnToggle then task.spawn(opts.OnToggle, selected == tabObj) end
	end)

	local mineGrid, publicGrid, localGrid
	local function relativeTime(timestamp)
		local seconds = math.max(0, os.time() - tonumber(timestamp or os.time()))
		if seconds < 60 then return "updated just now" end
		if seconds < 3600 then return "updated " .. math.floor(seconds / 60) .. "m ago" end
		if seconds < 86400 then return "updated " .. math.floor(seconds / 3600) .. "h ago" end
		return "updated " .. math.floor(seconds / 86400) .. "d ago"
	end

	local CloudTabs = {
		Local = tabObj:AddSubTab({ Name = "Local Configs", Icon = "Lucide:hard-drive" }),
		Mine = tabObj:AddSubTab({ Name = "Publish Public Config", Icon = "Lucide:cloud-cog" }),
		Explore = tabObj:AddSubTab({ Name = "Public Configs", Icon = "Lucide:cloud" }),
	}

	CloudTabs.Local:AddParagraph({
		Title = "Local Library",
		Icon = "Lucide:hard-drive",
		Text = "Private presets saved only on this device. Load, create and manage them without uploading anything.",
	})

	CloudTabs.Local:AddSection("Quick Actions", "Lucide:zap")
	CloudTabs.Local:AddButton({
		Text = "Save Current Settings Locally",
		Description = "Stays on this device only",
		Icon = "Lucide:save",
		Callback = function()
			NullUI:Modal({
				Title = "Save Config Locally",
				Text  = "Stays only on this device -- never sent anywhere.",
				ConfirmText = "Save",
				CancelText  = "Cancel",
				Window = self,
				Fields = {
					{ Key = "Name", Label = "Name", Placeholder = "Enter a name...", MaxLength = 60 },
					{ Key = "Description", Label = "Description (optional)", Type = "textarea",
						Placeholder = "What's different about this one?", MaxLength = 280 },
				},
				Callback = function(confirmed, values)
					if not confirmed then return end
					if not values.Name or values.Name:gsub("%s+", "") == "" then
						NullUI:Notify({ Title = "Local Save", Text = "Name can't be empty.", Type = "warning", Duration = 3 })
						return
					end
					local function saveNow()
						local ok, err = NullUI:SaveConfig(values.Name, { Description = values.Description })
						NullUI:Notify({
							Title = ok and "Saved" or "Could not save", Text = ok and "Saved locally." or tostring(err),
							Type = ok and "success" or "error", Duration = 3,
						})
						if ok and localGrid then localGrid.Refresh() end
					end
					if NullUI:GetConfigMeta(values.Name) then
						NullUI:Confirm({
							Title = "Overwrite \"" .. tostring(values.Name) .. "\"?",
							Text = "A local config already uses this name.", ConfirmText = "Overwrite", CancelText = "Cancel",
							Danger = true, Window = self,
							Callback = function(overwrite) if overwrite then saveNow() end end,
						})
					else
						saveNow()
					end
				end,
			})
		end,
	})

	localGrid = CloudTabs.Local:AddCardGrid({
		Title = "Local Configs",
		Height = 224,
		FixedHeight = true,
		Search = true,
		SearchPlaceholder = "Search local configs...",
		CardHeight = 68,
		AutoCardHeight = false,
		CardMinWidth = 180,
		Columns = 2,
		MaxColumns = 2,
		OuterPadding = 12,
		CardPadding = 8,
		ShowScrollbar = true,
		EmptyText = "No local configs saved yet.",
		ErrorText = "Your executor doesn't support local file access.",
		Fetch = function(state)
			local items, err = NullUI:ListConfigs()
			if err and #items == 0 then return nil, err end
			local query = string.lower(tostring(state and state.Query or ""))
			local out = {}
			for _, cfg in ipairs(items) do
				local searchable = string.lower(table.concat({
					tostring(cfg.Name or ""),
					tostring(cfg.Description or ""),
					table.concat(cfg.Tags or {}, " "),
				}, " "))
				if query ~= "" and not string.find(searchable, query, 1, true) then continue end

				local function loadLocalConfig()
					NullUI:Confirm({
						Title = "Load \"" .. tostring(cfg.Name) .. "\"?",
						Text = "This overwrites your current settings. A snapshot is kept for instant undo.",
						ConfirmText = "Load", CancelText = "Cancel", Window = self,
						Callback = function(confirmedLoad)
							if not confirmedLoad then return end
							local snapshot = NullUI:CreateSnapshot()
							local ok, loadErr = NullUI:LoadConfig(cfg.Name, false)
							if not ok then
								NullUI:Notify({ Title = "Could not load", Text = tostring(loadErr), Type = "error", Duration = 4 })
								return
							end
							NullUI:Notify({
								Title = "Loaded", Text = tostring(cfg.Name) .. " is now active.", Type = "success", Duration = 6,
								Actions = {{ Text = "Undo", Callback = function() NullUI:RestoreSnapshot(snapshot, false) end }},
							})
						end,
					})
				end

				local function renameLocalConfig()
					NullUI:Modal({
						Title = "Rename Config", Text = "Choose a new name for \"" .. tostring(cfg.Name) .. "\".",
						ConfirmText = "Rename", CancelText = "Cancel", Window = self,
						Fields = {{ Key = "Name", Label = "New name", Default = cfg.Name, MaxLength = 60 }},
						Callback = function(confirmed, values)
							if not confirmed then return end
							local newName = tostring(values.Name or ""):match("^%s*(.-)%s*$")
							if newName == "" then return end
							local existing = NullUI:GetConfigMeta(newName)
							if existing and newName ~= cfg.Name then
								NullUI:Notify({ Title = "Name already used", Text = "Choose another config name.", Type = "warning", Duration = 3 })
								return
							end
							local ok, renameErr = NullUI:RenameConfig(cfg.Name, newName)
							NullUI:Notify({ Title = ok and "Renamed" or "Could not rename", Text = ok and "Config name updated." or tostring(renameErr), Type = ok and "success" or "error", Duration = 3 })
							if ok and localGrid then localGrid.Refresh() end
						end,
					})
				end

				local function publishLocalConfig()
					if not service then
						NullUI:Notify({ Title = "Cloud", Text = "No cloud service configured.", Type = "warning", Duration = 3 })
						return
					end
					local saved, savedErr = NullUI:GetSavedConfig(cfg.Name)
					if not saved then
						NullUI:Notify({ Title = "Could not read config", Text = tostring(savedErr), Type = "error", Duration = 3 })
						return
					end
					local result, publishErr = service:Publish({ Name = cfg.Name, Description = cfg.Description, Tags = cfg.Tags }, saved.Data)
					NullUI:Notify({ Title = result and "Published" or "Could not publish", Text = result and "Config published successfully." or tostring(publishErr), Type = result and "success" or "error", Duration = 4 })
					if result then
						if mineGrid then mineGrid.Refresh() end
						if publicGrid then publicGrid.Refresh() end
					end
				end

				local function deleteLocalConfig()
					NullUI:Confirm({
						Title = "Delete \"" .. tostring(cfg.Name) .. "\"?", Text = "This local config will be permanently removed.",
						ConfirmText = "Delete", CancelText = "Cancel", Danger = true, Window = self,
						Callback = function(confirmed)
							if not confirmed then return end
							local ok, deleteErr = NullUI:DeleteConfig(cfg.Name)
							NullUI:Notify({ Title = ok and "Deleted" or "Could not delete", Text = ok and "Config removed." or tostring(deleteErr), Type = ok and "success" or "error", Duration = 3 })
							if ok and localGrid then localGrid.Refresh() end
						end,
					})
				end

				table.insert(out, {
					Title = cfg.Name,
					Description = cfg.Description,
					Byline = relativeTime(cfg.CreatedAt)
						.. ((cfg.Tags and #cfg.Tags > 0) and ("  •  " .. table.concat(cfg.Tags, ", ")) or ""),
					Icon = "Lucide:file-text",
					ActionIcon = "download",
					Callback = loadLocalConfig,
					SecondaryIcon = "trash-2",
					SecondaryCallback = deleteLocalConfig,
					SecondaryDanger = true,
				})
			end
			return out
		end,
	})

	local function publishFlow()
		if not service then
			NullUI:Notify({ Title = "Cloud", Text = "No cloud service configured.", Type = "warning", Duration = 3 })
			return
		end
		NullUI:Modal({
			Title = "New Config",
			ConfirmText = "Publish",
			CancelText = "Cancel",
			Window = self,
			Fields = {
				{ Key = "Name", Label = "Name", Placeholder = "Enter profile name...", MaxLength = 60 },
				{ Key = "Description", Label = "Description", Type = "textarea",
					Placeholder = "Enter profile's description...", MaxLength = 280 },
				{ Key = "Tags", Label = "Tags (optional)", Type = "tags",
					Placeholder = "Enter tags separated by commas..." },
			},
			Callback = function(confirmed, values)
				if not confirmed then return end
				local result, err = service:Publish({
					Name = values.Name,
					Description = values.Description,
					Tags = values.Tags,
				})
				NullUI:Notify({
					Title = result and "Published" or "Could not publish",
					Text  = result and "Your config is now public." or tostring(err),
					Type  = result and "success" or "error",
					Duration = 4,
				})
				if result then
					if mineGrid then mineGrid.Refresh() end
					if publicGrid then publicGrid.Refresh() end
				end
			end,
		})
	end

	CloudTabs.Mine:AddParagraph({
		Title = "My Cloud Library",
		Icon = "Lucide:cloud",
		Text = "Publish your current setup, review what you shared and remove old uploads from one place.",
	})

	CloudTabs.Mine:AddSection("Publishing", "Lucide:upload-cloud")
	CloudTabs.Mine:AddButton({
		Text = "Publish Current Settings",
		Description = "Share your current config publicly",
		Icon = "Lucide:upload-cloud",
		Callback = publishFlow,
	})

	mineGrid = CloudTabs.Mine:AddCardGrid({
		Title = "Your Configs",
		Height = 210,
		FixedHeight = true,
		Search = false,
		CardHeight = 104,
		AutoCardHeight = false,
		DescriptionHeight = 24,
		CardMinWidth = 180,
		Columns = 2,
		MaxColumns = 2,
		OuterPadding = 12,
		CardPadding = 8,
		ShowScrollbar = true,
		EmptyText = service and "You haven't published anything yet." or "No cloud service configured.",
		ErrorText = "Couldn't load your configs.",
		Fetch = function()
			if not service then
				return {}, nil
			end
			local items, err = service:ListMine()
			if not items then return nil, err end
			local out = {}
			for _, cfg in ipairs(items) do
				local function deletePublishedConfig()
					NullUI:Confirm({
						Title = "Delete \"" .. tostring(cfg.Name) .. "\"?",
						Text = "This removes it from the public library. This cannot be undone.",
						ConfirmText = "Delete", CancelText = "Cancel", Danger = true, Window = self,
						Callback = function(confirmedDelete)
							if not confirmedDelete then return end
							local ok, delErr = service:Delete(cfg.Id)
							NullUI:Notify({ Title = ok and "Deleted" or "Could not delete", Text = ok and "Config removed." or tostring(delErr), Type = ok and "success" or "error", Duration = 3 })
							if ok then
								if mineGrid then mineGrid.Refresh() end
								if publicGrid then publicGrid.Refresh() end
							end
						end,
					})
				end
				table.insert(out, {
					Title = cfg.Name,
					Description = cfg.Description,
					Byline = cfg.CreatedAtText or "",
					Icon = "Lucide:cloud",
					Stats = {
						{ Icon = "thumbs-up", Text = tostring(cfg.Likes or 0) },
						{ Icon = "download", Text = tostring(cfg.Downloads or 0) },
					},
					Menu = {
						{ Text = "Delete publication", Icon = "trash-2", Danger = true, Callback = deletePublishedConfig },
					},
				})
			end
			return out
		end,
	})

	CloudTabs.Explore:AddParagraph({
		Title = "Community Library",
		Icon = "Lucide:compass",
		Text = "Discover public configs, compare popularity and apply a setup with an instant undo snapshot.",
	})

	CloudTabs.Explore:AddSection("Browse Configs", "Lucide:layout-grid")

	local SORT_MAP = { ["Top Rated"] = "top", ["Most Downloaded"] = "downloads", ["Newest"] = "new" }

	publicGrid = CloudTabs.Explore:AddCardGrid({
		Title = "Public Configs",
		Height = 230,
		FixedHeight = true,
		Sorts = { "Top Rated", "Most Downloaded", "Newest" },
		SearchPlaceholder = "Search config by name / tags...",
		CardHeight = 112,
		AutoCardHeight = false,
		DescriptionHeight = 24,
		CardMinWidth = 180,
		Columns = 2,
		MaxColumns = 2,
		OuterPadding = 12,
		CardPadding = 8,
		ShowScrollbar = true,
		EmptyText = "No public configs match your search.",
		ErrorText = "Couldn't reach the cloud service.",
		Fetch = function(state)
			if not service then return nil, "No cloud service configured." end
			local items, err = service:List({
				Query = state.Query,
				Sort = SORT_MAP[state.Sort] or "top",
				PageSize = state.PageSize,
			})
			if not items then return nil, err end
			local out = {}
			for _, cfg in ipairs(items) do
				local byline = cfg.OwnerName or "anonymous"
				if cfg.CreatedAtText then byline = byline .. " \226\128\162 " .. cfg.CreatedAtText end
				table.insert(out, {
					Title = cfg.Name,
					Description = cfg.Description,
					Byline = byline,
					Icon = "Lucide:cloud-download",
					ActionIcon = "download",
					Stats = {
						{
							Icon = "thumbs-up",
							Text = tostring(cfg.Likes or 0),
							Callback = function()
								local liked, likeErr = service:Like(cfg.Id)
								if not liked then
									NullUI:Notify({
										Title = "Could not like",
										Text  = tostring(likeErr),
										Type  = "error",
										Duration = 3,
									})
									return
								end
								if publicGrid then publicGrid.Refresh() end
							end,
						},
						{ Icon = "download", Text = tostring(cfg.Downloads or 0) },
					},
					Callback = function()
						NullUI:Confirm({
							Title = "Apply \"" .. tostring(cfg.Name) .. "\"?",
							Text  = "This overwrites your current settings. A snapshot of what you have now "
								.. "is kept so you can undo it right after.",
							ConfirmText = "Apply",
							CancelText  = "Cancel",
							Window = self,
							Callback = function(confirmedApply)
								if not confirmedApply then return end
								local result, dlErr = service:Download(cfg.Id)
								if not result or not result.Data then
									NullUI:Notify({
										Title = "Could not apply",
										Text  = tostring(dlErr),
										Type  = "error",
										Duration = 4,
									})
									return
								end

								local snapshot = NullUI:CreateSnapshot()

								NullUI:SetConfig(result.Data, false)
								NullUI:Notify({
									Title = "Applied",
									Text  = tostring(cfg.Name) .. " is now active.",
									Type  = "success",
									Duration = 6,
									Actions = {
										{
											Text = "Undo",
											Callback = function()
												NullUI:RestoreSnapshot(snapshot, false)
												NullUI:Notify({
													Title = "Reverted",
													Text  = "Your previous settings are back.",
													Type  = "info",
													Duration = 3,
												})
											end,
										},
									},
								})

								if publicGrid then publicGrid.Refresh() end
								if opts.OnApplied then task.spawn(opts.OnApplied, cfg) end
							end,
						})
					end,
				})
			end
			return out
		end,
	})

	local lastRealTab = nil
	local function openPanel()
		if self._currentTab == tabObj then return end
		if self._currentTab and not self._currentTab.Hidden then
			lastRealTab = self._currentTab
		end
		tabObj._select()
	end
	local function closePanel()
		if self._currentTab ~= tabObj then return end
		if lastRealTab and not lastRealTab.Hidden then
			lastRealTab._select()
		elseif self._tabs[1] and self._tabs[1] ~= tabObj then
			self._tabs[1]._select()
		end
	end

	return {
		Instance = tabObj._group,
		Tab = tabObj,
		Open = openPanel,
		Close = closePanel,
		Toggle = function()
			if self._currentTab == tabObj then closePanel() else openPanel() end
		end,
		IsOpen = function() return self._currentTab == tabObj end,
		RefreshMine = function() if mineGrid then mineGrid.Refresh() end end,
		RefreshPublic = function() if publicGrid then publicGrid.Refresh() end end,
	}
end

function Window:AddGlobalChatPanel(opts)
	opts = opts or {}
	local service = opts.Service
	local jan = self._janitor

	local tabObj = self:AddTab({
		Name   = opts.Name or "Chat",
		Icon   = opts.Icon or "messages-square",
		Hidden = opts.Hidden ~= false,
	})
	tabObj._page.Visible = false
	local staleEmptyState = tabObj._group:FindFirstChild("EmptyState")
	if staleEmptyState then staleEmptyState.Visible = false end

	table.insert(self._tabChangeListeners, function(selected)
		if opts.OnToggle then task.spawn(opts.OnToggle, selected == tabObj) end
	end)

	local INPUT_H, HEADER_H = 38, 38

	local panel = Instance.new("Frame")
	panel.Name = "GlobalChatPanel"
	panel.BackgroundTransparency = 1
	panel.ClipsDescendants = true
	panel.Size = UDim2.fromScale(1, 1)
	panel.ZIndex = Z.Content
	panel.Parent = tabObj._group

	local BASE_Z = panel.ZIndex + 1

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.fromScale(1, 1)
	content.ZIndex = panel.ZIndex
	content.Parent = panel

	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.Active = true
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.ZIndex = BASE_Z
	header.Parent = content

	local headerPad = Instance.new("UIPadding")
	headerPad.PaddingLeft = UDim.new(0, 14)
	headerPad.PaddingRight = UDim.new(0, 8)
	headerPad.Parent = header

	local titleRow = Instance.new("Frame")
	titleRow.BackgroundTransparency = 1
	titleRow.Size = UDim2.new(1, -136, 1, 0)
	titleRow.ZIndex = BASE_Z + 1
	titleRow.Parent = header

	local titleLayout = Instance.new("UIListLayout")
	titleLayout.FillDirection = Enum.FillDirection.Horizontal
	titleLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	titleLayout.Padding = UDim.new(0, 7)
	titleLayout.Parent = titleRow

	local titleIcon = Instance.new("ImageLabel")
	titleIcon.BackgroundTransparency = 1
	titleIcon.Image = ResolveIcon(opts.Icon or "messages-square")
	titleIcon.ImageColor3 = NullUI.Theme.Text
	titleIcon.Size = UDim2.fromOffset(14, 14)
	titleIcon.LayoutOrder = 1
	titleIcon.ZIndex = BASE_Z + 2
	titleIcon.Parent = titleRow

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = opts.Title or "Chat"
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.AutomaticSize = Enum.AutomaticSize.X
	titleLabel.Size = UDim2.fromOffset(0, 16)
	titleLabel.LayoutOrder = 2
	titleLabel.ZIndex = BASE_Z + 2
	titleLabel.Parent = titleRow

	local controls = Instance.new("Frame")
	controls.BackgroundTransparency = 1
	controls.AnchorPoint = Vector2.new(1, 0.5)
	controls.Position = UDim2.new(1, 0, 0.5, 0)
	controls.Size = UDim2.fromOffset(126, 22)
	controls.ZIndex = BASE_Z + 1
	controls.Parent = header

	local controlsLayout = Instance.new("UIListLayout")
	controlsLayout.FillDirection = Enum.FillDirection.Horizontal
	controlsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	controlsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	controlsLayout.Padding = UDim.new(0, 4)
	controlsLayout.Parent = controls

	local function headerIconButton(icon, layoutOrder)
		local btn = Instance.new("TextButton")
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = Color3.new(1, 1, 1)
		btn.BackgroundTransparency = 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.fromOffset(22, 22)
		btn.LayoutOrder = layoutOrder
		btn.ZIndex = BASE_Z + 1
		btn.Parent = controls
		Corner(btn, 6)

		local ic = Instance.new("ImageLabel")
		ic.BackgroundTransparency = 1
		ic.Image = ResolveIcon(icon)
		ic.ImageColor3 = NullUI.Theme.TextDim
		ic.Size = UDim2.fromOffset(13, 13)
		ic.AnchorPoint = Vector2.new(0.5, 0.5)
		ic.Position = UDim2.fromScale(0.5, 0.5)
		ic.ZIndex = BASE_Z + 2
		ic.Parent = btn

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = 0.9 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.Text }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = 1 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
		end))

		return btn, ic
	end

	local anonymousMode = opts.AnonymousByDefault ~= false
	local showTimestamps = true
	local notifySound = false
	local pollInterval = opts.PollInterval or 2.5

	local copyBtn, copyIcon = headerIconButton("copy", 1)
	local anonBtn, anonIcon = headerIconButton(anonymousMode and "eye-off" or "eye", 2)
	local clearBtn, clearIcon = headerIconButton("trash-2", 3)
	local settingsBtn, settingsIcon = headerIconButton("settings", 4)
	local closeBtn, closeIcon = headerIconButton("x", 5)

	local headerDivider = Instance.new("Frame")
	headerDivider.BackgroundColor3 = Color3.new(1, 1, 1)
	headerDivider.BackgroundTransparency = 0.94
	headerDivider.BorderSizePixel = 0
	headerDivider.Position = UDim2.fromOffset(0, HEADER_H)
	headerDivider.Size = UDim2.new(1, 0, 0, 1)
	headerDivider.ZIndex = BASE_Z
	headerDivider.Parent = content

	local contentPad = Instance.new("UIPadding")
	contentPad.PaddingLeft = UDim.new(0, 14)
	contentPad.PaddingRight = UDim.new(0, 14)
	contentPad.PaddingBottom = UDim.new(0, 12)
	contentPad.Parent = content

	local inputRow = Instance.new("Frame")
	inputRow.BackgroundTransparency = 1
	inputRow.Active = true
	inputRow.AnchorPoint = Vector2.new(0, 1)
	inputRow.Position = UDim2.new(0, 0, 1, 0)
	inputRow.Size = UDim2.new(1, 0, 0, INPUT_H)
	inputRow.ZIndex = BASE_Z
	inputRow.Parent = content

	local pill = Instance.new("Frame")
	pill.BackgroundColor3 = Color3.new(1, 1, 1)
	pill.BackgroundTransparency = 0.95
	pill.BorderSizePixel = 0
	pill.Size = UDim2.new(1, -(INPUT_H + 6), 1, 0)
	pill.ZIndex = BASE_Z + 1
	pill.Parent = inputRow
	Corner(pill, 9)
	local pillStroke = Stroke(pill, Color3.new(1, 1, 1), 1, 0.9)

	local pillPad = Instance.new("UIPadding")
	pillPad.PaddingLeft = UDim.new(0, 10)
	pillPad.PaddingRight = UDim.new(0, 10)
	pillPad.Parent = pill

	local inputBox = Instance.new("TextBox")
	inputBox.BackgroundTransparency = 1
	inputBox.ClearTextOnFocus = false
	inputBox.FontFace = NullUI.Theme.FontRegular
	inputBox.PlaceholderText = opts.Placeholder or "Message everyone using this script..."
	inputBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 122)
	inputBox.Text = ""
	inputBox.TextColor3 = NullUI.Theme.Text
	inputBox.TextSize = 13
	inputBox.TextXAlignment = Enum.TextXAlignment.Left
	inputBox.TextYAlignment = Enum.TextYAlignment.Center
	inputBox.ClipsDescendants = true
	inputBox.Size = UDim2.fromScale(1, 1)
	inputBox.ZIndex = BASE_Z + 2
	inputBox.Parent = pill

	jan:Add(inputBox.Focused:Connect(function()
		Tween(pillStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
	end))
	jan:Add(inputBox.FocusLost:Connect(function()
		Tween(pillStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.9 }, 0.15)
	end))

	local sendBtn = Instance.new("TextButton")
	sendBtn.Text = ""
	sendBtn.AutoButtonColor = false
	sendBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	sendBtn.BackgroundTransparency = 0.9
	sendBtn.BorderSizePixel = 0
	sendBtn.AnchorPoint = Vector2.new(1, 0)
	sendBtn.Position = UDim2.new(1, 0, 0, 0)
	sendBtn.Size = UDim2.fromOffset(INPUT_H, INPUT_H)
	sendBtn.ZIndex = BASE_Z + 1
	sendBtn.Parent = inputRow
	Corner(sendBtn, 9)

	local sendIcon = Instance.new("ImageLabel")
	sendIcon.BackgroundTransparency = 1
	sendIcon.Image = ResolveIcon("send")
	sendIcon.ImageColor3 = NullUI.Theme.Text
	sendIcon.Size = UDim2.fromOffset(14, 14)
	sendIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	sendIcon.Position = UDim2.fromScale(0.5, 0.5)
	sendIcon.ZIndex = BASE_Z + 2
	sendIcon.Parent = sendBtn

	jan:Add(sendBtn.MouseEnter:Connect(function() Tween(sendBtn, { BackgroundTransparency = 0.8 }, 0.12) end))
	jan:Add(sendBtn.MouseLeave:Connect(function() Tween(sendBtn, { BackgroundTransparency = 0.9 }, 0.12) end))

	local msgScroll = Instance.new("ScrollingFrame")
	msgScroll.BackgroundTransparency = 1
	msgScroll.BorderSizePixel = 0
	msgScroll.Position = UDim2.fromOffset(0, HEADER_H + 9)
	msgScroll.Size = UDim2.new(1, 0, 1, -(HEADER_H + 9 + INPUT_H + 10))
	msgScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	msgScroll.ScrollBarThickness = 0
	msgScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	msgScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	msgScroll.ZIndex = BASE_Z
	msgScroll.Parent = content

	local msgPad = Instance.new("UIPadding")
	msgPad.PaddingRight = UDim.new(0, 18)
	msgPad.Parent = msgScroll

	local msgLayout = Instance.new("UIListLayout")
	msgLayout.Padding = UDim.new(0, 8)
	msgLayout.SortOrder = Enum.SortOrder.LayoutOrder
	msgLayout.Parent = msgScroll

	AddScrollbar(msgScroll)
	AddContentScrollThumb(msgScroll, msgLayout, panel, jan)

	local order = 0
	local transcript = {}
	local timestampLabels = {}
	local pinnedToBottom = true
	jan:Add(msgScroll:GetPropertyChangedSignal("AbsoluteCanvasSize"):Connect(function()
		if pinnedToBottom then
			msgScroll.CanvasPosition = Vector2.new(0, msgScroll.AbsoluteCanvasSize.Y)
		end
	end))
	jan:Add(msgScroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		local atBottom = msgScroll.CanvasPosition.Y
			>= msgScroll.AbsoluteCanvasSize.Y - msgScroll.AbsoluteWindowSize.Y - 20
		pinnedToBottom = atBottom
	end))

	local function scrollToBottom()
		pinnedToBottom = true
		task.defer(function()
			if msgScroll and msgScroll.Parent then
				msgScroll.CanvasPosition = Vector2.new(0, msgScroll.AbsoluteCanvasSize.Y)
			end
		end)
	end

	local AVATAR = 26

	local function addBubble(msg, isOwn)
		order = order + 1
		local text = tostring(msg.Text or ""):gsub("^%s+", ""):gsub("%s+$", "")
		if text == "" then return end

		local row = Instance.new("Frame")
		row.Name = "ChatRow"
		row.BackgroundTransparency = 1
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.Size = UDim2.new(1, 0, 0, 0)
		row.LayoutOrder = order
		row.ZIndex = BASE_Z + 1
		row.Parent = msgScroll

		local rowScale = Instance.new("UIScale")
		rowScale.Scale = 0.92
		rowScale.Parent = row

		local rowLayout = Instance.new("UIListLayout")
		rowLayout.FillDirection = Enum.FillDirection.Horizontal
		rowLayout.HorizontalAlignment = isOwn and Enum.HorizontalAlignment.Right or Enum.HorizontalAlignment.Left
		rowLayout.VerticalAlignment = Enum.VerticalAlignment.Top
		rowLayout.Padding = UDim.new(0, 8)
		rowLayout.Parent = row

		local isAnon = not msg.UserId or msg.UserId == 0

		local avatar = Instance.new("Frame")
		avatar.Name = "Avatar"

		avatar.BackgroundColor3 = isAnon and Color3.fromRGB(196, 143, 105) or NullUI.Theme.Accent
		avatar.BackgroundTransparency = 1
		avatar.BorderSizePixel = 0
		avatar.Size = UDim2.fromOffset(AVATAR, AVATAR)
		avatar.LayoutOrder = isOwn and 2 or 1
		avatar.ZIndex = BASE_Z + 2
		avatar.Parent = row
		Corner(avatar, AVATAR / 2)

		if isAnon then
			local anonIconImg = Instance.new("ImageLabel")
			anonIconImg.BackgroundTransparency = 1
			anonIconImg.ImageTransparency = 1
			anonIconImg.Image = ResolveIcon("user-round")
			anonIconImg.ImageColor3 = Color3.fromRGB(90, 61, 40)
			anonIconImg.Size = UDim2.fromOffset(15, 15)
			anonIconImg.AnchorPoint = Vector2.new(0.5, 0.5)
			anonIconImg.Position = UDim2.fromScale(0.5, 0.5)
			anonIconImg.ZIndex = BASE_Z + 3
			anonIconImg.Parent = avatar
			Tween(anonIconImg, { ImageTransparency = 0 }, 0.16)
		else
			local avatarImg = Instance.new("ImageLabel")
			avatarImg.BackgroundTransparency = 1
			avatarImg.ImageTransparency = 1
			avatarImg.ScaleType = Enum.ScaleType.Crop
			avatarImg.Size = UDim2.fromScale(1, 1)
			avatarImg.ZIndex = BASE_Z + 3
			avatarImg.Parent = avatar
			Corner(avatarImg, AVATAR / 2)
			Tween(avatarImg, { ImageTransparency = 0 }, 0.16)
			task.spawn(function()
				local ok, content = pcall(
					Players.GetUserThumbnailAsync,
					Players,
					msg.UserId,
					Enum.ThumbnailType.HeadShot,
					Enum.ThumbnailSize.Size100x100
				)
				if ok and content and avatarImg.Parent then
					avatarImg.Image = content
				end
			end)
		end

		local H_PAD, V_PAD = 10, 8
		local BUBBLE_MAX_WIDTH = 240

		local MIN_BUBBLE_WIDTH = 64
		local naturalW = MeasureText(text, 13, 10000)
		local bubbleWidth = math.min(naturalW, BUBBLE_MAX_WIDTH - H_PAD * 2) + H_PAD * 2
		bubbleWidth = math.max(bubbleWidth, MIN_BUBBLE_WIDTH)
		if msgScroll.AbsoluteSize.X > 0 then
			bubbleWidth = math.min(bubbleWidth, math.max(160, msgScroll.AbsoluteSize.X - 20))
		end

		local bubble = Instance.new("Frame")
		bubble.Name = "Bubble"
		bubble.BackgroundColor3 = isOwn and NullUI.Theme.Accent or Color3.new(1, 1, 1)
		bubble.BackgroundTransparency = 1
		bubble.BorderSizePixel = 0
		bubble.ClipsDescendants = true
		bubble.AutomaticSize = Enum.AutomaticSize.Y
		bubble.Size = UDim2.fromOffset(bubbleWidth, 0)
		bubble.LayoutOrder = isOwn and 1 or 2
		bubble.ZIndex = BASE_Z + 2
		bubble.Parent = row
		Corner(bubble, 12)
		local bubbleStroke = Stroke(bubble, Color3.new(1, 1, 1), 1, 1)

		local bubblePad = Instance.new("UIPadding")
		bubblePad.PaddingTop = UDim.new(0, V_PAD)
		bubblePad.PaddingBottom = UDim.new(0, V_PAD)
		bubblePad.PaddingLeft = UDim.new(0, H_PAD)
		bubblePad.PaddingRight = UDim.new(0, H_PAD)
		bubblePad.Parent = bubble

		local bubbleLayout = Instance.new("UIListLayout")
		bubbleLayout.SortOrder = Enum.SortOrder.LayoutOrder
		bubbleLayout.Parent = bubble

		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.FontFace = NullUI.Theme.FontRegular
		label.Text = text
		label.TextColor3 = NullUI.Theme.Text
		label.TextTransparency = 1
		label.TextSize = 13
		label.TextWrapped = true
		label.TextXAlignment = Enum.TextXAlignment.Left
		label.TextYAlignment = Enum.TextYAlignment.Top
		label.LineHeight = 1.3
		label.AutomaticSize = Enum.AutomaticSize.Y
		label.Size = UDim2.new(1, 0, 0, 16)
		label.LayoutOrder = 1
		label.ZIndex = BASE_Z + 3
		label.Parent = bubble

		if msg.CreatedAt then
			local timeLbl = Instance.new("TextLabel")
			timeLbl.BackgroundTransparency = 1
			timeLbl.FontFace = NullUI.Theme.FontRegular
			timeLbl.Text = os.date("%H:%M", math.floor(msg.CreatedAt / 1000))
			timeLbl.TextColor3 = isOwn and Color3.new(1, 1, 1) or NullUI.Theme.TextDim
			timeLbl.TextTransparency = isOwn and 0.5 or 0.4
			timeLbl.TextSize = 10
			timeLbl.TextXAlignment = Enum.TextXAlignment.Left
			timeLbl.AutomaticSize = Enum.AutomaticSize.Y
			timeLbl.Size = UDim2.new(1, 0, 0, 12)
			timeLbl.LayoutOrder = 2
			timeLbl.ZIndex = BASE_Z + 3

			timeLbl.Visible = showTimestamps
			timeLbl.Parent = bubble
			table.insert(timestampLabels, timeLbl)
		end

		if not isOwn and msg.Id and service then
			local reportBtn = Instance.new("TextButton")
			reportBtn.Text = ""
			reportBtn.AutoButtonColor = false
			reportBtn.BackgroundColor3 = Color3.new(1, 1, 1)
			reportBtn.BackgroundTransparency = 1
			reportBtn.BorderSizePixel = 0
			reportBtn.Size = UDim2.fromOffset(20, 20)
			reportBtn.LayoutOrder = 3
			reportBtn.ZIndex = BASE_Z + 2
			reportBtn.Parent = row
			Corner(reportBtn, 6)

			local reportIcon = Instance.new("ImageLabel")
			reportIcon.BackgroundTransparency = 1
			reportIcon.ImageTransparency = 1
			reportIcon.Image = ResolveIcon("flag")
			reportIcon.ImageColor3 = NullUI.Theme.TextDim
			reportIcon.Size = UDim2.fromOffset(11, 11)
			reportIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			reportIcon.Position = UDim2.fromScale(0.5, 0.5)
			reportIcon.ZIndex = BASE_Z + 3
			reportIcon.Parent = reportBtn

			jan:Add(row.MouseEnter:Connect(function()
				Tween(reportIcon, { ImageTransparency = 0.3 }, 0.12)
			end))
			jan:Add(row.MouseLeave:Connect(function()
				Tween(reportIcon, { ImageTransparency = 1 }, 0.12)
			end))
			jan:Add(reportBtn.MouseEnter:Connect(function()
				Tween(reportBtn, { BackgroundTransparency = 0.88 }, 0.1)
				Tween(reportIcon, { ImageColor3 = NullUI.Theme.Danger, ImageTransparency = 0 }, 0.1)
			end))
			jan:Add(reportBtn.MouseLeave:Connect(function()
				Tween(reportBtn, { BackgroundTransparency = 1 }, 0.1)
				Tween(reportIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.1)
			end))
			jan:Add(reportBtn.MouseButton1Click:Connect(function()
				NullUI:Confirm({
					Title = "Report this message?",
					Text  = "Hides it for everyone once enough people report it.",
					ConfirmText = "Report",
					CancelText  = "Cancel",
					Danger = true,
					Window = self,
					Callback = function(confirmed)
						if not confirmed then return end
						local ok, err = service:ReportChatMessage(msg.Id)
						NullUI:Notify({
							Title = ok and "Reported" or "Could not report",
							Text  = ok and "Thanks -- our filters will take it from here." or tostring(err),
							Type  = ok and "success" or "error",
							Duration = 3,
						})
					end,
				})
			end))
		end

		local avatarFinalTransparency = isOwn and 0.85 or 0.82
		local bubbleFinalTransparency = isOwn and 0.72 or 0.9
		local strokeFinalTransparency = isOwn and 0.8 or 0.9
		Tween(avatar, { BackgroundTransparency = avatarFinalTransparency }, 0.16)
		Tween(bubble, { BackgroundTransparency = bubbleFinalTransparency }, 0.16)
		Tween(bubbleStroke, { Transparency = strokeFinalTransparency }, 0.16)
		Tween(label, { TextTransparency = 0 }, 0.16)
		Tween(rowScale, { Scale = 1 }, 0.22, Enum.EasingStyle.Back, Enum.EasingDirection.Out)

		scrollToBottom()
		table.insert(transcript, (isOwn and "You" or "Someone") .. ": " .. text)
	end

	jan:Add(copyBtn.MouseButton1Click:Connect(function()
		local setclipboard = hasFn("setclipboard")
		if not setclipboard or #transcript == 0 then return end
		pcall(setclipboard, table.concat(transcript, "\n"))
		Tween(copyIcon, { ImageColor3 = Color3.fromRGB(120, 220, 140) }, 0.1)
		task.delay(0.4, function()
			if copyIcon.Parent then
				Tween(copyIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.15)
			end
		end)
	end))

	local seenIds = { [0] = true }
	local lastSeenId = 0

	local function trySend()
		local text = inputBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
		if text == "" or not service then return end
		inputBox.Text = ""
		local sendUserId = anonymousMode and 0 or LocalPlayer.UserId
		task.spawn(function()
			local result, err = service:SendChatMessage(sendUserId, text)
			if not result then
				NullUI:Notify({ Title = "Chat", Text = tostring(err), Type = "error", Duration = 3 })
				return
			end
			seenIds[result.Id] = true
			if result.Id > lastSeenId then lastSeenId = result.Id end
			addBubble({ UserId = sendUserId, Text = text, CreatedAt = os.time() * 1000 }, true)
		end)
	end

	jan:Add(sendBtn.MouseButton1Click:Connect(trySend))
	jan:Add(inputBox.FocusLost:Connect(function(enterPressed)
		if enterPressed then trySend() end
	end))
	jan:Add(anonBtn.MouseButton1Click:Connect(function()
		anonymousMode = not anonymousMode
		anonIcon.Image = ResolveIcon(anonymousMode and "eye-off" or "eye")
		NullUI:Notify({
			Title = "Chat",
			Text  = anonymousMode
				and "Anonymous mode on -- new messages won't reveal your avatar."
				or "Anonymous mode off -- new messages show your avatar.",
			Type  = "info",
			Duration = 3,
		})
	end))
	jan:Add(clearBtn.MouseButton1Click:Connect(function()

		for _, child in ipairs(msgScroll:GetChildren()) do
			if child.Name == "ChatRow" then child:Destroy() end
		end
		table.clear(transcript)
		table.clear(timestampLabels)
	end))
	jan:Add(closeBtn.MouseButton1Click:Connect(function()
		if self._currentTab == tabObj then
			if self._tabs[1] and self._tabs[1] ~= tabObj then self._tabs[1]._select() end
		end
	end))

	local settingsPopup
	local function closeSettingsPopup()
		if settingsPopup then
			settingsPopup:Destroy()
			settingsPopup = nil
		end
	end

	local function openSettingsPopup()
		if settingsPopup then closeSettingsPopup(); return end

		local popup = Instance.new("Frame")
		popup.Name = "ChatSettingsPopup"
		popup.BackgroundColor3 = NullUI.Theme.Surface
		popup.BackgroundTransparency = 0.05
		popup.BorderSizePixel = 0
		popup.AnchorPoint = Vector2.new(1, 0)
		popup.Position = UDim2.new(1, 0, 0, HEADER_H + 4)
		popup.Size = UDim2.new(0, 190, 0, 0)
		popup.AutomaticSize = Enum.AutomaticSize.Y
		popup.ClipsDescendants = true
		popup.ZIndex = BASE_Z + 10
		popup.Parent = panel
		Corner(popup, 10)
		local popupStroke = Stroke(popup, Color3.new(1, 1, 1), 1, 0.88)

		local popupPad = Instance.new("UIPadding")
		popupPad.PaddingTop = UDim.new(0, 10)
		popupPad.PaddingBottom = UDim.new(0, 10)
		popupPad.PaddingLeft = UDim.new(0, 12)
		popupPad.PaddingRight = UDim.new(0, 12)
		popupPad.Parent = popup

		local popupLayout = Instance.new("UIListLayout")
		popupLayout.Padding = UDim.new(0, 8)
		popupLayout.SortOrder = Enum.SortOrder.LayoutOrder
		popupLayout.Parent = popup

		local function toggleRow(order, label, getValue, onToggle)
			local row = Instance.new("Frame")
			row.BackgroundTransparency = 1
			row.Size = UDim2.new(1, 0, 0, 20)
			row.LayoutOrder = order
			row.ZIndex = BASE_Z + 11
			row.Parent = popup

			local lbl = Instance.new("TextLabel")
			lbl.BackgroundTransparency = 1
			lbl.FontFace = NullUI.Theme.FontRegular
			lbl.Text = label
			lbl.TextColor3 = NullUI.Theme.Text
			lbl.TextSize = 12
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.Size = UDim2.new(1, -30, 1, 0)
			lbl.ZIndex = BASE_Z + 12
			lbl.Parent = row

			local check = Instance.new("TextButton")
			check.Text = ""
			check.AutoButtonColor = false
			check.BackgroundColor3 = Color3.new(1, 1, 1)
			check.BackgroundTransparency = getValue() and 0.7 or 0.92
			check.BorderSizePixel = 0
			check.AnchorPoint = Vector2.new(1, 0.5)
			check.Position = UDim2.new(1, 0, 0.5, 0)
			check.Size = UDim2.fromOffset(20, 20)
			check.ZIndex = BASE_Z + 12
			check.Parent = row
			Corner(check, 6)

			local checkIcon = Instance.new("ImageLabel")
			checkIcon.BackgroundTransparency = 1
			checkIcon.Image = ResolveIcon("check")
			checkIcon.ImageColor3 = NullUI.Theme.Accent
			checkIcon.ImageTransparency = getValue() and 0 or 1
			checkIcon.Size = UDim2.fromOffset(11, 11)
			checkIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			checkIcon.Position = UDim2.fromScale(0.5, 0.5)
			checkIcon.ZIndex = BASE_Z + 13
			checkIcon.Parent = check

			jan:Add(check.MouseButton1Click:Connect(function()
				local newValue = onToggle()
				Tween(check, { BackgroundTransparency = newValue and 0.7 or 0.92 }, 0.12)
				Tween(checkIcon, { ImageTransparency = newValue and 0 or 1 }, 0.12)
			end))
		end

		toggleRow(1, "Show timestamps", function() return showTimestamps end, function()
			showTimestamps = not showTimestamps
			for _, lbl in ipairs(timestampLabels) do
				if lbl.Parent then lbl.Visible = showTimestamps end
			end
			return showTimestamps
		end)
		toggleRow(2, "Sound on new message", function() return notifySound end, function()
			notifySound = not notifySound
			return notifySound
		end)
		toggleRow(3, "Fast updates (1s)", function() return pollInterval <= 1 end, function()
			pollInterval = (pollInterval <= 1) and (opts.PollInterval or 2.5) or 1
			return pollInterval <= 1
		end)

		settingsPopup = popup
	end

	jan:Add(settingsBtn.MouseButton1Click:Connect(function()
		if settingsPopup then closeSettingsPopup() else openSettingsPopup() end
	end))

	local notifySoundInstance = Instance.new("Sound")
	notifySoundInstance.SoundId = "rbxasset://sounds/electronicpingshort.wav"
	notifySoundInstance.Volume = 0.5
	notifySoundInstance.Parent = panel

	if service then
		task.spawn(function()
			local backlog = service:PollChatMessages(0)
			if backlog then
				local historyLimit = opts.HistoryLimit or 3
				local startIdx = math.max(1, #backlog - historyLimit + 1)
				for i = startIdx, #backlog do
					local m = backlog[i]
					if not seenIds[m.Id] then
						seenIds[m.Id] = true
						addBubble(m, m.UserId == LocalPlayer.UserId)
					end
					if m.Id > lastSeenId then lastSeenId = m.Id end
				end
			end
			while panel and panel.Parent do
				task.wait(pollInterval)
				local newMsgs = service:PollChatMessages(lastSeenId)
				if newMsgs then
					for _, m in ipairs(newMsgs) do
						if not seenIds[m.Id] then
							seenIds[m.Id] = true
							local isOwn = m.UserId == LocalPlayer.UserId
							addBubble(m, isOwn)

							if notifySound and not isOwn and notifySoundInstance.Parent then
								notifySoundInstance:Play()
							end
						end
						if m.Id > lastSeenId then lastSeenId = m.Id end
					end
				end
			end
		end)
	end

	local lastRealTab = nil
	local function openPanel()
		if self._currentTab == tabObj then return end
		if self._currentTab and not self._currentTab.Hidden then
			lastRealTab = self._currentTab
		end
		tabObj._select()
	end
	local function closePanel()
		if self._currentTab ~= tabObj then return end
		if lastRealTab and not lastRealTab.Hidden then
			lastRealTab._select()
		elseif self._tabs[1] and self._tabs[1] ~= tabObj then
			self._tabs[1]._select()
		end
	end

	return {
		Instance = panel,
		Tab = tabObj,
		Open = openPanel,
		Close = closePanel,
		Toggle = function()
			if self._currentTab == tabObj then closePanel() else openPanel() end
		end,
		IsOpen = function() return self._currentTab == tabObj end,
		Destroy = function() panel:Destroy() end,
	}
end

local TRANSITION_EXIT  = 0.18
local TRANSITION_GAP   = 0.08
local TRANSITION_ENTER = 0.32

function Window:AddTab(nameOrOpts)
	local opts = type(nameOrOpts) == "table" and nameOrOpts or { Name = nameOrOpts }
	local name = opts.Name or opts.Title or "Tab"
	local iconAsset = opts.Icon and ResolveIcon(opts.Icon) or nil
	local hasIcon = iconAsset ~= nil and iconAsset ~= ""
	local jan = self._janitor

	local hidden = opts.Hidden == true

	local tabButton = Instance.new("TextButton")
	tabButton.Name = name
	tabButton.Text = ""
	tabButton.AutoButtonColor = false
	tabButton.BackgroundColor3 = Color3.new(1, 1, 1)
	tabButton.BackgroundTransparency = 1
	tabButton.BorderSizePixel = 0
	tabButton.Size = UDim2.new(1, 0, 0, 34)
	tabButton.ZIndex = Z.Content
	if not hidden then
		tabButton.Parent = self._tabBar
	end
	Corner(tabButton, 10)

	local isPrivate = opts.Password ~= nil and opts.Password ~= ""
	local remembered = isPrivate and IsPrivateTabRemembered(name)
	local unlocked = not isPrivate or remembered
	local glowColor = opts.GlowColor or NullUI.Theme.Accent
	local glowStroke, lockBadge, glowPulse

	if isPrivate then
		glowStroke = Stroke(tabButton, glowColor, 1, remembered and 0.9 or 0.82)

		if not remembered then
			glowPulse = TweenService:Create(
				glowStroke,
				TweenInfo.new(1.6, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true),
				{ Transparency = 0.94 }
			)
			glowPulse:Play()
		end
	end

	if isPrivate and not remembered then
		lockBadge = Instance.new("Frame")
		lockBadge.Name = "LockBadge"
		lockBadge.BackgroundColor3 = NullUI.Theme.Background
		lockBadge.BackgroundTransparency = 0
		lockBadge.BorderSizePixel = 0
		lockBadge.Size = UDim2.fromOffset(13, 13)
		lockBadge.AnchorPoint = Vector2.new(1, 0)
		lockBadge.Position = UDim2.new(1, -2, 0, -3)
		lockBadge.ZIndex = Z.Content + 3
		lockBadge.Parent = tabButton
		Corner(lockBadge, 7)
		Stroke(lockBadge, glowColor, 1, 0.7)

		local lockIcon = Instance.new("ImageLabel")
		lockIcon.BackgroundTransparency = 1
		lockIcon.Image = ResolveIcon("lock")
		lockIcon.ImageColor3 = glowColor
		lockIcon.Size = UDim2.fromOffset(7, 7)
		lockIcon.AnchorPoint = Vector2.new(0.5, 0.5)
		lockIcon.Position = UDim2.fromScale(0.5, 0.5)
		lockIcon.ZIndex = Z.Content + 4
		lockIcon.Parent = lockBadge
	end

	local row = Instance.new("Frame")
	row.Name = "Row"
	row.BackgroundTransparency = 1
	row.Size = UDim2.fromScale(1, 1)
	row.ZIndex = Z.Content
	row.Parent = tabButton

	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingLeft = UDim.new(0, 12)
	rowPad.PaddingRight = UDim.new(0, 12)
	rowPad.Parent = row

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 10)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = row

	local iconLabel
	if hasIcon then
		iconLabel = Instance.new("ImageLabel")
		iconLabel.Name = "Icon"
		iconLabel.BackgroundTransparency = 1
		iconLabel.Image = iconAsset
		iconLabel.ImageColor3 = NullUI.Theme.TextDim
		iconLabel.Size = UDim2.fromOffset(16, 16)
		iconLabel.LayoutOrder = 1
		iconLabel.ZIndex = Z.Content + 1
		iconLabel.Parent = row
	end

	local textLabel = Instance.new("TextLabel")
	textLabel.Name = "Label"
	textLabel.BackgroundTransparency = 1
	textLabel.FontFace = NullUI.Theme.Font
	textLabel.Text = name
	textLabel.TextColor3 = NullUI.Theme.TextDim
	textLabel.TextSize = 14
	textLabel.TextXAlignment = Enum.TextXAlignment.Left
	textLabel.TextTruncate = Enum.TextTruncate.AtEnd
	textLabel.Size = UDim2.new(1, hasIcon and -26 or 0, 1, 0)
	textLabel.LayoutOrder = 2
	textLabel.ZIndex = Z.Content + 1
	textLabel.Parent = row

	local pageGroup = Instance.new("CanvasGroup")
	pageGroup.Name = name .. "Group"
	pageGroup.BackgroundTransparency = 1
	pageGroup.Size = UDim2.fromScale(1, 1)
	pageGroup.GroupTransparency = 0
	pageGroup.Visible = false
	pageGroup.ZIndex = Z.Content
	pageGroup.Parent = self._content

	local page = Instance.new("ScrollingFrame")
	page.Name = name .. "Page"
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.Size = UDim2.fromScale(1, 1)
	page.ScrollingDirection = Enum.ScrollingDirection.Y
	page.ScrollBarThickness = 0
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.CanvasSize = UDim2.new(0, 0, 0, 0)
	page.ZIndex = Z.Content
	page.Parent = pageGroup

	local pagePad = Instance.new("UIPadding")
	pagePad.Name = "PagePadding"
	pagePad.PaddingRight = UDim.new(0, 12)
	pagePad.PaddingBottom = UDim.new(0, 6)
	pagePad.Parent = page

	local pageLayout = Instance.new("UIListLayout")
	pageLayout.Name = "PageLayout"
	pageLayout.Padding = UDim.new(0, 8)
	pageLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pageLayout.Parent = page

	AddScrollbar(page)
	AddContentScrollThumb(page, pageLayout, pageGroup, jan)
	AddEmptyState(page, pageGroup, jan)

	local tabObj = setmetatable({
		Name      = name,
		_page     = page,
		_group    = pageGroup,
		_button   = tabButton,
		_icon     = iconLabel,
		_label    = textLabel,
		_window   = self,
		_janitor  = jan,
		_password = opts.Password,
	}, Tab)

	local myIndex = #self._tabs + 1

	local function indicatorY()
		return (tabButton.AbsolutePosition.Y - self._tabBar.AbsolutePosition.Y) / GetUIScale()
	end

	local function selectTab()
		if self._currentTab == tabObj then return end

		self._tabSwitchToken = (self._tabSwitchToken or 0) + 1
		local myToken = self._tabSwitchToken

		local direction = 0
		if self._currentIndex then
			direction = (myIndex > self._currentIndex) and 1 or -1
		end
		self._currentIndex = myIndex

		local previousTab = self._currentTab
		self._currentTab = tabObj
		for _, fn in ipairs(self._tabChangeListeners) do
			task.spawn(fn, tabObj)
		end

		for _, t in pairs(self._tabs) do
			local isSelected = (t == tabObj)
			Tween(t._label, { TextColor3 = isSelected and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.22)
			if t._icon then
				Tween(t._icon, { ImageColor3 = isSelected and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.22)
			end
			if not isSelected then
				Tween(t._button, { BackgroundTransparency = 1 }, 0.15)
			end
		end

		if hidden then
			Tween(self._tabIndicator, { BackgroundTransparency = 1 }, 0.15)
		else
			Tween(self._tabIndicator, {
				Position = UDim2.new(0, 0, 0, indicatorY()),
				BackgroundTransparency = 0.88,
			}, 0.38, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		end

		for _, t in pairs(self._tabs) do
			if t ~= tabObj and t ~= previousTab and t._group.Visible then
				t._group.Visible = false
			end
		end

		local function playEnter()
			if self._tabSwitchToken ~= myToken then return end
			pageGroup.Visible = true
			pageGroup.GroupTransparency = 1
			pageGroup.Position = UDim2.fromOffset(direction * 20, 0)
			Tween(pageGroup, {
				GroupTransparency = 0,
				Position = UDim2.fromOffset(0, 0),
			}, TRANSITION_ENTER, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		end

		if previousTab and previousTab._group.Visible then
			local g = previousTab._group
			Tween(g, {
				GroupTransparency = 1,
				Position = UDim2.fromOffset(-direction * 20, 0),
			}, TRANSITION_EXIT, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			task.delay(TRANSITION_EXIT, function()
				if g then g.Visible = false end
				task.delay(TRANSITION_GAP, playEnter)
			end)
		else
			playEnter()
		end
	end

	local promptOpen = false
	local function guardedSelect()
		if isPrivate and not unlocked then
			if promptOpen then return end
			promptOpen = true
			self:_PromptTabPassword(tabObj, function(success, remember)
				promptOpen = false
				if not success then return end
				SetPrivateTabRemembered(tabObj.Name, remember == true)
				unlocked = true
				tabObj.Unlocked = true
				if glowPulse then glowPulse:Cancel() end
				if glowStroke then Tween(glowStroke, { Transparency = 0.9 }, 0.4) end
				if lockBadge then
					Tween(lockBadge, { BackgroundTransparency = 1 }, 0.25)
					task.delay(0.25, function()
						if lockBadge then lockBadge:Destroy(); lockBadge = nil end
					end)
				end
				selectTab()
			end)
			return
		end
		selectTab()
	end

	tabObj._select = guardedSelect
	tabObj.IsPrivate = isPrivate
	tabObj.Unlocked = unlocked
	tabObj.Hidden = hidden

	if not hidden then
		jan:Add(tabButton:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
			if self._currentTab == tabObj then
				self._tabIndicator.Position = UDim2.new(0, 0, 0, indicatorY())
			end
		end))

		jan:Add(tabButton.MouseButton1Click:Connect(guardedSelect))

		jan:Add(tabButton.MouseEnter:Connect(function()
			if self._currentTab ~= tabObj then
				Tween(tabButton, { BackgroundTransparency = 0.95 }, 0.15)
			end
		end))
		jan:Add(tabButton.MouseLeave:Connect(function()
			if self._currentTab ~= tabObj then
				Tween(tabButton, { BackgroundTransparency = 1 }, 0.15)
			end
		end))
	end

	table.insert(self._tabs, tabObj)
	if not hidden then

		self._visibleTabCount = (self._visibleTabCount or 0) + 1
		if self._visibleTabCount == 1 then
			guardedSelect()
		end
		if self._defaultTabName and name == self._defaultTabName then
			guardedSelect()
		end
	end

	return tabObj
end

function Window:AddPrivateTab(opts)
	opts = type(opts) == "table" and opts or { Name = opts }
	assert(opts.Password and opts.Password ~= "", "AddPrivateTab requires opts.Password")
	return self:AddTab(opts)
end

function Window:_PromptTabPassword(tabObj, callback)
	local root = NullUI._Root
	local jan = Janitor.new()
	local closed = false
	local settled = false

	local backdrop = Instance.new("TextButton")
	backdrop.Name = "TabPasswordBackdrop"
	backdrop.Text = ""
	backdrop.AutoButtonColor = false
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.ZIndex = Z.Modal
	backdrop.Parent = root

	local dialog = Instance.new("Frame")
	dialog.Name = "TabPasswordDialog"
	dialog.AnchorPoint = Vector2.new(0.5, 0.5)
	do
		local cx, cy = ComputeDialogCenter(self._gui)
		local s = GetUIScale()
		dialog.Position = UDim2.fromOffset(math.round(cx / s), math.round(cy / s))
	end
	dialog.BackgroundColor3 = NullUI.Theme.Background
	dialog.BackgroundTransparency = 1
	dialog.BorderSizePixel = 0
	dialog.ClipsDescendants = true
	dialog.AutomaticSize = Enum.AutomaticSize.Y
	dialog.Size = UDim2.new(0, 300, 0, 0)
	dialog.ZIndex = Z.ModalTop
	dialog.Parent = backdrop
	Corner(dialog, 14)
	local dialogStroke = Stroke(dialog, Color3.new(1, 1, 1), 1, 0.9)

	local scale = Instance.new("UIScale")
	scale.Scale = 0.94
	scale.Parent = dialog

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 18)
	pad.PaddingBottom = UDim.new(0, 18)
	pad.PaddingLeft = UDim.new(0, 18)
	pad.PaddingRight = UDim.new(0, 18)
	pad.Parent = dialog

	local dialogLayout = Instance.new("UIListLayout")
	dialogLayout.Padding = UDim.new(0, 8)
	dialogLayout.SortOrder = Enum.SortOrder.LayoutOrder
	dialogLayout.Parent = dialog

	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 20)
	header.LayoutOrder = 1
	header.ZIndex = Z.ModalTop + 1
	header.Parent = dialog

	local lockIcon = Instance.new("ImageLabel")
	lockIcon.BackgroundTransparency = 1
	lockIcon.Image = ResolveIcon("lock")
	lockIcon.ImageColor3 = NullUI.Theme.TextDim
	lockIcon.Size = UDim2.fromOffset(18, 18)
	lockIcon.Position = UDim2.fromOffset(0, 0)
	lockIcon.ZIndex = Z.ModalTop + 2
	lockIcon.Parent = header

	local title = Instance.new("TextLabel")
	title.BackgroundTransparency = 1
	title.FontFace = NullUI.Theme.Font
	title.Text = "Private Tab"
	title.TextColor3 = NullUI.Theme.Text
	title.TextSize = 16
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.Size = UDim2.new(1, -26, 1, 0)
	title.Position = UDim2.fromOffset(26, 0)
	title.ZIndex = Z.ModalTop + 2
	title.Parent = header

	local subtitle = Instance.new("TextLabel")
	subtitle.BackgroundTransparency = 1
	subtitle.FontFace = NullUI.Theme.FontRegular
	subtitle.Text = ("Enter the password to unlock \"%s\""):format(tabObj.Name or "")
	subtitle.TextColor3 = NullUI.Theme.TextDim
	subtitle.TextSize = 12
	subtitle.TextWrapped = true
	subtitle.TextXAlignment = Enum.TextXAlignment.Left
	subtitle.TextYAlignment = Enum.TextYAlignment.Top
	subtitle.AutomaticSize = Enum.AutomaticSize.Y
	subtitle.Size = UDim2.new(1, 0, 0, 0)
	subtitle.LayoutOrder = 2
	subtitle.ZIndex = Z.ModalTop + 1
	subtitle.Parent = dialog

	local fieldHolder = Instance.new("Frame")
	fieldHolder.BackgroundColor3 = Color3.new(1, 1, 1)
	fieldHolder.BackgroundTransparency = 0.94
	fieldHolder.BorderSizePixel = 0
	fieldHolder.ClipsDescendants = true
	fieldHolder.Size = UDim2.new(1, 0, 0, 36)
	fieldHolder.LayoutOrder = 3
	fieldHolder.ZIndex = Z.ModalTop + 1
	fieldHolder.Parent = dialog
	Corner(fieldHolder, 8)
	local fieldStroke = Stroke(fieldHolder, Color3.new(1, 1, 1), 1, 0.88)

	local box = Instance.new("TextBox")
	box.BackgroundTransparency = 1
	box.FontFace = NullUI.Theme.FontRegular
	box.PlaceholderText = ""
	box.Text = ""
	box.TextColor3 = NullUI.Theme.Text
	box.TextTransparency = 1
	box.TextSize = 14
	box.ClearTextOnFocus = false
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.Position = UDim2.fromOffset(10, 0)
	box.Size = UDim2.new(1, -20, 1, 0)
	box.ZIndex = Z.ModalTop + 2
	box.Parent = fieldHolder

	local maskLabel = Instance.new("TextLabel")
	maskLabel.BackgroundTransparency = 1
	maskLabel.FontFace = NullUI.Theme.FontRegular
	maskLabel.Text = ""
	maskLabel.TextColor3 = NullUI.Theme.Text
	maskLabel.TextSize = 14
	maskLabel.TextXAlignment = Enum.TextXAlignment.Left
	maskLabel.Position = box.Position
	maskLabel.Size = box.Size
	maskLabel.ZIndex = box.ZIndex + 1
	maskLabel.Parent = fieldHolder

	local placeholderLabel = Instance.new("TextLabel")
	placeholderLabel.BackgroundTransparency = 1
	placeholderLabel.FontFace = NullUI.Theme.FontRegular
	placeholderLabel.Text = "Password"
	placeholderLabel.TextColor3 = NullUI.Theme.TextDim
	placeholderLabel.TextSize = 14
	placeholderLabel.TextXAlignment = Enum.TextXAlignment.Left
	placeholderLabel.Position = box.Position
	placeholderLabel.Size = box.Size
	placeholderLabel.ZIndex = box.ZIndex + 1
	placeholderLabel.Parent = fieldHolder

	jan:Add(box:GetPropertyChangedSignal("Text"):Connect(function()
		maskLabel.Text = string.rep("\226\128\162", #box.Text)
		placeholderLabel.Visible = (#box.Text == 0)
	end))

	local rememberRow = Instance.new("Frame")
	rememberRow.BackgroundTransparency = 1
	rememberRow.Size = UDim2.new(1, 0, 0, 18)
	rememberRow.LayoutOrder = 4
	rememberRow.ZIndex = Z.ModalTop + 1
	rememberRow.Parent = dialog

	local remember = IsPrivateTabRemembered(tabObj.Name)

	local rememberSwitch = Instance.new("Frame")
	rememberSwitch.AnchorPoint = Vector2.new(0, 0.5)
	rememberSwitch.Position = UDim2.new(0, 0, 0.5, 0)
	rememberSwitch.Size = UDim2.fromOffset(32, 18)
	rememberSwitch.BackgroundColor3 = remember and Color3.new(1, 1, 1) or Color3.fromRGB(60, 60, 60)
	rememberSwitch.BorderSizePixel = 0
	rememberSwitch.ZIndex = Z.ModalTop + 2
	rememberSwitch.Parent = rememberRow
	Corner(rememberSwitch, 9)

	local rememberLabel = Instance.new("TextLabel")
	rememberLabel.BackgroundTransparency = 1
	rememberLabel.FontFace = NullUI.Theme.FontRegular
	rememberLabel.Text = "Remember me"
	rememberLabel.TextColor3 = NullUI.Theme.TextDim
	rememberLabel.TextSize = 12
	rememberLabel.TextXAlignment = Enum.TextXAlignment.Left
	rememberLabel.AnchorPoint = Vector2.new(0, 0.5)
	rememberLabel.Position = UDim2.new(0, 42, 0.5, 0)
	rememberLabel.Size = UDim2.new(1, -42, 1, 0)
	rememberLabel.ZIndex = Z.ModalTop + 2
	rememberLabel.Parent = rememberRow

	local rememberKnob = Instance.new("Frame")
	rememberKnob.Size = UDim2.fromOffset(14, 14)
	rememberKnob.AnchorPoint = Vector2.new(0, 0.5)
	rememberKnob.Position = remember and UDim2.new(1, -16, 0.5, 0) or UDim2.new(0, 2, 0.5, 0)
	rememberKnob.BackgroundColor3 = remember and Color3.fromRGB(18, 18, 18) or Color3.new(1, 1, 1)
	rememberKnob.BorderSizePixel = 0
	rememberKnob.ZIndex = Z.ModalTop + 3
	rememberKnob.Parent = rememberSwitch
	Corner(rememberKnob, 7)

	local rememberClick = Instance.new("TextButton")
	rememberClick.Text = ""
	rememberClick.AutoButtonColor = false
	rememberClick.BackgroundTransparency = 1
	rememberClick.Size = UDim2.fromScale(1, 1)
	rememberClick.ZIndex = Z.ModalTop + 3
	rememberClick.Parent = rememberRow

	jan:Add(rememberClick.MouseButton1Click:Connect(function()
		remember = not remember
		Tween(rememberSwitch, {
			BackgroundColor3 = remember and Color3.new(1, 1, 1) or Color3.fromRGB(60, 60, 60),
		}, 0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
		Tween(rememberKnob, {
			BackgroundColor3 = remember and Color3.fromRGB(18, 18, 18) or Color3.new(1, 1, 1),
			Position = remember and UDim2.new(1, -16, 0.5, 0) or UDim2.new(0, 2, 0.5, 0),
		}, 0.18, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
	end))

	local buttonsRow = Instance.new("Frame")
	buttonsRow.BackgroundTransparency = 1
	buttonsRow.Size = UDim2.new(1, 0, 0, 34)
	buttonsRow.LayoutOrder = 5
	buttonsRow.ZIndex = Z.ModalTop + 1
	buttonsRow.Parent = dialog

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = buttonsRow

	local function makeButton(text_, order, filled)
		local btn = Instance.new("TextButton")
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = Color3.new(1, 1, 1)
		btn.BackgroundTransparency = filled and 0.82 or 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.new(0.5, -4, 1, 0)
		btn.LayoutOrder = order
		btn.ZIndex = Z.ModalTop + 1
		btn.Parent = buttonsRow
		Corner(btn, 10)
		local btnStroke = Stroke(btn, Color3.new(1, 1, 1), 1, filled and 0.7 or 0.85)

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.FontFace = NullUI.Theme.Font
		lbl.Text = text_
		lbl.TextColor3 = NullUI.Theme.Text
		lbl.TextSize = 13
		lbl.Size = UDim2.fromScale(1, 1)
		lbl.ZIndex = Z.ModalTop + 2
		lbl.Parent = btn

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = math.max((filled and 0.82 or 1) - 0.1, 0) }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = filled and 0.82 or 1 }, 0.12)
		end))

		return btn
	end

	local cancelBtn  = makeButton("Cancel", 1, false)
	local unlockBtn  = makeButton("Unlock", 2, true)

	local function close(success)
		if closed then return end
		closed = true

		Tween(scale, { Scale = 0.94 }, 0.15, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		Tween(dialog, { BackgroundTransparency = 1 }, 0.15)
		Tween(dialogStroke, { Transparency = 1 }, 0.15)
		Tween(backdrop, { BackgroundTransparency = 1 }, 0.15)
		task.delay(0.16, function()
			jan:Destroy()
			backdrop:Destroy()
		end)

		task.spawn(callback, success, remember)
	end

	local function shakeError()
		Tween(fieldStroke, { Color = NullUI.Theme.Danger, Transparency = 0.4 }, 0.12)
		placeholderLabel.Text = "Incorrect password"
		Tween(placeholderLabel, { TextColor3 = NullUI.Theme.Danger }, 0.12)

		local baseX = dialog.Position.X.Offset
		local seq = { 8, -7, 5, -4, 0 }
		local t = 0
		for _, dx in ipairs(seq) do
			t = t + 0.05
			task.delay(t, function()
				if closed then return end
				Tween(dialog, {
					Position = UDim2.fromOffset(baseX + dx, dialog.Position.Y.Offset),
				}, 0.05, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
			end)
		end

		task.delay(1.4, function()
			if closed then return end
			Tween(fieldStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, 0.3)
			Tween(placeholderLabel, { TextColor3 = NullUI.Theme.TextDim }, 0.3)
			task.delay(0.3, function()
				if not closed then placeholderLabel.Text = "Password" end
			end)
		end)
	end

	local function attempt()
		if closed or settled then return end
		if box.Text == tabObj._password then
			settled = true
			close(true)
		else
			shakeError()
			box.Text = ""
		end
	end

	jan:Add(cancelBtn.MouseButton1Click:Connect(function() close(false) end))
	jan:Add(unlockBtn.MouseButton1Click:Connect(attempt))
	jan:Add(backdrop.MouseButton1Click:Connect(function() close(false) end))

	jan:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if closed then return end
		if input.KeyCode == Enum.KeyCode.Return or input.KeyCode == Enum.KeyCode.KeypadEnter then
			attempt()
		elseif input.KeyCode == Enum.KeyCode.Escape and not gameProcessed then
			close(false)
		end
	end))

	Tween(backdrop, { BackgroundTransparency = 0.5 }, 0.18)
	Tween(dialog, { BackgroundTransparency = 0 }, 0.18)
	Tween(dialogStroke, { Transparency = 0.8 }, 0.18)
	Tween(scale, { Scale = 1 }, 0.24, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

	task.defer(function()
		if box.Parent then box:CaptureFocus() end
	end)
end

function Window:SelectTab(nameOrIndex)
	if type(nameOrIndex) == "number" then
		local t = self._tabs[nameOrIndex]
		if t then t._select() end
		return t
	end
	for _, t in ipairs(self._tabs) do
		if t.Name == nameOrIndex then
			t._select()
			return t
		end
	end
	return nil
end

function Window:_RegisterSearchable(tabObj, title, instance)
	if not title or title == "" or not instance then return end
	table.insert(self._searchIndex, { title = title, instance = instance, tabObj = tabObj })
end

local function SearchEntryPath(tabObj)
	if not tabObj then return "" end
	if tabObj._parentTabName then
		return tabObj._parentTabName .. " \226\128\186 " .. tabObj.Name
	end
	return tabObj.Name or ""
end

function Window:_JumpToSearchable(entry)
	local tabObj = entry.tabObj
	local inst = entry.instance
	if not tabObj or not inst or not inst.Parent then return end

	if tabObj._parentTab then
		tabObj._parentTab._select()
		tabObj._parentTab:SelectSubTab(tabObj._subTabIdx)
	elseif tabObj._select then
		tabObj._select()
	end

	task.delay(0.6, function()
		if not inst.Parent then return end
		local page = tabObj._page
		if not page then return end
		local targetY = math.max(
			0,
			(inst.AbsolutePosition.Y - page.AbsolutePosition.Y) + page.CanvasPosition.Y - 40
		)
		page.CanvasPosition = Vector2.new(page.CanvasPosition.X, targetY)

		local baseColor = inst.BackgroundColor3
		local baseBg = inst.BackgroundTransparency

		inst.BackgroundColor3 = NullUI.Theme.Accent
		Tween(inst, { BackgroundTransparency = 0.85 }, 0.3, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

		task.delay(0.5, function()
			if not inst.Parent then return end
			Tween(inst, { BackgroundTransparency = baseBg }, 0.7, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
			task.delay(0.7, function()
				if inst.Parent then inst.BackgroundColor3 = baseColor end
			end)
		end)
	end)
end

function Window:JumpToElement(query)
	query = tostring(query or "")
	if query == "" then return false, "No element name given" end

	local q = query:lower()
	local best, bestScore = nil, 0
	for _, entry in ipairs(self._searchIndex) do
		local title = tostring(entry.title or ""):lower()
		if title == q then
			best, bestScore = entry, math.huge
			break
		elseif title:find(q, 1, true) then
			local score = 1000 - math.abs(#title - #q)
			if score > bestScore then best, bestScore = entry, score end
		end
	end

	if not best then
		return false, "No element found matching '" .. query .. "'"
	end

	self:_JumpToSearchable(best)
	return true, best.title
end

function Window:_OpenSearch()
	local self_ = self
	local root = NullUI._Root
	local panelW = math.min(440, ViewportSize().X / GetUIScale() - 40)
	local HEADER_H = 50
	local MAX_RESULTS_H = 280
	local ROW_H = 40

	local open = true
	local backdrop, panel, scale
	local heartbeatConn, textConn, focusConn
	local lastMatches = {}

	local restY

	local function closeSearch()
		if not open then return end
		open = false
		RegisterPopupClose(closeSearch)
		if heartbeatConn then heartbeatConn:Disconnect(); heartbeatConn = nil end
		if textConn then textConn:Disconnect(); textConn = nil end
		if focusConn then focusConn:Disconnect(); focusConn = nil end

		local b, p = backdrop, panel
		backdrop, panel = nil, nil
		if p then
			Tween(p, { Size = UDim2.new(p.Size.X.Scale, p.Size.X.Offset, 0, 0) }, 0.32,
				Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			Tween(p, { GroupTransparency = 1 }, 0.26, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		end
		if b then Tween(b, { BackgroundTransparency = 1 }, 0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.In) end
		task.delay(0.32, function()
			if b then b:Destroy() end
			if p then p:Destroy() end
		end)
	end

	RegisterPopupOpen(closeSearch)
	backdrop = MakePopupBackdrop(closeSearch)
	backdrop.BackgroundColor3 = Color3.new(0, 0, 0)
	Tween(backdrop, { BackgroundTransparency = 0.4 }, 0.36, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

	panel = Instance.new("CanvasGroup")
	panel.Name = "SearchPalette"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	do
		local cx, cy = ComputeDialogCenter(self_._gui)
		local s = GetUIScale()
		local px, py = math.round(cx / s), math.round(cy / s)
		restY = py
		panel.Position = UDim2.fromOffset(px, py - 18)
	end
	panel.Size = UDim2.new(0, panelW, 0, HEADER_H)
	panel.BackgroundColor3 = NullUI.Theme.Background
	panel.BackgroundTransparency = 0.05
	panel.GroupTransparency = 1
	panel.BorderSizePixel = 0
	panel.ClipsDescendants = true
	panel.ZIndex = Z.Modal
	panel.Parent = root
	Corner(panel, 14)
	Stroke(panel, Color3.new(1, 1, 1), 1, 0.8)
	GlassLayer(panel, 14, 0.985)

	scale = Instance.new("UIScale")
	scale.Scale = 0.94
	scale.Parent = panel

	local searchIcon = Instance.new("ImageLabel")
	searchIcon.BackgroundTransparency = 1
	searchIcon.Image = ResolveIcon("search")
	searchIcon.ImageColor3 = NullUI.Theme.TextDim
	searchIcon.Size = UDim2.fromOffset(16, 16)
	searchIcon.AnchorPoint = Vector2.new(0, 0.5)
	searchIcon.Position = UDim2.new(0, 16, 0, HEADER_H / 2)
	searchIcon.ZIndex = Z.Modal + 2
	searchIcon.Parent = panel

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseButton"
	closeBtn.Text = ""
	closeBtn.AutoButtonColor = false
	closeBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	closeBtn.BackgroundTransparency = 1
	closeBtn.BorderSizePixel = 0
	closeBtn.AnchorPoint = Vector2.new(1, 0.5)
	closeBtn.Size = UDim2.fromOffset(24, 24)
	closeBtn.Position = UDim2.new(1, -10, 0, HEADER_H / 2)
	closeBtn.ZIndex = Z.Modal + 2
	closeBtn.Parent = panel
	Corner(closeBtn, 7)

	local closeIcon = Instance.new("ImageLabel")
	closeIcon.BackgroundTransparency = 1
	closeIcon.Image = ResolveIcon("x")
	closeIcon.ImageColor3 = NullUI.Theme.TextDim
	closeIcon.Size = UDim2.fromOffset(12, 12)
	closeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	closeIcon.Position = UDim2.fromScale(0.5, 0.5)
	closeIcon.ZIndex = Z.Modal + 3
	closeIcon.Parent = closeBtn

	closeBtn.MouseEnter:Connect(function()
		Tween(closeBtn, { BackgroundTransparency = 0.9 }, 0.12)
		Tween(closeIcon, { ImageColor3 = NullUI.Theme.Text }, 0.12)
	end)
	closeBtn.MouseLeave:Connect(function()
		Tween(closeBtn, { BackgroundTransparency = 1 }, 0.12)
		Tween(closeIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
	end)
	closeBtn.MouseButton1Click:Connect(closeSearch)

	local box = Instance.new("TextBox")
	box.Name = "SearchBox"
	box.BackgroundTransparency = 1
	box.FontFace = NullUI.Theme.FontRegular
	box.PlaceholderText = "Search everything..."
	box.Text = ""
	box.TextColor3 = NullUI.Theme.Text
	box.PlaceholderColor3 = NullUI.Theme.TextDim
	box.TextSize = 15
	box.ClearTextOnFocus = false
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.Position = UDim2.new(0, 40, 0, 0)
	box.Size = UDim2.new(1, -78, 0, HEADER_H)
	box.ZIndex = Z.Modal + 2
	box.Parent = panel

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.92
	divider.BorderSizePixel = 0
	divider.Position = UDim2.new(0, 0, 0, HEADER_H)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Visible = false
	divider.ZIndex = Z.Modal + 1
	divider.Parent = panel

	local resultsHolder = Instance.new("ScrollingFrame")
	resultsHolder.Name = "Results"
	resultsHolder.BackgroundTransparency = 1
	resultsHolder.BorderSizePixel = 0
	resultsHolder.Position = UDim2.new(0, 0, 0, HEADER_H + 1)
	resultsHolder.Size = UDim2.new(1, 0, 0, 0)
	resultsHolder.Visible = false
	resultsHolder.ScrollingDirection = Enum.ScrollingDirection.Y
	resultsHolder.ScrollBarThickness = 0
	resultsHolder.AutomaticCanvasSize = Enum.AutomaticSize.Y
	resultsHolder.CanvasSize = UDim2.new(0, 0, 0, 0)
	resultsHolder.ZIndex = Z.Modal + 1
	resultsHolder.Parent = panel

	local resultsPad = Instance.new("UIPadding")
	resultsPad.PaddingTop = UDim.new(0, 6)
	resultsPad.PaddingBottom = UDim.new(0, 6)
	resultsPad.PaddingLeft = UDim.new(0, 6)
	resultsPad.PaddingRight = UDim.new(0, 6)
	resultsPad.Parent = resultsHolder

	local resultsLayout = Instance.new("UIListLayout")
	resultsLayout.Padding = UDim.new(0, 2)
	resultsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	resultsLayout.Parent = resultsHolder

	AddScrollbar(resultsHolder)
	AddContentScrollThumb(resultsHolder, resultsLayout, panel, {
		Add = function(_, conn) heartbeatConn = conn end,
	})

	local emptyLabel = Instance.new("TextLabel")
	emptyLabel.BackgroundTransparency = 1
	emptyLabel.FontFace = NullUI.Theme.FontRegular
	emptyLabel.Text = "No results"
	emptyLabel.TextColor3 = NullUI.Theme.TextDim
	emptyLabel.TextSize = 13
	emptyLabel.Visible = false
	emptyLabel.Position = UDim2.new(0, 0, 0, HEADER_H + 9)
	emptyLabel.Size = UDim2.new(1, 0, 0, 26)
	emptyLabel.ZIndex = Z.Modal + 1
	emptyLabel.Parent = panel

	local function activate(entry)
		closeSearch()
		self_:_JumpToSearchable(entry)
	end

	local function rebuild(query)
		for _, child in ipairs(resultsHolder:GetChildren()) do
			if child:IsA("TextButton") then child:Destroy() end
		end

		local q = query:lower():match("^%s*(.-)%s*$")
		local matches = {}
		for _, entry in ipairs(self_._searchIndex) do
			if entry.instance and entry.instance.Parent then
				if q == "" or entry.title:lower():find(q, 1, true) then
					table.insert(matches, entry)
					if #matches >= 15 then break end
				end
			end
		end
		lastMatches = matches

		local showEmpty = (#matches == 0 and q ~= "")
		emptyLabel.Visible = showEmpty
		resultsHolder.Visible = (#matches > 0)
		divider.Visible = (#matches > 0) or showEmpty

		for i, entry in ipairs(matches) do
			local row = Instance.new("TextButton")
			row.Text = ""
			row.AutoButtonColor = false
			row.BackgroundColor3 = Color3.new(1, 1, 1)
			row.BackgroundTransparency = 1
			row.BorderSizePixel = 0
			row.Size = UDim2.new(1, 0, 0, ROW_H)
			row.LayoutOrder = i
			row.ZIndex = Z.Modal + 2
			row.Parent = resultsHolder
			Corner(row, 8)

			local titleLbl = Instance.new("TextLabel")
			titleLbl.BackgroundTransparency = 1
			titleLbl.FontFace = NullUI.Theme.Font
			titleLbl.Text = entry.title
			titleLbl.TextColor3 = NullUI.Theme.Text
			titleLbl.TextSize = 13
			titleLbl.TextXAlignment = Enum.TextXAlignment.Left
			titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
			titleLbl.Position = UDim2.fromOffset(12, 5)
			titleLbl.Size = UDim2.new(1, -24, 0, 16)
			titleLbl.ZIndex = Z.Modal + 3
			titleLbl.Parent = row

			local pathLbl = Instance.new("TextLabel")
			pathLbl.BackgroundTransparency = 1
			pathLbl.FontFace = NullUI.Theme.FontRegular
			pathLbl.Text = SearchEntryPath(entry.tabObj)
			pathLbl.TextColor3 = NullUI.Theme.TextDim
			pathLbl.TextSize = 11
			pathLbl.TextXAlignment = Enum.TextXAlignment.Left
			pathLbl.TextTruncate = Enum.TextTruncate.AtEnd
			pathLbl.Position = UDim2.fromOffset(12, 21)
			pathLbl.Size = UDim2.new(1, -24, 0, 12)
			pathLbl.ZIndex = Z.Modal + 3
			pathLbl.Parent = row

			row.MouseEnter:Connect(function()
				Tween(row, { BackgroundTransparency = 0.92 }, 0.1)
			end)
			row.MouseLeave:Connect(function()
				Tween(row, { BackgroundTransparency = 1 }, 0.1)
			end)
			row.MouseButton1Click:Connect(function()
				activate(entry)
			end)
		end

		local resultsH = math.min(#matches * (ROW_H + 2), MAX_RESULTS_H)

		local extraH = 0
		if resultsH > 0 then
			extraH = resultsH + 1
		elseif showEmpty then
			extraH = 36
		end

		Tween(resultsHolder, { Size = UDim2.new(1, 0, 0, resultsH) }, 0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
		Tween(panel, { Size = UDim2.new(0, panelW, 0, HEADER_H + extraH) }, 0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.InOut)
	end

	local rebuildToken = 0
	textConn = box:GetPropertyChangedSignal("Text"):Connect(function()
		rebuildToken = rebuildToken + 1
		local myToken = rebuildToken
		local text = box.Text
		task.delay(0.12, function()
			if rebuildToken == myToken and box.Parent then
				rebuild(text)
			end
		end)
	end)

	focusConn = box.FocusLost:Connect(function(enterPressed)
		if enterPressed and lastMatches[1] then
			activate(lastMatches[1])
		end
	end)

	rebuild("")

	scale.Scale = 0.94
	Tween(panel, {
		GroupTransparency = 0,
		Position = UDim2.fromOffset(panel.Position.X.Offset, restY),
	}, 0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	Tween(scale, { Scale = 1 }, 0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

	task.defer(function()
		if box.Parent then box:CaptureFocus() end
	end)
end

local SUBTAB_EXIT  = 0.18
local SUBTAB_GAP   = 0.08
local SUBTAB_ENTER = 0.30

function Tab:AddSubTab(nameOrOpts)
	local opts = type(nameOrOpts) == "table" and nameOrOpts or { Name = nameOrOpts }
	local title = opts.Name or "SubTab"
	local iconAsset = opts.Icon and ResolveIcon(opts.Icon) or nil
	local jan = self._janitor

	self._subTabCount = (self._subTabCount or 0) + 1
	local idx = self._subTabCount

	if not self._subTabHolder then
		local page = self._page
		page.ScrollingEnabled = false
		page.AutomaticCanvasSize = Enum.AutomaticSize.None
		page.CanvasSize = UDim2.new(0, 0, 0, 0)

		local pl = page:FindFirstChildOfClass("UIListLayout")
		if pl then pl:Destroy() end
		local pp = page:FindFirstChildOfClass("UIPadding")
		if pp then pp:Destroy() end
		local oldTrack = page:FindFirstChild("ScrollTrack")
		if oldTrack then oldTrack:Destroy() end

		self._subTabHolder = Instance.new("ScrollingFrame")
		self._subTabHolder.Name = "SubTabBar"
		self._subTabHolder.Size = UDim2.new(1, -12, 0, 40)
		self._subTabHolder.Position = UDim2.fromOffset(2, 6)
		self._subTabHolder.BackgroundTransparency = 1
		self._subTabHolder.BorderSizePixel = 0
		self._subTabHolder.ScrollingDirection = Enum.ScrollingDirection.X
		self._subTabHolder.ScrollBarThickness = 0
		self._subTabHolder.AutomaticCanvasSize = Enum.AutomaticSize.None
		self._subTabHolder.CanvasSize = UDim2.new(0, 0, 0, 40)
		self._subTabHolder.ZIndex = Z.Content
		self._subTabHolder.Parent = page
		AddScrollbar(self._subTabHolder)

		self._subTabIndicatorLayer = Instance.new("Frame")
		self._subTabIndicatorLayer.Name = "SubTabIndicatorLayer"
		self._subTabIndicatorLayer.BackgroundTransparency = 1
		self._subTabIndicatorLayer.ClipsDescendants = true
		self._subTabIndicatorLayer.ZIndex = Z.Window
		self._subTabIndicatorLayer.Position = self._subTabHolder.Position
		self._subTabIndicatorLayer.Size = self._subTabHolder.Size
		self._subTabIndicatorLayer.Parent = page

		self._subTabIndicator = Instance.new("Frame")
		self._subTabIndicator.Name = "Indicator"
		self._subTabIndicator.BackgroundColor3 = Color3.new(1, 1, 1)
		self._subTabIndicator.BackgroundTransparency = 1
		self._subTabIndicator.BorderSizePixel = 0
		self._subTabIndicator.ZIndex = Z.Window
		self._subTabIndicator.Size = UDim2.fromOffset(0, 32)
		self._subTabIndicator.Position = UDim2.fromOffset(0, 4)
		self._subTabIndicator.Parent = self._subTabIndicatorLayer
		Corner(self._subTabIndicator, 8)

		local sl = Instance.new("UIListLayout")
		sl.FillDirection = Enum.FillDirection.Horizontal
		sl.VerticalAlignment = Enum.VerticalAlignment.Center
		sl.Padding = UDim.new(0, 6)
		sl.SortOrder = Enum.SortOrder.LayoutOrder
		sl.Parent = self._subTabHolder

		function self._updateSubTabCanvas()
			local holder = self._subTabHolder
			if not holder then return end
			local contentWidth = math.max(0, sl.AbsoluteContentSize.X + 14)
			holder.CanvasSize = UDim2.fromOffset(contentWidth, 40)
			local maxCanvasX = math.max(0, contentWidth - holder.AbsoluteWindowSize.X)
			if holder.CanvasPosition.X > maxCanvasX then
				holder.CanvasPosition = Vector2.new(maxCanvasX, 0)
			end
		end

		jan:Add(sl:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
			self._updateSubTabCanvas()
			self._updateSubTabScrollbar()
		end))
		task.defer(self._updateSubTabCanvas)

		self._subTabBody = Instance.new("Frame")
		self._subTabBody.Name = "SubTabBody"
		self._subTabBody.Size = UDim2.new(1, -4, 1, -62)
		self._subTabBody.Position = UDim2.fromOffset(2, 56)
		self._subTabBody.BackgroundTransparency = 1
		self._subTabBody.BorderSizePixel = 0
		self._subTabBody.ClipsDescendants = true
		self._subTabBody.ZIndex = Z.Content
		self._subTabBody.Parent = page

		self._subTabScrollTrack = Instance.new("Frame")
		self._subTabScrollTrack.Name = "SubTabScrollTrack"
		self._subTabScrollTrack.BackgroundColor3 = NullUI.Theme.TextDim
		self._subTabScrollTrack.BackgroundTransparency = 0.85
		self._subTabScrollTrack.BorderSizePixel = 0
		self._subTabScrollTrack.Position = UDim2.new(0, 4, 0, 48)
		self._subTabScrollTrack.Size = UDim2.new(1, -20, 0, 3)
		self._subTabScrollTrack.Visible = false
		self._subTabScrollTrack.ZIndex = Z.Content
		self._subTabScrollTrack.Parent = page
		Corner(self._subTabScrollTrack, 2)

		self._subTabScrollThumb = Instance.new("Frame")
		self._subTabScrollThumb.Name = "Thumb"
		self._subTabScrollThumb.BackgroundColor3 = NullUI.Theme.TextDim
		self._subTabScrollThumb.BackgroundTransparency = 0.35
		self._subTabScrollThumb.BorderSizePixel = 0
		self._subTabScrollThumb.Size = UDim2.new(0, 40, 1, 0)
		self._subTabScrollThumb.ZIndex = Z.Content + 1
		self._subTabScrollThumb.Parent = self._subTabScrollTrack
		Corner(self._subTabScrollThumb, 2)

		function self._updateSubTabScrollbar()
			local holder = self._subTabHolder
			local track = self._subTabScrollTrack
			if not holder or not track then return end
			if not self._group or not self._group.Visible then
				track.Visible = false
				return
			end
			local windowW = holder.AbsoluteSize.X
			local canvasW = holder.AbsoluteCanvasSize.X
			local overflow = canvasW - windowW
			if overflow <= 1 or windowW <= 0 then
				track.Visible = false
				return
			end
			track.Visible = true
			local trackW = track.AbsoluteSize.X
			if trackW <= 0 then return end
			local thumbW = math.max(30, trackW * (windowW / canvasW))
			local maxThumbX = trackW - thumbW
			local ratio = math.clamp(holder.CanvasPosition.X / overflow, 0, 1)
			self._subTabScrollThumb.Size = UDim2.new(0, thumbW, 1, 0)
			self._subTabScrollThumb.Position = UDim2.new(0, maxThumbX * ratio, 0, 0)
		end

		jan:Add(RunService.Heartbeat:Connect(self._updateSubTabScrollbar))

		self._subTabs = {}

		function self._syncSubIndicator(animated)
			local sel = self._subTabs and self._subTabs[self.SelectedSubTab]
			if not sel or not sel.Button.Parent then return end
			local holder = self._subTabHolder
			local s = GetUIScale()
			local relX = (sel.Button.AbsolutePosition.X - holder.AbsolutePosition.X) / s
			local w = sel.Button.AbsoluteSize.X / s
			if w <= 0 then return end
			local goal = {
				Position = UDim2.fromOffset(math.round(relX), 4),
				Size = UDim2.fromOffset(math.round(w), 32),
				BackgroundTransparency = 0.86,
			}
			if animated then
				Tween(self._subTabIndicator, goal, 0.32, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			else
				self._subTabIndicator.Position = goal.Position
				self._subTabIndicator.Size = goal.Size
				self._subTabIndicator.BackgroundTransparency = goal.BackgroundTransparency
			end
		end

		jan:Add(self._subTabHolder:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
			self._syncSubIndicator(false)
			self._updateSubTabScrollbar()
		end))
	end

	local btn = Instance.new("TextButton")
	btn.Name = "SubTab_" .. title:gsub("%s", "")
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BackgroundColor3 = Color3.new(1, 1, 1)
	btn.BackgroundTransparency = 1
	btn.BorderSizePixel = 0
	btn.AutomaticSize = Enum.AutomaticSize.X
	btn.Size = UDim2.fromOffset(0, 32)
	btn.LayoutOrder = idx
	btn.ZIndex = Z.Content
	btn.Parent = self._subTabHolder
	Corner(btn, 8)

	local bl = Instance.new("UIListLayout")
	bl.FillDirection = Enum.FillDirection.Horizontal
	bl.VerticalAlignment = Enum.VerticalAlignment.Center
	bl.SortOrder = Enum.SortOrder.LayoutOrder
	bl.Padding = UDim.new(0, 6)
	bl.Parent = btn

	local bpad = Instance.new("UIPadding")
	bpad.PaddingLeft = UDim.new(0, 12)
	bpad.PaddingRight = UDim.new(0, 12)
	bpad.Parent = btn

	local ic = nil
	if iconAsset and iconAsset ~= "" then
		ic = Instance.new("ImageLabel")
		ic.BackgroundTransparency = 1
		ic.Image = iconAsset
		ic.ImageColor3 = NullUI.Theme.TextDim
		ic.Size = UDim2.fromOffset(16, 16)
		ic.LayoutOrder = 1
		ic.ZIndex = Z.Content + 1
		ic.Parent = btn
	end

	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.FontFace = NullUI.Theme.Font
	lbl.Text = title
	lbl.TextColor3 = NullUI.Theme.TextDim
	lbl.TextSize = 13
	lbl.TextXAlignment = Enum.TextXAlignment.Center
	lbl.TextYAlignment = Enum.TextYAlignment.Center
	lbl.Size = UDim2.new(0, 0, 0, 32)
	lbl.AutomaticSize = Enum.AutomaticSize.X
	lbl.LayoutOrder = 2
	lbl.ZIndex = Z.Content + 1
	lbl.Parent = btn

	local group = Instance.new("Frame")
	group.Name = title .. "Group"
	group.Size = UDim2.fromScale(1, 1)
	group.BackgroundTransparency = 1
	group.Visible = false
	group.ZIndex = Z.Content
	group.Parent = self._subTabBody

	local container = Instance.new("ScrollingFrame")
	container.Name = title .. "Page"
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundTransparency = 1
	container.BorderSizePixel = 0
	container.ScrollingDirection = Enum.ScrollingDirection.Y
	container.ScrollBarThickness = 0
	container.AutomaticCanvasSize = Enum.AutomaticSize.Y
	container.CanvasSize = UDim2.new(0, 0, 0, 0)
	container.ZIndex = Z.Content
	container.Parent = group

	local cpad = Instance.new("UIPadding")
	cpad.Name = "PagePadding"
	cpad.PaddingRight = UDim.new(0, 12)
	cpad.PaddingBottom = UDim.new(0, 6)
	cpad.Parent = container

	local clayout = Instance.new("UIListLayout")
	clayout.Name = "PageLayout"
	clayout.Padding = UDim.new(0, 8)
	clayout.SortOrder = Enum.SortOrder.LayoutOrder
	clayout.Parent = container

	AddScrollbar(container)
	AddContentScrollThumb(container, clayout, group, jan)
	AddEmptyState(container, group, jan)

	local sub = setmetatable({
		Name           = title,
		_page          = container,
		_window        = self._window,
		_janitor       = jan,
		_parentTab     = self,
		_parentTabName = self.Name,
		_subTabIdx     = idx,
		Button    = btn,
		Label     = lbl,
		Icon      = ic,
		Container = container,
		Group     = group,
		Selected  = false,
	}, Tab)

	self._subTabs[idx] = sub
	task.defer(function()
		if self._updateSubTabCanvas then self._updateSubTabCanvas() end
	end)

	jan:Add(btn:GetPropertyChangedSignal("AbsolutePosition"):Connect(function()
		if self.SelectedSubTab == idx then
			self._syncSubIndicator(false)
		end
	end))
	jan:Add(btn:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		if self.SelectedSubTab == idx then
			self._syncSubIndicator(false)
		end
	end))

	jan:Add(btn.MouseEnter:Connect(function()
		if idx ~= self.SelectedSubTab then
			Tween(btn, { BackgroundTransparency = 0.94 }, 0.15)
		end
	end))
	jan:Add(btn.MouseLeave:Connect(function()
		if idx ~= self.SelectedSubTab then
			Tween(btn, { BackgroundTransparency = 1 }, 0.15)
		end
	end))

	local downPos = nil
	jan:Add(btn.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			downPos = input.Position
		end
	end))
	jan:Add(btn.InputEnded:Connect(function(input)
		if (input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch) and downPos then
			if (input.Position - downPos).Magnitude < DRAG_THRESHOLD then
				self:SelectSubTab(idx)
			end
			downPos = nil
		end
	end))

	if not self.SelectedSubTab then
		self:SelectSubTab(idx)
	end

	return sub
end

function Tab:SelectSubTab(idx)
	if not self._subTabs then return end
	local previous = self.SelectedSubTab
	if previous == idx then return end

	self._subTabSwitchToken = (self._subTabSwitchToken or 0) + 1
	local myToken = self._subTabSwitchToken

	local direction = 0
	if previous then
		direction = (idx > previous) and 1 or -1
	end

	self.SelectedSubTab = idx
	local target = self._subTabs[idx]
	local previousSub = previous and self._subTabs[previous]
	if not target then return end

	self._syncSubIndicator(previous ~= nil)
	task.defer(function()
		local holder = self._subTabHolder
		if not holder or not target.Button.Parent then return end
		if self._updateSubTabCanvas then self._updateSubTabCanvas() end
		local left = target.Button.AbsolutePosition.X - holder.AbsolutePosition.X
		local right = left + target.Button.AbsoluteSize.X
		local viewportWidth = holder.AbsoluteWindowSize.X
		local nextX = holder.CanvasPosition.X
		if left < 6 then
			nextX = nextX + left - 6
		elseif right > viewportWidth - 6 then
			nextX = nextX + right - viewportWidth + 6
		end
		local maxX = math.max(0, holder.AbsoluteCanvasSize.X - viewportWidth)
		holder.CanvasPosition = Vector2.new(math.clamp(nextX, 0, maxX), 0)
		self._syncSubIndicator(false)
	end)

	for i, st in pairs(self._subTabs) do
		local sel = (i == idx)
		st.Selected = sel
		if not sel then
			Tween(st.Button, { BackgroundTransparency = 1 }, 0.15)
		end
		Tween(st.Label, { TextColor3 = sel and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.22)
		if st.Icon then
			Tween(st.Icon, { ImageColor3 = sel and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.22)
		end
	end

	for _, st in pairs(self._subTabs) do
		if st ~= target and st ~= previousSub and st.Group.Visible then
			st.Group.Visible = false
		end
	end

	local function playEnter()
		if self._subTabSwitchToken ~= myToken then return end
		target.Group.Visible = true
		target.Group.Position = UDim2.fromOffset(direction * 20, 0)
		Tween(target.Group, {
			Position = UDim2.fromOffset(0, 0),
		}, SUBTAB_ENTER, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	end

	if previousSub and previousSub.Group.Visible then
		local g = previousSub.Group
		Tween(g, {
			Position = UDim2.fromOffset(-direction * 20, 0),
		}, SUBTAB_EXIT, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
		task.delay(SUBTAB_EXIT, function()
			if g then g.Visible = false end
			task.delay(SUBTAB_GAP, playEnter)
		end)
	else
		playEnter()
	end
end

function Tab:SelectSubTabByName(name)
	if not self._subTabs then return nil end
	for idx, st in pairs(self._subTabs) do
		if st.Name == name then
			self:SelectSubTab(idx)
			return st
		end
	end
	return nil
end

local function RegisterFlag(opts, api, kind)
	if opts.Flag then
		NullUI.Flags[opts.Flag] = api
		api.Flag = opts.Flag
		api.Kind = kind
		api.Label = opts.Text or opts.Label or opts.Flag
	end
	return api
end

function Tab:AddLabel(text)
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.FontFace = NullUI.Theme.FontRegular
	label.Text = text
	label.TextColor3 = NullUI.Theme.TextDim
	label.TextSize = 13
	label.TextWrapped = true
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.AutomaticSize = Enum.AutomaticSize.Y
	label.Size = UDim2.new(1, 0, 0, 16)
	label.ZIndex = Z.Content
	label.Parent = self._page

	return {
		Instance = label,
		Set = function(_, v) label.Text = v end,
		Get = function() return label.Text end,
		Destroy = function() label:Destroy() end,
	}
end

function Tab:AddSection(textOrOpts, maybeIcon)
	local opts = type(textOrOpts) == "table" and textOrOpts or { Text = textOrOpts, Icon = maybeIcon }
	local text = opts.Text or "Section"
	local iconAsset = opts.Icon and ResolveIcon(opts.Icon) or ""

	local holder = Instance.new("Frame")
	holder.Name = "Section"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.new(1, 0, 0, 24)
	holder.ZIndex = Z.Content
	holder.Parent = self._page

	local x = 2
	if iconAsset ~= "" then
		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Image = iconAsset
		img.ImageColor3 = NullUI.Theme.TextDim
		img.Size = UDim2.fromOffset(13, 13)
		img.Position = UDim2.fromOffset(2, 8)
		img.ZIndex = Z.Content + 1
		img.Parent = holder
		x = 2 + 13 + 7
	end

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.FontFace = NullUI.Theme.Font
	label.Text = string.upper(text)
	label.TextColor3 = NullUI.Theme.TextDim
	label.TextSize = 12
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Position = UDim2.fromOffset(x, 8)
	label.Size = UDim2.new(1, -(x + 2), 0, 14)
	label.ZIndex = Z.Content + 1
	label.Parent = holder

	return {
		Instance = holder,
		Set = function(_, v) label.Text = string.upper(v) end,
		Destroy = function() holder:Destroy() end,
	}
end

function Tab:AddDivider()
	local holder = Instance.new("Frame")
	holder.Name = "Divider"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.new(1, 0, 0, 13)
	holder.ZIndex = Z.Content
	holder.Parent = self._page

	local line = Instance.new("Frame")
	line.AnchorPoint = Vector2.new(0, 0.5)
	line.Position = UDim2.new(0, 0, 0.5, 0)
	line.Size = UDim2.new(1, 0, 0, 1)
	line.BackgroundColor3 = Color3.new(1, 1, 1)
	line.BackgroundTransparency = 0.92
	line.BorderSizePixel = 0
	line.ZIndex = Z.Content
	line.Parent = holder

	return { Instance = holder, Destroy = function() holder:Destroy() end }
end

Tab.AddLine = Tab.AddDivider

function Tab:AddLineText(text)
	text = tostring(text or "")

	local holder = Instance.new("Frame")
	holder.Name = "LineText"
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.new(1, 0, 0, 20)
	holder.ZIndex = Z.Content
	holder.Parent = self._page

	local left = Instance.new("Frame")
	left.Name = "Left"
	left.AnchorPoint = Vector2.new(0, 0.5)
	left.Position = UDim2.fromScale(0, 0.5)
	left.Size = UDim2.new(0.5, -10, 0, 1)
	left.BackgroundColor3 = Color3.new(1, 1, 1)
	left.BackgroundTransparency = 0.92
	left.BorderSizePixel = 0
	left.ZIndex = Z.Content
	left.Parent = holder

	local right = Instance.new("Frame")
	right.Name = "Right"
	right.AnchorPoint = Vector2.new(1, 0.5)
	right.Position = UDim2.fromScale(1, 0.5)
	right.Size = UDim2.new(0.5, -10, 0, 1)
	right.BackgroundColor3 = Color3.new(1, 1, 1)
	right.BackgroundTransparency = 0.92
	right.BorderSizePixel = 0
	right.ZIndex = Z.Content
	right.Parent = holder

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.FontFace = NullUI.Theme.FontRegular
	label.Text = text
	label.TextColor3 = NullUI.Theme.TextDim
	label.TextSize = 12
	label.AnchorPoint = Vector2.new(0.5, 0.5)
	label.Position = UDim2.fromScale(0.5, 0.5)
	label.AutomaticSize = Enum.AutomaticSize.XY
	label.Size = UDim2.fromOffset(0, 16)
	label.ZIndex = Z.Content + 1
	label.Parent = holder

	local gap = 10
	local minSide = 6
	local lastW = -1

	local function relayout()
		local w = holder.AbsoluteSize.X / GetUIScale()
		if w <= 0 or math.abs(w - lastW) < 1 then return end
		lastW = w

		local textW = MeasureText(text, 12, w)
		local sideW = math.max((w - textW) / 2 - gap, minSide)
		left.Size = UDim2.new(0, sideW, 0, 1)
		right.Size = UDim2.new(0, sideW, 0, 1)
	end

	holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
	task.defer(relayout)

	return {
		Instance = holder,
		Set = function(_, v)
			text = tostring(v or "")
			label.Text = text
			lastW = -1
			relayout()
		end,
		Destroy = function() holder:Destroy() end,
	}
end

function Tab:AddParagraph(opts)
	opts = opts or {}

	local card = BaseCard(self._page, 10)
	card.AutomaticSize = Enum.AutomaticSize.Y

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.Parent = card

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = card

	local titleLabel
	if opts.Title then
		local titleRow = Instance.new("Frame")
		titleRow.BackgroundTransparency = 1
		titleRow.Size = UDim2.new(1, 0, 0, 18)
		titleRow.AutomaticSize = Enum.AutomaticSize.Y
		titleRow.LayoutOrder = 1
		titleRow.ZIndex = Z.Content + 1
		titleRow.Parent = card

		local rowLayout = Instance.new("UIListLayout")
		rowLayout.FillDirection = Enum.FillDirection.Horizontal
		rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
		rowLayout.Padding = UDim.new(0, 7)
		rowLayout.Parent = titleRow

		local iconAsset = opts.Icon and ResolveIcon(opts.Icon) or ""
		if iconAsset ~= "" then
			local img = Instance.new("ImageLabel")
			img.BackgroundTransparency = 1
			img.Image = iconAsset
			img.ImageColor3 = NullUI.Theme.Text
			img.Size = UDim2.fromOffset(15, 15)
			img.LayoutOrder = 1
			img.ZIndex = Z.Content + 2
			img.Parent = titleRow
		end

		titleLabel = Instance.new("TextLabel")
		titleLabel.BackgroundTransparency = 1
		titleLabel.FontFace = NullUI.Theme.Font
		titleLabel.Text = opts.Title
		titleLabel.TextColor3 = NullUI.Theme.Text
		titleLabel.TextSize = 14
		titleLabel.TextXAlignment = Enum.TextXAlignment.Left
		titleLabel.TextYAlignment = Enum.TextYAlignment.Center
		titleLabel.AutomaticSize = Enum.AutomaticSize.X
		titleLabel.Size = UDim2.fromOffset(0, 18)
		titleLabel.LayoutOrder = 2
		titleLabel.ZIndex = Z.Content + 2
		titleLabel.Parent = titleRow

		local titlePadding = Instance.new("UIPadding")
		titlePadding.PaddingTop = UDim.new(0, 2)
		titlePadding.Parent = titleLabel
	end

	local textLabel = Instance.new("TextLabel")
	textLabel.BackgroundTransparency = 1
	textLabel.FontFace = NullUI.Theme.FontRegular
	textLabel.Text = opts.Text or ""
	textLabel.TextColor3 = NullUI.Theme.TextDim
	textLabel.TextSize = 13
	textLabel.TextWrapped = true
	textLabel.TextXAlignment = Enum.TextXAlignment.Left
	textLabel.AutomaticSize = Enum.AutomaticSize.Y
	textLabel.Size = UDim2.new(1, 0, 0, 16)
	textLabel.LayoutOrder = 2
	textLabel.ZIndex = Z.Content + 1
	textLabel.Parent = card

	return {
		Instance = card,
		Set = function(_, v) textLabel.Text = v end,
		Get = function() return textLabel.Text end,
		SetTitle = function(_, v) if titleLabel then titleLabel.Text = v end end,
		Destroy = function() card:Destroy() end,
	}
end

local function BuildStarRow(parent, layoutOrder, maxStars, starColor, starSize, default)
	local starOutline = ResolveIcon("Phosphor:star")
	local starFilled = ResolveIcon("Material:star")

	local row = Instance.new("Frame")
	row.Name = "Stars"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, starSize)
	row.LayoutOrder = layoutOrder
	row.ZIndex = Z.Content + 1
	row.Parent = parent

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 8)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = row

	local stars = {}
	local selected = math.clamp(default or 0, 0, maxStars)

	local function paint(previewCount)
		local count = previewCount or selected
		for i, button in ipairs(stars) do
			local on = i <= count
			button.Image = on and starFilled or starOutline
			Tween(button, { ImageColor3 = on and starColor or NullUI.Theme.TextDim }, 0.12)
		end
	end

	for i = 1, maxStars do
		local button = Instance.new("ImageButton")
		button.Name = "Star" .. i
		button.BackgroundTransparency = 1
		button.AutoButtonColor = false
		button.Image = starOutline
		button.ImageColor3 = NullUI.Theme.TextDim
		button.Size = UDim2.fromOffset(starSize, starSize)
		button.LayoutOrder = i
		button.ZIndex = Z.Content + 2
		button.Parent = row

		button.MouseEnter:Connect(function() paint(i) end)
		button.MouseLeave:Connect(function() paint() end)
		button.MouseButton1Click:Connect(function()
			selected = i
			paint()
		end)

		stars[i] = button
	end
	paint()

	return {
		Row = row,
		Get = function() return selected end,
		Set = function(v)
			selected = math.clamp(v or 0, 0, maxStars)
			paint()
		end,
		Nudge = function()
			for _, button in ipairs(stars) do Tween(button, { Rotation = 8 }, 0.06) end
			task.delay(0.06, function()
				for _, button in ipairs(stars) do Tween(button, { Rotation = 0 }, 0.12) end
			end)
		end,
	}
end

local function NormalizeFeedbackText(text)
	local invisibleChars = {
		["\226\128\139"] = "", ["\226\128\142"] = "", ["\226\128\143"] = "",
		["\239\187\191"] = "", ["\194\173"] = "",
	}
	for char, replacement in pairs(invisibleChars) do
		text = text:gsub(char, replacement)
	end
	text = text:gsub("%s+", " ")
	text = text:gsub("^%s+", "")
	text = text:gsub("%s+$", "")
	return text
end

local FeedbackEvasionPatterns = {
	{pattern = "d%s*i%s*s%s*c%s*o%s*r%s*d", name = "discord"},
	{pattern = "t%s*e%s*l%s*e%s*g%s*r%s*a%s*m", name = "telegram"},
	{pattern = "w%s*h%s*a%s*t%s*s%s*a%s*p%s*p", name = "whatsapp"},
	{pattern = "h%s*t%s*t%s*p", name = "http"},
	{pattern = "h%s*t%s*t%s*p%s*s", name = "https"},
	{pattern = "w%s*w%s*w", name = "www"},
	{pattern = "c%s*o%s*m", name = "com"},
	{pattern = "o%s*r%s*g", name = "org"},
	{pattern = "n%s*e%s*t", name = "net"},
	{pattern = ".%s*g%s*g", name = ".gg"},
	{pattern = ".%s*c%s*o%s*m", name = ".com"},
	{pattern = "/%s*i%s*n%s*v%s*i%s*t%s*e", name = "/invite"},
	{pattern = "d%s*o%s*t%s*%s*c%s*o%s*m", name = "dot com"},
	{pattern = "a%s*t%s*%s*%s*h%s*e%s*r%s*e", name = "@here"},
	{pattern = "a%s*t%s*%s*%s*e%s*v%s*e%s*r%s*y%s*o%s*n%s*e", name = "@everyone"},
}

local function DetectFeedbackEvasion(text)
	for _, evasion in ipairs(FeedbackEvasionPatterns) do
		if text:match(evasion.pattern) then
			return true, evasion.name
		end
	end
	local dotCount, slashCount = 0, 0
	for i = 1, #text do
		local char = text:sub(i, i)
		if char == "." then dotCount = dotCount + 1 end
		if char == "/" then slashCount = slashCount + 1 end
	end
	if dotCount >= 3 or slashCount >= 3 then
		return true, "suspicious link/invite"
	end
	return false, nil
end

local FeedbackAsciiMap = {
	["á"] = "a", ["à"] = "a", ["ã"] = "a", ["â"] = "a", ["ä"] = "a",
	["Á"] = "A", ["À"] = "A", ["Ã"] = "A", ["Â"] = "A", ["Ä"] = "A",
	["é"] = "e", ["è"] = "e", ["ê"] = "e", ["ë"] = "e",
	["É"] = "E", ["È"] = "E", ["Ê"] = "E", ["Ë"] = "E",
	["í"] = "i", ["ì"] = "i", ["î"] = "i", ["ï"] = "i",
	["Í"] = "I", ["Ì"] = "I", ["Î"] = "I", ["Ï"] = "I",
	["ó"] = "o", ["ò"] = "o", ["õ"] = "o", ["ô"] = "o", ["ö"] = "o",
	["Ó"] = "O", ["Ò"] = "O", ["Õ"] = "O", ["Ô"] = "O", ["Ö"] = "O",
	["ú"] = "u", ["ù"] = "u", ["û"] = "u", ["ü"] = "u",
	["Ú"] = "U", ["Ù"] = "U", ["Û"] = "U", ["Ü"] = "U",
	["ç"] = "c", ["Ç"] = "C", ["ñ"] = "n", ["Ñ"] = "N",
	["°"] = " ", ["º"] = " ", ["ª"] = " ",
}

local FeedbackAllowedChars = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,!?;:()[]{}@#%&*+-=/_\"'"

local function SanitizeFeedbackText(text)
	if not text or text == "" then
		return "_No message_"
	end

	text = NormalizeFeedbackText(text)

	local hasEvasion, evasionType = DetectFeedbackEvasion(text)
	if hasEvasion then
		return "[Message blocked - " .. evasionType .. "]"
	end

	text = text:gsub("@everyone", "@\226\128\139everyone")
	text = text:gsub("@here", "@\226\128\139here")
	text = text:gsub("<@!?(%d+)>", "[user]")
	text = text:gsub("<@&(%d+)>", "[role]")

	text = text:gsub("d[iI][sS][cC][oO][rR][dD]%.?[gG][gG]%s*/?%s*[%w%-_]+", "[invite removed]")
	text = text:gsub("d[iI][sS][cC][oO][rR][dD]%.?[cC][oO][mM]%s*/?%s*[iI][nN][vV][iI][tT][eE]%s*/?%s*[%w%-_]+", "[invite removed]")
	text = text:gsub("https?%s*:%s*//%s*[%w%-%.]+%s*%.%s*[%w]+[%w%-%./?=&%%]*", "[link removed]")
	text = text:gsub("www%s*%.%s*[%w%-]+%s*%.%s*[%w]+", "[link removed]")
	text = text:gsub("t[eE][lL][eE][gG][rR][aA][mM]%.?%s*[mM][eE]%s*/%s*[%w%-_]+", "[invite removed]")

	for old, new in pairs(FeedbackAsciiMap) do
		text = text:gsub(old, new)
	end

	local cleaned = ""
	for i = 1, #text do
		local char = text:sub(i, i)
		if FeedbackAllowedChars:find(char, 1, true) then
			cleaned = cleaned .. char
		else
			cleaned = cleaned .. " "
		end
	end
	text = cleaned

	text = text:gsub("%s+", " ")
	text = text:gsub("^%s+", "")
	text = text:gsub("%s+$", "")

	local hasEvasionAfter = DetectFeedbackEvasion(text)
	if hasEvasionAfter then
		return "[Message blocked - suspicious content]"
	end

	if #text > 500 then
		text = text:sub(1, 500) .. "..."
	end

	return text
end

function NullUI:SanitizeText(text, opts)
	opts = opts or {}
	local maxLength = opts.MaxLength or 500

	if not text or text == "" then
		return "", false, nil
	end

	local normalized = NormalizeFeedbackText(tostring(text))
	local hasEvasion, evasionType = DetectFeedbackEvasion(normalized)
	if hasEvasion then
		return "", true, evasionType
	end

	local cleaned = SanitizeFeedbackText(text)
	if cleaned == "_No message_" then
		return "", false, nil
	end
	if cleaned:find("^%[Message blocked") then
		return "", true, "blocked content"
	end

	if #cleaned > maxLength then
		cleaned = cleaned:sub(1, maxLength)
	end

	return cleaned, false, nil
end

local FEEDBACK_WEBHOOK_COOLDOWN = 30
local LastFeedbackWebhookAt = 0

function NullUI:SendFeedbackWebhook(webhookUrl, stars, message, opts)
	opts = opts or {}
	stars = math.clamp(math.floor((stars or 0) + 0.5), 0, 5)

	local now = os.clock()
	if now - LastFeedbackWebhookAt < FEEDBACK_WEBHOOK_COOLDOWN then
		self:Notify({
			Title = "Feedback",
			Text  = string.format(
				"Please wait %ds before sending more feedback.",
				math.ceil(FEEDBACK_WEBHOOK_COOLDOWN - (now - LastFeedbackWebhookAt))
			),
			Type  = "warning",
			Duration = 3,
		})
		return false
	end

	if not webhookUrl or webhookUrl == "" then
		self:Notify({
			Title = "Feedback",
			Text  = "No webhook configured.",
			Type  = "warning",
			Duration = 4,
		})
		return false
	end

	local httpRequest = (syn and syn.request) or http_request or request
	if not httpRequest then
		self:Notify({
			Title = "Feedback",
			Text  = "Your executor doesn't support HTTP requests.",
			Type  = "error",
			Duration = 4,
		})
		return false
	end

	local normalizedMessage = NormalizeFeedbackText(message or "")
	local hasEvasion = DetectFeedbackEvasion(normalizedMessage)
	local cleanMessage = SanitizeFeedbackText(message)

	if hasEvasion or cleanMessage:find("blocked") then
		LastFeedbackWebhookAt = now
		self:Notify({
			Title = "Blocked",
			Text = "Unallowed content detected.",
			Type = "error",
			Duration = 4,
		})
		return false
	end

	LastFeedbackWebhookAt = now

	local starDisplay = string.rep("\226\152\133", stars) .. string.rep("\226\152\134", 5 - stars)
	local embedColor = opts.Color or 0xFFC440
	local hasInvite = cleanMessage:find("%[invite removed%]") or cleanMessage:find("%[link removed%]")

	local body = HttpService:JSONEncode({
		allowed_mentions = { parse = {} },
		embeds = {{
			title = opts.Title or "New UI Feedback",
			description = starDisplay .. "  (" .. stars .. "/5)",
			color = embedColor,
			fields = {
				{ name = "Message", value = cleanMessage, inline = false },
			},
			footer = { text = hasInvite and "Invites removed" or "Submitted anonymously" },
			timestamp = DateTime.now():ToIsoDate(),
		}},
	})

	task.spawn(function()
		local ok, err = pcall(httpRequest, {
			Url = webhookUrl,
			Method = "POST",
			Headers = { ["Content-Type"] = "application/json" },
			Body = body,
		})
		self:Notify({
			Title = ok and "Feedback Sent" or "Failed to Send",
			Text  = ok and "Thanks for rating the UI!" or tostring(err),
			Type  = ok and "success" or "error",
			Duration = 3,
		})
	end)

	return true
end

local function BuildFeedbackRow(parent, layoutOrder, rowH, placeholder, buttonIcon)
	local row = Instance.new("Frame")
	row.Name = "Feedback"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, rowH)
	row.LayoutOrder = layoutOrder
	row.ZIndex = Z.Content + 1
	row.Parent = parent

	local pill = Instance.new("Frame")
	pill.Name = "Pill"
	pill.BackgroundColor3 = Color3.new(1, 1, 1)
	pill.BackgroundTransparency = 0.95
	pill.BorderSizePixel = 0
	pill.Size = UDim2.new(1, -(rowH + 6), 1, 0)
	pill.ZIndex = Z.Content + 1
	pill.Parent = row
	Corner(pill, 9)
	local pillStroke = Stroke(pill, Color3.new(1, 1, 1), 1, 0.9)

	local pillPad = Instance.new("UIPadding")
	pillPad.PaddingLeft = UDim.new(0, 10)
	pillPad.PaddingRight = UDim.new(0, 10)
	pillPad.Parent = pill

	local box = Instance.new("TextBox")
	box.BackgroundTransparency = 1
	box.ClearTextOnFocus = false
	box.FontFace = NullUI.Theme.FontRegular
	box.PlaceholderText = placeholder or "Give us some feedback!"
	box.PlaceholderColor3 = Color3.fromRGB(120, 120, 122)
	box.Text = ""
	box.TextColor3 = NullUI.Theme.Text
	box.TextSize = 13
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.TextYAlignment = Enum.TextYAlignment.Center
	box.TextTruncate = Enum.TextTruncate.AtEnd
	box.ClipsDescendants = true
	box.Size = UDim2.fromScale(1, 1)
	box.ZIndex = Z.Content + 2
	box.Parent = pill

	box.Focused:Connect(function()
		Tween(pillStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
	end)
	box.FocusLost:Connect(function()
		Tween(pillStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.9 }, 0.15)
	end)

	local sendBtn = Instance.new("TextButton")
	sendBtn.Name = "Send"
	sendBtn.Text = ""
	sendBtn.AutoButtonColor = false
	sendBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	sendBtn.BackgroundTransparency = 0.9
	sendBtn.BorderSizePixel = 0
	sendBtn.AnchorPoint = Vector2.new(1, 0)
	sendBtn.Position = UDim2.new(1, 0, 0, 0)
	sendBtn.Size = UDim2.fromOffset(rowH, rowH)
	sendBtn.ZIndex = Z.Content + 1
	sendBtn.Parent = row
	Corner(sendBtn, 9)

	local sendIcon = Instance.new("ImageLabel")
	sendIcon.BackgroundTransparency = 1
	sendIcon.Image = ResolveIcon(buttonIcon or "send")
	sendIcon.ImageColor3 = NullUI.Theme.Text
	sendIcon.Size = UDim2.fromOffset(12, 12)
	sendIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	sendIcon.Position = UDim2.fromScale(0.5, 0.5)
	sendIcon.ZIndex = Z.Content + 2
	sendIcon.Parent = sendBtn

	sendBtn.MouseEnter:Connect(function() Tween(sendBtn, { BackgroundTransparency = 0.8 }, 0.12) end)
	sendBtn.MouseLeave:Connect(function() Tween(sendBtn, { BackgroundTransparency = 0.9 }, 0.12) end)

	return { Row = row, Box = box, SendBtn = sendBtn }
end

function Tab:AddRating(opts)
	opts = opts or {}
	local maxStars = math.max(1, opts.MaxStars or 5)
	local starColor = opts.StarColor or Color3.fromRGB(255, 196, 64)
	local hasTitle = opts.Title and opts.Title ~= ""

	local card = BaseCard(self._page, 10)
	card.AutomaticSize = Enum.AutomaticSize.Y

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.Parent = card

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = card

	if hasTitle then
		local titleLabel = Instance.new("TextLabel")
		titleLabel.BackgroundTransparency = 1
		titleLabel.FontFace = NullUI.Theme.Font
		titleLabel.Text = opts.Title
		titleLabel.TextColor3 = NullUI.Theme.Text
		titleLabel.TextSize = 14
		titleLabel.TextXAlignment = Enum.TextXAlignment.Left
		titleLabel.Size = UDim2.new(1, 0, 0, 16)
		titleLabel.LayoutOrder = 1
		titleLabel.ZIndex = Z.Content + 1
		titleLabel.Parent = card

		self._window:_RegisterSearchable(self, opts.Title, card)
	end

	local starBar = BuildStarRow(card, 2, maxStars, starColor, 20, opts.Default)
	local feedback = BuildFeedbackRow(card, 3, 26, opts.Placeholder, opts.ButtonIcon)

	local clearOnSubmit = opts.ClearOnSubmit ~= false
	feedback.SendBtn.MouseButton1Click:Connect(function()
		local selected = starBar.Get()
		if selected <= 0 then
			starBar.Nudge()
			return
		end
		if opts.Callback then task.spawn(opts.Callback, selected, feedback.Box.Text) end
		if opts.WebhookUrl then
			task.spawn(function()
				NullUI:SendFeedbackWebhook(opts.WebhookUrl, selected, feedback.Box.Text, opts.WebhookOptions)
			end)
		end
		if clearOnSubmit then
			feedback.Box.Text = ""
			starBar.Set(opts.Default or 0)
		end
	end)

	return {
		Instance = card,
		Get = function() return starBar.Get(), feedback.Box.Text end,
		Set = function(_, newStars, newText)
			starBar.Set(newStars)
			if newText ~= nil then feedback.Box.Text = newText end
		end,
		Destroy = function() card:Destroy() end,
	}
end

function Tab:AddButton(opts)
	opts = opts or {}
	local hasDesc = opts.Description and opts.Description ~= ""
	local height = hasDesc and 56 or 44
	local card = BaseCard(self._page, height)

	local textX = AddLeadingIcon(card, opts.Icon, height)
	AddTitleDesc(card, textX, 44, opts.Text or "Button", opts.Description, height)
	self._window:_RegisterSearchable(self, opts.Text or "Button", card)

	local chev = Instance.new("ImageLabel")
	chev.BackgroundTransparency = 1
	chev.Image = ResolveIcon("chevron-right")
	chev.ImageColor3 = NullUI.Theme.TextDim
	chev.Size = UDim2.fromOffset(14, 14)
	chev.AnchorPoint = Vector2.new(1, 0.5)
	chev.Position = UDim2.new(1, -16, 0.5, 0)
	chev.ZIndex = Z.Content + 1
	chev.Parent = card

	local click = Instance.new("TextButton")
	click.Text = ""
	click.AutoButtonColor = false
	click.BackgroundTransparency = 1
	click.Size = UDim2.fromScale(1, 1)
	click.ZIndex = Z.Content + 3
	click.Parent = card

	click.MouseEnter:Connect(function()
		Tween(card, { BackgroundTransparency = 0.9 }, 0.15)
		Tween(chev, { ImageColor3 = NullUI.Theme.Text, Position = UDim2.new(1, -12, 0.5, 0) }, 0.15)
	end)
	click.MouseLeave:Connect(function()
		Tween(card, { BackgroundTransparency = 0.96 }, 0.15)
		Tween(chev, { ImageColor3 = NullUI.Theme.TextDim, Position = UDim2.new(1, -16, 0.5, 0) }, 0.15)
	end)
	click.MouseButton1Click:Connect(function()
		Tween(card, { BackgroundTransparency = 0.8 }, 0.08)
		Tween(chev, { ImageColor3 = NullUI.Theme.Accent }, 0.08)
		task.delay(0.08, function()
			if not card.Parent then return end
			Tween(card, { BackgroundTransparency = 0.9 }, 0.15)
			Tween(chev, { ImageColor3 = NullUI.Theme.Text }, 0.15)
		end)
		if opts.Callback then task.spawn(opts.Callback) end
	end)

	return {
		Instance = card,
		Destroy = function() card:Destroy() end,
	}
end

function Tab:AddCard(opts)
	opts = opts or {}
	local hasDesc = opts.Description and opts.Description ~= ""
	local hasImage = (opts.Image and opts.Image ~= "") or opts.UserId ~= nil
	local hasButton = opts.ButtonText ~= nil and opts.ButtonText ~= ""
	local BUTTON_H, BUTTON_GAP, BUTTON_MARGIN = 32, 6, 4
	local buttonReserve = hasButton and (BUTTON_GAP + BUTTON_H + BUTTON_MARGIN) or 0

	local hasRating = type(opts.Rating) == "table"
	local RATING_LABEL_H, RATING_STAR_H, RATING_INPUT_H = 14, 20, 26
	local RATING_ROW_GAP, RATING_TOP_GAP, RATING_BOTTOM_MARGIN = 6, 10, 8
	local ratingHasTitle = hasRating and opts.Rating.Title and opts.Rating.Title ~= ""
	local ratingBlockH = 0
	if hasRating then
		local bodyH = (ratingHasTitle and (RATING_LABEL_H + RATING_ROW_GAP) or 0)
			+ RATING_STAR_H + RATING_ROW_GAP + RATING_INPUT_H
		ratingBlockH = RATING_TOP_GAP + bodyH + RATING_BOTTOM_MARGIN
	end

	local extraBottom = buttonReserve + ratingBlockH
	local topHeight = hasDesc and 56 or 44
	local height = topHeight + extraBottom
	local imgSize, imgPad = 34, 10

	local card = BaseCard(self._page, height)
	local textX = 14

	if hasImage then
		local imgHolder = Instance.new("Frame")
		imgHolder.Name = "Image"
		imgHolder.AnchorPoint = Vector2.new(0, 0.5)
		imgHolder.Position = UDim2.fromOffset(10, topHeight / 2)
		imgHolder.Size = UDim2.fromOffset(imgSize, imgSize)
		imgHolder.BackgroundTransparency = 1
		imgHolder.BorderSizePixel = 0
		imgHolder.ClipsDescendants = true
		imgHolder.ZIndex = Z.Content + 1
		imgHolder.Parent = card
		Corner(imgHolder, NullUI.Theme.CornerRadiusSm)
		Stroke(imgHolder, Color3.new(1, 1, 1), 1, 0.85)

		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.ScaleType = Enum.ScaleType.Crop
		img.Size = UDim2.fromScale(1, 1)
		img.ZIndex = Z.Content + 2
		img.Parent = imgHolder
		Corner(img, NullUI.Theme.CornerRadiusSm)

		if opts.UserId then
			task.spawn(function()
				local ok, content = pcall(
					Players.GetUserThumbnailAsync,
					Players,
					opts.UserId,
					opts.ThumbnailType or Enum.ThumbnailType.HeadShot,
					opts.ThumbnailSize or Enum.ThumbnailSize.Size100x100
				)
				if ok and content and img.Parent then
					img.Image = content
				end
			end)
		else
			img.Image = ResolveIcon(opts.Image)
		end

		textX = 10 + imgSize + imgPad
	end

	local rightReserve = opts.Callback and 44 or 14
	AddTitleDesc(card, textX, rightReserve, opts.Title or "Card", opts.Description, topHeight, extraBottom)
	self._window:_RegisterSearchable(self, opts.Title or "Card", card)

	if opts.Callback then
		local chev = Instance.new("ImageLabel")
		chev.BackgroundTransparency = 1
		chev.Image = ResolveIcon("chevron-right")
		chev.ImageColor3 = NullUI.Theme.TextDim
		chev.Size = UDim2.fromOffset(14, 14)
		chev.AnchorPoint = Vector2.new(1, 0.5)
		chev.Position = UDim2.new(1, -16, 0.5, 0)
		chev.ZIndex = Z.Content + 1
		chev.Parent = card

		local click = Instance.new("TextButton")
		click.Text = ""
		click.AutoButtonColor = false
		click.BackgroundTransparency = 1
		click.Size = UDim2.fromScale(1, 1)
		click.ZIndex = Z.Content + 3
		click.Parent = card

		click.MouseEnter:Connect(function()
			Tween(card, { BackgroundTransparency = 0.9 }, 0.15)
			Tween(chev, { ImageColor3 = NullUI.Theme.Text, Position = UDim2.new(1, -12, 0.5, 0) }, 0.15)
		end)
		click.MouseLeave:Connect(function()
			Tween(card, { BackgroundTransparency = 0.96 }, 0.15)
			Tween(chev, { ImageColor3 = NullUI.Theme.TextDim, Position = UDim2.new(1, -16, 0.5, 0) }, 0.15)
		end)
		click.MouseButton1Click:Connect(function()
			Tween(card, { BackgroundTransparency = 0.8 }, 0.08)
			task.delay(0.08, function()
				if card.Parent then Tween(card, { BackgroundTransparency = 0.9 }, 0.15) end
			end)
			task.spawn(opts.Callback)
		end)
	end

	if hasButton then
		local footerBtn = Instance.new("TextButton")
		footerBtn.Name = "FooterButton"
		footerBtn.Text = ""
		footerBtn.AutoButtonColor = false
		footerBtn.BackgroundColor3 = Color3.new(1, 1, 1)
		footerBtn.BackgroundTransparency = 0.85
		footerBtn.BorderSizePixel = 0
		footerBtn.Position = UDim2.new(0, 10, 1, -(BUTTON_H + BUTTON_MARGIN))
		footerBtn.Size = UDim2.new(1, -20, 0, BUTTON_H)
		footerBtn.ZIndex = Z.Content + 1
		footerBtn.Parent = card
		Corner(footerBtn, 8)
		local footerStroke = Stroke(footerBtn, Color3.new(1, 1, 1), 1, 0.85)

		local footerLabel = Instance.new("TextLabel")
		footerLabel.BackgroundTransparency = 1
		footerLabel.FontFace = NullUI.Theme.Font
		footerLabel.Text = opts.ButtonText
		footerLabel.TextColor3 = NullUI.Theme.Text
		footerLabel.TextSize = 13
		footerLabel.Size = UDim2.fromScale(1, 1)
		footerLabel.ZIndex = Z.Content + 2
		footerLabel.Parent = footerBtn

		footerBtn.MouseEnter:Connect(function()
			Tween(footerBtn, { BackgroundTransparency = 0.7 }, 0.12)
			Tween(footerStroke, { Transparency = 0.7 }, 0.12)
		end)
		footerBtn.MouseLeave:Connect(function()
			Tween(footerBtn, { BackgroundTransparency = 0.85 }, 0.12)
			Tween(footerStroke, { Transparency = 0.85 }, 0.12)
		end)
		footerBtn.MouseButton1Click:Connect(function()
			Tween(footerBtn, { BackgroundTransparency = 0.55 }, 0.08)
			task.delay(0.08, function()
				if footerBtn.Parent then Tween(footerBtn, { BackgroundTransparency = 0.7 }, 0.15) end
			end)
			if opts.ButtonCallback then task.spawn(opts.ButtonCallback) end
		end)
	end

	local ratingBar
	if hasRating then
		local ratingOpts = opts.Rating

		local ratingHolder = Instance.new("Frame")
		ratingHolder.Name = "Rating"
		ratingHolder.BackgroundTransparency = 1
		ratingHolder.Position = UDim2.new(0, 10, 1, -(ratingBlockH + buttonReserve))
		ratingHolder.Size = UDim2.new(1, -20, 0, ratingBlockH - RATING_BOTTOM_MARGIN)
		ratingHolder.ZIndex = Z.Content + 1
		ratingHolder.Parent = card

		local divider = Instance.new("Frame")
		divider.Name = "Divider"
		divider.BackgroundColor3 = Color3.new(1, 1, 1)
		divider.BackgroundTransparency = 0.94
		divider.BorderSizePixel = 0
		divider.Size = UDim2.new(1, 0, 0, 1)
		divider.ZIndex = Z.Content + 1
		divider.Parent = ratingHolder

		local ratingBody = Instance.new("Frame")
		ratingBody.BackgroundTransparency = 1
		ratingBody.Position = UDim2.new(0, 0, 0, RATING_TOP_GAP)
		ratingBody.Size = UDim2.new(1, 0, 1, -RATING_TOP_GAP)
		ratingBody.ZIndex = Z.Content + 1
		ratingBody.Parent = ratingHolder

		local ratingLayout = Instance.new("UIListLayout")
		ratingLayout.Padding = UDim.new(0, RATING_ROW_GAP)
		ratingLayout.SortOrder = Enum.SortOrder.LayoutOrder
		ratingLayout.Parent = ratingBody

		if ratingHasTitle then
			local ratingLabel = Instance.new("TextLabel")
			ratingLabel.BackgroundTransparency = 1
			ratingLabel.FontFace = NullUI.Theme.Font
			ratingLabel.Text = ratingOpts.Title
			ratingLabel.TextColor3 = NullUI.Theme.Text
			ratingLabel.TextSize = 13
			ratingLabel.TextXAlignment = Enum.TextXAlignment.Left
			ratingLabel.Size = UDim2.new(1, 0, 0, RATING_LABEL_H)
			ratingLabel.LayoutOrder = 1
			ratingLabel.ZIndex = Z.Content + 1
			ratingLabel.Parent = ratingBody
		end

		local starBar = BuildStarRow(ratingBody, 2, math.max(1, ratingOpts.MaxStars or 5),
			ratingOpts.StarColor or Color3.fromRGB(255, 196, 64), RATING_STAR_H, ratingOpts.Default)
		local feedback = BuildFeedbackRow(ratingBody, 3, RATING_INPUT_H, ratingOpts.Placeholder, ratingOpts.ButtonIcon)

		local clearOnSubmit = ratingOpts.ClearOnSubmit ~= false
		feedback.SendBtn.MouseButton1Click:Connect(function()
			local sel = starBar.Get()
			if sel <= 0 then
				starBar.Nudge()
				return
			end
			if ratingOpts.Callback then task.spawn(ratingOpts.Callback, sel, feedback.Box.Text) end
			if ratingOpts.WebhookUrl then
				task.spawn(function()
					NullUI:SendFeedbackWebhook(ratingOpts.WebhookUrl, sel, feedback.Box.Text, ratingOpts.WebhookOptions)
				end)
			end
			if clearOnSubmit then
				feedback.Box.Text = ""
				starBar.Set(ratingOpts.Default or 0)
			end
		end)

		ratingBar = {
			Get = function() return starBar.Get(), feedback.Box.Text end,
			Set = function(newStars, newText)
				starBar.Set(newStars)
				if newText ~= nil then feedback.Box.Text = newText end
			end,
		}
	end

	return {
		Instance = card,
		Rating = ratingBar,
		Destroy = function() card:Destroy() end,
	}
end

local CHANGELOG_TYPES = {
	Added   = { Color = Color3.fromRGB(120, 210, 140), Icon = "plus" },
	Fixed   = { Color = Color3.fromRGB(120, 170, 255), Icon = "wrench" },
	Changed = { Color = Color3.fromRGB(255, 190, 90),  Icon = "refresh-cw" },
	Removed = { Color = Color3.fromRGB(230, 120, 120), Icon = "minus" },
}

function Tab:AddChangelogEntry(opts)
	opts = opts or {}
	local version = opts.Version or "Update"
	local date = opts.Date
	local changes = opts.Changes or {}

	local PAD = 12
	local HEADER_H = 18
	local ROW_H = 22
	local ROW_GAP = 2
	local height = PAD * 2 + HEADER_H + (#changes > 0 and 8 or 0)

	local card = BaseCard(self._page, height)
	card.AutomaticSize = Enum.AutomaticSize.Y
	self._window:_RegisterSearchable(self, version, card)

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, PAD)
	pad.PaddingBottom = UDim.new(0, PAD)
	pad.PaddingLeft = UDim.new(0, PAD)
	pad.PaddingRight = UDim.new(0, PAD)
	pad.Parent = card

	local versionLabel = Instance.new("TextLabel")
	versionLabel.BackgroundTransparency = 1
	versionLabel.FontFace = NullUI.Theme.Font
	versionLabel.Text = version
	versionLabel.TextColor3 = NullUI.Theme.Text
	versionLabel.TextSize = 14
	versionLabel.TextXAlignment = Enum.TextXAlignment.Left
	versionLabel.TextTruncate = Enum.TextTruncate.AtEnd
	versionLabel.Size = UDim2.new(1, date and -90 or 0, 0, HEADER_H)
	versionLabel.ZIndex = Z.Content + 1
	versionLabel.Parent = card

	if date then
		local dateLabel = Instance.new("TextLabel")
		dateLabel.BackgroundTransparency = 1
		dateLabel.FontFace = NullUI.Theme.FontRegular
		dateLabel.Text = date
		dateLabel.TextColor3 = NullUI.Theme.TextDim
		dateLabel.TextSize = 12
		dateLabel.TextXAlignment = Enum.TextXAlignment.Right
		dateLabel.AnchorPoint = Vector2.new(1, 0)
		dateLabel.Position = UDim2.new(1, 0, 0, 2)
		dateLabel.Size = UDim2.fromOffset(90, HEADER_H)
		dateLabel.ZIndex = Z.Content + 1
		dateLabel.Parent = card
	end

	local rowsHolder = Instance.new("Frame")
	rowsHolder.Name = "Rows"
	rowsHolder.BackgroundTransparency = 1
	rowsHolder.Position = UDim2.fromOffset(0, HEADER_H + 8)
	rowsHolder.Size = UDim2.new(1, 0, 0, 0)
	rowsHolder.AutomaticSize = Enum.AutomaticSize.Y
	rowsHolder.ZIndex = Z.Content + 1
	rowsHolder.Parent = card

	local rowsLayout = Instance.new("UIListLayout")
	rowsLayout.FillDirection = Enum.FillDirection.Vertical
	rowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowsLayout.Padding = UDim.new(0, ROW_GAP)
	rowsLayout.Parent = rowsHolder

	for i, change in ipairs(changes) do
		local kind = CHANGELOG_TYPES[change.Type] and change.Type or "Changed"
		local meta = CHANGELOG_TYPES[kind]

		local row = Instance.new("Frame")
		row.Name = "Row" .. i
		row.BackgroundTransparency = 1
		row.Size = UDim2.new(1, 0, 0, ROW_H)
		row.AutomaticSize = Enum.AutomaticSize.Y
		row.LayoutOrder = i * 2 - 1
		row.ZIndex = Z.Content + 1
		row.Parent = rowsHolder

		local pill = Instance.new("Frame")
		pill.BackgroundColor3 = meta.Color
		pill.BackgroundTransparency = 0.85
		pill.BorderSizePixel = 0
		pill.AnchorPoint = Vector2.zero
		pill.Position = UDim2.fromOffset(0, 1)
		pill.Size = UDim2.fromOffset(66, 18)
		pill.ZIndex = Z.Content + 2
		pill.Parent = row
		Corner(pill, 5)

		local pillLayout = Instance.new("UIListLayout")
		pillLayout.FillDirection = Enum.FillDirection.Horizontal
		pillLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		pillLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		pillLayout.Padding = UDim.new(0, 3)
		pillLayout.Parent = pill

		local pillIcon = Instance.new("ImageLabel")
		pillIcon.BackgroundTransparency = 1
		pillIcon.Image = ResolveIcon(meta.Icon)
		pillIcon.ImageColor3 = meta.Color
		pillIcon.Size = UDim2.fromOffset(9, 9)
		pillIcon.LayoutOrder = 1
		pillIcon.ZIndex = Z.Content + 3
		pillIcon.Parent = pill

		local pillLabel = Instance.new("TextLabel")
		pillLabel.BackgroundTransparency = 1
		pillLabel.FontFace = NullUI.Theme.Font
		pillLabel.Text = string.upper(kind)
		pillLabel.TextColor3 = meta.Color
		pillLabel.TextSize = 9
		pillLabel.AutomaticSize = Enum.AutomaticSize.X
		pillLabel.Size = UDim2.fromOffset(0, 12)
		pillLabel.LayoutOrder = 2
		pillLabel.ZIndex = Z.Content + 3
		pillLabel.Parent = pill

		local changeLabel = Instance.new("TextLabel")
		changeLabel.BackgroundTransparency = 1
		changeLabel.FontFace = NullUI.Theme.FontRegular
		changeLabel.Text = tostring(change.Text or "")
		changeLabel.TextColor3 = NullUI.Theme.TextDim
		changeLabel.TextSize = 12
		changeLabel.TextXAlignment = Enum.TextXAlignment.Left
		changeLabel.TextYAlignment = Enum.TextYAlignment.Top
		changeLabel.TextWrapped = true
		changeLabel.TextTruncate = Enum.TextTruncate.None
		changeLabel.AutomaticSize = Enum.AutomaticSize.Y
		changeLabel.Position = UDim2.fromOffset(76, 0)
		changeLabel.Size = UDim2.new(1, -76, 0, ROW_H)
		changeLabel.ZIndex = Z.Content + 2
		changeLabel.Parent = row

		local function alignChangelogRow()
			local isMultiline = changeLabel.TextBounds.Y > 18
			if isMultiline then
				pill.AnchorPoint = Vector2.zero
				pill.Position = UDim2.fromOffset(0, 1)
				changeLabel.TextYAlignment = Enum.TextYAlignment.Top
			else
				pill.AnchorPoint = Vector2.new(0, 0.5)
				pill.Position = UDim2.new(0, 0, 0.5, 0)
				changeLabel.TextYAlignment = Enum.TextYAlignment.Center
			end
		end
		changeLabel:GetPropertyChangedSignal("TextBounds"):Connect(alignChangelogRow)
		task.defer(alignChangelogRow)

		if i < #changes then
			local separator = Instance.new("Frame")
			separator.Name = "Separator" .. i
			separator.BackgroundColor3 = Color3.new(1, 1, 1)
			separator.BackgroundTransparency = 0.93
			separator.BorderSizePixel = 0
			separator.Size = UDim2.new(1, 0, 0, 1)
			separator.LayoutOrder = i * 2
			separator.ZIndex = Z.Content + 1
			separator.Parent = rowsHolder
		end
	end

	return { Instance = card, Destroy = function() card:Destroy() end }
end

function Tab:AddLoadoutGroup(opts)
	opts = opts or {}
	local title = opts.Title or "Loadout"
	local color = opts.Color or NullUI.Theme.Accent
	local icons = opts.Icons or {}
	local buttonText = opts.ButtonText or "Equip"

	local PAD = 12
	local HEADER_H = 16
	local ICON_SIZE = 44
	local ROW_GAP = 8
	local BUTTON_H = 30
	local GAP1, GAP2 = 8, 10
	local height = PAD * 2 + HEADER_H + GAP1 + ICON_SIZE + GAP2 + BUTTON_H

	local card = BaseCard(self._page, height)
	self._window:_RegisterSearchable(self, title, card)

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, PAD)
	pad.PaddingBottom = UDim.new(0, PAD)
	pad.PaddingLeft = UDim.new(0, PAD)
	pad.PaddingRight = UDim.new(0, PAD)
	pad.Parent = card

	local header = Instance.new("Frame")
	header.BackgroundTransparency = 1
	header.Position = UDim2.fromOffset(0, 0)
	header.Size = UDim2.new(1, 0, 0, HEADER_H)
	header.ZIndex = Z.Content + 1
	header.Parent = card

	local dot = Instance.new("Frame")
	dot.AnchorPoint = Vector2.new(0, 0.5)
	dot.Position = UDim2.new(0, 1, 0.5, 0)
	dot.Size = UDim2.fromOffset(6, 6)
	dot.BackgroundColor3 = color
	dot.BorderSizePixel = 0
	dot.ZIndex = Z.Content + 2
	dot.Parent = header
	Corner(dot, 3)

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = string.upper(title)
	titleLabel.TextColor3 = NullUI.Theme.TextDim
	titleLabel.TextSize = 12
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.Position = UDim2.fromOffset(15, 0)
	titleLabel.Size = UDim2.new(1, -15, 1, 0)
	titleLabel.ZIndex = Z.Content + 2
	titleLabel.Parent = header

	local iconsRow = Instance.new("Frame")
	iconsRow.Name = "Icons"
	iconsRow.BackgroundTransparency = 1
	iconsRow.Position = UDim2.fromOffset(0, HEADER_H + GAP1)
	iconsRow.Size = UDim2.new(1, 0, 0, ICON_SIZE)
	iconsRow.ZIndex = Z.Content + 1
	iconsRow.Parent = card

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.Padding = UDim.new(0, ROW_GAP)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = iconsRow

	for i, iconAsset in ipairs(icons) do
		local slot = Instance.new("Frame")
		slot.Name = "Slot" .. i
		slot.BackgroundColor3 = Color3.new(1, 1, 1)
		slot.BackgroundTransparency = 0.95
		slot.BorderSizePixel = 0
		slot.ClipsDescendants = true
		slot.Size = UDim2.new(1 / 3, -ROW_GAP * 2 / 3, 1, 0)
		slot.LayoutOrder = i
		slot.ZIndex = Z.Content + 2
		slot.Parent = iconsRow
		Corner(slot, NullUI.Theme.CornerRadiusSm)
		Stroke(slot, Color3.new(1, 1, 1), 1, 0.94)

		local img = Instance.new("ImageLabel")
		img.BackgroundTransparency = 1
		img.Image = ResolveIcon(iconAsset)
		img.ImageColor3 = color
		img.ScaleType = Enum.ScaleType.Fit
		img.Position = UDim2.fromOffset(8, 8)
		img.Size = UDim2.new(1, -16, 1, -16)
		img.ZIndex = Z.Content + 3
		img.Parent = slot
	end

	local btn = Instance.new("TextButton")
	btn.Name = "EquipButton"
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.BackgroundColor3 = Color3.new(1, 1, 1)
	btn.BackgroundTransparency = 0.92
	btn.BorderSizePixel = 0
	btn.Position = UDim2.fromOffset(0, HEADER_H + GAP1 + ICON_SIZE + GAP2)
	btn.Size = UDim2.new(1, 0, 0, BUTTON_H)
	btn.ZIndex = Z.Content + 1
	btn.Parent = card
	Corner(btn, 8)

	local btnLabel = Instance.new("TextLabel")
	btnLabel.BackgroundTransparency = 1
	btnLabel.FontFace = NullUI.Theme.Font
	btnLabel.Text = buttonText
	btnLabel.TextColor3 = NullUI.Theme.Text
	btnLabel.TextSize = 12
	btnLabel.Size = UDim2.fromScale(1, 1)
	btnLabel.ZIndex = Z.Content + 2
	btnLabel.Parent = btn

	btn.MouseEnter:Connect(function()
		Tween(btn, { BackgroundTransparency = 0.85 }, 0.12)
	end)
	btn.MouseLeave:Connect(function()
		Tween(btn, { BackgroundTransparency = 0.92 }, 0.12)
	end)
	btn.MouseButton1Click:Connect(function()
		Tween(btn, { BackgroundTransparency = 0.7 }, 0.08)
		task.delay(0.08, function()
			if btn.Parent then Tween(btn, { BackgroundTransparency = 0.85 }, 0.15) end
		end)
		if opts.Callback then task.spawn(opts.Callback) end
	end)

	return { Instance = card, Destroy = function() card:Destroy() end }
end

function Tab:AddInfoGrid(opts)
	opts = opts or {}
	local title = opts.Title or "Info"
	local hasDesc = opts.Description and opts.Description ~= ""
	local items = opts.Items or {}
	local color = opts.Color
	local columns = opts.Columns or 2

	local PAD = 12
	local HEADER_H = hasDesc and 32 or 16
	local CHIP_H = 38
	local GRID_GAP = 8
	local rows = math.ceil(#items / columns)
	local gridH = rows > 0 and (rows * CHIP_H + (rows - 1) * GRID_GAP) or 0
	local height = PAD * 2 + HEADER_H + (rows > 0 and (10 + gridH) or 0)

	local card = BaseCard(self._page, height)
	self._window:_RegisterSearchable(self, title, card)

	local leftInset = 0
	if color then
		local accent = Instance.new("Frame")
		accent.Name = "Accent"
		accent.BackgroundColor3 = color
		accent.BorderSizePixel = 0
		accent.Size = UDim2.new(0, 3, 1, -12)
		accent.Position = UDim2.fromOffset(0, 6)
		accent.ZIndex = Z.Content + 1
		accent.Parent = card
		Corner(accent, 1.5)
		leftInset = 6
	end

	local body = Instance.new("Frame")
	body.Name = "Content"
	body.BackgroundTransparency = 1
	body.BorderSizePixel = 0
	body.Position = UDim2.fromOffset(PAD + leftInset, PAD)
	body.Size = UDim2.new(1, -(PAD * 2 + leftInset), 1, -PAD * 2)
	body.ZIndex = Z.Content + 1
	body.Parent = card

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Position = UDim2.fromOffset(0, 0)
	titleLabel.Size = UDim2.new(1, 0, 0, 16)
	titleLabel.ZIndex = Z.Content + 1
	titleLabel.Parent = body

	if hasDesc then
		local descLabel = Instance.new("TextLabel")
		descLabel.BackgroundTransparency = 1
		descLabel.FontFace = NullUI.Theme.FontRegular
		descLabel.Text = opts.Description
		descLabel.TextColor3 = NullUI.Theme.TextDim
		descLabel.TextSize = 12
		descLabel.TextWrapped = false
		descLabel.TextTruncate = Enum.TextTruncate.AtEnd
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextYAlignment = Enum.TextYAlignment.Top
		descLabel.Position = UDim2.fromOffset(0, 18)
		descLabel.Size = UDim2.new(1, 0, 0, 14)
		descLabel.ZIndex = Z.Content + 1
		descLabel.Parent = body
	end

	local chipValues = {}

	if rows > 0 then
		local grid = Instance.new("Frame")
		grid.Name = "Grid"
		grid.BackgroundTransparency = 1
		grid.Position = UDim2.fromOffset(0, HEADER_H + 10)
		grid.Size = UDim2.new(1, 0, 0, gridH)
		grid.ZIndex = Z.Content + 1
		grid.Parent = body

		local gridLayout = Instance.new("UIGridLayout")
		gridLayout.CellPadding = UDim2.fromOffset(GRID_GAP, GRID_GAP)
		gridLayout.FillDirectionMaxCells = columns
		gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
		gridLayout.Parent = grid

		local function relayout()
			local w = grid.AbsoluteSize.X / GetUIScale()
			if w <= 0 then return end
			local cellW = (w - GRID_GAP * (columns - 1)) / columns
			gridLayout.CellSize = UDim2.fromOffset(cellW, CHIP_H)
		end
		grid:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
		task.defer(relayout)

		for i, item in ipairs(items) do
			local chip = Instance.new("Frame")
			chip.Name = "Chip" .. i
			chip.BackgroundColor3 = Color3.new(1, 1, 1)
			chip.BackgroundTransparency = 0.95
			chip.BorderSizePixel = 0
			chip.LayoutOrder = i
			chip.ZIndex = Z.Content + 2
			chip.Parent = grid
			Corner(chip, 6)

			local chipPad = Instance.new("UIPadding")
			chipPad.PaddingTop = UDim.new(0, 6)
			chipPad.PaddingBottom = UDim.new(0, 5)
			chipPad.PaddingLeft = UDim.new(0, 8)
			chipPad.PaddingRight = UDim.new(0, 8)
			chipPad.Parent = chip

			local labelLabel = Instance.new("TextLabel")
			labelLabel.BackgroundTransparency = 1
			labelLabel.FontFace = NullUI.Theme.Font
			labelLabel.Text = tostring(item.Label or "")
			labelLabel.TextColor3 = NullUI.Theme.Text
			labelLabel.TextSize = 12
			labelLabel.TextXAlignment = Enum.TextXAlignment.Left
			labelLabel.TextTruncate = Enum.TextTruncate.AtEnd
			labelLabel.Size = UDim2.new(1, 0, 0, 15)
			labelLabel.ZIndex = Z.Content + 3
			labelLabel.Parent = chip

			local valueLabel = Instance.new("TextLabel")
			valueLabel.Name = "Value"
			valueLabel.BackgroundTransparency = 1
			valueLabel.FontFace = NullUI.Theme.FontRegular
			valueLabel.Text = tostring(item.Value or "")
			valueLabel.TextColor3 = NullUI.Theme.TextDim
			valueLabel.TextSize = 11
			valueLabel.TextXAlignment = Enum.TextXAlignment.Left
			valueLabel.TextTruncate = Enum.TextTruncate.AtEnd
			valueLabel.Position = UDim2.fromOffset(0, 15)
			valueLabel.Size = UDim2.new(1, 0, 0, 12)
			valueLabel.ZIndex = Z.Content + 3
			valueLabel.Parent = chip

			if item.Label then chipValues[item.Label] = valueLabel end
		end
	end

	return {
		Instance = card,
		SetValue = function(_, label, value)
			local lbl = chipValues[label]
			if lbl then lbl.Text = tostring(value) end
		end,
		Destroy = function() card:Destroy() end,
	}
end

function Tab:AddSystemInfoGrid(opts)
	opts = opts or {}
	local Stats = game:GetService("Stats")
	local LocalPlayer = Players.LocalPlayer

	local runCount = BumpRunCount()

	local grid = self:AddInfoGrid({
		Title       = opts.Title or "System Info",
		Description = opts.Description,
		Color       = opts.Color,
		Columns     = opts.Columns or 2,
		Items = {
			{ Label = "FPS",           Value = "--" },
			{ Label = "Ping",          Value = "-- ms" },
			{ Label = "Executor",      Value = GetExecutorName() },
			{ Label = "Executions",    Value = tostring(runCount) },
			{ Label = "Server Region", Value = "Unknown" },
			{ Label = "Time of Day",   Value = "--:--" },
		},
	})

	local frames = 0
	local lastFpsUpdate = os.clock()
	self._janitor:Add(RunService.Heartbeat:Connect(function()
		frames = frames + 1
		local now = os.clock()
		local elapsed = now - lastFpsUpdate
		if elapsed >= 1 then
			grid:SetValue("FPS", math.floor(frames / elapsed + 0.5))
			frames = 0
			lastFpsUpdate = now
		end
	end))

	local alive = true
	self._janitor:Add(function() alive = false end)

	task.spawn(function()
		while alive and grid.Instance.Parent do
			pcall(function()
				local ping = 0
				pcall(function()
					ping = math.clamp(Stats.Network.ServerStatsItem["Data Ping"]:GetValue(), 0, 9999)
				end)
				grid:SetValue("Ping", math.floor(ping) .. " ms")

				local h = tonumber(os.date("%H"))
				local m = tonumber(os.date("%M"))
				grid:SetValue("Time of Day", FormatClock(h * 60 + m))
			end)
			task.wait(1)
		end
	end)

	task.spawn(function()
		local ok, region = pcall(function()
			return game:GetService("LocalizationService"):GetCountryRegionForPlayerAsync(LocalPlayer)
		end)
		if ok and region and alive then grid:SetValue("Server Region", region) end
	end)

	return grid
end

function Tab:AddActiveUsersGrid(opts)
	opts = opts or {}
	local service = opts.Service
	local interval = opts.Interval or 30

	local grid = self:AddInfoGrid({
		Title       = opts.Title or "Active Users",
		Description = opts.Description,
		Color       = opts.Color,
		Columns     = 1,
		Items = { { Label = "Active Now", Value = "--" } },
	})

	if not service then
		grid:SetValue("Active Now", "No Service configured")
		return grid
	end

	local alive = true
	self._janitor:Add(function() alive = false end)

	task.spawn(function()
		while alive and grid.Instance.Parent do
			service:Heartbeat()
			local count, err = service:GetActiveCount()
			if alive and grid.Instance.Parent then
				grid:SetValue("Active Now", count and tostring(count) or ("Error: " .. tostring(err)))
			end
			task.wait(interval)
		end
	end)

	return grid
end

function Tab:AddLeaderboard(opts)
	opts = opts or {}
	local jan = self._janitor
	local service = opts.Service
	local interval = opts.Interval or 30
	local limit = math.clamp(opts.Limit or 5, 1, 50)
	local title = opts.Title or "Leaderboard"
	local hasDesc = opts.Description and opts.Description ~= ""

	local PAD = 12
	local HEADER_H = hasDesc and 32 or 16
	local ROW_H, ROW_GAP = 44, 6
	local listY = PAD + HEADER_H + 12
	local listH = limit * ROW_H + (limit - 1) * ROW_GAP
	local totalHeight = listY + listH + PAD

	local container = Instance.new("Frame")
	container.Name = "Leaderboard"
	container.BackgroundColor3 = NullUI.Theme.Surface
	container.BackgroundTransparency = 0.35
	container.BorderSizePixel = 0
	container.ClipsDescendants = true
	container.Size = UDim2.new(1, 0, 0, totalHeight)
	container.ZIndex = Z.Content
	container.Parent = self._page
	Corner(container, NullUI.Theme.CornerRadiusSm)
	Stroke(container, Color3.new(1, 1, 1), 1, 0.92)
	self._window:_RegisterSearchable(self, title, container)

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Position = UDim2.fromOffset(PAD, PAD)
	titleLabel.Size = UDim2.new(1, -PAD * 2 - 32, 0, 16)
	titleLabel.ZIndex = Z.Content + 1
	titleLabel.Parent = container

	if hasDesc then
		local descLabel = Instance.new("TextLabel")
		descLabel.BackgroundTransparency = 1
		descLabel.FontFace = NullUI.Theme.FontRegular
		descLabel.Text = opts.Description
		descLabel.TextColor3 = NullUI.Theme.TextDim
		descLabel.TextSize = 12
		descLabel.TextWrapped = true
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextYAlignment = Enum.TextYAlignment.Top
		descLabel.Position = UDim2.fromOffset(PAD, PAD + 18)
		descLabel.Size = UDim2.new(1, -PAD * 2 - 32, 0, 14)
		descLabel.ZIndex = Z.Content + 1
		descLabel.Parent = container
	end

	local revealMe = opts.RevealByDefault == true

	local revealBtn = Instance.new("TextButton")
	revealBtn.Name = "RevealToggle"
	revealBtn.Text = ""
	revealBtn.AutoButtonColor = false
	revealBtn.BackgroundColor3 = Color3.new(1, 1, 1)
	revealBtn.BackgroundTransparency = 1
	revealBtn.BorderSizePixel = 0
	revealBtn.AnchorPoint = Vector2.new(1, 0)
	revealBtn.Position = UDim2.new(1, -PAD, 0, PAD - 4)
	revealBtn.Size = UDim2.fromOffset(24, 24)
	revealBtn.ZIndex = Z.Content + 2
	revealBtn.Parent = container
	Corner(revealBtn, 7)

	local revealIcon = Instance.new("ImageLabel")
	revealIcon.BackgroundTransparency = 1
	revealIcon.Image = ResolveIcon(revealMe and "eye" or "eye-off")
	revealIcon.ImageColor3 = NullUI.Theme.TextDim
	revealIcon.Size = UDim2.fromOffset(14, 14)
	revealIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	revealIcon.Position = UDim2.fromScale(0.5, 0.5)
	revealIcon.ZIndex = Z.Content + 3
	revealIcon.Parent = revealBtn

	jan:Add(revealBtn.MouseEnter:Connect(function()
		Tween(revealBtn, { BackgroundTransparency = 0.9 }, 0.12)
		Tween(revealIcon, { ImageColor3 = NullUI.Theme.Text }, 0.12)
	end))
	jan:Add(revealBtn.MouseLeave:Connect(function()
		Tween(revealBtn, { BackgroundTransparency = 1 }, 0.12)
		Tween(revealIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
	end))

	local divider = Instance.new("Frame")
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.92
	divider.BorderSizePixel = 0
	divider.Position = UDim2.fromOffset(0, PAD + HEADER_H + 8)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.ZIndex = Z.Content + 1
	divider.Parent = container

	local list = Instance.new("Frame")
	list.Name = "Rows"
	list.BackgroundTransparency = 1
	list.Position = UDim2.fromOffset(PAD, listY)
	list.Size = UDim2.new(1, -PAD * 2, 0, listH)
	list.ZIndex = Z.Content + 1
	list.Parent = container

	local listLayout = Instance.new("UIListLayout")
	listLayout.Padding = UDim.new(0, ROW_GAP)
	listLayout.SortOrder = Enum.SortOrder.LayoutOrder
	listLayout.Parent = list

	local emptyLabel = Instance.new("TextLabel")
	emptyLabel.BackgroundTransparency = 1
	emptyLabel.FontFace = NullUI.Theme.FontRegular
	emptyLabel.Text = "No one's run this yet"
	emptyLabel.TextColor3 = NullUI.Theme.TextDim
	emptyLabel.TextSize = 12
	emptyLabel.Position = UDim2.fromOffset(PAD, listY + 10)
	emptyLabel.Size = UDim2.new(1, -PAD * 2, 0, 16)
	emptyLabel.Visible = false
	emptyLabel.ZIndex = Z.Content + 1
	emptyLabel.Parent = container

	local RANK_COLORS = {
		[1] = Color3.fromRGB(255, 196, 64),
		[2] = Color3.fromRGB(203, 209, 217),
		[3] = Color3.fromRGB(205, 141, 92),
	}
	local RANK_ICONS = { [1] = "crown", [2] = "medal", [3] = "medal" }

	local function formatSeconds(total)
		total = math.floor(total or 0)
		local h = math.floor(total / 3600)
		local m = math.floor((total % 3600) / 60)
		if h > 0 then return string.format("%dh %dm", h, m) end
		if m > 0 then return string.format("%dm", m) end
		return string.format("%ds", total)
	end

	local function fallbackLabel(identity)
		local tag = (identity or ""):gsub("-", ""):sub(1, 4):upper()
		return "Player-" .. (tag ~= "" and tag or "????")
	end

	local rowFrames = {}
	local function clearRows()
		for _, f in ipairs(rowFrames) do f:Destroy() end
		table.clear(rowFrames)
	end

	local function buildRow(index, item)
		local rankColor = RANK_COLORS[index]

		local row = Instance.new("Frame")
		row.Name = "Row" .. index
		row.Active = true
		row.BackgroundColor3 = Color3.new(1, 1, 1)
		row.BackgroundTransparency = item.IsYou and 0.9 or 0.96
		row.BorderSizePixel = 0
		row.LayoutOrder = index
		row.Size = UDim2.new(1, 0, 0, ROW_H)
		row.ZIndex = Z.Content + 2
		row.Parent = list
		Corner(row, NullUI.Theme.CornerRadiusSm)
		Stroke(row, Color3.new(1, 1, 1), 1, item.IsYou and 0.88 or 0.94)

		local baseTransparency = row.BackgroundTransparency
		row.MouseEnter:Connect(function() Tween(row, { BackgroundTransparency = baseTransparency - 0.05 }, 0.12) end)
		row.MouseLeave:Connect(function() Tween(row, { BackgroundTransparency = baseTransparency }, 0.12) end)

		local rowPad = Instance.new("UIPadding")
		rowPad.PaddingLeft = UDim.new(0, 10)
		rowPad.PaddingRight = UDim.new(0, 10)
		rowPad.Parent = row

		local badge = Instance.new("Frame")
		badge.AnchorPoint = Vector2.new(0, 0.5)
		badge.Position = UDim2.new(0, 0, 0.5, 0)
		badge.Size = UDim2.fromOffset(28, 28)
		badge.BackgroundColor3 = Color3.new(1, 1, 1)
		badge.BackgroundTransparency = 0.94
		badge.BorderSizePixel = 0
		badge.ZIndex = Z.Content + 3
		badge.Parent = row
		Corner(badge, 14)
		Stroke(badge, Color3.new(1, 1, 1), 1, 0.9)

		if rankColor then
			local badgeIcon = Instance.new("ImageLabel")
			badgeIcon.BackgroundTransparency = 1
			badgeIcon.Image = ResolveIcon(RANK_ICONS[index])
			badgeIcon.ImageColor3 = rankColor
			badgeIcon.Size = UDim2.fromOffset(15, 15)
			badgeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			badgeIcon.Position = UDim2.fromScale(0.5, 0.5)
			badgeIcon.ZIndex = Z.Content + 4
			badgeIcon.Parent = badge
		else
			local badgeLabel = Instance.new("TextLabel")
			badgeLabel.BackgroundTransparency = 1
			badgeLabel.FontFace = NullUI.Theme.Font
			badgeLabel.Text = "#" .. tostring(index)
			badgeLabel.TextColor3 = NullUI.Theme.TextDim
			badgeLabel.TextSize = 11
			badgeLabel.Size = UDim2.fromScale(1, 1)
			badgeLabel.ZIndex = Z.Content + 4
			badgeLabel.Parent = badge
		end

		local avatarHolder = Instance.new("Frame")
		avatarHolder.AnchorPoint = Vector2.new(0, 0.5)
		avatarHolder.Position = UDim2.new(0, 34, 0.5, 0)
		avatarHolder.Size = UDim2.fromOffset(28, 28)
		avatarHolder.BackgroundColor3 = Color3.new(1, 1, 1)
		avatarHolder.BackgroundTransparency = 0.94
		avatarHolder.BorderSizePixel = 0
		avatarHolder.ClipsDescendants = true
		avatarHolder.ZIndex = Z.Content + 3
		avatarHolder.Parent = row
		Corner(avatarHolder, 14)
		Stroke(avatarHolder, Color3.new(1, 1, 1), 1, 0.85)

		if item.UserId and item.UserId ~= 0 then
			local avatarImg = Instance.new("ImageLabel")
			avatarImg.BackgroundTransparency = 1
			avatarImg.ScaleType = Enum.ScaleType.Crop
			avatarImg.Size = UDim2.fromScale(1, 1)
			avatarImg.ZIndex = Z.Content + 4
			avatarImg.Parent = avatarHolder
			task.spawn(function()
				local ok, content = pcall(
					Players.GetUserThumbnailAsync,
					Players,
					item.UserId,
					Enum.ThumbnailType.HeadShot,
					Enum.ThumbnailSize.Size48x48
				)
				if ok and content and avatarImg.Parent then
					avatarImg.Image = content
				end
			end)
		else
			local placeholder = Instance.new("ImageLabel")
			placeholder.BackgroundTransparency = 1
			placeholder.Image = ResolveIcon("user")
			placeholder.ImageColor3 = NullUI.Theme.TextDim
			placeholder.Size = UDim2.fromOffset(14, 14)
			placeholder.AnchorPoint = Vector2.new(0.5, 0.5)
			placeholder.Position = UDim2.fromScale(0.5, 0.5)
			placeholder.ZIndex = Z.Content + 4
			placeholder.Parent = avatarHolder
		end

		local nameLabel = Instance.new("TextLabel")
		nameLabel.BackgroundTransparency = 1
		nameLabel.FontFace = NullUI.Theme.Font
		nameLabel.Text = (item.NamePreview and item.NamePreview ~= "" and item.NamePreview or fallbackLabel(item.Identity))
			.. (item.IsYou and "  (You)" or "")
		nameLabel.TextColor3 = NullUI.Theme.Text
		nameLabel.TextSize = 13
		nameLabel.TextXAlignment = Enum.TextXAlignment.Left
		nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
		nameLabel.Position = UDim2.fromOffset(70, 0)
		nameLabel.Size = UDim2.new(1, -70 - 68, 1, 0)
		nameLabel.ZIndex = Z.Content + 3
		nameLabel.Parent = row

		local timeLabel = Instance.new("TextLabel")
		timeLabel.BackgroundTransparency = 1
		timeLabel.FontFace = NullUI.Theme.FontRegular
		timeLabel.Text = formatSeconds(item.Seconds)
		timeLabel.TextColor3 = NullUI.Theme.TextDim
		timeLabel.TextSize = 12
		timeLabel.TextXAlignment = Enum.TextXAlignment.Right
		timeLabel.AnchorPoint = Vector2.new(1, 0)
		timeLabel.Position = UDim2.new(1, 0, 0, 0)
		timeLabel.Size = UDim2.fromOffset(60, ROW_H)
		timeLabel.ZIndex = Z.Content + 3
		timeLabel.Parent = row

		return row
	end

	local function renderRows(items)
		clearRows()
		emptyLabel.Visible = #items == 0

		for i, item in ipairs(items) do
			if i > limit then break end
			table.insert(rowFrames, buildRow(i, item))
		end
	end

	renderRows({})

	if not service then
		return { Instance = container }
	end

	local function maskName(letters, stars)
		local name = LocalPlayer.Name or ""
		return name:sub(1, letters) .. stars
	end

	jan:Add(revealBtn.MouseButton1Click:Connect(function()
		revealMe = not revealMe
		revealIcon.Image = ResolveIcon(revealMe and "eye" or "eye-off")
		NullUI:Notify({
			Title = "Leaderboard",
			Text  = revealMe
				and "Your avatar and more of your name will show on the leaderboard."
				or "Back to anonymous -- only 2 letters of your name will show.",
			Type  = "info",
			Duration = 3,
		})
	end))

	local alive = true
	jan:Add(function() alive = false end)

	task.spawn(function()
		while alive and container.Parent do
			local payload = revealMe
				and { UserId = LocalPlayer.UserId, NamePreview = maskName(4, "*******") }
				or { UserId = 0, NamePreview = maskName(2, "********") }
			service:Heartbeat(payload)

			local items, err = service:GetLeaderboard(limit)
			if alive and container.Parent and items then
				for _, item in ipairs(items) do
					item.IsYou = item.Identity == service.Identity
				end
				renderRows(items)
			end
			task.wait(interval)
		end
	end)

	return { Instance = container }
end

function Tab:AddGradientCard(opts)
	opts = opts or {}
	local title = opts.Title or "Card"
	local hasDesc = opts.Description and opts.Description ~= ""
	local colorA = opts.ColorA or Color3.fromRGB(88, 101, 242)
	local colorB = opts.ColorB or Color3.fromRGB(52, 58, 138)
	local height = hasDesc and 56 or 44

	local card = Instance.new("Frame")
	card.Name = title .. "GradientCard"
	card.BackgroundColor3 = colorA
	card.BorderSizePixel = 0
	card.Size = UDim2.new(1, 0, 0, height)
	card.ZIndex = Z.Content
	card.Parent = self._page
	Corner(card, NullUI.Theme.CornerRadiusSm)

	local gradient = Instance.new("UIGradient")
	gradient.Color = ColorSequence.new(colorA, colorB)
	gradient.Rotation = 100
	gradient.Parent = card

	self._window:_RegisterSearchable(self, title, card)

	local PAD = 14
	local rightReserve = opts.Callback and 32 or PAD

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = Color3.new(1, 1, 1)
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Position = UDim2.fromOffset(PAD, hasDesc and 9 or 0)
	titleLabel.Size = UDim2.new(1, -(PAD + rightReserve), 0, 18)
	titleLabel.ZIndex = Z.Content + 1
	titleLabel.Parent = card

	if hasDesc then
		local descLabel = Instance.new("TextLabel")
		descLabel.BackgroundTransparency = 1
		descLabel.FontFace = NullUI.Theme.FontRegular
		descLabel.Text = opts.Description
		descLabel.TextColor3 = Color3.new(1, 1, 1)
		descLabel.TextTransparency = 0.3
		descLabel.TextSize = 12
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextTruncate = Enum.TextTruncate.AtEnd
		descLabel.Position = UDim2.fromOffset(PAD, 29)
		descLabel.Size = UDim2.new(1, -(PAD + rightReserve), 0, 14)
		descLabel.ZIndex = Z.Content + 1
		descLabel.Parent = card
	end

	if opts.Callback then
		local chev = Instance.new("ImageLabel")
		chev.BackgroundTransparency = 1
		chev.Image = ResolveIcon("chevron-right")
		chev.ImageColor3 = Color3.new(1, 1, 1)
		chev.ImageTransparency = 0.2
		chev.Size = UDim2.fromOffset(14, 14)
		chev.AnchorPoint = Vector2.new(1, 0.5)
		chev.Position = UDim2.new(1, -14, 0.5, 0)
		chev.ZIndex = Z.Content + 1
		chev.Parent = card

		local veil = Instance.new("Frame")
		veil.Name = "HoverVeil"
		veil.BackgroundColor3 = Color3.new(1, 1, 1)
		veil.BackgroundTransparency = 1
		veil.BorderSizePixel = 0
		veil.Size = UDim2.fromScale(1, 1)
		veil.ZIndex = Z.Content + 2
		veil.Parent = card
		Corner(veil, NullUI.Theme.CornerRadiusSm)

		local click = Instance.new("TextButton")
		click.Text = ""
		click.AutoButtonColor = false
		click.BackgroundTransparency = 1
		click.Size = UDim2.fromScale(1, 1)
		click.ZIndex = Z.Content + 3
		click.Parent = card

		click.MouseEnter:Connect(function()
			Tween(veil, { BackgroundTransparency = 0.9 }, 0.15)
			Tween(chev, { Position = UDim2.new(1, -10, 0.5, 0) }, 0.15)
		end)
		click.MouseLeave:Connect(function()
			Tween(veil, { BackgroundTransparency = 1 }, 0.15)
			Tween(chev, { Position = UDim2.new(1, -14, 0.5, 0) }, 0.15)
		end)
		click.MouseButton1Click:Connect(function()
			Tween(veil, { BackgroundTransparency = 0.8 }, 0.08)
			task.delay(0.08, function()
				if veil.Parent then Tween(veil, { BackgroundTransparency = 0.9 }, 0.15) end
			end)
			task.spawn(opts.Callback)
		end)
	end

	return { Instance = card, Destroy = function() card:Destroy() end }
end

function Tab:AddToggle(opts)
	opts = opts or {}
	local state = opts.Default == true
	local hasDesc = opts.Description and opts.Description ~= ""
	local height = hasDesc and 56 or 44
	local card = BaseCard(self._page, height)

	local textX = AddLeadingIcon(card, opts.Icon, height)
	AddTitleDesc(card, textX, 66, opts.Text or "Toggle", opts.Description, height)
	self._window:_RegisterSearchable(self, opts.Text or "Toggle", card)

	local switchBg = Instance.new("Frame")
	switchBg.AnchorPoint = Vector2.new(1, 0.5)
	switchBg.Position = UDim2.new(1, -14, 0.5, 0)
	switchBg.Size = UDim2.fromOffset(40, 22)
	switchBg.BackgroundColor3 = state and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(46, 50, 49)
	switchBg.BackgroundTransparency = state and 0 or 0.32
	switchBg.BorderSizePixel = 0
	switchBg.ZIndex = Z.Content + 1
	switchBg.Parent = card
	Corner(switchBg, 11)

	local switchStroke = Stroke(
		switchBg,
		state and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(205, 212, 209),
		1,
		state and 0.88 or 0.72
	)

	local switchGradient = Instance.new("UIGradient")
	switchGradient.Rotation = 90
	switchGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 255, 255)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(190, 198, 194)),
	})
	switchGradient.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, state and 0 or 0.76),
		NumberSequenceKeypoint.new(1, state and 0 or 0.94),
	})
	switchGradient.Parent = switchBg

	local switchScale = Instance.new("UIScale")
	switchScale.Scale = 1
	switchScale.Parent = switchBg

	local knob = Instance.new("Frame")
	knob.Size = UDim2.fromOffset(16, 16)
	knob.Position = state and UDim2.new(1, -19, 0.5, 0) or UDim2.new(0, 3, 0.5, 0)
	knob.AnchorPoint = Vector2.new(0, 0.5)
	knob.BackgroundColor3 = state and Color3.fromRGB(18, 18, 18) or Color3.fromRGB(226, 230, 228)
	knob.BackgroundTransparency = state and 0 or 0.06
	knob.BorderSizePixel = 0
	knob.ZIndex = Z.Content + 2
	knob.Parent = switchBg
	Corner(knob, 8)

	local click = Instance.new("TextButton")
	click.Text = ""
	click.AutoButtonColor = false
	click.BackgroundTransparency = 1
	click.Size = UDim2.fromScale(1, 1)
	click.ZIndex = Z.Content + 3
	click.Parent = card

	local function render()
		local anim = 0.28
		local style, dir = Enum.EasingStyle.Quint, Enum.EasingDirection.InOut
		Tween(switchBg, {
			BackgroundColor3 = state and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(46, 50, 49),
			BackgroundTransparency = state and 0 or 0.32,
		}, anim, style, dir)
		Tween(switchStroke, {
			Color = state and Color3.fromRGB(255, 255, 255) or Color3.fromRGB(205, 212, 209),
			Transparency = state and 0.88 or 0.72,
		}, anim, style, dir)
		switchGradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, state and 0 or 0.76),
			NumberSequenceKeypoint.new(1, state and 0 or 0.94),
		})
		Tween(knob, {
			BackgroundColor3 = state and Color3.fromRGB(18, 18, 18) or Color3.fromRGB(226, 230, 228),
			BackgroundTransparency = state and 0 or 0.06,
			Position = state and UDim2.new(1, -19, 0.5, 0) or UDim2.new(0, 3, 0.5, 0),
		}, anim, style, dir)
	end

	local signal = MakeSignal()
	local function fireChanged(newState)
		if opts.Callback then task.spawn(opts.Callback, newState) end
		signal.Fire(newState)
	end

	local locked = opts.Locked == true
	click.MouseButton1Click:Connect(function()
		if locked then return end
		Tween(switchScale, { Scale = 0.91 }, 0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		task.delay(0.08, function()
			if switchScale.Parent then
				Tween(switchScale, { Scale = 1 }, 0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
			end
		end)
		state = not state
		render()
		fireChanged(state)
	end)

	card.MouseEnter:Connect(function()
		if not locked then
			Tween(card, { BackgroundTransparency = 0.93 }, 0.15)
			if not state then
				Tween(switchStroke, { Transparency = 0.55 }, 0.15)
				Tween(switchBg, { BackgroundTransparency = 0.24 }, 0.15)
			end
		end
	end)
	card.MouseLeave:Connect(function()
		Tween(card, { BackgroundTransparency = 0.96 }, 0.15)
		if not state then
			Tween(switchStroke, { Transparency = 0.72 }, 0.15)
			Tween(switchBg, { BackgroundTransparency = 0.32 }, 0.15)
		end
	end)

	return RegisterFlag(opts, {
		Instance = card,
		Set = function(_, value, silent)
			state = value == true
			render()
			if not silent then fireChanged(state) end
		end,
		Get = function() return state end,
		SetLocked = function(_, v)
			locked = v == true
			card.BackgroundTransparency = locked and 0.98 or 0.96
		end,
		OnChanged = function(_, fn) return signal.Connect(fn) end,
		Destroy = function() signal.Clear(); card:Destroy() end,
	}, "Toggle")
end

function Tab:AddSlider(opts)
	opts = opts or {}
	local min = tonumber(opts.Min) or 0
	local max = tonumber(opts.Max) or 100
	if max < min then min, max = max, min end
	local increment = tonumber(opts.Increment) or 1
	local value = math.clamp(tonumber(opts.Default) or min, min, max)

	local hasDesc = opts.Description and opts.Description ~= ""
	local jan = self._janitor

	local card = BaseCard(self._page, hasDesc and 76 or 56)
	local textX = AddLeadingIcon(card, opts.Icon, 24)
	local leadingIcon = card:FindFirstChild("LeadingIcon")
	if leadingIcon then
		leadingIcon.AnchorPoint = Vector2.new(0, 0)
		leadingIcon.Position = UDim2.fromOffset(14, 9)
	end

	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.FontFace = NullUI.Theme.Font
	label.Text = opts.Text or "Slider"
	label.TextColor3 = NullUI.Theme.Text
	label.TextSize = 14
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Position = UDim2.fromOffset(textX, 8)
	label.Size = UDim2.new(1, -(textX + 76), 0, 18)
	label.ZIndex = Z.Content + 1
	label.Parent = card
	self._window:_RegisterSearchable(self, opts.Text or "Slider", card)

	local descLabel
	if hasDesc then
		descLabel = Instance.new("TextLabel")
		descLabel.BackgroundTransparency = 1
		descLabel.FontFace = NullUI.Theme.FontRegular
		descLabel.Text = opts.Description
		descLabel.TextColor3 = NullUI.Theme.TextDim
		descLabel.TextSize = 12
		descLabel.TextWrapped = true
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextYAlignment = Enum.TextYAlignment.Top
		descLabel.AutomaticSize = Enum.AutomaticSize.Y
		descLabel.Position = UDim2.fromOffset(textX, 26)
		descLabel.Size = UDim2.new(1, -(textX + 14), 0, 14)
		descLabel.ZIndex = Z.Content + 1
		descLabel.Parent = card
	end

	local valueLabel = Instance.new("TextLabel")
	valueLabel.BackgroundTransparency = 1
	valueLabel.FontFace = NullUI.Theme.FontRegular
	valueLabel.Text = FormatNumber(value) .. (opts.Suffix or "")
	valueLabel.TextColor3 = NullUI.Theme.TextDim
	valueLabel.TextSize = 13
	valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	valueLabel.AnchorPoint = Vector2.new(1, 0)
	valueLabel.Position = UDim2.new(1, -14, 0, 8)
	valueLabel.Size = UDim2.fromOffset(62, 18)
	valueLabel.ZIndex = Z.Content + 1
	valueLabel.Parent = card

	local track = Instance.new("Frame")
	track.Position = UDim2.new(0, 14, 1, -20)
	track.Size = UDim2.new(1, -28, 0, 6)
	track.BackgroundColor3 = Color3.new(1, 1, 1)
	track.BackgroundTransparency = 0.91
	track.BorderSizePixel = 0
	track.ZIndex = Z.Content + 1
	track.Parent = card
	Corner(track, 3)

	local fill = Instance.new("Frame")
	fill.BackgroundColor3 = Color3.new(1, 1, 1)
	fill.BackgroundTransparency = 0
	fill.BorderSizePixel = 0
	fill.Size = UDim2.new(SafeAlpha(value, min, max), 0, 1, 0)
	fill.ZIndex = Z.Content + 2
	fill.Parent = track
	Corner(fill, 3)

	local knob = Instance.new("Frame")
	knob.AnchorPoint = Vector2.new(0.5, 0.5)
	knob.Position = UDim2.new(SafeAlpha(value, min, max), 0, 0.5, 0)
	knob.Size = UDim2.fromOffset(12, 12)
	knob.BackgroundColor3 = Color3.new(1, 1, 1)
	knob.BackgroundTransparency = 0
	knob.BorderSizePixel = 0
	knob.ZIndex = Z.Content + 3
	knob.Parent = track
	Corner(knob, 6)
	Stroke(knob, Color3.fromRGB(16, 16, 16), 2, 0)

	if hasDesc then
		local lastW = -1
		local function relayout()
			local w = card.AbsoluteSize.X / GetUIScale()
			if w <= 0 or math.abs(w - lastW) < 1 then return end
			lastW = w
			local _, h = MeasureText(opts.Description, 12, math.max(w - textX - 14, 40))
			card.Size = UDim2.new(1, 0, 0, math.max(76, 26 + h + 8 + 20))
		end
		card:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayout)
		task.defer(relayout)
	end

	local function setVisual(alpha, animated, duration)
		if animated then
			Tween(fill, { Size = UDim2.new(alpha, 0, 1, 0) }, duration or 0.16)
			Tween(knob, { Position = UDim2.new(alpha, 0, 0.5, 0) }, duration or 0.16)
		else
			fill.Size = UDim2.new(alpha, 0, 1, 0)
			knob.Position = UDim2.new(alpha, 0, 0.5, 0)
		end
	end

	local targetAlpha = SafeAlpha(value, min, max)
	local visualAlpha = targetAlpha

	local signal = MakeSignal()
	local function fireChanged(v)
		if opts.Callback then task.spawn(opts.Callback, v) end
		signal.Fire(v)
	end

	local function setValueLabel()
		valueLabel.Text = FormatNumber(value) .. (opts.Suffix or "")
	end

	local function moveTo(newValue, animated)
		value = math.clamp(newValue, min, max)
		local alpha = SafeAlpha(value, min, max)
		targetAlpha = alpha
		visualAlpha = alpha
		setValueLabel()
		setVisual(alpha, animated ~= false, 0.18)
	end

	local dragging = false
	local followConn = nil

	local function updateFromX(xPos)
		if track.AbsoluteSize.X <= 0 then return end
		targetAlpha = math.clamp((xPos - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		local raw = min + targetAlpha * (max - min)
		local newValue = SnapToIncrement(raw, min, max, increment)
		if newValue ~= value then
			value = newValue
			setValueLabel()
			fireChanged(value)
		end
	end

	local SLIDER_SMOOTH = 22

	local function stopFollow()
		if followConn then
			followConn:Disconnect()
			followConn = nil
		end
	end

	local hitBox = Instance.new("TextButton")
	hitBox.Name = "SliderHitBox"
	hitBox.Text = ""
	hitBox.AutoButtonColor = false
	hitBox.BackgroundTransparency = 1
	hitBox.AnchorPoint = Vector2.new(0.5, 0.5)
	hitBox.Position = UDim2.fromScale(0.5, 0.5)
	hitBox.Size = UDim2.new(1, 8, 0, 26)
	hitBox.ZIndex = Z.Content + 4
	hitBox.Parent = track

	jan:Add(hitBox.InputBegan:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		dragging = true
		updateFromX(input.Position.X)

		stopFollow()
		followConn = RunService.RenderStepped:Connect(function(dt)
			if not track.Parent then stopFollow() return end
			local a = 1 - math.exp(-SLIDER_SMOOTH * dt)
			visualAlpha = visualAlpha + (targetAlpha - visualAlpha) * a
			if math.abs(targetAlpha - visualAlpha) < 0.001 then
				visualAlpha = targetAlpha
			end
			setVisual(visualAlpha, false)
		end)
		jan:Add(followConn)
	end))

	jan:Add(UserInputService.InputChanged:Connect(function(input)
		if not dragging then return end
		if input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch then
			updateFromX(input.Position.X)
		end
	end))

	jan:Add(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType ~= Enum.UserInputType.MouseButton1
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if not dragging then return end
		dragging = false
		stopFollow()
		targetAlpha = SafeAlpha(value, min, max)
		visualAlpha = targetAlpha
		setVisual(targetAlpha, true, 0.12)
	end))

	return RegisterFlag(opts, {
		Instance = card,
		Set = function(_, v, silent)
			moveTo(SnapToIncrement(tonumber(v) or min, min, max, increment), true)
			if not silent then fireChanged(value) end
		end,
		Get = function() return value end,
		SetRange = function(_, newMin, newMax)
			min, max = newMin, newMax
			moveTo(math.clamp(value, min, max), true)
		end,
		OnChanged = function(_, fn) return signal.Connect(fn) end,
		Destroy = function() stopFollow(); signal.Clear(); card:Destroy() end,
	}, "Slider")
end

local function ComputePopupPosition(window, card, w, h)
	local s = GetUIScale()
	local realW, realH = w * s, h * s

	local view = ViewportSize()
	local winPos = window.AbsolutePosition
	local winSize = window.AbsoluteSize
	local cardPos = card.AbsolutePosition

	local px = winPos.X + winSize.X + 12
	if px + realW > view.X - 8 then
		px = winPos.X - realW - 12
	end
	px = SafeClamp(px, 8, view.X - realW - 8)

	local py = cardPos.Y - realH - 8
	py = SafeClamp(py, winPos.Y + 8, winPos.Y + winSize.Y - realH - 8)
	py = SafeClamp(py, 8, view.Y - realH - 8)

	return math.round(px / s), math.round(py / s)
end

function Tab:AddDropdown(opts)
	opts = opts or {}
	local options = opts.Options or {}
	local isMulti = opts.MultiSelect == true
	local hasDesc = opts.Description and opts.Description ~= ""
	local height = hasDesc and 56 or 44
	local jan = self._janitor

	local selected
	if isMulti then
		selected = {}
		if type(opts.Default) == "table" then
			for _, v in ipairs(opts.Default) do selected[v] = true end
		end
	else
		selected = opts.Default or options[1]
	end

	local signal = MakeSignal()
	local function fireChanged(newValue)
		if opts.Callback then task.spawn(opts.Callback, newValue) end
		signal.Fire(newValue)
	end

	local function getSelectedList()
		local list = {}
		for _, name in ipairs(options) do
			if isMulti and selected[name] then table.insert(list, name) end
		end
		return list
	end

	local function isOptionSelected(name)
		if isMulti then return selected[name] == true end
		return name == selected
	end

	local function formatValue()
		if isMulti then
			local list = getSelectedList()
			if #list == 0 then return "None" end
			if #list == 1 then return list[1] end
			return #list .. " selected"
		end
		return tostring(selected or "None")
	end

	local card = BaseCard(self._page, height)
	local textX = AddLeadingIcon(card, opts.Icon, height)

	AddTitleDesc(card, textX, 150, opts.Text or "Dropdown", opts.Description, height)
	self._window:_RegisterSearchable(self, opts.Text or "Dropdown", card)

	local valueLabel = Instance.new("TextLabel")
	valueLabel.BackgroundTransparency = 1
	valueLabel.FontFace = NullUI.Theme.FontRegular
	valueLabel.Text = formatValue()
	valueLabel.TextColor3 = NullUI.Theme.TextDim
	valueLabel.TextSize = 13
	valueLabel.TextTruncate = Enum.TextTruncate.AtEnd
	valueLabel.TextXAlignment = Enum.TextXAlignment.Right
	valueLabel.AnchorPoint = Vector2.new(1, 0.5)
	valueLabel.Position = UDim2.new(1, -34, 0.5, 0)
	valueLabel.Size = UDim2.fromOffset(120, height)
	valueLabel.ZIndex = Z.Content + 1
	valueLabel.Parent = card

	local chevron = Instance.new("ImageLabel")
	chevron.BackgroundTransparency = 1
	chevron.Image = ResolveIcon("chevron-down")
	chevron.ImageColor3 = NullUI.Theme.TextDim
	chevron.Size = UDim2.fromOffset(14, 14)
	chevron.AnchorPoint = Vector2.new(1, 0.5)
	chevron.Position = UDim2.new(1, -14, 0.5, 0)
	chevron.ZIndex = Z.Content + 1
	chevron.Parent = card

	local click = Instance.new("TextButton")
	click.Text = ""
	click.AutoButtonColor = false
	click.BackgroundTransparency = 1
	click.Size = UDim2.fromScale(1, 1)
	click.ZIndex = Z.Content + 3
	click.Parent = card

	local popupOpen = false
	local popupFrame, popupBackdrop, followConn, scrollConn
	local optionButtons = {}

	local function closePopup()
		if not popupOpen then return end
		popupOpen = false
		RegisterPopupClose(closePopup)
		Tween(chevron, { Rotation = 0 }, 0.15)

		if followConn then followConn:Disconnect(); followConn = nil end
		if scrollConn then scrollConn:Disconnect(); scrollConn = nil end
		table.clear(optionButtons)

		if popupBackdrop then popupBackdrop:Destroy(); popupBackdrop = nil end

		if popupFrame then
			local pf = popupFrame
			popupFrame = nil
			Tween(pf, { Size = UDim2.new(0, pf.Size.X.Offset, 0, 0) }, 0.4,
				Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			Tween(pf, { BackgroundTransparency = 1 }, 0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			task.delay(0.4, function() if pf then pf:Destroy() end end)
		end
	end

	local function refreshOptionVisual(name)
		local entry = optionButtons[name]
		if not entry then return end
		local sel = isOptionSelected(name)
		Tween(entry.button, { BackgroundTransparency = sel and 0.9 or 1 }, 0.1)
		Tween(entry.label, { TextColor3 = sel and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.1)
		if entry.check then
			Tween(entry.check, { BackgroundTransparency = sel and 0.05 or 0.9 }, 0.1)
		end
		if entry.checkIcon then
			Tween(entry.checkIcon, { ImageTransparency = sel and 0 or 1 }, 0.1)
		end
	end

	local function openPopup()
		if popupOpen then return end
		popupOpen = true
		RegisterPopupOpen(closePopup)
		Tween(chevron, { Rotation = 180 }, 0.15)

		local root = NullUI._Root
		local mainWindow = self._window and self._window._gui or root

		local rowH, padV = 30, 12
		local contentH = #options * rowH + math.max(#options - 1, 0) * 2 + padV
		local targetHeight = math.min(contentH, 220)

		local popupW = 140
		for _, name in ipairs(options) do
			local w = MeasureText(tostring(name), 13, 1000)
			popupW = math.max(popupW, w + 56)
		end
		popupW = math.min(popupW, ViewportSize().X / GetUIScale() - 24)

		popupBackdrop = MakePopupBackdrop(closePopup)

		popupFrame = Instance.new("CanvasGroup")
		popupFrame.Name = "DropdownPopup"
		popupFrame.Active = true
		popupFrame.BackgroundColor3 = NullUI.Theme.Background
		popupFrame.BackgroundTransparency = 1
		popupFrame.BorderSizePixel = 0
		popupFrame.ZIndex = Z.Popup
		popupFrame.Size = UDim2.new(0, popupW, 0, 0)
		popupFrame.Parent = root
		Corner(popupFrame, 10)
		local popupStroke = Stroke(popupFrame, Color3.new(1, 1, 1), 1, 0.92)
		GlassLayer(popupFrame, 10, 0.985)

		local px, py = ComputePopupPosition(mainWindow, card, popupW, targetHeight)
		popupFrame.Position = UDim2.fromOffset(px, py)

		local optionsHolder = Instance.new("ScrollingFrame")
		optionsHolder.Name = "Options"
		optionsHolder.BackgroundTransparency = 1
		optionsHolder.BorderSizePixel = 0
		optionsHolder.Size = UDim2.fromScale(1, 1)
		optionsHolder.ScrollingDirection = Enum.ScrollingDirection.Y
		optionsHolder.ScrollBarThickness = 0
		optionsHolder.AutomaticCanvasSize = Enum.AutomaticSize.Y
		optionsHolder.CanvasSize = UDim2.new(0, 0, 0, 0)
		optionsHolder.ZIndex = Z.Popup + 1
		optionsHolder.Parent = popupFrame

		local optPad = Instance.new("UIPadding")
		optPad.PaddingTop = UDim.new(0, 6)
		optPad.PaddingBottom = UDim.new(0, 6)
		optPad.PaddingLeft = UDim.new(0, 6)
		optPad.PaddingRight = UDim.new(0, 6)
		optPad.Parent = optionsHolder

		local optLayout = Instance.new("UIListLayout")
		optLayout.Padding = UDim.new(0, 2)
		optLayout.SortOrder = Enum.SortOrder.LayoutOrder
		optLayout.Parent = optionsHolder

		AddScrollbar(optionsHolder)
		AddContentScrollThumb(optionsHolder, optLayout, popupFrame, {
			Add = function(_, conn) scrollConn = conn end,
		})

		for i, optionName in ipairs(options) do
			local optBtn = Instance.new("TextButton")
			optBtn.Text = ""
			optBtn.AutoButtonColor = false
			optBtn.BackgroundColor3 = Color3.new(1, 1, 1)
			optBtn.BackgroundTransparency = isOptionSelected(optionName) and 0.9 or 1
			optBtn.BorderSizePixel = 0
			optBtn.Size = UDim2.new(1, 0, 0, rowH)
			optBtn.LayoutOrder = i
			optBtn.ZIndex = Z.Popup + 2
			optBtn.Parent = optionsHolder
			Corner(optBtn, 8)

			local optLabel = Instance.new("TextLabel")
			optLabel.BackgroundTransparency = 1
			optLabel.FontFace = NullUI.Theme.FontRegular
			optLabel.Text = tostring(optionName)
			optLabel.TextColor3 = isOptionSelected(optionName) and NullUI.Theme.Text or NullUI.Theme.TextDim
			optLabel.TextSize = 13
			optLabel.TextXAlignment = Enum.TextXAlignment.Left
			optLabel.TextTruncate = Enum.TextTruncate.AtEnd
			optLabel.Position = UDim2.fromOffset(10, 0)
			optLabel.Size = UDim2.new(1, -34, 1, 0)
			optLabel.ZIndex = Z.Popup + 3
			optLabel.Parent = optBtn

			local entry = { button = optBtn, label = optLabel }

			if isMulti then
				local check = Instance.new("Frame")
				check.Name = "Check"
				check.AnchorPoint = Vector2.new(1, 0.5)
				check.Position = UDim2.new(1, -10, 0.5, 0)
				check.Size = UDim2.fromOffset(14, 14)
				check.BackgroundColor3 = Color3.new(1, 1, 1)
				check.BackgroundTransparency = isOptionSelected(optionName) and 0.05 or 0.9
				check.BorderSizePixel = 0
				check.ZIndex = Z.Popup + 3
				check.Parent = optBtn
				Corner(check, 4)
				Stroke(check, Color3.new(1, 1, 1), 1, 0.75)

				local checkIcon = Instance.new("ImageLabel")
				checkIcon.Name = "Icon"
				checkIcon.BackgroundTransparency = 1
				checkIcon.Image = ResolveIcon("check")
				checkIcon.ImageColor3 = NullUI.Theme.Background
				checkIcon.ImageTransparency = isOptionSelected(optionName) and 0 or 1
				checkIcon.Size = UDim2.fromOffset(10, 10)
				checkIcon.AnchorPoint = Vector2.new(0.5, 0.5)
				checkIcon.Position = UDim2.fromScale(0.5, 0.5)
				checkIcon.ZIndex = Z.Popup + 4
				checkIcon.Parent = check

				entry.check = check
				entry.checkIcon = checkIcon
			elseif isOptionSelected(optionName) then
				local check = Instance.new("ImageLabel")
				check.Name = "SingleCheck"
				check.BackgroundTransparency = 1
				check.Image = ResolveIcon("check")
				check.ImageColor3 = NullUI.Theme.Text
				check.Size = UDim2.fromOffset(14, 14)
				check.AnchorPoint = Vector2.new(1, 0.5)
				check.Position = UDim2.new(1, -10, 0.5, 0)
				check.ZIndex = Z.Popup + 3
				check.Parent = optBtn
			end

			optionButtons[optionName] = entry

			optBtn.MouseEnter:Connect(function()
				if not isOptionSelected(optionName) then
					Tween(optBtn, { BackgroundTransparency = 0.85 }, 0.1)
				end
			end)
			optBtn.MouseLeave:Connect(function()
				if not isOptionSelected(optionName) then
					Tween(optBtn, { BackgroundTransparency = 1 }, 0.1)
				end
			end)

			optBtn.MouseButton1Click:Connect(function()
				if isMulti then
					selected[optionName] = (not selected[optionName]) or nil
					refreshOptionVisual(optionName)
					valueLabel.Text = formatValue()
					fireChanged(getSelectedList())
				else
					selected = optionName
					valueLabel.Text = formatValue()
					fireChanged(optionName)
					closePopup()
				end
			end)
		end

		Tween(popupFrame, {
			Size = UDim2.new(0, popupW, 0, targetHeight),
			BackgroundTransparency = 0.15,
		}, 0.44, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		Tween(popupStroke, { Transparency = 0.85 }, 0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

		followConn = RunService.RenderStepped:Connect(function()
			if not popupFrame or not card.Parent then return end
			local nx, ny = ComputePopupPosition(mainWindow, card, popupW, targetHeight)
			popupFrame.Position = UDim2.fromOffset(nx, ny)
		end)
		jan:Add(followConn)
	end

	click.MouseButton1Click:Connect(function()
		if popupOpen then closePopup() else openPopup() end
	end)

	card.MouseEnter:Connect(function() Tween(card, { BackgroundTransparency = 0.93 }, 0.15) end)
	card.MouseLeave:Connect(function() Tween(card, { BackgroundTransparency = 0.96 }, 0.15) end)

	return RegisterFlag(opts, {
		Instance = card,
		Set = function(_, v, silent)
			if isMulti then
				selected = {}
				if type(v) == "table" then
					for _, name in ipairs(v) do selected[name] = true end
				end
			else
				selected = v
			end
			valueLabel.Text = formatValue()
			for name in pairs(optionButtons) do refreshOptionVisual(name) end
			if not silent then
				fireChanged(isMulti and getSelectedList() or selected)
			end
		end,
		Get = function()
			if isMulti then return getSelectedList() end
			return selected
		end,
		SetOptions = function(_, newOptions)
			options = newOptions or {}
			closePopup()
			valueLabel.Text = formatValue()
		end,
		Refresh = function(_, newOptions)
			options = newOptions or options
			closePopup()
			valueLabel.Text = formatValue()
		end,
		OnChanged = function(_, fn) return signal.Connect(fn) end,
		Destroy = function() closePopup(); signal.Clear(); card:Destroy() end,
	}, "Dropdown")
end

function Tab:AddTextbox(opts)
	opts = opts or {}
	local hasDesc = opts.Description and opts.Description ~= ""
	local height = hasDesc and 56 or 44
	local card = BaseCard(self._page, height)

	local textX = AddLeadingIcon(card, opts.Icon, height)

	local iconGap, rightPad, pillMinW = 29, 12, 90
	local titleReserve = pillMinW + 26

	AddTitleDesc(card, textX, titleReserve, opts.Text or "Textbox", opts.Description, height)
	self._window:_RegisterSearchable(self, opts.Text or "Textbox", card)

	local pill = Instance.new("Frame")
	pill.AnchorPoint = Vector2.new(1, 0.5)
	pill.Position = UDim2.new(1, -14, 0.5, 0)
	pill.Size = UDim2.fromOffset(pillMinW, 26)
	pill.BackgroundColor3 = Color3.new(1, 1, 1)
	pill.BackgroundTransparency = 0.9
	pill.BorderSizePixel = 0
	pill.ZIndex = Z.Content + 2
	pill.Parent = card
	Corner(pill, 8)
	local pillStroke = Stroke(pill, Color3.new(1, 1, 1), 1, 0.88)

	local penIcon = Instance.new("ImageLabel")
	penIcon.BackgroundTransparency = 1
	penIcon.Image = ResolveIcon("pencil")
	penIcon.ImageColor3 = NullUI.Theme.TextDim
	penIcon.Size = UDim2.fromOffset(13, 13)
	penIcon.AnchorPoint = Vector2.new(0, 0.5)
	penIcon.Position = UDim2.new(0, 10, 0.5, 0)
	penIcon.ZIndex = Z.Content + 3
	penIcon.Parent = pill

	local box = Instance.new("TextBox")
	box.ClearTextOnFocus = false
	box.FontFace = NullUI.Theme.FontRegular
	box.PlaceholderText = opts.Placeholder or ""
	box.PlaceholderColor3 = Color3.fromRGB(120, 120, 122)
	box.Text = opts.Default or ""
	box.TextColor3 = NullUI.Theme.Text
	box.TextSize = 13
	box.TextXAlignment = Enum.TextXAlignment.Left
	box.TextYAlignment = Enum.TextYAlignment.Center
	box.TextTruncate = Enum.TextTruncate.AtEnd
	box.ClipsDescendants = true
	box.BackgroundTransparency = 1
	box.Position = UDim2.fromOffset(iconGap, 0)
	box.Size = UDim2.new(1, -(iconGap + 10), 1, 0)
	box.ZIndex = Z.Content + 3
	box.Parent = pill

	local currentPillW = pillMinW

	local function resizePill(animated)
		local sample = box.Text ~= "" and box.Text or box.PlaceholderText
		local textW = MeasureText(sample, 13, 2000)
		local desiredW = iconGap + textW + rightPad

		local realCardW = card.AbsoluteSize.X > 0 and card.AbsoluteSize.X or 400
		local cardW = realCardW / GetUIScale()
		local maxW = math.max(pillMinW, math.floor(cardW * 0.5))
		local targetW = math.clamp(desiredW, pillMinW, maxW)

		if math.abs(targetW - currentPillW) < 1 then return end
		currentPillW = targetW

		if animated == false then
			pill.Size = UDim2.fromOffset(targetW, 26)
		else
			Tween(pill, { Size = UDim2.fromOffset(targetW, 26) }, 0.16,
				Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		end
	end

	box:GetPropertyChangedSignal("Text"):Connect(function() resizePill(true) end)
	card:GetPropertyChangedSignal("AbsoluteSize"):Connect(function() resizePill(false) end)
	task.defer(function() resizePill(false) end)

	box.Focused:Connect(function()
		Tween(pillStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
		Tween(pill, { BackgroundTransparency = 0.82 }, 0.15)
	end)

	local signal = MakeSignal()
	local function fireChanged(text, enterPressed)
		if opts.Callback then task.spawn(opts.Callback, text, enterPressed) end
		signal.Fire(text, enterPressed)
	end

	box.FocusLost:Connect(function(enterPressed)
		Tween(pillStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, 0.15)
		Tween(pill, { BackgroundTransparency = 0.9 }, 0.15)
		fireChanged(box.Text, enterPressed)
	end)

	return RegisterFlag(opts, {
		Instance = card,
		Set = function(_, v, silent)
			box.Text = tostring(v or "")
			resizePill()
			if not silent then fireChanged(box.Text, false) end
		end,
		Get = function() return box.Text end,
		OnChanged = function(_, fn) return signal.Connect(fn) end,
		Destroy = function() signal.Clear(); card:Destroy() end,
	}, "Textbox")
end

local function MiniField(parent, label, width, zBase)
	zBase = zBase or Z.Popup

	local holder = Instance.new("Frame")
	holder.BackgroundTransparency = 1
	holder.Size = UDim2.fromOffset(width, 36)
	holder.ZIndex = zBase + 1
	holder.Parent = parent

	local lbl = Instance.new("TextLabel")
	lbl.BackgroundTransparency = 1
	lbl.FontFace = NullUI.Theme.FontRegular
	lbl.Text = label
	lbl.TextColor3 = NullUI.Theme.TextDim
	lbl.TextSize = 11
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.Size = UDim2.new(1, 0, 0, 12)
	lbl.ZIndex = zBase + 2
	lbl.Parent = holder

	local field = Instance.new("Frame")
	field.Position = UDim2.fromOffset(0, 12)
	field.Size = UDim2.new(1, 0, 0, 24)
	field.BackgroundColor3 = Color3.new(1, 1, 1)
	field.BackgroundTransparency = 0.92
	field.BorderSizePixel = 0
	field.ZIndex = zBase + 2
	field.Parent = holder
	Corner(field, 7)
	local fieldStroke = Stroke(field, Color3.new(1, 1, 1), 1, 0.88)

	local box = Instance.new("TextBox")
	box.ClearTextOnFocus = false
	box.FontFace = NullUI.Theme.FontRegular
	box.Text = ""
	box.TextColor3 = NullUI.Theme.Text
	box.TextSize = 13
	box.TextXAlignment = Enum.TextXAlignment.Center
	box.TextYAlignment = Enum.TextYAlignment.Center
	box.BackgroundTransparency = 1
	box.Size = UDim2.fromScale(1, 1)
	box.ZIndex = zBase + 3
	box.Parent = field

	box.Focused:Connect(function()
		Tween(fieldStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
		Tween(field, { BackgroundTransparency = 0.84 }, 0.15)
	end)
	box.FocusLost:Connect(function()
		Tween(fieldStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, 0.15)
		Tween(field, { BackgroundTransparency = 0.92 }, 0.15)
	end)

	return holder, box
end

function Tab:AddColorPicker(opts)
	opts = opts or {}
	local hasDesc = opts.Description and opts.Description ~= ""
	local height = hasDesc and 56 or 44
	local jan = self._janitor

	local card = BaseCard(self._page, height)
	local textX = AddLeadingIcon(card, opts.Icon, height)
	AddTitleDesc(card, textX, 52, opts.Text or "Color", opts.Description, height)
	self._window:_RegisterSearchable(self, opts.Text or "Color", card)

	local color = opts.Default or Color3.fromRGB(255, 255, 255)
	local hue, sat, val = Color3.toHSV(color)

	local swatchHolder = Instance.new("Frame")
	swatchHolder.AnchorPoint = Vector2.new(1, 0.5)
	swatchHolder.Position = UDim2.new(1, -14, 0.5, 0)
	swatchHolder.Size = UDim2.fromOffset(24, 24)
	swatchHolder.BackgroundColor3 = Color3.new(1, 1, 1)
	swatchHolder.BackgroundTransparency = 0.9
	swatchHolder.BorderSizePixel = 0
	swatchHolder.ZIndex = Z.Content + 1
	swatchHolder.Parent = card
	Corner(swatchHolder, 6)
	local swatchStroke = Stroke(swatchHolder, Color3.new(1, 1, 1), 1, 0.85)

	local swatch = Instance.new("Frame")
	swatch.AnchorPoint = Vector2.new(0.5, 0.5)
	swatch.Position = UDim2.fromScale(0.5, 0.5)
	swatch.Size = UDim2.fromOffset(16, 16)
	swatch.BackgroundColor3 = color
	swatch.BorderSizePixel = 0
	swatch.ZIndex = Z.Content + 2
	swatch.Parent = swatchHolder
	Corner(swatch, 4)

	local click = Instance.new("TextButton")
	click.Text = ""
	click.AutoButtonColor = false
	click.BackgroundTransparency = 1
	click.Size = UDim2.fromScale(1, 1)
	click.ZIndex = Z.Content + 3
	click.Parent = card

	local popupOpen = false
	local popupFrame, popupBackdrop, followConn
	local svCursor, hueCursor, svBox, hueBar, satGradient
	local hexBox, rBox, gBox, bBox
	local originalHue, originalSat, originalVal
	local draggingSV, draggingHue = false, false
	local dragEndedAt = 0

	local function currentColor()
		return Color3.fromHSV(hue, sat, val)
	end

	local function syncFields()
		if svCursor then svCursor.Position = UDim2.new(sat, 0, 1 - val, 0) end
		if hueCursor then hueCursor.Position = UDim2.new(hue, 0, 0.5, 0) end
		if svBox then svBox.BackgroundColor3 = Color3.fromHSV(hue, 1, 1) end
		if satGradient then
			satGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromHSV(hue, 1, 1))
		end

		local c = currentColor()
		local r = math.floor(c.R * 255 + 0.5)
		local g = math.floor(c.G * 255 + 0.5)
		local b = math.floor(c.B * 255 + 0.5)
		if hexBox and not hexBox:IsFocused() then hexBox.Text = "#" .. c:ToHex():upper() end
		if rBox and not rBox:IsFocused() then rBox.Text = tostring(r) end
		if gBox and not gBox:IsFocused() then gBox.Text = tostring(g) end
		if bBox and not bBox:IsFocused() then bBox.Text = tostring(b) end
	end

	local signal = MakeSignal()
	local lastFired = nil

	local function ColorsClose(a, b)
		if a == nil or b == nil then return false end
		return math.abs(a.R - b.R) < 0.001
			and math.abs(a.G - b.G) < 0.001
			and math.abs(a.B - b.B) < 0.001
	end

	local function applyColor(fireCallback)
		local c = currentColor()
		swatch.BackgroundColor3 = c
		syncFields()
		if fireCallback then
			if not ColorsClose(c, lastFired) then
				lastFired = c
				if opts.Callback then task.spawn(opts.Callback, c) end
				signal.Fire(c)
			end
		end
	end

	local function closePopup()
		if not popupOpen then return end
		popupOpen = false
		draggingSV, draggingHue = false, false
		RegisterPopupClose(closePopup)
		Tween(swatchStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.85 }, 0.15)

		if followConn then followConn:Disconnect(); followConn = nil end
		if popupBackdrop then popupBackdrop:Destroy(); popupBackdrop = nil end

		if popupFrame then
			local pf = popupFrame
			popupFrame = nil
			svCursor, hueCursor, svBox, hueBar, satGradient = nil, nil, nil, nil, nil
			hexBox, rBox, gBox, bBox = nil, nil, nil, nil
			Tween(pf, { Size = UDim2.new(0, pf.Size.X.Offset, 0, 0) }, 0.4,
				Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			Tween(pf, { BackgroundTransparency = 1 }, 0.34, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
			task.delay(0.4, function() if pf then pf:Destroy() end end)
		end
	end

	local function updateSV(inputPos)
		if not svBox or svBox.AbsoluteSize.X <= 0 then return end
		local rel, sz = svBox.AbsolutePosition, svBox.AbsoluteSize
		sat = math.clamp((inputPos.X - rel.X) / sz.X, 0, 1)
		val = 1 - math.clamp((inputPos.Y - rel.Y) / sz.Y, 0, 1)
		applyColor(true)
	end

	local function updateHue(inputPos)
		if not hueBar or hueBar.AbsoluteSize.X <= 0 then return end
		local rel, sz = hueBar.AbsolutePosition, hueBar.AbsoluteSize
		hue = math.clamp((inputPos.X - rel.X) / sz.X, 0, 1)
		applyColor(true)
	end

	jan:Add(UserInputService.InputChanged:Connect(function(input)
		if not popupFrame then return end
		if input.UserInputType ~= Enum.UserInputType.MouseMovement
			and input.UserInputType ~= Enum.UserInputType.Touch then
			return
		end
		if draggingSV then updateSV(input.Position) end
		if draggingHue then updateHue(input.Position) end
	end))

	jan:Add(UserInputService.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			if draggingSV or draggingHue then
				dragEndedAt = os.clock()
			end
			draggingSV, draggingHue = false, false
		end
	end))

	local function requestCloseFromBackdrop()
		if draggingSV or draggingHue then return end
		if os.clock() - dragEndedAt < 0.2 then return end
		closePopup()
	end

	local function openPopup()
		if popupOpen then return end
		popupOpen = true
		originalHue, originalSat, originalVal = hue, sat, val
		lastFired = currentColor()
		RegisterPopupOpen(closePopup)
		Tween(swatchStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)

		local root = NullUI._Root
		local mainWindow = self._window and self._window._gui or root
		local popupW, popupH = 208, 290

		popupBackdrop = MakePopupBackdrop(requestCloseFromBackdrop)

		popupFrame = Instance.new("Frame")
		popupFrame.Name = "ColorPickerPopup"
		popupFrame.Active = true
		popupFrame.BackgroundColor3 = NullUI.Theme.Background
		popupFrame.BackgroundTransparency = 1
		popupFrame.BorderSizePixel = 0
		popupFrame.ClipsDescendants = true
		popupFrame.ZIndex = Z.Popup
		popupFrame.Size = UDim2.new(0, popupW, 0, 0)
		popupFrame.Parent = root
		Corner(popupFrame, 10)
		local popupStroke = Stroke(popupFrame, Color3.new(1, 1, 1), 1, 0.92)
		GlassLayer(popupFrame, 10, 0.985)

		local px, py = ComputePopupPosition(mainWindow, card, popupW, popupH)
		popupFrame.Position = UDim2.fromOffset(px, py)

		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0, 14)
		pad.PaddingBottom = UDim.new(0, 14)
		pad.PaddingLeft = UDim.new(0, 14)
		pad.PaddingRight = UDim.new(0, 14)
		pad.Parent = popupFrame

		local innerW = popupW - 28

		svBox = Instance.new("Frame")
		svBox.Active = true
		svBox.Position = UDim2.fromOffset(0, 0)
		svBox.Size = UDim2.fromOffset(innerW, 104)
		svBox.BackgroundColor3 = Color3.fromHSV(hue, 1, 1)
		svBox.BorderSizePixel = 0
		svBox.ClipsDescendants = true
		svBox.ZIndex = Z.Popup + 1
		svBox.Parent = popupFrame
		Corner(svBox, 8)

		satGradient = Instance.new("UIGradient")
		satGradient.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.fromHSV(hue, 1, 1))
		satGradient.Parent = svBox

		local valOverlay = Instance.new("Frame")
		valOverlay.BackgroundColor3 = Color3.new(0, 0, 0)
		valOverlay.BorderSizePixel = 0
		valOverlay.Size = UDim2.fromScale(1, 1)
		valOverlay.ZIndex = Z.Popup + 1
		valOverlay.Parent = svBox
		local valGradient = Instance.new("UIGradient")
		valGradient.Rotation = 90
		valGradient.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(1, 0),
		})
		valGradient.Parent = valOverlay

		local svCursorLayer = Instance.new("Frame")
		svCursorLayer.BackgroundTransparency = 1
		svCursorLayer.BorderSizePixel = 0
		svCursorLayer.ClipsDescendants = false
		svCursorLayer.Position = svBox.Position
		svCursorLayer.Size = svBox.Size
		svCursorLayer.ZIndex = Z.Popup + 2
		svCursorLayer.Parent = popupFrame

		svCursor = Instance.new("Frame")
		svCursor.AnchorPoint = Vector2.new(0.5, 0.5)
		svCursor.Position = UDim2.new(sat, 0, 1 - val, 0)
		svCursor.Size = UDim2.fromOffset(16, 16)
		svCursor.BackgroundTransparency = 1
		svCursor.ZIndex = Z.Popup + 3
		svCursor.Parent = svCursorLayer
		Corner(svCursor, 8)
		Stroke(svCursor, Color3.new(0, 0, 0), 2, 0.15)

		local svCursorInner = Instance.new("Frame")
		svCursorInner.AnchorPoint = Vector2.new(0.5, 0.5)
		svCursorInner.Position = UDim2.fromScale(0.5, 0.5)
		svCursorInner.Size = UDim2.fromOffset(11, 11)
		svCursorInner.BackgroundTransparency = 1
		svCursorInner.ZIndex = Z.Popup + 4
		svCursorInner.Parent = svCursor
		Corner(svCursorInner, 6)
		Stroke(svCursorInner, Color3.new(1, 1, 1), 2, 0)

		hueBar = Instance.new("Frame")
		hueBar.Active = true
		hueBar.Position = UDim2.fromOffset(0, 114)
		hueBar.Size = UDim2.fromOffset(innerW, 10)
		hueBar.BackgroundColor3 = Color3.new(1, 1, 1)
		hueBar.BorderSizePixel = 0
		hueBar.ClipsDescendants = true
		hueBar.ZIndex = Z.Popup + 1
		hueBar.Parent = popupFrame
		Corner(hueBar, 5)

		local hueGradient = Instance.new("UIGradient")
		hueGradient.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0.000, Color3.fromHSV(0.000, 1, 1)),
			ColorSequenceKeypoint.new(0.166, Color3.fromHSV(0.166, 1, 1)),
			ColorSequenceKeypoint.new(0.333, Color3.fromHSV(0.333, 1, 1)),
			ColorSequenceKeypoint.new(0.500, Color3.fromHSV(0.500, 1, 1)),
			ColorSequenceKeypoint.new(0.666, Color3.fromHSV(0.666, 1, 1)),
			ColorSequenceKeypoint.new(0.833, Color3.fromHSV(0.833, 1, 1)),
			ColorSequenceKeypoint.new(1.000, Color3.fromHSV(1.000, 1, 1)),
		})
		hueGradient.Parent = hueBar

		local hueCursorLayer = Instance.new("Frame")
		hueCursorLayer.BackgroundTransparency = 1
		hueCursorLayer.BorderSizePixel = 0
		hueCursorLayer.ClipsDescendants = false
		hueCursorLayer.Position = hueBar.Position
		hueCursorLayer.Size = hueBar.Size
		hueCursorLayer.ZIndex = Z.Popup + 2
		hueCursorLayer.Parent = popupFrame

		hueCursor = Instance.new("Frame")
		hueCursor.AnchorPoint = Vector2.new(0.5, 0.5)
		hueCursor.Position = UDim2.new(hue, 0, 0.5, 0)
		hueCursor.Size = UDim2.fromOffset(6, 10)
		hueCursor.BackgroundColor3 = Color3.new(1, 1, 1)
		hueCursor.BorderSizePixel = 0
		hueCursor.ZIndex = Z.Popup + 3
		hueCursor.Parent = hueCursorLayer
		Corner(hueCursor, 3)
		Stroke(hueCursor, Color3.new(0, 0, 0), 1, 0.4)

		local hexHolder, hexRef = MiniField(popupFrame, "HEX", innerW, Z.Popup)
		hexHolder.Position = UDim2.fromOffset(0, 136)
		hexBox = hexRef

		local rgbRow = Instance.new("Frame")
		rgbRow.BackgroundTransparency = 1
		rgbRow.Position = UDim2.fromOffset(0, 182)
		rgbRow.Size = UDim2.fromOffset(innerW, 36)
		rgbRow.ZIndex = Z.Popup + 1
		rgbRow.Parent = popupFrame

		local rHolder, rRef = MiniField(rgbRow, "R", 54, Z.Popup)
		rHolder.Position = UDim2.fromOffset(0, 0)
		rBox = rRef

		local gHolder, gRef = MiniField(rgbRow, "G", 54, Z.Popup)
		gHolder.Position = UDim2.fromOffset(62, 0)
		gBox = gRef

		local bHolder, bRef = MiniField(rgbRow, "B", 56, Z.Popup)
		bHolder.Position = UDim2.fromOffset(124, 0)
		bBox = bRef

		local btnRow = Instance.new("Frame")
		btnRow.BackgroundTransparency = 1
		btnRow.Position = UDim2.fromOffset(0, 232)
		btnRow.Size = UDim2.fromOffset(innerW, 30)
		btnRow.ZIndex = Z.Popup + 1
		btnRow.Parent = popupFrame

		local function MakeButton(text, x, w, filled)
			local btn = Instance.new("TextButton")
			btn.Position = UDim2.fromOffset(x, 0)
			btn.Size = UDim2.fromOffset(w, 30)
			btn.FontFace = NullUI.Theme.Font
			btn.Text = text
			btn.TextSize = 13
			btn.AutoButtonColor = false
			btn.BorderSizePixel = 0
			btn.ZIndex = Z.Popup + 2
			if filled then
				btn.BackgroundColor3 = NullUI.Theme.Accent
				btn.BackgroundTransparency = 0
				btn.TextColor3 = NullUI.Theme.Background
			else
				btn.BackgroundColor3 = Color3.new(1, 1, 1)
				btn.BackgroundTransparency = 0.92
				btn.TextColor3 = NullUI.Theme.Text
			end
			btn.Parent = btnRow
			Corner(btn, 8)
			if not filled then Stroke(btn, Color3.new(1, 1, 1), 1, 0.88) end
			return btn
		end

		local halfW = (innerW - 10) / 2
		local cancelBtn = MakeButton("Cancel", 0, halfW, false)
		local doneBtn   = MakeButton("Done", halfW + 10, halfW, true)

		cancelBtn.Activated:Connect(function()
			hue, sat, val = originalHue, originalSat, originalVal
			applyColor(true)
			closePopup()
		end)
		doneBtn.Activated:Connect(closePopup)

		svBox.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				draggingSV = true
				updateSV(input.Position)
			end
		end)

		hueBar.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1
				or input.UserInputType == Enum.UserInputType.Touch then
				draggingHue = true
				updateHue(input.Position)
			end
		end)

		hexBox:GetPropertyChangedSignal("Text"):Connect(function()
			local filtered = hexBox.Text:gsub("[^%x]", "")
			filtered = filtered:sub(1, 6)
			if filtered ~= hexBox.Text then hexBox.Text = filtered end
		end)

		hexBox.FocusLost:Connect(function()
			local clean = hexBox.Text:gsub("#", "")
			if #clean == 3 then
				clean = clean:sub(1, 1):rep(2) .. clean:sub(2, 2):rep(2) .. clean:sub(3, 3):rep(2)
			end
			if #clean == 6 then
				local ok, c = pcall(Color3.fromHex, clean)
				if ok and c then
					hue, sat, val = Color3.toHSV(c)
					applyColor(true)
					return
				end
			end
			syncFields()
		end)

		local function filterDigits(b)
			b:GetPropertyChangedSignal("Text"):Connect(function()
				local filtered = b.Text:gsub("%D", ""):sub(1, 3)
				if filtered ~= b.Text then b.Text = filtered end
			end)
		end
		filterDigits(rBox); filterDigits(gBox); filterDigits(bBox)

		local function onRGBCommit()
			local r = math.clamp(tonumber(rBox.Text) or 0, 0, 255)
			local g = math.clamp(tonumber(gBox.Text) or 0, 0, 255)
			local b = math.clamp(tonumber(bBox.Text) or 0, 0, 255)
			hue, sat, val = Color3.toHSV(Color3.fromRGB(r, g, b))
			applyColor(true)
		end
		rBox.FocusLost:Connect(onRGBCommit)
		gBox.FocusLost:Connect(onRGBCommit)
		bBox.FocusLost:Connect(onRGBCommit)

		syncFields()

		Tween(popupFrame, {
			Size = UDim2.new(0, popupW, 0, popupH),
			BackgroundTransparency = 0.15,
		}, 0.44, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
		Tween(popupStroke, { Transparency = 0.85 }, 0.4, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)

		followConn = RunService.RenderStepped:Connect(function()
			if not popupFrame or not card.Parent then return end
			local nx, ny = ComputePopupPosition(mainWindow, card, popupW, popupH)
			popupFrame.Position = UDim2.fromOffset(nx, ny)
		end)
		jan:Add(followConn)
	end

	click.MouseButton1Click:Connect(function()
		if popupOpen then closePopup() else openPopup() end
	end)

	card.MouseEnter:Connect(function() Tween(card, { BackgroundTransparency = 0.93 }, 0.15) end)
	card.MouseLeave:Connect(function() Tween(card, { BackgroundTransparency = 0.96 }, 0.15) end)

	return RegisterFlag(opts, {
		Instance = card,
		Set = function(_, c, silent)
			hue, sat, val = Color3.toHSV(c)
			applyColor(not silent)
			if silent then lastFired = currentColor() end
		end,
		Get = function() return currentColor() end,
		OnChanged = function(_, fn) return signal.Connect(fn) end,
		Destroy = function() closePopup(); signal.Clear(); card:Destroy() end,
	}, "ColorPicker")
end

function Tab:AddKeybind(opts)
	opts = opts or {}
	local hasDesc = opts.Description and opts.Description ~= ""
	local height = hasDesc and 56 or 44
	local jan = self._janitor

	local card = BaseCard(self._page, height)
	local textX = AddLeadingIcon(card, opts.Icon, height)
	AddTitleDesc(card, textX, 128, opts.Text or "Keybind", opts.Description, height)
	self._window:_RegisterSearchable(self, opts.Text or "Keybind", card)

	local currentKey = opts.Default

	local pill = Instance.new("Frame")
	pill.AnchorPoint = Vector2.new(1, 0.5)
	pill.Position = UDim2.new(1, -14, 0.5, 0)
	pill.Size = UDim2.fromOffset(104, 26)
	pill.BackgroundColor3 = Color3.new(1, 1, 1)
	pill.BackgroundTransparency = 0.9
	pill.BorderSizePixel = 0
	pill.ZIndex = Z.Content + 2
	pill.Parent = card
	Corner(pill, 8)
	local pillStroke = Stroke(pill, Color3.new(1, 1, 1), 1, 0.88)

	local keyIcon = Instance.new("ImageLabel")
	keyIcon.BackgroundTransparency = 1
	keyIcon.Image = ResolveIcon("keyboard")
	keyIcon.ImageColor3 = NullUI.Theme.TextDim
	keyIcon.Size = UDim2.fromOffset(13, 13)
	keyIcon.AnchorPoint = Vector2.new(0, 0.5)
	keyIcon.Position = UDim2.new(0, 10, 0.5, 0)
	keyIcon.ZIndex = Z.Content + 3
	keyIcon.Parent = pill

	local keyLabel = Instance.new("TextLabel")
	keyLabel.BackgroundTransparency = 1
	keyLabel.FontFace = NullUI.Theme.FontRegular
	keyLabel.Text = currentKey and currentKey.Name or "None"
	keyLabel.TextColor3 = NullUI.Theme.Text
	keyLabel.TextSize = 13
	keyLabel.TextTruncate = Enum.TextTruncate.AtEnd
	keyLabel.TextXAlignment = Enum.TextXAlignment.Left
	keyLabel.Position = UDim2.fromOffset(29, 0)
	keyLabel.Size = UDim2.new(1, -37, 1, 0)
	keyLabel.ZIndex = Z.Content + 3
	keyLabel.Parent = pill

	local click = Instance.new("TextButton")
	click.Text = ""
	click.AutoButtonColor = false
	click.BackgroundTransparency = 1
	click.Size = UDim2.fromScale(1, 1)
	click.ZIndex = Z.Content + 4
	click.Parent = pill

	local listening = false
	local listenConn = nil
	local signal = MakeSignal()

	local function fireChanged(key)
		signal.Fire(key)
	end

	local function stopListening()
		listening = false
		KeybindCapturing = false
		if listenConn then listenConn:Disconnect(); listenConn = nil end
		Tween(pillStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, 0.15)
		Tween(pill, { BackgroundTransparency = 0.9 }, 0.15)
		keyLabel.Text = currentKey and currentKey.Name or "None"
	end

	local function startListening()
		if listening then return end
		listening = true
		KeybindCapturing = true
		keyLabel.Text = "..."
		Tween(pillStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
		Tween(pill, { BackgroundTransparency = 0.82 }, 0.15)

		listenConn = UserInputService.InputBegan:Connect(function(input)
			if input.UserInputType ~= Enum.UserInputType.Keyboard then return end

			if input.KeyCode == Enum.KeyCode.Escape then
				stopListening()
				return
			end
			if input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.Delete then
				currentKey = nil
				stopListening()
				fireChanged(nil)
				return
			end

			currentKey = input.KeyCode
			stopListening()
			if opts.Callback then task.spawn(opts.Callback, currentKey, "bind") end
			fireChanged(currentKey)
		end)
		jan:Add(listenConn)
	end

	click.MouseButton1Click:Connect(startListening)

	jan:Add(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if listening or KeybindCapturing or gameProcessed then return end
		if UserInputService:GetFocusedTextBox() then return end
		if currentKey
			and input.UserInputType == Enum.UserInputType.Keyboard
			and input.KeyCode == currentKey then
			if opts.Callback then task.spawn(opts.Callback, currentKey, "press") end
		end
	end))

	card.MouseEnter:Connect(function() Tween(card, { BackgroundTransparency = 0.93 }, 0.15) end)
	card.MouseLeave:Connect(function() Tween(card, { BackgroundTransparency = 0.96 }, 0.15) end)

	return RegisterFlag(opts, {
		Instance = card,
		Set = function(_, key, silent)
			currentKey = key
			keyLabel.Text = key and key.Name or "None"
			if not silent then fireChanged(key) end
		end,
		Get = function() return currentKey end,
		OnChanged = function(_, fn) return signal.Connect(fn) end,
		Destroy = function() stopListening(); signal.Clear(); card:Destroy() end,
	}, "Keybind")
end

local ConsoleColors = {
	[Enum.MessageType.MessageInfo]    = Color3.fromRGB(120, 170, 255),
	[Enum.MessageType.MessageWarning] = Color3.fromRGB(255, 190, 90),
	[Enum.MessageType.MessageError]   = Color3.fromRGB(255, 105, 105),
	[Enum.MessageType.MessageOutput]  = nil,
}

function Tab:AddConsole(opts)
	opts = opts or {}
	local height = opts.Height or 200
	local maxLogs = opts.MaxLogs or 300
	local jan = self._janitor

	local container = Instance.new("Frame")
	container.Name = "Console"
	container.BackgroundColor3 = NullUI.Theme.Surface
	container.BackgroundTransparency = 0.35
	container.BorderSizePixel = 0
	container.ClipsDescendants = true
	container.Size = UDim2.new(1, 0, 0, height)
	container.ZIndex = Z.Content
	container.Parent = self._page
	Corner(container, NullUI.Theme.CornerRadiusSm)
	Stroke(container, Color3.new(1, 1, 1), 1, 0.92)

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 34)
	header.ZIndex = Z.Content + 1
	header.Parent = container

	local headerPad = Instance.new("UIPadding")
	headerPad.PaddingLeft = UDim.new(0, 12)
	headerPad.PaddingRight = UDim.new(0, 8)
	headerPad.Parent = header

	local titleRow = Instance.new("Frame")
	titleRow.BackgroundTransparency = 1
	titleRow.Size = UDim2.new(1, -70, 1, 0)
	titleRow.ZIndex = Z.Content + 2
	titleRow.Parent = header

	local titleLayout = Instance.new("UIListLayout")
	titleLayout.FillDirection = Enum.FillDirection.Horizontal
	titleLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	titleLayout.Padding = UDim.new(0, 7)
	titleLayout.Parent = titleRow

	local titleIcon = Instance.new("ImageLabel")
	titleIcon.BackgroundTransparency = 1
	titleIcon.Image = ResolveIcon("terminal")
	titleIcon.ImageColor3 = NullUI.Theme.TextDim
	titleIcon.Size = UDim2.fromOffset(14, 14)
	titleIcon.LayoutOrder = 1
	titleIcon.ZIndex = Z.Content + 3
	titleIcon.Parent = titleRow

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = opts.Title or "Debug Console"
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 13
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.AutomaticSize = Enum.AutomaticSize.X
	titleLabel.Size = UDim2.fromOffset(0, 14)
	titleLabel.LayoutOrder = 2
	titleLabel.ZIndex = Z.Content + 3
	titleLabel.Parent = titleRow

	local controls = Instance.new("Frame")
	controls.BackgroundTransparency = 1
	controls.AnchorPoint = Vector2.new(1, 0.5)
	controls.Position = UDim2.new(1, 0, 0.5, 0)
	controls.Size = UDim2.fromOffset(58, 24)
	controls.ZIndex = Z.Content + 2
	controls.Parent = header

	local controlsLayout = Instance.new("UIListLayout")
	controlsLayout.FillDirection = Enum.FillDirection.Horizontal
	controlsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	controlsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	controlsLayout.Padding = UDim.new(0, 4)
	controlsLayout.Parent = controls

	local function iconButton(icon, order)
		local btn = Instance.new("TextButton")
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = Color3.new(1, 1, 1)
		btn.BackgroundTransparency = 1
		btn.BorderSizePixel = 0
		btn.Size = UDim2.fromOffset(24, 24)
		btn.LayoutOrder = order
		btn.ZIndex = Z.Content + 3
		btn.Parent = controls
		Corner(btn, 7)

		local ic = Instance.new("ImageLabel")
		ic.BackgroundTransparency = 1
		ic.Image = ResolveIcon(icon)
		ic.ImageColor3 = NullUI.Theme.TextDim
		ic.Size = UDim2.fromOffset(13, 13)
		ic.AnchorPoint = Vector2.new(0.5, 0.5)
		ic.Position = UDim2.fromScale(0.5, 0.5)
		ic.ZIndex = Z.Content + 4
		ic.Parent = btn

		jan:Add(btn.MouseEnter:Connect(function()
			Tween(btn, { BackgroundTransparency = 0.9 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.Text }, 0.12)
		end))
		jan:Add(btn.MouseLeave:Connect(function()
			Tween(btn, { BackgroundTransparency = 1 }, 0.12)
			Tween(ic, { ImageColor3 = NullUI.Theme.TextDim }, 0.12)
		end))

		return btn, ic
	end

	local copyBtn, copyIcon = iconButton("copy", 1)
	local clearBtn = iconButton("trash-2", 2)

	local divider = Instance.new("Frame")
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.92
	divider.BorderSizePixel = 0
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.Position = UDim2.fromOffset(0, 34)
	divider.ZIndex = Z.Content + 1
	divider.Parent = container

	local logsScroll = Instance.new("ScrollingFrame")
	logsScroll.Name = "Logs"
	logsScroll.BackgroundTransparency = 1
	logsScroll.BorderSizePixel = 0
	logsScroll.Position = UDim2.fromOffset(0, 35)
	logsScroll.Size = UDim2.new(1, 0, 1, -35)
	logsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	logsScroll.ScrollBarThickness = 0
	logsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	logsScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	logsScroll.ZIndex = Z.Content + 1
	logsScroll.Parent = container

	local logsPad = Instance.new("UIPadding")
	logsPad.PaddingTop = UDim.new(0, 8)
	logsPad.PaddingBottom = UDim.new(0, 8)
	logsPad.PaddingLeft = UDim.new(0, 10)
	logsPad.PaddingRight = UDim.new(0, 10)
	logsPad.Parent = logsScroll

	local logsLayout = Instance.new("UIListLayout")
	logsLayout.Padding = UDim.new(0, 4)
	logsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	logsLayout.Parent = logsScroll

	AddScrollbar(logsScroll)
	AddContentScrollThumb(logsScroll, logsLayout, container, jan)

	local emptyState = Instance.new("Frame")
	emptyState.Name = "EmptyState"
	emptyState.BackgroundTransparency = 1
	emptyState.Position = UDim2.fromOffset(0, 35)
	emptyState.Size = UDim2.new(1, 0, 1, -35)
	emptyState.ZIndex = Z.Content + 2
	emptyState.Parent = container

	local emptyLayout = Instance.new("UIListLayout")
	emptyLayout.FillDirection = Enum.FillDirection.Vertical
	emptyLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	emptyLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	emptyLayout.Padding = UDim.new(0, 6)
	emptyLayout.Parent = emptyState

	local emptyIcon = Instance.new("ImageLabel")
	emptyIcon.BackgroundTransparency = 1
	emptyIcon.Image = ResolveIcon("frown")
	emptyIcon.ImageColor3 = NullUI.Theme.TextDim
	emptyIcon.Size = UDim2.fromOffset(22, 22)
	emptyIcon.LayoutOrder = 1
	emptyIcon.ZIndex = Z.Content + 3
	emptyIcon.Parent = emptyState

	local emptyLabel = Instance.new("TextLabel")
	emptyLabel.BackgroundTransparency = 1
	emptyLabel.FontFace = NullUI.Theme.FontRegular
	emptyLabel.Text = "No logs at the moment"
	emptyLabel.TextColor3 = NullUI.Theme.TextDim
	emptyLabel.TextSize = 12
	emptyLabel.AutomaticSize = Enum.AutomaticSize.XY
	emptyLabel.Size = UDim2.fromOffset(0, 14)
	emptyLabel.LayoutOrder = 2
	emptyLabel.ZIndex = Z.Content + 3
	emptyLabel.Parent = emptyState

	local logs = {}
	local logCount = 0
	local counter = 0
	local autoScroll = true

	local function trimLogs()
		while logCount > maxLogs do
			local oldest = table.remove(logs, 1)
			if oldest then
				oldest:Destroy()
				logCount = logCount - 1
			else
				break
			end
		end
	end

	local function escapeRich(text)
		return (text:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"))
	end

	local function addLog(message, messageType)
		message = tostring(message or "")
		if message == "" then return end
		trimLogs()

		counter = counter + 1
		local color = ConsoleColors[messageType] or NullUI.Theme.Text

		local entry = Instance.new("TextLabel")
		entry.Name = "Entry"
		entry.BackgroundTransparency = 1
		entry.RichText = true
		entry.FontFace = NullUI.Theme.FontRegular
		entry.TextSize = 12
		entry.TextWrapped = true
		entry.TextXAlignment = Enum.TextXAlignment.Left
		entry.TextYAlignment = Enum.TextYAlignment.Top
		entry.LineHeight = 1.25
		entry.AutomaticSize = Enum.AutomaticSize.Y
		entry.Size = UDim2.new(1, 0, 0, 14)
		entry.LayoutOrder = counter
		entry.ZIndex = Z.Content + 2
		entry.Text = string.format(
			'<font color="#%s" transparency="0.45">[%s]</font> <font color="#%s">%s</font>',
			NullUI.Theme.TextDim:ToHex(), os.date("%H:%M:%S"),
			color:ToHex(), escapeRich(message)
		)
		entry.Parent = logsScroll

		table.insert(logs, entry)
		logCount = logCount + 1
		emptyState.Visible = false

		if autoScroll then
			task.defer(function()
				logsScroll.CanvasPosition = Vector2.new(0, logsScroll.AbsoluteCanvasSize.Y)
			end)
		end
	end

	jan:Add(logsScroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
		local atBottom = logsScroll.CanvasPosition.Y >= logsScroll.AbsoluteCanvasSize.Y - logsScroll.AbsoluteWindowSize.Y - 20
		autoScroll = atBottom
	end))

	copyBtn.MouseButton1Click:Connect(function()
		local setclipboard = hasFn("setclipboard")
		if not setclipboard then return end

		local lines = {}
		for _, entry in ipairs(logs) do
			local clean = entry.Text
				:gsub('<font[^>]*>', "")
				:gsub("</font>", "")
				:gsub("&lt;", "<")
				:gsub("&gt;", ">")
				:gsub("&amp;", "&")
			table.insert(lines, clean)
		end
		setclipboard(table.concat(lines, "\n"))

		Tween(copyIcon, { ImageColor3 = Color3.fromRGB(120, 220, 140) }, 0.1)
		task.delay(0.4, function()
			if copyIcon.Parent then
				Tween(copyIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.15)
			end
		end)
	end)

	local function clearLogs()
		for _, entry in ipairs(logs) do
			entry:Destroy()
		end
		table.clear(logs)
		logCount = 0
		emptyState.Visible = true
	end

	clearBtn.MouseButton1Click:Connect(clearLogs)

	if opts.AutoCapture ~= false then
		local LogService = game:GetService("LogService")
		jan:Add(LogService.MessageOut:Connect(addLog))
	end

	return {
		Instance = container,
		Log = function(_, message, messageType) addLog(message, messageType) end,
		Clear = function() clearLogs() end,
		Destroy = function() container:Destroy() end,
	}
end

function Tab:AddTable(opts)
	opts = opts or {}
	local jan = self._janitor
	local title = opts.Title or "Table"
	local hasDesc = opts.Description and opts.Description ~= ""
	local columns = opts.Columns or {}
	local rowHeight = opts.RowHeight or 34
	local bodyHeight = opts.Height or 200
	local sortable = opts.Sortable ~= false
	local striped = opts.Striped ~= false

	local totalWeight = 0
	for _, col in ipairs(columns) do
		col.Weight = col.Weight or 1
		totalWeight = totalWeight + col.Weight
	end
	if totalWeight <= 0 then totalWeight = 1 end

	local function colAlign(col)
		if col.Align == "Right" then return Enum.TextXAlignment.Right end
		if col.Align == "Center" then return Enum.TextXAlignment.Center end
		return Enum.TextXAlignment.Left
	end

	local function colX(index)
		local w = 0
		for i = 1, index - 1 do w = w + columns[i].Weight end
		return w / totalWeight
	end

	local PAD = 12
	local HEADER_H = hasDesc and 32 or 16
	local COLHEAD_H = 26
	local GAP1, GAP2 = 10, 6
	local colHeadY = PAD + HEADER_H + GAP1
	local scrollY = colHeadY + COLHEAD_H + GAP2
	local totalHeight = scrollY + bodyHeight + PAD

	local container = Instance.new("Frame")
	container.Name = "Table"
	container.BackgroundColor3 = NullUI.Theme.Surface
	container.BackgroundTransparency = 0.35
	container.BorderSizePixel = 0
	container.ClipsDescendants = true
	container.Size = UDim2.new(1, 0, 0, totalHeight)
	container.ZIndex = Z.Content
	container.Parent = self._page
	Corner(container, NullUI.Theme.CornerRadiusSm)
	Stroke(container, Color3.new(1, 1, 1), 1, 0.92)
	self._window:_RegisterSearchable(self, title, container)

	local titleLabel = Instance.new("TextLabel")
	titleLabel.BackgroundTransparency = 1
	titleLabel.FontFace = NullUI.Theme.Font
	titleLabel.Text = title
	titleLabel.TextColor3 = NullUI.Theme.Text
	titleLabel.TextSize = 14
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	titleLabel.TextTruncate = Enum.TextTruncate.AtEnd
	titleLabel.Position = UDim2.fromOffset(PAD, PAD)
	titleLabel.Size = UDim2.new(1, -PAD * 2, 0, 16)
	titleLabel.ZIndex = Z.Content + 1
	titleLabel.Parent = container

	if hasDesc then
		local descLabel = Instance.new("TextLabel")
		descLabel.BackgroundTransparency = 1
		descLabel.FontFace = NullUI.Theme.FontRegular
		descLabel.Text = opts.Description
		descLabel.TextColor3 = NullUI.Theme.TextDim
		descLabel.TextSize = 12
		descLabel.TextWrapped = true
		descLabel.TextXAlignment = Enum.TextXAlignment.Left
		descLabel.TextYAlignment = Enum.TextYAlignment.Top
		descLabel.Position = UDim2.fromOffset(PAD, PAD + 18)
		descLabel.Size = UDim2.new(1, -PAD * 2, 0, 14)
		descLabel.ZIndex = Z.Content + 1
		descLabel.Parent = container
	end

	local colHead = Instance.new("Frame")
	colHead.Name = "ColumnHeader"
	colHead.BackgroundColor3 = Color3.new(1, 1, 1)
	colHead.BackgroundTransparency = 0.965
	colHead.BorderSizePixel = 0
	colHead.Position = UDim2.fromOffset(PAD, colHeadY)
	colHead.Size = UDim2.new(1, -PAD * 2, 0, COLHEAD_H)
	colHead.ZIndex = Z.Content + 1
	colHead.Parent = container
	Corner(colHead, 7)

	local sortState = { Key = nil, Asc = true }
	local headerLabels = {}

	for ci, col in ipairs(columns) do
		local x0 = colX(ci)
		local wFrac = col.Weight / totalWeight

		local cellBtn = Instance.new("TextButton")
		cellBtn.Name = "Col" .. ci
		cellBtn.Text = ""
		cellBtn.AutoButtonColor = false
		cellBtn.BackgroundTransparency = 1
		cellBtn.Position = UDim2.new(x0, ci > 1 and 4 or 0, 0, 0)
		cellBtn.Size = UDim2.new(wFrac, ci > 1 and -4 or 0, 1, 0)
		cellBtn.ZIndex = Z.Content + 2
		cellBtn.Parent = colHead

		local headerPad = Instance.new("UIPadding")
		headerPad.PaddingLeft = UDim.new(0, 8)
		headerPad.PaddingRight = UDim.new(0, 8)
		headerPad.Parent = cellBtn

		local lbl = Instance.new("TextLabel")
		lbl.BackgroundTransparency = 1
		lbl.FontFace = NullUI.Theme.Font
		lbl.Text = tostring(col.Label or col.Key or "")
		lbl.TextColor3 = NullUI.Theme.TextDim
		lbl.TextSize = 12
		lbl.TextXAlignment = colAlign(col)
		lbl.TextTruncate = Enum.TextTruncate.AtEnd
		lbl.Size = UDim2.new(1, 0, 1, 0)
		lbl.ZIndex = Z.Content + 3
		lbl.Parent = cellBtn

		headerLabels[col.Key] = { Lbl = lbl, Text = tostring(col.Label or col.Key or "") }

		if sortable then
			cellBtn.MouseEnter:Connect(function()
				if sortState.Key ~= col.Key then Tween(lbl, { TextColor3 = NullUI.Theme.Text }, 0.12) end
			end)
			cellBtn.MouseLeave:Connect(function()
				if sortState.Key ~= col.Key then Tween(lbl, { TextColor3 = NullUI.Theme.TextDim }, 0.12) end
			end)
		end
	end

	local divider = Instance.new("Frame")
	divider.BackgroundColor3 = Color3.new(1, 1, 1)
	divider.BackgroundTransparency = 0.92
	divider.BorderSizePixel = 0
	divider.Position = UDim2.fromOffset(PAD, colHeadY + COLHEAD_H + 3)
	divider.Size = UDim2.new(1, -PAD * 2, 0, 1)
	divider.ZIndex = Z.Content + 1
	divider.Parent = container

	local scroll = Instance.new("ScrollingFrame")
	scroll.Name = "Rows"
	scroll.BackgroundTransparency = 1
	scroll.BorderSizePixel = 0
	scroll.Position = UDim2.fromOffset(0, scrollY)
	scroll.Size = UDim2.new(1, 0, 0, bodyHeight)
	scroll.ScrollingDirection = Enum.ScrollingDirection.Y
	scroll.ScrollBarThickness = 0
	scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
	scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	scroll.ZIndex = Z.Content + 1
	scroll.Parent = container

	local scrollPad = Instance.new("UIPadding")
	scrollPad.PaddingLeft = UDim.new(0, PAD)
	scrollPad.PaddingRight = UDim.new(0, PAD)
	scrollPad.PaddingTop = UDim.new(0, 2)
	scrollPad.PaddingBottom = UDim.new(0, 4)
	scrollPad.Parent = scroll

	local rowsLayout = Instance.new("UIListLayout")
	rowsLayout.Padding = UDim.new(0, 4)
	rowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowsLayout.Parent = scroll

	AddScrollbar(scroll)
	AddContentScrollThumb(scroll, rowsLayout, container, jan)

	local emptyLabel = Instance.new("TextLabel")
	emptyLabel.BackgroundTransparency = 1
	emptyLabel.FontFace = NullUI.Theme.FontRegular
	emptyLabel.Text = "No rows"
	emptyLabel.TextColor3 = NullUI.Theme.TextDim
	emptyLabel.TextSize = 12
	emptyLabel.Position = UDim2.fromOffset(PAD, scrollY + 10)
	emptyLabel.Size = UDim2.new(1, -PAD * 2, 0, 16)
	emptyLabel.Visible = false
	emptyLabel.ZIndex = Z.Content + 1
	emptyLabel.Parent = container

	local currentRows = {}
	local rowFrames = {}

	local function clearRowFrames()
		for _, f in ipairs(rowFrames) do f:Destroy() end
		table.clear(rowFrames)
	end

	local function renderRows()
		clearRowFrames()
		emptyLabel.Visible = #currentRows == 0
		for ri, row in ipairs(currentRows) do
			local rowFrame = Instance.new("Frame")
			rowFrame.Name = "Row" .. ri
			rowFrame.BackgroundColor3 = Color3.new(1, 1, 1)
			rowFrame.BackgroundTransparency = (striped and ri % 2 == 0) and 0.945 or 0.975
			rowFrame.BorderSizePixel = 0
			rowFrame.LayoutOrder = ri
			rowFrame.Size = UDim2.new(1, 0, 0, rowHeight)
			rowFrame.ZIndex = Z.Content + 2
			rowFrame.Parent = scroll
			Corner(rowFrame, 6)
			local rowStroke = Stroke(rowFrame, Color3.new(1, 1, 1), 1, 0.965)

			rowFrame.MouseEnter:Connect(function()
				Tween(rowFrame, { BackgroundTransparency = 0.91 }, 0.12)
				Tween(rowStroke, { Transparency = 0.9 }, 0.12)
			end)
			rowFrame.MouseLeave:Connect(function()
				Tween(rowFrame, {
					BackgroundTransparency = (striped and ri % 2 == 0) and 0.945 or 0.975,
				}, 0.12)
				Tween(rowStroke, { Transparency = 0.965 }, 0.12)
			end)

			for ci, col in ipairs(columns) do
				local x0 = colX(ci)
				local wFrac = col.Weight / totalWeight

				local cell = Instance.new("TextLabel")
				cell.Name = "Cell" .. ci
				cell.BackgroundTransparency = 1
				cell.FontFace = (ci == 1 or col.Emphasized) and NullUI.Theme.Font or NullUI.Theme.FontRegular
				cell.Text = tostring(row[col.Key] == nil and "" or row[col.Key])
				cell.TextColor3 = NullUI.Theme.Text
				cell.TextSize = 12
				cell.TextXAlignment = colAlign(col)
				cell.TextTruncate = Enum.TextTruncate.AtEnd
				cell.Position = UDim2.new(x0, ci > 1 and 4 or 0, 0, 0)
				cell.Size = UDim2.new(wFrac, ci > 1 and -4 or 0, 1, 0)
				cell.ZIndex = Z.Content + 3
				cell.Parent = rowFrame

				local cellPad = Instance.new("UIPadding")
				cellPad.PaddingLeft = UDim.new(0, 8)
				cellPad.PaddingRight = UDim.new(0, 8)
				cellPad.Parent = cell
			end

			table.insert(rowFrames, rowFrame)
		end
	end

	local function compareValues(av, bv)
		local an, bn = tonumber(av), tonumber(bv)
		if an and bn then
			if an == bn then return 0 end
			return an < bn and -1 or 1
		end
		local as, bs = tostring(av or ""), tostring(bv or "")
		if as == bs then return 0 end
		return as < bs and -1 or 1
	end

	local function applySort()
		if not sortState.Key then return end
		table.sort(currentRows, function(a, b)
			local c = compareValues(a[sortState.Key], b[sortState.Key])
			if sortState.Asc then return c < 0 else return c > 0 end
		end)
		renderRows()
	end

	if sortable then
		for ci, col in ipairs(columns) do
			local cellBtn = colHead:FindFirstChild("Col" .. ci)
			if cellBtn then
				cellBtn.MouseButton1Click:Connect(function()
					if sortState.Key == col.Key then
						sortState.Asc = not sortState.Asc
					else
						sortState.Key = col.Key
						sortState.Asc = true
					end
					for key, info in pairs(headerLabels) do
						local arrow = ""
						if key == sortState.Key then arrow = sortState.Asc and "  \226\150\178" or "  \226\150\188" end
						info.Lbl.Text = info.Text .. arrow
						info.Lbl.TextColor3 = (key == sortState.Key) and NullUI.Theme.Text or NullUI.Theme.TextDim
					end
					applySort()
				end)
			end
		end
	end

	local api = {
		Instance = container,
		SetRows = function(_, rows)
			currentRows = rows or {}
			if sortState.Key then applySort() else renderRows() end
		end,
		GetRows = function() return currentRows end,
		Destroy = function() container:Destroy() end,
	}

	api:SetRows(opts.Rows or {})

	return api
end

local function Serialize(value)
	local t = typeof(value)
	if t == "Color3" then
		return { __t = "Color3", r = value.R, g = value.G, b = value.B }
	elseif t == "EnumItem" then
		return { __t = "Enum", v = tostring(value) }
	elseif t == "table" then
		local out = {}
		for i, v in ipairs(value) do out[i] = Serialize(v) end
		return out
	end
	return value
end

local function Deserialize(value)
	if type(value) ~= "table" then return value end
	if value.__t == "Color3" then
		return Color3.new(value.r, value.g, value.b)
	elseif value.__t == "Enum" then
		local parts = string.split(value.v, ".")
		local ok, result = pcall(function()
			return Enum[parts[2]][parts[3]]
		end)
		return ok and result or nil
	end
	local out = {}
	for i, v in ipairs(value) do out[i] = Deserialize(v) end
	return out
end

function Tab:AddCardGrid(opts)
	opts = opts or {}
	local height = opts.Height or 380
	local sorts = opts.Sorts or {}
	local pageSize = opts.PageSize or 20
	local showSearch = opts.Search ~= false
	local descriptionHeight = opts.DescriptionHeight or 28
	local showNativeScrollbar = opts.ShowScrollbar == true
	local cardPadding = opts.CardPadding or 10

	local outer = Instance.new("Frame")
	outer.Name = "CardGrid"
	outer.BackgroundColor3 = Color3.new(1, 1, 1)
	outer.BackgroundTransparency = 0.97
	outer.BorderSizePixel = 0
	outer.Size = UDim2.new(1, 0, 0, height)
	outer.ZIndex = Z.Content
	outer.Parent = self._page
	Corner(outer, NullUI.Theme.CornerRadiusSm)
	Stroke(outer, Color3.new(1, 1, 1), 1, 0.95)
	self._window:_RegisterSearchable(self, opts.Title or "Cards", outer)

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.Size = UDim2.fromScale(1, 1)
	content.ZIndex = Z.Content + 1
	content.Parent = outer

	local OUTER_V_PAD = opts.OuterPadding or 18
	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, OUTER_V_PAD)
	pad.PaddingBottom = UDim.new(0, OUTER_V_PAD)
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.Parent = content

	local TOP_H, TABS_H = 32, 28
	local headerH = 0
	if showSearch then headerH = headerH + TOP_H end
	if #sorts > 1 then
		if headerH > 0 then headerH = headerH + 8 end
		headerH = headerH + TABS_H
	end
	if headerH > 0 then headerH = headerH + 10 end

	local searchBox
	if showSearch then
		local searchPill = Instance.new("Frame")
		searchPill.BackgroundColor3 = Color3.new(1, 1, 1)
		searchPill.BackgroundTransparency = 0.92
		searchPill.BorderSizePixel = 0
		searchPill.Size = UDim2.new(1, 0, 0, TOP_H)
		searchPill.ZIndex = Z.Content + 1
		searchPill.Parent = content
		Corner(searchPill, 9)
		local searchStroke = Stroke(searchPill, Color3.new(1, 1, 1), 1, 0.88)

		local searchIcon = Instance.new("ImageLabel")
		searchIcon.BackgroundTransparency = 1
		searchIcon.Image = ResolveIcon("search")
		searchIcon.ImageColor3 = NullUI.Theme.TextDim
		searchIcon.Size = UDim2.fromOffset(13, 13)
		searchIcon.AnchorPoint = Vector2.new(0, 0.5)
		searchIcon.Position = UDim2.new(0, 10, 0.5, 0)
		searchIcon.ZIndex = Z.Content + 2
		searchIcon.Parent = searchPill

		searchBox = Instance.new("TextBox")
		searchBox.ClearTextOnFocus = false
		searchBox.FontFace = NullUI.Theme.FontRegular
		searchBox.PlaceholderText = opts.SearchPlaceholder or "Search by name / tags..."
		searchBox.PlaceholderColor3 = Color3.fromRGB(120, 120, 122)
		searchBox.Text = ""
		searchBox.TextColor3 = NullUI.Theme.Text
		searchBox.TextSize = 13
		searchBox.TextXAlignment = Enum.TextXAlignment.Left
		searchBox.TextYAlignment = Enum.TextYAlignment.Center
		searchBox.BackgroundTransparency = 1
		searchBox.ClipsDescendants = true
		searchBox.Position = UDim2.fromOffset(30, 0)
		searchBox.Size = UDim2.new(1, -40, 1, 0)
		searchBox.ZIndex = Z.Content + 2
		searchBox.Parent = searchPill

		searchBox.Focused:Connect(function()
			Tween(searchStroke, { Color = NullUI.Theme.Accent, Transparency = 0.3 }, 0.15)
		end)
		searchBox.FocusLost:Connect(function()
			Tween(searchStroke, { Color = Color3.new(1, 1, 1), Transparency = 0.88 }, 0.15)
		end)
	end

	local currentSort = opts.DefaultSort or sorts[1]
	local sortButtons = {}
	if #sorts > 1 then
		local tabsRow = Instance.new("Frame")
		tabsRow.BackgroundTransparency = 1
		tabsRow.Position = UDim2.fromOffset(0, showSearch and (TOP_H + 8) or 0)
		tabsRow.Size = UDim2.new(1, 0, 0, TABS_H)
		tabsRow.ZIndex = Z.Content + 1
		tabsRow.Parent = content

		local tabsLayout = Instance.new("UIListLayout")
		tabsLayout.FillDirection = Enum.FillDirection.Horizontal
		tabsLayout.Padding = UDim.new(0, 6)
		tabsLayout.SortOrder = Enum.SortOrder.LayoutOrder
		tabsLayout.Parent = tabsRow

		for i, sortName in ipairs(sorts) do
			local btn = Instance.new("TextButton")
			btn.AutoButtonColor = false
			btn.Text = ""
			btn.BackgroundColor3 = Color3.new(1, 1, 1)
			btn.BackgroundTransparency = (sortName == currentSort) and 0.85 or 1
			btn.BorderSizePixel = 0
			btn.AutomaticSize = Enum.AutomaticSize.X
			btn.Size = UDim2.fromOffset(0, TABS_H)
			btn.LayoutOrder = i
			btn.ZIndex = Z.Content + 1
			btn.Parent = tabsRow
			Corner(btn, 7)

			local btnPad = Instance.new("UIPadding")
			btnPad.PaddingLeft = UDim.new(0, 10)
			btnPad.PaddingRight = UDim.new(0, 10)
			btnPad.Parent = btn

			local lbl = Instance.new("TextLabel")
			lbl.BackgroundTransparency = 1
			lbl.FontFace = NullUI.Theme.Font
			lbl.Text = string.upper(sortName)
			lbl.TextColor3 = (sortName == currentSort) and NullUI.Theme.Text or NullUI.Theme.TextDim
			lbl.TextSize = 11
			lbl.AutomaticSize = Enum.AutomaticSize.X
			lbl.Size = UDim2.fromOffset(0, TABS_H)
			lbl.ZIndex = Z.Content + 2
			lbl.Parent = btn

			sortButtons[sortName] = { Button = btn, Label = lbl }
		end
	end

	local gridScroll = Instance.new("ScrollingFrame")
	gridScroll.BackgroundTransparency = 1
	gridScroll.BorderSizePixel = 0
	gridScroll.Position = UDim2.fromOffset(0, headerH)
	gridScroll.Size = UDim2.new(1, 0, 1, -headerH)
	gridScroll.ScrollingDirection = Enum.ScrollingDirection.Y
	gridScroll.ScrollingEnabled = true
	gridScroll.Active = true
	gridScroll.ElasticBehavior = Enum.ElasticBehavior.Never
	gridScroll.VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar
	gridScroll.ScrollBarThickness = showNativeScrollbar and (opts.ScrollBarThickness or 4) or 0
	gridScroll.ScrollBarImageColor3 = NullUI.Theme.TextDim
	gridScroll.ScrollBarImageTransparency = 0.35
	gridScroll.AutomaticCanvasSize = Enum.AutomaticSize.None
	gridScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
	gridScroll.ZIndex = Z.Content + 1
	gridScroll.Parent = content

	local GRID_RIGHT_PAD = gridScroll.ScrollBarThickness > 0 and (gridScroll.ScrollBarThickness + 6) or 0
	local GRID_TOP_PAD = 8
	local GRID_BOTTOM_PAD = 10
	local gridPad = Instance.new("UIPadding")
	gridPad.PaddingTop = UDim.new(0, GRID_TOP_PAD)
	gridPad.PaddingRight = UDim.new(0, GRID_RIGHT_PAD)
	gridPad.Parent = gridScroll

	local MIN_CELL_W = opts.CardMinWidth or opts.CardWidth or 190
	local FIXED_COLUMNS = opts.Columns
	local MAX_COLUMNS = opts.MaxColumns
	local CELL_H = opts.CardHeight or 88
	local CELL_GAP = 8

	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellPadding = UDim2.fromOffset(CELL_GAP, CELL_GAP)
	gridLayout.CellSize = UDim2.fromOffset(MIN_CELL_W, CELL_H)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.Parent = gridScroll

	local function updateGridCanvas()
		gridScroll.CanvasSize = UDim2.new(
			0, 0, 0,
			math.max(0, gridLayout.AbsoluteContentSize.Y + GRID_TOP_PAD + GRID_BOTTOM_PAD)
		)
	end
	gridLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(updateGridCanvas)
	task.defer(updateGridCanvas)

	local SAFETY_MARGIN = 4
	local currentColumns = 1
	local function relayoutGridColumns()
		local availableW = (gridScroll.AbsoluteSize.X / GetUIScale()) - GRID_RIGHT_PAD - SAFETY_MARGIN
		if availableW <= 0 then return end
		local columns = FIXED_COLUMNS and math.max(1, FIXED_COLUMNS)
			or math.max(1, math.floor((availableW + CELL_GAP) / (MIN_CELL_W + CELL_GAP)))
		if not FIXED_COLUMNS and MAX_COLUMNS then columns = math.min(columns, math.max(1, MAX_COLUMNS)) end
		local cellW = math.floor((availableW - (columns - 1) * CELL_GAP) / columns)
		currentColumns = columns
		gridLayout.CellSize = UDim2.fromOffset(math.max(FIXED_COLUMNS and 1 or MIN_CELL_W, cellW), CELL_H)
	end
	gridScroll:GetPropertyChangedSignal("AbsoluteSize"):Connect(relayoutGridColumns)
	task.defer(relayoutGridColumns)

	if not showNativeScrollbar then
		AddScrollbar(gridScroll)
		AddContentScrollThumb(gridScroll, gridLayout, outer, self._janitor)
	end

	local MAX_OUTER_H = opts.Height or 300
	local showingCards = false

	local function applyOuterHeight(target)
		Tween(outer, { Size = UDim2.new(1, 0, 0, target) }, 0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
	end

	local EMPTY_STATE_H = 220
	local function resizeOuterEmpty()
		showingCards = false
		if opts.FixedHeight then
			applyOuterHeight(MAX_OUTER_H)
			return
		end
		applyOuterHeight(math.min(headerH + OUTER_V_PAD + EMPTY_STATE_H + OUTER_V_PAD, MAX_OUTER_H))
	end

	local function resizeOuterToGridContent()
		if not showingCards then return end
		if opts.FixedHeight then
			applyOuterHeight(MAX_OUTER_H)
			return
		end
		local contentH = gridLayout.AbsoluteContentSize.Y
		if contentH <= 0 then return end
		local target = math.min(headerH + OUTER_V_PAD + contentH + OUTER_V_PAD, MAX_OUTER_H)
		applyOuterHeight(target)
	end
	gridLayout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(resizeOuterToGridContent)

	local statusHolder = Instance.new("Frame")
	statusHolder.BackgroundTransparency = 1
	statusHolder.Position = UDim2.fromOffset(0, headerH)
	statusHolder.Size = UDim2.new(1, 0, 1, -headerH)
	statusHolder.Visible = false
	statusHolder.ZIndex = Z.Content + 2
	statusHolder.Parent = content

	local statusLayout = Instance.new("UIListLayout")
	statusLayout.FillDirection = Enum.FillDirection.Vertical
	statusLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	statusLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	statusLayout.Padding = UDim.new(0, 6)
	statusLayout.Parent = statusHolder

	local statusIcon = Instance.new("ImageLabel")
	statusIcon.BackgroundTransparency = 1
	statusIcon.ImageColor3 = NullUI.Theme.TextDim
	statusIcon.Size = UDim2.fromOffset(24, 24)
	statusIcon.LayoutOrder = 1
	statusIcon.Visible = false
	statusIcon.ZIndex = Z.Content + 3
	statusIcon.Parent = statusHolder

	local statusLabel = Instance.new("TextLabel")
	statusLabel.BackgroundTransparency = 1
	statusLabel.FontFace = NullUI.Theme.FontRegular
	statusLabel.TextColor3 = NullUI.Theme.TextDim
	statusLabel.TextSize = 12
	statusLabel.TextWrapped = true
	statusLabel.TextXAlignment = Enum.TextXAlignment.Center
	statusLabel.AutomaticSize = Enum.AutomaticSize.Y
	statusLabel.Size = UDim2.new(1, -20, 0, 16)
	statusLabel.LayoutOrder = 2
	statusLabel.ZIndex = Z.Content + 3
	statusLabel.Parent = statusHolder

	local STATUS_ICONS = { loading = "loader-circle", empty = "frown", error = "triangle-alert" }

	local function openCardMenu(anchor, actions)
		if type(actions) ~= "table" or #actions == 0 then return end

		local popup, backdrop
		local function closeMenu()
			RegisterPopupClose(closeMenu)
			if backdrop then backdrop:Destroy(); backdrop = nil end
			if popup then popup:Destroy(); popup = nil end
		end

		RegisterPopupOpen(closeMenu)
		backdrop = MakePopupBackdrop(closeMenu)

		local rowH, gap, pad = 32, 2, 8
		local popupW = 190
		local popupH = pad * 2 + #actions * rowH + math.max(0, #actions - 1) * gap
		local scale = GetUIScale()
		local view = ViewportSize()
		local anchorPos, anchorSize = anchor.AbsolutePosition, anchor.AbsoluteSize
		local px = (anchorPos.X + anchorSize.X) / scale - popupW
		local py = (anchorPos.Y + anchorSize.Y) / scale + 5
		px = SafeClamp(px, 8, view.X / scale - popupW - 8)
		py = SafeClamp(py, 8, view.Y / scale - popupH - 8)

		popup = Instance.new("CanvasGroup")
		popup.Name = "CardActionsPopup"
		popup.Active = true
		popup.BackgroundColor3 = NullUI.Theme.Background
		popup.BackgroundTransparency = 0.04
		popup.BorderSizePixel = 0
		popup.Position = UDim2.fromOffset(math.round(px), math.round(py))
		popup.Size = UDim2.fromOffset(popupW, popupH)
		popup.ZIndex = Z.Popup
		popup.Parent = NullUI._Root
		Corner(popup, 10)
		Stroke(popup, Color3.new(1, 1, 1), 1, 0.9)
		GlassLayer(popup, 10, 0.985)

		local actionsHolder = Instance.new("Frame")
		actionsHolder.Name = "Actions"
		actionsHolder.BackgroundTransparency = 1
		actionsHolder.Size = UDim2.fromScale(1, 1)
		actionsHolder.ZIndex = Z.Popup + 1
		actionsHolder.Parent = popup

		local popupPad = Instance.new("UIPadding")
		popupPad.PaddingTop = UDim.new(0, pad)
		popupPad.PaddingBottom = UDim.new(0, pad)
		popupPad.PaddingLeft = UDim.new(0, pad)
		popupPad.PaddingRight = UDim.new(0, pad)
		popupPad.Parent = actionsHolder

		local popupLayout = Instance.new("UIListLayout")
		popupLayout.Padding = UDim.new(0, gap)
		popupLayout.SortOrder = Enum.SortOrder.LayoutOrder
		popupLayout.Parent = actionsHolder

		for i, action in ipairs(actions) do
			local button = Instance.new("TextButton")
			button.Name = "Action" .. i
			button.Text = ""
			button.AutoButtonColor = false
			button.BackgroundColor3 = Color3.new(1, 1, 1)
			button.BackgroundTransparency = 1
			button.BorderSizePixel = 0
			button.Size = UDim2.new(1, 0, 0, rowH)
			button.LayoutOrder = i
			button.ZIndex = Z.Popup + 1
			button.Parent = actionsHolder
			Corner(button, 7)

			local icon = Instance.new("ImageLabel")
			icon.BackgroundTransparency = 1
			icon.Image = ResolveIcon(action.Icon or "circle")
			icon.ImageColor3 = action.Danger and NullUI.Theme.Danger or NullUI.Theme.TextDim
			icon.Size = UDim2.fromOffset(14, 14)
			icon.AnchorPoint = Vector2.new(0, 0.5)
			icon.Position = UDim2.new(0, 9, 0.5, 0)
			icon.ZIndex = Z.Popup + 2
			icon.Parent = button

			local label = Instance.new("TextLabel")
			label.BackgroundTransparency = 1
			label.FontFace = NullUI.Theme.FontRegular
			label.Text = tostring(action.Text or "Action")
			label.TextColor3 = action.Danger and NullUI.Theme.Danger or NullUI.Theme.Text
			label.TextSize = 12
			label.TextXAlignment = Enum.TextXAlignment.Left
			label.Position = UDim2.fromOffset(31, 0)
			label.Size = UDim2.new(1, -39, 1, 0)
			label.ZIndex = Z.Popup + 2
			label.Parent = button

			button.MouseEnter:Connect(function()
				Tween(button, { BackgroundTransparency = 0.9 }, 0.1)
			end)
			button.MouseLeave:Connect(function()
				Tween(button, { BackgroundTransparency = 1 }, 0.1)
			end)
			button.MouseButton1Click:Connect(function()
				closeMenu()
				if action.Callback then task.spawn(action.Callback) end
			end)
		end
	end

	local function buildCard(item, animDelay)
		local cell = Instance.new("Frame")
		cell.Name = "GridCard"
		cell.BackgroundColor3 = Color3.new(1, 1, 1)
		cell.BackgroundTransparency = 1
		cell.BorderSizePixel = 0
		cell.ClipsDescendants = true
		cell.ZIndex = Z.Content + 2
		cell.Parent = gridScroll
		Corner(cell, NullUI.Theme.CornerRadiusSm)
		local cellStroke = Stroke(cell, Color3.new(1, 1, 1), 1, 1)

		local cellScale = Instance.new("UIScale")
		cellScale.Scale = 0.9
		cellScale.Parent = cell

		task.delay(animDelay or 0, function()
			if not cell.Parent then return end
			Tween(cell, { BackgroundTransparency = 0.94 }, 0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			Tween(cellStroke, { Transparency = 0.9 }, 0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			Tween(cellScale, { Scale = 1 }, 0.26, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		end)

		local cellPad = Instance.new("UIPadding")
		cellPad.PaddingTop = UDim.new(0, cardPadding)
		cellPad.PaddingBottom = UDim.new(0, cardPadding)
		cellPad.PaddingLeft = UDim.new(0, cardPadding)
		cellPad.PaddingRight = UDim.new(0, cardPadding)
		cellPad.Parent = cell

		local textX = 0
		if item.Icon then
			local ICON_BOX = 24
			local iconHolder = Instance.new("Frame")
			iconHolder.BackgroundColor3 = Color3.new(1, 1, 1)
			iconHolder.BackgroundTransparency = 0.9
			iconHolder.BorderSizePixel = 0
			iconHolder.Size = UDim2.fromOffset(ICON_BOX, ICON_BOX)
			iconHolder.ZIndex = Z.Content + 3
			iconHolder.Parent = cell
			Corner(iconHolder, 7)

			local iconImg = Instance.new("ImageLabel")
			iconImg.BackgroundTransparency = 1
			iconImg.Image = ResolveIcon(item.Icon)
			iconImg.ImageColor3 = NullUI.Theme.Accent
			iconImg.Size = UDim2.fromOffset(13, 13)
			iconImg.AnchorPoint = Vector2.new(0.5, 0.5)
			iconImg.Position = UDim2.fromScale(0.5, 0.5)
			iconImg.ZIndex = Z.Content + 4
			iconImg.Parent = iconHolder

			textX = ICON_BOX + 8
		end

		local hasPrimaryAction = item.Callback ~= nil
		local hasSecondaryAction = item.SecondaryCallback ~= nil
		local hasMenuAction = item.Menu and #item.Menu > 0
		local trailingReserve = (hasPrimaryAction and 26 or 0)
			+ (hasSecondaryAction and 30 or 0)
			+ (hasMenuAction and 30 or 0)
		if hasPrimaryAction then

			local actionBadge = Instance.new("Frame")
			actionBadge.Name = "LoadBadge"
			actionBadge.BackgroundColor3 = NullUI.Theme.Accent
			actionBadge.BackgroundTransparency = 0.8
			actionBadge.BorderSizePixel = 0
			actionBadge.AnchorPoint = Vector2.new(1, 0)
			actionBadge.Position = UDim2.new(1, 0, 0, 0)
			actionBadge.Size = UDim2.fromOffset(22, 22)
			actionBadge.ZIndex = Z.Content + 6
			actionBadge.Parent = cell
			Corner(actionBadge, 7)

			local actionIcon = Instance.new("ImageLabel")
			actionIcon.BackgroundTransparency = 1
			actionIcon.Image = ResolveIcon(item.ActionIcon or "download")
			actionIcon.ImageColor3 = NullUI.Theme.Accent
			actionIcon.Size = UDim2.fromOffset(12, 12)
			actionIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			actionIcon.Position = UDim2.fromScale(0.5, 0.5)
			actionIcon.ZIndex = Z.Content + 7
			actionIcon.Parent = actionBadge

			local actionClick = Instance.new("TextButton")
			actionClick.Text = ""
			actionClick.AutoButtonColor = false
			actionClick.BackgroundTransparency = 1
			actionClick.Size = UDim2.fromScale(1, 1)
			actionClick.ZIndex = Z.Content + 8
			actionClick.Parent = actionBadge
			actionClick.MouseButton1Click:Connect(function()
				item.Callback()
			end)
		end

		if hasSecondaryAction then
			local secondaryBadge = Instance.new("Frame")
			secondaryBadge.Name = "SecondaryActionBadge"
			secondaryBadge.BackgroundColor3 = item.SecondaryDanger
				and Color3.fromRGB(225, 76, 88)
				or NullUI.Theme.Accent
			secondaryBadge.BackgroundTransparency = item.SecondaryDanger and 0.82 or 0.8
			secondaryBadge.BorderSizePixel = 0
			secondaryBadge.AnchorPoint = Vector2.new(1, 0)
			secondaryBadge.Position = UDim2.new(1, hasPrimaryAction and -30 or 0, 0, 0)
			secondaryBadge.Size = UDim2.fromOffset(22, 22)
			secondaryBadge.ZIndex = Z.Content + 6
			secondaryBadge.Parent = cell
			Corner(secondaryBadge, 7)

			local secondaryIcon = Instance.new("ImageLabel")
			secondaryIcon.BackgroundTransparency = 1
			secondaryIcon.Image = ResolveIcon(item.SecondaryIcon or "trash-2")
			secondaryIcon.ImageColor3 = item.SecondaryDanger
				and Color3.fromRGB(255, 125, 135)
				or NullUI.Theme.Accent
			secondaryIcon.Size = UDim2.fromOffset(12, 12)
			secondaryIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			secondaryIcon.Position = UDim2.fromScale(0.5, 0.5)
			secondaryIcon.ZIndex = Z.Content + 7
			secondaryIcon.Parent = secondaryBadge

			local secondaryClick = Instance.new("TextButton")
			secondaryClick.Text = ""
			secondaryClick.AutoButtonColor = false
			secondaryClick.BackgroundTransparency = 1
			secondaryClick.Size = UDim2.fromScale(1, 1)
			secondaryClick.ZIndex = Z.Content + 8
			secondaryClick.Parent = secondaryBadge
			secondaryClick.MouseButton1Click:Connect(function()
				item.SecondaryCallback()
			end)
		end

		if hasMenuAction then
			local menuBadge = Instance.new("Frame")
			menuBadge.Name = "MenuBadge"
			menuBadge.BackgroundColor3 = NullUI.Theme.Accent
			menuBadge.BackgroundTransparency = 0.8
			menuBadge.BorderSizePixel = 0
			menuBadge.AnchorPoint = Vector2.new(1, 0)
			menuBadge.Position = UDim2.new(
				1,
				-((hasPrimaryAction and 30 or 0) + (hasSecondaryAction and 30 or 0)),
				0,
				0
			)
			menuBadge.Size = UDim2.fromOffset(22, 22)
			menuBadge.ZIndex = Z.Content + 6
			menuBadge.Parent = cell
			Corner(menuBadge, 7)

			local menuIcon = Instance.new("ImageLabel")
			menuIcon.BackgroundTransparency = 1
			menuIcon.Image = ResolveIcon("Lucide:settings")
			menuIcon.ImageColor3 = NullUI.Theme.Accent
			menuIcon.Size = UDim2.fromOffset(12, 12)
			menuIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			menuIcon.Position = UDim2.fromScale(0.5, 0.5)
			menuIcon.ZIndex = Z.Content + 7
			menuIcon.Parent = menuBadge

			local menuClick = Instance.new("TextButton")
			menuClick.Text = ""
			menuClick.AutoButtonColor = false
			menuClick.BackgroundTransparency = 1
			menuClick.Size = UDim2.fromScale(1, 1)
			menuClick.ZIndex = Z.Content + 8
			menuClick.Parent = menuBadge
			menuClick.MouseButton1Click:Connect(function()
				openCardMenu(menuBadge, item.Menu)
			end)
		end

		local cursorY = 0

		local titleLbl = Instance.new("TextLabel")
		titleLbl.BackgroundTransparency = 1
		titleLbl.FontFace = NullUI.Theme.Font
		titleLbl.Text = item.Title or "Untitled"
		titleLbl.TextColor3 = NullUI.Theme.Text
		titleLbl.TextSize = 13
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextYAlignment = Enum.TextYAlignment.Center
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.Position = UDim2.fromOffset(textX, item.Icon and 4 or cursorY)
		titleLbl.Size = UDim2.new(1, -(textX + trailingReserve), 0, item.Icon and 24 or 16)
		titleLbl.ZIndex = Z.Content + 3
		titleLbl.Parent = cell
		cursorY = math.max(item.Icon and (24 + 6) or 0, cursorY + 16 + 3)

		if item.Description and item.Description ~= "" then

			local descLbl = Instance.new("TextLabel")
			descLbl.BackgroundTransparency = 1
			descLbl.FontFace = NullUI.Theme.FontRegular
			descLbl.Text = item.Description
			descLbl.TextColor3 = NullUI.Theme.TextDim
			descLbl.TextSize = 11
			descLbl.TextWrapped = true
			descLbl.TextTruncate = Enum.TextTruncate.None
			descLbl.TextXAlignment = Enum.TextXAlignment.Left
			descLbl.TextYAlignment = Enum.TextYAlignment.Top
			descLbl.Position = UDim2.fromOffset(0, cursorY)
			descLbl.Size = UDim2.new(1, -trailingReserve, 0, descriptionHeight)
			descLbl.ZIndex = Z.Content + 3
			descLbl.Parent = cell
			cursorY = cursorY + descriptionHeight + 3
		end

		if item.Byline and item.Byline ~= "" then
			local bylineLbl = Instance.new("TextLabel")
			bylineLbl.BackgroundTransparency = 1
			bylineLbl.FontFace = NullUI.Theme.FontRegular
			bylineLbl.Text = item.Byline
			bylineLbl.TextColor3 = NullUI.Theme.TextDim
			bylineLbl.TextTransparency = 0.25
			bylineLbl.TextSize = 10
			bylineLbl.TextXAlignment = Enum.TextXAlignment.Left
			bylineLbl.TextTruncate = Enum.TextTruncate.AtEnd
			bylineLbl.Position = UDim2.fromOffset(0, cursorY)
			bylineLbl.Size = UDim2.new(1, -trailingReserve, 0, 12)
			bylineLbl.ZIndex = Z.Content + 3
			bylineLbl.Parent = cell
		end

		if item.Stats and #item.Stats > 0 then
			local statsRow = Instance.new("Frame")
			statsRow.BackgroundTransparency = 1
			statsRow.AnchorPoint = Vector2.new(0, 1)
			statsRow.Position = UDim2.new(0, 0, 1, 0)
			statsRow.Size = UDim2.new(1, 0, 0, 16)
			statsRow.ZIndex = Z.Content + 3
			statsRow.Parent = cell

			local statsLayout = Instance.new("UIListLayout")
			statsLayout.FillDirection = Enum.FillDirection.Horizontal
			statsLayout.Padding = UDim.new(0, 10)
			statsLayout.SortOrder = Enum.SortOrder.LayoutOrder
			statsLayout.Parent = statsRow

			for i, stat in ipairs(item.Stats) do

				local statFrame = Instance.new(stat.Callback and "TextButton" or "Frame")
				statFrame.BackgroundTransparency = 1
				statFrame.AutomaticSize = Enum.AutomaticSize.X
				statFrame.Size = UDim2.fromOffset(0, 14)
				statFrame.LayoutOrder = i
				statFrame.ZIndex = Z.Content + 3
				statFrame.Parent = statsRow
				if stat.Callback then
					statFrame.Text = ""
					statFrame.AutoButtonColor = false
				end

				local statLayout = Instance.new("UIListLayout")
				statLayout.FillDirection = Enum.FillDirection.Horizontal
				statLayout.VerticalAlignment = Enum.VerticalAlignment.Center
				statLayout.Padding = UDim.new(0, 3)
				statLayout.Parent = statFrame

				local statIcon = Instance.new("ImageLabel")
				statIcon.BackgroundTransparency = 1
				statIcon.Image = ResolveIcon(stat.Icon or "circle")
				statIcon.ImageColor3 = NullUI.Theme.TextDim
				statIcon.Size = UDim2.fromOffset(11, 11)
				statIcon.LayoutOrder = 1
				statIcon.ZIndex = Z.Content + 4
				statIcon.Parent = statFrame

				local statLbl = Instance.new("TextLabel")
				statLbl.BackgroundTransparency = 1
				statLbl.FontFace = NullUI.Theme.FontRegular
				statLbl.Text = tostring(stat.Text or "")
				statLbl.TextColor3 = NullUI.Theme.TextDim
				statLbl.TextSize = 10
				statLbl.AutomaticSize = Enum.AutomaticSize.X
				statLbl.Size = UDim2.fromOffset(0, 12)
				statLbl.LayoutOrder = 2
				statLbl.ZIndex = Z.Content + 4
				statLbl.Parent = statFrame

				if stat.Callback then
					statFrame.MouseEnter:Connect(function()
						Tween(statIcon, { ImageColor3 = NullUI.Theme.Accent }, 0.1)
						Tween(statLbl, { TextColor3 = NullUI.Theme.Accent }, 0.1)
					end)
					statFrame.MouseLeave:Connect(function()
						Tween(statIcon, { ImageColor3 = NullUI.Theme.TextDim }, 0.1)
						Tween(statLbl, { TextColor3 = NullUI.Theme.TextDim }, 0.1)
					end)
					statFrame.MouseButton1Click:Connect(function()
						task.spawn(stat.Callback)
					end)
				end
			end
		end

		if item.Callback then

			local hasInteractiveStat = false
			if item.Stats then
				for _, stat in ipairs(item.Stats) do
					if stat.Callback then hasInteractiveStat = true end
				end
			end

			local click = Instance.new("TextButton")
			click.Text = ""
			click.AutoButtonColor = false
			click.BackgroundTransparency = 1
			click.Size = hasInteractiveStat and UDim2.new(1, 0, 1, -20) or UDim2.fromScale(1, 1)
			click.ZIndex = Z.Content + 5
			click.Parent = cell

			click.MouseEnter:Connect(function()
				Tween(cell, { BackgroundTransparency = 0.88 }, 0.12)
				Tween(cellStroke, { Transparency = 0.8 }, 0.12)
			end)
			click.MouseLeave:Connect(function()
				Tween(cell, { BackgroundTransparency = 0.94 }, 0.12)
				Tween(cellStroke, { Transparency = 0.9 }, 0.12)
			end)
			click.MouseButton1Click:Connect(function()
				task.spawn(item.Callback)
			end)
		end

		return cell
	end

	local currentQuery = ""
	local loadToken = 0

	local function clearGrid()
		for _, child in ipairs(gridScroll:GetChildren()) do
			if child.Name == "GridCard" then child:Destroy() end
		end
	end

	local function setStatus(msg, kind)
		local visible = msg ~= nil and msg ~= ""
		statusLabel.Text = msg or ""
		statusHolder.Visible = visible
		local iconName = visible and STATUS_ICONS[kind]
		statusIcon.Visible = iconName ~= nil
		if iconName then
			statusIcon.Image = ResolveIcon(iconName)
		end
	end

	local function computeCellHeight(items)
		local hasIcon, hasDesc, hasByline, hasStats = false, false, false, false
		for _, item in ipairs(items) do
			if item.Icon then hasIcon = true end
			if item.Description and item.Description ~= "" then hasDesc = true end
			if item.Byline and item.Byline ~= "" then hasByline = true end
			if item.Stats and #item.Stats > 0 then hasStats = true end
		end
		local h = 20
		h = h + (hasIcon and 24 or 16) + 3
		if hasDesc then h = h + descriptionHeight + 3 end
		if hasByline then h = h + 12 end
		if hasStats then h = h + 16 + 4 end
		return h
	end

	local function refresh()
		if not opts.Fetch then return end
		loadToken = loadToken + 1
		local myToken = loadToken
		clearGrid()
		gridScroll.CanvasPosition = Vector2.new(0, 0)
		setStatus(opts.LoadingText or "Loading...", "loading")
		resizeOuterEmpty()
		task.spawn(function()
			local ok, items, fetchErr = pcall(opts.Fetch, {
				Query = currentQuery,
				Sort = currentSort,
				PageSize = pageSize,
			})
			if myToken ~= loadToken then return end
			if not ok then
				setStatus(opts.ErrorText or tostring(items), "error")
				resizeOuterEmpty()
				return
			end
			if fetchErr then
				setStatus(opts.ErrorText or tostring(fetchErr), "error")
				resizeOuterEmpty()
				return
			end
			items = items or {}
			if #items == 0 then
				setStatus(opts.EmptyText or "Nothing here yet.", "empty")
				resizeOuterEmpty()
				return
			end
			setStatus(nil)
			if opts.AutoCardHeight ~= false then
				CELL_H = math.max(computeCellHeight(items), opts.MinCardHeight or 0)
				gridLayout.CellSize = UDim2.new(
					gridLayout.CellSize.X.Scale, gridLayout.CellSize.X.Offset,
					0, CELL_H
				)
			end
			showingCards = true
			for i, item in ipairs(items) do

				buildCard(item, math.min(i - 1, 8) * 0.035)
			end

			task.spawn(function()
				RunService.Heartbeat:Wait()
				RunService.Heartbeat:Wait()
				if myToken == loadToken then resizeOuterToGridContent() end
			end)
		end)
	end

	if searchBox then
		local debounceToken = 0
		searchBox:GetPropertyChangedSignal("Text"):Connect(function()
			currentQuery = searchBox.Text
			debounceToken = debounceToken + 1
			local myDebounce = debounceToken
			task.delay(0.35, function()
				if myDebounce == debounceToken then refresh() end
			end)
		end)
	end

	for sortName, entry in pairs(sortButtons) do
		entry.Button.MouseButton1Click:Connect(function()
			if currentSort == sortName then return end
			currentSort = sortName
			for otherName, otherEntry in pairs(sortButtons) do
				local active = otherName == currentSort
				Tween(otherEntry.Button, { BackgroundTransparency = active and 0.85 or 1 }, 0.12)
				Tween(otherEntry.Label, { TextColor3 = active and NullUI.Theme.Text or NullUI.Theme.TextDim }, 0.12)
			end
			refresh()
		end)
	end

	if opts.AutoLoad ~= false and opts.Fetch then
		task.defer(refresh)
	end

	return {
		Instance = outer,
		Refresh = refresh,
		SetQuery = function(_, q)
			currentQuery = q or ""
			if searchBox then searchBox.Text = currentQuery end
			refresh()
		end,
		SetSort = function(_, s)
			currentSort = s
			refresh()
		end,
		Destroy = function() outer:Destroy() end,
	}
end

function NullUI:GetConfig()
	local data = {}
	for flag, api in pairs(NullUI.Flags) do
		if api.Get then
			local ok, value = pcall(api.Get)
			if ok then data[flag] = Serialize(value) end
		end
	end
	return data
end

function NullUI:SetConfig(data, silent)
	if type(data) ~= "table" then return false end
	for flag, raw in pairs(data) do
		local api = NullUI.Flags[flag]
		if api and api.Set then
			pcall(api.Set, api, Deserialize(raw), silent ~= false)
		end
	end
	return true
end

function NullUI:ListUIElements()
	local out = {}
	for flag, api in pairs(NullUI.Flags) do
		local ok, value = pcall(api.Get)
		table.insert(out, {
			Flag  = flag,
			Kind  = api.Kind,
			Label = api.Label,
			Value = ok and value or nil,
		})
	end
	table.sort(out, function(a, b) return a.Flag < b.Flag end)
	return out
end

function NullUI:SetUIElementValue(flag, value, silent)
	local api = NullUI.Flags[flag]
	if not api or not api.Set then
		return false, "Unknown UI element: " .. tostring(flag)
	end
	local ok, err = pcall(api.Set, api, value, silent ~= false)
	if not ok then return false, tostring(err) end
	return true
end

local CONFIGS_FOLDER = "NullUI/Configs"

local function EnsureConfigsFolder()
	if not (fn_isfolder and fn_makefolder) then return false end
	local ok = pcall(function()
		if not fn_isfolder("NullUI") then fn_makefolder("NullUI") end
		if not fn_isfolder(CONFIGS_FOLDER) then fn_makefolder(CONFIGS_FOLDER) end
	end)
	return ok
end

local function SafeConfigName(name)
	name = tostring(name or "config"):gsub("[^%w_%- ]", "_"):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" then name = "config" end
	return name
end

local function ConfigPath(name)
	return CONFIGS_FOLDER .. "/" .. SafeConfigName(name) .. ".json"
end

local function LegacyConfigPath(name)
	return "NullUI/" .. SafeConfigName(name) .. ".json"
end

local function BuildConfigEnvelope(name, data, meta)
	meta = meta or {}
	return {
		Schema      = 1,
		Name        = name,
		Description = meta.Description or "",
		Tags        = meta.Tags or {},
		CreatedAt   = meta.CreatedAt or os.time(),
		Data        = data,
	}
end

local function ReadConfigFile(path)
	if not (fn_isfile and fn_readfile) then return nil, "readfile unavailable" end
	local existsOk, exists = pcall(fn_isfile, path)
	if not existsOk or not exists then return nil, "config does not exist" end
	local ok, raw = pcall(fn_readfile, path)
	if not ok then return nil, raw end
	local decodeOk, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
	if not decodeOk then return nil, "failed to decode config" end
	if type(decoded) ~= "table" then return nil, "malformed config" end

	if decoded.Data == nil then
		return BuildConfigEnvelope(nil, decoded, {}), nil
	end
	return decoded, nil
end

function NullUI:SaveConfig(name, opts)
	if not fn_writefile then return false, "writefile unavailable" end
	opts = opts or {}
	EnsureConfigsFolder()
	name = name or "config"
	local envelope = BuildConfigEnvelope(name, NullUI:GetConfig(), opts)
	local ok, err = pcall(function()
		fn_writefile(ConfigPath(name), HttpService:JSONEncode(envelope))
	end)
	return ok, err
end

function NullUI:LoadConfig(name, silent)
	name = name or "config"
	local envelope, err = ReadConfigFile(ConfigPath(name))
	if not envelope then
		envelope, err = ReadConfigFile(LegacyConfigPath(name))
	end
	if not envelope then return false, err end
	return NullUI:SetConfig(envelope.Data, silent)
end

function NullUI:GetConfigMeta(name)
	local envelope, err = ReadConfigFile(ConfigPath(name))
	if not envelope then return nil, err end
	return {
		Name        = envelope.Name or name,
		Description = envelope.Description or "",
		Tags        = envelope.Tags or {},
		CreatedAt   = envelope.CreatedAt,
	}
end

function NullUI:GetSavedConfig(name)
	local envelope, err = ReadConfigFile(ConfigPath(name))
	if not envelope then return nil, err end
	return envelope, nil
end

function NullUI:ListConfigs()
	if not fn_listfiles then return {}, "listfiles unavailable" end
	EnsureConfigsFolder()
	local ok, files = pcall(fn_listfiles, CONFIGS_FOLDER)
	if not ok or type(files) ~= "table" then return {}, "failed to list configs" end

	local out = {}
	for _, path in ipairs(files) do
		if tostring(path):match("%.json$") then
			local envelope = ReadConfigFile(path)
			if envelope then
				local fileName = tostring(path):match("([^/\\]+)%.json$") or envelope.Name
				table.insert(out, {
					Name        = envelope.Name or fileName,
					FileName    = fileName,
					Description = envelope.Description or "",
					Tags        = envelope.Tags or {},
					CreatedAt   = envelope.CreatedAt or 0,
				})
			end
		end
	end

	table.sort(out, function(a, b) return (a.CreatedAt or 0) > (b.CreatedAt or 0) end)
	return out, nil
end

function NullUI:DeleteConfig(name)
	if not (fn_isfile and fn_delfile) then return false, "delfile unavailable" end
	local path = ConfigPath(name)
	local ok, exists = pcall(fn_isfile, path)
	if not ok or not exists then return false, "config does not exist" end
	local delOk, err = pcall(fn_delfile, path)
	return delOk, err
end

function NullUI:RenameConfig(oldName, newName)
	local envelope, err = ReadConfigFile(ConfigPath(oldName))
	if not envelope then return false, err end
	envelope.Name = newName
	local ok, writeErr = pcall(function()
		EnsureConfigsFolder()
		fn_writefile(ConfigPath(newName), HttpService:JSONEncode(envelope))
	end)
	if not ok then return false, writeErr end
	if ConfigPath(oldName) ~= ConfigPath(newName) then
		pcall(fn_delfile, ConfigPath(oldName))
	end
	return true
end

function NullUI:CreateSnapshot()
	return { Data = NullUI:GetConfig(), CreatedAt = os.time() }
end

function NullUI:RestoreSnapshot(snapshot, silent)
	if type(snapshot) ~= "table" or type(snapshot.Data) ~= "table" then
		return false, "invalid snapshot"
	end
	return NullUI:SetConfig(snapshot.Data, silent)
end

local CLOUD_IDENTITY_PATH = "NullUI/cloud_identity.json"

local function LoadCloudIdentity()
	if fn_isfile and fn_readfile then
		local existsOk, exists = pcall(fn_isfile, CLOUD_IDENTITY_PATH)
		if existsOk and exists then
			local ok, raw = pcall(fn_readfile, CLOUD_IDENTITY_PATH)
			if ok then
				local decodeOk, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
				if decodeOk and type(decoded) == "table" and decoded.Id then
					decoded.Tokens = decoded.Tokens or {}
					return decoded
				end
			end
		end
	end
	return nil
end

local function SaveCloudIdentity(identity)
	if not fn_writefile then return end
	EnsureAssetsFolder()
	pcall(fn_writefile, CLOUD_IDENTITY_PATH, HttpService:JSONEncode(identity))
end

local function GetOrCreateCloudIdentity()
	local identity = LoadCloudIdentity()
	if identity then return identity end
	identity = { Id = HttpService:GenerateGUID(false), Tokens = {} }
	SaveCloudIdentity(identity)
	return identity
end

local CLOUD_PUBLISH_COOLDOWN = 15
local LastCloudPublishAt = 0

function NullUI:CloudService(opts)
	opts = opts or {}
	local baseUrl = opts.BaseUrl
	local scriptId = opts.Script or "default"
	local identity = GetOrCreateCloudIdentity()
	local httpRequest = (syn and syn.request) or http_request or request

	local function apiRequest(method, path, body, extraHeaders)
		if not httpRequest then
			return nil, "Your executor doesn't support HTTP requests."
		end
		if not baseUrl or baseUrl == "" then
			return nil, "No cloud BaseUrl configured -- point CloudService's BaseUrl at your own backend."
		end

		local headers = {
			["Content-Type"] = "application/json",
			["X-NullUI-Identity"] = identity.Id,
			["X-NullUI-Script"] = scriptId,
		}
		if extraHeaders then
			for k, v in pairs(extraHeaders) do headers[k] = v end
		end

		local ok, res = pcall(httpRequest, {
			Url = baseUrl .. path,
			Method = method,
			Headers = headers,
			Body = body and HttpService:JSONEncode(body) or nil,
		})
		if not ok then return nil, tostring(res) end

		if res.StatusCode and (res.StatusCode < 200 or res.StatusCode >= 300) then
			local message = res.Body
			local decodeOk, decoded = pcall(function() return HttpService:JSONDecode(res.Body) end)
			if decodeOk and type(decoded) == "table" and decoded.error then
				message = tostring(decoded.error)
			end
			return nil, "HTTP " .. tostring(res.StatusCode) .. ": " .. tostring(message)
		end

		if res.Body == nil or res.Body == "" then return {}, nil end
		local decodeOk, decoded = pcall(function() return HttpService:JSONDecode(res.Body) end)
		if not decodeOk then return nil, "Failed to decode response." end
		return decoded, nil
	end

	local api = { Identity = identity.Id }

	function api:List(state)
		state = state or {}
		local query = "?sort=" .. HttpService:UrlEncode(state.Sort or "top")
		if state.Query and state.Query ~= "" then
			query = query .. "&q=" .. HttpService:UrlEncode(state.Query)
		end
		if state.Cursor then
			query = query .. "&cursor=" .. HttpService:UrlEncode(tostring(state.Cursor))
		end
		query = query .. "&limit=" .. tostring(state.PageSize or 20)

		local decoded, err = apiRequest("GET", "/configs" .. query)
		if not decoded then return nil, err end
		return decoded.Items or {}, decoded.NextCursor
	end

	function api:ListMine()
		local decoded, err = apiRequest("GET", "/configs/mine")
		if not decoded then return nil, err end
		return decoded.Items or {}
	end

	function api:GetByShareCode(shareCode)
		return apiRequest("GET", "/configs/code/" .. HttpService:UrlEncode(tostring(shareCode)))
	end

	function api:Publish(meta, data)
		meta = meta or {}
		local now = os.clock()
		if now - LastCloudPublishAt < CLOUD_PUBLISH_COOLDOWN then
			return nil, string.format(
				"Please wait %ds before publishing again.",
				math.ceil(CLOUD_PUBLISH_COOLDOWN - (now - LastCloudPublishAt))
			)
		end

		local cleanName, nameBlocked = NullUI:SanitizeText(meta.Name, { MaxLength = 60 })
		if nameBlocked or cleanName == "" then
			return nil, "Name was empty or blocked by the content filter."
		end
		local cleanDesc, descBlocked = NullUI:SanitizeText(meta.Description or "", { MaxLength = 280 })
		if descBlocked then
			return nil, "Description was blocked by the content filter."
		end

		local cleanTags = {}
		for _, tag in ipairs(meta.Tags or {}) do
			local cleanTag = NullUI:SanitizeText(tag, { MaxLength = 24 })
			if cleanTag ~= "" then table.insert(cleanTags, cleanTag) end
			if #cleanTags >= 8 then break end
		end

		LastCloudPublishAt = now

		local decoded, err = apiRequest("POST", "/configs", {
			Name = cleanName,
			Description = cleanDesc,
			Tags = cleanTags,
			Data = data or NullUI:GetConfig(),
		})
		if not decoded then return nil, err end

		if decoded.Id and decoded.OwnerToken then
			identity.Tokens[decoded.Id] = decoded.OwnerToken
			SaveCloudIdentity(identity)
		end
		return decoded
	end

	function api:Delete(id)
		local token = identity.Tokens[id]
		if not token then
			return false, "You don't have publish rights for this config on this device."
		end
		local decoded, err = apiRequest("DELETE", "/configs/" .. id, nil, {
			["X-NullUI-Owner-Token"] = token,
		})
		if not decoded then return false, err end
		identity.Tokens[id] = nil
		SaveCloudIdentity(identity)
		return true
	end

	function api:Like(id)
		local decoded, err = apiRequest("POST", "/configs/" .. id .. "/like")
		if not decoded then return false, err end
		return true
	end

	function api:Download(id)
		return apiRequest("POST", "/configs/" .. id .. "/download")
	end

	function api:SendChatMessage(userId, text)
		return apiRequest("POST", "/chat/send", { UserId = userId, Text = text })
	end

	function api:PollChatMessages(sinceId)
		local decoded, err = apiRequest("GET", "/chat?since=" .. tostring(sinceId or 0))
		if not decoded then return nil, err end
		return decoded.Messages or {}
	end

	function api:ReportChatMessage(messageId)
		local decoded, err = apiRequest("POST", "/chat/" .. tostring(messageId) .. "/report")
		if not decoded then return false, err end
		return true
	end

	function api:Heartbeat(payload)
		local decoded, err = apiRequest("POST", "/presence/heartbeat", payload)
		if not decoded then return false, err end
		return true
	end

	function api:GetActiveCount()
		local decoded, err = apiRequest("GET", "/presence/count")
		if not decoded then return nil, err end
		return decoded.Count or 0
	end

	function api:GetLeaderboard(limit)
		local decoded, err = apiRequest("GET", "/presence/leaderboard?limit=" .. tostring(limit or 10))
		if not decoded then return nil, err end
		return decoded.Items or {}
	end

	return api
end

function NullUI:CreateAIAssistant(opts)
	opts = opts or {}
	local providers = opts.Providers or {}
	local tools = opts.Tools or (opts.Window and opts.Window:_BuildDefaultChatTools()) or {}
	local systemPrompt = opts.SystemPrompt
		or (opts.Window and opts.Window:_BuildDefaultSystemPrompt())
		or "You are a helpful assistant."
	local maxRounds = opts.MaxRounds or 6
	local maxTokens = opts.MaxTokens or 2048
	local httpRequest = (syn and syn.request) or http_request or request

	local function toOpenAITools()
		local out = {}
		for _, tool in ipairs(tools) do
			table.insert(out, {
				type = "function",
				["function"] = {
					name        = tool.Name,
					description = tool.Description,
					parameters  = tool.Parameters,
				},
			})
		end
		return out
	end

	local persistPath = nil
	if opts.Persist then
		persistPath = ASSETS_FOLDER .. "/" .. SafeConfigName(tostring(opts.Persist)) .. ".chat.json"
	end

	local function loadHistory()
		if not (persistPath and fn_isfile and fn_readfile) then return nil end
		local existsOk, exists = pcall(fn_isfile, persistPath)
		if not existsOk or not exists then return nil end
		local ok, raw = pcall(fn_readfile, persistPath)
		if not ok then return nil end
		local decodeOk, decoded = pcall(function() return HttpService:JSONDecode(raw) end)
		if decodeOk and type(decoded) == "table" then return decoded end
		return nil
	end

	local conversation = loadHistory() or { { role = "system", content = systemPrompt } }

	local function saveHistory()
		if not (persistPath and fn_writefile) then return end
		EnsureAssetsFolder()
		pcall(fn_writefile, persistPath, HttpService:JSONEncode(conversation))
	end

	local function callProvider(provider, messages)
		local body = HttpService:JSONEncode({
			model      = provider.Model,
			messages   = messages,
			tools      = toOpenAITools(),
			max_tokens = maxTokens,
		})

		local ok, res = pcall(httpRequest, {
			Url = provider.Endpoint,
			Method = "POST",
			Headers = {
				["Authorization"] = "Bearer " .. tostring(provider.ApiKey),
				["Content-Type"]  = "application/json",
			},
			Body = body,
		})
		if not ok then return nil, tostring(res), false end

		if res.StatusCode and res.StatusCode ~= 200 then
			local message = res.Body
			local parseOk, parsed = pcall(function() return HttpService:JSONDecode(res.Body) end)
			if parseOk and type(parsed) == "table" then
				local errField = parsed.error
				if type(errField) == "table" and errField.message then
					message = tostring(errField.message)
				elseif type(errField) == "string" then
					message = errField
				end
			end
			local rateLimited = res.StatusCode == 429
			if rateLimited then message = message .. " (daily free-tier limit)" end
			return nil, provider.Name .. " API error " .. tostring(res.StatusCode) .. ": " .. message, rateLimited
		end

		local decodeOk, decoded = pcall(function() return HttpService:JSONDecode(res.Body) end)
		if not decodeOk then return nil, provider.Name .. ": failed to decode API response.", false end
		return decoded, nil, false
	end

	local function callAI(messages)
		if not httpRequest then
			return nil, "Your executor doesn't support HTTP requests."
		end
		local lastErr = "No AI provider configured -- add at least one entry with an ApiKey to Providers."
		for _, provider in ipairs(providers) do
			if provider.ApiKey and provider.ApiKey ~= "" then
				local decoded, err, rateLimited = callProvider(provider, messages)
				if decoded then return decoded end
				lastErr = err
				if not rateLimited then return nil, lastErr end
			end
		end
		return nil, lastErr
	end

	local assistant = {}
	local stopRequested = false
	local busy = false

	function assistant:Stop()
		stopRequested = true
	end

	function assistant:IsBusy()
		return busy
	end

	function assistant:GetHistory()
		return conversation
	end

	function assistant:Reset()
		table.clear(conversation)
		table.insert(conversation, { role = "system", content = systemPrompt })
		saveHistory()
	end

	function assistant:Ask(panel, userText)
		table.insert(conversation, { role = "user", content = userText })
		panel:ShowTyping()
		stopRequested = false
		busy = true

		for _ = 1, maxRounds do
			if stopRequested then
				busy = false
				panel:HideTyping()
				panel:AddMessage("assistant", "(stopped)")
				saveHistory()
				return
			end

			local response, err = callAI(conversation)
			if not response then
				busy = false
				panel:HideTyping()
				panel:AddMessage("assistant", "Error: " .. tostring(err))
				saveHistory()
				return
			end

			local choice  = response.choices and response.choices[1]
			local message = choice and choice.message
			if not message then
				busy = false
				panel:HideTyping()
				panel:AddMessage("assistant", "Error: empty response from API.")
				saveHistory()
				return
			end

			table.insert(conversation, message)

			local calls = message.tool_calls
			local hasCalls = calls and #calls > 0
			local content = message.content or ""

			local _, fenceCount = content:gsub("```", "")
			local truncated = choice.finish_reason == "length" or fenceCount % 2 == 1

			if message.content and message.content ~= "" then
				if not hasCalls and not truncated then panel:HideTyping() end
				panel:AddMessage("assistant", message.content)
			end

			if hasCalls then
				for _, call in ipairs(calls) do
					local argsOk, args = pcall(function()
						return HttpService:JSONDecode(call["function"].arguments)
					end)
					local result = panel:HandleToolCall(call["function"].name, argsOk and args or {})
					table.insert(conversation, {
						role = "tool",
						tool_call_id = call.id,
						content = HttpService:JSONEncode(result == nil and {} or result),
					})
				end
			elseif truncated then
				table.insert(conversation, {
					role = "user",
					content = "You got cut off. Continue exactly where you left off -- don't repeat "
						.. "anything, don't restart the explanation.",
				})
			else
				busy = false
				panel:HideTyping()
				saveHistory()
				return
			end
		end

		busy = false
		panel:HideTyping()
		panel:AddMessage("assistant",
			"(stopped after several rounds of tool calls/continuations -- ask me to continue if you need to)")
		saveHistory()
	end

	return assistant
end

local function DestroyAllWindowJanitors()
	for _, win in ipairs(NullUI._Windows) do
		win._destroyed = true
		if win._janitor then win._janitor:Destroy() end
	end
	table.clear(NullUI._Windows)
end

NullUI._Root.Destroying:Connect(function()
	VisibleWindows = 0
	DestroyAllWindowJanitors()
	SetBlur(false, 0.2)
	task.delay(0.3, function()
		if BlurEffect then
			BlurEffect:Destroy()
			BlurEffect = nil
			BlurTarget = nil
		end
	end)
	LibJanitor:Destroy()
end)

function NullUI:Unload()
	CloseAnyOpenPopup()
	VisibleWindows = 0
	DestroyAllWindowJanitors()
	LibJanitor:Destroy()
	if NullUI._Root then NullUI._Root:Destroy() end
	if BlurEffect then
		BlurEffect:Destroy()
		BlurEffect = nil
		BlurTarget = nil
	end
end

do
	local globalTable = GetGlobalTable()
	globalTable.__NullUI_Unload = function()
		pcall(function() NullUI:Unload() end)
	end
end

return NullUI
end)()

--!nocheck

if type(VindUI)~="table" then
warn("RoseXiterHub: could not load UI library (check connection, re-execute)")
local okMsg,errMsg=pcall(function()
local parent=(gethui and gethui())or game:GetService("CoreGui")
local gui=Instance.new("ScreenGui")
gui.Name="RoseXiterLoadError"
gui.ResetOnSpawn=false
local label=Instance.new("TextLabel")
label.Size=UDim2.new(0.86,0,0.22,0)
label.Position=UDim2.new(0.5,0,0.5,0)
label.AnchorPoint=Vector2.new(0.5,0.5)
label.BackgroundColor3=Color3.fromRGB(16,16,16)
label.BackgroundTransparency=0.08
label.TextColor3=Color3.fromRGB(240,240,240)
label.Font=Enum.Font.GothamSemibold
label.TextWrapped=true
label.TextSize=18
label.Text="RoseXiterHub: UI library could not load.\\nCheck your internet connection and run the script again."
label.Parent=gui
gui.Parent=parent
task.delay(15,function()
if gui then
gui:Destroy()
end
end)
end)
if not okMsg then
warn("RoseXiterHub: also failed to show the load error: " .. tostring(errMsg))
end
return
end
local Players=game:GetService("Players")
local UserInputService=game:GetService("UserInputService")
local RunService=game:GetService("RunService")
local HttpService=game:GetService("HttpService")
local LocalPlayer=Players.LocalPlayer
local uiMouse=LocalPlayer:GetMouse()
local frameId=0
local function readMouseXY()
return uiMouse.X,uiMouse.Y
end
local ROOT_FOLDER="RoseXiterHub"
local SETTINGS_PATH=ROOT_FOLDER .. "/settings.json"
local PROFILES_DIR=ROOT_FOLDER .. "/profiles"
local MACROS_DIR=ROOT_FOLDER .. "/macros"
local MENU_KEY=Enum.KeyCode.RightShift
local TEXT_BRIGHT=Color3.fromRGB(240,240,240)
local TEXT_DIM=Color3.fromRGB(150,150,155)
local ESP_RANGE_MAX=50000
local DEFAULTS={
aimEnabled=false,
aimToggleBind="",
targetSelectBind="",
actionBinds={},
followBindMode="Toggle",
aimMode="Silent Aim",
aimActivation="Hold RMB",
aimFov=280,
aimFov360=true,
aimSmooth=25,
aimPrediction=0.1,
aimHitPart="Closest",
smartAim=false,
smartAimLead=100,
aimVisibleOnly=false,
aimTeamCheck=false,
aimMaxDistance=5000,
aimFloatingBtn=true,
gunM1Aimbot=false,
aimPvpOnly=false,
uiDefaultsRev=0,
tierRev=0,
aimTargetNpcs=true,
aimTargetPlayers=true,
fovCircle=true,
fovFollowMouse=true,
lockAccent="Rose",
extraHighlight=true,
moveBlacklistEnabled=true,
moveBlacklistKind="Fighting Style",
aimMoveBlacklist={},
aimBlacklistAllM1=false,
targetSticky=true,
targetPriority="Crosshair",
silentAutoSwitchMobile=false,
silentAutoSwitchPC=false,
silentAutoSwitchMode="Nearest to view",
silentSwitchRev=0,
espEnabled=false,
espBox=true,
espBoxFill=false,
espHealth=true,
espHealthPct=true,
espHealthSide="Left",
espHealthWidth=4.5,
espName=true,
espInfo=true,
espLevel=true,
espPvp=true,
espHitboxes=true,
espHitboxColor="Rose",
espDistance=true,
espTracer=true,
espTracerOrigin="Bottom",
espTracerThickness=1.25,
espSkeleton=false,
espHeadDot=true,
espIgnoreTeam=false,
espBoxStyle="Corner",
espOpacity=75,
espAccent="Rose",
espTeamColor=false,
espRange=100,
espTextSize=13,
espBoxThickness=1.5,
espCornerLength=20,
espFillOpacity=8,
espTransparencyMode="Auto",
espRenderer="GUI",
speedRev=0,
boostBindRev=0,
boostBindMode="Toggle",
speedEnabled=false,
infiniteSoru=false,
speedRunMultiplier=1.0,
speedFlyMultiplier=1.0,
speedSwimMultiplier=1.0,
speedDashMultiplier=1.0,
speedBoostMultiplier=2.0,
soulGuitarM1SpeedEnabled=false,
soulGuitarM1SpeedForce=100,
sanguineZBoostEnabled=false,
sanguineZBoostForce=700,
speedBoostBind="",
speedNativeDragon=true,
infiniteJumps=false,
speedFactor=16,
customDash=false,
dashPower=0,
jumpPowerEnabled=false,
jumpHeight=2.5,
superJump=true,
superJumpPower=330,
walkOnWater=false,
walkOnLava=false,
noTerrainDamage=true,
followNoclip=false,
noStun=false,
hitboxEnabled=false,
hitboxSize=10,
hitboxShowExpanded=true,
buddyBuff=true,
spikeyBuff=true,
cooldownHud=true,
cooldownAll=false,
cdHudX=0.5,
cdHudY=0.74,
mobileAimX=0.80,
mobileAimY=0.30,
mobileChipPos={},
pcButtons=true,
pcHudX=0.80,
pcHudY=0.30,
mobileButtons=true,
mobBtnTarget=false,
mobBtnSoru=false,
mobBtnAim=true,
mobBtnSpeed=false,
mobBtnBoost=true,
mobBtnSanguineZ=true,
mobBtnFlash=false,
mobBtnFollow=false,
mobBtnElev=false,
mobBtnKen=false,
mobBtnHaki=false,
mobBtnNoStun=false,
mobBtnHitbox=false,
mobBtnSmart=false,
mobBtnJumps=false,
mobBtnV4=false,
mobBtnV4Skill=false,
mobBtnKenTrick=false,
mobBtnCombo=false,
mobBtnJumpBtn=true,
mobBtnSuperJump=true,
mobilePillsRev=0,
flashStepAim=true,
soruRangeCheck=true,
flashStepCombo=false,
flashStepComboKey="Z",
flashStepComboKind="Melee",
kenTrick=false,
kenTrickRange=160,
kenTrickPulse=0.45,
autoV3=false,
autoV4=true,
autoV4Skill=true,
followEnabled=false,
followDistance=6,
followSpeed=240,
followSmooth=70,
elevEnabled=false,
elevThreshold=35,
elevHealPercent=90,
elevHeight=600,
elevSpeed=400,
elevRev=0,
fpsNoShadows=false,
fpsLowQuality=false,
fpsNoEffects=false,
fpsMinimalEffects=true,
effectsRev=0,
fpsNoLights=false,
fpsHideAccessories=false,
fpsNoEnvironment=false,
fpsUnlockCap=false,
fpsNoShake=false,
fpsFastMode=false,
perfAdaptive=true,
perfEspRate=60,
perfSimpleLock=false,
selectedStyle="Godhuman",
selectedRaceSwitch="Cyborg",
autoHaki=false,
autoKen=false,
kenInvisible=true,
macroName="combo",
macroSpeed=100,
macroLoop=false,
macroCloseOnRecord=true,
macroSmart=true,
profileName="default",
autosave=true,
uiAccent="Rose",
styleRev=0,
platform="PC",
platformChosen=false,
statsHud=true,
combatTimerHud=true,
legitMode=false,
statsX=0.012,
statsY=0.018,
menuScale="Auto",
layoutRev=0,
}
function ensureFolder(path)
if type(makefolder)=="function" then
pcall(makefolder,path)
end
end
function readJson(path)
local ok,raw=pcall(function()
if type(isfile)=="function" and not isfile(path)then
return nil
end
return readfile(path)
end)
if not ok or type(raw)~="string" or raw=="" then
return nil
end
local okDecode,data=pcall(function()
return HttpService:JSONDecode(raw)
end)
if okDecode and type(data)=="table" then
return data
end
return nil
end
function writeJson(path,data)
local okEncode,encoded=pcall(function()
return HttpService:JSONEncode(data)
end)
if not okEncode or type(encoded)~="string" then
return false
end
local okWrite=pcall(function()
writefile(path,encoded)
end)
return okWrite
end
function sanitizeProfileName(name)
name=tostring(name or "")
name=name:gsub("^%s+",""):gsub("%s+$","")
name=name:gsub("[^%w%-_ ]","")
name=name:gsub("%s+","_")
if name=="" then
name="default"
end
if#name>32 then
name=name:sub(1,32)
end
return name
end
local State={}
local dirty=false
local saveScheduled=false
local Lock={}
-- RoseXiterHub free-source edition.
-- This build has no license-key validation, purchase prompt, or remote premium bundle.
Lock.tier="free"
Lock.premiumUnlocked=true
Lock.bundleError=nil
function Lock.isFree()
    -- The function name is retained for compatibility with the original code.
    -- Returning false means legacy callers do not apply the original FREE-tier gates.
    return false
end
function Lock.isLockedKey(_key)
    return false
end
function Lock.validatePremiumKey(_rawKey)
    return false,"RoseXiterHub does not use license keys.",true
end
function Lock.initTierFromKey()
    Lock.premiumUnlocked=true
    return true
end
function Lock.stashPremium()
    return false
end
function Lock.restorePremium()
    return false
end
function Lock.applyTierLimits()
    -- Intentionally no tier-based state filtering in this free-source edition.
    return true
end
function Lock.lockTexts(_key,text,description)
    return text,description
end
function Lock.decoratePremium(_card)
    return nil
end
function Lock.premiumize(control)
    return control
end
function Lock.lockOpts(options)
    return options
end
function Lock.addButton(parent,options)
    return parent:AddButton(options)
end
function Lock.tierTab(name)
    return tostring(name)
end
function resetStateTo(source)
for key,default in pairs(DEFAULTS)do
local value=source and source[key]
if type(default)=="table" then
local copy={}
if type(value)=="table" then
for k,v in pairs(value)do
copy[k]=v
end
else
for k,v in pairs(default)do
copy[k]=v
end
end
State[key]=copy
elseif type(value)==type(default)then
State[key]=value
else
State[key]=default
end
end
if
source
and type(source.speedMultiplier)=="number"
and type(source.speedRunMultiplier)~="number"
and type(source.speedFlyMultiplier)~="number"
and type(source.speedSwimMultiplier)~="number"
then
local legacy=math.clamp(source.speedMultiplier,1,3)
State.speedRunMultiplier=legacy
State.speedFlyMultiplier=legacy
State.speedSwimMultiplier=legacy
end
if(tonumber(State.elevRev)or 0)<2 then
State.elevRev=2
State.elevHeight=600
State.elevSpeed=400
State.elevHealPercent=90
end
if(tonumber(State.silentSwitchRev)or 0)<1 then
State.silentSwitchRev=1
State.silentAutoSwitchMobile=false
State.silentAutoSwitchPC=false
end
if(tonumber(State.mobilePillsRev)or 0)<2 then
State.mobilePillsRev=2
State.mobileButtons=true
State.mobileChipPos={}
State.mobBtnTarget=false
State.mobBtnSoru=false
State.mobBtnSpeed=false
State.mobBtnBoost=false
State.mobBtnFlash=false
State.mobBtnV4=false
State.mobBtnV4Skill=false
State.mobBtnFollow=false
State.mobBtnElev=false
State.mobBtnKen=false
State.mobBtnHaki=false
State.mobBtnNoStun=false
State.mobBtnHitbox=false
State.mobBtnSmart=false
State.mobBtnJumps=false
State.mobBtnKenTrick=false
State.mobBtnCombo=false
end
if(tonumber(State.mobilePillsRev)or 0)<3 then
State.mobilePillsRev=3
State.mobBtnAim=true
end
if(tonumber(State.effectsRev)or 0)<1 then
State.effectsRev=1
State.fpsMinimalEffects=true
State.fpsNoEffects=false
end
if(tonumber(State.layoutRev)or 0)<1 then
State.layoutRev=1
if type(State.aimMaxDistance)=="number" and State.aimMaxDistance>5000 then
State.aimMaxDistance=5000
end
local oldMult=tonumber(State.speedRunMultiplier)
if oldMult and oldMult>0 then
State.speedFactor=math.clamp(math.floor(16*oldMult+0.5),16,800)
end
end
if(tonumber(State.uiDefaultsRev)or 0)<1 then
State.uiDefaultsRev=1
if tonumber(State.espOpacity)==10 then
State.espOpacity=75
end
State.aimPvpOnly=false
end
if(tonumber(State.uiDefaultsRev)or 0)<2 then
State.uiDefaultsRev=2
if State.espRenderer=="Auto" or State.espRenderer==nil then
State.espRenderer="Drawing"
end
end
if(tonumber(State.uiDefaultsRev)or 0)<3 then
State.uiDefaultsRev=3
if type(State.aimMaxDistance)~="number" or State.aimMaxDistance<=2000 then
State.aimMaxDistance=5000
end
end
if(tonumber(State.speedRev)or 0)<1 then
State.speedRev=1
State.speedFactor=16
State.speedRunMultiplier=1.0
State.speedFlyMultiplier=1.0
State.speedSwimMultiplier=1.0
State.speedDashMultiplier=1.0
State.dashPower=0
State.customDash=false
if
type(State.actionBinds)=="table"
and(State.actionBinds.boost==nil or State.actionBinds.boost=="")
and type(State.speedBoostBind)=="string"
and State.speedBoostBind~=""
then
State.actionBinds.boost=State.speedBoostBind
end
State.speedBoostBind=""
State.mobBtnBoost=true
end
if(tonumber(State.boostBindRev)or 0)<1 then
State.boostBindRev=1
if type(State.actionBinds)=="table" and(State.actionBinds.boost==nil or State.actionBinds.boost=="")then
State.actionBinds.boost="key:B"
end
if State.boostBindMode~="Hold" then
State.boostBindMode="Toggle"
end
end
end
function snapshot()
local data={}
for key in pairs(DEFAULTS)do
data[key]=State[key]
end
return data
end
function saveNow()
dirty=false
return writeJson(SETTINGS_PATH,snapshot())
end
function markDirty()
dirty=true
if not State.autosave then
return
end
if saveScheduled then
return
end
saveScheduled=true
task.delay(0.35,function()
saveScheduled=false
if dirty and State.autosave then
saveNow()
end
end)
end
(function()
local env=getgenv and getgenv()or nil
local old=env and env.ROSEXITER_HUB or nil
if old and type(old.Destroy)=="function" then
pcall(old.Destroy)
end
local ok,g=pcall(function()
local gm=game:GetService("ReplicatedStorage"):FindFirstChild("Global")
return gm and require(gm)or nil
end)
if ok and type(g)=="table" then
local l=rawget(g,"__roseXiterHubCleanups")
if type(l)=="table" then
for i=#l,1, -1 do
pcall(l[i])
end
end
pcall(rawset,g,"__roseXiterHubCleanups",{})
end
end)()
Lock.instanceMarker=game:GetService("ReplicatedStorage"):FindFirstChild("RoseXiterHubActive")
if not Lock.instanceMarker then
Lock.instanceMarker=Instance.new("StringValue")
Lock.instanceMarker.Name="RoseXiterHubActive"
Lock.instanceMarker.Parent=game:GetService("ReplicatedStorage")
end
Lock.instanceToken=tostring({}).. string.format("%.3f:%d",os.clock(),math.random(100000,999999))
Lock.instanceMarker.Value=Lock.instanceToken
ensureFolder(ROOT_FOLDER)
ensureFolder(PROFILES_DIR)
ensureFolder(MACROS_DIR)
resetStateTo(readJson(SETTINGS_PATH))
-- All local code included in this file runs without a license check.
Lock.tier="free"
Lock.premiumUnlocked=true
Lock.bundleError=nil
Lock.applyTierLimits()
if(tonumber(State.styleRev)or 0)<1 then
State.styleRev=1
State.uiAccent="Rose"
State.lockAccent="Rose"
State.espAccent="Rose"
State.espHitboxColor="Rose"
markDirty()
end
local Targeting={}
Targeting._collectionService=game:GetService("CollectionService")
local currentTarget=nil
function Targeting.isTouchHardware()
local ok,plat=pcall(function()
return UserInputService:GetPlatform()
end)
if ok and plat~=nil then
local name=tostring(plat)
if string.find(name,"Android",1,true)or string.find(name,"iOS",1,true)or string.find(name,"TVOS",1,true)then
return true
end
if string.find(name,"Windows",1,true)or string.find(name,"OSX",1,true)or string.find(name,"Linux",1,true)then
return false
end
end
if UserInputService.TouchEnabled~=true then
return false
end
if UserInputService.MouseEnabled==true or UserInputService.KeyboardEnabled==true then
return false
end
return true
end
function Targeting.isMobileMode()
if State.platform=="Mobile" then
return true
elseif State.platform=="PC" then
return false
end
return Targeting.isTouchHardware()
end
local cachedLocalRoot=nil
local cachedLocalRootChar=nil
local function getLocalRoot()
local ch=LocalPlayer.Character
if not ch then
cachedLocalRoot,cachedLocalRootChar=nil,nil
return nil
end
if cachedLocalRootChar==ch and cachedLocalRoot and cachedLocalRoot.Parent==ch then
return cachedLocalRoot
end
cachedLocalRootChar=ch
cachedLocalRoot=ch:FindFirstChild("HumanoidRootPart")or ch:FindFirstChild("UpperTorso")or ch:FindFirstChild("Torso")
return cachedLocalRoot
end
local function sameTeam(player)
if player==LocalPlayer then
return true
end
local lpTeam=LocalPlayer.Team
if lpTeam~=nil and player.Team~=nil then
return player.Team==lpTeam
end
return false
end
local function playerRoot(character)
return character:FindFirstChild("HumanoidRootPart")
or character:FindFirstChild("UpperTorso")
or character:FindFirstChild("Torso")
end
local function currentOrigin()
local root=getLocalRoot()
if root then
return root.Position
end
local cam=workspace.CurrentCamera
return cam and cam.CFrame.Position or Vector3.zero
end
local FACTIONS={
Pirates={name="Pirate",color=Color3.fromRGB(255,150,88)},
Marines={name="Marine",color=Color3.fromRGB(108,184,255)},
}
local NEUTRAL_FACTION={name="Neutral",color=Color3.fromRGB(196,198,212)}
local function playerFaction(player)
local team=player and player.Team
local info=team and FACTIONS[team.Name]
if info then
return info.name,info.color
end
return NEUTRAL_FACTION.name,NEUTRAL_FACTION.color
end
local function formatCompact(value)
value=tonumber(value)or 0
local abs=math.abs(value)
if abs>=1e9 then
return string.format("%.2fB",value/1e9)
elseif abs>=1e6 then
return string.format("%.2fM",value/1e6)
elseif abs>=1e4 then
return string.format("%.1fK",value/1e3)
end
return tostring(math.floor(value+0.5))
end
local function playerBounty(player)
if not player then
return nil,nil
end
local stats=player:FindFirstChild("leaderstats")
local value=stats and stats:FindFirstChild("Bounty/Honor")
if not value or not value:IsA("ValueBase")then
return nil,nil
end
local team=player.Team
local label="Bounty/Honor"
if team then
if team.Name=="Pirates" then
label="Bounty"
elseif team.Name=="Marines" then
label="Honor"
end
end
return tonumber(value.Value),label
end
function Targeting.readLevel(player)
local data=player:FindFirstChild("Data")
local value=data and data:FindFirstChild("Level")
if value and value:IsA("ValueBase")then
return tonumber(value.Value)
end
return tonumber(player:GetAttribute("Level"))
end
local function playerLevel(player)
if not player then
return nil
end
local ok,level=pcall(Targeting.readLevel,player)
if ok and level then
return math.floor(level)
end
return nil
end
Targeting._metaCache=setmetatable({},{__mode="k"})
function Targeting.getMeta(player)
local cache=Targeting._metaCache
local m=cache[player]
local now=os.clock()
if m and now<m.nextCheck then
return m
end
if not m then
m={}
cache[player]=m
end
local faction,factionColor=playerFaction(player)
local bounty,bountyLabel=playerBounty(player)
m.faction=faction
m.factionColor=factionColor
m.bounty=bounty
m.bountyLabel=bountyLabel
m.level=playerLevel(player)
local team=player.Team
m.team=team~=nil and player.TeamColor.Color or nil
m.pvpDisabled=player:GetAttribute("PvpDisabled")==true
m.pvpTag=Targeting._collectionService:HasTag(player,"PvP" .. LocalPlayer.Name)==true
m.inSafeZone=player:GetAttribute("InSafeZone")==true
m.inDangerZone=player:GetAttribute("InDangerZone")==true
m.pvpOverlay=nil
if player~=LocalPlayer then
local okO,txt=pcall(Targeting._pvpOverlayText,player)
if okO and type(txt)=="string" and txt~="" then
m.pvpOverlay=txt
end
end
m.nextCheck=now+1.0
return m
end
function Targeting._pvpOverlayText(player)
local ch=player.Character
if not ch then
return nil
end
local function textOf(bg)
local okEn,en=pcall(function()
return bg.Enabled
end)
if not okEn or en==false then
return nil
end
for _,t in ipairs(bg:GetDescendants())do
if t:IsA("TextLabel")and t.Visible then
local okT,tx=pcall(function()
return t.Text
end)
if okT and type(tx)=="string" and tx~="" then
if string.find(string.lower(tx),"pvp",1,true)or string.match(tx,"^%s*%d+%.?%d*%s*[sS]?%s*$")then
return(tx:gsub("%s+"," ")):sub(1,24)
end
end
end
end
return nil
end
for _,d in ipairs(ch:GetDescendants())do
if d:IsA("BillboardGui")then
local tx=textOf(d)
if tx then
return tx
end
end
end
local okIE,ie=pcall(function()
local wo=workspace:FindFirstChild("_WorldOrigin")
return wo and wo:FindFirstChild("InteractiveEffects")
end)
if okIE and ie then
local root=ch:FindFirstChild("HumanoidRootPart")or ch:FindFirstChild("UpperTorso")
local rp=root and root.Position
for _,d in ipairs(ie:GetChildren())do
local list=d:IsA("BillboardGui")and{d}or d:GetDescendants()
for _,bg in ipairs(list)do
if bg:IsA("BillboardGui")then
local mine=false
local okAd,ad=pcall(function()
return bg.Adornee
end)
if okAd and ad~=nil then
if ad==ch then
mine=true
else
local okD,isDesc=pcall(function()
return ad:IsDescendantOf(ch)
end)
mine=okD and isDesc==true
end
end
if not mine and rp then
local okP,pos=pcall(function()
local anc=bg:FindFirstAncestorWhichIsA("Model")
local pp=anc and anc:FindFirstChildWhichIsA("BasePart",true)
return pp and pp.Position or nil
end)
mine=okP and pos~=nil and(pos - rp).Magnitude<=25
end
if mine then
local tx=textOf(bg)
if tx then
return tx
end
end
end
end
end
end
for _,obj in ipairs({player,ch})do
local okA,attrs=pcall(function()
return obj:GetAttributes()
end)
if okA and type(attrs)=="table" then
for k,v in pairs(attrs)do
local ks=string.lower(tostring(k))
if type(v)=="number" and string.find(ks,"pvp",1,true)and ks~="pvpdisabled" and v>=0 and v<600 then
return string.format("PvP %.0fs",v)
end
end
end
end
return nil
end
function Targeting.isPvpExcluded(player)
if player==nil then
return false
end
local ok,meta=pcall(Targeting.getMeta,player)
return ok and meta~=nil and(meta.pvpDisabled==true or meta.inSafeZone==true)
end
Targeting.getFaction=playerFaction
Targeting.getBounty=playerBounty
Targeting.getLevel=playerLevel
Targeting.formatCompact=formatCompact
local function rawMenuOpen()
local w=VindUI and VindUI._Windows and VindUI._Windows[1]
return w~=nil and w:IsOpen()==true
end
local function menuIsOpen()
local ok,open=pcall(rawMenuOpen)
return ok and open==true
end
local cursorCacheFrame= -1
local cursorCacheVec=Vector2.new(0,0)
local function cursorScreenPos(camera)
if cursorCacheFrame==frameId then
return cursorCacheVec
end
local vp=camera.ViewportSize
local pos
local useMouse=not menuIsOpen()and not Targeting.isTouchHardware()and(not Targeting.isMobileMode()or State.fovFollowMouse==true)
if useMouse then
local ok,x,y=pcall(readMouseXY)
if ok and x and y and x>=0 and y>=0 and x<=vp.X and y<=vp.Y and(x>0 or y>0)then
pos=Vector2.new(x,y)
end
end
pos=pos or Vector2.new(vp.X*0.5,vp.Y*0.5)
cursorCacheFrame=frameId
cursorCacheVec=pos
return pos
end
Targeting._torsoCache=setmetatable({},{__mode="k"})
Targeting._torsoFallback={"Torso","Trunk","Body","Chest","LowerTorso"}
function Targeting.scanTorso(character)
local tc={}
local upper=character:FindFirstChild("UpperTorso")
if upper and upper:IsA("BasePart")then
tc.upper=upper
end
local lower=character:FindFirstChild("LowerTorso")
if lower and lower:IsA("BasePart")then
tc.lower=lower
end
local names=Targeting._torsoFallback
for i=1,#names do
local part=character:FindFirstChild(names[i])
if part and part:IsA("BasePart")then
tc.fallback=part
break
end
end
local root=character:FindFirstChild("HumanoidRootPart")
if root and root:IsA("BasePart")then
tc.root=root
end
local head=character:FindFirstChild("Head")
if head and head:IsA("BasePart")then
tc.head=head
end
return tc
end
local function torsoPosition(character,root)
local now=os.clock()
local cache=Targeting._torsoCache
local tc=cache[character]
if not tc or now>=tc.nextCheck then
tc=Targeting.scanTorso(character)
tc.nextCheck=now+2
cache[character]=tc
end
local upper,lower=tc.upper,tc.lower
if upper and upper.Parent==character then
if lower and lower.Parent==character then
return(upper.Position+lower.Position)*0.5
end
return upper.Position
end
local fb=tc.fallback
if fb and fb.Parent==character then
return fb.Position
end
root=root or tc.root
if root and root:IsA("BasePart")then
local head=tc.head
if head and head.Parent==character then
return root.Position:Lerp(head.Position,0.4)
end
return root.Position
end
return nil
end
Targeting.getCursor=cursorScreenPos
Targeting.getTorsoPosition=torsoPosition
Targeting._entryPool=setmetatable({},{__mode="k"})
local function makePlayerEntry(player,origin)
local ch=player.Character
if not ch then
return nil
end
local hum=ch:FindFirstChildOfClass("Humanoid")
local root=playerRoot(ch)
if not hum or not root then
return nil
end
if hum.Health<=0 then
return nil
end
local meta=Targeting.getMeta(player)
local e=Targeting._entryPool[player]
if not e then
e={}
Targeting._entryPool[player]=e
end
e.ref=player
e.player=player
e.character=ch
e.humanoid=hum
e.root=root
e.name=player.Name
e.displayName=player.DisplayName
e.isNpc=false
e.health=hum.Health
e.maxHealth=hum.MaxHealth
e.distance=(root.Position - origin).Magnitude
e.faction=meta.faction
e.factionColor=meta.factionColor
e.bounty=meta.bounty
e.bountyLabel=meta.bountyLabel
e.level=meta.level
return e
end
function Targeting.makeNpcEntry(model,origin)
if not model then
return nil
end
local hum=model:FindFirstChildOfClass("Humanoid")
local root=playerRoot(model)
if not hum or not root then
return nil
end
if hum.Health<=0 then
return nil
end
local lvl=tonumber(model:GetAttribute("Level"))
local e=Targeting._entryPool[model]
if not e then
e={}
Targeting._entryPool[model]=e
end
e.ref=model
e.player=nil
e.character=model
e.humanoid=hum
e.root=root
e.name=model.Name
e.displayName=model.Name
e.isNpc=true
e.health=hum.Health
e.maxHealth=hum.MaxHealth
e.distance=(root.Position - origin).Magnitude
e.faction="NPC"
e.factionColor=Color3.fromRGB(255,120,120)
e.bounty=nil
e.bountyLabel=nil
e.level=lvl and math.floor(lvl)or nil
return e
end
Targeting._npcFolders={"Enemies","SeaBeasts"}
function Targeting.isHostileNpc(model)
if not model or model.Parent==nil then
return false
end
local names=Targeting._npcFolders
for i=1,#names do
local folder=workspace:FindFirstChild(names[i])
if folder and model:IsDescendantOf(folder)then
return true
end
end
return false
end
Targeting._aimPartNames={"Head","UpperTorso","LowerTorso","Torso","HumanoidRootPart"}
function Targeting.getAimPosition(target,hitPart)
local ch=target and(target.character or target.Character)
if not ch then
return nil
end
hitPart=hitPart or "Torso"
local root=target.root or playerRoot(ch)
if hitPart=="Head" then
local head=ch:FindFirstChild("Head")
if head and head:IsA("BasePart")then
return head.Position
end
return root and root.Position
elseif hitPart=="Closest" then
local cam=workspace.CurrentCamera
local bestPos,bestScore
local names=Targeting._aimPartNames
for i=1,#names do
local part=ch:FindFirstChild(names[i])
if part and part:IsA("BasePart")then
local score=0
if cam then
local rel=cam.CFrame:PointToObjectSpace(part.Position)
score=math.atan2(math.sqrt(rel.X*rel.X+rel.Y*rel.Y), -rel.Z)
end
if not bestScore or score<bestScore then
bestScore=score
bestPos=part.Position
end
end
end
return bestPos or torsoPosition(ch,root)
end
return torsoPosition(ch,root)
end
function Targeting.getCandidates()
local origin=currentOrigin()
local maxDist=math.clamp(tonumber(State.aimMaxDistance)or 5000,50,5000)
local out={}
if State.aimTargetPlayers~=false then
for _,p in ipairs(Players:GetPlayers())do
if p~=LocalPlayer and not(State.aimTeamCheck and sameTeam(p))
and not(State.aimPvpOnly~=false and Targeting.isPvpExcluded(p))then
local entry=makePlayerEntry(p,origin)
if entry and entry.distance<=maxDist then
out[#out+1]=entry
end
end
end
end
if State.aimTargetNpcs==true then
local names=Targeting._npcFolders
for i=1,#names do
local folder=workspace:FindFirstChild(names[i])
if folder then
for _,model in ipairs(folder:GetChildren())do
if model:IsA("Model")then
local entry=Targeting.makeNpcEntry(model,origin)
if entry and entry.distance<=maxDist then
out[#out+1]=entry
end
end
end
end
end
end
return out
end
local AIM_ANGLE_PX=900
local function angleScoreTo(camera,cursor,pos)
if not camera or not pos then
return math.huge
end
local ray=camera:ViewportPointToRay(cursor.X,cursor.Y)
local dir=ray.Direction
local dMag=dir.Magnitude
if dMag>1e-3 then
dir=dir/dMag
else
dir=camera.CFrame.LookVector
end
local to=pos - ray.Origin
local mag=to.Magnitude
if mag<=1e-3 then
return 0
end
return math.acos(math.clamp(dir:Dot(to/mag), -1,1))*AIM_ANGLE_PX
end
local function fov360Mode()
if State.aimFov360~=true then
return false
end
local mode=State.aimMode
return mode=="Silent Aim" or mode=="Camera Lock"
end
local function pickByPriority(candidates,camera,cursor)
local priority=State.targetPriority
local behind360=fov360Mode()
local best,bestScore
for _,entry in ipairs(candidates)do
local score
if priority=="Distance" then
score=entry.distance
elseif priority=="Lowest health" then
score=entry.health
elseif priority=="Highest health" then
score= -entry.health
else
local pos=Targeting.getAimPosition(entry)
local sp=pos and camera and camera:WorldToViewportPoint(pos)
if sp and sp.Z>0.1 then
score=(Vector2.new(sp.X,sp.Y) - cursor).Magnitude
elseif pos and camera and behind360 then
score=angleScoreTo(camera,cursor,pos)
else
score=math.huge
end
end
if bestScore==nil or score<bestScore then
best=entry
bestScore=score
end
end
return best
end
function Targeting.resolve()
local camera=workspace.CurrentCamera
if not camera then
return nil
end
local candidates=Targeting.getCandidates()
if#candidates==0 then
Targeting._manualPlayer=nil
return nil
end
if Targeting._manualPlayer then
for _,entry in ipairs(candidates)do
if entry.ref==Targeting._manualPlayer then
return entry
end
end
Targeting._manualPlayer=nil
end
if State.targetSticky and currentTarget then
local stickyRef=currentTarget.ref or currentTarget.player
for _,entry in ipairs(candidates)do
if entry.ref==stickyRef then
return entry
end
end
end
return pickByPriority(candidates,camera,cursorScreenPos(camera))
end
function Targeting.setManualTarget(ref)
Targeting._manualPlayer=ref
end
function Targeting.dropSticky()
currentTarget=nil
Targeting._manualPlayer=nil
end
function Targeting.getTarget()
return currentTarget
end
function Targeting.getPlayerEntry(player)
if not player or player==LocalPlayer then
return nil
end
return makePlayerEntry(player,currentOrigin())
end
function Targeting.getEntryByRef(ref)
if not ref or typeof(ref)~="Instance" then
return nil
end
if ref:IsA("Player")then
if ref==LocalPlayer or ref.Parent==nil then
return nil
end
return makePlayerEntry(ref,currentOrigin())
end
if ref:IsA("Model")then
if not Targeting.isHostileNpc(ref)then
return nil
end
return Targeting.makeNpcEntry(ref,currentOrigin())
end
return nil
end
function Targeting.sameTeam(player)
return sameTeam(player)
end
local ACCENTS={
Rose=Color3.fromRGB(255,92,153),
["Neon Purple"]=Color3.fromRGB(154,104,255),
["Electric Blue"]=Color3.fromRGB(70,176,255),
White=Color3.fromRGB(240,240,246),
Cyan=Color3.fromRGB(90,200,250),
Blue=Color3.fromRGB(96,146,255),
Violet=Color3.fromRGB(170,120,255),
Pink=Color3.fromRGB(255,128,200),
Red=Color3.fromRGB(250,100,100),
Orange=Color3.fromRGB(255,168,84),
Yellow=Color3.fromRGB(248,226,96),
Lime=Color3.fromRGB(152,240,120),
Green=Color3.fromRGB(104,232,162),
}
local ACCENT_NAMES={"Rose","Neon Purple","Electric Blue","White","Cyan","Blue","Violet","Pink","Red","Orange","Yellow","Lime","Green"}
local BODY_PART_NAMES={
"Head","UpperTorso","LowerTorso","Torso","HumanoidRootPart",
"LeftUpperArm","LeftLowerArm","LeftHand",
"RightUpperArm","RightLowerArm","RightHand",
"LeftUpperLeg","LeftLowerLeg","LeftFoot",
"RightUpperLeg","RightLowerLeg","RightFoot",
}
local SKELETON_BONES={
{"Head","UpperTorso"},
{"UpperTorso","LowerTorso"},
{"UpperTorso","LeftUpperArm"},
{"LeftUpperArm","LeftLowerArm"},
{"LeftLowerArm","LeftHand"},
{"UpperTorso","RightUpperArm"},
{"RightUpperArm","RightLowerArm"},
{"RightLowerArm","RightHand"},
{"LowerTorso","LeftUpperLeg"},
{"LeftUpperLeg","LeftLowerLeg"},
{"LeftLowerLeg","LeftFoot"},
{"LowerTorso","RightUpperLeg"},
{"RightUpperLeg","RightLowerLeg"},
{"RightLowerLeg","RightFoot"},
}
local ESP={}
local espStates={}
local fovCircleDraw=nil
local hasDrawing=false
do
local ok=pcall(function()
hasDrawing=Drawing~=nil and type(Drawing.new)=="function"
if hasDrawing then
local okT,test=pcall(Drawing.new,"Line")
if okT and test then
pcall(function()
test.Visible=false
test:Remove()
end)
else
hasDrawing=false
end
end
end)
if not ok then
hasDrawing=false
end
end
ESP._invertTransparency=true
local function dt(t)
t=math.clamp(tonumber(t)or 0,0,1)
if ESP._invertTransparency then
return math.clamp(1 - t,0.01,1)
end
return math.clamp(t,0,0.99)
end
function ESP.applyTransparencyMode()
local mode=State.espTransparencyMode or "Auto"
local invert
if mode=="Inverted (Real)" then
invert=true
elseif mode=="Standard" then
invert=false
else
local ok,realLike=pcall(function()
return type(getrenderproperty)=="function"
and type(setrenderproperty)=="function"
and type(isrenderobj)=="function"
end)
invert=ok and realLike==true
end
local changed=ESP._invertTransparency~=invert
ESP._invertTransparency=invert
if changed then
ESP._drawCache=setmetatable({},{__mode="k"})
end
ESP._rendererMode=mode
return invert
end
function ESP.useGuiRenderer()
-- RoseXiterHub compatibility patch:
-- Always use the ScreenGui renderer. Some executors expose a partial
-- Drawing API (for example Line works but Text/Circle does not), which
-- causes the original Drawing renderer to fail for every ESP component.
-- The GUI renderer uses Roblox Instances and avoids that dependency.
return true
end
local function makeLine(zIndex)
local okNew,line=pcall(Drawing.new,"Line")
if not okNew or not line then
error("Drawing.new(Line) failed: " .. tostring(line))
end
local okProps=pcall(function()
line.Visible=false
line.Thickness=1.5
line.Transparency=1
line.Color=ACCENTS.White
line.ZIndex=zIndex or 5
end)
if not okProps then
pcall(function()
line:Remove()
end)
error("Drawing Line property write failed")
end
return line
end
local function makeText(zIndex)
local okNew,text=pcall(Drawing.new,"Text")
if not okNew or not text then
error("Drawing.new(Text) failed: " .. tostring(text))
end
local okProps=pcall(function()
text.Visible=false
text.Text=""
text.Font=(Drawing.Fonts and Drawing.Fonts.UI)or 0
text.Size=13
text.Center=true
text.Outline=true
text.OutlineColor=Color3.fromRGB(0,0,0)
text.Color=ACCENTS.White
text.Transparency=1
text.ZIndex=zIndex or 6
end)
if not okProps then
pcall(function()
text:Remove()
end)
error("Drawing Text property write failed")
end
return text
end
ESP.applyTransparencyMode()
ESP._drawCache=setmetatable({},{__mode="k"})
function ESP.setLineRaw(line,fx,fy,tx,ty,color,thickness,opacity)
local drawCache=ESP._drawCache
local c=drawCache[line]
if not c then
c={}
drawCache[line]=c
end
if c.v~=true then
line.Visible=true
c.v=true
end
if c.fx~=fx or c.fy~=fy then
line.From=Vector2.new(fx,fy)
c.fx=fx
c.fy=fy
end
if c.tx~=tx or c.ty~=ty then
line.To=Vector2.new(tx,ty)
c.tx=tx
c.ty=ty
end
if c.col~=color then
line.Color=color
c.col=color
end
if c.th~=thickness then
line.Thickness=thickness
c.th=thickness
end
if c.tr~=opacity then
line.Transparency=opacity
c.tr=opacity
end
end
function ESP.setLineN(line,fx,fy,tx,ty,color,thickness,transparency)
ESP.setLineRaw(line,fx,fy,tx,ty,color,thickness,dt(transparency))
end
function ESP.hideLineC(line)
local c=ESP._drawCache[line]
if c and c.v then
line.Visible=false
c.v=false
end
end
function ESP.setTextN(t,x,y,color,size,opacity)
local drawCache=ESP._drawCache
local c=drawCache[t]
if not c then
c={}
drawCache[t]=c
end
if c.v~=true then
t.Visible=true
c.v=true
end
if c.px~=x or c.py~=y then
t.Position=Vector2.new(x,y)
c.px=x
c.py=y
end
if c.col~=color then
t.Color=color
c.col=color
end
if c.sz~=size then
t.Size=size
c.sz=size
end
if c.tr~=opacity then
t.Transparency=opacity
c.tr=opacity
end
end
function ESP.hideTextC(t)
local c=ESP._drawCache[t]
if c and c.v then
t.Visible=false
c.v=false
end
end
function ESP.setCircleN(dot,x,y,radius,color,opacity)
local drawCache=ESP._drawCache
local c=drawCache[dot]
if not c then
c={}
drawCache[dot]=c
end
if c.v~=true then
dot.Visible=true
c.v=true
end
if c.px~=x or c.py~=y then
dot.Position=Vector2.new(x,y)
c.px=x
c.py=y
end
if c.r~=radius then
dot.Radius=radius
c.r=radius
end
if c.col~=color then
dot.Color=color
c.col=color
end
if c.tr~=opacity then
dot.Transparency=opacity
c.tr=opacity
end
end
function ESP.hideCircleC(dot)
local c=ESP._drawCache[dot]
if c and c.v then
dot.Visible=false
c.v=false
end
end
function ESP.setSquareN(sq,x,y,w,h,color,opacity)
local drawCache=ESP._drawCache
local c=drawCache[sq]
if not c then
c={}
drawCache[sq]=c
end
if c.v~=true then
sq.Visible=true
c.v=true
end
if c.px~=x or c.py~=y then
sq.Position=Vector2.new(x,y)
c.px=x
c.py=y
end
if c.w~=w or c.h~=h then
sq.Size=Vector2.new(w,h)
c.w=w
c.h=h
end
if c.col~=color then
sq.Color=color
c.col=color
end
if c.tr~=opacity then
sq.Transparency=opacity
c.tr=opacity
end
end
function ESP.hideSquareC(sq)
local c=ESP._drawCache[sq]
if c and c.v then
sq.Visible=false
c.v=false
end
end
local function getEspState(player)
local st=espStates[player]
if not st then
st={
player=player,
box={},
skeleton={},
}
espStates[player]=st
end
return st
end
local function ensureLines(list,count,zIndex)
while#list<count do
list[#list+1]=makeLine(zIndex)
end
return list
end
ESP._boxEdges={
{1,2},{3,4},{5,6},{7,8},
{1,3},{2,4},{5,7},{6,8},
{1,5},{2,6},{3,7},{4,8},
}
ESP._hbColor=Color3.fromRGB(255,105,105)
ESP._pvpOnColor=Color3.fromRGB(110,220,140)
ESP._pvpOffColor=Color3.fromRGB(255,105,105)
ESP._highlightRed=Color3.fromRGB(255,58,58)
ESP._reachPart=nil
function ESP.hideLines(lines)
for i=1,#lines do
ESP.hideLineC(lines[i])
end
end
function ESP.drawOrientedBox(camera,lines,cf,size,color,thickness,transparency,scratch)
local edges=ESP._boxEdges
local count=#edges
if#lines<count then
ensureLines(lines,count,4)
end
local px,py,ok=scratch.px,scratch.py,scratch.ok
local hx,hy,hz=size.X*0.5,size.Y*0.5,size.Z*0.5
local r,u,l,p=cf.RightVector,cf.UpVector,cf.LookVector,cf.Position
for i=1,8 do
local idx=i - 1
local sx=(idx%2==1)and hx or -hx
local sy=(math.floor(idx/2)%2==1)and hy or -hy
local sz=(idx>=4)and hz or -hz
local sp=camera:WorldToViewportPoint(Vector3.new(p.X+r.X*sx+u.X*sy+l.X*sz,p.Y+r.Y*sx+u.Y*sy+l.Y*sz,p.Z+r.Z*sx+u.Z*sy+l.Z*sz))
if sp.Z>0.1 then
px[i]=sp.X
py[i]=sp.Y
ok[i]=true
else
ok[i]=false
end
end
for i=1,count do
local e=edges[i]
local a,b=e[1],e[2]
if ok[a]and ok[b]then
ESP.setLineN(lines[i],px[a],py[a],px[b],py[b],color,thickness,transparency)
else
ESP.hideLineC(lines[i])
end
end
return lines
end
local function destroyEspState(st)
for _,line in ipairs(st.box)do
pcall(function()
line:Remove()
end)
end
for _,line in ipairs(st.skeleton)do
pcall(function()
line:Remove()
end)
end
for _,key in ipairs({"hitbox","sizebox"})do
local list=st[key]
if list then
for _,line in ipairs(list)do
pcall(function()
line:Remove()
end)
end
st[key]=nil
end
end
for _,key in ipairs({"fill","healthBg","healthFill","tracer","headDot"})do
if st[key]then
pcall(function()
st[key]:Remove()
end)
st[key]=nil
end
end
for _,key in ipairs({"infoText","nameText","distText","pvpText"})do
if st[key]then
pcall(function()
st[key]:Remove()
end)
st[key]=nil
end
end
st.box={}
st.skeleton={}
end
local function clearAllEsp()
for _,st in pairs(espStates)do
destroyEspState(st)
end
espStates={}
end
ESP._hideKeys={"fill","healthBg","healthFill","tracer","headDot","nameText","infoText","distText","pvpText"}
local function hideEspState(st)
if st.shown==false then
return
end
st.shown=false
local box=st.box
for i=1,#box do
ESP.hideLineC(box[i])
end
local skel=st.skeleton
for i=1,#skel do
ESP.hideLineC(skel[i])
end
if st.hitbox then
ESP.hideLines(st.hitbox)
end
if st.sizebox then
ESP.hideLines(st.sizebox)
end
local keys=ESP._hideKeys
for i=1,#keys do
local obj=st[keys[i]]
if obj then
obj.Visible=false
local c=ESP._drawCache[obj]
if c then
c.v=false
end
end
end
end
ESP._partsCache=setmetatable({},{__mode="k"})
ESP._skelPointNames={
"Head","UpperTorso","LowerTorso","Torso",
"LeftUpperArm","LeftLowerArm","LeftHand","RightUpperArm","RightLowerArm","RightHand",
"LeftUpperLeg","LeftLowerLeg","LeftFoot","RightUpperLeg","RightLowerLeg","RightFoot",
}
function ESP.getBodyEntry(character)
local partsCache=ESP._partsCache
local entry=partsCache[character]
local now=os.clock()
if entry and now<entry.nextCheck then
return entry
end
if not entry then
entry={byName={},list={},nextCheck=0,px={},py={},pok={}}
partsCache[character]=entry
end
local byName,list=entry.byName,entry.list
for i=#list,1, -1 do
local item=list[i]
if item.p.Parent~=character then
byName[item.name]=nil
list[i]=list[#list]
list[#list]=nil
end
end
for _,name in ipairs(BODY_PART_NAMES)do
if not byName[name]then
local found=character:FindFirstChild(name)
if found and found:IsA("BasePart")then
local size=found.Size
local item={p=found,name=name,hx=size.X*0.5,hy=size.Y*0.5,hz=size.Z*0.5}
byName[name]=item
list[#list+1]=item
end
end
end
local n=#list
entry.nextCheck=now+(n>=#BODY_PART_NAMES and 0.5 or 0.25)
entry.count=n
return entry
end
function ESP.projectBodyPoints(camera,entry)
local byName=entry.byName
local px,py,pok=entry.px,entry.py,entry.pok
local names=ESP._skelPointNames
for i=1,#names do
local name=names[i]
local item=byName[name]
if not item and(name=="UpperTorso" or name=="LowerTorso")then
item=byName.Torso
end
if item then
local sp=camera:WorldToViewportPoint(item.p.Position)
if sp.Z>0.1 then
px[name]=sp.X
py[name]=sp.Y
pok[name]=true
else
pok[name]=false
end
else
pok[name]=false
end
end
end
function ESP.projectCharacterBox(camera,character)
local entry=ESP.getBodyEntry(character)
local list=entry.list
local n=#list
if n==0 then
return nil
end
local minX,minY,minZ=math.huge,math.huge,math.huge
local maxX,maxY,maxZ= -math.huge, -math.huge, -math.huge
for i=1,n do
local item=list[i]
local cf=item.p.CFrame
local r,u,l=cf.RightVector,cf.UpVector,cf.LookVector
local p=cf.Position
local hx,hy,hz=item.hx,item.hy,item.hz
local ex=math.abs(r.X)*hx+math.abs(u.X)*hy+math.abs(l.X)*hz
local ey=math.abs(r.Y)*hx+math.abs(u.Y)*hy+math.abs(l.Y)*hz
local ez=math.abs(r.Z)*hx+math.abs(u.Z)*hy+math.abs(l.Z)*hz
local x,y,z=p.X,p.Y,p.Z
if x - ex<minX then
minX=x - ex
end
if x+ex>maxX then
maxX=x+ex
end
if y - ey<minY then
minY=y - ey
end
if y+ey>maxY then
maxY=y+ey
end
if z - ez<minZ then
minZ=z - ez
end
if z+ez>maxZ then
maxZ=z+ez
end
end
local x0,y0,x1,y1=math.huge,math.huge, -math.huge, -math.huge
local any=false
for ix=0,1 do
local px=ix==0 and minX or maxX
for iy=0,1 do
local py=iy==0 and minY or maxY
for iz=0,1 do
local pz=iz==0 and minZ or maxZ
local sp=camera:WorldToViewportPoint(Vector3.new(px,py,pz))
if sp.Z>0.1 then
if sp.X<x0 then
x0=sp.X
end
if sp.X>x1 then
x1=sp.X
end
if sp.Y<y0 then
y0=sp.Y
end
if sp.Y>y1 then
y1=sp.Y
end
any=true
end
end
end
end
if not any then
return nil
end
local w,h=x1 - x0,y1 - y0
local minW,minH=12,24
if w<minW then
x0=x0 - (minW - w)*0.5
w=minW
end
if h<minH then
y0=y0 - (minH - h)*0.5
h=minH
end
return x0,y0,w,h,entry
end
function ESP.pruneCaches(now)
now=now or os.clock()
if now<(ESP._nextPrune or 0)then
return
end
ESP._nextPrune=now+2
local partsCache=ESP._partsCache
for ch in pairs(partsCache)do
if ch==nil or ch.Parent==nil then
if ch~=nil then
partsCache[ch]=nil
end
end
end
local torsoCache=Targeting._torsoCache
for ch in pairs(torsoCache)do
if ch==nil or ch.Parent==nil then
if ch~=nil then
torsoCache[ch]=nil
end
end
end
local metaCache=Targeting._metaCache
for pl in pairs(metaCache)do
if pl==nil or pl.Parent==nil then
if pl~=nil then
metaCache[pl]=nil
end
end
end
for player,st in pairs(espStates)do
if player==nil or player.Parent==nil then
if player~=nil then
destroyEspState(st)
espStates[player]=nil
end
end
end
end
function Lock.legitActive()
return State.legitMode==true
end
Lock.bootErrors={}
Lock._bootFail=function(name,err)
local msg=tostring(name).. ": " .. tostring(err)
Lock.bootErrors[#Lock.bootErrors+1]=msg
Lock.lastBootError=msg
end
Lock.perf={
frames=0,
lockMs=0,
espMs=0,
hbMs=0,
speedMs=0,
combatMs=0,
uiMs=0,
cdMs=0,
}
local lockState={
active=false,
entry=nil,
aimPos=nil,
screenPos=nil,
mode=nil,
reason=nil,
inFront=false,
}
local lockDotDraw=nil
local lockRingDraw=nil
local lockTickLines={}
local lockEdgeDotDraw=nil
local lockEdgeRingDraw=nil
local lockTrackerDraw=nil
local lockHighlightLines={}
local lockFx={}
local LOCK_TICK_DIRS={Vector2.new(1,0),Vector2.new(-1,0),Vector2.new(0,1),Vector2.new(0, -1)}
local LOCK_LINE_COUNT=12
local LOCK_TICK_COUNT=4
ESP._hpBg=Color3.fromRGB(26,26,28)
ESP._hpLow=Color3.fromRGB(245,112,112)
ESP._hpHigh=Color3.fromRGB(236,237,242)
ESP._accum=0
ESP._fovCache={}
ESP._interval=1/60
ESP._slowInterval=0
ESP._skip=0
local function renderEsp(frameDt)
if State.legitMode==true then
pcall(clearAllEsp)
if ESP.hideDrawingVisuals then
pcall(ESP.hideDrawingVisuals)
end
return
end
local setLineRaw=ESP.setLineRaw
local setLineN=ESP.setLineN
local hideLineC=ESP.hideLineC
local setTextN=ESP.setTextN
local hideTextC=ESP.hideTextC
local setCircleN=ESP.setCircleN
local hideCircleC=ESP.hideCircleC
local setSquareN=ESP.setSquareN
local hideSquareC=ESP.hideSquareC
local projectCharacterBox=ESP.projectCharacterBox
local projectBodyPoints=ESP.projectBodyPoints
local drawOrientedBox=ESP.drawOrientedBox
local hideLineList=ESP.hideLines
local HP_BG_COLOR=ESP._hpBg
local HP_LOW_COLOR=ESP._hpLow
local HP_HIGH_COLOR=ESP._hpHigh
local HB_COLOR=ESP._hbColor
local PVP_ON_COLOR=ESP._pvpOnColor
local PVP_OFF_COLOR=ESP._pvpOffColor
local camera=workspace.CurrentCamera
if not camera then
return
end
local vp=camera.ViewportSize
local accent=ACCENTS[State.espAccent]or ACCENTS.White
local now=os.clock()
if State.fovCircle and not fov360Mode()then
local cursor=cursorScreenPos(camera)
if not fovCircleDraw and hasDrawing then
fovCircleDraw=Drawing.new("Circle")
fovCircleDraw.Filled=false
fovCircleDraw.Thickness=1.25
end
if fovCircleDraw then
local fc=ESP._fovCache
if fc.pos~=cursor then
fovCircleDraw.Position=cursor
fc.pos=cursor
end
local radius=State.aimFov
if fc.radius~=radius then
fovCircleDraw.Radius=radius
fc.radius=radius
end
if fc.color~=accent then
fovCircleDraw.Color=accent
fc.color=accent
end
local thick=lockState.active and 1.75 or 1.25
if fc.thickness~=thick then
fovCircleDraw.Thickness=thick
fc.thickness=thick
end
local trans=dt(lockState.active and 0.14 or 0.68)
if fc.transparency~=trans then
fovCircleDraw.Transparency=trans
fc.transparency=trans
end
if fc.visible~=true then
fovCircleDraw.Visible=true
fc.visible=true
end
end
elseif fovCircleDraw and fovCircleDraw.Visible then
fovCircleDraw.Visible=false
ESP._fovCache.visible=false
end
local extraHighlightOn=State.extraHighlight==true
local lockColor=extraHighlightOn and ESP._highlightRed or(ACCENTS[State.lockAccent]or ACCENTS.White)
local simpleLock=State.perfSimpleLock==true
local breathe=simpleLock and 0.5 or(0.5+0.5*math.sin(now*2.2))
local active=lockState.active==true
local sp=active and lockState.screenPos or nil
local onScreen=active and sp~=nil and lockState.inFront==true and sp.X>=0 and sp.X<=vp.X and sp.Y>=0 and sp.Y<=vp.Y
local offScreen=active and sp~=nil and not onScreen
if onScreen then
if not lockFx.pulse and hasDrawing then
local ok,ring=pcall(Drawing.new,"Circle")
if ok and ring then
ring.Filled=false
ring.Thickness=2
lockFx.pulse=ring
end
end
if not lockFx.pulse2 and hasDrawing then
local ok,ring=pcall(Drawing.new,"Circle")
if ok and ring then
ring.Filled=false
ring.Thickness=1.5
lockFx.pulse2=ring
end
end
if not lockRingDraw and hasDrawing then
local ok,ring=pcall(Drawing.new,"Circle")
if ok and ring then
ring.Filled=false
ring.Thickness=2.25
lockRingDraw=ring
end
end
if not lockDotDraw and hasDrawing then
local ok,dot=pcall(Drawing.new,"Circle")
if ok and dot then
dot.Filled=true
dot.Thickness=1
lockDotDraw=dot
end
end
if#lockTickLines==0 and hasDrawing then
for _=1,LOCK_TICK_COUNT do
local ok,line=pcall(Drawing.new,"Line")
if ok and line then
line.Visible=false
line.ZIndex=9
lockTickLines[#lockTickLines+1]=line
end
end
end
local ringR=10
if lockRingDraw then
lockRingDraw.Position=sp
lockRingDraw.Radius=ringR
lockRingDraw.Color=lockColor
lockRingDraw.Transparency=dt(0.10+0.10*breathe)
lockRingDraw.Thickness=1.75
lockRingDraw.Visible=true
end
if simpleLock then
if lockFx.pulse and lockFx.pulse.Visible then
lockFx.pulse.Visible=false
end
else
local cyc=(now*0.5)%1
if lockFx.pulse then
local p=cyc
local inv=1 - p
local ease=1 - inv*inv
lockFx.pulse.Position=sp
lockFx.pulse.Radius=ringR+3+ease*22
lockFx.pulse.Color=lockColor
lockFx.pulse.Transparency=dt(0.10+0.72*p*p)
lockFx.pulse.Thickness=1.5 - p*0.8
lockFx.pulse.Visible=true
end
end
if lockFx.pulse2 and lockFx.pulse2.Visible then
lockFx.pulse2.Visible=false
end
if lockDotDraw then
lockDotDraw.Position=sp
lockDotDraw.Radius=2.4
lockDotDraw.Color=lockColor
lockDotDraw.Transparency=dt(0.05)
lockDotDraw.Visible=true
end
if#lockTickLines==LOCK_TICK_COUNT then
local tickOp=dt(0.08+0.10*breathe)
for i=1,LOCK_TICK_COUNT do
local dir=LOCK_TICK_DIRS[i]
local dx,dy=dir.X,dir.Y
setLineRaw(lockTickLines[i],sp.X+dx*(ringR+5),sp.Y+dy*(ringR+5),sp.X+dx*(ringR+12),sp.Y+dy*(ringR+12),lockColor,1.75,tickOp)
end
end
else
if lockRingDraw and lockRingDraw.Visible then
lockRingDraw.Visible=false
end
if lockDotDraw and lockDotDraw.Visible then
lockDotDraw.Visible=false
end
if lockFx.pulse and lockFx.pulse.Visible then
lockFx.pulse.Visible=false
end
if lockFx.pulse2 and lockFx.pulse2.Visible then
lockFx.pulse2.Visible=false
end
for i=1,#lockTickLines do
hideLineC(lockTickLines[i])
end
end
local hlX,hlY,hlW,hlH
if active and lockState.entry and lockState.entry.character and lockState.inFront then
hlX,hlY,hlW,hlH=projectCharacterBox(camera,lockState.entry.character)
if not hlX and sp then
hlW,hlH=56,112
hlX,hlY=sp.X - hlW*0.5,sp.Y - hlH*0.5
end
end
local showBrackets=onScreen and hlX~=nil
if showBrackets then
if#lockHighlightLines==0 and hasDrawing then
for _=1,LOCK_LINE_COUNT do
local ok,line=pcall(Drawing.new,"Line")
if ok and line then
line.Visible=false
line.ZIndex=9
lockHighlightLines[#lockHighlightLines+1]=line
end
end
end
if#lockHighlightLines==LOCK_LINE_COUNT then
local pad=6
local x0,y0=hlX - pad,hlY - pad
local x1,y1=hlX+hlW+pad,hlY+hlH+pad
local len=math.clamp(math.min(hlW,hlH)*0.30,8,34)
len=math.min(len,hlW*0.5+pad)
local core=dt(0.08+0.08*breathe)
local frameT=dt(0.62 - 0.10*breathe)
local L=lockHighlightLines
setLineRaw(L[1],x0,y0,x0+len,y0,lockColor,1.9,core)
setLineRaw(L[2],x0,y0,x0,y0+len,lockColor,1.9,core)
setLineRaw(L[3],x1,y0,x1 - len,y0,lockColor,1.9,core)
setLineRaw(L[4],x1,y0,x1,y0+len,lockColor,1.9,core)
setLineRaw(L[5],x1,y1,x1 - len,y1,lockColor,1.9,core)
setLineRaw(L[6],x1,y1,x1,y1 - len,lockColor,1.9,core)
setLineRaw(L[7],x0,y1,x0+len,y1,lockColor,1.9,core)
setLineRaw(L[8],x0,y1,x0,y1 - len,lockColor,1.9,core)
setLineRaw(L[9],x0,y0,x1,y0,lockColor,1.0,frameT)
setLineRaw(L[10],x1,y0,x1,y1,lockColor,1.0,frameT)
setLineRaw(L[11],x1,y1,x0,y1,lockColor,1.0,frameT)
setLineRaw(L[12],x0,y1,x0,y0,lockColor,1.0,frameT)
end
else
for i=1,#lockHighlightLines do
hideLineC(lockHighlightLines[i])
end
end
local npcLock=active and lockState.entry and lockState.entry.isNpc==true and State.espTracer==true and sp~=nil
if npcLock then
local cx,cy=sp.X,sp.Y
if hlX and hlY and hlW and hlH then
cx=hlX+hlW*0.5
cy=hlY
end
local fromX=vp.X*0.5
local fromY=vp.Y
if State.espTracerOrigin=="Center" then
fromY=vp.Y*0.5
elseif State.espTracerOrigin=="Top" then
fromY=0
end
local thick=math.max(math.clamp(State.espTracerThickness or 1.25,0.5,6),1.5)
local col=extraHighlightOn and ESP._highlightRed or(ACCENTS[State.espAccent]or ACCENTS.White)
if not lockTrackerDraw and hasDrawing then
local ok,line=pcall(Drawing.new,"Line")
if ok and line then
line.Visible=false
line.ZIndex=9
lockTrackerDraw=line
end
end
if lockTrackerDraw then
setLineRaw(lockTrackerDraw,fromX,fromY,cx,cy,col,thick,dt(extraHighlightOn and 0.04 or 0.25))
end
elseif lockTrackerDraw then
hideLineC(lockTrackerDraw)
end
if offScreen then
local centerX,centerY=vp.X*0.5,vp.Y*0.5
local dx,dy=(sp.X - centerX)*2,(sp.Y - centerY)*2
if lockState.inFront~=true then
dx,dy= -dx, -dy
end
local mag=math.sqrt(dx*dx+dy*dy)
if mag<0.01 then
dx,dy,mag=0, -1,1
end
local dirX,dirY=dx/mag,dy/mag
local mx=math.max(40,centerX - 90)
local my=math.max(40,centerY - 90)
local tx=mx/math.max(math.abs(dirX),1e-4)
local ty=my/math.max(math.abs(dirY),1e-4)
local t=math.min(tx,ty)
local ex,ey=centerX+dirX*t,centerY+dirY*t
local tipX,tipY=ex+dirX*48,ey+dirY*48
local perpX,perpY= -dirY,dirX
if not lockEdgeDotDraw and hasDrawing then
local ok,dot=pcall(Drawing.new,"Circle")
if ok and dot then
dot.Filled=true
dot.Thickness=1
lockEdgeDotDraw=dot
end
end
if not lockEdgeRingDraw and hasDrawing then
local ok,ring=pcall(Drawing.new,"Circle")
if ok and ring then
ring.Filled=false
ring.Thickness=2.75
lockEdgeRingDraw=ring
end
end
if not lockFx.arrowA and hasDrawing then
local ok,line=pcall(Drawing.new,"Line")
if ok and line then
line.Visible=false
line.ZIndex=9
lockFx.arrowA=line
end
end
if not lockFx.arrowB and hasDrawing then
local ok,line=pcall(Drawing.new,"Line")
if ok and line then
line.Visible=false
line.ZIndex=9
lockFx.arrowB=line
end
end
if lockEdgeDotDraw then
lockEdgeDotDraw.Position=Vector2.new(ex,ey)
lockEdgeDotDraw.Radius=4
lockEdgeDotDraw.Color=lockColor
lockEdgeDotDraw.Transparency=dt(0.06+0.10*breathe)
lockEdgeDotDraw.Visible=true
end
if lockEdgeRingDraw then
lockEdgeRingDraw.Position=Vector2.new(ex,ey)
lockEdgeRingDraw.Radius=11
lockEdgeRingDraw.Color=lockColor
lockEdgeRingDraw.Transparency=dt(0.12+0.12*breathe)
lockEdgeRingDraw.Visible=true
end
local arrowT=dt(0.06+0.08*breathe)
if lockFx.arrowA then
setLineRaw(lockFx.arrowA,tipX,tipY,tipX - dirX*11+perpX*8,tipY - dirY*11+perpY*8,lockColor,2.5,arrowT)
end
if lockFx.arrowB then
setLineRaw(lockFx.arrowB,tipX,tipY,tipX - dirX*11 - perpX*8,tipY - dirY*11 - perpY*8,lockColor,2.5,arrowT)
end
else
if lockEdgeDotDraw and lockEdgeDotDraw.Visible then
lockEdgeDotDraw.Visible=false
end
if lockEdgeRingDraw and lockEdgeRingDraw.Visible then
lockEdgeRingDraw.Visible=false
end
if lockFx.arrowA and lockFx.arrowA.Visible then
lockFx.arrowA.Visible=false
end
if lockFx.arrowB and lockFx.arrowB.Visible then
lockFx.arrowB.Visible=false
end
end
if not State.espEnabled then
if next(espStates)~=nil then
clearAllEsp()
end
return
end
if not hasDrawing then
return
end
local rate=math.clamp(tonumber(State.perfEspRate)or 60,10,60)
local interval=1/rate
local slowInterval=ESP._slowInterval
if slowInterval>interval then
interval=slowInterval
end
ESP._interval=interval
if ESP._skip>0 then
ESP._skip=ESP._skip - 1
return
end
local espAccum=ESP._accum+(frameDt or 1/60)
if espAccum<interval then
ESP._accum=espAccum
return
end
espAccum=espAccum - interval
if espAccum>interval then
espAccum=0
end
ESP._accum=espAccum
Lock.perf.espUpdates=(Lock.perf.espUpdates or 0)+1
for player,st in pairs(espStates)do
if player.Parent==nil then
destroyEspState(st)
espStates[player]=nil
end
end
local origin=currentOrigin()
local transparency=1 - math.clamp(State.espOpacity,0,100)/100
local textTrans=dt(transparency)
local espMaxRange=ESP_RANGE_MAX*math.clamp(State.espRange or 100,1,100)/100
local textSize=math.clamp(State.espTextSize or 13,8,24)
local lineH=textSize+1
local infoSize=math.max(9,textSize - 1)
local smallSize=math.max(9,textSize - 1)
local boxThick=math.clamp(State.espBoxThickness or 1.5,1,5)
local cornerFrac=math.clamp(State.espCornerLength or 22,5,80)/100
local fillTrans=dt(1 - math.clamp(State.espFillOpacity or 8,1,60)/100)
local healthWidth=math.clamp(State.espHealthWidth or 4.5,2,10)
local healthThick=math.max(1,healthWidth - 2)
local skeletonThick=math.max(1,boxThick - 0.3)
local tracerThick=math.clamp(State.espTracerThickness or 1.25,0.5,6)
local tracerTrans=math.min(1,transparency+0.55)
local tracerFromY=vp.Y
if State.espTracerOrigin=="Center" then
tracerFromY=vp.Y*0.5
elseif State.espTracerOrigin=="Top" then
tracerFromY=0
end
local tracerFromX=vp.X*0.5
local headDotTrans=dt(math.min(1,transparency+0.1))
local headDotRadius=math.clamp(textSize*0.24,2.5,5)
local showName=State.espName
local showInfo=State.espInfo
local showLevel=State.espLevel
local showPvp=State.espPvp
local showHitboxes=State.espHitboxes
local hitboxColor=ACCENTS[State.espHitboxColor]or HB_COLOR
local hitboxExpanderOn=State.hitboxEnabled==true
local hitboxSizeVec=nil
if hitboxExpanderOn then
local hs=math.clamp(tonumber(State.hitboxSize)or 10,4,100)
hitboxSizeVec=Vector3.new(hs,hs,hs)
end
local showDist=State.espDistance
local showPct=State.espHealthPct
local boxOn=State.espBox
local cornerStyle=State.espBoxStyle=="Corner"
local healthOn=State.espHealth
local healthRight=State.espHealthSide=="Right"
local tracerOn=State.espTracer
local skeletonOn=State.espSkeleton
local headDotOn=State.espHeadDot
local teamColorOn=State.espTeamColor
local ignoreTeam=State.espIgnoreTeam
local fillOn=State.espBoxFill and boxOn
local showPoints=skeletonOn or headDotOn
local distYOffset=math.max(8,math.floor(textSize*0.65)+1)
local cullX,cullY=vp.X+32,vp.Y+40
for _,player in ipairs(Players:GetPlayers())do
local st=espStates[player]
local skip=player==LocalPlayer or(ignoreTeam and sameTeam(player))
local ch=not skip and player.Character or nil
local hum=st and st.hum
local root=st and st.root
if ch and(st==nil or st.ch~=ch or hum==nil or hum.Parent~=ch or root==nil or root.Parent~=ch)then
hum=ch:FindFirstChildOfClass("Humanoid")
root=playerRoot(ch)
if hum and root then
st=st or getEspState(player)
st.ch=ch
st.hum=hum
st.root=root
st.nameLast=nil
st.infoLast=nil
st.distLast=nil
end
end
if not skip and ch and hum and root and hum.Health>0 then
local rp=root.Position
local ddx,ddy,ddz=rp.X - origin.X,rp.Y - origin.Y,rp.Z - origin.Z
local dist=math.sqrt(ddx*ddx+ddy*ddy+ddz*ddz)
local bx,by,bw,bh,bodyEntry
if dist<=espMaxRange then
bx,by,bw,bh,bodyEntry=projectCharacterBox(camera,ch)
end
if bx and(bx>cullX or by>cullY or bx+bw< -32 or by+bh< -32)then
bx=nil
end
if bx then
st=st or getEspState(player)
st.shown=true
local x,y,w,h=bx,by,bw,bh
local x1,y1=x+w,y+h
local info=Targeting.getMeta(player)
local color=(teamColorOn and info.team)or accent
local cx=x+w*0.5
if fillOn then
if not st.fill then
local ok,square=pcall(Drawing.new,"Square")
if ok and square then
square.Filled=true
square.Thickness=1
square.Visible=false
st.fill=square
end
end
if st.fill then
setSquareN(st.fill,x,y,w,h,color,fillTrans)
end
elseif st.fill then
hideSquareC(st.fill)
end
if boxOn then
local lines=ensureLines(st.box,8,5)
if cornerStyle then
local len=math.clamp(math.min(w,h)*cornerFrac,4,math.max(8,math.min(w,h)*0.5))
setLineN(lines[1],x,y,x+len,y,color,boxThick,transparency)
setLineN(lines[2],x,y,x,y+len,color,boxThick,transparency)
setLineN(lines[3],x1,y,x1 - len,y,color,boxThick,transparency)
setLineN(lines[4],x1,y,x1,y+len,color,boxThick,transparency)
setLineN(lines[5],x,y1,x+len,y1,color,boxThick,transparency)
setLineN(lines[6],x,y1,x,y1 - len,color,boxThick,transparency)
setLineN(lines[7],x1,y1,x1 - len,y1,color,boxThick,transparency)
setLineN(lines[8],x1,y1,x1,y1 - len,color,boxThick,transparency)
for i=9,#lines do
hideLineC(lines[i])
end
else
setLineN(lines[1],x,y,x1,y,color,boxThick,transparency)
setLineN(lines[2],x1,y,x1,y1,color,boxThick,transparency)
setLineN(lines[3],x1,y1,x,y1,color,boxThick,transparency)
setLineN(lines[4],x,y1,x,y,color,boxThick,transparency)
for i=5,#lines do
hideLineC(lines[i])
end
end
else
local lines=st.box
for i=1,#lines do
hideLineC(lines[i])
end
end
local frac=0
if hum.MaxHealth and hum.MaxHealth>0 then
frac=math.clamp(hum.Health/hum.MaxHealth,0,1)
end
local hpPct=math.floor(frac*100+0.5)
if healthOn then
if not st.healthBg then
st.healthBg=makeLine(5)
end
if not st.healthFill then
st.healthFill=makeLine(6)
end
local hx=healthRight and(x1+5)or(x - 5)
setLineN(st.healthBg,hx,y,hx,y1,HP_BG_COLOR,healthWidth,0.55)
setLineN(st.healthFill,hx,y1 - h*frac,hx,y1,HP_LOW_COLOR:Lerp(HP_HIGH_COLOR,frac),healthThick,transparency)
else
if st.healthBg then
hideLineC(st.healthBg)
end
if st.healthFill then
hideLineC(st.healthFill)
end
end
if showName then
if not st.nameText then
st.nameText=makeText(6)
end
if st.nameLast~=player.DisplayName then
st.nameLast=player.DisplayName
st.nameText.Text=player.DisplayName
end
setTextN(st.nameText,cx,y - lineH,color,textSize,textTrans)
elseif st.nameText then
hideTextC(st.nameText)
end
if showInfo or showLevel then
if not st.infoText then
st.infoText=makeText(6)
end
local infoStr
if showInfo then
infoStr=info.bounty~=nil and(info.faction .. " - " .. formatCompact(info.bounty))or info.faction
if showLevel and info.level then
infoStr=infoStr .. " - Lv " .. tostring(info.level)
end
elseif info.level then
infoStr="Lv " .. tostring(info.level)
else
infoStr=info.faction
end
if st.infoLast~=infoStr then
st.infoLast=infoStr
st.infoText.Text=infoStr
end
setTextN(st.infoText,cx,showName and(y - lineH*2)or(y - lineH),NEUTRAL_FACTION.color,infoSize,textTrans)
elseif st.infoText then
hideTextC(st.infoText)
end
if showPvp then
if not st.pvpText then
st.pvpText=makeText(6)
end
local pvpStr,pvpCol
if info.pvpDisabled then
pvpStr="PvP: OFF"
pvpCol=PVP_OFF_COLOR
else
pvpStr="PvP: ON"
pvpCol=PVP_ON_COLOR
end
if info.inSafeZone then
pvpStr=pvpStr .. " - Safe Zone"
elseif info.inDangerZone then
pvpStr=pvpStr .. " - Danger Zone"
end
if info.pvpOverlay then
pvpStr=info.pvpOverlay
pvpCol=PVP_ON_COLOR
end
if st.pvpLast~=pvpStr then
st.pvpLast=pvpStr
st.pvpText.Text=pvpStr
end
local slot=1
if showName then
slot=slot+1
end
if showInfo or showLevel then
slot=slot+1
end
setTextN(st.pvpText,cx,y - lineH*slot,pvpCol,smallSize,textTrans)
elseif st.pvpText then
hideTextC(st.pvpText)
end
if showDist or showPct then
if not st.distText then
st.distText=makeText(6)
end
local distStr
if showDist then
distStr=tostring(math.floor(dist+0.5)).. "m"
if showPct then
distStr=distStr .. " - " .. tostring(hpPct).. "%"
end
else
distStr=tostring(hpPct).. "%"
end
if st.distLast~=distStr then
st.distLast=distStr
st.distText.Text=distStr
end
setTextN(st.distText,cx,y1+distYOffset,TEXT_DIM,smallSize,textTrans)
elseif st.distText then
hideTextC(st.distText)
end
if tracerOn then
if not st.tracer then
st.tracer=makeLine(4)
end
if extraHighlightOn and lockState.active and lockState.entry and lockState.entry.player==player then
setLineN(st.tracer,tracerFromX,tracerFromY,cx,y1,ESP._highlightRed,math.max(tracerThick,1.5),0.04)
else
setLineN(st.tracer,tracerFromX,tracerFromY,cx,y1,color,tracerThick,tracerTrans)
end
elseif st.tracer then
hideLineC(st.tracer)
end
if showPoints and bodyEntry then
projectBodyPoints(camera,bodyEntry)
end
if skeletonOn and bodyEntry then
local bones=ensureLines(st.skeleton,#SKELETON_BONES,5)
local px,py,pok=bodyEntry.px,bodyEntry.py,bodyEntry.pok
for i=1,#SKELETON_BONES do
local bone=SKELETON_BONES[i]
local a,b=bone[1],bone[2]
if pok[a]and pok[b]then
setLineN(bones[i],px[a],py[a],px[b],py[b],color,skeletonThick,transparency)
else
hideLineC(bones[i])
end
end
else
local sk=st.skeleton
for i=1,#sk do
hideLineC(sk[i])
end
end
if headDotOn and bodyEntry and bodyEntry.pok.Head then
if not st.headDot then
local ok,dot=pcall(Drawing.new,"Circle")
if ok and dot then
dot.Filled=true
dot.Thickness=1
dot.Visible=false
st.headDot=dot
end
end
if st.headDot then
setCircleN(st.headDot,bodyEntry.px.Head,bodyEntry.py.Head,headDotRadius,color,headDotTrans)
end
elseif st.headDot then
hideCircleC(st.headDot)
end
if showHitboxes then
if not st.hitbox then
st.hitbox={}
st.hbScratch={px={},py={},ok={}}
end
drawOrientedBox(camera,st.hitbox,root.CFrame,root.Size,hitboxColor,1.0,0.50,st.hbScratch)
if hitboxExpanderOn and State.hitboxShowExpanded~=false and hitboxSizeVec then
if not st.sizebox then
st.sizebox={}
st.sizeScratch={px={},py={},ok={}}
end
drawOrientedBox(camera,st.sizebox,root.CFrame,hitboxSizeVec,hitboxColor,1.15,0.40,st.sizeScratch)
elseif st.sizebox then
hideLineList(st.sizebox)
end
else
if st.hitbox then
hideLineList(st.hitbox)
end
if st.sizebox then
hideLineList(st.sizebox)
end
end
elseif st then
hideEspState(st)
end
elseif st then
hideEspState(st)
end
end
end
do
local G={
gui=nil,
states={},
fovSegs={},
lockSegs={},
lockPulse={},
lockTicks={},
lockFrames={},
lockEdgeSegs={},
lockArrows={},
lockDot=nil,
lockEdgeDot=nil,
lockTracker=nil,
shownAny=false,
}
ESP.gui=G
local function newFrame(parent,z)
local f=Instance.new("Frame")
f.BorderSizePixel=0
f.Visible=false
f.ZIndex=z or 5
f.Parent=parent
return f
end
local function newLabel(parent)
local t=Instance.new("TextLabel")
t.BackgroundTransparency=1
t.Visible=false
t.Font=Enum.Font.GothamSemibold
t.TextColor3=Color3.fromRGB(240,240,240)
t.TextXAlignment=Enum.TextXAlignment.Center
t.TextYAlignment=Enum.TextYAlignment.Top
t.TextStrokeTransparency=0.55
t.TextStrokeColor3=Color3.fromRGB(0,0,0)
t.AnchorPoint=Vector2.new(0.5,1)
t.ZIndex=7
t.Parent=parent
return t
end
local gcache=setmetatable({},{__mode="k"})
local function hideObj(obj)
if obj and obj.Visible then
obj.Visible=false
local c=gcache[obj]
if c then
c.v=false
end
end
end
local function hidePool(list)
for i=1,#list do
local f=list[i]
if f.Visible then
f.Visible=false
local c=gcache[f]
if c then
c.v=false
end
end
end
end
local function ensurePool(list,count,parent,z)
for i=#list+1,count do
list[i]=newFrame(parent,z)
end
end
local function setLine(f,x1,y1,x2,y2,color,thick,trans)
if not f then
return
end
local dx,dy=x2 - x1,y2 - y1
local len=math.sqrt(dx*dx+dy*dy)
if len<0.75 then
if f.Visible then
f.Visible=false
local c=gcache[f]
if c then
c.v=false
end
end
return
end
local c=gcache[f]
if not c then
c={}
gcache[f]=c
end
if c.v~=true then
f.Visible=true
c.v=true
end
if c.ax~=0.5 then
f.AnchorPoint=Vector2.new(0.5,0.5)
c.ax=0.5
end
local px,py=(x1+x2)*0.5,(y1+y2)*0.5
if c.px~=px or c.py~=py then
f.Position=UDim2.fromOffset(px,py)
c.px,c.py=px,py
end
local sx,sy=len+0.6,math.max(1,thick)
if c.sx~=sx or c.sy~=sy then
f.Size=UDim2.fromOffset(sx,sy)
c.sx,c.sy=sx,sy
end
local rot=math.deg(math.atan2(dy,dx))
if c.rot~=rot then
f.Rotation=rot
c.rot=rot
end
if c.col~=color then
f.BackgroundColor3=color
c.col=color
end
trans=math.clamp(trans,0,1)
if c.tr~=trans then
f.BackgroundTransparency=trans
c.tr=trans
end
end
local function setRect(f,x,y,w,h,color,trans)
if not f then
return
end
local c=gcache[f]
if not c then
c={}
gcache[f]=c
end
if c.v~=true then
f.Visible=true
c.v=true
end
if c.ax~=0 then
f.AnchorPoint=Vector2.zero
c.ax=0
end
if c.rot~=0 then
f.Rotation=0
c.rot=0
end
if c.px~=x or c.py~=y then
f.Position=UDim2.fromOffset(x,y)
c.px,c.py=x,y
end
local sx,sy=math.max(1,w),math.max(1,h)
if c.sx~=sx or c.sy~=sy then
f.Size=UDim2.fromOffset(sx,sy)
c.sx,c.sy=sx,sy
end
if c.col~=color then
f.BackgroundColor3=color
c.col=color
end
trans=math.clamp(trans,0,1)
if c.tr~=trans then
f.BackgroundTransparency=trans
c.tr=trans
end
end
local function setDot(f,cx,cy,r,color,trans)
if not f then
return
end
local c=gcache[f]
if not c then
c={}
gcache[f]=c
end
if c.v~=true then
f.Visible=true
c.v=true
end
if c.ax~=0.5 then
f.AnchorPoint=Vector2.new(0.5,0.5)
c.ax=0.5
end
if c.rot~=0 then
f.Rotation=0
c.rot=0
end
if c.px~=cx or c.py~=cy then
f.Position=UDim2.fromOffset(cx,cy)
c.px,c.py=cx,cy
end
local sx,sy=r*2,r*2
if c.sx~=sx or c.sy~=sy then
f.Size=UDim2.fromOffset(sx,sy)
c.sx,c.sy=sx,sy
end
if c.col~=color then
f.BackgroundColor3=color
c.col=color
end
trans=math.clamp(trans,0,1)
if c.tr~=trans then
f.BackgroundTransparency=trans
c.tr=trans
end
end
local function setLabel(t,text,cx,bottomY,color,size,trans)
if not t then
return
end
local c=gcache[t]
if not c then
c={}
gcache[t]=c
end
if c.text~=text then
t.Text=text
c.text=text
end
if c.v~=true then
t.Visible=true
c.v=true
end
if c.px~=cx or c.py~=bottomY then
t.Position=UDim2.fromOffset(cx,bottomY)
c.px,c.py=cx,bottomY
end
if c.col~=color then
t.TextColor3=color
c.col=color
end
if c.sz~=size then
t.TextSize=size
c.sz=size
end
trans=math.clamp(trans,0,1)
if c.tr~=trans then
t.TextTransparency=trans
c.tr=trans
local st=math.clamp(trans+0.45,0,1)
t.TextStrokeTransparency=st
end
end
local function setRing(segs,count,cx,cy,radius,color,thick,trans)
for i=1,count do
local f=segs[i]
if f then
local a0=(i - 1)/count*math.pi*2
local a1=i/count*math.pi*2
setLine(f,cx+math.cos(a0)*radius,cy+math.sin(a0)*radius,cx+math.cos(a1)*radius,cy+math.sin(a1)*radius,color,thick,trans)
end
end
end
local function ensureGui()
if G.gui and G.gui.Parent then
return G.gui
end
local ok,res=pcall(function()
local parent
local okH,hidden=pcall(function()
return gethui and gethui()or nil
end)
if okH and hidden then
parent=hidden
else
local okC,core=pcall(function()
return game:GetService("CoreGui")
end)
if okC and core then
parent=core
else
parent=LocalPlayer:WaitForChild("PlayerGui")
end
end
local gui=Instance.new("ScreenGui")
gui.Name="RoseXiterEspGui"
gui.ResetOnSpawn=false
gui.IgnoreGuiInset=true
gui.DisplayOrder=999990
gui.Enabled=true
gui.Parent=parent
return gui
end)
if ok and res then
G.gui=res
G.states={}
G.fovSegs={}
G.lockSegs={}
G.lockPulse={}
G.lockTicks={}
G.lockFrames={}
G.lockEdgeSegs={}
G.lockArrows={}
G.lockDot=nil
G.lockEdgeDot=nil
G.lockTracker=nil
G.shownAny=false
else
G.gui=nil
end
return G.gui
end
local function getPool(player)
local p=G.states[player]
if p then
return p
end
local gui=G.gui
p={box={},skeleton={},hitbox={},sizebox={},shown=false}
for i=1,8 do
p.box[i]=newFrame(gui,6)
end
p.fill=newFrame(gui,4)
p.tracer=newFrame(gui,5)
p.hpBg=newFrame(gui,6)
p.hpFill=newFrame(gui,7)
p.headDot=newFrame(gui,7)
local corner=Instance.new("UICorner")
corner.CornerRadius=UDim.new(1,0)
corner.Parent=p.headDot
p.nameLabel=newLabel(gui)
p.infoLabel=newLabel(gui)
p.pvpLabel=newLabel(gui)
p.distLabel=newLabel(gui)
for i=1,#SKELETON_BONES do
p.skeleton[i]=newFrame(gui,6)
end
for i=1,12 do
p.hitbox[i]=newFrame(gui,5)
p.sizebox[i]=newFrame(gui,5)
end
G.states[player]=p
return p
end
local function hidePoolState(p)
if not p or p.shown==false then
return
end
p.shown=false
hidePool(p.box)
hidePool(p.skeleton)
hidePool(p.hitbox)
hidePool(p.sizebox)
hideObj(p.fill)
hideObj(p.tracer)
hideObj(p.hpBg)
hideObj(p.hpFill)
hideObj(p.headDot)
hideObj(p.nameLabel)
hideObj(p.infoLabel)
hideObj(p.pvpLabel)
hideObj(p.distLabel)
end
local function destroyPoolState(p)
if not p then
return
end
for i=1,#p.box do
p.box[i]:Destroy()
end
for i=1,#p.skeleton do
p.skeleton[i]:Destroy()
end
for i=1,#p.hitbox do
p.hitbox[i]:Destroy()
end
for i=1,#p.sizebox do
p.sizebox[i]:Destroy()
end
for _,key in ipairs({"fill","tracer","hpBg","hpFill","headDot","nameLabel","infoLabel","pvpLabel","distLabel"})do
if p[key]then
p[key]:Destroy()
end
end
end
function ESP.clearGui()
for _,p in pairs(G.states)do
pcall(destroyPoolState,p)
end
G.states={}
G.fovSegs={}
G.lockSegs={}
G.lockPulse={}
G.lockTicks={}
G.lockFrames={}
G.lockEdgeSegs={}
G.lockArrows={}
G.lockDot=nil
G.lockEdgeDot=nil
G.lockTracker=nil
G.shownAny=false
if G.gui then
pcall(function()
G.gui:Destroy()
end)
end
G.gui=nil
end
local function drawOrientedBoxGui(camera,frames,cf,size,color,thick,trans,scratch)
ensurePool(frames,12,G.gui,5)
local px,py,ok=scratch.px,scratch.py,scratch.ok
local hx,hy,hz=size.X*0.5,size.Y*0.5,size.Z*0.5
local r,u,l,p=cf.RightVector,cf.UpVector,cf.LookVector,cf.Position
for i=1,8 do
local idx=i - 1
local sx=(idx%2==1)and hx or -hx
local sy=(math.floor(idx/2)%2==1)and hy or -hy
local sz=(idx>=4)and hz or -hz
local sp=camera:WorldToViewportPoint(Vector3.new(p.X+r.X*sx+u.X*sy+l.X*sz,p.Y+r.Y*sx+u.Y*sy+l.Y*sz,p.Z+r.Z*sx+u.Z*sy+l.Z*sz))
if sp.Z>0.1 then
px[i]=sp.X
py[i]=sp.Y
ok[i]=true
else
ok[i]=false
end
end
local edges=ESP._boxEdges
for i=1,12 do
local e=edges[i]
local a,b=e[1],e[2]
if ok[a]and ok[b]then
setLine(frames[i],px[a],py[a],px[b],py[b],color,thick,trans)
else
hideObj(frames[i])
end
end
end
local function hideLockVisuals()
hidePool(G.lockSegs)
hidePool(G.lockPulse)
hidePool(G.lockTicks)
hidePool(G.lockFrames)
hidePool(G.lockEdgeSegs)
hidePool(G.lockArrows)
hideObj(G.lockDot)
hideObj(G.lockEdgeDot)
hideObj(G.lockTracker)
end
function ESP.hideGui()
if not G.gui then
return
end
G.shownAny=false
hidePool(G.fovSegs)
hideLockVisuals()
for _,p in pairs(G.states)do
hidePoolState(p)
end
end
ESP.renderGui=function(frameDt)
local needAny=State.legitMode~=true and(State.espEnabled==true or lockState.active==true or(State.fovCircle==true and not fov360Mode()))
if not needAny then
if G.gui and G.shownAny then
G.shownAny=false
hidePool(G.fovSegs)
hideLockVisuals()
for _,p in pairs(G.states)do
hidePoolState(p)
end
end
return
end
local gui=ensureGui()
if not gui then
return
end
G.shownAny=true
local camera=workspace.CurrentCamera
if not camera then
return
end
local vp=camera.ViewportSize
local accent=ACCENTS[State.espAccent]or ACCENTS.White
local now=os.clock()
if State.fovCircle and not fov360Mode()then
ensurePool(G.fovSegs,28,gui,3)
local cursor=cursorScreenPos(camera)
setRing(G.fovSegs,28,cursor.X,cursor.Y,State.aimFov or 280,accent,lockState.active and 1.75 or 1.25,lockState.active and 0.14 or 0.68)
else
hidePool(G.fovSegs)
end
local extraHighlightOn=State.extraHighlight==true
local lockColor=extraHighlightOn and ESP._highlightRed or(ACCENTS[State.lockAccent]or ACCENTS.White)
if ESP._touchSimple==nil then
local okT,isTouch=pcall(Targeting.isTouchHardware)
ESP._touchSimple=okT and isTouch==true
end
local simpleLock=State.perfSimpleLock==true or ESP._touchSimple==true
local breathe=simpleLock and 0.5 or(0.5+0.5*math.sin(now*2.2))
local active=lockState.active==true
local sp=active and lockState.screenPos or nil
local onScreen=active and sp~=nil and lockState.inFront==true and sp.X>=0 and sp.X<=vp.X and sp.Y>=0 and sp.Y<=vp.Y
local offScreen=active and sp~=nil and not onScreen
if onScreen then
ensurePool(G.lockSegs,8,gui,9)
ensurePool(G.lockTicks,4,gui,9)
if not G.lockDot then
G.lockDot=newFrame(gui,9)
local c=Instance.new("UICorner")
c.CornerRadius=UDim.new(1,0)
c.Parent=G.lockDot
end
local ringR=10
setRing(G.lockSegs,8,sp.X,sp.Y,ringR,lockColor,1.75,0.10+0.10*breathe)
setDot(G.lockDot,sp.X,sp.Y,2.4,lockColor,0.05)
local tickOp=0.08+0.10*breathe
for i=1,4 do
local dir=LOCK_TICK_DIRS[i]
setLine(G.lockTicks[i],sp.X+dir.X*(ringR+5),sp.Y+dir.Y*(ringR+5),sp.X+dir.X*(ringR+12),sp.Y+dir.Y*(ringR+12),lockColor,1.75,tickOp)
end
if simpleLock then
hidePool(G.lockPulse)
else
ensurePool(G.lockPulse,10,gui,8)
local cyc=(now*0.5)%1
local ease=1 - (1 - cyc)*(1 - cyc)
setRing(G.lockPulse,10,sp.X,sp.Y,ringR+3+ease*22,lockColor,1.2,0.10+0.72*cyc*cyc)
end
else
hidePool(G.lockSegs)
hidePool(G.lockPulse)
hidePool(G.lockTicks)
hideObj(G.lockDot)
end
local hlX,hlY,hlW,hlH
if active and lockState.entry and lockState.entry.character and lockState.inFront then
hlX,hlY,hlW,hlH=ESP.projectCharacterBox(camera,lockState.entry.character)
if not hlX and sp then
hlW,hlH=56,112
hlX,hlY=sp.X - hlW*0.5,sp.Y - hlH*0.5
end
end
if onScreen and hlX~=nil then
ensurePool(G.lockFrames,12,gui,9)
local pad=6
local x0,y0=hlX - pad,hlY - pad
local x1,y1=hlX+hlW+pad,hlY+hlH+pad
local len=math.clamp(math.min(hlW,hlH)*0.30,8,34)
len=math.min(len,hlW*0.5+pad)
local core=0.08+0.08*breathe
local frameT=0.62 - 0.10*breathe
local L=G.lockFrames
setLine(L[1],x0,y0,x0+len,y0,lockColor,1.9,core)
setLine(L[2],x0,y0,x0,y0+len,lockColor,1.9,core)
setLine(L[3],x1,y0,x1 - len,y0,lockColor,1.9,core)
setLine(L[4],x1,y0,x1,y0+len,lockColor,1.9,core)
setLine(L[5],x1,y1,x1 - len,y1,lockColor,1.9,core)
setLine(L[6],x1,y1,x1,y1 - len,lockColor,1.9,core)
setLine(L[7],x0,y1,x0+len,y1,lockColor,1.9,core)
setLine(L[8],x0,y1,x0,y1 - len,lockColor,1.9,core)
setLine(L[9],x0,y0,x1,y0,lockColor,1.0,frameT)
setLine(L[10],x1,y0,x1,y1,lockColor,1.0,frameT)
setLine(L[11],x1,y1,x0,y1,lockColor,1.0,frameT)
setLine(L[12],x0,y1,x0,y0,lockColor,1.0,frameT)
else
hidePool(G.lockFrames)
end
local npcLock=active and lockState.entry and lockState.entry.isNpc==true and State.espTracer==true and sp~=nil
if npcLock then
if not G.lockTracker then
G.lockTracker=newFrame(gui,8)
end
local tcx,tcy=sp.X,sp.Y
if hlX and hlY and hlW and hlH then
tcx=hlX+hlW*0.5
tcy=hlY
end
local fromX=vp.X*0.5
local fromY=vp.Y
if State.espTracerOrigin=="Center" then
fromY=vp.Y*0.5
elseif State.espTracerOrigin=="Top" then
fromY=0
end
local thick=math.max(math.clamp(State.espTracerThickness or 1.25,0.5,6),1.5)
local col=extraHighlightOn and ESP._highlightRed or(ACCENTS[State.espAccent]or ACCENTS.White)
setLine(G.lockTracker,fromX,fromY,tcx,tcy,col,thick,extraHighlightOn and 0.04 or 0.25)
else
hideObj(G.lockTracker)
end
if offScreen then
local centerX,centerY=vp.X*0.5,vp.Y*0.5
local dx,dy=(sp.X - centerX)*2,(sp.Y - centerY)*2
if lockState.inFront~=true then
dx,dy= -dx, -dy
end
local mag=math.sqrt(dx*dx+dy*dy)
if mag<0.01 then
dx,dy,mag=0, -1,1
end
local dirX,dirY=dx/mag,dy/mag
local mx=math.max(40,centerX - 90)
local my=math.max(40,centerY - 90)
local tx=mx/math.max(math.abs(dirX),1e-4)
local ty=my/math.max(math.abs(dirY),1e-4)
local t=math.min(tx,ty)
local ex,ey=centerX+dirX*t,centerY+dirY*t
local tipX,tipY=ex+dirX*48,ey+dirY*48
local perpX,perpY= -dirY,dirX
ensurePool(G.lockEdgeSegs,8,gui,9)
ensurePool(G.lockArrows,2,gui,9)
if not G.lockEdgeDot then
G.lockEdgeDot=newFrame(gui,9)
local c=Instance.new("UICorner")
c.CornerRadius=UDim.new(1,0)
c.Parent=G.lockEdgeDot
end
setRing(G.lockEdgeSegs,8,ex,ey,11,lockColor,1.75,0.12+0.12*breathe)
setDot(G.lockEdgeDot,ex,ey,4,lockColor,0.06+0.10*breathe)
local arrowT=0.06+0.08*breathe
setLine(G.lockArrows[1],tipX,tipY,tipX - dirX*11+perpX*8,tipY - dirY*11+perpY*8,lockColor,2.5,arrowT)
setLine(G.lockArrows[2],tipX,tipY,tipX - dirX*11 - perpX*8,tipY - dirY*11 - perpY*8,lockColor,2.5,arrowT)
else
hidePool(G.lockEdgeSegs)
hidePool(G.lockArrows)
hideObj(G.lockEdgeDot)
end
if not State.espEnabled then
for _,p in pairs(G.states)do
hidePoolState(p)
end
return
end
local rate=math.clamp(tonumber(State.perfEspRate)or 60,10,30)
local interval=1/rate
local slowInterval=ESP._slowInterval
if slowInterval>interval then
interval=slowInterval
end
if ESP._skip>0 then
ESP._skip=ESP._skip - 1
return
end
local espAccum=ESP._accum+(frameDt or 1/60)
if espAccum<interval then
ESP._accum=espAccum
return
end
espAccum=espAccum - interval
if espAccum>interval then
espAccum=0
end
ESP._accum=espAccum
for pl,p in pairs(G.states)do
if pl.Parent==nil then
destroyPoolState(p)
G.states[pl]=nil
end
end
local origin=currentOrigin()
local transparency=1 - math.clamp(State.espOpacity,0,100)/100
local espMaxRange=ESP_RANGE_MAX*math.clamp(State.espRange or 100,1,100)/100
if espMaxRange>2500 then
espMaxRange=2500
end
local textSize=math.clamp(State.espTextSize or 13,8,24)
local lineH=textSize+1
local infoSize=math.max(9,textSize - 1)
local smallSize=math.max(9,textSize - 1)
local boxThick=math.clamp(State.espBoxThickness or 1.5,1,5)
local cornerFrac=math.clamp(State.espCornerLength or 22,5,80)/100
local fillTrans=1 - math.clamp(State.espFillOpacity or 8,1,60)/100
local healthWidth=math.clamp(State.espHealthWidth or 4.5,2,10)
local healthThick=math.max(1,healthWidth - 2)
local skeletonThick=math.max(1,boxThick - 0.3)
local tracerThick=math.clamp(State.espTracerThickness or 1.25,0.5,6)
local tracerTrans=math.min(1,transparency+0.55)
local tracerFromY=vp.Y
if State.espTracerOrigin=="Center" then
tracerFromY=vp.Y*0.5
elseif State.espTracerOrigin=="Top" then
tracerFromY=0
end
local tracerFromX=vp.X*0.5
local headDotTrans=math.min(1,transparency+0.1)
local headDotRadius=math.clamp(textSize*0.24,2.5,5)
local showName=State.espName
local showInfo=State.espInfo
local showLevel=State.espLevel
local showPvp=State.espPvp
local showHitboxes=State.espHitboxes
local hitboxColor=ACCENTS[State.espHitboxColor]or ESP._hbColor
local hitboxExpanderOn=State.hitboxEnabled==true
local hitboxSizeVec=nil
if hitboxExpanderOn then
local hs=math.clamp(tonumber(State.hitboxSize)or 10,4,100)
hitboxSizeVec=Vector3.new(hs,hs,hs)
end
local showDist=State.espDistance
local showPct=State.espHealthPct
local boxOn=State.espBox
local cornerStyle=State.espBoxStyle=="Corner"
local healthOn=State.espHealth
local healthRight=State.espHealthSide=="Right"
local tracerOn=State.espTracer
local skeletonOn=State.espSkeleton
local headDotOn=State.espHeadDot
local teamColorOn=State.espTeamColor
local ignoreTeam=State.espIgnoreTeam
local fillOn=State.espBoxFill and boxOn
local showPoints=skeletonOn or headDotOn
local distYOffset=math.max(8,math.floor(textSize*0.65)+1)
local cullX,cullY=vp.X+32,vp.Y+40
for _,player in ipairs(Players:GetPlayers())do
local p=G.states[player]
local skip=player==LocalPlayer or(ignoreTeam and sameTeam(player))
local ch=not skip and player.Character or nil
local hum=ch and ch:FindFirstChildOfClass("Humanoid")or nil
local root=ch and playerRoot(ch)or nil
local bx,by,bw,bh,bodyEntry
local dist=0
if not skip and ch and hum and root and hum.Health>0 then
local rp=root.Position
local ddx,ddy,ddz=rp.X - origin.X,rp.Y - origin.Y,rp.Z - origin.Z
dist=math.sqrt(ddx*ddx+ddy*ddy+ddz*ddz)
if dist<=espMaxRange then
bx,by,bw,bh,bodyEntry=ESP.projectCharacterBox(camera,ch)
end
if bx and(bx>cullX or by>cullY or bx+bw< -32 or by+bh< -32)then
bx=nil
end
end
if bx then
p=p or getPool(player)
p.shown=true
local x,y,w,h=bx,by,bw,bh
local x1,y1=x+w,y+h
local info=Targeting.getMeta(player)
local color=(teamColorOn and info.team)or accent
local cx=x+w*0.5
if fillOn then
setRect(p.fill,x,y,w,h,color,fillTrans)
else
hideObj(p.fill)
end
if boxOn then
if cornerStyle then
local len=math.clamp(math.min(w,h)*cornerFrac,4,math.max(8,math.min(w,h)*0.5))
setLine(p.box[1],x,y,x+len,y,color,boxThick,transparency)
setLine(p.box[2],x,y,x,y+len,color,boxThick,transparency)
setLine(p.box[3],x1,y,x1 - len,y,color,boxThick,transparency)
setLine(p.box[4],x1,y,x1,y+len,color,boxThick,transparency)
setLine(p.box[5],x,y1,x+len,y1,color,boxThick,transparency)
setLine(p.box[6],x,y1,x,y1 - len,color,boxThick,transparency)
setLine(p.box[7],x1,y1,x1 - len,y1,color,boxThick,transparency)
setLine(p.box[8],x1,y1,x1,y1 - len,color,boxThick,transparency)
else
setLine(p.box[1],x,y,x1,y,color,boxThick,transparency)
setLine(p.box[2],x1,y,x1,y1,color,boxThick,transparency)
setLine(p.box[3],x1,y1,x,y1,color,boxThick,transparency)
setLine(p.box[4],x,y1,x,y,color,boxThick,transparency)
for i=5,8 do
hideObj(p.box[i])
end
end
else
hidePool(p.box)
end
local frac=0
if hum.MaxHealth and hum.MaxHealth>0 then
frac=math.clamp(hum.Health/hum.MaxHealth,0,1)
end
local hpPct=math.floor(frac*100+0.5)
if healthOn then
local hx=healthRight and(x1+5)or(x - 5)
setLine(p.hpBg,hx,y,hx,y1,ESP._hpBg,healthWidth,0.55)
setLine(p.hpFill,hx,y1 - h*frac,hx,y1,ESP._hpLow:Lerp(ESP._hpHigh,frac),healthThick,transparency)
else
hideObj(p.hpBg)
hideObj(p.hpFill)
end
local slot=1
if showName then
setLabel(p.nameLabel,player.DisplayName,cx,y - 2 - (slot - 1)*lineH,color,textSize,transparency)
slot=slot+1
else
hideObj(p.nameLabel)
end
if showInfo or showLevel then
local infoStr
if showInfo then
infoStr=info.bounty~=nil and(info.faction .. " - " .. formatCompact(info.bounty))or info.faction
if showLevel and info.level then
infoStr=infoStr .. " - Lv " .. tostring(info.level)
end
elseif info.level then
infoStr="Lv " .. tostring(info.level)
else
infoStr=info.faction
end
setLabel(p.infoLabel,infoStr,cx,y - 2 - (slot - 1)*lineH,NEUTRAL_FACTION.color,infoSize,transparency)
slot=slot+1
else
hideObj(p.infoLabel)
end
if showPvp then
local pvpStr,pvpCol
if info.pvpDisabled then
pvpStr="PvP: OFF"
pvpCol=ESP._pvpOffColor
else
pvpStr="PvP: ON"
pvpCol=ESP._pvpOnColor
end
if info.inSafeZone then
pvpStr=pvpStr .. " - Safe Zone"
elseif info.inDangerZone then
pvpStr=pvpStr .. " - Danger Zone"
end
if info.pvpOverlay then
pvpStr=info.pvpOverlay
pvpCol=ESP._pvpOnColor
end
setLabel(p.pvpLabel,pvpStr,cx,y - 2 - (slot - 1)*lineH,pvpCol,smallSize,transparency)
else
hideObj(p.pvpLabel)
end
if showDist or showPct then
local distStr
if showDist then
distStr=tostring(math.floor(dist+0.5)).. "m"
if showPct then
distStr=distStr .. " - " .. tostring(hpPct).. "%"
end
else
distStr=tostring(hpPct).. "%"
end
setLabel(p.distLabel,distStr,cx,y1+distYOffset+smallSize+2,TEXT_DIM,smallSize,transparency)
else
hideObj(p.distLabel)
end
if tracerOn then
if extraHighlightOn and lockState.active and lockState.entry and lockState.entry.player==player then
setLine(p.tracer,tracerFromX,tracerFromY,cx,y1,ESP._highlightRed,math.max(tracerThick,1.5),0.04)
else
setLine(p.tracer,tracerFromX,tracerFromY,cx,y1,color,tracerThick,tracerTrans)
end
else
hideObj(p.tracer)
end
if showPoints and bodyEntry then
ESP.projectBodyPoints(camera,bodyEntry)
end
if skeletonOn and bodyEntry then
local px,py,pok=bodyEntry.px,bodyEntry.py,bodyEntry.pok
for i=1,#SKELETON_BONES do
local bone=SKELETON_BONES[i]
local a,b=bone[1],bone[2]
if pok[a]and pok[b]then
setLine(p.skeleton[i],px[a],py[a],px[b],py[b],color,skeletonThick,transparency)
else
hideObj(p.skeleton[i])
end
end
else
hidePool(p.skeleton)
end
if headDotOn and bodyEntry and bodyEntry.pok.Head then
setDot(p.headDot,bodyEntry.px.Head,bodyEntry.py.Head,headDotRadius,color,headDotTrans)
else
hideObj(p.headDot)
end
if showHitboxes then
if not p.scratch then
p.scratch={px={},py={},ok={}}
end
drawOrientedBoxGui(camera,p.hitbox,root.CFrame,root.Size,hitboxColor,1.0,0.50,p.scratch)
if hitboxExpanderOn and State.hitboxShowExpanded~=false and hitboxSizeVec then
if not p.scratch2 then
p.scratch2={px={},py={},ok={}}
end
drawOrientedBoxGui(camera,p.sizebox,root.CFrame,hitboxSizeVec,hitboxColor,1.15,0.40,p.scratch2)
else
hidePool(p.sizebox)
end
else
hidePool(p.hitbox)
hidePool(p.sizebox)
end
elseif p then
hidePoolState(p)
end
end
end
end
local lockMouse=nil
local lockHookInstalled=false
local lockHookError=nil
local lockFrameErrors=0
local lockLastError=nil
local RENDER_STEP_NAME="RoseXiterHubRender"
Lock.mobileLock=false
function Lock.setMobileLock(value)
Lock.mobileLock=value==true
end
function Lock.toggleMobileLock()
Lock.mobileLock=not Lock.mobileLock
return Lock.mobileLock
end
local function lockActivationHeld()
if State.aimActivation=="Always" then
return true
end
if Lock.mobileLock==true and(Targeting.isMobileMode()or Targeting.isTouchHardware())then
return true
end
local ok,down=pcall(function()
return UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)
end)
return ok and down==true
end
local function lockSmoothAlpha(dt)
local smooth=math.clamp(State.aimSmooth or 35,1,100)
local rate=2+(100 - smooth)*0.25
return 1 - math.exp(-math.clamp(dt,0,0.1)*rate)
end
Lock.InvisibleKen={
enabled=false,
original=nil,
noop=nil,
module=nil,
suppressed=0,
lastError=nil,
om=nil,
origActivate=nil,
origDeactivate=nil,
wrapActivate=nil,
wrapDeactivate=nil,
ringPatched=false,
ringsRemoved=0,
}
do
local IK=Lock.InvisibleKen
local RS=game:GetService("ReplicatedStorage")
local Lighting=game:GetService("Lighting")
local WHITE=Color3.new(1,1,1)
local cachedGlobal=nil
local blurRef=nil
local corrRef=nil
local nextCheck=0
local function getModule()
if IK.module then
return IK.module
end
local om=RS:FindFirstChild("ObservationManager")
local se=om and om:FindFirstChild("ScreenEffects")
if not se then
return nil
end
local ok,mod=pcall(require,se)
if ok and type(mod)=="table" then
IK.module=mod
return mod
end
return nil
end
local function kenActive()
if not cachedGlobal then
local okGlob,glob=pcall(require,RS:FindFirstChild("Global"))
if okGlob and type(glob)=="table" then
cachedGlobal=glob
end
end
local om=cachedGlobal and cachedGlobal.OM or nil
if type(om)=="table" and om.active==true then
return true
end
return LocalPlayer:GetAttribute("KenActive")==true
end
local function clearScreen()
pcall(function()
if not blurRef or blurRef.Parent==nil then
blurRef=Lighting:FindFirstChild("Blur")
end
if blurRef and blurRef:IsA("BlurEffect")then
blurRef.Size=0
blurRef.Enabled=false
end
if not corrRef or corrRef.Parent==nil then
corrRef=Lighting:FindFirstChild("ColorCorrection")
end
if corrRef and corrRef:IsA("ColorCorrectionEffect")then
corrRef.TintColor=WHITE
corrRef.Enabled=false
end
end)
end
local function applyOriginal(active)
if type(IK.original)~="function" then
return
end
local ch=LocalPlayer.Character
local hasUpgrade=false
if ch then
local okTag,tag=pcall(function()
return ch:HasTag("KenUpgrade")
end)
hasUpgrade=okTag and tag==true
end
pcall(IK.original,active==true,hasUpgrade,true)
end
local KEN_RING_ID="989615068"
local function getOM()
if not cachedGlobal then
local okGlob,glob=pcall(require,RS:FindFirstChild("Global"))
if okGlob and type(glob)=="table" then
cachedGlobal=glob
end
end
local om=cachedGlobal and cachedGlobal.OM or nil
if type(om)=="table" then
return om
end
return nil
end
local function stripRings()
local pg=LocalPlayer:FindFirstChild("PlayerGui")
local main=pg and pg:FindFirstChild("Main")
if not main then
return 0
end
local removed=0
for _,c in ipairs(main:GetChildren())do
if c:IsA("ImageLabel")then
local ok,img=pcall(function()
return tostring(c.Image)
end)
if ok and type(img)=="string" and string.find(img,KEN_RING_ID,1,true)then
c:Destroy()
removed=removed+1
end
end
end
if removed>0 then
IK.ringsRemoved=(IK.ringsRemoved or 0)+removed
end
return removed
end
local function restoreOMPatch()
local om=IK.om
if om then
if IK.wrapActivate and rawget(om,"activate")==IK.wrapActivate then
pcall(function()
om.activate=nil
end)
end
if IK.wrapDeactivate and rawget(om,"deactivate")==IK.wrapDeactivate then
pcall(function()
om.deactivate=nil
end)
end
end
IK.ringPatched=false
end
local function patchOM()
if State.kenInvisible~=true then
restoreOMPatch()
return false
end
local om=getOM()
if not om then
return false
end
if IK.om~=om then
restoreOMPatch()
IK.om=om
end
if not IK.ringPatched or rawget(om,"activate")~=IK.wrapActivate then
local origA=rawget(om,"activate")or om.activate
local origD=rawget(om,"deactivate")or om.deactivate
if type(origA)~="function" or type(origD)~="function" then
return false
end
IK.origActivate=origA
IK.origDeactivate=origD
if type(IK.wrapActivate)~="function" then
IK.wrapActivate=function(self,...)
local res=origA(self,...)
if State.kenInvisible==true then
pcall(stripRings)
end
return res
end
IK.wrapDeactivate=function(self,...)
local res=origD(self,...)
if State.kenInvisible==true then
pcall(stripRings)
end
return res
end
end
om.activate=IK.wrapActivate
om.deactivate=IK.wrapDeactivate
IK.ringPatched=true
end
pcall(stripRings)
return true
end
function IK.sync()
local mod=getModule()
if not mod then
IK.lastError="ScreenEffects not found"
return false
end
if type(IK.original)~="function" then
IK.original=mod.setActive
end
if type(IK.noop)~="function" then
IK.noop=function()end
end
if State.kenInvisible==true then
if mod.setActive~=IK.noop then
if type(IK.original)=="function" then
pcall(IK.original,false,false,true)
end
mod.setActive=IK.noop
IK.suppressed=IK.suppressed+1
end
pcall(patchOM)
IK.enabled=true
IK.lastError=nil
return true
end
if mod.setActive==IK.noop or IK.enabled then
if type(IK.original)=="function" then
mod.setActive=IK.original
end
IK.enabled=false
restoreOMPatch()
if kenActive()then
applyOriginal(true)
else
clearScreen()
end
end
IK.lastError=nil
return true
end
function IK.restore()
restoreOMPatch()
local mod=IK.module
if mod and type(IK.original)=="function" then
pcall(function()
mod.setActive=IK.original
end)
end
IK.enabled=false
end
function IK.update()
if State.kenInvisible~=true then
return
end
if not IK.enabled then
pcall(IK.sync)
end
local now=os.clock()
if now<nextCheck then
return
end
nextCheck=now+0.2
if not patchOM()then
return
end
if not kenActive()then
return
end
if not blurRef or blurRef.Parent==nil then
blurRef=Lighting:FindFirstChild("Blur")
end
if blurRef and blurRef:IsA("BlurEffect")and(blurRef.Enabled or blurRef.Size~=0)then
blurRef.Size=0
blurRef.Enabled=false
end
if not corrRef or corrRef.Parent==nil then
corrRef=Lighting:FindFirstChild("ColorCorrection")
end
if corrRef and corrRef:IsA("ColorCorrectionEffect")and(corrRef.Enabled or corrRef.TintColor~=WHITE)then
corrRef.TintColor=WHITE
corrRef.Enabled=false
end
end
function IK.getState()
return{
enabled=State.kenInvisible==true,
applied=IK.enabled,
suppressed=IK.suppressed,
ringPatched=IK.ringPatched==true,
ringsRemoved=IK.ringsRemoved or 0,
lastError=IK.lastError,
}
end
end
local function predictedAimPosition(entry)
local pos=Targeting.getAimPosition(entry,State.aimHitPart or "Closest")
if not pos then
return nil
end
if State.smartAim then
return Lock.Smart.predict(entry,pos)
end
local seconds=State.aimPrediction or 0
local root=entry.root
if seconds>0 and root then
local vel=root.AssemblyLinearVelocity
if vel and vel.Magnitude>0.5 then
if vel.Magnitude>400 then
vel=vel.Unit*400
end
pos=pos+vel*seconds
end
end
return pos
end
local function hasLineOfSight(camera,entry,aimPos)
local origin=camera.CFrame.Position
local dir=aimPos - origin
if dir.Magnitude<1 then
return true
end
local params=Lock._losParams
if not params then
params=RaycastParams.new()
params.FilterType=Enum.RaycastFilterType.Exclude
params.IgnoreWater=true
Lock._losParams=params
end
local ignore=Lock._losIgnore
if not ignore then
ignore={}
Lock._losIgnore=ignore
end
ignore[1]=camera
local n=1
local localChar=LocalPlayer.Character
if localChar then
n=n+1
ignore[n]=localChar
end
if entry.character then
n=n+1
ignore[n]=entry.character
end
for i=n+1,#ignore do
ignore[i]=nil
end
params.FilterDescendantsInstances=ignore
local pos=origin
local remaining=dir
for _=1,4 do
local result=workspace:Raycast(pos,remaining,params)
if not result then
return true
end
local part=result.Instance
if part and part:IsA("BasePart")and part.Transparency>=1 then
pos=result.Position+remaining.Unit*0.5
remaining=aimPos - pos
if remaining.Magnitude<0.5 then
return true
end
else
return false
end
end
return true
end
local function lockMenuOpen()
return menuIsOpen()
end
local function evaluateLockEntry(camera,entry,origin,cursor,ignoreFov)
if not entry or not entry.character or not entry.humanoid then
return nil,"no target"
end
if entry.humanoid.Health<=0 then
return nil,"target dead"
end
if State.aimTeamCheck and entry.player and sameTeam(entry.player)then
return nil,"teammate"
end
if State.aimPvpOnly~=false and entry.player and Targeting.isPvpExcluded(entry.player)then
return nil,"target pvp off"
end
local root=entry.root
if not root then
return nil,"no target"
end
if(root.Position - origin).Magnitude>math.clamp(tonumber(State.aimMaxDistance)or 5000,50,5000)then
return nil,"out of range"
end
local aimPos=predictedAimPosition(entry)
if not aimPos then
return nil,"no target"
end
local sp=camera:WorldToViewportPoint(aimPos)
local fov360=fov360Mode()
if sp.Z<=0.1 and not fov360 then
return nil,"behind camera"
end
local screenPos=Vector2.new(sp.X,sp.Y)
local fovDist
if fov360 then
fovDist=angleScoreTo(camera,cursor,aimPos)
else
fovDist=(screenPos - cursor).Magnitude
if not ignoreFov and fovDist>State.aimFov then
return nil,"outside FOV"
end
end
if State.aimVisibleOnly and not hasLineOfSight(camera,entry,aimPos)then
return nil,"behind cover"
end
return{
entry=entry,
aimPos=aimPos,
screenPos=screenPos,
fovDist=fovDist,
inFront=sp.Z>0.1,
fov360=fov360,
},nil
end
local silentTarget=nil
local silentPickMissed=false
local function silentPickScore(candidate,origin,mode)
if mode=="Nearest to player" then
local root=candidate.entry and candidate.entry.root
if root then
return(root.Position - origin).Magnitude
end
end
return candidate.fovDist
end
local function findSilentPick(camera,origin,cursor,mode)
local best,bestScore
for _,entry in ipairs(Targeting.getCandidates())do
local candidate=evaluateLockEntry(camera,entry,origin,cursor,false)
if candidate then
local score=silentPickScore(candidate,origin,mode)
if not best or score<bestScore then
best=candidate
bestScore=score
end
end
end
return best,bestScore
end
function Lock.getSilentTarget()
return silentTarget
end
function Lock.getSilentTargetPart()
local entry=resolveSilentEntry()
if not entry or not entry.character then
return nil
end
if not entry.character.Parent then
return nil
end
local partName=State.aimHitPart or "Closest"
if partName=="Closest" then
local camera=workspace.CurrentCamera
local cursor=camera and cursorScreenPos(camera)
local best,bestScore
for _,name in ipairs(Targeting._aimPartNames)do
local part=entry.character:FindFirstChild(name)
if part and part:IsA("BasePart")then
local score=0
if camera and cursor then
local point=camera:WorldToViewportPoint(part.Position)
if point.Z<=0.1 then
score=math.huge
else
score=(Vector2.new(point.X,point.Y)-cursor).Magnitude
end
end
if not best or score<bestScore then
best=part
bestScore=score
end
end
end
return best or entry.root
end
local part=entry.character:FindFirstChild(partName)
if part and part:IsA("BasePart")then
return part
end
return entry.root
end
Lock.lastSelectPlayer=nil
Lock.selectTargetOff=false
function Lock.clearSilentTarget()
silentTarget=nil
silentPickMissed=false
Lock.lastSelectPlayer=nil
Lock.selectTargetOff=false
Lock.silentManualHold=nil
end
local function resolveSilentEntry()
local target=silentTarget
if not target or typeof(target)~="Instance" then
silentTarget=nil
return nil
end
if target:IsA("Player")then
if target.Parent==nil then
silentTarget=nil
return nil
end
return Targeting.getPlayerEntry(target)
end
if target:IsA("Model")then
if target.Parent==nil then
silentTarget=nil
return nil
end
if not Targeting.isHostileNpc(target)then
return nil
end
return Targeting.makeNpcEntry(target,currentOrigin())
end
silentTarget=nil
return nil
end
local function silentPickRef(pick)
local entry=pick and pick.entry
return entry and(entry.ref or entry.player)or nil
end
function Lock.silentAutoSwitchEnabled()
if State.aimMode~="Silent Aim" or State.aimEnabled~=true then
return false
end
if Targeting.isMobileMode()then
return State.silentAutoSwitchMobile==true
end
return State.silentAutoSwitchPC==true
end
local function updateSilentPick()
if not State.aimEnabled or State.aimMode~="Silent Aim" then
return
end
if Lock.selectTargetOff then
return
end
local autoSwitch=Lock.silentAutoSwitchEnabled()
local autoLatch=State.aimActivation=="Always" and not silentTarget
if not autoSwitch and not autoLatch then
return
end
local camera=workspace.CurrentCamera
if not camera then
return
end
local origin=currentOrigin()
local cursor=cursorScreenPos(camera)
local mode=State.silentAutoSwitchMode or "Nearest to view"
local pick,pickScore=findSilentPick(camera,origin,cursor,autoSwitch and mode or nil)
local ref=pick and silentPickRef(pick)
if not ref then
return
end
if autoLatch then
silentTarget=ref
silentPickMissed=false
return
end
if not autoSwitch then
return
end
if not silentTarget then
silentTarget=ref
silentPickMissed=false
return
end
if ref==silentTarget then
if Lock.silentManualHold==ref then
Lock.silentManualHold=nil
end
return
end
local hold=Lock.silentManualHold
if hold then
local holdEntry=Targeting.getEntryByRef(hold)
if holdEntry then
local holdCandidate=evaluateLockEntry(camera,holdEntry,origin,cursor,false)
if holdCandidate then
return
end
end
Lock.silentManualHold=nil
end
local current=nil
local currentEntry=Targeting.getEntryByRef(silentTarget)
if currentEntry then
current=evaluateLockEntry(camera,currentEntry,origin,cursor,false)
end
local switch=false
if not current then
switch=true
else
local margin=(mode=="Nearest to player")and 2 or 12
switch=(pickScore+margin)<silentPickScore(current,origin,mode)
end
if switch then
silentTarget=ref
silentPickMissed=false
end
end
function Lock.toggleTarget()
if not State.aimEnabled or State.aimMode~="Silent Aim" then
return nil
end
if silentTarget then
Lock.lastSelectPlayer=silentTarget
silentTarget=nil
silentPickMissed=false
Lock.selectTargetOff=true
Lock.silentManualHold=nil
Lock.reason="target off"
return nil
end
local camera=workspace.CurrentCamera
if not camera then
return nil
end
local pick=findSilentPick(camera,currentOrigin(),cursorScreenPos(camera))
local entry=pick and pick.entry
if not entry then
silentPickMissed=true
return nil
end
local ref=entry.ref or entry.player
Lock.lastSelectPlayer=ref
Lock.selectTargetOff=false
silentTarget=ref
silentPickMissed=false
Lock.silentManualHold=ref
Lock.reason=nil
return entry
end
function Lock.cycleTarget()
if State.aimMode=="Silent Aim" then
return Lock.toggleTarget()
end
if not State.aimEnabled then
return nil
end
local camera=workspace.CurrentCamera
if not camera then
return nil
end
local origin=currentOrigin()
local cursor=cursorScreenPos(camera)
local picks={}
for _,entry in ipairs(Targeting.getCandidates())do
local candidate=evaluateLockEntry(camera,entry,origin,cursor,false)
if candidate then
picks[#picks+1]=candidate
end
end
if#picks==0 then
return nil
end
table.sort(picks,function(a,b)
return a.fovDist<b.fovDist
end)
local currentRef=currentTarget and(currentTarget.ref or currentTarget.player)or nil
local idx=0
if currentRef then
for i=1,#picks do
if(picks[i].entry.ref or picks[i].entry.player)==currentRef then
idx=i
break
end
end
end
local chosen=picks[(idx%#picks)+1]
local entry=chosen and chosen.entry
if not entry then
return nil
end
currentTarget=entry
Targeting.setManualTarget(entry.ref or entry.player)
Lock.reason=nil
return entry
end
function Lock.selectNextTarget()
if not State.aimEnabled then
return nil
end
local camera=workspace.CurrentCamera
if not camera then
return nil
end
local origin=currentOrigin()
local cursor=cursorScreenPos(camera)
local picks={}
for _,entry in ipairs(Targeting.getCandidates())do
local candidate=evaluateLockEntry(camera,entry,origin,cursor,false)
if candidate then
picks[#picks+1]=candidate
end
end
if#picks==0 then
Lock.reason=fov360Mode()and "no target in range" or "no target in FOV"
return nil
end
table.sort(picks,function(a,b)
return a.fovDist<b.fovDist
end)
if State.aimMode=="Silent Aim" then
local idx=0
if silentTarget then
for i=1,#picks do
if(picks[i].entry.ref or picks[i].entry.player)==silentTarget then
idx=i
break
end
end
end
local chosen=picks[(idx%#picks)+1]
local entry=chosen and chosen.entry
if not entry then
return nil
end
local ref=entry.ref or entry.player
Lock.lastSelectPlayer=ref
Lock.selectTargetOff=false
silentTarget=ref
silentPickMissed=false
Lock.silentManualHold=ref
Lock.reason=nil
return entry
end
local currentRef=currentTarget and(currentTarget.ref or currentTarget.player)or nil
local idx=0
if currentRef then
for i=1,#picks do
if(picks[i].entry.ref or picks[i].entry.player)==currentRef then
idx=i
break
end
end
end
local chosen=picks[(idx%#picks)+1]
local entry=chosen and chosen.entry
if not entry then
return nil
end
currentTarget=entry
Targeting.setManualTarget(entry.ref or entry.player)
Lock.reason=nil
return entry
end
function Lock.idle(reason)
Lock.reason=reason
return nil
end
Lock._silentAimOut={latched=true}
function Lock.computeAim()
local idle=Lock.idle
local gunHeld=State.gunM1Aimbot==true and Lock.holdingGun~=nil and Lock.holdingGun()or false
if not State.aimEnabled and not gunHeld then
return idle("off")
end
if State.aimPvpOnly~=false then
if Lock._pvpFrame~=frameId then
Lock._pvpFrame=frameId
local okZ,safe,off=pcall(function()
return LocalPlayer:GetAttribute("InSafeZone")==true,LocalPlayer:GetAttribute("PvpDisabled")==true
end)
Lock._pvpSafe=okZ and safe==true
Lock._pvpOff=okZ and off==true
end
if Lock._pvpSafe then
return idle("safe zone")
end
if Lock._pvpOff then
return idle("pvp off")
end
end
if Lock.MoveFilter and Lock.MoveFilter.blockedNow()then
return idle("move blacklisted")
end
local camera=workspace.CurrentCamera
if not camera then
return idle("no camera")
end
local mode=State.aimMode
local origin=currentOrigin()
if mode=="Silent Aim" then
if not silentTarget and not Lock.selectTargetOff and(gunHeld or Targeting.isMobileMode()or Targeting.isTouchHardware())then
local pick=findSilentPick(camera,origin,cursorScreenPos(camera))
local ref=pick and silentPickRef(pick)
if ref then
silentTarget=ref
silentPickMissed=false
end
end
if silentTarget then
local entry=resolveSilentEntry()
if entry then
if entry.humanoid.Health<=0 then
silentTarget=nil
silentPickMissed=false
return idle("rmb pick")
end
if silentTarget:IsA("Player")and State.aimTeamCheck and sameTeam(silentTarget)then
return idle("teammate")
end
if State.aimPvpOnly~=false and entry.player and Targeting.isPvpExcluded(entry.player)then
return idle("target pvp off")
end
local aimPos=predictedAimPosition(entry)
if not aimPos then
return idle("no target")
end
if State.aimVisibleOnly and not hasLineOfSight(camera,entry,aimPos)then
return idle("behind cover")
end
local sp=camera:WorldToViewportPoint(aimPos)
Lock.reason=nil
local out=Lock._silentAimOut
out.entry=entry
out.aimPos=aimPos
out.screenPos=Vector2.new(sp.X,sp.Y)
out.inFront=sp.Z>0.1
return out
end
if silentTarget and silentTarget:IsA("Player")and not silentTarget.Character then
return idle("target unavailable")
end
silentTarget=nil
end
if Lock.selectTargetOff then
return idle("target off")
end
return idle(silentPickMissed and(fov360Mode()and "no target in range" or "no target in FOV")or "rmb pick")
end
if mode=="Mouse Lock" and lockMenuOpen()then
return idle("menu open")
end
local gunAim=gunHeld
if not lockActivationHeld()and not gunAim then
return idle("hold RMB")
end
local cursor=cursorScreenPos(camera)
local reasons=Lock._reasons
if reasons then
for key in pairs(reasons)do
reasons[key]=nil
end
else
reasons={}
Lock._reasons=reasons
end
local primaryReason
if currentTarget then
local primary,reason=evaluateLockEntry(camera,currentTarget,origin,cursor)
if primary then
Lock.reason=nil
return primary
end
primaryReason=reason
end
if primaryReason then
reasons[primaryReason]=true
end
local sawCandidate=currentTarget~=nil
local best
for _,entry in ipairs(Targeting.getCandidates())do
sawCandidate=true
local candidate,reason=evaluateLockEntry(camera,entry,origin,cursor)
if candidate then
if not best or candidate.fovDist<best.fovDist then
best=candidate
end
elseif reason then
reasons[reason]=true
end
end
if best then
Lock.reason=nil
return best
end
if not sawCandidate then
return idle("no target")
end
for _,key in ipairs({"behind cover","outside FOV","behind camera","out of range","target dead","teammate"})do
if reasons[key]then
return idle(key)
end
end
return idle("no target")
end
local lockHitCFrame=nil
local lockHitFrame= -1
function Lock.holdingGun()
local ch=LocalPlayer.Character
if not ch then
return false
end
local tool=ch:FindFirstChildOfClass("Tool")
if not tool then
return false
end
local okTip,tip=pcall(function()
return tool.ToolTip
end)
if okTip and type(tip)=="string" and(tip=="Gun" or string.find(tip,"Gun",1,true)~=nil)then
return true
end
local okW,wt=pcall(function()
return tool:GetAttribute("WeaponType")
end)
return okW and type(wt)=="string" and(wt=="Gun" or string.find(wt,"Gun",1,true)~=nil)
end
function Lock.getSilentHit()
if Lock.MoveFilter and Lock.MoveFilter.blockedNow()then
return nil
end
local bbh=Lock.BuddyBuff
if bbh and bbh.hitOverride and bbh.hitExpire and os.clock()<bbh.hitExpire then
return bbh.hitOverride
end
if lockHitFrame==frameId then
return lockHitCFrame
end
if not State.aimEnabled and not(State.gunM1Aimbot==true and Lock.holdingGun())then
return nil
end
local mode=State.aimMode
if mode~="Silent Aim" and mode~="Camera Lock" and not(State.gunM1Aimbot==true and Lock.holdingGun())then
return nil
end
local aim=Lock.computeAim()
lockHitCFrame=aim and CFrame.new(aim.aimPos)or nil
lockHitFrame=frameId
return lockHitCFrame
end
local mouseLockPrevX,mouseLockPrevY=0,0
function Lock._moveMouseRel(sx,sy)
mousemoverel(sx,sy)
end
local function updateLock(dt)
if not lockGameMousePatched then
local nowR=os.clock()
if nowR>=(Lock._mouseRetryAt or 0)then
Lock._mouseRetryAt=nowR+1
pcall(Lock.installMouseHook)
end
end
if State.aimMode=="Silent Aim" then
updateSilentPick()
end
local aim=Lock.computeAim()
local hitMode=State.aimMode=="Silent Aim" or State.aimMode=="Camera Lock"
or(State.gunM1Aimbot==true and Lock.holdingGun())
if not aim then
lockState.active=false
lockState.entry=nil
lockState.aimPos=nil
lockState.screenPos=nil
lockState.mode=State.aimMode
lockState.reason=Lock.reason
lockState.inFront=false
mouseLockPrevX,mouseLockPrevY=0,0
lockHitCFrame=nil
lockHitFrame=frameId
if Lock._mouseRawMode and lockGameMouseTable then
pcall(rawset,lockGameMouseTable,"Hit",nil)
end
return
end
lockState.active=true
lockState.entry=aim.entry
lockState.aimPos=aim.aimPos
lockState.screenPos=aim.screenPos
lockState.mode=State.aimMode
lockState.reason=nil
lockState.inFront=aim.inFront~=false
lockHitCFrame=hitMode and CFrame.new(aim.aimPos)or nil
lockHitFrame=frameId
if Lock._mouseRawMode and lockGameMouseTable and lockHitCFrame then
pcall(rawset,lockGameMouseTable,"Hit",lockHitCFrame)
end
local mode=State.aimMode
local alpha=lockSmoothAlpha(dt)
if mode=="Camera Lock" then
local camera=workspace.CurrentCamera
if camera then
local camPos=camera.CFrame.Position
local toTarget=aim.aimPos - camPos
if toTarget.Magnitude>0.75 then
local look=CFrame.lookAt(camPos,aim.aimPos)
camera.CFrame=camera.CFrame:Lerp(look,alpha)
end
end
elseif mode=="Mouse Lock" and lockMouse then
local dx=aim.screenPos.X - lockMouse.X
local dy=aim.screenPos.Y - lockMouse.Y
local err=math.sqrt(dx*dx+dy*dy)
if err>2 then
local gain=math.clamp(0.18+alpha*0.45,0.15,0.6)
if mouseLockPrevX*dx<0 then
gain=gain*0.45
end
if mouseLockPrevY*dy<0 then
gain=gain*0.45
end
local sx,sy=dx*gain,dy*gain
local mag=math.sqrt(sx*sx+sy*sy)
if mag>60 then
sx=sx/mag*60
sy=sy/mag*60
end
if math.abs(sx)+math.abs(sy)>=0.5 and type(mousemoverel)=="function" then
local ok,err2=pcall(Lock._moveMouseRel,sx,sy)
if not ok then
lockLastError=tostring(err2)
end
end
mouseLockPrevX,mouseLockPrevY=dx,dy
else
mouseLockPrevX,mouseLockPrevY=0,0
end
else
mouseLockPrevX,mouseLockPrevY=0,0
end
end
function Lock.isActive()
return lockState.active
end
function Lock.getState()
return lockState
end
function Lock.lastError()
return lockLastError or lockHookError
end
Lock.Follow={
state={enabled=false,active=false,vel=Vector3.zero,yVel=0,target=nil,distance=0,speed=0,reason="off",error=nil,lastLabel=nil,noclipSaved=nil,noclipChar=nil},
}
Lock.Elevation={
state={enabled=false,engaged=false,rising=false,returning=false,baseY=0,offset=0,phase="idle",pct=0,char=nil,reason="off",error=nil,lastLabel=nil},
}
function Lock.getSelectedEntry()
if State.aimEnabled then
if State.aimMode=="Silent Aim" then
local entry=resolveSilentEntry()
if entry and entry.humanoid and entry.humanoid.Health>0 and entry.root then
return entry
end
else
local entry=lockState.entry
if entry and entry.humanoid and entry.humanoid.Health>0 and entry.root then
return entry
end
end
end
local ref=Targeting._manualPlayer
if not ref and currentTarget then
ref=currentTarget.ref or currentTarget.player
end
if ref then
local entry=Targeting.getEntryByRef(ref)
if entry then
return entry
end
end
return nil
end
Lock.FlashStep={
hooked=false,
armed=false,
casts=0,
redirects=0,
skipped=0,
lastFrom=nil,
lastTo=nil,
lastOrigTo=nil,
lastApplied=nil,
lastTarget=nil,
lastError=nil,
pending=nil,
combos=0,
lastComboKey=nil,
rangeCasts=0,
proxied=false,
proxyChar=nil,
handleFn=nil,
lastComboAt=0,
currentHandle=nil,
currentHandleChar=nil,
handleSource=nil,
upMode=nil,
finderUsed=nil,
BASE_RANGE=350,
buttonCasts=0,
buttonError=nil,
forceAimUntil=0,
hitError=nil,
rangeRaisedTo=nil,
rangeRaises=0,
gateOk=nil,
gateUsed=nil,
comboMethod=nil,
comboError=nil,
comboBusy=false,
comboToken=0,
comboSkip=nil,
comboTarget=nil,
comboSwitched=false,
candCount=nil,
srcSample=nil,
infiniteSoruBusy=false,
infiniteSoruLastAttempt=0,
infiniteSoruNextTryAt=0,
infiniteSoruAttempts=0,
infiniteSoruStatus="off",
infiniteSoruLabel=nil,
}
do
local FS=Lock.FlashStep
local function rangeLimit()
return FS.BASE_RANGE
end
FS.getRangeLimit=rangeLimit

-- Smart follow-up: wait until Soru has actually moved the character onto the
-- selected target, equip the requested weapon class, then tap the configured
-- skill key. This is intentionally event-driven rather than firing immediately
-- after the Soru handler returns (the movement often finishes a few frames later).
local COMBO_ALLOWED_KEYS={Z=true,X=true,C=true,V=true,F=true,G=true}
local function comboFinish(reason)
FS.comboBusy=false
FS.comboSkip=reason
end
local function comboToolMatches(tool,kind)
if not tool or not tool:IsA("Tool") then
return false
end
local values={}
local okTip,tip=pcall(function() return tool.ToolTip end)
if okTip then values[#values+1]=tip end
for _,attribute in ipairs({"WeaponType","ToolType","Category","Type"})do
local ok,value=pcall(function() return tool:GetAttribute(attribute) end)
if ok then values[#values+1]=value end
end
values[#values+1]=tool.Name
for _,value in ipairs(values)do
local label=string.lower(tostring(value or ""))
if kind=="Melee" then
if label:find("melee",1,true) or label:find("combat",1,true)
or label:find("kung fu",1,true) or label:find("fighting style",1,true)
or label:find("karate",1,true) or label:find("claw",1,true) then
return true
end
elseif kind=="Fruit" then
if label:find("fruit",1,true) then return true end
elseif kind=="Sword" then
if label:find("sword",1,true) then return true end
elseif kind=="Gun" then
if label:find("gun",1,true) or label:find("musket",1,true)
or label:find("rifle",1,true) or label:find("flintlock",1,true)
or label:find("cannon",1,true) then
return true
end
end
end
return false
end
local function comboFindTool(kind,character)
local held=character and character:FindFirstChildOfClass("Tool")
if kind=="Held weapon" then
return held
end
local backpack=LocalPlayer:FindFirstChild("Backpack")
local containers={character,backpack}
for _,container in ipairs(containers)do
if container then
for _,child in ipairs(container:GetChildren())do
if child:IsA("Tool") and comboToolMatches(child,kind)then
return child
end
end
end
end
return nil
end
local function comboTapKey(keyName)
local keyCode=Enum.KeyCode[keyName]
if not keyCode then
return false,"invalid skill key: " .. tostring(keyName)
end
local firstError=nil
local okVim,vim=pcall(function()
return game:GetService("VirtualInputManager")
end)
if okVim and vim then
local downOk,downErr=pcall(function()
vim:SendKeyEvent(true,keyCode,false,game)
end)
if downOk then
 task.wait(0.01)
 local upOk,upErr=pcall(function()
  vim:SendKeyEvent(false,keyCode,false,game)
 end)
 if upOk then
  return true,"VirtualInputManager"
 end
 pcall(function() vim:SendKeyEvent(false,keyCode,false,game) end)
 firstError="VirtualInputManager key-up failed: " .. tostring(upErr)
else
 firstError="VirtualInputManager key-down failed: " .. tostring(downErr)
end
else
 firstError="VirtualInputManager unavailable: " .. tostring(vim)
end

-- A number of executors expose keypress/keyrelease instead of a usable VIM.
local env=_G
pcall(function()
 if type(getgenv)=="function" then
  local candidate=getgenv()
  if type(candidate)=="table" then env=candidate end
 end
end)
local press=type(env) == "table" and env.keypress or nil
local release=type(env) == "table" and env.keyrelease or nil
if type(press)~="function" then press=rawget(_G,"keypress") end
if type(release)~="function" then release=rawget(_G,"keyrelease") end
if type(press)=="function" and type(release)=="function" then
 local downOk,downErr=pcall(press,keyCode.Value)
 if downOk then
  task.wait(0.01)
  local upOk,upErr=pcall(release,keyCode.Value)
  if upOk then return true,"keypress/keyrelease" end
  pcall(release,keyCode.Value)
  return false,"keyrelease failed: " .. tostring(upErr)
 end
 return false,"keypress failed: " .. tostring(downErr)
end
return false,firstError .. "; executor keypress/keyrelease unavailable"
end
function FS.queueCombo(entry,source,originPosition,targetStartPosition)
if State.flashStepCombo~=true then
return false
end
if FS.comboBusy then
FS.comboSkip="already waiting"
return false
end
local now=os.clock()
if (FS.lastComboAt or 0)>0 and now-FS.lastComboAt<0.20 then
FS.comboSkip="debounced"
return false
end
local character=LocalPlayer.Character
local root=character and character:FindFirstChild("HumanoidRootPart")
local targetRoot=entry and entry.root
if not(root and targetRoot and entry.humanoid and entry.humanoid.Health>0)then
FS.comboSkip="no live target"
return false
end
local origin=typeof(originPosition)=="Vector3" and originPosition or root.Position
local targetOrigin=typeof(targetStartPosition)=="Vector3" and targetStartPosition or targetRoot.Position
local initialDistance=(origin-targetOrigin).Magnitude
local aimPosition=Targeting.getAimPosition(entry)or targetRoot.Position
local targetModel=entry.character or targetRoot.Parent
local token=(FS.comboToken or 0)+1
FS.comboToken=token
FS.comboBusy=true
FS.comboTarget=entry.displayName or(entry.player and entry.player.DisplayName)or entry.name or "target"
FS.comboMethod="waiting for landing"
FS.comboSource=source or "Soru"
FS.comboError=nil
FS.comboSkip="waiting for landing"
FS.comboSwitched=false
FS.lastComboAt=now

task.spawn(function()
local workerOk,workerErr=xpcall(function()
local monitorStarted=os.clock()
local deadline=monitorStarted+2.8
local landed=false
while os.clock()<deadline do
if token~=FS.comboToken then return end
if State.flashStepCombo~=true then
comboFinish("disabled while waiting")
return
end
if LocalPlayer.Character~=character then
comboFinish("character changed")
return
end
local currentRoot=character:FindFirstChild("HumanoidRootPart")
local currentTargetRoot=entry.root
if not(currentTargetRoot and currentTargetRoot.Parent)and targetModel then
currentTargetRoot=targetModel:FindFirstChild("HumanoidRootPart")
end
if not(currentRoot and currentTargetRoot and entry.humanoid and entry.humanoid.Health>0)then
comboFinish("target lost")
return
end
local moved=(currentRoot.Position-origin).Magnitude>=2.5
local distance=(currentRoot.Position-currentTargetRoot.Position).Magnitude
local aimDistance=(currentRoot.Position-aimPosition).Magnitude
local closeEnough=distance<=18 or aimDistance<=14
local meaningfulProgress=(initialDistance-distance)>=math.max(6,initialDistance*0.25) and distance<=24
-- Some clients process InputBegan after the instantaneous Soru teleport. In
-- that case the captured origin is already near the enemy, so accept that
-- verified close landing after a short grace period too.
local alreadyNearTarget=initialDistance<=14 and distance<=18
if (moved and(closeEnough or meaningfulProgress)) or alreadyNearTarget then
landed=true
break
end
task.wait(0.01)
end
if token~=FS.comboToken then return end
if not landed then
comboFinish("landing not detected")
return
end
-- Fire on the first confirmed landing sample; no extra post-landing delay.
if token~=FS.comboToken then return end
if LocalPlayer.Character~=character then
comboFinish("character changed")
return
end
if not(entry.humanoid and entry.humanoid.Health>0)then
comboFinish("target lost before skill")
return
end
local kind=tostring(State.flashStepComboKind or "Melee")
if kind~="Melee" and kind~="Fruit" and kind~="Sword" and kind~="Gun" and kind~="Held weapon" then
comboFinish("invalid weapon type")
return
end
local tool=comboFindTool(kind,character)
if not tool then
comboFinish("no " .. kind .. " tool in character / Backpack")
return
end
local humanoid=character:FindFirstChildOfClass("Humanoid")
if not humanoid then
comboFinish("humanoid missing")
return
end
local previousTool=character:FindFirstChildOfClass("Tool")
if tool.Parent~=character then
local equipOk,equipErr=pcall(function()
humanoid:EquipTool(tool)
end)
if not equipOk then
FS.comboError=tostring(equipErr)
comboFinish("equip failed")
return
end
local equipDeadline=os.clock()+0.35
while tool.Parent~=character and os.clock()<equipDeadline do
if token~=FS.comboToken then return end
if LocalPlayer.Character~=character then
comboFinish("character changed while equipping")
return
end
task.wait()
end
if tool.Parent~=character then
comboFinish("weapon did not equip")
return
end
end
FS.comboSwitched=previousTool~=tool
local keyName=string.upper(tostring(State.flashStepComboKey or "Z"))
if not COMBO_ALLOWED_KEYS[keyName]then
comboFinish("invalid skill key")
return
end
FS.comboMethod="VirtualInputManager"
FS.comboSkip="firing " .. keyName
local keyOk,keyErr=comboTapKey(keyName)
if not keyOk then
FS.comboError=tostring(keyErr)
comboFinish("skill input failed")
return
end
FS.combos=(FS.combos or 0)+1
FS.lastComboKey=keyName
FS.comboError=nil
FS.comboSkip=nil
FS.comboBusy=false
end,function(err)
return tostring(err)
end)
if not workerOk then
FS.comboError=tostring(workerErr)
comboFinish("follow-up runtime error")
end
end)
return true
end
FS._proxiedSet={}
FS._knownHandles={}
FS._knownPrimed=false
local installToken=0
local proxyConn=nil
local mouseObj=nil
local mouseIndex=nil
local mouseProxy=nil
local function targetAimPos()
local entry=nil
if os.clock()<(FS.forceAimUntil or 0)and FS.buttonTarget~=nil then
local bt=FS.buttonTarget
if bt.humanoid and bt.humanoid.Health>0 and bt.root then
entry=bt
end
end
if not entry then
entry=Lock.getSelectedEntry()
end
if not entry or not entry.humanoid or entry.humanoid.Health<=0 then
return nil,nil
end
local pos=Targeting.getAimPosition(entry)or(entry.root and entry.root.Position)
if not pos then
return nil,entry
end
return pos,entry
end
local landParams=RaycastParams.new()
landParams.FilterType=Enum.RaycastFilterType.Exclude
landParams.IgnoreWater=true
landParams.RespectCanCollide=true
local landIgnore={}
local function clampLanding(fromPos,toPos,ignoreModel)
local delta=toPos - fromPos
local dist=delta.Magnitude
if dist<1 then
return toPos
end
local dir=delta/dist
local n=0
local localChar=LocalPlayer.Character
if localChar then
n=1
landIgnore[1]=localChar
end
if ignoreModel and ignoreModel~=localChar then
n=n+1
landIgnore[n]=ignoreModel
end
for i=n+1,#landIgnore do
landIgnore[i]=nil
end
landParams.FilterDescendantsInstances=landIgnore
local hit=workspace:Raycast(fromPos,dir*dist,landParams)
if hit and hit.Distance<dist then
local keep=hit.Distance - 2.5
if keep<1 then
return fromPos
end
return fromPos+dir*keep
end
return toPos
end
function FS.rewrite(fromCF,toCF)
if typeof(fromCF)~="CFrame" or typeof(toCF)~="CFrame" then
return nil,"bad cframe"
end
if State.flashStepAim~=true then
return nil,"off"
end
local aimPos,entry=targetAimPos()
if not aimPos then
return nil,"no target"
end
local fromPos=fromCF.Position
local origDist=(toCF.Position - fromPos).Magnitude
if origDist<1 then
return nil,"zero length"
end
local rangeMax=rangeLimit()
local maxDist=math.max(origDist,rangeMax)
local toTarget=aimPos - fromPos
local enemyDist=toTarget.Magnitude
if enemyDist<1 then
return nil,"too close"
end
local dist=math.min(enemyDist,maxDist)
local newPos=clampLanding(fromPos,fromPos+toTarget.Unit*dist,entry.character)
if(newPos - fromPos).Magnitude<1.5 then
return nil,"blocked"
end
FS.lastTarget=entry.displayName or(entry.player and entry.player.DisplayName)or entry.name or "target"
FS.lastTo=newPos
return fromCF - fromCF.Position+newPos,"target"
end
function FS.rangeExtend(fromCF,toCF)
if typeof(fromCF)~="CFrame" or typeof(toCF)~="CFrame" then
return nil,"bad cframe"
end
local rangeMax=rangeLimit()
local fromPos=fromCF.Position
local delta=toCF.Position - fromPos
local origDist=delta.Magnitude
if origDist<1 then
return nil,"zero length"
end
if rangeMax<=origDist+1 then
return nil,"in range"
end
local newPos=clampLanding(fromPos,fromPos+delta.Unit*rangeMax,nil)
if(newPos - fromPos).Magnitude<1.5 then
return nil,"blocked"
end
FS.lastTarget="range"
FS.lastTo=newPos
return fromCF - fromPos+newPos,"range"
end
local function readUpvalues(fn)
if type(debug.getupvalues)=="function" then
local ok,ups=pcall(debug.getupvalues,fn)
if ok and type(ups)=="table" then
FS.upMode="values"
return ups,"values"
end
end
if type(debug.getupvalue)=="function" then
local raw={}
local n=0
for i=1,80 do
local ok,v=pcall(debug.getupvalue,fn,i)
if not ok or v==nil then
break
end
n=i
raw[i]=v
end
if n==0 then
return nil,nil
end
for i=1,n do
if type(raw[i])~="string" then
FS.upMode="values"
return raw,"values"
end
end
FS.upMode="names"
return raw,"names"
end
return nil,nil
end
local function raceRangeGuess()
local guess=200
pcall(function()
local d=LocalPlayer:FindFirstChild("Data")
local race=d and d:FindFirstChild("Race")
if race and race.Value=="Human" and race:FindFirstChild("Evolved")then
guess=350
end
end)
return guess
end
local function computeSpoofHit()
if State.flashStepAim~=true and os.clock()>=(FS.forceAimUntil or 0)then
return nil
end
local ch=LocalPlayer.Character
local root=ch and ch:FindFirstChild("HumanoidRootPart")
if not root then
return nil
end
local fromPos=root.Position
local aimPos,entry=targetAimPos()
FS.casts=FS.casts+1
if not aimPos then
FS.skipped=FS.skipped+1
return nil
end
local toTarget=aimPos - fromPos
if toTarget.Magnitude<1 then
FS.skipped=FS.skipped+1
return nil
end
local lift=Vector3.new(0,root.Size.Y*1.5,0)
local safe=aimPos
local needDist=(safe - fromPos).Magnitude
if needDist<1.5 then
FS.skipped=FS.skipped+1
return nil
end
local proxyPos=safe - lift
local gate=raceRangeGuess()
FS.gateUsed=gate
local castDist=(proxyPos - fromPos).Magnitude
local rangeCheck=State.soruRangeCheck~=false
if rangeCheck and gate>0 and castDist>gate - 0.25 then
FS.skipped=FS.skipped+1
local transformed=false
pcall(function()
local rd=LocalPlayer:FindFirstChild("Data")and LocalPlayer.Data:FindFirstChild("Race")
transformed=rd~=nil and rd.Value=="Skypiea" and ch:FindFirstChild("RaceTransformed")~=nil and ch.RaceTransformed.Value==true
end)
if transformed then
return CFrame.new(fromPos - lift)
end
local dir=proxyPos - fromPos
local far=fromPos+(dir.Magnitude>0.01 and dir.Unit or Vector3.new(0,0,1))*(gate+50)
return CFrame.new(far)
end
if not rangeCheck then
local dir=proxyPos - fromPos
local maxCast=FS.BASE_RANGE - 2
if castDist>maxCast and dir.Magnitude>0.01 then
proxyPos=fromPos+dir.Unit*maxCast
castDist=maxCast
end
safe=proxyPos+lift
if castDist>gate and FS.currentHandle and FS.currentHandleChar==ch and not Targeting.isTouchHardware()then
local fn=FS.currentHandle
local ui=FS._gateIdx
if not ui or FS._gateFn~=fn then
ui=nil
local okU,ups=pcall(readUpvalues,fn)
if okU and type(ups)=="table" then
for i=1,#ups do
local uv=tonumber(ups[i])
if uv and uv>=150 and uv<=400 then
ui=i
break
end
end
end
if ui then
FS._gateIdx=ui
FS._gateFn=fn
end
end
if ui then
pcall(debug.setupvalue,fn,ui,math.min(FS.BASE_RANGE,castDist+2))
end
end
end
local landedPos=safe
local now=os.clock()
FS.lastFrom=fromPos
FS.lastTo=landedPos
FS.lastOrigTo=nil
FS.lastTarget=entry.displayName or(entry.player and entry.player.DisplayName)or entry.name or "target"
FS.redirects=FS.redirects+1
return CFrame.new(proxyPos)
end
local function noteHitCaller()
local handles=FS._proxiedSet
if not handles or next(handles)==nil then
return
end
for lvl=2,14 do
local okF,f=pcall(debug.info,lvl,"f")
if not okF or f==nil then
break
end
if handles[f]then
local okU,up=pcall(debug.info,lvl+1,"f")
if not(okU and up==FS.pressButton)then
if FS.currentHandle~=f then
FS.currentHandle=f
FS.currentHandleChar=LocalPlayer.Character
FS.handleFn=f
FS.handleSource="stack"
end
end
return
end
end
end
do
mouseProxy=setmetatable({},{
__index=function(_,key)
if key=="Hit" then
FS.proxyReads=(FS.proxyReads or 0)+1
pcall(noteHitCaller)
local ok,cf=pcall(computeSpoofHit)
if ok and cf then
return cf
end
if not ok then
FS.hitError=tostring(cf)
end
return mouseObj and mouseObj.Hit or CFrame.new()
end
if mouseObj then
return mouseObj[key]
end
return nil
end,
})
end
local gcSoruHandles=nil
local function collectSoruHandlesFromGC()
if type(getgc)~="function" or type(debug)~="table" or type(debug.info)~="function" then
return{}
end
local ok,list=pcall(getgc,false)
if not ok or type(list)~="table" or#list==0 then
ok,list=pcall(getgc)
end
if not ok or type(list)~="table" or#list==0 then
return{}
end
if Targeting.isTouchHardware()and#list>30000 then
return{}
end
local out={}
for i=1,#list do
local f=list[i]
if type(f)=="function" then
local okS,src=pcall(debug.info,f,"s")
if okS and type(src)=="string" and src:find("Soru",1,true)then
local okN,nm=pcall(debug.info,f,"n")
if okN and nm=="handleAction" then
out[#out+1]={fn=f,src=src}
end
end
end
end
return out
end
local function findSoruHandles(char)
local out={}
if not mouseObj or not char then
return out,false
end
if type(filtergc)=="function" then
local fgOk=false
local fn=nil
for _,wantUp in ipairs({mouseObj,mouseProxy})do
if fn==nil then
local ok,res=pcall(filtergc,"function",{Name="handleAction",Upvalues={wantUp,char}},true)
if ok then
fgOk=true
if type(res)=="function" then
fn=res
end
end
end
end
if fgOk then
if fn~=nil then
local okI,src=pcall(debug.info,fn,"s")
if okI and tostring(src):find("Soru",1,true)then
out[#out+1]=fn
FS.finderUsed="filtergc"
FS.candCount=1
FS.srcSample=tostring(src)
FS._fgMiss=0
return out,true
end
end
FS.candCount=0
FS._fgMiss=(FS._fgMiss or 0)+1
if FS._fgMiss<12 then
return out,false
end
end
end
local scanNow=os.clock()
if scanNow - (FS._gcScanAt or -100)<3 then
return out,false
end
if(FS._gcScans or 0)>=4 then
return out,false
end
FS._gcScanAt=scanNow
FS._gcScans=(FS._gcScans or 0)+1
if gcSoruHandles==nil or#gcSoruHandles==0 then
gcSoruHandles=collectSoruHandlesFromGC()
FS.finderUsed="getgc"
end
local cname=(type(char.Name)=="string")and char.Name or ""
local ourScript=nil
pcall(function()
ourScript=char:FindFirstChild("Soru")
end)
local function filterMine()
local mine,mineStr={},{}
if ourScript and type(getfenv)=="function" then
for i=1,#gcSoruHandles do
local e=gcSoruHandles[i]
local okE,env=pcall(getfenv,e.fn)
if okE and type(env)=="table" and env.script==ourScript then
mine[#mine+1]=e.fn
mineStr[#mineStr+1]=e.src
end
end
if#mine>0 then
return mine,mineStr
end
end
if cname~="" then
local tag="." .. cname .. ".Soru"
local tag2="/" .. cname .. "/Soru"
for i=1,#gcSoruHandles do
local e=gcSoruHandles[i]
local s=type(e.src)=="string" and e.src:gsub("\\","/")or ""
if s:find(tag,1,true)or s:find(tag2,1,true)then
mine[#mine+1]=e.fn
mineStr[#mineStr+1]=e.src
end
end
end
return mine,mineStr
end
local pickFn,pickStr=filterMine()
if#pickFn==0 and cname~="" and#gcSoruHandles>0 then
local now=os.clock()
if now - (FS._lastRescan or 0)>0.6 and now - (FS._gcScanAt or -100)>=2.5 and(FS._gcScans or 0)<4 then
FS._lastRescan=now
FS._gcScanAt=now
FS._gcScans=(FS._gcScans or 0)+1
gcSoruHandles=collectSoruHandlesFromGC()
pickFn,pickStr=filterMine()
end
end
if#pickFn==0 then
pickFn,pickStr={},{}
for i=1,#gcSoruHandles do
pickFn[#pickFn+1]=gcSoruHandles[i].fn
pickStr[#pickStr+1]=gcSoruHandles[i].src
end
end
FS.candCount=#pickFn
FS.srcSample=pickStr[1]
for i=1,#pickFn do
out[#out+1]=pickFn[i]
end
return out,false
end
local function tryProxyFn(fn)
local ups,mode=readUpvalues(fn)
if type(ups)~="table" or not mode then
return false,false
end
local idx
if mode=="values" then
for i=1,#ups do
local v=ups[i]
if v==mouseObj then
idx=i
break
elseif v==mouseProxy then
return true,false
end
end
if not idx then
return false,false
end
else
for i=1,#ups do
if ups[i]=="mouse" then
idx=i
break
end
end
if not idx and#ups>=11 and not Targeting.isTouchHardware()then
idx=11
end
if not idx then
return false,false
end
end
local ok=pcall(debug.setupvalue,fn,idx,mouseProxy)
if ok then
if mode=="values" then
local okV,upsAfter=pcall(readUpvalues,fn)
if okV and type(upsAfter)=="table" then
FS.proxyVerified=(upsAfter[idx]==mouseProxy)
else
FS.proxyVerified=nil
end
else
FS.proxyVerified=true
end
mouseIndex=idx
if type(FS._proxiedSet)=="table" then
FS._proxiedSet[fn]=true
end
return true,true
end
FS.proxyVerified=false
return false,false
end
local function markCurrent(fn,source,char)
if fn==nil then
return
end
FS.currentHandle=fn
FS.currentHandleChar=char
FS.handleFn=fn
FS.handleSource=source
FS.proxyChar=char
end
local function swapMouseProxy(char)
local list,trusted=findSoruHandles(char)
if#list==0 then
return false
end
local firstScan=FS._knownPrimed~=true
local known=FS._knownHandles
local newFns={}
local any,currentOk=false,false
local valueCurrent=nil
for i=1,#list do
local fn=list[i]
if not known[fn]then
known[fn]=true
newFns[#newFns+1]=fn
end
local wasAlready,changed=tryProxyFn(fn)
if wasAlready or changed then
any=true
if FS._proxiedSet then
FS._proxiedSet[fn]=true
end
local ups,mode=readUpvalues(fn)
if mode=="values" and type(ups)=="table" then
for j=1,#ups do
if ups[j]==char then
currentOk=true
valueCurrent=fn
break
end
end
end
end
end
FS._knownPrimed=true
if any then
FS.proxied=true
FS.proxyChar=char
end
if valueCurrent then
markCurrent(valueCurrent,"value",char)
currentOk=true
elseif trusted and#list==1 then
markCurrent(list[1],"filtergc",char)
currentOk=true
elseif#list==1 then
markCurrent(list[1],"single",char)
currentOk=true
elseif not firstScan and#newFns==1 then
markCurrent(newFns[1],"new",char)
currentOk=true
elseif FS.currentHandle and FS.currentHandleChar==char and FS._proxiedSet and FS._proxiedSet[FS.currentHandle]then
FS.handleFn=FS.currentHandle
currentOk=true
end
return any and currentOk
end
local function ensureProxyAsync(char)
installToken=installToken+1
local tok=installToken
task.spawn(function()
task.wait(Targeting.isTouchHardware()and 0.4 or 0.05)
for _=1,24 do
if tok~=installToken or FS.hooked~=true then
return
end
local cur=LocalPlayer.Character
if cur and(char==nil or cur==char)then
if swapMouseProxy(cur)then
FS.lastError=nil
return
end
end
task.wait(0.25)
end
if tok==installToken and FS.hooked==true then
FS.lastError="Soru script not ready for Flash Step aim"
end
end)
end
function FS.install()
if FS.hooked then
return true
end
local hasFinder=type(filtergc)=="function" or type(getgc)=="function"
local hasUp=type(debug.setupvalue)=="function"
and(type(debug.getupvalues)=="function" or type(debug.getupvalue)=="function")
if not(hasFinder and hasUp)then
FS.lastError="executor missing filtergc/getgc or debug.setupvalue"
return false
end
mouseObj=LocalPlayer:GetMouse()
if not mouseObj then
FS.lastError="PlayerMouse not available"
return false
end
FS.hooked=true
FS.lastError=nil
FS.armed=false
FS.proxied=false
FS.proxyChar=nil
FS.proxyVerified=nil
FS.proxyReads=0
FS.currentHandle=nil
FS.currentHandleChar=nil
FS.handleSource=nil
FS.upMode=nil
FS.finderUsed=nil
FS.candCount=nil
FS.srcSample=nil
FS._lastRescan=nil
FS.buttonError=nil
FS.forceAimUntil=0
FS._proxiedSet={}
FS._knownHandles={}
FS._knownPrimed=false
FS._fgMiss=0
FS._gcScanAt=nil
FS._gcScans=0
gcSoruHandles=nil
mouseIndex=nil
local char=LocalPlayer.Character
if Targeting.isTouchHardware()then
ensureProxyAsync(char)
elseif not(char and swapMouseProxy(char))then
ensureProxyAsync(char)
end
if proxyConn then
pcall(function()
proxyConn:Disconnect()
end)
proxyConn=nil
end
local okC,conn=pcall(function()
return LocalPlayer.CharacterAdded:Connect(function(newChar)
FS.proxied=false
FS.armed=false
FS.comboToken=(FS.comboToken or 0)+1
FS.comboBusy=false
FS.comboSkip="character changed"
gcSoruHandles=nil
FS.handleFn=nil
FS.currentHandle=nil
FS.currentHandleChar=nil
FS.handleSource=nil
FS._fgMiss=0
FS._gcScans=0
if FS.hooked==true then
ensureProxyAsync(newChar)
end
end)
end)
if okC then
proxyConn=conn
end
return true
end
function FS.uninstall()
installToken=installToken+1
FS.hooked=false
FS.armed=false
if proxyConn then
pcall(function()
proxyConn:Disconnect()
end)
proxyConn=nil
end
if mouseObj and mouseProxy and type(FS._proxiedSet)=="table" then
for fn in pairs(FS._proxiedSet)do
pcall(function()
local ups,mode=readUpvalues(fn)
if type(ups)~="table" then
return
end
local idx
if mode=="values" then
for i=1,#ups do
if ups[i]==mouseProxy then
idx=i
break
end
end
else
idx=mouseIndex
if not idx then
for i=1,#ups do
if ups[i]=="mouse" then
idx=i
break
end
end
end
end
if idx then
debug.setupvalue(fn,idx,mouseObj)
end
end)
end
end
FS._proxiedSet={}
FS._knownHandles={}
FS._knownPrimed=false
FS._fgMiss=0
FS._gcScanAt=nil
FS.proxied=false
FS.proxyChar=nil
FS.handleFn=nil
FS.currentHandle=nil
FS.currentHandleChar=nil
FS.handleSource=nil
FS.forceAimUntil=0
FS.buttonTarget=nil
FS.buttonError=nil
FS.proxyVerified=nil
mouseIndex=nil
gcSoruHandles=nil
FS.lastError=nil
end
local function pickButtonTarget(root)
local okC,cands=pcall(Targeting.getCandidates)
if not okC or type(cands)~="table" then
return nil
end
local base=root and root.Position or Vector3.zero
local best,bestD=nil,nil
for i=1,#cands do
local c=cands[i]
if c and c.root and c.humanoid and c.humanoid.Health>0 then
local d=tonumber(c.distance)or(c.root.Position - base).Magnitude
if d>=0 and(bestD==nil or d<bestD)then
best,bestD=c,d
end
end
end
return best
end
function FS.pressButton()
FS.buttonError=nil
local ch=LocalPlayer.Character
local root=ch and ch:FindFirstChild("HumanoidRootPart")
if not(ch and root)then
FS.buttonError="no character"
return false
end
local entry=Lock.getSelectedEntry and Lock.getSelectedEntry()or nil
if not entry and Lock.selectNextTarget then
pcall(Lock.selectNextTarget)
entry=Lock.getSelectedEntry and Lock.getSelectedEntry()or nil
end
if not entry then
entry=pickButtonTarget(root)
end
if not entry or not entry.humanoid or entry.humanoid.Health<=0 then
FS.buttonError="no target"
return false
end
local aimPos=Targeting.getAimPosition(entry)or(entry.root and entry.root.Position)
if not aimPos then
FS.buttonError="no target"
return false
end
local proxyPos=aimPos - Vector3.new(0,root.Size.Y*1.5,0)
local wantDist=(proxyPos - root.Position).Magnitude
local allowed=raceRangeGuess()
if State.soruRangeCheck~=false and wantDist>allowed - 0.25 then
FS.buttonError=string.format("out of range (%.0f > %d)",wantDist,allowed)
return false
end
if FS.currentHandle==nil or FS.currentHandleChar~=ch then
pcall(swapMouseProxy,ch)
end
local fn=FS.currentHandle
if fn==nil or FS.currentHandleChar~=ch or not(FS._proxiedSet and FS._proxiedSet[fn])then
FS.buttonError="soru handler not linked yet (press the in-game Soru once or use R)"
return false
end
local comboOrigin=root.Position
local comboTargetOrigin=entry.root and entry.root.Position or nil
FS.forceAimUntil=os.clock()+0.75
FS.buttonTarget=entry
FS.buttonCasts=(FS.buttonCasts or 0)+1
local fakeInput=FS._fakeInput
if not fakeInput then
fakeInput={
KeyCode=Enum.KeyCode.R,
UserInputState=Enum.UserInputState.Begin,
UserInputType=Enum.UserInputType.Keyboard,
}
FS._fakeInput=fakeInput
end
local ok,err=pcall(fn,"BoundActionSoru",Enum.UserInputState.Begin,fakeInput)
FS.forceAimUntil=0
FS.buttonTarget=nil
if not ok then
FS.buttonError=tostring(err)
FS.lastError="Soru button: " .. tostring(err)
return false
end
if State.flashStepCombo==true then
FS.queueCombo(entry,"button",comboOrigin,comboTargetOrigin)
end
return true
end
FS.comboInputConn=UserInputService.InputBegan:Connect(function(input,gameProcessed)
if input.UserInputType~=Enum.UserInputType.Keyboard or input.KeyCode~=Enum.KeyCode.R then
return
end
if State.flashStepCombo~=true or KeybindCapturing then
return
end
local focused=false
pcall(function() focused=UserInputService:GetFocusedTextBox()~=nil end)
if focused then return end
local character=LocalPlayer.Character
local root=character and character:FindFirstChild("HumanoidRootPart")
local entry=Lock.getSelectedEntry and Lock.getSelectedEntry()or nil
if not entry and root then
entry=pickButtonTarget(root)
end
if entry and root and entry.root then
FS.queueCombo(entry,"keyboard R",root.Position,entry.root.Position)
else
FS.comboSkip="no live target on R"
end
end)
-- Connection lifetime is managed by the hub cleanup routine.
function FS.infiniteSoruTick(cooldownRemaining)
if State.infiniteSoru~=true then
FS.infiniteSoruStatus="off"
return
end
if FS.infiniteSoruBusy then return end
local now=os.clock()
if tonumber(cooldownRemaining) and cooldownRemaining>0.05 then
FS.infiniteSoruStatus=string.format("waiting for cooldown %.1fs",cooldownRemaining)
return
end
if now-(FS.infiniteSoruLastAttempt or 0)<0.35 then return end
if now<(FS.infiniteSoruNextTryAt or 0) then
FS.infiniteSoruStatus=string.format("safe retry window %.1fs",(FS.infiniteSoruNextTryAt or now)-now)
return
end
FS.infiniteSoruLastAttempt=now
FS.infiniteSoruBusy=true
FS.infiniteSoruStatus="attempting Soru"
task.spawn(function()
local ok,result=pcall(function() return FS.pressButton() end)
if ok and result==true then
FS.infiniteSoruAttempts=(FS.infiniteSoruAttempts or 0)+1
-- Fallback spacing protects the server if the local cooldown event is missed.
FS.infiniteSoruNextTryAt=os.clock()+3.0
FS.infiniteSoruStatus="Soru request sent - waiting for cooldown"
else
FS.infiniteSoruNextTryAt=os.clock()+0.9
FS.infiniteSoruStatus="retry: " .. tostring(FS.buttonError or result or "Soru unavailable")
end
FS.infiniteSoruBusy=false
if FS.infiniteSoruLabel and FS.infiniteSoruLabel.Set then
pcall(FS.infiniteSoruLabel.Set,FS.infiniteSoruLabel,"Infinite Soru: " .. tostring(FS.infiniteSoruStatus))
end
end)
end
function FS.getState()
return{
hooked=FS.hooked,
armed=false,
installed=FS.proxied==true,
enabled=State.flashStepAim==true,
casts=FS.casts,
redirects=FS.redirects,
skipped=FS.skipped,
rangeCasts=FS.rangeCasts,
lastFrom=FS.lastFrom,
lastTo=FS.lastTo,
lastOrigTo=FS.lastOrigTo,
lastApplied=FS.lastApplied,
lastTarget=FS.lastTarget,
lastError=FS.lastError,
combos=FS.combos,
lastComboKey=FS.lastComboKey,
comboEnabled=State.flashStepCombo==true,
comboKey=State.flashStepComboKey,
range=rangeLimit(),
baseCap=FS.BASE_RANGE,
baseRange=FS.BASE_RANGE,
mouseGate=false,
proxy=FS.proxied==true,
proxyChar=FS.proxyChar~=nil,
method="soru-mouse-proxy",
finder=type(filtergc)=="function" and "filtergc" or(type(getgc)=="function" and "getgc" or "none"),
finderUsed=FS.finderUsed,
upMode=FS.upMode,
handleKnown=FS.currentHandle~=nil and FS.currentHandleChar==LocalPlayer.Character,
handleSource=FS.handleSource,
buttonCasts=FS.buttonCasts or 0,
buttonErr=FS.buttonError,
rangeRaisedTo=FS.rangeRaisedTo,
rangeRaises=FS.rangeRaises or 0,
gateOk=FS.gateOk,
gateUsed=FS.gateUsed,
comboMethod=FS.comboMethod,
comboErr=FS.comboError,
comboSkip=FS.comboSkip,
comboBusy=FS.comboBusy==true,
comboSource=FS.comboSource,
comboTarget=FS.comboTarget,
comboSwitched=FS.comboSwitched==true,
infiniteSoru=State.infiniteSoru==true,
infiniteSoruAttempts=FS.infiniteSoruAttempts or 0,
infiniteSoruStatus=FS.infiniteSoruStatus,
comboKind=State.flashStepComboKind,
candidates=FS.candCount,
srcSample=FS.srcSample,
hitErr=FS.hitError,
proxyReads=FS.proxyReads or 0,
proxyVerified=FS.proxyVerified,
proxiedCount=(function()
local n=0
if type(FS._proxiedSet)=="table" then
for _ in pairs(FS._proxiedSet)do
n=n+1
end
end
return n
end)(),
}
end
Lock.startFlashStepAim=FS.install
Lock.stopFlashStepAim=FS.uninstall
local installOk,installResult=pcall(FS.install)
if not installOk then
FS.lastError=tostring(installResult)
warn("RoseXiterHub Flash Step hook failed: " .. tostring(installResult))
elseif installResult~=true then
warn("RoseXiterHub Flash Step hook unavailable: " .. tostring(FS.lastError or "executor is missing a required hook/debug API"))
end
end
Lock.Smart={
lastPing=0,
lastLead=0,
lastVelocity=Vector3.zero,
tick=function()end,
stop=function()end,
refreshLabel=function()end,
predict=function(entry,pos)
if not State.smartAim or typeof(pos)~="Vector3" then
return pos
end
local root=entry and entry.root
if not root or not root:IsA("BasePart") then
return pos
end
local velocity=Vector3.zero
local okVelocity,value=pcall(function()
return root.AssemblyLinearVelocity
end)
if okVelocity and typeof(value)=="Vector3" then
velocity=value
end
local speed=velocity.Magnitude
if speed>350 then
velocity=velocity.Unit*350
end
local ping=0
local okPing,pingValue=pcall(function()
return LocalPlayer:GetNetworkPing()
end)
if okPing and type(pingValue)=="number" and pingValue==pingValue then
ping=math.clamp(pingValue,0,0.30)
end
local manual=math.clamp(tonumber(State.aimPrediction)or 0,0,0.75)
local lead=math.clamp(tonumber(State.smartAimLead)or 100,50,150)/100
-- GetNetworkPing is round-trip latency; use half of it as a conservative
-- client-side lead estimate, then apply the user's prediction and lead controls.
local seconds=math.clamp((manual+ping*0.5)*lead,0,0.90)
Lock.Smart.lastPing=ping
Lock.Smart.lastLead=seconds
Lock.Smart.lastVelocity=velocity
if seconds<=0 or velocity.Magnitude<0.05 then
return pos
end
return pos+velocity*seconds
end,
getState=function()
return{
enabled=State.smartAim==true,
ping=Lock.Smart.lastPing or 0,
lead=Lock.Smart.lastLead or 0,
velocity=Lock.Smart.lastVelocity or Vector3.zero,
}
end,
}
Lock.MoveFilter=(function()
local MF={
kinds={"Fighting Style","Sword","Fruit","Gun"},
keyOrder={"Z","X","C","V","F"},
allowedByKind={
Melee={Z=true,X=true,C=true,V=true},
Sword={Z=true,X=true},
Gun={Z=true,X=true},
Fruit={Z=true,X=true,C=true,V=true,F=true},
},
byKind={},count=0,keyHits=0,lastErr=nil,isTouch=Targeting.isTouchHardware(),
}
local inputBeganConn,inputEndedConn=nil,nil
local activeSkill={kind=nil,key=nil,held=false,untilAt=0}
local m1Held=false
local m1Until=0
local function normKind(k)
local v=string.lower(tostring(k or "")):gsub("[%s_%-]","")
if v=="melee" or v=="fightingstyle" or v=="fightstyle" then return "Melee" end
if v=="sword" then return "Sword" end
if v=="fruit" or v=="bloxfruit" then return "Fruit" end
if v=="gun" then return "Gun" end
return nil
end
MF.normKind=normKind
function MF.isKeyAllowed(kind,key)
local k=normKind(kind)
return k~=nil and MF.allowedByKind[k]~=nil and MF.allowedByKind[k][string.upper(tostring(key or ""))]==true
end
local function toolKind()
local ch=LocalPlayer.Character
local tool=ch and ch:FindFirstChildOfClass("Tool")
if not tool then return nil end
local values={}
local okTip,tip=pcall(function() return tool.ToolTip end)
if okTip then values[#values+1]=tip end
for _,attr in ipairs({"WeaponType","ToolType","Category","Type"}) do
local ok,value=pcall(function() return tool:GetAttribute(attr) end)
if ok then values[#values+1]=value end
end
values[#values+1]=tool.Name
for _,value in ipairs(values) do
local label=string.lower(tostring(value or "")):gsub("[%s_%-]","")
if label:find("bloxfruit",1,true) or label:find("fruit",1,true) then return "Fruit" end
if label:find("fightingstyle",1,true) or label:find("melee",1,true) or label:find("combat",1,true) then return "Melee" end
if label:find("sword",1,true) or label:find("blade",1,true) then return "Sword" end
if label:find("gun",1,true) or label:find("musket",1,true) or label:find("rifle",1,true) or label:find("flintlock",1,true) or label:find("kabucha",1,true) then return "Gun" end
end
return nil
end
local function sourceBlacklist()
if type(State.aimMoveBlacklist)~="table" then State.aimMoveBlacklist={} end
return State.aimMoveBlacklist
end
function MF.rebuild()
local rebuilt={Melee={},Sword={},Fruit={},Gun={}}
local src=sourceBlacklist()
for kind,keys in pairs(src) do
local k=normKind(kind)
if k and type(keys)=="table" then
for key,value in pairs(keys) do
local sk=string.upper(tostring(key))
if value==true and MF.isKeyAllowed(k,sk) then rebuilt[k][sk]=true end
end
end
end
for key,value in pairs(src) do
if type(key)=="string" and value==true then
local kind,skill=key:match("^([^:]+):([%a]+)$")
local k=normKind(kind)
if k and MF.isKeyAllowed(k,skill) then rebuilt[k][string.upper(skill)]=true end
end
end
MF.byKind=rebuilt
local count=0
for _,keys in pairs(rebuilt) do for _ in pairs(keys) do count=count+1 end end
MF.count=count
return rebuilt
end
function MF.isKindBlacklisted(kind,key)
local k=normKind(kind)
local sk=string.upper(tostring(key or ""))
return k~=nil and MF.byKind[k]~=nil and MF.byKind[k][sk]==true
end
local function saveBlacklist()
local saved={}
for kind,keys in pairs(MF.byKind) do
local copy={}
for key,value in pairs(keys) do if value==true then copy[key]=true end end
saved[kind]=copy
end
State.aimMoveBlacklist=saved
MF.rebuild()
end
function MF.onKindToggle(kind,key,value)
local k=normKind(kind)
local sk=string.upper(tostring(key or ""))
if not k or not MF.isKeyAllowed(k,sk) then return end
MF.byKind[k]=MF.byKind[k] or {}
if value==true then MF.byKind[k][sk]=true else MF.byKind[k][sk]=nil end
saveBlacklist()
MF.refreshLabel()
markDirty()
end
function MF.syncToggles(silent)
if type(MF.ui)~="table" or type(MF.ui.kindToggles)~="table" then return end
for kind,keys in pairs(MF.ui.kindToggles) do
for key,control in pairs(keys) do
if control and type(control.Set)=="function" then
pcall(control.Set,control,MF.isKindBlacklisted(kind,key),silent==true)
end
end
end
end
function MF.setKindFilter(kind)
local selected=normKind(kind) or "Melee"
MF.selectedKind=selected
local ui=MF.ui
if type(ui)=="table" and type(ui.kindCards)=="table" then
for kind,cards in pairs(ui.kindCards) do
for key,card in pairs(cards) do
if card and card.Parent then
local visible=(normKind(kind)==selected)
if type(card.Visible)=="boolean" then card.Visible=visible end
end
end
end
end
MF.refreshLabel()
end
function MF.refreshLabel()
local uiLabel=MF.label
if uiLabel and type(uiLabel.Set)=="function" then
local shown=MF.selectedKind or "Melee"
local display=shown=="Melee" and "Fighting Style" or shown
local count=0
for _,keys in pairs(MF.byKind) do for _ in pairs(keys) do count=count+1 end end
MF.count=count
local txt=string.format("Skill blacklist: %d moves enabled | editing %s",count,display)
pcall(uiLabel.Set,uiLabel,txt)
end
end
function MF.blockedNow()
if State.moveBlacklistEnabled==false then return false end
local now=os.clock()
if State.aimBlacklistAllM1==true and (m1Held or now<m1Until) then return true end
if activeSkill.key and activeSkill.kind and (activeSkill.held or now<activeSkill.untilAt)
and MF.isKindBlacklisted(activeSkill.kind,activeSkill.key) then
return true
end
return false
end
function MF.getState()
return {byKind=MF.byKind,count=MF.count,keyOrder=MF.keyOrder,casSniffs=0,casHits=0,
casSniffFn=nil,casBound=false,keyHits=MF.keyHits,isTouch=MF.isTouch,lastErr=MF.lastErr}
end
function MF.stop()
if inputBeganConn then pcall(function() inputBeganConn:Disconnect() end); inputBeganConn=nil end
if inputEndedConn then pcall(function() inputEndedConn:Disconnect() end); inputEndedConn=nil end
activeSkill={kind=nil,key=nil,held=false,untilAt=0}
m1Held=false
m1Until=0
end
MF.rebuild()
inputBeganConn=UserInputService.InputBegan:Connect(function(input)
local focused=false
pcall(function() focused=UserInputService:GetFocusedTextBox()~=nil end)
if focused then return end
if input.UserInputType==Enum.UserInputType.MouseButton1 then
m1Held=true
return
end
if input.UserInputType~=Enum.UserInputType.Keyboard then return end
local key=input.KeyCode and input.KeyCode.Name or ""
key=string.upper(tostring(key))
local kind=toolKind()
if kind and MF.isKeyAllowed(kind,key) and MF.isKindBlacklisted(kind,key) then
activeSkill.kind=kind
activeSkill.key=key
activeSkill.held=true
activeSkill.untilAt=os.clock()+0.18
MF.keyHits=MF.keyHits+1
end
end)
inputEndedConn=UserInputService.InputEnded:Connect(function(input)
if input.UserInputType==Enum.UserInputType.MouseButton1 then
m1Held=false
m1Until=os.clock()+0.12
elseif input.UserInputType==Enum.UserInputType.Keyboard then
local key=input.KeyCode and string.upper(input.KeyCode.Name or "") or ""
if key~="" and key==activeSkill.key then
activeSkill.held=false
activeSkill.untilAt=os.clock()+0.16
end
end
end)
return MF
end)()
Lock.KenTrick={
update=function()end,
refreshLabel=function()end,
getState=function()
return{enabled=false}
end,
}
Lock.RaceV4={
update=function()end,
refreshLabel=function()end,
getState=function()
return{}
end,
}
Lock.Follow={
refreshLabel=function()end,
state={enabled=false,active=false},
}
Lock.Elevation={
refreshLabel=function()end,
state={enabled=false,engaged=false},
}
Lock.updateMovement=function()end
local lockGameMousePatched=false
local lockGameMouseTable=nil
local lockGameMouseMt=nil
local lockGameMouseOldNewIndex=nil
local lockGameMouseOldIndex=nil
function Lock.isHookInstalled()
return lockHookInstalled and lockGameMousePatched
end
function Lock.isGameMousePatched()
return lockGameMousePatched
end
function Lock.patchGameMouse()
if lockGameMousePatched then
return true
end
local ok,err=pcall(function()
local rs=game:GetService("ReplicatedStorage")
local mod=rs:FindFirstChild("Mouse")
if not mod then
return
end
local modTable=require(mod)
if type(modTable)~="table" or modTable==uiMouse then
return
end
local mt=nil
if type(getrawmetatable)=="function" then
local okR,raw=pcall(getrawmetatable,modTable)
if okR and type(raw)=="table" then
mt=raw
end
end
if type(mt)~="table" then
local okG,gmt=pcall(getmetatable,modTable)
if okG and type(gmt)=="table" then
mt=gmt
end
end
if type(mt)~="table" then
pcall(rawset,modTable,"Hit",nil)
lockGameMouseTable=modTable
lockGameMouseMt=nil
lockGameMouseOldNewIndex=nil
lockGameMouseOldIndex=nil
Lock._mouseRawMode=true
Lock._mouseHooks=nil
Lock._mousePatchMode="raw"
lockGameMousePatched=true
return
end
local okNI,oldNI=pcall(function()
return rawget(mt,"__newindex")~=nil and rawget(mt,"__newindex")or mt.__newindex
end)
lockGameMouseOldNewIndex=okNI and oldNI or nil
local okI,oldI=pcall(function()
return rawget(mt,"__index")~=nil and rawget(mt,"__index")or mt.__index
end)
lockGameMouseOldIndex=okI and oldI or nil
local oldNewIndex=lockGameMouseOldNewIndex
local oldIndex=lockGameMouseOldIndex
if oldIndex==nil then
pcall(rawset,modTable,"Hit",nil)
lockGameMouseTable=modTable
lockGameMouseMt=mt
Lock._mouseRawMode=true
Lock._mouseHooks=nil
Lock._mousePatchMode="raw"
lockGameMousePatched=true
return
end
local function readOldIndex(t,k)
if type(oldIndex)=="function" then
return oldIndex(t,k)
elseif type(oldIndex)=="table" then
return oldIndex[k]
end
return rawget(t,k)
end
local function writeOldNewIndex(t,k,v)
if type(oldNewIndex)=="function" then
oldNewIndex(t,k,v)
elseif type(oldNewIndex)=="table" then
oldNewIndex[k]=v
else
rawset(t,k,v)
end
end
pcall(rawset,modTable,"Hit",nil)
local function newIndex(t,k,v)
if k=="Hit" then
rawset(t,"__roseXiter_hit",v)
return
end
writeOldNewIndex(t,k,v)
end
local function newIndexLookup(t,k)
if k=="Hit" then
local okH,cf=pcall(Lock.getSilentHit)
if okH and cf then
return cf
end
elseif k=="Target" then
local okT,part=pcall(Lock.getSilentTargetPart)
if okT and part then
return part
end
end
return readOldIndex(t,k)
end
pcall(function()
setreadonly(mt,false)
end)
local okAssign=pcall(function()
mt.__newindex=newIndex
mt.__index=newIndexLookup
end)
local assigned=false
if okAssign then
local okChk,cur=pcall(function()
return mt.__index
end)
assigned=okChk and cur==newIndexLookup
end
pcall(function()
setreadonly(mt,true)
end)
local hookedAny=false
local hooks=nil
if not assigned then
if type(hookfunction)=="function" and not Targeting.isTouchHardware()then
hooks={}
if type(oldIndex)=="function" then
local origIdx
local okH,res=pcall(hookfunction,oldIndex,function(t,k)
if k=="Hit" then
local okS,cf=pcall(Lock.getSilentHit)
if okS and cf then
return cf
end
elseif k=="Target" then
local okT,part=pcall(Lock.getSilentTargetPart)
if okT and part then
return part
end
end
return origIdx(t,k)
end)
if okH and type(res)=="function" then
origIdx=res
hooks[#hooks+1]=res
hookedAny=true
end
end
if type(oldNewIndex)=="function" then
local origNI
local okH,res=pcall(hookfunction,oldNewIndex,function(t,k,v)
if k=="Hit" then
rawset(t,"__roseXiter_hit",v)
return
end
return origNI(t,k,v)
end)
if okH and type(res)=="function" then
origNI=res
hooks[#hooks+1]=res
hookedAny=true
end
end
end
end
lockGameMouseTable=modTable
lockGameMouseMt=mt
Lock._mouseHooks=hookedAny and hooks or nil
Lock._mouseRawMode=false
Lock._mousePatchMode=assigned and "mt" or(hookedAny and "hook" or "raw")
lockGameMousePatched=true
if not assigned and not hookedAny then
Lock._mouseRawMode=true
end
end)
if not ok then
lockHookError=tostring(err)
end
return lockGameMousePatched
end
function Lock.installMouseHook()
if lockGameMousePatched then
lockHookInstalled=true
return true
end
local ok,err=pcall(function()
lockHookInstalled=Lock.patchGameMouse()
if not lockHookInstalled then
error("Mouse module metatable not available")
end
end)
if not ok then
lockHookError=tostring(err)
lockHookInstalled=false
end
return lockHookInstalled
end
function Lock.uninstallMouseHook()
if lockGameMousePatched then
pcall(function()
local hooks=Lock._mouseHooks
if type(hooks)=="table" then
for i=#hooks,1, -1 do
local orig=hooks[i]
pcall(function()
if type(restorefunction)=="function" then
restorefunction(orig)
end
end)
end
Lock._mouseHooks=nil
end
if lockGameMouseTable and not Lock._mouseRawMode and lockGameMouseMt then
if Lock._mousePatchMode=="mt" then
local mtOk=pcall(function()
setreadonly(lockGameMouseMt,false)
end)
lockGameMouseMt.__newindex=lockGameMouseOldNewIndex
lockGameMouseMt.__index=lockGameMouseOldIndex
if mtOk then
pcall(function()
setreadonly(lockGameMouseMt,true)
end)
end
end
end
if lockGameMouseTable then
local rawHit=rawget(lockGameMouseTable,"__roseXiter_hit")
if rawHit~=nil then
pcall(rawset,lockGameMouseTable,"Hit",rawHit)
end
pcall(rawset,lockGameMouseTable,"__roseXiter_hit",nil)
end
end)
lockGameMousePatched=false
lockGameMouseTable=nil
lockGameMouseMt=nil
lockGameMouseOldNewIndex=nil
lockGameMouseOldIndex=nil
Lock._mouseRawMode=false
Lock._mousePatchMode=nil
end
lockHookInstalled=false
end
-- Combat movement bursts requested for the Movement tab.
-- Uses Roblox character APIs only; no external process memory access.
local MovementBurst={}
do
    local inputBeganConn=nil
    local inputEndedConn=nil
    local qDownAt=0
    local m1DownAt=0
    local lastSoulGuitarAt=0
    local lastSanguineAt=0
    local SOUL_GUITAR_COOLDOWN=1.7
    local SANGUINE_COOLDOWN=0.5
    local INPUT_PAIR_WINDOW=0.09

    local function getCharacterParts()
        local character=LocalPlayer and LocalPlayer.Character
        if not character then return nil,nil,nil end
        local humanoid=character:FindFirstChildOfClass("Humanoid")
        local root=character:FindFirstChild("HumanoidRootPart")
        if not humanoid or humanoid.Health<=0 or not root or not root:IsA("BasePart") then
            return character,humanoid,nil
        end
        return character,humanoid,root
    end

    local function hasEquippedTool(fragment)
        local character=LocalPlayer and LocalPlayer.Character
        if not character then return false end
        local wanted=string.lower(fragment)
        for _,child in ipairs(character:GetChildren()) do
            if child:IsA("Tool") and string.find(string.lower(child.Name),wanted,1,true) then
                return true
            end
        end
        return false
    end

    local function getCursorAimDirection(root)
        local camera=workspace.CurrentCamera
        local rayOrigin=nil
        local rayDirection=nil

        -- Mouse.UnitRay follows the actual cursor position, not character facing.
        pcall(function()
            local mouse=LocalPlayer:GetMouse()
            local unitRay=mouse and mouse.UnitRay
            if unitRay then
                rayOrigin=unitRay.Origin
                rayDirection=unitRay.Direction
            end
        end)

        -- Fallback for clients where GetMouse/UnitRay is unavailable.
        if (not rayDirection or rayDirection.Magnitude<0.001) and camera then
            pcall(function()
                local mousePos=UserInputService:GetMouseLocation()
                local viewportRay=camera:ViewportPointToRay(mousePos.X,mousePos.Y)
                rayOrigin=viewportRay.Origin
                rayDirection=viewportRay.Direction
            end)
        end

        if not rayDirection or rayDirection.Magnitude<0.001 then
            return root.CFrame.LookVector
        end

        -- Aim at a distant point along the cursor ray so the launch follows
        -- screen-space cursor direction, including upward/downward aiming.
        local aimPoint=rayOrigin+rayDirection.Unit*2000
        local direction=aimPoint-root.Position
        if direction.Magnitude<0.001 then return root.CFrame.LookVector end
        return direction.Unit
    end

    local function applyVelocityBurst(forcePercent,durationSeconds,baseXZMultiplier,baseYMultiplier,forwardLaunch)
        local character,humanoid,root=getCharacterParts()
        if not root then return false end
        local force=math.clamp(tonumber(forcePercent) or 100,1,1000)
        local velocity=root.AssemblyLinearVelocity
        local duration=math.clamp(tonumber(durationSeconds) or 0.05,0.03,1.25)

        if forwardLaunch then
            -- A sustained cursor-guided launch. Re-read the cursor ray every
            -- Heartbeat so changing the mouse direction steers the movement.
            local launchSpeed=math.clamp(180*(force/100),120,1800)
            local stopAt=os.clock()+duration
            repeat
                if not root.Parent or LocalPlayer.Character~=character then break end
                local direction=getCursorAimDirection(root)
                local boosted=direction*launchSpeed
                pcall(function() root.AssemblyLinearVelocity=boosted end)
                RunService.Heartbeat:Wait()
            until os.clock()>=stopAt
            return true
        end

        local xzMultiplier=(tonumber(baseXZMultiplier) or 3.25)*force/100
        local yMultiplier=(tonumber(baseYMultiplier) or 1.45)*force/100
        if Vector3.new(velocity.X,0,velocity.Z).Magnitude<1 and humanoid then
            local move=humanoid.MoveDirection
            if move.Magnitude>0.05 then
                velocity=Vector3.new(move.X*humanoid.WalkSpeed,velocity.Y,move.Z*humanoid.WalkSpeed)
            end
        end
        if velocity.Magnitude<0.5 then return false end
        local boosted=Vector3.new(velocity.X*xzMultiplier,velocity.Y*yMultiplier,velocity.Z*xzMultiplier)
        local stopAt=os.clock()+duration
        repeat
            if not root.Parent or LocalPlayer.Character~=character then break end
            pcall(function() root.AssemblyLinearVelocity=boosted end)
            RunService.Heartbeat:Wait()
        until os.clock()>=stopAt
        return true
    end
    local function trySoulGuitarBurst()
        if State.soulGuitarM1SpeedEnabled~=true or not hasEquippedTool("Soul Guitar") then return end
        local now=os.clock()
        if now-lastSoulGuitarAt<SOUL_GUITAR_COOLDOWN then return end
        lastSoulGuitarAt=now
        task.delay(0.035,function()
            if State.soulGuitarM1SpeedEnabled==true and hasEquippedTool("Soul Guitar") then
                applyVelocityBurst(State.soulGuitarM1SpeedForce,0.05)
            end
        end)
    end

    local function trySanguineBurst()
        if State.sanguineZBoostEnabled~=true or not hasEquippedTool("Sanguine") then return end
        local now=os.clock()
        if now-lastSanguineAt<SANGUINE_COOLDOWN then return end
        lastSanguineAt=now
        -- Let the Z skill begin, then launch along the live cursor ray for a much longer distance.
        task.delay(0.075,function()
            if State.sanguineZBoostEnabled==true and hasEquippedTool("Sanguine") then
                applyVelocityBurst(State.sanguineZBoostForce,1.0,nil,nil,true)
            end
        end)
    end

    function MovementBurst.start()
        if inputBeganConn then return end
        inputBeganConn=UserInputService.InputBegan:Connect(function(input)
            if UserInputService:GetFocusedTextBox() then return end
            local now=os.clock()
            if input.KeyCode==Enum.KeyCode.Q then
                qDownAt=now
                if m1DownAt>0 and math.abs(now-m1DownAt)<=INPUT_PAIR_WINDOW then
                    trySoulGuitarBurst()
                end
            elseif input.UserInputType==Enum.UserInputType.MouseButton1 then
                m1DownAt=now
                if qDownAt>0 and math.abs(now-qDownAt)<=INPUT_PAIR_WINDOW then
                    trySoulGuitarBurst()
                end
            elseif input.KeyCode==Enum.KeyCode.Z then
                trySanguineBurst()
            end
        end)
        inputEndedConn=UserInputService.InputEnded:Connect(function(input)
            if input.KeyCode==Enum.KeyCode.Q then qDownAt=0 end
            if input.UserInputType==Enum.UserInputType.MouseButton1 then m1DownAt=0 end
        end)
    end

    function MovementBurst.stop()
        for _,conn in ipairs({inputBeganConn,inputEndedConn}) do
            if conn then pcall(function() conn:Disconnect() end) end
        end
        inputBeganConn=nil
        inputEndedConn=nil
        qDownAt=0
        m1DownAt=0
    end

    MovementBurst.start()
end

local Speed={}
do
local SPEED_MAX=3.0
local SPEED_BOOST_MAX=4.0
local SPEED_DASH_CAP=12.0
local SPEED_FACTOR_MULT_MAX=80.0
local SPEED_RAMP_RATE=9.0
local sConn=nil
local sBound=false
local sError=nil
local sHum=nil
local sInternal=false
local sEngaged=false
local sCurrent=1.0
local sBase=16
local sApplied=16
local sGameWrites=0
local sGlobalModule=nil
local sHoldBase=0
Speed._fly={
movers={},
seen={},
scanAccum=0,
flying=false,
writes=0,
}
Speed._info={
mode="run",
modeMult=1.5,
boostHeld=false,
boostMult=1.0,
target=1.5,
dashWrites=0,
}
function Speed.setHoldBase(value)
local v=tonumber(value)or 0
sHoldBase=v>0.01 and v or 0
end
function Speed.isFlying()
return Speed._fly~=nil and Speed._fly.flying==true
end
Speed.boostOn=false
function Speed.setBoostOn(on)
Speed.boostOn=on==true
end
function Speed.getBoostMult()
if Speed.boostOn~=true then
return 1.0
end
return math.clamp(tonumber(State.speedBoostMultiplier)or 2.0,1.0,SPEED_BOOST_MAX)
end
function Speed.isBoostHeld()
return Speed.boostOn==true
end
Speed.selfCastUntil=0
function Speed.isActionLocked(ch,hum)
if not ch then
return false
end
local stun=ch:FindFirstChild("Stun")
if stun and(tonumber(stun.Value)or 0)>0 then
return true
end
local busy=ch:FindFirstChild("Busy")
if busy and busy.Value==true then
return true
end
return false
end
function Speed.getState()
local fly=Speed._fly
local info=Speed._info
return{
hooked=sBound,
engaged=sEngaged,
enabled=State.speedEnabled==true,
target=info and info.target or 1,
current=sCurrent,
base=sBase,
applied=sApplied,
gameWrites=sGameWrites,
error=sError,
flight=fly and fly.flying==true,
dragonNative=State.speedNativeDragon~=false,
flightMovers=fly and#fly.movers or 0,
flightWrites=fly and fly.writes or 0,
mode=info and info.mode or "run",
modeMultiplier=info and info.modeMult or 1,
boostHeld=info and info.boostHeld==true or false,
boostOn=Speed.boostOn==true,
boostMultiplier=info and info.boostMult or 1,
runMultiplier=tonumber(State.speedRunMultiplier)or 1,
flyMultiplier=tonumber(State.speedFlyMultiplier)or 1,
swimMultiplier=tonumber(State.speedSwimMultiplier)or 1,
dashMultiplier=tonumber(State.speedDashMultiplier)or 1,
dashWrites=info and info.dashWrites or 0,
speedFactor=tonumber(State.speedFactor)or 0,
customDash=(tonumber(State.dashPower)or 0)>0.001,
dashPower=tonumber(State.dashPower)or 0,
jumpPowerEnabled=State.jumpPowerEnabled==true,
}
end
function Speed.getBase()
return sBase
end
function Speed.isHookInstalled()
return sBound
end
function Speed.lastError()
return sError
end
local function setWalkSpeed(hum,v)
hum.WalkSpeed=v
end
local function dropConn()
if sConn then
pcall(function()
sConn:Disconnect()
end)
sConn=nil
end
sBound=false
end
local function onWalkSpeedChanged()
if sInternal or not sEngaged then
return
end
local hum=sHum
if not hum or hum.Parent==nil then
return
end
local v=hum.WalkSpeed
if v==sApplied then
return
end
if Speed.isActionLocked(hum.Parent,hum)then
sApplied=v
return
end
if v<=0.01 and sHoldBase>0.01 then
v=sHoldBase
end
sBase=v
sGameWrites=sGameWrites+1
local out=v*sCurrent
if math.abs(out - v)<0.0005 then
sApplied=v
return
end
sApplied=out
sInternal=true
hum.WalkSpeed=out
sInternal=false
end
local function flyRestoreAll()
local fly=Speed._fly
if not fly then
return
end
for i=#fly.movers,1, -1 do
local e=fly.movers[i]
if e.conn then
pcall(function()
e.conn:Disconnect()
end)
end
local inst=e.inst
if inst and inst.Parent then
local okCur,cur=pcall(function()
return inst[e.prop]
end)
if okCur and typeof(cur)=="Vector3" and e.applied and(cur - e.applied).Magnitude<0.5 then
if e.base and(e.applied - e.base).Magnitude>0.01 then
e.internal=true
pcall(function()
inst[e.prop]=e.base
end)
e.internal=false
end
end
end
fly.seen[inst]=nil
end
fly.movers={}
fly.seen={}
fly.scanAccum=0
fly.flying=false
end
local function getProp(inst,prop)
return inst[prop]
end
local function setProp(inst,prop,value)
inst[prop]=value
end
local function setVelocity(root,value)
root.AssemblyLinearVelocity=value
end
local function dragonFlightActive(ch,hum,root)
if ch:FindFirstChild("WesternDragonRig")or ch:FindFirstChild("EasternBloxfruitsDragon")or ch:FindFirstChild("HydraRig")then
return true
end
local dragonF=ch:FindFirstChild("DragonFEnded")
if dragonF and dragonF:IsA("BoolValue")and dragonF.Value==false then
return true
end
if ch:GetAttribute("Dragon")==true or ch:GetAttribute("DragonHybrid")==true or ch:GetAttribute("HydraRig")==true then
return true
end
if hum and(hum:GetAttribute("Dragon")==true or hum:GetAttribute("DragonHybrid")==true)then
return true
end
if root and(root:GetAttribute("Dragon")==true or root:GetAttribute("DragonHybrid")==true or root:GetAttribute("HydraRig")==true)then
return true
end
return false
end
local function flyIsFlying(ch,hum,root)
if not ch or not hum then
return false
end
if State.speedNativeDragon~=false and dragonFlightActive(ch,hum,root)then
return Speed.isBoostHeld()==true
end
if hum.PlatformStand==true then
return true
end
if ch:GetAttribute("Flying")==true then
return true
end
if ch:FindFirstChild("GravityFlight")or ch:FindFirstChild("FalconFlight")then
return true
end
if root and root:FindFirstChild("MagnetEnableFlight")then
return true
end
local dragonF=ch:FindFirstChild("DragonFEnded")
if dragonF and dragonF:IsA("BoolValue")and dragonF.Value==false then
return true
end
local west=ch:FindFirstChild("WesternDragonRig")
if west and west:GetAttribute("Flying")==true then
return true
end
local east=ch:FindFirstChild("EasternBloxfruitsDragon")
if east and east:GetAttribute("Flying")==true then
return true
end
return false
end
local function flyConnect(e)
if e.conn then
return
end
local ok,conn=pcall(function()
return e.inst:GetPropertyChangedSignal(e.prop):Connect(function()
if e.internal then
return
end
local okCur,cur=pcall(getProp,e.inst,e.prop)
if not okCur or typeof(cur)~="Vector3" then
return
end
if e.applied and(cur - e.applied).Magnitude<0.01 then
return
end
e.base=cur
local mult=sCurrent
if not State.speedEnabled or mult<=1.003 or not Speed._fly.flying then
e.applied=cur
return
end
local want=cur*mult
e.applied=want
e.internal=true
pcall(setProp,e.inst,e.prop,want)
e.internal=false
Speed._fly.writes=Speed._fly.writes+1
end)
end)
if ok then
e.conn=conn
end
end
local function flyScan(ch,root)
local fly=Speed._fly
for i=#fly.movers,1, -1 do
local e=fly.movers[i]
if not e.inst or e.inst.Parent==nil then
if e.conn then
pcall(function()
e.conn:Disconnect()
end)
end
fly.seen[e.inst]=nil
table.remove(fly.movers,i)
end
end
local target=root or ch
local okDesc,desc=pcall(target.GetDescendants,target)
if not okDesc or type(desc)~="table" then
return
end
for _,d in ipairs(desc)do
if not fly.seen[d]then
local prop=nil
if d:IsA("BodyVelocity")then
prop="Velocity"
elseif d:IsA("LinearVelocity")then
prop="VectorVelocity"
end
if prop then
local okCur,cur=pcall(getProp,d,prop)
if okCur and typeof(cur)=="Vector3" then
local e={
inst=d,
prop=prop,
base=cur,
applied=cur,
internal=false,
conn=nil,
}
fly.seen[d]=e
fly.movers[#fly.movers+1]=e
flyConnect(e)
end
end
end
end
end
local function flyTick(ch,hum,dt)
local fly=Speed._fly
local root=ch and ch:FindFirstChild("HumanoidRootPart")
local flying=flyIsFlying(ch,hum,root)
fly.flying=flying
if not flying then
for i=#fly.movers,1, -1 do
local e=fly.movers[i]
local inst=e.inst
if not inst or inst.Parent==nil then
if e.conn then
pcall(function()
e.conn:Disconnect()
end)
end
fly.seen[inst]=nil
table.remove(fly.movers,i)
else
local okCur,cur=pcall(function()
return inst[e.prop]
end)
if okCur and typeof(cur)=="Vector3" then
if e.applied and(cur - e.applied).Magnitude<0.5 then
if e.base and(e.applied - e.base).Magnitude>0.01 then
e.internal=true
pcall(function()
inst[e.prop]=e.base
end)
e.internal=false
end
e.applied=e.base or cur
else
e.base=cur
e.applied=cur
end
end
end
end
fly.scanAccum=0
return
end
fly.scanAccum=fly.scanAccum+(dt or 0)
if fly.scanAccum>=0.2 or#fly.movers==0 then
fly.scanAccum=0
flyScan(ch,root)
end
local mult=sCurrent
for i=#fly.movers,1, -1 do
local e=fly.movers[i]
local inst=e.inst
if not inst or inst.Parent==nil then
if e.conn then
pcall(function()
e.conn:Disconnect()
end)
end
fly.seen[inst]=nil
table.remove(fly.movers,i)
else
local okCur,cur=pcall(getProp,inst,e.prop)
if okCur and typeof(cur)=="Vector3" then
if not e.applied or(cur - e.applied).Magnitude>0.01 then
e.base=cur
end
local want=e.base*mult
if(cur - want).Magnitude>0.05 then
e.internal=true
pcall(setProp,inst,e.prop,want)
e.internal=false
e.applied=want
fly.writes=fly.writes+1
else
e.applied=cur
end
end
end
end
end
local dashVelocityState={char=nil,base=Vector3.zero,applied=nil,factor=1.0}
function Speed.dashFrame(dt)
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
local root=ch and ch:FindFirstChild("HumanoidRootPart")
if not(ch and hum and root) or hum.PlatformStand==true or Speed.isActionLocked(ch,hum) then
 dashVelocityState.char=nil; dashVelocityState.applied=nil; dashVelocityState.factor=1.0
 return
end
if not sGlobalModule then
local okG,g=pcall(require,game.ReplicatedStorage.Global)
if okG and type(g)=="table" then sGlobalModule=g end
end
local dodging=false
if sGlobalModule then
 dodging=sGlobalModule.Dodging==true
else
 local ld=tonumber(ch:GetAttribute("LastDash"))
 if ld then
  local now=workspace:GetServerTimeNow()
  dodging=now>=ld-0.05 and (now-ld)<=0.4
 end
end
if not dodging then
 dashVelocityState.char=nil; dashVelocityState.applied=nil; dashVelocityState.factor=1.0
 return
end
local dragonF=ch:FindFirstChild("DragonFEnded")
if dragonF and dragonF:IsA("BoolValue") and dragonF.Value==false then
 dashVelocityState.char=nil; dashVelocityState.applied=nil; dashVelocityState.factor=1.0
 return
end
local multiplier=1.0
if State.speedEnabled==true then
 multiplier=math.clamp(tonumber(State.speedDashMultiplier)or 1.0,1.0,SPEED_MAX)
end
local power=math.clamp(tonumber(State.dashPower)or 0,0,80)
local customMultiplier=power>0.001 and (1.0+power/40) or 1.0
local target=math.clamp(multiplier*customMultiplier*Speed.getBoostMult(),1.0,SPEED_DASH_CAP)
local v=root.AssemblyLinearVelocity
local horizontal=Vector3.new(v.X,0,v.Z)
if horizontal.Magnitude<4 then
 dashVelocityState.char=ch; dashVelocityState.base=horizontal; dashVelocityState.applied=nil
 dashVelocityState.factor=1.0
 return
end
if dashVelocityState.char~=ch or dashVelocityState.applied==nil then
 dashVelocityState.char=ch
 dashVelocityState.base=horizontal
 dashVelocityState.factor=1.0
else
 -- If the game changed dash velocity since our previous frame, treat that as
 -- a new native velocity and remove our previous multiplier before smoothing.
 local delta=(horizontal-dashVelocityState.applied).Magnitude
 if delta>math.max(0.75,horizontal.Magnitude*0.06) then
  dashVelocityState.base=horizontal/math.max(dashVelocityState.factor,1.0)
 end
end
local frameDt=math.clamp(tonumber(dt)or (1/60),0,0.1)
local alpha=1-math.exp(-frameDt*14)
dashVelocityState.factor=dashVelocityState.factor+(target-dashVelocityState.factor)*alpha
if math.abs(dashVelocityState.factor-target)<0.002 then dashVelocityState.factor=target end
local desired=dashVelocityState.base*dashVelocityState.factor
if (horizontal-desired).Magnitude>0.05 then
 pcall(setVelocity,root,Vector3.new(desired.X,v.Y,desired.Z))
 dashVelocityState.applied=desired
 Speed._info.dashWrites=(Speed._info.dashWrites or 0)+1
else
 dashVelocityState.applied=horizontal
end
end
Speed._dashAttr={char=nil,base=nil,applied=nil,target=nil}
function Speed.restoreDashAttr()
local info=Speed._dashAttr
local ch=info.char
if ch and info.base~=nil then
local cur=tonumber(ch:GetAttribute("DashLength"))
if info.applied and cur and math.abs(cur - info.applied)<0.05 then
pcall(function()
ch:SetAttribute("DashLength",info.base)
end)
end
end
info.char=nil
info.base=nil
info.applied=nil
info.target=nil
end
local function dashAttrTick(dt)
local info=Speed._dashAttr
local power=math.clamp(tonumber(State.dashPower)or 0,0,80)
local boostOn=Speed.isBoostHeld()
if State.speedEnabled~=true and not boostOn and power<=0.001 and info.applied==nil then return end
local ch=LocalPlayer.Character
if info.char~=ch then
Speed.restoreDashAttr()
info.char=ch
end
if not ch then return end
local cur=tonumber(ch:GetAttribute("DashLength"))
if cur==nil then cur=0 end
if info.base==nil then
info.base=cur
elseif info.applied and math.abs(cur-info.applied)>0.10 then
 info.base=cur
end
local wantMult=1.0
if State.speedEnabled==true then
 wantMult=math.clamp(tonumber(State.speedDashMultiplier)or 1.0,1.0,SPEED_MAX)
end
wantMult=wantMult*Speed.getBoostMult()
local extraLen=power>0.001 and power or 0
local active=wantMult>1.0005 or extraLen>0.5
local target=info.base+extraLen+(90+info.base)*(wantMult-1)
info.target=active and target or info.base
local source=info.applied or cur
local frameDt=math.clamp(tonumber(dt)or (1/60),0,0.1)
local alpha=1-math.exp(-frameDt*12)
local nextValue=source+(info.target-source)*alpha
if math.abs(nextValue-info.target)<0.05 then nextValue=info.target end
if math.abs(cur-nextValue)>0.01 then
 pcall(function() ch:SetAttribute("DashLength",nextValue) end)
end
if active or math.abs(nextValue-info.base)>0.05 then
 info.applied=nextValue
else
 info.applied=nil
 info.target=nil
end
end
function Speed.uninstallHook()
pcall(flyRestoreAll)
pcall(Speed.restoreDashAttr)
if sEngaged then
sEngaged=false
sCurrent=1.0
local hum=sHum
if hum and hum.Parent then
sInternal=true
pcall(setWalkSpeed,hum,sBase)
sInternal=false
sApplied=sBase
end
end
dropConn()
sHum=nil
end
function Speed.installHook(hum)
hum=hum or(LocalPlayer.Character and LocalPlayer.Character:FindFirstChildOfClass("Humanoid"))
if not hum then
return false
end
if sBound and sHum==hum and sConn then
return true
end
dropConn()
local ok,conn=pcall(function()
return hum:GetPropertyChangedSignal("WalkSpeed"):Connect(onWalkSpeedChanged)
end)
if ok and conn then
sConn=conn
sBound=true
sHum=hum
sError=nil
return true
end
sError=tostring(conn)
sBound=false
return false
end
local function speedTick(dt)
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
if hum~=sHum then
pcall(flyRestoreAll)
dropConn()
sHum=hum
sEngaged=false
sCurrent=1.0
sApplied=0
if hum then
sBase=hum.WalkSpeed
sApplied=hum.WalkSpeed
end
end
if not hum then
return
end
if State.speedEnabled~=true and not sEngaged and not Speed.isBoostHeld()then
return
end
local root=ch:FindFirstChild("HumanoidRootPart")
local flying=flyIsFlying(ch,hum,root)
local swimming=false
if not flying then
local okSt,humState=pcall(function()
return hum:GetState()
end)
if okSt and humState==Enum.HumanoidStateType.Swimming then
swimming=true
else
if not sGlobalModule then
local okG,g=pcall(function()
return require(game.ReplicatedStorage.Global)
end)
if okG and type(g)=="table" then
sGlobalModule=g
end
end
if sGlobalModule and sGlobalModule.Swimming==true then
swimming=true
end
end
end
local mode=flying and "fly" or(swimming and "swim" or "run")
local boostHeld=Speed.isBoostHeld()
local modeMult=1.0
local boostMult=1.0
if State.speedEnabled==true then
if mode=="fly" then
modeMult=math.clamp(tonumber(State.speedFlyMultiplier)or 1.0,1.0,SPEED_MAX)
elseif mode=="swim" then
modeMult=math.clamp(tonumber(State.speedSwimMultiplier)or 1.0,1.0,SPEED_MAX)
else
local factor=tonumber(State.speedFactor)
if factor and factor>0 then
modeMult=math.clamp(factor/math.max(sBase,1),1.0,SPEED_FACTOR_MULT_MAX)
else
modeMult=math.clamp(tonumber(State.speedRunMultiplier)or 1.0,1.0,SPEED_MAX)
end
end
end
if boostHeld then
boostMult=Speed.getBoostMult()
end
local target=modeMult*boostMult
Speed._info.mode=mode
Speed._info.modeMult=modeMult
Speed._info.boostHeld=boostHeld
Speed._info.boostMult=boostMult
Speed._info.target=target
local rate=SPEED_RAMP_RATE
if boostHeld and target>sCurrent then
rate=12.0
elseif target<sCurrent - 1.2 then
rate=10.0
end
local alpha=1 - math.exp(-(dt or 0.016)*rate)
if math.abs(sCurrent - target)<0.002 then
sCurrent=target
else
sCurrent=sCurrent+(target - sCurrent)*alpha
end
if target<=1.0005 and sCurrent<=1.003 then
if sEngaged then
sEngaged=false
sCurrent=1.0
sInternal=true
pcall(setWalkSpeed,hum,sBase)
sInternal=false
sApplied=sBase
end
pcall(flyRestoreAll)
dropConn()
return
end
if Speed.isActionLocked(ch,hum)then
sApplied=hum.WalkSpeed
pcall(flyRestoreAll)
return
end
if not sEngaged then
sBase=hum.WalkSpeed
sApplied=hum.WalkSpeed
sCurrent=1.0
sEngaged=true
end
if not sBound or sHum~=hum or not sConn then
Speed.installHook(hum)
end
local actual=hum.WalkSpeed
if actual~=sApplied then
if actual<=0.01 and sHoldBase>0.01 then
sBase=sHoldBase
actual=sApplied
else
sBase=actual
end
sGameWrites=sGameWrites+1
end
local want=sBase*sCurrent
if math.abs(actual - want)>0.01 then
sInternal=true
pcall(setWalkSpeed,hum,want)
sInternal=false
sApplied=want
else
sApplied=actual
end
local okFly,errFly=pcall(flyTick,ch,hum,dt)
if not okFly then
Speed._fly.error=tostring(errFly)
end
end
local sJumpReqAt=0
local sJumpPending=false
local sLastGameJump=0
local sLastExtraJump=0
local sExtraJumps=0
local sJumpConns={}
local sJumpFlip=false
local sJumpError=nil
local function extraJump()
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
local root=ch and ch:FindFirstChild("HumanoidRootPart")
if not hum or not root or hum.Health<=0 or hum.Sit then
return false
end
if hum.FloorMaterial~=Enum.Material.Air then
return false
end
local state=hum:GetState()
if state==Enum.HumanoidStateType.Seated or state==Enum.HumanoidStateType.Swimming then
return false
end
local stun=ch:FindFirstChild("Stun")
if stun and stun.Value>0 then
return false
end
local busy=ch:FindFirstChild("Busy")
if busy and busy.Value and not ch:GetAttribute("NoTransform")then
return false
end
local okG,global=pcall(function()
return require(game.ReplicatedStorage.Global)
end)
if okG and type(global)=="table" and(global.Swimming or global.Dodging)then
return false
end
local jumpPower=hum.JumpPower
if type(jumpPower)~="number" or jumpPower<=0 then
jumpPower=50
end
local raceVal=nil
pcall(function()
local data=LocalPlayer:FindFirstChild("Data")
local race=data and data:FindFirstChild("Race")
raceVal=race and race.Value or nil
end)
local yVel=jumpPower*(raceVal~="Skypiea" and 1.5 or 1.4)
root.AssemblyLinearVelocity=Vector3.new(root.AssemblyLinearVelocity.X,yVel,root.AssemblyLinearVelocity.Z)
sJumpFlip=not sJumpFlip
local animName=sJumpFlip and "SkyJump1" or "SkyJump2"
pcall(function()
local util=require(game.ReplicatedStorage.Util)
local track=util.Anims:Get(ch,animName)
if track then
track:Play(0.1,nil,1.65)
end
end)
pcall(function()
local effect=require(game.ReplicatedStorage.Effect).new("Shared.Dodge")
if effect and effect.replicate then
effect:replicate({
Direction=Vector3.new(0,1,0),
Multiplier=0.7,
Duration=0.17,
HRP=root,
Humanoid=hum,
})
end
end)
if state~=Enum.HumanoidStateType.Running then
pcall(function()
hum:ChangeState(Enum.HumanoidStateType.Running)
end)
end
sExtraJumps=sExtraJumps+1
return true
end
function Speed.jumpHigh()
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
local root=ch and(ch:FindFirstChild("HumanoidRootPart")or ch:FindFirstChild("UpperTorso")or ch:FindFirstChild("Torso"))
if not hum or not root or hum.Health<=0 or hum.Sit then
return false,"no character"
end
local stun=ch:FindFirstChild("Stun")
if stun and(tonumber(stun.Value)or 0)>0 then
return false,"stunned"
end
local jumpPower=hum.JumpPower
if type(jumpPower)~="number" or jumpPower<=0 then
jumpPower=50
end
local mult=math.clamp(tonumber(State.jumpHeight)or 2.5,1.2,4.0)
local yVel=jumpPower*1.5*math.sqrt(mult)
local v=root.AssemblyLinearVelocity
pcall(setVelocity,root,Vector3.new(v.X,yVel,v.Z))
Speed.lastJumpAt=os.clock()
sJumpFlip=not sJumpFlip
local animName=sJumpFlip and "SkyJump1" or "SkyJump2"
pcall(function()
local util=require(game.ReplicatedStorage.Util)
local track=util.Anims:Get(ch,animName)
if track then
track:Play(0.1,nil,1.65)
end
end)
pcall(function()
local effect=require(game.ReplicatedStorage.Effect).new("Shared.Dodge")
if effect and effect.replicate then
effect:replicate({
Direction=Vector3.new(0,1,0),
Multiplier=0.7,
Duration=0.17,
HRP=root,
Humanoid=hum,
})
end
end)
local state=hum:GetState()
if state~=Enum.HumanoidStateType.Running and state~=Enum.HumanoidStateType.Jumping and state~=Enum.HumanoidStateType.Freefall then
pcall(function()
hum:ChangeState(Enum.HumanoidStateType.Running)
end)
end
return true
end
function Speed.superJump()
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
local root=ch and(ch:FindFirstChild("HumanoidRootPart")or ch:FindFirstChild("UpperTorso")or ch:FindFirstChild("Torso"))
if not hum or not root or hum.Health<=0 or hum.Sit then
return false,"no character"
end
local stun=ch:FindFirstChild("Stun")
if stun and(tonumber(stun.Value)or 0)>0 then
return false,"stunned"
end
local power=math.clamp(tonumber(State.superJumpPower)or 330,100,900)
local v=root.AssemblyLinearVelocity
pcall(setVelocity,root,Vector3.new(v.X*0.35,power,v.Z*0.35))
Speed.lastJumpAt=os.clock()
sJumpFlip=not sJumpFlip
local animName=sJumpFlip and "SkyJump1" or "SkyJump2"
pcall(function()
local util=require(game.ReplicatedStorage.Util)
local track=util.Anims:Get(ch,animName)
if track then
track:Play(0.1,nil,1.65)
end
end)
pcall(function()
local effect=require(game.ReplicatedStorage.Effect).new("Shared.Dodge")
if effect and effect.replicate then
effect:replicate({
Direction=Vector3.new(0,1,0),
Multiplier=0.7,
Duration=0.17,
HRP=root,
Humanoid=hum,
})
end
end)
local state=hum:GetState()
if state~=Enum.HumanoidStateType.Running and state~=Enum.HumanoidStateType.Jumping and state~=Enum.HumanoidStateType.Freefall then
pcall(function()
hum:ChangeState(Enum.HumanoidStateType.Running)
end)
end
return true
end
local function onJumpRequest()
if State.infiniteJumps~=true then
sJumpPending=false
return
end
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
if not hum or hum.Health<=0 then
return
end
if hum.FloorMaterial~=Enum.Material.Air then
return
end
local state=hum:GetState()
if state==Enum.HumanoidStateType.Seated or state==Enum.HumanoidStateType.Swimming then
return
end
sJumpPending=true
sJumpReqAt=os.clock()
end
local function jumpsTick()
if State.infiniteJumps~=true and not sJumpPending and sExtraJumps==0 then
return
end
local now=os.clock()
if State.infiniteJumps~=true then
sJumpPending=false
elseif sJumpPending and now - sJumpReqAt>=0.10 then
sJumpPending=false
if sLastGameJump<sJumpReqAt - 0.06 and now - sLastExtraJump>=0.28 then
local ch0=LocalPlayer.Character
local root0=ch0 and ch0:FindFirstChild("HumanoidRootPart")
local vy=root0 and root0.AssemblyLinearVelocity.Y or 0
if vy<40 then
local ok,did=pcall(extraJump)
if ok then
if did then
sLastExtraJump=os.clock()
end
else
sJumpError=tostring(did)
end
end
end
end
if sExtraJumps~=0 then
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
if hum and hum.FloorMaterial~=Enum.Material.Air then
sExtraJumps=0
end
end
end
function Speed.startJumps()
if#sJumpConns>0 then
return
end
local ok,err=pcall(function()
local rs=game:GetService("ReplicatedStorage")
local function markGameJump()
sLastGameJump=os.clock()
end
for _,name in ipairs({"PlayerSkyJumped","PlayerDoubleJumped"})do
local ev=rs:FindFirstChild(name)
if ev and ev:IsA("BindableEvent")then
sJumpConns[#sJumpConns+1]=ev.Event:Connect(markGameJump)
end
end
sJumpConns[#sJumpConns+1]=UserInputService.JumpRequest:Connect(onJumpRequest)
local events=rs:FindFirstChild("Events")
local cdEv=events and events:FindFirstChild("PlaySkillCooldownAnimation")
if cdEv and cdEv:IsA("BindableEvent")then
sJumpConns[#sJumpConns+1]=cdEv.Event:Connect(function()
Speed.selfCastUntil=os.clock()+2.5
end)
end
end)
if not ok then
sJumpError=tostring(err)
end
end
function Speed.stopJumps()
for _,conn in ipairs(sJumpConns)do
pcall(function()
conn:Disconnect()
end)
end
sJumpConns={}
sJumpPending=false
end
function Speed.jumpsState()
return{
extraJumps=sExtraJumps,
pending=sJumpPending,
error=sJumpError,
}
end
function Speed.update(dt)
local ok,err=pcall(speedTick,dt)
if not ok then
sError=tostring(err)
end
local okA,errA=pcall(dashAttrTick,dt)
if not okA then
sError=tostring(errA)
end
local okJ,errJ=pcall(jumpsTick)
if not okJ then
sJumpError=tostring(errJ)
end
end
Speed.uiLabel=nil
Speed.lastUiText=""
Speed.boostUiLabel=nil
Speed.lastBoostUiText=""
function Speed.refreshLabel()
local label=Speed.uiLabel
if not label then
return
end
local s=Speed.getState()
local bl=Speed.boostUiLabel
if bl then
local btxt=string.format("Boost: %s - %.2fx",s.boostHeld and "ON" or "OFF",tonumber(State.speedBoostMultiplier)or 2.0)
if btxt~=Speed.lastBoostUiText then
if pcall(bl.Set,bl,btxt)then
Speed.lastBoostUiText=btxt
end
end
end
local text
if not s.hooked then
if s.error then
text="Unavailable - " .. s.error
elseif s.enabled and s.target<=1.005 then
text="Idle - this mode's speed is 1.0x"
else
text="Waiting for character"
end
elseif s.enabled or s.boostHeld then
local base=math.floor(s.base+0.5)
local applied=math.floor(s.applied+0.5)
local modeLabel=s.mode=="fly" and "Fly" or(s.mode=="swim" and "Swim" or "Run")
local prefix=(s.boostHeld and "BOOST " or "").. modeLabel .. " "
if math.abs(s.current - s.target)>0.03 then
text=string.format("Easing - %.2fx → %.1fx - %d → %d studs/s",s.current,s.target,base,applied)
else
text=string.format("%s%.1fx - %d → %d studs/s",prefix,s.target,base,applied)
end
elseif s.engaged then
text="Easing back to normal…"
else
text="Off"
end
if text~=Speed.lastUiText then
if pcall(label.Set,label,text)then
Speed.lastUiText=text
end
end
end
end
Lock.TerrainWalk={
part=nil,
mode=nil,
planeY=0,
accum=0,
err=nil,
waterY=nil,
lavaTop=nil,
swimMod=nil,
swimTried=false,
}
do
local TW=Lock.TerrainWalk
local twGlobal=nil
local twGlobalTried=false
local function destroyPart()
local p=TW.part
TW.part=nil
if p then
pcall(function()
p:Destroy()
end)
end
end
local function ensurePart()
local p=TW.part
if p and p.Parent then
return p
end
local ok,res=pcall(function()
local np=Instance.new("Part")
np.Name="RoseXiterSurfaceWalk"
np.Anchored=true
np.CanCollide=true
np.CanTouch=false
np.CanQuery=false
np.Transparency=1
np.Size=Vector3.new(24,6,24)
np.TopSurface=Enum.SurfaceType.Smooth
np.BottomSurface=Enum.SurfaceType.Smooth
np.Material=Enum.Material.SmoothPlastic
np.CastShadow=false
np.Parent=workspace
return np
end)
if not ok or not res then
TW.err=tostring(res)
return nil
end
TW.part=res
return res
end
local function movePart(x,y,z)
local p=TW.part
if not p or not p.Parent then
TW.part=nil
return false
end
local ok=pcall(function()
p.CFrame=CFrame.new(x,y,z)
end)
if not ok then
destroyPart()
return false
end
return true
end
function TW._waterSurface(ch,pos)
if not TW.swimTried then
TW.swimTried=true
local okM,m=pcall(require,game.ReplicatedStorage.Util.SwimSurface)
if okM and type(m)=="table" and type(m.get)=="function" then
TW.swimMod=m
end
end
local m=TW.swimMod
if m then
local okI,h=pcall(m.get,ch,pos)
if okI and type(h)=="number" and h> -9000 then
return h
end
end
if not twGlobalTried then
twGlobalTried=true
local okG,g=pcall(require,game.ReplicatedStorage.Global)
if okG and type(g)=="table" then
twGlobal=g
end
end
if twGlobal and type(twGlobal.getWaterHeightAtVector)=="function" then
local okH,h=pcall(twGlobal.getWaterHeightAtVector,pos)
if okH and type(h)=="number" then
return h
end
end
return nil
end
function TW._isLava(p)
if not p or p==TW.part then
return false
end
local okP,isPart=pcall(function()
return p:IsA("BasePart")
end)
if not okP or not isPart then
return false
end
local anc=p.Parent
for _=1,4 do
if not anc or anc==workspace then
break
end
local an=string.lower(anc.Name)
if an=="lava" or an=="magma" or string.find(an,"magma",1,true)then
return true
end
anc=anc.Parent
end
local okM,mat=pcall(function()
return p.Material
end)
if okM and mat==Enum.Material.CrackedLava then
return true
end
local okT,tag=pcall(function()
return p:HasTag("CalderaLava")
end)
if okT and tag then
return true
end
local okN,nm=pcall(function()
return string.lower(p.Name)
end)
if not okN then
return false
end
if string.find(nm,"lavaside",1,true)or string.find(nm,"lavarock",1,true)or string.find(nm,"lavaedge",1,true)then
return false
end
return string.find(nm,"lava",1,true)~=nil or string.find(nm,"magma",1,true)~=nil
end
function TW._lavaTop(rp,ch)
local okR,res=pcall(function()
local params=RaycastParams.new()
params.FilterType=Enum.RaycastFilterType.Exclude
params.FilterDescendantsInstances={ch,TW.part}
return workspace:Raycast(rp,Vector3.new(0, -40,0),params)
end)
local ray=okR and res or nil
if ray then
if ray.Material==Enum.Material.CrackedLava or TW._isLava(ray.Instance)then
return ray.Position.Y
end
if(ray.Position - rp).Magnitude<=12 then
return nil
end
end
local bestTop=nil
local okO,parts=pcall(function()
local params=OverlapParams.new()
params.FilterType=Enum.RaycastFilterType.Exclude
params.FilterDescendantsInstances={ch,TW.part}
params.MaxParts=80
return workspace:GetPartBoundsInRadius(rp,15,params)
end)
if okO and type(parts)=="table" then
for _,p in ipairs(parts)do
if p~=TW.part and TW._isLava(p)then
local topY=(p.CFrame*CFrame.new(0,p.Size.Y*0.5,0)).Position.Y
if rp.Y>=topY - 2.0 and rp.Y<=topY+18 then
if not bestTop or topY>bestTop then
bestTop=topY
end
end
end
end
end
if bestTop and ray and ray.Position.Y>=bestTop - 0.5 then
return nil
end
return bestTop
end
function TW.stop()
destroyPart()
TW.mode=nil
TW.waterY=nil
TW.lavaTop=nil
end
function TW.update(dt)
local noDmg=State.noTerrainDamage==true
local onWater=State.walkOnWater==true or noDmg
local onLava=State.walkOnLava==true or noDmg
if not onWater and not onLava then
if TW.part or TW.mode then
destroyPart()
TW.mode=nil
end
TW.waterY=nil
TW.lavaTop=nil
TW.guardChar=nil
TW.guardHealth=nil
return
end
local ch=LocalPlayer.Character
local hum=ch and ch:FindFirstChildOfClass("Humanoid")
local root=ch and(ch:FindFirstChild("HumanoidRootPart")or ch:FindFirstChild("UpperTorso")or ch:FindFirstChild("Torso"))
if not hum or not root or hum.Health<=0 then
destroyPart()
TW.mode=nil
TW.waterY=nil
TW.lavaTop=nil
TW.guardChar=nil
TW.guardHealth=nil
return
end
local rp=root.Position
TW.accum=TW.accum+(dt or 0)
if TW.accum>=0.04 then
TW.accum=0
if onWater then
TW.waterY=TW._waterSurface(ch,rp)
else
TW.waterY=nil
end
if onLava then
TW.lavaTop=TW._lavaTop(rp,ch)
else
TW.lavaTop=nil
end
end
if noDmg then
if TW.guardChar~=ch then
TW.guardChar=ch
TW.guardHealth=hum.Health
end
local inWater=TW.waterY~=nil and(rp.Y<=TW.waterY+2.5 or(TW.mode=="water" and rp.Y<=TW.waterY+6.5))
local inLava=TW.lavaTop~=nil and(rp.Y<=TW.lavaTop+3.2 or(TW.mode=="lava" and rp.Y<=TW.lavaTop+9))
if(inWater or inLava)and type(TW.guardHealth)=="number" and hum.Health<TW.guardHealth and TW.guardHealth>0 then
pcall(function()
hum.Health=TW.guardHealth
end)
else
TW.guardHealth=hum.Health
end
else
TW.guardChar=nil
TW.guardHealth=nil
end
local desired,planeY=nil,nil
local wy,lt=TW.waterY,TW.lavaTop
if onWater and wy then
local maxY=(TW.mode=="water")and(wy+30)or(wy+15)
if rp.Y<=maxY and rp.Y>=wy - 25 then
desired="water"
planeY=wy - 2.0
end
end
if onLava and lt and rp.Y>=lt - 2.0 and rp.Y<=((TW.mode=="lava")and(lt+30)or(lt+18))then
desired="lava"
planeY=lt - 1.0
end
if desired then
if TW.mode~=desired or not TW.part or TW.part.Parent==nil then
destroyPart()
TW.mode=nil
if ensurePart()then
TW.mode=desired
end
end
if TW.mode~=nil and TW.part then
TW.planeY=planeY
if not movePart(rp.X,TW.planeY,rp.Z)then
TW.mode=nil
end
end
elseif TW.mode~=nil then
destroyPart()
TW.mode=nil
end
end
function TW.getState()
return{
mode=TW.mode,
active=TW.part~=nil and TW.part.Parent~=nil,
planeY=TW.planeY,
waterY=TW.waterY,
lavaTop=TW.lavaTop,
walkOnWater=State.walkOnWater==true,
walkOnLava=State.walkOnLava==true,
noTerrainDamage=State.noTerrainDamage==true,
err=TW.err,
}
end
end
local Combat={}
-- Client-side no-stun recovery.
-- This handles locally writable stun markers and local humanoid ragdoll/lock states.
-- Server-authoritative stun and knockback may still override client changes.
local nsStun=nil
local nsChar=nil
local nsHum=nil
local nsUntil=0
local nsZeroed=0
local nsRestored=0
local nsError=nil
local nsMove={moverCount=0,zeroed=0,busy=0,plat=0,jumps=0}
local nsBaseline={walkSpeed=16,jumpPower=50,jumpHeight=7.2,autoRotate=true}
local nsLastDetect=0

local function nsRememberMovement(hum)
    if not hum then return end
    pcall(function()
        if hum.WalkSpeed>1 then nsBaseline.walkSpeed=hum.WalkSpeed end
        if hum.UseJumpPower then
            if hum.JumpPower>1 then nsBaseline.jumpPower=hum.JumpPower end
        elseif hum.JumpHeight>1 then
            nsBaseline.jumpHeight=hum.JumpHeight
        end
        if hum.AutoRotate then nsBaseline.autoRotate=true end
    end)
end

local function nsDropConns()
    nsStun=nil
    nsChar=nil
    nsHum=nil
    nsUntil=0
    nsLastDetect=0
end

local function nsClearMarker(obj)
    if not obj then return false end
    local ok,value=pcall(function()
        if obj:IsA("BoolValue") then return obj.Value end
        if obj:IsA("NumberValue") or obj:IsA("IntValue") then return obj.Value end
        return nil
    end)
    if not ok then return false end
    if type(value)=="boolean" and value then
        local wrote=pcall(function() obj.Value=false end)
        return wrote
    elseif type(value)=="number" and value>0 then
        local wrote=pcall(function() obj.Value=0 end)
        return wrote
    end
    return false
end

local function nsClearStunAttributes(inst)
    if not inst then return false end
    local changed=false
    local ok,attrs=pcall(function() return inst:GetAttributes() end)
    if not ok or type(attrs)~="table" then return false end
    for name,value in pairs(attrs) do
        local key=string.lower(tostring(name))
        if string.find(key,"stun",1,true) or string.find(key,"ragdoll",1,true) then
            if type(value)=="boolean" and value then
                if pcall(function() inst:SetAttribute(name,false) end) then changed=true end
            elseif type(value)=="number" and value>0 then
                if pcall(function() inst:SetAttribute(name,0) end) then changed=true end
            end
        end
    end
    return changed
end

local function nsTick()
    if State.noStun~=true then
        nsStun=nil
        nsChar=nil
        nsHum=nil
        nsUntil=0
        nsError=nil
        return
    end

    local ch=LocalPlayer and LocalPlayer.Character
    local hum=ch and ch:FindFirstChildOfClass("Humanoid")
    if not ch or not hum or hum.Health<=0 then
        nsStun=nil
        nsChar=ch
        nsHum=hum
        nsUntil=0
        return
    end

    if nsChar~=ch or nsHum~=hum then
        nsChar=ch
        nsHum=hum
        nsBaseline={walkSpeed=16,jumpPower=50,jumpHeight=7.2,autoRotate=true}
        nsRememberMovement(hum)
        nsStun=nil
    else
        nsRememberMovement(hum)
    end

    local detected=false
    local changed=false

    -- Some combat scripts only stun by setting movement properties to zero,
    -- without creating a BoolValue/attribute named Stun.
    pcall(function()
        if (hum.WalkSpeed<=1 and nsBaseline.walkSpeed>1)
            or (hum.UseJumpPower and hum.JumpPower<=1 and nsBaseline.jumpPower>1)
            or ((not hum.UseJumpPower) and hum.JumpHeight<=1 and nsBaseline.jumpHeight>1) then
            detected=true
        end
    end)

    -- Search the whole character, not just a direct child named "Stun".
    local descendants={}
    pcall(function() descendants=ch:GetDescendants() end)
    for _,obj in ipairs(descendants) do
        local name=string.lower(tostring(obj.Name or ""))
        if string.find(name,"stun",1,true) or string.find(name,"ragdoll",1,true) then
            local ok,value=pcall(function()
                if obj:IsA("BoolValue") or obj:IsA("NumberValue") or obj:IsA("IntValue") then
                    return obj.Value
                end
                return nil
            end)
            if ok and ((type(value)=="boolean" and value) or (type(value)=="number" and value>0)) then
                detected=true
                if nsClearMarker(obj) then changed=true end
                nsStun=obj
            end
        end
    end

    if nsClearStunAttributes(ch) then
        detected=true
        changed=true
    end
    if nsClearStunAttributes(hum) then
        detected=true
        changed=true
    end
    if nsClearStunAttributes(LocalPlayer) then
        detected=true
        changed=true
    end

    local stateOk,state=pcall(function() return hum:GetState() end)
    if stateOk and (
        state==Enum.HumanoidStateType.PlatformStanding
        or state==Enum.HumanoidStateType.Ragdoll
        or state==Enum.HumanoidStateType.Physics
    ) then
        detected=true
        if pcall(function() hum.PlatformStand=false end) then changed=true end
        pcall(function() hum:ChangeState(Enum.HumanoidStateType.GettingUp) end)
        nsMove.plat=(nsMove.plat or 0)+1
    end

    -- Restore movement only when a stun/ragdoll marker was actually detected.
    if detected then
        nsLastDetect=os.clock()
        pcall(function()
            if hum.WalkSpeed<=1 and nsBaseline.walkSpeed>1 then
                hum.WalkSpeed=nsBaseline.walkSpeed
                changed=true
            end
            if hum.UseJumpPower then
                if hum.JumpPower<=1 and nsBaseline.jumpPower>1 then
                    hum.JumpPower=nsBaseline.jumpPower
                    changed=true
                end
            elseif hum.JumpHeight<=1 and nsBaseline.jumpHeight>1 then
                hum.JumpHeight=nsBaseline.jumpHeight
                changed=true
            end
            if hum.AutoRotate==false and nsBaseline.autoRotate~=false then
                hum.AutoRotate=true
                changed=true
            end
        end)
    end

    if detected then
        nsStun=nsStun or hum
        nsUntil=os.clock()+0.2
        if changed then nsZeroed=nsZeroed+1 else nsRestored=nsRestored+1 end
    elseif nsStun==nil then
        nsStun=hum
    end
    nsError=nil
end
do
local HB_MIN=4
local HB_MAX=100
local HB_UPDATE=0.1
local teamLastError=nil
local teamLastResult=nil
function Combat.getTeam()
local team=LocalPlayer.Team
return team and team.Name or "None"
end
function Combat.switchTeam(teamName)
if teamName~="Pirates" and teamName~="Marines" then
teamLastError="invalid team"
return false,teamLastError
end
local ok,result=pcall(function()
local rs=game:GetService("ReplicatedStorage")
local remotes=rs:FindFirstChild("Remotes")
local commF=remotes and remotes:FindFirstChild("CommF_")
if not commF then
return nil
end
return commF:InvokeServer("SetTeam2",teamName)
end)
if not ok then
teamLastError=tostring(result)
return false,teamLastError
end
teamLastResult=result
if result==nil then
teamLastError="team remote unavailable or timed out"
return false,teamLastError
end
teamLastError=nil
if result==0 then
return true,result
end
return false,result
end
function Combat.getTeamState()
return{
team=Combat.getTeam(),
lastResult=teamLastResult,
error=teamLastError,
}
end
Combat.uiTeam=nil
Combat.uiTeamStatus=nil
Combat.lastTeamText=""
Combat.lastTeamStatusText=""
Combat.teamStatus=nil
function Combat.update(dt)
if Lock.isFree()then
return
end
local okN,errN=pcall(nsTick)
if not okN then
nsError=tostring(errN)
end
local okH,errH=pcall(hbTick,dt)
if not okH then
hbError=tostring(errH)
end
if Combat.BuddyBuff then
local okB,errB=pcall(Combat.BuddyBuff.tick,dt)
if not okB then
Lock.hbError="BuddyBuff.tick: " .. tostring(errB)
end
end
end
function Combat.restoreHitboxes()
hbDestroy()
end
function Combat.getHitboxPart()
return hbPart
end
function Combat.stop()
nsDropConns()
nsStun=nil
nsChar=nil
nsHum=nil
nsUntil=0
Speed.setHoldBase(0)
hbDestroy()
for _,conn in ipairs(hbEventConns)do
pcall(function()
conn:Disconnect()
end)
end
hbEventConns={}
hbEventsBound=false
hbPromptSet={}
hbChatHoldUntil=0
hbChatWasFocused=false
if Combat.BuddyBuff then
pcall(Combat.BuddyBuff.stop)
end
end
function Combat.getState()
return{
noStun=State.noStun==true,
noStunReady=nsStun~=nil,
noStunWindow=math.max(0,nsUntil - os.clock()),
stunZeroed=nsZeroed,
stunRestored=nsRestored,
noStunError=nsError,
comboMovers=nsMove.moverCount,
comboMoversZeroed=nsMove.zeroed,
comboBusyCleared=nsMove.busy,
comboPlatformCleared=nsMove.plat,
comboEscapeJumps=nsMove.jumps,
team=Combat.getTeam(),
teamLastResult=teamLastResult,
teamError=teamLastError,
hitboxEnabled=State.hitboxEnabled==true,
hitboxSize=State.hitboxSize,
hitboxCount=hbCount,
hitboxActive=hbPart~=nil and hbPart.Parent~=nil,
hitboxParent=hbPart and hbPart.Parent and hbPart.Parent.Name or nil,
hitboxError=hbError,
}
end
Combat.tab=nil
Combat.uiNoStun=nil
Combat.uiHitbox=nil
Combat.uiBuddy=nil
Combat.lastNoStunText=""
Combat.lastHitboxText=""
Combat.lastBuddyText=""
Combat.lastSpikeyText=""
function Combat.refreshLabel()
if Lock.isFree()then
return
end
local noStunLabel=Combat.uiNoStun
if noStunLabel then
local text
if nsError then
text="No stun - error: " .. nsError
elseif State.noStun==true then
if nsStun then
text="No stun - local recovery active (server stun may override)"
else
text="No stun - waiting for character"
end
else
text="No stun - off"
end
if text~=Combat.lastNoStunText then
if pcall(noStunLabel.Set,noStunLabel,text)then
Combat.lastNoStunText=text
end
end
end
local hitboxLabel=Combat.uiHitbox
if hitboxLabel then
local text
if hbError then
text="Hitbox - error: " .. hbError
elseif State.hitboxEnabled==true then
text=string.format("Hitbox - active - %d-stud attack box",math.floor((tonumber(State.hitboxSize)or 10)+0.5))
else
text="Hitbox - off"
end
if text~=Combat.lastHitboxText then
if pcall(hitboxLabel.Set,hitboxLabel,text)then
Combat.lastHitboxText=text
end
end
end
local teamLabel=Combat.uiTeam
if teamLabel then
local text="Current team: " .. Combat.getTeam()
if text~=Combat.lastTeamText then
if pcall(teamLabel.Set,teamLabel,text)then
Combat.lastTeamText=text
end
end
end
local teamStatus=Combat.uiTeamStatus
if teamStatus and Combat.teamStatus~=Combat.lastTeamStatusText then
local text=Combat.teamStatus or "Tap a team to switch."
if pcall(teamStatus.Set,teamStatus,text)then
Combat.lastTeamStatusText=text
end
end
local buddyLabel=Combat.uiBuddy
if buddyLabel and Combat.BuddyBuff and type(Combat.BuddyBuff.labelText)=="function" then
local text=Combat.BuddyBuff.labelText()
if text~=Combat.lastBuddyText then
if pcall(buddyLabel.Set,buddyLabel,text)then
Combat.lastBuddyText=text
end
end
end
local spikeyLabel=Combat.uiSpikey
if spikeyLabel and Combat.BuddyBuff and type(Combat.BuddyBuff.spikeyLabelText)=="function" then
local text=Combat.BuddyBuff.spikeyLabelText()
if text~=Combat.lastSpikeyText then
if pcall(spikeyLabel.Set,spikeyLabel,text)then
Combat.lastSpikeyText=text
end
end
end
end
end
Combat.BuddyBuff=nil
Combat.update=function()end
Combat.refreshLabel=function()end
Combat.stop=function()end
Combat.restoreHitboxes=function()end
Combat.getHitboxPart=function()
return nil
end
Combat.hasActivePrompt=function()
return false
end
Combat.getState=function()
return{
noStun=false,
noStunReady=false,
noStunWindow=0,
stunZeroed=0,
stunRestored=0,
noStunError=nil,
team=Combat.getTeam(),
hitboxEnabled=false,
hitboxSize=State.hitboxSize,
hitboxCount=0,
hitboxActive=false,
hitboxError=nil,
}
end
do
local TIMER_DURATION=30
local REFRESH_STEP=0.1
local guiService=game:GetService("GuiService")
local timerGui=nil
local timerLabel=nil
local timerPill=nil
local timerAccum=0
local timerWasActive=false
local timerChar=nil
local timerExpiry=nil
local timerStamp=nil
local timerLastText=""
local timerLastX=nil
local timerLastY=nil
local timerLastError=nil
local timerRemoteConn=nil
local timerEventActive=nil
local timerEventCount=0
local timerLastEventAt=nil
local timerEventSeenAt=nil
local timerLastEventRaw=nil
local timerLastSource="off"
local timerLastAttr=nil
local timerLastLabel=nil
local timerGlobalModule=nil
local function timerEnsure()
if timerGui and timerGui.Parent then
return true
end
timerGui=nil
timerLabel=nil
timerPill=nil
local parents={}
local okH,hidden=pcall(function()
return gethui and gethui()or nil
end)
if okH and hidden then
parents[#parents+1]=hidden
end
local okCore,core=pcall(function()
return game:GetService("CoreGui")
end)
if okCore and core then
parents[#parents+1]=core
end
local pg=LocalPlayer:FindFirstChild("PlayerGui")
if pg then
parents[#parents+1]=pg
end
local lastErr=nil
for _,parent in ipairs(parents)do
local ok,gui,label,pill=pcall(function()
local g=Instance.new("ScreenGui")
g.Name="RoseXiterCombatTimer"
g.ResetOnSpawn=false
g.IgnoreGuiInset=true
g.DisplayOrder=999996
g.ZIndexBehavior=Enum.ZIndexBehavior.Global
g.Enabled=false
g.Parent=parent
local p=Instance.new("Frame")
p.Name="CombatPill"
p.AnchorPoint=Vector2.new(0.5,1)
p.Size=UDim2.fromOffset(184,32)
p.BackgroundColor3=Color3.fromRGB(18,18,19)
p.BackgroundTransparency=0.10
p.BorderSizePixel=0
p.ZIndex=1
p.Parent=g
local corner=Instance.new("UICorner")
corner.CornerRadius=UDim.new(0,10)
corner.Parent=p
local stroke=Instance.new("UIStroke")
stroke.Color=Color3.fromRGB(240,240,240)
stroke.Thickness=1
stroke.Transparency=0.86
stroke.ApplyStrokeMode=Enum.ApplyStrokeMode.Border
stroke.Parent=p
local dot=Instance.new("Frame")
dot.Name="Dot"
dot.BackgroundColor3=Color3.fromRGB(240,240,240)
dot.BorderSizePixel=0
dot.AnchorPoint=Vector2.new(0,0.5)
dot.Position=UDim2.new(0,13,0.5,0)
dot.Size=UDim2.fromOffset(6,6)
dot.ZIndex=2
dot.Parent=p
local dotCorner=Instance.new("UICorner")
dotCorner.CornerRadius=UDim.new(1,0)
dotCorner.Parent=dot
local l=Instance.new("TextLabel")
l.Name="CombatEnds"
l.BackgroundTransparency=1
l.Size=UDim2.new(1,0,1,0)
l.Font=Enum.Font.GothamSemibold
l.TextSize=14
l.TextColor3=Color3.fromRGB(240,240,240)
l.TextStrokeTransparency=1
l.Text="Combat ends in 30s"
l.Visible=true
l.ZIndex=2
l.Parent=p
pcall(function()
local theme=VindUI and VindUI.Theme
if theme then
l.FontFace=theme.Font
end
end)
return g,l,p
end)
if ok and gui then
timerGui=gui
timerLabel=label
timerPill=pill
timerLastError=nil
return true
end
if not ok then
lastErr=tostring(gui)
end
end
timerLastError=lastErr or "could not create timer GUI"
return false
end
local function gameCombatLabel()
local pg=LocalPlayer:FindFirstChild("PlayerGui")
local main=pg and pg:FindFirstChild("Main")
local bhl=main and main:FindFirstChild("BottomHUDList")
return bhl and bhl:FindFirstChild("InCombat")
end
local function timerReadInset()
return guiService:GetGuiInset()
end
local function timerReadStamp(ch,name)
local raw=ch and ch:GetAttribute(name)
local n=tonumber(raw)
if n and n>100000000 then
return n
end
return nil
end
local function timerBindRemote()
if timerRemoteConn then
return
end
local ok,conn=pcall(function()
local rs=game:GetService("ReplicatedStorage")
local remotes=rs:FindFirstChild("Remotes")
local comm=remotes and remotes:FindFirstChild("CommE")
if comm and comm:IsA("RemoteEvent")then
return comm.OnClientEvent:Connect(function(kind,...)
if kind~="InCombat" then
return
end
local a=...
local on=a==true or a==1 or a=="true" or a=="1"
timerEventActive=on
timerEventCount=timerEventCount+1
timerLastEventAt=workspace:GetServerTimeNow()
timerLastEventRaw=tostring(a)
end)
end
end)
if ok and conn then
timerRemoteConn=conn
end
end
timerBindRemote()
timerEnsure()
local function timerGlobalCombat()
if not timerGlobalModule then
local ok,g=pcall(require,game.ReplicatedStorage.Global)
if ok and type(g)=="table" then
timerGlobalModule=g
end
end
return timerGlobalModule~=nil and(timerGlobalModule.InCombat==true or timerGlobalModule.InCombat==1)
end
local function timerTick()
if not timerRemoteConn then
timerBindRemote()
end
local now=workspace:GetServerTimeNow()
local ch=LocalPlayer.Character
local changedChar=false
if ch~=timerChar then
timerChar=ch
changedChar=true
timerWasActive=false
timerExpiry=nil
timerStamp=nil
timerEventActive=nil
timerEventSeenAt=nil
end
local attr=ch and ch:GetAttribute("InCombat")
local attrActive=attr==true or attr==1 or attr=="true" or attr=="1"
local icLabel=gameCombatLabel()
local labelVisible=icLabel~=nil and icLabel.Visible==true
timerLastAttr=attr
timerLastLabel=labelVisible
local active
local source
if ch==nil then
active=false
source="nochar"
elseif timerEventActive==true then
active=true
source="event"
elseif attrActive then
active=true
source="attr"
elseif labelVisible then
active=true
source="label"
elseif timerGlobalCombat()then
active=true
source="global"
else
active=false
source="off"
end
timerLastSource=source
local minStamp=now - (TIMER_DURATION+1)
local maxStamp=now+2
local best=nil
local taken=timerReadStamp(ch,"LastDamageTakenAt")
if taken and taken>=minStamp and taken<=maxStamp then
best=taken
end
local tickStamp=timerReadStamp(ch,"LastDamageTick")
if tickStamp and tickStamp>=minStamp and tickStamp<=maxStamp and(best==nil or tickStamp>best)then
best=tickStamp
end
if active then
if not timerWasActive then
timerStamp=best
timerExpiry=((best and math.min(best,now+0.25))or now)+TIMER_DURATION
else
if timerEventActive==true and timerLastEventAt and timerLastEventAt~=timerEventSeenAt then
timerEventSeenAt=timerLastEventAt
local evExp=now+TIMER_DURATION
if timerExpiry==nil or evExp>timerExpiry then
timerExpiry=evExp
end
end
if best and(timerStamp==nil or best>timerStamp+0.001)then
timerStamp=best
local exp=math.min(best,now+0.25)+TIMER_DURATION
if timerExpiry==nil or exp>timerExpiry then
timerExpiry=exp
end
end
if timerExpiry==nil then
timerExpiry=now+TIMER_DURATION
end
if now>timerExpiry+1.0 then
timerStamp=best
timerExpiry=now+TIMER_DURATION
end
end
if not timerEnsure()then
return
end
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize or Vector2.new(1920,1080)
local x=vp.X*0.5
local y=vp.Y - 230
if icLabel then
local okIns,inset=pcall(timerReadInset)
if not okIns or typeof(inset)~="Vector2" then
inset=Vector2.zero
end
local ap=icLabel.AbsolutePosition
local asz=icLabel.AbsoluteSize
if asz.X>0 and asz.Y>0 then
x=ap.X+inset.X+asz.X*0.5
y=ap.Y+inset.Y - 2
end
end
if timerPill then
local tx,ty=math.floor(x+0.5),math.floor(y+0.5)
if timerLastX~=tx or timerLastY~=ty then
timerLastX,timerLastY=tx,ty
timerPill.Position=UDim2.fromOffset(tx,ty)
end
end
if timerLabel then
local remaining=math.max(0,(timerExpiry or now) - now)
if remaining>TIMER_DURATION then
remaining=TIMER_DURATION
end
local text=string.format("Combat ends in %ds",math.ceil(remaining))
if text~=timerLastText then
timerLastText=text
timerLabel.Text=text
end
end
pcall(function()
local showTimer=State.legitMode~=true and State.combatTimerHud~=false
if timerGui and showTimer~=timerGui.Enabled then
timerGui.Enabled=showTimer
end
end)
else
timerExpiry=nil
timerStamp=nil
pcall(function()
if timerGui and timerGui.Enabled then
timerGui.Enabled=false
end
end)
end
timerWasActive=active
end
function Combat.updateTimer(dt)
timerAccum=timerAccum+(dt or 0)
if timerAccum<REFRESH_STEP then
return
end
timerAccum=0
local ok,err=pcall(timerTick)
if not ok then
timerLastError=tostring(err)
end
end
function Combat.syncTimerVisible()
if timerGui then
pcall(function()
timerGui.Enabled=timerWasActive==true and State.legitMode~=true and State.combatTimerHud~=false
end)
end
end
function Combat.stopTimer()
if timerRemoteConn then
pcall(function()
timerRemoteConn:Disconnect()
end)
timerRemoteConn=nil
end
if timerGui then
pcall(function()
timerGui:Destroy()
end)
end
timerGui=nil
timerLabel=nil
timerPill=nil
timerAccum=0
timerWasActive=false
timerChar=nil
timerExpiry=nil
timerStamp=nil
timerEventActive=nil
timerEventCount=0
timerLastEventAt=nil
timerEventSeenAt=nil
timerLastEventRaw=nil
timerLastSource="off"
timerGlobalModule=nil
timerLastText=""
timerLastX=nil
timerLastY=nil
end
function Combat.getTimerState()
local now=workspace:GetServerTimeNow()
return{
active=timerWasActive,
remaining=timerExpiry and math.max(0,timerExpiry - now)or 0,
duration=TIMER_DURATION,
expiresAt=timerExpiry,
text=timerLabel and timerLabel.Text or nil,
visible=(function()
if not timerGui then
return false
end
local ok,v=pcall(function()
return timerGui.Enabled==true
end)
return ok and v==true
end)(),
x=timerLastX,
y=timerLastY,
error=timerLastError,
source=timerLastSource,
attr=timerLastAttr,
labelVisible=timerLastLabel,
eventActive=timerEventActive,
eventCount=timerEventCount,
lastEventAt=timerLastEventAt,
lastEventRaw=timerLastEventRaw,
guiParent=timerGui and timerGui.Parent and timerGui.Parent.Name or nil,
remoteConnected=timerRemoteConn~=nil,
}
end
end
Lock.Fps={}
do
local Fps=Lock.Fps
local Lighting=game:GetService("Lighting")
local Workspace=workspace
local RepStorage=game:GetService("ReplicatedStorage")
local EFFECT_GROUP={
ParticleEmitter="fpsNoEffects",
Trail="fpsNoEffects",
Beam="fpsNoEffects",
Smoke="fpsNoEffects",
Fire="fpsNoEffects",
Sparkles="fpsNoEffects",
PointLight="fpsNoLights",
SpotLight="fpsNoLights",
SurfaceLight="fpsNoLights",
}
local MINIMAL_EFFECT_CLASSES={ParticleEmitter=true,Trail=true,Beam=true}
local GROUPS={"fpsNoShadows","fpsNoLowQuality","fpsNoEnvironment","fpsNoEffects","fpsMinimalEffects","fpsNoLights"}
local changes={}
local changeSet={}
for _,g in ipairs(GROUPS)do
changes[g]={}
changeSet[g]={}
end
local hiddenParts={}
local hiddenSet={}
local watcher=nil
local savedCap=nil
local lastError=nil
local changedCount=0
local function setProp(group,obj,prop,prev,value)
local set=changeSet[group]
local perObj=set[obj]
if perObj and perObj[prop]then
return true
end
local ok=pcall(function()
obj[prop]=value
end)
if not ok then
return false
end
if not perObj then
perObj={}
set[obj]=perObj
end
perObj[prop]=true
local list=changes[group]
list[#list+1]={obj=obj,prop=prop,prev=prev}
return true
end
local function restoreGroup(group)
local list=changes[group]
for i=#list,1, -1 do
local c=list[i]
list[i]=nil
local obj=c.obj
if obj then
pcall(function()
obj[c.prop]=c.prev
end)
end
end
for k in pairs(changeSet[group])do
changeSet[group][k]=nil
end
end
local function applyShadows(on)
if not on then
restoreGroup("fpsNoShadows")
return
end
if#changes.fpsNoShadows>0 then
return
end
local ok,prev=pcall(function()
return Lighting.GlobalShadows
end)
if ok and setProp("fpsNoShadows",Lighting,"GlobalShadows",prev,false)then
local okD,prevD=pcall(function()
return Lighting.EnvironmentDiffuseScale
end)
if okD then
setProp("fpsNoShadows",Lighting,"EnvironmentDiffuseScale",prevD,0)
end
local okS,prevS=pcall(function()
return Lighting.EnvironmentSpecularScale
end)
if okS then
setProp("fpsNoShadows",Lighting,"EnvironmentSpecularScale",prevS,0)
end
end
end
local function applyLowQuality(on)
if not on then
restoreGroup("fpsNoLowQuality")
return
end
if#changes.fpsNoLowQuality>0 then
return
end
local ok,err=pcall(function()
local us=UserSettings and UserSettings()
local ugs=us and us:GetService("UserGameSettings")
if not ugs then
return
end
local cur=ugs.SavedQualityLevel
setProp("fpsNoLowQuality",ugs,"SavedQualityLevel",cur,Enum.SavedQualitySetting.QualityLevel1)
end)
if not ok then
lastError="quality: " .. tostring(err)
end
end
local function applyUnlockCap(on)
if on then
if savedCap==nil and type(setfpscap)=="function" then
local prev=0
if type(getfpscap)=="function" then
local ok,v=pcall(getfpscap)
if ok and type(v)=="number" then
prev=v
end
end
if pcall(setfpscap,9999)then
savedCap=prev
end
end
elseif savedCap~=nil then
if savedCap>0 and type(setfpscap)=="function" then
pcall(setfpscap,savedCap)
end
savedCap=nil
end
end
local function applyEnvironment(on)
if not on then
restoreGroup("fpsNoEnvironment")
return
end
local okT,terrain=pcall(function()
return Workspace:FindFirstChildOfClass("Terrain")
end)
if okT and terrain then
local clouds=terrain:FindFirstChildOfClass("Clouds")
if clouds then
local ok,prev=pcall(function()
return clouds.Enabled
end)
if ok then
setProp("fpsNoEnvironment",clouds,"Enabled",prev,false)
end
end
end
for _,c in ipairs(Lighting:GetChildren())do
local cls=c.ClassName
if cls=="Atmosphere" then
for _,prop in ipairs({"Density","Offset","Glare","Haze"})do
local ok,prev=pcall(function()
return c[prop]
end)
if ok then
setProp("fpsNoEnvironment",c,prop,prev,0)
end
end
elseif cls=="BloomEffect" or cls=="BlurEffect" or cls=="ColorCorrectionEffect" or cls=="SunRaysEffect" or cls=="DepthOfFieldEffect" then
local ok,prev=pcall(function()
return c.Enabled
end)
if ok then
setProp("fpsNoEnvironment",c,"Enabled",prev,false)
end
end
end
end
local function disableEffect(group,obj)
local perObj=changeSet[group][obj]
if perObj and perObj.Enabled then
return
end
local ok,prev=pcall(function()
return obj.Enabled
end)
if not ok or prev==false then
return
end
setProp(group,obj,"Enabled",prev,false)
end
local function applyMinimalEffect(obj)
local cls=obj.ClassName
if cls=="ParticleEmitter" then
local set=changeSet.fpsMinimalEffects[obj]
if not(set and set.Rate)then
local rate=obj.Rate
if type(rate)=="number" and rate>0 then
local newRate=math.clamp(rate*0.15,0.5,4)
if newRate<rate then
setProp("fpsMinimalEffects",obj,"Rate",rate,newRate)
end
end
end
if not(set and set.Lifetime)then
local life=obj.Lifetime
if typeof(life)=="NumberRange" then
local lo=math.min(life.Min,0.12)
local hi=math.min(life.Max,0.35)
if hi<lo then
hi=lo
end
if lo~=life.Min or hi~=life.Max then
setProp("fpsMinimalEffects",obj,"Lifetime",life,NumberRange.new(lo,hi))
end
end
end
elseif cls=="Trail" then
local life=obj.Lifetime
if type(life)=="number" and life>0.12 then
setProp("fpsMinimalEffects",obj,"Lifetime",life,0.12)
end
elseif cls=="Beam" then
local seg=obj.Segments
if type(seg)=="number" and seg>2 then
setProp("fpsMinimalEffects",obj,"Segments",seg,2)
end
end
end
local function scanEffects(wantEffects,wantLights,wantMinimal)
if not wantEffects and not wantLights and not wantMinimal then
return
end
local ok,list=pcall(function()
return Workspace:GetDescendants()
end)
if not ok or type(list)~="table" then
return
end
for i=1,#list do
local inst=list[i]
local cls=inst.ClassName
local group=EFFECT_GROUP[cls]
if group=="fpsNoEffects" then
if wantEffects then
disableEffect(group,inst)
elseif wantMinimal and MINIMAL_EFFECT_CLASSES[cls]then
pcall(applyMinimalEffect,inst)
end
elseif group=="fpsNoLights" and wantLights then
disableEffect(group,inst)
end
end
end
local function hideAccessoryPart(part)
if hiddenSet[part]then
return
end
local ok,prev=pcall(function()
return part.LocalTransparencyModifier
end)
if not ok then
return
end
if pcall(function()
part.LocalTransparencyModifier=1
end)then
hiddenSet[part]=true
hiddenParts[#hiddenParts+1]={obj=part,prev=prev}
end
end
local function hideAccessory(inst)
local parts=inst:GetChildren()
for j=1,#parts do
if parts[j]:IsA("BasePart")then
hideAccessoryPart(parts[j])
end
end
end
local function scanAccessories()
for _,pl in ipairs(Players:GetPlayers())do
if pl~=LocalPlayer and pl.Character then
local ok,list=pcall(function()
return pl.Character:GetDescendants()
end)
if ok and type(list)=="table" then
for i=1,#list do
if list[i].ClassName=="Accessory" then
hideAccessory(list[i])
end
end
end
end
end
end
local function restoreAccessories()
for i=#hiddenParts,1, -1 do
local c=hiddenParts[i]
hiddenParts[i]=nil
local part=c.obj
if part then
pcall(function()
part.LocalTransparencyModifier=c.prev
end)
end
end
for k in pairs(hiddenSet)do
hiddenSet[k]=nil
end
end
local descQueue={}
local descHead=1
local descPending=0
local function clearDescQueue()
for i=descHead,#descQueue do
descQueue[i]=nil
end
descQueue={}
descHead=1
descPending=0
end
local function processDesc(inst)
local cls=inst.ClassName
if cls=="Accessory" then
if State.fpsHideAccessories==true then
local parent=inst.Parent
if parent and parent~=LocalPlayer.Character and parent:FindFirstChildOfClass("Humanoid")then
hideAccessory(inst)
end
end
return
end
local group=EFFECT_GROUP[cls]
if group=="fpsNoEffects" then
if State.fpsNoEffects==true then
disableEffect("fpsNoEffects",inst)
elseif State.fpsMinimalEffects==true and MINIMAL_EFFECT_CLASSES[cls]then
pcall(applyMinimalEffect,inst)
end
elseif group=="fpsNoLights" then
if State.fpsNoLights==true then
disableEffect("fpsNoLights",inst)
end
elseif State.fpsHideAccessories==true and inst:IsA("BasePart")then
local acc=inst.Parent
if acc and acc.ClassName=="Accessory" then
local parent=acc.Parent
if parent and parent~=LocalPlayer.Character and parent:FindFirstChildOfClass("Humanoid")then
hideAccessoryPart(inst)
end
end
end
end
local function onDescendantAdded(inst)
local cls=inst.ClassName
if cls=="Accessory" then
if State.fpsHideAccessories==true then
descPending=descPending+1
descQueue[#descQueue+1]=inst
end
return
end
local group=EFFECT_GROUP[cls]
if group=="fpsNoEffects" then
if State.fpsNoEffects==true or(State.fpsMinimalEffects==true and MINIMAL_EFFECT_CLASSES[cls])then
descPending=descPending+1
descQueue[#descQueue+1]=inst
end
elseif group=="fpsNoLights" then
if State.fpsNoLights==true then
descPending=descPending+1
descQueue[#descQueue+1]=inst
end
elseif State.fpsHideAccessories==true and inst:IsA("BasePart")then
local p=inst.Parent
if p and p.ClassName=="Accessory" then
descPending=descPending+1
descQueue[#descQueue+1]=inst
end
end
if descPending>4000 then
local keepFrom=#descQueue - 2000
if keepFrom>descHead then
for i=descHead,keepFrom - 1 do
descQueue[i]=nil
end
descHead=keepFrom
descPending=#descQueue - descHead+1
end
end
end
function Fps.processQueue()
if descPending<=0 then
return
end
local t0=os.clock()
local processed=0
while descHead<=#descQueue do
local inst=descQueue[descHead]
descQueue[descHead]=nil
descHead=descHead+1
descPending=descPending - 1
if inst then
local ok=pcall(processDesc,inst)
if not ok then
end
end
processed=processed+1
if processed>=120 or(processed>=8 and os.clock() - t0>=0.00045)then
break
end
end
if descHead>#descQueue then
descQueue={}
descHead=1
descPending=0
elseif descHead>256 then
local fresh={}
local n=0
for i=descHead,#descQueue do
n=n+1
fresh[n]=descQueue[i]
end
descQueue=fresh
descHead=1
end
end
local function updateWatcher()
local need=State.fpsNoEffects==true
or State.fpsMinimalEffects==true
or State.fpsNoLights==true
or State.fpsHideAccessories==true
if need and not watcher then
local ok,conn=pcall(function()
return Workspace.DescendantAdded:Connect(onDescendantAdded)
end)
if ok then
watcher=conn
else
lastError="watcher: " .. tostring(conn)
end
elseif not need and watcher then
pcall(function()
watcher:Disconnect()
end)
watcher=nil
end
if not need then
clearDescQueue()
end
end
local shakeDisabled=false
local function setShakeEnabled(enabled)
local util=RepStorage:FindFirstChild("Util")
if not util then
return false
end
local okAll=true
for _,name in ipairs({"CameraShake","CameraShaker"})do
local modScript=util:FindFirstChild(name)
if modScript then
local ok=pcall(function()
local m=require(modScript)
if type(m)=="table" and type(m.SetEnabled)=="function" then
m:SetEnabled(enabled==true)
end
end)
if not ok then
okAll=false
end
end
end
return okAll
end
local function applyShake(on)
if on then
if shakeDisabled then
return
end
if setShakeEnabled(false)then
shakeDisabled=true
else
lastError="shake module not ready"
end
elseif shakeDisabled then
setShakeEnabled(true)
shakeDisabled=false
end
end
local fastModeDesired=false
local fastModeApplied=nil
local fastModePreexisting=false
local fastModeWorker=false
local function fastModeTick()
if fastModeWorker then
return
end
fastModeWorker=true
task.spawn(function()
while fastModeDesired~=fastModeApplied do
local want=fastModeDesired==true
local ok,err=pcall(function()
local util=RepStorage:FindFirstChild("Util")
local mod=util and util:FindFirstChild("FastModeToggle")
if not mod then
error("FastModeToggle module not found")
end
local toggle=require(mod)
if type(toggle)~="function" then
error("FastModeToggle is not a function")
end
if want then
local gm=RepStorage:FindFirstChild("Global")
if gm then
local g=require(gm)
if g and g.FastMode==true then
fastModePreexisting=true
return
end
end
fastModePreexisting=false
toggle(true)
else
if fastModePreexisting then
fastModePreexisting=false
return
end
toggle(false)
end
end)
if ok then
fastModeApplied=want
else
lastError="fastmode: " .. tostring(err)
fastModeApplied=want
end
end
fastModeWorker=false
end)
end
local function applyFastMode(on)
local want=on==true
if fastModeApplied==want and not fastModeWorker then
return
end
fastModeDesired=want
fastModeTick()
end
function Fps.sync()
local wantEffects=State.fpsNoEffects==true
local wantLights=State.fpsNoLights==true
local wantMinimal=State.fpsMinimalEffects==true and not wantEffects
applyShadows(State.fpsNoShadows==true)
applyLowQuality(State.fpsLowQuality==true)
applyUnlockCap(State.fpsUnlockCap==true)
applyEnvironment(State.fpsNoEnvironment==true)
applyShake(State.fpsNoShake==true)
applyFastMode(State.fpsFastMode==true)
if not wantEffects then
restoreGroup("fpsNoEffects")
end
if not wantMinimal then
restoreGroup("fpsMinimalEffects")
end
if not wantLights then
restoreGroup("fpsNoLights")
end
if wantEffects or wantLights or wantMinimal then
scanEffects(wantEffects,wantLights,wantMinimal)
end
if State.fpsHideAccessories==true then
scanAccessories()
else
restoreAccessories()
end
updateWatcher()
changedCount=changedCount+1
end
function Fps.restoreAll()
for _,g in ipairs(GROUPS)do
restoreGroup(g)
end
restoreAccessories()
applyUnlockCap(false)
applyShake(false)
applyFastMode(false)
updateWatcher()
clearDescQueue()
changedCount=changedCount+1
end
function Fps.refreshLabel()
local active={}
if State.fpsNoShadows==true then
active[#active+1]="shadows"
end
if State.fpsLowQuality==true then
active[#active+1]="quality"
end
if State.fpsNoEffects==true then
active[#active+1]="effects"
elseif State.fpsMinimalEffects==true then
active[#active+1]="minimal FX"
end
if State.fpsNoLights==true then
active[#active+1]="lights"
end
if State.fpsHideAccessories==true then
active[#active+1]="accessories"
end
if State.fpsNoEnvironment==true then
active[#active+1]="environment"
end
if State.fpsUnlockCap==true then
active[#active+1]="fps cap"
end
if State.fpsNoShake==true then
active[#active+1]="shake"
end
if State.fpsFastMode==true then
active[#active+1]="fast mode"
end
local statusLabel=Fps.uiStatus
if statusLabel then
local text
if#active==0 then
text="FPS boost - off"
else
text="FPS boost - " .. tostring(#active).. " active: " .. table.concat(active,", ")
if lastError then
text=text .. " - " .. lastError
end
end
if text~=Fps._lastStatusText then
if pcall(statusLabel.Set,statusLabel,text)then
Fps._lastStatusText=text
end
end
end
local pf=Lock.perf
local statsLabel=Fps.uiStats
if statsLabel then
local text=string.format(
"FPS %.0f - frame %.1f ms - ESP %.2f ms @ %.0f Hz - lock %.2f ms - HB %.2f ms - hitches %d - mem %d MB",
pf.fps or 0,
(pf.frameMs or 0)*1000,
pf.espMs or 0,
pf.espHz or 0,
pf.lockMs or 0,
pf.hbMs or 0,
pf.hitches or 0,
math.floor((pf.memKb or 0)/1024+0.5)
)
if text~=Fps._lastStatsText then
if pcall(statsLabel.Set,statsLabel,text)then
Fps._lastStatsText=text
end
end
end
local stateLabel=Fps.uiGameState
if stateLabel then
local text=string.format(
"Disabled: %d effects - %d lights - %d toned - %d accessories - %d env - quality %s - cap %s - watcher %s",
#changes.fpsNoEffects,
#changes.fpsNoLights,
#changes.fpsMinimalEffects,
#hiddenParts,
#changes.fpsNoEnvironment,
#changes.fpsNoLowQuality>0 and "low" or "normal",
savedCap~=nil and "unlocked" or "default",
watcher~=nil and "on" or "off"
)
if text~=Fps._lastStateText then
if pcall(stateLabel.Set,stateLabel,text)then
Fps._lastStateText=text
end
end
end
local diagLabel=Fps.uiDiag
if diagLabel then
local slow=ESP._slowInterval or 0
local text=string.format(
"FPS %.0f - frame %.1f ms (worst %.0f ms) - ESP %.2f ms @ %.0f Hz - lock %.2f ms - speed %.3f - combat %.3f - hitches %d - adaptive %s - %d ESP - %d MB",
pf.fps or 0,
(pf.frameMs or 0)*1000,
(pf.maxFrame or 0)*1000,
pf.espMs or 0,
pf.espHz or 0,
pf.lockMs or 0,
pf.speedMs or 0,
pf.combatMs or 0,
pf.hitches or 0,
slow>0 and string.format("throttled to %.0f Hz",1/slow)or "full speed",
pf.espStates or 0,
math.floor((pf.memKb or 0)/1024+0.5)
)
if text~=Fps._lastDiagText then
if pcall(diagLabel.Set,diagLabel,text)then
Fps._lastDiagText=text
end
end
end
end
function Fps.getState()
return{
shadowsChanged=#changes.fpsNoShadows,
qualityChanged=#changes.fpsNoLowQuality,
environmentChanged=#changes.fpsNoEnvironment,
effectsDisabled=#changes.fpsNoEffects,
effectsTonedDown=#changes.fpsMinimalEffects,
minimalEffects=State.fpsMinimalEffects==true,
lightsDisabled=#changes.fpsNoLights,
accessoriesHidden=#hiddenParts,
fpsCapSaved=savedCap,
watcher=watcher~=nil,
lastError=lastError,
espInterval=ESP._interval,
slowInterval=ESP._slowInterval,
adaptive=State.perfAdaptive~=false,
simpleLock=State.perfSimpleLock==true,
fps=Lock.perf.fps,
frameMs=Lock.perf.frameMs,
espHz=Lock.perf.espHz,
}
end
end
Lock.Loadout={}
do
local Loadout=Lock.Loadout
Loadout.styles={"Combat","Godhuman"}
Loadout.raceSwitches={"Cyborg","Ghoul"}
Loadout.travel={phase="idle"}
Loadout.lastRaceText=nil
Loadout.lastError=nil
Loadout.lastResult=nil
Loadout.uiStyle=nil
Loadout.uiRace=nil
Loadout.uiStyleStatus=nil
Loadout.uiRaceStatus=nil
function Loadout.getStyle()
return "Unknown"
end
function Loadout.getRace()
return "Unknown"
end
function Loadout.getRerollTokens()
return 0
end
function Loadout.getFragments()
return 0
end
function Loadout.styleHint(name)
return tostring(name).. " is not included in this FREE source"
end
function Loadout.switchStyle()
Lock.tierUpsell()
return false,"Not included in this FREE source",nil
end
function Loadout.rerollRaceToken()
return false,"Not included in this FREE source"
end
function Loadout.rerollRaceFragments()
return false,"Not included in this FREE source"
end
function Loadout.switchRace()
return false,"Not included in this FREE source"
end
function Loadout.startTravel()
Lock.tierUpsell()
return false,"Not included in this FREE source"
end
function Loadout.cancelTravel()
return false,"Not travelling"
end
function Loadout.confirmTravel()
return false,"Not included in this FREE source"
end
function Loadout.updateTravel()end
function Loadout.refreshLabel()end
function Loadout.getState()
return{
style="Unknown",
race="Unknown",
rerollTokens=0,
selectedStyle=State.selectedStyle,
selectedRaceSwitch=State.selectedRaceSwitch,
autoHaki=State.autoHaki==true,
autoKen=State.autoKen==true,
lastStyleText=nil,
lastStyleError=nil,
lastStyleResult=nil,
lastRaceText=nil,
}
end
local commF=nil
local hakiAccum=0
local lastHakiTry=0
local lastKenTry=0
local function getCommF()
if commF and commF.Parent then
return commF
end
commF=nil
local ok,found=pcall(function()
local rs=game:GetService("ReplicatedStorage")
local remotes=rs:FindFirstChild("Remotes")
return remotes and remotes:FindFirstChild("CommF_")or nil
end)
if ok then
commF=found
end
return commF
end
local function enableHaki()
local ch=LocalPlayer.Character
if not ch then
return
end
local hum=ch:FindFirstChildOfClass("Humanoid")
if not hum or hum.Health<=0 or not ch:HasTag("Buso")then
return
end
if ch:FindFirstChild("HasBuso")then
return
end
local now=os.clock()
if now - lastHakiTry<0.75 then
return
end
lastHakiTry=now
local comm=getCommF()
if comm then
pcall(function()
comm:InvokeServer("Buso")
end)
end
end
local function enableKen()
local ch=LocalPlayer.Character
if not ch then
return
end
local hum=ch:FindFirstChildOfClass("Humanoid")
if not hum or hum.Health<=0 or not ch:HasTag("Ken")then
return
end
if LocalPlayer:GetAttribute("KenActive")==true then
return
end
local glob=nil
local okGlob=pcall(function()
glob=require(game:GetService("ReplicatedStorage"):FindFirstChild("Global"))
end)
local om=okGlob and type(glob)=="table" and glob.OM or nil
if type(om)~="table" or om.active==true then
return
end
local now=os.clock()
if now - lastKenTry<0.75 then
return
end
lastKenTry=now
pcall(function()
om:setActive(true)
end)
local remotes=game:GetService("ReplicatedStorage"):FindFirstChild("Remotes")
local commE=remotes and remotes:FindFirstChild("CommE")
if commE then
pcall(function()
commE:FireServer("Ken",true)
end)
end
end
function Loadout.updateAuto(dt)
if State.autoHaki~=true and State.autoKen~=true then
return
end
hakiAccum=hakiAccum+(dt or 0)
if hakiAccum<0.25 then
return
end
hakiAccum=0
if State.autoHaki==true then
pcall(enableHaki)
end
if State.autoKen==true then
pcall(enableKen)
end
end
end
local Cooldowns={}
do
local ROW_W=178
local FLASH_H=30
local OTHER_H=24
local ROW_GAP=4
local MAX_OTHER=6
local REFRESH_STEP=0.1
local CD_BG=Color3.fromRGB(18,18,19)
local CD_TRACK=Color3.fromRGB(70,70,74)
local CD_TEXT=Color3.fromRGB(240,240,240)
local CD_DIM=Color3.fromRGB(150,150,155)
local cdGui=nil
local cdTray=nil
local cdRows={}
local cdOrder=""
local cdPool={}
local cdFlashRow=nil
local FLASH_SPEC={kind="flash",key="flash",label="Flash Step",height=FLASH_H}
local FLASH_LIST={FLASH_SPEC}
local cdFlash={expiresAt=0,duration=1}
local cdOthers={}
local cdAccum=0
local cdLastAccent=nil
local cdPos={x=0.5,y=0.74}
local cdDragging=false
local cdDragMoved=false
local cdDragStart=nil
local cdDragStartPos=nil
local cdEventConn=nil
local cdHeartbeat=nil
local cdChangedConn=nil
local cdEndConn=nil
local cdLastError=nil
Cooldowns.onMoved=nil
local function parentUi()
local ok,hidden=pcall(function()
return gethui and gethui()or nil
end)
if ok and hidden then
return hidden
end
local okCore,core=pcall(function()
return game:GetService("CoreGui")
end)
if okCore and core then
return core
end
return LocalPlayer:WaitForChild("PlayerGui")
end
local function viewport()
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize
if vp and vp.X>0 and vp.Y>0 then
return vp
end
return Vector2.new(1920,1080)
end
local function guiInset()
local ok,topLeft=pcall(function()
return game:GetService("GuiService"):GetGuiInset()
end)
if ok and typeof(topLeft)=="Vector2" then
return topLeft
end
return Vector2.zero
end
local function mk(class,props,parent)
local inst=Instance.new(class)
for k,v in pairs(props)do
inst[k]=v
end
if parent then
inst.Parent=parent
end
return inst
end
local function accentColor()
local theme=VindUI and VindUI.Theme
return(theme and theme.Text)or CD_TEXT
end
local function applyTrayPos()
if not cdTray then
return
end
local vp=viewport()
local h=cdTray.Size.Y.Offset
local maxX=math.max(0,vp.X - ROW_W)
local maxY=math.max(0,vp.Y - h)
local x=math.clamp(math.floor(cdPos.x*maxX+0.5),0,maxX)
local y=math.clamp(math.floor(cdPos.y*maxY+0.5),0,maxY)
cdTray.Position=UDim2.fromOffset(x,y)
end
local function makeRow(spec,index,accent)
local isFlash=spec.kind=="flash"
local h=spec.height
local theme=VindUI and VindUI.Theme
local row=mk("Frame",{
Name=isFlash and "FlashStepRow" or("CooldownRow_" .. tostring(index)),
BackgroundColor3=CD_BG,
BackgroundTransparency=0.10,
BorderSizePixel=0,
Size=UDim2.fromOffset(ROW_W,h),
LayoutOrder=index,
Active=false,
ZIndex=2,
},cdTray)
mk("UICorner",{CornerRadius=UDim.new(0,10)},row)
local stroke=mk("UIStroke",{
Color=accent,
Thickness=1,
Transparency=0.88,
ApplyStrokeMode=Enum.ApplyStrokeMode.Border,
},row)
local nameLabel=mk("TextLabel",{
Name="Name",
BackgroundTransparency=1,
Position=UDim2.fromOffset(12,0),
Size=UDim2.new(1, -84,1, -3),
Font=Enum.Font.GothamSemibold,
Text=spec.label,
TextColor3=CD_TEXT,
TextSize=isFlash and 13 or 12,
TextXAlignment=Enum.TextXAlignment.Left,
TextYAlignment=Enum.TextYAlignment.Center,
TextTruncate=Enum.TextTruncate.AtEnd,
ZIndex=3,
},row)
local timeLabel=mk("TextLabel",{
Name="Time",
BackgroundTransparency=1,
AnchorPoint=Vector2.new(1,0),
Position=UDim2.new(1, -12,0,0),
Size=UDim2.fromOffset(70,h - 3),
Font=Enum.Font.GothamSemibold,
Text="...",
TextColor3=CD_DIM,
TextSize=isFlash and 13 or 12,
TextXAlignment=Enum.TextXAlignment.Right,
TextYAlignment=Enum.TextYAlignment.Center,
ZIndex=3,
},row)
local track=mk("Frame",{
Name="Track",
BackgroundColor3=CD_TRACK,
BackgroundTransparency=0.45,
BorderSizePixel=0,
Position=UDim2.fromOffset(12,h - 6),
Size=UDim2.fromOffset(ROW_W - 24,2),
ZIndex=3,
},row)
mk("UICorner",{CornerRadius=UDim.new(0,99)},track)
local fill=mk("Frame",{
Name="Fill",
BackgroundColor3=accent,
BackgroundTransparency=0.72,
BorderSizePixel=0,
Size=UDim2.new(1,0,1,0),
ZIndex=4,
},track)
mk("UICorner",{CornerRadius=UDim.new(0,99)},fill)
if theme then
pcall(function()
nameLabel.FontFace=theme.Font
timeLabel.FontFace=theme.Font
end)
end
return{
frame=row,
nameLabel=nameLabel,
timeLabel=timeLabel,
fill=fill,
stroke=stroke,
kind=spec.kind,
key=spec.key,
isFlash=isFlash,
}
end
local function desiredList(t)
local list={{kind="flash",key="flash",label="Flash Step",height=FLASH_H}}
if State.cooldownAll==true then
local arr={}
for _,rec in pairs(cdOthers)do
if rec.expiresAt>t then
arr[#arr+1]=rec
end
end
table.sort(arr,function(a,b)
if a.expiresAt==b.expiresAt then
return a.label<b.label
end
return a.expiresAt>b.expiresAt
end)
for i=1,math.min(#arr,MAX_OTHER)do
list[#list+1]={kind="other",key=arr[i].label,label=arr[i].label,height=OTHER_H}
end
end
return list
end
local function signature(list)
local parts={}
for i,spec in ipairs(list)do
parts[i]=spec.kind .. ":" .. spec.key
end
return table.concat(parts,"|")
end
local function styleRow(row,accent)
row.frame.Visible=true
row.stroke.Color=accent
row.stroke.Transparency=0.88
row.fill.BackgroundColor3=accent
row.fill.BackgroundTransparency=0.72
row.timeLabel.TextColor3=CD_DIM
row.lastText=nil
row.lastCol=nil
row.lastPct=nil
row.lastStrokeT=nil
end
local function applyRows(list,accent)
local n=#list
if not cdFlashRow then
cdFlashRow=makeRow(FLASH_SPEC,1,accent)
end
local rows={cdFlashRow}
local y=0
styleRow(cdFlashRow,accent)
cdFlashRow.frame.Position=UDim2.fromOffset(0,0)
cdFlashRow.lastCol=nil
y=y+FLASH_H+ROW_GAP
local otherCount=0
for i=2,n do
local spec=list[i]
otherCount=otherCount+1
local row=cdPool[otherCount]
if not row then
row=makeRow(spec,i,accent)
cdPool[otherCount]=row
end
if row.key~=spec.key or row.nameLabel.Text~=spec.label then
row.key=spec.key
row.nameLabel.Text=spec.label
end
styleRow(row,accent)
row.frame.Position=UDim2.fromOffset(0,y)
y=y+spec.height+ROW_GAP
rows[i]=row
end
for i=otherCount+1,#cdPool do
local row=cdPool[i]
if row.frame.Visible then
row.frame.Visible=false
end
end
cdRows=rows
local totalH=y - ROW_GAP
if totalH<FLASH_H then
totalH=FLASH_H
end
if cdTray.Size.Y.Offset~=totalH then
cdTray.Size=UDim2.fromOffset(ROW_W,totalH)
applyTrayPos()
end
end
local function refresh()
if not cdGui or not cdTray then
return
end
local t=os.clock()
for label,rec in pairs(cdOthers)do
if rec.expiresAt<=t then
cdOthers[label]=nil
end
end
if not cdGui.Enabled then
return
end
local accent=accentColor()
if accent~=cdLastAccent then
cdLastAccent=accent
cdOrder=""
end
local list
if State.cooldownAll==true then
list=desiredList(t)
else
list=FLASH_LIST
end
local sig=signature(list)
if sig~=cdOrder then
cdOrder=sig
applyRows(list,accent)
end
for i=1,#cdRows do
local row=cdRows[i]
if row.isFlash then
local remaining=cdFlash.expiresAt - t
local active=remaining>0.001
local dur=math.max(cdFlash.duration,0.01)
local pct=active and math.clamp(remaining/dur,0,1)or 1
local col=active and accent or CD_DIM
local text=active and string.format("%.1fs",remaining)or "Ready"
if row.lastText~=text then
row.lastText=text
row.timeLabel.Text=text
end
if row.lastCol~=col or row.lastActive~=active then
row.lastCol=col
row.lastActive=active
row.timeLabel.TextColor3=col
row.fill.BackgroundColor3=accent
row.fill.BackgroundTransparency=active and 0 or 0.72
end
local pctQ=math.floor(pct*200+0.5)/200
if row.lastPct~=pctQ then
row.lastPct=pctQ
row.fill.Size=UDim2.new(pctQ,0,1,0)
end
local stT=active and 0.80 or 0.90
if row.lastStrokeT~=stT then
row.lastStrokeT=stT
row.stroke.Transparency=stT
end
else
local rec=cdOthers[row.key]
if rec then
local remaining=math.max(0,rec.expiresAt - t)
local pct=math.clamp(remaining/math.max(rec.duration,0.01),0,1)
local text=string.format("%.1fs",remaining)
if row.lastText~=text then
row.lastText=text
row.timeLabel.Text=text
end
local pctQ=math.floor(pct*200+0.5)/200
if row.lastPct~=pctQ then
row.lastPct=pctQ
row.fill.Size=UDim2.new(pctQ,0,1,0)
end
end
end
end
end
local function onSkillCooldown(a1,a2,a3)
local dur=tonumber(a3)or 0
local action=tostring(a1 or "")
if action=="BoundActionSoru" then
if dur>0 then
cdFlash.expiresAt=os.clock()+dur
cdFlash.duration=dur
else
cdFlash.expiresAt=0
end
return
end
if dur<1 then
return
end
local key=tostring(a2 or "")
local label
local moveKey=nil
if action=="BoundActionRaceAbility" then
label="Race Ability"
else
local setName=action:match("^([^%-]+)")or action
if setName=="" then
setName="Skill"
end
if key~="" and key~="none" and key~="n/a" then
moveKey=key:upper()
label=setName .. " " .. moveKey
else
label=setName
end
end
if#label>19 then
label=label:sub(1,18).. "…"
end
local now=os.clock()
for other,rec in pairs(cdOthers)do
if rec.expiresAt<=now then
cdOthers[other]=nil
end
end
cdOthers[label]={label=label,expiresAt=now+dur,duration=dur,moveKey=moveKey}
end
function Cooldowns.getBlocking(keys)
local blocked={}
if type(keys)~="table" then
return blocked
end
local t=os.clock()
for label,rec in pairs(cdOthers)do
local remaining=rec.expiresAt - t
if remaining>0 and rec.moveKey and keys[rec.moveKey]then
blocked[#blocked+1]={label=label,remaining=remaining,key=rec.moveKey}
end
end
local flashRemaining=cdFlash.expiresAt - t
if flashRemaining>0 and keys["R"]then
blocked[#blocked+1]={label="Flash Step",remaining=flashRemaining,key="R"}
end
table.sort(blocked,function(a,b)
if a.remaining==b.remaining then
return a.label<b.label
end
return a.remaining>b.remaining
end)
return blocked
end
function Cooldowns.getFlashRemaining()
return math.max(0,(tonumber(cdFlash.expiresAt)or 0)-os.clock())
end
function Cooldowns.getPosition()
return cdPos.x,cdPos.y
end
function Cooldowns.setPosition(x,y)
if type(x)=="number" and type(y)=="number" then
cdPos.x=math.clamp(x,0,1)
cdPos.y=math.clamp(y,0,1)
end
applyTrayPos()
end
function Cooldowns.resetPosition()
cdPos.x=0.5
cdPos.y=0.74
applyTrayPos()
if Cooldowns.onMoved then
pcall(Cooldowns.onMoved,cdPos.x,cdPos.y)
end
end
function Cooldowns.setVisible(visible)
if cdGui then
cdGui.Enabled=visible==true and State.legitMode~=true
end
end
function Cooldowns.start()
if cdGui then
return
end
local ok,err=pcall(function()
cdGui=mk("ScreenGui",{
Name="RoseXiterCooldownHud",
ResetOnSpawn=false,
IgnoreGuiInset=true,
DisplayOrder=999997,
ZIndexBehavior=Enum.ZIndexBehavior.Global,
Enabled=State.cooldownHud~=false,
},parentUi())
cdTray=mk("Frame",{
Name="Tray",
BackgroundTransparency=1,
Position=UDim2.fromOffset(0,0),
Size=UDim2.fromOffset(ROW_W,FLASH_H),
Active=true,
ZIndex=1,
},cdGui)
cdTray.InputBegan:Connect(function(input)
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
cdDragging=true
cdDragMoved=false
cdDragStart=input.Position
cdDragStartPos=cdTray.AbsolutePosition+guiInset()
end
end)
cdChangedConn=UserInputService.InputChanged:Connect(function(input)
if not cdDragging then
return
end
if input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch then
local delta=input.Position - cdDragStart
if not cdDragMoved and delta.Magnitude>=4 then
cdDragMoved=true
end
if cdDragMoved then
local vp=viewport()
local h=cdTray.Size.Y.Offset
local x=math.clamp(cdDragStartPos.X+delta.X,0,math.max(0,vp.X - ROW_W))
local y=math.clamp(cdDragStartPos.Y+delta.Y,0,math.max(0,vp.Y - h))
cdTray.Position=UDim2.fromOffset(math.floor(x),math.floor(y))
end
end
end)
cdEndConn=UserInputService.InputEnded:Connect(function(input)
if not cdDragging then
return
end
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
cdDragging=false
if cdDragMoved then
local vp=viewport()
local h=cdTray.Size.Y.Offset
local maxX=math.max(1,vp.X - ROW_W)
local maxY=math.max(1,vp.Y - h)
local sp=cdTray.AbsolutePosition+guiInset()
local px=math.clamp(sp.X,0,math.max(0,vp.X - ROW_W))
local py=math.clamp(sp.Y,0,math.max(0,vp.Y - h))
cdPos.x=math.clamp(px/maxX,0,1)
cdPos.y=math.clamp(py/maxY,0,1)
if Cooldowns.onMoved then
pcall(Cooldowns.onMoved,cdPos.x,cdPos.y)
end
end
end
end)
local rs=game:GetService("ReplicatedStorage")
local events=rs:FindFirstChild("Events")
local cdEvent=events and events:FindFirstChild("PlaySkillCooldownAnimation")
if cdEvent and cdEvent:IsA("BindableEvent")then
cdEventConn=cdEvent.Event:Connect(onSkillCooldown)
end
cdHeartbeat=RunService.Heartbeat:Connect(function(dt)
cdAccum=cdAccum+dt
if cdAccum>=REFRESH_STEP then
cdAccum=0
local t0=os.clock()
refresh()
local pf=Lock.perf
if pf then
pf.cdMs=pf.cdMs*0.9+(os.clock() - t0)*100
end
end
end)
cdPos.x=tonumber(State.cdHudX)or 0.5
cdPos.y=tonumber(State.cdHudY)or 0.74
applyTrayPos()
refresh()
end)
if not ok then
cdLastError=tostring(err)
end
end
function Cooldowns.stop()
for _,conn in ipairs({cdEventConn,cdHeartbeat,cdChangedConn,cdEndConn})do
if conn then
pcall(function()
conn:Disconnect()
end)
end
end
cdEventConn,cdHeartbeat,cdChangedConn,cdEndConn=nil,nil,nil,nil
if cdGui then
pcall(function()
cdGui:Destroy()
end)
end
cdGui,cdTray=nil,nil
cdRows={}
cdPool={}
cdOthers={}
cdFlashRow=nil
cdOrder=""
cdLastAccent=nil
cdDragging=false
end
function Cooldowns.getState()
local t=os.clock()
local list={}
for label,rec in pairs(cdOthers)do
local remaining=rec.expiresAt - t
if remaining>0 then
list[#list+1]={label=label,remaining=remaining,duration=rec.duration}
end
end
table.sort(list,function(a,b)
return a.remaining>b.remaining
end)
local rowInfo={}
for _,row in ipairs(cdRows)do
rowInfo[#rowInfo+1]={
kind=row.kind,
key=row.key,
name=row.nameLabel.Text,
text=row.timeLabel.Text,
}
end
return{
visible=cdGui~=nil and cdGui.Enabled==true,
flashRemaining=math.max(0,cdFlash.expiresAt - t),
flashDuration=cdFlash.duration,
others=list,
rows=rowInfo,
rowCount=#cdRows,
posX=cdPos.x,
posY=cdPos.y,
trayPos=cdTray and tostring(cdTray.Position)or "nil",
trayAbs=cdTray and tostring(cdTray.AbsolutePosition)or "nil",
error=cdLastError,
}
end
end
local Macro={
recording=false,
playing=false,
waiting=false,
capturing=false,
bindTarget=nil,
activePlayName=nil,
events={},
duration=0,
status="Idle",
selected="",
bindByMacro={},
bindIndex={},
onChanged=nil,
}
macroRecordClock=0
macroRecordedDown={}
macroPlaybackToken=0
macroCaptureToken=0
macroHeldKeys={}
macroHeldMouse={}
macroSynthetic={}
function macroExpectInput(id)
local now=os.clock()
for i=#macroSynthetic,1, -1 do
if macroSynthetic[i].expires<now then
table.remove(macroSynthetic,i)
end
end
macroSynthetic[#macroSynthetic+1]={id=id,expires=now+0.15}
end
function macroConsumeSynthetic(id)
local now=os.clock()
for i=#macroSynthetic,1, -1 do
if macroSynthetic[i].expires<now then
table.remove(macroSynthetic,i)
end
end
for i,entry in ipairs(macroSynthetic)do
if entry.id==id then
table.remove(macroSynthetic,i)
return true
end
end
return false
end
local MACRO_HOTKEY_RECORD=Enum.KeyCode.F6
local MACRO_HOTKEY_PLAY=Enum.KeyCode.F7
MACRO_RESERVED_KEYS={F6=true,F7=true,RightShift=true}
MOUSE_BIND_LABELS={
MouseButton1="Mouse 1 (LMB)",
MouseButton2="Mouse 2 (RMB)",
MouseButton3="Mouse 3 (MMB)",
MouseButton4="Mouse 4",
MouseButton5="Mouse 5",
}
local function macroPath(name)
return MACROS_DIR .. "/" .. sanitizeProfileName(name).. ".json"
end
local function setMacroStatus(text)
Macro.status=text
end
function Macro.list()
local names={}
local ok,files=pcall(function()
if type(listfiles)~="function" then
return{}
end
return listfiles(MACROS_DIR)
end)
if ok and type(files)=="table" then
for _,path in ipairs(files)do
local base=tostring(path):match("([^/\\]+)$")or tostring(path)
local name=base:match("^(.+)%.json$")
if name and name~="" then
names[#names+1]=name
end
end
end
table.sort(names)
return names
end
function Macro.load(name)
local data=readJson(macroPath(name))
if not data or type(data.events)~="table" then
return nil
end
local events={}
for _,ev in ipairs(data.events)do
if type(ev)=="table" and type(ev.t)=="number" and(ev.type=="key" or ev.type=="mouse")then
events[#events+1]=ev
end
end
table.sort(events,function(a,b)
return a.t<b.t
end)
local bind=nil
if type(data.bind)=="table" and type(data.bind.id)=="string" and type(data.bind.label)=="string" then
bind={
id=data.bind.id,
kind=tostring(data.bind.kind or "key"),
code=tostring(data.bind.code or ""),
label=data.bind.label,
}
end
return{name=data.name or name,events=events,duration=tonumber(data.duration)or 0,bind=bind}
end
function Macro.refreshBinds()
Macro.bindByMacro={}
Macro.bindIndex={}
local names=Macro.list()
for _,name in ipairs(names)do
local data=readJson(macroPath(name))
local bind=data and data.bind
if type(bind)=="table" and type(bind.id)=="string" and type(bind.label)=="string" then
local copy={
id=bind.id,
kind=tostring(bind.kind or "key"),
code=tostring(bind.code or ""),
label=bind.label,
}
Macro.bindByMacro[name]=copy
Macro.bindIndex[copy.id]=name
end
end
return names
end
function writeBind(name,bind)
local data=readJson(macroPath(name))
if not data then
return false
end
data.bind=bind
return writeJson(macroPath(name),data)
end
function Macro.setBind(name,bind)
if Macro.recording then
setMacroStatus("Stop recording first (F6)")
return false
end
name=name and sanitizeProfileName(name)or ""
if name=="" or readJson(macroPath(name))==nil then
setMacroStatus("Save a macro first, then set a keybind")
return false
end
if type(bind)~="table" or type(bind.id)~="string" then
return false
end
for otherName,otherBind in pairs(Macro.bindByMacro)do
if otherName~=name and otherBind.id==bind.id then
writeBind(otherName,nil)
end
end
local ok=writeBind(name,{
id=bind.id,
kind=bind.kind or "key",
code=bind.code or "",
label=bind.label or bind.id,
})
Macro.refreshBinds()
if ok then
setMacroStatus(string.format('Bound "%s" to %s',name,bind.label or bind.id))
else
setMacroStatus("Could not save keybind")
end
return ok
end
function Macro.clearBind(name)
if Macro.recording then
setMacroStatus("Stop recording first (F6)")
return false
end
name=name and sanitizeProfileName(name)or ""
if name=="" then
setMacroStatus("No macro selected")
return false
end
local ok=writeBind(name,nil)
Macro.refreshBinds()
setMacroStatus(ok and('Cleared keybind for "' .. name .. '"')or "Could not clear keybind")
return ok
end
function Macro.stopBindCapture(message)
if Macro.capturing then
Macro.capturing=false
macroCaptureToken=macroCaptureToken+1
Macro.bindTarget=nil
if message then
setMacroStatus(message)
end
end
end
function Macro.startBindCapture(name)
if Macro.recording then
setMacroStatus("Stop recording first (F6)")
return false
end
if Macro.targetBindCapturing then
Macro.stopTargetBindCapture("Target bind capture cancelled")
end
name=name or Macro.selected
if not name or name=="" or readJson(macroPath(name))==nil then
setMacroStatus("Save a macro first, then set a keybind")
return false
end
if Macro.capturing then
Macro.stopBindCapture("Bind capture cancelled")
return false
end
Macro.capturing=true
Macro.bindTarget=name
macroCaptureToken=macroCaptureToken+1
local token=macroCaptureToken
setMacroStatus(string.format('Press any key or mouse button for "%s" (Esc cancels)',name))
task.delay(10,function()
if token==macroCaptureToken and Macro.capturing then
Macro.stopBindCapture("Bind capture timed out")
end
end)
return true
end
function Macro.inputToBind(input)
local t=input.UserInputType
if t==Enum.UserInputType.Keyboard then
local code=input.KeyCode and input.KeyCode.Name
if not code or code=="Unknown" or MACRO_RESERVED_KEYS[code]then
return nil
end
return{id="key:" .. code,kind="key",code=code,label=code}
elseif
t==Enum.UserInputType.MouseButton1
or t==Enum.UserInputType.MouseButton2
or t==Enum.UserInputType.MouseButton3
then
local code=t.Name
return{id="mouse:" .. code,kind="mouse",code=code,label=MOUSE_BIND_LABELS[code]or code}
end
for _,code in ipairs({"MouseButton4","MouseButton5"})do
local ok,ut=pcall(function()
return Enum.UserInputType[code]
end)
if ok and ut~=nil and t==ut then
return{id="mouse:" .. code,kind="mouse",code=code,label=MOUSE_BIND_LABELS[code]or code}
end
end
return nil
end
function Macro.wheelToBind(delta)
if delta>0 then
return{id="wheel:WheelUp",kind="wheel",code="WheelUp",label="Wheel Up"}
end
return{id="wheel:WheelDown",kind="wheel",code="WheelDown",label="Wheel Down"}
end
Macro.targetBindCapturing=false
Macro.targetBindToken=0
Macro.targetBindStatus=nil
Macro.targetBindLabel=nil
Macro.targetBindLast=nil
Macro.toggleAim=nil
function Macro.bindFromId(id)
if type(id)~="string" or id=="" then
return nil
end
local kind,code=id:match("^(%a+):(.+)$")
if not kind or not code then
return nil
end
if kind=="key" then
return{id=id,kind="key",code=code,label=code}
elseif kind=="mouse" then
return{id=id,kind="mouse",code=code,label=MOUSE_BIND_LABELS[code]or code}
elseif kind=="wheel" then
local label=code=="WheelUp" and "Wheel Up" or "Wheel Down"
return{id=id,kind="wheel",code=code,label=label}
end
return nil
end
function Macro.isTargetBind(id)
return type(id)=="string" and id~="" and State.targetSelectBind==id
end
function Macro.selectTarget()
if Macro.recording then
return nil
end
local ok,entry=pcall(Lock.cycleTarget)
if type(Lock.refreshMobileControls)=="function" then
pcall(Lock.refreshMobileControls)
end
return ok and entry or nil
end
function Macro.stopTargetBindCapture(message)
if Macro.targetBindCapturing then
Macro.targetBindCapturing=false
Macro.targetBindToken=(Macro.targetBindToken or 0)+1
if message then
Macro.targetBindStatus=message
end
end
end
function Macro.startTargetBindCapture()
if Macro.recording then
Macro.targetBindStatus="Stop recording first (F6)"
return false
end
if Macro.capturing then
Macro.stopBindCapture("Bind capture cancelled")
end
if Macro.targetBindCapturing then
Macro.stopTargetBindCapture("Target bind capture cancelled")
return false
end
Macro.targetBindCapturing=true
Macro.targetBindStatus=nil
Macro.targetBindToken=(Macro.targetBindToken or 0)+1
local token=Macro.targetBindToken
task.delay(10,function()
if token==Macro.targetBindToken and Macro.targetBindCapturing then
Macro.stopTargetBindCapture("Target bind capture timed out")
end
end)
return true
end
function Macro.setTargetBind(bind)
if type(bind)~="table" or type(bind.id)~="string" then
return false
end
State.targetSelectBind=bind.id
Macro.targetBindStatus="Target select bound to " ..(bind.label or bind.id)
markDirty()
return true
end
function Macro.clearTargetBind()
State.targetSelectBind=""
Macro.targetBindStatus="Target select bind cleared"
markDirty()
return true
end
macroNativeKeyState=nil
do
local envs={}
if type(getfenv)=="function" then
local ok,env=pcall(getfenv)
if ok and type(env)=="table" then
envs[#envs+1]=env
end
end
if type(getgenv)=="function" then
local ok,env=pcall(getgenv)
if ok and type(env)=="table" then
envs[#envs+1]=env
end
end
for _,env in ipairs(envs)do
for _,name in ipairs({"GetAsyncKeyState","getasynckeystate"})do
local fn=rawget(env,name)
if type(fn)=="function" then
macroNativeKeyState=fn
break
end
end
if macroNativeKeyState then
break
end
end
end
function Macro.hasSideButtonSupport()
return macroNativeKeyState~=nil
end
macroSideButtons={{vk=0x05,code="MouseButton4",label="Mouse 4"},{vk=0x06,code="MouseButton5",label="Mouse 5"}}
macroSideDown={[0x05]=false,[0x06]=false}
function macroToggleBoundMacro(name)
if not name or Macro.recording then
return
end
if Macro.playing and Macro.activePlayName==name then
Macro.stopPlayback()
else
Macro.play(name)
end
end
local function macroSideButtonTick()
if not macroNativeKeyState then
return
end
for _,info in ipairs(macroSideButtons)do
local ok,state=pcall(macroNativeKeyState,info.vk)
local down=false
if ok then
if type(state)=="boolean" then
down=state
else
down=(tonumber(state)or 0)%2==1
end
end
local was=macroSideDown[info.vk]
macroSideDown[info.vk]=down
if down~=was then
local button=info.code=="MouseButton4" and 3 or 4
if Macro.recording and not Macro.playing then
local focused=false
pcall(function()
focused=UserInputService:GetFocusedTextBox()~=nil
end)
if not focused and not lockMenuOpen()then
local id="mouse" .. tostring(button)
if down then
macroRecordedDown[id]=true
else
macroRecordedDown[id]=nil
end
pushMacroEvent({type="mouse",button=button,down=down})
end
elseif down and not was then
local bind={id="mouse:" .. info.code,kind="mouse",code=info.code,label=info.label}
if Macro.capturing then
local target=Macro.bindTarget
Macro.capturing=false
macroCaptureToken=macroCaptureToken+1
Macro.bindTarget=nil
if target then
Macro.setBind(target,bind)
end
if Macro.onChanged then
Macro.onChanged()
end
elseif Macro.targetBindCapturing then
Macro.targetBindCapturing=false
Macro.targetBindToken=(Macro.targetBindToken or 0)+1
Macro.setTargetBind(bind)
elseif not lockMenuOpen()then
if Macro.isTargetBind(bind.id)then
Macro.selectTarget()
else
macroToggleBoundMacro(Macro.bindIndex[bind.id])
end
end
end
end
end
end
Macro.refreshBinds()
function Macro.saveCurrent(name)
name=sanitizeProfileName(name or State.macroName or "combo")
local events={}
for i,ev in ipairs(Macro.events)do
events[i]=ev
end
local ok=writeJson(macroPath(name),{
name=name,
duration=Macro.duration or 0,
events=events,
bind=Macro.bindByMacro[name],
})
if ok then
Macro.selected=name
State.macroName=name
Macro.refreshBinds()
setMacroStatus(string.format('Saved "%s" - %d events - %.2fs',name,#events,Macro.duration or 0))
else
setMacroStatus("Could not save macro")
end
return ok,name
end
local function pushMacroEvent(ev)
if not Macro.recording then
return
end
ev.t=math.max(0,os.clock() - macroRecordClock)
Macro.events[#Macro.events+1]=ev
end
Macro.MOUSE_CODES={"MouseButton1","MouseButton2","MouseButton3","MouseButton4","MouseButton5"}
function Macro.mouseButtonFromType(ut)
if ut==Enum.UserInputType.MouseButton1 then
return 0
elseif ut==Enum.UserInputType.MouseButton2 then
return 1
elseif ut==Enum.UserInputType.MouseButton3 then
return 2
end
for index,code in ipairs(Macro.MOUSE_CODES)do
if index>=4 then
local ok,value=pcall(function()
return Enum.UserInputType[code]
end)
if ok and value~=nil and ut==value then
return index - 1
end
end
end
return nil
end
local macroInputBeganConn=UserInputService.InputBegan:Connect(function(input,gameProcessed)
if not Macro.recording or Macro.playing then
return
end
if input.UserInputType==Enum.UserInputType.Keyboard then
local key=input.KeyCode.Name
if key=="Unknown" or key==MACRO_HOTKEY_RECORD.Name or key==MACRO_HOTKEY_PLAY.Name or key==MENU_KEY.Name then
return
end
local focused=false
pcall(function()
focused=UserInputService:GetFocusedTextBox()~=nil
end)
if focused then
return
end
macroRecordedDown[key]=true
pushMacroEvent({type="key",key=key,down=true})
elseif not gameProcessed and not lockMenuOpen()then
local button=Macro.mouseButtonFromType(input.UserInputType)
if button then
macroRecordedDown["mouse" .. tostring(button)]=true
pushMacroEvent({type="mouse",button=button,down=true})
end
end
end)
local macroInputEndedConn=UserInputService.InputEnded:Connect(function(input)
if Lock.ActionBinds and type(Lock.ActionBinds.release)=="function" then
local rb=Macro.inputToBind(input)
if rb then
Lock.ActionBinds.release(rb.id)
end
end
if not Macro.recording then
return
end
if input.UserInputType==Enum.UserInputType.Keyboard then
local key=input.KeyCode.Name
if macroRecordedDown[key]then
macroRecordedDown[key]=nil
pushMacroEvent({type="key",key=key,down=false})
end
else
local button=Macro.mouseButtonFromType(input.UserInputType)
if button then
local id="mouse" .. tostring(button)
if macroRecordedDown[id]then
macroRecordedDown[id]=nil
pushMacroEvent({type="mouse",button=button,down=false})
end
end
end
end)
function Macro.startRecording()
if Macro.playing then
Macro.stopPlayback()
end
Macro.events={}
macroRecordedDown={}
Macro.duration=0
Macro.recording=true
macroRecordClock=os.clock()
setMacroStatus("Recording… press F6 to stop")
if State.macroCloseOnRecord then
pcall(function()
if menuIsOpen()and Lock.overlay and type(Lock.overlay.toggleMenu)=="function" then
Lock.overlay.toggleMenu(false)
end
end)
end
end
function Macro.stopRecording(save)
if not Macro.recording then
return false
end
local endT=os.clock() - macroRecordClock
for id in pairs(macroRecordedDown)do
local btn=tonumber(string.match(id,"^mouse(%d+)$"))
if btn then
Macro.events[#Macro.events+1]={t=endT,type="mouse",button=btn,down=false}
else
Macro.events[#Macro.events+1]={t=endT,type="key",key=id,down=false}
end
end
macroRecordedDown={}
Macro.recording=false
Macro.duration=endT
if#Macro.events==0 then
setMacroStatus("Nothing recorded (0 events)")
return false
end
if save~=false then
return Macro.saveCurrent(State.macroName)
end
return true
end
local function macroVim()
local ok,vim=pcall(function()
return game:GetService("VirtualInputManager")
end)
if ok then
return vim
end
return nil
end
function Macro.stopPlayback()
if not Macro.playing then
return
end
macroPlaybackToken=macroPlaybackToken+1
Macro.playing=false
Macro.waiting=false
Macro.activePlayName=nil
local vim=macroVim()
if vim then
for keyName in pairs(macroHeldKeys)do
local kc=Enum.KeyCode[keyName]
if kc then
pcall(function()
vim:SendKeyEvent(false,kc,false,game)
end)
end
end
for button in pairs(macroHeldMouse)do
pcall(function()
vim:SendMouseButtonEvent(0,0,button,false,game,1)
end)
end
end
macroHeldKeys={}
macroHeldMouse={}
setMacroStatus("Playback stopped")
end
local function macroApplyEvent(vim,ev)
if ev.type=="key" then
local keyName=tostring(ev.key)
local kc=Enum.KeyCode[keyName]
if not kc then
return
end
if ev.down then
macroHeldKeys[keyName]=true
macroExpectInput("key:" .. keyName)
else
macroHeldKeys[keyName]=nil
end
pcall(function()
vim:SendKeyEvent(ev.down==true,kc,false,game)
end)
elseif ev.type=="mouse" then
local button=tonumber(ev.button)or 0
local code=Macro.MOUSE_CODES[button+1]
if ev.down then
macroHeldMouse[button]=true
if code then
macroExpectInput("mouse:" .. code)
end
else
macroHeldMouse[button]=nil
end
local mouse=lockMouse or LocalPlayer:GetMouse()
local mx,my=mouse.X,mouse.Y
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize or Vector2.new(1920,1080)
if type(mx)~="number" or type(my)~="number" or mx<0 or my<0 or mx>vp.X or my>vp.Y then
mx,my=math.floor(vp.X*0.5),math.floor(vp.Y*0.5)
end
pcall(function()
vim:SendMouseButtonEvent(mx,my,button,ev.down==true,game,1)
end)
end
end
function Macro.cooldownKeys(events)
local keys={}
for _,ev in ipairs(events or{})do
if ev.type=="key" and ev.down==true and type(ev.key)=="string" then
keys[string.upper(ev.key)]=true
end
end
return keys
end
function Macro.play(name)
if Macro.recording then
setMacroStatus("Stop recording first (F6)")
return false
end
name=name or Macro.selected
if not name or name=="" then
setMacroStatus("No macro selected")
return false
end
local macro=Macro.load(name)
if not macro or#macro.events==0 then
setMacroStatus('Macro "' .. tostring(name).. '" is empty or missing')
return false
end
local vim=macroVim()
if not vim then
setMacroStatus("VirtualInputManager unavailable")
return false
end
if Macro.playing then
Macro.stopPlayback()
end
macroPlaybackToken=macroPlaybackToken+1
local token=macroPlaybackToken
Macro.playing=true
Macro.waiting=false
Macro.activePlayName=name
local events=macro.events
local smartKeys=Macro.cooldownKeys(events)
setMacroStatus(string.format('Playing "%s" - %d events',name,#events))
task.spawn(function()
local function waitForCooldowns()
if State.macroSmart~=true or next(smartKeys)==nil then
return true
end
local blocked=Cooldowns.getBlocking(smartKeys)
if#blocked==0 then
Macro.waiting=false
return true
end
Macro.waiting=true
while#blocked>0 do
if token~=macroPlaybackToken then
Macro.waiting=false
return false
end
if State.macroSmart~=true then
Macro.waiting=false
return true
end
local parts={}
for i=1,math.min(#blocked,3)do
parts[i]=string.format("%s %.1fs",blocked[i].label,blocked[i].remaining)
end
setMacroStatus("Waiting for cooldowns - " .. table.concat(parts,", "))
task.wait(0.05)
blocked=Cooldowns.getBlocking(smartKeys)
end
Macro.waiting=false
return true
end
while token==macroPlaybackToken do
if not waitForCooldowns()then
break
end
if token~=macroPlaybackToken then
break
end
setMacroStatus(string.format('Playing "%s" - %d events',name,#events))
local speed=math.clamp((State.macroSpeed or 100)/100,0.25,3)
local start=os.clock()
for _,ev in ipairs(events)do
if token~=macroPlaybackToken then
break
end
local waitTime=start+(ev.t/speed) - os.clock()
if waitTime>0.001 then
task.wait(waitTime)
end
if token~=macroPlaybackToken then
break
end
macroApplyEvent(vim,ev)
end
for keyName in pairs(macroHeldKeys)do
local kc=Enum.KeyCode[keyName]
if kc then
pcall(function()
vim:SendKeyEvent(false,kc,false,game)
end)
end
end
for button in pairs(macroHeldMouse)do
pcall(function()
vim:SendMouseButtonEvent(0,0,button,false,game,1)
end)
end
macroHeldKeys={}
macroHeldMouse={}
if token~=macroPlaybackToken then
break
end
if not(State.macroLoop and Macro.playing)then
break
end
task.wait(0.08)
end
if token==macroPlaybackToken then
Macro.playing=false
Macro.waiting=false
Macro.activePlayName=nil
setMacroStatus(string.format('Finished "%s"',name))
end
end)
return true
end
Lock.ActionBinds={
list={
{id="superjump",label="Super Jump"},
{id="jumpbtn",label="Jump power"},
{id="soru",label="SORU (Flash Step)"},
{id="target",label="Select target"},
{id="aim",label="Aim toggle"},
{id="speed",label="Speed toggle"},
{id="boost",label="Boost toggle"},
{id="sangz",label="Sanguine Z cursor launch toggle"},
{id="follow",label="Follow"},
{id="elev",label="Elevation toggle"},
},
capturing=nil,
token=0,
status=nil,
label=nil,
lastLabel=nil,
heldFollow=nil,
holdPrev=false,
followLabel=nil,
followLastLabel=nil,
boostLabel=nil,
boostLastLabel=nil,
sanguineZBindLabel=nil,
sanguineZLastLabel=nil,
heldBoost=nil,
holdBoostPrev=false,
holdSpeedPrev=false,
}
local function actionPress(id)
pcall(function()
if Lock.mobile and type(Lock.mobile.press)=="function" then
Lock.mobile.press(id)
end
end)
end
function Lock.ActionBinds.trigger(bindId)
local ab=Lock.ActionBinds
local map=State.actionBinds
if type(map)~="table" or ab.capturing then
return false
end
local hit=nil
for id,bound in pairs(map)do
if bound==bindId then
hit=id
break
end
end
if not hit then
return false
end
if Lock.isFree()and(hit=="follow" or hit=="elev" or hit=="superjump")then
return false
end
if
hit=="follow"
and State.followBindMode=="Hold"
and type(bindId)=="string"
and bindId:sub(1,6)~="wheel:"
then
if ab.heldFollow==bindId then
return true
end
ab.heldFollow=bindId
ab.holdPrev=State.followEnabled==true
if not ab.holdPrev then
actionPress("follow")
end
return true
end
if
hit=="boost"
and State.boostBindMode=="Hold"
and type(bindId)=="string"
and bindId:sub(1,6)~="wheel:"
then
if ab.heldBoost==bindId then
return true
end
ab.heldBoost=bindId
ab.holdSpeedPrev=State.speedEnabled==true
if not(Speed~=nil and Speed.boostOn==true)then
actionPress("boost")
end
return true
end
actionPress(hit)
return true
end
function Lock.ActionBinds.release(bindId)
local ab=Lock.ActionBinds
if ab.heldFollow~=nil and ab.heldFollow==bindId then
local wasOn=ab.holdPrev==true
ab.heldFollow=nil
ab.holdPrev=false
if not wasOn and State.followEnabled==true then
actionPress("follow")
end
return true
end
if ab.heldBoost~=nil and ab.heldBoost==bindId then
local speedWasOn=ab.holdSpeedPrev==true
ab.heldBoost=nil
ab.holdBoostPrev=false
ab.holdSpeedPrev=false
if Speed~=nil and Speed.boostOn==true then
actionPress("boost")
end
if not speedWasOn and State.speedEnabled==true then
actionPress("speed")
end
return true
end
return false
end
function Lock.ActionBinds.refreshLabel()
local ab=Lock.ActionBinds
local map=State.actionBinds
if ab.label then
local parts={}
if type(map)=="table" then
for _,item in ipairs(ab.list)do
local bound=map[item.id]
if type(bound)=="string" and bound~="" then
local name=item.label
if item.id=="follow" and State.followBindMode=="Hold" then
name="Follow (hold)"
elseif item.id=="boost" and State.boostBindMode=="Hold" then
name="Boost (hold)"
end
parts[#parts+1]=name .. " = " ..(bound:gsub("^%a+:",""))
end
end
end
local text
if#parts==0 then
text=ab.status or "No action keys bound"
else
text="Keys: " .. table.concat(parts," - ")
if#text>150 then
text=text:sub(1,147).. "…"
end
if ab.status then
text=ab.status .. " - " .. text
end
end
if text~=ab.lastLabel then
ab.lastLabel=text
pcall(ab.label.Set,ab.label,text)
end
end
local fl=ab.followLabel
if fl then
local bound=type(map)=="table" and map.follow or nil
local mode=State.followBindMode=="Hold" and "Hold" or "Toggle"
local ftxt
if ab.capturing=="follow" then
ftxt="Follow key: press a key / mouse button… (Esc cancels)"
elseif type(bound)=="string" and bound~="" then
ftxt="Follow key: " ..(bound:gsub("^%a+:","")).. " - " .. mode
else
ftxt="Follow key: not bound - " .. mode
end
if ftxt~=ab.followLastLabel then
ab.followLastLabel=ftxt
pcall(fl.Set,fl,ftxt)
end
end
local sl=ab.sanguineZBindLabel
if sl then
local bound=type(map)=="table" and map.sangz or nil
local stxt
if ab.capturing=="sangz" then
stxt="Sanguine Z key: press a key / mouse button… (Esc cancels)"
elseif type(bound)=="string" and bound~="" then
stxt="Sanguine Z key: " ..(bound:gsub("^%a+:",""))
else
stxt="Sanguine Z key: not bound"
end
if stxt~=ab.sanguineZLastLabel then
ab.sanguineZLastLabel=stxt
pcall(sl.Set,sl,stxt)
end
end
local bl=ab.boostLabel
if bl then
local bound=type(map)=="table" and map.boost or nil
local mode=State.boostBindMode=="Hold" and "Hold" or "Toggle"
local btxt
if ab.capturing=="boost" then
btxt="Boost key: press a key / mouse button… (Esc cancels)"
elseif type(bound)=="string" and bound~="" then
btxt="Boost key: " ..(bound:gsub("^%a+:","")).. " - " .. mode
else
btxt="Boost key: not bound - " .. mode
end
if btxt~=ab.boostLastLabel then
ab.boostLastLabel=btxt
pcall(bl.Set,bl,btxt)
end
end
end
function Lock.ActionBinds.cancel(message)
local ab=Lock.ActionBinds
if ab.capturing then
ab.capturing=nil
ab.token=(ab.token or 0)+1
ab.status=message
ab.refreshLabel()
end
end
function Lock.ActionBinds.start(id)
local ab=Lock.ActionBinds
if ab.capturing then
ab.cancel()
return false
end
ab.capturing=id
ab.status="Press a key for " .. tostring(id).. " (Esc cancels)"
ab.token=(ab.token or 0)+1
local token=ab.token
ab.refreshLabel()
task.delay(10,function()
if token==ab.token and ab.capturing then
ab.cancel("Bind capture timed out")
end
end)
return true
end
function Lock.ActionBinds.finish(bind)
local ab=Lock.ActionBinds
local id=ab.capturing
ab.capturing=nil
ab.token=(ab.token or 0)+1
if type(State.actionBinds)~="table" then
State.actionBinds={}
end
if id and type(bind)=="table" and type(bind.id)=="string" then
for _,item in ipairs(ab.list)do
if item.id~=id and State.actionBinds[item.id]==bind.id then
State.actionBinds[item.id]=nil
end
end
State.actionBinds[id]=bind.id
ab.status="Bound " .. tostring(id).. " to " ..(bind.label or bind.id)
markDirty()
end
ab.refreshLabel()
end
function Lock.ActionBinds.clear()
State.actionBinds={}
markDirty()
local ab=Lock.ActionBinds
ab.status="All action keybinds cleared"
ab.refreshLabel()
end
local macroHotkeyConn=UserInputService.InputBegan:Connect(function(input)
local focused=false
pcall(function()
focused=UserInputService:GetFocusedTextBox()~=nil
end)
if focused then
return
end
local bind=Macro.inputToBind(input)
if bind and macroConsumeSynthetic(bind.id)then
return
end
if Lock.ActionBinds and Lock.ActionBinds.capturing then
if input.UserInputType==Enum.UserInputType.Keyboard and input.KeyCode==Enum.KeyCode.Escape then
Lock.ActionBinds.cancel("Bind capture cancelled")
return
end
if bind then
Lock.ActionBinds.finish(bind)
return
end
Lock.ActionBinds.cancel("Bind capture cancelled")
end
if Macro.targetBindCapturing then
if input.UserInputType==Enum.UserInputType.Keyboard and input.KeyCode==Enum.KeyCode.Escape then
Macro.stopTargetBindCapture("Target bind capture cancelled")
return
end
if bind then
Macro.targetBindCapturing=false
Macro.targetBindToken=(Macro.targetBindToken or 0)+1
Macro.setTargetBind(bind)
return
end
Macro.stopTargetBindCapture("Target bind capture cancelled")
end
if Macro.capturing then
if input.UserInputType==Enum.UserInputType.Keyboard and input.KeyCode==Enum.KeyCode.Escape then
Macro.stopBindCapture("Bind capture cancelled")
return
end
if bind then
local target=Macro.bindTarget
Macro.capturing=false
macroCaptureToken=macroCaptureToken+1
Macro.bindTarget=nil
if target then
Macro.setBind(target,bind)
end
if Macro.onChanged then
Macro.onChanged()
end
return
end
Macro.stopBindCapture("Bind capture cancelled")
end
if input.UserInputType~=Enum.UserInputType.Keyboard then
if not lockMenuOpen()and bind then
if Lock.ActionBinds and Lock.ActionBinds.trigger(bind.id)then
return
end
if Macro.isTargetBind(bind.id)then
Macro.selectTarget()
else
macroToggleBoundMacro(Macro.bindIndex[bind.id])
end
end
return
end
if input.KeyCode==MACRO_HOTKEY_RECORD then
if Macro.recording then
Macro.stopRecording(true)
if Macro.onChanged then
Macro.onChanged()
end
else
Macro.startRecording()
end
return
elseif input.KeyCode==MACRO_HOTKEY_PLAY then
if not Macro.recording then
if Macro.playing then
Macro.stopPlayback()
else
Macro.play(Macro.selected)
end
end
return
end
if bind then
if Lock.ActionBinds and Lock.ActionBinds.trigger(bind.id)then
return
end
if Macro.isTargetBind(bind.id)then
Macro.selectTarget()
else
macroToggleBoundMacro(Macro.bindIndex[bind.id])
end
end
end)
local macroWheelConn=UserInputService.InputChanged:Connect(function(input)
if input.UserInputType~=Enum.UserInputType.MouseWheel then
return
end
local delta=input.Position and input.Position.Z or 0
if delta==0 then
return
end
local focused=false
pcall(function()
focused=UserInputService:GetFocusedTextBox()~=nil
end)
if focused then
return
end
local bind=Macro.wheelToBind(delta)
if Lock.ActionBinds and Lock.ActionBinds.capturing then
Lock.ActionBinds.finish(bind)
return
end
if Macro.targetBindCapturing then
Macro.targetBindCapturing=false
Macro.targetBindToken=(Macro.targetBindToken or 0)+1
Macro.setTargetBind(bind)
return
end
if Macro.capturing then
local target=Macro.bindTarget
Macro.capturing=false
macroCaptureToken=macroCaptureToken+1
Macro.bindTarget=nil
if target then
Macro.setBind(target,bind)
end
if Macro.onChanged then
Macro.onChanged()
end
return
end
if Macro.recording or lockMenuOpen()then
return
end
if Lock.ActionBinds and Lock.ActionBinds.trigger(bind.id)then
return
end
if Macro.isTargetBind(bind.id)then
Macro.selectTarget()
else
macroToggleBoundMacro(Macro.bindIndex[bind.id])
end
end)
local controls={}
local statusLabel
local lockStatusLabel
local lockTargetLabel
local macroStatusLabel
local macroBindLabel
local macroDropdown
local cleanup
local api
local TARGET_KEYS={
targetPriority=true,
targetSticky=true,
aimMaxDistance=true,
aimTeamCheck=true,
aimTargetPlayers=true,
aimPvpOnly=true,
}
local function onStateChanged(key)
if Lock.isLockedKey(key)then
State[key]=type(DEFAULTS[key])=="boolean" and false or DEFAULTS[key]
local c=controls[key]
if c and type(c.Set)=="function" then
pcall(c.Set,c,State[key],true)
end
if Lock.tierUpsell then
Lock.tierUpsell()
end
return
end
if key=="combatTimerHud" then
pcall(Combat.syncTimerVisible)
elseif key=="legitMode" and type(Lock.applyLegit)=="function" then
Lock.applyLegit()
end
if TARGET_KEYS[key]then
Targeting.dropSticky()
end
if key=="aimMode" then
Lock.clearSilentTarget()
Targeting.dropSticky()
Lock.setMobileLock(false)
elseif key=="aimEnabled" and State.aimEnabled==false then
Lock.clearSilentTarget()
Targeting.dropSticky()
Lock.setMobileLock(false)
elseif key=="aimActivation" then
Lock.setMobileLock(false)
Lock.selectTargetOff=false
Lock.silentManualHold=nil
elseif key=="silentAutoSwitchMobile" or key=="silentAutoSwitchPC" or key=="silentAutoSwitchMode" then
Lock.silentManualHold=nil
elseif key=="espTransparencyMode" then
ESP.applyTransparencyMode()
elseif key=="followBindMode" or key=="boostBindMode" then
if key=="boostBindMode" and State.boostBindMode=="Hold" and Speed and type(Speed.setBoostOn)=="function" then
Speed.setBoostOn(false)
end
if Lock.ActionBinds and type(Lock.ActionBinds.refreshLabel)=="function" then
Lock.ActionBinds.refreshLabel()
end
if Speed and type(Speed.refreshLabel)=="function" then
Speed.refreshLabel()
end
elseif key=="speedEnabled" and State.speedEnabled~=true then
if Speed and type(Speed.setBoostOn)=="function" then
Speed.setBoostOn(false)
end
end
if key=="platform" then
Lock.setMobileLock(false)
end
if(key=="aimTargetNpcs" and State.aimTargetNpcs~=true)or(key=="aimTargetPlayers" and State.aimTargetPlayers==false)then
Lock.clearSilentTarget()
Targeting.dropSticky()
end
if key=="moveBlacklistKind" and Lock.MoveFilter and type(Lock.MoveFilter.setKindFilter)=="function" then
Lock.MoveFilter.setKindFilter(State.moveBlacklistKind)
end
if key=="moveBlacklistEnabled" or key=="aimBlacklistAllM1" then
if Lock.MoveFilter and type(Lock.MoveFilter.refreshLabel)=="function" then Lock.MoveFilter.refreshLabel() end
end
if key=="infiniteSoru" and Lock.FlashStep then
Lock.FlashStep.infiniteSoruStatus=State.infiniteSoru==true and "enabled - waiting for cooldown" or "off"
local label=Lock.FlashStep.infiniteSoruLabel
if label and label.Set then pcall(label.Set,label,"Infinite Soru: " .. Lock.FlashStep.infiniteSoruStatus) end
end
if type(key)=="string" and key:sub(1,6)=="mobBtn" and type(Lock.refreshMobileControls)=="function" then
Lock.refreshMobileControls(true)
end
if key=="menuScale" or key=="platform" then
if type(Lock.applyMenuScale)=="function" then
pcall(Lock.applyMenuScale,true)
end
end
if key=="kenTrick" and State.kenTrick~=true and Lock.KenTrick and type(Lock.KenTrick.update)=="function" then
pcall(Lock.KenTrick.update,0)
end
if key=="kenInvisible" and Lock.InvisibleKen and type(Lock.InvisibleKen.sync)=="function" then
pcall(Lock.InvisibleKen.sync)
end
if key=="statsHud" then
if Lock.overlay and type(Lock.overlay.setHudVisible)=="function" then
Lock.overlay.setHudVisible(State.statsHud==true)
end
end
if key=="cooldownHud" then
Cooldowns.setVisible(State.cooldownHud==true)
end
if key=="hitboxEnabled" and State.hitboxEnabled~=true then
Combat.restoreHitboxes()
end
if type(key)=="string" and key:sub(1,3)=="fps" then
Lock.Fps.sync()
end
if type(Lock.refreshMobileControls)=="function" then
Lock.refreshMobileControls(key=="mobileAimX" or key=="mobileAimY" or key=="mobileChipPos" or key=="platform")
end
if
type(Lock.refreshPcButtons)=="function"
and(
key=="aimEnabled"
or key=="aimMode"
or key=="aimActivation"
or key=="followEnabled"
or key=="elevEnabled"
or key=="aimFloatingBtn"
or key=="jumpPowerEnabled"
or key=="lockAccent"
or key=="pcButtons"
or key=="pcHudX"
or key=="pcHudY"
or key=="platform"
)
then
Lock.refreshPcButtons(key=="pcHudX" or key=="pcHudY" or key=="pcButtons" or key=="platform")
end
markDirty()
end
function Macro.toggleAim()
State.aimEnabled=not State.aimEnabled
local control=controls.aimEnabled
if control and type(control.Set)=="function" then
pcall(control.Set,control,State.aimEnabled,true)
end
onStateChanged("aimEnabled")
return State.aimEnabled
end
local function register(key,control)
controls[key]=control
Lock.premiumize(control)
return control
end
local DROPDOWN_OPTIONS={}
local function toggle(parent,key,text,description)
text,description=Lock.lockTexts(key,text,description)
local ctl
ctl=register(key,parent:AddToggle({
Text=text,
Description=description,
Default=State[key]==true,
Callback=function(value)
if Lock.isLockedKey(key)then
Lock.tierUpsell()
if ctl and ctl.Set then
ctl:Set(State[key]==true,true)
end
return
end
State[key]=value
onStateChanged(key)
end,
}))
return ctl
end
local function slider(parent,key,text,minValue,maxValue,step,suffix,description)
text,description=Lock.lockTexts(key,text,description)
local value=tonumber(State[key])
if value==nil then
value=minValue
end
local ctl
ctl=register(key,parent:AddSlider({
Text=text,
Description=description,
Min=minValue,
Max=maxValue,
Increment=step,
Default=value,
Suffix=suffix or "",
Callback=function(newValue)
if Lock.isLockedKey(key)then
Lock.tierUpsell()
if ctl and ctl.Set then
ctl:Set(State[key],true)
end
return
end
State[key]=newValue
onStateChanged(key)
end,
}))
return ctl
end
local function dropdown(parent,key,text,options,description)
text,description=Lock.lockTexts(key,text,description)
local defaultValue=DEFAULTS[key]
for _,option in ipairs(options)do
if option==State[key]then
defaultValue=option
break
end
end
State[key]=defaultValue
DROPDOWN_OPTIONS[key]=options
local ctl
ctl=register(key,parent:AddDropdown({
Text=text,
Description=description,
Options=options,
Default=defaultValue,
Callback=function(value)
if Lock.isLockedKey(key)then
Lock.tierUpsell()
if ctl and ctl.Set then
ctl:Set(State[key],true)
end
return
end
State[key]=value
onStateChanged(key)
end,
}))
return ctl
end
local function textbox(parent,key,text,placeholder,description)
text,description=Lock.lockTexts(key,text,description)
local ctl
ctl=register(key,parent:AddTextbox({
Text=text,
Description=description,
Placeholder=placeholder or "",
Default=tostring(State[key]or ""),
Callback=function(value)
if Lock.isLockedKey(key)then
Lock.tierUpsell()
if ctl and ctl.Set then
ctl:Set(tostring(State[key]or ""),true)
end
return
end
State[key]=value
onStateChanged(key)
end,
}))
return ctl
end
local function syncControls()
for key,control in pairs(controls)do
local value=State[key]
local options=DROPDOWN_OPTIONS[key]
if options~=nil then
local allowed=false
for _,option in ipairs(options)do
if option==value then
allowed=true
break
end
end
if not allowed then
value=DEFAULTS[key]
State[key]=value
end
end
if control.Set then
control:Set(value,true)
end
if type(control.Get)=="function" then
local got=control:Get()
if got~=nil then
State[key]=got
end
end
end
end
local function applyData(data)
resetStateTo(data)
Lock.applyTierLimits()
Targeting.dropSticky()
Lock.clearSilentTarget()
Lock.setMobileLock(false)
syncControls()
Lock.setMobileLock(false)
if Lock.overlay and type(Lock.overlay.setHudVisible)=="function" then
Lock.overlay.setHudVisible(State.statsHud==true)
end
if Lock.overlay and type(Lock.overlay.setHudPosition)=="function" then
Lock.overlay.setHudPosition(State.statsX,State.statsY)
end
Cooldowns.setVisible(State.cooldownHud==true)
Cooldowns.setPosition(State.cdHudX,State.cdHudY)
Lock.Fps.sync()
if type(Lock.refreshMobileControls)=="function" then
Lock.refreshMobileControls(true)
end
if type(Lock.refreshPcButtons)=="function" then
Lock.refreshPcButtons(true)
end
if type(Lock.applyLegit)=="function" then
Lock.applyLegit()
end
end
local function setStatus(text)
if statusLabel then
statusLabel:Set(text)
end
end
local function profilePath()
local name=sanitizeProfileName(State.profileName)
return PROFILES_DIR .. "/" .. name .. ".json",name
end
local function saveProfile()
local path,name=profilePath()
ensureFolder(PROFILES_DIR)
local ok=writeJson(path,snapshot())
State.profileName=name
if controls.profileName then
controls.profileName:Set(name,true)
end
setStatus(ok and('Saved profile "' .. name .. '"')or "Could not save profile")
markDirty()
end
local function loadProfile()
local path,name=profilePath()
local data=readJson(path)
if not data then
setStatus('Profile "' .. name .. '" was not found')
return
end
applyData(data)
markDirty()
setStatus('Loaded profile "' .. name .. '"')
end
local function deleteProfile()
local path,name=profilePath()
local existed=false
pcall(function()
if type(isfile)=="function" and isfile(path)then
existed=true
delfile(path)
end
end)
setStatus(existed and('Deleted profile "' .. name .. '"')or('Profile "' .. name .. '" was not found'))
end
local function resetDefaults()
applyData(DEFAULTS)
markDirty()
setStatus("Reset to defaults")
end
Lock.UiPerf={active=false,running=false,open=true,graceUntil=0,hooked=0,errors=0,lastError=nil,mode=nil}
do
local U=Lock.UiPerf
local RS=game:GetService("RunService")
local signals={RS.Heartbeat}
local beforeFn={}
local beforeConn={}
local handledFn={}
local handledConn={}
local conns={}
local saved={}
local pauseApplied=false
local function connFunction(c)
local okF,f=pcall(function()
return c.Function
end)
if okF and type(f)=="function" then
return f
end
return nil
end
local function canDisable(c)
local okD,ok=pcall(function()
return type(c.Disable)=="function" and type(c.Enable)=="function"
end)
return okD and ok==true
end
local function collectBefore()
if type(getconnections)~="function" then
return
end
for _,sig in ipairs(signals)do
local ok,list=pcall(getconnections,sig)
if ok and type(list)=="table" then
for _,c in ipairs(list)do
local f=connFunction(c)
if f then
beforeFn[f]=true
end
beforeConn[c]=true
end
end
end
end
collectBefore()
function U.applyPaused(paused)
if U.running~=true or U.active~=true then
return
end
if U.mode=="disable" then
if paused==pauseApplied then
return
end
pauseApplied=paused
U.paused=paused==true
for i=1,#conns do
local e=conns[i]
if e.disabled~=paused then
e.disabled=paused
pcall(function()
if paused then
e.c:Disable()
else
e.c:Enable()
end
end)
end
end
else
U.paused=paused==true
end
end
function U.tick()
if U.running~=true or U.active~=true then
return
end
local shouldPause=U.open~=true and os.clock()>=U.graceUntil
if U.mode=="disable" then
if shouldPause~=pauseApplied then
U.applyPaused(shouldPause)
end
else
U.paused=shouldPause
end
end
function U.scan()
if U.running~=true or U.active~=true then
return 0
end
if U._scanned==true then
return 0
end
U._scanned=true
if type(getconnections)~="function" then
U.errors=(U.errors or 0)+1
U.lastError="getconnections missing"
return 0
end
local added=0
for _,sig in ipairs(signals)do
local ok,list=pcall(getconnections,sig)
if ok and type(list)=="table" then
for _,c in ipairs(list)do
local f=connFunction(c)
if f~=nil then
local okS,src=pcall(debug.info,f,"s")
if not okS or src~="loadstring" then
f=nil
end
end
if f==nil then
else
local isBefore=false
if Lock._uiKeepAliveFn~=nil and f==Lock._uiKeepAliveFn then
isBefore=true
elseif f then
isBefore=beforeFn[f]==true
else
isBefore=beforeConn[c]==true
end
local key=f or c
if not isBefore and not handledFn[key]and not(f and handledConn[f])then
if canDisable(c)then
handledFn[key]=true
if f then
handledConn[f]=true
end
conns[#conns+1]={c=c,disabled=false}
U.mode="disable"
added=added+1
elseif U.mode~="none" then
U.mode=U.mode or "none"
end
end
end
end
end
end
U.hooked=#conns+#saved
Lock.perf.uiHooked=U.hooked
return added
end
function U.setOpen(isOpen)
local open=isOpen==true
if U.running~=true then
U.pendingOpen=open
return
end
if open==U.open then
return
end
U.open=open
if open then
U.graceUntil=0
U.paused=false
if pauseApplied then
U.applyPaused(false)
end
else
U.graceUntil=os.clock()+0.45
end
end
function U.install(isOpen)
if type(getconnections)~="function" then
U.unsupported=true
U.running=false
U.active=false
return 0
end
U.running=true
U.active=true
if isOpen~=nil then
U.open=isOpen==true
elseif U.pendingOpen~=nil then
U.open=U.pendingOpen
else
U.open=true
end
U.pendingOpen=nil
U.paused=false
pauseApplied=false
U._scanned=false
conns={}
saved={}
handledFn={}
handledConn={}
U.mode=nil
local n=U.scan()
U.hooked=#conns+#saved
if U.open~=true then
U.graceUntil=os.clock()+0.45
end
return n
end
function U.stop()
U.active=false
U.running=false
U.paused=false
U._scanned=false
for i=1,#conns do
local e=conns[i]
if e.disabled then
pcall(function()
e.c:Enable()
end)
e.disabled=false
end
end
conns={}
for i=#saved,1, -1 do
local s=saved[i]
saved[i]=nil
pcall(function()
if type(restorefunction)=="function" then
restorefunction(s.og)
end
end)
end
saved={}
handledFn={}
handledConn={}
U.hooked=0
U.graceUntil=0
pauseApplied=false
Lock.perf.uiHooked=0
end
function U.getState()
return{
active=U.active==true,
running=U.running==true,
open=U.open==true,
paused=U.paused==true,
mode=U.mode,
hooked=U.hooked or 0,
errors=U.errors or 0,
lastError=U.lastError,
unsupported=U.unsupported==true,
conns=#conns,
hookedFns=#saved,
}
end
end
local Library=VindUI
Lock.plansUrl=nil
function Lock.copyPremiumLink(_name,_url)
    return false
end
function Lock.tierUpsell()
    -- No purchase prompts in RoseXiterHub free-source edition.
    return nil
end
pcall(function()
Library:SetScaleRange(0.8,1.15)
end)
pcall(function()
Library:SetBlurEnabled(true)
end)
local Window=Library:CreateWindow({
Size=UDim2.fromOffset(760,520),
ToggleKeybind=false,
Title="RoseXiterHub",
Subtitle="Blox Fruits PvP Suite - Free Source",
Icon="x",
})
do
local topbar=Window._gui and Window._gui:FindFirstChild("TopBar")
if topbar then
local asset
local okAsset,result=pcall(function()
if type(writefile)=="function" and type(base64)=="table" and type(base64.decode)=="function" and type(getcustomasset)=="function" then
if type(makefolder)=="function" then
pcall(makefolder,"RoseXiterHub")
end
writefile("RoseXiterHub/logo.png",base64.decode("iVBORw0KGgoAAAANSUhEUgAAAIAAAACACAYAAADDPmHLAABRSElEQVR42t29aZQk13Ue+N37XkTkWmtX7+gFQDeWxr5ygwgtlCjLkihaECXZHtuS7LGPxvZIZ8Zjj2dE8IzsY/uMZ45pHXkbaWRpzLFIizS1cxMJghsIEAuBbmyNRm/orbpryzUi3rt3fkRkZmRWZnVVo2mPlGCysrMqIyPi3XfX736XsOWHUu/VhwECgGOPZT9vvwQ63wTt6oBwBDh56SQfALAWG5raZqgZM3USpgUA7ZT7x6k46r/u+sH7JSNa/PefxsfoNZSMaO9122r/dSUQXQRQDkVrkejaZa9TkdeTAA5sPyA4CpwvQ3fVoMe2QwHg9k9kPz8C6OAbSbdyfnQtC68AHgeouPC7m6BzHdDSPtBc5yStxYamUkPNOaZawtROmbqOqOKZSvmCx/XBwkdu/bnEnv5UL37/2oyuW5TYDhYtamS/71rVthEtWdVKINoMRWtLomtBJgxL5QM6dxq6uww9NyIIjxcXaAuCQNe06z8MHDsGKi78yYWTfAAHgOY5rs0xXWqtcMUtUDdf8LVyg6cwhUba4qhMBNQQ+hYBNSTSyo9fRSptqlYAtPFn61EBWm0g4IoCLQBAyFUFmkhM9jPuqNaDqqxhDVOdunStasmItu2ibq/OSHNJFLXdchIncWDxgBQF4fbbofjI1rUBbXbxe7u+t/izJ8C7+jsehOY5XqxZrqZMHBsuuVlCeZWRtjgpE4W+TgjbnApR4IlSIQqkQyiXAQBOiEr5Nzr5s7HzRx+W851eeI1OBymXNWDV1KgGrIqkIolpaNhRRVAVdKala5dVIi+tQHSh6QS13bJUhs6dhp4vQ5dvhPSEYFgbbCwEtJXFP/ZYtuuxCC4ufG2OSVqWl+JtTOVVRkxMETHSNlPIjJQ5iMoEF7MTEHzMPiyTkZi8gKIoAgB4zRbeSTwwDX/KFz0eEoBIAcBQtvhxHMMw1HOkJukoTCSWobCRpHFHEYhoIoKgIhqrIFLRzrTMRZeFq66vEXqCgAXIse3Q9SZhshDQVlU+FsEnF07yXGyI6wFzyzLHhpOADaUtrofMqTUGKTMFxDZhg4DYc2JCFzEsMUzKiSeGTzkMA3gh8ppSiGDoLLymhJH3/vQ9UhgK+guQFN4zrJokKWACgVeBCSR0KomNxUjokaq4ULymKghEAud9IxHRoCphKl4iL1J1Io1UliKvBxYPSF8INmkSNhSAD4+o/Gj1dZ7bc4jQPMeoWUbHcBxak3TY1MMWp9aYIGbjDBsQW0JqQc6GYWS5xIElCj37IAzIqLcM9swKct4zYGEskKojAwvAAbDjT8/9l11C/7Y+PXyyLFZd7302wh5KBuJERVQ9i6YkJul6SZGog4pTBA4qznrxaSQ+E4SqhGXxUeI8yl7QMwtvva7x9CEpmoSBEGxKAAaLf+wx0KVLoEcXj/LSviNkV85wb9cnLWtmyjOc2IYh6togZgMyFkTWhxyExoW2bEpqpWKIQgEZ5xKrIgEFFASGQ7BYRgBWT8JCgIGqp6G7bszbXhW/hXcNzPrfyvUTFyWj2Y1XZYV6CMSzAyRR0ZSEU0uhE+O8TyUJNGw757uJt4lLJI1UHdS7NBKvWnKhq/uVzoqEVed72sDN3CBzp4/qlxaOyPbcJEwSAtpo8QHg9qNHTXHxa6uBiTvWRCGbxLZNaOrGaRx4TQMblgMEvlQrm6oNpZp6CcVJVKqb2bkdlT316fAGG2F3FGJGCdMCKZFmJ6aq1DtF1fxsB/8HaGEder8fvIAWFmkQdOmQAuy/r+sOPfRCil+mo8eUkX+P/77i8SGAjlwH5QuhqkTgLtSsOudXXMrn4k56ptXovJV0dZkRxDCaqKeWtqmVwHRd0kkNBamlKE18w4eu4uNEfFR2vjmd+qIQHDtyxPdCxXFCQOMcvp947BMMPIbvOwF+aQFsV87w7nrAzdXAxOG8IZy3oTEGHWPj0IXkTVgumYiqqJcirScxR0HZz+zcV79lfmf4gAnktk66urPVXTLLzUtYaV5Eo7WEOO2AQIObU7iHNHoTN1iwIZEu/FILlm/4M4oJ/xwnN0PnhI2+e/T9MSe67qtUEZoSKtEs6qUFTJW3o2RnfGSmL8AHLzcb8TOry+1XxdkVBseaUiP2aJiuj2PjkyixCcreJd57xS4XJVd8bTr153IhuGMR8vkbIcAn8PFPPCajjiFN8vZnT4CjfPH7Oz+cN4SGJeraQGwQ+zS0ZRuZwFSrdczAcxlBMnvDzfUH53eF39tOVw6fv/I6HTv5dZx46wUsrV2QOG3D+TT/tjHOqRbOSAdSqrhOkWHhuEOH1K0fZsu5tA2ORiAYNghtFVPl7bx37ggOLjyIbbUbtWK2vdZYS76wspQ+bTwvq3AnTtyKj6nlvIsjEyQpu1S15BR1FyVXhjRBvIjMJxgTHdA41T9u8dfYWqaOrZG1Tk1AgQmN9eVyBVOmYmbT2FV231i6b/fByo923PItzx//Ip4+9sc4f+VNcT4moizEU1UoFKrDArCl2/h2Ilu6Hl+jVz0wrZO44s/hYxEoEwKi/t+JiBoOdFttHx/Z+z4c3vFeVMy2V1eXO59eXtJnrVJbHZZdN1nzXO5o6hNLPm2qc6JlNyXOTRKCoimg0cXvhXpYOMnNsGSyxW/bbXbGrMhyEGo98MZFlcCWozrNBUE4lZruwq33Tn+wVE9/4PnXv8h/8uxv6+LKGWUiVgW8T+F8ClEPUdnSdqPrtu3///SgCWdEIAKIGEwWTCY3EyIzlT304MEfp1t2vFc0KX3m0oXWJw1VFpPYr1GqS+3UdYy3cUKNdIZn08tuxU9JxTWnU19Luh7FELEgBAZ4nBTAlz4MWlwELZyEOblwkmeaIc9IYJqtwAYVb9OOWGvKoTcuqpmgEk7TNjJmOppJbr7zwbmf7+ild37sc/8YT77wSe3GTSYCpS5G6pNs8eGhKtAtqlqdbCz+S63Vd+Ch/f9GrzDTjgJRBxEHhcBwQLFr0vFL35CLa6/Rvu1HDm2bXTjc7rZOQcMOsxryxqUwGkigSZyojQDXjLCNoGkHODl7BTOLM1jcDl14DPjSE8BHegIAgI5tz1R/uhtcbTU4qoRmsRFYnTW20vXWREGo1kUlayvhPG0jwsz0Tr3r8N2zf/f4xW/u//Xf/1/lwtIJZmZKfYzUJRAVaME9J2h+Q/XPzh7/Dn5xz1R6cYAKDIe02j5Hr154UrZN7V3Yve3Ge+K0ecYLrVnDbFVSISfWWDWJamcqxFqDUJpS5Vi0tWMawVvAGQccPQY8AcB8GI8zPgwsHAXXV8Hl8CSnlcjIamgDa6z1HWtgA8BFTFopz9h5IjNd3+nvuuXO2V/85iu/P/exz/4TSV2XRTyStJOd8LBvP9jNqrkW0DF7XK95z4/75PXTHLT5L9brLQTZnRQVeHVgMvCS0qsXn5RaNF27cecd93e7nRNe7IrAEyU2hU8FqAn5lloO4WKCzqhOx5e1vjqDBQD4q9BHnwCZR/E4HdsOuvsi+NRu8MpK21AS2rBkTEQda3jKWtEwtVSuztoZG9i58py/6fBds7/w1Mt/MPufvvR/ChM4cQlcmuTO3QTnm/Lgg/7rbjn6r7H96fqIg1cPQGHY0BuXvynVaKa0b/uRI0ncOQYftonhU8NpyCKEilhuwoehdtuElRia7q7rTSvAUw5YOAaYRz/8OC0cBTdWwameMdsqoaHYcuqMZS9WjYbemKhUo3pYCeY1iBduv3/u7xw/99S+3/rM/yZMzHHahffpmD1f2I2aSUAWBUwKwK9lr/9X8w62di7X7bS1b1oNB3Ti8jOyc/rm2o7Zgwfa7fg5DgIvqU+JrUtdqt5C406gJVWZrQFpawlJa1p7WsBs3/44u4uZ7Z9ptLhNlmfDeePxVhBWyjZ1LuISVSoztC116dSt9039xS4WH/63n/57PnEdk7i4v/hZoDfOwyUMCrw0rKOv2275TnsBdB3/nib8fhAO0lW+T/IwmtnQqSvP+cM737lQLdejRiM9ag0BHjGlqTfOCJklnY52y5rvaC1RXdpd15WVzBcwjy08bur57o8qoQkaLesqbVvispXYhhQhiuo0Y4DpXTcGD83sMH/5N/7wl/Tc4nEjInAuXmd3h+3v6MXmUe/QB2hrTxrznk5O+OiWthutD9aIhs5zc/9tdAU0fCQikBKYGEwMaOEIWsyNr9cEBIKTLl9pnpLbdj5yE5N5M0n0olfvPUzM3kgptJKYVQ0aHWAq0rS1hG25FrDnm6BoH2hu0VCbmUz9AFH3okGJDYhsGJhSKeK6cjqza//MB5959ff41VPfFGaLJG3lNp9A4CzNQb3UBg1uJwEAD6fgOBMR0uukwnnYex7kXHQo7bpxIic/Z6KCAHD/+LQJLXCteoiYwGRAYIRBgMQlEPHw4iG9tOgYIXA+QWgrOL30HF659CW+beEHP9hqdF4OAhv7hFsgSlNml3SNaP2A9+llmkoNLe0DxYsgu6sDQuck1eZK1F0ynOCcqdemySZs4rAdlMthNXE+Onhr/cGOW775s0/9phAxJ2kH3guIFVAeSdZS/r/ejeSCeuv9iQz8gXUZQXpboRPlqe5+nK3Sf19zyVBoXwv1ZYV06JwJBBAX9uuQRF8nQ5J9OxPDsgXAePS7HsWTX3kSnbiNrGQoeQGp6D9l5yMqSF0XliN++uTH5cDcwzfXp6YfbCy5z0UhVWP4bpRwilLNNZrnTICy1OZY0DlJ6Bwgu7TvdbIrJQKYqMwcoU5B3DUdtpYMhzaUqjF+en5n+L6vHPskLq2cBhP37b4KgUgK25BAQ64+5wLAoN7NLFR6lDAxcth6zl0LGkChkP5T8p8E6WuI0bpob8cTMlVM+Tln514Qgok2fKuCkC0oE8GwhWWLKCzhu97zCF547iiSJAunhTwgMrJZBobNi4PhACvtt/DaxS/h7t0ffF+zkXyTHHdguNF1nGjcdVG57hXCzYRpLTbk9r1Odq0T0IHUEMRwxKBE25za0FgiE0RSTj3C3fvKt3X98k3feOn3lYg49fF6u6oKpVylU8+6MYgMmAyYbP6aC6o1zwnoVu30eJEYFN8yL1khWfpZHEg9hDxUfV47lv53Dux273xt4bwNiMxAeIecWrrm4KFvDHPBC2wIQwbbZhdwx5E7sTC/E6ura2AAXjyUNL+msS4hvMQwFPKx85/VwwuP3lSuTt3WWvZLRqgMNp0useG0zRGVCInhKW/kZCcgewBAc47JLjGlvsVzlYBTJvbOBZXQlJ3z0fzOygMnL73A5y6/IQSQ9+nQrlVlEClIACEC56qdiMEwUMlyAMwMwPZvaPEG6rAyvoZwbGDnlSQDZqgHgWHZwGkKCA2WfagYle98MmBYMFkYDkHIBYAtuK8NaKDF3kY0QAV/g5lRCiLAM/btuRF7bpjHnp17cfrUW/Bs4LyHIs8ISibY62Ao3oFtiMvNk7rYPM576+94oGFaz3DE5bTVDkqulAQh81K7xQHK5OaYDiSAXYsNTYEJjojrdWqnCRMnJooCayyFtkKzJvS3vXTiq/A+XQeGGIAkKPsFSa5Gc2eKCNPVeTAFMBSAOQBTkHm7MP3bo8X67zWuf8/mZ3Gyh6hH6jpodVdgycAjzk4PLjvjXjGUuK+lDAcwHIIpQGSrCGy5rwW4J7SbCNMwwdZDs/vSW3hmhjUWpTCC6yhuPnAIURU4sO9mvPCtV4BSCSBFnDISF8P5BF7QT7FTwSCIOkCBN688hT1T991mDc2SciMNI+s0MWlqOCrXKWx4Qm4G7NQ2Q+0lJlMnorTNQcmSV2KNfOgc7Pbdlb2ddGXH8bPPAWB2PoHm4ceI3w0lgcmMerbjiREnXTz4wPfiR77rr6DV6YLJDOEkMkDImJBtHbAiP+4oyGMUmUOFdDMBUIdf/71fxqlLr8CaElJVECR3qAYRTCYAAQxHYApQK83hXUf+AkJbGtZ2o985pH0GL2gdWmjwmigrwvo0gwcZtiiXSghNiPvvOQDxwK2Hb8GTU9/EUusCuk2HdhzDUwI2WcSgSsMmgXq+QMhnV15Cx63uKFem9rbW6ByxD2GJLYGSbpvjeol8yjS1zZBtxkw1RwSeppbEFDrmMAw4ZASJT8zUXGlvs3PGXFm9IADYi8/DUh3pQ1EQEYQUyG+wkCAKyvjqC3+MR+75EWyf240k9blTuB5SM3ZBh+zmBMjVCNyrV2UX71EpBXj/w38Fv/b7j4OZICyZSdJ0cO5kQGTBHMByCaqEW254J6arC0jSTqb6hzKYGHLIhs9zDPpHh42NglAuh9i+q4btu6ewsKuGuYUK6jMllGoWa0vAve8+jH9259/H4qXLOHX6FI6/8SpefvUVvPz6MSytXB6rYAQeBsBa55J00mUzbbftbaD7LRYOvLGMxHMqRFU3TZAr1IyZuJMwdT1TIz3HYYnICsinqfHsAyjZoIRdS40L6MRNTND//Vsh2qtgDXah5QCtdhO//+XfymyVy8qc3nt47/uxrpfhfzs/eM97DycOMvKe5K+d99nv/OCz4h0UikY7xq0H7sG9h74bznmEtgzDYa7qg/x19gxMCQBj5+yN2Lf9ViRpG1CFiEBUoaIQHaRiRRUiml+rQCUPbfO/670nhZ9eBSIegIcNCWGZYQMCGwAshfRZFnkEQYBatYJqrYZqtYwgsLkIjUm750mj2Lew1r0INtgFkGVDgUlTYwUUloga6Tnu+qxP0y4AyOx/1rHTtcSWicMgMInvhGGA2aXVC3A+BRPnKcgN8tR5WCgQCHk471AuVfH8q1/Hi699C3ceuh/tbpLb05EklxYyiDq8owg0JHtUVKmT3K68+uy94Pse/BBeP/siOskqLGftJiLZOTBZGAphKILhEm654WEQOIseiphFnaDy12km7W8ALYZtMji/tVWP5WfbOPrMBQTGolIuoWQjvOdHDuLBH5jHZz/1bfzGv/1tLLcu4tLyW2jFK3CagC1AnG+2MWuRCZtHo3sJNE2zoDRkKhnxKXdtiQNPpGWisJF1YvGgS7cGALAak1ci77xhw6EC02uty/lFyVUqGlqAfPV2iYeKBxHwma99HJ24m0UD/Rs0OJQWnXMdUac6RtoxBuWrwx8lIsRJih1zO/Fdd/0ovANCW4HlEgyXYDiC4QiBKQNqsH/7HZiv70KSJjl4u/f9imLaSjXPNajPNERfi2XoJ+dTpBIj9V0kvoPEdZC6NhLXRuK6cNoFBQlsKQFHMYS7WGku4cWXXgQzcPz1E1havQw1CaKqQaVeQrkSgg3W4SxGgSaAohUvQ9RNG+JQyBsfRGQ1HlrrdspkgaxLN/It6viAA1siCoTZgMTAqPpSnHbyzNpm8HE9rIv0vXEnKUphGacvHsfXnvs83veOP49GOwEzjbfpI8ZWMWHxdeyfDx2nl2jpdFO844734cUT38D5pRMITAVMSV8DMAeohDO4ec9dcN4N46WH0Dq9xc/Vfb4xvGY5ht57mRK3YIrACMDIoiCAwXm3E+UYXfIKC4NWsogzpy4hbgGnzpzEWnIJPm2hk3TgfAwvbrD4V4EopL4DqJQEMEaziNa5EqXOcdm0KK6XCQLYriOqhkAiROUyEMcxRRISPBgsfW9NJKv26VVz9wIRzTNrDp4MiByc6yKwFXz52T/AnYcexszUPFzqC4WW0Xz9evz+uMUfj90fUc8ARD1KYQnffe8H8R+/8C9gTZ6jQOaFixBu3Hk3SraGxMV55m8AYFUA0rPxKhBxEHWZ3QfBIIKlMiyVEJo6LEow+eITCD7XFl4doC4zkeL6AY5LFXHXIWzM48qlBNXkVhyYElxqH8Na+iI6aWa6dNKuQDECytPdBIUKgyyLEInEVC4bJF0iGKDriOxcFhbne6GMKErzWNpTrxCytXpNvkuogGKRTCVa47HSvIwvPPUpfOgH/gYSdXnGYGTx1+H416t8bBAxjC5+bz924hi3H7wPdxx8J46efApRUMt3FDA/vRN7F25G6mMQ5WoWg10uIvCS9hfdUISQphHaOiKeQsBVGIRQJXhNIRojkSZSaSPVDrwm8JpkmUj0wrfMkQxtCWcuH8Nbl4+hvFzCI8em8dLpLyJxIXZU78J86Ta8tfY8zjaezuHj4dhk0DjMgWED8aAAAKIIWa9lA5EDRaPNd066ROTzRHcE0viai3VZjOqhwvDkwJogdV1EYR3PvvIk7j78btyy/wg6cZJn2K5t8cep/KH/H/msF8V77/0ATl98A15SWGKoKm7afReIGC6PHnr+ixeXJ8AIliJUeQ6lYBYR12G5AoDhJUEqLbT9ZXT9GhJpQjQDwg7qR3l9gQgE23dVAzJox6t468pr8HBYaV7Gl7/6Fbx5+Tk0WktQFZTsHHZU7sBt8z+CN1efQMetIOAoFwLauC6iWctd1mgL6rfe5Y++AKRCNI0yYjQRAiDj8l49JS14nLopiVCoMsAekEKBBRaGY0AFn/vGJ3Bw9+EsJ6C6YUfOZgRDR6KGcYtPICRJgh2zu/DQrd+Hr774GYQ2xMLsbkxV5tFNOlnK1afwkkAVCLiMut2OsplGZGYRUASFIvFttNwltNIrSHwTTuP+rszSxwybq/9RbMEgeycwHODU4kvopg0ADql08bkvfB7duAsiAy8eK52zuNw6joXKYRya+X68sfIlNNMLWc4CMpReHvglChElgEGFRS+hjFVxFJoRAUAFcK5LjkAhB4BjaBD3DMmQI7QRsr3oC6gwlHsQZwPHCdh3UQpCvHn+FTz90hN4z73fh1Y7BjNDr+blX00rbLDz+0JAjG6S4r5bHsHrZ15Gu9vEnm03IU47SH0MEQdDIWp2Jyp2HmU7A8slQIHEt9BwF9BKFtFxq/DIkknMBtyrF/QKXb2FVgyjoQrRUmBKWFw9jUtrJ6EqSH0HTrtor3Wh6nJT4sFsEXEdV7pvoJVewf6pd+P02tcQSxOZH68jYPPBKgmEGAFCMNqSktEuoTIgLrBdz0RKVG0DCMcHFuMivkkxAQ0VeHLUSh/nnsJTgtR3YE0ZX/zWp3HrwXtRr8zAed//7NWzfKOCMD5Vu06Ick0mkiIIQjxw63vx2ad/C634MqJgCgGVMVXejbKdRWTqIDCcdNFILqCVXEbHLcNJFh4atgioBGIeNHQUy8S92sYkLAcYqUtw4uJz8JLASRfOx3CS9O9VsZFGoQi4gtiv4Wzjaeyo3InTza9dU/dUtQ3EIFLJw8DiI+oTM0Tr4nuAoKIbFrzGpYgHJ8QgZIUVwyGWGhfwJ0//Z/z49/4s0tTlOe7N73pdVwmc0Amcx/AimmUhxaEdN7F7+17snN+BuOtw8/x9MCgjMCWoCjpuDc34ElrpImLXypG4AQJTzjt3uL+1s+iIxue0dVg8FYCKIrAh3rz4PFba56GawvkunCTwkuTOpu+XtAuYYBiO0Ewvoh7uQj3YjdXkLAyFBZtfzMUMutW9pjSObWUCA0OQ/cb0buDVmGQ2RuiI+kxKJHP4SBiJayOydXzrlS/hnkPvxo17b0UnjnNM3JjFx+TFn6wxBqlbydPJziVZRc0LkEZ45PDPIe6mKAd1JD5GM17EanwOrWQRog5MFoEpZW1a1ANs8rDQrzM3Oua8B/0Qhi2anWWcvvwiAEEqXXhJIJrvfvV9IMs459pwiJX4FOrh7smmeJ0dDACkmxWAdYXekbbaLYaFQpkvIAKhFN4bOIphNATE4/PP/A5+Zuf/lIWEukFi52rOXtFaySDv7rzL1KtP4B2gaQi4CPAGhgwEXbx68SswAdB1a/kihQi5WoCGDZo3tZBqvGohaPRXChhmnFz8NrrpGkQTeJ9k9l58vlmkkHUdZ2QZibTz9PWEkHDrUEqsZzbxI8DdLYHetbBDB1lBycMq51KkaQfGEF4/8wKeefnLKEUhvMhVFl+Hb/4QqUTu/XqH1KdI0hjduIVu3EAcJ3CdCOhMAWkNEAtlDw1aiOoxnj39SZy6/BzKYR2BqcCaCCZv0CTOwCCae9nrqoA6efGHfqUKyyEuN87g/MprABRpbve9zxNLKmMaaIvOneTX6dD1K3l5vZCiVx0YYn07ArBOlfSblAYnMaHFUUc+gV5cDQ+vHl7S3PFJkKYdEAFf/NansLS6DGvsoJ5fXNyCatUx9r6XrHE+QexidJN2tvBJDN8tg7rToLQKqAWRB4IWqLQGRG3MTm3DI3c+hreWXoPzKQIT5Sqf+xB0nVSb0GHVs04h6HAY6n2KE4vPwud1AicxnKTw6uBzEItor5qow/dCi/WOnmnFmPXQTWfveGs98nSVbryrdLRIXjyBzyICn8BJDGLB5dVzeOLZ30VgDbxof9FFMFRelkIFMfu95mXhFEnaRTfpoBs3kMQd+DgC4hmQrwBqAPZQ24JGq+AoRhiEKNs6VBT33Pgods/dhBPnn0VgIhTrXlr4UpXCwvbel4KQ9s5V+mFHVh6WLOY/u/wyVlrn8hpJPMgu5k6fDGnODe6wYh036NjysHnbGmCkBrth5ulq/U89yc40gYjLtIDrIAgsnnnlT3Dy3BuIgjDPu28Q3yv6OfnUJ4jTDrpJE3Hcho9DIJkF+xpYbWZTTQcarsBEXYRBgFJQRxRUEdoSjAnBZPHonR/CYuM0lprnYU048KQnAj90jMrXsWbLsEE7WcXpKy9Chxy/NFv8Alp5U63yRGAEmblQGqMhNkemdRUBMGPi8IFkb+4pQ0/N69WiaZYf9wlSH8NLgm7axOef/jhUZOB06kAb9EydisCLR+pSxEkXnbiFTreFNCZQMg32NZBmCRLhDnywDIQthEGAMKghDKqwNoLhIEvgkEGcdrF3+yHceeARvHL2a4N6fk/zSPGydKhhZ9DBq8PaSQdAGSKLU4svoBMvQySBz69ZxEHFQSXTAH0Vc5UnKcNpF17TgdYpPDermK+uAcbWHOga+xwVyO2cist8AU3gJUbi2zCW8eqZZ/Hsa19BOcq1QLHOr5ojflzu4LXRThpI4hSU1mH8DEjDvBM5gTer0LCJIDCI8oUPbAnWBDn0m4tbCkmS4j1HPggiwVtXXoHlqL+o63PsI7QOoz5JH6GeOX5XmmdxfuXV3PHr9Hd/Mewba+zH3mkBUwAnHaj4CVpZNwW15y3BbmkyJn4rXf4Djz0rtjhJ+04Rs+KJ5z+FRmsNhk2/9iD5rncuQZx00Ikb6CZtICkh8POgXuKKPByvwQerMKGiZKt9VW9N2G+/opFQM+uxc6iXp/HO2z6AExefQZJ2cuTSsG4dFYhJCageAljE49Tic3mmL7f7koV92utR0M37UgqBoSBDAdP4z/U15vVwAot2kK5DE3UfOdQPDVN4SeGkC7Di0vJpPPnt30cUBDnaRuDFIc29+07ShE+BwM/C6FQfqy/UQcpLoMAhsmWUbBVBkC88W5By3qI+0LQy5Ngx2nGMuw4+ioXpvXjjwtOwHOQOHTC8SfNrkIJVlKJzmO1+wyHOr7yKpdZZKHwO7EjyTJ8vIHu31sAq6uCkXQDYjtl2fL3CQMk82T4sKhcvLdqljWjfirZT80atPkAyA4lmMKoYadqGtQZPHf0sTl04AWtCJK6b7fpuA3HSBbs6Ap0DIcjSsOSQ0jLEthCEIUpBFVFYhrUZ+JPJgJQmw8+KEZ4ImAzee+dP49LqCay2LvaFYDSlO/TZMfUKZoNOsoZTl5+HqEPqu32779X1MQciio3+G93/nKdoMyHC24jMtmACtOjV9Bocis5HT0hE+nhAVRnJFIx48P2ae5o7RglSieE1QSdZxeef+Y9wLkYct9GJG/DOINRtsCj3TZJDEyktga0islWUbBWhyR082D6YdHPZxaxu30262L/9Vty+71147dzXe+xGfbsqhdBPiuGfFPMUAgLj1OUX0IyXsrxHL+7XNEcUZXjCnEp04nPUuROVflFqoE11na94HUyAnyhLG7ZHjQI7J2mIfuFioOa9JEhcB2wIr599Dk+//Lms4chXEdFsXkwiKFIkugThFsJc3Ue5g0eUq/txlUQdDSXXw88IhMSleNdtP4bUd3Bu+TVYk2Upe4ssvU3RB4f2MD5ZXsKQxUrrPM6vvAJA4Hw3T4ANFn80gbN1o7oJ5f12BMAPfdfISdJwL/3mHYFhER20caUQTfPWpwTOx+ikqzh98Q0EOoOAauipnVSbSHQZbJDH82WENgJzkAlIsawMTM4eTsAeEgGpSzFTW8A7bv1RvHHxm5mD2oOyT4KlFYgfRRVvXn4u8/h9nu+XtBDuFZJFYxK+1yYYWyHU3IIJGEpQ6DiKN3obFDuZDRTNsnmqPodPN/GeI4/hfff8LFLvM8CICmJZgkMTYVBGKawhsBGsCQGyfVVdVM06JroazfIN5Rhyx47B6HS7uPfG92GuthMnzn8LlsIM8LrB4vccvwurr2OpeRqqAifdvNiTDppKIMM2aQPzfS2CoZvUEryZRGDxhkpxA4P6pWLVa3/2PH1SQiduIDRl/OQjj+P77v4ZMBtYDhD7Brp6BcSCUjiFMKjAmhAmJ1UYAn1gAl/cqMofueE6nNmBaBZuvfeOn8aF1eNY616BYTv4O4w2g+SIo7TZd/yc78L5NIOZ9XP9cvV8j0x4Fu9bv9ytI/WDEXb1t+8E5gWHfs+9jJHBt0mYQAatZA2Hdj2In/+hX8Ote9+d+QLEeOKlj+Ezz/47lKN6ltDpJXOyfqqJAJJR268T4ea6DpGsOYK/m3ZwcMedOLT7Abx27mtZkUhHteMAjGE4wNmll9CKL+cmLQv7fO7wqW4l5t9y4bWfldTraQLW39fC9unzJ+lQ9W/zC5/V2TvxGh65/SfxN//cv8VsbTdUFd2kgY898b/gK8c+htfOfgunLryCemm2T+YAobEFmnUaRofdj+GCkg79XoraLLfoiXN4z+0/gTht4MLKG7AmykLY3FxIjjY2CLDSvohzy8cyoEcv7FMHVQf0Mn7fKWq7a0jPbsIEDPe16hiEDk1gt7ya3aIckq0q+NAjv4S/9D3/BF4cwqCM04sv4lf/8Ofw8tmvILAlQD2+8tKnEKcdMAfrARm6OVTxcPyumDBboi8QBELqEszVd+KhW34Eb1x4CqlPMkdzRJOICk5dfhaJb2e7Pgd69MCdAikk1b7zFKN6PTUAbfQNNEIAtQmaZCKGFwdrQvz19/8K3v/A30InbqBansZXj30M/+qPfg6X107DmgCJa4MN4/zScXzzlT9GKQjz0vIGgyRGfIHRnsNRe6/jXvfDQkY37uK+G9+P6eo8Ti0+h4CjvBKXxfyWQlxqvIHLzVM5wjfLZ4i4QZHnqoHZ9ROIfqVYrocArCvB5hm9YoJiBPmy0ZPJIHEd1Mvz+Ns//H/j/pt/CK3uGspRDZ948pfxW1/8B0hcByBC6jIPOnFdGDZ46uU/xKWVcwhM2F/E0abSddXD4j0VHf+3YyKEYupXRBBwhHff9iGcWzqGZncJBjZrfFVC4to4vfQCvKQZ0MMPgB4iPs966lXvzfBzJKm2hc/27RpfL0DISElYdcR52iwGjS3ipI3dc4fxiz/2H3B47zsRp20YY/Hrn/vv8YdP/0tYE0HUZzkBdXA+g02LOqx1ruDL3/6dvFC0RQg5dEuNJsO5AUY3aePQzgdw48578fqFr4PJZJECBzi7chSN7uUhoIcX18f5SZ+17O0o/81WC68HJnCjZMKI+hwUCzdODhm2iJMmDu15CP/jj/82ds4egvMJUtfGv/qDv4GvHv04ylFtqAu2356V76zAWrx06mt49exziIJSlp0bLcaMzfUrxg6lGk0S6UZCRHDe4ZHbfwrtZAkX195AZGtY6y7i/MrLoH7GLxPcIaDHVeP262UAih7YdfMBCHkSrGDne+GM9DNb2d2jsVdg2KKbtHB478P4Ox/4NVRKMyAiLDfP4Z9/6i/i+ROfQzmq51TzUmDd8AMhyB0qhceTL34S3aQDBmNMqWF8iLfp3sIJqWMQEt/Ftvoe3H/TD+GNS9+EkxRnl48i8Z2856AA8si5EXSzifnrLRR6nXyAHhZ+mAF3vLtNxUxxvrUMGXTjJg7teQB/5wO/nmXwTIDTl7+Nf/7Jn8KpSy+iHNbyxS966IWSsQ4EwbLFheU38cKJL6Nkc2cME1T+yM6eVMXbUCsUSuKMrFh0/40/hFppFkff+jya8ZUM8JlrLumFiFqgpNMx2bLvgBFYtyR8XUwAFRCyGOJg0VF2L1pv87tpCzfuuhd/+wP/F8pBDdYEePPic/jof/5ruLx6BqEtwXs3NgTtJ6AKT1GPIIjw7PEv4kpjEZaDPBNWqPOLDjJnsj41XIR4iWAiRkAFA+dNAFGCE4/QVvCeW38CzWR50EaOvLIHuQYK+etpAHq9EdfBBIgMtnTftvfxETrSipQ9qd8AYRAnbRzccRd+4cd/A7XSLKwNcfbKK/jop34Ga61FBCbI2q9HkLTFLI4OVdyy7zIcYK21iCdf+kRO8KAFB1UnpoY3svc6oddgNKzMtEAbN+98GId2PoQ4bfcLRUOOMnB1sMdIhNJ/Tsr/biQgQ+nuQj7YX4MA+BEJ6ncHEY140tonLJIekwYyjsDExdg+sx8//4F/g3p5HkSE80uv46Of/BmsthZhTAAvfqh4MRrOyJBA5LUHzXoUb9p5H145+xTeOP8CSkE5g1jJmKTQRvZeN2Ii0ckNqUrw4vHAwT+H0FZywec+X/KA6n0YDLPuOam/QkdAqONwFxthL/S6NoYMUraEgiYY6wvkfIFQlKMp/Hc/9q+xY/YARD0a3SV89FM/h0srp2Bt2F/8jYYpUs4t0CNwNpQVY2Zru7F/291YqB/El174GJxL8gXA+n6Wjez9WLj5sASNQw4REVIXY9vUPty973uR+CSHlxsw59zCOb8wfWcnS603I7r5MjJvqhRcHHRAg4wf0SBjoiMASxWPn/nBf4abd9+LOM1Ijv717/1tnL38KsKgXNj54ywfDQSOcg5ftmAKQGRQCmrYN38H4rSJm3bcjytr5/Gt459BOSzlQIuR4sgWWs11pKtXN6KhIUKSdnHfgR/C9qn9efNHmAFSenzIWd/49Zt8uoWk3XUqBknBEaS+ZPPQUIVBWGiYESdtfOh7/iHedeSH0YqbMMbgVz79t/DiiS+iFFaHvP3xDS+9ySBmwOJJQVb3V8INc3eiHEwhdQkCU8ZNOx/GV499Clcaixl/jhTQuzImyyeTsoXjwJ9jcgzSw6YQvPcoB1N4580/ASIDyxkczdAwKTbR+hrJd1oI9HolgnoHYiruzNwU0LDH34mbePj2H8YPveNvotFpoFau4RNP/FM8d/yzqER1eEmvmnNgUJ9pnNnmDRwRAMZ0ZRd2zdySq3yD2HWxa/YwAlPGky99HKEJ1vUWrsv1j8MIqG5cQ8D4mgHlDuEtO9+Nm7Y/BK8egcnZSHvNpUNU8xsDPXA95yPr9eoNLNiUnloenqSRvZe6Dg7uuhs/+0P/FN2kjXqljidf/CT+6Kl/g3JUh+vv/MlRbH8wAzGYTZ/S1eZ0rgcX7huAMvrsmB6Hdr0Lx05/FScvHkVoy/3cwFXtfRHvfzWGEUwGlooq3nXzh1AOpnPS6QEiORsBy+so8jeeKfo24GG6+QXenAboF8qLoxVyJ4cG9OmhLeGv/eA/RrU0g8AGOP7Wc/jNz/7PCGwIFdlEtTAXKWKYAn17YEogIuycPoxttX1I0iRv1c4WKXUppso7sFC/EV944bfySZs8Pr4vtGsJdD1GQIu8x+MxBMXjZD8JcdrBrulDuHvfD2ZawJb7wps5hjxMIfO2h85uFha2cXvgpjKBRYLkYXxAZtgMGXSTFr7/wb+K2/c/hDjpwEmCf/+Zf4hWZzUPHWU8k4MW4FQ9E1Bw/Cxl8wXKwQwObrs/4w+gQmknr9k7F+OmHQ9hceUMnnvj8ygFpYyUeUxEtCGvEMbkBq5aMMoin67r4oEDP4qF2gFAqU89T2RBMAVfgCbgwDanuofZAgb/rRMNfZuo4OKV9rFsY0AdiYuxf8ft+MAjv4Bmt41KqYpPP/lRvHr6aYS2BPG+35Ez1Bo2wmg18AA4J3AOYHMG733zd6MSzcJLOiCK1iL/nyCwZdy4/SF87eXfwVp7CdYEw+TWfez+GGcPY5xGxdUxA/2LIniXohrO4uGDjwEKBFzKhmTA9q8r06KTuRQUw0m1saXeTfQPjOIW35YJkKEkQ2HIUj71AgR88L2/iGppClEQ4eVT38Dvfe1XUQorGe8uitPqMWbOX8+pzOf09Oy+KYHIYqayC3vmjsD5ONMmY3ZhhtzpYtfsrYAyvvLyJxDaMC9U9czASIZwEg5AsTFmYChbM/gsk0EnbuGWnY/g4MID8OIRmBIM29whzHMaeTLrOxYI0HUsBxfhzkXwR7b4Bknaxf2H34d33vHD6CQtCBz+0xP/OxIXD9Ot5hPCRunceyq871nkO99wlNG0cIibtj+EgMM+Amcj3mCF4vCud+PFN7+I05deRRSU8+4b3RT/sG6CfHqQbBlfMCIYvPPGn0YpqMNwCGuifFSO6bOLEY3ArrdgAq7ngzeLLRsUZQY5eQLB2hA/+I6/DlVFtVzDN47+Ll584wmEQSm/8Rjb34bCDL+e6u/P7aEAAZdAytg5dRjbavuR+O4Q2mg8ugZIfYzpyi7M1ffjiy/+e4iXgvq/SnyvI82dQ42ehXBRJpiH/DoS18bumdtw197398NCy/nMpKHJaTQ5rTdOMLZE1Zs9+bo0hvTty4CnPrP9Hdx54yO4Zf9DSF2KtdYVfPorvwJmk5Mij8cPDtrKeCi5RD31b0IwB4iCOg4s3JtTsY/URDAGDq3ZMMjUJ7hp+8M4v3wCL576Esq2Mkg7byK+xxiIWdHe6JjvHtYQjNTFuH/fj2G2shcAw+RaoOcQ9iOoTc9D3LzDSFtoDdq0CcAIVq1nx9995wdgTYByqYyvH/1dnLpwFIGNBpU7ncQ1VKgt9FR/bvsDUwKBcMP8XahG83mpmCamOXWINi7rx49sFfu33YevvPJxNLorMBSswy5OyhPoBJU/NmIYU1DKuAYS1KJtePDAYwBRlhzKBZvIAGTWF9eutQgwRjAo11RyvYpBfXYwzWbYpa6LXdtuwh03PYLUxegkTXzj6O/CmCDrjB0YuTFaoFhXYBAPMn5B7vhNlXfhhpk74Vyak0wOq+dilQ0jqV9SIEm72DNzBGma4quv/CdEQZTP/llP4TIpvhcMk1ON5hEmYQhEAahBN2nj9h3fg31z90JUYU15iJZmkBii6wgUH3RnXLfOoD76tlDvT9IubjvwMGZq22Ctxetnv4XXzz6bjVkbtfnrtAD16VYHdj8b1mhMKc/4PYDAlIYdPx2nmTYq6hAO73gPnj/5OZy5/BoCWx5EBdhE4+i4Xa+byBMU+gSILN6x/6fyMTVhntEMClNJacMM4bUIhl5XJ3CEoSvj3BUYtjhy8F0Q9TDM+PYbT8D7FMwjk8NRNAUyFEUQstKpyVOnPdW/UL8RC7WDSFzc5+jrM3EUVX5hN6LPFah9CrXEJZip7sFsZS++fPT/Aee9jJvL9evYXMCkvgOMCSsJjCRtY+/0nbh95/fCq8vrBL1iUW9G8dZb664KC7uuJFEjiRsnDtXyNG7YcQtEHbppC8fPPgdj7BB2YEArp+smhPcnZ5KFNQFMHvJFtob98/f307jrmmh7oIiC2kUPAqZDpwwiwEmCmxYexpkrL+PomSdRCipZZDCpB0BGmMk26jWQydFFcZJl4ru4f+9fwEx5N4gZAZfAJhcCmKES+3WJBbcQOPCmqQgKF+1ciqnqNkxV50BEuLL6Fi4unYLhoM9hR+u6hXSEcpBz1vCe7Y8AEPbM3ompaAe8JOsqaDpR5ev4/kUgcwiDOm6YuwdfOfYf0Ok21hWTsIHK3xxd/ThU8SBD6HyC6WgX7t/7F7JZiqYEQ2HBFzATtMC19QDo9eIHEIwQIvVjcI8oKMPaAMyM1dZltLuNvNcPA7WNYlt5kXQx9/3JZITHHIHJol7ajhtm7srYQwuaQwtsHMXXPQpaFOBkQ55ZfhKp62Lv7J3oJB18/fXfQWijbIjTqLM3rP035SgWPyMY5hGUfpbSoONauG3H+7B3+k6ICqwp9QEuAyjZVeBjV+0ckhH8pFzf7uDe5Yo41CuzsDYAiLDcuJTV52kUxlUM3XqA0vxic5CHMWG+IwLsn78foS3nRJGj7dc6BvKt67mE18Vo6M86vnn7u/Dcm3+MiyunEJioT86EkcWfONByJFTUsXBzHV9Q0mzQ1AP7fhKBKcFyNOQQZmlw2kJu4O3Rx2xKAHjIBA9n7zpxIyvMkKDHt9jrByBCAc41iPl7Y9o5H8tuKJvVS2QwXzuIHbXe1C66uspfp4LXq/QBwTMh9QnmavtQjbbhiWO/mdfoZXxiZ5KzN4Z4QjGmZW4s7xCj61rYN3M/bln4bohkDqGljKbWwAB9eht6+42hep1NwDDWn9FoLyNJOxAVzE1tzwovBZAnEfWdvZ5AMPVKvbbv+RsOEZoqDsw90K8YSs9kjIuxNyCSHuoB6DewDpw95x1uWngn3rz0PF5966so2WpWXt4sbGwMD0EvQVDkDBxPPdODkCW4f++HUC/tyHwgE8FQmGkAmILmfPvForfhBKYjLFHDQb1hi6W1i1hpXYLCYfv8DZid2tFPtw4DOmmAjs3z4IZNXiQpASDsnj6CqdIOOE37Y+JHcfrjVf76tNzE+B0Erw6VYBZ7Zu7El1/+LXSTNgyZifH9JK2wTuXrZOaxYm4gq1jGmIn24J7dH8znAGURAZugj7QaSuheY4ZIr9UExAAMBZpNjBgzszcnQFxtLOKl418DEWG6Noe7Dz+CJO3mtC3DQjBI+Jjhqd1kUI3mccPMndlEzYmLN0nl6xjvXLGuwaNQjk59F/vm7kG728DTb3wakS0Pw9N1HEz8Kip/I0KKkeMQGcSuhdu3/wB2Tt0GJWQlYwpg2GZagLjQVjAB/bMpTt5sF3t4eILG4wSgZEQjo9qqbMKnKNhgZoMnn/tkPhQ5xg+8+y9j2+wepC7J7SvyxTd9rHwv5OvtfiKL/bP3IbR5X6Bevat3XB58cINk3bCE9c2eWbn24LaH8PypP8ZS62I2knV0mPUkXqEJi68bNZqMfFZUEHAFD+756execGngEHIvLKR1XdZXxQmOoqygY/FgrQoQGdWSER1ogDZguaSWoQlSwA/qFDqCmRcVhEEJr5z8Fr783KcQhiXMTm3Hf/Pn/wEMG6Q+huE808XD4E5jwnwIE2O+egA7pg7DSXdszF8cVtnvE4QfKksLBN47JEmCOE77U81GCzVFIXASY75yANtmDuDohS9mY1dG8tWTp5Pr2KbTjXsNho+TlYxb2D/zIA5tey8EDoEtgzns4wYGSGLeMk6w2NsgZNTkZt0y1HJJ0R5jAgJW7aIzcADJ5hE96TpWLGS07YYt/sMf/BMcP/McDDPuufU9+Lt/8f/A9rkb0IlbAASWLawJ82xf2AdIBKaM/fP3F8bM9hhHxsS2/Qla0h8SkSQxOt0O0iSGDRnzO6Zww8EFEBNkwoDpnnYgNYilBRMQTl7+Ft5aOYbQDMLPDe39Bjt7Ev/wpPYzLynu3/0h1MKFLCPKUW4KzEAI6NoY2HJ+IwU8hEz/W7voIOCBeA+Jl+WSGgq15wNkTvnk6R/EjEZ7Bf/8N38eb771EoyxOHLzQ/j7P/uv8P3v/knMTC3AeY8kTSACWA4Q2DKIGTunb8FUaQGp7+beuofm3Pk9Dn3nU6QuQZLE6Hbb6HY7SNIYbAnbd03jyN378eB7bsWd9x3E/LY62q1uf3L5KAp0eBoHYSl5A+14Ganv4Pm3/gDOJwD46vZeN6Hyr5o91JxsIsZstB937PhhCGRQMs6BI8Mt+Vt3/yVrZFXAw1CghsJMAxQe5q49fy/igInEGWPFxHFq1ZrQhloD69T0TPDI6+e/OvvmxeeUQCTihjBd2Qy8VXz9hT9EEETYv+sW1CrTOHLoHbjvtkdww+5DqJanYG2UhW1CCLmOg7PvgPMZ/79zDs6lA0JFnwFQjSVEZYvpuQp27JrDwUO7cdPhPThw807ML0yj005w/uwVvPn6BVw4t4JuO10Hvx7m/1MwAjTS81jsvgLxDoBipXMeUVDDnunb4XwXBJ6866+yuFefd6xDbfeiDturN+Ns43m00ys5zezmmUXWOXXZLFDdVb2L9tcfXnasTxofrqVp2nTOJ9Z6552IC6xf86K2ZLMzClm10wECGyk5UYgRsBPNGQCHHJKhhohMzXfiFn7jP/8jfPOlz+EH3vXTuP3mB7Awuxu7FvbhXfd+P5rtBlbXrmClsQRKy4h4Ht24nVXo8hsThAHC0CIMQ0Qli3IlgrEZMWMcJ1hZauDcmUUsXV5DY62DNM4oZI3NPjPIPFKh6aO4QwkeMS60X8pIqPrEEoTnz/4u9s/cg2q0Dc6n/VT0phhEcPVGkvXCmAuAeIS2jgd2/RQ+88YvgxDCSTCYJUQelANwNt0YQr0hXSAwi1MVJihxpJ2OQ9moxgBKVtUCQNRQTepVLVMs4K4aDoXJqVd4Uu6GtrIh2lRE+o0hx44/jddPvoD9u2/FHYfegcMH7sb2+T2Yqs5i+7Y92LPzIKrRVKE/MCvhepFswGPi0O500W52sHhxGStLTayuttBpxYi72cKwMbDGoFQK+mAK0kLHsq7PImZUbhHOt19GI74AgOA1ASlgTIjV7nk8c+aT+J5DPw+nMUB81RBvK+RUk4SIiBG7Jg5MvxM3zrwbr175AixHWTGMUjAYSlQ4hl4V/ksgWCqDiLvkxRM5DUwoXrpqrZGEqxo1vLargK0EPZepCSCASyJNTFcrKHn4NCEEq/XyfI7l4w09US8OoS2B2eDM+eM4e/4EnvjmH2C2voC5qV2oV+dweOcjmK4u9MM+IiBJHLrdBGnikCQp0sTBOw/xKEQSjFKplOc5B3V9Ki7+GJXdyw0wLDpuGRdbR/tzCyXPPbAkCEwJr176Eg4tPII903cgSds5UOMqKh+4yrxj3VR7majg3p0/iVOrTyNOG+C8r1CIQcrIGu5pwlj04ZZ6haJiZ8FkVj1pwmq8T2N1vqTWunyty6gEonYRQN2qph1VqqiWVcWZQDhV702QeC/LM9VdWV8+pKgYx0phb4xZYCKEtoTAhOh2E5zrnsbOeg3L6rEop0cS1wQu1A+YDYwNgID6RSQdmpNXhFWP9vmtnyzeI6Z8q/kcOulKxtsnXQh8/t2D5NU3T30MP3Lk8f5AqY1IJjat8q+y+KSMRDpYqBzGHQs/jK+f+TUwh4DvDg2v3NwwyOx6asF2KNEymBNx6tkEUoJKx6jGbVWxqg0AXA5FS0a0HuyWpKvqGGok8MKaeqhzqT8/U9mFUljrz9C9akqqN7BZsnidiFCJpnHz9kcQhSWUogrKUQWlsIJSVEEpKiEMSwiCjPqdEGSFEc2hUsrrPeKh+F4n9PX36GRCrHRPYrH9Wj5nsIXUd3NCx2yKR+rbIBDOrDyPoxc/i9BU4dVfU4hX7J/YLDkV53Dyu7c/hrnyAXgf58TUNGBGoY0Tfz0sVshV1IKdAOi88ezYm9QEgXcMTbqq9WC3lIxoORTlWiTatqqxXdWAVWFFEhuLeEkZ6tvt+GyttM3PVnexQoe5cDbqS9beMAggcS3smboH5WAWXhxIGaqclYZ7O7t3oWP4eoem5q7jJJLh93u5BPQ4+TOE7qm1byB1HSS+XVj8GF5ieB/D+RiJyzIkz5z5OFY7F7LJXD3mL5HBmBspElbl1ykDAqv+70QGPZUy5rP91xmRZCpdRHYKD+z6S0h8e0i7Eor3aViwBpPvsuilFuzgspnzwu6sqHohSRMfC6xIwNlat61qLRK1a5e9TkWiWFFN6hVJ40SJVcjYhC27Vjs5u3N69uKB7ffvPnPlmDBZ9nCFlo6NssfZjLwdU7fg4Py7AVUEXB1qDcE4tVnUdjSiMmmEA3AcepEGry2VcGLlSax0zgCqSHwHXuLc/iuECExSaH9nLLfP4Omz/y/ef/gXkPgoxzCMpH/fhr0vRgHDv88u7u4dP4zXrnwBRy/9HgwFuCoxVCEEFBXZWbmLy8HcRQ93lmGdGptonEoqUAQViRpeMSO6dtmrnYq8NkNRa1XTTkPnKoGkSeiTpOuCwCbidVkkevm2vd+1++uv/XaWkfM0pt+noAd6O1MFkBQVO4vzqy/Ca5qhYMB98Mio6uwxaRSTNkM3lXT8PIAhYIf208VOEpxZfQoi2TgapwkkH9vWs/vKg2ZReMByhKMX/ghT0Q5Uw7k+a3iP5oUmxfoYmy9b93sdSVAVs55eHAwbTIU784FXfqjWMRAGWj9UPk8e7a+9E4bDlz3pMjwn8LGzvuSDMJWldkPFltWFolPwak8COLAkCiNa4qq0kq6EVsVQJRVJOwFz3Gp0n9k7c+S7d87cTOeWXwWzncD0oZl3TpkP4MWBTIQTS9/AqZVnENl8LLuJMn6BPOEyIH3WMWwBA+pZVR3FKRdGzBZy4upzjt40m66lgEiKVHqL7/LUcu/YOjIEKzv/Pzn+L3LETlDIzdNwtHHNsxRHZidqNke5Ny9JVcBk4SWZMA1jtEs7G5U7Fx2k+dKtIuyeIQQxe+qAKimsl1YiUg+qAnGKJdGTNcBOlVNdi41ORV5ib5VQkcAlvsPsyXMnMJo0GvHLu6fn37j/xh859NYz/1QCE7JI7ybSmEujfE5wNhIugz6bPOUrgDhoDwvfQ/kW5hDqiKdPQ81Oul7dYj2BdY9dNDuHBE5cNpgqn9iFgsovdKv0cYaGPSxHIM0BLT1Ye++cC8K4OQGg9bDVIhuZUtZGTgAx5+ecDHyK0dLzyLEth1AVOTTzfq6G88fF6svsOfGgjop6FfEIKhJDNDJe1mKvU+VU7dzpQ4qFk1oLRbtLIglaGtamfSlJXOwlUc8tdbzabrnP3bP/zx36+qv/EVdaZ8FsMjTNuLGl/clZHhBCbm0h6mA1zaZ45kjYDElTcJZGdGavGEKFG6gYrzEGwlMktBjQzBYdtCHksALIU9xZF3NviJUDMffburW47wvOKLZI3kNDTs7Aoe0J7Oi56lUIIg1ZQAnT4Q24efp7oYzPkfIqK7W8kaSUwrmo5BvNVQ1QltqcKOAVpw+pPV+GRuUDisVzKpGXkHf7pHvRoGS9iW0aQ1ulgOvLy92nd+/afvy9t//Mzb/zjcclNGXuiu+r0hEWhtxWMwQ5C6jveeceLCYHjlD/AntzdCXHVQ3NougJQA4zG/Qd6sQhl33b2iee9oPx9TkWsM9nLL2AxGeQMxIQMQQ+S8L0/ZVcswGFHkkdY5I2i8+h4cYZlULZu9CNDZ04Z4jAsFyCqJd75n+aq8HCcQR4mhzHHq5lkjB1kfNJt6lhebf3clmaS6JLCwc0LkPtrhoUp6FrU16nAlGsnFTMhD4Q5lTVhfBdTX0D4Gi10f3kPfv//P/wwqnP4PiFryMwJaSuM2YX5O+QZPGrOCgLID4TALJg5cLImFz6+5pgeHH7QjBEVTsQgh6mXvtzzQfp34HG6H1CCnBegpIMtED+XZwvLmVzaYfzH+vCzTGCSNfiERRpbnWIMHuy7qcczOKxt/ogbpp+n4jRT7K3K+yl4Y3pQtUFIh4l77O1reiaeJ07DcUC1Gx/6HFyTRDPT6O8skrtchl17KBmepGNhqTiOTWBWoOoG8tKpRRM3bzrvkPfPv1Z7yTmwY0eI93DoD6MkqEAmaZQ+JFysM/fk6FpZUVsgKqH5H8jyF4XGXMGf6tD/sF652nM9EMqgrGkoFUk50sqfG8vDwA/snOv8sSYZ3/3D0iyR52+XuREud03FKJi5/z7bvhlU4nmP0uR+SMAjcAES3HsulaRdGXNV2mfWwucDzqptOb3ykoCPbMXah577HGqnwOVz4PWKitUCw012wklUicup6QaUOQNPAkiG4btuHNqYXbh1u3TBxa+feYzYjkgGbKrk2YPY1iNjRm9Vrx5gPT5fLLcQHbzqSBMouvbo4d25joW3nEblPp0N1jXzoYhQSiSVQ9MS5GTZ4tPFM+7WP7Vq5qOHqQeIPmevb9kdlbufA0l/neWomWf0hWbSktgEx96F8fTLnVtXy57WdNUZi5NS30WuvAg1Dz6xON07CHg7ibowvw0VlZWSY3hcokQ+oSYqjDGUcoAqxJTQJ1u580bdhy+t16aq71y7gmxHBI2sFN9AAlRoTewp9Z1nXNXPJYOsTL2m99HtMnb7Kkb4T6miVNPxk2jlE2OcrmGNi+aUOnjEAGXoRB5z85f5MPT37/oS/6jgURvQXgJHmvWmC40Sox0PULr2uplJU49z++VmxLoU3uhC78KmEfxOC08BjRyLVCfvQJfZXDDkNeIBC0iVwH7LokYUesZEna6afvMob333V8rzZVeO/8VYTZERH0nbnLaqkA4TcP8w1SYho0id5iO9wV6f080vjK2lSBtIJW5FsjDQ8JmGDh0+ESvB3vTWDnNHD6TJdPkPTt/kY/M/ljDB+6j1k69oiKrJG6FvXbFIUm065yveE3F02zi500s5fMz2sh3P54AzBN4HI8+ATr2EOCaoHR6hmhtGdUKodliklpEUdoGggDeOLVqHVsy4u1aN2mfOLTr/tt3z91SO37pKUlcmwITFWywjknqDHYcr+sa0skZtJ5p7v8cZOWwJdwcbTAVBX2PH2NQueO1xttZ2s1mECjnTapAFaiYOfmePb/Eh6e//1IauH8ZhNUXIbKqzlxRox1GkMC7tF2u+KQlvjaV+m47kVZ9v/Zs/8KvAh8B1ACP05cAHH0MOOOAfcdB56eWaaZJmCsT0lUmqSYkXQBkkahT8sZZCxZnV5pJ6+X9C7ftu33PowuXGid0qXlaDQfUaxUf9WC1yJuddwthiIWc1qna4r1eFxHkueOJSmCr61HULoSNqd6p0MdAet253qhg65ktoCJ7aw/i+2/4R7yrdvcrLnS/EtrqyxBdZbVXUnUdcjbxsUt9yXuzYv32mvNpJ5XzFae7zs/omVsgt98OffwJ6EcAGOBx+giAR58ALR4BLQCYWZwBZq9gucxU8YSWxjQT1dDCKgIpawqnVjkV9hSg0lprtF6Yrs0Hd+97300zld282Dih7XhFDVvKQI7cj7mp73rrILVKhfdHsmZjIyzCUIqYJuzKrW46WhcabKwFermBQRg6hgJxy3ud8waaMO8bNFCITId78PCOv8UPbf9vtRpu/2MJ5NdLtnpGnKwqmyupcx3jbZxQI50K627NtX3VGr9cdxKaWGYWDwgWIItVYOFXge8eqbURAHwYoGOPgWZPgKMFsF05w1wPuLYamDW2lqlja2StUxNQYEJjO2XL4RRZzDpylXIF903XKj+6lpy/5dtn/hDPnfo9XFo7Lk4SImKioSi91y/Y4wjiAQijX3YdztyNTw4V8Po03IKOcd00oy7CkLtQYELvFax43MAHGmFQ8wUqvas5w5NHYwzwDlnAaSjQuehGPjzzftw8/T7Uo12vOk4/bUPzrKa2zWSW4ZM1z+WOpj6x5NOmOidadlPiXHM69dJIxc3cIPEiZPlGyO2fgH6kAEUZEgAF8PgGQhCH84bQsNTp2qBkg9inoTU2MpFWbYgZUi4L0tnaTPhguRR8byO+ePjcyjF67cKXcerKc1hpn5fYNXM8oBYQQFzAwdOgzp9P3JZ8ds6AFbRgq2kUDjYOO7fViCA3TflcBOrRuNCIVaPRSakyhFco+i2jJJk6bjYKWYRcRT3cyTsrd2F//V3YVrpFa+H218TqF2DwNFG0zIl0UmCFhVrOuzgyQZJ2XarlklPUXZRc8ZMW//ECrqqIpBwSgp947BMMPIbvOwF+KReC3fWAm30hOG/D2BiQsXHoQvImNCUTGYM6B1onL5EnN1ObKt1SjsIHFPFtreTKzmZ82ay2z2OlfR7NeClH4fDQrhvAuQvdP0WS6r4QFD18WldcmSwD6/v5RuD/BUeVsltUMDW6rvmiMJ6un8tYT0g9dr5x/tmAyyjbOdSDHajbnSjbeV8J5y8why+L8c8Iu1cDRCviNBbSBrmgYcTHsfFJlNgE6l0Sea/Y5aLkiq9Np/5cvvh3LEI+fyME+AQ+/onHhEZcaho3crhnCgDg9qNHzdK+IzSkCTrWRCGbxLZNaOrGaRx4TQMblgPAl0yoVTZahUgokMhanQ1L0Z4otDcw624mnhF10wpf0pxDVqE0fmEUxeztYBUG9G1jqMAHfy9YN+RqLOuYjhaaR6eDK0Qm1fVlg9r/JI6DHFUgICLTZTKrAqww8zkPd0bYvUVEy4QghkjCipbXsAX4rkt8aihILUVp4hs+dBUfJ+Kjshva+XOnj+qxI0c8AIyq/g18k2EhuHQJ9OjiUS4KAbcsJy1rZsoznNiGIeraIGbTJWNLRNaHHMC4MFApIdSKIQ5TgoETKyoBswQgDQGyhk1G7adCAINUSCa0Ll+V8ETG9D3LyOtNEGJMaqGWazEpHnmHbs/CGAU8GKxCUBEPBjsQJSKaBjZI4dmJwkOSBBK0VbkLZxNDknZVXUm9SyPxqiUXurpf6axIWHVeqk6Ki/+lhSOyfTt00uJv4JwOhAAfBo4dy32C1dd5bs8hQvMco2YZHcNxaE3SYVMPW5xaY4KYjTNsQGwJqQWxRUjWCAdgH7KhgHtEAeJY1BLI8wBVjByj+x14bDQ5wQDefye+cvigAZkMjO48wEaYsg5XJyqs6iUwqRWTeI5TJOKg1inEQQNnvfg0Eh847xtJVcKy+ChxHmUvaDpBbbcsvfW6xtOHMpt/OxQfyeL9cYt/VQEYFYLbL4GwCD65cJLnYkM9bcCx4SRgQ2mL6yFzao1BykwBsU3YICD2aWJCEzEsMXzKicl+IgxghMhrSkCAsHjz/ouN2vrOPvw6NtgUhgL1ThVIAR8IjEpoAoFTSWwsRkKPVMWF4jVVQSCSLbyIBlUJU/ESeent+qXI64E81Du2Hbp+8bckAOsdw1500BOCpX2guQ4IzXNcm2OSluWleBtTeZURE1NEjLTNFDIjZQ6iMsHF7AQEH7MNy+QkJi+gKIryBc+8LSdx/7yiP+WLHw8130aaATgyjyOOYxiGeo7UJB2FicQyFFYkjaEIRDQRQVARjVUQqWhnWuaiy8JVJ80lUdR2y1IZvfJutvhjvP23kYscFoKiSdjVARUFYbFmuZoycWy45GYJ5VVG2uKkTBT6OiFscypEgSdKhSiQDgFloAw4ISqh179PfyZ2/ujD5m3Z3d7rDgB0kHJZA1ZNjWbQ/KQiiWlo2FFFUBV0pqVrl1UiL61AdKGn7vOFP1+GFlX+Zhd/C8nSySZhdxN0rgM6uXCSD+AAehrhUmuFK26Bup6p5IjWyg2ewhQaaYujMhFQQ+hbBNSQSCs/fhWptKlaAYokBn8mHhWg1QYCrijQAgCEXFWgicRkP+OOaj2oyhrWMNWpS9dmLB5tu6jbqzP9HX8SJ3Fg8YDsLkPP1aBbUflvozylQ2SmjxdDxYIgZBrhJK3FhqZSQ805plrC1E6Zuo6okgsEAMT1wU6P3Ppzif2fDU0QmfWQntgOFipq5JrBqraNaMmqVgLRZihaWxJdC7xORV6Xygd07jS0uPC9EG94129u8a+xiDWiDQAUBeF8E7SrA8IR4OSlk3wAwFpsaGqboWbM1EmYFgC0U+4fp+IGC931g/dLRrT47z+Nj9FrKJk+fwnadiAYlUB0EUA5FK1FWdPGVOT1JIAD2w8IjgLny9BdIwsPbH3XFx//H0bSbBBQYP02AAAAAElFTkSuQmCC"))
return getcustomasset("RoseXiterHub/logo.png")
end
return getcustomasset("RoseXiterHub/logo.png")
end)
if okAsset and type(result)=="string" and result~="" then
asset=result
end
if asset then
Lock.logoAsset=asset
local oldIcon=topbar:FindFirstChild("WindowIcon")
if oldIcon then
oldIcon.Visible=false
end
local logo=Instance.new("ImageLabel")
logo.Name="RoseXiterLogo"
logo.BackgroundTransparency=1
logo.Image=asset
logo.Size=UDim2.fromOffset(34,34)
logo.AnchorPoint=Vector2.new(0,0.5)
logo.Position=UDim2.new(0,11,0.5,0)
logo.ZIndex=3
logo.Parent=topbar
if topbar:FindFirstChild("Title")then
topbar.Title.Position=UDim2.fromOffset(52,8)
topbar.Title.Size=UDim2.new(1, -52 - 146,0,20)
end
if topbar:FindFirstChild("Subtitle")then
topbar.Subtitle.Position=UDim2.fromOffset(52,28)
topbar.Subtitle.Size=UDim2.new(1, -52 - 146,0,14)
end
pcall(function()
Window:SetTitle("RoseXiterHub","Blox Fruits PvP Suite - Free Source")
end)
end
end
end
do
Lock.MENU_SCALE_OPTIONS={"Auto","Tiny (55%)","Small (68%)","Medium (82%)","Large (95%)","Max (115%)"}
Lock.MENU_SCALE_VALUES={
["Tiny (55%)"]=0.55,
["Small (68%)"]=0.68,
["Medium (82%)"]=0.82,
["Large (95%)"]=0.95,
["Max (115%)"]=1.15,
}
Lock.menuScaleValue=nil
local lastVpSig=nil
local function menuViewport()
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize
if vp and vp.X>0 and vp.Y>0 then
return vp
end
return Vector2.new(1280,720)
end
function Lock.computeMenuScale(option,vp)
local forced=Lock.MENU_SCALE_VALUES[option]
if forced then
return forced
end
if Targeting.isMobileMode()or Targeting.isTouchHardware()then
local fitW=(vp.X*0.96)/760
local fitH=(vp.Y*0.94)/520
return math.clamp(math.min(fitW,fitH),0.45,1.0)
end
return math.clamp(vp.Y/720,0.8,1.15)
end
function Lock.applyMenuScale(force)
local vp=menuViewport()
local sig=string.format("%d:%d:%s:%s",vp.X,vp.Y,tostring(State.menuScale),tostring(Targeting.isMobileMode()))
if not force and sig==lastVpSig then
return Lock.menuScaleValue
end
lastVpSig=sig
local s=Lock.computeMenuScale(State.menuScale,vp)
Lock.menuScaleValue=s
pcall(function()
Library:SetScaleRange(s,s)
end)
local label=Lock.menuScaleLabel
if label then
local text=string.format("Menu size: %d%% - screen %dx%d",math.floor(s*100+0.5),vp.X,vp.Y)
if State.menuScale=="Auto" and not(Targeting.isMobileMode()or Targeting.isTouchHardware())then
text=string.format("Menu size: Auto (%d%%) - PC scale",math.floor(s*100+0.5))
end
pcall(label.Set,label,text)
end
return s
end
pcall(Lock.applyMenuScale,true)
end
do
local topbar=Window._gui and Window._gui:FindFirstChild("TopBar")
local holder=topbar and topbar:FindFirstChild("WindowControls")
local oldClose=holder and holder:FindFirstChild("CloseButton")
if oldClose then
local btnZ=oldClose.ZIndex or 1
local TweenService=game:GetService("TweenService")
local function hoverTween(inst,props)
pcall(function()
TweenService:Create(inst,TweenInfo.new(0.12,Enum.EasingStyle.Quad,Enum.EasingDirection.Out),props):Play()
end)
end
oldClose:Destroy()
local btn=Instance.new("TextButton")
btn.Name="CloseButton"
btn.Text=""
btn.AutoButtonColor=false
btn.BackgroundColor3=Color3.new(1,1,1)
btn.BackgroundTransparency=1
btn.BorderSizePixel=0
btn.Size=UDim2.fromOffset(26,26)
btn.LayoutOrder=4
btn.ZIndex=btnZ
btn.Parent=holder
local corner=Instance.new("UICorner")
corner.CornerRadius=UDim.new(0,8)
corner.Parent=btn
local ic=Instance.new("ImageLabel")
ic.Name="Icon"
ic.BackgroundTransparency=1
ic.Image=Library:GetIcon("x")
ic.ImageColor3=Library.Theme.TextDim
ic.Size=UDim2.fromOffset(14,14)
ic.AnchorPoint=Vector2.new(0.5,0.5)
ic.Position=UDim2.fromScale(0.5,0.5)
ic.ZIndex=btnZ+1
ic.Parent=btn
btn.MouseEnter:Connect(function()
hoverTween(btn,{BackgroundTransparency=0.9})
hoverTween(ic,{ImageColor3=Library.Theme.Text})
end)
btn.MouseLeave:Connect(function()
hoverTween(btn,{BackgroundTransparency=1})
hoverTween(ic,{ImageColor3=Library.Theme.TextDim})
end)
btn.MouseButton1Click:Connect(function()
if Lock.overlay and type(Lock.overlay.confirmUnload)=="function" then
Lock.overlay.confirmUnload()
end
end)
end
end
do
local rawClose=Window.Close
local rawOpen=Window.Open
local function setWindowChrome(visible)
local gui=Window._gui
if not gui then
return
end
local stroke,glass
for _,ch in ipairs(gui:GetChildren())do
if ch.ClassName=="UIStroke" then
stroke=ch
elseif ch:IsA("Frame")and ch.Name=="Glass" then
glass=ch
end
end
pcall(function()
if stroke then
stroke.Transparency=visible and 0.92 or 1
end
if glass then
glass.BackgroundTransparency=visible and 0.985 or 1
end
end)
end
Window.Close=function(self,...)
local willClose=self._state=="open" and not self._busy and not self._destroyed
if willClose then
setWindowChrome(false)
end
local res=rawClose(self,...)
if willClose then
if Lock.UiPerf then
Lock.UiPerf.setOpen(false)
end
local gui=self._gui
task.delay(0.30,function()
if gui and not self._destroyed and self._state=="closed" then
pcall(function()
if gui.Visible then
gui.Visible=false
end
end)
end
end)
end
return res
end
Window.Open=function(self,...)
local willOpen=self._state=="closed" and not self._busy and not self._destroyed
local res=rawOpen(self,...)
if willOpen then
setWindowChrome(true)
if Lock.UiPerf then
Lock.UiPerf.setOpen(true)
end
end
return res
end
end
do
local O={conns={},hudGui=nil,launcherGui=nil}
Lock.overlay=O
local O_ACCENT=Color3.fromRGB(240,240,240)
local O_BG=Color3.fromRGB(16,16,16)
local O_TEXT=Color3.fromRGB(240,240,240)
local O_DIM=Color3.fromRGB(150,150,155)
local O_OK=Color3.fromRGB(110,220,140)
local O_WARN=Color3.fromRGB(255,190,90)
local O_BAD=Color3.fromRGB(255,105,105)
local HUD_H=28
local HUD_MIN_W=124
local LAUNCHER_SIZE=52
local function ovParent()
local ok,hidden=pcall(function()
return gethui and gethui()or nil
end)
if ok and hidden then
return hidden
end
local okCore,core=pcall(function()
return game:GetService("CoreGui")
end)
if okCore and core then
return core
end
return LocalPlayer:WaitForChild("PlayerGui")
end
local function ovViewport()
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize
if vp and vp.X>0 and vp.Y>0 then
return vp
end
return Vector2.new(1920,1080)
end
local function ovInset()
local ok,topLeft=pcall(function()
return game:GetService("GuiService"):GetGuiInset()
end)
if ok and typeof(topLeft)=="Vector2" then
return topLeft
end
return Vector2.zero
end
local function ovMake(class,props,parent)
local inst=Instance.new(class)
for k,v in pairs(props)do
inst[k]=v
end
if parent then
inst.Parent=parent
end
return inst
end
local function ovTrack(conn)
O.conns[#O.conns+1]=conn
return conn
end
for _,name in ipairs({"RoseXiterStatsHud","RoseXiterLauncher"})do
pcall(function()
local parent=ovParent()
local stale=parent and parent:FindFirstChild(name)
if stale then
stale:Destroy()
end
end)
end
function O.toggleMenu(value)
local open=Window:IsOpen()
local want
if value==nil then
want=not open
else
want=value==true
end
if want and not open then
Window:Open()
elseif not want and open then
Window:Close()
end
end
function O.confirmUnload()
Library:Confirm({
Title="Unload RoseXiterHub?",
Text="Turns off all features and removes the menu.",
ConfirmText="Unload",
CancelText="Stay",
Danger=true,
Window=Window,
Callback=function(confirmed)
if confirmed and cleanup then
cleanup()
end
end,
})
end
function O.showPlatformChooser(recommended,onChosen)
local rec=recommended=="Mobile" and "Mobile" or "PC"
Library:Confirm({
Title="How are you playing?",
Text="Pick your device for this session.\n\nPC - mouse + keyboard, RightShift toggles the menu.\nMobile - touch buttons: OFF red, ON green.\n\nRecommended: " .. rec .. ".",
ConfirmText="PC",
CancelText="Mobile",
Window=Window,
Callback=function(confirmed)
local choice=confirmed and "PC" or "Mobile"
if type(onChosen)=="function" then
pcall(onChosen,choice)
end
end,
})
end
local hudPos={
x=tonumber(State.statsX)or DEFAULTS.statsX,
y=tonumber(State.statsY)or DEFAULTS.statsY,
}
local hudPill,hudGui,hudFps,hudPing
local function applyHudPos()
if not hudPill or not hudPill.Parent then
return
end
local vp=ovViewport()
local w=hudPill.AbsoluteSize.X
if w<=0 then
w=HUD_MIN_W
end
local maxX=math.max(0,vp.X - w)
local maxY=math.max(0,vp.Y - HUD_H)
hudPill.Position=UDim2.fromOffset(
math.clamp(math.floor(hudPos.x*maxX+0.5),0,maxX),
math.clamp(math.floor(hudPos.y*maxY+0.5),0,maxY)
)
end
function O.setHudVisible(visible)
if hudGui then
pcall(function()
hudGui.Enabled=visible==true and State.legitMode~=true
end)
end
end
function O.setHudPosition(x,y)
if type(x)=="number" and type(y)=="number" then
hudPos.x=math.clamp(x,0,1)
hudPos.y=math.clamp(y,0,1)
end
applyHudPos()
end
function O.readPing()
local ok,value=pcall(function()
local stats=game:GetService("Stats")
local perf=stats:FindFirstChild("PerformanceStats")
local pingItem=perf and perf:FindFirstChild("Ping")
if pingItem then
return pingItem:GetValue()
end
local net=stats:FindFirstChild("Network")
local serverStats=net and net:FindFirstChild("ServerStatsItem")
local dataPing=serverStats and serverStats:FindFirstChild("Data Ping")
return dataPing and dataPing:GetValue()or nil
end)
if ok and type(value)=="number" and value==value then
return value
end
return nil
end
local launcher,launcherPos,launcherDragging,launcherMoved,launcherStart,launcherStartPos
local function applyLauncherPos()
if not launcher then
return
end
local vp=ovViewport()
if not launcherPos then
launcherPos=Vector2.new(math.max(0,vp.X - LAUNCHER_SIZE - 14),math.max(0,vp.Y*0.32))
end
local x=math.clamp(launcherPos.X,0,math.max(0,vp.X - LAUNCHER_SIZE))
local y=math.clamp(launcherPos.Y,0,math.max(0,vp.Y - LAUNCHER_SIZE))
launcherPos=Vector2.new(x,y)
launcher.Position=UDim2.fromOffset(math.floor(x),math.floor(y))
end
function O.start()
if hudGui and hudGui.Parent then
return
end
hudGui=ovMake("ScreenGui",{
Name="RoseXiterStatsHud",
ResetOnSpawn=false,
IgnoreGuiInset=true,
DisplayOrder=999998,
ZIndexBehavior=Enum.ZIndexBehavior.Global,
Enabled=State.statsHud~=false,
},ovParent())
O.hudGui=hudGui
hudPill=ovMake("Frame",{
Name="StatsPill",
BackgroundColor3=O_BG,
BackgroundTransparency=0.08,
BorderSizePixel=0,
AutomaticSize=Enum.AutomaticSize.X,
Size=UDim2.fromOffset(0,HUD_H),
Position=UDim2.fromOffset(0,0),
Active=true,
ZIndex=2,
},hudGui)
ovMake("UICorner",{CornerRadius=UDim.new(1,0)},hudPill)
ovMake("UIStroke",{
Color=O_ACCENT,
Thickness=1,
Transparency=0.86,
ApplyStrokeMode=Enum.ApplyStrokeMode.Border,
},hudPill)
ovMake("UIPadding",{
PaddingLeft=UDim.new(0,11),
PaddingRight=UDim.new(0,12),
PaddingTop=UDim.new(0,3),
PaddingBottom=UDim.new(0,3),
},hudPill)
ovMake("UIListLayout",{
FillDirection=Enum.FillDirection.Horizontal,
VerticalAlignment=Enum.VerticalAlignment.Center,
SortOrder=Enum.SortOrder.LayoutOrder,
Padding=UDim.new(0,7),
},hudPill)
local dot=ovMake("Frame",{
Name="Dot",
BackgroundColor3=O_ACCENT,
BorderSizePixel=0,
Size=UDim2.fromOffset(6,6),
LayoutOrder=1,
ZIndex=3,
},hudPill)
ovMake("UICorner",{CornerRadius=UDim.new(1,0)},dot)
hudFps=ovMake("TextLabel",{
Name="FpsLabel",
BackgroundTransparency=1,
AutomaticSize=Enum.AutomaticSize.X,
Size=UDim2.fromOffset(0,16),
Font=Enum.Font.GothamSemibold,
Text="-- FPS",
TextColor3=O_TEXT,
TextSize=12,
TextXAlignment=Enum.TextXAlignment.Left,
LayoutOrder=2,
ZIndex=3,
},hudPill)
hudPing=ovMake("TextLabel",{
Name="PingLabel",
BackgroundTransparency=1,
AutomaticSize=Enum.AutomaticSize.X,
Size=UDim2.fromOffset(0,16),
Font=Enum.Font.GothamSemibold,
Text="-- ms",
TextColor3=O_DIM,
TextSize=12,
TextXAlignment=Enum.TextXAlignment.Left,
LayoutOrder=3,
ZIndex=3,
},hudPill)
pcall(function()
local theme=Library.Theme
if theme then
hudFps.FontFace=theme.Font
hudPing.FontFace=theme.Font
end
end)
applyHudPos()
local hudDragging,hudMoved,hudStart,hudStartPos=false,false,nil,nil
hudPill.InputBegan:Connect(function(input)
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
hudDragging=true
hudMoved=false
hudStart=input.Position
hudStartPos=hudPill.AbsolutePosition+ovInset()
end
end)
ovTrack(UserInputService.InputChanged:Connect(function(input)
if not hudDragging or not hudPill then
return
end
if input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch then
local delta=input.Position - hudStart
if not hudMoved and delta.Magnitude>=4 then
hudMoved=true
end
if hudMoved then
local vp=ovViewport()
local w=math.max(HUD_MIN_W,hudPill.AbsoluteSize.X)
hudPill.Position=UDim2.fromOffset(
math.clamp(math.floor(hudStartPos.X+delta.X),0,math.max(0,vp.X - w)),
math.clamp(math.floor(hudStartPos.Y+delta.Y),0,math.max(0,vp.Y - HUD_H))
)
end
end
end))
ovTrack(UserInputService.InputEnded:Connect(function(input)
if not hudDragging or not hudPill then
return
end
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
hudDragging=false
if hudMoved then
local vp=ovViewport()
local w=math.max(HUD_MIN_W,hudPill.AbsoluteSize.X)
local maxX=math.max(1,vp.X - w)
local maxY=math.max(1,vp.Y - HUD_H)
local sp=hudPill.AbsolutePosition+ovInset()
hudPos.x=math.clamp(math.max(0,sp.X)/maxX,0,1)
hudPos.y=math.clamp(math.max(0,sp.Y)/maxY,0,1)
State.statsX=hudPos.x
State.statsY=hudPos.y
onStateChanged("statsX")
end
end
end))
launcherGui=ovMake("ScreenGui",{
Name="RoseXiterLauncher",
ResetOnSpawn=false,
IgnoreGuiInset=true,
DisplayOrder=1000000,
ZIndexBehavior=Enum.ZIndexBehavior.Global,
Enabled=false,
},ovParent())
O.launcherGui=launcherGui
launcher=ovMake("TextButton",{
Name="Launcher",
Text="",
AutoButtonColor=false,
BackgroundColor3=O_BG,
BackgroundTransparency=0.05,
BorderSizePixel=0,
Size=UDim2.fromOffset(LAUNCHER_SIZE,LAUNCHER_SIZE),
Position=UDim2.fromOffset(0,0),
ZIndex=2,
},launcherGui)
ovMake("UICorner",{CornerRadius=UDim.new(0,16)},launcher)
ovMake("UIStroke",{
Color=O_ACCENT,
Thickness=1.2,
Transparency=0.86,
ApplyStrokeMode=Enum.ApplyStrokeMode.Border,
},launcher)
if type(Lock.logoAsset)=="string" and Lock.logoAsset~="" then
ovMake("ImageLabel",{
Name="Logo",
BackgroundTransparency=1,
AnchorPoint=Vector2.new(0.5,0.5),
Position=UDim2.new(0.5,0,0.5,0),
Size=UDim2.fromOffset(38,38),
Image=Lock.logoAsset,
ZIndex=4,
},launcher)
else
ovMake("TextLabel",{
Name="Logo",
BackgroundTransparency=1,
AnchorPoint=Vector2.new(0.5,0.5),
Position=UDim2.new(0.5,0,0.5,0),
Size=UDim2.fromOffset(40,40),
Font=Enum.Font.GothamBlack,
Text="X",
TextColor3=O_ACCENT,
TextSize=28,
ZIndex=4,
},launcher)
end
launcher.InputBegan:Connect(function(input)
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
launcherDragging=true
launcherMoved=false
launcherStart=input.Position
launcherStartPos=launcher.AbsolutePosition+ovInset()
end
end)
ovTrack(UserInputService.InputChanged:Connect(function(input)
if not launcherDragging or not launcher then
return
end
if input.UserInputType==Enum.UserInputType.MouseMovement or input.UserInputType==Enum.UserInputType.Touch then
local delta=input.Position - launcherStart
if not launcherMoved and delta.Magnitude>=6 then
launcherMoved=true
end
if launcherMoved then
local vp=ovViewport()
local x=math.clamp(launcherStartPos.X+delta.X,0,math.max(0,vp.X - LAUNCHER_SIZE))
local y=math.clamp(launcherStartPos.Y+delta.Y,0,math.max(0,vp.Y - LAUNCHER_SIZE))
launcherPos=Vector2.new(x,y)
launcher.Position=UDim2.fromOffset(math.floor(x),math.floor(y))
end
end
end))
ovTrack(UserInputService.InputEnded:Connect(function(input)
if not launcherDragging then
return
end
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
launcherDragging=false
if not launcherMoved then
Window:Open()
end
end
end))
local frames,accum,ping=0,0,nil
local lastFpsText,lastPingText="",""
local lastOpen=Window:IsOpen()
local stateAccum=0
local function overlayHeartbeat(dt)
frames=frames+1
accum=accum+dt
if accum>=0.5 then
local fps=frames/accum
frames,accum=0,0
local newPing=O.readPing()
if newPing then
ping=newPing
end
if hudFps and hudFps.Parent then
local fpsText=string.format("%d FPS",math.floor(fps+0.5))
if fpsText~=lastFpsText then
lastFpsText=fpsText
hudFps.Text=fpsText
end
local pingText,pingColor
if ping then
local ms=math.floor(ping+0.5)
pingText=string.format("%d ms",ms)
if ms<=80 then
pingColor=O_OK
elseif ms<=160 then
pingColor=O_WARN
else
pingColor=O_BAD
end
else
pingText="-- ms"
pingColor=O_DIM
end
if pingText~=lastPingText then
lastPingText=pingText
hudPing.Text=pingText
end
hudPing.TextColor3=pingColor
applyHudPos()
end
end
stateAccum=stateAccum+dt
if stateAccum>=0.12 then
stateAccum=0
local open=Window:IsOpen()
if open~=lastOpen then
lastOpen=open
if Lock.UiPerf then
Lock.UiPerf.setOpen(open)
end
if open then
launcherDragging=false
pcall(function()
launcherGui.Enabled=false
end)
elseif State.legitMode~=true then
applyLauncherPos()
pcall(function()
launcherGui.Enabled=true
end)
pcall(function()
local gui=Window._gui
if gui and gui.Visible and gui.AbsoluteSize.Y<24 then
gui.Visible=false
end
end)
else
launcherDragging=false
pcall(function()
launcherGui.Enabled=false
end)
end
end
end
end
Lock._uiKeepAliveFn=overlayHeartbeat
ovTrack(RunService.Heartbeat:Connect(overlayHeartbeat))
end
function O.applyLegit()
local on=State.legitMode~=true
if hudGui then
pcall(function()
hudGui.Enabled=on and State.statsHud~=false
end)
end
if launcherGui then
local show=on and not Window:IsOpen()
if show then
applyLauncherPos()
end
pcall(function()
launcherGui.Enabled=show
end)
end
pcall(function()
local root=Library and Library._Root
local h=root and root:FindFirstChild("NotificationHolder")
if h then
h.Visible=on
end
end)
end
function O.destroy()
for _,conn in ipairs(O.conns)do
pcall(function()
conn:Disconnect()
end)
end
O.conns={}
if hudGui then
pcall(function()
hudGui:Destroy()
end)
hudGui=nil
end
if launcherGui then
pcall(function()
launcherGui:Destroy()
end)
launcherGui=nil
end
O.hudGui=nil
O.launcherGui=nil
hudPill=nil
launcher=nil
end
end
local activeGroup=nil
local function trackWidget(result)
if activeGroup and type(result)=="table" and result.Instance then
activeGroup[#activeGroup+1]=result.Instance
end
return result
end
local GROUP_TRACKED={
AddToggle=true,AddSlider=true,AddDropdown=true,AddTextbox=true,AddLabel=true,
AddButton=true,AddSection=true,AddDivider=true,AddChangelogEntry=true,AddParagraph=true,AddCard=true,
}
local function groupTarget(parent)
local proxy={}
setmetatable(proxy,{
__index=function(_,key)
if GROUP_TRACKED[key]then
return function(_,...)
return trackWidget(parent[key](parent,...))
end
end
local value=parent[key]
if type(value)=="function" then
return function(_,...)
return value(parent,...)
end
end
return value
end,
})
return proxy
end
local COLLAPSE_CLOSED_GLYPH="\u{25B6}"
local COLLAPSE_OPEN_GLYPH="\u{25BC}"
local function collapsibleGroup(parent,title,icon,defaultOpen,build)
local head=parent:AddSection({Text=title,Icon=icon})
local headInst=head.Instance
local baseZ=headInst.ZIndex or 1
local chevron=Instance.new("TextLabel")
chevron.Name="GroupChevron"
chevron.BackgroundTransparency=1
chevron.AnchorPoint=Vector2.new(1,0.5)
chevron.Position=UDim2.new(1, -2,0.5,0)
chevron.Size=UDim2.fromOffset(16,14)
chevron.Font=Enum.Font.GothamBold
chevron.TextSize=11
chevron.TextColor3=Color3.fromRGB(160,160,168)
chevron.TextXAlignment=Enum.TextXAlignment.Center
chevron.ZIndex=baseZ+2
chevron.Parent=headInst
local hit=Instance.new("TextButton")
hit.Name="GroupHeaderButton"
hit.Text=""
hit.AutoButtonColor=false
hit.BackgroundTransparency=1
hit.Size=UDim2.fromScale(1,1)
hit.ZIndex=baseZ+3
hit.Parent=headInst
local items={}
local open=defaultOpen==true
local prev=activeGroup
activeGroup=items
local ok,err=pcall(build,groupTarget(parent))
activeGroup=prev
if not ok then
warn("RoseXiterHub: collapsible group '" .. tostring(title).. "' failed: " .. tostring(err))
end
local function apply()
for _,inst in ipairs(items)do
if inst and inst.Parent then
inst.Visible=open
end
end
chevron.Text=open and COLLAPSE_OPEN_GLYPH or COLLAPSE_CLOSED_GLYPH
end
hit.MouseButton1Click:Connect(function()
open=not open
apply()
end)
apply()
head.Open=function()open=true apply()end
head.Close=function()open=false apply()end
return head
end
Lock.buildPremiumRedeem=function(parent)
    if not parent then return end
    parent:AddSection({Text="RoseXiterHub Free Edition",Icon="sparkles"})
    parent:AddLabel("No license key, payment, or premium server is required.")
    parent:AddLabel("Only features whose implementation is included in this source file can run.")
end
local homeTab=Window:AddTab({Name="Home",Icon="house"})
Window:AddTabLine()
Combat.tab=Window:AddTab({Name="Combat",Icon="swords"})
Speed.tab=Window:AddTab({Name="Movement",Icon="zap"})
local utilityTab=Window:AddTab({Name="Utility",Icon="shield"})
local playersTab=Window:AddTab({Name="Player ESP",Icon="eye"})
Window:AddTabLine()
Combat.loadoutTab=Window:AddTab({Name=Lock.tierTab("Loadout"),Icon="package"})
local macroTab=Window:AddTab({Name="Macros",Icon="keyboard"})
Lock.mobilePage=Window:AddTab({Name="Mobile",Icon="smartphone"})
local perfTab=Window:AddTab({Name="Misc",Icon="gauge"})
local settingsPage=Window:AddTab({Name="Settings",Icon="settings"})
Window:AddTabLine()
local updatesTab=Window:AddTab({Name="Updates",Icon="scroll"})
local espTab,espStyleTab
do
Lock.Fps.tab=perfTab:AddSubTab({Name="FPS Boost",Icon="rocket"})
Lock.Fps.hubTab=perfTab:AddSubTab({Name="Diagnostics",Icon="monitor"})
end
do
local hour=tonumber(os.date("%H"))or 12
local greeting=(hour<12 and "Good morning")or(hour<18 and "Good afternoon")or "Good evening"
local details=homeTab:AddSubTab({Name="Overview",Icon="list"})
Lock.buildPremiumRedeem(details)
details:AddCard({
Title="Hello, " .. LocalPlayer.DisplayName,
Description=greeting,
UserId=LocalPlayer.UserId,
Rating={
Title="Rate RoseXiterHub",
Placeholder="Tell us what you think…",
ButtonIcon="send",
MaxStars=5,
Callback=function(stars,text)
if not Lock.legitActive()then
Library:Notify({
Title="Thanks for the feedback!",
Text=string.format("You rated %d/5%s",stars,(text~="" and(" - " .. text)or "")),
Duration=3,
})
end
end,
},
})
details:AddSystemInfoGrid({
Title="System Info",
Description="Live session and client info",
})
details:AddLabel("RoseXiterHub - Free source edition. No license key or payment required.")
local board=homeTab:AddSubTab({Name="Leaderboard",Icon="trophy"})
board:AddLeaderboard({
Title="Leaderboard",
Description="Top users of RoseXiterHub",
Limit=5,
})
end
do
local aimbotTab=Combat.tab:AddSubTab({Name="Aimbot",Icon="crosshair"})
local targetsTab=Combat.tab:AddSubTab({Name="Targets",Icon="target"})
local hitboxTab=Combat.tab:AddSubTab({Name="Hitbox",Icon="box"})
local blacklistTab=Combat.tab:AddSubTab({Name=Lock.tierTab("Blacklist"),Icon="list"})
aimbotTab:AddSection({Text="Aimbot",Icon="crosshair"})
toggle(aimbotTab,"aimEnabled","Enable aimbot")
dropdown(aimbotTab,"aimMode","Lock mode",{"Silent Aim","Camera Lock"})
dropdown(aimbotTab,"aimActivation","Activation",{"Hold RMB","Always"})
dropdown(aimbotTab,"targetPriority","Priority",{"Crosshair","Distance","Lowest health","Highest health"})
toggle(aimbotTab,"targetSticky","Keep current target")
toggle(aimbotTab,"aimFloatingBtn","Show floating AIM button on screen (works with menu closed)")
toggle(aimbotTab,"gunM1Aimbot","Gun M1 aimbot - while holding a gun shots fly at the locked target")
toggle(aimbotTab,"aimPvpOnly","PvP only - lock only when your PvP is on (not in safe zone)")
aimbotTab:AddSection({Text="Aim assist",Icon="crosshair"})
slider(aimbotTab,"aimFov","Field of view",20,600,5,"px")
toggle(aimbotTab,"aimFov360","360° FOV - lock picks targets anywhere around you, closest to crosshair (hides FOV circle)")
slider(aimbotTab,"aimSmooth","Smoothness",1,100,1,"%")
slider(aimbotTab,"aimPrediction","Prediction",0,0.75,0.01,"s")
dropdown(aimbotTab,"aimHitPart","Aim part",{"Closest","Head","Torso"})
toggle(aimbotTab,"smartAim","Smart aim (ping + speed prediction)")
slider(aimbotTab,"smartAimLead","Smart lead %",50,150,5,"%")
Lock.Smart.label=aimbotTab:AddLabel("Smart aim is off")
slider(aimbotTab,"aimMaxDistance","Max aim distance",100,5000,50," studs")
toggle(aimbotTab,"aimVisibleOnly","Visible targets only")
toggle(aimbotTab,"aimTeamCheck","Team check")
toggle(aimbotTab,"fovCircle","Show FOV circle")
toggle(aimbotTab,"fovFollowMouse","FOV circle follows mouse")
aimbotTab:AddSection({Text="Lock status",Icon="info"})
aimbotTab:AddLabel("Silent Aim recommended")
aimbotTab:AddLabel("Silent Aim: select-target key picks. Camera Lock: hold RMB.")
lockStatusLabel=aimbotTab:AddLabel("Idle")
lockTargetLabel=aimbotTab:AddLabel("No target")
aimbotTab:AddButton({
Text="Clear target",
Callback=function()
Targeting.dropSticky()
Lock.clearSilentTarget()
end,
})
targetsTab:AddSection({Text="Target types",Icon="target"})
toggle(targetsTab,"aimTargetPlayers","Target Players","Lock on players")
toggle(targetsTab,"aimTargetNpcs","Target NPCs","Lock on mobs/bosses")
targetsTab:AddSection({Text="Target switching",Icon="target"})
targetsTab:AddLabel("Tap TARGET (mobile pad / PC button / select-target key) to cycle enemies nearest your view. 360° FOV (Combat > Aimbot) counts every enemy in range.")
toggle(targetsTab,"silentAutoSwitchMobile","Optional: auto-switch to nearest enemy on mobile (off = tap TARGET)")
toggle(targetsTab,"silentAutoSwitchPC","Optional: auto-switch to nearest enemy on PC (off = target key)")
dropdown(targetsTab,"silentAutoSwitchMode","Optional auto-switch picks",{"Nearest to view","Nearest to player"})
do
local targetBindLabel=targetsTab:AddLabel("Target select bind: none")
Macro.targetBindLabel=targetBindLabel
end
targetsTab:AddButton({
Text="Set target select bind",
Callback=function()
if Macro.targetBindCapturing then
Macro.stopTargetBindCapture("Target bind capture cancelled")
else
Macro.startTargetBindCapture()
end
end,
})
targetsTab:AddButton({
Text="Clear target select bind",
Callback=function()
Macro.clearTargetBind()
end,
})
targetsTab:AddSection({Text="Lock appearance",Icon="palette"})
toggle(targetsTab,"extraHighlight","Add red highlight")
dropdown(targetsTab,"lockAccent","Lock color",ACCENT_NAMES)
hitboxTab:AddSection({Text="No stun & hitbox expander",Icon="shield"})
toggle(hitboxTab,"noStun","Enable no stun")
toggle(hitboxTab,"hitboxEnabled","Enable hitbox expander")
slider(hitboxTab,"hitboxSize","Hitbox size",4,100,1," studs")
toggle(hitboxTab,"hitboxShowExpanded","Show expanded hitbox")
hitboxTab:AddSection({Text="BUDDY BUFF - Buddy Sword X",Icon="zap"})
toggle(
hitboxTab,
"buddyBuff",
"BUDDY BUFF - Buddy Sword X sniper (through walls)",
"Buddy Sword X (up to 1000 studs) auto-locks the front target near your crosshair through walls (works with Silent Aim and lock target)."
)
Combat.uiBuddy=hitboxTab:AddLabel("BUDDY BUFF - waiting for Buddy Sword")
hitboxTab:AddSection({Text="SPIKEY BUFF - Spikey Trident X",Icon="zap"})
toggle(
hitboxTab,
"spikeyBuff",
"SPIKEY BUFF - Spikey Trident X auto-aim (lock target + walls)",
"Same picker as BUDDY BUFF (lock target first, else front target nearest crosshair) for the game's own Spikey Trident X."
)
Combat.uiSpikey=hitboxTab:AddLabel("SPIKEY BUFF - waiting for Spikey Trident")
hitboxTab:AddSection({Text="Visual hitboxes",Icon="box"})
toggle(hitboxTab,"espHitboxes","Show hitboxes - wireframe hitbox on every player")
dropdown(hitboxTab,"espHitboxColor","Hitbox color",ACCENT_NAMES)
hitboxTab:AddSection({Text="Status",Icon="info"})
Combat.uiNoStun=hitboxTab:AddLabel("No stun - off")
Combat.uiHitbox=hitboxTab:AddLabel("Hitbox - off")
blacklistTab:AddSection({Text="Skill blacklist",Icon="list"})
toggle(blacklistTab,"moveBlacklistEnabled","Ignore blacklisted moves","Pause auto aim briefly while a selected skill is activated")
toggle(blacklistTab,"aimBlacklistAllM1","All M1 - pause aim while left-clicking","When ON, auto aim pauses during every left-click / M1 attack, regardless of weapon.")
do
local MF=Lock.MoveFilter
local moveUi={toggles={},lastToggle={},kindToggles={},kindLast={},kindCards={}}
MF.ui=moveUi
dropdown(blacklistTab,"moveBlacklistKind","Weapon filter",MF.kinds)
blacklistTab:AddLabel("Fighting Style: Z/X/C/V | Sword: Z/X | Gun: Z/X | Fruit: Z/X/C/V/F")
for _,kindLabel in ipairs(MF.kinds)do
local kd=MF.normKind(kindLabel)
moveUi.kindToggles[kd]={}
moveUi.kindLast[kd]={}
moveUi.kindCards[kd]={}
for _,key in ipairs(MF.keyOrder)do
local kk=key
if MF.isKeyAllowed(kd,kk) then
local displayKind=kd=="Melee" and "Fighting Style" or kd
local bopts={
Text="Ignore " .. displayKind .. " [" .. kk .. "]",
Description="Pause auto aim while " .. string.lower(displayKind).. " " .. kk .. " is held / activated",
Default=MF.isKindBlacklisted(kd,kk),
Callback=function(value)
MF.onKindToggle(kd,kk,value)
end,
}
local tog=Lock.premiumize(blacklistTab:AddToggle(Lock.lockOpts(bopts)))
moveUi.kindToggles[kd][kk]=tog
local card=tog and tog.Instance
if card then moveUi.kindCards[kd][kk]=card end
end
end
end
MF.label=blacklistTab:AddLabel("Skill blacklist: none (every move is aimed)")
Lock.addButton(blacklistTab,{
Text="Clear blacklist",
Callback=function()
State.aimMoveBlacklist={}
MF.rebuild()
MF.syncToggles(true)
MF.refreshLabel()
markDirty()
end,
})
MF.syncToggles(true)
local startKind=MF.normKind(State.moveBlacklistKind or "Fighting Style")or "Melee"
local startDisplay=startKind=="Melee" and "Fighting Style" or startKind
State.moveBlacklistKind=startDisplay
moveUi.shownKind=startKind
MF.setKindFilter(startDisplay)
end
end
do
local hakiTab=utilityTab:AddSubTab({Name="Haki & Ken",Icon="shield"})
local raceTab=utilityTab:AddSubTab({Name=Lock.tierTab("Race"),Icon="zap"})
local teamTab=utilityTab:AddSubTab({Name="Team",Icon="users"})
hakiTab:AddSection({Text="Auto Haki",Icon="zap"})
toggle(hakiTab,"autoHaki","Auto Buso Haki")
toggle(hakiTab,"autoKen","Auto Observation Haki (Ken)")
toggle(hakiTab,"kenInvisible","Invisible Ken - no screen colour / blur / ring flash")
hakiTab:AddSection({Text="Ken trick (hidden Ken)",Icon="eye"})
toggle(hakiTab,"kenTrick","Auto Ken trick - hidden Ken when an enemy uses a skill")
slider(hakiTab,"kenTrickRange","Ken trick range",30,500,10," studs")
slider(hakiTab,"kenTrickPulse","Ken trick hold time",0.15,1.0,0.05," s")
hakiTab:AddLabel("Briefly turns Ken on when a nearby enemy starts a skill, then off. Auto Ken untouched.")
Lock.KenTrick.label=hakiTab:AddLabel("Ken trick - off")
raceTab:AddSection({Text="Race abilities",Icon="zap"})
toggle(raceTab,"autoV3","Auto V3 - use race ability when gauge is charged (outside V4)")
toggle(raceTab,"autoV4","Auto V4 - transform when ready")
toggle(raceTab,"autoV4Skill","Auto V4 skill while transformed")
Lock.RaceV4.label=raceTab:AddLabel("Auto V3 / V4 - off")
teamTab:AddSection({Text="Team",Icon="users"})
Combat.uiTeam=teamTab:AddLabel("Current team: " .. Combat.getTeam())
Combat.uiTeamStatus=teamTab:AddLabel("Tap a team to switch.")
teamTab:AddButton({
Text="Switch to Pirates",
Callback=function()
Combat.teamStatus="Switching to Pirates…"
local ok,res=Combat.switchTeam("Pirates")
if ok then
Combat.teamStatus="Switched to Pirates"
else
Combat.teamStatus="Pirates switch failed: " .. tostring(res)
end
end,
})
teamTab:AddButton({
Text="Switch to Marines",
Callback=function()
Combat.teamStatus="Switching to Marines…"
local ok,res=Combat.switchTeam("Marines")
if ok then
Combat.teamStatus="Switched to Marines"
else
Combat.teamStatus="Marines switch failed: " .. tostring(res)
end
end,
})
end
do
local speedTab=Speed.tab:AddSubTab({Name="Speed",Icon="zap"})
local dashTab=Speed.tab:AddSubTab({Name="Dash & Jump",Icon="rocket"})
local waterTab=Speed.tab:AddSubTab({Name=Lock.tierTab("Water & Lava"),Icon="shield"})
local soruTab=Speed.tab:AddSubTab({Name="Soru",Icon="crosshair"})
local followTab=Speed.tab:AddSubTab({Name=Lock.tierTab("Follow"),Icon="target"})
local elevTab=Speed.tab:AddSubTab({Name=Lock.tierTab("Elevation"),Icon="rocket"})
speedTab:AddSection({Text="Speed",Icon="zap"})
toggle(speedTab,"speedEnabled","Enable speed")
slider(speedTab,"speedFactor","Speed (16 = normal game speed)",16,800,1," studs/s")
speedTab:AddLabel("16 studs/s is normal speed. Raise it 1 stud/s at a time for exact control.")
toggle(speedTab,"infiniteJumps","Enable infinite jumps")
speedTab:AddSection({Text="Boost",Icon="rocket"})
slider(speedTab,"speedBoostMultiplier","Boost speed (how fast boost is)",1.0,4.0,0.05,"x")
speedTab:AddLabel("Boost multiplies run/fly/swim/dash speed. Toggle via BOOST / Boost key.")
Lock.addButton(speedTab,{
Text="Turn Boost ON / OFF now",
Callback=function()
if Lock.mobile and type(Lock.mobile.press)=="function" then
Lock.mobile.press("boost")
end
if Speed and type(Speed.refreshLabel)=="function" then
Speed.refreshLabel()
end
end,
})
Speed.boostUiLabel=speedTab:AddLabel("Boost: OFF")
speedTab:AddSection({Text="Soul Guitar M1 Speed",Icon="zap"})
toggle(speedTab,"soulGuitarM1SpeedEnabled","Enable Soul Guitar M1 + Q speed burst","Triggers when M1 and Q are pressed together while Soul Guitar is equipped.")
slider(speedTab,"soulGuitarM1SpeedForce","Soul Guitar burst strength",1,200,1,"%")
speedTab:AddLabel("Independent toggle. Default strength: 100%.")
speedTab:AddSection({Text="Sanguine Art Z Boost",Icon="rocket"})
toggle(speedTab,"sanguineZBoostEnabled","Enable Sanguine Art Z boost","Launches in the direction of your mouse cursor after pressing Z while Sanguine Art is equipped.")
slider(speedTab,"sanguineZBoostForce","Sanguine Z cursor launch power",100,1000,1,"%")
speedTab:AddLabel("Independent toggle. Default: 700%. Cursor-guided for about 1 second; very high launch speed. Server physics may limit distance.")
Lock.addButton(speedTab,{
Text="Bind Sanguine Z toggle key (PC)",
Callback=function()
Lock.ActionBinds.start("sangz")
end,
})
Lock.addButton(speedTab,{
Text="Clear Sanguine Z toggle key",
Callback=function()
if type(State.actionBinds)=="table" then State.actionBinds.sangz=nil end
Lock.ActionBinds.status="Sanguine Z key cleared"
markDirty()
Lock.ActionBinds.refreshLabel()
end,
})
Lock.ActionBinds.sanguineZBindLabel=speedTab:AddLabel("Sanguine Z key: not bound")
Lock.ActionBinds.refreshLabel()
Lock.addButton(speedTab,{
Text="Bind Boost key (PC - press a key / mouse button)",
Callback=function()
Lock.ActionBinds.start("boost")
end,
})
Lock.addButton(speedTab,{
Text="Clear Boost key",
Callback=function()
if type(State.actionBinds)=="table" then
State.actionBinds.boost=nil
end
Lock.ActionBinds.status="Boost key cleared"
markDirty()
Lock.ActionBinds.refreshLabel()
end,
})
dropdown(speedTab,"boostBindMode","Boost key mode (PC key: Toggle / Hold)",{"Toggle","Hold"})
speedTab:AddLabel("Toggle = press once on/off. Hold = only while held. PC Boost key works with menu open or closed.")
Lock.ActionBinds.boostLabel=speedTab:AddLabel("Boost key: not bound")
Lock.ActionBinds.refreshLabel()
speedTab:AddSection({Text="Status",Icon="info"})
Speed.uiLabel=speedTab:AddLabel("Off")
collapsibleGroup(speedTab,"Fly & swim speed","keyboard",false,function(g)
slider(g,"speedFlyMultiplier","Fly speed (1.0 = normal)",1.0,3.0,0.05,"x")
slider(g,"speedSwimMultiplier","Swim speed (1.0 = normal)",1.0,3.0,0.05,"x")
end)
collapsibleGroup(speedTab,"Dragon flight","keyboard",false,function(g)
toggle(g,"speedNativeDragon","Dragon form: native flight speed")
end)
dashTab:AddSection({Text="Custom dash (Q dodge)",Icon="rocket"})
slider(dashTab,"dashPower","Dash power (0 = normal dash)",0,80,1," power")
dashTab:AddLabel("Game's own Q dodge dash: higher = further and faster.")
dashTab:AddSection({Text="Jump power button",Icon="rocket"})
toggle(dashTab,"jumpPowerEnabled","Enable jump power - shows a JUMP button on screen")
slider(dashTab,"jumpHeight","Jump height",1.5,3.5,0.1,"x")
dashTab:AddLabel("Tap JUMP (pill or PC button) for a much higher jump.")
dashTab:AddSection({Text="Super jump button",Icon="rocket"})
toggle(dashTab,"superJump","Enable super jump - shows a SUPER JUMP button")
slider(dashTab,"superJumpPower","Super jump power",100,800,10," studs/s")
dashTab:AddLabel("Tap SUPER JUMP (pill or PC button) to launch straight up.")
waterTab:AddSection({Text="Surfaces",Icon="shield"})
toggle(waterTab,"noTerrainDamage","No water / lava damage","Never take water or lava damage")
toggle(waterTab,"walkOnWater","Walk on water","Stand and run on the water surface")
toggle(waterTab,"walkOnLava","Walk on lava","Stand and run on lava without touching it")
waterTab:AddLabel("Invisible platform on water or lava. No water / lava damage restores health.")
soruTab:AddSection({Text="Soru (Flash Step)",Icon="crosshair"})
toggle(soruTab,"flashStepAim","Flash step aimbot - aim your Flash Step at your target")
toggle(soruTab,"soruRangeCheck","Range check - only Soru when the enemy is in range","SORU button and R key do nothing outside native Soru range (200 / 350 evolved Human). Off: old 350-stud flash.")
toggle(soruTab,"flashStepCombo","Smart follow-up - fire your move when Flash Step lands")
dropdown(soruTab,"flashStepComboKind","Smart follow-up weapon",{"Melee","Fruit","Sword","Gun","Held weapon"})
dropdown(soruTab,"flashStepComboKey","Smart follow-up skill",{"Z","X","C","V","F","G"})
toggle(soruTab,"infiniteSoru","Infinite Soru (Risky) - auto-retry when ready","Automatically re-attempts the native Soru action when its local cooldown ends. Does not bypass server cooldowns or guarantees of availability.")
Lock.FlashStep.infiniteSoruLabel=soruTab:AddLabel("Infinite Soru: OFF")
Lock.addButton(soruTab,{
Text="Test Soru once (Risky)",
Callback=function()
local fs=Lock.FlashStep
local remaining=0
pcall(function() remaining=Cooldowns.getFlashRemaining() end)
local ok,result
if remaining>0.05 then
ok,result=false,string.format("Flash Step cooldown %.1fs",remaining)
else
ok,result=pcall(function() return fs.pressButton() end)
end
local message
if ok and result then
fs.infiniteSoruNextTryAt=os.clock()+3.0
message="Test: Soru request sent"
else
message="Test failed: " .. tostring((fs and fs.buttonError)or result or "unknown error")
end
fs.infiniteSoruStatus=message
if fs.infiniteSoruLabel and fs.infiniteSoruLabel.Set then pcall(fs.infiniteSoruLabel.Set,fs.infiniteSoruLabel,message) end
end,
})
soruTab:AddLabel("Auto-retries only when the observed Flash Step cooldown is ready; server-side cooldowns still apply.")
soruTab:AddLabel("ON: Soru only casts inside native range (200 / 350 evolved Human) and lands IN the enemy. OFF: up to 350 studs.")
followTab:AddSection({Text="Follow target",Icon="target"})
toggle(followTab,"followEnabled","Follow selected target")
toggle(followTab,"followNoclip","Noclip while following","Pass through walls while Follow is ON")
slider(followTab,"followDistance","Follow distance",2,60,1," studs")
slider(followTab,"followSpeed","Follow speed",40,600,10," studs/s")
slider(followTab,"followSmooth","Tracking smoothness",1,100,1,"%")
Lock.Follow.label=followTab:AddLabel("Follow - off")
followTab:AddSection({Text="Follow keybind (PC keyboard / mouse)",Icon="keyboard"})
Lock.addButton(followTab,{
Text="Bind Follow key (press a key / mouse button)",
Callback=function()
Lock.ActionBinds.start("follow")
end,
})
dropdown(
followTab,
"followBindMode",
"Follow key mode (Toggle / Hold)",
{"Toggle","Hold"},
"Toggle: press once on/off. Hold: Follow only while you hold the bound key / button. Mobile pill always toggles."
)
Lock.ActionBinds.followLabel=followTab:AddLabel("Follow key: not bound")
elevTab:AddSection({Text="Auto elevation",Icon="rocket"})
toggle(elevTab,"elevEnabled","Auto elevation when low health")
slider(elevTab,"elevThreshold","Low health threshold",5,95,1,"%")
slider(elevTab,"elevHealPercent","Return at health",50,100,1,"%")
slider(elevTab,"elevHeight","Rise height",50,2000,10," studs")
slider(elevTab,"elevSpeed","Rise / return speed",10,800,5," studs/s")
Lock.Elevation.label=elevTab:AddLabel("Auto elevation - off")
end
do
espTab=playersTab:AddSubTab({Name="Visibility",Icon="eye"})
local visTab=espTab
local labelsTab=playersTab:AddSubTab({Name="Labels",Icon="list"})
local boxesTab=playersTab:AddSubTab({Name="Boxes",Icon="box"})
espStyleTab=boxesTab
local barsTab=playersTab:AddSubTab({Name="Bars & lines",Icon="palette"})
visTab:AddSection({Text="Player ESP",Icon="eye"})
toggle(visTab,"espEnabled","Enable ESP")
slider(visTab,"espRange","Max range (100% = 50,000 m)",1,100,1,"%")
toggle(visTab,"espIgnoreTeam","Hide teammates")
dropdown(visTab,"espRenderer","ESP output",{"GUI"})
dropdown(visTab,"espTransparencyMode","Drawing transparency",{"Auto","Standard","Inverted (Real)"})
toggle(visTab,"espBox","Box")
toggle(visTab,"espHealth","Health bar")
toggle(visTab,"espTracer","Tracer")
visTab:AddLabel("Visual hitboxes are in Combat > Hitbox.")
collapsibleGroup(visTab,"Skeleton & head","eye",false,function(g)
toggle(g,"espSkeleton","Skeleton")
toggle(g,"espHeadDot","Head dot")
end)
labelsTab:AddSection({Text="Player details",Icon="list"})
toggle(labelsTab,"espName","Name")
toggle(labelsTab,"espDistance","Distance")
toggle(labelsTab,"espPvp","PvP status")
toggle(labelsTab,"espInfo","Bounty + faction")
toggle(labelsTab,"espLevel","Level")
toggle(labelsTab,"espHealthPct","Show health %")
slider(labelsTab,"espTextSize","Text size",8,24,1,"px")
boxesTab:AddSection({Text="Box",Icon="box"})
dropdown(boxesTab,"espBoxStyle","Box style",{"Corner","Full"})
toggle(boxesTab,"espBoxFill","Box fill")
toggle(boxesTab,"espTeamColor","Team color")
dropdown(boxesTab,"espAccent","Accent",ACCENT_NAMES)
slider(boxesTab,"espOpacity","Opacity",10,100,5,"%")
collapsibleGroup(boxesTab,"Box dimensions & fill","box",false,function(g)
slider(g,"espBoxThickness","Box thickness",1,5,0.5,"px")
slider(g,"espCornerLength","Corner length",10,60,5,"%")
slider(g,"espFillOpacity","Fill opacity",1,30,1,"%")
end)
barsTab:AddSection({Text="Health bar",Icon="eye"})
dropdown(barsTab,"espHealthSide","Side",{"Left","Right"})
slider(barsTab,"espHealthWidth","Bar width",2,10,0.5,"px")
barsTab:AddSection({Text="Tracer",Icon="zap"})
dropdown(barsTab,"espTracerOrigin","Origin",{"Bottom","Center","Top"})
slider(barsTab,"espTracerThickness","Tracer thickness",0.5,6,0.25,"px")
end
do
local playbackTab=macroTab:AddSubTab({Name="Playback",Icon="rocket"})
local recordTab=macroTab:AddSubTab({Name="Record",Icon="keyboard"})
recordTab:AddSection({Text="Recorder",Icon="keyboard"})
textbox(recordTab,"macroName","Macro name","combo")
toggle(recordTab,"macroCloseOnRecord","Close menu while recording")
recordTab:AddButton({
Text="Start / stop recording (F6)",
Callback=function()
if Macro.recording then
Macro.stopRecording(true)
if Macro.onChanged then
Macro.onChanged()
end
else
Macro.startRecording()
end
end,
})
recordTab:AddButton({
Text="Stop recording",
Callback=function()
if Macro.recording then
Macro.stopRecording(true)
if Macro.onChanged then
Macro.onChanged()
end
end
end,
})
playbackTab:AddSection({Text="Playback",Icon="rocket"})
local initialMacroList=Macro.list()
macroDropdown=playbackTab:AddDropdown({
Text="Saved macro",
Options=initialMacroList,
Default=initialMacroList[1],
Callback=function(value)
Macro.selected=value or ""
end,
})
Macro.selected=initialMacroList[1]or ""
playbackTab:AddButton({
Text="Play / stop selected (F7)",
Callback=function()
if Macro.playing then
Macro.stopPlayback()
else
Macro.play(Macro.selected)
end
end,
})
playbackTab:AddButton({
Text="Stop playback",
Callback=function()
Macro.stopPlayback()
end,
})
slider(playbackTab,"macroSpeed","Playback speed",25,300,5,"%")
toggle(playbackTab,"macroLoop","Loop playback")
toggle(playbackTab,"macroSmart","Smart macro (cooldowns)")
playbackTab:AddSection({Text="Macro keybind & status",Icon="keyboard"})
playbackTab:AddButton({
Text="Set keybind",
Callback=function()
if Macro.capturing then
Macro.stopBindCapture("Bind capture cancelled")
else
Macro.startBindCapture(Macro.selected)
end
end,
})
playbackTab:AddButton({
Text="Clear keybind",
Callback=function()
Macro.clearBind(Macro.selected)
end,
})
macroBindLabel=playbackTab:AddLabel("Bind: none")
macroStatusLabel=playbackTab:AddLabel("Idle")
playbackTab:AddLabel("F6 record - F7 play - bind a key for the macro.")
collapsibleGroup(playbackTab,"Manage list","files",false,function(g)
g:AddButton({
Text="Refresh list",
Callback=function()
if Macro.onChanged then
Macro.onChanged()
end
end,
})
g:AddButton({
Text="Delete selected",
Callback=function()
local name=Macro.selected
if not name or name=="" then
setMacroStatus("No macro selected")
return
end
local ok=pcall(function()
delfile(macroPath(name))
end)
setMacroStatus(ok and('Deleted "' .. name .. '"')or('Could not delete "' .. name .. '"'))
if Macro.onChanged then
Macro.onChanged()
end
end,
})
end)
end
do
local Loadout=Lock.Loadout
local styleTab=Combat.loadoutTab:AddSubTab({Name="Style",Icon="swords"})
local raceTab=Combat.loadoutTab:AddSubTab({Name="Race",Icon="zap"})
styleTab:AddSection({Text="Fighting style",Icon="swords"})
local styleDefault="Godhuman"
for _,s in ipairs(Loadout.styles)do
if s==State.selectedStyle then
styleDefault=s
break
end
end
Lock.premiumize(styleTab:AddDropdown(Lock.lockOpts({
Text="Fighting style",
Options=Loadout.styles,
Default=styleDefault,
Callback=function(value)
State.selectedStyle=value
Loadout.lastText=Loadout.styleHint(value)
markDirty()
if Lock.Loadout.travel and Lock.Loadout.travel.phase~="idle" then
Lock.Loadout.cancelTravel()
end
end,
})))
Lock.addButton(styleTab,{
Text="Switch fighting style (tween to teacher)",
Callback=function()
local name=State.selectedStyle or "Godhuman"
Lock.Loadout.startTravel(name)
end,
})
Lock.addButton(styleTab,{
Text="Confirm now (skip 3s wait)",
Callback=function()
Lock.Loadout.confirmTravel()
end,
})
Lock.addButton(styleTab,{
Text="Cancel travel / switch",
Callback=function()
Lock.Loadout.cancelTravel()
end,
})
Loadout.uiStyle=styleTab:AddLabel("Current style: …")
Loadout.uiStyleStatus=styleTab:AddLabel(Loadout.styleHint(styleDefault))
raceTab:AddSection({Text="Race",Icon="zap"})
Lock.premiumize(raceTab:AddDropdown(Lock.lockOpts({
Text="Switch race",
Options=Loadout.raceSwitches,
Default=(State.selectedRaceSwitch=="Ghoul")and "Ghoul" or "Cyborg",
Callback=function(value)
State.selectedRaceSwitch=value
markDirty()
end,
})))
Lock.addButton(raceTab,{
Text="Switch race",
Callback=function()
local target=State.selectedRaceSwitch or "Cyborg"
Loadout.lastRaceText="Switching race to " .. tostring(target).. "…"
local ok,res=Loadout.switchRace(target)
if not ok then
Loadout.lastRaceText=tostring(res)
end
end,
})
Loadout.uiRace=raceTab:AddLabel("Current race: …")
Loadout.uiRaceStatus=raceTab:AddLabel("Pick a race and press Switch, or reroll randomly.")
collapsibleGroup(raceTab,"Reroll race","zap",false,function(g)
Lock.addButton(g,{
Text="Reroll race (uses reroll token)",
Callback=function()
Loadout.lastRaceText="Rerolling race with token…"
local ok,res=Loadout.rerollRaceToken()
if not ok then
Loadout.lastRaceText=tostring(res)
end
end,
})
Lock.addButton(g,{
Text="Reroll race - 3,000 fragments",
Callback=function()
Loadout.lastRaceText="Rerolling race for 3,000 fragments…"
local ok,res=Loadout.rerollRaceFragments()
if not ok then
Loadout.lastRaceText=tostring(res)
end
end,
})
end)
end
do
local Fps=Lock.Fps
local fpsTab=Lock.Fps.tab
local FPS_KEYS={
"fpsUnlockCap",
"fpsLowQuality",
"fpsNoShadows",
"fpsNoEffects",
"fpsMinimalEffects",
"fpsNoLights",
"fpsNoEnvironment",
"fpsHideAccessories",
"fpsNoShake",
"fpsFastMode",
}
local function applyFpsPreset(preset)
for _,key in ipairs(FPS_KEYS)do
local want=preset[key]==true
if State[key]~=want then
State[key]=want
local control=controls[key]
if control and type(control.Set)=="function" then
pcall(control.Set,control,want,true)
end
end
end
Fps.sync()
markDirty()
end
local function setExtra(key,value)
if State[key]==value then
return
end
State[key]=value
local control=controls[key]
if control and type(control.Set)=="function" then
pcall(control.Set,control,value,true)
end
end
fpsTab:AddSection({Text="Graphics presets",Icon="zap"})
fpsTab:AddButton({
Text="Phone FPS preset - best for Delta / Android (lighter effects + hub)",
Callback=function()
applyFpsPreset({
fpsUnlockCap=true,
fpsLowQuality=true,
fpsNoShadows=true,
fpsMinimalEffects=true,
fpsHideAccessories=true,
fpsNoShake=true,
fpsFastMode=true,
})
setExtra("perfAdaptive",true)
setExtra("perfEspRate",20)
setExtra("perfSimpleLock",true)
setExtra("espRenderer","Drawing")
Fps.sync()
markDirty()
end,
})
fpsTab:AddButton({
Text="Lower graphics - max FPS preset",
Callback=function()
applyFpsPreset({
fpsUnlockCap=true,
fpsLowQuality=true,
fpsNoShadows=true,
fpsNoEffects=true,
fpsNoLights=true,
fpsNoEnvironment=true,
fpsHideAccessories=true,
fpsNoShake=true,
fpsFastMode=true,
})
end,
})
fpsTab:AddButton({
Text="Balanced preset (more FPS, still looks normal)",
Callback=function()
applyFpsPreset({
fpsUnlockCap=true,
fpsNoShadows=true,
fpsMinimalEffects=true,
fpsHideAccessories=true,
fpsNoShake=true,
fpsFastMode=true,
})
end,
})
fpsTab:AddSection({Text="Game FPS boost",Icon="rocket"})
toggle(fpsTab,"fpsUnlockCap","Unlock FPS cap")
toggle(fpsTab,"fpsLowQuality","Low graphics quality")
toggle(fpsTab,"fpsNoShadows","Disable shadows & reflections")
toggle(fpsTab,"fpsNoEffects","Remove particles & effects")
toggle(fpsTab,"fpsMinimalEffects","Minimal effects - much lighter particles/trails")
toggle(fpsTab,"fpsNoLights","Remove lights")
toggle(fpsTab,"fpsNoEnvironment","Disable sky, fog & post FX")
toggle(fpsTab,"fpsHideAccessories","Hide others' accessories")
toggle(fpsTab,"fpsNoShake","Auto turn off screen shake")
toggle(fpsTab,"fpsFastMode","Auto fast mode")
fpsTab:AddSection({Text="Boost status",Icon="info"})
Fps.uiStatus=fpsTab:AddLabel("FPS boost - off")
Fps.uiGameState=fpsTab:AddLabel("Game state: default")
Fps.uiStats=fpsTab:AddLabel("FPS -")
fpsTab:AddButton({
Text="Turn off all boosts",
Callback=function()
for _,key in ipairs({
"fpsNoShadows",
"fpsLowQuality",
"fpsNoEffects",
"fpsMinimalEffects",
"fpsNoLights",
"fpsHideAccessories",
"fpsNoEnvironment",
"fpsUnlockCap",
"fpsNoShake",
"fpsFastMode",
})do
State[key]=false
local control=controls[key]
if control and type(control.Set)=="function" then
pcall(control.Set,control,false,true)
end
end
Fps.sync()
markDirty()
end,
})
end
do
local Fps=Lock.Fps
local hubPerfTab=Lock.Fps.hubTab
hubPerfTab:AddSection({Text="Hub performance",Icon="gauge"})
toggle(hubPerfTab,"perfAdaptive","Adaptive performance")
slider(hubPerfTab,"perfEspRate","Max ESP refresh rate",10,60,5," Hz")
toggle(hubPerfTab,"perfSimpleLock","Simple lock visuals")
Fps.uiDiag=hubPerfTab:AddLabel("Waiting for frames…")
end
do
local mp=Lock.mobilePage
mp:AddSection({Text="On-screen buttons",Icon="smartphone"})
mp:AddLabel("AIM starts ON. Other buttons start OFF.")
toggle(mp,"mobileButtons","Show mobile on-screen buttons","Master switch for the floating pills")
mp:AddSection({Text="Soru button",Icon="zap"})
toggle(mp,"mobBtnSoru","SORU button - instant Flash Step to your target","One tap flashes into the enemy (game's own range + cooldown).")
mp:AddLabel("Flash Step aimbot + combo skill: Movement > Soru. One tap picks an enemy if needed and teleports onto them.")
mp:AddSection({Text="Choose your buttons",Icon="list"})
toggle(mp,"mobBtnTarget","Target (pick / cycle target)","Shows the selected enemy name next to the button")
toggle(mp,"mobBtnAim","Aim lock")
toggle(mp,"mobBtnSpeed","Speed")
toggle(mp,"mobBtnBoost","BOOST button - tap to turn boost on/off")
toggle(mp,"mobBtnSanguineZ","SANG Z button - tap to enable/disable cursor launch")
toggle(mp,"mobBtnV4","Auto V4 (transform when ready)")
toggle(mp,"mobBtnV4Skill","Auto V4 skill while transformed")
toggle(mp,"mobBtnFollow","Follow")
toggle(mp,"mobBtnElev","Auto elevation")
toggle(mp,"mobBtnKen","Auto Observation Haki (Ken)")
toggle(mp,"mobBtnHaki","Auto Haki")
toggle(mp,"mobBtnKenTrick","Ken trick (hidden Ken pulse)")
toggle(mp,"mobBtnCombo","Flash step combo")
toggle(mp,"mobBtnNoStun","No stun")
toggle(mp,"mobBtnHitbox","Hitbox expander")
toggle(mp,"mobBtnSmart","Smart aim")
toggle(mp,"mobBtnJumps","Infinite jumps")
toggle(mp,"mobBtnJumpBtn","JUMP button - shows while Jump power is on")
toggle(mp,"mobBtnSuperJump","SUPER JUMP button - shows while Super jump is on")
mp:AddLabel("Drag buttons to move them. Reset in Settings > Reset positions.")
end
do
local interface=settingsPage:AddSubTab({Name="Display & Layout",Icon="monitor"})
local configTab=settingsPage:AddSubTab({Name="Profiles",Icon="folder"})
local keyTab=settingsPage:AddSubTab({Name=Lock.tierTab("Keybinds"),Icon="list"})
interface:AddSection({Text="Device & HUD",Icon="monitor"})
toggle(interface,"legitMode","Legit mode","Hides all visuals and closes the menu; RightShift reopens it.")
toggle(interface,"statsHud","Show FPS + ping")
toggle(interface,"cooldownHud","Show cooldown counter")
toggle(interface,"combatTimerHud","Show combat timer","Hides the \"Combat ends in\" pill.")
toggle(interface,"cooldownAll","Show all cooldowns")
toggle(interface,"pcButtons","Show PC on-screen buttons")
dropdown(interface,"platform","Device",{"PC","Mobile"})
dropdown(interface,"menuScale","Menu size (Auto fits the screen)",Lock.MENU_SCALE_OPTIONS or{"Auto","Tiny (55%)","Small (68%)","Medium (82%)","Large (95%)","Max (115%)"})
Lock.menuScaleLabel=interface:AddLabel("Menu size: Auto")
collapsibleGroup(interface,"Reset positions","monitor",false,function(g)
g:AddButton({
Text="Reset stats position",
Callback=function()
State.statsX=DEFAULTS.statsX
State.statsY=DEFAULTS.statsY
if Lock.overlay and type(Lock.overlay.setHudPosition)=="function" then
Lock.overlay.setHudPosition(State.statsX,State.statsY)
end
markDirty()
end,
})
g:AddButton({
Text="Reset cooldown position",
Callback=function()
State.cdHudX=DEFAULTS.cdHudX
State.cdHudY=DEFAULTS.cdHudY
Cooldowns.setPosition(State.cdHudX,State.cdHudY)
markDirty()
end,
})
g:AddButton({
Text="Reset PC button position",
Callback=function()
State.pcHudX=DEFAULTS.pcHudX
State.pcHudY=DEFAULTS.pcHudY
if type(Lock.refreshPcButtons)=="function" then
Lock.refreshPcButtons(true)
end
markDirty()
end,
})
g:AddButton({
Text="Reset mobile button positions",
Callback=function()
State.mobileAimX=DEFAULTS.mobileAimX
State.mobileAimY=DEFAULTS.mobileAimY
State.mobileChipPos={}
if type(Lock.refreshMobileControls)=="function" then
Lock.refreshMobileControls(true)
end
markDirty()
end,
})
end)
interface:AddLabel("Mobile buttons: pick them in the Mobile tab.")
interface:AddSection({Text="Menu",Icon="settings"})
interface:AddLabel("RightShift menu - F6 record - F7 play - drag HUDs anywhere.")
interface:AddButton({
Text="Unload menu",
Callback=function()
if Lock.overlay and type(Lock.overlay.confirmUnload)=="function" then
Lock.overlay.confirmUnload()
elseif cleanup then
cleanup()
end
end,
})
keyTab:AddSection({Text="Action keybinds (PC keyboard)",Icon="list"})
keyTab:AddLabel("Click a bind button and press a key (works with menu closed).")
do
local AB=Lock.ActionBinds
for _,item in ipairs(AB.list)do
local actionId=item.id
Lock.addButton(keyTab,{
Text="Bind: " .. item.label,
Callback=function()
Lock.ActionBinds.start(actionId)
end,
})
end
keyTab:AddLabel("Follow also has its own Bind button + Hold/Toggle mode.")
AB.label=keyTab:AddLabel("No action keys bound")
Lock.addButton(keyTab,{
Text="Clear all action keybinds",
Callback=function()
Lock.ActionBinds.clear()
end,
})
Lock.ActionBinds.refreshLabel()
end
configTab:AddSection({Text="Saved profiles",Icon="folder"})
toggle(configTab,"autosave","Autosave settings")
textbox(configTab,"profileName","Profile name","default")
configTab:AddButton({
Text="Save profile",
Callback=saveProfile,
})
configTab:AddButton({
Text="Load profile",
Callback=loadProfile,
})
statusLabel=configTab:AddLabel("Status: ready")
collapsibleGroup(configTab,"Delete or reset","folder",false,function(g)
g:AddButton({
Text="Delete profile",
Callback=deleteProfile,
})
g:AddButton({
Text="Reset defaults",
Callback=resetDefaults,
})
end)
end
do
local function release(version)
local sub=updatesTab:AddSubTab({Name=version,Icon="scroll"})
return sub
end
local function entry(parent,version,open,data)
collapsibleGroup(parent,version,"scroll",open,function(g)
g:AddChangelogEntry(data)
end)
end
local v131=release("1.48-1.27")
entry(v131,"v1.98",true,{
Version="v1.98",
Date="2026-12-29",
Changes={
{Type="Fixed",Text="Legacy lock-chip layout note"},
},
})
end
(function()
local CHIP_H=30
local PAD_L=11
local PAD_R=12
local GAP=7
local DOT=6
local TEXT_SIZE=12
local SUB_MAX=110
local UI_BG=Color3.fromRGB(16,16,16)
local UI_TEXT=Color3.fromRGB(240,240,240)
local UI_DIM=Color3.fromRGB(150,150,155)
local UI_OFF_DOT=Color3.fromRGB(92,92,98)
local UI_STROKE=Color3.fromRGB(240,240,240)
local ON_COLOR=Color3.fromRGB(90,226,132)
local CHIP_DEFS={
{id="target",label="TARGET",stateKey="mobBtnTarget",action=true,sub=true},
{id="soru",label="SORU",stateKey="mobBtnSoru",action=true},
{id="aim",label="AIM",stateKey="mobBtnAim"},
{id="speed",label="SPEED",stateKey="mobBtnSpeed"},
{id="boost",label="BOOST",stateKey="mobBtnBoost"},
{id="sangz",label="SANG Z",stateKey="mobBtnSanguineZ"},
{id="v4",label="V4",stateKey="mobBtnV4"},
{id="v4skill",label="V4 SKILL",stateKey="mobBtnV4Skill"},
{id="follow",label="FOLLOW",stateKey="mobBtnFollow"},
{id="elev",label="ELEVATE",stateKey="mobBtnElev"},
{id="ken",label="KEN",stateKey="mobBtnKen"},
{id="haki",label="HAKI",stateKey="mobBtnHaki"},
{id="kentrick",label="KEN TRICK",stateKey="mobBtnKenTrick"},
{id="combo",label="COMBO",stateKey="mobBtnCombo"},
{id="nostun",label="NO STUN",stateKey="mobBtnNoStun"},
{id="hitbox",label="HITBOX",stateKey="mobBtnHitbox"},
{id="smart",label="SMART",stateKey="mobBtnSmart"},
{id="jumps",label="JUMPS",stateKey="mobBtnJumps"},
{id="jumpbtn",label="JUMP",stateKey="mobBtnJumpBtn",action=true},
{id="superjump",label="SUPER JUMP",stateKey="mobBtnSuperJump",action=true},
}
local STACK_MARGIN=10
local STACK_GAP_Y=6
local STACK_GAP_X=8
local M={
gui=nil,
holder=nil,
chips={},
order=nil,
changedConn=nil,
endConn=nil,
dragging=false,
dragMoved=false,
dragId=nil,
dragInput=nil,
dragStart=nil,
dragPos=nil,
suppressUntil=0,
lastVpX=nil,
lastVpY=nil,
lastTargetSub=nil,
error=nil,
}
Lock.mobile=M
local function viewport()
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize
if vp and vp.X>0 and vp.Y>0 then
return vp
end
return Vector2.new(1920,1080)
end
local function parentUi()
local ok,hidden=pcall(function()
return gethui and gethui()or nil
end)
if ok and hidden then
return hidden
end
local okCore,core=pcall(function()
return game:GetService("CoreGui")
end)
if okCore and core then
return core
end
return LocalPlayer:WaitForChild("PlayerGui")
end
local function mk(class,props,parent)
local inst=Instance.new(class)
for k,v in pairs(props)do
inst[k]=v
end
if parent then
inst.Parent=parent
end
return inst
end
local function textWidth(text)
local ok,size=pcall(function()
return game:GetService("TextService"):GetTextSize(text,TEXT_SIZE,Enum.Font.GothamSemibold,Vector2.new(4096,128))
end)
if ok and size then
return math.ceil(size.X)
end
return math.ceil(#tostring(text or "")*7)
end
local function setToggle(key,value)
State[key]=value==true
local control=controls[key]
if control and type(control.Set)=="function" then
pcall(control.Set,control,State[key],true)
end
onStateChanged(key)
end
local function aimEngaged()
if State.aimEnabled~=true then
return false
end
if State.aimMode~="Silent Aim" and State.aimActivation~="Always" then
return Lock.mobileLock==true
end
return true
end
local function chipIsOn(id)
if id=="soru" then
local entry=Lock.getSelectedEntry and Lock.getSelectedEntry()or nil
return entry~=nil and entry.humanoid~=nil and entry.humanoid.Health>0
elseif id=="aim" then
return aimEngaged()
elseif id=="speed" then
return State.speedEnabled==true
elseif id=="boost" then
return Speed.boostOn==true
elseif id=="sangz" then
return State.sanguineZBoostEnabled==true
elseif id=="v4" then
return State.autoV4==true
elseif id=="v4skill" then
return State.autoV4Skill==true
elseif id=="follow" then
return State.followEnabled==true
elseif id=="elev" then
return State.elevEnabled==true
elseif id=="ken" then
return State.autoKen==true
elseif id=="haki" then
return State.autoHaki==true
elseif id=="kentrick" then
return State.kenTrick==true
elseif id=="combo" then
return State.flashStepCombo==true and State.flashStepAim==true
elseif id=="nostun" then
return State.noStun==true
elseif id=="hitbox" then
return State.hitboxEnabled==true
elseif id=="smart" then
return State.smartAim==true
elseif id=="jumps" then
return State.infiniteJumps==true
elseif id=="jumpbtn" then
return State.jumpPowerEnabled==true
end
return false
end
local function pressChip(id)
if id=="target" then
if State.aimEnabled~=true then
Macro.toggleAim()
end
Lock.selectNextTarget()
elseif id=="soru" then
if Lock.FlashStep and type(Lock.FlashStep.pressButton)=="function" then
pcall(Lock.FlashStep.pressButton)
end
elseif id=="aim" then
if aimEngaged()then
if State.aimEnabled==true then
Macro.toggleAim()
end
Lock.setMobileLock(false)
else
if State.aimEnabled~=true then
Macro.toggleAim()
end
if State.aimMode~="Silent Aim" and State.aimActivation~="Always" then
Lock.setMobileLock(true)
end
end
elseif id=="speed" then
local on=not(State.speedEnabled==true)
setToggle("speedEnabled",on)
if not on then
Speed.setBoostOn(false)
end
elseif id=="boost" then
local on=not(Speed.boostOn==true)
Speed.setBoostOn(on)
if on and State.speedEnabled~=true then
setToggle("speedEnabled",true)
end
elseif id=="sangz" then
setToggle("sanguineZBoostEnabled",not(State.sanguineZBoostEnabled==true))
elseif id=="v4" then
setToggle("autoV4",not(State.autoV4==true))
elseif id=="v4skill" then
setToggle("autoV4Skill",not(State.autoV4Skill==true))
elseif id=="follow" then
setToggle("followEnabled",not(State.followEnabled==true))
elseif id=="elev" then
setToggle("elevEnabled",not(State.elevEnabled==true))
elseif id=="ken" then
setToggle("autoKen",not(State.autoKen==true))
elseif id=="haki" then
setToggle("autoHaki",not(State.autoHaki==true))
elseif id=="kentrick" then
setToggle("kenTrick",not(State.kenTrick==true))
elseif id=="combo" then
setToggle("flashStepCombo",not(State.flashStepCombo==true))
elseif id=="nostun" then
setToggle("noStun",not(State.noStun==true))
elseif id=="hitbox" then
setToggle("hitboxEnabled",not(State.hitboxEnabled==true))
elseif id=="smart" then
setToggle("smartAim",not(State.smartAim==true))
elseif id=="jumps" then
setToggle("infiniteJumps",not(State.infiniteJumps==true))
elseif id=="jumpbtn" then
if Speed and type(Speed.jumpHigh)=="function" then
pcall(Speed.jumpHigh)
end
elseif id=="superjump" then
if not Lock.isLockedKey("superJump")and Speed and type(Speed.superJump)=="function" then
pcall(Speed.superJump)
end
end
Lock.refreshMobileControls()
end
M.press=pressChip
local function sizeChip(chip,subText)
local def=chip.def
local labelW=textWidth(def.label)
local subW=0
if subText and subText~="" then
subW=math.min(textWidth(subText),SUB_MAX)
end
chip.labelW=labelW
chip.subW=subW
local labelX=PAD_L+DOT+GAP
local w=labelX+labelW+PAD_R+2
if subW>0 then
w=w+GAP+subW
end
if chip.width~=w then
chip.width=w
chip.btn.Size=UDim2.fromOffset(w,CHIP_H)
end
chip.label.Position=UDim2.fromOffset(labelX,0)
chip.label.Size=UDim2.fromOffset(labelW+4,CHIP_H)
if chip.sub then
chip.sub.Position=UDim2.fromOffset(labelX+labelW+GAP,0)
chip.sub.Size=UDim2.fromOffset(math.max(subW,1),CHIP_H)
if subW>0 then
chip.sub.Text=subText
chip.sub.Visible=true
else
chip.sub.Text=""
chip.sub.Visible=false
end
end
end
local function savedPos(id)
local map=State.mobileChipPos
local p=type(map)=="table" and map[id]or nil
if type(p)=="table" then
local nx=tonumber(p.x or p[1])
local ny=tonumber(p.y or p[2])
if nx and ny then
return math.clamp(nx,0,1),math.clamp(ny,0,1)
end
end
return nil
end
local function autoStackPositions(ids,vp)
local out={}
local count=#ids
if count==0 then
return out
end
local maxRows=math.max(1,math.floor((vp.Y - 2*STACK_MARGIN+STACK_GAP_Y)/(CHIP_H+STACK_GAP_Y)))
local rows=math.min(count,maxRows)
local right=vp.X - STACK_MARGIN
local i=1
while i<=count do
local last=math.min(i+rows - 1,count)
local colN=last - i+1
local maxW=0
for k=i,last do
local chip=M.chips[ids[k]]
local w=(chip and chip.width)or 80
if w>maxW then
maxW=w
end
end
local colH=colN*CHIP_H+(colN - 1)*STACK_GAP_Y
local top=math.max(STACK_MARGIN,math.floor((vp.Y - colH)/2+0.5))
for k=i,last do
local chip=M.chips[ids[k]]
local w=(chip and chip.width)or 80
local maxX=math.max(1,vp.X - w)
local maxY=math.max(1,vp.Y - CHIP_H)
local x=right - w
local y=top+(k - i)*(CHIP_H+STACK_GAP_Y)
out[ids[k]]={math.clamp(x/maxX,0,1),math.clamp(y/maxY,0,1)}
end
right=right - maxW - STACK_GAP_X
i=last+1
end
return out
end
local function placeChip(chip,nx,ny)
local vp=viewport()
local w=chip.width or 80
local maxX=math.max(0,vp.X - w)
local maxY=math.max(0,vp.Y - CHIP_H)
local x=math.clamp(math.floor(math.clamp(nx,0,1)*maxX+0.5),0,maxX)
local y=math.clamp(math.floor(math.clamp(ny,0,1)*maxY+0.5),0,maxY)
chip.x=x
chip.y=y
chip.btn.Position=UDim2.fromOffset(x,y)
end
local function beginDrag(id,input)
if M.dragging then
return
end
local t=input.UserInputType
if t~=Enum.UserInputType.MouseButton1 and t~=Enum.UserInputType.Touch then
return
end
local chip=M.chips[id]
if not chip or not chip.btn.Visible then
return
end
M.dragging=true
M.dragMoved=false
M.dragId=id
M.dragInput=input
M.dragStart=input.Position
M.dragPos=Vector2.new(chip.x or 0,chip.y or 0)
chip.btn.ZIndex=6
end
function Lock.startMobileControls()
if M.gui and M.gui.Parent then
return true
end
local ok,err=pcall(function()
M.gui=mk("ScreenGui",{
Name="RoseXiterMobileAim",
ResetOnSpawn=false,
IgnoreGuiInset=true,
DisplayOrder=999998,
ZIndexBehavior=Enum.ZIndexBehavior.Sibling,
Enabled=false,
},parentUi())
M.holder=mk("Frame",{
Name="Holder",
BackgroundTransparency=1,
Size=UDim2.fromScale(1,1),
Position=UDim2.fromOffset(0,0),
Active=false,
},M.gui)
M.chips={}
for _,def in ipairs(CHIP_DEFS)do
local btn=mk("TextButton",{
Name="Chip_" .. def.id,
BackgroundColor3=UI_BG,
BackgroundTransparency=0.10,
BorderSizePixel=0,
AutoButtonColor=false,
Active=true,
Size=UDim2.fromOffset(60,CHIP_H),
Position=UDim2.fromOffset(0,0),
Visible=false,
Text="",
ZIndex=2,
},M.holder)
mk("UICorner",{CornerRadius=UDim.new(1,0)},btn)
local stroke=mk("UIStroke",{
Color=UI_STROKE,
Thickness=1,
Transparency=0.86,
ApplyStrokeMode=Enum.ApplyStrokeMode.Border,
},btn)
local dot=mk("Frame",{
Name="Dot",
BackgroundColor3=UI_OFF_DOT,
BorderSizePixel=0,
Size=UDim2.fromOffset(DOT,DOT),
Position=UDim2.fromOffset(PAD_L,math.floor((CHIP_H - DOT)/2)),
ZIndex=3,
},btn)
mk("UICorner",{CornerRadius=UDim.new(1,0)},dot)
local label=mk("TextLabel",{
Name="Label",
BackgroundTransparency=1,
Size=UDim2.fromOffset(40,CHIP_H),
Position=UDim2.fromOffset(PAD_L+DOT+GAP,0),
Font=Enum.Font.GothamSemibold,
Text=def.label,
TextColor3=UI_DIM,
TextSize=TEXT_SIZE,
TextXAlignment=Enum.TextXAlignment.Left,
TextYAlignment=Enum.TextYAlignment.Center,
ZIndex=3,
},btn)
local sub=nil
if def.sub then
sub=mk("TextLabel",{
Name="Sub",
BackgroundTransparency=1,
Size=UDim2.fromOffset(1,CHIP_H),
Position=UDim2.fromOffset(0,0),
Font=Enum.Font.GothamMedium,
Text="",
TextColor3=UI_DIM,
TextSize=TEXT_SIZE,
TextXAlignment=Enum.TextXAlignment.Left,
TextYAlignment=Enum.TextYAlignment.Center,
TextTruncate=Enum.TextTruncate.AtEnd,
Visible=false,
ZIndex=3,
},btn)
end
local chip={
btn=btn,
stroke=stroke,
dot=dot,
label=label,
sub=sub,
def=def,
width=nil,
labelW=nil,
subW=0,
x=0,
y=0,
lastOn=nil,
lastSub=nil,
lastNx=nil,
lastNy=nil,
lastW=nil,
}
M.chips[def.id]=chip
if not def.sub then
sizeChip(chip,"")
end
local id=def.id
btn.InputBegan:Connect(function(input)
beginDrag(id,input)
end)
btn.Activated:Connect(function()
if M.dragMoved or os.clock()<M.suppressUntil then
return
end
pressChip(id)
end)
end
M.changedConn=UserInputService.InputChanged:Connect(function(input)
if not M.dragging or not M.dragId or not M.dragInput then
return
end
local t=input.UserInputType
if t==Enum.UserInputType.Touch then
if input~=M.dragInput then
return
end
elseif t~=Enum.UserInputType.MouseMovement or M.dragInput.UserInputType~=Enum.UserInputType.MouseButton1 then
return
end
local chip=M.chips[M.dragId]
if not chip then
return
end
local delta=input.Position - M.dragStart
if not M.dragMoved and delta.Magnitude>=8 then
M.dragMoved=true
end
if M.dragMoved then
local vp=viewport()
local maxX=math.max(0,vp.X - (chip.width or 80))
local maxY=math.max(0,vp.Y - CHIP_H)
local x=math.clamp(M.dragPos.X+delta.X,0,maxX)
local y=math.clamp(M.dragPos.Y+delta.Y,0,maxY)
chip.x=x
chip.y=y
chip.btn.Position=UDim2.fromOffset(math.floor(x+0.5),math.floor(y+0.5))
end
end)
M.endConn=UserInputService.InputEnded:Connect(function(input)
if not M.dragging or not M.dragId or not M.dragInput then
return
end
local t=input.UserInputType
if t==Enum.UserInputType.Touch then
if input~=M.dragInput then
return
end
elseif t~=Enum.UserInputType.MouseButton1 then
return
end
local chip=M.chips[M.dragId]
local moved=M.dragMoved
M.dragging=false
M.dragMoved=false
M.dragId=nil
M.dragInput=nil
M.dragStart=nil
M.dragPos=nil
if chip then
chip.btn.ZIndex=2
if moved then
M.suppressUntil=os.clock()+0.25
local vp=viewport()
local maxX=math.max(1,vp.X - (chip.width or 80))
local maxY=math.max(1,vp.Y - CHIP_H)
local px=math.clamp(chip.x or 0,0,maxX)
local py=math.clamp(chip.y or 0,0,maxY)
local nx=math.clamp(px/maxX,0,1)
local ny=math.clamp(py/maxY,0,1)
if type(State.mobileChipPos)~="table" then
State.mobileChipPos={}
end
State.mobileChipPos[chip.def.id]={x=nx,y=ny}
chip.lastNx=nx
chip.lastNy=ny
chip.lastW=chip.width
chip.x=px
chip.y=py
chip.btn.Position=UDim2.fromOffset(math.floor(px+0.5),math.floor(py+0.5))
markDirty()
end
end
end)
end)
if not ok then
M.error=tostring(err)
return false
end
M.error=nil
return true
end
function Lock.stopMobileControls()
if M.changedConn then
pcall(function()
M.changedConn:Disconnect()
end)
M.changedConn=nil
end
if M.endConn then
pcall(function()
M.endConn:Disconnect()
end)
M.endConn=nil
end
if M.gui then
pcall(function()
M.gui:Destroy()
end)
end
M.gui=nil
M.holder=nil
M.chips={}
M.order=nil
M.dragging=false
M.dragMoved=false
M.dragId=nil
M.dragInput=nil
M.dragStart=nil
M.dragPos=nil
M.lastVpX=nil
M.lastVpY=nil
M.lastTargetSub=nil
end
local function guiIsEnabled()
if not M.gui then
return false
end
local ok,enabled=pcall(function()
return M.gui.Enabled==true
end)
return ok and enabled==true
end
local function setGuiEnabled(enabled)
if not M.gui then
return
end
pcall(function()
M.gui.Enabled=enabled==true
end)
end
local function sanitizeName(name)
return(tostring(name or ""):gsub("[%c]"," "))
end
local function paintChip(chip,on)
if chip.lastOn==on then
return
end
chip.lastOn=on
chip.dot.BackgroundColor3=on and ON_COLOR or UI_OFF_DOT
chip.label.TextColor3=on and UI_TEXT or UI_DIM
chip.stroke.Color=on and ON_COLOR or UI_STROKE
chip.stroke.Transparency=on and 0.55 or 0.86
end
function Lock.refreshMobileControls(applyPosition)
if not M.gui or not M.holder then
return
end
local mobile=Targeting.isMobileMode()
if Lock.mobileLock and(State.aimEnabled~=true or not mobile)then
Lock.setMobileLock(false)
end
local show=mobile and State.mobileButtons==true and State.legitMode~=true and not menuIsOpen()
if show and Combat and type(Combat.hasActivePrompt)=="function" and Combat.hasActivePrompt()then
show=false
end
if not show then
if guiIsEnabled()then
setGuiEnabled(false)
end
return
end
if not guiIsEnabled()then
setGuiEnabled(true)
end
local vp=viewport()
local vpChanged=M.lastVpX~=vp.X or M.lastVpY~=vp.Y
if vpChanged then
M.lastVpX=vp.X
M.lastVpY=vp.Y
end
local sigParts={}
for _,def in ipairs(CHIP_DEFS)do
local chip=M.chips[def.id]
local visible=State[def.stateKey]==true
if def.id=="aim" and State.aimFloatingBtn==false then
visible=false
elseif def.id=="soru" and State.flashStepAim==true then
visible=true
elseif def.id=="jumpbtn" and State.jumpPowerEnabled~=true then
visible=false
elseif def.id=="superjump" and State.superJump~=true then
visible=false
end
if chip.btn.Visible~=visible then
chip.btn.Visible=visible
end
if visible then
sigParts[#sigParts+1]=def.id
end
end
M.order=table.concat(sigParts,",")
local entry=Lock.getSelectedEntry()
local hasTarget=entry~=nil
local selName=entry and(entry.displayName or(entry.player and entry.player.DisplayName)or entry.name)or nil
local targetSub=""
if hasTarget and selName then
targetSub=sanitizeName(selName)
end
if M.lastTargetSub~=targetSub then
M.lastTargetSub=targetSub
end
local targetChip=M.chips.target
if targetChip.lastSub~=targetSub then
targetChip.lastSub=targetSub
sizeChip(targetChip,targetSub)
end
paintChip(targetChip,hasTarget)
for _,def in ipairs(CHIP_DEFS)do
if not def.sub then
local chip=M.chips[def.id]
if chip.width==nil then
sizeChip(chip,"")
end
paintChip(chip,chipIsOn(def.id))
end
end
local savedNorm={}
local autoIds={}
for _,def in ipairs(CHIP_DEFS)do
local chip=M.chips[def.id]
if chip.btn.Visible then
local sx,sy=savedPos(def.id)
if sx then
savedNorm[def.id]={sx,sy}
else
autoIds[#autoIds+1]=def.id
end
end
end
local autoNorm=autoStackPositions(autoIds,vp)
for _,def in ipairs(CHIP_DEFS)do
local chip=M.chips[def.id]
if chip.btn.Visible then
local spot=savedNorm[def.id]or autoNorm[def.id]
local nx,ny=0.5,0.5
if spot then
nx,ny=spot[1],spot[2]
end
local draggingThis=M.dragging and M.dragId==def.id
if not draggingThis then
if applyPosition or vpChanged or chip.lastNx~=nx or chip.lastNy~=ny or chip.lastW~=chip.width then
chip.lastNx=nx
chip.lastNy=ny
chip.lastW=chip.width
placeChip(chip,nx,ny)
end
end
end
end
end
do
local ok,err=pcall(Lock.startMobileControls)
if not ok then
Lock._bootFail("startMobileControls",err)
end
ok,err=pcall(Lock.refreshMobileControls,true)
if not ok then
Lock._bootFail("refreshMobileControls",err)
end
end
end)()
do
local BTN_W=208
local TARGET_H=62
local BTN_H=44
local BTN_GAP=8
local TOTAL_H=TARGET_H+(BTN_H+BTN_GAP)*6
local UI_BG=Color3.fromRGB(16,16,16)
local UI_TEXT=Color3.fromRGB(240,240,240)
local UI_DIM=Color3.fromRGB(150,150,155)
local UI_STROKE=Color3.fromRGB(240,240,240)
local P={
gui=nil,
holder=nil,
targetBtn=nil,
targetSub=nil,
targetStroke=nil,
lockBtn=nil,
lockStroke=nil,
lockLabel=nil,
followBtn=nil,
followStroke=nil,
followLabel=nil,
elevBtn=nil,
elevStroke=nil,
elevLabel=nil,
soruBtn=nil,
soruStroke=nil,
soruLabel=nil,
jumpBtn=nil,
jumpStroke=nil,
jumpLabel=nil,
lastJumpVisible=nil,
lastAimBtnVisible=nil,
changedConn=nil,
endConn=nil,
dragging=false,
dragMoved=false,
dragInput=nil,
dragStart=nil,
dragStartPos=nil,
suppressUntil=0,
lastAccent=nil,
lastSub=nil,
lastTargeted=nil,
lastLockOn=nil,
lastLockText=nil,
lastFollowOn=nil,
lastFollowText=nil,
lastElevOn=nil,
lastElevText=nil,
lastPosX=nil,
lastPosY=nil,
}
Lock.pc=P
local function viewport()
local cam=workspace.CurrentCamera
local vp=cam and cam.ViewportSize
if vp and vp.X>0 and vp.Y>0 then
return vp
end
return Vector2.new(1920,1080)
end
local function guiInset()
local ok,topLeft=pcall(function()
return game:GetService("GuiService"):GetGuiInset()
end)
if ok and typeof(topLeft)=="Vector2" then
return topLeft
end
return Vector2.zero
end
local function parentUi()
local ok,hidden=pcall(function()
return gethui and gethui()or nil
end)
if ok and hidden then
return hidden
end
local okCore,core=pcall(function()
return game:GetService("CoreGui")
end)
if okCore and core then
return core
end
return LocalPlayer:WaitForChild("PlayerGui")
end
local function mk(class,props,parent)
local inst=Instance.new(class)
for k,v in pairs(props)do
inst[k]=v
end
if parent then
inst.Parent=parent
end
return inst
end
local function applyPos()
if not P.holder then
return
end
local vp=viewport()
local maxX=math.max(0,vp.X - BTN_W)
local maxY=math.max(0,vp.Y - TOTAL_H)
local nx=tonumber(State.pcHudX)or DEFAULTS.pcHudX
local ny=tonumber(State.pcHudY)or DEFAULTS.pcHudY
local x=math.clamp(math.floor(math.clamp(nx,0,1)*maxX+0.5),0,maxX)
local y=math.clamp(math.floor(math.clamp(ny,0,1)*maxY+0.5),0,maxY)
P.holder.Position=UDim2.fromOffset(x,y)
end
local function beginDrag(input)
if P.dragging then
return
end
if input.UserInputType==Enum.UserInputType.MouseButton1 or input.UserInputType==Enum.UserInputType.Touch then
P.dragging=true
P.dragMoved=false
P.dragInput=input
P.dragStart=input.Position
P.dragStartPos=P.holder.AbsolutePosition+guiInset()
end
end
local function clickable()
return not P.dragMoved and os.clock()>=P.suppressUntil
end
local function setToggle(key,value)
State[key]=value==true
local control=controls[key]
if control and type(control.Set)=="function" then
pcall(control.Set,control,State[key],true)
end
onStateChanged(key)
end
local function makeBtn(name,y,height)
local btn=mk("TextButton",{
Name=name,
BackgroundColor3=UI_BG,
BackgroundTransparency=0.10,
BorderSizePixel=0,
AutoButtonColor=true,
Active=true,
Size=UDim2.fromOffset(BTN_W,height),
Position=UDim2.fromOffset(0,y),
Text="",
ZIndex=2,
},P.holder)
mk("UICorner",{CornerRadius=UDim.new(0,12)},btn)
local stroke=mk("UIStroke",{
Color=UI_STROKE,
Thickness=1,
Transparency=0.86,
ApplyStrokeMode=Enum.ApplyStrokeMode.Border,
},btn)
return btn,stroke
end
local function makeLabel(parent,text)
return mk("TextLabel",{
Name="Label",
BackgroundTransparency=1,
Size=UDim2.new(1,0,1,0),
Font=Enum.Font.GothamSemibold,
Text=text,
TextColor3=UI_TEXT,
TextSize=14,
TextXAlignment=Enum.TextXAlignment.Center,
TextYAlignment=Enum.TextYAlignment.Center,
ZIndex=3,
},parent)
end
local function guiIsEnabled()
if not P.gui then
return false
end
local ok,enabled=pcall(function()
return P.gui.Enabled==true
end)
return ok and enabled==true
end
local function setGuiEnabled(enabled)
if not P.gui then
return
end
pcall(function()
P.gui.Enabled=enabled==true
end)
end
function Lock.startPcButtons()
if P.gui and P.gui.Parent then
return true
end
local ok,err=pcall(function()
P.gui=mk("ScreenGui",{
Name="RoseXiterPcButtons",
ResetOnSpawn=false,
IgnoreGuiInset=true,
DisplayOrder=999998,
ZIndexBehavior=Enum.ZIndexBehavior.Global,
Enabled=false,
},parentUi())
P.holder=mk("Frame",{
Name="Holder",
BackgroundTransparency=1,
Size=UDim2.fromOffset(BTN_W,TOTAL_H),
Position=UDim2.fromOffset(0,0),
Active=false,
},P.gui)
local targetBtn,targetStroke=makeBtn("SelectTarget",0,TARGET_H)
local targetTitle=mk("TextLabel",{
Name="Title",
BackgroundTransparency=1,
Position=UDim2.fromOffset(0,8),
Size=UDim2.new(1,0,0,22),
Font=Enum.Font.GothamSemibold,
Text="SELECT TARGET",
TextColor3=UI_TEXT,
TextSize=15,
TextXAlignment=Enum.TextXAlignment.Center,
TextYAlignment=Enum.TextYAlignment.Center,
ZIndex=3,
},targetBtn)
local targetSub=mk("TextLabel",{
Name="TargetName",
BackgroundTransparency=1,
Position=UDim2.fromOffset(10,31),
Size=UDim2.new(1, -20,0,20),
Font=Enum.Font.GothamMedium,
Text="Tap to pick a target",
TextColor3=UI_DIM,
TextSize=13,
TextXAlignment=Enum.TextXAlignment.Center,
TextYAlignment=Enum.TextYAlignment.Center,
TextTruncate=Enum.TextTruncate.AtEnd,
ZIndex=3,
},targetBtn)
local lockBtn,lockStroke=makeBtn("AimLock",TARGET_H+BTN_GAP,BTN_H)
local lockLabel=makeLabel(lockBtn,"AIM LOCK: OFF")
local followBtn,followStroke=makeBtn("Follow",TARGET_H+BTN_GAP+BTN_H+BTN_GAP,BTN_H)
local followLabel=makeLabel(followBtn,"FOLLOW: OFF")
local elevBtn,elevStroke=makeBtn("Elevate",TARGET_H+BTN_GAP+(BTN_H+BTN_GAP)*2,BTN_H)
local elevLabel=makeLabel(elevBtn,"ELEVATE: OFF")
local soruBtn,soruStroke=makeBtn("Soru",TARGET_H+BTN_GAP+(BTN_H+BTN_GAP)*3,BTN_H)
local soruLabel=makeLabel(soruBtn,"SORU")
local jumpBtn,jumpStroke=makeBtn("Jump",TARGET_H+BTN_GAP+(BTN_H+BTN_GAP)*4,BTN_H)
local jumpLabel=makeLabel(jumpBtn,"JUMP")
jumpBtn.Visible=false
local superBtn,superStroke=makeBtn("SuperJump",TARGET_H+BTN_GAP+(BTN_H+BTN_GAP)*5,BTN_H)
local superLabel=makeLabel(superBtn,"SUPER JUMP")
superBtn.Visible=false
pcall(function()
local theme=Library.Theme
if theme then
targetTitle.FontFace=theme.Font
targetSub.FontFace=theme.FontRegular
lockLabel.FontFace=theme.Font
followLabel.FontFace=theme.Font
elevLabel.FontFace=theme.Font
soruLabel.FontFace=theme.Font
jumpLabel.FontFace=theme.Font
superLabel.FontFace=theme.Font
end
end)
P.targetBtn=targetBtn
P.targetSub=targetSub
P.targetStroke=targetStroke
P.lockBtn=lockBtn
P.lockStroke=lockStroke
P.lockLabel=lockLabel
P.followBtn=followBtn
P.followStroke=followStroke
P.followLabel=followLabel
P.elevBtn=elevBtn
P.elevStroke=elevStroke
P.elevLabel=elevLabel
P.soruBtn=soruBtn
P.soruStroke=soruStroke
P.soruLabel=soruLabel
P.jumpBtn=jumpBtn
P.jumpStroke=jumpStroke
P.jumpLabel=jumpLabel
P.superBtn=superBtn
P.superStroke=superStroke
P.superLabel=superLabel
targetBtn.InputBegan:Connect(beginDrag)
lockBtn.InputBegan:Connect(beginDrag)
followBtn.InputBegan:Connect(beginDrag)
elevBtn.InputBegan:Connect(beginDrag)
soruBtn.InputBegan:Connect(beginDrag)
jumpBtn.InputBegan:Connect(beginDrag)
superBtn.InputBegan:Connect(beginDrag)
targetBtn.Activated:Connect(function()
if not clickable()then
return
end
Lock.selectNextTarget()
Lock.refreshPcButtons()
end)
lockBtn.Activated:Connect(function()
if not clickable()then
return
end
Macro.toggleAim()
Lock.refreshPcButtons()
end)
followBtn.Activated:Connect(function()
if not clickable()then
return
end
setToggle("followEnabled",not State.followEnabled)
Lock.refreshPcButtons()
end)
elevBtn.Activated:Connect(function()
if not clickable()then
return
end
setToggle("elevEnabled",not State.elevEnabled)
Lock.refreshPcButtons()
end)
soruBtn.Activated:Connect(function()
if not clickable()then
return
end
if Lock.FlashStep and type(Lock.FlashStep.pressButton)=="function" then
pcall(Lock.FlashStep.pressButton)
end
end)
jumpBtn.Activated:Connect(function()
if not clickable()then
return
end
if Speed and type(Speed.jumpHigh)=="function" then
pcall(Speed.jumpHigh)
end
end)
superBtn.Activated:Connect(function()
if not clickable()then
return
end
if Speed and type(Speed.superJump)=="function" then
pcall(Speed.superJump)
end
end)
P.changedConn=UserInputService.InputChanged:Connect(function(input)
if not P.dragging or not P.holder or not P.dragInput then
return
end
local t=input.UserInputType
if t==Enum.UserInputType.Touch then
if input~=P.dragInput then
return
end
elseif t~=Enum.UserInputType.MouseMovement or P.dragInput.UserInputType~=Enum.UserInputType.MouseButton1 then
return
end
local delta=input.Position - P.dragStart
if not P.dragMoved and delta.Magnitude>=8 then
P.dragMoved=true
end
if P.dragMoved then
local vp=viewport()
local x=math.clamp(P.dragStartPos.X+delta.X,0,math.max(0,vp.X - BTN_W))
local y=math.clamp(P.dragStartPos.Y+delta.Y,0,math.max(0,vp.Y - TOTAL_H))
P.holder.Position=UDim2.fromOffset(math.floor(x+0.5),math.floor(y+0.5))
end
end)
P.endConn=UserInputService.InputEnded:Connect(function(input)
if not P.dragging or not P.holder then
return
end
local t=input.UserInputType
if t==Enum.UserInputType.Touch then
if input~=P.dragInput then
return
end
elseif t~=Enum.UserInputType.MouseButton1 then
return
end
P.dragging=false
P.dragInput=nil
if P.dragMoved then
P.dragMoved=false
P.suppressUntil=os.clock()+0.25
local vp=viewport()
local maxX=math.max(1,vp.X - BTN_W)
local maxY=math.max(1,vp.Y - TOTAL_H)
local sp=P.holder.AbsolutePosition+guiInset()
local px=math.clamp(sp.X,0,math.max(0,vp.X - BTN_W))
local py=math.clamp(sp.Y,0,math.max(0,vp.Y - TOTAL_H))
State.pcHudX=math.clamp(px/maxX,0,1)
State.pcHudY=math.clamp(py/maxY,0,1)
markDirty()
end
end)
end)
if not ok then
P.error=tostring(err)
return false
end
P.error=nil
return true
end
function Lock.stopPcButtons()
if P.changedConn then
pcall(function()
P.changedConn:Disconnect()
end)
P.changedConn=nil
end
if P.endConn then
pcall(function()
P.endConn:Disconnect()
end)
P.endConn=nil
end
if P.gui then
pcall(function()
P.gui:Destroy()
end)
end
P.gui=nil
P.holder=nil
P.targetBtn=nil
P.targetSub=nil
P.targetStroke=nil
P.lockBtn=nil
P.lockStroke=nil
P.lockLabel=nil
P.followBtn=nil
P.followStroke=nil
P.followLabel=nil
P.elevBtn=nil
P.elevStroke=nil
P.elevLabel=nil
P.soruBtn=nil
P.soruStroke=nil
P.soruLabel=nil
P.jumpBtn=nil
P.jumpStroke=nil
P.jumpLabel=nil
P.lastJumpVisible=nil
P.superBtn=nil
P.superStroke=nil
P.superLabel=nil
P.lastSuperVisible=nil
P.lastAimBtnVisible=nil
P.dragging=false
P.dragMoved=false
P.dragInput=nil
P.dragStart=nil
P.dragStartPos=nil
P.lastAccent=nil
P.lastSub=nil
P.lastTargeted=nil
P.lastLockOn=nil
P.lastLockText=nil
P.lastFollowOn=nil
P.lastFollowText=nil
P.lastElevOn=nil
P.lastElevText=nil
P.lastPosX=nil
P.lastPosY=nil
end
function Lock.refreshPcButtons(applyPosition)
if not P.gui or not P.holder then
return
end
local show=State.pcButtons==true and State.legitMode~=true and not Targeting.isMobileMode()and not menuIsOpen()
if not show then
if guiIsEnabled()then
setGuiEnabled(false)
end
return
end
if not guiIsEnabled()then
setGuiEnabled(true)
end
if Lock.isFree()then
for _,b in ipairs({P.followBtn,P.elevBtn,P.superBtn})do
if b then
b.Visible=false
end
end
end
local stateX=tonumber(State.pcHudX)or DEFAULTS.pcHudX
local stateY=tonumber(State.pcHudY)or DEFAULTS.pcHudY
if applyPosition or P.lastPosX~=stateX or P.lastPosY~=stateY then
P.lastPosX=stateX
P.lastPosY=stateY
applyPos()
end
local aimBtnVisible=State.aimFloatingBtn~=false
if aimBtnVisible~=P.lastAimBtnVisible and P.lockBtn then
P.lastAimBtnVisible=aimBtnVisible
P.lockBtn.Visible=aimBtnVisible
end
local jumpVisible=State.jumpPowerEnabled==true
if jumpVisible~=P.lastJumpVisible and P.jumpBtn then
P.lastJumpVisible=jumpVisible
P.jumpBtn.Visible=jumpVisible
end
local superVisible=State.superJump==true
if superVisible~=P.lastSuperVisible and P.superBtn then
P.lastSuperVisible=superVisible
P.superBtn.Visible=superVisible
end
local accent=ACCENTS[State.lockAccent]or ACCENTS.White
local accentChanged=accent~=P.lastAccent
if accentChanged then
P.lastAccent=accent
P.targetStroke.Color=accent
P.lockStroke.Color=accent
if P.followStroke then
P.followStroke.Color=accent
end
if P.elevStroke then
P.elevStroke.Color=accent
end
if P.soruBtn then
P.soruStroke.Color=accent
end
if P.jumpBtn then
P.jumpStroke.Color=accent
end
if P.superBtn then
P.superStroke.Color=accent
end
end
local entry=Lock.getSelectedEntry()
local hasTarget=entry~=nil
local selName=entry and(entry.displayName or(entry.player and entry.player.DisplayName)or entry.name)or nil
local sub
if State.aimEnabled~=true then
sub="Enable aim lock first"
elseif hasTarget and selName then
sub="Target: " .. tostring(selName)
elseif State.aimMode=="Silent Aim" then
sub="Tap to pick a target"
else
sub="Tap to pick next target"
end
if sub~=P.lastSub then
P.lastSub=sub
P.targetSub.Text=sub
end
if hasTarget~=P.lastTargeted then
P.lastTargeted=hasTarget
P.targetStroke.Transparency=hasTarget and 0.12 or 0.86
P.targetStroke.Thickness=hasTarget and 1.5 or 1
end
local lockOn=State.aimEnabled==true
local lockText=lockOn and "AIM LOCK: ON" or "AIM LOCK: OFF"
if lockText~=P.lastLockText then
P.lastLockText=lockText
P.lockLabel.Text=lockText
end
if lockOn~=P.lastLockOn or accentChanged then
P.lastLockOn=lockOn
P.lockBtn.BackgroundColor3=lockOn and accent or UI_BG
P.lockBtn.BackgroundTransparency=lockOn and 0.08 or 0.10
P.lockLabel.TextColor3=lockOn and UI_BG or UI_TEXT
end
local followOn=State.followEnabled==true
local followText=followOn and "FOLLOW: ON" or "FOLLOW: OFF"
if followText~=P.lastFollowText then
P.lastFollowText=followText
P.followLabel.Text=followText
end
if followOn~=P.lastFollowOn or accentChanged then
P.lastFollowOn=followOn
P.followBtn.BackgroundColor3=followOn and accent or UI_BG
P.followBtn.BackgroundTransparency=followOn and 0.08 or 0.10
P.followLabel.TextColor3=followOn and UI_BG or UI_TEXT
end
local elevOn=State.elevEnabled==true
local elevText=elevOn and "ELEVATE: ON" or "ELEVATE: OFF"
if elevText~=P.lastElevText then
P.lastElevText=elevText
P.elevLabel.Text=elevText
end
if elevOn~=P.lastElevOn or accentChanged then
P.lastElevOn=elevOn
P.elevBtn.BackgroundColor3=elevOn and accent or UI_BG
P.elevBtn.BackgroundTransparency=elevOn and 0.08 or 0.10
P.elevLabel.TextColor3=elevOn and UI_BG or UI_TEXT
end
end
do
local ok,err=pcall(Lock.startPcButtons)
if not ok then
Lock._bootFail("startPcButtons",err)
end
ok,err=pcall(Lock.refreshPcButtons,true)
if not ok then
Lock._bootFail("refreshPcButtons",err)
end
end
end
do
local ok,err=pcall(syncControls)
if not ok then
Lock._bootFail("syncControls",err)
end
end
if Lock.UiPerf and type(Lock.UiPerf.install)=="function" then
pcall(Lock.UiPerf.install,Window~=nil and Window:IsOpen()==true)
end
do
local ok,err=pcall(Lock.Fps.sync)
if not ok then
Lock._bootFail("Lock.Fps.sync",err)
end
end
Cooldowns.onMoved=function(x,y)
State.cdHudX=x
State.cdHudY=y
markDirty()
end
do
local ok,err=pcall(Cooldowns.start)
if not ok then
Lock._bootFail("Cooldowns.start",err)
end
end
do
local ok,err=pcall(Speed.startJumps)
if not ok then
Lock._bootFail("Speed.startJumps",err)
end
end
if Lock.KenTrick and type(Lock.KenTrick.start)=="function" then
pcall(Lock.KenTrick.start)
end
if Lock.InvisibleKen and type(Lock.InvisibleKen.sync)=="function" then
pcall(Lock.InvisibleKen.sync)
end
if Lock.overlay and type(Lock.overlay.start)=="function" then
pcall(Lock.overlay.setHudVisible,State.statsHud~=false)
pcall(Lock.overlay.setHudPosition,State.statsX,State.statsY)
local okO,errO=pcall(Lock.overlay.start)
if not okO then
Lock._bootFail("overlay.start",errO)
end
local touchHardware=false
pcall(function()
touchHardware=Targeting.isTouchHardware()
end)
local okP,errP=pcall(Lock.overlay.showPlatformChooser,touchHardware and "Mobile" or "PC",function(choice)
pcall(function()
State.platform=choice
State.platformChosen=true
if controls.platform then
controls.platform:Set(choice,true)
end
Lock.setMobileLock(false)
if type(Lock.refreshMobileControls)=="function" then
Lock.refreshMobileControls(true)
end
if type(Lock.refreshPcButtons)=="function" then
Lock.refreshPcButtons(true)
end
markDirty()
end)
end)
if not okP then
Lock._bootFail("showPlatformChooser",errP)
end
end
local lastMacroListKey=nil
local lastMacroText=""
local lastBindText=""
local function refreshMacroList()
local list=Macro.refreshBinds()
local key=table.concat(list,"\0")
if key==lastMacroListKey then
return
end
lastMacroListKey=key
local keep=Macro.selected
macroDropdown:SetOptions(list)
local chosen=nil
if keep~="" and keep~=nil then
for _,name in ipairs(list)do
if name==keep then
chosen=name
break
end
end
end
chosen=chosen or list[1]
macroDropdown:Set(chosen,true)
Macro.selected=chosen or ""
end
Macro.onChanged=refreshMacroList
do
local ok,err=pcall(refreshMacroList)
if not ok then
Lock._bootFail("refreshMacroList",err)
end
end
local function refreshMacroLabel()
local text=Macro.status
if Macro.recording then
text=string.format("Recording… %d events - F6 to stop",#Macro.events)
end
if text~=lastMacroText then
if pcall(macroStatusLabel.Set,macroStatusLabel,text)then
lastMacroText=text
end
end
end
local function refreshBindLabel()
local text
if Macro.capturing then
text="Press any key or mouse button… (Esc cancels)"
elseif Macro.selected=="" then
text="Bind: - (save a macro first)"
else
local bind=Macro.bindByMacro[Macro.selected]
text="Bind: " ..(bind and bind.label or "none")
end
if text~=lastBindText then
if pcall(macroBindLabel.Set,macroBindLabel,text)then
lastBindText=text
end
end
local targetLabel=Macro.targetBindLabel
if targetLabel then
local targetText
if Macro.targetBindCapturing then
targetText="Target select bind: press any key… (Esc cancels)"
else
local bind=Macro.bindFromId(State.targetSelectBind)
targetText="Target select bind: " ..(bind and bind.label or "none")
end
if targetText~=Macro.targetBindLast then
if pcall(targetLabel.Set,targetLabel,targetText)then
Macro.targetBindLast=targetText
end
end
end
end
local targetConn
local lastTargetText=""
local lastLockText=""
local function refreshLockLabel()
local text
local mobile=Targeting.isMobileMode()
if lockState.active and lockState.entry then
text=string.format("Locked - %s - %s",lockState.entry.displayName,State.aimMode)
elseif State.aimEnabled then
local reason=lockState.reason
if reason=="rmb pick" then
if mobile then
text="Silent Aim - tap CHANGE TARGET to pick"
elseif State.aimActivation=="Always" then
text="Silent Aim - waiting (no one in FOV)"
elseif type(State.targetSelectBind)=="string" and State.targetSelectBind~="" then
text="Silent Aim - waiting (press your select-target key)"
else
text="Silent Aim - set a target select bind"
end
elseif reason=="target off" then
text=mobile and "Silent Aim - target off (tap CHANGE TARGET)" or "Silent Aim - target off (press select-target key)"
elseif reason=="no target in FOV" then
text="Silent Aim - waiting (no one in FOV)"
elseif reason=="move blacklisted" then
text=string.format("%s - paused (blacklisted move)",State.aimMode)
elseif reason=="target unavailable" then
text=string.format("%s - waiting (target respawning)",State.aimMode)
elseif reason=="hold RMB" then
text=mobile and string.format("%s - tap LOCK to aim",State.aimMode)or string.format("%s - waiting (hold RMB)",State.aimMode)
elseif reason and reason~="off" then
text=string.format("%s - waiting (%s)",State.aimMode,reason)
else
text=string.format("%s - waiting",State.aimMode)
end
else
text="Idle"
end
if text~=lastLockText then
if pcall(lockStatusLabel.Set,lockStatusLabel,text)then
lastLockText=text
end
end
end
local function refreshTargetLabel(entry)
local text
if entry then
local hpPct=0
if entry.maxHealth and entry.maxHealth>0 then
hpPct=math.clamp(math.floor(entry.health/entry.maxHealth*100+0.5),0,100)
end
local dist=entry.root and(entry.root.Position - currentOrigin()).Magnitude or entry.distance or 0
local lvl=entry.level or(entry.player and playerLevel(entry.player))
if lvl then
text=string.format("%s - Lv %d - %dm - %d%% HP",entry.displayName,lvl,math.floor(dist+0.5),hpPct)
else
text=string.format("%s - %dm - %d%% HP",entry.displayName,math.floor(dist+0.5),hpPct)
end
local factionName=entry.faction or(entry.player and playerFaction(entry.player))or "Neutral"
local bounty,bountyLabel=entry.bounty,entry.bountyLabel
if bounty==nil and entry.player then
bounty,bountyLabel=playerBounty(entry.player)
end
text=text .. " - " .. factionName
if bounty~=nil then
local amount=formatCompact(bounty)
if bountyLabel=="Bounty" then
amount="Bounty " .. amount
elseif bountyLabel=="Honor" then
amount="Honor " .. amount
end
text=text .. " - " .. amount
end
else
text="No target"
end
if text~=lastTargetText then
if pcall(lockTargetLabel.Set,lockTargetLabel,text)then
lastTargetText=text
end
end
end
local uiRefreshAccum=0
targetConn=RunService.Heartbeat:Connect(function(dt)
local pf=Lock.perf
if Lock.instanceMarker and Lock.instanceMarker.Value~=Lock.instanceToken then
Lock._superseded=true
if cleanup then
pcall(cleanup)
end
return
end
if dt and dt>0.5 then
pf.hitches=(pf.hitches or 0)+1
pf.lastHitch=dt
if not pf.maxFrame or dt>pf.maxFrame then
pf.maxFrame=dt
end
end
local t0=os.clock()
local okHB,errHB=pcall(Speed.update,dt)
if not okHB then
Lock.hbError="Speed.update: " .. tostring(errHB)
end
local t1=os.clock()
okHB,errHB=pcall(Combat.update,dt)
if not okHB then
Lock.hbError="Combat.update: " .. tostring(errHB)
end
okHB,errHB=pcall(Combat.updateTimer,dt)
if not okHB then
Lock.hbError="Combat.updateTimer: " .. tostring(errHB)
end
local freeTier=Lock.isFree()
if not freeTier and Lock.Smart and type(Lock.Smart.tick)=="function" then
pcall(Lock.Smart.tick)
end
if Lock.Loadout then
okHB,errHB=pcall(Lock.Loadout.updateAuto,dt)
if not okHB then
Lock.hbError="Loadout.updateAuto: " .. tostring(errHB)
end
okHB,errHB=pcall(Lock.Loadout.updateTravel,dt)
if not okHB then
Lock.hbError="Loadout.updateTravel: " .. tostring(errHB)
end
end
if not freeTier and Lock.RaceV4 and type(Lock.RaceV4.update)=="function" then
pcall(Lock.RaceV4.update,dt)
end
if Lock.TerrainWalk and type(Lock.TerrainWalk.update)=="function" then
local okTW,errTW=pcall(Lock.TerrainWalk.update,dt)
if not okTW then
Lock.TerrainWalk.err=tostring(errTW)
end
end
if not freeTier and Lock.KenTrick and type(Lock.KenTrick.update)=="function" then
pcall(Lock.KenTrick.update,dt)
end
if Lock.InvisibleKen and type(Lock.InvisibleKen.update)=="function" then
pcall(Lock.InvisibleKen.update)
end
if Lock.Fps and type(Lock.Fps.processQueue)=="function" then
pcall(Lock.Fps.processQueue)
end
local t2=os.clock()
pcall(macroSideButtonTick)
pcall(ESP.pruneCaches,t2)
uiRefreshAccum=uiRefreshAccum+dt
if uiRefreshAccum>=0.2 then
uiRefreshAccum=0
local okUI,errUI=pcall(function()
if State.aimEnabled then
currentTarget=Targeting.resolve()
else
currentTarget=nil
end
if type(Lock.refreshMobileControls)=="function" then
pcall(Lock.refreshMobileControls)
end
if type(Lock.refreshPcButtons)=="function" then
pcall(Lock.refreshPcButtons)
end
if Lock.UiPerf and type(Lock.UiPerf.tick)=="function" then
pcall(Lock.UiPerf.tick)
end
if Lock.KenTrick and type(Lock.KenTrick.refreshLabel)=="function" then
if State.kenTrick==true and not Lock.KenTrick.started then
pcall(Lock.KenTrick.start)
end
end
if menuIsOpen()then
refreshTargetLabel(lockState.entry or currentTarget)
refreshLockLabel()
refreshMacroLabel()
refreshBindLabel()
Speed.refreshLabel()
Combat.refreshLabel()
Lock.Fps.refreshLabel()
Lock.Loadout.refreshLabel()
if Lock.Follow and type(Lock.Follow.refreshLabel)=="function" then
pcall(Lock.Follow.refreshLabel)
end
if Lock.Elevation and type(Lock.Elevation.refreshLabel)=="function" then
pcall(Lock.Elevation.refreshLabel)
end
if Lock.Smart and type(Lock.Smart.refreshLabel)=="function" then
pcall(Lock.Smart.refreshLabel)
end
if Lock.RaceV4 and type(Lock.RaceV4.refreshLabel)=="function" then
pcall(Lock.RaceV4.refreshLabel)
end
if Lock.MoveFilter and type(Lock.MoveFilter.refreshUi)=="function" then
pcall(Lock.MoveFilter.refreshUi)
end
if Lock.KenTrick and type(Lock.KenTrick.refreshLabel)=="function" then
pcall(Lock.KenTrick.refreshLabel)
end
if type(Lock.applyMenuScale)=="function" then
pcall(Lock.applyMenuScale)
end
end
end)
if not okUI then
Lock.hbError="uiRefresh: " .. tostring(errUI)
end
end
local t3=os.clock()
pf.hbMs=pf.hbMs*0.95+(t3 - t0)*50
pf.speedMs=pf.speedMs*0.95+(t1 - t0)*50
pf.combatMs=pf.combatMs*0.95+(t2 - t1)*50
pf.uiMs=pf.uiMs*0.95+(t3 - t2)*50
if t2>=(pf.memNext or 0)then
pf.memNext=t2+5
local okMem,memKb=pcall(gcinfo)
if okMem and type(memKb)=="number" then
pf.memKb=memKb
end
local n=0
for _ in pairs(espStates)do
n=n+1
end
pf.espStates=n
if Lock.writeDiag then
pcall(Lock.writeDiag)
end
end
end)
local espErrors=0
local espLastError=nil
local espDrawingUsed=false
local function hideDrawingVisuals()
local cache=ESP._drawCache
local function hideObj(obj)
if not obj then
return
end
pcall(function()
if obj.Visible then
obj.Visible=false
end
end)
local c=cache and cache[obj]
if c then
c.v=false
end
end
hideObj(fovCircleDraw)
if ESP._fovCache then
ESP._fovCache.visible=false
end
hideObj(lockRingDraw)
hideObj(lockDotDraw)
hideObj(lockEdgeDotDraw)
hideObj(lockEdgeRingDraw)
hideObj(lockTrackerDraw)
for i=1,#lockTickLines do
hideObj(lockTickLines[i])
end
for i=1,#lockHighlightLines do
hideObj(lockHighlightLines[i])
end
if lockFx then
hideObj(lockFx.arrowA)
hideObj(lockFx.arrowB)
hideObj(lockFx.pulse)
hideObj(lockFx.pulse2)
end
end
ESP.hideDrawingVisuals=hideDrawingVisuals
local function renderFrame(dt)
frameId=frameId+1
local pf=Lock.perf
local t0=os.clock()
pcall(Speed.dashFrame,dt)
if State.infiniteSoru==true and Lock.FlashStep and type(Lock.FlashStep.infiniteSoruTick)=="function" then
local remaining=0
pcall(function() remaining=Cooldowns.getFlashRemaining() end)
pcall(Lock.FlashStep.infiniteSoruTick,remaining)
end
local okLock,lockErr=pcall(updateLock,dt)
if okLock then
lockFrameErrors=0
else
lockFrameErrors=lockFrameErrors+1
lockLastError=tostring(lockErr)
lockState.active=false
end
local okMove,moveErr=pcall(Lock.updateMovement,dt)
if not okMove then
Lock.moveError=tostring(moveErr)
else
Lock.moveError=nil
end
local t1=os.clock()
local okEsp,espErr
local usedGui=ESP.useGuiRenderer()
if State.legitMode==true then
if espDrawingUsed or next(espStates)~=nil then
espDrawingUsed=false
pcall(clearAllEsp)
end
pcall(hideDrawingVisuals)
if ESP.gui and ESP.gui.shownAny then
pcall(ESP.hideGui)
end
okEsp,espErr=true,nil
elseif usedGui then
if espDrawingUsed or next(espStates)~=nil then
espDrawingUsed=false
pcall(clearAllEsp)
pcall(hideDrawingVisuals)
end
okEsp,espErr=pcall(ESP.renderGui,dt)
else
espDrawingUsed=true
if ESP.gui and ESP.gui.shownAny then
pcall(ESP.hideGui)
end
okEsp,espErr=pcall(renderEsp,dt)
end
if okEsp then
espErrors=0
ESP._errorNotified=nil
else
espErrors=espErrors+1
espLastError=tostring(espErr)
if espErrors==1 or espErrors==60 then
if usedGui then
pcall(ESP.hideGui)
else
pcall(clearAllEsp)
pcall(hideDrawingVisuals)
if Targeting.isTouchHardware()or Targeting.isMobileMode()then
ESP._forceFallback=true
end
end
if ESP._errorNotified~=espLastError and not Lock.legitActive()then
ESP._errorNotified=espLastError
pcall(function()
Library:Notify({Title="ESP error (" ..(usedGui and "GUI" or "Drawing").. ")",Text=tostring(espLastError),Type="error",Duration=8})
end)
end
end
end
local t2=os.clock()
pf.frames=pf.frames+1
pf.lockMs=pf.lockMs*0.95+(t1 - t0)*50
pf.espMs=pf.espMs*0.95+(t2 - t1)*50
local fdt=dt or(1/60)
if fdt>0 and fdt<5 then
pf.frameMs=(pf.frameMs or fdt)*0.92+fdt*0.08
local accum=(pf.fpsAccum or 0)+fdt
local count=(pf.fpsCount or 0)+1
if accum>=0.5 then
local fps=count/accum
pf.fps=fps
pf.fpsAccum=0
pf.fpsCount=0
if State.perfAdaptive~=false then
local slow=0
if fps<24 then
slow=0.075
elseif fps<36 then
slow=0.05
elseif fps<50 then
slow=0.033
end
ESP._slowInterval=slow
else
ESP._slowInterval=0
end
local updates=pf.espUpdates or 0
pf.espHz=(updates - (pf.espPrevUpdates or 0))/accum
pf.espPrevUpdates=updates
else
pf.fpsAccum=accum
pf.fpsCount=count
end
if fdt>0.3 then
ESP._skip=2
end
end
if lockFrameErrors>=30 and espErrors>=30 then
pcall(function()
RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
end)
end
end
do
local ok,err=pcall(function()
pcall(function()
RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
end)
RunService:BindToRenderStep(RENDER_STEP_NAME,Enum.RenderPriority.Camera.Value+2,renderFrame)
end)
if not ok then
lockLastError=tostring(err)
end
end
ESP.getStates=function()
return espStates
end
ESP.getFovCircle=function()
return fovCircleDraw
end
ESP.clear=clearAllEsp
ESP.lastError=function()
return espLastError
end
ESP.getLockDraws=function()
return{
ring=lockRingDraw,
dot=lockDotDraw,
edgeDot=lockEdgeDotDraw,
edgeRing=lockEdgeRingDraw,
tracker=lockTrackerDraw,
brackets=lockHighlightLines,
ticks=lockTickLines,
fx=lockFx,
}
end
function Lock.applyLegit()
local legit=State.legitMode==true
if legit and menuIsOpen()then
pcall(Lock.overlay.toggleMenu,false)
end
pcall(ESP.clear)
pcall(ESP.hideDrawingVisuals)
pcall(ESP.hideGui)
pcall(Lock.overlay.applyLegit)
pcall(Lock.refreshMobileControls,true)
pcall(Lock.refreshPcButtons,true)
pcall(Cooldowns.setVisible,State.cooldownHud==true)
pcall(Combat.syncTimerVisible)
end
do
local ok,err=pcall(Lock.installMouseHook)
if not ok then
Lock._bootFail("installMouseHook",err)
end
end
local menuConn=UserInputService.InputBegan:Connect(function(input)
if input.KeyCode~=MENU_KEY then
return
end
local ok,focused=pcall(function()
return UserInputService:GetFocusedTextBox()
end)
if ok and focused~=nil then
return
end
Lock.overlay.toggleMenu()
end)
api={
State=State,
Controls=controls,
Targeting=Targeting,
ESP=ESP,
Lock=Lock,
Smart=Lock.Smart,
MoveFilter=Lock.MoveFilter,
FlashStep=Lock.FlashStep,
KenTrick=Lock.KenTrick,
InvisibleKen=Lock.InvisibleKen,
RaceV4=Lock.RaceV4,
Speed=Speed,
Combat=Combat,
TerrainWalk=Lock.TerrainWalk,
Loadout=Lock.Loadout,
Fps=Lock.Fps,
UiPerf=Lock.UiPerf,
Cooldowns=Cooldowns,
Perf=Lock.perf,
Macro=Macro,
tabs={
home=homeTab,
updates=updatesTab,
aimbot=Combat.tab,
extras=Combat.tab,
loadout=Combat.loadoutTab,
speed=Speed.tab,
esp=espTab,
espStyle=espStyleTab,
macro=macroTab,
settings=settingsPage,
fps=Lock.Fps.tab,
hubPerf=Lock.Fps.hubTab,
},
snapshot=snapshot,
save=saveNow,
loadSettings=function()
local data=readJson(SETTINGS_PATH)
if not data then
return false
end
applyData(data)
return true
end,
saveProfile=saveProfile,
loadProfile=loadProfile,
deleteProfile=deleteProfile,
resetDefaults=resetDefaults,
toggleMenu=function(value)
Lock.overlay.toggleMenu(value)
end,
minimize=function()
Window:Close()
end,
restore=function()
Window:Open()
end,
isMinimized=function()
return not Library:IsOpen()
end,
isOpen=function()
return Library:IsOpen()
end,
showUnloadConfirm=function()
Lock.overlay.confirmUnload()
end,
showPlatformChooser=function(recommended,onChosen)
Lock.overlay.showPlatformChooser(recommended,onChosen)
end,
window=Window,
overlay=Lock.overlay,
}
api.diag=function()
local env=(getgenv and getgenv())or _G
local function has(name)
local ok,v=pcall(function()
return env[name]
end)
return ok and v~=nil
end
local caps={}
for _,name in ipairs({
"filtergc","getgc","hookfunction","getconnections","setreadonly","getrawmetatable",
"gethui","getcustomasset","setfpscap","mousemoverel","Drawing","getrenderproperty",
"writefile","readfile","isfile","makefolder","base64","setclipboard",
})do
caps[name]=has(name)
end
local executor="?"
pcall(function()
executor=tostring(identifyexecutor())
end)
local platform="?"
pcall(function()
platform=tostring(UserInputService:GetPlatform())
end)
return{
version="1.93",
tier=Lock.tier,
executor=executor,
platform=platform,
touchHardware=Targeting.isTouchHardware(),
deviceProfile=State.platform,
useGuiRenderer=ESP.useGuiRenderer(),
mousePatched=Lock.isGameMousePatched and Lock.isGameMousePatched()or false,
mousePatchMode=Lock._mousePatchMode or "mt",
capabilities=caps,
bootErrors=Lock.bootErrors,
hbError=Lock.hbError,
lockError=Lock.lastError and Lock.lastError()or nil,
espError=ESP.lastError and ESP.lastError()or nil,
moveError=Lock.moveError,
flashStep=Lock.FlashStep.getState and Lock.FlashStep.getState()or nil,
uiPerf=Lock.UiPerf.getState and Lock.UiPerf.getState()or nil,
buddyBuff=Lock.BuddyBuff and Lock.BuddyBuff.getState and Lock.BuddyBuff.getState()or nil,
}
end
Lock.writeDiag=function()
local env=(getgenv and getgenv())or _G
local function has(name)
local ok,v=pcall(function()
return env[name]
end)
if ok and v~=nil then
return true
end
local okG,vg=pcall(rawget,_G,name)
return okG and vg~=nil
end
local lines={}
local function add(k,v)
lines[#lines+1]=tostring(k).. "=" .. tostring(v)
end
add("version","1.93")
add("tier",Lock.tier)
pcall(function()
add("executor",identifyexecutor())
end)
pcall(function()
add("platform",UserInputService:GetPlatform())
end)
add("profile",State.platform)
add("touch",Targeting.isTouchHardware())
add("useGui",ESP.useGuiRenderer())
add("mousePatched",(Lock.isGameMousePatched and Lock.isGameMousePatched()or false)and(Lock._mousePatchMode or "mt")or "false")
add("lockError",Lock.lastError and Lock.lastError()or "nil")
add("espError",ESP.lastError and ESP.lastError()or "nil")
add("moveError",tostring(Lock.moveError))
add("hbError",tostring(Lock.hbError))
add("bootErrors",#Lock.bootErrors>0 and("[" .. table.concat(Lock.bootErrors," | ").. "]")or "0")
local fs=Lock.FlashStep and Lock.FlashStep.getState and Lock.FlashStep.getState()or nil
if fs then
add(
"flashStep",
"hooked=" .. tostring(fs.hooked).. " installed=" .. tostring(fs.installed).. " proxy=" .. tostring(fs.proxy).. " finder=" .. tostring(fs.finder)
.. " casts=" .. tostring(fs.casts).. "/" .. tostring(fs.redirects).. "/" .. tostring(fs.skipped).. " lastTarget=" .. tostring(fs.lastTarget)
.. " used=" .. tostring(fs.finderUsed).. " up=" .. tostring(fs.upMode)
.. " handle=" .. tostring(fs.handleKnown).. "(" .. tostring(fs.handleSource).. ") proxied=" .. tostring(fs.proxiedCount)
.. " reads=" .. tostring(fs.proxyReads or 0).. " proxyOk=" .. tostring(fs.proxyVerified)
.. " cand=" .. tostring(fs.candidates).. " src=" .. tostring((tostring(fs.srcSample or "nil"):gsub("%s+","_")):sub(1,70))
.. " btn=" .. tostring(fs.buttonCasts).. " btnErr=" .. tostring(fs.buttonErr)
.. " gateRaised=" .. tostring(fs.rangeRaisedTo).. " gateOk=" .. tostring(fs.gateOk).. " gateUsed=" .. tostring(fs.gateUsed)
.. " combo=" .. tostring(fs.combos).. "/" .. tostring(fs.comboMethod).. "/" .. tostring(fs.comboErr).. "/" .. tostring(fs.comboSkip)
.. " comboBusy=" .. tostring(fs.comboBusy).. " comboSource=" .. tostring(fs.comboSource)
.. " comboKind=" .. tostring(State.flashStepComboKind).. " comboTarget=" .. tostring(fs.comboTarget)
.. " infiniteSoru=" .. tostring(fs.infiniteSoru).. "/" .. tostring(fs.infiniteSoruAttempts).. "/" .. tostring(fs.infiniteSoruStatus)
.. " hitErr=" .. tostring(fs.hitErr).. " err=" .. tostring(fs.lastError)
)
end
local ik=Lock.InvisibleKen and Lock.InvisibleKen.getState and Lock.InvisibleKen.getState()or nil
if ik then
add(
"ken",
"invisible=" .. tostring(ik.enabled).. " applied=" .. tostring(ik.applied).. " ringPatch=" .. tostring(ik.ringPatched)
.. " ringsRemoved=" .. tostring(ik.ringsRemoved).. " err=" .. tostring(ik.lastError)
)
end
add("target","players=" .. tostring(State.aimTargetPlayers~=false).. " npcs=" .. tostring(State.aimTargetNpcs==true))
local bb=Lock.BuddyBuff and Lock.BuddyBuff.getState and Lock.BuddyBuff.getState()or nil
if bb then
add(
"buddy",
"enabled=" .. tostring(bb.enabled).. " installed=" .. tostring(bb.installed).. " casts=" .. tostring(bb.casts)
.. " aims=" .. tostring(bb.aims).. " last=" .. tostring(bb.lastTarget).. "/" .. tostring(bb.lastMode)
.. " dist=" .. tostring(bb.lastDist).. " hb=" .. tostring(bb.hitboxEnabled).. "/" .. tostring(bb.hitboxSize)
.. " err=" .. tostring(bb.lastError)
)
add(
"spikey",
"enabled=" .. tostring(bb.spikeyEnabled).. " installed=" .. tostring(bb.spikeyInstalled).. " casts=" .. tostring(bb.spikeyCasts)
.. " aims=" .. tostring(bb.spikeyAims).. " multi=" .. tostring(bb.spikeyMultiHits).. " hbSize=" .. tostring(bb.spikeyAppliedSize)
.. " last=" .. tostring(bb.spikeyLastTarget).. " dist=" .. tostring(bb.spikeyLastDist)
.. " err=" .. tostring(bb.spikeyError)
)
end
do
local mf=Lock.MoveFilter
local kindsOn={}
if mf and type(mf.byKind)=="table" then
for kind,keys in pairs(mf.byKind)do
local ks={}
for _,k in ipairs(mf.keyOrder)do
if keys[k]then
ks[#ks+1]=k
end
end
kindsOn[#kindsOn+1]=kind .. ":" .. table.concat(ks,"/")
end
end
table.sort(kindsOn)
add(
"blacklist",
"enabled=" .. tostring(State.moveBlacklistEnabled~=false).. " filter=" .. tostring(State.moveBlacklistKind).. " count=" .. tostring(mf and mf.count or 0)
.. " kinds=" ..(#kindsOn>0 and table.concat(kindsOn,",")or "none")
.. " cas=" .. tostring(mf~=nil and mf.casSniffFn~=nil).. "/" .. tostring(mf and mf.casSniffs or 0).. "/" .. tostring(mf and mf.casHits or 0)
.. " casHook=" .. tostring(mf~=nil and mf.casHookedOrig~=nil)
.. " lastCas=" .. tostring(mf and mf.lastCast or "none")
.. " keyGuard=" .. tostring(mf~=nil and mf.casBound==true).. "/" .. tostring(mf and mf.keyHits or 0)
.. " keys=" .. tostring(mf~=nil and not mf.keyDownBroken and mf.isTouch~=true)
.. " err=" .. tostring(mf and mf.lastErr or nil).. " casErr=" .. tostring(mf and mf.casErr or nil)
)
end
do
local on={}
for _,pair in ipairs({
{"soru","mobBtnSoru"},{"target","mobBtnTarget"},{"aim","mobBtnAim"},{"speed","mobBtnSpeed"},
{"boost","mobBtnBoost"},{"sangz","mobBtnSanguineZ"},{"v4","mobBtnV4"},{"v4skill","mobBtnV4Skill"},
{"follow","mobBtnFollow"},{"elev","mobBtnElev"},{"ken","mobBtnKen"},{"haki","mobBtnHaki"},
{"kentrick","mobBtnKenTrick"},{"combo","mobBtnCombo"},{"nostun","mobBtnNoStun"},
{"hitbox","mobBtnHitbox"},{"smart","mobBtnSmart"},{"jumps","mobBtnJumps"},
{"jumpbtn","mobBtnJumpBtn"},{"superjump","mobBtnSuperJump"},
})do
if State[pair[2]]==true then
on[#on+1]=pair[1]
end
end
add("mobile","pad=" .. tostring(State.mobileButtons~=false).. " pills=" ..(#on>0 and table.concat(on,",")or "none"))
end
local up=Lock.UiPerf and Lock.UiPerf.getState and Lock.UiPerf.getState()or nil
if up then
add(
"uiPerf",
"hooked=" .. tostring(up.hooked).. " unsupported=" .. tostring(up.unsupported).. " mode=" .. tostring(up.mode).. " paused=" .. tostring(up.paused)
.. " conns=" .. tostring(up.conns).. " hookedFns=" .. tostring(up.hookedFns).. " err=" .. tostring(up.lastError)
)
end
local capNames={
"getgc","filtergc","hookfunction","getconnections","setreadonly","getrawmetatable",
"gethui","getcustomasset","setfpscap","mousemoverel","Drawing","getrenderproperty",
"writefile","readfile","getgenv","identifyexecutor","request","debug",
}
local caps={}
for i=1,#capNames do
local n=capNames[i]
caps[#caps+1]=n .. "=" ..(has(n)and "1" or "0")
end
add("caps",table.concat(caps," "))
local pf=Lock.perf
add(
"perf",
string.format("fps=%.0f lockMs=%.2f espMs=%.2f hbMs=%.2f frames=%d",pf.fps or 0,pf.lockMs or 0,pf.espMs or 0,pf.hbMs or 0,pf.frames or 0)
)
add("aim",tostring(State.aimEnabled).. "/" .. tostring(State.aimMode).. "/" .. tostring(State.aimActivation).. "/" .. tostring(State.platform))
add("esp",tostring(State.espEnabled).. "/" .. tostring(State.espTracer).. "/" .. tostring(State.flashStepAim))
do
local tw=Lock.TerrainWalk and Lock.TerrainWalk.getState and Lock.TerrainWalk.getState()or{}
add(
"surfaces",
"water=" .. tostring(State.walkOnWater==true).. " lava=" .. tostring(State.walkOnLava==true).. " mode=" .. tostring(tw.mode).. " active=" .. tostring(tw.active)
.. " planeY=" .. tostring(tw.planeY).. " err=" .. tostring(tw.err)
)
add(
"v143",
"aimBtn=" .. tostring(State.aimFloatingBtn~=false).. " gunM1=" .. tostring(State.gunM1Aimbot==true).. " aimDist=" .. tostring(State.aimMaxDistance)
.. " speedFactor=" .. tostring(State.speedFactor).. " customDash=" .. tostring(State.customDash==true).. "/" .. tostring(State.dashPower)
.. " jumpBtn=" .. tostring(State.jumpPowerEnabled==true).. "/" .. tostring(State.jumpHeight)
.. " superJump=" .. tostring(State.superJump==true).. "/" .. tostring(State.superJumpPower)
.. " autoV3=" .. tostring(State.autoV3==true)
)
end
pcall(function()
local rs=game:GetService("ReplicatedStorage")
local sv=rs:FindFirstChild("RoseXiterHubDiag")
if not sv then
sv=Instance.new("StringValue")
sv.Name="RoseXiterHubDiag"
sv.Parent=rs
end
sv.Value=table.concat(lines,"\n")
end)
end
pcall(Lock.writeDiag)
local destroyed=false
cleanup=function()
if destroyed then
return
end
destroyed=true
pcall(function()
if Lock.UiPerf and type(Lock.UiPerf.stop)=="function" then
Lock.UiPerf.stop()
end
end)
pcall(function()
Lock.Smart.stop()
end)
pcall(function()
if Lock.MoveFilter and type(Lock.MoveFilter.stop)=="function" then
Lock.MoveFilter.stop()
end
end)
pcall(function()
local flashStep=Lock.FlashStep
if flashStep and flashStep.comboInputConn then
flashStep.comboInputConn:Disconnect()
flashStep.comboInputConn=nil
end
if flashStep and type(flashStep.uninstall)=="function" then
flashStep.uninstall()
end
end)
pcall(function()
if Lock.KenTrick and type(Lock.KenTrick.stop)=="function" then
Lock.KenTrick.stop()
end
end)
pcall(function()
if Lock.InvisibleKen and type(Lock.InvisibleKen.restore)=="function" then
Lock.InvisibleKen.restore()
end
end)
if menuConn then
pcall(function()
menuConn:Disconnect()
end)
menuConn=nil
end
if targetConn then
pcall(function()
targetConn:Disconnect()
end)
targetConn=nil
end
for _,conn in ipairs({macroInputBeganConn,macroInputEndedConn,macroHotkeyConn,macroWheelConn})do
if conn then
pcall(function()
conn:Disconnect()
end)
end
end
macroInputBeganConn=nil
macroInputEndedConn=nil
macroHotkeyConn=nil
macroWheelConn=nil
pcall(function()
Macro.stopBindCapture()
if type(Macro.stopTargetBindCapture)=="function" then
Macro.stopTargetBindCapture()
end
if Macro.recording then
Macro.stopRecording(false)
end
Macro.stopPlayback()
end)
pcall(function()
RunService:UnbindFromRenderStep(RENDER_STEP_NAME)
end)
pcall(Lock.Fps.restoreAll)
pcall(Speed.stopJumps)
pcall(MovementBurst.stop)
pcall(Speed.uninstallHook)
pcall(function()
if Lock.TerrainWalk and type(Lock.TerrainWalk.stop)=="function" then
Lock.TerrainWalk.stop()
end
end)
pcall(function()
if Lock.Follow and type(Lock.Follow.stop)=="function" then
Lock.Follow.stop()
end
end)
pcall(Combat.stop)
pcall(Combat.stopTimer)
pcall(Cooldowns.stop)
pcall(Lock.stopMobileControls)
pcall(Lock.stopPcButtons)
Lock.setMobileLock(false)
pcall(Lock.uninstallMouseHook)
lockState.active=false
lockState.entry=nil
lockState.aimPos=nil
lockState.screenPos=nil
lockState.reason="off"
lockState.inFront=false
pcall(Lock.clearSilentTarget)
pcall(clearAllEsp)
pcall(function()
if type(ESP.clearGui)=="function" then
ESP.clearGui()
end
end)
if fovCircleDraw then
pcall(function()
fovCircleDraw:Remove()
end)
fovCircleDraw=nil
end
for _,key in ipairs({"lockDotDraw","lockRingDraw","lockEdgeDotDraw","lockEdgeRingDraw","lockTrackerDraw"})do
local obj=nil
if key=="lockDotDraw" then
obj=lockDotDraw
lockDotDraw=nil
elseif key=="lockRingDraw" then
obj=lockRingDraw
lockRingDraw=nil
elseif key=="lockEdgeDotDraw" then
obj=lockEdgeDotDraw
lockEdgeDotDraw=nil
elseif key=="lockEdgeRingDraw" then
obj=lockEdgeRingDraw
lockEdgeRingDraw=nil
elseif key=="lockTrackerDraw" then
obj=lockTrackerDraw
lockTrackerDraw=nil
end
if obj then
pcall(function()
obj:Remove()
end)
end
end
for _,list in ipairs({lockHighlightLines,lockTickLines})do
for _,line in ipairs(list)do
pcall(function()
line:Remove()
end)
end
end
for _,fx in pairs(lockFx)do
if type(fx)=="table" then
for _,obj in ipairs(fx)do
pcall(function()
obj:Remove()
end)
end
else
pcall(function()
fx:Remove()
end)
end
end
lockFx={}
lockHighlightLines={}
lockTickLines={}
Targeting.dropSticky()
if dirty and State.autosave and not Lock._superseded then
saveNow()
end
pcall(function()
if Lock.overlay and type(Lock.overlay.destroy)=="function" then
Lock.overlay.destroy()
end
end)
pcall(function()
Library:Unload()
end)
local env=getgenv and getgenv()or nil
if env and env.ROSEXITER_HUB and env.ROSEXITER_HUB.api==api then
env.ROSEXITER_HUB=nil
end
end
Lock._stale=Lock.instanceMarker~=nil and Lock.instanceMarker.Value~=Lock.instanceToken
if not Lock._stale then
(function()
local ok,g=pcall(function()
local gm=game:GetService("ReplicatedStorage"):FindFirstChild("Global")
return gm and require(gm)or nil
end)
if ok and type(g)=="table" then
local l=rawget(g,"__roseXiterHubCleanups")
if type(l)~="table" then
l={}
pcall(rawset,g,"__roseXiterHubCleanups",l)
end
l[#l+1]=cleanup
end
end)()
end
local env=getgenv and getgenv()or nil
if env and not Lock._stale then
env.ROSEXITER_HUB={
api=api,
Destroy=cleanup,
State=State,
}
end
if STATE and STATE.onCleanup and not Lock._stale then
STATE.onCleanup(cleanup)
end
if Lock._stale then
pcall(cleanup)
return
end
if#Lock.bootErrors>0 then
pcall(warn,"RoseXiterHub boot warnings: " .. table.concat(Lock.bootErrors," | "))
end
if State.legitMode==true then
pcall(Lock.applyLegit)
end
if not Lock.legitActive()then
pcall(function()
Library:Notify({Title="RoseXiterHub",Text="Loaded - RightShift toggles the menu",Type="success",Duration=4})
end)
end

