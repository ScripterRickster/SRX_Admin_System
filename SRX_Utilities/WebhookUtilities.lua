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

local module = {}

local logUtil = require(UTILITIES.LogUtilities)

----------------------------------------------------------------
local HTTP = game:GetService("HttpService")
local MPS = game:GetService("MarketplaceService")
local GS = game:GetService("GroupService")
local RunService = game:GetService("RunService")
----------------------------------------------------------------
local serverID = game.JobId
if game.PrivateServerId ~= "" then
	serverID = game.PrivateServerId
end

if RunService:IsStudio() then
	serverID = "STUDIO SERVER | NO SERVER ID IS AVAILABLE"
end

local serverType = "REGULAR"
if game.PrivateServerId ~= "" then
	serverType = "VIP"
end

-- the user that owns the experience: its creator, or the owner of the group that owns it
local gameOwnerId = 0
local ownerGroupName = nil

if game.CreatorType == Enum.CreatorType.Group then
	local succ,groupInfo = pcall(function()
		return GS:GetGroupInfoAsync(game.CreatorId)
	end)
	if succ and groupInfo then
		ownerGroupName = groupInfo.Name
		if groupInfo.Owner then
			gameOwnerId = tonumber(groupInfo.Owner.Id) or 0
		end
	end
else
	gameOwnerId = tonumber(game.CreatorId) or 0
end

if gameOwnerId == 0 and game.PlaceId ~= 0 and game.CreatorType ~= Enum.CreatorType.Group then
	local succ,placeInfo = pcall(function()
		return MPS:GetProductInfoAsync(game.PlaceId,Enum.InfoType.Asset)
	end)
	if succ and placeInfo and placeInfo.Creator then
		gameOwnerId = tonumber(placeInfo.Creator.CreatorTargetId) or 0
	end
end

-- in private servers the "server owner" is the private server's owner
local serverOwner = gameOwnerId
if game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0 then
	serverOwner = game.PrivateServerOwnerId
end

local sOwner = "UNKNOWN SERVER OWNER"

if game.CreatorType == Enum.CreatorType.Group and ownerGroupName ~= nil then
	sOwner = "["..ownerGroupName.."](https://www.roblox.com/groups/"..game.CreatorId..")"
elseif serverOwner ~= 0 then
	local succ,ownerName = pcall(function()
		return game.Players:GetNameFromUserIdAsync(serverOwner)
	end)
	if succ and ownerName then
		sOwner = "["..ownerName.."](https://www.roblox.com/users/"..serverOwner.."/profile)"
	end
end

if sOwner == "UNKNOWN SERVER OWNER" then
	logUtil.Warn("Core","Roblox didn't return the experience's creator, so the admin system may have some issues (like finding the game's owner)",{Print = "debug"})
end

local experienceName = "UNKNOWN EXPERIENCE"
if game.PlaceId ~= 0 then
	pcall(function()
		experienceName = MPS:GetProductInfoAsync(game.PlaceId,Enum.InfoType.Asset).Name
	end)
end


module.getServerInfo = function()
	return serverType,serverID,sOwner,serverOwner
end

module.getGameOwnerId = function()
	return gameOwnerId
end

module.getExperienceName = function()
	return experienceName
end

module.getServerLink = function()
	return tostring(serverID)..'\n[Join This Server](https://www.roblox.com/games/start?placeId='..tostring(game.PlaceId)..'&gameInstanceId='..tostring(game.JobId)..')'
end

module.getTimeStampForDiscordEmbeds = function()
	local ct = os.time(os.date("!*t"))
	return "<t:"..ct..":F>"
end

----------------------------------------------------------------

local SSC_Func = EVENTS:WaitForChild("SSC_Func")
----------------------------------------------------------------

local commandEmbedColour = SETTINGS["WebhookSettings"]["COMMANDS"]["EmbedColour"]
local dev_consoleEmbedColour = SETTINGS["WebhookSettings"]["DEV_CONSOLE"]["EmbedColour"]
local infractionEmbedColour = SETTINGS["WebhookSettings"]["INFRACTION_LOGS"]["EmbedColour"]
local join_logEmbedColour = SETTINGS["WebhookSettings"]["JOIN_LOGS"]["EmbedColour"]
local chat_logEmbedColour = SETTINGS["WebhookSettings"]["CHAT_LOGS"]["EmbedColour"]
local helpTicketEmbedColour = SETTINGS["WebhookSettings"]["HELP_TICKET_LOGS"]["EmbedColour"]

-- SECURITY_LOGS was added in v3, so settings files from older versions may not have it
local securityLogSettings = SETTINGS["WebhookSettings"]["SECURITY_LOGS"]
local securityEmbedColour = Color3.fromRGB(255,77,79)
if typeof(securityLogSettings) == "table" and typeof(securityLogSettings.EmbedColour) == "Color3" then
	securityEmbedColour = securityLogSettings.EmbedColour
end

----------------------------------------------------------------
module.FormatWebhookMentionableIDs = function(webhookClass)
	local res = ""
	local webhookSettings = SETTINGS["WebhookSettings"][webhookClass]
	if typeof(webhookSettings) == "table" and typeof(webhookSettings["Mentionable_Ids"]) == "table" then
		local roleIds = webhookSettings["Mentionable_Ids"]["Roles"]
		local userIds = webhookSettings["Mentionable_Ids"]["Users"]
		
		if roleIds ~= nil then
			for _,v in roleIds do
				res = res.."<@&"..tostring(v)..">\n"
			end
		end
		
		if userIds ~= nil then
			for _,v in userIds do
				res = res.."<@"..tostring(v)..">\n"
			end
		end
	end
	return res
end
----------------------------------------------------------------

-- built per log so the date & time field shows when the log was sent rather than when the server started
local function getDefaultFields()
	return {
		{
			["name"] = "DATE & TIME:",
			["value"] = module.getTimeStampForDiscordEmbeds(),
			["inline"] = true
		},

		{
			["name"] = "SERVER ID:",
			["value"] = "``"..serverID.."``",
			["inline"] = true
		},

		{
			["name"] = "SERVER TYPE:",
			["value"] = serverType,
			["inline"] = true
		},

		{
			["name"] = "SERVER OWNER:",
			["value"] = sOwner,
			["inline"] = true
		},

		{
			["name"] = "GAME/EXPERIENCE:",
			["value"] = "["..tostring(experienceName).."](https://www.roblox.com/games/"..game.PlaceId.."/)",
			["inline"] = true
		},
	}
end

----------------------------------------------------------------

module.FormatCommandWebhook = function(command:ModuleScript,args:table)
	if command == nil then return nil end
	local embedDesc = module.FormatWebhookMentionableIDs("COMMANDS")
	local data = {
		["content"] = embedDesc,
		["embeds"] = {{
			["title"] = string.upper(command.Name).." | Command Execution",
			["description"] = "More Information Below:",
			["type"] = "rich",
			["color"] = tonumber(commandEmbedColour:ToHex(),16),
			["fields"] = {

			}
		}}
	}

	local cmd = require(command)

	for idx,v in pairs(args) do

		local value = tostring(v)

		if string.lower(idx) ~= "executor" then
			local param_type = cmd["Parameters"][idx]["Class"]
			if string.lower(tostring(param_type)) == "user" then
				local isValid,userID,target = SSC_Func:Invoke("GETPLAYER",v)

				if isValid then
					if target then
						value = "["..target.Name.."](https://www.roblox.com/users/"..tostring(target.UserId).."/profile)"
					elseif target == nil and userID ~= nil then
						local username = game.Players:GetNameFromUserIdAsync(tonumber(userID))
						value = "["..username.."](https://www.roblox.com/users/"..tostring(userID).."/profile)"
					end
				end
			end
		else
			if v:IsA("Player") then
				value = "["..v.Name.."](https://www.roblox.com/users/"..tostring(v.UserId).."/profile)"
			end
		end






		table.insert(data["embeds"][1]["fields"],
			{
				["name"] = string.upper(tostring(idx))..":",
				["value"] = value,
				["inline"] = true,
			}
		)
	end

	for _,v in ipairs(getDefaultFields()) do
		table.insert(data["embeds"][1]["fields"],v)
	end

	return data
end

module.FormatDevConsoleLogWebhook = function(command:string)
	command = tostring(command)
	local embedDesc = module.FormatWebhookMentionableIDs("DEV_CONSOLE")
	local data = {

		["content"] = embedDesc,
		["embeds"] = {{
			["title"] = "Developer Console Command Log",
			["description"] = "A command entered within the developer console has been detected and subsequently logged below: ",
			["type"] = "rich",
			["color"] = tonumber(dev_consoleEmbedColour:ToHex(),16),
			["fields"] = {

				{
					["name"] = "COMMAND:",
					["value"] = command,
					["inline"] = true
				},
			}
		}}
	}

	for _,v in ipairs(getDefaultFields()) do
		table.insert(data["embeds"][1]["fields"],v)
	end

	return data
end

module.FormatInfractionLogWebhook = function(targID:number,infracData:table,action:string)
	if tonumber(tostring(targID)) ~= nil and infracData and action then

		-- infractions made by the anti-exploit have no staff member
		local staffMemID = tonumber(infracData["StaffMemberID"])
		local staffMember = "SRX (automatic)"
		if staffMemID then
			staffMember = "["..game.Players:GetNameFromUserIdAsync(staffMemID).."](https://www.roblox.com/users/"..tostring(staffMemID).."/profile)"
		end

		local targName = game.Players:GetNameFromUserIdAsync(tonumber(targID))

		local infracID = infracData["InfractionID"]


		local embedDesc = module.FormatWebhookMentionableIDs("INFRACTION_LOGS")
		
		local data = {

			["content"] = embedDesc,
			["embeds"] = {{
				["title"] = "Infraction Log",
				["description"] = "More Information Below: ",
				["type"] = "rich",
				["color"] = tonumber(infractionEmbedColour:ToHex(),16),
				["footer"] = {
					["text"] = "INFRACTION ID | "..tostring(infracData["InfractionID"]),
					["icon_url"] = "",
				},
				["fields"] = {

					{
						["name"] = "ACTION:",
						["value"] = "``"..action.."``",
						["inline"] = true
					},

					{
						["name"] = "STAFF MEMBER:",
						["value"] = staffMember,
						["inline"] = true
					},

					{
						["name"] = "PLAYER:",
						["value"] = "["..targName.."](https://www.roblox.com/users/"..tostring(targID).."/profile)",
						["inline"] = true
					},

					{
						["name"] = "INFRACTION TYPE:",
						["value"] = tostring(infracData["InfractionType"]),
						["inline"] = true
					},


					{
						["name"] = "REASON:",
						["value"] = tostring(infracData["Reason"]),
						["inline"] = true
					},

					{
						["name"] = "DURATION:",
						["value"] = tostring(infracData["Duration"]),
						["inline"] = true
					},



				}
			}}
		}

		for _,v in ipairs(getDefaultFields()) do
			table.insert(data["embeds"][1]["fields"],v)
		end

		return data
	end
	return nil
end

module.FormatJoinLogWebhook = function(plr:Player,joinType:string,totalJoins:number,totalPlayTime:number)
	if plr and joinType then
		joinType = string.upper(tostring(joinType))
		
		local days,hours,minutes,seconds = SSC_Func:Invoke("CONVERTTODHMS",totalPlayTime)
		local embedDesc = module.FormatWebhookMentionableIDs("JOIN_LOGS")
		local data = {

			["content"] = embedDesc,
			["embeds"] = {{
				["title"] = "Join/Leave Log",
				["description"] = "More Information Below: ",
				["type"] = "rich",
				["color"] = tonumber(join_logEmbedColour:ToHex(),16),
				["fields"] = {

					{
						["name"] = "PLAYER:",
						["value"] = "["..plr.Name.."](https://www.roblox.com/users/"..tostring(plr.UserId).."/profile)",
						["inline"] = true
					},

					{
						["name"] = "TYPE:",
						["value"] = joinType,
						["inline"] = true
					},
					
					{
						["name"] = "TOTAL PLAY TIME:",
						["value"] = "``"..tostring(days).."`` Days, ``"..tostring(hours).."`` Hours, ``"..tostring(minutes).."`` Minutes, ``"..tostring(seconds).."`` Seconds",
						["inline"] = true
					}
				}
			}}
		}

		if joinType == "JOIN" and tonumber(tostring(totalJoins)) ~= nil then
			totalJoins = tostring(totalJoins)

			local newParam = {
				["name"] = "TOTAL JOINS:",
				["value"] = "``"..totalJoins.."``",
				["inline"] = true
			}
			

			table.insert(data["embeds"][1]["fields"],newParam)

		end

		for _,v in ipairs(getDefaultFields()) do
			table.insert(data["embeds"][1]["fields"],v)
		end

		return data

	end
	return nil
end

module.FormatChatLogWebhook = function(plr:Player,msg:string)
	if plr then
		msg = tostring(msg)
		
		local embedDesc = module.FormatWebhookMentionableIDs("CHAT_LOGS")

		local data = {

			["content"] = embedDesc,
			["embeds"] = {{
				["title"] = "Message Log",
				["description"] = "More Information Below: ",
				["type"] = "rich",
				["color"] = tonumber(chat_logEmbedColour:ToHex(),16),
				["fields"] = {

					{
						["name"] = "PLAYER:",
						["value"] = "["..plr.Name.."](https://www.roblox.com/users/"..tostring(plr.UserId).."/profile)",
						["inline"] = true
					},

					{
						["name"] = "MESSAGE:",
						["value"] = msg,
						["inline"] = true
					},
				}
			}}
		}

		for _,v in ipairs(getDefaultFields()) do
			table.insert(data["embeds"][1]["fields"],v)
		end
		return data
	end
	return nil
end

module.FormatHelpTicketWebhook = function(plr:Player,targetName:string,targetUID:number,reason:string,evidence:string,notes:string)
	if plr and targetName and targetUID then

		local embedDesc = module.FormatWebhookMentionableIDs("HELP_TICKET_LOGS")
		
		local data = {

			["content"] = embedDesc,
			["embeds"] = {{
				["title"] = "Help Ticket Log",
				["description"] = "More Information Below: ",
				["type"] = "rich",
				["color"] = tonumber(helpTicketEmbedColour:ToHex(),16),
				["fields"] = {

					{
						["name"] = "PLAYER:",
						["value"] = "["..plr.Name.."](https://www.roblox.com/users/"..tostring(plr.UserId).."/profile)",
						["inline"] = true
					},

					{
						["name"] = "REPORTED USER:",
						["value"] = "["..targetName.."](https://www.roblox.com/users/"..tostring(targetUID).."/profile)",
						["inline"] = true
					},
					
					{
						["name"] = "REASON:",
						["value"] = reason,
						["inline"] = true
					},
					
					{
						["name"] = "EVIDENCE:",
						["value"] = evidence,
						["inline"] = true
					},
					
					{
						["name"] = "NOTES:",
						["value"] = notes,
						["inline"] = true
					},
					
					
				}
			}}
		}
		for _,v in ipairs(getDefaultFields()) do
			table.insert(data["embeds"][1]["fields"],v)
		end
		return data
	end
	return nil
end

module.FormatSpamIncidentWebhook = function(incident)
	if typeof(incident) ~= "table" then return nil end

	local action = string.gsub(tostring(incident.action),"`","")

	local data = {
		["content"] = module.FormatWebhookMentionableIDs("SECURITY_LOGS"),
		["embeds"] = {{
			["title"] = "Request Spam Detected",
			["description"] = "A player sent the admin system more requests than allowed. The extra requests were dropped.",
			["type"] = "rich",
			["color"] = tonumber(securityEmbedColour:ToHex(),16),
			["fields"] = {
				{
					["name"] = "PLAYER:",
					["value"] = "["..tostring(incident.username).."](https://www.roblox.com/users/"..tostring(incident.userId).."/profile)",
					["inline"] = true
				},
				{
					["name"] = "USER ID:",
					["value"] = "``"..tostring(incident.userId).."``",
					["inline"] = true
				},
				{
					["name"] = "REMOTE / LAST ACTION:",
					["value"] = "``"..tostring(incident.remote).."`` / ``"..action.."``",
					["inline"] = true
				},
				{
					["name"] = "DROPPED REQUESTS:",
					["value"] = tostring(incident.count),
					["inline"] = true
				},
				{
					["name"] = "KICKED:",
					["value"] = incident.kicked and "Yes" or "No",
					["inline"] = true
				},
			}
		}}
	}

	for _,v in ipairs(getDefaultFields()) do
		table.insert(data["embeds"][1]["fields"],v)
	end
	return data
end

-- report: {userId, username, check, detail, count, outcome}
module.FormatAntiExploitWebhook = function(report)
	local data = {
		["content"] = module.FormatWebhookMentionableIDs("SECURITY_LOGS"),
		["embeds"] = {{
			["title"] = "Exploit Detected",
			["description"] = "The anti-exploit caught a player. No anti-exploit is always right, so look into it before you act on it.",
			["type"] = "rich",
			["color"] = tonumber(securityEmbedColour:ToHex(),16),
			["fields"] = {
				{
					["name"] = "PLAYER:",
					["value"] = "["..tostring(report.username).."](https://www.roblox.com/users/"..tostring(report.userId).."/profile)",
					["inline"] = true
				},
				{
					["name"] = "USER ID:",
					["value"] = "``"..tostring(report.userId).."``",
					["inline"] = true
				},
				{
					["name"] = "CHECK:",
					["value"] = tostring(report.check),
					["inline"] = true
				},
				{
					["name"] = "WHAT HAPPENED:",
					["value"] = tostring(report.detail)..(if report.count > 1 then " ("..report.count.." times)" else ""),
					["inline"] = false
				},
				{
					["name"] = "ACTION TAKEN:",
					["value"] = tostring(report.outcome or "only logged"),
					["inline"] = true
				},
			}
		}}
	}

	for _,v in ipairs(getDefaultFields()) do
		table.insert(data["embeds"][1]["fields"],v)
	end
	return data
end

-- text players wrote, so Discord doesn't take anything in it for formatting, links or mentions
local function plain(text:any,maxLength:number):string
	local escaped = string.gsub(tostring(text),"[\\%*_~`|<>%[%]#@]","\\%0")
	if #escaped <= maxLength then return escaped end
	local cut = (utf8.offset(escaped,0,maxLength + 1) or maxLength + 1) - 1
	return string.sub(escaped,1,cut).."…"
end

-- a staff alert (see AlertUtilities). linkTo gives the address of something on the web panel, or nil without it
module.FormatAlertWebhook = function(alert,linkTo:({[string]: any}) -> string?)
	local titles = {
		["anti-exploit"] = "Exploit Detected";
		spam = "Request Spam Detected";
		ticket = "New Help Ticket";
		["help-request"] = "A Player Needs Help";
	}
	local user,ticket = alert.user,alert.ticket
	local function profile(userId,username):string
		return "["..plain(username,50).."](https://www.roblox.com/users/"..tostring(userId).."/profile)"
	end

	local fields = {
		{["name"] = if ticket then "REPORTED USER:" else "PLAYER:", ["value"] = profile(user.userId,user.username), ["inline"] = true};
	}
	if ticket then
		table.insert(fields,{["name"] = "REPORTED BY:", ["value"] = profile(ticket.userId,ticket.username), ["inline"] = true})
		table.insert(fields,{["name"] = "REASON:", ["value"] = plain(ticket.reason,1000), ["inline"] = false})
		table.insert(fields,{["name"] = "EVIDENCE:", ["value"] = plain(ticket.evidence,1000), ["inline"] = false})
		table.insert(fields,{["name"] = "NOTES:", ["value"] = plain(ticket.notes,1000), ["inline"] = false})
	end
	if alert.action then
		table.insert(fields,{["name"] = "ACTION TAKEN:", ["value"] = plain(alert.action,200), ["inline"] = true})
	end

	-- a webhook's messages can't have buttons, so these lead to the web panel
	local links = {}
	local function addLink(text:string,place:{[string]: any})
		local address = linkTo(place)
		if address then
			table.insert(links,"["..text.."]("..address..")")
		end
	end
	if ticket then
		addLink("Answer the ticket",{tab = "tickets", ticket = ticket.id})
	end
	addLink("Look them up",{tab = "users", user = user.userId})
	if alert.kind ~= "help-request" then
		addLink("Kick",{tab = "users", user = user.userId, ["do"] = "kick"})
		addLink("Ban",{tab = "users", user = user.userId, ["do"] = "ban"})
	end
	if game.PlaceId ~= 0 and game.JobId ~= "" and game.PrivateServerId == "" then
		table.insert(links,"[Join the server](https://www.roblox.com/games/start?placeId="..tostring(game.PlaceId).."&gameInstanceId="..tostring(game.JobId)..")")
	end
	if #links > 0 then
		table.insert(fields,{["name"] = "WHAT YOU CAN DO:", ["value"] = table.concat(links," · "), ["inline"] = false})
	end
	for _,v in ipairs(getDefaultFields()) do
		table.insert(fields,v)
	end

	return {
		["content"] = module.FormatWebhookMentionableIDs("STAFF_ALERTS"),
		["embeds"] = {{
			["title"] = titles[alert.kind] or "Staff Alert",
			["description"] = plain(alert.text,1000),
			["type"] = "rich",
			["color"] = tonumber(string.sub(alert.colour,2),16),
			["fields"] = fields,
		}}
	}
end

module.SendLog = function(wbhkid,data)
	if wbhkid and data then

		local wbhk_proxys = SETTINGS.WebhookProxies
		if wbhk_proxys == nil or typeof(wbhk_proxys) ~= 'table' then return nil end



		local id = string.gsub(wbhkid,"https://discord.com/api/webhooks/","")




		local ndata = HTTP:JSONEncode(data)
		for _,v in pairs(wbhk_proxys) do
			local webhook = v[1]..id
			if v[2] then
				webhook = webhook.."/queue"
			end

			local succ,err = pcall(function()

				HTTP:PostAsync(webhook,ndata)
			end)


			if succ then
				if SETTINGS.EnableDebugComments or SETTINGS.GeneralSettings.EnableDebugComments then
					print("SRX Admin System Successfully Logged An Action")
				end
				return
			end
		end
		logUtil.Warn("Webhooks","Couldn't send a log to Discord through any of the WebhookProxies",{Print = "debug"})
	end
end




return module
