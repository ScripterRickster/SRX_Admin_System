local module = {}
----------------------------------------------------------------
repeat wait() until _G.SRX_ADMINSYS ~= nil
local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))
repeat wait() until _G.SRX_EVENTS ~= nil
local EVENTS = _G.SRX_EVENTS
repeat wait() until _G.SRX_COMMANDS ~= nil
local COMMANDS = _G.SRX_COMMANDS
repeat wait() until _G.SRX_UTILITIES ~= nil
local UTILITIES = _G.SRX_UTILITIES
repeat wait() until _G.SRX_ASSETS ~= nil
local ASSETS = _G.SRX_ASSETS
----------------------------------------------------------------
local webhookUtilities = require(UTILITIES.WebhookUtilities)
local logUtilities = require(UTILITIES.LogUtilities)
local crossServer = require(UTILITIES.CrossServerUtilities)
----------------------------------------------------------------
local TCS = game:GetService("TextChatService")
local TS = game:GetService("TextService")
local DDS = game:GetService("DataStoreService")
local HTTP = game:GetService("HttpService")


local OpenCloudAPI_Key = SETTINGS["AI_Services"]["OpenCloudAPI_Key"]
local AI_Model = SETTINGS["AI_Services"]["AI_Model"]
local AI_Max_Tokens = SETTINGS["AI_Services"]["Max_Tokens"]
local AI_Filter_Messages = SETTINGS["AI_Services"]["FilterAIMessages"]
----------------------------------------------------------------
local CSC_Func = EVENTS:WaitForChild("CSC_Func")
local CSC_Event = EVENTS:WaitForChild("CSC_Event")
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")

local SSC_Func = EVENTS:WaitForChild("SSC_Func")
local SSC_Event = EVENTS:WaitForChild("SSC_Event")
----------------------------------------------------------------
local allCMDS = {}

for _,a in pairs(COMMANDS:GetChildren()) do
	allCMDS[string.lower(a.Name)] = a
end

----------------------------------------------------------------
local toolLocations = SETTINGS["ToolLocations"] or SETTINGS.GeneralSettings.ToolLocations
----------------------------------------------------------------
local cmdLogs = {}
local securityLogs = {}
local MAX_LOG_ENTRIES = 500 -- command / chat / security logs kept in memory per server

----------------------------------------------------------------
-- commands on players in other servers

-- stock commands SRX runs on players in other servers itself (through CrossServerUtilities), by name: what to do there,
-- and which parameter has the text to send (filtered here first). SRX_Commands belongs to the game, so older copies of
-- these commands only know the player's own server; a command opts out with CrossServerUse = false.
local RELAYED = {
	kick = {Kind = "kick", Text = "REASON"},
	warn = {Kind = "warn", Text = "REASON"},
	mute = {Kind = "mute"},
	unmute = {Kind = "unmute"},
	privatemessage = {Kind = "pm", Text = "MESSAGE"},
	setrank = {Kind = "setrank", Rank = "RANK"},
}

-- how SRX runs the command on players in other servers, and its player parameter ({Name, Info}); nil when it doesn't
module.GetRelay = function(cmdModule:ModuleScript,info)
	local relay = RELAYED[string.lower(cmdModule.Name)]
	if relay == nil or typeof(info) ~= "table" or info.CrossServerUse == false or typeof(info.Parameters) ~= "table" then
		return nil
	end
	if relay.Rank and info.Parameters[relay.Rank] == nil then return nil end
	local target = nil
	for _,entry in ipairs(module.GetOrderedParameters(info)) do
		if string.lower(tostring(entry.Info.Class)) == "user" then
			if target ~= nil then return nil end
			target = entry
		end
	end
	if target == nil then return nil end
	return relay,target
end

-- whether the command can be run on players who aren't in this server
module.IsCrossServerCommand = function(cmdModule:ModuleScript,info:any?):boolean
	if info == nil then
		local ok,required = pcall(require,cmdModule)
		if not ok then return false end
		info = required
	end
	if typeof(info) ~= "table" then return false end
	return info.CrossServerUse == true or module.GetRelay(cmdModule,info) ~= nil
end

-- who runs a command, for running it somewhere else: { UserId, Name, RankId, Colour (hex) }
module.PlayerActor = function(plr:Player)
	local colour = plr:GetAttribute("SRX_RANKCOLOUR")
	return {
		UserId = plr.UserId;
		Name = plr.Name;
		RankId = tonumber(plr:GetAttribute("SRX_RANKID"));
		Colour = if typeof(colour) == "Color3" then colour:ToHex() else nil;
	}
end

-- whose user id to filter someone's text with. Roblox only filters text for players who are in the server, so for
-- someone who isn't (like staff on the web panel) a player who is stands in: the highest ranked staff member, or
-- anyone when there's no staff
local function filterSender(userId:number):number
	if game.Players:GetPlayerByUserId(userId) then return userId end
	local standIn,highest = nil,nil
	for _,plr in ipairs(game.Players:GetPlayers()) do
		local rank = plr:GetAttribute("SRX_IS_STAFF") == true and tonumber(plr:GetAttribute("SRX_RANKID")) or -math.huge
		if standIn == nil or rank > highest then
			standIn,highest = plr,rank
		end
	end
	return if standIn then standIn.UserId else userId
end

-- text from userId (who doesn't have to be in the server) the way everyone may see it, cut to maxBytes (500 by default).
-- nil, and why, when it couldn't be filtered: it can't be shown to players then.
module.FilterText = function(text:string,userId:number,maxBytes:number?):(string?,string?)
	local ok,result = pcall(function()
		return TS:FilterStringAsync(crossServer.Clip(text,maxBytes or 500),filterSender(userId),Enum.TextFilterContext.PublicChat):GetNonChatStringForBroadcastAsync()
	end)
	if ok then return result,nil end
	return nil,tostring(result)
end

-- runs a relayed command (see GetRelay) on targetUserId, in whichever server they're in. actor is from PlayerActor (or
-- the web panel). Returns what a command's Execute would: true (and the text they got to see, if any), or an SRX status
-- for the notification.
module.RunRelayedCommand = function(actor,cmdModule:ModuleScript,info,parameters,targetUserId:number)
	local relay,target = module.GetRelay(cmdModule,info)
	if relay == nil or actor.RankId == nil then return false end
	local data = {
		actor = actor.UserId;
		rank = actor.RankId;
		rule = if target.Info.AnyRank == true then "any" elseif target.Info.RequireLowerRank == true then "lower" else "same";
	}

	if relay.Text then
		local text = parameters[relay.Text]
		if text ~= nil and tostring(text) ~= "" then
			data.text = module.FilterText(tostring(text),actor.UserId)
			if data.text == nil then
				return "MESSAGE COULD NOT BE FILTERED"
			end
		end
	end
	if relay.Kind == "pm" then
		if data.text == nil then return false end
		data.name = actor.Name
		data.colour = actor.Colour
	elseif relay.Kind == "setrank" then
		local _,rankId = module.FindRank(parameters[relay.Rank],parameters[relay.Rank])
		if rankId == nil then return "RANK DOES NOT EXIST" end
		if rankId >= actor.RankId then return "RANK MUST BE LOWER THAN YOURS" end
		data.rankId = rankId
	end

	local outcome,detail = crossServer.Send(relay.Kind,targetUserId,data)
	if outcome == "done" then
		return true,data.text
	elseif outcome == "failed" then
		return detail
	elseif outcome == "unreachable" then
		return "COULDN'T REACH THE OTHER SERVERS"
	elseif relay.Kind == "setrank" then
		-- not in a server: like SetRank, the rank is kept for their next visit when SaveRanks is on
		return require(UTILITIES.PlayerUtilities).SaveRankForLater(targetUserId,data.rankId,actor.RankId,data.rule)
	end
	return "TARGET IS NOT IN A SERVER"
end

-- the rank rules of commands, for each player parameter (same as in-game): by default the player's rank can't be higher
-- than the executor's, RequireLowerRank needs it lower and AnyRank skips the check. Players who aren't in this server
-- only count with allowCrossServer (their rank then comes from their server, or the rank saved for them), and never with
-- serverOnly (for ranks that only count in this server), whatever the parameter allows. Returns true, or false and an
-- SRX status.
module.CheckTargetRanks = function(executorRankId:number?,commandInfo,givenParameters,allowCrossServer:boolean?,serverOnly:boolean?)
	if commandInfo == nil or givenParameters == nil or typeof(commandInfo.Parameters) ~= "table" then return true end
	local usesPlayers = false
	for _,paramInfo in pairs(commandInfo.Parameters) do
		if string.lower(tostring(paramInfo.Class)) == "user" then
			usesPlayers = true
			break
		end
	end
	if not usesPlayers then return true end

	if executorRankId == nil then
		return false,"EXECUTOR RANK IS INVALID"
	end

	for paramName,paramInfo in pairs(commandInfo.Parameters) do
		if string.lower(tostring(paramInfo.Class)) == "user" and (paramInfo.AnyRank ~= true or serverOnly) then
			local targetValue = givenParameters[paramName]
			if targetValue ~= nil and string.lower(tostring(targetValue)) ~= "all" then
				local isValid,targetUserId,targetPlayer = SSC_Func:Invoke("getplayer",targetValue)
				if not isValid or targetUserId == nil then
					return false,"TARGET COULD NOT BE RESOLVED"
				end
				if targetPlayer == nil and (serverOnly or not allowCrossServer) then
					return false,"TARGET MUST BE IN THIS SERVER"
				end

				if paramInfo.AnyRank ~= true then
					local targetInfo = SSC_Func:Invoke("getplayerinfo",if targetPlayer then targetPlayer.UserId else targetUserId)
					local targetRankId = tonumber(tostring(targetInfo and targetInfo.RankID))
					if targetRankId == nil then
						return false,"TARGET RANK COULD NOT BE RESOLVED"
					end
					if targetRankId > executorRankId or (paramInfo.RequireLowerRank == true and targetRankId == executorRankId) then
						return false,"TARGET RANK IS TOO HIGH"
					end
				end
			end
		end
	end

	return true
end

-- someone who isn't in this server (on the web panel) running one of the game's own cross-server commands: their
-- EXECUTOR is a stand-in with their UserId, Name, DisplayName and SRX rank attributes, and IsWebPanel = true
module.WebExecutor = function(actor)
	local rankName,rankId,rankColour,canUsePanel,isStaff = module.FindRank(actor.RankId)
	local attributes = {
		SRX_RANKID = rankId or actor.RankId;
		SRX_RANKNAME = rankName;
		SRX_RANKCOLOUR = rankColour;
		SRX_CANUSEPANEL = canUsePanel == true;
		SRX_IS_STAFF = isStaff == true;
	}
	local standIn = {UserId = actor.UserId, Name = actor.Name, DisplayName = actor.Name, IsWebPanel = true}
	function standIn.GetAttribute(_self,attribute:string)
		return attributes[attribute]
	end
	function standIn.IsA(_self,_className:string)
		return false
	end
	return standIn
end
-- the web panel's moderation log. The player a command was run on is found the way the commands themselves find them, and
-- only player arguments that name a real player (or "all") are kept as typed: the rest of what was typed gets filtered.
local function logCommandRun(plr:Player,commandName:string,c_cmd,params,result,fromPanel:boolean?,everyone)
	local found,typed = nil,nil
	local keepAsTyped = {} -- [parameter name] = true
	for _,entry in ipairs(module.GetOrderedParameters(c_cmd)) do
		if string.lower(tostring(entry.Info.Class)) ~= "user" then continue end
		local name = entry.Name
		local value = params[name]
		if typeof(value) == "Instance" then
			keepAsTyped[name] = true
			found = found or value
		elseif typeof(value) == "string" and value ~= "" then
			local text = value :: string
			if string.lower(text) == "all" then
				keepAsTyped[name] = true
				continue
			end
			local ok,isValid,userId,targetPlayer = pcall(function()
				return SSC_Func:Invoke("getplayer",text)
			end)
			if ok and isValid and (targetPlayer or tonumber(userId)) then
				keepAsTyped[name] = true
				found = found or targetPlayer or {UserId = tonumber(userId), Name = if string.match(text,"^%d+$") then nil else text}
			else
				-- not a player: only a name, which gets filtered
				typed = typed or {Name = text}
			end
		end
	end
	local target = if everyone == nil then found or typed else nil
	logUtilities.Command(plr,commandName,params,result,fromPanel,target,everyone,keepAsTyped)
end

-- runs a command: an error counts as the command not working (the player is told it failed) and goes to the log
-- how long a ban is, from what someone typed: a number of days, or something like "14 days", "2 weeks" or "12h". The Ban
-- command only knows numbers, and bans for good with everything else, so this is worked out before it runs. The panel shows
-- how it's meant while someone types, so its DaysIn has to be the same.
local DAYS_IN = {
	s = 1 / 86400, sec = 1 / 86400, second = 1 / 86400;
	m = 1 / 1440, min = 1 / 1440, minute = 1 / 1440;
	h = 1 / 24, hr = 1 / 24, hour = 1 / 24;
	d = 1, day = 1;
	w = 7, wk = 7, week = 7;
	mo = 30, month = 30;
	y = 365, yr = 365, year = 365;
}
local function banDays(typed:any):any
	local number,unit = string.match(string.lower(tostring(typed)),"^%s*(%d+%.?%d*)%s*(%a*)")
	if number == nil then return typed end
	local days = tonumber(number) * (DAYS_IN[unit] or DAYS_IN[string.gsub(unit,"s$","")] or 1)
	-- (0 means for good, so what's short doesn't become that)
	return if days > 0 then tostring(math.max(math.round(days * 1000000) / 1000000,0.00001)) else "0"
end

-- the days the Ban command that's running (in this thread) was given. One from before V3 hands them on as seconds, and only
-- this tells whether 7200 are two hours or 7200 days (see BanPlayer in PlayerUtilities)
local givenBanDays = setmetatable({},{__mode = "k"})
module.GetGivenBanDays = function():number?
	return givenBanDays[coroutine.running()]
end

local function runCommand(c_cmd,cmd_Module:ModuleScript,params)
	if cmd_Module.Name == "Ban" and params.DURATION ~= nil then
		params.DURATION = banDays(params.DURATION)
		givenBanDays[coroutine.running()] = tonumber(params.DURATION)
	end
	local ok,result = xpcall(c_cmd.Execute,function(err)
		return debug.traceback(tostring(err),2)
	end,params)
	givenBanDays[coroutine.running()] = nil
	if ok then return result end
	local trace = tostring(result)
	warn("SRX ADMIN SYSTEM | "..cmd_Module.Name.." ran into an error: "..trace)
	logUtilities.Error("Commands",cmd_Module.Name.." ran into an error: "..(string.match(trace,"^[^\n]*") or trace),{
		Print = "never";
		Details = {stack = trace};
	})
	return false
end
module.RunCommand = runCommand

----------------------------------------------------------------
local ticketCooldownTracker = {} -- [userId] = os.clock() from when on they can send another help ticket

local serverUptime = 0
----------------------------------------------------------------

module.IsAlpha = function(s:string)
	return s:match("^%a+$") ~= nil
end

module.IsNumeric = function(s:string)
	return tonumber(s) ~= nil
end

module.IsPart = function(p)
	return p~=nil and (p:IsA("Part") or p:IsA("UnionOperation") or p:IsA("MeshPart"))
end

module.ConvertToDHMS = function(seconds:number) -- DHMS = Days Hours Minutes Seconds
	seconds = tonumber(tostring(seconds))
	if seconds == nil then return end

	local days = math.floor(seconds/86400)
	local hours = math.floor((seconds%86400)/3600)
	local minutes = math.floor((seconds%3600)/60)
	local r_seconds = seconds % 60
	return days,hours,minutes,r_seconds
end
----------------------------------------------------------------

module.FilterMessage = function(plr:Player,msg:string,forClient:boolean)
	if msg == nil or msg == "" then return msg end

	local filteredRes = TS:FilterStringAsync(msg,filterSender(plr.UserId))

	if not forClient then
		return filteredRes:GetNonChatStringForBroadcastAsync()
	else
		return filteredRes:GetNonChatStringForUserAsync(plr.UserId)
	end


end

----------------------------------------------------------------
-- Roblox restricts games where players can hold a conversation outside of its own chat (see
-- https://create.roblox.com/docs/ui/temporary-limits), admin tools included. So what someone writes for others to see
-- there (help tickets, their answers, notes about players) goes through its filter, and each person can only do it once a
-- minute for each of these features.
local TEXT_COOLDOWN = 60
local textTurns = {} -- [feature] = {[userId] = os.clock() of their last text}
module.TextCooldown = TEXT_COOLDOWN

-- takes someone's turn to write something for `feature`. Returns 0, and a function that gives the turn back when nothing
-- came of it, or how many seconds they still have to wait.
module.TakeTextTurn = function(plr:Player,feature:string):(number,() -> ())
	local now = os.clock()
	local turns = textTurns[feature] or {}
	textTurns[feature] = turns
	for userId,at in pairs(turns) do
		if now - at >= TEXT_COOLDOWN then
			turns[userId] = nil
		end
	end

	local userId = plr.UserId
	if turns[userId] then
		return math.ceil(turns[userId] + TEXT_COOLDOWN - now),function() end
	end
	turns[userId] = now
	return 0,function()
		if turns[userId] == now then
			turns[userId] = nil
		end
	end
end

-- a user id a player's game sent, or nil when it can't be one
module.CleanUserId = function(value:any):number?
	local userId = tonumber(value)
	return if userId and userId >= 1 and userId <= 2 ^ 53 and userId % 1 == 0 then userId else nil
end

-- a rank id from the settings: `missing` when it isn't there. When it isn't a number, nobody has it, rather than everyone.
local toldRankSettings = {}
module.RankSetting = function(name:string,value:any,missing:number):number
	if value == nil then return missing end
	local rankId = tonumber(value)
	if rankId == nil and not toldRankSettings[name] then
		toldRankSettings[name] = true
		logUtilities.Warn("Settings",name.." isn't a rank id (a number), so nobody can use what it's for.")
	end
	return rankId or math.huge
end

-- whether someone is staff with at least this rank and can use the panel. Not with a rank that only counts in this server
-- (SRX_LOCAL_RANK), as this is for what's the same in all of them.
module.IsStaffAtLeast = function(plr:Player,minRank:number):boolean
	local rankId = tonumber(plr:GetAttribute("SRX_RANKID"))
	return plr:GetAttribute("SRX_IS_STAFF") == true and plr:GetAttribute("SRX_CANUSEPANEL") == true and plr:GetAttribute("SRX_LOCAL_RANK") ~= true and rankId ~= nil and rankId >= minRank
end

-- text someone typed, without spaces around it. nil when there's nothing (or something else than text), or more than
-- maxCharacters
module.CleanInput = function(text:any,maxCharacters:number):string?
	if typeof(text) ~= "string" or #text > maxCharacters * 4 then return nil end
	local trimmed = string.match(text,"^%s*(.-)%s*$") or ""
	local length = utf8.len(trimmed)
	return if length and length > 0 and length <= maxCharacters then trimmed else nil
end

----------------------------------------------------------------
-- reasons staff can pick instead of typing them (PresetReasons in SRXAdminSettings, which older ones don't have)
local MAX_PRESETS = 50
local PRESET_COMMANDS = {"Ban","Kick","Warn"} -- the commands of presets that don't say which ones they're for
local presetReasons = nil

local function readPreset(preset:any)
	if typeof(preset) == "string" then
		preset = {Name = preset}
	end
	if typeof(preset) ~= "table" then return nil end
	local reason = module.CleanInput(preset.Reason,400) or module.CleanInput(preset.Name,400)
	local name = module.CleanInput(preset.Name,50) or (reason and crossServer.Clip(reason,50))
	if reason == nil or name == nil then return nil end

	local days = tonumber(preset.Duration)
	if days and days > 0 then
		days = math.clamp(math.round(days),1,36500)
	else
		days = nil -- permanent
	end

	local commands = {}
	for _,command in ipairs(if typeof(preset.Commands) == "table" then preset.Commands else PRESET_COMMANDS) do
		local cmdModule = allCMDS[string.lower(tostring(command))]
		if cmdModule then
			table.insert(commands,cmdModule.Name)
		elseif typeof(preset.Commands) == "table" then
			logUtilities.Warn("Commands","The preset reason \""..name.."\" is for a command this game doesn't have: "..tostring(command))
		end
	end
	return {Name = name, Reason = reason, Days = days, Commands = commands}
end

-- { Name, Reason, Days (nil = permanent), Commands (their names) } for each of them
module.GetPresetReasons = function()
	if presetReasons then return presetReasons end
	presetReasons = {}
	local settings = SETTINGS.PresetReasons
	if typeof(settings) == "table" and settings.Enabled ~= false and typeof(settings.Reasons) == "table" then
		for index,preset in ipairs(settings.Reasons) do
			local read = readPreset(preset)
			if read == nil then
				logUtilities.Warn("Commands","Preset reason number "..index.." can't be used: it needs a Name of up to 50 characters (and a Reason of up to 400).")
			elseif #presetReasons < MAX_PRESETS then
				table.insert(presetReasons,read)
			end
		end
	end
	return presetReasons
end

----------------------------------------------------------------
local customTCCFolder = Instance.new("Folder")
customTCCFolder.Name = "SRX_TEXTCHATCOMMANDS"
customTCCFolder.Parent = TCS

local customTCCRegistered = false
module.RegisterTextChatCommands = function()
	if SETTINGS.IncludeChatSlashCommands or SETTINGS.CommandSettings.IncludeChatSlashCommands then
		if customTCCRegistered then return end
		customTCCRegistered = true

		local function createTextChatCommand(cmd:ModuleScript)
			local cmdInfo = require(cmd)

			if cmdInfo.ExecutableCommand ~= false then
				local newTCC = Instance.new("TextChatCommand")
				newTCC.AutocompleteVisible = false
				newTCC.Name = cmd.Name
				newTCC.PrimaryAlias = "/"..cmd.Name

				newTCC.Parent = customTCCFolder

				newTCC.Triggered:Connect(function(textsource:TextSource,text:string)
					local plr = game.Players:GetPlayerByUserId(textsource.UserId)
					if plr then
						local params = string.split(text," ")
						module.HandleCommandExecution(plr,params)
					end
				end)
			end



		end

		for _,v in pairs(allCMDS) do
			task.defer(function()
				createTextChatCommand(v)
			end)
		end
	end
end

module.RegisterClientTextChatCommands = function(plr:Player)
	if SETTINGS.IncludeChatSlashCommands or SETTINGS.CommandSettings.IncludeChatSlashCommands then
		CSC_Event:FireClient(plr,"ALLSLASHCMDS",module.GetAllPlayerUsableCommands(plr))
	end
end

----------------------------------------------------------------

module.HandleCommandExecution = function(plr:Player,params:table,fromPanel:boolean)
	if plr and typeof(params) == "table" then

		local cmd,cmd_Module = nil,nil

		local newParameters = {}
		newParameters["EXECUTOR"] = plr;

		local applyToAllUsers,userParams = false,{}

		if fromPanel ~= true then
			local totalParams = #params
			if totalParams == 0 or typeof(params[1]) ~= "string" then return end

			local s_idx = 2

			if module.IsAlpha(string.sub(params[1],1,1)) then
				s_idx = 1
			end

			cmd = string.sub(params[1],s_idx,string.len(params[1]))

			cmd_Module = module.FindCommand(cmd)
			if cmd_Module then

				local c_cmd = require(cmd_Module)
				local orderedParams = module.GetOrderedParameters(c_cmd)

				local args = {}
				for i = 2,totalParams do
					if params[i] ~= nil and params[i] ~= "" then
						table.insert(args,tostring(params[i]))
					end
				end

				-- arguments fill the parameters in LayoutOrder; the last text parameter takes the rest of the message
				for idx,entry in ipairs(orderedParams) do
					local par,k = entry.Name,entry.Info
					local isUserParam = string.lower(tostring(k["Class"])) == "user"
					local value = args[idx]

					if idx == #orderedParams and not isUserParam and #args > idx then
						value = table.concat(args," ",idx)
					end

					if isUserParam and value ~= nil and string.lower(value) == "all" then
						applyToAllUsers = true
						table.insert(userParams,par)
					elseif isUserParam and value == nil and not applyToAllUsers then
						value = plr
					end

					newParameters[par] = value
				end
			end
		else
			cmd = params["D_CMD"]
			if typeof(cmd) ~= "string" then return end

			cmd_Module = module.FindCommand(cmd)


			if cmd_Module then

				local c_cmd = require(cmd_Module)
				local c_params = c_cmd.Parameters or {}

				for par,k in pairs(c_params) do
					local value = params[par]
					if typeof(value) == "number" then
						value = tostring(value)
					elseif typeof(value) ~= "string" or value == "" then
						value = nil
					end
					newParameters[par] = value


					if string.lower(tostring(k["Class"]))  == "user" and string.lower(tostring(value)) == "all" then
						applyToAllUsers = true

						table.insert(userParams,par)
					end
				end
			end

		end

		if cmd and cmd_Module then
			local c_cmd = require(cmd_Module)
			local cmd_notif_created = false
			-- only commands the player may use go to the web panel's log: anyone else's attempts would let any player
			-- fill it (and send whatever they typed)
			local shouldLog = c_cmd.SendLog and module.PlayerCanUseCommand(plr,cmd_Module)
			-- ranks that only count in this server (VIPServerSettings, or given in a private server) never reach other servers
			local localRank = plr:GetAttribute("SRX_LOCAL_RANK") == true

			local function checkGlobalTargetRank(commandInfo,givenParameters)
				local executorRankId = tonumber(tostring(plr:GetAttribute("SRX_RANKID")))
				return module.CheckTargetRanks(executorRankId,commandInfo,givenParameters,commandInfo ~= nil and commandInfo.CrossServerUse == true,localRank)
			end

			local function sendNotif(cmdSuccess)
				if cmd_notif_created then return end
				cmd_notif_created = true

				if cmdSuccess == true then
					CSC_Event:FireClient(plr,"NOTIFICATION","COMMAND STATUS","SUCCESS")
					if c_cmd.SendLog then
						local logEntry = {plr.UserId,os.time(),cmd_Module.Name}
						module.AddLogEntry(cmdLogs,logEntry)
						module.FireToPanelUsers("newcmdlog",logEntry)
						crossServer.ShareCommandLog(logEntry)
					end
					SSC_Event:Fire("updateplrcmdcount",plr,cmd_Module.Name)
				else
					local errorMsg = ""
					if cmdSuccess == false or cmdSuccess == nil then
						errorMsg = "FAILURE"
					else
						errorMsg = string.upper(tostring(cmdSuccess))
					end
					CSC_Event:FireClient(plr,"NOTIFICATION","COMMAND STATUS",errorMsg)
				end
			end


			local execSuccess = false

			-- a player in another server: SRX runs the stock commands that support it there (see GetRelay)
			local relay,relayTarget = module.GetRelay(cmd_Module,c_cmd)
			if relay and not applyToAllUsers and not localRank and typeof(newParameters[relayTarget.Name]) == "string" then
				local isValid,targetUserId,targetPlayer = SSC_Func:Invoke("getplayer",newParameters[relayTarget.Name])
				if isValid and tonumber(targetUserId) and targetPlayer == nil then
					task.defer(function()
						if module.PlayerCanUseCommand(plr,cmd_Module) and module.CheckCommandRequirements(c_cmd.Parameters,newParameters) then
							execSuccess = module.RunRelayedCommand(module.PlayerActor(plr),cmd_Module,c_cmd,newParameters,tonumber(targetUserId))
						end
						if shouldLog then
							task.defer(logCommandRun,plr,cmd_Module.Name,c_cmd,newParameters,execSuccess,fromPanel)
						end
						if c_cmd.SendLog and execSuccess == true then
							task.defer(module.LogCommand,cmd_Module,newParameters)
						end
						sendNotif(execSuccess)
					end)
					return
				end
			end

			local rankCheckSuccess,rankCheckResult = checkGlobalTargetRank(c_cmd,newParameters)
			if rankCheckSuccess ~= true then
				sendNotif(rankCheckResult)
				if shouldLog then
					task.defer(logCommandRun,plr,cmd_Module.Name,c_cmd,newParameters,rankCheckResult,fromPanel)
				end
				return
			end
			if applyToAllUsers then
				-- one log entry for the whole run: once every player's has finished, or after a while for players whose
				-- run never finishes (like ones who never spawn)
				local everyone = {Players = 0, Worked = 0}
				local running = 0
				local logged = false
				local function logEveryone()
					if logged or not shouldLog then return end
					logged = true
					logCommandRun(plr,cmd_Module.Name,c_cmd,newParameters,nil,fromPanel,everyone)
				end

				for _,p in pairs(game.Players:GetChildren()) do
					local paramClone = table.clone(newParameters)

					for _,newP in pairs(userParams) do
						paramClone[newP] = p
					end

					everyone.Players += 1
					running += 1

					task.defer(function()
						execSuccess = runCommand(c_cmd,cmd_Module,paramClone)
						if execSuccess == true then
							everyone.Worked += 1
						end
						running -= 1
						if running == 0 then
							logEveryone()
						end

						if c_cmd.SendLog and execSuccess then
							task.defer(function() -- notifies the server to log this command being run
								module.LogCommand(cmd_Module,paramClone)
							end)
						end

						task.defer(function()
							sendNotif(execSuccess)
						end)

					end)


				end
				task.delay(15,logEveryone)
			else
				task.defer(function()
					execSuccess = runCommand(c_cmd,cmd_Module,newParameters)

					if shouldLog then
						task.defer(logCommandRun,plr,cmd_Module.Name,c_cmd,newParameters,execSuccess,fromPanel)
					end

					if c_cmd.SendLog and execSuccess then

						task.defer(function() -- notifies the server to log this command being run
							module.LogCommand(cmd_Module,newParameters)
						end)
					end

					task.defer(function()
						sendNotif(execSuccess)
					end)


				end)
			end





		end
	end
end

module.LogCommand = function(cmdModule:ModuleScript,given_params:table)
	if cmdModule and given_params ~= nil then
		if SETTINGS["WebhookSettings"]["COMMANDS"]["Enabled"] then
			task.defer(function()
				local webhookID = SETTINGS["WebhookSettings"]["COMMANDS"]["WebhookLink"]
				webhookUtilities.SendLog(webhookID,webhookUtilities.FormatCommandWebhook(cmdModule,given_params))
			end)
		end
	end
end

module.FindCommand = function(cmd)
	if cmd == nil or tostring(cmd) == "" then return nil end

	cmd = string.lower(tostring(cmd))

	if allCMDS[cmd] ~= nil then return allCMDS[cmd] end

	-- exact aliases win over partial names; a partial name only counts when it matches a single command
	local prefixMatch,prefixMatches = nil,0
	for n,c in pairs(allCMDS) do
		local tempC = require(c)
		if tempC.ExecutableCommand ~= false then
			if typeof(tempC.Aliases) == "table" then
				for _,alias in ipairs(tempC.Aliases) do
					if string.lower(tostring(alias)) == cmd then
						return c
					end
				end
			end
			if string.sub(n,1,string.len(cmd)) == cmd then
				prefixMatch = c
				prefixMatches += 1
			end
		end
	end

	if prefixMatches == 1 then
		return prefixMatch
	end

	return nil
end

module.GetOrderedParameters = function(cmdInfo)
	local ordered = {}
	if typeof(cmdInfo) ~= "table" or typeof(cmdInfo.Parameters) ~= "table" then return ordered end

	for name,info in pairs(cmdInfo.Parameters) do
		if typeof(info) == "table" then
			table.insert(ordered,{Name = name, Info = info})
		end
	end

	-- LayoutOrder first, then user parameters, then alphabetical so chat arguments always map the same way
	table.sort(ordered,function(a,b)
		local la,lb = tonumber(a.Info.LayoutOrder),tonumber(b.Info.LayoutOrder)
		if la ~= lb then
			if la == nil then return false end
			if lb == nil then return true end
			return la < lb
		end
		local ua = string.lower(tostring(a.Info.Class)) == "user"
		local ub = string.lower(tostring(b.Info.Class)) == "user"
		if ua ~= ub then return ua end
		return tostring(a.Name) < tostring(b.Name)
	end)

	return ordered
end

module.GetCommandInformation = function(cmd)
	local targCMD = module.FindCommand(cmd)
	if targCMD then
		local rCMD = require(targCMD)

		return rCMD.CommandDescription,rCMD.Parameters,module.IsCrossServerCommand(targCMD,rCMD)
	else 
		return nil
	end
end

module.CheckCommandRequirements = function(required_parameters,given_parameters:table)
	for x,v in pairs(required_parameters) do
		if v.Required then
			if given_parameters[x] == nil then
				return false
			end
		end
	end
	return true
end

module.PlayerCanUseCommand = function(plr:Player,cmd)
	local rankId = plr:GetAttribute("SRX_RANKID")
	if rankId == nil then return false end
	rankId = tonumber(rankId)
	local cmdInfo = nil
	if typeof(cmd) == 'string' then
		local res = module.FindCommand(cmd)
		if res then cmdInfo = require(res) end
	elseif typeof(cmd) == "Instance" and cmd:IsA("ModuleScript") then
		cmdInfo = require(cmd)
	end

	if cmdInfo == nil or rankId == nil then return false end

	return module.RankCanUseCommand(rankId,cmdInfo)
end

-- whether someone with rankId may use the command (cmdInfo is what the command module returns)
module.RankCanUseCommand = function(rankId:number?,cmdInfo):boolean
	if rankId == nil or typeof(cmdInfo) ~= "table" then return false end
	if cmdInfo.ExecutableCommand ~= false and cmdInfo.ExecutionLevel ~= nil then
		if cmdInfo.LockToRank then
			if rankId == cmdInfo.ExecutionLevel then
				return true
			end
		else
			if rankId >= cmdInfo.ExecutionLevel then
				return true
			end
		end
	end

	return false
end

-- a command by its exact name (not an alias or part of it)
module.GetCommandModule = function(name:any):ModuleScript?
	if typeof(name) ~= "string" then return nil end
	return allCMDS[string.lower(name)]
end

module.GetAllPlayerUsableCommands = function(plr:Player)
	local p_cmds = {}
	if plr then
		for _,v in pairs(allCMDS) do
			if module.PlayerCanUseCommand(plr,v) then
				table.insert(p_cmds,v.Name)
			end
		end
	end
	return p_cmds
end

-- everything a panel needs to list and run the player's commands, in one request
module.GetCommandCatalog = function(plr:Player)
	local catalog = {}
	if plr == nil then return catalog end

	for _,cmdModule in pairs(allCMDS) do
		if module.PlayerCanUseCommand(plr,cmdModule) then
			local info = require(cmdModule)

			local parameters = {}
			for _,entry in ipairs(module.GetOrderedParameters(info)) do
				table.insert(parameters,{
					Name = entry.Name;
					Description = entry.Info.Description;
					Required = entry.Info.Required == true;
					Class = entry.Info.Class;
					LayoutOrder = entry.Info.LayoutOrder;
				})
			end

			local aliases = {}
			if typeof(info.Aliases) == "table" then
				for _,alias in ipairs(info.Aliases) do
					table.insert(aliases,tostring(alias))
				end
			end

			table.insert(catalog,{
				Name = cmdModule.Name;
				Description = info.CommandDescription or "";
				CrossServer = module.IsCrossServerCommand(cmdModule,info);
				Aliases = aliases;
				Parameters = parameters;
			})
		end
	end

	table.sort(catalog,function(a,b) return a.Name < b.Name end)
	return catalog
end

----------------------------------------------------------------


module.GetHighestRank = function()
	local rankName,rankId,rankColour,canUsePanel,isstaffrank = nil,-math.huge,nil,nil,false
	for n,r in pairs(SETTINGS.Ranks) do
		if r.RankId > rankId then
			rankName = n
			rankId = r.RankId
			rankColour = r.RankColour
			canUsePanel = r.CanUsePanel
			isstaffrank = true and r.IsStaffRank or false
		end
	end
	return rankName,rankId,rankColour,canUsePanel,isstaffrank
end

module.GetLowestRank = function()
	local rankName,rankId,rankColour,canUsePanel,isstaffrank = nil,math.huge,nil,nil,false
	for n,r in pairs(SETTINGS.Ranks) do
		if r.RankId < rankId then
			rankName = n
			rankId = r.RankId
			rankColour = r.RankColour
			canUsePanel = r.CanUsePanel
			isstaffrank = true and r.IsStaffRank or false
		end
	end
	return rankName,rankId,rankColour,canUsePanel,isstaffrank
end

module.FindRank = function(rank_id,rank_name)
	local rankName,rankId,rankColour,canUsePanel,isstaffrank = nil,nil,nil,nil,false
	rank_id = tonumber(tostring(rank_id))
	if rank_id then

		for n,r in pairs(SETTINGS.Ranks) do
			if rank_id == r.RankId then
				rankId = r.RankId
				rankName = n
				rankColour = r.RankColour
				canUsePanel = r.CanUsePanel
				isstaffrank = true and r.IsStaffRank or false
				return rankName,rankId,rankColour,canUsePanel,isstaffrank
			end
		end
	end
	if rank_name then

		for n,r in pairs(SETTINGS.Ranks) do
			if string.lower(n) == string.lower(tostring(rank_name)) then
				rankId = r.RankId
				rankName = n
				rankColour = r.RankColour
				canUsePanel = r.CanUsePanel
				isstaffrank = true and r.IsStaffRank or false
				break
			end
		end

	end

	return rankName,rankId,rankColour,canUsePanel,isstaffrank
end
-----------------------------------------------------------------------------------

-- returns the stored value (nil when the key is empty) and whether the read itself succeeded. What this server read in the
-- last 4 seconds comes from Roblox's cache, unless it has to be upToDate: for what other servers may have just changed.
module.GetDataFromDDS = function(key,datastore:DataStore,upToDate:boolean?)
	local attempt_limit,current_tries,result,succeeded = 3,0,nil,false
	local options = nil
	if upToDate then
		options = Instance.new("DataStoreGetOptions")
		options.UseCache = false
	end
	repeat
		local succ,res = pcall(function()
			return datastore:GetAsync(key,options)
		end)

		if not succ then
			if SETTINGS.EnableDebugComments or SETTINGS.GeneralSettings.EnableDebugComments then
				warn("FAILED TO RETRIEVE DATA FOR THE KEY: "..tostring(key).." TO: "..tostring(datastore).." | RETRYING.....")
			end

		else
			result = res
			succeeded = true
			break
		end
		current_tries += 1
		task.wait(1)
	until current_tries == attempt_limit
	if not succeeded then
		logUtilities.Error("DataStore","Couldn't read from "..tostring(datastore).." after "..attempt_limit.." tries",{
			Print = "debug";
			Details = {key = tostring(key)};
		})
	end
	return result,succeeded
end

-- atomic read-modify-write; transform(oldValue) returns the new value, or nil to leave the entry unchanged
module.UpdateDataInDDS = function(key,datastore:DataStore,transform:(any) -> any)
	local attempt_limit,current_tries = 3,0
	repeat
		local succ,res = pcall(function()
			return datastore:UpdateAsync(key,transform)
		end)

		if succ then
			return res,true
		end

		if SETTINGS.EnableDebugComments or SETTINGS.GeneralSettings.EnableDebugComments then
			warn("FAILED TO UPDATE DATA FOR THE KEY: "..tostring(key).." IN: "..tostring(datastore).." | "..tostring(res))
		end
		current_tries += 1
		task.wait(1)
	until current_tries == attempt_limit
	logUtilities.Error("DataStore","Couldn't update data in "..tostring(datastore).." after "..attempt_limit.." tries",{
		Print = "never"; -- every try was printed above (with EnableDebugComments)
		Details = {key = tostring(key)};
	})
	return nil,false
end

module.SaveDataToDDS = function(key,datastore:DataStore,data)
	local attempt_limit,current_tries,success = 3,0,false
	repeat
		local succ,err = pcall(function()
			datastore:SetAsync(key,data)
		end)

		if not succ then
			if SETTINGS.EnableDebugComments  or SETTINGS.GeneralSettings.EnableDebugComments then
				warn("FAILED TO SAVE DATA FOR THE KEY: "..tostring(key).." TO: "..tostring(datastore).."| RETRYING.....")
			end

		else
			success = true
			if SETTINGS.EnableDebugComments or SETTINGS.GeneralSettings.EnableDebugComments then
				print("SUCCESSFULLY SAVED "..tostring(data).." FOR THE KEY: "..tostring(key).." TO: "..tostring(datastore))
			end
			break
		end
		current_tries += 1
		task.wait()
	until current_tries == attempt_limit
	if not success then
		logUtilities.Error("DataStore","Couldn't save data to "..tostring(datastore).." after "..attempt_limit.." tries",{
			Print = "debug";
			Details = {key = tostring(key)};
		})
	end
end

-----------------------------------------------------------------------------------

module.GetAIResponse = function(plr:Player,prompt:string)
	if not SETTINGS["AI_Services"]["Enabled"] then return "ERROR405" end
	if OpenCloudAPI_Key == nil or OpenCloudAPI_Key == "" or AI_Model == nil or AI_Model == "" or tonumber(tostring(AI_Max_Tokens)) == nil then return nil end
	if plr:GetAttribute("SRX_RANKID") < SETTINGS["AI_Services"]["MinRank"] then return nil end


	local headers = {
		["Content-Type"] = "application/json",
		["Authorization"] = `Bearer {OpenCloudAPI_Key}`
	}



	local body = {
		["model"] = tostring(AI_Model),
		["messages"] = {
			{["role"] = "user", ["content"] = prompt}
		},
		["temperature"] = 0.5,
		["max_tokens"] = tonumber(tostring(AI_Max_Tokens)),
		["top_p"] = 1,
		["frequency_penalty"] = 0.5,
		["presence_penalty"] = 0.0
	}



	local succ,response = pcall(function()
		return HTTP:RequestAsync({
			["Url"] = "https://openrouter.ai/api/v1/chat/completions",
			["Method"] = "POST",
			["Headers"] = headers,
			["Body"] = HTTP:JSONEncode(body)
		})
	end)

	if succ then

		if response["Success"] then
			local data = HTTP:JSONDecode(response["Body"])

			-- models that think first can use up Max_Tokens before they get to the answer: there's no content then
			local aiResponse = data.choices[1].message.content or ""

			if AI_Filter_Messages then
				aiResponse = module.FilterMessage(plr,aiResponse,true)
			end

			return aiResponse
		end
	end


	return nil


end
-----------------------------------------------------------------------------------

module.FindTool = function(toolName:string,forcedLocation)
	local toolObject,fullToolName = nil,nil
	if toolName == nil or toolName == "" then return toolObject,fullToolName end

	if forcedLocation == nil then
		for _,l in pairs(toolLocations) do
			for _,t in pairs(l:GetDescendants()) do
				if t.ClassName == "Tool" and string.match(string.lower(t.Name),string.lower(toolName)) ~= nil then
					toolObject,fullToolName = t,t.Name
					return toolObject,fullToolName
				end
			end
		end
	else
		for _,t in pairs(forcedLocation:GetDescendants()) do
			if t.ClassName == "Tool" and string.match(string.lower(t.Name),string.lower(toolName)) ~= nil then
				toolObject,fullToolName = t,t.Name
				return toolObject,fullToolName
			end
		end
	end

	return toolObject,fullToolName
end

module.FindTheme = function(themeID,themeName)

	local CThemeTable = SETTINGS.ClientThemes

	if CThemeTable == nil and SETTINGS.PanelSettings and SETTINGS.PanelSettings.ClientThemes then
		CThemeTable = SETTINGS.PanelSettings.ClientThemes
	end

	if CThemeTable == nil then return nil end

	if CThemeTable[themeName] ~= nil then return CThemeTable[themeName] end

	for tmName,themeInfo in CThemeTable do
		if themeInfo.ThemeID == themeID then
			return themeInfo
		end
	end

	return nil
end
-----------------------------------------------------------------------------------

module.GetCommandLogs = function(plr:Player)
	if plr:GetAttribute("SRX_CANUSEPANEL") then
		return cmdLogs
	else
		return nil
	end
end

module.AddLogEntry = function(logList:{any},entry)
	table.insert(logList,entry)
	while #logList > MAX_LOG_ENTRIES do
		table.remove(logList,1)
	end
end

-- the security log: players caught spamming the admin system's remotes, or by the anti-exploit
module.AddSecurityLog = function(userId:number,text:string)
	local logEntry = {userId,os.time(),text}
	module.AddLogEntry(securityLogs,logEntry)
	module.FireToPanelUsers("newsecuritylog",logEntry)
end

module.GetSecurityLogs = function(plr:Player)
	if plr:GetAttribute("SRX_CANUSEPANEL") then
		return securityLogs
	else
		return nil
	end
end

-- commands logged in other servers join this server's command log, marked with the server they were run in
crossServer.OnCommandLog(function(entry,fromServer)
	local userId,stamp,commandName = tonumber(entry[1]),tonumber(entry[2]),entry[3]
	if userId == nil or stamp == nil or typeof(commandName) ~= "string" then return end
	local logEntry = {userId,stamp,string.sub(tostring(commandName),1,50),string.sub(tostring(fromServer),1,8)}
	module.AddLogEntry(cmdLogs,logEntry)
	module.FireToPanelUsers("newcmdlog",logEntry)
end)

-- logs and other staff-only panel updates are only sent to players who can open the panel
module.FireToPanelUsers = function(action:string,...)
	for _,p in ipairs(game.Players:GetPlayers()) do
		if p:GetAttribute("SRX_CANUSEPANEL") then
			PanelCSC_Event:FireClient(p,action,...)
		end
	end
end

----------------------------------------------------------------
-- remote rate limiting

local remoteBudgets = {} -- [userId] = { [remoteName] = { Tokens = number, Updated = os.clock() } }
local spamIncidents = {} -- [userId] = the burst of dropped requests currently being tracked
local spamIncidentListeners = {}

local function getRemoteLimitSettings()
	local security = SETTINGS.SecuritySettings
	local limits = typeof(security) == "table" and security.RemoteRateLimits or nil
	if typeof(limits) ~= "table" then limits = {} end

	return {
		Enabled = limits.Enabled ~= false,
		FunctionCalls = math.max(tonumber(limits.FunctionCalls) or 120,1),
		EventCalls = math.max(tonumber(limits.EventCalls) or 40,1),
		Window = math.max(tonumber(limits.Window) or 10,1),
		KickThreshold = math.max(tonumber(limits.KickThreshold) or 0,0),
	}
end

local function reportSpamIncident(userId:number,incident)
	if spamIncidents[userId] == incident then
		spamIncidents[userId] = nil
	end
	for _,listener in ipairs(spamIncidentListeners) do
		task.spawn(listener,incident)
	end
end

-- listener(incident) is called once per burst with { userId, username, remote, action, count, windowSeconds, firstAt, lastAt, kicked }
module.AddSpamIncidentListener = function(listener:(any) -> ())
	table.insert(spamIncidentListeners,listener)
end

-- returns false when the player has used up their request budget for this remote (the request should be dropped)
module.ConsumeRemoteBudget = function(plr:Player,remoteName:string,action:any):boolean
	local limits = getRemoteLimitSettings()
	if not limits.Enabled or plr == nil then return true end

	local capacity = remoteName == "CSC_Event" and limits.EventCalls or limits.FunctionCalls
	local now = os.clock()

	local budgets = remoteBudgets[plr.UserId]
	if budgets == nil then
		budgets = {}
		remoteBudgets[plr.UserId] = budgets
	end

	local budget = budgets[remoteName]
	if budget == nil then
		budget = {Tokens = capacity, Updated = now}
		budgets[remoteName] = budget
	end

	budget.Tokens = math.min(capacity,budget.Tokens + (now - budget.Updated) * (capacity / limits.Window))
	budget.Updated = now

	if budget.Tokens >= 1 then
		budget.Tokens -= 1
		return true
	end

	local unixNow = os.time()
	local incident = spamIncidents[plr.UserId]
	if incident == nil then
		incident = {
			userId = plr.UserId;
			username = plr.Name;
			remote = remoteName;
			action = string.sub(string.lower(tostring(action)),1,40);
			count = 0;
			windowSeconds = limits.Window;
			firstAt = unixNow;
			lastAt = unixNow;
			kicked = false;
			lastClock = now;
		}
		spamIncidents[plr.UserId] = incident
	end

	incident.count += 1
	incident.lastAt = unixNow
	incident.lastClock = now

	if limits.KickThreshold > 0 and incident.count >= limits.KickThreshold and not incident.kicked then
		incident.kicked = true
		-- the action is whatever the client sent, so it stays out of the log every staff member sees (the experience's
		-- owner sees it in the spam reports)
		logUtilities.Moderation({
			Kind = "auto-kick";
			Source = "system";
			Target = plr;
			Message = plr.Name .. " was kicked for sending too many requests to " .. remoteName;
			Details = {remote = remoteName, count = incident.count, windowSeconds = incident.windowSeconds};
		})
		task.defer(function()
			plr:Kick("You were removed from the server for sending too many requests.")
		end)
	end

	return false
end

module.ClearRemoteBudget = function(plr:Player)
	if plr == nil then return end
	remoteBudgets[plr.UserId] = nil
	local incident = spamIncidents[plr.UserId]
	if incident then
		reportSpamIncident(plr.UserId,incident)
	end
end

-- a burst is reported once it has been quiet for 10 seconds, or every minute while it keeps going
task.spawn(function()
	while true do
		task.wait(5)
		local now,unixNow = os.clock(),os.time()
		for userId,incident in pairs(spamIncidents) do
			if now - incident.lastClock >= 10 or unixNow - incident.firstAt >= 60 then
				reportSpamIncident(userId,incident)
			end
		end
	end
end)

module.AddSpamIncidentListener(function(incident)
	local security = SETTINGS.SecuritySettings
	if typeof(security) == "table" and security.ReportSpam == false then return end

	-- what the requests were stays out of it: that's whatever the player sent
	local times = incident.count.." request"..(if incident.count == 1 then "" else "s")
	module.AddSecurityLog(incident.userId,"Spam: sent "..times.." too many to "..incident.remote..(if incident.kicked then ", kicked" else ""))

	local webhookSettings = SETTINGS.WebhookSettings and SETTINGS.WebhookSettings.SECURITY_LOGS
	if typeof(webhookSettings) == "table" and webhookSettings.Enabled then
		webhookUtilities.SendLog(webhookSettings.WebhookLink,webhookUtilities.FormatSpamIncidentWebhook(incident))
	end
end)

----------------------------------------------------------------
-- how many seconds players wait between two help tickets: staff read them in the game, so it's never less than TEXT_COOLDOWN
module.GetHelpTicketCooldown = function():number
	local helpTicketSettings = SETTINGS.HelpTickets or SETTINGS.AdministrativeSettings.HelpTickets
	local configured = typeof(helpTicketSettings) == "table" and tonumber(helpTicketSettings.Cooldown) or 0
	return math.max(configured,TEXT_COOLDOWN)
end
module.SubmitHelpTicket = function(plr:Player,target:string,reason:string,evidence:string,notes:string)
	local helpTicketSettings = SETTINGS.HelpTickets or SETTINGS.AdministrativeSettings.HelpTickets
	if helpTicketSettings ~= nil and helpTicketSettings.Enabled then
		if plr and target then
			-- 1000 characters, like in the ticket window
			local function cleanText(value)
				if value == nil or (typeof(value) ~= "string" and typeof(value) ~= "number") or tostring(value) == "" then
					return "N/A"
				end
				local text = crossServer.Clip(tostring(value),2000)
				local length = utf8.len(text)
				if length == nil then return "N/A" end
				return if length > 1000 then string.sub(text,1,utf8.offset(text,1001) - 1) else text
			end
			local function tell(message)
				CSC_Event:FireClient(plr,"NOTIFICATION","HELP TICKET",message)
			end
			local function allowAnotherIn(seconds)
				ticketCooldownTracker[plr.UserId] = os.clock() + seconds
			end

			for userId,at in pairs(ticketCooldownTracker) do
				if os.clock() >= at then
					ticketCooldownTracker[userId] = nil
				end
			end
			local nextAt = ticketCooldownTracker[plr.UserId]
			if nextAt == math.huge then return end -- the one before this is still being sent
			if nextAt then
				local left = math.ceil(nextAt - os.clock())
				tell("You can send another ticket in "..left.." second"..(if left == 1 then "" else "s")..", so this one wasn't sent.")
				return
			end

			reason = cleanText(reason)
			evidence = cleanText(evidence)
			notes = cleanText(notes)

			target = string.sub(tostring(target),1,50)

			-- (before anything that takes a moment, or tickets sent at once would all get through)
			ticketCooldownTracker[plr.UserId] = math.huge

			local succ,uid = pcall(function()
				return game.Players:GetUserIdFromNameAsync(target)
			end)
			if succ == false or uid == nil then
				ticketCooldownTracker[plr.UserId] = nil
				tell("There's no player with that username, so your ticket wasn't sent.")
				return nil
			end
			local targetUID = uid

			local succ2,targPlrObj = pcall(function()
				return game.Players:GetPlayerByUserId(targetUID)
			end)


			if targetUID then
				-- (they may have sent one in another server a moment ago)
				local ticketLogs = SETTINGS.WebhookSettings.HELP_TICKET_LOGS
				local refused,wait,isLost = require(UTILITIES.TicketUtilities).Open(plr,targetUID,target,reason,evidence,notes)
				-- (one that couldn't be saved still gets to the staff through the webhook)
				if refused and not (isLost and typeof(ticketLogs) == "table" and ticketLogs.Enabled) then
					allowAnotherIn(wait or 10)
					tell(refused)
					return
				end

				allowAnotherIn(module.GetHelpTicketCooldown())
				logUtilities.HelpTicket(plr,target,targetUID,reason,evidence,notes)

				if succ2 then
					SSC_Event:Fire("CREATEHELPREQ",targPlrObj)
				end
				task.defer(function()
					if SETTINGS["WebhookSettings"]["HELP_TICKET_LOGS"]["Enabled"] then
						webhookUtilities.SendLog(
							SETTINGS["WebhookSettings"]["HELP_TICKET_LOGS"]["WebhookLink"],
							webhookUtilities.FormatHelpTicketWebhook(plr,target,targetUID,reason,evidence,notes)
						)
					end
				end)
			end


		end
	end
end
----------------------------------------------------------------
module.GenerateRequestID = function()
	return HTTP:GenerateGUID(false)
end

module.GenerateRequest = function(actionName:string,parameters:table,functionThread)
	if actionName and parameters and typeof(parameters) == 'table' then
		local newReqID = ""

		while true do
			task.wait(1)
			newReqID = module.GenerateRequestID()
			local idExists = SSC_Func:Invoke("CHECKIFREQIDEXISTS",newReqID)
			if not idExists then break end
		end

		local reqBody = {
			["RequestID"] = newReqID;
			["Parameters"] = parameters;
			["FunctionThread"] = functionThread;
			["ActionID"] = actionName;
		}
		SSC_Event:Fire("createreq",reqBody)

	end
end
----------------------------------------------------------------
module.ServerTimeUpdate = function()
	serverUptime += 1
	task.delay(1,module.ServerTimeUpdate)
end

module.GetServerTime = function()
	return serverUptime
end
----------------------------------------------------------------

return module
