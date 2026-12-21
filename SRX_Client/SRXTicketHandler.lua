--[[
	SRX Admin System | SRXTicketHandler
	Runs the help ticket dialog (SRX_HelpTicket). The server clones the ScreenGui into PlayerGui and enables it
	(CSC_Event "GIVEHELPTICKETUI"); closing it disables it here and tells the server ("CLOSEHELPTICKET").
	Submitting fires CSC_Event "SUBMITHELPTICKET" (target, reason, evidence, notes).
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
local DEFAULT_COOLDOWN = 5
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
local body = main:WaitForChild("Body")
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
}

local function field(name: string, limit: number): Field
	local frame = body:WaitForChild(name)
	local box = frame:WaitForChild("Field")
	local outline = box:FindFirstChild("Outline")
	local errorLabel = frame:FindFirstChild("Error")
	local stroke = if outline and outline:IsA("UIStroke") then outline else nil
	return {
		Frame = frame,
		Input = box:WaitForChild("Input") :: TextBox,
		Outline = stroke,
		Error = if errorLabel and errorLabel:IsA("TextLabel") then errorLabel else nil,
		Limit = limit,
		HasError = false,
		RestColour = if stroke then stroke.Color else Color3.new(1, 1, 1),
		RestTransparency = if stroke then stroke.Transparency else 0.86,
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
-- submitting
----------------------------------------------------------------
local cooldownEndsAt = 0
local cooldownToken = 0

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

local function startCooldown()
	local seconds = cooldownSeconds or DEFAULT_COOLDOWN
	if seconds <= 0 then
		return
	end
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
		end
	end)
end

local function clearInputs()
	for _, entry in fields do
		entry.Input.Text = ""
		setError(entry, nil)
	end
end

local function submit()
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

	cscEvent:FireServer(
		"SUBMITHELPTICKET",
		truncate(targetText, target.Limit),
		truncate(reasonText, reason.Limit),
		truncate(trim(evidence.Input.Text), evidence.Limit),
		truncate(trim(notes.Input.Text), notes.Limit)
	)
	clearInputs()
	setStatus("Ticket sent. The staff team will review it.", COLOURS.Success)
	startCooldown()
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
	setStatus(DEFAULT_STATUS)
	task.spawn(fetchSettings)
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
	listOpen = true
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
