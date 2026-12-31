--[[
	Staff alerts: messages on Discord about what staff should look at right away (STAFF_ALERTS in WebhookSettings).

	With a Discord channel connected on the web panel, the web panel sends them, with buttons that work right in Discord.
	Otherwise they go to STAFF_ALERTS.WebhookLink, with links that open the web panel instead: Discord only allows working
	buttons in messages of an app.
]]

local module = {}
----------------------------------------------------------------
repeat task.wait() until _G.SRX_ADMINSYS ~= nil
local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))
repeat task.wait() until _G.SRX_UTILITIES ~= nil
local UTILITIES = _G.SRX_UTILITIES
----------------------------------------------------------------
local serverUtil = require(UTILITIES.ServerUtilities)
local playerUtil = require(UTILITIES.PlayerUtilities)
local ticketUtil = require(UTILITIES.TicketUtilities)
local webhookUtil = require(UTILITIES.WebhookUtilities)
local webUtil = require(UTILITIES.WebUtilities)
local crossServer = require(UTILITIES.CrossServerUtilities)
local logUtil = require(UTILITIES.LogUtilities)
----------------------------------------------------------------
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local RunService = game:GetService("RunService")
----------------------------------------------------------------
local AGAIN_AFTER = 600 -- seconds until someone who keeps getting caught (or asking for help) is worth another alert
local WAIT_FOR_WEB = 60 -- how long alerts wait to hear whether the web panel takes them, right after the server started
local MAX_WAITING = 20
local MAX_MENTIONS = 20

local alertedAt:{[string]: number} = {} -- [user id|what about] = os.clock()
local waiting = {} -- alerts that wait for the web panel
local started = false
local toldNowhere = false
----------------------------------------------------------------

local function alertSettings():any
	local webhooks = SETTINGS.WebhookSettings
	local settings = if typeof(webhooks) == "table" then webhooks.STAFF_ALERTS else nil
	return if typeof(settings) == "table" and settings.Enabled == true then settings else nil
end

-- false when someone was alerted about for the same thing a moment ago
local function isNews(userId:number,about:string):boolean
	local now = os.clock()
	for key,at in pairs(alertedAt) do
		if now - at >= AGAIN_AFTER then
			alertedAt[key] = nil
		end
	end
	local key = userId.."|"..about
	if alertedAt[key] then return false end
	alertedAt[key] = now
	return true
end

local function idList(ids:any):{string}
	local list = {}
	for _,id in ipairs(if typeof(ids) == "table" then ids else {}) do
		id = if typeof(id) == "number" then string.format("%.0f",id) else tostring(id)
		if string.match(id,"^%d+$") and #list < MAX_MENTIONS then
			table.insert(list,id)
		end
	end
	return list
end

local function hasWebhookLink(settings:any):boolean
	return typeof(settings.WebhookLink) == "string" and settings.WebhookLink ~= ""
end

local function toWebhook(settings:any,alert:any)
	local link = settings.WebhookLink
	if hasWebhookLink(settings) then
		webhookUtil.SendLog(link,webhookUtil.FormatAlertWebhook(alert,webUtil.GetPanelLink))
	elseif not toldNowhere then
		toldNowhere = true
		logUtil.Warn("Alerts","WebhookSettings.STAFF_ALERTS is on, but there's nowhere to send alerts: connect a Discord channel on the web panel (Settings > Discord alerts), or set its WebhookLink.")
	end
end

-- hands an alert to the web panel or the webhook. False while it's not clear yet which one it is.
local function send(alert:any):boolean
	local settings = alertSettings()
	if settings == nil then return true end
	-- while the web panel can't be reached, the webhook gets it. Without one, it waits.
	local taken = webUtil.SendAlert(alert,if hasWebhookLink(settings) then function()
		toWebhook(settings,alert)
	end else nil)
	if taken == nil then return false end
	if not taken then
		task.spawn(toWebhook,settings,alert)
	end
	return true
end

local function deliver(alert:any)
	if send(alert) then return end
	table.insert(waiting,alert)
	while #waiting > MAX_WAITING do
		table.remove(waiting,1)
	end
	if #waiting > 1 then return end
	task.spawn(function()
		local deadline = os.clock() + WAIT_FOR_WEB
		while #waiting > 0 do
			task.wait(2)
			if os.clock() >= deadline then
				local settings = alertSettings()
				for _,late in ipairs(waiting) do
					if settings then
						task.spawn(toWebhook,settings,late)
					end
				end
				table.clear(waiting)
			elseif send(waiting[1]) then
				table.remove(waiting,1)
			end
		end
	end)
end

-- kind: "anti-exploit", "spam", "ticket" or "help-request"; user: {UserId, Username}, who it's about
local function alertAbout(kind:string,user:any,text:string,more:{[string]: any}?)
	local settings = alertSettings()
	if settings == nil then return end
	local mentions = if typeof(settings.Mentionable_Ids) == "table" then settings.Mentionable_Ids else {}
	local alert = {
		id = HttpService:GenerateGUID(false);
		kind = kind;
		at = os.time();
		colour = "#"..(if typeof(settings.EmbedColour) == "Color3" then settings.EmbedColour else Color3.fromRGB(255,77,79)):ToHex();
		user = {userId = user.UserId, username = user.Username};
		text = crossServer.Clip(text,500);
		server = {
			jobId = if game.JobId ~= "" then game.JobId else "studio";
			placeId = game.PlaceId;
			players = #Players:GetPlayers();
			private = game.PrivateServerId ~= "";
		};
		mentions = {roles = idList(mentions.Roles), users = idList(mentions.Users)};
	}
	for key,value in pairs(more or {}) do
		alert[key] = value
	end
	deliver(alert)
end

----------------------------------------------------------------
-- what there are alerts about

local function wants(name:string):boolean
	local settings = alertSettings()
	return settings ~= nil and settings[name] ~= false
end

-- info is what LogUtilities.Security got from the anti-exploit
local function onSecurity(info:any)
	if info.Kind ~= "anti-exploit" or not wants("Security") then return end
	local plr = info.Actor
	if typeof(plr) ~= "Instance" then return end
	local details = if typeof(info.Details) == "table" then info.Details else {}
	local action = tostring(details.action or "only logged")
	-- someone who gets removed after they were only noticed is worth another one
	local removed = string.find(action,"kick",1,true) ~= nil or string.find(action,"ban",1,true) ~= nil
	if not isNews(plr.UserId,if removed then "removed" else "caught") then return end
	alertAbout("anti-exploit",{UserId = plr.UserId, Username = plr.Name},tostring(info.Message),{
		check = tostring(details.check or "");
		action = action;
		count = math.max(1,math.floor(tonumber(info.Count) or 1));
	})
end

local function onSpam(incident:any)
	local security = SETTINGS.SecuritySettings
	if typeof(security) == "table" and security.ReportSpam == false then return end
	if not wants("Security") or not isNews(incident.userId,"spam") then return end
	local times = incident.count.." request"..(if incident.count == 1 then "" else "s")
	alertAbout("spam",{UserId = incident.userId, Username = incident.username},incident.username.." sent the admin system "..times.." too many"..(if incident.kicked then " and was kicked" else "")..".")
end

local function onTicket(op:string,ticket:any)
	if op ~= "new" or not wants("HelpTickets") then return end
	alertAbout("ticket",{UserId = ticket.TargetId, Username = ticket.TargetName},ticket.Username.." reported "..ticket.TargetName..".",{
		ticket = {
			id = ticket.Id;
			userId = ticket.UserId;
			username = ticket.Username;
			reason = ticket.Reason;
			evidence = ticket.Evidence;
			notes = ticket.Notes;
		};
	})
end

local function onHelpRequest(plr:Player)
	if not wants("HelpRequests") or playerUtil.GetStaffCount() > 0 or not isNews(plr.UserId,"help") then return end
	alertAbout("help-request",{UserId = plr.UserId, Username = plr.Name},plr.Name.." asked for help, and there are no staff in their server.")
end

module.Start = function()
	if started or alertSettings() == nil then return end
	started = true
	-- Studio tests aren't worth waking anyone up for, unless the web panel is meant to be tested there too
	local web = SETTINGS.WebSettings
	if RunService:IsStudio() and not (typeof(web) == "table" and web.EnableInStudio == true) then return end
	logUtil.AddListener("Security",onSecurity)
	logUtil.AddListener("HelpRequest",onHelpRequest)
	serverUtil.AddSpamIncidentListener(onSpam)
	ticketUtil.OnChange(onTicket)
end

return module
