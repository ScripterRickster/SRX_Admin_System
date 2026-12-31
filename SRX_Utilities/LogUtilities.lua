--[[
	The admin system's log. Messages still go to the output like before; entries also wait here for the web panel's Logs
	page, which WebUtilities sends them to. WebSettings.Logs turns each category on or off (all are on by default).

	Categories:
	- system: the admin system's info, warnings and errors, and script errors in SRX's scripts (only the experience's
	  owner sees these on the web panel)
	- moderation: commands staff run, infractions deleted in the panel and automatic kicks for spam
	- helptickets: help tickets and help requests
	- joins: players joining and leaving
	- chat: chat messages, filtered by Roblox before they leave the game
	- security: players caught by the anti-exploit
]]

local HttpService = game:GetService("HttpService")
local TextService = game:GetService("TextService")
local ScriptContext = game:GetService("ScriptContext")
local Players = game:GetService("Players")

local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))

local module = {}

----------------------------------------------------------------

local SETTING_NAMES = {system = "System", moderation = "Moderation", helptickets = "HelpTickets", joins = "Joins", chat = "Chat", security = "Security"}
-- the most entries a server keeps a minute for each category, so a busy or broken server can't flood the web panel
local PER_MINUTE = {system = 30, moderation = 120, helptickets = 30, joins = 240, chat = 240, security = 60}
-- entries kept while the web panel can't take them; past this, some are dropped (see trimWaiting)
local MAX_WAITING = 300
-- when too many wait, these go first, so a chatty server doesn't push out errors and moderation history
local LOW_PRIORITY = {chat = true, joins = true}
-- the same system message again within this many seconds only adds to the count of the first one
local REPEAT_WINDOW = 60
-- what the web panel keeps of each field: longer text is cut here, so requests stay small
local MAX_MESSAGE,MAX_VALUE,MAX_DETAIL,MAX_KEYS = 1000,300,2000,12

local waiting = {} -- entries the web panel hasn't taken yet, oldest first
local sizes = setmetatable({},{__mode = "k"}) -- [entry] = rough size in bytes, to keep requests under the web panel's limit
local uploading = true -- until WebUtilities says the web panel isn't used by this server
local minuteStartedAt = os.clock()
local usedThisMinute = {} -- [category] = entries kept this minute
local droppedThisMinute = {} -- [category] = entries left out this minute
local repeats = {} -- [level|source|message] = {Entry, At, Extra}: Extra counts repeats after the entry was sent

----------------------------------------------------------------

local function debugEnabled():boolean
	local general = SETTINGS.GeneralSettings
	return SETTINGS.EnableDebugComments == true or (typeof(general) == "table" and general.EnableDebugComments == true)
end

local function categoryEnabled(category:string):boolean
	if not uploading then return false end
	local web = SETTINGS.WebSettings
	if typeof(web) ~= "table" or web.Enabled ~= true then return false end
	-- every category is on by default, including in settings from before the Logs page
	local logs = web.Logs
	if typeof(logs) ~= "table" then return true end
	return logs[SETTING_NAMES[category]] ~= false
end

-- cuts text to maxLength bytes without splitting a character
local function truncate(text:string,maxLength:number):string
	if #text <= maxLength then return text end
	local cut = maxLength
	while cut > 0 do
		local nextByte = string.byte(text,cut + 1)
		if nextByte == nil or bit32.band(nextByte,0xC0) ~= 0x80 then break end
		cut -= 1
	end
	return string.sub(text,1,cut)
end

-- {userId, username} from a Player, a user id, a username or a {userId, username}-like table
local function person(value:any)
	local userId,username = nil,nil
	if typeof(value) == "Instance" and value:IsA("Player") then
		userId,username = value.UserId,value.Name
	elseif typeof(value) == "table" then
		userId = tonumber(value.userId or value.UserId)
		username = value.username or value.Username or value.Name
	elseif typeof(value) == "number" then
		userId = value
	elseif typeof(value) == "string" and value ~= "" then
		if string.match(value,"^%d+$") then
			userId = tonumber(value)
		else
			username = value
		end
	end
	if userId ~= nil and (userId ~= userId or userId <= 0 or userId % 1 ~= 0) then
		userId = nil
	end
	if username == nil and userId ~= nil then
		local inServer = Players:GetPlayerByUserId(userId)
		username = inServer and inServer.Name or nil
	end
	if typeof(username) ~= "string" or username == "" then
		username = nil
	end
	if userId == nil and username == nil then return nil end
	return {userId = userId, username = username and truncate(username,32)}
end

local function nameOf(who):string
	if who == nil then return "someone" end
	return who.username or ("user " .. tostring(who.userId))
end

-- at most MAX_KEYS fields of text (cut to maxValue), numbers and booleans; players become "Name (user id)"
local function cleanMap(map:any,maxValue:number)
	if typeof(map) ~= "table" then return nil end
	local result,count = {},0
	for key,value in pairs(map) do
		if count >= MAX_KEYS then break end
		local kind = typeof(value)
		if kind == "Instance" and value:IsA("Player") then
			value,kind = value.Name .. " (" .. value.UserId .. ")","string"
		end
		if kind == "string" then
			result[truncate(tostring(key),32)] = truncate(value,maxValue)
		elseif (kind == "number" and value == value and value ~= math.huge and value ~= -math.huge) or kind == "boolean" then
			result[truncate(tostring(key),32)] = value
		else
			continue
		end
		count += 1
	end
	return if count > 0 then result else nil
end

local function roughSize(entry):number
	local size = 200 + #entry.message
	for _,map in {entry.args,entry.details} do
		for _,value in pairs(map or {}) do
			size += if typeof(value) == "string" then #value + 40 else 40
		end
	end
	return size
end

-- player-written text the way other players would see it; nil if Roblox couldn't filter it
local function filterForBroadcast(text:any,userId:number):string?
	if typeof(text) ~= "string" then return nil end
	text = truncate(text,MAX_MESSAGE)
	if text == "" then return "" end
	local ok,result = pcall(function()
		return TextService:FilterStringAsync(text,userId,Enum.TextFilterContext.PublicChat):GetNonChatStringForBroadcastAsync()
	end)
	return if ok and typeof(result) == "string" then result else nil
end

----------------------------------------------------------------

local keep

-- drops the oldest chat or join entries while too many wait (the oldest of any kind when there are none)
local function trimWaiting()
	while #waiting > MAX_WAITING do
		local index = 1
		for i,entry in ipairs(waiting) do
			if LOW_PRIORITY[entry.category] then
				index = i
				break
			end
		end
		table.remove(waiting,index)
	end
end

-- the per-minute counts start again every minute; what was left out is reported as a system warning
local function rollMinute()
	if os.clock() - minuteStartedAt < 60 then return end
	minuteStartedAt = os.clock()
	local dropped = droppedThisMinute
	usedThisMinute,droppedThisMinute = {},{}
	for category,count in pairs(dropped) do
		keep({
			category = "system";
			level = "warning";
			source = "Logs";
			message = "Left out " .. count .. " " .. category .. " log entr" .. (if count == 1 then "y" else "ies") .. ": this server logged more than " .. PER_MINUTE[category] .. " in a minute.";
		})
	end
end

-- takes one of this minute's entries for `category`, or counts it as left out
local function reserve(category:string):boolean
	if not categoryEnabled(category) then return false end
	rollMinute()
	local used = usedThisMinute[category] or 0
	if used >= PER_MINUTE[category] then
		droppedThisMinute[category] = (droppedThisMinute[category] or 0) + 1
		return false
	end
	usedThisMinute[category] = used + 1
	return true
end

-- adds an entry for the web panel; `reserved` when reserve() already counted it
keep = function(entry,reserved:boolean?):boolean
	if reserved ~= true then
		if entry.category == "system" and entry.source == "Logs" then
			-- reports about left-out entries don't count against the limits themselves
			if not categoryEnabled("system") then return false end
		elseif not reserve(entry.category) then
			return false
		end
	end
	entry.id = HttpService:GenerateGUID(false)
	entry.at = entry.at or DateTime.now().UnixTimestampMillis
	entry.count = entry.count or 1
	sizes[entry] = roughSize(entry)
	table.insert(waiting,entry)
	trimWaiting()
	return true
end

-- sends the repeats counted after a message's entry went out as one more entry
local function flushRepeats(key:string)
	local record = repeats[key]
	repeats[key] = nil
	if record and record.Extra > 0 then
		local first = record.Entry
		keep({
			category = "system";
			level = first.level;
			source = first.source;
			message = first.message;
			count = record.Extra;
			details = first.details;
		})
	end
end

local function printLine(level:string,source:string,message:string)
	local prefix = if source == "WebPanel" then "SRX WEB | " else "SRX ADMIN SYSTEM | "
	if level == "info" then
		print(prefix .. message)
	else
		warn(prefix .. message)
	end
end

-- options.Print: "always" (default), "debug" (only with EnableDebugComments) or "never"; options.Details: extra fields
local function system(level:string,source:string,message:any,options)
	message = tostring(message)
	options = if typeof(options) == "table" then options else {}
	local printMode = options.Print or "always"
	if printMode == "always" or (printMode == "debug" and debugEnabled()) then
		printLine(level,source,message)
	end
	if not categoryEnabled("system") then return end

	local key = level .. "|" .. source .. "|" .. message
	local record = repeats[key]
	if record and os.clock() - record.At < REPEAT_WINDOW then
		if table.find(waiting,record.Entry) then
			record.Entry.count += 1
		else
			record.Extra += 1
		end
		return
	end
	flushRepeats(key)

	local entry = {
		category = "system";
		level = level;
		source = source;
		message = truncate(message,MAX_MESSAGE);
		details = cleanMap(options.Details,MAX_DETAIL);
	}
	if keep(entry) then
		repeats[key] = {Entry = entry, At = os.clock(), Extra = 0}
	end
end

-- repeat windows close and the minute rolls over even when nothing else is logged
task.spawn(function()
	while true do
		task.wait(10)
		local now = os.clock()
		for key,record in pairs(repeats) do
			if now - record.At >= REPEAT_WINDOW then
				flushRepeats(key)
			end
		end
		rollMinute()
	end
end)

-- script errors in SRX's own scripts (Roblox has already printed them)
local function isSrxScript(instance:Instance):boolean
	for _,root in {_G.SRX_ADMINSYS,_G.SRX_COMMANDS,_G.SRX_UTILITIES} do
		if typeof(root) == "Instance" and (instance == root or instance:IsDescendantOf(root)) then
			return true
		end
	end
	return false
end

local reportingError = false
ScriptContext.Error:Connect(function(message,stackTrace,scriptInstance)
	if reportingError or typeof(scriptInstance) ~= "Instance" or not isSrxScript(scriptInstance) then return end
	reportingError = true
	pcall(system,"error","Script",message,{
		Print = "never";
		Details = {script = scriptInstance:GetFullName(), stack = stackTrace};
	})
	reportingError = false
end)

----------------------------------------------------------------
-- others hear about what's logged, whether the web panel gets it or not: "Security"(info) and "HelpRequest"(plr)
local listeners = {}

module.AddListener = function(eventName:string,callback:(...any) -> ())
	listeners[eventName] = listeners[eventName] or {}
	table.insert(listeners[eventName],callback)
end

local function notifyListeners(eventName:string,...)
	for _,callback in ipairs(listeners[eventName] or {}) do
		task.spawn(callback,...)
	end
end

----------------------------------------------------------------
-- system messages

module.Info = function(source:string,message:any,options:any?)
	system("info",source,message,options)
end

module.Warn = function(source:string,message:any,options:any?)
	system("warning",source,message,options)
end

module.Error = function(source:string,message:any,options:any?)
	system("error",source,message,options)
end

----------------------------------------------------------------
-- moderation, security, help, joins and chat

-- info: {Kind, Actor, Target, Command, Args, Ok, Error, Source, Message, Details}
module.Moderation = function(info)
	if typeof(info) ~= "table" or info.Message == nil then return end
	keep({
		category = "moderation";
		kind = info.Kind;
		level = if info.Ok == false then "warning" else "info";
		source = info.Source;
		message = truncate(tostring(info.Message),MAX_MESSAGE);
		actor = person(info.Actor);
		target = person(info.Target);
		command = if info.Command ~= nil then truncate(tostring(info.Command),64) else nil;
		args = cleanMap(info.Args,MAX_VALUE);
		ok = if typeof(info.Ok) == "boolean" then info.Ok else nil;
		error = if info.Error ~= nil then truncate(tostring(info.Error),200) else nil;
		details = cleanMap(info.Details,MAX_DETAIL);
	})
end

-- info: {Kind, Actor, Message, Count, Details}
module.Security = function(info)
	notifyListeners("Security",info)
	keep({
		category = "security";
		kind = info.Kind;
		level = "warning";
		actor = person(info.Actor);
		message = truncate(tostring(info.Message),MAX_MESSAGE);
		count = info.Count;
		details = cleanMap(info.Details,MAX_DETAIL);
	})
end

-- kept as typed in command arguments: short numbers, like durations and ranks (longer ones could be phone numbers)
local function isShortNumber(text:string):boolean
	return #text <= 6 and string.match(text,"^%-?%d+%.?%d*$") ~= nil
end

-- a command a staff member ran. params: its parameters as Execute got them; result: what Execute returned (true, false
-- or an error message); target: who it was run on (a Player, {UserId, Name}, or {Name} with only what was typed);
-- everyone: {Players, Worked} when it ran on "all"; keepAsTyped: [name] = true for the player parameters that name a
-- real player (or "all"). The rest of what was typed is filtered like chat before it leaves the game, apart from short
-- numbers.
module.Command = function(plr:Player,commandName:string,params:any,result:any,fromPanel:boolean?,target:any?,everyone:any?,keepAsTyped:any?)
	if typeof(plr) ~= "Instance" or not reserve("moderation") then return end
	local at = DateTime.now().UnixTimestampMillis
	local actor = person(plr)
	local userId = plr.UserId
	keepAsTyped = if typeof(keepAsTyped) == "table" then keepAsTyped else {}

	local raw,players = {},{}
	for name,value in pairs(if typeof(params) == "table" then params else {}) do
		if name ~= "EXECUTOR" then
			raw[name] = value
			players[name] = typeof(value) == "Instance"
		end
	end
	local args = cleanMap(raw,MAX_VALUE)
	local who = if everyone == nil then person(target) else nil

	local ok = result == true
	local problem = if typeof(result) == "string" and result ~= "" then result else nil
	local details = nil
	if typeof(everyone) == "table" then
		ok = (tonumber(everyone.Worked) or 0) > 0
		details = {players = everyone.Players, worked = everyone.Worked}
	end

	task.spawn(function()
		local unfiltered = "(couldn't be filtered)"
		for name,value in pairs(args or {}) do
			if typeof(value) == "string" and not players[name] and not keepAsTyped[name] and not isShortNumber(value) then
				args[name] = truncate(filterForBroadcast(value,userId) or unfiltered,MAX_VALUE)
			end
		end
		-- a target that isn't a real player is only what was typed
		if who and who.userId == nil and who.username then
			who.username = truncate(filterForBroadcast(who.username,userId) or unfiltered,32)
		end

		local message
		if details then
			message = plr.Name .. " ran " .. commandName .. " on everyone (" .. tostring(details.worked) .. " of " .. tostring(details.players) .. " worked)"
		elseif who then
			message = if ok then plr.Name .. " ran " .. commandName .. " on " .. nameOf(who) else plr.Name .. "'s " .. commandName .. " on " .. nameOf(who) .. " didn't work"
		else
			message = if ok then plr.Name .. " ran " .. commandName else plr.Name .. "'s " .. commandName .. " didn't work"
		end
		if problem and not ok then
			message ..= ": " .. problem
		end

		keep({
			category = "moderation";
			kind = "command";
			at = at;
			level = if ok then "info" else "warning";
			source = if fromPanel then "panel" else "chat";
			message = truncate(message,MAX_MESSAGE);
			actor = actor;
			target = who;
			command = truncate(tostring(commandName),64);
			args = args;
			ok = ok;
			error = if ok or problem == nil then nil else truncate(problem,200);
			details = details;
		},true)
	end)
end

module.Join = function(plr:Player,joins:number?)
	if typeof(plr) ~= "Instance" then return end
	local visits = tonumber(joins)
	keep({
		category = "joins";
		kind = "join";
		actor = person(plr);
		message = plr.Name .. " joined" .. (if visits and visits > 0 then " (visit " .. visits .. ")" else "");
		details = cleanMap({joins = visits},MAX_DETAIL);
	})
end

module.Leave = function(plr:Player,seconds:number?)
	if typeof(plr) ~= "Instance" then return end
	seconds = math.max(0,math.floor(tonumber(seconds) or 0))
	local minutes = math.floor(seconds / 60)
	local duration = if minutes >= 60 then math.floor(minutes / 60) .. "h " .. minutes % 60 .. "m" elseif minutes > 0 then minutes .. "m" else seconds .. "s"
	keep({
		category = "joins";
		kind = "leave";
		actor = person(plr);
		message = plr.Name .. " left after " .. duration;
		details = {playTime = seconds};
	})
end

module.Chat = function(plr:Player,text:any)
	if typeof(plr) ~= "Instance" or typeof(text) ~= "string" or text == "" or not reserve("chat") then return end
	local at = DateTime.now().UnixTimestampMillis
	local actor = person(plr)
	local userId = plr.UserId
	task.spawn(function()
		keep({
			category = "chat";
			kind = "message";
			at = at;
			actor = actor;
			message = filterForBroadcast(text,userId) or "(this message couldn't be filtered)";
		},true)
	end)
end

-- a help ticket (a player's report); the player-written parts are filtered before they leave the game
module.HelpTicket = function(plr:Player,targetName:string,targetUserId:number?,reason:any,evidence:any,notes:any)
	if typeof(plr) ~= "Instance" or not reserve("helptickets") then return end
	local at = DateTime.now().UnixTimestampMillis
	local actor = person(plr)
	local target = person({userId = targetUserId, username = targetName})
	local userId = plr.UserId
	task.spawn(function()
		local unfiltered = "(couldn't be filtered)"
		keep({
			category = "helptickets";
			kind = "ticket";
			at = at;
			actor = actor;
			target = target;
			message = actor.username .. " reported " .. nameOf(target);
			details = cleanMap({
				reason = filterForBroadcast(reason,userId) or unfiltered;
				evidence = filterForBroadcast(evidence,userId) or unfiltered;
				notes = filterForBroadcast(notes,userId) or unfiltered;
			},MAX_DETAIL);
		},true)
	end)
end

-- what staff did with a help ticket. op: "answered" or "closed"
module.HelpTicketHandled = function(op:string,staff:Player,ticket)
	keep({
		category = "helptickets";
		kind = "ticket-" .. op;
		actor = person(staff);
		target = person({userId = ticket.UserId, username = ticket.Username});
		message = staff.Name .. " " .. op .. " " .. tostring(ticket.Username) .. "'s help ticket about " .. tostring(ticket.TargetName);
	})
end

module.HelpRequest = function(plr:Player)
	if typeof(plr) ~= "Instance" then return end
	notifyListeners("HelpRequest",plr)
	keep({category = "helptickets"; kind = "request"; actor = person(plr); message = plr.Name .. " asked for help"})
end

module.HelpRequestHandled = function(staff:Player,plr:Player)
	if typeof(staff) ~= "Instance" or typeof(plr) ~= "Instance" then return end
	keep({
		category = "helptickets";
		kind = "request-handled";
		actor = person(staff);
		target = person(plr);
		message = staff.Name .. " took " .. plr.Name .. "'s help request";
	})
end

----------------------------------------------------------------
-- for WebUtilities

-- up to `count` waiting entries, oldest first, adding up to about `maxBytes`
module.TakeEntries = function(count:number,maxBytes:number)
	local batch,bytes = {},0
	while #waiting > 0 and #batch < count do
		local size = sizes[waiting[1]] or 200
		if #batch > 0 and bytes + size > maxBytes then break end
		bytes += size
		table.insert(batch,table.remove(waiting,1))
	end
	return batch
end

-- puts entries the web panel didn't take back in front, to be sent again
module.ReturnEntries = function(entries)
	for i = #entries,1,-1 do
		table.insert(waiting,1,entries[i])
	end
	trimWaiting()
end

module.HasWaiting = function():boolean
	return #waiting > 0
end

-- off when this server doesn't use the web panel: nothing is kept any more
module.SetUploading = function(enabled:boolean)
	uploading = enabled == true
	if not uploading then
		table.clear(waiting)
		table.clear(repeats)
	end
end

return module
