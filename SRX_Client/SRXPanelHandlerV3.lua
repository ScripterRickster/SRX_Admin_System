--[[
	SRX Admin System | V3 admin panel (LocalScript)
	--------------------------------------------------------------------------------------------
	Parent: the ScreenGui "SRXPanelUI_V3". The server clones it into PlayerGui and toggles .Enabled
	to open / close it (firing PanelCSC_Event "updatepanel" when an existing panel is re-opened).
	Every instance of the panel is built below at runtime - restyle it through the THEME table.

	Remotes (ReplicatedStorage.SRX_Events):
		CSC_Func:InvokeServer   GETPANELCONFIG, GETCOMMANDS, GETSERVERUPTIME, GETMOSTUSEDCMDS,
		                        GETPLAYERINFO, GETPLAYERINFRACTIONS, GETMSGLOGS, GETCMDLOGS,
		                        GETSECURITYLOGS, GETALLHELPREQUESTS, FILTERCLIENTMSG,
		                        GETAIRESPONSE, GETPLAYERNOTES, ADDPLAYERNOTE, DELETEPLAYERNOTE,
		                        GETHELPTICKETS, GETHELPTICKET, ANSWERHELPTICKET, RESOLVEHELPTICKET
		CSC_Event:FireServer    CLOSEADMINPANEL, CMDACTIVATION, REMOVEINFRACTION, CHANGEPREFIX,
		                        CHANGETHEME, HANDLEHELPREQ, SWITCH_SERVERS, SETUPDATENOTIFICATIONS
		PanelCSC_Event (in)     updatepanel, updatepaneltheme, qactupdate, newmsglog, newcmdlog,
		                        newsecuritylog, createhelpreq, removehelpreq, webstatus,
		                        updateinfo, helpticket, playernotes

	The server rate limits remote calls, so any InvokeServer may return nil. Every caller treats nil
	as "unavailable" and shows an inline empty / retry state instead of erroring.
]]

----------------------------------------------------------------
-- services & remotes
----------------------------------------------------------------
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local localPlayer = Players.LocalPlayer
local gui = script.Parent :: ScreenGui

local events = ReplicatedStorage:WaitForChild("SRX_Events")
local cscFunc = events:WaitForChild("CSC_Func") :: RemoteFunction
local cscEvent = events:WaitForChild("CSC_Event") :: RemoteEvent
local panelEvent = events:WaitForChild("PanelCSC_Event") :: RemoteEvent

----------------------------------------------------------------
-- THEME (design tokens shared with the SRX web panel)
----------------------------------------------------------------
local THEME = {
	Background = Color3.fromHex("#07090f"),
	BackgroundTransparency = 0,
	Surface = Color3.fromHex("#ffffff"),
	SurfaceTransparency = 0.94, -- rgba(255, 255, 255, 0.06)
	SurfaceHoverTransparency = 0.9, -- rgba(255, 255, 255, 0.10)
	SurfacePressTransparency = 0.86,
	Border = Color3.fromHex("#ffffff"),
	BorderTransparency = 0.86, -- rgba(255, 255, 255, 0.14)
	Text = Color3.fromHex("#f5f7fb"),
	Muted = Color3.fromHex("#a3abbd"),
	Accent = Color3.fromHex("#2b7bff"),
	OnAccent = Color3.fromHex("#ffffff"),
	Danger = Color3.fromHex("#ff4d4f"),
	Success = Color3.fromHex("#2fbf71"),
	Warning = Color3.fromHex("#ffb020"),
	Overlay = Color3.fromHex("#000000"),
	OverlayTransparency = 0.4,
	Shadow = Color3.fromHex("#000000"),

	WindowRadius = 12,
	CardRadius = 10,
	ControlRadius = 8,

	FontFamily = "rbxassetid://12187365364", -- Inter
	TextSize = {
		Caption = 12,
		Small = 13,
		Body = 14,
		Title = 15,
		Heading = 18,
		Display = 22,
	},

	WindowViewportScale = Vector2.new(0.78, 0.74),
	WindowMinSize = Vector2.new(640, 400),
	WindowMaxSize = Vector2.new(1280, 780),
	TopBarHeight = 48,
	RailWidth = 200,
	RailCollapsedWidth = 60,
	RailCollapseBelow = 900, -- window width below which the nav rail only shows icons
	PagePadding = 20,
	Gap = 12,

	TweenTime = 0.15,

	InfractionColours = {
		ban = Color3.fromHex("#ff4d4f"),
		kick = Color3.fromHex("#ff7f38"),
		warn = Color3.fromHex("#ffb020"),
		unban = Color3.fromHex("#2fbf71"),
	},
}

local ICONS = {
	Home = "rbxassetid://13002139045",
	Commands = "rbxassetid://13002139260",
	Players = "rbxassetid://99598342440214", -- drawn twice by the nav rail as a "group" glyph
	UserLookup = "rbxassetid://99598342440214",
	Logs = "rbxassetid://16594037445",
	HelpRequests = "rbxassetid://114650937114400",
	HelpTickets = "rbxassetid://121820422977145",
	AI = "rbxassetid://15973637514",
	Settings = "rbxassetid://124486136725196",
	Console = "rbxassetid://77295160832268",
	Infractions = "rbxassetid://112041810865202",
	Notes = "rbxassetid://16594037445", -- the same list as Logs
	Close = "rbxassetid://13848851768",
}

local FONT = {
	Regular = Font.new(THEME.FontFamily, Enum.FontWeight.Regular),
	Medium = Font.new(THEME.FontFamily, Enum.FontWeight.Medium),
	SemiBold = Font.new(THEME.FontFamily, Enum.FontWeight.SemiBold),
	Bold = Font.new(THEME.FontFamily, Enum.FontWeight.Bold),
}

local MAX_LOG_ROWS = 300
local QUICK_ACTION_COUNT = 5
local INFRACTION_RELOAD_DELAY = 1
local TOAST_LIFETIME = 2.8
local MAX_TOASTS = 3
-- the player shortcuts in User Lookup (they all work on players in other servers too)
local MODERATION_COMMANDS = {
	{ Name = "Kick" },
	{ Name = "Warn" },
	{ Name = "Mute" },
	{ Name = "Unmute" },
	{ Name = "PrivateMessage", Label = "Message" },
	{ Name = "SetRank", Label = "Set rank" },
	{ Name = "Ban" },
	{ Name = "Unban" },
}
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

-- KeyCode name -> prefix character
local VALID_PREFIX_KEYS = {
	A = "a", B = "b", C = "c", D = "d", E = "e", F = "f", G = "g", H = "h", I = "i",
	J = "j", K = "k", L = "l", M = "m", N = "n", O = "o", P = "p", Q = "q", R = "r",
	S = "s", T = "t", U = "u", V = "v", W = "w", X = "x", Y = "y", Z = "z",
	One = "1", Two = "2", Three = "3", Four = "4", Five = "5",
	Six = "6", Seven = "7", Eight = "8", Nine = "9", Zero = "0",
	QuotedDouble = '"', Hash = "#", Dollar = "$", Percent = "%", Ampersand = "&", Quote = "'",
	LeftParenthesis = "(", RightParenthesis = ")", Asterisk = "*", Plus = "+", Minus = "-",
	Equals = "=", Comma = ",", Period = ".", Slash = "/", Colon = ":", Semicolon = ";",
	LessThan = "<", GreaterThan = ">", Question = "?", At = "@", LeftBracket = "[",
	RightBracket = "]", Backslash = "\\", Caret = "^", Underscore = "_", Backquote = "`",
	Tilde = "~", LeftCurly = "{", RightCurly = "}", Pipe = "|",
}

----------------------------------------------------------------
-- utilities
----------------------------------------------------------------
local function trim(value: string): string
	return string.match(value, "^%s*(.-)%s*$") or ""
end

-- text with line breaks, for places that only have room for a line or two
local function singleLine(value: string): string
	return (string.gsub(trim(value), "%s+", " "))
end

local RICH_TEXT_ESCAPES = { ["&"] = "&amp;", ["<"] = "&lt;", [">"] = "&gt;", ['"'] = "&quot;", ["'"] = "&apos;" }

local function escapeRichText(value: string): string
	return (string.gsub(value, "[&<>\"']", RICH_TEXT_ESCAPES))
end

local function asString(value: any): string?
	if type(value) == "string" then
		return value
	elseif type(value) == "number" then
		return tostring(value)
	end
	return nil
end

-- finite numbers only, so later string.format("%d") / os.date calls can't throw on NaN or inf
local function asNumber(value: any): number?
	local number = if type(value) == "number" then value elseif type(value) == "string" then tonumber(value) else nil
	if number == nil or number ~= number or number == math.huge or number == -math.huge then
		return nil
	end
	return number
end

local function asColour(value: any, fallback: Color3): Color3
	if typeof(value) == "Color3" then
		return value
	end
	return fallback
end

local function toHex(colour: Color3): string
	return string.format(
		"#%02X%02X%02X",
		math.round(colour.R * 255),
		math.round(colour.G * 255),
		math.round(colour.B * 255)
	)
end

local function toImageId(value: any): string
	local id = asString(value)
	if id == nil or id == "" or id == "0" then
		return ""
	end
	if string.match(id, "^%d+$") then
		return "rbxassetid://" .. id
	end
	return id
end

-- case-insensitive "contains"; needle must already be lower case
local function lowerContains(haystack: string?, needle: string): boolean
	if needle == "" then
		return true
	end
	if haystack == nil then
		return false
	end
	return string.find(string.lower(haystack), needle, 1, true) ~= nil
end

local function formatDuration(seconds: number): string
	local total = math.max(0, math.floor(seconds))
	local days = total // 86400
	local hours = (total % 86400) // 3600
	local minutes = (total % 3600) // 60
	local secs = total % 60
	if days > 0 then
		return string.format("%dd %02d:%02d:%02d", days, hours, minutes, secs)
	end
	return string.format("%02d:%02d:%02d", hours, minutes, secs)
end

-- "4 min", "2h 05m", "1d 03h" (used for how long a help request has been waiting)
local function formatElapsed(seconds: number): string
	local total = math.max(0, math.floor(seconds))
	if total < 60 then
		return "under a minute"
	end
	local minutes = total // 60
	if minutes < 60 then
		return string.format("%d min", minutes)
	end
	local hours = minutes // 60
	if hours < 24 then
		return string.format("%dh %02dm", hours, minutes % 60)
	end
	return string.format("%dd %02dh", hours // 24, hours % 24)
end

-- os.date("*t") that tolerates out-of-range timestamps from corrupted records
local function dateParts(unix: number?): any
	local ok, stamp = pcall(os.date, "*t", if unix then math.floor(unix) else nil)
	if ok and type(stamp) == "table" then
		return stamp
	end
	return nil
end

local function formatClock(unix: number?): string
	local stamp = dateParts(unix)
	if stamp == nil then
		return "?"
	end
	local hour = stamp.hour % 12
	if hour == 0 then
		hour = 12
	end
	return string.format("%d:%02d %s", hour, stamp.min, if stamp.hour >= 12 then "PM" else "AM")
end

local function formatDateTime(unix: number): string
	local stamp = dateParts(unix)
	if stamp == nil then
		return "Unknown time"
	end
	return string.format("%s %d, %d · %s", MONTHS[stamp.month] or "?", stamp.day, stamp.year, formatClock(unix))
end

-- GitHub's ISO 8601 release time ("2026-08-01T12:00:00Z") as "Aug 1, 2026"
local function formatIsoDate(iso: string?): string?
	if iso == nil then
		return nil
	end
	local year, month, day = string.match(iso, "^(%d%d%d%d)%-(%d%d)%-(%d%d)")
	local monthName = MONTHS[tonumber(month) or 0]
	if year == nil or monthName == nil then
		return nil
	end
	return string.format("%s %d, %s", monthName, tonumber(day) or 0, year)
end

local function greeting(): string
	local stamp = dateParts(nil)
	local hour = if stamp then stamp.hour else 12
	if hour >= 5 and hour < 12 then
		return "Good morning"
	elseif hour >= 12 and hour < 18 then
		return "Good afternoon"
	end
	return "Good evening"
end

local function newBin()
	local items: { any } = {}
	local bin = {}

	function bin.add(item: any): any
		table.insert(items, item)
		return item
	end

	function bin.clean()
		for index = #items, 1, -1 do
			local item = items[index]
			items[index] = nil
			local kind = typeof(item)
			if kind == "RBXScriptConnection" then
				item:Disconnect()
			elseif kind == "Instance" then
				item:Destroy()
			elseif kind == "function" then
				task.spawn(item)
			elseif kind == "thread" then
				pcall(task.cancel, item)
			end
		end
	end

	return bin
end

-- connections to signals outside of the panel; cleaned up when the panel is destroyed
local lifetime = newBin()

----------------------------------------------------------------
-- remotes
----------------------------------------------------------------
local function invoke(action: string, ...: any): any
	local ok, result = pcall(cscFunc.InvokeServer, cscFunc, action, ...)
	if ok then
		return result
	end
	warn(string.format("SRX | V3 panel: %s failed: %s", action, tostring(result)))
	return nil
end

local function fire(action: string, ...: any): boolean
	local ok, problem = pcall(cscEvent.FireServer, cscEvent, action, ...)
	if not ok then
		warn(string.format("SRX | V3 panel: %s could not be sent: %s", action, tostring(problem)))
	end
	return ok
end

----------------------------------------------------------------
-- cached user names / headshots
----------------------------------------------------------------
local nameCache: { [number]: string } = {}
local headshotCache: { [number]: string } = {}
local inFlight: { [string]: { thread } } = {}
local headshotTargets: { [ImageLabel]: number } = setmetatable({}, { __mode = "k" }) :: any

-- runs fetch once per key; callers arriving while it runs wait for the same result
local function sharedFetch(key: string, fetch: () -> any): any
	local waiting = inFlight[key]
	if waiting then
		table.insert(waiting, coroutine.running())
		return coroutine.yield()
	end
	local queue: { thread } = {}
	inFlight[key] = queue
	local ok, result = pcall(fetch)
	inFlight[key] = nil
	local value = if ok then result else nil
	for _, waiter in queue do
		task.spawn(waiter, value)
	end
	return value
end

local function getUserName(userId: number): string
	local online = Players:GetPlayerByUserId(userId)
	if online then
		return online.Name
	end
	local cached = nameCache[userId]
	if cached then
		return cached
	end
	local fetched = sharedFetch("name:" .. tostring(userId), function()
		local ok, result = pcall(Players.GetNameFromUserIdAsync, Players, userId)
		if ok and type(result) == "string" then
			return result
		end
		return nil
	end)
	if type(fetched) == "string" then
		nameCache[userId] = fetched
		return fetched
	end
	return "User " .. tostring(userId)
end

local function getHeadshot(userId: number): string
	local cached = headshotCache[userId]
	if cached then
		return cached
	end
	local fetched = sharedFetch("headshot:" .. tostring(userId), function()
		local ok, content = pcall(
			Players.GetUserThumbnailAsync,
			Players,
			userId,
			Enum.ThumbnailType.HeadShot,
			Enum.ThumbnailSize.Size150x150
		)
		if ok and type(content) == "string" and content ~= "" then
			return content
		end
		return nil
	end)
	if type(fetched) == "string" then
		headshotCache[userId] = fetched
		return fetched
	end
	return "rbxthumb://type=AvatarHeadShot&id=" .. tostring(userId) .. "&w=150&h=150"
end

-- calls back with the user's name (synchronously when it is already known)
local function withUserName(userId: number, callback: (string) -> ())
	local online = Players:GetPlayerByUserId(userId)
	local known = if online then online.Name else nameCache[userId]
	if known then
		callback(known)
		return
	end
	task.spawn(function()
		callback(getUserName(userId))
	end)
end

local function setHeadshot(image: ImageLabel, userId: number?)
	if userId == nil then
		headshotTargets[image] = nil
		image.Image = ""
		return
	end
	headshotTargets[image] = userId
	local cached = headshotCache[userId]
	if cached then
		image.Image = cached
		return
	end
	image.Image = ""
	task.spawn(function()
		local content = getHeadshot(userId)
		if image.Parent and headshotTargets[image] == userId then
			image.Image = content
		end
	end)
end

----------------------------------------------------------------
-- UI builders
----------------------------------------------------------------
local function merge(base: { [string]: any }, extra: { [string]: any }?): { [string]: any }
	if extra then
		for key, value in extra do
			base[key] = value
		end
	end
	return base
end

-- creates an instance, applies props and sets Parent last
local function make(className: string, props: { [string]: any }?): any
	local instance: any = Instance.new(className)
	local parent = nil
	if props then
		for key, value in props do
			if key == "Parent" then
				parent = value
			else
				instance[key] = value
			end
		end
	end
	if parent then
		instance.Parent = parent
	end
	return instance
end

local function tween(instance: Instance, goals: { [string]: any }, duration: number?): Tween
	local info = TweenInfo.new(duration or THEME.TweenTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	local animation = TweenService:Create(instance, info, goals)
	animation:Play()
	return animation
end

local function addCorner(parent: Instance, radius: number?): UICorner
	return make("UICorner", { CornerRadius = UDim.new(0, radius or THEME.ControlRadius), Parent = parent })
end

local function addPill(parent: Instance): UICorner
	return make("UICorner", { CornerRadius = UDim.new(1, 0), Parent = parent })
end

local function addStroke(parent: Instance, colour: Color3?, transparency: number?, thickness: number?): UIStroke
	return make("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = colour or THEME.Border,
		Transparency = transparency or THEME.BorderTransparency,
		Thickness = thickness or 1,
		Parent = parent,
	})
end

local function addPadding(parent: Instance, top: number, right: number?, bottom: number?, left: number?): UIPadding
	local horizontal = right or top
	return make("UIPadding", {
		PaddingTop = UDim.new(0, top),
		PaddingRight = UDim.new(0, horizontal),
		PaddingBottom = UDim.new(0, bottom or top),
		PaddingLeft = UDim.new(0, left or horizontal),
		Parent = parent,
	})
end

local function addList(
	parent: Instance,
	direction: Enum.FillDirection?,
	gap: number?,
	extra: { [string]: any }?
): UIListLayout
	return make(
		"UIListLayout",
		merge({
			FillDirection = direction or Enum.FillDirection.Vertical,
			Padding = UDim.new(0, gap or 0),
			SortOrder = Enum.SortOrder.LayoutOrder,
			Parent = parent,
		}, extra)
	)
end

-- lets a child of a horizontal / vertical UIListLayout take the remaining space
local function addFlex(parent: Instance): UIFlexItem
	return make("UIFlexItem", { FlexMode = Enum.UIFlexMode.Fill, Parent = parent })
end

local function newFrame(props: { [string]: any }?): Frame
	return make("Frame", merge({ BackgroundTransparency = 1, BorderSizePixel = 0, Size = UDim2.fromScale(1, 1) }, props))
end

local function newLabel(props: { [string]: any }?): TextLabel
	return make(
		"TextLabel",
		merge({
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			FontFace = FONT.Regular,
			Text = "",
			TextColor3 = THEME.Text,
			TextSize = THEME.TextSize.Body,
			TextXAlignment = Enum.TextXAlignment.Left,
			TextYAlignment = Enum.TextYAlignment.Center,
			Size = UDim2.new(1, 0, 0, 20),
		}, props)
	)
end

-- wrapped text that grows vertically with its content
local function newParagraph(props: { [string]: any }?): TextLabel
	return newLabel(merge({
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
	}, props))
end

local function newImage(props: { [string]: any }?): ImageLabel
	return make(
		"ImageLabel",
		merge({
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Image = "",
			ScaleType = Enum.ScaleType.Fit,
			Size = UDim2.fromOffset(18, 18),
		}, props)
	)
end

local function newScroll(props: { [string]: any }?): ScrollingFrame
	return make(
		"ScrollingFrame",
		merge({
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			CanvasSize = UDim2.fromOffset(0, 0),
			AutomaticCanvasSize = Enum.AutomaticSize.Y,
			ScrollingDirection = Enum.ScrollingDirection.Y,
			ScrollBarThickness = 4,
			ScrollBarImageColor3 = THEME.Muted,
			ScrollBarImageTransparency = 0.5,
			VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
			ElasticBehavior = Enum.ElasticBehavior.WhenScrollable,
		}, props)
	)
end

local function newDivider(props: { [string]: any }?): Frame
	return newFrame(merge({
		Name = "Divider",
		BackgroundColor3 = THEME.Border,
		BackgroundTransparency = THEME.BorderTransparency,
		Size = UDim2.new(1, 0, 0, 1),
	}, props))
end

----------------------------------------------------------------
-- components
----------------------------------------------------------------
-- forward declaration: the toast host only exists once the window shell is built
local toast: (message: string, kind: string?) -> ()

type ButtonStyle = {
	Colour: Color3,
	Transparency: number,
	HoverColour: Color3,
	HoverTransparency: number,
	PressColour: Color3,
	PressTransparency: number,
	TextColour: Color3,
	Stroke: boolean,
}

type ButtonState = {
	Style: ButtonStyle,
	Hover: boolean,
	Press: boolean,
	Disabled: boolean,
}

local BUTTON_STYLES: { [string]: ButtonStyle } = {
	primary = {
		Colour = THEME.Accent,
		Transparency = 0,
		HoverColour = THEME.Accent:Lerp(Color3.new(1, 1, 1), 0.12),
		HoverTransparency = 0,
		PressColour = THEME.Accent:Lerp(Color3.new(0, 0, 0), 0.15),
		PressTransparency = 0,
		TextColour = THEME.OnAccent,
		Stroke = false,
	},
	secondary = {
		Colour = THEME.Surface,
		Transparency = THEME.SurfaceTransparency,
		HoverColour = THEME.Surface,
		HoverTransparency = THEME.SurfaceHoverTransparency,
		PressColour = THEME.Surface,
		PressTransparency = THEME.SurfacePressTransparency,
		TextColour = THEME.Text,
		Stroke = true,
	},
	ghost = {
		Colour = THEME.Surface,
		Transparency = 1,
		HoverColour = THEME.Surface,
		HoverTransparency = THEME.SurfaceTransparency,
		PressColour = THEME.Surface,
		PressTransparency = THEME.SurfaceHoverTransparency,
		TextColour = THEME.Text,
		Stroke = false,
	},
	danger = {
		Colour = THEME.Danger,
		Transparency = 0.84,
		HoverColour = THEME.Danger,
		HoverTransparency = 0.76,
		PressColour = THEME.Danger,
		PressTransparency = 0.66,
		TextColour = THEME.Danger,
		Stroke = false,
	},
}

local buttonStates: { [GuiButton]: ButtonState } = setmetatable({}, { __mode = "k" }) :: any

local function paintButton(target: GuiButton, instant: boolean?)
	local state = buttonStates[target]
	if not state then
		return
	end
	local style = state.Style
	local colour, transparency = style.Colour, style.Transparency
	if not state.Disabled then
		if state.Press then
			colour, transparency = style.PressColour, style.PressTransparency
		elseif state.Hover then
			colour, transparency = style.HoverColour, style.HoverTransparency
		end
	end
	if instant then
		target.BackgroundColor3 = colour
		target.BackgroundTransparency = transparency
	else
		tween(target, { BackgroundColor3 = colour, BackgroundTransparency = transparency }, 0.1)
	end
end

-- hover / press feedback for mouse and touch
local function styleButton(target: GuiButton, variant: string?)
	local style = BUTTON_STYLES[variant or "secondary"] or BUTTON_STYLES.secondary
	local state: ButtonState = { Style = style, Hover = false, Press = false, Disabled = false }
	buttonStates[target] = state
	target.AutoButtonColor = false
	if target:IsA("TextButton") then
		target.TextColor3 = style.TextColour
	end
	if style.Stroke then
		addStroke(target)
	end
	paintButton(target, true)

	target.MouseEnter:Connect(function()
		state.Hover = true
		paintButton(target)
	end)
	target.MouseLeave:Connect(function()
		state.Hover = false
		state.Press = false
		paintButton(target)
	end)
	target.InputBegan:Connect(function(input: InputObject)
		local inputType = input.UserInputType
		if inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.Touch then
			state.Press = true
			paintButton(target)
		end
	end)
	target.InputEnded:Connect(function(input: InputObject)
		local inputType = input.UserInputType
		if inputType == Enum.UserInputType.MouseButton1 or inputType == Enum.UserInputType.Touch then
			state.Press = false
			if inputType == Enum.UserInputType.Touch then
				state.Hover = false
			end
			paintButton(target)
		end
	end)
end

local function setButtonEnabled(target: GuiButton, enabled: boolean)
	local state = buttonStates[target]
	if state then
		state.Disabled = not enabled
		if not enabled then
			state.Press = false
		end
	end
	if target:IsA("TextButton") then
		target.TextTransparency = if enabled then 0 else 0.45
	end
	local icon = target:FindFirstChild("Icon")
	if icon and icon:IsA("ImageLabel") then
		icon.ImageTransparency = if enabled then 0 else 0.5
	end
	paintButton(target, true)
end

local function buttonEnabled(target: GuiButton): boolean
	local state = buttonStates[target]
	return state == nil or not state.Disabled
end

local function newButton(props: { [string]: any }?, variant: string?, onClick: (() -> ())?): TextButton
	local target: TextButton = make(
		"TextButton",
		merge({
			AutoButtonColor = false,
			BorderSizePixel = 0,
			FontFace = FONT.Medium,
			Text = "",
			TextSize = THEME.TextSize.Body,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 36),
		}, props)
	)
	addCorner(target)
	addPadding(target, 0, 14)
	styleButton(target, variant)
	if onClick then
		target.Activated:Connect(function()
			if buttonEnabled(target) then
				onClick()
			end
		end)
	end
	return target
end

local function newIconButton(
	image: string,
	props: { [string]: any }?,
	variant: string?,
	onClick: (() -> ())?,
	iconSize: number?
): TextButton
	local target: TextButton = make(
		"TextButton",
		merge({
			AutoButtonColor = false,
			BorderSizePixel = 0,
			Text = "",
			Size = UDim2.fromOffset(32, 32),
		}, props)
	)
	addCorner(target)
	newImage({
		Name = "Icon",
		Image = image,
		ImageColor3 = THEME.Text,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.fromOffset(iconSize or 16, iconSize or 16),
		Parent = target,
	})
	styleButton(target, variant or "ghost")
	if onClick then
		target.Activated:Connect(function()
			if buttonEnabled(target) then
				onClick()
			end
		end)
	end
	return target
end

-- two-step confirm so a stray tap can't delete or close anything: the first click arms the button for a few seconds, the
-- second one runs onConfirm, which gets a function to show what's going on ("Deleting…") and, without a text, that the
-- button can be used again. onArm hears when it gets armed (true) and when nobody confirmed it in time (false)
local function newConfirmButton(
	props: { [string]: any },
	confirmText: string,
	onConfirm: (setBusy: (busyText: string?) -> ()) -> (),
	onArm: ((armed: boolean) -> ())?
): TextButton
	local idleText = props.Text
	local armed = false
	local armedAt = 0
	local token = 0
	local target: TextButton

	local function setBusy(busyText: string?)
		target.Text = busyText or idleText
		setButtonEnabled(target, busyText == nil)
	end

	target = newButton(props, "danger", function()
		if armed and os.clock() - armedAt < 0.4 then
			return -- the second half of a double click: nobody has read yet what it asks
		end
		token += 1
		if armed then
			armed = false
			target.Text = idleText
			onConfirm(setBusy)
			return
		end
		armed = true
		armedAt = os.clock()
		target.Text = confirmText
		if onArm then
			onArm(true)
		end
		local current = token
		task.delay(3, function()
			if armed and token == current and target.Parent then
				armed = false
				target.Text = idleText
				if onArm then
					onArm(false)
				end
			end
		end)
	end)
	return target
end

local function newCard(props: { [string]: any }?, inset: number?): Frame
	local card: Frame = newFrame(merge({
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
	}, props))
	addCorner(card, THEME.CardRadius)
	addStroke(card)
	addPadding(card, inset or 16)
	return card
end

local function newBadge(text: string, colour: Color3, props: { [string]: any }?): TextLabel
	local badge: TextLabel = newLabel(merge({
		Name = "Badge",
		Text = text,
		TextColor3 = colour,
		BackgroundColor3 = colour,
		BackgroundTransparency = 0.85,
		FontFace = FONT.Medium,
		TextSize = THEME.TextSize.Caption,
		TextXAlignment = Enum.TextXAlignment.Center,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
	}, props))
	addPill(badge)
	addPadding(badge, 0, 8)
	return badge
end

local function setBadge(badge: TextLabel, text: string, colour: Color3)
	badge.Text = text
	badge.TextColor3 = colour
	badge.BackgroundColor3 = colour
end

local function newAvatar(size: number, props: { [string]: any }?): ImageLabel
	local image: ImageLabel = newImage(merge({
		Name = "Avatar",
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceHoverTransparency,
		ScaleType = Enum.ScaleType.Crop,
		Size = UDim2.fromOffset(size, size),
	}, props))
	addPill(image)
	return image
end

local function newInput(props: { [string]: any }?, placeholder: string?): (Frame, TextBox)
	local holder: Frame = newFrame(merge({
		Name = "Field",
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		ClipsDescendants = true,
		Size = UDim2.new(1, 0, 0, 38),
	}, props))
	addCorner(holder)
	local outline = addStroke(holder)
	local box: TextBox = make("TextBox", {
		Name = "Input",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ClearTextOnFocus = false,
		ClipsDescendants = true,
		FontFace = FONT.Regular,
		PlaceholderColor3 = THEME.Muted,
		PlaceholderText = placeholder or "",
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Text = "",
		TextColor3 = THEME.Text,
		TextSize = THEME.TextSize.Body,
		TextXAlignment = Enum.TextXAlignment.Left,
		Parent = holder,
	})
	box.Focused:Connect(function()
		tween(outline, { Color = THEME.Accent, Transparency = 0.25 })
	end)
	box.FocusLost:Connect(function()
		tween(outline, { Color = THEME.Border, Transparency = THEME.BorderTransparency })
	end)
	return holder, box
end

-- read-only text that can be selected (and copied with Ctrl+C)
local function newCopyField(props: { [string]: any }?): TextBox
	local box: TextBox = make(
		"TextBox",
		merge({
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			ClearTextOnFocus = false,
			ClipsDescendants = true,
			FontFace = FONT.Medium,
			Text = "",
			TextColor3 = THEME.Text,
			TextEditable = false,
			TextSize = THEME.TextSize.Small,
			TextTruncate = Enum.TextTruncate.AtEnd,
			TextXAlignment = Enum.TextXAlignment.Left,
			Size = UDim2.new(1, 0, 0, 20),
		}, props)
	)
	box.Focused:Connect(function()
		box.CursorPosition = #box.Text + 1
		box.SelectionStart = 1
		if UserInputService.KeyboardEnabled then
			toast("Selected - press Ctrl+C to copy", "info")
		else
			toast("Selected - use your device's copy option", "info")
		end
	end)
	return box
end

-- pill-style tab switcher
local function newSegmented(options: { { Id: string, Label: string } }, onSelect: (string) -> (), props: { [string]: any }?)
	local holder: Frame = newFrame(merge({
		Name = "Segmented",
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 36),
	}, props))
	addCorner(holder)
	addStroke(holder)
	addPadding(holder, 3)
	addList(holder, Enum.FillDirection.Horizontal, 2)

	local optionButtons: { [string]: TextButton } = {}
	local active: string? = nil

	local function paint()
		for id, option in optionButtons do
			local selected = id == active
			option.BackgroundTransparency = if selected then 0 else 1
			option.TextColor3 = if selected then THEME.OnAccent else THEME.Muted
			option.FontFace = if selected then FONT.SemiBold else FONT.Medium
		end
	end

	for index, option in options do
		local optionButton: TextButton = make("TextButton", {
			Name = option.Id,
			AutoButtonColor = false,
			BackgroundColor3 = THEME.Accent,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			FontFace = FONT.Medium,
			Text = option.Label,
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Small,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			LayoutOrder = index,
			Parent = holder,
		})
		addCorner(optionButton, 6)
		addPadding(optionButton, 0, 14)
		optionButton.Activated:Connect(function()
			if active ~= option.Id then
				active = option.Id
				paint()
				onSelect(option.Id)
			end
		end)
		optionButtons[option.Id] = optionButton
	end

	local control = { Frame = holder }

	function control.Set(id: string)
		active = id
		paint()
	end

	function control.SetVisible(id: string, visible: boolean)
		local option = optionButtons[id]
		if option then
			option.Visible = visible
		end
	end

	return control
end

-- on / off switch; Set() changes it without calling onChange
local function newToggle(onChange: (boolean) -> (), props: { [string]: any }?)
	local track: TextButton = make(
		"TextButton",
		merge({
			Name = "Toggle",
			AutoButtonColor = false,
			BackgroundColor3 = THEME.Surface,
			BackgroundTransparency = THEME.SurfaceHoverTransparency,
			BorderSizePixel = 0,
			Text = "",
			Size = UDim2.fromOffset(46, 26),
		}, props)
	)
	addPill(track)
	addStroke(track)
	local knob = newFrame({
		Name = "Knob",
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = THEME.Text,
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 3, 0.5, 0),
		Size = UDim2.fromOffset(20, 20),
		Parent = track,
	})
	addPill(knob)

	local control = { Button = track, Value = false }

	function control.Set(on: boolean)
		control.Value = on
		tween(track, {
			BackgroundColor3 = if on then THEME.Accent else THEME.Surface,
			BackgroundTransparency = if on then 0 else THEME.SurfaceHoverTransparency,
		})
		tween(knob, { Position = if on then UDim2.new(1, -23, 0.5, 0) else UDim2.new(0, 3, 0.5, 0) })
	end

	track.Activated:Connect(function()
		control.Set(not control.Value)
		onChange(control.Value)
	end)
	return control
end

-- inline loading / empty / error message with an optional retry button
local function newStateView(parent: Instance, order: number?)
	local holder: Frame = newFrame({
		Name = "State",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order or 0,
		Visible = false,
		Parent = parent,
	})
	addPadding(holder, 18, 12)
	addList(holder, nil, 10, { HorizontalAlignment = Enum.HorizontalAlignment.Center })
	local message = newParagraph({
		Name = "Message",
		TextColor3 = THEME.Muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 1,
		Parent = holder,
	})

	local retryAction: (() -> ())? = nil
	local retryButton: TextButton
	retryButton = newButton({
		Name = "Retry",
		Text = "Retry",
		Visible = false,
		Size = UDim2.fromOffset(0, 32),
		LayoutOrder = 2,
		Parent = holder,
	}, "secondary", function()
		local action = retryAction
		if action then
			-- short lock so repeated taps don't eat into the remote rate limit
			setButtonEnabled(retryButton, false)
			task.delay(2, function()
				setButtonEnabled(retryButton, true)
			end)
			action()
		end
	end)

	local view = { Frame = holder }

	-- kind: nil (hidden), "loading", "empty" or "error"
	function view.Set(kind: string?, text: string?, retry: (() -> ())?)
		if kind == nil then
			holder.Visible = false
			retryAction = nil
			return
		end
		holder.Visible = true
		message.Text = text or ""
		message.TextColor3 = if kind == "error" then THEME.Warning else THEME.Muted
		retryAction = retry
		retryButton.Visible = retry ~= nil
	end

	return view
end

-- title (+ subtitle) on the left and an "Actions" row on the right
local function newHeader(parent: Instance, title: string, subtitle: string?, order: number?): (Frame, Frame, TextLabel)
	local row: Frame = newFrame({
		Name = "Header",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order or 0,
		Parent = parent,
	})
	addList(row, Enum.FillDirection.Horizontal, 12, { VerticalAlignment = Enum.VerticalAlignment.Center })

	local textBlock: Frame = newFrame({
		Name = "Text",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.fromOffset(0, 0),
		LayoutOrder = 1,
		Parent = row,
	})
	addFlex(textBlock)
	addList(textBlock, nil, 2)
	local titleLabel = newLabel({
		Name = "Title",
		Text = title,
		FontFace = FONT.SemiBold,
		TextSize = THEME.TextSize.Title,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 1,
		Parent = textBlock,
	})
	if subtitle then
		newParagraph({
			Name = "Subtitle",
			Text = subtitle,
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Small,
			LayoutOrder = 2,
			Parent = textBlock,
		})
	end

	local actions: Frame = newFrame({
		Name = "Actions",
		AutomaticSize = Enum.AutomaticSize.XY,
		Size = UDim2.fromOffset(0, 0),
		LayoutOrder = 2,
		Parent = row,
	})
	addList(actions, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })

	return row, actions, titleLabel
end

----------------------------------------------------------------
-- app state (filled by GETPANELCONFIG / GETCOMMANDS, see "data")
----------------------------------------------------------------
local App = {
	Config = {} :: { [string]: any },
	Commands = {} :: { any },
	ConfigLoaded = false,
	CommandsLoaded = false,
	CooldownUntil = 0,
}

-- the logo and name in the corner and on the loading screen (PanelSettings.Branding). The server puts them on the
-- ScreenGui, so they're there before anything loads; the SRX logo (the icon of SRX's testing place) by default.
local DEFAULT_LOGO = "rbxthumb://type=GameIcon&id=8070304115&w=150&h=150"
local BRANDING = (function()
	local logo = gui:GetAttribute("SRX_BRAND_LOGO")
	local title = gui:GetAttribute("SRX_BRAND_TITLE")
	local subtitle = gui:GetAttribute("SRX_BRAND_SUBTITLE")
	return {
		Logo = if type(logo) == "string" then toImageId(trim(logo)) else DEFAULT_LOGO,
		Title = if type(title) == "string" then trim(title) else "",
		Subtitle = if type(subtitle) == "string" then trim(subtitle) else "",
	}
end)()

-- page modules (each exposes .Frame plus its own functions)
local HomePage, CommandsPage, PlayersPage, LookupPage = {}, {}, {}, {}
local LogsPage, HelpPage, TicketsPage, AssistantPage, SettingsPage = {}, {}, {}, {}, {}

----------------------------------------------------------------
-- window shell
----------------------------------------------------------------
if not gui:IsA("ScreenGui") then
	warn("SRX | SRXPanelHandlerV3 must be parented to the SRXPanelUI_V3 ScreenGui")
	return
end

gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local previousRoot = gui:FindFirstChild("SRXV3")
if previousRoot then
	previousRoot:Destroy()
end

local Shell = {}

Shell.Root = newFrame({ Name = "SRXV3", Parent = gui })

Shell.Holder = newFrame({
	Name = "WindowHolder",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.5),
	Size = UDim2.fromScale(THEME.WindowViewportScale.X, THEME.WindowViewportScale.Y),
	Parent = Shell.Root,
})
make("UISizeConstraint", { MinSize = THEME.WindowMinSize, MaxSize = THEME.WindowMaxSize, Parent = Shell.Holder })
Shell.Scale = make("UIScale", { Scale = 1, Parent = Shell.Holder }) :: UIScale

-- soft drop shadow: a few stacked, increasingly transparent rounded frames behind the window
for index, spread in { 4, 12, 24 } do
	local shadow = newFrame({
		Name = "Shadow" .. index,
		AnchorPoint = Vector2.new(0.5, 0.5),
		BackgroundColor3 = THEME.Shadow,
		BackgroundTransparency = 0.8 + index * 0.05,
		Position = UDim2.new(0.5, 0, 0.5, 4),
		Size = UDim2.new(1, spread * 2, 1, spread * 2),
		ZIndex = 0,
		Parent = Shell.Holder,
	})
	addCorner(shadow, THEME.WindowRadius + spread)
end

Shell.Window = newFrame({
	Name = "Window",
	Active = true,
	BackgroundColor3 = THEME.Background,
	BackgroundTransparency = THEME.BackgroundTransparency,
	ZIndex = 1,
	Parent = Shell.Holder,
})
addCorner(Shell.Window, THEME.WindowRadius)
addStroke(Shell.Window)

-- the player's theme image, drawn under all content
Shell.ThemeImage = newImage({
	Name = "ThemeImage",
	ImageTransparency = 1,
	ScaleType = Enum.ScaleType.Crop,
	Size = UDim2.fromScale(1, 1),
	Visible = false,
	ZIndex = 0,
	Parent = Shell.Window,
})
addCorner(Shell.ThemeImage, THEME.WindowRadius)

-- top bar ---------------------------------------------------------------------------------------
Shell.TopBar = newFrame({
	Name = "TopBar",
	Active = true,
	Size = UDim2.new(1, 0, 0, THEME.TopBarHeight),
	ZIndex = 2,
	Parent = Shell.Window,
})
addPadding(Shell.TopBar, 0, 8, 0, 16)
addList(Shell.TopBar, Enum.FillDirection.Horizontal, 12, { VerticalAlignment = Enum.VerticalAlignment.Center })

do
	local hasLogo, hasTitle, hasSubtitle = BRANDING.Logo ~= "", BRANDING.Title ~= "", BRANDING.Subtitle ~= ""
	if hasLogo or hasTitle or hasSubtitle then
		local brand = newFrame({
			Name = "Brand",
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromScale(0, 1),
			LayoutOrder = 1,
			Parent = Shell.TopBar,
		})
		addList(brand, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
		if hasLogo then
			newImage({
				Name = "Logo",
				Image = BRANDING.Logo,
				ScaleType = Enum.ScaleType.Fit,
				Size = UDim2.fromOffset(30, 30),
				LayoutOrder = 1,
				Parent = brand,
			})
		end
		if hasTitle then
			local title = newLabel({
				Name = "Wordmark",
				Text = BRANDING.Title,
				FontFace = FONT.Bold,
				TextSize = THEME.TextSize.Heading,
				TextTruncate = Enum.TextTruncate.AtEnd,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 22),
				LayoutOrder = 2,
				Parent = brand,
			})
			make("UISizeConstraint", { MaxSize = Vector2.new(220, 22), Parent = title })
		end
		if hasSubtitle then
			newLabel({
				Name = "Product",
				Text = BRANDING.Subtitle,
				FontFace = FONT.SemiBold,
				TextColor3 = THEME.Muted,
				TextSize = THEME.TextSize.Caption,
				AutomaticSize = Enum.AutomaticSize.X,
				Size = UDim2.fromOffset(0, 16),
				LayoutOrder = 3,
				Parent = brand,
			})
		end
		newDivider({ Size = UDim2.fromOffset(1, 18), LayoutOrder = 2, Parent = Shell.TopBar })
	end
end

Shell.PageTitle = newLabel({
	Name = "PageTitle",
	Text = "Home",
	FontFace = FONT.SemiBold,
	TextSize = THEME.TextSize.Title,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Size = UDim2.fromOffset(0, 20),
	LayoutOrder = 3,
	Parent = Shell.TopBar,
})
addFlex(Shell.PageTitle)

Shell.ServerChip = newFrame({
	Name = "ServerChip",
	BackgroundColor3 = THEME.Surface,
	BackgroundTransparency = THEME.SurfaceTransparency,
	Size = UDim2.fromOffset(210, 30),
	LayoutOrder = 4,
	Parent = Shell.TopBar,
})
addPill(Shell.ServerChip)
addStroke(Shell.ServerChip)
newLabel({
	Name = "Caption",
	Text = "SERVER",
	FontFace = FONT.SemiBold,
	TextColor3 = THEME.Muted,
	TextSize = 11,
	Position = UDim2.fromOffset(12, 0),
	Size = UDim2.new(0, 46, 1, 0),
	Parent = Shell.ServerChip,
})
Shell.ServerId = newCopyField({
	Name = "ServerId",
	Text = "…",
	TextSize = THEME.TextSize.Caption,
	Position = UDim2.fromOffset(60, 0),
	Size = UDim2.new(1, -72, 1, 0),
	Parent = Shell.ServerChip,
})

Shell.Clock = newLabel({
	Name = "Clock",
	Text = formatClock(),
	FontFace = FONT.Medium,
	TextColor3 = THEME.Muted,
	TextSize = THEME.TextSize.Small,
	TextXAlignment = Enum.TextXAlignment.Right,
	AutomaticSize = Enum.AutomaticSize.X,
	Size = UDim2.fromOffset(0, 20),
	LayoutOrder = 5,
	Parent = Shell.TopBar,
})

Shell.Close = newIconButton(ICONS.Close, {
	Name = "Close",
	Size = UDim2.fromOffset(34, 34),
	LayoutOrder = 6,
	Parent = Shell.TopBar,
}, "ghost", function()
	fire("CLOSEADMINPANEL")
end, 14)

newDivider({ Name = "TopBarDivider", Position = UDim2.fromOffset(0, THEME.TopBarHeight), ZIndex = 2, Parent = Shell.Window })

-- body: nav rail + content ----------------------------------------------------------------------
Shell.Body = newFrame({
	Name = "Body",
	Position = UDim2.fromOffset(0, THEME.TopBarHeight + 1),
	Size = UDim2.new(1, 0, 1, -(THEME.TopBarHeight + 1)),
	ZIndex = 2,
	Parent = Shell.Window,
})

Shell.Rail = newFrame({ Name = "Rail", Size = UDim2.new(0, THEME.RailWidth, 1, 0), Parent = Shell.Body })
newDivider({
	Name = "RailDivider",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(1, 0),
	Size = UDim2.new(0, 1, 1, 0),
	Parent = Shell.Rail,
})

Shell.Nav = newScroll({ Name = "Nav", ScrollBarThickness = 3, Size = UDim2.new(1, -1, 1, -73), Parent = Shell.Rail })
addPadding(Shell.Nav, 10, 8)
addList(Shell.Nav, nil, 4)

Shell.UserCard = newFrame({
	Name = "UserCard",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0, 1),
	Size = UDim2.new(1, -1, 0, 72),
	Parent = Shell.Rail,
})
newDivider({ Position = UDim2.fromOffset(10, 0), Size = UDim2.new(1, -20, 0, 1), Parent = Shell.UserCard })
Shell.UserAvatar = newAvatar(36, {
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 12, 0.5, 0),
	Parent = Shell.UserCard,
})
Shell.UserText = newFrame({
	Name = "Text",
	AnchorPoint = Vector2.new(0, 0.5),
	Position = UDim2.new(0, 58, 0.5, 0),
	Size = UDim2.new(1, -66, 0, 48),
	Parent = Shell.UserCard,
})
addList(Shell.UserText, nil, 1, { VerticalAlignment = Enum.VerticalAlignment.Center })
Shell.UserDisplayName = newLabel({
	Name = "DisplayName",
	Text = localPlayer.DisplayName,
	FontFace = FONT.SemiBold,
	TextSize = THEME.TextSize.Small,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Size = UDim2.new(1, 0, 0, 16),
	LayoutOrder = 1,
	Parent = Shell.UserText,
})
Shell.UserName = newLabel({
	Name = "Username",
	Text = "@" .. localPlayer.Name,
	TextColor3 = THEME.Muted,
	TextSize = THEME.TextSize.Caption,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Size = UDim2.new(1, 0, 0, 15),
	LayoutOrder = 2,
	Parent = Shell.UserText,
})
Shell.UserRank = newLabel({
	Name = "Rank",
	FontFace = FONT.Medium,
	TextSize = THEME.TextSize.Caption,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Size = UDim2.new(1, 0, 0, 15),
	LayoutOrder = 3,
	Parent = Shell.UserText,
})
setHeadshot(Shell.UserAvatar, localPlayer.UserId)

Shell.Content = newFrame({
	Name = "Content",
	ClipsDescendants = true,
	Position = UDim2.fromOffset(THEME.RailWidth, 0),
	Size = UDim2.new(1, -THEME.RailWidth, 1, 0),
	Parent = Shell.Body,
})

-- shown when the panel data couldn't be (re)loaded
Shell.Banner = newFrame({
	Name = "Banner",
	BackgroundColor3 = THEME.Warning,
	BackgroundTransparency = 0.88,
	Size = UDim2.new(1, 0, 0, 44),
	Visible = false,
	Parent = Shell.Content,
})
addPadding(Shell.Banner, 0, 10, 0, 18)
addList(Shell.Banner, Enum.FillDirection.Horizontal, 12, { VerticalAlignment = Enum.VerticalAlignment.Center })
Shell.BannerText = newLabel({
	Name = "Message",
	TextColor3 = THEME.Warning,
	TextSize = THEME.TextSize.Small,
	TextTruncate = Enum.TextTruncate.AtEnd,
	Size = UDim2.fromOffset(0, 18),
	LayoutOrder = 1,
	Parent = Shell.Banner,
})
addFlex(Shell.BannerText)
Shell.BannerRetry = newButton({
	Name = "Retry",
	Text = "Retry",
	Size = UDim2.fromOffset(0, 30),
	LayoutOrder = 2,
	Parent = Shell.Banner,
}, "secondary", function()
	setButtonEnabled(Shell.BannerRetry, false)
	App.Refresh()
	task.delay(2, function()
		setButtonEnabled(Shell.BannerRetry, true)
	end)
end)

Shell.Pages = newFrame({ Name = "Pages", Parent = Shell.Content })

-- overlays --------------------------------------------------------------------------------------
-- a button (without a handler) so clicks never fall through to the page behind the dialog
Shell.ModalLayer = make("TextButton", {
	Name = "ModalLayer",
	AutoButtonColor = false,
	BackgroundColor3 = THEME.Overlay,
	BackgroundTransparency = THEME.OverlayTransparency,
	BorderSizePixel = 0,
	Selectable = false,
	Size = UDim2.fromScale(1, 1),
	Text = "",
	Visible = false,
	ZIndex = 10,
	Parent = Shell.Window,
}) :: TextButton
addCorner(Shell.ModalLayer, THEME.WindowRadius)

Shell.Toasts = newFrame({
	Name = "Toasts",
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.new(1, -16, 1, -16),
	Size = UDim2.new(0, 300, 1, -(THEME.TopBarHeight + 32)),
	ZIndex = 20,
	Parent = Shell.Window,
})
addList(Shell.Toasts, nil, 8, {
	HorizontalAlignment = Enum.HorizontalAlignment.Right,
	VerticalAlignment = Enum.VerticalAlignment.Bottom,
})

local function setBanner(message: string?)
	Shell.Banner.Visible = message ~= nil
	Shell.BannerText.Text = message or ""
	local offset = if message then 44 else 0
	Shell.Pages.Position = UDim2.fromOffset(0, offset)
	Shell.Pages.Size = UDim2.new(1, 0, 1, -offset)
end

----------------------------------------------------------------
-- loading screen: shown instead of the (still empty) pages until the panel's settings and commands load the first time
----------------------------------------------------------------
local Loading = { Active = false, Failed = false, Phase = 0, StartedAt = 0 }
local LOADING_SLOW_AFTER = 6

Loading.Frame = newFrame({
	Name = "Loading",
	Position = UDim2.fromOffset(0, THEME.TopBarHeight + 1),
	Size = UDim2.new(1, 0, 1, -(THEME.TopBarHeight + 1)),
	Visible = false,
	ZIndex = 3,
	Parent = Shell.Window,
})
do
	local stack = newFrame({
		Name = "Stack",
		AnchorPoint = Vector2.new(0.5, 0.5),
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -48, 0, 0),
		Parent = Loading.Frame,
	})
	make("UISizeConstraint", { MaxSize = Vector2.new(380, math.huge), Parent = stack })
	addList(stack, nil, 12, { HorizontalAlignment = Enum.HorizontalAlignment.Center })
	if BRANDING.Logo ~= "" then
		newImage({
			Name = "Logo",
			Image = BRANDING.Logo,
			ScaleType = Enum.ScaleType.Fit,
			Size = UDim2.fromOffset(72, 72),
			LayoutOrder = 1,
			Parent = stack,
		})
	end
	if BRANDING.Title ~= "" then
		newLabel({
			Name = "Title",
			Text = BRANDING.Title,
			FontFace = FONT.Bold,
			TextSize = THEME.TextSize.Heading,
			TextXAlignment = Enum.TextXAlignment.Center,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(1, 0, 0, 24),
			LayoutOrder = 2,
			Parent = stack,
		})
	end
	local dots = newFrame({ Name = "Dots", Size = UDim2.fromOffset(44, 10), LayoutOrder = 3, Parent = stack })
	addList(dots, Enum.FillDirection.Horizontal, 7, {
		HorizontalAlignment = Enum.HorizontalAlignment.Center,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})
	Loading.Dots = {}
	for index = 1, 3 do
		local dot = newFrame({
			Name = "Dot" .. index,
			BackgroundColor3 = THEME.Accent,
			BackgroundTransparency = 0.6,
			Size = UDim2.fromOffset(8, 8),
			LayoutOrder = index,
			Parent = dots,
		})
		addCorner(dot, 4)
		Loading.Dots[index] = dot
	end
	Loading.Message = newParagraph({
		Name = "Message",
		Text = "Loading the admin panel…",
		TextColor3 = THEME.Muted,
		TextXAlignment = Enum.TextXAlignment.Center,
		LayoutOrder = 4,
		Parent = stack,
	})
	local actions = newFrame({
		Name = "Actions",
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 32),
		LayoutOrder = 5,
		Visible = false,
		Parent = stack,
	})
	addList(actions, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	Loading.Actions = actions
	Loading.Retry = newButton({ Name = "Retry", Text = "Retry", Size = UDim2.fromOffset(0, 32), LayoutOrder = 1, Visible = false, Parent = actions }, "primary", function()
		Loading.RetryLoad()
	end)
	Loading.Continue = newButton({ Name = "Continue", Text = "Continue anyway", Size = UDim2.fromOffset(0, 32), LayoutOrder = 2, Parent = actions }, "secondary", function()
		Loading.Finish()
	end)
end

local function setLoadingMessage(text: string, isError: boolean?)
	Loading.Message.Text = text
	Loading.Message.TextColor3 = if isError then THEME.Warning else THEME.Muted
end

-- one dot lit at a time while loading
local function animateLoadingDots()
	while Loading.Active and gui.Parent ~= nil do
		Loading.Phase = Loading.Phase % 3 + 1
		for index, dot in Loading.Dots do
			dot.BackgroundTransparency = if index == Loading.Phase then 0 else 0.6
		end
		task.wait(0.2)
	end
end

function Loading.Start()
	Loading.Active = true
	Loading.Failed = false
	Shell.Rail.Visible = false
	Shell.Content.Visible = false
	Loading.Frame.Visible = true
	Loading.Actions.Visible = false
	Loading.Retry.Visible = false
	setLoadingMessage("Loading the admin panel…")
	task.spawn(animateLoadingDots)
	local startedAt = os.clock()
	Loading.StartedAt = startedAt
	-- never stuck: after a while the panel can be used with whatever has loaded
	task.delay(LOADING_SLOW_AFTER, function()
		if Loading.Active and not Loading.Failed and Loading.StartedAt == startedAt then
			setLoadingMessage("Still loading… the server may be busy.")
			Loading.Actions.Visible = true
		end
	end)
end

function Loading.Finish()
	if not Loading.Active then
		return
	end
	Loading.Active = false
	Loading.Frame.Visible = false
	Shell.Rail.Visible = true
	Shell.Content.Visible = true
end

function Loading.Fail()
	Loading.Failed = true
	setLoadingMessage("Couldn't load the admin panel. The server may be busy.", true)
	Loading.Retry.Visible = true
	Loading.Actions.Visible = true
end

-- after a load attempt: done once the settings or the commands arrived
function Loading.AfterLoad()
	if not Loading.Active then
		return
	end
	if App.ConfigLoaded or App.CommandsLoaded then
		Loading.Finish()
	else
		Loading.Fail()
	end
end

function Loading.RetryLoad()
	setButtonEnabled(Loading.Retry, false)
	Loading.Failed = false
	setLoadingMessage("Loading the admin panel…")
	task.delay(2, function()
		setButtonEnabled(Loading.Retry, true)
	end)
	-- App.Refresh ends the loading screen (or shows the failure again) when it's done
	task.spawn(App.Refresh)
end

----------------------------------------------------------------
-- toasts (inline feedback, separate from SRX's global notifications)
----------------------------------------------------------------
local TOAST_COLOURS = { info = THEME.Accent, success = THEME.Success, warning = THEME.Warning, danger = THEME.Danger }
local toastCounter = 0

toast = function(message: string, kind: string?)
	toastCounter += 1
	local colour = TOAST_COLOURS[kind or "info"] or THEME.Accent
	local item = newFrame({
		Name = "Toast",
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Background,
		BackgroundTransparency = 0.04,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = toastCounter,
		Parent = Shell.Toasts,
	})
	addCorner(item)
	local outline = addStroke(item, colour, 0.5)
	addPadding(item, 10, 12)
	addList(item, Enum.FillDirection.Horizontal, 10, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local dot = newFrame({
		Name = "Dot",
		BackgroundColor3 = colour,
		BackgroundTransparency = 0,
		Size = UDim2.fromOffset(8, 8),
		LayoutOrder = 1,
		Parent = item,
	})
	addPill(dot)
	local messageLabel = newParagraph({
		Name = "Message",
		Text = message,
		TextSize = THEME.TextSize.Small,
		Size = UDim2.new(1, -18, 0, 0),
		LayoutOrder = 2,
		Parent = item,
	})

	local shown: { Frame } = {}
	for _, child in Shell.Toasts:GetChildren() do
		if child:IsA("Frame") then
			table.insert(shown, child)
		end
	end
	table.sort(shown, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for index = 1, #shown - MAX_TOASTS do
		shown[index]:Destroy()
	end

	task.delay(TOAST_LIFETIME, function()
		if item.Parent == nil then
			return
		end
		tween(item, { BackgroundTransparency = 1 }, 0.25)
		tween(outline, { Transparency = 1 }, 0.25)
		tween(dot, { BackgroundTransparency = 1 }, 0.25)
		tween(messageLabel, { TextTransparency = 1 }, 0.25)
		task.wait(0.3)
		if item.Parent then
			item:Destroy()
		end
	end)
end

----------------------------------------------------------------
-- modal dialog (used by the command form and for help tickets)
----------------------------------------------------------------
local Modal = {
	Connection = nil :: RBXScriptConnection?,
	OnClose = nil :: (() -> ())?,
}

local function closeModal()
	if Modal.Connection then
		Modal.Connection:Disconnect()
		Modal.Connection = nil
	end
	local onClose = Modal.OnClose
	Modal.OnClose = nil
	Shell.ModalLayer.Visible = false
	for _, child in Shell.ModalLayer:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	if onClose then
		onClose()
	end
end

-- returns the scrolling body and the footer (buttons are laid out right to left)
local function openModal(title: string, subtitle: string?): (ScrollingFrame, Frame)
	closeModal()

	local dialog = newFrame({
		Name = "Dialog",
		Active = true,
		AnchorPoint = Vector2.new(0.5, 0.5),
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Background,
		BackgroundTransparency = 0,
		Position = UDim2.fromScale(0.5, 0.5),
		Size = UDim2.new(1, -48, 0, 0),
		Parent = Shell.ModalLayer,
	})
	make("UISizeConstraint", { MaxSize = Vector2.new(560, math.huge), Parent = dialog })
	addCorner(dialog, THEME.WindowRadius)
	addStroke(dialog)
	addList(dialog)

	local header = newFrame({
		Name = "Header",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 1,
		Parent = dialog,
	})
	addPadding(header, 16, 12, 12, 20)
	local _, actions, titleLabel = newHeader(header, title, subtitle)
	titleLabel.FontFace = FONT.Bold
	titleLabel.TextSize = THEME.TextSize.Heading
	titleLabel.Size = UDim2.new(1, 0, 0, 24)
	newIconButton(ICONS.Close, { Name = "Close", Size = UDim2.fromOffset(32, 32), Parent = actions }, "ghost", closeModal, 12)

	local body = newScroll({ Name = "Body", Size = UDim2.new(1, 0, 0, 120), LayoutOrder = 2, Parent = dialog })
	addPadding(body, 4, 20, 16, 20)
	local bodyList = addList(body, nil, 14)

	newDivider({ LayoutOrder = 3, Parent = dialog })
	local footer = newFrame({ Name = "Footer", Size = UDim2.new(1, 0, 0, 60), LayoutOrder = 4, Parent = dialog })
	addPadding(footer, 0, 16)
	addList(footer, Enum.FillDirection.Horizontal, 8, {
		HorizontalAlignment = Enum.HorizontalAlignment.Right,
		VerticalAlignment = Enum.VerticalAlignment.Center,
	})

	-- body grows with its content until the dialog would overflow the window, then scrolls
	local function fit()
		local scale = math.max(Shell.Scale.Scale, 0.01)
		local contentHeight = bodyList.AbsoluteContentSize.Y / scale + 20
		local available = (Shell.ModalLayer.AbsoluteSize.Y - header.AbsoluteSize.Y) / scale - 48 - 61
		body.Size = UDim2.new(1, 0, 0, math.max(72, math.min(contentHeight, available)))
	end
	bodyList:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(fit)
	Modal.Connection = Shell.ModalLayer:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)

	Shell.ModalLayer.Visible = true
	task.defer(fit)
	return body, footer
end

----------------------------------------------------------------
-- navigation
----------------------------------------------------------------
type PageDefinition = {
	Id: string,
	Title: string,
	Icon: string,
	DoubleIcon: boolean?,
	Order: number,
	Frame: GuiObject,
	Available: () -> boolean,
	OnShow: (() -> ())?,
}

type NavPage = PageDefinition & {
	Button: TextButton,
	Indicator: Frame,
	Icon: ImageLabel,
	Label: TextLabel,
	Count: TextLabel,
}

local Nav = {
	Pages = {} :: { [string]: NavPage },
	Order = {} :: { NavPage },
	Current = nil :: string?,
	Collapsed = false,
}

local function tintIcon(icon: ImageLabel, colour: Color3)
	icon.ImageColor3 = colour
	for _, child in icon:GetChildren() do
		if child:IsA("ImageLabel") then
			child.ImageColor3 = colour
		end
	end
end

local function paintNavItem(page: NavPage, hover: boolean?)
	local active = Nav.Current == page.Id
	page.Button.BackgroundTransparency = if active
		then THEME.SurfaceHoverTransparency
		elseif hover then THEME.SurfaceTransparency
		else 1
	page.Indicator.Visible = active
	tintIcon(page.Icon, if active then THEME.Text else THEME.Muted)
	page.Label.TextColor3 = if active then THEME.Text else THEME.Muted
	page.Label.FontFace = if active then FONT.SemiBold else FONT.Medium
end

local function layoutNavItem(page: NavPage)
	if Nav.Collapsed then
		page.Icon.AnchorPoint = Vector2.new(0.5, 0.5)
		page.Icon.Position = UDim2.fromScale(0.5, 0.5)
		page.Label.Visible = false
		page.Count.AnchorPoint = Vector2.new(0, 0)
		page.Count.Position = UDim2.new(0.5, 2, 0, 0)
	else
		page.Icon.AnchorPoint = Vector2.new(0, 0.5)
		page.Icon.Position = UDim2.new(0, 14, 0.5, 0)
		page.Label.Visible = true
		page.Count.AnchorPoint = Vector2.new(1, 0.5)
		page.Count.Position = UDim2.new(1, -8, 0.5, 0)
	end
end

function Nav.Show(id: string)
	local page = Nav.Pages[id]
	if page == nil or not page.Available() then
		-- unknown / no longer permitted: stay put unless the current page is gone too
		local current = if Nav.Current then Nav.Pages[Nav.Current] else nil
		if current and current.Available() then
			return
		end
		page = Nav.Pages.home
	end
	if page == nil then
		return
	end
	Nav.Current = page.Id
	for _, other in Nav.Order do
		other.Frame.Visible = other == page
		paintNavItem(other)
	end
	Shell.PageTitle.Text = page.Title
	local onShow = page.OnShow
	if onShow then
		task.spawn(onShow)
	end
end

function Nav.Register(definition: PageDefinition): NavPage
	local button: TextButton = make("TextButton", {
		Name = definition.Id,
		AutoButtonColor = false,
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		Size = UDim2.new(1, 0, 0, 40),
		LayoutOrder = definition.Order,
		Parent = Shell.Nav,
	})
	addCorner(button)

	local indicator = newFrame({
		Name = "Indicator",
		AnchorPoint = Vector2.new(0, 0.5),
		BackgroundColor3 = THEME.Accent,
		BackgroundTransparency = 0,
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.fromOffset(3, 18),
		Visible = false,
		Parent = button,
	})
	addPill(indicator)

	local icon = newImage({ Name = "Icon", Image = definition.Icon, ImageColor3 = THEME.Muted, Parent = button })
	if definition.DoubleIcon then
		-- two overlapping person glyphs read as "people"
		icon.ImageTransparency = 0.45
		newImage({
			Name = "Front",
			AnchorPoint = Vector2.new(0, 1),
			Image = definition.Icon,
			ImageColor3 = THEME.Muted,
			Position = UDim2.new(-0.35, 0, 1, 2),
			Size = UDim2.fromScale(0.85, 0.85),
			Parent = icon,
		})
	end

	local label = newLabel({
		Name = "Label",
		Text = definition.Title,
		FontFace = FONT.Medium,
		TextColor3 = THEME.Muted,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(44, 0),
		Size = UDim2.new(1, -84, 1, 0),
		Parent = button,
	})
	local count = newBadge("0", THEME.Danger, { Name = "Count", Visible = false, Parent = button })

	local page: NavPage = definition :: any
	page.Button = button
	page.Indicator = indicator
	page.Icon = icon
	page.Label = label
	page.Count = count

	definition.Frame.Visible = false
	definition.Frame.Parent = Shell.Pages

	Nav.Pages[page.Id] = page
	table.insert(Nav.Order, page)
	layoutNavItem(page)
	paintNavItem(page)

	button.MouseEnter:Connect(function()
		paintNavItem(page, true)
	end)
	button.MouseLeave:Connect(function()
		paintNavItem(page, false)
	end)
	button.Activated:Connect(function()
		Nav.Show(page.Id)
	end)

	return page
end

-- in a low window (640x400, phones) the items get a bit lower too, so as few as possible have to be scrolled to: what's
-- further down, and the count on it, is easily missed. (At 32 the smallest window shows seven and half of the next one,
-- which also says that there's more)
function Nav.Fit()
	local count = 0
	for _, page in Nav.Order do
		if page.Button.Visible then
			count += 1
		end
	end
	-- without the top bar, the user card, and the padding and the gaps of the list
	local room = Shell.Holder.AbsoluteSize.Y / math.max(Shell.Scale.Scale, 0.01) - THEME.TopBarHeight - 74 - 20 - 4 * (count - 1)
	local size = UDim2.new(1, 0, 0, math.clamp(math.floor(room / math.max(count, 1)), 32, 40))
	for _, page in Nav.Order do
		page.Button.Size = size
	end
end

function Nav.RefreshAvailability()
	for _, page in Nav.Order do
		page.Button.Visible = page.Available()
	end
	Nav.Fit()
	local current = if Nav.Current then Nav.Pages[Nav.Current] else nil
	if current == nil or not current.Available() then
		Nav.Show("home")
	end
end

function Nav.SetCount(id: string, count: number)
	local page = Nav.Pages[id]
	if page then
		page.Count.Text = if count > 99 then "99+" else tostring(count)
		page.Count.Visible = count > 0
	end
end

function Nav.SetCollapsed(collapsed: boolean)
	Nav.Collapsed = collapsed
	local width = if collapsed then THEME.RailCollapsedWidth else THEME.RailWidth
	Shell.Rail.Size = UDim2.new(0, width, 1, 0)
	Shell.Content.Position = UDim2.fromOffset(width, 0)
	Shell.Content.Size = UDim2.new(1, -width, 1, 0)
	for _, page in Nav.Order do
		layoutNavItem(page)
	end
	Shell.UserText.Visible = not collapsed
	Shell.UserAvatar.AnchorPoint = if collapsed then Vector2.new(0.5, 0.5) else Vector2.new(0, 0.5)
	Shell.UserAvatar.Position = if collapsed then UDim2.fromScale(0.5, 0.5) else UDim2.new(0, 12, 0.5, 0)
end

----------------------------------------------------------------
-- window behaviour: viewport scaling, responsive rail, dragging, intro
----------------------------------------------------------------
local Window = {
	RestPosition = UDim2.fromScale(0.5, 0.5),
	Intro = nil :: Tween?,
	Dragging = false,
	DragInput = nil :: InputObject?,
	DragStart = Vector3.zero,
	DragOrigin = UDim2.fromScale(0.5, 0.5),
	HoveredControls = {} :: { [GuiObject]: boolean },
}

-- keeps the top bar on screen and at least a strip of the window visible horizontally
local function clampWindowPosition(position: UDim2): UDim2
	local screen = gui.AbsoluteSize
	local size = Shell.Holder.AbsoluteSize
	if screen.X <= 0 or screen.Y <= 0 then
		return position
	end
	local margin = 48
	local halfWidth, halfHeight = size.X / 2, size.Y / 2
	local centerX = position.X.Scale * screen.X + position.X.Offset
	local centerY = position.Y.Scale * screen.Y + position.Y.Offset
	centerX = math.clamp(centerX, margin - halfWidth, math.max(margin - halfWidth, screen.X - margin + halfWidth))
	centerY = math.clamp(centerY, halfHeight, math.max(halfHeight, screen.Y - margin + halfHeight))
	return UDim2.new(
		position.X.Scale,
		centerX - position.X.Scale * screen.X,
		position.Y.Scale,
		centerY - position.Y.Scale * screen.Y
	)
end

local function updateViewportScale()
	local viewport = gui.AbsoluteSize
	if viewport.X <= 0 or viewport.Y <= 0 then
		return
	end
	-- shrink the whole window on screens smaller than its minimum size (phones)
	local fit = math.min(
		viewport.X / (THEME.WindowMinSize.X + 24),
		viewport.Y / (THEME.WindowMinSize.Y + 24)
	)
	Shell.Scale.Scale = math.clamp(fit, 0.5, 1)
	Shell.Holder.Position = clampWindowPosition(Shell.Holder.Position)
	Window.RestPosition = Shell.Holder.Position
end

local function updateResponsiveLayout()
	local width = Shell.Holder.AbsoluteSize.X / math.max(Shell.Scale.Scale, 0.01)
	if width <= 0 then
		return
	end
	local collapse = width < THEME.RailCollapseBelow
	if collapse ~= Nav.Collapsed then
		Nav.SetCollapsed(collapse)
	end
	Nav.Fit()
	Shell.ServerChip.Visible = width >= 760
end

local function playIntro()
	if Window.Intro then
		Window.Intro:Cancel()
	end
	local rest = Window.RestPosition
	Shell.Holder.Position = rest + UDim2.fromOffset(0, 14)
	Window.Intro = tween(Shell.Holder, { Position = rest }, 0.22)
end

-- pressing on the server id (to select it) or the close button must not start a drag
for _, control in { Shell.ServerChip, Shell.Close } do
	control.MouseEnter:Connect(function()
		Window.HoveredControls[control] = true
	end)
	control.MouseLeave:Connect(function()
		Window.HoveredControls[control] = nil
	end)
end

Shell.TopBar.InputBegan:Connect(function(input: InputObject)
	local inputType = input.UserInputType
	if inputType ~= Enum.UserInputType.MouseButton1 and inputType ~= Enum.UserInputType.Touch then
		return
	end
	if inputType == Enum.UserInputType.MouseButton1 and next(Window.HoveredControls) ~= nil then
		return
	end
	if Window.Intro then
		Window.Intro:Cancel()
		Window.Intro = nil
	end
	Window.Dragging = true
	Window.DragInput = input
	Window.DragStart = input.Position
	Window.DragOrigin = Shell.Holder.Position
end)

lifetime.add(UserInputService.InputChanged:Connect(function(input: InputObject)
	if not Window.Dragging then
		return
	end
	local inputType = input.UserInputType
	if
		inputType == Enum.UserInputType.MouseMovement
		or (inputType == Enum.UserInputType.Touch and input == Window.DragInput)
	then
		local delta = input.Position - Window.DragStart
		local origin = Window.DragOrigin
		Shell.Holder.Position = clampWindowPosition(
			UDim2.new(origin.X.Scale, origin.X.Offset + delta.X, origin.Y.Scale, origin.Y.Offset + delta.Y)
		)
	end
end))

lifetime.add(UserInputService.InputEnded:Connect(function(input: InputObject)
	if not Window.Dragging then
		return
	end
	if input == Window.DragInput or input.UserInputType == Enum.UserInputType.MouseButton1 then
		Window.Dragging = false
		Window.DragInput = nil
		Window.RestPosition = Shell.Holder.Position
	end
end))

gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateViewportScale)
Shell.Holder:GetPropertyChangedSignal("AbsoluteSize"):Connect(updateResponsiveLayout)

----------------------------------------------------------------
-- data: panel config, commands, command execution
----------------------------------------------------------------
local function readPermissions(raw: any): { [string]: boolean }
	local permissions = {
		AI = false,
		HelpRequests = false,
		CommandConsole = false,
		ManageInfractions = false,
		Notes = false,
		DeleteNotes = false,
		HelpTickets = false,
	}
	if type(raw) == "table" then
		for key in permissions do
			permissions[key] = raw[key] == true
		end
	end
	return permissions
end

local function readWeb(raw: any): { [string]: any }?
	if type(raw) ~= "table" then
		return nil
	end
	return {
		Enabled = raw.Enabled == true,
		Connected = raw.Connected == true,
		Url = asString(raw.Url) or "",
		LastSync = asNumber(raw.LastSync),
		Problem = asString(raw.Problem), -- why connectivity is off (set by the server)
	}
end

-- SRX update info; the server only sends it to the game's owner (nil for everyone else)
local function readUpdate(raw: any): { [string]: any }?
	if type(raw) ~= "table" then
		return nil
	end
	local latest = asString(raw.Latest)
	if latest == "" then
		latest = nil -- no check has finished yet
	end
	return {
		Current = asString(raw.Current) or "",
		Latest = latest,
		Name = asString(raw.Name),
		Url = asString(raw.Url) or "",
		PublishedAt = asString(raw.PublishedAt),
		PreRelease = raw.PreRelease == true and latest ~= nil,
		UpdateAvailable = raw.UpdateAvailable == true and latest ~= nil,
		-- this game runs a newer version than any release
		Ahead = raw.Ahead == true and latest ~= nil,
		CheckedAt = asNumber(raw.CheckedAt),
		NotificationsAllowed = raw.NotificationsAllowed == true,
		NotificationsEnabled = raw.NotificationsEnabled == true,
	}
end

local function readTheme(raw: any): { [string]: any }
	local id = if type(raw) == "table" then asString(raw.Id) or "" else ""
	return {
		Name = if type(raw) == "table" then asString(raw.Name) or "Theme" else "Theme",
		Id = toImageId(id),
		RawId = id, -- sent back to the server exactly as it was received
		Transparency = math.clamp(if type(raw) == "table" then asNumber(raw.Transparency) or 0 else 0, 0, 1),
	}
end

local function fallbackServerId(): string
	if game.JobId ~= "" then
		return game.JobId
	end
	return "Studio"
end

-- a Unix time from the server; it sends 0 when it doesn't know one
function App.ReadTime(value: any): number?
	local unix = asNumber(value)
	return if unix and unix > 0 then unix else nil
end

-- reasons staff can pick in command forms (PresetReasons in the settings)
function App.ReadPresetReasons(raw: any): { any }
	local presets = {}
	if type(raw) ~= "table" then
		return presets
	end
	for _, entry in raw do
		if #presets >= 50 then
			break
		end
		local name = if type(entry) == "table" then trim(asString(entry.Name) or "") else ""
		if name ~= "" then
			local reason = trim(asString(entry.Reason) or "")
			local days = asNumber(entry.Days)
			local commands: { [string]: boolean } = {}
			if type(entry.Commands) == "table" then
				for _, command in entry.Commands do
					local commandName = asString(command)
					if commandName then
						commands[string.lower(commandName)] = true
					end
				end
			end
			table.insert(presets, {
				Name = name,
				Reason = if reason ~= "" then reason else name,
				Days = if days and days >= 1 then math.min(math.floor(days), 36500) else nil, -- nil = permanent
				Commands = commands, -- lower case names of the commands it's for
			})
		end
	end
	return presets
end

function App.DefaultConfig(): { [string]: any }
	return {
		Version = "—",
		ServerId = fallbackServerId(),
		Rank = {
			Id = asNumber(localPlayer:GetAttribute("SRX_RANKID")),
			Name = asString(localPlayer:GetAttribute("SRX_RANKNAME")) or "Unknown rank",
			Colour = asColour(localPlayer:GetAttribute("SRX_RANKCOLOUR"), THEME.Muted),
			CanUsePanel = true,
			IsStaff = localPlayer:GetAttribute("SRX_IS_STAFF") == true,
		},
		Permissions = readPermissions(nil),
		Theme = readTheme(nil),
		Themes = {},
		Prefix = asString(localPlayer:GetAttribute("SRX_PREFIX")) or "!",
		CommandCooldown = 5,
		TextCooldown = 60, -- seconds between two notes, and between two ticket answers, of the same person
		PresetReasons = {},
		UpdateLog = nil,
		Web = nil,
		Update = nil,
	}
end

function App.NormalizeConfig(raw: { [string]: any }): { [string]: any }
	local fallback = App.DefaultConfig()
	local rank = if type(raw.Rank) == "table" then raw.Rank else {}
	local themes = {}
	if type(raw.Themes) == "table" then
		for _, entry in raw.Themes do
			if type(entry) == "table" then
				table.insert(themes, readTheme(entry))
			end
		end
	end
	local updateLog = asString(raw.UpdateLog)
	return {
		Version = asString(raw.Version) or fallback.Version,
		ServerId = asString(raw.ServerId) or fallback.ServerId,
		Rank = {
			Id = asNumber(rank.Id) or fallback.Rank.Id,
			Name = asString(rank.Name) or fallback.Rank.Name,
			Colour = asColour(rank.Colour, fallback.Rank.Colour),
			CanUsePanel = rank.CanUsePanel ~= false,
			IsStaff = rank.IsStaff == true,
		},
		Permissions = readPermissions(raw.Permissions),
		Theme = if type(raw.Theme) == "table" then readTheme(raw.Theme) else fallback.Theme,
		Themes = themes,
		Prefix = asString(raw.Prefix) or fallback.Prefix,
		CommandCooldown = math.clamp(asNumber(raw.CommandCooldown) or fallback.CommandCooldown, 0, 3600),
		TextCooldown = math.clamp(math.ceil(asNumber(raw.TextCooldown) or fallback.TextCooldown), 1, 3600),
		PresetReasons = App.ReadPresetReasons(raw.PresetReasons),
		UpdateLog = if updateLog and updateLog ~= "" then updateLog else nil,
		Web = readWeb(raw.Web),
		Update = readUpdate(raw.Update),
	}
end

-- same order the server uses to map chat arguments: LayoutOrder, then user parameters, then name
local function compareParameters(a: { [string]: any }, b: { [string]: any }): boolean
	if a.LayoutOrder ~= b.LayoutOrder then
		if a.LayoutOrder == nil then
			return false
		end
		if b.LayoutOrder == nil then
			return true
		end
		return a.LayoutOrder < b.LayoutOrder
	end
	if a.IsUser ~= b.IsUser then
		return a.IsUser
	end
	return a.Name < b.Name
end

function App.NormalizeCommands(raw: { any }): { any }
	local list = {}
	for _, entry in raw do
		local name = if type(entry) == "table" then asString(entry.Name) else nil
		if name and name ~= "" then
			local parameters = {}
			if type(entry.Parameters) == "table" then
				for key, parameter in entry.Parameters do
					if type(parameter) == "table" then
						local parameterName = asString(parameter.Name) or (if type(key) == "string" then key else nil)
						if parameterName then
							local class = asString(parameter.Class) or ""
							table.insert(parameters, {
								Name = parameterName,
								Description = asString(parameter.Description) or "",
								Required = parameter.Required == true,
								Class = class,
								IsUser = string.lower(class) == "user",
								LayoutOrder = asNumber(parameter.LayoutOrder),
							})
						end
					end
				end
			end
			table.sort(parameters, compareParameters)

			local aliases = {}
			if type(entry.Aliases) == "table" then
				for _, alias in entry.Aliases do
					local aliasText = asString(alias)
					if aliasText and aliasText ~= "" then
						table.insert(aliases, aliasText)
					end
				end
			end

			local description = asString(entry.Description) or ""
			table.insert(list, {
				Name = name,
				Description = description,
				CrossServer = entry.CrossServer == true,
				Aliases = aliases,
				Parameters = parameters,
				Search = string.lower(name .. " " .. table.concat(aliases, " ") .. " " .. description),
			})
		end
	end
	table.sort(list, function(a, b)
		return string.lower(a.Name) < string.lower(b.Name)
	end)
	return list
end

App.Config = App.DefaultConfig()

function App.FindCommandByName(name: string): any
	local query = string.lower(name)
	for _, command in App.Commands do
		if string.lower(command.Name) == query then
			return command
		end
	end
	return nil
end

-- mirrors the server lookup: exact name, then alias, then a name prefix that matches one command
function App.FindCommand(token: string): any
	local query = string.lower(token)
	if query == "" then
		return nil
	end
	local exact = App.FindCommandByName(query)
	if exact then
		return exact
	end
	for _, command in App.Commands do
		for _, alias in command.Aliases do
			if string.lower(alias) == query then
				return command
			end
		end
	end
	local match, matches = nil, 0
	for _, command in App.Commands do
		if string.sub(string.lower(command.Name), 1, #query) == query then
			match = command
			matches += 1
		end
	end
	return if matches == 1 then match else nil
end

function App.SuggestCommands(query: string): { any }
	local suggestions, partial = {}, {}
	for _, command in App.Commands do
		if string.sub(string.lower(command.Name), 1, #query) == query then
			table.insert(suggestions, command)
		elseif string.find(command.Search, query, 1, true) then
			table.insert(partial, command)
		end
	end
	for _, command in partial do
		table.insert(suggestions, command)
	end
	while #suggestions > 6 do
		table.remove(suggestions)
	end
	return suggestions
end

local function firstUserParameter(command: any): any
	for _, parameter in command.Parameters do
		if parameter.IsUser then
			return parameter
		end
	end
	return nil
end

-- console arguments fill parameters in order; the last (non-player) parameter takes the rest of the line
function App.MapArguments(command: any, words: { string }): { [string]: string }
	local values = {}
	local count = #command.Parameters
	for index, parameter in command.Parameters do
		local wordIndex = index + 1
		if index == count and not parameter.IsUser and #words > wordIndex then
			values[parameter.Name] = table.concat(words, " ", wordIndex)
		else
			values[parameter.Name] = words[wordIndex]
		end
	end
	return values
end

-- every Execute button shows the shared client cooldown
local executeButtons: { [TextButton]: string } = setmetatable({}, { __mode = "k" }) :: any
local shownCooldown = -1

local function paintExecuteButton(target: TextButton, remaining: number)
	if remaining > 0 then
		target.Text = string.format("Wait %ds", remaining)
		setButtonEnabled(target, false)
	else
		target.Text = executeButtons[target] or "Execute"
		setButtonEnabled(target, true)
	end
end

function App.RegisterExecuteButton(target: TextButton, idleText: string)
	executeButtons[target] = idleText
	paintExecuteButton(target, math.ceil(math.max(0, App.CooldownUntil - os.clock())))
end

-- cheap enough to run every frame: only repaints when the shown number of seconds changes
function App.UpdateCooldown()
	local remaining = math.ceil(math.max(0, App.CooldownUntil - os.clock()))
	if remaining == shownCooldown then
		return
	end
	shownCooldown = remaining
	for target in executeButtons do
		if target.Parent then
			paintExecuteButton(target, remaining)
		end
	end
end

-- Mirrors the server's PlayerUtilities.FindPlayer so the panel can say who a typed player value will hit:
-- digits are a user id (and never match part of a name); an exact user id / username in this server wins;
-- otherwise a partial name only counts when exactly ONE player matches (prefix matches first, "contains"
-- matches only when nobody matches the prefix); anything else is looked up as the exact Roblox username / id typed.
-- Returns a description for every value that will NOT resolve to the literal text.
local function riskyTargets(command: any, values: { [string]: string }): { string }
	local problems = {}
	for _, parameter in command.Parameters do
		local value = values[parameter.Name]
		local query = if parameter.IsUser and value then string.lower(value) else ""
		if query ~= "" and query ~= "all" and not string.match(query, "^%d+$") then
			local exact = false
			local prefixMatches, partialMatches = {}, {}
			for _, member in Players:GetPlayers() do
				local name = string.lower(member.Name)
				if name == query then
					exact = true
					break
				elseif string.sub(name, 1, #query) == query then
					table.insert(prefixMatches, member.Name)
				elseif string.find(name, query, 1, true) then
					table.insert(partialMatches, member.Name)
				end
			end
			local matches = if #prefixMatches > 0 then prefixMatches else partialMatches
			table.sort(matches)
			if not exact and #matches == 1 then
				table.insert(problems, string.format('"%s" will target %s', value, matches[1]))
			elseif not exact and #matches > 1 then
				table.insert(
					problems,
					string.format(
						'"%s" matches several players (%s), so it won\'t pick any of them and will look up the Roblox user named exactly "%s" instead',
						value,
						table.concat(matches, ", "),
						value
					)
				)
			end
		end
	end
	return problems
end

App.PendingConfirm = nil :: string?
App.PendingConfirmUntil = 0

function App.ExecuteCommand(command: any, values: { [string]: string }): boolean
	local remaining = App.CooldownUntil - os.clock()
	if remaining > 0 then
		toast(string.format("Please wait %ds before running another command.", math.ceil(remaining)), "warning")
		return false
	end

	local problems = riskyTargets(command, values)
	if #problems > 0 then
		local parts = { command.Name }
		for _, parameter in command.Parameters do
			table.insert(parts, values[parameter.Name] or "")
		end
		local signature = table.concat(parts, "\0")
		if App.PendingConfirm ~= signature or os.clock() > App.PendingConfirmUntil then
			App.PendingConfirm = signature
			App.PendingConfirmUntil = os.clock() + 5
			toast(table.concat(problems, "; ") .. ". Run it again within 5s to send it anyway.", "warning")
			return false
		end
	end
	App.PendingConfirm = nil

	local payload: { [string]: string } = { D_CMD = command.Name }
	for _, parameter in command.Parameters do
		local value = values[parameter.Name]
		if value ~= nil and value ~= "" then
			payload[parameter.Name] = value
		end
	end
	if not fire("CMDACTIVATION", payload) then
		toast("Couldn't send the command - try again.", "danger")
		return false
	end
	App.CooldownUntil = os.clock() + App.Config.CommandCooldown
	App.UpdateCooldown()
	toast("Command sent: " .. command.Name, "success")
	return true
end

-- returns a function that runs `run` a moment after it's called. Calls in the meantime are folded into that run, so a burst
-- of events doesn't become a burst of requests
function App.Fold(seconds: number, run: () -> ()): () -> ()
	local waiting = false
	return function()
		if waiting then
			return
		end
		waiting = true
		task.delay(seconds, function()
			waiting = false
			run()
		end)
	end
end

----------------------------------------------------------------
-- composers: what staff write notes and ticket answers with. The server takes one of each every App.Config.TextCooldown
-- seconds from the same person (Roblox's rule for text that others get to see), so the button counts down to the next one
----------------------------------------------------------------
type TextComposer = {
	Name: string, -- of the button
	Idle: string, -- what the button says while it can be pressed
	Placeholder: string,
	Empty: string, -- said when there's nothing to send yet
	Failed: string, -- said when the server didn't answer
	Request: (text: string, key: any) -> any, -- sends it and returns the server's answer
	Taken: (answer: any, key: any) -> (), -- runs when the server took it...
	Refused: ((key: any) -> ())?, -- ...and when it said no, unless it's only too early

	Key: any, -- the player or the ticket it's written for
	Drafts: { [any]: string }, -- what's written for each of them and not sent yet
	Sending: any, -- the key of what's being sent right now
	ReadyAt: number, -- os.clock() from when the next one can be sent
	Shown: number, -- the seconds on the button
	Locked: boolean,
	Box: TextBox?,
	Button: TextButton?,
}

local Composer = { MaxLength = 500, All = {} :: { TextComposer } }

function Composer.New(options: { [string]: any }): TextComposer
	local composer: any = merge({ Drafts = {}, ReadyAt = 0, Shown = 0, Locked = false }, options)
	table.insert(Composer.All, composer)
	return composer
end

-- how many can be sent, for the line under the text box
function Composer.Pace(): string
	local seconds = App.Config.TextCooldown
	return if seconds == 60 then "one a minute" else string.format("one every %d seconds", seconds)
end

function Composer.SecondsLeft(composer: TextComposer): number
	return math.ceil(math.max(0, composer.ReadyAt - os.clock()))
end

function Composer.Paint(composer: TextComposer)
	local left = Composer.SecondsLeft(composer)
	composer.Shown = left
	local box, target = composer.Box, composer.Button
	if box then
		-- what's being sent can't be changed any more
		box.TextEditable = not composer.Locked and (composer.Sending == nil or composer.Sending ~= composer.Key)
	end
	if target then
		target.Text = if composer.Sending ~= nil
			then "Sending…"
			elseif left > 0 then string.format("Wait %ds", left)
			else composer.Idle
		setButtonEnabled(target, not composer.Locked and composer.Sending == nil and left == 0)
	end
end

-- runs every frame like App.UpdateCooldown: only repaints when the shown number of seconds changes
function Composer.Tick()
	for _, composer in Composer.All do
		if composer.Button and Composer.SecondsLeft(composer) ~= composer.Shown then
			Composer.Paint(composer)
		end
	end
end

-- keeps what's written, so it's still there after the dialog was closed or someone else was looked up
function Composer.Save(composer: TextComposer)
	local box, key = composer.Box, composer.Key
	if box and key ~= nil then
		composer.Drafts[key] = if trim(box.Text) ~= "" then box.Text else nil
	end
end

-- counts characters instead of bytes, like the server
function Composer.Limit(text: string): string
	local length = utf8.len(text)
	if length == nil then
		return string.sub(text, 1, Composer.MaxLength)
	elseif length <= Composer.MaxLength then
		return text
	end
	return string.sub(text, 1, (utf8.offset(text, Composer.MaxLength + 1) or #text + 1) - 1)
end

-- the text box, with a line about it and the number of characters below. The button goes next to those, or into a dialog's
-- footer. Returns the label of that line
function Composer.Build(composer: TextComposer, parent: Instance, order: number, footer: Instance?): TextLabel
	local frame = newFrame({
		Name = "Composer",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order,
		Parent = parent,
	})
	addList(frame, nil, 8)

	local holder, box = newInput({
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 1,
		Parent = frame,
	}, composer.Placeholder)
	addPadding(holder, 10, 12)
	-- grows with what's written in it
	box.AutomaticSize = Enum.AutomaticSize.Y
	box.MultiLine = true
	box.Position = UDim2.fromOffset(0, 0)
	box.Size = UDim2.new(1, 0, 0, 54)
	box.TextWrapped = true
	box.TextYAlignment = Enum.TextYAlignment.Top
	make("UISizeConstraint", { MaxSize = Vector2.new(math.huge, 190), Parent = box })

	local below = newFrame({
		Name = "Below",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = frame,
	})
	addList(below, Enum.FillDirection.Horizontal, 10, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local hint = newParagraph({
		Name = "Hint",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		Size = UDim2.new(1, if footer then -66 else -204, 0, 0), -- the counter, the button and the gaps
		LayoutOrder = 1,
		Parent = below,
	})
	local counter = newLabel({
		Name = "Counter",
		Text = "0/" .. Composer.MaxLength,
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		TextXAlignment = Enum.TextXAlignment.Right,
		Size = UDim2.fromOffset(56, 16),
		LayoutOrder = 2,
		Parent = below,
	})
	composer.Button = newButton({
		Name = composer.Name,
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(128, 36),
		LayoutOrder = 3,
		Parent = footer or below,
	}, "primary", function()
		Composer.Send(composer)
	end)
	composer.Box = box

	box:GetPropertyChangedSignal("Text"):Connect(function()
		local text = box.Text
		local limited = Composer.Limit(text)
		if limited ~= text then
			box.Text = limited -- which runs this again
			return
		end
		local length = utf8.len(text) or #text
		counter.Text = string.format("%d/%d", length, Composer.MaxLength)
		counter.TextColor3 = if length >= Composer.MaxLength then THEME.Warning else THEME.Muted
		if composer.Box == box then
			Composer.Save(composer)
		end
	end)
	Composer.Paint(composer)
	return hint
end

-- who or what is written about from now on; what was already written for it comes back
function Composer.Open(composer: TextComposer, key: any)
	-- signals can be deferred, so the last key presses may not have been saved yet
	Composer.Save(composer)
	composer.Key = key
	if composer.Box then
		composer.Box.Text = composer.Drafts[key] or ""
	end
	Composer.Paint(composer)
end

-- the dialog with the text box is gone
function Composer.Detach(composer: TextComposer)
	Composer.Save(composer)
	composer.Key = nil
	composer.Box = nil
	composer.Button = nil
end

function Composer.Send(composer: TextComposer)
	local box, key = composer.Box, composer.Key
	if box == nil or key == nil or composer.Locked or composer.Sending ~= nil or Composer.SecondsLeft(composer) > 0 then
		return
	end
	local text = trim(box.Text)
	if text == "" then
		toast(composer.Empty, "warning")
		return
	end
	composer.Sending = key
	Composer.Paint(composer)
	local answer = composer.Request(text, key)
	composer.Sending = nil

	local reply: { [string]: any } = if type(answer) == "table" then answer else {}
	local taken = reply.Ok == true
	local wait = asNumber(reply.Wait) or 0
	if taken then
		composer.ReadyAt = os.clock() + App.Config.TextCooldown
		composer.Drafts[key] = nil
		-- the box can be another ticket's (or about someone else) by now
		if composer.Box and composer.Key == key then
			composer.Box.Text = ""
		end
	else
		if wait > 0 then
			composer.ReadyAt = os.clock() + math.min(wait, 3600)
		end
		local message = asString(reply.Message)
		toast(if message and message ~= "" then message else composer.Failed, "warning")
	end
	Composer.Paint(composer)
	if taken then
		composer.Taken(reply, key)
	elseif composer.Refused and type(answer) == "table" and wait <= 0 then
		composer.Refused(key)
	end
end

----------------------------------------------------------------
-- page: home
----------------------------------------------------------------
do
	local page = newScroll({ Name = "Home" })
	addPadding(page, THEME.PagePadding)
	addList(page, nil, 16)
	HomePage.Frame = page

	local intro = newFrame({
		Name = "Intro",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 1,
		Parent = page,
	})
	addList(intro, nil, 4)
	HomePage.Greeting = newLabel({
		Name = "Greeting",
		FontFace = FONT.Bold,
		TextSize = THEME.TextSize.Display,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 28),
		LayoutOrder = 1,
		Parent = intro,
	})
	newParagraph({
		Text = "Here's what's happening in this server.",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		LayoutOrder = 2,
		Parent = intro,
	})

	-- SRX update (only the game's owner gets update info from the server)
	HomePage.ReleaseCard = newCard({ Name = "SRXUpdate", Visible = false, LayoutOrder = 2, Parent = page })
	local releaseStroke = HomePage.ReleaseCard:FindFirstChildOfClass("UIStroke")
	if releaseStroke then
		releaseStroke.Color = THEME.Accent
		releaseStroke.Transparency = 0.45
	end
	addList(HomePage.ReleaseCard, nil, 10)
	local _, releaseActions = newHeader(HomePage.ReleaseCard, "Update available", "Only you can see this, as the game's owner.", 1)
	HomePage.ReleaseBadge = newBadge("", THEME.Accent, { Name = "Version", Parent = releaseActions })
	HomePage.ReleaseText = newParagraph({ Name = "Text", RichText = true, LayoutOrder = 2, Parent = HomePage.ReleaseCard })
	HomePage.ReleaseDetails = newParagraph({
		Name = "Details",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		LayoutOrder = 3,
		Parent = HomePage.ReleaseCard,
	})
	HomePage.ReleaseUrlRow = newFrame({
		Name = "Url",
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 36),
		LayoutOrder = 4,
		Parent = HomePage.ReleaseCard,
	})
	addCorner(HomePage.ReleaseUrlRow)
	addStroke(HomePage.ReleaseUrlRow)
	HomePage.ReleaseUrl = newCopyField({
		Name = "Link",
		TextColor3 = THEME.Accent,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Parent = HomePage.ReleaseUrlRow,
	})
	newParagraph({
		Name = "Note",
		Text = "Links can't be opened in-game: select the link and copy it into your browser.",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		LayoutOrder = 5,
		Parent = HomePage.ReleaseCard,
	})

	local stats = newFrame({
		Name = "Stats",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 3,
		Parent = page,
	})
	local grid: UIGridLayout = make("UIGridLayout", {
		CellPadding = UDim2.fromOffset(THEME.Gap, THEME.Gap),
		CellSize = UDim2.new(0.25, -9, 0, 84),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = stats,
	})
	stats:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local width = stats.AbsoluteSize.X / math.max(Shell.Scale.Scale, 0.01)
		local columns = if width >= 600 then 4 else 2
		grid.CellSize = UDim2.new(1 / columns, -THEME.Gap * (columns - 1) / columns, 0, 84)
	end)

	local function statCard(order: number, caption: string): TextLabel
		local card = newCard({ Name = caption, AutomaticSize = Enum.AutomaticSize.None, LayoutOrder = order, Parent = stats }, 14)
		addList(card, nil, 6)
		newLabel({
			Name = "Caption",
			Text = string.upper(caption),
			FontFace = FONT.SemiBold,
			TextColor3 = THEME.Muted,
			TextSize = 11,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(1, 0, 0, 14),
			LayoutOrder = 1,
			Parent = card,
		})
		return newLabel({
			Name = "Value",
			Text = "—",
			FontFace = FONT.Bold,
			TextSize = THEME.TextSize.Display,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(1, 0, 0, 28),
			LayoutOrder = 2,
			Parent = card,
		})
	end

	HomePage.PlayersValue = statCard(1, "Players online")
	HomePage.StaffValue = statCard(2, "Staff online")
	HomePage.UptimeValue = statCard(3, "Server uptime")
	HomePage.RankValue = statCard(4, "Your rank")

	local quick = newCard({ Name = "QuickActions", LayoutOrder = 4, Parent = page })
	addList(quick, nil, 12)
	newHeader(quick, "Quick actions", "Your most used commands.", 1)
	HomePage.QuickGrid = newFrame({
		Name = "Buttons",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = quick,
	})
	make("UIGridLayout", {
		CellPadding = UDim2.fromOffset(8, 8),
		CellSize = UDim2.fromOffset(168, 38),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = HomePage.QuickGrid,
	})
	HomePage.QuickState = newStateView(quick, 3)
	HomePage.QuickState.Set("loading", "Loading quick actions…")

	HomePage.UpdateCard = newCard({ Name = "UpdateLog", Visible = false, LayoutOrder = 5, Parent = page })
	addList(HomePage.UpdateCard, nil, 10)
	newHeader(HomePage.UpdateCard, "Update log", nil, 1)
	HomePage.UpdateText = newParagraph({ Name = "Text", RichText = true, LayoutOrder = 2, Parent = HomePage.UpdateCard })

	HomePage.WebCard = newCard({ Name = "WebPanel", Visible = false, LayoutOrder = 6, Parent = page })
	addList(HomePage.WebCard, nil, 10)
	local _, webActions = newHeader(HomePage.WebCard, "Web panel", "Moderate this experience from your browser.", 1)
	HomePage.WebStatus = newBadge("Disabled", THEME.Muted, { Name = "Status", Parent = webActions })
	HomePage.WebUrlRow = newFrame({
		Name = "Url",
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 36),
		LayoutOrder = 2,
		Parent = HomePage.WebCard,
	})
	addCorner(HomePage.WebUrlRow)
	addStroke(HomePage.WebUrlRow)
	HomePage.WebUrl = newCopyField({
		Name = "Link",
		TextColor3 = THEME.Accent,
		Position = UDim2.fromOffset(12, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Parent = HomePage.WebUrlRow,
	})
	HomePage.WebNote = newParagraph({
		Name = "Note",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		LayoutOrder = 3,
		Parent = HomePage.WebCard,
	})
end

HomePage.UptimeBase = nil :: number?
HomePage.UptimeClock = 0
HomePage.QuickToken = 0
HomePage.QuickScheduled = false

function HomePage.RenderGreeting()
	HomePage.Greeting.Text = greeting() .. ", " .. localPlayer.DisplayName
end

function HomePage.RefreshCounts(leaving: Player?)
	local playerCount, staffCount = 0, 0
	for _, member in Players:GetPlayers() do
		if member ~= leaving then
			playerCount += 1
			if member:GetAttribute("SRX_IS_STAFF") then
				staffCount += 1
			end
		end
	end
	HomePage.PlayersValue.Text = tostring(playerCount)
	HomePage.StaffValue.Text = tostring(staffCount)
end

function HomePage.TickUptime()
	local base = HomePage.UptimeBase
	HomePage.UptimeValue.Text = if base then formatDuration(base + os.clock() - HomePage.UptimeClock) else "—"
end

function HomePage.LoadUptime()
	local uptime = asNumber(invoke("GETSERVERUPTIME"))
	if uptime then
		HomePage.UptimeBase = uptime
		HomePage.UptimeClock = os.clock()
	end
	HomePage.TickUptime()
end

function HomePage.RenderRank()
	local rank = App.Config.Rank
	HomePage.RankValue.Text = rank.Name
	HomePage.RankValue.TextColor3 = rank.Colour
end

function HomePage.RenderUpdateLog()
	local text = App.Config.UpdateLog
	HomePage.UpdateCard.Visible = text ~= nil
	HomePage.UpdateText.Text = text or ""
end

function HomePage.RenderWeb()
	local web = App.Config.Web
	if web == nil then
		HomePage.WebCard.Visible = false
		return
	end
	HomePage.WebCard.Visible = true
	HomePage.WebUrl.Text = web.Url
	HomePage.WebUrlRow.Visible = web.Url ~= ""
	local problem = if web.Problem and web.Problem ~= ""
		then string.upper(string.sub(web.Problem, 1, 1)) .. string.sub(web.Problem, 2)
		else nil
	if not web.Enabled then
		setBadge(HomePage.WebStatus, "Disabled", THEME.Muted)
		HomePage.WebNote.Text = problem or "The web panel is turned off for this experience."
	elseif web.Connected then
		setBadge(HomePage.WebStatus, "Connected", THEME.Success)
		HomePage.WebNote.Text = if web.LastSync
			then "Last synced " .. formatDateTime(web.LastSync) .. "."
			else "This server is linked to the web panel."
	else
		setBadge(HomePage.WebStatus, "Not connected", THEME.Warning)
		HomePage.WebNote.Text = problem or "This server isn't linked to the web panel right now."
	end
end

function HomePage.RenderRelease()
	local update = App.Config.Update
	local latest = if update and update.UpdateAvailable then update.Latest else nil
	if update == nil or latest == nil then
		HomePage.ReleaseCard.Visible = false
		return
	end
	HomePage.ReleaseCard.Visible = true
	HomePage.ReleaseBadge.Text = "SRX " .. latest
	HomePage.ReleaseText.Text = string.format(
		"<b>SRX %s</b>%s is out, and this game runs <b>%s</b>. To install it, update the SRX package in Studio "
			.. "(or get the new model from the GitHub release) and publish the game.",
		escapeRichText(latest),
		if update.PreRelease then " (a pre-release)" else "",
		escapeRichText(if update.Current ~= "" then update.Current else "an older version")
	)

	local name = update.Name
	if name == "" or name == latest or name == "v" .. latest then
		name = nil -- the release is just named after its version
	end
	local released = formatIsoDate(update.PublishedAt)
	local details = ""
	if name and released then
		details = name .. " · released " .. released
	elseif name then
		details = name
	elseif released then
		details = "Released " .. released
	end
	HomePage.ReleaseDetails.Text = details
	HomePage.ReleaseDetails.Visible = details ~= ""
	HomePage.ReleaseUrl.Text = update.Url
	HomePage.ReleaseUrlRow.Visible = update.Url ~= ""
end

function HomePage.RefreshQuickActions()
	HomePage.QuickToken += 1
	local token = HomePage.QuickToken
	local result = invoke("GETMOSTUSEDCMDS", QUICK_ACTION_COUNT)
	if token ~= HomePage.QuickToken then
		return
	end
	for _, child in HomePage.QuickGrid:GetChildren() do
		if child:IsA("GuiButton") then
			child:Destroy()
		end
	end
	if type(result) ~= "table" then
		HomePage.QuickState.Set("error", "Couldn't load your quick actions.", HomePage.RefreshQuickActions)
		return
	end
	local added = 0
	for index, entry in result do
		local command = if type(entry) == "table" then App.FindCommandByName(asString(entry.Command) or "") else nil
		if command then
			added += 1
			local uses = asNumber(entry.Uses)
			local usesText = if uses
				then string.format('  <font color="%s">×%d</font>', toHex(THEME.Muted), math.floor(uses))
				else ""
			newButton({
				Name = command.Name,
				AutomaticSize = Enum.AutomaticSize.None,
				RichText = true,
				Text = escapeRichText(command.Name) .. usesText,
				TextTruncate = Enum.TextTruncate.AtEnd,
				LayoutOrder = if type(index) == "number" then index else added,
				Parent = HomePage.QuickGrid,
			}, "secondary", function()
				CommandsPage.OpenForm(command)
			end)
		end
	end
	if added == 0 then
		HomePage.QuickState.Set("empty", "Commands you run most often will show up here.")
	else
		HomePage.QuickState.Set(nil)
	end
end

-- "qactupdate" arrives after every command; coalesce bursts into one request
function HomePage.ScheduleQuickActions()
	if HomePage.QuickScheduled then
		return
	end
	HomePage.QuickScheduled = true
	task.delay(0.75, function()
		HomePage.QuickScheduled = false
		HomePage.RefreshQuickActions()
	end)
end

----------------------------------------------------------------
-- page: commands (list, command form, console)
----------------------------------------------------------------
CommandsPage.Cards = {} :: { { Command: any, Card: TextButton } }
CommandsPage.ActiveTab = "list"
CommandsPage.RecentCount = 0
CommandsPage.SuggestionList = {} :: { any }
CommandsPage.FormCommand = nil :: string?

do
	local page = newFrame({ Name = "Commands" })
	addPadding(page, THEME.PagePadding)
	CommandsPage.Frame = page

	local toolbar = newFrame({ Name = "Toolbar", Size = UDim2.new(1, 0, 0, 38), Parent = page })
	addList(toolbar, Enum.FillDirection.Horizontal, 12, { VerticalAlignment = Enum.VerticalAlignment.Center })
	CommandsPage.Tabs = newSegmented({
		{ Id = "list", Label = "Commands" },
		{ Id = "console", Label = "Console" },
	}, function(id: string)
		CommandsPage.ShowTab(id)
	end, { Size = UDim2.fromOffset(0, 38), LayoutOrder = 1, Parent = toolbar })
	CommandsPage.Tabs.Set("list")

	local searchHolder, searchBox = newInput({ Size = UDim2.fromOffset(0, 38), LayoutOrder = 2, Parent = toolbar }, "Search commands…")
	addFlex(searchHolder)
	CommandsPage.SearchHolder = searchHolder
	CommandsPage.Search = searchBox
	CommandsPage.CountLabel = newLabel({
		Name = "Count",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 3,
		Parent = toolbar,
	})
	searchBox:GetPropertyChangedSignal("Text"):Connect(function()
		CommandsPage.ApplyFilter()
	end)

	CommandsPage.List = newScroll({
		Name = "List",
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.new(1, 0, 1, -54),
		Parent = page,
	})
	addList(CommandsPage.List, nil, 8)
	addPadding(CommandsPage.List, 0, 8, 4, 0)
	CommandsPage.ListState = newStateView(CommandsPage.List, -1)
	CommandsPage.ListState.Set("loading", "Loading commands…")

	-- console ------------------------------------------------------------------------------------
	CommandsPage.Console = newScroll({
		Name = "Console",
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.new(1, 0, 1, -54),
		Visible = false,
		Parent = page,
	})
	addList(CommandsPage.Console, nil, 12)
	addPadding(CommandsPage.Console, 0, 8, 4, 0)

	local promptCard = newCard({ Name = "Prompt", LayoutOrder = 1, Parent = CommandsPage.Console })
	addList(promptCard, nil, 10)
	newHeader(
		promptCard,
		"Command console",
		"Type a command followed by its arguments, e.g. ban Builderman Exploiting. Tab completes the command name; the last parameter takes the rest of the line.",
		1
	)

	local inputRow = newFrame({ Name = "InputRow", Size = UDim2.new(1, 0, 0, 40), LayoutOrder = 2, Parent = promptCard })
	addList(inputRow, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local consoleHolder, consoleBox = newInput({ Size = UDim2.fromOffset(0, 40), LayoutOrder = 1, Parent = inputRow }, "command arguments…")
	addFlex(consoleHolder)
	newImage({
		Name = "Glyph",
		Image = ICONS.Console,
		ImageColor3 = THEME.Muted,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Size = UDim2.fromOffset(16, 16),
		Parent = consoleHolder,
	})
	consoleBox.Position = UDim2.fromOffset(38, 0)
	consoleBox.Size = UDim2.new(1, -50, 1, 0)
	CommandsPage.ConsoleBox = consoleBox

	local runButton = newButton({
		Name = "Execute",
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(112, 40),
		LayoutOrder = 2,
		Parent = inputRow,
	}, "primary", function()
		CommandsPage.RunConsole()
	end)
	App.RegisterExecuteButton(runButton, "Execute")

	CommandsPage.Suggestions = newFrame({
		Name = "Suggestions",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		Visible = false,
		LayoutOrder = 3,
		Parent = promptCard,
	})
	addList(CommandsPage.Suggestions, nil, 2)

	CommandsPage.Hint = newParagraph({
		Name = "Hint",
		RichText = true,
		TextSize = THEME.TextSize.Small,
		LayoutOrder = 4,
		Parent = promptCard,
	})
	CommandsPage.HintDetail = newParagraph({
		Name = "Detail",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		LayoutOrder = 5,
		Parent = promptCard,
	})

	local recentCard = newCard({ Name = "Recent", LayoutOrder = 2, Parent = CommandsPage.Console })
	addList(recentCard, nil, 10)
	newHeader(recentCard, "Recent", "Commands sent from this console.", 1)
	CommandsPage.Recent = newFrame({
		Name = "Lines",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = recentCard,
	})
	addList(CommandsPage.Recent, nil, 4)
	CommandsPage.RecentEmpty = newLabel({
		Name = "Empty",
		Text = "Nothing sent yet.",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		LayoutOrder = 1,
		Parent = CommandsPage.Recent,
	})

	consoleBox:GetPropertyChangedSignal("Text"):Connect(function()
		local text = consoleBox.Text
		if string.find(text, "\t", 1, true) then
			-- Tab accepts the first suggestion while the command name is being typed
			local cleaned = string.gsub(text, "\t", "")
			local first = CommandsPage.SuggestionList[1]
			if first and not string.find(cleaned, "%s") then
				consoleBox.Text = first.Name .. " "
			else
				consoleBox.Text = cleaned
			end
			consoleBox.CursorPosition = #consoleBox.Text + 1
			return
		end
		CommandsPage.UpdateConsole()
	end)
	consoleBox.Focused:Connect(function()
		CommandsPage.UpdateConsole()
	end)
	consoleBox.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			CommandsPage.RunConsole()
		end
		task.delay(0.3, function()
			if not consoleBox:IsFocused() then
				CommandsPage.Suggestions.Visible = false
			end
		end)
	end)
end

function CommandsPage.CreateCard(command: any, order: number): TextButton
	local card: TextButton = make("TextButton", {
		Name = command.Name,
		AutoButtonColor = false,
		AutomaticSize = Enum.AutomaticSize.Y,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
		Text = "",
		LayoutOrder = order,
		Parent = CommandsPage.List,
	})
	addCorner(card, THEME.CardRadius)
	addPadding(card, 14, 16)
	styleButton(card, "secondary")
	addList(card, nil, 6)

	local titleRow = newFrame({ Name = "Title", Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 1, Parent = card })
	addList(titleRow, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	newLabel({
		Name = "Name",
		Text = command.Name,
		FontFace = FONT.SemiBold,
		TextSize = THEME.TextSize.Title,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 22),
		LayoutOrder = 1,
		Parent = titleRow,
	})
	if command.CrossServer then
		newBadge("Cross-server", THEME.Accent, { LayoutOrder = 2, Parent = titleRow })
	end
	local parameterCount = #command.Parameters
	newBadge(
		if parameterCount == 1 then "1 parameter" else tostring(parameterCount) .. " parameters",
		THEME.Muted,
		{ LayoutOrder = 3, Parent = titleRow }
	)
	local spacer = newFrame({ Name = "Spacer", Size = UDim2.fromOffset(0, 1), LayoutOrder = 4, Parent = titleRow })
	addFlex(spacer)
	newLabel({
		Name = "Run",
		Text = "Run",
		FontFace = FONT.SemiBold,
		TextColor3 = THEME.Accent,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 5,
		Parent = titleRow,
	})

	newParagraph({
		Name = "Description",
		Text = if command.Description ~= "" then command.Description else "No description.",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		LayoutOrder = 2,
		Parent = card,
	})
	if #command.Aliases > 0 then
		newParagraph({
			Name = "Aliases",
			Text = "Aliases: " .. table.concat(command.Aliases, ", "),
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Caption,
			LayoutOrder = 3,
			Parent = card,
		})
	end

	card.Activated:Connect(function()
		CommandsPage.OpenForm(command)
	end)
	return card
end

function CommandsPage.Render()
	for _, entry in CommandsPage.Cards do
		entry.Card:Destroy()
	end
	table.clear(CommandsPage.Cards)
	for index, command in App.Commands do
		table.insert(CommandsPage.Cards, { Command = command, Card = CommandsPage.CreateCard(command, index) })
	end
	CommandsPage.ApplyFilter()
	CommandsPage.UpdateConsole()
end

function CommandsPage.ApplyFilter()
	local query = string.lower(trim(CommandsPage.Search.Text))
	local shown = 0
	for _, entry in CommandsPage.Cards do
		local visible = lowerContains(entry.Command.Search, query)
		entry.Card.Visible = visible
		if visible then
			shown += 1
		end
	end
	local total = #CommandsPage.Cards
	CommandsPage.CountLabel.Text = if query == "" then tostring(total) .. " total" else string.format("%d of %d", shown, total)

	if total == 0 then
		if App.CommandsLoaded then
			CommandsPage.ListState.Set("empty", "You don't have access to any commands.")
		elseif not App.LoadAttempted then
			CommandsPage.ListState.Set("loading", "Loading commands…")
		else
			CommandsPage.ListState.Set("error", "Couldn't load your commands.", App.Refresh)
		end
	elseif shown == 0 then
		CommandsPage.ListState.Set("empty", "No commands match your search.")
	else
		CommandsPage.ListState.Set(nil)
	end
end

function CommandsPage.ShowTab(id: string)
	local console = id == "console" and App.Config.Permissions.CommandConsole
	CommandsPage.ActiveTab = if console then "console" else "list"
	CommandsPage.List.Visible = not console
	CommandsPage.Console.Visible = console
	CommandsPage.SearchHolder.Visible = not console
	CommandsPage.CountLabel.Visible = not console
	CommandsPage.Tabs.Set(CommandsPage.ActiveTab)
	if console then
		CommandsPage.UpdateConsole()
	end
end

function CommandsPage.RefreshAvailability()
	local allowed = App.Config.Permissions.CommandConsole
	CommandsPage.Tabs.Frame.Visible = allowed
	if not allowed and CommandsPage.ActiveTab == "console" then
		CommandsPage.ShowTab("list")
	end
end

type Picker = {
	Name: string, -- of the list
	TitleInset: number, -- where the titles start (players have their avatar in front of them)
	TitleWidth: number, -- the share of a row they get; the rest is for the subtitles
	Find: (query: string) -> { any }, -- the rows for what's typed: { Name, Title, Subtitle, UserId? }
	Pick: (entry: any) -> (),
	Empty: string?, -- said when nothing matches; without it, the list hides then
}

-- inline list under a parameter's box to pick its value from, with a button to open it. It also opens when the box is
-- focused, and only shows what matches the text in it
function CommandsPage.AttachPicker(field: Frame, holder: Frame, box: TextBox, picker: Picker)
	box.Size = UDim2.new(1, -60, 1, 0)

	local list = newScroll({
		Name = picker.Name,
		BackgroundColor3 = THEME.Background,
		BackgroundTransparency = 0,
		Size = UDim2.new(1, 0, 0, 0),
		Visible = false,
		LayoutOrder = 3, -- between the box and its error
		Parent = field,
	})
	addCorner(list)
	addStroke(list)
	addPadding(list, 4)
	addList(list, nil, 2)

	local isOpen = false -- also while it's hidden because nothing matches
	local timesOpened = 0

	local function close()
		isOpen = false
		list.Visible = false
	end

	local function show(query: string)
		for _, child in list:GetChildren() do
			if child:IsA("GuiObject") then
				child:Destroy()
			end
		end
		local entries = picker.Find(query)
		for index, entry in entries do
			local row: TextButton = make("TextButton", {
				Name = entry.Name,
				AutoButtonColor = false,
				BorderSizePixel = 0,
				Text = "",
				Size = UDim2.new(1, 0, 0, 34),
				LayoutOrder = index,
				Parent = list,
			})
			addCorner(row, 6)
			styleButton(row, "ghost")
			if entry.UserId then
				local face = newAvatar(24, {
					AnchorPoint = Vector2.new(0, 0.5),
					Position = UDim2.new(0, 8, 0.5, 0),
					Parent = row,
				})
				setHeadshot(face, entry.UserId)
			end
			newLabel({
				Name = "Title",
				Text = entry.Title,
				FontFace = FONT.Medium,
				TextSize = THEME.TextSize.Small,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Position = UDim2.fromOffset(picker.TitleInset, 0),
				Size = UDim2.new(picker.TitleWidth, -picker.TitleInset, 1, 0),
				Parent = row,
			})
			newLabel({
				Name = "Subtitle",
				Text = entry.Subtitle,
				TextColor3 = THEME.Muted,
				TextSize = THEME.TextSize.Caption,
				TextTruncate = Enum.TextTruncate.AtEnd,
				TextXAlignment = Enum.TextXAlignment.Right,
				AnchorPoint = Vector2.new(1, 0),
				Position = UDim2.new(1, -10, 0, 0),
				Size = UDim2.new(1 - picker.TitleWidth, -10, 1, 0),
				Parent = row,
			})
			row.Activated:Connect(function()
				close()
				picker.Pick(entry)
			end)
		end

		if #entries == 0 and picker.Empty then
			newLabel({
				Name = "Empty",
				Text = picker.Empty,
				TextColor3 = THEME.Muted,
				TextSize = THEME.TextSize.Caption,
				TextTruncate = Enum.TextTruncate.AtEnd,
				Size = UDim2.new(1, 0, 0, 30),
				Parent = list,
			})
		end
		list.Size = UDim2.new(1, 0, 0, math.min(math.max(#entries, 1), 5) * 36 + 8)
		list.Visible = #entries > 0 or picker.Empty ~= nil
	end

	local function refresh()
		show(string.lower(trim(box.Text)))
	end

	local function open()
		timesOpened += 1
		isOpen = true
		refresh()
	end

	local toggle: TextButton = make("TextButton", {
		Name = "Pick",
		AnchorPoint = Vector2.new(1, 0.5),
		BorderSizePixel = 0,
		FontFace = FONT.Medium,
		Position = UDim2.new(1, -4, 0.5, 0),
		Size = UDim2.fromOffset(44, 30),
		Text = "▾",
		TextSize = THEME.TextSize.Body,
		Parent = holder,
	})
	addCorner(toggle, 6)
	styleButton(toggle, "ghost")
	toggle.Activated:Connect(function()
		if list.Visible then
			close()
			return
		end
		open()
		if not list.Visible then
			show("") -- nothing matches what's typed, but this button is a clear request for the list
		end
	end)

	box.Focused:Connect(open)
	box:GetPropertyChangedSignal("Text"):Connect(function()
		if isOpen then
			refresh()
		end
	end)
	box.FocusLost:Connect(function()
		-- delay so a tap on a list entry still registers before the list hides
		local opened = timesOpened
		task.delay(0.3, function()
			if timesOpened == opened and not box:IsFocused() then
				close()
			end
		end)
	end)
end

-- online players (+ "all") for a player parameter
function CommandsPage.AttachPlayerPicker(field: Frame, holder: Frame, box: TextBox)
	CommandsPage.AttachPicker(field, holder, box, {
		Name = "Players",
		TitleInset = 40,
		TitleWidth = 0.5,
		Empty = "No players match - the typed name will be sent as-is.",
		Find = function(query: string)
			local entries = {}
			if lowerContains("all", query) then
				table.insert(entries, { Name = "all", Title = "all", Subtitle = "Everyone in this server" })
			end
			local members = Players:GetPlayers()
			table.sort(members, function(a, b)
				return string.lower(a.Name) < string.lower(b.Name)
			end)
			for _, member in members do
				if lowerContains(member.Name, query) or lowerContains(member.DisplayName, query) then
					table.insert(entries, {
						Name = member.Name,
						Title = member.DisplayName,
						Subtitle = "@" .. member.Name,
						UserId = member.UserId,
					})
				end
			end
			return entries
		end,
		Pick = function(entry: any)
			box.Text = entry.Name
		end,
	})
end

function CommandsPage.FindParameter(parameters: { any }, name: string): number?
	for index, parameter in parameters do
		if string.upper(parameter.Name) == name then
			return index
		end
	end
	return nil
end

-- the game's preset reasons for a command, if it has a REASON to put them in
function CommandsPage.PresetsFor(command: any): { any }
	local presets = {}
	if CommandsPage.FindParameter(command.Parameters, "REASON") then
		for _, preset in App.Config.PresetReasons do
			if preset.Commands[string.lower(command.Name)] then
				table.insert(presets, preset)
			end
		end
	end
	return presets
end

-- the parameters in the order the form has them: with presets, the DURATION they fill in is right under the REASON, as
-- further down it's out of sight in small windows
function CommandsPage.FormParameters(command: any, hasPresets: boolean): { any }
	local parameters = table.clone(command.Parameters)
	local duration = if hasPresets then CommandsPage.FindParameter(parameters, "DURATION") else nil
	if duration then
		local parameter = table.remove(parameters, duration)
		local reason = CommandsPage.FindParameter(parameters, "REASON") or #parameters
		table.insert(parameters, reason + 1, parameter)
	end
	return parameters
end

-- scrolls a dialog so that all of a field in it can be seen
function CommandsPage.Reveal(frame: Frame)
	task.delay(0.05, function() -- once its layout is up to date
		local body = frame.Parent
		if body and body:IsA("ScrollingFrame") then
			local above = body.AbsolutePosition.Y - frame.AbsolutePosition.Y
			local below = frame.AbsoluteSize.Y - above - body.AbsoluteWindowSize.Y
			local moved = if above > 0 then -above elseif below > 0 then below else 0
			body.CanvasPosition += Vector2.new(0, moved / math.max(Shell.Scale.Scale, 0.01))
		end
	end)
end

-- lets someone pick one of the presets for a command's REASON. That also fills in for how long, if there's a DURATION
function CommandsPage.AttachReasonPicker(fields: { any }, presets: { any })
	local reason: any, duration: any = nil, nil
	for _, field in fields do
		local name = string.upper(field.Parameter.Name)
		if name == "REASON" then
			reason = field
		elseif name == "DURATION" then
			duration = field
		end
	end
	if reason == nil then
		return
	end

	local box: TextBox = reason.Box
	local picked: string? = nil
	local filled: string? = nil -- the duration that came with it
	CommandsPage.AttachPicker(reason.Frame, reason.Holder, box, {
		Name = "Presets",
		TitleInset = 12,
		TitleWidth = if duration then 0.7 else 0.4,
		Find = function(query: string)
			local entries = {}
			for _, preset in presets do
				-- a picked reason doesn't filter (only typed text does), so it can be swapped for another one right away
				if box.Text == picked or lowerContains(preset.Name, query) or lowerContains(preset.Reason, query) then
					local subtitle = ""
					if duration then
						subtitle = if preset.Days == nil
							then "Permanent"
							elseif preset.Days == 1 then "1 day"
							else string.format("%d days", preset.Days)
					elseif preset.Reason ~= preset.Name then
						subtitle = singleLine(preset.Reason)
					end
					table.insert(entries, { Name = preset.Name, Title = preset.Name, Subtitle = subtitle, Preset = preset })
				end
			end
			return entries
		end,
		Pick = function(entry: any)
			local preset = entry.Preset
			box.Text = preset.Reason
			picked = box.Text
			reason.SetError(nil)
			if duration then
				duration.Box.Text = if preset.Days then string.format("%d", preset.Days) else ""
				filled = duration.Box.Text
				duration.SetError(nil)
				CommandsPage.Reveal(duration.Frame)
			end
		end,
	})

	-- a duration that came with a reason goes with it: when the reason is emptied, or marked and typed over (hardly anything of
	-- the text before is left then). Other edits don't change it, or correcting a typo would make a ban permanent
	local before = box.Text
	box:GetPropertyChangedSignal("Text"):Connect(function()
		local old, new = before, box.Text
		before = new
		if filled == nil or new == picked then
			return
		end
		local most = math.min(#old, #new)
		local kept = 0 -- characters at the start, then the ones at the end
		while kept < most and string.byte(old, kept + 1) == string.byte(new, kept + 1) do
			kept += 1
		end
		local start = kept
		while kept < most and string.byte(old, #old - kept + start) == string.byte(new, #new - kept + start) do
			kept += 1
		end
		if trim(new) == "" or (kept <= 1 and #old - kept > 1) then
			if duration.Box.Text == filled then
				duration.Box.Text = ""
			end
			picked = nil
			filled = nil
		end
	end)
end

-- how a ban's DURATION is meant when it isn't a number
CommandsPage.PermanentWords = { ["-1"] = true, permanent = true, perm = true, forever = true }
CommandsPage.DaysIn = {
	s = 1 / 86400, sec = 1 / 86400, second = 1 / 86400,
	m = 1 / 1440, min = 1 / 1440, minute = 1 / 1440,
	h = 1 / 24, hr = 1 / 24, hour = 1 / 24,
	d = 1, day = 1,
	w = 7, wk = 7, week = 7,
	mo = 30, month = 30,
	y = 365, yr = 365, year = 365,
}

-- how long a ban with this DURATION is. That's worked out by the server (banDays in ServerUtilities, then BanPlayer in
-- PlayerUtilities), so this has to do the same. nil when it can't be what someone meant: the server takes everything that
-- doesn't start with a number for a permanent ban
function CommandsPage.DescribeBan(typed: string): string?
	local text = string.lower(trim(typed))
	if text == "" or CommandsPage.PermanentWords[text] then
		return "Permanent"
	end
	local number, unit = string.match(text, "^(%d+%.?%d*)%s*(%a*)")
	if number == nil then
		return nil
	end
	-- (units it doesn't know count as days)
	local days = (tonumber(number) or 0) * (CommandsPage.DaysIn[unit] or CommandsPage.DaysIn[string.gsub(unit, "s$", "")] or 1)
	if days <= 0 then
		return "Permanent"
	end
	days = math.max(math.round(days * 1000000) / 1000000, 0.00001)
	-- (and more than 100 years are seconds, which is what ban commands from before 3.0 pass)
	local seconds = math.max(math.round(if days > 36500 then days else days * 86400), 1)
	local amount, name = seconds / 86400, "day"
	if seconds < 60 then
		amount, name = seconds, "second"
	elseif seconds < 3600 then
		amount, name = math.round(seconds / 60), "minute"
	elseif seconds < 86400 then
		amount, name = seconds / 3600, "hour"
	end
	amount = math.round(amount * 100) / 100
	return string.format("%s %s%s", tostring(amount), name, if amount == 1 then "" else "s")
end

-- says how long the ban will be under its DURATION, and keeps one that wasn't understood from being sent
function CommandsPage.AttachBanLength(field: any)
	local problem = "Type a number of days, or leave it empty for a permanent ban."
	local length = newLabel({
		Name = "Length",
		TextSize = THEME.TextSize.Caption,
		Size = UDim2.new(1, 0, 0, 16),
		LayoutOrder = 5,
		Parent = field.Frame,
	})
	local function update()
		local typed = string.lower(trim(field.Box.Text))
		local meaning = CommandsPage.DescribeBan(typed)
		length.Text = meaning or ""
		length.TextColor3 = if meaning == "Permanent" then THEME.Warning else THEME.Muted
		length.Visible = meaning ~= nil
		local isUnfinished = false -- "perm…"
		for word in CommandsPage.PermanentWords do
			isUnfinished = isUnfinished or string.sub(word, 1, #typed) == typed
		end
		field.SetError(if meaning == nil and not isUnfinished then problem else nil)
	end
	field.Check = function(value: string): string?
		return if CommandsPage.DescribeBan(value) then nil else problem
	end
	field.Box:GetPropertyChangedSignal("Text"):Connect(update)
	update()
end

function CommandsPage.CreateField(parent: Instance, parameter: any, order: number, initial: string?)
	local field = newFrame({
		Name = parameter.Name,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order,
		Parent = parent,
	})
	addList(field, nil, 6)

	local titleRow = newFrame({ Name = "Title", Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 1, Parent = field })
	addList(titleRow, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	newLabel({
		Name = "Name",
		RichText = true,
		Text = escapeRichText(parameter.Name)
			.. (if parameter.Required then string.format(' <font color="%s">*</font>', toHex(THEME.Danger)) else ""),
		FontFace = FONT.SemiBold,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 1,
		Parent = titleRow,
	})
	if parameter.IsUser then
		newBadge("Player", THEME.Accent, { LayoutOrder = 2, Parent = titleRow })
	end
	if not parameter.Required then
		newLabel({
			Name = "Optional",
			Text = "Optional",
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Caption,
			AutomaticSize = Enum.AutomaticSize.X,
			Size = UDim2.fromOffset(0, 20),
			LayoutOrder = 3,
			Parent = titleRow,
		})
	end

	local holder, box = newInput(
		{ LayoutOrder = 2, Parent = field },
		if parameter.Description ~= "" then parameter.Description else "Enter a value…"
	)
	box.Text = initial or ""

	local errorLabel = newLabel({
		Name = "Error",
		TextColor3 = THEME.Danger,
		TextSize = THEME.TextSize.Caption,
		Size = UDim2.new(1, 0, 0, 16),
		Visible = false,
		LayoutOrder = 4,
		Parent = field,
	})
	if parameter.IsUser then
		CommandsPage.AttachPlayerPicker(field, holder, box)
	end
	box.Focused:Connect(function()
		errorLabel.Visible = false
	end)

	local function setError(message: string?)
		errorLabel.Text = message or ""
		errorLabel.Visible = message ~= nil
	end

	return { Parameter = parameter, Frame = field, Holder = holder, Box = box, SetError = setError, Check = nil }
end

function CommandsPage.OpenForm(command: any, prefill: { [string]: string }?)
	local body, footer = openModal(command.Name, if command.Description ~= "" then command.Description else nil)
	CommandsPage.FormCommand = command.Name
	Modal.OnClose = function()
		CommandsPage.FormCommand = nil
	end

	local fields = {}
	if #command.Parameters == 0 then
		newParagraph({
			Text = "This command has no parameters - press Execute to run it.",
			TextColor3 = THEME.Muted,
			LayoutOrder = 1,
			Parent = body,
		})
	end
	local presets = CommandsPage.PresetsFor(command)
	for index, parameter in CommandsPage.FormParameters(command, #presets > 0) do
		local initial = if prefill then prefill[parameter.Name] else nil
		local field = CommandsPage.CreateField(body, parameter, index, initial)
		table.insert(fields, field)
		if string.lower(command.Name) == "ban" and string.upper(parameter.Name) == "DURATION" then
			CommandsPage.AttachBanLength(field)
		end
	end
	if #presets > 0 then
		CommandsPage.AttachReasonPicker(fields, presets)
	end

	newButton({ Name = "Cancel", Text = "Cancel", LayoutOrder = 1, Parent = footer }, "secondary", closeModal)
	local executeButton = newButton({
		Name = "Execute",
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(128, 36),
		LayoutOrder = 2,
		Parent = footer,
	}, "primary", function()
		local values: { [string]: string } = {}
		local wrong: any, message = nil, "" -- the first field that has to be changed
		for _, field in fields do
			local value = trim(field.Box.Text)
			values[field.Parameter.Name] = value
			local problem: string? = nil
			if field.Parameter.Required and value == "" then
				problem = "This field is required."
			elseif field.Check then
				problem = field.Check(value)
			end
			field.SetError(problem)
			if problem and wrong == nil then
				wrong = field
				message = if value == "" then "Fill in the required fields first." else problem
			end
		end
		if wrong then
			toast(message, "warning")
			CommandsPage.Reveal(wrong.Frame)
			return
		end
		if App.ExecuteCommand(command, values) then
			closeModal()
		end
	end)
	App.RegisterExecuteButton(executeButton, "Execute")

	-- desktop: put the cursor in the first empty field
	if UserInputService.KeyboardEnabled and not UserInputService.TouchEnabled then
		for _, field in fields do
			if field.Box.Text == "" then
				field.Box:CaptureFocus()
				break
			end
		end
	end
end

local function splitWords(line: string): { string }
	local words = {}
	for word in string.gmatch(line, "%S+") do
		table.insert(words, word)
	end
	return words
end

-- "!ban" / "/ban" / ":ban" -> "ban" (the server also ignores a leading non-letter)
local function stripPrefix(token: string): string
	if #token > 1 and string.match(token, "^%W") then
		return string.sub(token, 2)
	end
	return token
end

function CommandsPage.ShowSuggestions(suggestions: { any })
	CommandsPage.SuggestionList = suggestions
	for _, child in CommandsPage.Suggestions:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	for index, command in suggestions do
		local row: TextButton = make("TextButton", {
			Name = command.Name,
			AutoButtonColor = false,
			BorderSizePixel = 0,
			Text = "",
			Size = UDim2.new(1, 0, 0, 34),
			LayoutOrder = index,
			Parent = CommandsPage.Suggestions,
		})
		addCorner(row, 6)
		styleButton(row, "ghost")
		newLabel({
			Name = "Name",
			Text = command.Name,
			FontFace = FONT.SemiBold,
			TextSize = THEME.TextSize.Small,
			Position = UDim2.fromOffset(12, 0),
			Size = UDim2.new(0.35, -12, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		newLabel({
			Name = "Description",
			Text = command.Description,
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Caption,
			Position = UDim2.fromScale(0.35, 0),
			Size = UDim2.new(0.65, -12, 1, 0),
			TextTruncate = Enum.TextTruncate.AtEnd,
			Parent = row,
		})
		row.Activated:Connect(function()
			local box = CommandsPage.ConsoleBox
			box.Text = command.Name .. " "
			box:CaptureFocus()
			box.CursorPosition = #box.Text + 1
		end)
	end
	CommandsPage.Suggestions.Visible = #suggestions > 0
end

function CommandsPage.UpdateConsole()
	local box = CommandsPage.ConsoleBox
	local line = box.Text
	local words = splitWords(line)
	local endsWithSpace = string.match(line, "%s$") ~= nil
	local typingName = #words <= 1 and not endsWithSpace
	local query = if words[1] then string.lower(stripPrefix(words[1])) else ""

	if typingName and query ~= "" and box:IsFocused() then
		CommandsPage.ShowSuggestions(App.SuggestCommands(query))
	else
		CommandsPage.ShowSuggestions({})
	end

	local hint, detail = CommandsPage.Hint, CommandsPage.HintDetail
	if #words == 0 then
		hint.Text = string.format('<font color="%s">Start typing a command name…</font>', toHex(THEME.Muted))
		detail.Text = ""
		return
	end

	local command = App.FindCommand(query)
	if command == nil then
		if typingName then
			hint.Text = string.format('<font color="%s">Keep typing or pick a suggestion.</font>', toHex(THEME.Muted))
		else
			hint.Text = string.format(
				'<font color="%s">Unknown command "%s".</font>',
				toHex(THEME.Danger),
				escapeRichText(words[1])
			)
		end
		detail.Text = ""
		return
	end

	local parameters = command.Parameters
	local argumentCount = #words - 1
	local current = 0
	if not typingName and #parameters > 0 then
		current = math.clamp(if endsWithSpace then argumentCount + 1 else argumentCount, 1, #parameters)
	end

	local parts = { string.format("<b>%s</b>", escapeRichText(command.Name)) }
	for index, parameter in parameters do
		local token = escapeRichText(if parameter.Required then "<" .. parameter.Name .. ">" else "[" .. parameter.Name .. "]")
		if index == current then
			table.insert(parts, string.format('<font color="%s"><b>%s</b></font>', toHex(THEME.Accent), token))
		else
			table.insert(parts, string.format('<font color="%s">%s</font>', toHex(THEME.Muted), token))
		end
	end
	hint.Text = table.concat(parts, " ")

	if #parameters == 0 then
		detail.Text = "No parameters. " .. command.Description
	elseif current > 0 then
		local parameter = parameters[current]
		local description = if parameter.Description ~= "" then parameter.Description else "No description."
		local suffix = ""
		if current == #parameters then
			if parameter.IsUser then
				if argumentCount > #parameters then
					suffix = " Extra words are ignored."
				end
			else
				suffix = " Takes the rest of the line."
			end
		end
		detail.Text = string.format(
			"%s (%s): %s%s",
			parameter.Name,
			if parameter.Required then "required" else "optional",
			description,
			suffix
		)
	else
		detail.Text = command.Description
	end
end

function CommandsPage.AddRecent(line: string)
	CommandsPage.RecentCount += 1
	CommandsPage.RecentEmpty.Visible = false
	newLabel({
		Name = "Line",
		RichText = true,
		Text = string.format('<font color="%s">%s</font>   %s', toHex(THEME.Muted), formatClock(), escapeRichText(line)),
		TextSize = THEME.TextSize.Small,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = -CommandsPage.RecentCount,
		Parent = CommandsPage.Recent,
	})
	local lines: { TextLabel } = {}
	for _, child in CommandsPage.Recent:GetChildren() do
		if child:IsA("TextLabel") and child.Name == "Line" then
			table.insert(lines, child)
		end
	end
	table.sort(lines, function(a, b)
		return a.LayoutOrder < b.LayoutOrder
	end)
	for index = 16, #lines do
		lines[index]:Destroy()
	end
end

function CommandsPage.RunConsole()
	local line = trim(CommandsPage.ConsoleBox.Text)
	if line == "" then
		return
	end
	local words = splitWords(line)
	local command = App.FindCommand(stripPrefix(words[1]))
	if command == nil then
		toast(string.format('Unknown command "%s".', words[1]), "danger")
		return
	end
	local values = App.MapArguments(command, words)
	for _, parameter in command.Parameters do
		if parameter.Required and (values[parameter.Name] or "") == "" then
			toast("Missing required parameter: " .. parameter.Name, "warning")
			return
		end
	end
	if App.ExecuteCommand(command, values) then
		CommandsPage.AddRecent(line)
		CommandsPage.ConsoleBox.Text = ""
	end
end

----------------------------------------------------------------
-- page: players (online players, live)
----------------------------------------------------------------
type PlayerRow = { Frame: TextButton, Rank: TextLabel, RankId: number, Search: string }

PlayersPage.Rows = {} :: { [Player]: PlayerRow }

do
	local page = newFrame({ Name = "Players" })
	addPadding(page, THEME.PagePadding)
	PlayersPage.Frame = page

	local toolbar = newFrame({ Name = "Toolbar", Size = UDim2.new(1, 0, 0, 38), Parent = page })
	addList(toolbar, Enum.FillDirection.Horizontal, 12, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local searchHolder, searchBox = newInput({ Size = UDim2.fromOffset(0, 38), LayoutOrder = 1, Parent = toolbar }, "Search players…")
	addFlex(searchHolder)
	PlayersPage.Search = searchBox
	PlayersPage.CountLabel = newLabel({
		Name = "Count",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 2,
		Parent = toolbar,
	})
	searchBox:GetPropertyChangedSignal("Text"):Connect(function()
		PlayersPage.ApplyFilter()
	end)

	PlayersPage.List = newScroll({
		Name = "List",
		Position = UDim2.fromOffset(0, 54),
		Size = UDim2.new(1, 0, 1, -54),
		Parent = page,
	})
	addList(PlayersPage.List, nil, 6)
	addPadding(PlayersPage.List, 0, 8, 4, 0)
	PlayersPage.State = newStateView(PlayersPage.List, -1)
end

function PlayersPage.ApplyFilter()
	local query = string.lower(trim(PlayersPage.Search.Text))
	local total, shown = 0, 0
	for _, row in PlayersPage.Rows do
		total += 1
		local visible = lowerContains(row.Search, query)
		row.Frame.Visible = visible
		if visible then
			shown += 1
		end
	end
	PlayersPage.CountLabel.Text = if query == ""
		then string.format("%d online", total)
		else string.format("%d of %d", shown, total)
	if shown > 0 then
		PlayersPage.State.Set(nil)
	elseif total == 0 then
		PlayersPage.State.Set("empty", "Nobody is in this server.")
	else
		PlayersPage.State.Set("empty", "No players match your search.")
	end
end

-- highest rank first, then by display name
function PlayersPage.Sort()
	local entries = {}
	for member, row in PlayersPage.Rows do
		table.insert(entries, { Member = member, Row = row })
	end
	table.sort(entries, function(a, b)
		if a.Row.RankId ~= b.Row.RankId then
			return a.Row.RankId > b.Row.RankId
		end
		return string.lower(a.Member.DisplayName) < string.lower(b.Member.DisplayName)
	end)
	for index, entry in entries do
		entry.Row.Frame.LayoutOrder = index
	end
end

function PlayersPage.UpdateRow(member: Player)
	local row = PlayersPage.Rows[member]
	if row == nil then
		return
	end
	local rankName = asString(member:GetAttribute("SRX_RANKNAME"))
	row.Rank.Visible = rankName ~= nil
	setBadge(row.Rank, rankName or "", asColour(member:GetAttribute("SRX_RANKCOLOUR"), THEME.Muted))
	row.RankId = asNumber(member:GetAttribute("SRX_RANKID")) or -math.huge
	row.Search = string.lower(member.Name .. " " .. member.DisplayName .. " " .. (rankName or ""))
	PlayersPage.Sort()
	PlayersPage.ApplyFilter()
end

function PlayersPage.AddRow(member: Player)
	if PlayersPage.Rows[member] then
		return
	end
	local frame: TextButton = make("TextButton", {
		Name = member.Name,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Text = "",
		Size = UDim2.new(1, 0, 0, 56),
		Parent = PlayersPage.List,
	})
	addCorner(frame, THEME.CardRadius)
	styleButton(frame, "secondary")

	local face = newAvatar(36, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Parent = frame,
	})
	setHeadshot(face, member.UserId)

	local names = newFrame({
		Name = "Names",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 60, 0.5, 0),
		Size = UDim2.new(1, -230, 0, 36),
		Parent = frame,
	})
	addList(names, nil, 0, { VerticalAlignment = Enum.VerticalAlignment.Center })
	newLabel({
		Name = "DisplayName",
		Text = member.DisplayName .. (if member == localPlayer then " (you)" else ""),
		FontFace = FONT.SemiBold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = 1,
		Parent = names,
	})
	newLabel({
		Name = "Username",
		Text = "@" .. member.Name,
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 16),
		LayoutOrder = 2,
		Parent = names,
	})

	local rank = newBadge("", THEME.Muted, {
		Name = "Rank",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -40, 0.5, 0),
		Visible = false,
		Parent = frame,
	})
	newLabel({
		Name = "Chevron",
		Text = "›",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Heading,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Size = UDim2.fromOffset(18, 24),
		Parent = frame,
	})

	frame.Activated:Connect(function()
		LookupPage.Open(tostring(member.UserId))
	end)

	PlayersPage.Rows[member] = { Frame = frame, Rank = rank, RankId = -math.huge, Search = "" }
	PlayersPage.UpdateRow(member)
end

function PlayersPage.RemoveRow(member: Player)
	local row = PlayersPage.Rows[member]
	if row then
		PlayersPage.Rows[member] = nil
		row.Frame:Destroy()
	end
	PlayersPage.ApplyFilter()
end

----------------------------------------------------------------
-- page: user lookup (profile, moderation shortcuts, staff notes, infractions)
----------------------------------------------------------------
type Note = { Id: string?, Text: string, StaffId: number?, Time: number? }

LookupPage.Token = 0
LookupPage.InfractionToken = 0
LookupPage.NoteToken = 0
LookupPage.NoteRows = {} :: { [string]: Frame } -- by the note's ID
LookupPage.NoteTop = 1 -- the LayoutOrder of the first one
LookupPage.NotesLoaded = false
LookupPage.NotesDeleting = {} :: { [string]: boolean } -- the ones whose delete button is armed or at work
LookupPage.NotesStale = false -- they changed in the meantime
LookupPage.Info = nil :: { UserID: number, Username: string, ServerID: string?, IsInDifferentServer: boolean }?
LookupPage.Details = {} :: { [string]: TextLabel | TextBox }
LookupPage.ModerateButtons = {} :: { [string]: TextButton }

do
	local page = newScroll({ Name = "UserLookup" })
	addPadding(page, THEME.PagePadding)
	addList(page, nil, 14)
	LookupPage.Frame = page

	local searchRow = newFrame({ Name = "Search", Size = UDim2.new(1, 0, 0, 40), LayoutOrder = 1, Parent = page })
	addList(searchRow, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local searchHolder, searchBox = newInput({ Size = UDim2.fromOffset(0, 40), LayoutOrder = 1, Parent = searchRow }, "Username or user ID")
	addFlex(searchHolder)
	LookupPage.SearchBox = searchBox
	LookupPage.SearchButton = newButton({
		Name = "Search",
		Text = "Search",
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(104, 40),
		LayoutOrder = 2,
		Parent = searchRow,
	}, "primary", function()
		LookupPage.Search(searchBox.Text)
	end)
	searchBox.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			LookupPage.Search(searchBox.Text)
		end
	end)

	LookupPage.State = newStateView(page, 2)
	LookupPage.State.Set("empty", "Search for a player by username or user ID to see their profile and infractions.")

	-- profile ------------------------------------------------------------------------------------
	local profile = newCard({ Name = "Profile", Visible = false, LayoutOrder = 3, Parent = page })
	addList(profile, nil, 14)
	LookupPage.Profile = profile

	local identity = newFrame({ Name = "Identity", Size = UDim2.new(1, 0, 0, 80), LayoutOrder = 1, Parent = profile })
	LookupPage.Avatar = newAvatar(80, { Parent = identity })
	local names = newFrame({ Name = "Names", Position = UDim2.fromOffset(96, 0), Size = UDim2.new(1, -96, 1, 0), Parent = identity })
	addList(names, nil, 4, { VerticalAlignment = Enum.VerticalAlignment.Center })
	LookupPage.DisplayName = newLabel({
		Name = "DisplayName",
		FontFace = FONT.Bold,
		TextSize = THEME.TextSize.Heading,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 24),
		LayoutOrder = 1,
		Parent = names,
	})
	LookupPage.Username = newLabel({
		Name = "Username",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = 2,
		Parent = names,
	})
	local chips = newFrame({ Name = "Chips", Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 3, Parent = names })
	addList(chips, Enum.FillDirection.Horizontal, 6, { VerticalAlignment = Enum.VerticalAlignment.Center })
	LookupPage.StatusChip = newBadge("Offline", THEME.Muted, { LayoutOrder = 1, Parent = chips })
	LookupPage.BanChip = newBadge("Banned", THEME.Danger, { LayoutOrder = 2, Visible = false, Parent = chips })
	LookupPage.RankChip = newBadge("", THEME.Muted, { LayoutOrder = 3, Visible = false, Parent = chips })

	local details = newFrame({
		Name = "Details",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = profile,
	})
	local detailGrid: UIGridLayout = make("UIGridLayout", {
		CellPadding = UDim2.fromOffset(10, 10),
		CellSize = UDim2.new(0.5, -5, 0, 54),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = details,
	})
	details:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		local width = details.AbsoluteSize.X / math.max(Shell.Scale.Scale, 0.01)
		local columns = if width >= 560 then 3 else 2
		detailGrid.CellSize = UDim2.new(1 / columns, -10 * (columns - 1) / columns, 0, 54)
	end)

	local function detailTile(order: number, caption: string, copyable: boolean?)
		local tile = newFrame({
			Name = caption,
			BackgroundColor3 = THEME.Surface,
			BackgroundTransparency = THEME.SurfaceTransparency,
			LayoutOrder = order,
			Parent = details,
		})
		addCorner(tile)
		addPadding(tile, 8, 12)
		addList(tile, nil, 2)
		newLabel({
			Name = "Caption",
			Text = string.upper(caption),
			FontFace = FONT.SemiBold,
			TextColor3 = THEME.Muted,
			TextSize = 11,
			Size = UDim2.new(1, 0, 0, 14),
			LayoutOrder = 1,
			Parent = tile,
		})
		local props = {
			Name = "Value",
			FontFace = FONT.Medium,
			TextSize = THEME.TextSize.Small,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Size = UDim2.new(1, 0, 0, 20),
			LayoutOrder = 2,
			Parent = tile,
		}
		LookupPage.Details[caption] = if copyable then newCopyField(props) else newLabel(props)
	end
	detailTile(1, "User ID", true)
	detailTile(2, "Account age")
	detailTile(3, "Join count")
	detailTile(4, "Play time")
	detailTile(5, "Server", true)
	detailTile(6, "Rank")

	local actions = newFrame({
		Name = "Actions",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 3,
		Parent = profile,
	})
	addList(actions, Enum.FillDirection.Horizontal, 8, {
		VerticalAlignment = Enum.VerticalAlignment.Center,
		Wraps = true,
	})
	LookupPage.JoinButton = newButton({
		Name = "Join",
		Text = "Join their server",
		Visible = false,
		LayoutOrder = 1,
		Parent = actions,
	}, "primary", function()
		LookupPage.JoinServer()
	end)
	LookupPage.ModerateLabel = newLabel({
		Name = "ModerateLabel",
		Text = "Moderate",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 36),
		Visible = false,
		LayoutOrder = 2,
		Parent = actions,
	})
	for index, shortcut in MODERATION_COMMANDS do
		local commandName = shortcut.Name
		LookupPage.ModerateButtons[commandName] = newButton({
			Name = commandName,
			Text = shortcut.Label or commandName,
			Visible = false,
			LayoutOrder = 2 + index,
			Parent = actions,
		}, if commandName == "Ban" then "danger" else "secondary", function()
			LookupPage.Moderate(commandName)
		end)
	end

	-- staff notes ---------------------------------------------------------------------------------
	local notes = newCard({ Name = "StaffNotes", Visible = false, LayoutOrder = 4, Parent = page })
	addList(notes, nil, 12)
	LookupPage.NotesCard = notes
	local notesHeader, notesActions = newHeader(notes, "Staff notes", "Only staff can see these.", 1)
	newImage({
		Name = "Icon",
		Image = ICONS.Notes,
		ImageColor3 = THEME.Muted,
		Size = UDim2.fromOffset(20, 20),
		LayoutOrder = 0,
		Parent = notesHeader,
	})
	LookupPage.NoteCount = newBadge("0", THEME.Muted, { Name = "Count", LayoutOrder = 1, Parent = notesActions })
	newButton({
		Name = "Refresh",
		Text = "Refresh",
		Size = UDim2.fromOffset(0, 30),
		LayoutOrder = 2,
		Parent = notesActions,
	}, "ghost", function()
		local info = LookupPage.Info
		if info then
			LookupPage.LoadNotes(info.UserID)
		end
	end)
	LookupPage.NoteComposer = Composer.New({
		Name = "Add",
		Idle = "Add note",
		Placeholder = "Write a note about this player…",
		Empty = "Write a note first.",
		Failed = "Couldn't add the note. Try again in a moment.",
		Request = function(text: string, userId: number)
			return invoke("ADDPLAYERNOTE", userId, text)
		end,
		Taken = function(answer: any, userId: number)
			toast("Note added.", "success")
			LookupPage.NoteAdded(userId, answer.Note)
		end,
	})
	LookupPage.NoteHint = Composer.Build(LookupPage.NoteComposer, notes, 2)
	LookupPage.NoteList = newFrame({
		Name = "List",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 3,
		Parent = notes,
	})
	addList(LookupPage.NoteList, nil, 8)
	LookupPage.NoteState = newStateView(notes, 4)

	-- infractions ---------------------------------------------------------------------------------
	local infractions = newCard({ Name = "Infractions", Visible = false, LayoutOrder = 5, Parent = page })
	addList(infractions, nil, 12)
	LookupPage.InfractionsCard = infractions
	local header, headerActions = newHeader(infractions, "Infractions", nil, 1)
	newImage({
		Name = "Icon",
		Image = ICONS.Infractions,
		ImageColor3 = THEME.Muted,
		Size = UDim2.fromOffset(20, 20),
		LayoutOrder = 0,
		Parent = header,
	})
	LookupPage.InfractionCount = newBadge("0", THEME.Muted, { Name = "Count", LayoutOrder = 1, Parent = headerActions })
	newButton({
		Name = "Refresh",
		Text = "Refresh",
		Size = UDim2.fromOffset(0, 30),
		LayoutOrder = 2,
		Parent = headerActions,
	}, "ghost", function()
		local info = LookupPage.Info
		if info then
			LookupPage.LoadInfractions(info.UserID)
		end
	end)
	LookupPage.InfractionList = newFrame({
		Name = "List",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = infractions,
	})
	addList(LookupPage.InfractionList, nil, 8)
	LookupPage.InfractionState = newStateView(infractions, 3)
end

function LookupPage.Open(query: string)
	Nav.Show("lookup")
	LookupPage.SearchBox.Text = query
	LookupPage.Search(query)
end

function LookupPage.SetDetail(caption: string, text: string, colour: Color3?)
	local value = LookupPage.Details[caption]
	if value then
		value.Text = text
		value.TextColor3 = colour or THEME.Text
	end
end

function LookupPage.Search(rawQuery: string)
	local query = trim(rawQuery)
	if query == "" then
		LookupPage.State.Set("empty", "Enter a username or user ID.")
		return
	end
	LookupPage.Token += 1
	local token = LookupPage.Token
	LookupPage.Info = nil
	LookupPage.InfractionToken += 1
	LookupPage.ClearInfractions()
	LookupPage.Profile.Visible = false
	LookupPage.InfractionsCard.Visible = false
	LookupPage.ShowNotes()
	LookupPage.State.Set("loading", string.format('Looking up "%s"…', query))
	setButtonEnabled(LookupPage.SearchButton, false)

	local info = invoke("GETPLAYERINFO", query)
	if token ~= LookupPage.Token then
		return
	end
	setButtonEnabled(LookupPage.SearchButton, true)

	local userId = if type(info) == "table" then asNumber(info.UserID) else nil
	if userId == nil then
		LookupPage.State.Set("error", string.format('Couldn\'t find "%s", or the server didn\'t respond.', query), function()
			LookupPage.Search(query)
		end)
		return
	end
	LookupPage.State.Set(nil)
	LookupPage.Render(info, userId)
	LookupPage.ShowNotes()
	LookupPage.LoadInfractions(userId)
end

function LookupPage.Render(info: { [string]: any }, userId: number)
	local username = asString(info.Username) or tostring(userId)
	local serverId = asString(info.ServerID)
	local differentServer = info.IsInDifferentServer == true
	LookupPage.Info = {
		UserID = userId,
		Username = username,
		ServerID = serverId,
		IsInDifferentServer = differentServer,
	}

	setHeadshot(LookupPage.Avatar, userId)
	LookupPage.DisplayName.Text = asString(info.DisplayName) or username
	LookupPage.Username.Text = "@" .. username

	local online = info.IsOnline == true
	if online and differentServer then
		setBadge(LookupPage.StatusChip, "Online · another server", THEME.Accent)
	elseif online then
		setBadge(LookupPage.StatusChip, "Online · this server", THEME.Success)
	else
		setBadge(LookupPage.StatusChip, "Offline", THEME.Muted)
	end
	LookupPage.BanChip.Visible = info.IsBanned == true

	local rankName = asString(info.RankName)
	local rankColour = asColour(info.RankColour, THEME.Muted)
	LookupPage.RankChip.Visible = rankName ~= nil
	setBadge(LookupPage.RankChip, rankName or "", rankColour)

	local joins = asNumber(info.JoinCount)
	local playTime = asNumber(info.PlayTime)
	LookupPage.SetDetail("User ID", tostring(userId))
	LookupPage.SetDetail("Account age", asString(info.AccountAge) or "Only known while they're in this server", if info.AccountAge then nil else THEME.Muted)
	LookupPage.SetDetail("Join count", if joins then string.format("%d", math.floor(joins)) else "—")
	LookupPage.SetDetail("Play time", if playTime and playTime > 0 then formatDuration(playTime) else "—")
	LookupPage.SetDetail("Server", serverId or "Not online", if serverId then nil else THEME.Muted)
	LookupPage.SetDetail("Rank", rankName or "Unknown", if rankName then rankColour else THEME.Muted)

	LookupPage.JoinButton.Visible = differentServer and serverId ~= nil
	LookupPage.RefreshModeration()
	LookupPage.Profile.Visible = true
end

-- moderation shortcuts only for commands the player can run that take a player
function LookupPage.RefreshModeration()
	local anyModeration = false
	for commandName, moderateButton in LookupPage.ModerateButtons do
		local command = App.FindCommandByName(commandName)
		local available = command ~= nil and firstUserParameter(command) ~= nil
		moderateButton.Visible = available
		anyModeration = anyModeration or available
	end
	LookupPage.ModerateLabel.Visible = anyModeration
end

function LookupPage.Moderate(commandName: string)
	local info = LookupPage.Info
	local command = App.FindCommandByName(commandName)
	if info == nil or command == nil then
		return
	end
	local target = firstUserParameter(command)
	CommandsPage.OpenForm(command, if target then { [target.Name] = info.Username } else nil)
end

function LookupPage.JoinServer()
	local info = LookupPage.Info
	if info and info.IsInDifferentServer and info.ServerID then
		if fire("SWITCH_SERVERS", info.UserID, info.ServerID) then
			toast("Teleporting you to their server…", "info")
		end
	end
end

-- staff notes ---------------------------------------------------------------------------------------
function LookupPage.ReadNote(raw: any): Note?
	local text = if type(raw) == "table" then asString(raw.Text) else nil
	if text == nil or text == "" then
		return nil
	end
	return { Id = asString(raw.Id), Text = text, StaffId = asNumber(raw.StaffId), Time = App.ReadTime(raw.Time) }
end

function LookupPage.ClearNotes()
	for _, row in LookupPage.NoteRows do
		row:Destroy()
	end
	table.clear(LookupPage.NoteRows)
	table.clear(LookupPage.NotesDeleting)
	LookupPage.NotesLoaded = false
end

-- the notes about the player on screen; without one, or without the permission, the card isn't there
function LookupPage.ShowNotes()
	local info = LookupPage.Info
	LookupPage.NoteToken += 1 -- drops what's still being loaded
	LookupPage.ClearNotes()
	LookupPage.NotesCard.Visible = info ~= nil and App.Config.Permissions.Notes
	if info and App.Config.Permissions.Notes then
		LookupPage.NoteHint.Text = "You can add " .. Composer.Pace() .. "."
		Composer.Open(LookupPage.NoteComposer, info.UserID)
		task.spawn(LookupPage.LoadNotes, info.UserID)
	end
end

-- quiet: the notes on screen stay until the new ones are there
function LookupPage.LoadNotes(userId: number, quiet: boolean?)
	LookupPage.NoteToken += 1
	local token = LookupPage.NoteToken
	LookupPage.NotesStale = false
	if not quiet then
		LookupPage.ClearNotes()
		LookupPage.NoteState.Set("loading", "Loading notes…")
		setBadge(LookupPage.NoteCount, "…", THEME.Muted)
	end

	local result = invoke("GETPLAYERNOTES", userId)
	if token ~= LookupPage.NoteToken then
		return
	end
	if next(LookupPage.NotesDeleting) ~= nil then
		-- new rows would take the button away that's about to be pressed
		LookupPage.NotesStale = true
		return
	end
	local list = if type(result) == "table" then result.Notes else nil
	if type(list) ~= "table" then
		local message = "Couldn't load the latest notes."
		if not LookupPage.NotesLoaded then
			message = "Couldn't load the notes."
			setBadge(LookupPage.NoteCount, "?", THEME.Muted)
		end
		LookupPage.NoteState.Set("error", message, function()
			LookupPage.LoadNotes(userId)
		end)
		return
	end

	LookupPage.ClearNotes()
	local order = 0
	for _, raw in list do
		local note = LookupPage.ReadNote(raw)
		if note then
			order += 1
			LookupPage.CreateNote(userId, note, order)
		end
	end
	LookupPage.NoteTop = 1
	LookupPage.NotesLoaded = true
	LookupPage.CountNotes()
end

LookupPage.ReloadNotes = App.Fold(0.75, function()
	local info = LookupPage.Info
	if info == nil or not App.Config.Permissions.Notes then
		return
	end
	if next(LookupPage.NotesDeleting) ~= nil then
		LookupPage.NotesStale = true
	else
		LookupPage.LoadNotes(info.UserID, true)
	end
end)

-- someone wrote or deleted a note about this player
function LookupPage.NotesChanged(userId: number?)
	local info = LookupPage.Info
	if info and info.UserID == userId and App.Config.Permissions.Notes then
		LookupPage.ReloadNotes()
	end
end

function LookupPage.CountNotes()
	local count = 0
	for _ in LookupPage.NoteRows do
		count += 1
	end
	setBadge(LookupPage.NoteCount, tostring(count), if count > 0 then THEME.Accent else THEME.Muted)
	if count == 0 then
		LookupPage.NoteState.Set("empty", "No notes about this player yet.")
	else
		LookupPage.NoteState.Set(nil)
	end
end

-- the new note is on screen right away. All of them are fetched again too, as they may have been loading meanwhile
function LookupPage.NoteAdded(userId: number, raw: any)
	local info = LookupPage.Info
	local note = LookupPage.ReadNote(raw)
	if note and note.Id and info and info.UserID == userId and LookupPage.NotesLoaded then
		LookupPage.NoteTop -= 1
		LookupPage.CreateNote(userId, note, LookupPage.NoteTop)
		LookupPage.CountNotes()
	end
	LookupPage.NotesChanged(userId)
end

function LookupPage.SetNoteBusy(noteId: string, busy: boolean)
	LookupPage.NotesDeleting[noteId] = if busy then true else nil
	if LookupPage.NotesStale and next(LookupPage.NotesDeleting) == nil then
		LookupPage.NotesStale = false
		LookupPage.ReloadNotes()
	end
end

function LookupPage.DeleteNote(userId: number, noteId: string, setBusy: (busyText: string?) -> ())
	setBusy("Deleting…")
	local result = invoke("DELETEPLAYERNOTE", userId, noteId)
	local reply: { [string]: any } = if type(result) == "table" then result else {}
	if reply.Ok == true then
		toast("Note deleted.", "success")
		local row = LookupPage.NoteRows[noteId]
		if row then
			LookupPage.NoteRows[noteId] = nil
			row:Destroy()
			LookupPage.CountNotes()
		end
	else
		local message = asString(reply.Message)
		toast(if message and message ~= "" then message else "Couldn't delete the note. Try again in a moment.", "warning")
		setBusy(nil)
	end
	LookupPage.SetNoteBusy(noteId, false)
	LookupPage.NotesChanged(userId)
end

function LookupPage.CreateNote(userId: number, note: Note, order: number)
	local noteId = note.Id
	local key = noteId or "Note " .. order
	if LookupPage.NoteRows[key] then
		return
	end
	local item = newFrame({
		Name = key,
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order,
		Parent = LookupPage.NoteList,
	})
	LookupPage.NoteRows[key] = item
	addCorner(item, THEME.CardRadius)
	addStroke(item)
	addPadding(item, 12, 14)
	addList(item, nil, 6)
	newParagraph({ Name = "Text", Text = note.Text, LayoutOrder = 1, Parent = item })

	local canDelete = note.StaffId == localPlayer.UserId or App.Config.Permissions.DeleteNotes
	local below = newFrame({
		Name = "Below",
		Size = UDim2.new(1, 0, 0, if noteId and canDelete then 28 else 18),
		LayoutOrder = 2,
		Parent = item,
	})
	addList(below, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local meta = newLabel({
		Name = "Meta",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.fromOffset(0, 18),
		LayoutOrder = 1,
		Parent = below,
	})
	addFlex(meta)
	local writtenAt = if note.Time then formatDateTime(note.Time) else "Unknown time"
	local function renderMeta(staff: string)
		meta.Text = string.format("By %s   ·   %s", staff, writtenAt)
	end
	if note.StaffId then
		renderMeta("…")
		withUserName(note.StaffId, function(name: string)
			if meta.Parent then
				renderMeta(name)
			end
		end)
	else
		renderMeta("someone")
	end

	if noteId and canDelete then
		newConfirmButton({
			Name = "Delete",
			Text = "Delete",
			TextSize = THEME.TextSize.Small,
			Size = UDim2.fromOffset(0, 28),
			LayoutOrder = 2,
			Parent = below,
		}, "Confirm delete", function(setBusy)
			LookupPage.DeleteNote(userId, noteId, setBusy)
		end, function(armed: boolean)
			LookupPage.SetNoteBusy(noteId, armed)
		end)
	end
end

-- infractions ---------------------------------------------------------------------------------------
function LookupPage.ClearInfractions()
	for _, child in LookupPage.InfractionList:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

function LookupPage.LoadInfractions(userId: number)
	LookupPage.InfractionToken += 1
	local token = LookupPage.InfractionToken
	LookupPage.InfractionsCard.Visible = true
	LookupPage.ClearInfractions()
	LookupPage.InfractionState.Set("loading", "Loading infractions…")
	setBadge(LookupPage.InfractionCount, "…", THEME.Muted)

	local result = invoke("GETPLAYERINFRACTIONS", userId)
	if token ~= LookupPage.InfractionToken then
		return
	end
	if type(result) ~= "table" then
		setBadge(LookupPage.InfractionCount, "?", THEME.Muted)
		LookupPage.InfractionState.Set("empty", "No infraction record was returned for this user.", function()
			LookupPage.LoadInfractions(userId)
		end)
		return
	end

	local records = {}
	for key, record in result do
		if type(record) == "table" then
			table.insert(records, {
				-- the server deletes by dictionary key, so prefer it over the stored InfractionID
				Id = asString(key) or asString(record.InfractionID) or "?",
				Record = record,
				Time = asNumber(record.InfractionTime) or 0,
			})
		end
	end
	table.sort(records, function(a, b)
		return a.Time > b.Time
	end)

	setBadge(LookupPage.InfractionCount, tostring(#records), if #records > 0 then THEME.Warning else THEME.Muted)
	if #records == 0 then
		LookupPage.InfractionState.Set("empty", "No infractions on record.")
	else
		LookupPage.InfractionState.Set(nil)
	end
	for index, entry in records do
		LookupPage.CreateInfraction(userId, entry, index)
	end
end

function LookupPage.CreateInfraction(userId: number, entry: { Id: string, Record: { [string]: any }, Time: number }, order: number)
	local record = entry.Record
	local kind = asString(record.InfractionType) or "Unknown"
	local colour = THEME.InfractionColours[string.lower(kind)] or THEME.Accent

	local item = newFrame({
		Name = entry.Id,
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order,
		Parent = LookupPage.InfractionList,
	})
	addCorner(item, THEME.CardRadius)
	addStroke(item)
	addPadding(item, 12, 14)
	addList(item, nil, 6)

	local top = newFrame({ Name = "Top", Size = UDim2.new(1, 0, 0, 28), LayoutOrder = 1, Parent = item })
	addList(top, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	newBadge(string.upper(kind), colour, { Name = "Type", LayoutOrder = 1, Parent = top })
	newLabel({
		Name = "Time",
		Text = if entry.Time > 0 then formatDateTime(entry.Time) else "Unknown time",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 2,
		Parent = top,
	})
	local spacer = newFrame({ Name = "Spacer", Size = UDim2.fromOffset(0, 1), LayoutOrder = 3, Parent = top })
	addFlex(spacer)

	if record.CanDelete == true and App.Config.Permissions.ManageInfractions then
		newConfirmButton({
			Name = "Delete",
			Text = "Delete",
			TextSize = THEME.TextSize.Small,
			Size = UDim2.fromOffset(0, 28),
			LayoutOrder = 4,
			Parent = top,
		}, "Confirm delete", function(setBusy)
			setBusy("Deleting…")
			if fire("REMOVEINFRACTION", userId, entry.Id) then
				toast("Delete request sent.", "success")
				task.delay(INFRACTION_RELOAD_DELAY, function()
					local info = LookupPage.Info
					if info and info.UserID == userId then
						LookupPage.LoadInfractions(userId)
					end
				end)
			else
				setBusy(nil)
			end
		end)
	end

	local reason = asString(record.Reason)
	newParagraph({
		Name = "Reason",
		Text = if reason and reason ~= "" then reason else "No reason given.",
		FontFace = FONT.Medium,
		LayoutOrder = 2,
		Parent = item,
	})

	local meta = newParagraph({
		Name = "Meta",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		LayoutOrder = 3,
		Parent = item,
	})
	local duration = asString(record.Duration)
	local function renderMeta(staff: string)
		local parts = { "By " .. staff }
		if duration and duration ~= "" then
			table.insert(parts, "Duration: " .. duration)
		end
		meta.Text = table.concat(parts, "   ·   ")
	end
	local staffId = asNumber(record.StaffMemberID)
	if staffId then
		renderMeta("…")
		withUserName(staffId, function(name: string)
			if meta.Parent then
				renderMeta(string.format("%s (%s)", name, tostring(staffId)))
			end
		end)
	else
		renderMeta("SRX (automatic)")
	end

	local idRow = newFrame({ Name = "Id", Size = UDim2.new(1, 0, 0, 16), LayoutOrder = 4, Parent = item })
	newLabel({
		Name = "Caption",
		Text = "ID",
		FontFace = FONT.SemiBold,
		TextColor3 = THEME.Muted,
		TextSize = 11,
		Size = UDim2.new(0, 22, 1, 0),
		Parent = idRow,
	})
	newCopyField({
		Name = "Value",
		Text = entry.Id,
		FontFace = FONT.Regular,
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		Position = UDim2.fromOffset(24, 0),
		Size = UDim2.new(1, -24, 1, 0),
		Parent = idRow,
	})
end

----------------------------------------------------------------
-- page: logs (chat / commands / security, live, newest first, capped)
----------------------------------------------------------------
type LogEntry = { UserId: number?, Time: number, Text: string, Server: string?, Key: string, Raw: any }
type LogRow = { Entry: LogEntry, Frame: Frame, Name: string }
type LogTab = {
	Id: string,
	Action: string,
	EmptyText: string,
	List: ScrollingFrame,
	State: any,
	Rows: { LogRow },
	Keys: { [string]: boolean },
	Pending: { any },
	Loaded: boolean,
	Loading: boolean,
	Failed: boolean,
	Order: number,
}

LogsPage.Tabs = {} :: { [string]: LogTab }
LogsPage.Active = "chat"
LogsPage.Query = ""

do
	local page = newFrame({ Name = "Logs" })
	addPadding(page, THEME.PagePadding)
	LogsPage.Frame = page

	local toolbar = newFrame({ Name = "Toolbar", Size = UDim2.new(1, 0, 0, 38), Parent = page })
	addList(toolbar, Enum.FillDirection.Horizontal, 12, { VerticalAlignment = Enum.VerticalAlignment.Center })
	LogsPage.Switch = newSegmented({
		{ Id = "chat", Label = "Chat" },
		{ Id = "commands", Label = "Commands" },
		{ Id = "security", Label = "Security" },
	}, function(id: string)
		LogsPage.ShowTab(id)
	end, { Size = UDim2.fromOffset(0, 38), LayoutOrder = 1, Parent = toolbar })
	LogsPage.Switch.Set("chat")

	local searchHolder, searchBox = newInput({ Size = UDim2.fromOffset(0, 38), LayoutOrder = 2, Parent = toolbar }, "Filter by username or text…")
	addFlex(searchHolder)
	LogsPage.CountLabel = newLabel({
		Name = "Count",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 20),
		LayoutOrder = 3,
		Parent = toolbar,
	})
	searchBox:GetPropertyChangedSignal("Text"):Connect(function()
		LogsPage.Query = string.lower(trim(searchBox.Text))
		LogsPage.ApplyFilter()
	end)

	local function createTab(id: string, action: string, emptyText: string)
		local list = newScroll({
			Name = id,
			Position = UDim2.fromOffset(0, 54),
			Size = UDim2.new(1, 0, 1, -54),
			Visible = id == LogsPage.Active,
			Parent = page,
		})
		addList(list, nil, 6)
		addPadding(list, 0, 8, 4, 0)
		local tab: LogTab = {
			Id = id,
			Action = action,
			EmptyText = emptyText,
			List = list,
			-- most negative LayoutOrder so the state message always sits above the newest row
			State = newStateView(list, -2147483647),
			Rows = {},
			Keys = {},
			Pending = {},
			Loaded = false,
			Loading = false,
			Failed = false,
			Order = 0,
		}
		tab.State.Set("loading", "Loading logs…")
		LogsPage.Tabs[id] = tab
	end
	createTab("chat", "GETMSGLOGS", "No chat messages yet.")
	createTab("commands", "GETCMDLOGS", "No commands have been logged yet.")
	createTab("security", "GETSECURITYLOGS", "Nobody has been caught exploiting or spamming in this server.")
end

local function readLogEntry(raw: any): LogEntry?
	if type(raw) ~= "table" then
		return nil
	end
	local userId = asNumber(raw[1])
	local stamp = asNumber(raw[2]) or os.time()
	local text = asString(raw[3]) or ""
	return {
		UserId = userId,
		Time = stamp,
		Text = text,
		-- commands run in another server carry that server's id
		Server = asString(raw[4]),
		Key = tostring(userId) .. "|" .. tostring(stamp) .. "|" .. text,
		Raw = raw,
	}
end

local function formatLogTime(unix: number): string
	local stamp, today = dateParts(unix), dateParts(nil)
	if stamp == nil or today == nil then
		return "?"
	end
	if stamp.year == today.year and stamp.yday == today.yday then
		return formatClock(unix)
	end
	return string.format("%s %d · %s", MONTHS[stamp.month] or "?", stamp.day, formatClock(unix))
end

function LogsPage.Matches(row: LogRow): boolean
	local query = LogsPage.Query
	return query == "" or string.find(row.Name, query, 1, true) ~= nil or lowerContains(row.Entry.Text, query)
end

function LogsPage.UpdateState(tab: LogTab)
	local shown = 0
	for _, row in tab.Rows do
		if row.Frame.Visible then
			shown += 1
		end
	end
	local total = #tab.Rows
	if tab.Failed then
		tab.State.Set(
			"error",
			if total == 0 then "Couldn't load the logs." else "Older entries couldn't be loaded.",
			function()
				LogsPage.Load(tab)
			end
		)
	elseif not tab.Loaded then
		tab.State.Set("loading", "Loading logs…")
	elseif total == 0 then
		tab.State.Set("empty", tab.EmptyText)
	elseif shown == 0 then
		tab.State.Set("empty", "No entries match your filter.")
	else
		tab.State.Set(nil)
	end
	if tab.Id == LogsPage.Active then
		if LogsPage.Query == "" then
			LogsPage.CountLabel.Text = if total == 1 then "1 entry" else string.format("%d entries", total)
		else
			LogsPage.CountLabel.Text = string.format("%d of %d", shown, total)
		end
	end
end

function LogsPage.CreateRow(tab: LogTab, entry: LogEntry): LogRow
	tab.Order -= 1
	local frame = newFrame({
		Name = "Entry",
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = tab.Order,
		Parent = tab.List,
	})
	addCorner(frame, THEME.CardRadius)
	addPadding(frame, 10, 12)
	local face = newAvatar(28, { Parent = frame })
	setHeadshot(face, entry.UserId)

	local column = newFrame({
		Name = "Body",
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.fromOffset(40, 0),
		Size = UDim2.new(1, -40, 0, 0),
		Parent = frame,
	})
	addList(column, nil, 2)
	local heading = newFrame({ Name = "Heading", Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1, Parent = column })
	addList(heading, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local nameLabel = newLabel({
		Name = "Name",
		Text = "…",
		FontFace = FONT.SemiBold,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		LayoutOrder = 1,
		Parent = heading,
	})
	newLabel({
		Name = "Time",
		Text = formatLogTime(entry.Time),
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		LayoutOrder = 2,
		Parent = heading,
	})
	if entry.Server then
		newBadge("Other server", THEME.Accent, { Name = "Server", Size = UDim2.fromOffset(0, 18), LayoutOrder = 3, Parent = heading })
	end
	newParagraph({ Name = "Text", Text = entry.Text, TextSize = THEME.TextSize.Small, LayoutOrder = 2, Parent = column })

	local row: LogRow = { Entry = entry, Frame = frame, Name = "" }
	local userId = entry.UserId
	if userId then
		withUserName(userId, function(name: string)
			row.Name = string.lower(name)
			if frame.Parent then
				nameLabel.Text = name
				if LogsPage.Query ~= "" then
					frame.Visible = LogsPage.Matches(row)
				end
			end
		end)
	else
		nameLabel.Text = "Unknown"
	end
	frame.Visible = LogsPage.Matches(row)
	return row
end

-- entries must be in chronological order (oldest first)
function LogsPage.Append(tab: LogTab, entries: { any })
	for index = math.max(1, #entries - MAX_LOG_ROWS + 1), #entries do
		local entry = readLogEntry(entries[index])
		if entry and not tab.Keys[entry.Key] then
			tab.Keys[entry.Key] = true
			table.insert(tab.Rows, LogsPage.CreateRow(tab, entry))
		end
	end
	while #tab.Rows > MAX_LOG_ROWS do
		local oldest = table.remove(tab.Rows, 1)
		if oldest then
			tab.Keys[oldest.Entry.Key] = nil
			oldest.Frame:Destroy()
		end
	end
	LogsPage.UpdateState(tab)
end

function LogsPage.Clear(tab: LogTab)
	for _, row in tab.Rows do
		row.Frame:Destroy()
	end
	table.clear(tab.Rows)
	table.clear(tab.Keys)
	tab.Order = 0
end

function LogsPage.Load(tab: LogTab)
	if tab.Loading then
		return
	end
	tab.Loading = true
	if #tab.Rows == 0 then
		tab.State.Set("loading", "Loading logs…")
	end
	local result = invoke(tab.Action)
	tab.Loading = false

	-- rebuild from scratch so entries that arrived live while loading keep their order
	local merged = {}
	if type(result) == "table" then
		for _, raw in result do
			table.insert(merged, raw)
		end
	end
	for _, row in tab.Rows do
		table.insert(merged, row.Entry.Raw)
	end
	for _, raw in tab.Pending do
		table.insert(merged, raw)
	end
	LogsPage.Clear(tab)
	tab.Pending = {}
	tab.Loaded = true
	tab.Failed = type(result) ~= "table"
	LogsPage.Append(tab, merged)
end

function LogsPage.Live(id: string, raw: any)
	local tab = LogsPage.Tabs[id]
	if tab == nil then
		return
	end
	if tab.Loaded and not tab.Loading then
		LogsPage.Append(tab, { raw })
	else
		table.insert(tab.Pending, raw)
		while #tab.Pending > MAX_LOG_ROWS do
			table.remove(tab.Pending, 1)
		end
	end
end

function LogsPage.ApplyFilter()
	for _, tab in LogsPage.Tabs do
		for _, row in tab.Rows do
			row.Frame.Visible = LogsPage.Matches(row)
		end
		LogsPage.UpdateState(tab)
	end
end

function LogsPage.ShowTab(id: string)
	LogsPage.Active = id
	for tabId, tab in LogsPage.Tabs do
		tab.List.Visible = tabId == id
	end
	LogsPage.Switch.Set(id)
	local tab = LogsPage.Tabs[id]
	if tab then
		LogsPage.UpdateState(tab)
	end
end

----------------------------------------------------------------
-- page: help requests
----------------------------------------------------------------
type HelpRow = { Frame: Frame, Details: TextLabel, Member: Player, RequestedAt: number?, Sequence: number }

HelpPage.Rows = {} :: { [number]: HelpRow }
HelpPage.Failed = false
HelpPage.Sequence = 0

do
	local page = newScroll({ Name = "HelpRequests" })
	addPadding(page, THEME.PagePadding)
	addList(page, nil, 12)
	HelpPage.Frame = page

	local _, actions = newHeader(page, "Help requests", "Players who asked for help. Teleport to them to respond.", 1)
	HelpPage.CountBadge = newBadge("0 open", THEME.Muted, { Name = "Count", LayoutOrder = 1, Parent = actions })
	newButton({
		Name = "Refresh",
		Text = "Refresh",
		Size = UDim2.fromOffset(0, 30),
		LayoutOrder = 2,
		Parent = actions,
	}, "ghost", function()
		HelpPage.Load()
	end)

	HelpPage.List = newFrame({
		Name = "List",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = page,
	})
	addList(HelpPage.List, nil, 8)
	HelpPage.State = newStateView(page, 3)
	HelpPage.State.Set("empty", "No open help requests.")
end

function HelpPage.UpdateCount()
	local count = 0
	for _ in HelpPage.Rows do
		count += 1
	end
	Nav.SetCount("help", count)
	setBadge(HelpPage.CountBadge, string.format("%d open", count), if count > 0 then THEME.Warning else THEME.Muted)
	if count > 0 then
		HelpPage.State.Set(nil)
	elseif not HelpPage.Failed then
		HelpPage.State.Set("empty", "No open help requests.")
	end
end

function HelpPage.DetailsText(row: HelpRow): string
	local requestedAt = row.RequestedAt
	if requestedAt == nil then
		return string.format("@%s   ·   waiting for staff", row.Member.Name)
	end
	return string.format(
		"@%s   ·   requested %s   ·   waiting %s",
		row.Member.Name,
		formatLogTime(requestedAt),
		formatElapsed(os.time() - requestedAt)
	)
end

-- oldest request first; requests without a time (older servers) predate the panel, so they lead
function HelpPage.Sort()
	local rows = {}
	for _, row in HelpPage.Rows do
		table.insert(rows, row)
	end
	table.sort(rows, function(a, b)
		local timeA, timeB = a.RequestedAt or 0, b.RequestedAt or 0
		if timeA ~= timeB then
			return timeA < timeB
		end
		return a.Sequence < b.Sequence
	end)
	for index, row in rows do
		row.Frame.LayoutOrder = index
	end
end

-- called once per second by the ticker so "waiting N min" stays current
function HelpPage.Tick()
	for _, row in HelpPage.Rows do
		if row.RequestedAt then
			row.Details.Text = HelpPage.DetailsText(row)
		end
	end
end

-- requestedAt: unix time of the request when the server sent one
function HelpPage.Add(member: Player, requestedAt: number?)
	if not App.Config.Permissions.HelpRequests or member.Parent == nil then
		return
	end
	local existing = HelpPage.Rows[member.UserId]
	if existing then
		if requestedAt and existing.RequestedAt == nil then
			existing.RequestedAt = requestedAt
			existing.Details.Text = HelpPage.DetailsText(existing)
			HelpPage.Sort()
		end
		return
	end
	HelpPage.Sequence += 1
	local frame = newFrame({
		Name = tostring(member.UserId),
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 60),
		Parent = HelpPage.List,
	})
	addCorner(frame, THEME.CardRadius)
	addStroke(frame)
	local face = newAvatar(40, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 12, 0.5, 0),
		Parent = frame,
	})
	setHeadshot(face, member.UserId)

	local names = newFrame({
		Name = "Names",
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 64, 0.5, 0),
		Size = UDim2.new(1, -196, 0, 38),
		Parent = frame,
	})
	addList(names, nil, 2, { VerticalAlignment = Enum.VerticalAlignment.Center })
	newLabel({
		Name = "DisplayName",
		Text = member.DisplayName,
		FontFace = FONT.SemiBold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 18),
		LayoutOrder = 1,
		Parent = names,
	})
	local details = newLabel({
		Name = "Details",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = UDim2.new(1, 0, 0, 16),
		LayoutOrder = 2,
		Parent = names,
	})
	newButton({
		Name = "Teleport",
		Text = "Teleport",
		AnchorPoint = Vector2.new(1, 0.5),
		Position = UDim2.new(1, -12, 0.5, 0),
		Parent = frame,
	}, "primary", function()
		if fire("HANDLEHELPREQ", member) then
			toast("Teleporting to " .. member.DisplayName .. "…", "info")
		end
	end)

	local row: HelpRow = {
		Frame = frame,
		Details = details,
		Member = member,
		RequestedAt = requestedAt,
		Sequence = HelpPage.Sequence,
	}
	details.Text = HelpPage.DetailsText(row)
	HelpPage.Rows[member.UserId] = row
	HelpPage.Sort()
	HelpPage.UpdateCount()
end

function HelpPage.Remove(userId: number)
	local row = HelpPage.Rows[userId]
	if row then
		HelpPage.Rows[userId] = nil
		row.Frame:Destroy()
		HelpPage.UpdateCount()
	end
end

function HelpPage.Clear()
	for userId in HelpPage.Rows do
		HelpPage.Remove(userId)
	end
	HelpPage.Failed = false
	HelpPage.UpdateCount()
end

function HelpPage.Load()
	if not App.Config.Permissions.HelpRequests then
		return
	end
	local result = invoke("GETALLHELPREQUESTS")
	if not App.Config.Permissions.HelpRequests then
		return
	end
	if type(result) ~= "table" then
		HelpPage.Failed = true
		HelpPage.State.Set("error", "Couldn't load help requests.", HelpPage.Load)
		return
	end
	HelpPage.Failed = false
	-- { [userId] = unix request time } (older servers send true); keys become strings over the network
	local open = {}
	for key, requested in result do
		local userId = asNumber(key)
		local member = if userId and requested then Players:GetPlayerByUserId(userId) else nil
		if member then
			open[member.UserId] = true
			HelpPage.Add(member, asNumber(requested))
		end
	end
	for userId in HelpPage.Rows do
		if not open[userId] then
			HelpPage.Remove(userId)
		end
	end
	HelpPage.UpdateCount()
end

----------------------------------------------------------------
-- page: help tickets (the open ones, each in a dialog with its answers)
----------------------------------------------------------------
type TicketSummary = {
	Id: string,
	UserId: number,
	Username: string,
	TargetId: number?,
	TargetName: string,
	Reason: string,
	CreatedAt: number?,
	Answers: number,
}
type TicketAnswer = { StaffId: number?, StaffName: string, Text: string, At: number? }
type Ticket = {
	Summary: TicketSummary,
	Reason: string?,
	Evidence: string?,
	Notes: string?,
	Answers: { TicketAnswer },
	Closed: boolean,
	ClosedAt: number?,
	ClosedBy: string?,
}
type TicketRow = { Frame: TextButton, Waiting: TextLabel, Answers: TextLabel, Summary: TicketSummary, Sequence: number }

TicketsPage.Rows = {} :: { [string]: TicketRow } -- the open ones, by ID
TicketsPage.Closed = {} :: { [string]: boolean } -- these stay closed, whatever older messages about them still arrive
TicketsPage.Fresh = {} :: { [string]: boolean } -- the server told about these while the list was loading
TicketsPage.Sequence = 0
TicketsPage.Token = 0
TicketsPage.Loading = false
TicketsPage.Failed = false
TicketsPage.Shown = nil :: any -- the ticket in the dialog, with the parts of the dialog that change

TicketsPage.Composer = Composer.New({
	Name = "Send",
	Idle = "Send answer",
	Placeholder = "Write an answer…",
	Empty = "Write an answer first.",
	Failed = "Couldn't send the answer. Try again in a moment.",
	Request = function(text: string, ticketId: string)
		local shown = TicketsPage.Shown
		return if shown then invoke("ANSWERHELPTICKET", ticketId, shown.Summary.UserId, text) else nil
	end,
	Taken = function(answer: any, ticketId: string)
		toast("Answer sent.", "success")
		local ticket = TicketsPage.ReadTicket(answer.Ticket)
		if ticket and ticket.Summary.Id == ticketId then
			TicketsPage.Apply(ticket)
		else
			TicketsPage.FetchAgain(ticketId)
		end
	end,
	Refused = function(ticketId: string)
		TicketsPage.FetchAgain(ticketId) -- it may have been closed, or have as many answers as it can get
	end,
})

do
	local page = newScroll({ Name = "HelpTickets" })
	addPadding(page, THEME.PagePadding)
	addList(page, nil, 12)
	TicketsPage.Frame = page

	local _, actions = newHeader(page, "Help tickets", "Reports players sent to the staff team. Click one to read and answer it.", 1)
	TicketsPage.CountBadge = newBadge("0 open", THEME.Muted, { Name = "Count", LayoutOrder = 1, Parent = actions })
	newButton({
		Name = "Refresh",
		Text = "Refresh",
		Size = UDim2.fromOffset(0, 30),
		LayoutOrder = 2,
		Parent = actions,
	}, "ghost", function()
		TicketsPage.Load()
	end)

	TicketsPage.List = newFrame({
		Name = "List",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = page,
	})
	addList(TicketsPage.List, nil, 8)
	TicketsPage.State = newStateView(page, 3)
end

function TicketsPage.ReadSummary(raw: any): TicketSummary?
	if type(raw) ~= "table" then
		return nil
	end
	local id, userId, targetId = asString(raw.Id), asNumber(raw.UserId), asNumber(raw.TargetId)
	if id == nil or id == "" or userId == nil then
		return nil
	end
	local username, targetName = asString(raw.Username) or "", asString(raw.TargetName) or ""
	if targetName == "" then
		targetName = if targetId then "User " .. tostring(targetId) else "a player"
	end
	return {
		Id = id,
		UserId = userId,
		Username = if username ~= "" then username else "User " .. tostring(userId),
		TargetId = targetId,
		TargetName = targetName,
		Reason = asString(raw.Reason) or "",
		CreatedAt = App.ReadTime(raw.CreatedAt),
		Answers = math.max(0, math.floor(asNumber(raw.Answers) or 0)),
	}
end

-- what a player wrote; nil when they left it empty (which the server keeps as "N/A"). A pile of empty lines becomes one
function TicketsPage.ReadText(value: any): string?
	local text = trim(asString(value) or "")
	if text == "" or text == "N/A" then
		return nil
	end
	return (string.gsub(text, "\n%s*\n%s*\n", "\n\n"))
end

function TicketsPage.ReadTicket(raw: any): Ticket?
	local summary = TicketsPage.ReadSummary(raw)
	if summary == nil then
		return nil
	end
	local answers: { TicketAnswer } = {}
	if type(raw.Answers) == "table" then
		for _, entry in raw.Answers do
			local text = if type(entry) == "table" then asString(entry.Text) else nil
			if text and text ~= "" then
				local staffName = asString(entry.StaffName) or ""
				table.insert(answers, {
					StaffId = asNumber(entry.StaffId),
					StaffName = if staffName ~= "" then staffName else "Staff",
					Text = text,
					At = App.ReadTime(entry.At),
				})
			end
		end
	end
	summary.Answers = #answers
	return {
		Summary = summary,
		Reason = TicketsPage.ReadText(raw.Reason),
		Evidence = TicketsPage.ReadText(raw.Evidence),
		Notes = TicketsPage.ReadText(raw.Notes),
		Answers = answers,
		Closed = string.lower(asString(raw.Status) or "") == "closed",
		ClosedAt = App.ReadTime(raw.ClosedAt),
		ClosedBy = if type(raw.ClosedBy) == "table" then asString(raw.ClosedBy.Username) else nil,
	}
end

-- the list ------------------------------------------------------------------------------------------
function TicketsPage.WaitingText(summary: TicketSummary): string
	if summary.CreatedAt == nil then
		return "waiting for staff"
	end
	return "waiting " .. formatElapsed(os.time() - summary.CreatedAt)
end

-- called once per second by the ticker so "waiting N min" stays current
function TicketsPage.Tick()
	for _, row in TicketsPage.Rows do
		row.Waiting.Text = TicketsPage.WaitingText(row.Summary)
	end
end

-- the number of open tickets, and whether they're loading, couldn't be loaded or there are none
function TicketsPage.Paint()
	local count = 0
	for _ in TicketsPage.Rows do
		count += 1
	end
	Nav.SetCount("tickets", count)
	if TicketsPage.Loading then
		setBadge(TicketsPage.CountBadge, "…", THEME.Muted)
	else
		setBadge(TicketsPage.CountBadge, string.format("%d open", count), if count > 0 then THEME.Warning else THEME.Muted)
	end
	if TicketsPage.Failed then
		TicketsPage.State.Set(
			"error",
			if count == 0 then "Couldn't load the help tickets." else "Couldn't load the latest help tickets.",
			TicketsPage.Load
		)
	elseif count > 0 then
		TicketsPage.State.Set(nil)
	elseif TicketsPage.Loading then
		TicketsPage.State.Set("loading", "Loading help tickets…")
	else
		TicketsPage.State.Set("empty", "No open help tickets.")
	end
end

-- oldest ticket first
function TicketsPage.Sort()
	local rows = {}
	for _, row in TicketsPage.Rows do
		table.insert(rows, row)
	end
	table.sort(rows, function(a, b)
		local timeA, timeB = a.Summary.CreatedAt or 0, b.Summary.CreatedAt or 0
		if timeA ~= timeB then
			return timeA < timeB
		end
		return a.Sequence < b.Sequence
	end)
	for index, row in rows do
		row.Frame.LayoutOrder = index
	end
end

-- adds a ticket to the list, or updates how many answers it has (callers sort and paint once they're done)
function TicketsPage.Put(summary: TicketSummary)
	if TicketsPage.Closed[summary.Id] or not App.Config.Permissions.HelpTickets then
		return
	end
	local row = TicketsPage.Rows[summary.Id]
	if row then
		-- answers never go away, so the higher number is the current one
		row.Summary.Answers = math.max(row.Summary.Answers, summary.Answers)
	else
		row = TicketsPage.CreateRow(summary)
		TicketsPage.Rows[summary.Id] = row
	end
	local answers = row.Summary.Answers
	setBadge(
		row.Answers,
		if answers == 0 then "No answers yet" elseif answers == 1 then "1 answer" else string.format("%d answers", answers),
		if answers == 0 then THEME.Warning else THEME.Accent
	)
end

function TicketsPage.CreateRow(summary: TicketSummary): TicketRow
	TicketsPage.Sequence += 1
	local frame: TextButton = make("TextButton", {
		Name = summary.Id,
		AutoButtonColor = false,
		AutomaticSize = Enum.AutomaticSize.Y,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
		Text = "",
		Parent = TicketsPage.List,
	})
	addCorner(frame, THEME.CardRadius)
	addPadding(frame, 12)
	styleButton(frame, "secondary")
	local face = newAvatar(40, { Parent = frame })
	setHeadshot(face, summary.UserId)
	newLabel({
		Name = "Chevron",
		Text = "›",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Heading,
		TextXAlignment = Enum.TextXAlignment.Center,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, 0, 0, 8),
		Size = UDim2.fromOffset(18, 24),
		Parent = frame,
	})

	local column = newFrame({
		Name = "Text",
		AutomaticSize = Enum.AutomaticSize.Y,
		Position = UDim2.fromOffset(52, 0),
		Size = UDim2.new(1, -78, 0, 0),
		Parent = frame,
	})
	addList(column, nil, 4)
	newParagraph({
		Name = "Title",
		Text = string.format("%s reported %s", summary.Username, summary.TargetName),
		FontFace = FONT.SemiBold,
		LayoutOrder = 1,
		Parent = column,
	})
	local reason = newParagraph({
		Name = "Reason",
		Text = singleLine(summary.Reason),
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Small,
		TextTruncate = Enum.TextTruncate.AtEnd,
		LayoutOrder = 2,
		Parent = column,
	})
	make("UISizeConstraint", { MaxSize = Vector2.new(math.huge, 34), Parent = reason }) -- two lines
	local details = newFrame({ Name = "Details", Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 3, Parent = column })
	addList(details, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local waiting = newLabel({
		Name = "Waiting",
		Text = TicketsPage.WaitingText(summary),
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		LayoutOrder = 1,
		Parent = details,
	})
	local answers = newBadge("", THEME.Muted, { Name = "Answers", LayoutOrder = 2, Parent = details })

	frame.Activated:Connect(function()
		TicketsPage.Open(summary)
	end)
	return { Frame = frame, Waiting = waiting, Answers = answers, Summary = summary, Sequence = TicketsPage.Sequence }
end

function TicketsPage.Remove(id: string)
	local row = TicketsPage.Rows[id]
	if row then
		TicketsPage.Rows[id] = nil
		row.Frame:Destroy()
	end
end

function TicketsPage.Load()
	if not App.Config.Permissions.HelpTickets or TicketsPage.Loading then
		return
	end
	TicketsPage.Token += 1
	local token = TicketsPage.Token
	TicketsPage.Loading = true
	TicketsPage.Failed = false
	table.clear(TicketsPage.Fresh)
	TicketsPage.Paint()
	local result = invoke("GETHELPTICKETS")
	if token ~= TicketsPage.Token then
		return -- the permission went away
	end
	TicketsPage.Loading = false
	local list = if type(result) == "table" then result.Tickets else nil
	if type(list) == "table" then
		local open = {}
		for _, raw in list do
			local summary = TicketsPage.ReadSummary(raw)
			if summary then
				open[summary.Id] = true
				TicketsPage.Put(summary)
			end
		end
		for id in TicketsPage.Rows do
			if not open[id] and not TicketsPage.Fresh[id] then
				TicketsPage.Remove(id)
			end
		end
		TicketsPage.Sort()
	else
		TicketsPage.Failed = true
	end
	TicketsPage.Paint()
end

-- without the permission, nothing about tickets stays on screen
function TicketsPage.Clear()
	TicketsPage.Token += 1
	TicketsPage.Loading = false
	TicketsPage.Failed = false
	for id in TicketsPage.Rows do
		TicketsPage.Remove(id)
	end
	TicketsPage.Paint()
	if TicketsPage.Shown then
		closeModal()
		toast("You can't see help tickets any more.", "warning")
	end
end

function TicketsPage.MarkClosed(id: string)
	TicketsPage.Closed[id] = true
	TicketsPage.Remove(id)
	TicketsPage.Paint()
	if TicketsPage.Shown == nil or TicketsPage.Shown.Id ~= id then
		TicketsPage.Composer.Drafts[id] = nil
	end
end

-- "helpticket" from the server: a player sent one, or a staff member answered or closed one (maybe in another server)
function TicketsPage.Live(op: any, raw: any)
	local summary = TicketsPage.ReadSummary(raw)
	if summary == nil or not App.Config.Permissions.HelpTickets then
		return
	end
	local kind = string.lower(tostring(op))
	local shown = TicketsPage.Shown
	if shown and shown.Id ~= summary.Id then
		shown = nil
	end
	if kind == "closed" then
		TicketsPage.MarkClosed(summary.Id)
		if shown and shown.Ticket and not shown.Ticket.Closed then
			shown.Ticket.Closed = true
			TicketsPage.Render(shown)
			if not shown.Closing then
				toast("This ticket was just closed.", "info")
				TicketsPage.Refetch() -- for who did it
			end
		end
	elseif kind == "new" or kind == "answered" then
		TicketsPage.Fresh[summary.Id] = true
		TicketsPage.Put(summary)
		TicketsPage.Sort()
		TicketsPage.Paint()
		if shown then
			shown.Expected = math.max(shown.Expected, summary.Answers)
			TicketsPage.Refetch()
		end
	end
end

-- the dialog ----------------------------------------------------------------------------------------
-- one of the two players a ticket is about; opens them in User Lookup
function TicketsPage.CreatePerson(parent: Instance, order: number, caption: string, name: string, userId: number?)
	local tile: TextButton = make("TextButton", {
		Name = caption,
		AutoButtonColor = false,
		BorderSizePixel = 0,
		Size = UDim2.new(0.5, -5, 1, 0),
		Text = "",
		LayoutOrder = order,
		Parent = parent,
	})
	addCorner(tile)
	styleButton(tile, "secondary")
	local face = newAvatar(36, {
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 10, 0.5, 0),
		Parent = tile,
	})
	setHeadshot(face, userId)
	newLabel({
		Name = "Caption",
		Text = string.upper(caption),
		FontFace = FONT.SemiBold,
		TextColor3 = THEME.Muted,
		TextSize = 11,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(56, 10),
		Size = UDim2.new(1, -122, 0, 14),
		Parent = tile,
	})
	newLabel({
		Name = "LookUp",
		Text = "Look up",
		FontFace = FONT.SemiBold,
		TextColor3 = THEME.Accent,
		TextSize = THEME.TextSize.Caption,
		TextXAlignment = Enum.TextXAlignment.Right,
		AnchorPoint = Vector2.new(1, 0),
		Position = UDim2.new(1, -12, 0, 10),
		Size = UDim2.fromOffset(50, 14),
		Parent = tile,
	})
	newLabel({
		Name = "Username",
		Text = name,
		FontFace = FONT.SemiBold,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Position = UDim2.fromOffset(56, 27),
		Size = UDim2.new(1, -68, 0, 18),
		Parent = tile,
	})
	tile.Activated:Connect(function()
		closeModal()
		LookupPage.Open(if userId then tostring(userId) else name)
	end)
end

function TicketsPage.CreateSection(parent: Instance, order: number, caption: string): Frame
	local section = newFrame({
		Name = caption,
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order,
		Parent = parent,
	})
	addList(section, nil, 6)
	newLabel({
		Name = "Caption",
		Text = string.upper(caption),
		FontFace = FONT.SemiBold,
		TextColor3 = THEME.Muted,
		TextSize = 11,
		Size = UDim2.new(1, 0, 0, 14),
		LayoutOrder = 0,
		Parent = section,
	})
	return section
end

function TicketsPage.CreateAnswer(parent: Instance, order: number, answer: TicketAnswer)
	local card = newFrame({
		Name = "Answer",
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = THEME.Surface,
		BackgroundTransparency = THEME.SurfaceTransparency,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = order,
		Parent = parent,
	})
	addCorner(card)
	addPadding(card, 10, 12)
	addList(card, nil, 4)
	local heading = newFrame({ Name = "Heading", Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 1, Parent = card })
	addList(heading, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	newLabel({
		Name = "Staff",
		Text = answer.StaffName,
		FontFace = FONT.SemiBold,
		TextSize = THEME.TextSize.Small,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		LayoutOrder = 1,
		Parent = heading,
	})
	newLabel({
		Name = "Time",
		Text = if answer.At then formatDateTime(answer.At) else "Unknown time",
		TextColor3 = THEME.Muted,
		TextSize = THEME.TextSize.Caption,
		AutomaticSize = Enum.AutomaticSize.X,
		Size = UDim2.fromOffset(0, 18),
		LayoutOrder = 2,
		Parent = heading,
	})
	newParagraph({ Name = "Text", Text = answer.Text, LayoutOrder = 2, Parent = card })
end

function TicketsPage.Open(summary: TicketSummary)
	local body, footer = openModal(
		string.format("%s reported %s", summary.Username, summary.TargetName),
		if summary.CreatedAt then "Sent " .. formatDateTime(summary.CreatedAt) else nil
	)
	local shown: any = {
		Id = summary.Id,
		Summary = summary,
		Ticket = nil, -- once it's loaded
		Expected = 0, -- how many answers it has, as far as the server told
		Closing = false,
		Token = 0,
		Body = body,
	}
	TicketsPage.Shown = shown
	Modal.OnClose = function()
		TicketsPage.Shown = nil
		Composer.Detach(TicketsPage.Composer)
		if TicketsPage.Closed[shown.Id] then
			TicketsPage.Composer.Drafts[shown.Id] = nil
		end
	end

	local people = newFrame({ Name = "People", Size = UDim2.new(1, 0, 0, 56), LayoutOrder = 1, Parent = body })
	addList(people, Enum.FillDirection.Horizontal, 10)
	TicketsPage.CreatePerson(people, 1, "Reported player", summary.TargetName, summary.TargetId)
	TicketsPage.CreatePerson(people, 2, "Sent by", summary.Username, summary.UserId)

	-- filled by Render; the text box is outside of it, so it isn't touched when something changes
	shown.Details = newFrame({
		Name = "Details",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Visible = false,
		Parent = body,
	})
	addList(shown.Details, nil, 14)
	shown.State = newStateView(body, 3)
	shown.Answer = TicketsPage.CreateSection(body, 4, "Your answer")
	shown.Hint = Composer.Build(TicketsPage.Composer, shown.Answer, 1, footer)
	shown.CloseButton = newConfirmButton({
		Name = "CloseTicket",
		Text = "Close ticket",
		LayoutOrder = 1,
		Parent = footer,
	}, "Confirm close", function(setBusy)
		TicketsPage.Close(shown, setBusy)
	end)
	shown.Done = newButton({ Name = "Done", Text = "Done", LayoutOrder = 4, Parent = footer }, "secondary", closeModal)

	Composer.Open(TicketsPage.Composer, shown.Id)
	TicketsPage.PaintDialog(shown)
	task.spawn(TicketsPage.Fetch, shown)
end

-- what can be done with the ticket in the dialog
function TicketsPage.PaintDialog(shown: any)
	local composer = TicketsPage.Composer
	local loaded = shown.Ticket ~= nil
	local closed = loaded and shown.Ticket.Closed
	composer.Locked = not loaded or closed or shown.Closing
	Composer.Paint(composer)
	if composer.Button then
		composer.Button.Visible = not closed
	end
	shown.CloseButton.Visible = not closed
	if not shown.Closing then
		setButtonEnabled(shown.CloseButton, loaded)
	end
	shown.Done.Visible = closed
	-- an answer that was being written when it got closed can still be copied
	shown.Answer.Visible = loaded and (not closed or composer.Drafts[shown.Id] ~= nil)
	shown.Hint.Text = if closed
		then "This ticket was closed, so it can't be answered any more."
		else string.format("%s sees your answer in the game. You can send %s.", shown.Summary.Username, Composer.Pace())
	shown.Hint.TextColor3 = if closed then THEME.Warning else THEME.Muted
end

function TicketsPage.Render(shown: any)
	local ticket: Ticket = shown.Ticket
	local details: Frame = shown.Details
	local isTyping = TicketsPage.Composer.Box ~= nil and TicketsPage.Composer.Box:IsFocused()
	local before = shown.Answer.AbsolutePosition.Y
	for _, child in details:GetChildren() do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
	details.Visible = true
	shown.State.Set(nil)

	if ticket.Closed then
		local notice = newFrame({
			Name = "Closed",
			AutomaticSize = Enum.AutomaticSize.Y,
			BackgroundColor3 = THEME.Warning,
			BackgroundTransparency = 0.88,
			Size = UDim2.new(1, 0, 0, 0),
			LayoutOrder = 1,
			Parent = details,
		})
		addCorner(notice)
		addPadding(notice, 10, 12)
		newParagraph({
			Name = "Message",
			Text = "This ticket was closed"
				.. (if ticket.ClosedBy and ticket.ClosedBy ~= "" then " by " .. ticket.ClosedBy else "")
				.. (if ticket.ClosedAt then " on " .. formatDateTime(ticket.ClosedAt) else "")
				.. ".",
			TextColor3 = THEME.Warning,
			TextSize = THEME.TextSize.Small,
			Parent = notice,
		})
	end
	newParagraph({
		Name = "Text",
		Text = ticket.Reason or "No reason given.",
		TextColor3 = if ticket.Reason then THEME.Text else THEME.Muted,
		LayoutOrder = 1,
		Parent = TicketsPage.CreateSection(details, 2, "Reason"),
	})
	if ticket.Evidence then
		-- can be selected and copied, as it's often a link
		newCopyField({
			Name = "Text",
			AutomaticSize = Enum.AutomaticSize.Y,
			FontFace = FONT.Regular,
			MultiLine = true,
			Text = ticket.Evidence,
			TextSize = THEME.TextSize.Body,
			TextTruncate = Enum.TextTruncate.None,
			TextWrapped = true,
			TextYAlignment = Enum.TextYAlignment.Top,
			Size = UDim2.new(1, 0, 0, 0),
			LayoutOrder = 1,
			Parent = TicketsPage.CreateSection(details, 3, "Evidence"),
		})
	end
	if ticket.Notes then
		newParagraph({
			Name = "Text",
			Text = ticket.Notes,
			LayoutOrder = 1,
			Parent = TicketsPage.CreateSection(details, 4, "Notes"),
		})
	end
	local answers = TicketsPage.CreateSection(details, 5, "Answers")
	for index, answer in ticket.Answers do
		TicketsPage.CreateAnswer(answers, index, answer)
	end
	if #ticket.Answers == 0 then
		newParagraph({
			Name = "Empty",
			Text = "Nobody has answered yet.",
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Small,
			LayoutOrder = 1,
			Parent = answers,
		})
	end
	TicketsPage.PaintDialog(shown)

	if isTyping then
		-- new answers go above the text box: keep it where it is (once there's a new layout)
		task.delay(0.05, function()
			if TicketsPage.Shown == shown then
				local moved = shown.Answer.AbsolutePosition.Y - before
				shown.Body.CanvasPosition += Vector2.new(0, moved / math.max(Shell.Scale.Scale, 0.01))
			end
		end)
	end
end

-- takes over what the server says about a ticket, in the list and in the dialog. Answers never go away and closed tickets
-- stay closed, so it doesn't matter when this comes in late
function TicketsPage.Apply(ticket: Ticket)
	local id = ticket.Summary.Id
	if ticket.Closed then
		TicketsPage.MarkClosed(id)
	elseif TicketsPage.Closed[id] then
		ticket.Closed = true
	else
		TicketsPage.Put(ticket.Summary)
		TicketsPage.Sort()
		TicketsPage.Paint()
	end

	local shown = TicketsPage.Shown
	if shown == nil or shown.Id ~= id then
		return
	end
	local before: Ticket? = shown.Ticket
	if before then
		if #before.Answers > #ticket.Answers then
			ticket.Answers = before.Answers
		end
		ticket.ClosedBy = ticket.ClosedBy or before.ClosedBy
		ticket.ClosedAt = ticket.ClosedAt or before.ClosedAt
	end
	shown.Ticket = ticket
	TicketsPage.Render(shown)
	local latest = ticket.Answers[#ticket.Answers]
	if before and #ticket.Answers > #before.Answers and latest.StaffId ~= localPlayer.UserId then
		toast(latest.StaffName .. " just answered this ticket.", "info")
	end
end

function TicketsPage.Fetch(shown: any)
	shown.Token += 1
	shown.Expected = 0
	local token = shown.Token
	if shown.Ticket == nil then
		shown.State.Set("loading", "Loading the ticket…")
	end
	local ticket = TicketsPage.ReadTicket(invoke("GETHELPTICKET", shown.Id, shown.Summary.UserId))
	if TicketsPage.Shown ~= shown or token ~= shown.Token then
		return
	end
	if ticket and ticket.Summary.Id == shown.Id then
		TicketsPage.Apply(ticket)
	elseif shown.Ticket == nil or not shown.Ticket.Closed then
		shown.State.Set(
			"error",
			if shown.Ticket == nil
				then "Couldn't load this ticket. The server may be busy."
				else "Couldn't load the latest answers.",
			function()
				TicketsPage.Fetch(shown)
			end
		)
	end
end

-- after something happened to the ticket in the dialog, unless that already shows it (like someone's own answer)
TicketsPage.Refetch = App.Fold(0.5, function()
	local shown = TicketsPage.Shown
	if shown == nil then
		return
	end
	local ticket: Ticket? = shown.Ticket
	if ticket == nil or #ticket.Answers < shown.Expected or (ticket.Closed and ticket.ClosedBy == nil) then
		TicketsPage.Fetch(shown)
	end
end)

-- for when the server may know something about it that the dialog doesn't show
function TicketsPage.FetchAgain(ticketId: string)
	local shown = TicketsPage.Shown
	if shown and shown.Id == ticketId then
		shown.Expected = math.huge
		TicketsPage.Refetch()
	end
end

function TicketsPage.Close(shown: any, setBusy: (busyText: string?) -> ())
	if TicketsPage.Composer.Sending == shown.Id then
		-- if the ticket was closed first, the answer would be refused
		toast("Your answer is still on its way.", "info")
		return
	end
	shown.Closing = true
	setBusy("Closing…")
	TicketsPage.PaintDialog(shown)
	local result = invoke("RESOLVEHELPTICKET", shown.Id, shown.Summary.UserId)
	shown.Closing = false
	local reply: { [string]: any } = if type(result) == "table" then result else {}
	-- without an answer, the event about it can still have said that it worked
	if reply.Ok == true or (result == nil and TicketsPage.Closed[shown.Id]) then
		toast("Ticket closed.", "success")
		TicketsPage.MarkClosed(shown.Id)
		if TicketsPage.Shown == shown then
			closeModal()
		end
		return
	end
	local message = asString(reply.Message)
	toast(if message and message ~= "" then message else "Couldn't close the ticket. Try again in a moment.", "warning")
	setBusy(nil)
	if TicketsPage.Shown == shown then
		TicketsPage.PaintDialog(shown)
	end
	if type(result) == "table" then
		TicketsPage.FetchAgain(shown.Id) -- someone else may have been faster
	end
end

----------------------------------------------------------------
-- page: AI assistant
----------------------------------------------------------------
AssistantPage.Busy = false
AssistantPage.Order = 0
AssistantPage.Constraints = {} :: { UISizeConstraint }

do
	local page = newFrame({ Name = "Assistant" })
	addPadding(page, THEME.PagePadding)
	AssistantPage.Frame = page

	AssistantPage.List = newScroll({ Name = "Messages", Size = UDim2.new(1, 0, 1, -56), Parent = page })
	addList(AssistantPage.List, nil, 10)
	addPadding(AssistantPage.List, 0, 8, 8, 0)
	local intro = newCard({ Name = "Intro", LayoutOrder = 0, Parent = AssistantPage.List })
	newHeader(
		intro,
		"AI assistant",
		"Ask anything about running and moderating your game. Answers are AI-generated and may be inaccurate.",
		1
	)

	local inputRow = newFrame({
		Name = "Composer",
		AnchorPoint = Vector2.new(0, 1),
		Position = UDim2.fromScale(0, 1),
		Size = UDim2.new(1, 0, 0, 44),
		Parent = page,
	})
	addList(inputRow, Enum.FillDirection.Horizontal, 8, { VerticalAlignment = Enum.VerticalAlignment.Center })
	local holder, box = newInput({ Size = UDim2.fromOffset(0, 44), LayoutOrder = 1, Parent = inputRow }, "Ask something…")
	addFlex(holder)
	AssistantPage.Box = box
	AssistantPage.Send = newButton({
		Name = "Send",
		Text = "Send",
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(96, 44),
		LayoutOrder = 2,
		Parent = inputRow,
	}, "primary", function()
		AssistantPage.Submit()
	end)
	box.FocusLost:Connect(function(enterPressed: boolean)
		if enterPressed then
			AssistantPage.Submit()
		end
	end)
	AssistantPage.List:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		AssistantPage.ResizeBubbles()
	end)
end

function AssistantPage.BubbleWidth(): number
	return math.max(160, AssistantPage.List.AbsoluteSize.X / math.max(Shell.Scale.Scale, 0.01) * 0.78)
end

function AssistantPage.ResizeBubbles()
	local width = AssistantPage.BubbleWidth()
	local alive = {}
	for _, constraint in AssistantPage.Constraints do
		if constraint.Parent then
			constraint.MaxSize = Vector2.new(width, math.huge)
			table.insert(alive, constraint)
		end
	end
	AssistantPage.Constraints = alive
end

function AssistantPage.ScrollToBottom()
	local list = AssistantPage.List
	local function apply()
		local overflow = list.AbsoluteCanvasSize.Y - list.AbsoluteWindowSize.Y
		list.CanvasPosition = Vector2.new(0, math.max(0, overflow / math.max(Shell.Scale.Scale, 0.01)))
	end
	apply()
	-- the canvas size updates after layout, so scroll again once it has
	task.delay(0.05, apply)
end

function AssistantPage.AddBubble(text: string, fromUser: boolean, colour: Color3?): (Frame, TextLabel)
	AssistantPage.Order += 1
	local row = newFrame({
		Name = if fromUser then "You" else "Assistant",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = AssistantPage.Order,
		Parent = AssistantPage.List,
	})
	local bubble = newLabel({
		Name = "Bubble",
		AnchorPoint = Vector2.new(if fromUser then 1 else 0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		BackgroundColor3 = if fromUser then THEME.Accent else THEME.Surface,
		BackgroundTransparency = if fromUser then 0 else THEME.SurfaceHoverTransparency,
		Position = UDim2.fromScale(if fromUser then 1 else 0, 0),
		Size = UDim2.fromOffset(0, 0),
		Text = text,
		TextColor3 = colour or (if fromUser then THEME.OnAccent else THEME.Text),
		TextWrapped = true,
		TextYAlignment = Enum.TextYAlignment.Top,
		Parent = row,
	})
	addCorner(bubble, 12)
	addPadding(bubble, 10, 14)
	-- AutomaticSize + a max width makes long replies wrap instead of growing sideways
	local constraint = make("UISizeConstraint", {
		MaxSize = Vector2.new(AssistantPage.BubbleWidth(), math.huge),
		Parent = bubble,
	})
	table.insert(AssistantPage.Constraints, constraint)
	AssistantPage.ScrollToBottom()
	return row, bubble
end

function AssistantPage.SetBusy(busy: boolean)
	AssistantPage.Busy = busy
	AssistantPage.Box.TextEditable = not busy
	AssistantPage.Box.PlaceholderText = if busy then "Waiting for a response…" else "Ask something…"
	setButtonEnabled(AssistantPage.Send, not busy)
end

function AssistantPage.Submit()
	if AssistantPage.Busy then
		return
	end
	local prompt = trim(AssistantPage.Box.Text)
	if prompt == "" then
		return
	end
	AssistantPage.Box.Text = ""
	AssistantPage.SetBusy(true)

	local filtered = invoke("FILTERCLIENTMSG", prompt)
	if type(filtered) ~= "string" or filtered == "" then
		AssistantPage.AddBubble("Your message couldn't be sent right now. Please try again in a moment.", false, THEME.Danger)
		AssistantPage.SetBusy(false)
		return
	end
	AssistantPage.AddBubble(filtered, true)

	local pendingRow, pendingBubble = AssistantPage.AddBubble("Thinking", false, THEME.Muted)
	local waiting = true
	task.spawn(function()
		local dots = 0
		while waiting and pendingBubble.Parent do
			dots = dots % 3 + 1
			pendingBubble.Text = "Thinking" .. string.rep(".", dots)
			task.wait(0.4)
		end
	end)

	local response = invoke("GETAIRESPONSE", filtered)
	waiting = false
	pendingRow:Destroy()

	if response == "ERROR405" then
		AssistantPage.AddBubble("AI services have been disabled by the game developer(s).", false, THEME.Danger)
	elseif response == nil then
		AssistantPage.AddBubble("Failed to get a response.", false, THEME.Danger)
	elseif response == "" then
		AssistantPage.AddBubble("The AI returned a blank message.", false, THEME.Warning)
	else
		AssistantPage.AddBubble(tostring(response), false)
	end
	AssistantPage.SetBusy(false)
end

----------------------------------------------------------------
-- page: settings (prefix, theme, panel version, about)
----------------------------------------------------------------
local ALLOWED_PREFIX_CHARACTERS: { [string]: boolean } = {}
for _, character in VALID_PREFIX_KEYS do
	ALLOWED_PREFIX_CHARACTERS[character] = true
end

local MODIFIER_KEYS = {
	[Enum.KeyCode.LeftShift] = true,
	[Enum.KeyCode.RightShift] = true,
	[Enum.KeyCode.LeftControl] = true,
	[Enum.KeyCode.RightControl] = true,
	[Enum.KeyCode.LeftAlt] = true,
	[Enum.KeyCode.RightAlt] = true,
	[Enum.KeyCode.LeftMeta] = true,
	[Enum.KeyCode.RightMeta] = true,
	[Enum.KeyCode.LeftSuper] = true,
	[Enum.KeyCode.RightSuper] = true,
	[Enum.KeyCode.CapsLock] = true,
}

SettingsPage.Capturing = false
SettingsPage.CaptureToken = 0
SettingsPage.ThemeTiles = {} :: { { Theme: any, Tile: TextButton, Outline: UIStroke?, Check: TextLabel } }
SettingsPage.About = {} :: { [string]: TextLabel | TextBox }

do
	local page = newScroll({ Name = "Settings" })
	addPadding(page, THEME.PagePadding)
	addList(page, nil, 16)
	SettingsPage.Frame = page

	-- prefix -------------------------------------------------------------------------------------
	local prefixCard = newCard({ Name = "Prefix", LayoutOrder = 1, Parent = page })
	addList(prefixCard, nil, 10)
	local _, prefixActions = newHeader(
		prefixCard,
		"Command prefix",
		"The character that starts chat commands, e.g. !kick. Click the key, then press the key you want to use.",
		1
	)
	SettingsPage.PrefixButton = newButton({
		Name = "Key",
		Text = App.Config.Prefix,
		FontFace = FONT.Bold,
		TextSize = THEME.TextSize.Heading,
		AutomaticSize = Enum.AutomaticSize.None,
		Size = UDim2.fromOffset(56, 44),
		Parent = prefixActions,
	}, "secondary", function()
		SettingsPage.TogglePrefixCapture()
	end)
	SettingsPage.PrefixHint = newParagraph({
		Name = "Hint",
		Text = "Press the key you want to use as your prefix (Esc cancels).",
		TextColor3 = THEME.Accent,
		TextSize = THEME.TextSize.Small,
		Visible = false,
		LayoutOrder = 2,
		Parent = prefixCard,
	})
	-- invisible box that brings up the on-screen keyboard on touch devices
	SettingsPage.PrefixBox = make("TextBox", {
		Name = "TouchCapture",
		BackgroundTransparency = 1,
		ClearTextOnFocus = true,
		Size = UDim2.fromOffset(1, 1),
		Text = "",
		TextTransparency = 1,
		Parent = SettingsPage.PrefixButton,
	}) :: TextBox

	-- theme --------------------------------------------------------------------------------------
	local themeCard = newCard({ Name = "Theme", LayoutOrder = 2, Parent = page })
	addList(themeCard, nil, 12)
	newHeader(themeCard, "Panel theme", "The background image shown behind your panel.", 1)
	SettingsPage.ThemeGrid = newFrame({
		Name = "Themes",
		AutomaticSize = Enum.AutomaticSize.Y,
		Size = UDim2.new(1, 0, 0, 0),
		LayoutOrder = 2,
		Parent = themeCard,
	})
	make("UIGridLayout", {
		CellPadding = UDim2.fromOffset(10, 10),
		CellSize = UDim2.fromOffset(168, 128),
		SortOrder = Enum.SortOrder.LayoutOrder,
		Parent = SettingsPage.ThemeGrid,
	})
	SettingsPage.ThemeState = newStateView(themeCard, 3)

	-- update notifications (only the game's owner gets update info from the server) -----------------
	SettingsPage.UpdateCard = newCard({ Name = "UpdateNotifications", Visible = false, LayoutOrder = 3, Parent = page })
	local _, updateActions = newHeader(
		SettingsPage.UpdateCard,
		"Update notifications",
		"Get a notification when you join while a newer SRX version is out. Only you see these, as the game's owner.",
		1
	)
	SettingsPage.UpdateToggle = newToggle(function(enabled: boolean)
		SettingsPage.SetUpdateNotifications(enabled)
	end, { Parent = updateActions })

	-- about --------------------------------------------------------------------------------------
	local about = newCard({ Name = "About", LayoutOrder = 5, Parent = page })
	addList(about, nil, 8)
	newHeader(about, "About", nil, 0)
	local function aboutRow(order: number, caption: string, copyable: boolean?)
		local row = newFrame({ Name = caption, Size = UDim2.new(1, 0, 0, 22), LayoutOrder = order, Parent = about })
		newLabel({
			Name = "Caption",
			Text = caption,
			TextColor3 = THEME.Muted,
			TextSize = THEME.TextSize.Small,
			Size = UDim2.new(0, 120, 1, 0),
			Parent = row,
		})
		local props = {
			Name = "Value",
			FontFace = FONT.Medium,
			TextSize = THEME.TextSize.Small,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(128, 0),
			Size = UDim2.new(1, -128, 1, 0),
			Parent = row,
		}
		SettingsPage.About[caption] = if copyable then newCopyField(props) else newLabel(props)
	end
	aboutRow(1, "SRX version")
	aboutRow(2, "Latest version")
	aboutRow(3, "Panel")
	aboutRow(4, "Server ID", true)
	aboutRow(5, "Your rank")
	aboutRow(6, "Prefix")
end

function SettingsPage.SetCapturing(capturing: boolean)
	SettingsPage.Capturing = capturing
	SettingsPage.CaptureToken += 1
	local token = SettingsPage.CaptureToken
	SettingsPage.PrefixHint.Visible = capturing
	SettingsPage.PrefixButton.Text = if capturing then "…" else App.Config.Prefix
	if capturing then
		task.delay(10, function()
			if SettingsPage.Capturing and SettingsPage.CaptureToken == token then
				SettingsPage.SetCapturing(false)
			end
		end)
	elseif SettingsPage.PrefixBox:IsFocused() then
		SettingsPage.PrefixBox:ReleaseFocus()
	end
end

function SettingsPage.TogglePrefixCapture()
	if SettingsPage.Capturing then
		SettingsPage.SetCapturing(false)
		return
	end
	SettingsPage.SetCapturing(true)
	if not UserInputService.KeyboardEnabled then
		SettingsPage.PrefixBox.Text = ""
		SettingsPage.PrefixBox:CaptureFocus()
	end
end

function SettingsPage.ApplyPrefix(character: string)
	-- letters are stored upper case
	local prefix = string.sub(string.upper(character), 1, 1)
	if prefix == App.Config.Prefix then
		SettingsPage.SetCapturing(false)
		toast("That's already your prefix.", "info")
		return
	end
	if fire("CHANGEPREFIX", prefix) then
		App.Config.Prefix = prefix
		toast("Prefix set to " .. prefix, "success")
	end
	SettingsPage.SetCapturing(false)
	SettingsPage.RenderAbout()
end

function SettingsPage.HandleKey(input: InputObject, gameProcessed: boolean)
	if not SettingsPage.Capturing or input.UserInputType ~= Enum.UserInputType.Keyboard then
		return
	end
	if input.KeyCode == Enum.KeyCode.Escape then
		SettingsPage.SetCapturing(false)
		return
	end
	if gameProcessed or MODIFIER_KEYS[input.KeyCode] then
		return
	end
	local character = VALID_PREFIX_KEYS[input.KeyCode.Name]
	if character then
		SettingsPage.ApplyPrefix(character)
	else
		toast("That key can't be used as a prefix.", "warning")
	end
end

SettingsPage.PrefixBox:GetPropertyChangedSignal("Text"):Connect(function()
	local typed = SettingsPage.PrefixBox.Text
	if typed == "" or not SettingsPage.Capturing then
		return
	end
	local character = string.lower(string.sub(typed, -1))
	SettingsPage.PrefixBox.Text = ""
	if ALLOWED_PREFIX_CHARACTERS[character] then
		SettingsPage.ApplyPrefix(character)
	else
		toast("That character can't be used as a prefix.", "warning")
		SettingsPage.SetCapturing(false)
	end
end)

SettingsPage.PrefixBox.FocusLost:Connect(function()
	if SettingsPage.Capturing and not UserInputService.KeyboardEnabled then
		SettingsPage.SetCapturing(false)
	end
end)

function SettingsPage.HighlightTheme()
	local current = App.Config.Theme.Id
	for _, entry in SettingsPage.ThemeTiles do
		local selected = entry.Theme.Id == current
		entry.Check.Visible = selected
		local outline = entry.Outline
		if outline then
			outline.Color = if selected then THEME.Accent else THEME.Border
			outline.Transparency = if selected then 0 else THEME.BorderTransparency
			outline.Thickness = if selected then 2 else 1
		end
	end
end

function SettingsPage.ChooseTheme(theme: any)
	if theme.Id == App.Config.Theme.Id then
		return
	end
	if fire("CHANGETHEME", theme.RawId) then
		-- applied right away; the server confirms with "updatepaneltheme"
		App.ApplyTheme(theme.Id, theme.Transparency)
		toast("Theme changed to " .. theme.Name .. ".", "success")
	end
end

function SettingsPage.RenderThemes()
	for _, entry in SettingsPage.ThemeTiles do
		entry.Tile:Destroy()
	end
	table.clear(SettingsPage.ThemeTiles)

	local themes = App.Config.Themes
	if #themes == 0 then
		if App.ConfigLoaded then
			SettingsPage.ThemeState.Set("empty", "No themes are available.")
		elseif not App.LoadAttempted then
			SettingsPage.ThemeState.Set("loading", "Loading themes…")
		else
			SettingsPage.ThemeState.Set("error", "Couldn't load the themes.", App.Refresh)
		end
		return
	end
	SettingsPage.ThemeState.Set(nil)

	for index, theme in themes do
		local tile: TextButton = make("TextButton", {
			Name = theme.Name,
			AutoButtonColor = false,
			BorderSizePixel = 0,
			Text = "",
			LayoutOrder = index,
			Parent = SettingsPage.ThemeGrid,
		})
		addCorner(tile, THEME.CardRadius)
		styleButton(tile, "secondary")
		addPadding(tile, 6)
		local preview = newImage({
			Name = "Preview",
			BackgroundColor3 = THEME.Background,
			BackgroundTransparency = 0,
			Image = theme.Id,
			ScaleType = Enum.ScaleType.Crop,
			Size = UDim2.new(1, 0, 0, 88),
			Parent = tile,
		})
		addCorner(preview, 6)
		if theme.Id == "" then
			newLabel({
				Name = "Empty",
				Text = "No image",
				TextColor3 = THEME.Muted,
				TextSize = THEME.TextSize.Caption,
				TextXAlignment = Enum.TextXAlignment.Center,
				Size = UDim2.fromScale(1, 1),
				Parent = preview,
			})
		end
		local check = newBadge("Current", THEME.Accent, {
			Name = "Current",
			AnchorPoint = Vector2.new(1, 0),
			BackgroundTransparency = 0.1,
			Position = UDim2.new(1, -6, 0, 6),
			TextColor3 = THEME.OnAccent,
			Visible = false,
			Parent = preview,
		})
		newLabel({
			Name = "ThemeName",
			Text = theme.Name,
			FontFace = FONT.Medium,
			TextSize = THEME.TextSize.Small,
			TextTruncate = Enum.TextTruncate.AtEnd,
			Position = UDim2.fromOffset(2, 94),
			Size = UDim2.new(1, -4, 0, 20),
			Parent = tile,
		})
		tile.Activated:Connect(function()
			SettingsPage.ChooseTheme(theme)
		end)
		table.insert(SettingsPage.ThemeTiles, {
			Theme = theme,
			Tile = tile,
			Outline = tile:FindFirstChildOfClass("UIStroke"),
			Check = check,
		})
	end
	SettingsPage.HighlightTheme()
end

function SettingsPage.RenderAbout()
	local config = App.Config
	SettingsPage.About["SRX version"].Text = config.Version
	SettingsPage.About["Panel"].Text = "V3"
	SettingsPage.About["Server ID"].Text = config.ServerId
	SettingsPage.About["Prefix"].Text = config.Prefix
	local rank = SettingsPage.About["Your rank"]
	rank.Text = config.Rank.Name
	rank.TextColor3 = config.Rank.Colour

	-- latest release (game's owner only)
	local update = config.Update
	local latestLabel = SettingsPage.About["Latest version"]
	local latestRow = latestLabel.Parent :: Frame
	latestRow.Visible = update ~= nil
	if update == nil then
		return
	end
	if update.Latest == nil then
		latestLabel.Text = "Checking for updates…"
		latestLabel.TextColor3 = THEME.Muted
		return
	end
	local latest = update.Latest .. (if update.PreRelease then " pre-release" else "")
	if update.UpdateAvailable then
		latestLabel.Text = latest .. " (update available)"
		latestLabel.TextColor3 = THEME.Accent
	elseif update.Ahead then
		latestLabel.Text = latest .. " (this game is newer)"
		latestLabel.TextColor3 = THEME.Text
	else
		latestLabel.Text = latest .. " (up to date)"
		latestLabel.TextColor3 = THEME.Text
	end
end

function SettingsPage.RenderUpdate()
	local update = App.Config.Update
	local allowed = update ~= nil and update.NotificationsAllowed
	SettingsPage.UpdateCard.Visible = allowed
	if allowed then
		SettingsPage.UpdateToggle.Set(update.NotificationsEnabled)
	end
	SettingsPage.RenderAbout()
end

function SettingsPage.SetUpdateNotifications(enabled: boolean)
	local update = App.Config.Update
	if update == nil or not update.NotificationsAllowed then
		SettingsPage.RenderUpdate()
		return
	end
	if fire("SETUPDATENOTIFICATIONS", enabled) then
		-- the server saves it and pushes "updateinfo" back
		update.NotificationsEnabled = enabled
		toast(if enabled then "Update notifications turned on" else "Update notifications turned off", "success")
	else
		SettingsPage.UpdateToggle.Set(update.NotificationsEnabled)
	end
end

function SettingsPage.Render()
	if not SettingsPage.Capturing then
		SettingsPage.PrefixButton.Text = App.Config.Prefix
	end
	SettingsPage.RenderThemes()
	SettingsPage.RenderUpdate()
end

----------------------------------------------------------------
-- navigation registration
----------------------------------------------------------------
local function always(): boolean
	return true
end

Nav.Register({
	Id = "home",
	Title = "Home",
	Icon = ICONS.Home,
	Order = 1,
	Frame = HomePage.Frame,
	Available = always,
	OnShow = HomePage.RenderGreeting,
})
Nav.Register({
	Id = "commands",
	Title = "Commands",
	Icon = ICONS.Commands,
	Order = 2,
	Frame = CommandsPage.Frame,
	Available = always,
})
Nav.Register({
	Id = "players",
	Title = "Players",
	Icon = ICONS.Players,
	DoubleIcon = true,
	Order = 3,
	Frame = PlayersPage.Frame,
	Available = always,
})
Nav.Register({
	Id = "lookup",
	Title = "User Lookup",
	Icon = ICONS.UserLookup,
	Order = 4,
	Frame = LookupPage.Frame,
	Available = always,
})
Nav.Register({
	Id = "logs",
	Title = "Logs",
	Icon = ICONS.Logs,
	Order = 5,
	Frame = LogsPage.Frame,
	Available = always,
})
Nav.Register({
	Id = "help",
	Title = "Help Requests",
	Icon = ICONS.HelpRequests,
	Order = 6,
	Frame = HelpPage.Frame,
	Available = function()
		return App.Config.Permissions.HelpRequests
	end,
})
Nav.Register({
	Id = "tickets",
	Title = "Help Tickets",
	Icon = ICONS.HelpTickets,
	Order = 7,
	Frame = TicketsPage.Frame,
	Available = function()
		return App.Config.Permissions.HelpTickets
	end,
})
Nav.Register({
	Id = "assistant",
	Title = "AI Assistant",
	Icon = ICONS.AI,
	Order = 8,
	Frame = AssistantPage.Frame,
	Available = function()
		return App.Config.Permissions.AI
	end,
})
Nav.Register({
	Id = "settings",
	Title = "Settings",
	Icon = ICONS.Settings,
	Order = 9,
	Frame = SettingsPage.Frame,
	Available = always,
})

----------------------------------------------------------------
-- applying data to the UI
----------------------------------------------------------------
App.Refreshing = false
App.RefreshQueued = false
App.LoadAttempted = false
App.HelpAllowed = false
App.TicketsAllowed = false
App.ManageInfractions = false
App.NotesAllowed = false
App.DeleteNotesAllowed = false

function App.ApplyTheme(rawId: any, transparency: any)
	local id = toImageId(rawId)
	local alpha = asNumber(transparency)
	if alpha == nil then
		alpha = 0
		for _, theme in App.Config.Themes do
			if theme.Id == id then
				alpha = theme.Transparency
				break
			end
		end
	end
	alpha = math.clamp(alpha, 0, 1)
	App.Config.Theme = { Name = "Theme", Id = id, RawId = asString(rawId) or "", Transparency = alpha }
	Shell.ThemeImage.Image = id
	Shell.ThemeImage.ImageTransparency = alpha
	Shell.ThemeImage.Visible = id ~= ""
	SettingsPage.HighlightTheme()
end

-- re-renders everything that depends on GETPANELCONFIG (rank, permissions, nav visibility, ...)
function App.ApplyConfig()
	local config = App.Config
	Shell.ServerId.Text = config.ServerId
	Shell.UserRank.Text = config.Rank.Name
	Shell.UserRank.TextColor3 = config.Rank.Colour
	App.ApplyTheme(config.Theme.RawId, config.Theme.Transparency)

	HomePage.RenderRank()
	HomePage.RenderUpdateLog()
	HomePage.RenderWeb()
	HomePage.RenderRelease()
	SettingsPage.Render()
	CommandsPage.RefreshAvailability()
	Nav.RefreshAvailability()

	local permissions = config.Permissions
	if permissions.HelpRequests ~= App.HelpAllowed then
		App.HelpAllowed = permissions.HelpRequests
		if permissions.HelpRequests then
			task.spawn(HelpPage.Load)
		else
			HelpPage.Clear()
		end
	end
	if permissions.HelpTickets ~= App.TicketsAllowed then
		App.TicketsAllowed = permissions.HelpTickets
		if permissions.HelpTickets then
			task.spawn(TicketsPage.Load)
		else
			TicketsPage.Clear()
		end
	end
	if permissions.ManageInfractions ~= App.ManageInfractions then
		App.ManageInfractions = permissions.ManageInfractions
		local info = LookupPage.Info
		if info then
			task.spawn(LookupPage.LoadInfractions, info.UserID)
		end
	end
	if permissions.Notes ~= App.NotesAllowed or permissions.DeleteNotes ~= App.DeleteNotesAllowed then
		App.NotesAllowed = permissions.Notes
		App.DeleteNotesAllowed = permissions.DeleteNotes
		LookupPage.ShowNotes()
	end
end

-- GETPANELCONFIG + GETCOMMANDS; concurrent calls are folded into one extra pass
function App.Refresh()
	if App.Refreshing then
		App.RefreshQueued = true
		return
	end
	App.Refreshing = true
	repeat
		App.RefreshQueued = false
		-- the settings come last, so what the server pushes in the meantime (webstatus, updateinfo) isn't replaced by older ones
		local rawCommands = invoke("GETCOMMANDS")
		local rawConfig = invoke("GETPANELCONFIG")
		if type(rawConfig) == "table" then
			App.Config = App.NormalizeConfig(rawConfig)
			App.ConfigLoaded = true
		end
		if type(rawCommands) == "table" then
			App.Commands = App.NormalizeCommands(rawCommands)
			App.CommandsLoaded = true
		end
		App.LoadAttempted = true

		App.ApplyConfig()
		CommandsPage.Render()
		LookupPage.RefreshModeration()
		if CommandsPage.FormCommand and App.FindCommandByName(CommandsPage.FormCommand) == nil then
			closeModal()
		end

		local missing = {}
		if type(rawConfig) ~= "table" then
			table.insert(missing, "panel settings")
		end
		if type(rawCommands) ~= "table" then
			table.insert(missing, "commands")
		end
		setBanner(
			if #missing > 0
				then "Couldn't load " .. table.concat(missing, " and ") .. " - the server may be busy."
				else nil
		)
	until not App.RefreshQueued
	App.Refreshing = false
	Loading.AfterLoad()
end

----------------------------------------------------------------
-- remote events (server -> panel)
----------------------------------------------------------------
local panelHandlers: { [string]: (...any) -> () } = {
	updatepanel = function()
		App.Refresh()
		HomePage.ScheduleQuickActions()
		-- the server sends this when the panel opens again too, and messages about tickets in other servers can get lost
		TicketsPage.Load()
	end,
	updatepaneltheme = function(themeId: any, transparency: any)
		App.ApplyTheme(themeId, transparency)
	end,
	qactupdate = function()
		HomePage.ScheduleQuickActions()
	end,
	newmsglog = function(entry: any)
		LogsPage.Live("chat", entry)
	end,
	newcmdlog = function(entry: any)
		LogsPage.Live("commands", entry)
	end,
	newsecuritylog = function(entry: any)
		LogsPage.Live("security", entry)
	end,
	createhelpreq = function(member: any, requestedAt: any)
		if typeof(member) == "Instance" and member:IsA("Player") then
			-- older servers send no time; a live event means the request was made just now
			HelpPage.Add(member, asNumber(requestedAt) or os.time())
		end
	end,
	removehelpreq = function(member: any)
		if typeof(member) == "Instance" and member:IsA("Player") then
			HelpPage.Remove(member.UserId)
		end
	end,
	helpticket = function(op: any, ticket: any)
		TicketsPage.Live(op, ticket)
	end,
	playernotes = function(userId: any)
		LookupPage.NotesChanged(asNumber(userId))
	end,
	webstatus = function(web: any)
		App.Config.Web = readWeb(web)
		HomePage.RenderWeb()
	end,
	updateinfo = function(info: any)
		App.Config.Update = readUpdate(info)
		HomePage.RenderRelease()
		SettingsPage.RenderUpdate()
	end,
}

lifetime.add(panelEvent.OnClientEvent:Connect(function(action: any, ...: any)
	local handler = panelHandlers[string.lower(tostring(action))]
	if handler then
		local ok, problem = pcall(handler, ...)
		if not ok then
			warn(string.format("SRX | V3 panel: couldn't handle %s: %s", tostring(action), tostring(problem)))
		end
	end
end))

----------------------------------------------------------------
-- players (live counts, player list, help request clean-up)
----------------------------------------------------------------
local trackedPlayers: { [Player]: { RBXScriptConnection } } = {}
local TRACKED_ATTRIBUTES = { "SRX_IS_STAFF", "SRX_RANKNAME", "SRX_RANKCOLOUR", "SRX_RANKID" }

local function trackPlayer(member: Player)
	if trackedPlayers[member] then
		return
	end
	local connections = {}
	for _, attribute in TRACKED_ATTRIBUTES do
		table.insert(
			connections,
			member:GetAttributeChangedSignal(attribute):Connect(function()
				HomePage.RefreshCounts()
				PlayersPage.UpdateRow(member)
			end)
		)
	end
	trackedPlayers[member] = connections
	PlayersPage.AddRow(member)
	HomePage.RefreshCounts()
end

local function untrackPlayer(member: Player)
	local connections = trackedPlayers[member]
	if connections then
		for _, connection in connections do
			connection:Disconnect()
		end
		trackedPlayers[member] = nil
	end
	PlayersPage.RemoveRow(member)
	HelpPage.Remove(member.UserId)
	HomePage.RefreshCounts(member)
end

lifetime.add(Players.PlayerAdded:Connect(trackPlayer))
lifetime.add(Players.PlayerRemoving:Connect(untrackPlayer))
lifetime.add(function()
	for _, connections in trackedPlayers do
		for _, connection in connections do
			connection:Disconnect()
		end
	end
	table.clear(trackedPlayers)
end)
for _, member in Players:GetPlayers() do
	trackPlayer(member)
end

----------------------------------------------------------------
-- ticker: clock, uptime and how long help requests and tickets wait once per second; cooldown labels when they change
----------------------------------------------------------------
local lastSecond = -1

lifetime.add(RunService.Heartbeat:Connect(function()
	App.UpdateCooldown()
	Composer.Tick()
	if not gui.Enabled then
		return
	end
	local second = math.floor(os.clock())
	if second ~= lastSecond then
		lastSecond = second
		Shell.Clock.Text = formatClock()
		HomePage.TickUptime()
		HelpPage.Tick()
		TicketsPage.Tick()
	end
end))

lifetime.add(UserInputService.InputBegan:Connect(SettingsPage.HandleKey))

----------------------------------------------------------------
-- open / close
----------------------------------------------------------------
gui:GetPropertyChangedSignal("Enabled"):Connect(function()
	if gui.Enabled then
		playIntro()
		HomePage.RenderGreeting()
		Shell.Clock.Text = formatClock()
		HomePage.TickUptime()
		return
	end
	Window.Dragging = false
	closeModal()
	if SettingsPage.Capturing then
		SettingsPage.SetCapturing(false)
	end
	local focused = UserInputService:GetFocusedTextBox()
	if focused and focused:IsDescendantOf(gui) then
		focused:ReleaseFocus()
	end
end)

gui.Destroying:Connect(function()
	lifetime.clean()
end)

----------------------------------------------------------------
-- bootstrap
----------------------------------------------------------------
HomePage.RenderGreeting()
HomePage.RefreshCounts()
App.ApplyConfig() -- attribute-based fallback until GETPANELCONFIG answers
Nav.Show("home")
updateViewportScale()
updateResponsiveLayout()
if gui.Enabled then
	playIntro()
end
Loading.Start()

task.spawn(function()
	App.Refresh()
	HomePage.RefreshQuickActions()
	HomePage.LoadUptime()
	for _, tab in LogsPage.Tabs do
		task.spawn(LogsPage.Load, tab)
	end
end)
