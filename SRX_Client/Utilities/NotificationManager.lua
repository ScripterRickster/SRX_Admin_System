--[[
	SRX Admin System | NotificationManager
	Shows announcements, warnings and notifications on the client.

	The templates live in SRX_Client.Assets (the copies in SRX_CustomizableAssets.Client replace them). Templates made
	for v3 carry the attribute SRXTemplateVersion = 3 and get the modern behaviour:
		notifications   toasts stacked in the bottom right corner (above the touch controls on phones)
		announcements   banners at the top of the screen with a countdown line
		warnings        a modal that has to be acknowledged, shown one at a time
	Every other template (2.0.1 and customised copies of it) keeps the 2.0.1 behaviour. Elements a template doesn't
	have are skipped, so customised templates never break the manager.
]]

local module = {}

local Players = game:GetService("Players")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local plr = Players.LocalPlayer
local playerGui = plr:WaitForChild("PlayerGui")
local assets = script.Parent.Parent:WaitForChild("Assets")

local announcementTemplate = assets:WaitForChild("AnnouncementTemplate")
local warningTemplate = assets:WaitForChild("WarningTemplate")
local notificationTemplate = assets:WaitForChild("NotificationTemplate")

local VERSION_ATTRIBUTE = "SRXTemplateVersion"
local MODERN_VERSION = 3

local COLOURS = {
	Success = Color3.fromRGB(47, 191, 113),
	Danger = Color3.fromRGB(255, 77, 79),
	Warning = Color3.fromRGB(255, 176, 32),
}

module.GetClientTime = function(utcTime)
	local utc_curr = os.time()
	local client_curr = math.floor(tick())
	local diff = client_curr - utc_curr
	return utcTime + diff
end

----------------------------------------------------------------
-- helpers
----------------------------------------------------------------
local function isModern(template: Instance): boolean
	return (tonumber(template:GetAttribute(VERSION_ATTRIBUTE)) or 0) >= MODERN_VERSION
end

local function find(parent: Instance?, ...: string): Instance?
	local current = parent
	for _, name in { ... } do
		if current == nil then
			return nil
		end
		current = current:FindFirstChild(name)
	end
	return current
end

local function setText(object: Instance?, text: string)
	if object and (object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox")) then
		(object :: any).Text = text
	end
end

local function setImage(object: Instance?, image: string)
	if object and (object:IsA("ImageLabel") or object:IsA("ImageButton")) then
		(object :: any).Image = image
	end
end

local function tween(instance: Instance, info: TweenInfo, goal: { [string]: any }): Tween
	local created = TweenService:Create(instance, info, goal)
	created:Play()
	return created
end

local function toUserId(value: any): number?
	local id = tonumber(tostring(value))
	if id == nil or id ~= id or id <= 0 or id == math.huge then
		return nil
	end
	return math.floor(id)
end

local nameCache: { [number]: string } = {}

local function usernameOf(userId: number?): string?
	if userId == nil then
		return nil
	end
	local member = Players:GetPlayerByUserId(userId)
	if member then
		return member.Name
	end
	if nameCache[userId] == nil then
		local ok, name = pcall(function()
			return Players:GetNameFromUserIdAsync(userId)
		end)
		if ok and type(name) == "string" then
			nameCache[userId] = name
		end
	end
	return nameCache[userId]
end

local function displayNameOf(userId: number?): string?
	local member = if userId then Players:GetPlayerByUserId(userId) else nil
	if member then
		return member.DisplayName
	end
	return usernameOf(userId)
end

local function headshot(userId: number?, size: number): string
	if userId == nil then
		return ""
	end
	return string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=%d&h=%d", userId, size, size)
end

local function clockText(): string
	return (string.gsub(os.date("%I:%M %p"), "^0", ""))
end

----------------------------------------------------------------
-- 2.0.1 templates (unchanged behaviour)
----------------------------------------------------------------
local LEGACY_SLIDE = TweenInfo.new(1)
local LEGACY_LOWEST_Y = 0.923
local LEGACY_SPACING = 0.15

local function legacyCard(template: Instance, guiName: string, posterId: number?, text: string, flashOutline: boolean)
	local gui = template:Clone()
	gui.Name = guiName
	local main = gui:FindFirstChild("Main")
	if main == nil or not main:IsA("GuiObject") then
		gui:Destroy()
		return
	end

	setText(main:FindFirstChild("Message"), text)
	setText(find(main, "UserInfo", "Name"), string.upper(usernameOf(posterId) or "SRX"))
	setImage(find(main, "UserInfo", "PFP"), headshot(posterId, 420))
	setText(find(main, "Time", "LocalTime"), os.date("%I") .. ":" .. os.date("%M") .. " " .. os.date("%p"))

	gui.Parent = playerGui

	local outline = main:FindFirstChild("OutlineCLR")
	if flashOutline and outline and outline:IsA("UIStroke") then
		task.spawn(function()
			while gui.Parent ~= nil do
				outline.Color = Color3.new(1, 1, 1)
				task.wait(0.5)
				if gui.Parent == nil then
					break
				end
				outline.Color = Color3.new(1, 0, 0)
				task.wait(0.5)
			end
		end)
	end

	local close = main:FindFirstChild("Close")
	tween(main, LEGACY_SLIDE, { Position = UDim2.new(0.5, 0, 0.5, 0) }).Completed:Once(function()
		local closed = false
		local function dismiss()
			if closed then
				return
			end
			closed = true
			if close and close:IsA("GuiButton") then
				close.Active = false
			end
			tween(main, LEGACY_SLIDE, { Position = UDim2.new(0.5, 0, -1, 0) }).Completed:Once(function()
				gui:Destroy()
			end)
		end

		if close and close:IsA("GuiButton") then
			close.Active = true
			close.Activated:Connect(dismiss)
		else
			task.delay(15, dismiss)
		end
	end)
end

type LegacyNotification = { Object: Instance, YPos: number, ANum: number, ToDelete: boolean, Removing: boolean }

local legacyCount = 0
local legacyNotifications: { [string]: LegacyNotification } = {}

local function legacyNotificationCount(): number
	local count = 0
	for _ in legacyNotifications do
		count += 1
	end
	return count
end

local function updateLegacyNotifications()
	local active = {}
	for _, entry in legacyNotifications do
		if not entry.ToDelete then
			table.insert(active, entry)
		end
	end
	table.sort(active, function(a, b)
		return a.ANum < b.ANum
	end)

	for index, entry in active do
		entry.YPos = LEGACY_LOWEST_Y - (index - 1) * LEGACY_SPACING
		local main = entry.Object:FindFirstChild("Main")
		if main and main:IsA("GuiObject") then
			tween(main, TweenInfo.new(0.5), { Position = UDim2.new(0.91, 0, entry.YPos, 0) })
		end
	end

	for key, entry in legacyNotifications do
		if entry.ToDelete and not entry.Removing then
			entry.Removing = true
			local main = entry.Object:FindFirstChild("Main")
			if main and main:IsA("GuiObject") then
				tween(main, TweenInfo.new(0.5), { Position = UDim2.new(2, 0, entry.YPos, 0) }).Completed:Once(function()
					entry.Object:Destroy()
					legacyNotifications[key] = nil
				end)
			else
				entry.Object:Destroy()
				legacyNotifications[key] = nil
			end
		end
	end
end

local function legacyNotification(title: string, message: string, manualDelete: boolean?)
	legacyCount += 1
	local number = legacyCount
	local key = "N" .. tostring(number)

	local gui = notificationTemplate:Clone()
	gui:SetAttribute("NOTIFNUM", number)
	local main = gui:FindFirstChild("Main")
	if main == nil or not main:IsA("GuiObject") then
		gui:Destroy()
		return
	end
	setText(main:FindFirstChild("Title"), "<u>" .. string.upper(title) .. "</u>")
	setText(main:FindFirstChild("Message"), message)

	local y = LEGACY_LOWEST_Y - LEGACY_SPACING * legacyNotificationCount()
	main.Position = UDim2.new(2, 0, y, 0)
	legacyNotifications[key] = { Object = gui, YPos = y, ANum = number, ToDelete = false, Removing = false }
	gui.Parent = playerGui

	local close = main:FindFirstChild("Close")
	tween(main, LEGACY_SLIDE, { Position = UDim2.new(0.91, 0, y, 0) }).Completed:Once(function()
		local closed = false
		local function dismiss()
			if closed then
				return
			end
			closed = true
			if close and close:IsA("GuiButton") then
				close.Active = false
			end
			local entry = legacyNotifications[key]
			if entry then
				entry.ToDelete = true
			end
			updateLegacyNotifications()
		end

		local hasClose = false
		if close and close:IsA("GuiButton") then
			hasClose = true
			close.Activated:Connect(function()
				task.defer(dismiss)
			end)
		end
		if manualDelete ~= true or not hasClose then
			task.delay(10, dismiss)
		end
	end)
end

----------------------------------------------------------------
-- v3 templates: stacked cards
----------------------------------------------------------------
local OPEN = TweenInfo.new(0.35, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local CLOSE = TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
local SLOT_INSET = 2 -- room for the card's outline: every card sits in a clipping slot while it slides

type StackItem = { Slot: Frame, Main: GuiObject, Closing: boolean, Hidden: UDim2 }
type Stack = { Gui: ScreenGui, Frame: Frame, Items: { StackItem }, Counter: number }

local function touchOnly(): boolean
	return UserInputService.TouchEnabled and not UserInputService.KeyboardEnabled
end

local function maxWidthOf(main: Instance?, fallback: number): number
	local constraint = if main then main:FindFirstChildWhichIsA("UISizeConstraint") else nil
	if constraint and constraint:IsA("UISizeConstraint") and constraint.MaxSize.X > 0 and constraint.MaxSize.X < 10000 then
		return constraint.MaxSize.X
	end
	return fallback
end

local stacks: { [string]: Stack } = {}

local function getStack(name: string, template: Instance, configure: (Frame, UIListLayout) -> ()): Stack
	local existing = stacks[name]
	if existing and existing.Gui.Parent == playerGui and existing.Frame.Parent == existing.Gui then
		return existing
	elseif existing then
		existing.Gui:Destroy()
	end

	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	if template:IsA("ScreenGui") then
		gui.DisplayOrder = template.DisplayOrder
		gui.IgnoreGuiInset = template.IgnoreGuiInset
		gui.ScreenInsets = template.ScreenInsets
	end

	local frame = Instance.new("Frame")
	frame.Name = "Stack"
	frame.BackgroundTransparency = 1
	frame.BorderSizePixel = 0
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Vertical
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	configure(frame, layout)
	layout.Parent = frame
	frame.Parent = gui
	gui.Parent = playerGui

	local stack = { Gui = gui, Frame = frame, Items = {}, Counter = 0 }
	stacks[name] = stack
	return stack
end

local function closeItem(stack: Stack, item: StackItem)
	if item.Closing then
		return
	end
	item.Closing = true
	local index = table.find(stack.Items, item)
	if index then
		table.remove(stack.Items, index)
	end

	local slot = item.Slot
	if slot.Parent == nil then
		return
	end
	local height = slot.AbsoluteSize.Y
	slot.AutomaticSize = Enum.AutomaticSize.None
	slot.Size = UDim2.new(1, 0, 0, height)
	tween(item.Main, CLOSE, { Position = item.Hidden })
	tween(slot, CLOSE, { Size = UDim2.new(1, 0, 0, 0) })
	task.delay(CLOSE.Time + 0.05, function()
		slot:Destroy()
	end)
end

-- the card fills its slot; the slot grows while the card slides in from `hiddenFor(height)`
local function pushCard(stack: Stack, main: GuiObject, limit: number, hiddenFor: (number) -> UDim2): StackItem
	main.AnchorPoint = Vector2.new(1, 0)
	main.Size = UDim2.new(1, 0, 0, main.Size.Y.Offset)
	if main.AutomaticSize == Enum.AutomaticSize.None and main.Size.Y.Offset <= 0 then
		main.AutomaticSize = Enum.AutomaticSize.Y
	end
	local shown = UDim2.new(1, 0, 0, 0)

	stack.Counter += 1
	local slot = Instance.new("Frame")
	slot.Name = "Card" .. tostring(stack.Counter)
	slot.BackgroundTransparency = 1
	slot.BorderSizePixel = 0
	slot.ClipsDescendants = true
	slot.LayoutOrder = stack.Counter
	slot.Size = UDim2.new(1, 0, 0, 0)
	local inset = Instance.new("UIPadding")
	inset.PaddingTop = UDim.new(0, SLOT_INSET)
	inset.PaddingBottom = UDim.new(0, SLOT_INSET)
	inset.PaddingLeft = UDim.new(0, SLOT_INSET)
	inset.PaddingRight = UDim.new(0, SLOT_INSET)
	inset.Parent = slot

	local item: StackItem = { Slot = slot, Main = main, Closing = false, Hidden = hiddenFor(0) }
	main.Position = item.Hidden
	main.Parent = slot
	slot.Parent = stack.Frame
	table.insert(stack.Items, item)

	while #stack.Items > limit do
		closeItem(stack, stack.Items[1])
	end

	task.spawn(function()
		task.wait() -- automatic sizes are resolved in the next layout pass
		if item.Closing or slot.Parent == nil then
			return
		end
		local height = main.AbsoluteSize.Y
		if height <= 0 then
			height = 64
		end
		item.Hidden = hiddenFor(height)
		main.Position = item.Hidden
		tween(main, OPEN, { Position = shown })
		tween(slot, OPEN, { Size = UDim2.new(1, 0, 0, height + SLOT_INSET * 2) })
		task.delay(OPEN.Time + 0.05, function()
			if not item.Closing and slot.Parent ~= nil then
				slot.AutomaticSize = Enum.AutomaticSize.Y
				slot.Size = UDim2.new(1, 0, 0, 0)
			end
		end)
	end)
	return item
end

local function cloneMain(template: Instance): GuiObject?
	local main = template:FindFirstChild("Main")
	if main and main:IsA("GuiObject") then
		return main:Clone() :: GuiObject
	end
	return nil
end

local function closeOnClick(main: GuiObject, stack: Stack, item: StackItem): boolean
	local close = main:FindFirstChild("Close")
	if close and close:IsA("GuiButton") then
		close.Activated:Connect(function()
			closeItem(stack, item)
		end)
		return true
	end
	return false
end

----------------------------------------------------------------
-- v3 notifications
----------------------------------------------------------------
local function toastStack(): Stack
	return getStack("SRX_NOTIFICATIONS", notificationTemplate, function(frame, layout)
		local touch = touchOnly()
		-- phones: centred and lifted above the thumbstick / jump button
		local bottom = if touch then 150 else 16
		frame.AnchorPoint = Vector2.new(if touch then 0.5 else 1, 1)
		frame.Position = UDim2.new(if touch then 0.5 else 1, if touch then 0 else -16, 1, -bottom)
		frame.Size = UDim2.new(1, -24, 1, -(bottom + 16))
		layout.VerticalAlignment = Enum.VerticalAlignment.Bottom

		local width = Instance.new("UISizeConstraint")
		width.MaxSize = Vector2.new(maxWidthOf(notificationTemplate:FindFirstChild("Main"), 360) + SLOT_INSET * 2, math.huge)
		width.Parent = frame
	end)
end

local function notificationColour(title: string, message: string): Color3?
	local kind = string.upper(title)
	if kind == "COMMAND STATUS" then
		return if string.upper(message) == "SUCCESS" then COLOURS.Success else COLOURS.Danger
	elseif kind == "PRIVATE MESSAGE" then
		return COLOURS.Warning
	elseif kind == "ANTI-EXPLOIT" then
		return COLOURS.Danger
	end
	return nil -- keep the template's colour
end

local function modernNotification(title: string, message: string, manualDelete: boolean?)
	local main = cloneMain(notificationTemplate)
	if main == nil then
		return
	end
	setText(main:FindFirstChild("Title"), string.upper(title))
	setText(main:FindFirstChild("Message"), message)
	local colour = notificationColour(title, message)
	local indicator = main:FindFirstChild("Indicator")
	if colour and indicator and indicator:IsA("GuiObject") then
		indicator.BackgroundColor3 = colour
	end

	local stack = toastStack()
	local item = pushCard(stack, main, if touchOnly() then 3 else 4, function()
		return UDim2.new(2, 0, 0, 0)
	end)
	local hasClose = closeOnClick(main, stack, item)
	if manualDelete ~= true or not hasClose then
		task.delay(math.clamp(4 + #message / 15, 6, 15), function()
			closeItem(stack, item)
		end)
	end
end

----------------------------------------------------------------
-- v3 announcements
----------------------------------------------------------------
local function announcementStack(): Stack
	return getStack("SRX_ANNOUNCEMENTS", announcementTemplate, function(frame, layout)
		frame.AnchorPoint = Vector2.new(0.5, 0)
		frame.Position = UDim2.new(0.5, 0, 0, 10)
		frame.Size = UDim2.new(1, -20, 1, -20)
		layout.VerticalAlignment = Enum.VerticalAlignment.Top

		local width = Instance.new("UISizeConstraint")
		width.MaxSize = Vector2.new(maxWidthOf(announcementTemplate:FindFirstChild("Main"), 560) + SLOT_INSET * 2, math.huge)
		width.Parent = frame
	end)
end

local function modernAnnouncement(posterId: number?, text: string)
	local main = cloneMain(announcementTemplate)
	if main == nil then
		return
	end
	setText(main:FindFirstChild("Message"), text)
	setText(find(main, "UserInfo", "Name"), displayNameOf(posterId) or "Staff team")
	setImage(find(main, "UserInfo", "PFP"), headshot(posterId, 150))
	setText(find(main, "Time", "LocalTime"), clockText())

	local stack = announcementStack()
	local item = pushCard(stack, main, 3, function(height)
		return UDim2.new(1, 0, 0, -height)
	end)
	closeOnClick(main, stack, item)

	local lifetime = math.clamp(10 + #text / 12, 12, 40)
	local fill = find(main, "Progress", "Fill")
	if fill and fill:IsA("GuiObject") then
		tween(fill, TweenInfo.new(lifetime, Enum.EasingStyle.Linear), {
			Size = UDim2.new(0, 0, fill.Size.Y.Scale, fill.Size.Y.Offset),
		})
	end
	task.delay(lifetime, function()
		closeItem(stack, item)
	end)
end

----------------------------------------------------------------
-- v3 warnings: a modal queue
----------------------------------------------------------------
local WARNING_UNLOCK = 1.5 -- seconds before a warning can be dismissed, so it can't be skipped by accident

local warningQueue: { { PosterId: number?, Text: string } } = {}
local showingWarning = false

local function presentWarning(posterId: number?, text: string, onClosed: () -> ())
	local gui = warningTemplate:Clone()
	gui.Name = "SRX_WARNING"
	local main = gui:FindFirstChild("Main")
	if main == nil or not main:IsA("GuiObject") then
		gui:Destroy()
		onClosed()
		return
	end

	setText(main:FindFirstChild("Message"), text)
	local name = usernameOf(posterId)
	setText(find(main, "UserInfo", "Name"), if name then "From @" .. name else "From the staff team")
	setImage(find(main, "UserInfo", "PFP"), headshot(posterId, 150))
	setText(find(main, "Time", "LocalTime"), clockText())

	local backdrop = gui:FindFirstChild("Backdrop")
	local scale = main:FindFirstChildWhichIsA("UIScale")
	local outline = main:FindFirstChild("OutlineCLR")
	local close = main:FindFirstChild("Close")

	local backdropTransparency = 1
	if backdrop and backdrop:IsA("GuiObject") then
		backdropTransparency = backdrop.BackgroundTransparency
		backdrop.BackgroundTransparency = 1
	end
	if scale and scale:IsA("UIScale") then
		scale.Scale = 0.85
	end
	gui.Parent = playerGui

	if backdrop and backdrop:IsA("GuiObject") then
		tween(backdrop, TweenInfo.new(0.25), { BackgroundTransparency = backdropTransparency })
	end
	if scale and scale:IsA("UIScale") then
		tween(scale, TweenInfo.new(0.4, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1 })
	end
	local pulse: Tween? = nil
	if outline and outline:IsA("UIStroke") then
		local pulseInfo = TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
		pulse = tween(outline, pulseInfo, { Transparency = math.min(outline.Transparency + 0.6, 0.9) })
	end

	local ready = false
	local closed = false
	local function dismiss()
		if closed or not ready then
			return
		end
		closed = true
		if pulse then
			pulse:Cancel()
		end
		if backdrop and backdrop:IsA("GuiObject") then
			tween(backdrop, CLOSE, { BackgroundTransparency = 1 })
		end
		if scale and scale:IsA("UIScale") then
			tween(scale, CLOSE, { Scale = 0.9 })
		end
		task.delay(CLOSE.Time, function()
			gui:Destroy()
			onClosed()
		end)
	end

	if close and close:IsA("GuiButton") then
		local transparency = close.BackgroundTransparency
		close.AutoButtonColor = false
		close.BackgroundTransparency = transparency + (1 - transparency) * 0.6
		close.Activated:Connect(dismiss)
		task.delay(WARNING_UNLOCK, function()
			ready = true
			close.AutoButtonColor = true
			tween(close, TweenInfo.new(0.2), { BackgroundTransparency = transparency })
		end)
	else
		ready = true
		task.delay(20, dismiss)
	end
end

local function showNextWarning()
	if showingWarning then
		return
	end
	local entry = table.remove(warningQueue, 1)
	if entry == nil then
		return
	end
	showingWarning = true
	local ok, problem = pcall(presentWarning, entry.PosterId, entry.Text, function()
		showingWarning = false
		showNextWarning()
	end)
	if not ok then
		warn("SRX | couldn't show a warning: " .. tostring(problem))
		showingWarning = false
		showNextWarning()
	end
end

----------------------------------------------------------------
-- public
----------------------------------------------------------------
module.CreateAnnouncement = function(posterID: number, text: string)
	if text == nil or posterID == nil or tonumber(tostring(posterID)) == nil then
		return
	end
	local posterId, message = toUserId(posterID), tostring(text)
	if isModern(announcementTemplate) then
		modernAnnouncement(posterId, message)
	else
		legacyCard(announcementTemplate, "SRX_ANNOUNCEMENT", posterId, message, false)
	end
end

module.CreateWarning = function(posterID: number, text: string)
	if text == nil or posterID == nil or tonumber(tostring(posterID)) == nil then
		return
	end
	local posterId, message = toUserId(posterID), tostring(text)
	if isModern(warningTemplate) then
		table.insert(warningQueue, { PosterId = posterId, Text = message })
		showNextWarning()
	else
		legacyCard(warningTemplate, "SRX_WARNING", posterId, message, true)
	end
end

module.CreateNotification = function(notifName: string, notifMessage: string, manualDelete: boolean?)
	if notifName == nil or notifMessage == nil then
		return
	end
	local title, message = tostring(notifName), tostring(notifMessage)
	if isModern(notificationTemplate) then
		modernNotification(title, message, manualDelete)
	else
		legacyNotification(title, message, manualDelete)
	end
end

return module
