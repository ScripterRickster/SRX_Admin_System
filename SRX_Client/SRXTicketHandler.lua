--[[
	SRX Admin System | SRXTicketHandler
	Runs the help ticket dialog (SRX_HelpTicket). The server clones the ScreenGui into PlayerGui and enables it
	(CSC_Event "GIVEHELPTICKETUI"); closing it disables it here and tells the server ("CLOSEHELPTICKET").
	Submitting fires CSC_Event "SUBMITHELPTICKET" (target, reason, evidence, notes). The server says "helpticketupdate" once
	it has saved the ticket, or why it didn't take it ("NOTIFICATION", "HELP TICKET", reason).
	"Your tickets" lists the ones this player sent, with the staff's answers (CSC_Func "GETMYHELPTICKETS"); the server says
	when one of them changed (CSC_Event "helpticketupdate"). It's built here because the ScreenGui is a template that never
	changes: games have their own copies of it.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local events = ReplicatedStorage:WaitForChild("SRX_Events")
local cscEvent = events:WaitForChild("CSC_Event") :: RemoteEvent
local cscFunc = events:WaitForChild("CSC_Func") :: RemoteFunction

local gui = script.Parent :: ScreenGui
local localPlayer = Players.LocalPlayer

local COLOURS = {
	Muted = Color3.fromRGB(163, 171, 189),
	Accent = Color3.fromRGB(43, 123, 255),
	Danger = Color3.fromRGB(255, 77, 79),
	Success = Color3.fromRGB(47, 191, 113),
}
local OPEN = TweenInfo.new(0.25, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
local CLOSE = TweenInfo.new(0.15, Enum.EasingStyle.Quint, Enum.EasingDirection.In)
local FAST = TweenInfo.new(0.15)

local DEFAULT_STATUS = "Fields marked * are required."
local DEFAULT_COOLDOWN = 60 -- seconds, when the server didn't say how many
local ANSWER_TIMEOUT = 10 -- seconds until a ticket counts as sent when the server says nothing about it
local ROW_HEIGHT = 38 -- row + list padding
local VISIBLE_ROWS = 4

----------------------------------------------------------------
-- elements
----------------------------------------------------------------
local backdrop = gui:WaitForChild("Backdrop") :: TextButton
local main = gui:WaitForChild("Main") :: Frame
local scale = main:WaitForChild("Scale") :: UIScale
local backgroundImage = main:WaitForChild("BackgroundImage") :: ImageLabel
local closeButton = main:WaitForChild("Header"):WaitForChild("Close") :: TextButton
local body = main:WaitForChild("Body") :: GuiObject
local footer = main:WaitForChild("Footer")
local statusLabel = footer:WaitForChild("Status") :: TextLabel
local cancelButton = footer:WaitForChild("Cancel") :: TextButton
local submitButton = footer:WaitForChild("Submit") :: TextButton

type Field = {
	Frame: Instance,
	Input: TextBox,
	Outline: UIStroke?,
	Error: TextLabel?,
	Limit: number,
	HasError: boolean,
	RestColour: Color3,
	RestTransparency: number,
	IsEditable: boolean,
	TextTransparency: number,
}

local function field(name: string, limit: number): Field
	local frame = body:WaitForChild(name)
	local box = frame:WaitForChild("Field")
	local input = box:WaitForChild("Input") :: TextBox
	local outline = box:FindFirstChild("Outline")
	local errorLabel = frame:FindFirstChild("Error")
	local stroke = if outline and outline:IsA("UIStroke") then outline else nil
	return {
		Frame = frame,
		Input = input,
		Outline = stroke,
		Error = if errorLabel and errorLabel:IsA("TextLabel") then errorLabel else nil,
		Limit = limit,
		HasError = false,
		RestColour = if stroke then stroke.Color else Color3.new(1, 1, 1),
		RestTransparency = if stroke then stroke.Transparency else 0.86,
		IsEditable = input.TextEditable,
		TextTransparency = input.TextTransparency,
	}
end

local target = field("Target", 50)
local reason = field("Reason", 1000)
local evidence = field("Evidence", 1000)
local notes = field("Notes", 1000)
local fields = { target, reason, evidence, notes }

local userList = target.Frame:WaitForChild("UserList") :: ScrollingFrame
local rowTemplate = userList:WaitForChild("TEMPLATE") :: TextButton

local backdropTransparency = backdrop.BackgroundTransparency
local submitText = submitButton.Text
local submitTransparency = submitButton.BackgroundTransparency

----------------------------------------------------------------
-- helpers
----------------------------------------------------------------
local function trim(text: string): string
	return string.match(text, "^%s*(.-)%s*$") or ""
end

local function truncate(text: string, limit: number): string
	local length = utf8.len(text)
	if length == nil then
		return string.sub(text, 1, limit)
	elseif length <= limit then
		return text
	end
	local cut = utf8.offset(text, limit + 1) or (limit + 1)
	return string.sub(text, 1, cut - 1)
end

local function setStatus(text: string, colour: Color3?)
	statusLabel.Text = text
	statusLabel.TextColor3 = colour or COLOURS.Muted
end

local function paintField(entry: Field)
	local outline = entry.Outline
	if outline == nil then
		return
	end
	local colour, transparency = entry.RestColour, entry.RestTransparency
	if entry.HasError then
		colour, transparency = COLOURS.Danger, 0.2
	elseif entry.Input:IsFocused() then
		colour, transparency = COLOURS.Accent, 0.3
	end
	TweenService:Create(outline, FAST, { Color = colour, Transparency = transparency }):Play()
end

local function setError(entry: Field, message: string?)
	entry.HasError = message ~= nil
	if entry.Error then
		entry.Error.Text = message or ""
		entry.Error.Visible = message ~= nil
	end
	paintField(entry)
end

----------------------------------------------------------------
-- server settings (background image + cooldown); fetched again on the next open if the server didn't answer
----------------------------------------------------------------
local cooldownSeconds: number? = nil
local backgroundLoaded = false

local function applyBackground(image: any, transparency: any)
	local id = ""
	if type(image) == "string" then
		id = image
	elseif type(image) == "number" then
		id = "rbxassetid://" .. string.format("%d", math.floor(image))
	end
	local usable = id ~= "" and id ~= "rbxassetid://0"
	backgroundImage.Image = if usable then id else ""
	backgroundImage.ImageTransparency = math.clamp(tonumber(transparency) or 0.5, 0, 1)
	backgroundImage.Visible = usable
end

local function fetchSettings()
	if cooldownSeconds == nil then
		local ok, value = pcall(function()
			return cscFunc:InvokeServer("GETHELPTICKETCD")
		end)
		local seconds = if ok then tonumber(value) else nil
		if seconds and seconds == seconds then
			cooldownSeconds = math.clamp(seconds, 0, 3600)
		end
	end
	if not backgroundLoaded then
		local ok, image, transparency = pcall(function()
			return cscFunc:InvokeServer("GETHELPTICKETBG")
		end)
		if ok and image ~= nil then
			backgroundLoaded = true
			applyBackground(image, transparency)
		end
	end
end

----------------------------------------------------------------
-- player picker
----------------------------------------------------------------
local rows: { [Player]: TextButton } = {}
local listOpen = false

local function matches(member: Player, query: string): boolean
	if query == "" then
		return true
	end
	local needle = string.lower(query)
	return string.find(string.lower(member.Name), needle, 1, true) ~= nil
		or string.find(string.lower(member.DisplayName), needle, 1, true) ~= nil
end

local function refreshList()
	local query = string.gsub(trim(target.Input.Text), "^@", "")
	local visible = 0
	for member, row in rows do
		local show = matches(member, query)
		row.Visible = show
		if show then
			visible += 1
		end
	end
	local height = math.min(visible, VISIBLE_ROWS) * ROW_HEIGHT + 6
	if visible > VISIBLE_ROWS then
		height += ROW_HEIGHT / 2 -- a half row hints that the list scrolls
	end
	userList.Size = UDim2.new(1, 0, 0, height)
	userList.Visible = listOpen and visible > 0
end

local function sortRows()
	local members = {}
	for member in rows do
		table.insert(members, member)
	end
	table.sort(members, function(a, b)
		if a == b then
			return false
		elseif a == localPlayer then
			return true
		elseif b == localPlayer then
			return false
		end
		return string.lower(a.DisplayName) < string.lower(b.DisplayName)
	end)
	for index, member in members do
		rows[member].LayoutOrder = index
	end
end

local function addRow(member: Player)
	if rows[member] then
		return
	end
	local row = rowTemplate:Clone()
	row.Name = member.Name
	row.Visible = true

	local avatar = row:FindFirstChild("Avatar")
	if avatar and avatar:IsA("ImageLabel") then
		avatar.Image = string.format("rbxthumb://type=AvatarHeadShot&id=%d&w=48&h=48", member.UserId)
	end
	local displayName = row:FindFirstChild("DisplayName")
	if displayName and displayName:IsA("TextLabel") then
		displayName.Text = member.DisplayName .. (if member == localPlayer then " (you)" else "")
	end
	local username = row:FindFirstChild("Username")
	if username and username:IsA("TextLabel") then
		username.Text = "@" .. member.Name
	end

	row.Activated:Connect(function()
		target.Input.Text = member.Name
		listOpen = false
		refreshList()
	end)
	row.Parent = userList
	rows[member] = row
	sortRows()
	refreshList()
end

local function removeRow(member: Player)
	local row = rows[member]
	if row then
		rows[member] = nil
		row:Destroy()
		refreshList()
	end
end

-- the username of a player in the server when the text is their display name; otherwise the text itself
local function resolveTarget(text: string): string
	local lowered = string.lower(text)
	for _, member in Players:GetPlayers() do
		if string.lower(member.Name) == lowered then
			return member.Name
		end
	end
	for _, member in Players:GetPlayers() do
		if string.lower(member.DisplayName) == lowered then
			return member.Name
		end
	end
	return text
end

----------------------------------------------------------------
-- submitting. What was typed stays in the form until the server says that it took the ticket
----------------------------------------------------------------
type Ticket = {
	Texts: { string }, -- what was in the form, in the order of `fields`
	SentAt: number,
	IsWaiting: boolean, -- the server hasn't said anything yet
	IsSaved: boolean, -- it said that the ticket was saved
	Problem: string, -- it said why it didn't take the ticket
}

local cooldownEndsAt = 0
local cooldownToken = 0
local sent: Ticket? = nil -- the last one, unless it wasn't taken
local problem: string? = nil -- why the ticket in the form wasn't taken
local refused: { Ticket } = {} -- not taken either, but there was something else in the form by then
local showState: () -> ()

local function isSending(): boolean
	return sent ~= nil and sent.IsWaiting
end

local function isFormEmpty(): boolean
	for _, entry in fields do
		if trim(entry.Input.Text) ~= "" then
			return false
		end
	end
	return true
end

local function setFormLocked(locked: boolean)
	for _, entry in fields do
		entry.Input.TextEditable = entry.IsEditable and not locked
		entry.Input.TextTransparency = if locked then 0.5 else entry.TextTransparency
	end
end

local function setSubmitEnabled(enabled: boolean)
	submitButton.AutoButtonColor = enabled
	local goal = if enabled then submitTransparency else submitTransparency + (1 - submitTransparency) * 0.6
	TweenService:Create(submitButton, FAST, { BackgroundTransparency = goal }):Play()
end

local function remainingText(seconds: number): string
	if seconds >= 60 then
		return string.format("%dm", math.ceil(seconds / 60))
	end
	return string.format("%ds", math.ceil(seconds))
end

local function showProblem(message: string)
	problem = message
	showState()
	if string.find(message, "no player with that username", 1, true) then
		-- (a moment later, as a field's error goes away when its text changes)
		task.defer(setError, target, "There's no player with that username.")
	end
end

-- a ticket that wasn't taken goes back into the form as soon as there's nothing else in it
local function putBack()
	if isSending() or not isFormEmpty() then
		return
	end
	local ticket = table.remove(refused, 1)
	if ticket then
		for index, entry in fields do
			entry.Input.Text = ticket.Texts[index]
		end
		showProblem(ticket.Problem)
	end
end

local function startCooldown(seconds: number)
	cooldownEndsAt = os.clock() + seconds
	cooldownToken += 1
	local token = cooldownToken
	setSubmitEnabled(false)
	task.spawn(function()
		while token == cooldownToken and os.clock() < cooldownEndsAt do
			submitButton.Text = "Wait " .. remainingText(cooldownEndsAt - os.clock())
			task.wait(0.25)
		end
		if token == cooldownToken then
			submitButton.Text = submitText
			setSubmitEnabled(true)
			showState()
			putBack()
		end
	end)
end

-- the ticket was sent, or at least nothing says that it wasn't
local function onSent(ticket: Ticket)
	if ticket.IsWaiting then
		ticket.IsWaiting = false
		setFormLocked(false)
		for index, entry in fields do
			if entry.Input.Text == ticket.Texts[index] then
				entry.Input.Text = ""
				setError(entry, nil)
			end
		end
	end
	startCooldown(cooldownSeconds or DEFAULT_COOLDOWN)
	showState()
end

-- one of this player's tickets was saved. The time until the next one can be sent starts then, so it starts over when the
-- ticket counted as sent before, and when the last news may have been about another ticket that changed at the same moment
local function onSaved()
	local ticket = sent
	if ticket == nil then
		return
	end
	local isNews = if ticket.IsSaved
		then os.clock() - ticket.SentAt < ANSWER_TIMEOUT
		else ticket.IsWaiting or os.clock() < cooldownEndsAt
	if isNews then
		ticket.IsSaved = true
		onSent(ticket)
	end
end

local function onRefused(message: string)
	local ticket = sent
	if ticket == nil then
		return
	end
	sent = nil
	local seconds = tonumber(string.match(message, "in (%d+) second"))
	if seconds == nil then
		-- a wrong username can be corrected right away; with too many open tickets, the server waits for a moment
		seconds = if string.find(message, "no player with that username", 1, true) then 0 else 10
	end
	startCooldown(math.min(seconds, 3600))
	if ticket.IsWaiting then
		setFormLocked(false)
		showProblem(message)
		return
	end
	-- it counted as sent already
	ticket.Problem = message
	table.insert(refused, ticket)
	putBack()
	if table.find(refused, ticket) then
		setStatus(message, COLOURS.Danger)
	end
end

local function submit()
	if isSending() then
		return
	end
	local remaining = cooldownEndsAt - os.clock()
	if remaining > 0 then
		setStatus("You can send another ticket in " .. remainingText(remaining) .. ".", COLOURS.Danger)
		return
	end

	local targetText = resolveTarget((string.gsub(trim(target.Input.Text), "^@", "")))
	local reasonText = trim(reason.Input.Text)
	local valid = true
	if targetText == "" then
		setError(target, "Enter the username of the player.")
		valid = false
	elseif string.find(targetText, "%s") then
		setError(target, "Usernames can't contain spaces.")
		valid = false
	end
	if reasonText == "" then
		setError(reason, "Tell the staff team what happened.")
		valid = false
	end
	if not valid then
		setStatus("Fill in the required fields.", COLOURS.Danger)
		return
	end

	local texts = {}
	for index, entry in fields do
		texts[index] = entry.Input.Text
	end
	local ticket: Ticket = { Texts = texts, SentAt = os.clock(), IsWaiting = true, IsSaved = false, Problem = "" }
	sent = ticket
	problem = nil
	listOpen = false
	refreshList()
	setFormLocked(true)
	cooldownToken += 1 -- a countdown that's just over doesn't change the button any more
	submitButton.Text = "Sending…"
	setSubmitEnabled(false)
	showState()
	cscEvent:FireServer(
		"SUBMITHELPTICKET",
		truncate(targetText, target.Limit),
		truncate(reasonText, reason.Limit),
		truncate(trim(evidence.Input.Text), evidence.Limit),
		truncate(trim(notes.Input.Text), notes.Limit)
	)
	task.delay(ANSWER_TIMEOUT, function()
		if ticket.IsWaiting and sent == ticket then
			onSent(ticket)
		end
	end)
end

----------------------------------------------------------------
-- the look of what's built here: it comes from the template's own elements, so it also fits copies a game has restyled
----------------------------------------------------------------
local function lookOf(instance: Instance?, property: string, fallback: any): any
	local ok, value = pcall(function()
		return (instance :: any)[property]
	end)
	return if ok and typeof(value) == typeof(fallback) then value else fallback
end

local LOOK = (function()
	local box = target.Frame:FindFirstChild("Field")
	local isFilled = submitButton.BackgroundTransparency < 1
	return {
		Text = lookOf(target.Input, "TextColor3", Color3.fromRGB(245, 247, 251)),
		Muted = statusLabel.TextColor3,
		Surface = lookOf(box, "BackgroundColor3", Color3.new(1, 1, 1)),
		SurfaceTransparency = lookOf(box, "BackgroundTransparency", 0.94),
		Border = target.RestColour,
		BorderTransparency = target.RestTransparency,
		Accent = if isFilled then submitButton.BackgroundColor3 else COLOURS.Accent,
		OnAccent = if isFilled then submitButton.TextColor3 else Color3.new(1, 1, 1),
		FontFamily = lookOf(target.Input, "FontFace", Font.new("rbxassetid://12187365364")).Family,
	}
end)()
local FONT = {
	Regular = Font.new(LOOK.FontFamily, Enum.FontWeight.Regular),
	Medium = Font.new(LOOK.FontFamily, Enum.FontWeight.Medium),
	SemiBold = Font.new(LOOK.FontFamily, Enum.FontWeight.SemiBold),
}

local function make(className: string, defaults: { [string]: any }, props: { [string]: any }): any
	local instance: any = Instance.new(className)
	for _, values in { defaults, props } do
		for key, value in values do
			if key ~= "Parent" then
				instance[key] = value
			end
		end
	end
	instance.Parent = props.Parent
	return instance
end

local function newFrame(props: { [string]: any }): Frame
	return make("Frame", {
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundColor3 = LOOK.Surface,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, 0),
	}, props)
end

-- wrapped text that's as high as it needs to be
local function newText(props: { [string]: any }): TextLabel
	return make("TextLabel", {
		AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		FontFace = FONT.Regular,
		Size = UDim2.new(1, 0, 0, 0),
		TextColor3 = LOOK.Text,
		TextSize = 14,
		TextWrapped = true,
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Top,
	}, props)
end

local function newButton(props: { [string]: any }): TextButton
	return make("TextButton", {
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = LOOK.Surface,
		BackgroundTransparency = LOOK.SurfaceTransparency,
		BorderSizePixel = 0,
		FontFace = FONT.Medium,
		TextColor3 = LOOK.Text,
		TextSize = 13,
	}, props)
end

local function addCorner(parent: Instance, radius: UDim)
	make("UICorner", { CornerRadius = radius }, { Parent = parent })
end

local function addOutline(parent: Instance)
	make("UIStroke", {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		Color = LOOK.Border,
		Transparency = LOOK.BorderTransparency,
	}, { Parent = parent })
end

local function addPadding(parent: Instance, vertical: number, horizontal: number)
	make("UIPadding", {
		PaddingTop = UDim.new(0, vertical),
		PaddingRight = UDim.new(0, horizontal),
		PaddingBottom = UDim.new(0, vertical),
		PaddingLeft = UDim.new(0, horizontal),
	}, { Parent = parent })
end

local function addList(parent: Instance, gap: number, props: { [string]: any }?)
	local list = make("UIListLayout", { Padding = UDim.new(0, gap), SortOrder = Enum.SortOrder.LayoutOrder }, props or {})
	list.Parent = parent
end

----------------------------------------------------------------
-- the two views: "New ticket" (the template's form) and "Your tickets"
----------------------------------------------------------------
local TABS_HEIGHT = 44
local MONTHS = { "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec" }

-- the form makes room for the tabs under the header, wherever it is in a game's copy
local tabs = (function(): Frame
	local anchor, place, size = body.AnchorPoint, body.Position, body.Size
	local bar = newFrame({
		Name = "Tabs",
		AutomaticSize = Enum.AutomaticSize.None,
		LayoutOrder = body.LayoutOrder - 1,
		Position = place - UDim2.new(size.X.Scale * anchor.X, size.X.Offset * anchor.X, size.Y.Scale * anchor.Y, size.Y.Offset * anchor.Y),
		Size = UDim2.new(size.X, UDim.new(0, TABS_HEIGHT)),
		ZIndex = body.ZIndex,
		Parent = main,
	})
	body.Position = place + UDim2.fromOffset(0, TABS_HEIGHT * (1 - anchor.Y))
	body.Size = size - UDim2.fromOffset(0, TABS_HEIGHT)
	return bar
end)()

-- where the screen is what limits the window's height (phones), the window gets higher by the tabs, so the form is as high
-- as without them. It grows mostly downwards, as Roblox's buttons are at the top
do
	local place, size = main.Position, main.Size
	local constraint = main:FindFirstChildWhichIsA("UISizeConstraint")
	local function fitHeight()
		local screen = gui.AbsoluteSize.Y
		local height = screen * size.Y.Scale + size.Y.Offset
		local limit = math.min(if constraint then constraint.MaxSize.Y else math.huge, screen - 8)
		local extra = math.clamp(limit - height, 0, TABS_HEIGHT)
		local spare = math.max(0, (screen - height - extra) / 2 - 4) -- below it
		main.Size = size + UDim2.fromOffset(0, extra)
		main.Position = place + UDim2.fromOffset(0, math.floor(math.min(extra * main.AnchorPoint.Y * 0.7, spare)))
	end
	gui:GetPropertyChangedSignal("AbsoluteSize"):Connect(fitHeight)
	fitHeight()
end

local segmented = newFrame({
	Name = "Segmented",
	AutomaticSize = Enum.AutomaticSize.X,
	BackgroundTransparency = LOOK.SurfaceTransparency,
	Position = UDim2.fromOffset(20, 10),
	Size = UDim2.fromOffset(0, 34),
	Parent = tabs,
})
addCorner(segmented, UDim.new(0, 8))
addOutline(segmented)
addPadding(segmented, 3, 3)
addList(segmented, 2, { FillDirection = Enum.FillDirection.Horizontal })

local history = make("ScrollingFrame", {
	Name = "History",
	AutomaticCanvasSize = Enum.AutomaticSize.Y,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	CanvasSize = UDim2.new(),
	ScrollBarImageColor3 = LOOK.Muted,
	ScrollBarImageTransparency = 0.5,
	ScrollBarThickness = 4,
	ScrollingDirection = Enum.ScrollingDirection.Y,
	VerticalScrollBarInset = Enum.ScrollBarInset.ScrollBar,
	Visible = false,
}, {
	AnchorPoint = body.AnchorPoint,
	LayoutOrder = body.LayoutOrder,
	Position = body.Position,
	Size = body.Size,
	ZIndex = body.ZIndex,
	Parent = main,
}) :: ScrollingFrame
addPadding(history, 14, 20)
addList(history, 10)

-- loading, nothing there, or something went wrong
local historyState = newFrame({ Name = "State", LayoutOrder = 0, Visible = false, Parent = history })
addPadding(historyState, 18, 0)
addList(historyState, 10, { HorizontalAlignment = Enum.HorizontalAlignment.Center })
local historyMessage = newText({
	Name = "Message",
	LayoutOrder = 1,
	TextColor3 = LOOK.Muted,
	TextXAlignment = Enum.TextXAlignment.Center,
	Parent = historyState,
})
local historyRetry = newButton({
	Name = "Retry",
	LayoutOrder = 2,
	Size = UDim2.fromOffset(0, 32),
	Text = "Retry",
	Visible = false,
	Parent = historyState,
})
addCorner(historyRetry, UDim.new(0, 8))
addOutline(historyRetry)
addPadding(historyRetry, 0, 14)

-- in the footer, where the form has its status and its submit button (which a game's copy may hide). Players can't answer in
-- a ticket: Roblox restricts games where players can have a conversation outside of its chat
local HISTORY_HINT = "Something to add? Just send a new ticket."
local hasStatus, hasSubmit, hasCancel = statusLabel.Visible, submitButton.Visible, cancelButton.Visible
local statusSize = statusLabel.Size
local cancelText, cancelPlace = cancelButton.Text, cancelButton.Position
local freed = submitButton.Position.X - cancelPlace.X
if submitButton.AnchorPoint.X ~= 1 or cancelButton.AnchorPoint.X ~= 1 or freed.Scale < 0 or freed.Offset < 0 then
	freed = UDim.new() -- the cancel button isn't on the left of it, so it stays where it is
end
local historyHint = statusLabel:Clone()
historyHint.Name = "HistoryHint"
historyHint.Size = statusSize + UDim2.new(freed, UDim.new())
historyHint.Text = HISTORY_HINT
historyHint.TextWrapped = true
historyHint.Visible = false
historyHint.Parent = footer

-- "Dec 22, 2025 · 4:03 PM"
local function formatTime(value: any): string?
	local unix = tonumber(value)
	if unix == nil or unix ~= unix or unix <= 0 or unix == math.huge then
		return nil
	end
	local ok, stamp: any = pcall(os.date, "*t", math.floor(unix))
	if not ok or type(stamp) ~= "table" then
		return nil
	end
	return string.format(
		"%s %d, %d · %d:%02d %s",
		MONTHS[stamp.month] or "?",
		stamp.day,
		stamp.year,
		(stamp.hour + 11) % 12 + 1,
		stamp.min,
		if stamp.hour >= 12 then "PM" else "AM"
	)
end

local function asText(value: any): string
	return if type(value) == "string" then trim(value) else ""
end

local function newTicketCard(ticket: { [string]: any }, order: number): Frame
	local card = newFrame({
		Name = "Ticket",
		BackgroundTransparency = LOOK.SurfaceTransparency,
		LayoutOrder = order,
		Parent = history,
	})
	addCorner(card, UDim.new(0, 8))
	addOutline(card)
	addPadding(card, 12, 14)
	addList(card, 6)

	local heading = newFrame({ Name = "Heading", LayoutOrder = 1, Parent = card })
	local targetName = asText(ticket.TargetName)
	newText({
		Name = "Title",
		FontFace = FONT.SemiBold,
		Size = UDim2.new(1, -76, 0, 0),
		Text = "You reported " .. (if targetName ~= "" then targetName else "a player"),
		Parent = heading,
	})
	local isClosed = string.lower(asText(ticket.Status)) == "closed"
	local colour = if isClosed then LOOK.Muted else LOOK.Accent
	local status = newText({
		Name = "Status",
		AnchorPoint = Vector2.new(1, 0),
		AutomaticSize = Enum.AutomaticSize.X,
		BackgroundColor3 = colour,
		BackgroundTransparency = 0.85,
		FontFace = FONT.Medium,
		Position = UDim2.fromScale(1, 0),
		Size = UDim2.fromOffset(0, 20),
		Text = if isClosed then "Closed" else "Open",
		TextColor3 = colour,
		TextSize = 12,
		TextWrapped = false,
		TextYAlignment = Enum.TextYAlignment.Center,
		Parent = heading,
	})
	addCorner(status, UDim.new(1, 0))
	addPadding(status, 0, 8)

	local sentAt = formatTime(ticket.CreatedAt)
	if sentAt then
		newText({ Name = "When", LayoutOrder = 2, Text = "Sent " .. sentAt, TextColor3 = LOOK.Muted, TextSize = 12, Parent = card })
	end
	local reasonText = asText(ticket.Reason)
	if reasonText ~= "" and reasonText ~= "N/A" then
		newText({ Name = "Reason", LayoutOrder = 3, Text = reasonText, Parent = card })
	end

	local answers = 0
	for _, answer in if type(ticket.Answers) == "table" then ticket.Answers else {} do
		local text = if type(answer) == "table" then asText(answer.Text) else ""
		if text ~= "" then
			answers += 1
			local box = newFrame({
				Name = "Answer",
				BackgroundColor3 = LOOK.Accent,
				BackgroundTransparency = 0.9,
				LayoutOrder = 3 + answers,
				Parent = card,
			})
			addCorner(box, UDim.new(0, 6))
			addPadding(box, 8, 10)
			addList(box, 2)
			local staffName = asText(answer.StaffName)
			newText({
				Name = "Staff",
				FontFace = FONT.SemiBold,
				LayoutOrder = 1,
				Text = if staffName ~= "" then staffName else "Staff",
				TextSize = 13,
				Parent = box,
			})
			newText({ Name = "Text", LayoutOrder = 2, Text = text, Parent = box })
			newText({
				Name = "When",
				LayoutOrder = 3,
				Text = formatTime(answer.At) or "",
				TextColor3 = LOOK.Muted,
				TextSize = 12,
				Parent = box,
			})
		end
	end
	if answers == 0 and not isClosed then
		newText({
			Name = "NoAnswers",
			LayoutOrder = 4,
			Text = "The staff team hasn't answered yet.",
			TextColor3 = LOOK.Muted,
			TextSize = 13,
			Parent = card,
		})
	end
	return card
end

local view = "New"
local cards: { Frame } = {}
local historyToken = 0

-- what became of the last ticket, for the line in the footer
local function describeTicket(): (string?, Color3?)
	if isSending() then
		return "Sending your ticket…", COLOURS.Muted
	elseif problem and os.clock() >= cooldownEndsAt and string.find(problem, "in %d+ second") then
		return "Your ticket wasn't sent yet. You can send it now.", COLOURS.Danger
	elseif problem then
		return problem, COLOURS.Danger
	end
	return nil
end

local function showHint()
	local text, colour = describeTicket()
	historyHint.Text = text or HISTORY_HINT
	historyHint.TextColor3 = colour or COLOURS.Muted
	historyHint.Visible = view == "History" and (text ~= nil or #cards > 0)
end

function showState()
	showHint()
	local text, colour = describeTicket()
	if text == nil and sent then
		text, colour = "Ticket sent. The staff team will review it.", COLOURS.Success
	end
	setStatus(text or DEFAULT_STATUS, colour)

	-- on a phone that's held upright, the reason why a ticket wasn't taken only fits in without the cancel button
	local width = footer.AbsoluteSize.X * statusSize.X.Scale + statusSize.X.Offset
	local isCramped = view == "New" and problem ~= nil and width < 170 and freed ~= UDim.new()
	cancelButton.Visible = hasCancel and not isCramped
	statusLabel.Size = if isCramped then statusSize + UDim2.new(cancelButton.Size.X, UDim.new()) else statusSize
end

local function setHistoryState(text: string?, canRetry: boolean?)
	historyState.Visible = text ~= nil
	historyMessage.Text = text or ""
	historyRetry.Visible = canRetry == true
end

local function loadHistory()
	historyToken += 1
	local token = historyToken
	-- tickets that are already there stay until the new ones are
	setHistoryState(if #cards == 0 then "Loading your tickets…" else nil)
	local ok, result = pcall(function()
		return cscFunc:InvokeServer("GETMYHELPTICKETS")
	end)
	if token ~= historyToken then
		return
	end
	local tickets = if ok and type(result) == "table" then result.Tickets else nil
	if type(tickets) ~= "table" then
		setHistoryState(if #cards == 0 then "Couldn't load your tickets." else "Couldn't load your latest tickets.", true)
		return
	end
	for _, card in cards do
		card:Destroy()
	end
	table.clear(cards)
	for _, ticket in tickets do
		if type(ticket) == "table" then
			table.insert(cards, newTicketCard(ticket, #cards + 1))
		end
	end
	showHint()
	setHistoryState(if #cards == 0 then "You haven't sent any tickets yet." else nil)
end

local tabButtons: { [string]: TextButton } = {}

local function showView(id: string)
	view = id
	local isHistory = id == "History"
	for tabId, tab in tabButtons do
		local isActive = tabId == id
		tab.BackgroundTransparency = if isActive then 0 else 1
		tab.FontFace = if isActive then FONT.SemiBold else FONT.Medium
		tab.TextColor3 = if isActive then LOOK.OnAccent else LOOK.Muted
	end
	body.Visible = not isHistory
	statusLabel.Visible = hasStatus and not isHistory
	submitButton.Visible = hasSubmit and not isHistory
	history.Visible = isHistory
	-- there's nothing to cancel there
	cancelButton.Text = if isHistory and cancelText == "Cancel" then "Close" else cancelText
	cancelButton.Position = if isHistory then cancelPlace + UDim2.new(freed, UDim.new()) else cancelPlace
	showState()
	if isHistory then
		listOpen = false
		refreshList()
		task.spawn(loadHistory)
	else
		putBack()
	end
end

for index, tab in { { Id = "New", Text = "New ticket" }, { Id = "History", Text = "Your tickets" } } do
	local tabButton = newButton({
		Name = tab.Id,
		AutoButtonColor = false,
		BackgroundColor3 = LOOK.Accent,
		LayoutOrder = index,
		Size = UDim2.fromScale(0, 1),
		Text = tab.Text,
		Parent = segmented,
	})
	addCorner(tabButton, UDim.new(0, 6))
	addPadding(tabButton, 0, 14)
	tabButton.Activated:Connect(function()
		if view ~= tab.Id then
			showView(tab.Id)
		end
	end)
	tabButtons[tab.Id] = tabButton
end
showView(view)

local function isHistoryShown(): boolean
	return gui.Enabled and view == "History"
end

----------------------------------------------------------------
-- opening / closing
----------------------------------------------------------------
local visibilityToken = 0

local function onOpened()
	visibilityToken += 1
	backdrop.BackgroundTransparency = 1
	scale.Scale = 0.94
	TweenService:Create(backdrop, OPEN, { BackgroundTransparency = backdropTransparency }):Play()
	TweenService:Create(scale, OPEN, { Scale = 1 }):Play()
	if isFormEmpty() then
		problem = nil -- they gave that ticket up
	end
	if sent and not sent.IsWaiting and os.clock() >= cooldownEndsAt then
		sent = nil
	end
	showState()
	putBack()
	task.spawn(fetchSettings)
	if isHistoryShown() then
		task.spawn(loadHistory)
	end
end

local function close()
	if not gui.Enabled then
		return
	end
	visibilityToken += 1
	local token = visibilityToken
	listOpen = false
	refreshList()
	TweenService:Create(backdrop, CLOSE, { BackgroundTransparency = 1 }):Play()
	TweenService:Create(scale, CLOSE, { Scale = 0.96 }):Play()
	task.delay(CLOSE.Time, function()
		if token == visibilityToken then
			gui.Enabled = false
			cscEvent:FireServer("CLOSEHELPTICKET")
		end
	end)
end

----------------------------------------------------------------
-- wiring
----------------------------------------------------------------
for _, entry in fields do
	entry.Input.Focused:Connect(function()
		paintField(entry)
	end)
	entry.Input.FocusLost:Connect(function()
		paintField(entry)
	end)
	entry.Input:GetPropertyChangedSignal("Text"):Connect(function()
		local text = entry.Input.Text
		local limited = truncate(text, entry.Limit)
		if limited ~= text then
			entry.Input.Text = limited
			return
		end
		if entry.HasError and trim(text) ~= "" then
			setError(entry, nil)
		end
	end)
end

target.Input.Focused:Connect(function()
	listOpen = not isSending()
	refreshList()
end)
target.Input.FocusLost:Connect(function(enterPressed)
	if enterPressed then
		reason.Input:CaptureFocus()
	end
	-- a moment's delay so tapping a player in the list still registers
	task.delay(0.3, function()
		if not target.Input:IsFocused() then
			listOpen = false
			refreshList()
		end
	end)
end)
target.Input:GetPropertyChangedSignal("Text"):Connect(refreshList)
evidence.Input.FocusLost:Connect(function(enterPressed)
	if enterPressed then
		notes.Input:CaptureFocus()
	end
end)

for _, member in Players:GetPlayers() do
	addRow(member)
end
Players.PlayerAdded:Connect(addRow)
Players.PlayerRemoving:Connect(removeRow)

submitButton.Activated:Connect(submit)
closeButton.Activated:Connect(close)
cancelButton.Activated:Connect(close)
backdrop.Activated:Connect(close)

local isRetryLocked = false
historyRetry.Activated:Connect(function()
	if isRetryLocked then
		return
	end
	-- short lock so repeated taps don't eat into the remote rate limit
	isRetryLocked = true
	historyRetry.TextTransparency = 0.5
	task.delay(2, function()
		isRetryLocked = false
		historyRetry.TextTransparency = 0
	end)
	loadHistory()
end)

-- changes right after each other are loaded once
local isReloadWaiting = false
local function reloadHistory()
	if isReloadWaiting or not isHistoryShown() then
		return
	end
	isReloadWaiting = true
	task.delay(0.5, function()
		isReloadWaiting = false
		if isHistoryShown() then
			loadHistory()
		end
	end)
end

cscEvent.OnClientEvent:Connect(function(action: any, title: any, message: any, isAnswer: any)
	local kind = string.lower(tostring(action))
	if kind == "helpticketupdate" then
		onSaved()
		reloadHistory()
	elseif kind == "notification" and title == "HELP TICKET" and type(message) == "string" and not isAnswer then
		onRefused(message)
	end
end)

gui:GetPropertyChangedSignal("Enabled"):Connect(function()
	if gui.Enabled then
		onOpened()
	end
end)

refreshList()
if gui.Enabled then
	onOpened()
else
	task.spawn(fetchSettings)
end
