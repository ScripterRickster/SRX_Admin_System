--[[
	SRX WEB CONNECTIVITY

	Connects this experience to the SRX web panel (https://sr-studios.onrender.com/srx by default):
	- heartbeats tell the panel which servers are live, which staff are online and which theme each staff member uses
	- new and removed infractions, notes about players and help tickets are mirrored to the panel
	- bans, unbans, kicks, warnings, announcements, lookups, notes, ticket answers and so on queued on the panel are carried
	  out here (Roblox filters everything typed there before players see it)
	- request spam detected by the remote rate limiter is reported to the panel
	- staff alerts go to the Discord channel connected on the panel (see AlertUtilities)

	Everything is off until WebSettings.Enabled is true and a connection key is set (see SRXAdminSettings).
]]

local module = {}
----------------------------------------------------------------
repeat task.wait() until _G.SRX_ADMINSYS ~= nil
local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))
repeat task.wait() until _G.SRX_COMMANDS ~= nil
local COMMANDS = _G.SRX_COMMANDS
repeat task.wait() until _G.SRX_UTILITIES ~= nil
local UTILITIES = _G.SRX_UTILITIES
repeat task.wait() until _G.SRX_EVENTS ~= nil
local EVENTS = _G.SRX_EVENTS
----------------------------------------------------------------
local playerUtil = require(UTILITIES.PlayerUtilities)
local serverUtil = require(UTILITIES.ServerUtilities)
local logUtil = require(UTILITIES.LogUtilities)
local webhookUtil = require(UTILITIES.WebhookUtilities)
local crossServer = require(UTILITIES.CrossServerUtilities)
local ticketUtil = require(UTILITIES.TicketUtilities)
local noteUtil = require(UTILITIES.NoteUtilities)
----------------------------------------------------------------
local HttpService = game:GetService("HttpService")
local MessagingService = game:GetService("MessagingService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
----------------------------------------------------------------
local CSC_Event = EVENTS:WaitForChild("CSC_Event")
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")
----------------------------------------------------------------

local PROTOCOL_VERSION = 1
-- web panels from before SRX 3.3 pick their look by the in-game panel's version, which is always V3 now
local PANEL_VERSION = "v3"
local DEFAULT_BASE_URL = "https://sr-studios.onrender.com"
local BROADCAST_TOPIC = "SRX_WEB_ACTIONS"
local GLOBAL_ANNOUNCEMENT_TOPIC = "SRX_GLOBALANNOUNCEMENTS"

-- HttpService allows 500 requests a minute per server; the web panel never needs more than a fraction of that
local REQUEST_BUDGET = 90
local REQUEST_BUDGET_WINDOW = 60

local MAX_QUEUED_EVENTS = 200
local MAX_EVENTS_PER_REQUEST = 50
local MAX_INCIDENTS_PER_REQUEST = 25
-- the web panel takes up to 100 log entries per request, in a body of at most 256 kb
local MAX_LOGS_PER_REQUEST = 100
local MAX_LOG_BYTES = 180000
local MAX_LOG_BODY = 250000
-- the web panel takes up to 200 staff and 1000 removals per request
local MAX_STAFF_PER_REQUEST = 100
local MAX_REMOVED_PER_REQUEST = 500
-- how much is kept of the text typed on the web panel. A ban's reason can be up to 400 characters on Roblox, and
-- announcements go to the other servers in messages of up to 1 kB
local MAX_REASON_BYTES = 400
local MAX_ANNOUNCEMENT_BYTES = 800
local MAX_STAFF_TEXT_BYTES = 2000 -- of notes and ticket answers, which are 500 characters at most
-- the web panel takes up to 20 tickets and 10 alerts per request
local MAX_TICKETS_PER_REQUEST = 20
local MAX_TICKET_BYTES = 150000
local MAX_ALERTS_PER_REQUEST = 10
local ALERTS_KEPT_FOR = 600 -- seconds an alert that couldn't be sent yet is still worth sending
local MAX_LOOKUP_NOTE_BYTES = 60000
local MAX_RANK = 1000000 -- the highest rank the web panel knows
-- the web panel lists a server for 3 minutes after its last heartbeat
local CONNECTION_TIMEOUT = 180
-- errors that mean "try again later" rather than "this will never work"
local RETRYABLE_ERRORS = {rate_limited = true, paused = true, budget = true, network_error = true, server_error = true}
-- the web panel's actions this version can run (sent with the config, so the panel only offers these)
local WEB_ACTIONS = {"ban","unban","kick","warn","announce","lookup","deleteInfraction","setRank","command","addNote","deleteNote","answerTicket","closeTicket"}

local jobId = game.JobId ~= "" and game.JobId or "studio"
-- the version of the place this server runs, which tells the web panel whether it's from before an update. Reserved
-- servers don't say: Team Test servers look the same, and those can run a version that was never published
local placeVersion = if RunService:IsStudio() or (game.PrivateServerId ~= "" and game.PrivateServerOwnerId == 0) then nil else game.PlaceVersion

----------------------------------------------------------------

local function getWebSettings()
	local web = SETTINGS.WebSettings
	if typeof(web) ~= "table" then web = {} end
	return web
end

local function getVersion()
	return tostring(_G.SRX_ADMINSYS:GetAttribute("ADMIN_VERSION") or "3.5.0")
end

local function clamp(value,minimum,maximum,default)
	local number = tonumber(value)
	if number == nil then return default end
	return math.clamp(number,minimum,maximum)
end

local function debugWarn(...)
	if SETTINGS.EnableDebugComments or (SETTINGS.GeneralSettings and SETTINGS.GeneralSettings.EnableDebugComments) then
		warn("SRX WEB |",...)
	end
end

----------------------------------------------------------------
-- state

local state = {
	Enabled = false;
	Connected = false;
	LastSync = nil; -- unix time of the last successful heartbeat
	Problem = nil; -- why web connectivity is off, or why it isn't connected when that's known
	BaseUrl = DEFAULT_BASE_URL;
	PanelUrl = DEFAULT_BASE_URL.."/srx";
	Authorization = nil; -- "Bearer <key>" or a Secret from the Secrets Store

	ConnectedUntil = 0; -- os.clock() time at which the web panel takes this server off its list without another heartbeat
	PausedUntil = 0; -- os.clock() time until which no requests are sent (after 429s and server errors)
	Failures = 0;
	UploadsPausedUntil = 0; -- the same, for what's sent when the queues are flushed
	UploadFailures = 0;

	HeartbeatAfter = 60;
	PollAfter = 10;
	ConfigNeeded = true;
	ConfigRetryQueued = false;
	-- whether the web panel takes log entries (its heartbeat answer says so); nil until it has answered
	AcceptsLogs = nil;
	-- the same for notes about players and help tickets, and for alerts, which need a Discord channel connected there
	AcceptsNotes = nil;
	AcceptsTickets = nil;
	AcceptsAlerts = nil;
	Starting = true; -- until it's clear whether this server uses the web panel at all
}

local started = false
local requestTokens,requestTokensUpdated = REQUEST_BUDGET,os.clock()

local queuedInfractionEvents = {}
local queuedStaff = {} -- [userId] = their staff entry, taken when queued so it can still be sent after they leave
local queuedStaffRemovals = {} -- [userId] = true
local queuedIncidents = {}
local queuedNotes = {}
local queuedTickets = {} -- [ticket id] = the ticket as it is now
local queuedAlerts = {} -- {Alert, At = os.clock(), Fallback = function() when it couldn't be sent in time}
-- [actionId] = "running", or { ok, error, result } once done. A re-delivered action is answered again instead of being
-- carried out twice.
local actionOutcomes = {}
local actionOutcomeOrder = {}
local pendingAcks = {} -- [actionId] = true for acknowledgements that couldn't be sent yet

local heartbeatInFlight,pollInFlight,flushInFlight = false,false,false
local nextHeartbeatAt,nextPollAt,nextFlushAt = 0,0,0
-- log entries wait until then when the web panel's log allowance for this experience is used up
local nextLogsAt = 0
local ALERTS_RETRY = 15 -- seconds alerts wait after the web panel turned some away, so everything else gets its turn
local nextAlertsAt = 0
local lastBroadcastStatus = nil

----------------------------------------------------------------
-- helpers

local function canonicalEncode(value)
	-- JSON with sorted keys, so the same config always hashes the same way
	local valueType = typeof(value)
	if valueType == "table" then
		local isArray = #value > 0 or next(value) == nil
		if isArray then
			local parts = {}
			for _,item in ipairs(value) do
				table.insert(parts,canonicalEncode(item))
			end
			return "["..table.concat(parts,",").."]"
		end

		local keys = {}
		for key in pairs(value) do
			table.insert(keys,tostring(key))
		end
		table.sort(keys)

		local parts = {}
		for _,key in ipairs(keys) do
			table.insert(parts,HttpService:JSONEncode(key)..":"..canonicalEncode(value[key]))
		end
		return "{"..table.concat(parts,",").."}"
	elseif valueType == "string" or valueType == "number" or valueType == "boolean" then
		return HttpService:JSONEncode(value)
	end
	return "null"
end

local function hashString(text:string):string
	-- FNV-1a (32 bit) + length; only used to notice config changes. The prime 16777619 is 2^24 + 403, which keeps the
	-- multiplication exact in a double
	local hash = 2166136261
	for i = 1,string.len(text) do
		hash = bit32.bxor(hash,string.byte(text,i))
		hash = (bit32.lshift(hash,24) + hash * 403) % 4294967296
	end
	return string.format("%08x%x",hash,string.len(text))
end

local function extractAssetId(value):string
	if value == nil then return "" end
	local text = tostring(value)
	return text:match("rbxassetid://(%d+)") or text:match("[?&]id=(%d+)") or text:match("^(%d+)$") or ""
end

local function colourToHex(colour):string?
	if typeof(colour) == "Color3" then
		return "#"..colour:ToHex()
	end
	return nil
end

-- text typed on the web panel the way players may see it, or nil when it couldn't be filtered
local function filterText(text:any,fromUserId:number,maxBytes:number?):string?
	if typeof(text) ~= "string" then return nil end
	if text == "" then return "" end

	local filtered,problem = serverUtil.FilterText(text,fromUserId,maxBytes or MAX_REASON_BYTES)
	if filtered == nil then
		logUtil.Warn("WebPanel","Roblox couldn't filter text from the web panel: "..tostring(problem),{Print = "debug"})
	end
	return filtered
end

-- what players see, for the web panel, when it isn't what was typed there. Roblox shows its own filtered copy of the
-- reason for bans the web panel already applied through Open Cloud.
local function shownInstead(typed:any,shown:string,appliedViaCloud:any?):string?
	return if shown ~= typed and appliedViaCloud ~= true then shown else nil
end

local function toWireInfraction(record,fallbackId)
	if typeof(record) ~= "table" then return nil end
	return {
		id = tostring(record.InfractionID or fallbackId);
		type = string.sub(tostring(record.InfractionType or "Unknown"),1,32);
		reason = string.sub(tostring(record.Reason or ""),1,1000);
		duration = string.sub(tostring(record.Duration or ""),1,64);
		staffId = tonumber(record.StaffMemberID);
		time = tonumber(record.InfractionTime) or os.time();
		deletable = record.CanDelete == true;
		source = "game";
	}
end

-- the settings the web panel offers staff preset reasons, notes, help tickets and alerts by
local function staffToolsConfig()
	local presets = {}
	for _,preset in ipairs(serverUtil.GetPresetReasons()) do
		table.insert(presets,{name = preset.Name, reason = preset.Reason, days = preset.Days, commands = preset.Commands})
	end
	local webhooks = SETTINGS.WebhookSettings
	local alerts = if typeof(webhooks) == "table" then webhooks.STAFF_ALERTS else nil
	return {
		presetReasons = presets;
		notes = {
			enabled = noteUtil.IsEnabled();
			minRank = clamp(noteUtil.MinRank(),-MAX_RANK,MAX_RANK,0);
			deleteRank = clamp(noteUtil.DeleteRank(),-MAX_RANK,MAX_RANK,MAX_RANK);
		};
		tickets = {enabled = ticketUtil.IsEnabled(), minRank = clamp(ticketUtil.MinRank(),-MAX_RANK,MAX_RANK,1)};
		alerts = {enabled = typeof(alerts) == "table" and alerts.Enabled == true};
	}
end

local function toWireNote(note)
	return {id = note.Id, text = note.Text, staffId = note.StaffId, time = note.Time, source = note.Source}
end

local function toWireTicket(ticket)
	local answers = {}
	for _,answer in ipairs(ticket.Answers) do
		table.insert(answers,{
			id = answer.Id;
			staffId = answer.StaffId;
			staffName = answer.StaffName;
			text = answer.Text;
			time = answer.At;
			source = answer.Source;
		})
	end
	return {
		id = ticket.Id;
		userId = ticket.UserId;
		username = ticket.Username;
		targetId = ticket.TargetId;
		targetName = ticket.TargetName;
		reason = ticket.Reason;
		evidence = ticket.Evidence;
		notes = ticket.Notes;
		time = ticket.CreatedAt;
		status = ticket.Status;
		answers = answers;
		closedAt = ticket.ClosedAt;
		closedBy = if ticket.ClosedBy then {userId = ticket.ClosedBy.UserId, username = ticket.ClosedBy.Username} else nil;
	}
end

-- the lowest rank that can use the web panel (WebSettings.MinRank, which settings from before SRX 3.3.1 don't have).
-- Anything that isn't a number leaves only the experience's owner.
local function minWebRank():number
	local minRank = getWebSettings().MinRank
	if minRank == nil then return -math.huge end
	return tonumber(minRank) or math.huge
end

-- whether the player can use the web panel. The experience's owner always can; anyone else needs a rank with
-- CanUsePanel, of at least MinRank, that counts outside of this server.
module.CanUse = function(plr:Player):boolean
	local ownerId = tonumber(webhookUtil.getGameOwnerId()) or 0
	if ownerId ~= 0 and plr.UserId == ownerId then return true end
	local rankId = tonumber(plr:GetAttribute("SRX_RANKID")) or -math.huge
	return plr:GetAttribute("SRX_CANUSEPANEL") == true and plr:GetAttribute("SRX_LOCAL_RANK") ~= true and rankId >= minWebRank()
end

local function isPanelPlayer(plr:Player):boolean
	return plr:GetAttribute("SRX_CANUSEPANEL") == true or plr:GetAttribute("SRX_IS_STAFF") == true
end

-- ranks in private servers can come from the server's owner (VIPServerSettings), so they aren't web panel ranks
local function reportsStaff():boolean
	return not (game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0)
end

local function buildStaffEntry(plr:Player)
	return {
		userId = plr.UserId;
		username = plr.Name;
		displayName = plr.DisplayName;
		rankId = tonumber(plr:GetAttribute("SRX_RANKID")) or 0;
		rankName = tostring(plr:GetAttribute("SRX_RANKNAME") or "");
		rankColour = colourToHex(plr:GetAttribute("SRX_RANKCOLOUR"));
		canUsePanel = module.CanUse(plr);
		isStaff = plr:GetAttribute("SRX_IS_STAFF") == true;
		theme = {
			assetId = extractAssetId(plr:GetAttribute("SRX_THEME"));
			transparency = clamp(plr:GetAttribute("SRX_THEME_TRANSPARENCY"),0,1,0);
		};
		uiVersion = PANEL_VERSION;
	}
end

----------------------------------------------------------------
-- experience config sent to the web panel (ranks, binds and command levels decide who can do what there)

local function buildConfig()
	local minRank = minWebRank()
	local ranks = {}
	for rankName,rankInfo in pairs(SETTINGS.Ranks or {}) do
		local rankId = typeof(rankInfo) == "table" and tonumber(rankInfo.RankId) or nil
		if rankId ~= nil then
			table.insert(ranks,{
				id = rankId;
				name = tostring(rankName);
				colour = colourToHex(rankInfo.RankColour);
				canUsePanel = rankInfo.CanUsePanel == true and rankId >= minRank; -- what the web panel goes by to let people in
				isStaff = rankInfo.IsStaffRank == true;
			})
		end
	end
	table.sort(ranks,function(a,b) return a.id < b.id end)

	local rankBinds = SETTINGS.RankBinds or {}

	local users = {}
	for _,bind in ipairs(rankBinds.Users or {}) do
		if typeof(bind) == "table" and bind[1] ~= nil and tonumber(bind[2]) ~= nil then
			table.insert(users,{user = tostring(bind[1]), rank = tonumber(bind[2])})
		end
	end

	-- values of 255 or less are minimum group ranks, anything higher is a role id (same rule as PlayerUtilities)
	local groups = {}
	for groupId,binds in pairs(rankBinds.Groups or {}) do
		if typeof(binds) == "table" then
			for srxRankId,bindValue in pairs(binds) do
				local entry = {groupId = tonumber(groupId), rank = tonumber(srxRankId)}
				local value = tonumber(bindValue)
				if entry.groupId and entry.rank and value then
					if value <= 255 then
						entry.minGroupRank = value
					else
						entry.roleId = value
					end
					table.insert(groups,entry)
				end
			end
		end
	end
	table.sort(groups,function(a,b)
		if a.groupId ~= b.groupId then return a.groupId < b.groupId end
		return a.rank < b.rank
	end)

	local commands = {}
	for _,cmd in ipairs(COMMANDS:GetChildren()) do
		if cmd:IsA("ModuleScript") then
			local succ,info = pcall(require,cmd)
			if succ and typeof(info) == "table" and info.ExecutableCommand ~= false and tonumber(info.ExecutionLevel) ~= nil then
				local entry = {
					name = cmd.Name;
					level = tonumber(info.ExecutionLevel);
					lockToRank = info.LockToRank == true;
					crossServer = serverUtil.IsCrossServerCommand(cmd,info);
				}
				-- the web panel can run cross-server commands, so it gets what they take
				if entry.crossServer then
					entry.description = string.sub(tostring(info.CommandDescription or ""),1,200)
					entry.params = {}
					for _,parameter in ipairs(serverUtil.GetOrderedParameters(info)) do
						if #entry.params >= 12 then break end
						table.insert(entry.params,{
							name = string.sub(tostring(parameter.Name),1,32);
							description = string.sub(tostring(parameter.Info.Description or ""),1,200);
							required = parameter.Info.Required == true;
							user = string.lower(tostring(parameter.Info.Class)) == "user";
							requireLower = parameter.Info.RequireLowerRank == true;
							anyRank = parameter.Info.AnyRank == true;
						})
					end
				end
				table.insert(commands,entry)
			end
		end
	end
	table.sort(commands,function(a,b) return a.name < b.name end)

	local panelSettings = SETTINGS.PanelSettings or {}
	local themeTable = SETTINGS.ClientThemes or panelSettings.ClientThemes or {}
	local themes = {}
	for themeName,themeInfo in pairs(themeTable) do
		if typeof(themeInfo) == "table" then
			table.insert(themes,{
				name = tostring(themeName);
				assetId = extractAssetId(themeInfo.ThemeID);
				transparency = clamp(themeInfo.ThemeTransparency,0,1,0);
			})
		end
	end
	table.sort(themes,function(a,b) return a.name < b.name end)

	local defaultTheme = {assetId = "", transparency = 0}
	local defaultThemeInfo = themeTable[getWebSettings().DefaultTheme]
	if typeof(defaultThemeInfo) == "table" then
		defaultTheme = {
			assetId = extractAssetId(defaultThemeInfo.ThemeID);
			transparency = clamp(defaultThemeInfo.ThemeTransparency,0,1,0);
		}
	end

	local administrative = SETTINGS.AdministrativeSettings or {}
	local banSettings = SETTINGS.BanSettings or {}
	local staffTools = staffToolsConfig()

	return {
		ranks = ranks;
		rankBinds = {
			users = users;
			groups = groups;
			defaultRank = tonumber(rankBinds.DefaultAdminRank) or 0;
		};
		commands = commands;
		manageInfractionRank = tonumber(SETTINGS.ManageInfractionRank or administrative.ManageInfractionRank) or 0;
		themes = themes;
		defaultTheme = defaultTheme;
		defaultPanelVersion = PANEL_VERSION;
		datastoreName = tostring(SETTINGS.DatastoreName or (SETTINGS.DatastoreSettings and SETTINGS.DatastoreSettings.DatastoreName) or "");
		excludeAltsInBans = banSettings.ExcludeAltsInBans == true;
		actions = WEB_ACTIONS;
		saveRanks = playerUtil.SavesRanks();
		presetReasons = staffTools.presetReasons;
		notes = staffTools.notes;
		tickets = staffTools.tickets;
		alerts = staffTools.alerts;
	}
end

local experienceConfig = nil
local experienceConfigHash = nil

----------------------------------------------------------------
-- status (shown on the in-game panels)

module.GetStatus = function()
	return {
		Enabled = state.Enabled;
		Connected = state.Connected;
		Url = state.PanelUrl;
		LastSync = state.LastSync;
		Problem = state.Problem;
	}
end

local function broadcastStatusIfChanged()
	local status = module.GetStatus()
	local signature = tostring(status.Enabled)..tostring(status.Connected)..tostring(status.Problem)
	if signature ~= lastBroadcastStatus then
		lastBroadcastStatus = signature
		for _,plr in ipairs(Players:GetPlayers()) do
			if plr:GetAttribute("SRX_CANUSEPANEL") == true and module.CanUse(plr) then
				PanelCSC_Event:FireClient(plr,"webstatus",status)
			end
		end
	end
end

local function disable(problem:string)
	if not state.Enabled then return end
	state.Enabled = false
	state.Connected = false
	state.Problem = problem
	logUtil.SetUploading(false)
	warn("SRX WEB | web panel connectivity turned off: "..problem)
	broadcastStatusIfChanged()
end

-- the website's owner can turn the web panel off for an experience. The website answers that with how long to wait, so
-- servers find out by themselves when it's back on; nothing is logged for it until then
local function markTurnedOff()
	local owner = if state.BaseUrl == DEFAULT_BASE_URL then "SR Studios" else "The website's owner"
	local problem = owner.." turned the web panel off for this experience."
	if state.Problem ~= problem then
		warn("SRX WEB | "..problem.." It connects again by itself if it's turned back on.")
	end
	state.Problem = problem
	state.Connected = false
	state.AcceptsLogs = nil
	state.AcceptsAlerts = false
	logUtil.SetUploading(false)
	broadcastStatusIfChanged()
end

----------------------------------------------------------------
-- requests

local function takeRequestToken():boolean
	local now = os.clock()
	requestTokens = math.min(REQUEST_BUDGET,requestTokens + (now - requestTokensUpdated) * (REQUEST_BUDGET / REQUEST_BUDGET_WINDOW))
	requestTokensUpdated = now
	if requestTokens >= 1 then
		requestTokens -= 1
		return true
	end
	return false
end

local function pause(seconds:number,isUpload:boolean?)
	local pausedUntil = os.clock() + seconds
	if isUpload then
		state.UploadsPausedUntil = math.max(state.UploadsPausedUntil,pausedUntil)
	else
		state.PausedUntil = math.max(state.PausedUntil,pausedUntil)
	end
end

-- waits longer after every failure in a row, up to 5 minutes
local function backOff(isUpload:boolean?)
	local failures = (if isUpload then state.UploadFailures else state.Failures) + 1
	if isUpload then
		state.UploadFailures = failures
	else
		state.Failures = failures
	end
	pause(math.min(5 * 2 ^ math.min(failures,6),300),isUpload)
end

local function getHeader(headers,name:string)
	if typeof(headers) ~= "table" then return nil end
	for key,value in pairs(headers) do
		if string.lower(tostring(key)) == name then
			return value
		end
	end
	return nil
end

-- returns (decoded body, nil) on success or (nil, error code, decoded body). When the web panel can't take an upload
-- (isUpload), only the other uploads wait: heartbeats and web actions still go through.
local function request(method:string,path:string,body:any?,isUpload:boolean?)
	if not state.Enabled then return nil,"disabled" end
	if os.clock() < state.PausedUntil or (isUpload and os.clock() < state.UploadsPausedUntil) then return nil,"paused" end

	local encodedBody = nil
	if body ~= nil then
		local encoded,json = pcall(function()
			return HttpService:JSONEncode(body)
		end)
		if not encoded then
			debugWarn("could not encode a request to",path,json)
			return nil,"encode_error"
		end
		encodedBody = json
	end

	if not takeRequestToken() then return nil,"budget" end

	local options = {
		Url = state.BaseUrl..path;
		Method = method;
		Headers = {
			["Content-Type"] = "application/json";
			["Authorization"] = state.Authorization;
			["X-SRX-Universe"] = tostring(game.GameId);
			["X-SRX-Place"] = tostring(game.PlaceId);
			["X-SRX-Job"] = jobId;
			["X-SRX-Version"] = getVersion();
		};
		Body = encodedBody;
	}

	local succ,response = pcall(function()
		return HttpService:RequestAsync(options)
	end)

	if not succ then
		local message = tostring(response)
		if string.find(string.lower(message),"http requests are not enabled",1,true) then
			disable("HTTP requests are disabled. Turn on \"Allow HTTP Requests\" in Game Settings > Security.")
			return nil,"http_disabled"
		end
		backOff(isUpload)
		debugWarn("request failed:",method,path,message)
		return nil,"network_error"
	end

	local decoded = nil
	if typeof(response.Body) == "string" and response.Body ~= "" then
		local decodedSucc,value = pcall(function()
			return HttpService:JSONDecode(response.Body)
		end)
		if decodedSucc then decoded = value end
	end

	local status = response.StatusCode
	if status == 429 then
		local retryAfter = tonumber(getHeader(response.Headers,"retry-after")) or (typeof(decoded) == "table" and tonumber(decoded.retryAfter)) or 30
		local code = if typeof(decoded) == "table" then decoded.error else nil
		local turnedOff = code == "turned_off"
		-- the web panel can't save how a note or a ticket answer went while the database for those is down. Only that waits
		-- then: other actions would be given to another server, and done twice, if theirs weren't acknowledged in time.
		if isUpload or code ~= "database_unavailable" then
			pause(math.clamp(retryAfter,1,600),isUpload and not turnedOff)
		end
		if turnedOff then
			markTurnedOff()
		else
			debugWarn("rate limited by the web panel for",retryAfter,"seconds")
		end
		return nil,"rate_limited",decoded
	elseif status == 401 then
		disable("the web panel rejected the connection key. Create a new key on the web panel and update WebSettings.")
		return nil,"unauthorized",decoded
	elseif status >= 500 then
		backOff(isUpload)
		return nil,"server_error",decoded
	elseif status >= 400 then
		local code = typeof(decoded) == "table" and decoded.error or ("http_"..tostring(status))
		return nil,tostring(code),decoded
	end

	if isUpload then
		state.UploadFailures = 0
	else
		state.Failures = 0
	end
	return (typeof(decoded) == "table" and decoded or {}),nil
end

----------------------------------------------------------------
-- heartbeat

local function sendHeartbeat(closing:boolean?)
	if heartbeatInFlight and not closing then return end
	heartbeatInFlight = true

	local playerIds,staff = {},{}
	local reportStaff = reportsStaff()
	for _,plr in ipairs(Players:GetPlayers()) do
		if #playerIds < 200 then
			table.insert(playerIds,plr.UserId)
		end
		if reportStaff and #staff < MAX_STAFF_PER_REQUEST and isPanelPlayer(plr) and plr:GetAttribute("SRX_RANKID") ~= nil then
			table.insert(staff,buildStaffEntry(plr))
		end
	end

	local body = {
		protocol = PROTOCOL_VERSION;
		configHash = experienceConfigHash;
		server = {
			jobId = jobId;
			placeId = game.PlaceId;
			placeVersion = placeVersion;
			privateServer = game.PrivateServerId ~= "";
			playerCount = #Players:GetPlayers();
			maxPlayers = Players.MaxPlayers;
			uptime = serverUtil.GetServerTime();
			version = getVersion();
			panelVersion = PANEL_VERSION;
			closing = closing == true;
		};
		players = playerIds;
		staff = staff;
	}
	if state.ConfigNeeded and not closing then
		body.config = experienceConfig
	end

	local response,err = request("POST","/api/srx/v1/game/heartbeat",body)
	heartbeatInFlight = false

	if response then
		state.Connected = true
		state.ConnectedUntil = os.clock() + CONNECTION_TIMEOUT
		state.Problem = nil
		state.LastSync = os.time()
		state.HeartbeatAfter = clamp(response.heartbeatAfter,30,300,60)
		state.PollAfter = clamp(response.pollAfter,5,120,10)
		if typeof(response.web) == "table" and typeof(response.web.url) == "string" then
			state.PanelUrl = response.web.url
		end

		-- copies of the web panel from before its Logs page don't say they take logs, and aren't sent any
		local acceptsLogs = response.logs == true
		if acceptsLogs ~= state.AcceptsLogs then
			state.AcceptsLogs = acceptsLogs
			logUtil.SetUploading(acceptsLogs)
		end
		-- the same goes for what came with SRX 3.5
		state.AcceptsNotes = response.notes == true
		state.AcceptsTickets = response.tickets == true
		state.AcceptsAlerts = response.alerts == true
		if not state.AcceptsNotes then
			table.clear(queuedNotes)
		end
		if not state.AcceptsTickets then
			table.clear(queuedTickets)
		end

		local sentConfig = body.config ~= nil
		state.ConfigNeeded = response.configNeeded == true
		-- the panel asked for the config: send it right away, but only once per heartbeat so a mismatch can't loop
		if state.ConfigNeeded and not sentConfig and not state.ConfigRetryQueued and not closing then
			state.ConfigRetryQueued = true
			task.delay(1,function()
				state.ConfigRetryQueued = false
				sendHeartbeat(false)
			end)
		end

		if (tonumber(response.pendingActions) or 0) > 0 then
			nextPollAt = 0
		end
	elseif state.Enabled then
		if os.clock() >= state.ConnectedUntil then
			state.Connected = false
		end
		-- the next one doesn't have to wait for its turn when this one just didn't get through
		if err ~= nil and RETRYABLE_ERRORS[err] then
			nextHeartbeatAt = math.min(nextHeartbeatAt,math.max(state.PausedUntil,os.clock() + 10))
		end
	end

	broadcastStatusIfChanged()
end

----------------------------------------------------------------
-- actions queued on the web panel

local function broadcastToServers(data)
	data.origin = jobId
	local succ,err = pcall(function()
		MessagingService:PublishAsync(BROADCAST_TOPIC,HttpService:JSONEncode(data))
	end)
	if not succ then
		debugWarn("could not reach the other servers:",err)
	end
end

local function handleBroadcast(data)
	if typeof(data) ~= "table" then return end
	local target = Players:GetPlayerByUserId(tonumber(data.targetId) or 0)
	if target == nil then return end

	if data.kind == "kick" then
		target:Kick(tostring(data.reason or "You have been kicked."))
	elseif data.kind == "warn" then
		CSC_Event:FireClient(target,"Warn",tonumber(data.actorId),tostring(data.reason or ""))
	end
end

local actionHandlers = {}

-- each handler returns (ok, result or error message)
actionHandlers.ban = function(targetId:number,params,actorId:number)
	local reason = filterText(params.reason,actorId)
	if reason == nil or reason == "" then reason = "No Reason" end
	local privateReason = typeof(params.privateReason) == "string" and crossServer.Clip(params.privateReason,1000) or ""
	local days = tonumber(params.durationDays)
	if days ~= nil and days <= 0 then days = nil end

	if params.appliedViaCloud ~= true then
		local succ,err = playerUtil.BanPlayer(targetId,reason,privateReason,days,params.excludeAlts == true)
		if not succ then
			return false,"ban failed: "..tostring(err)
		end
	end

	local record = playerUtil.RecordPlayerInfraction(targetId,{
		StaffMemberID = actorId;
		InfractionType = "Ban";
		Reason = reason;
		Duration = days and (tostring(days).." Day(s)") or "Permanent";
		InfractionID = params.infractionId;
	})
	return true,{recorded = record ~= nil, shown = shownInstead(params.reason,reason,params.appliedViaCloud)}
end

actionHandlers.unban = function(targetId:number,params,actorId:number)
	local reason = filterText(params.reason,actorId)
	if reason == nil or reason == "" then reason = "N/A" end

	if params.appliedViaCloud ~= true then
		local succ,err = playerUtil.UnbanPlayer(targetId)
		if not succ then
			return false,tostring(err)
		end
	end

	local record = playerUtil.RecordPlayerInfraction(targetId,{
		StaffMemberID = actorId;
		InfractionType = "Unban";
		Reason = reason;
		Duration = "Not Applicable";
		InfractionID = params.infractionId;
	})
	return true,{recorded = record ~= nil, shown = shownInstead(params.reason,reason)}
end

actionHandlers.kick = function(targetId:number,params,actorId:number)
	local reason = filterText(params.reason,actorId)
	if reason == nil or reason == "" then reason = "N/A" end

	local record = playerUtil.RecordPlayerInfraction(targetId,{
		StaffMemberID = actorId;
		InfractionType = "Kick";
		Reason = reason;
		Duration = "Not Applicable";
		InfractionID = params.infractionId;
	})

	local data = {kind = "kick", targetId = targetId, reason = reason}
	handleBroadcast(data)
	broadcastToServers(data)
	return true,{recorded = record ~= nil, shown = shownInstead(params.reason,reason)}
end

actionHandlers.warn = function(targetId:number,params,actorId:number)
	local reason = filterText(params.reason,actorId)
	if reason == nil or reason == "" then
		return false,"Roblox couldn't filter the warning, so it wasn't sent."
	end

	local record = playerUtil.RecordPlayerInfraction(targetId,{
		StaffMemberID = actorId;
		InfractionType = "Warn";
		Reason = reason;
		Deletable = true;
		Duration = "Not Applicable";
		InfractionID = params.infractionId;
	})

	local data = {kind = "warn", targetId = targetId, actorId = actorId, reason = reason}
	handleBroadcast(data)
	broadcastToServers(data)
	return true,{recorded = record ~= nil, shown = shownInstead(params.reason,reason)}
end

actionHandlers.announce = function(_targetId:number?,params,actorId:number)
	local message = filterText(params.message,actorId,MAX_ANNOUNCEMENT_BYTES)
	if message == nil or message == "" then
		return false,"Roblox couldn't filter the announcement, so it wasn't sent."
	end

	local payload = HttpService:JSONEncode({STAFF_ID = actorId, MESSAGE = message})
	local succ = pcall(function()
		MessagingService:PublishAsync(GLOBAL_ANNOUNCEMENT_TOPIC,payload)
	end)
	if not succ then
		-- MessagingService is unavailable (e.g. in Studio), so at least this server gets the announcement
		CSC_Event:FireAllClients("announcement",actorId,message)
	end
	return true,{shown = shownInstead(params.message,message)}
end

actionHandlers.deleteinfraction = function(targetId:number,params,actorId:number)
	if typeof(params.infractionId) ~= "string" then
		return false,"missing infraction id"
	end
	local removed = playerUtil.DeletePlayerInfraction(targetId,params.infractionId,actorId)
	if not removed then
		return false,"the infraction does not exist or cannot be deleted"
	end
	return true,nil
end

actionHandlers.lookup = function(targetId:number)
	local infractions = playerUtil.GetPlayerInfractions(targetId)
	if infractions == nil then
		return false,"the infractions could not be loaded"
	end

	local list = {}
	for infractionId,record in pairs(infractions) do
		local wire = toWireInfraction(record,infractionId)
		if wire then table.insert(list,wire) end
	end
	table.sort(list,function(a,b) return a.time > b.time end)
	while #list > 200 do
		table.remove(list)
	end

	local banInfo = playerUtil.GetPlayerBanInfo(targetId)
	local ban = nil
	if banInfo and banInfo.Banned then
		ban = {
			startTime = banInfo.StartTime;
			durationSeconds = banInfo.Duration;
			displayReason = banInfo.DisplayReason;
			privateReason = banInfo.PrivateReason;
		}
	end

	local notes = nil
	if noteUtil.IsEnabled() and state.AcceptsNotes == true then
		local bytes = 0
		for _,note in ipairs(noteUtil.Get(targetId) or {}) do
			bytes += #note.Text + 150
			if bytes > MAX_LOOKUP_NOTE_BYTES then break end
			notes = notes or {}
			table.insert(notes,toWireNote(note))
		end
	end

	return true,{banned = banInfo ~= nil and banInfo.Banned == true, ban = ban, infractions = list, notes = notes}
end

-- the staff member behind an action, for the actions that run like their commands. The web panel sends their rank.
local function webActor(action,params)
	local actor = typeof(action) == "table" and typeof(action.actor) == "table" and action.actor or {}
	local rankId = tonumber(params.actorRankId)
	local _,_,colour = serverUtil.FindRank(rankId)
	return {
		UserId = tonumber(actor.userId);
		Name = if typeof(actor.username) == "string" then string.sub(actor.username,1,32) else "Staff";
		RankId = rankId;
		Colour = if typeof(colour) == "Color3" then colour:ToHex() else nil;
	}
end

-- SRX statuses as the web panel shows them
local WEB_PROBLEMS = {
	["TARGET RANK IS TOO HIGH"] = "Their rank is too high to change.";
	["RANK MUST BE LOWER THAN YOURS"] = "The new rank must be lower than yours.";
	["RANK DOES NOT EXIST"] = "That rank doesn't exist in this game.";
	["TARGET RANK COULD NOT BE RESOLVED"] = "Their rank couldn't be worked out.";
	["THE RANK COULD NOT BE SAVED"] = "Their rank couldn't be saved. Try again in a bit.";
	["COULDN'T REACH THE OTHER SERVERS"] = "The game servers couldn't reach each other. Try again in a bit.";
}

-- like the SetRank command, wherever they are: straight away when they're in a server, otherwise saved for their next
-- visit when SaveRanks is on
actionHandlers.setrank = function(targetId:number,params,actorId:number,action)
	local actor = webActor(action,params)
	local rankName,rankId = serverUtil.FindRank(tonumber(params.rankId))
	if rankId == nil then
		return false,WEB_PROBLEMS["RANK DOES NOT EXIST"]
	end
	if actor.RankId == nil then
		return false,"the action is missing the staff member's rank"
	end
	if rankId >= actor.RankId then
		return false,WEB_PROBLEMS["RANK MUST BE LOWER THAN YOURS"]
	end
	-- the game's SetRank decides whether staff of the same rank can change each other's ranks (RequireLowerRank on its
	-- player parameter), even when it's kept out of other servers
	local rule = "same"
	local setRank = serverUtil.GetCommandModule("SetRank")
	if setRank then
		local ok,info = pcall(require,setRank)
		if ok and typeof(info) == "table" and typeof(info.Parameters) == "table" then
			for _,parameter in pairs(info.Parameters) do
				if typeof(parameter) == "table" and string.lower(tostring(parameter.Class)) == "user" and parameter.RequireLowerRank == true then
					rule = "lower"
				end
			end
		end
	end

	local outcome,detail = crossServer.Send("setrank",targetId,{actor = actorId, rank = actor.RankId, rule = rule, rankId = rankId})
	if outcome == "done" then
		return true,{rankId = rankId, rankName = rankName, where = "server"}
	elseif outcome == "failed" then
		return false,WEB_PROBLEMS[detail] or tostring(detail)
	elseif outcome == "unreachable" then
		return false,WEB_PROBLEMS["COULDN'T REACH THE OTHER SERVERS"]
	end
	if not playerUtil.SavesRanks() then
		return false,"They're not in a server, and SaveRanks is off, so their rank can't be kept until they join one."
	end
	local saved = playerUtil.SaveRankForLater(targetId,rankId,actor.RankId,rule)
	if saved == true then
		return true,{rankId = rankId, rankName = rankName, where = "saved"}
	end
	return false,WEB_PROBLEMS[saved] or tostring(saved)
end

actionHandlers.addnote = function(targetId:number,params,actorId:number)
	if not noteUtil.IsEnabled() then
		return false,"Notes are turned off in this game."
	elseif typeof(params.noteId) ~= "string" then
		return false,"the action is missing its note"
	end
	local text = filterText(params.text,actorId,MAX_STAFF_TEXT_BYTES)
	if text == nil or text == "" then
		return false,"Roblox couldn't filter the note, so it wasn't saved."
	end
	local note,problem = noteUtil.Add(targetId,{Id = params.noteId, Text = text, StaffId = actorId, Source = "web"})
	if note == nil then
		return false,problem
	end
	return true,{recorded = true, shown = shownInstead(params.text,text)}
end

actionHandlers.deletenote = function(targetId:number,params,actorId:number)
	if typeof(params.noteId) ~= "string" then
		return false,"the action is missing its note"
	end
	return noteUtil.Delete(targetId,params.noteId,actorId)
end

actionHandlers.answerticket = function(targetId:number,params,actorId:number,action)
	if typeof(params.ticketId) ~= "string" or typeof(params.answerId) ~= "string" then
		return false,"the action is missing its ticket"
	end
	local text = filterText(params.text,actorId,MAX_STAFF_TEXT_BYTES)
	if text == nil or text == "" then
		return false,"Roblox couldn't filter the answer, so it wasn't sent."
	end
	local ticket,deliver = ticketUtil.Answer(targetId,params.ticketId,{
		Id = params.answerId;
		StaffId = actorId;
		StaffName = webActor(action,params).Name;
		Text = text;
		Source = "web";
	})
	if ticket == nil then
		return false,deliver
	end
	-- it takes a moment to find out that a player isn't in any server, which kicks and bans don't wait for
	return function()
		return true,{shown = shownInstead(params.text,text), delivered = deliver()}
	end
end

actionHandlers.closeticket = function(targetId:number,params,actorId:number,action)
	if typeof(params.ticketId) ~= "string" then
		return false,"the action is missing its ticket"
	end
	local ticket,problem = ticketUtil.Close(targetId,params.ticketId,{UserId = actorId, Username = webActor(action,params).Name})
	return ticket ~= nil,problem
end

-- the commands the web panel has its own actions for
local DEDICATED_COMMANDS = {ban = true, unban = true, kick = true, warn = true, setrank = true}

-- one of the game's cross-server commands: the stock ones SRX runs in the player's server, and the game's own
-- (CrossServerUse) with a stand-in for the staff member as EXECUTOR (see ServerUtilities.WebExecutor)
actionHandlers.command = function(targetId:number?,params,actorId:number,action)
	local cmdModule = serverUtil.GetCommandModule(params.command)
	if cmdModule == nil then
		return false,"this game has no "..tostring(params.command).." command"
	end
	local info = require(cmdModule)
	if typeof(info) ~= "table" or info.ExecutableCommand == false or not serverUtil.IsCrossServerCommand(cmdModule,info) then
		return false,cmdModule.Name.." can't be run from the web panel"
	end
	if DEDICATED_COMMANDS[string.lower(cmdModule.Name)] then
		return false,cmdModule.Name.." has its own place on the web panel"
	end
	local actor = webActor(action,params)
	actor.UserId = actorId
	if not serverUtil.RankCanUseCommand(actor.RankId,info) then
		return false,"your rank can't run "..cmdModule.Name
	end

	local args = typeof(params.args) == "table" and params.args or {}
	local parameters = {}
	for name,paramInfo in pairs(info.Parameters or {}) do
		local value = args[name]
		if typeof(value) == "number" then
			value = tostring(value)
		end
		if typeof(value) == "string" and value ~= "" then
			if typeof(paramInfo) == "table" and string.lower(tostring(paramInfo.Class)) == "user" and string.lower(value) == "all" then
				return false,"commands from the web panel can't be run on everyone"
			end
			-- the web panel allows 400 characters, of up to 4 bytes each
			parameters[name] = crossServer.Clip(value,1600)
		end
	end
	if not serverUtil.CheckCommandRequirements(info.Parameters or {},parameters) then
		return false,"the command is missing something it needs"
	end

	local result,text = false,nil
	local relay,target = serverUtil.GetRelay(cmdModule,info)
	if relay then
		-- the player's server checks the rank rules with their live rank
		local userId = tonumber(parameters[target.Name]) or targetId
		if userId == nil then
			return false,"the command is missing its target"
		end
		result,text = serverUtil.RunRelayedCommand(actor,cmdModule,info,parameters,userId)
	else
		-- the same rank rules as in-game, with the players' live (or saved) ranks
		local allowed,problem = serverUtil.CheckTargetRanks(actor.RankId,info,parameters,true)
		if not allowed then
			return false,problem
		end
		parameters.EXECUTOR = serverUtil.WebExecutor(actor)
		result = serverUtil.RunCommand(info,cmdModule,parameters)
	end
	if result == true then
		return true,if text then {shown = shownInstead(parameters[relay.Text],text)} else nil
	end
	return false,if typeof(result) == "string" then result else "FAILURE"
end

local function rememberOutcome(actionId:string,outcome)
	if actionOutcomes[actionId] == nil then
		table.insert(actionOutcomeOrder,actionId)
		while #actionOutcomeOrder > 300 do
			local oldest = table.remove(actionOutcomeOrder,1)
			actionOutcomes[oldest] = nil
			pendingAcks[oldest] = nil
		end
	end
	actionOutcomes[actionId] = outcome
end

-- tells the web panel how an action went. Acknowledgements that can't be sent yet are retried with the queues.
local function sendAck(actionId:string)
	local outcome = actionOutcomes[actionId]
	if typeof(outcome) ~= "table" then
		pendingAcks[actionId] = nil
		return
	end

	local _,err = request("POST","/api/srx/v1/game/actions/"..HttpService:UrlEncode(actionId).."/ack",{
		ok = outcome.ok;
		error = outcome.error;
		result = outcome.result;
	})
	if err ~= nil and RETRYABLE_ERRORS[err] then
		pendingAcks[actionId] = true
	else
		pendingAcks[actionId] = nil
		if err then
			debugWarn("could not acknowledge action",actionId,err)
		end
	end
end

-- handlers return whether it worked, and the result or why not. Or a function that returns these: what it does can take a
-- while, so the next action doesn't wait for it.
local function processAction(action)
	if typeof(action) ~= "table" or action.id == nil then return end
	local actionId = tostring(action.id)

	-- delivered again because the acknowledgement was lost or late: answer again instead of doing it twice
	local known = actionOutcomes[actionId]
	if known ~= nil then
		if typeof(known) == "table" then
			sendAck(actionId)
		end
		return
	end
	rememberOutcome(actionId,"running")

	local actionType = string.lower(tostring(action.type))
	local params = typeof(action.params) == "table" and action.params or {}
	local actorId = typeof(action.actor) == "table" and tonumber(action.actor.userId) or nil
	local targetId = tonumber(action.targetId)

	local function finish(succ:boolean,ok:any,result:any)
		local problem = nil
		if not succ then
			problem = tostring(ok)
		elseif not ok then
			problem = tostring(result)
		end
		rememberOutcome(actionId,{
			ok = problem == nil;
			error = problem and string.sub(problem,1,500) or nil;
			result = if problem == nil then result else nil;
		})
		sendAck(actionId)
	end

	local handler = actionHandlers[actionType]
	if handler == nil then
		finish(true,false,"this SRX version does not support '"..actionType.."' actions")
	elseif actorId == nil or (targetId == nil and actionType ~= "announce" and actionType ~= "command") then
		finish(true,false,"the action is missing its target or staff member")
	else
		local succ,ok,result = pcall(handler,targetId,params,actorId,action)
		if succ and typeof(ok) == "function" then
			task.spawn(function()
				finish(pcall(ok))
			end)
		else
			finish(succ,ok,result)
		end
	end
end

local function pollActions()
	if pollInFlight then return end
	pollInFlight = true

	local response = request("GET","/api/srx/v1/game/actions?limit=10")
	if response and typeof(response.actions) == "table" then
		state.PollAfter = clamp(response.pollAfter,5,120,state.PollAfter)
		-- one at a time and in order, so dependent actions (unbanning and then banning the same player) can't overtake
		-- each other. The next poll waits for these.
		for _,action in ipairs(response.actions) do
			-- a ban or kick can have removed the last player: other servers get the rest a minute later
			if #Players:GetPlayers() == 0 then break end
			local succ,problem = pcall(processAction,action)
			if not succ then
				debugWarn("could not process a web panel action:",problem)
			end
		end
		-- a full page means more are waiting
		if #response.actions >= 10 then
			nextPollAt = os.clock() + 2
		end
	end

	pollInFlight = false
end

----------------------------------------------------------------
-- batched pushes (infractions, staff, spam incidents)

local function queueInfractionEvent(event)
	table.insert(queuedInfractionEvents,event)
	while #queuedInfractionEvents > MAX_QUEUED_EVENTS do
		table.remove(queuedInfractionEvents,1)
	end
end

local function takeBatch(list,size:number)
	local batch = {}
	while #list > 0 and #batch < size do
		table.insert(batch,table.remove(list,1))
	end
	return batch
end

local function requeueBatch(list,batch)
	for i = #batch,1,-1 do
		table.insert(list,1,batch[i])
	end
	while #list > MAX_QUEUED_EVENTS do
		table.remove(list)
	end
end

local ticketsWait = false -- whether the web panel couldn't take the help tickets the last time
local function sendTickets()
	if state.AcceptsTickets ~= true or next(queuedTickets) == nil then
		ticketsWait = false
		return
	end
	local batch,bytes = {},0
	for ticketId,ticket in pairs(queuedTickets) do
		local size = #HttpService:JSONEncode(ticket)
		if #batch >= MAX_TICKETS_PER_REQUEST or (#batch > 0 and bytes + size > MAX_TICKET_BYTES) then break end
		bytes += size
		table.insert(batch,ticket)
		queuedTickets[ticketId] = nil
	end
	local _,err = request("POST","/api/srx/v1/game/tickets",{tickets = batch},true)
	ticketsWait = err ~= nil and RETRYABLE_ERRORS[err] == true
	if ticketsWait then
		for _,ticket in ipairs(batch) do
			-- (unless it changed in the meantime)
			queuedTickets[ticket.id] = queuedTickets[ticket.id] or ticket
		end
	end
end

local function flushQueues()
	if flushInFlight then return end
	flushInFlight = true

	for actionId in pairs(pendingAcks) do
		if os.clock() < state.PausedUntil then break end
		sendAck(actionId)
	end

	-- alerts come first: when the web panel can't take something else, everything after that waits. Only help tickets go
	-- before them, so a ticket is there when someone presses a button of its alert, unless they're what it can't take.
	local ticketsFirst = not ticketsWait
	if ticketsFirst then
		sendTickets()
	end
	if state.AcceptsAlerts == true and #queuedAlerts > 0 and os.clock() >= nextAlertsAt then
		local batch,alerts = {},{}
		while #queuedAlerts > 0 and #batch < MAX_ALERTS_PER_REQUEST do
			local queued = table.remove(queuedAlerts,1)
			if os.clock() - queued.At < ALERTS_KEPT_FOR then
				table.insert(batch,queued)
				table.insert(alerts,queued.Alert)
			elseif queued.Fallback then
				task.spawn(queued.Fallback)
			end
		end
		if #batch > 0 then
			local _,err = request("POST","/api/srx/v1/game/alerts",{alerts = alerts},true)
			if err ~= nil and RETRYABLE_ERRORS[err] then
				requeueBatch(queuedAlerts,batch)
			end
			if err == "rate_limited" then
				nextAlertsAt = os.clock() + ALERTS_RETRY
			end
		end
	end

	if #queuedInfractionEvents > 0 then
		local batch = takeBatch(queuedInfractionEvents,MAX_EVENTS_PER_REQUEST)
		local response,err = request("POST","/api/srx/v1/game/infractions",{events = batch},true)
		if err ~= nil and RETRYABLE_ERRORS[err] then
			requeueBatch(queuedInfractionEvents,batch)
		elseif response then
			-- the web panel writes a limited number of rows per request and says how many events it got to
			local processed = tonumber(response.processedEvents)
			if processed and processed > 0 and processed < #batch then
				local leftOver = {}
				for i = processed + 1,#batch do
					table.insert(leftOver,batch[i])
				end
				requeueBatch(queuedInfractionEvents,leftOver)
			end
		end
	end

	if next(queuedStaff) ~= nil or next(queuedStaffRemovals) ~= nil then
		local staff,removed = {},{}
		local sentStaff,sentRemovals = {},{}
		for userId,entry in pairs(queuedStaff) do
			if #staff >= MAX_STAFF_PER_REQUEST then break end
			table.insert(staff,entry)
			sentStaff[userId] = entry
		end
		for userId in pairs(queuedStaffRemovals) do
			if #removed >= MAX_REMOVED_PER_REQUEST then break end
			table.insert(removed,userId)
			sentRemovals[userId] = true
		end

		local _,err = request("POST","/api/srx/v1/game/staff",{staff = staff, removed = removed},true)
		if err == nil or not RETRYABLE_ERRORS[err] then
			-- only what was sent: anything queued while the request was out goes next time
			for userId,entry in pairs(sentStaff) do
				if queuedStaff[userId] == entry then
					queuedStaff[userId] = nil
				end
			end
			for userId in pairs(sentRemovals) do
				queuedStaffRemovals[userId] = nil
			end
		end
	end

	if #queuedIncidents > 0 then
		local batch = takeBatch(queuedIncidents,MAX_INCIDENTS_PER_REQUEST)
		local _,err = request("POST","/api/srx/v1/game/incidents",{incidents = batch},true)
		if err ~= nil and RETRYABLE_ERRORS[err] then
			requeueBatch(queuedIncidents,batch)
		end
	end

	if state.AcceptsNotes == true and #queuedNotes > 0 then
		local batch = takeBatch(queuedNotes,MAX_EVENTS_PER_REQUEST)
		local _,err = request("POST","/api/srx/v1/game/notes",{events = batch},true)
		if err ~= nil and RETRYABLE_ERRORS[err] then
			requeueBatch(queuedNotes,batch)
		end
	end

	if not ticketsFirst then
		sendTickets()
	end

	if state.AcceptsLogs == true and os.clock() >= nextLogsAt and logUtil.HasWaiting() then
		local batch = logUtil.TakeEntries(MAX_LOGS_PER_REQUEST,MAX_LOG_BYTES)
		-- the batch's size is only estimated, and escaping makes JSON bigger: halve it until the body fits
		while #batch > 1 do
			local encoded,json = pcall(function()
				return HttpService:JSONEncode({logs = batch})
			end)
			if encoded and #json <= MAX_LOG_BODY then break end
			local rest = {}
			for i = math.ceil(#batch / 2) + 1,#batch do
				table.insert(rest,batch[i])
			end
			for _ = 1,#rest do
				table.remove(batch)
			end
			logUtil.ReturnEntries(rest)
		end

		local response,err = request("POST","/api/srx/v1/game/logs",{logs = batch},true)
		if err ~= nil and RETRYABLE_ERRORS[err] then
			logUtil.ReturnEntries(batch)
		elseif response then
			-- the experience's log allowance ran out part-way: the rest goes again once it has refilled
			local processed = tonumber(response.processedLogs)
			if processed and processed >= 0 and processed < #batch then
				local leftOver = {}
				for i = processed + 1,#batch do
					table.insert(leftOver,batch[i])
				end
				logUtil.ReturnEntries(leftOver)
				nextLogsAt = os.clock() + clamp(response.logsRetryAfter,5,600,60)
			end
		end
	end

	flushInFlight = false
end

local function registerListeners()
	playerUtil.AddListener("InfractionCreated",function(userId,record)
		if getWebSettings().SyncInfractions == false then return end
		local wire = toWireInfraction(record)
		if wire then
			queueInfractionEvent({op = "create", targetId = tonumber(userId), infraction = wire})
		end
	end)

	playerUtil.AddListener("InfractionDeleted",function(userId,infractionId,staffId)
		if getWebSettings().SyncInfractions == false then return end
		queueInfractionEvent({op = "delete", targetId = tonumber(userId), infractionId = tostring(infractionId), staffId = tonumber(staffId)})
	end)

	noteUtil.OnCreated(function(userId,note)
		table.insert(queuedNotes,{op = "create", targetId = userId, note = toWireNote(note)})
		while #queuedNotes > MAX_QUEUED_EVENTS do
			table.remove(queuedNotes,1)
		end
	end)

	noteUtil.OnDeleted(function(userId,noteId,staffId)
		table.insert(queuedNotes,{op = "delete", targetId = userId, noteId = noteId, staffId = staffId})
		while #queuedNotes > MAX_QUEUED_EVENTS do
			table.remove(queuedNotes,1)
		end
	end)

	ticketUtil.OnChange(function(_op,ticket)
		queuedTickets[ticket.Id] = toWireTicket(ticket)
	end)

	playerUtil.AddListener("StaffUpdated",function(plr)
		if not reportsStaff() then return end
		if isPanelPlayer(plr) and plr:GetAttribute("SRX_RANKID") ~= nil then
			queuedStaff[plr.UserId] = buildStaffEntry(plr)
			queuedStaffRemovals[plr.UserId] = nil
		else
			queuedStaff[plr.UserId] = nil
			queuedStaffRemovals[plr.UserId] = true
		end
	end)

	serverUtil.AddSpamIncidentListener(function(incident)
		local security = SETTINGS.SecuritySettings
		if typeof(security) == "table" and security.ReportSpam == false then return end
		table.insert(queuedIncidents,{
			userId = incident.userId;
			username = incident.username;
			remote = incident.remote;
			action = incident.action;
			count = incident.count;
			windowSeconds = incident.windowSeconds;
			firstAt = incident.firstAt;
			lastAt = incident.lastAt;
			kicked = incident.kicked;
		})
		while #queuedIncidents > MAX_QUEUED_EVENTS do
			table.remove(queuedIncidents,1)
		end
	end)
end

----------------------------------------------------------------

local function scheduler()
	nextHeartbeatAt = os.clock() + state.HeartbeatAfter
	sendHeartbeat(false)
	nextFlushAt = os.clock() + 5
	nextPollAt = math.min(nextPollAt,os.clock() + 2)

	local processActions = getWebSettings().ProcessWebActions ~= false

	while state.Enabled do
		task.wait(1)
		local now = os.clock()

		if now >= nextHeartbeatAt then
			nextHeartbeatAt = now + state.HeartbeatAfter
			task.spawn(sendHeartbeat,false)
		end

		-- an empty server, like one that's closing, has nobody to filter text with: other servers get to do these
		if processActions and now >= nextPollAt and #Players:GetPlayers() > 0 then
			nextPollAt = now + state.PollAfter + math.random()
			task.spawn(pollActions)
		end

		if now >= nextFlushAt then
			nextFlushAt = now + 5
			task.spawn(flushQueues)
		end
	end
end

local function resolveAuthorization(web):(any,string?)
	local secretName = web.ConnectionKeySecret
	if typeof(secretName) == "string" and secretName ~= "" then
		local succ,secret = pcall(function()
			return HttpService:GetSecret(secretName)
		end)
		if not succ then
			return nil,"the secret \""..secretName.."\" could not be read from the Secrets Store ("..tostring(secret)..")"
		end
		return secret:AddPrefix("Bearer "),nil
	end

	local key = web.ConnectionKey
	if typeof(key) ~= "string" or key == "" then
		return nil,"no connection key is set (WebSettings.ConnectionKey or WebSettings.ConnectionKeySecret)"
	end
	if not string.match(key,"^srxk_%d+_[%w_%-]+$") then
		return nil,"WebSettings.ConnectionKey is not a valid SRX connection key"
	end
	if not string.match(key,"^srxk_"..tostring(game.GameId).."_") then
		return nil,"the connection key belongs to a different experience"
	end
	return "Bearer "..key,nil
end

local function start()
	-- log entries kept since the server started are only for the web panel
	local web = getWebSettings()
	if web.Enabled ~= true then
		logUtil.SetUploading(false)
		return
	end

	if RunService:IsStudio() and web.EnableInStudio ~= true then
		logUtil.SetUploading(false)
		print("SRX WEB | web panel connectivity is off in Studio (set WebSettings.EnableInStudio to test it)")
		return
	end

	if game.GameId == 0 then
		logUtil.SetUploading(false)
		warn("SRX WEB | publish the experience before connecting it to the web panel")
		return
	end

	local authorization,problem = resolveAuthorization(web)
	if authorization == nil then
		logUtil.SetUploading(false)
		warn("SRX WEB | web panel connectivity is off: "..tostring(problem))
		state.Problem = problem
		return
	end

	local baseUrl = typeof(web.BaseUrl) == "string" and web.BaseUrl ~= "" and web.BaseUrl or DEFAULT_BASE_URL
	baseUrl = string.gsub(baseUrl,"/+$","")

	state.Authorization = authorization
	state.BaseUrl = baseUrl
	state.PanelUrl = baseUrl.."/srx"
	state.Enabled = true

	if web.MinRank ~= nil and tonumber(web.MinRank) == nil then
		logUtil.Warn("WebPanel","WebSettings.MinRank isn't a rank id (a number), so only the experience's owner can use the web panel.")
	end

	experienceConfig = buildConfig()
	experienceConfigHash = hashString(canonicalEncode(experienceConfig))

	registerListeners()

	task.spawn(function()
		local succ,err = pcall(function()
			MessagingService:SubscribeAsync(BROADCAST_TOPIC,function(message)
				local decodedSucc,data = pcall(function()
					return HttpService:JSONDecode(message.Data)
				end)
				if decodedSucc and typeof(data) == "table" and data.origin ~= jobId then
					handleBroadcast(data)
				end
			end)
		end)
		if not succ then
			debugWarn("could not subscribe to",BROADCAST_TOPIC,err)
		end
	end)

	task.spawn(scheduler)
end

module.Start = function()
	if started then return end
	started = true
	start()
	state.Starting = false
end

-- hands a staff alert (see AlertUtilities) to the web panel, for the Discord channel connected there. Returns whether it
-- takes it, or nil while that isn't known yet. With a fallback, it's not taken while the web panel can't be reached, and
-- fallback() is called when it couldn't be sent in time.
module.SendAlert = function(alert:any,fallback:(() -> ())?):boolean?
	if state.Starting then return nil end
	if not state.Enabled then return false end
	if state.AcceptsAlerts == nil then return nil end
	if not state.AcceptsAlerts or (fallback ~= nil and not state.Connected) then return false end
	table.insert(queuedAlerts,{Alert = alert, At = os.clock(), Fallback = fallback})
	while #queuedAlerts > MAX_QUEUED_EVENTS do
		table.remove(queuedAlerts,1)
	end
	return true
end

-- the address of something on the web panel, like {tab = "users", user = 123}, or nil when this server isn't connected to it
module.GetPanelLink = function(place:{[string]: any}):string?
	if not state.Connected then return nil end
	local parts = {string.format("experience=%.0f",game.GameId)}
	for _,name in ipairs({"tab","user","ticket","do"}) do
		local value = place[name]
		if value ~= nil then
			table.insert(parts,name.."="..HttpService:UrlEncode(if typeof(value) == "number" then string.format("%.0f",value) else tostring(value)))
		end
	end
	return state.PanelUrl.."?"..table.concat(parts,"&")
end

-- called from BindToClose: pushes anything still queued and tells the panel this server is gone
module.Shutdown = function()
	if not state.Enabled then return end
	state.PausedUntil = 0
	state.UploadsPausedUntil = 0
	flushInFlight = false
	flushQueues()
	sendHeartbeat(true)
end

return module
