--[[
	Reaches players in the experience's other servers, through MessagingService.

	Send(kind, userId, data) does one of the actions below to a player wherever they are: straight away when they're in
	this server, otherwise in the server they're in, which answers back. It returns
	  "done", result       it was done
	  "failed", problem    it couldn't be done (an SRX status, like "TARGET RANK IS TOO HIGH" from their server)
	  "notfound"           no server answered in time, so they're not in a server
	  "unreachable"        the other servers couldn't be reached

	Command log entries are shared with every server too (ShareCommandLog / OnCommandLog), so the panel's command log
	shows the commands run in any server. Share / OnShared do the same for other things the panels show, like help tickets.
]]
local module = {}
----------------------------------------------------------------
repeat task.wait() until _G.SRX_ADMINSYS ~= nil
local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))
repeat task.wait() until _G.SRX_EVENTS ~= nil
local EVENTS = _G.SRX_EVENTS
repeat task.wait() until _G.SRX_UTILITIES ~= nil
local UTILITIES = _G.SRX_UTILITIES
----------------------------------------------------------------
local logUtil = require(UTILITIES.LogUtilities)
----------------------------------------------------------------
local Players = game:GetService("Players")
local MessagingService = game:GetService("MessagingService")
local HttpService = game:GetService("HttpService")
----------------------------------------------------------------
local CSC_Event = EVENTS:WaitForChild("CSC_Event")
----------------------------------------------------------------
local TOPIC = "SRX_CROSSSERVER"
local MAX_MESSAGE_BYTES = 900 -- MessagingService messages can be up to 1 kB
local MAX_TEXT_BYTES = 500
-- tells this server's messages apart from the others' (JobId is empty in Studio)
local jobId = if game.JobId ~= "" then game.JobId else HttpService:GenerateGUID(false)

-- PlayerUtilities and ServerUtilities require this module, so they're only required once they're needed
local function playerUtil()
	return require(UTILITIES.PlayerUtilities)
end
local function serverUtil()
	return require(UTILITIES.ServerUtilities)
end
local function ticketUtil()
	return require(UTILITIES.TicketUtilities)
end

local waiting = {} -- [request id] = function(answer)
local handled = {} -- [request id] = os.clock() when it was done here, as messages can arrive more than once
local commandLogListeners = {}
local sharedListeners = {} -- [kind] = {callback, ...}
local started = false
----------------------------------------------------------------

-- how long to wait for the player's server to answer (the RequestTimeout setting, at most 5 seconds)
local function answerTimeout():number
	local general = SETTINGS.GeneralSettings
	local configured = tonumber(SETTINGS.RequestTimeout or (typeof(general) == "table" and general.RequestTimeout or nil))
	return math.clamp(configured or 5,1,5)
end

-- text cut to maxBytes without splitting a character
module.Clip = function(text:string,maxBytes:number):string
	if #text <= maxBytes then return text end
	local ok,stop = pcall(function()
		local last = 0
		for position in utf8.codes(text) do
			if position - 1 > maxBytes then break end
			last = position - 1
		end
		return last
	end)
	return string.sub(text,1,if ok then stop else maxBytes)
end

-- text cut so it takes up to maxBytes in a message, where quotes, line breaks and the like take more than one
module.FitText = function(text:string,maxBytes:number):string
	local fitted = module.Clip(text,maxBytes)
	while #fitted > 0 and #HttpService:JSONEncode(fitted) - 2 > maxBytes do
		fitted = module.Clip(fitted,math.floor(#fitted * 0.8))
	end
	return fitted
end

local function escapeRichText(text:string):string
	return (string.gsub(text,"[<>&\"']",{["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ['"'] = "&quot;", ["'"] = "&apos;"}))
end
module.EscapeRichText = escapeRichText

local function textOr(value:any,default:string):string
	if typeof(value) == "string" and value ~= "" then
		return module.Clip(value,MAX_TEXT_BYTES)
	end
	return default
end

-- why someone with actorRank can't do this to the target, or nil when they can. The rules of commands in-game: "same"
-- means the target's rank can't be higher than theirs, "lower" that it has to be lower, "any" that it doesn't matter.
local function rankProblem(target:Player,actorRank:any,rule:any):string?
	if rule == "any" then return nil end
	local targetRank,rank = tonumber(target:GetAttribute("SRX_RANKID")),tonumber(actorRank)
	if targetRank == nil or rank == nil then
		return "TARGET RANK COULD NOT BE RESOLVED"
	end
	if targetRank > rank or (rule == "lower" and targetRank == rank) then
		return "TARGET RANK IS TOO HIGH"
	end
	return nil
end

----------------------------------------------------------------
-- what can be done to a player in another server. Each runs in the player's server and gets (player, data), where
-- data.actor is the staff member's user id, data.rank their rank id and data.rule the rank rule (see rankProblem).
-- Returns true (and a result), or false and an SRX status.

local handlers = {}

handlers.kick = function(target:Player,data)
	local problem = rankProblem(target,data.rank,data.rule)
	if problem then return false,problem end
	local reason = textOr(data.text,"N/A")
	task.defer(function()
		playerUtil().RecordPlayerInfraction(target.UserId,{
			StaffMemberID = tonumber(data.actor);
			InfractionType = "Kick";
			Reason = reason;
			Duration = "Not Applicable";
		})
		target:Kick(reason)
	end)
	return true
end

handlers.warn = function(target:Player,data)
	local problem = rankProblem(target,data.rank,data.rule)
	if problem then return false,problem end
	local reason = textOr(data.text,"N/A")
	CSC_Event:FireClient(target,"Warn",tonumber(data.actor),reason)
	task.defer(function()
		playerUtil().RecordPlayerInfraction(target.UserId,{
			StaffMemberID = tonumber(data.actor);
			InfractionType = "Warn";
			Reason = reason;
			Deletable = true;
			Duration = "Not Applicable";
		})
	end)
	return true
end

handlers.mute = function(target:Player,data)
	local problem = rankProblem(target,data.rank,data.rule)
	if problem then return false,problem end
	if target:GetAttribute("SRX_MUTED") == true then
		return false,"TARGET IS ALREADY MUTED"
	end
	target:SetAttribute("SRX_MUTED",true)
	return true
end

handlers.unmute = function(target:Player,data)
	local problem = rankProblem(target,data.rank,data.rule)
	if problem then return false,problem end
	if target:GetAttribute("SRX_MUTED") ~= true then
		return false,"TARGET IS NOT MUTED"
	end
	target:SetAttribute("SRX_MUTED",false)
	return true
end

handlers.pm = function(target:Player,data)
	local problem = rankProblem(target,data.rank,data.rule)
	if problem then return false,problem end
	if typeof(data.text) ~= "string" or data.text == "" then
		return false,"FAILURE"
	end
	local name = if typeof(data.name) == "string" and string.match(data.name,"^[%w_]+$") then data.name else "Staff"
	local colour = if typeof(data.colour) == "string" and string.match(data.colour,"^%x%x%x%x%x%x$") then data.colour else "FFFFFF"
	local message = "<b><font color='#"..colour.."'>"..name.."</font></b> sent: <br/>"..escapeRichText(module.Clip(data.text,MAX_TEXT_BYTES))
	CSC_Event:FireClient(target,"NOTIFICATION","PRIVATE MESSAGE",message)
	return true
end

-- the staff's answer to a help ticket they sent
handlers.ticketanswer = function(target:Player,data)
	if ticketUtil().Deliver(target,data) then return true end
	return false,"FAILURE"
end

-- like the SetRank command: the target's rank can't be higher than theirs (or as high, with rule "lower": RequireLowerRank
-- on SetRank's TARGET), and the new rank has to be lower than theirs
handlers.setrank = function(target:Player,data)
	local rankName,rankId = serverUtil().FindRank(data.rankId)
	if rankId == nil then
		return false,"RANK DOES NOT EXIST"
	end
	local actorRank = tonumber(data.rank)
	if actorRank == nil or rankId >= actorRank then
		return false,"RANK MUST BE LOWER THAN YOURS"
	end
	local problem = rankProblem(target,actorRank,if data.rule == "lower" then "lower" else "same")
	if problem then return false,problem end
	-- it comes from another server or the web panel, so it counts everywhere (even when this is a private server)
	playerUtil().SetPlayerRank(target,rankId,true)
	return true,{rankId = rankId, rankName = rankName}
end

----------------------------------------------------------------

local function run(kind:string,target:Player,data):(string,any)
	local handler = handlers[kind]
	if handler == nil then
		return "failed","FAILURE"
	end
	local ok,worked,detail = pcall(handler,target,data)
	if not ok then
		logUtil.Error("CrossServer","Couldn't "..kind.." "..target.Name..": "..tostring(worked),{Print = "debug"})
		return "failed","FAILURE"
	end
	if worked then
		return "done",detail
	end
	return "failed",if typeof(detail) == "string" then detail else "FAILURE"
end

-- false and why when the message couldn't be sent: "too long", or "unreachable"
local function publish(message):(boolean,string?)
	local encodedOk,encoded = pcall(function()
		return HttpService:JSONEncode(message)
	end)
	if not encodedOk or #encoded > MAX_MESSAGE_BYTES then
		return false,"too long"
	end
	local sent,problem = pcall(function()
		MessagingService:PublishAsync(TOPIC,encoded)
	end)
	if not sent then
		logUtil.Warn("CrossServer","Couldn't reach the other servers: "..tostring(problem),{Print = "debug"})
		return false,"unreachable"
	end
	return true
end

module.Send = function(kind:string,userId:number,data:{[string]:any}?):(string,any)
	data = data or {}
	local target = Players:GetPlayerByUserId(userId)
	if target then
		return run(kind,target,data)
	end

	local id = HttpService:GenerateGUID(false)
	local answer = nil
	waiting[id] = function(message)
		answer = message
	end
	local sent,problem = publish({t = "run", id = id, kind = kind, user = userId, data = data, from = jobId})
	if not sent then
		waiting[id] = nil
		if problem == "too long" then
			return "failed","MESSAGE IS TOO LONG"
		end
		return "unreachable",nil
	end
	local deadline = os.clock() + answerTimeout()
	while answer == nil and os.clock() < deadline do
		task.wait(0.05)
	end
	waiting[id] = nil
	if answer == nil then
		return "notfound",nil
	end
	if answer.ok == true then
		return "done",answer.result
	end
	return "failed",if typeof(answer.problem) == "string" then string.sub(answer.problem,1,200) else "FAILURE"
end

----------------------------------------------------------------
-- the command log of every server

module.ShareCommandLog = function(entry:{any})
	task.spawn(publish,{t = "log", entry = {entry[1],entry[2],entry[3]}, from = jobId})
end

-- callback(entry, fromServerId) for each command logged in another server
module.OnCommandLog = function(callback:({any},string) -> ())
	table.insert(commandLogListeners,callback)
end

-- tells the other servers something of `kind`. What doesn't fit in a message, or can't be sent, is left out.
module.Share = function(kind:string,data:{[string]: any})
	task.spawn(publish,{t = "share", kind = kind, data = data, from = jobId})
end

-- callback(data) for everything of `kind` the other servers share
module.OnShared = function(kind:string,callback:({[string]: any}) -> ())
	sharedListeners[kind] = sharedListeners[kind] or {}
	table.insert(sharedListeners[kind],callback)
end

----------------------------------------------------------------

local function onMessage(packet)
	local ok,message = pcall(function()
		return HttpService:JSONDecode(packet.Data)
	end)
	-- this server's own messages were already handled here (and SRX always says which server a message is from)
	if not ok or typeof(message) ~= "table" or typeof(message.from) ~= "string" or message.from == jobId then return end

	if message.t == "run" then
		local target = Players:GetPlayerByUserId(tonumber(message.user) or 0)
		if target == nil or typeof(message.id) ~= "string" or typeof(message.kind) ~= "string" then return end
		for id,at in pairs(handled) do
			if os.clock() - at > 120 then
				handled[id] = nil
			end
		end
		if handled[message.id] then return end
		handled[message.id] = os.clock()
		local outcome,detail = run(message.kind,target,if typeof(message.data) == "table" then message.data else {})
		local done = outcome == "done"
		publish({
			t = "answer";
			id = message.id;
			ok = done;
			result = if done then detail else nil;
			problem = if done then nil else detail;
			from = jobId;
		})
	elseif message.t == "answer" then
		local callback = typeof(message.id) == "string" and waiting[message.id] or nil
		if callback then
			waiting[message.id] = nil
			callback(message)
		end
	elseif message.t == "log" and typeof(message.entry) == "table" then
		local from = tostring(message.from or "")
		for _,callback in ipairs(commandLogListeners) do
			task.spawn(callback,message.entry,from)
		end
	elseif message.t == "share" and typeof(message.data) == "table" then
		for _,callback in ipairs(sharedListeners[message.kind] or {}) do
			task.spawn(callback,message.data)
		end
	end
end

-- SubscribeAsync can fail or hang (it never returns in unpublished places), so it never holds up the admin system
module.Start = function()
	if started then return end
	started = true
	task.spawn(function()
		local ok,problem = pcall(function()
			MessagingService:SubscribeAsync(TOPIC,onMessage)
		end)
		if not ok then
			logUtil.Warn("CrossServer","Couldn't listen to the other servers, so commands can't reach players in them: "..tostring(problem),{Print = "debug"})
		end
	end)
end

return module
