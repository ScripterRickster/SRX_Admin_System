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

local CSC_Event = EVENTS:WaitForChild("CSC_Event")
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")
local SSC_Event = EVENTS:WaitForChild("SSC_Event")
----------------------------------------------------------------

local serverUtil = require(UTILITIES.ServerUtilities)
local webhookUtil = require(UTILITIES.WebhookUtilities)
local logUtil = require(UTILITIES.LogUtilities)

----------------------------------------------------------------
local MPS = game:GetService("MarketplaceService")
local US = game:GetService("UserService")
local DDS = game:GetService("DataStoreService")
local HTTPS = game:GetService("HttpService")
local GS = game:GetService("GroupService")
----------------------------------------------------------------
local DSName = SETTINGS.DatastoreName or SETTINGS.DatastoreSettings.DatastoreName
local RankDDS = DDS:GetDataStore(DSName,"SAVEDRANKS")
local InfractionDDS = DDS:GetDataStore(DSName,"USERINFRACTIONS")
local PlayerJoinsDDS = DDS:GetDataStore(DSName,"PLAYERJOINS")
local PlayerPlayTimeDDS = DDS:GetDataStore(DSName,"PLAYERPLAYTIME")
local PlayerSettingsDDS = DDS:GetDataStore(DSName,"PLAYERSETTINGS")
local PlayerCommandCountDDS = DDS:GetDataStore(DSName,"PLAYERCOMMANDCOUNT")
----------------------------------------------------------------
-- seconds in a day. Ban commands from before V3 pass ban lengths in seconds where days are expected now; anything over
-- LEGACY_MAX_BAN_DAYS (the longest ban the web panel allows, 100 years) can only be seconds
local LEGACY_SECONDS_PER_DAY = 86400
local LEGACY_MAX_BAN_DAYS = 36500
----------------------------------------------------------------

local OverheadTagStatus = {}
local rtag = ASSETS:WaitForChild("SRX_RANKTAG")


local ftag = ASSETS:WaitForChild("SRX_FROZENTAG")

local adminTool = ASSETS:WaitForChild("SRXAdminTool")

----------------------------------------------------------------
local saveRanks = SETTINGS.SaveRanks or SETTINGS.DatastoreSettings.SaveRanks

local logJoins = SETTINGS["WebhookSettings"]["JOIN_LOGS"]["Enabled"]
local joinLogsWebhook = SETTINGS["WebhookSettings"]["JOIN_LOGS"]["WebhookLink"]

local logInfractions = SETTINGS["WebhookSettings"]["INFRACTION_LOGS"]["Enabled"]
local infractionsWebhook = SETTINGS["WebhookSettings"]["INFRACTION_LOGS"]["WebhookLink"]

local logMessages = SETTINGS["WebhookSettings"]["CHAT_LOGS"]["Enabled"]
local chatlogsWebhook = SETTINGS["WebhookSettings"]["CHAT_LOGS"]["WebhookLink"]

----------------------------------------------------------------

local default_attributes = {
	["SRX_SETUP"] = true;
	["SRX_MUTED"] = false;
	["SRX_FROZEN"] = false;
	["SRX_FLYING"] = false;
}

----------------------------------------------------------------

local trackedUsers = {
	--[userid] = {}
}

----------------------------------------------------------------

local chatlogs = {}

----------------------------------------------------------------

local activeHelpRequests = {
	--[[
	
	[userid] = status
	
	]]
}

----------------------------------------------------------------

local defaultSettingsTable = {
	["SRX_PREFIX"] = SETTINGS.Prefix;
	["SRX_THEME"] = "";
	["SRX_THEME_TRANSPARENCY"] = 0;
	["SRX_UI_VERSION"] = ""; -- the panel version this player picked ("" = the game's default)
	["SRX_UPDATE_NOTIFICATIONS"] = true; -- only used for the game's owner: whether they get notified about SRX updates
}

----------------------------------------------------------------
-- other systems (like WebUtilities) subscribe here instead of requiring this module in a loop
local listeners = {
	--[eventName] = {callback, ...}
	-- events: "InfractionCreated"(userId, record), "InfractionDeleted"(userId, infractionId, staffId), "StaffUpdated"(plr), "PlayerLeft"(plr)
}

module.AddListener = function(eventName:string,callback:(...any) -> ())
	if listeners[eventName] == nil then
		listeners[eventName] = {}
	end
	table.insert(listeners[eventName],callback)
end

local function notifyListeners(eventName:string,...)
	for _,callback in ipairs(listeners[eventName] or {}) do
		task.spawn(callback,...)
	end
end

----------------------------------------------------------------
local playerCommandCount = {
	--[[
	[userid] = {
		[CommandName] = #;
	}
	]]
}

local playerJoinTime = {
	--[[
	[userid] = {
		["PreviousTotalTime"] = prevTotalTime;
		["JoinTime"] = os.time();
	}
	
	]]
}

local staffCount = 0
local MAX_CHAT_LOGS = 500
local settingsLoaded = {} -- [userId] = whether the player's saved settings were read successfully
local commandCountsUnavailable = {} -- [userId] = true when the saved command counts could not be read
local manualRanks = {} -- [userId] = rank id given with SetRank this session (saved when SaveRanks is on)
----------------------------------------------------------------
local _,currentServerID = webhookUtil.getServerInfo()
local gameOwnerId = webhookUtil.getGameOwnerId()
----------------------------------------------------------------

local function getCrossServerPlayerInfo(userid:number)
	if tonumber(tostring(userid)) == nil then return nil end

	local requestID = HTTPS:GenerateGUID(false)
	local responseData = nil
	local requestFinished = false

	SSC_Event:Fire("createreq",{
		["RequestID"] = requestID;
		["ActionID"] = "SRX_CHECKFORPLAYER";
		["Parameters"] = {
			["RequestID"] = requestID;
			["PlayerID"] = tonumber(userid);
		};
		["FunctionThread"] = function(returnData)
			responseData = returnData
			requestFinished = true
		end;
	})

	local requestTimeout = math.min(tonumber(SETTINGS.RequestTimeout or SETTINGS.GeneralSettings.RequestTimeout) or 5, 5)
	local startTime = os.clock()
	while not requestFinished and (os.clock() - startTime) < requestTimeout do
		task.wait()
	end

	return responseData
end


module.SetupPlayerTag = function(plr:Player)
	local ohTagSetting = SETTINGS.OverheadTags or SETTINGS.DecorativeSettings.OverheadTags
	if plr and ohTagSetting["Enabled"] then
		local char = plr.Character or plr.CharacterAdded:Wait()
		local head = char:WaitForChild("Head")
		if plr:GetAttribute("SRX_RANKCOLOUR") ~= nil and plr:GetAttribute("SRX_RANKNAME") ~= nil then

			local newTag = nil
			if head:FindFirstChild("SRX_RANKTAG") == nil then
				newTag = rtag:Clone()
				newTag.Parent = head
			else
				newTag = head:FindFirstChild("SRX_RANKTAG")
			end
			if newTag ~= nil then
				-- styles 2.0.1 tags (RankText / Overlay) as before, plus the v3 tag's outline and staff badge
				require(UTILITIES:WaitForChild("AssetUtilities")).ApplyRankTag(
					newTag,
					tostring(plr:GetAttribute("SRX_RANKNAME")),
					plr:GetAttribute("SRX_RANKCOLOUR"),
					plr:GetAttribute("SRX_IS_STAFF") == true
				)

				newTag.Enabled = OverheadTagStatus[plr.UserId]
			end
		else
			if head:FindFirstChild("SRX_RANKTAG") ~= nil then
				head:FindFirstChild("SRX_RANKTAG"):Destroy()
			end
			OverheadTagStatus[plr.UserId] = false
		end
	end
end

module.ManagePlayerTag = function(plr:Player,forcedStatus:boolean)
	local ohTagSetting = SETTINGS.OverheadTags or SETTINGS.DecorativeSettings.OverheadTags
	if plr and ohTagSetting["Enabled"] then
		local char = plr.Character or plr.CharacterAdded:Wait()
		local head = char:WaitForChild("Head")
		if head:FindFirstChild("SRX_RANKTAG") then
			if forcedStatus ~= nil and typeof(forcedStatus) == "boolean" then
				OverheadTagStatus[plr.UserId] = forcedStatus
			else
				OverheadTagStatus[plr.UserId] = not OverheadTagStatus[plr.UserId]
			end
			head:FindFirstChild("SRX_RANKTAG").Enabled = OverheadTagStatus[plr.UserId]
		end
	end
end

----------------------------------------------------------------

module.SetupPlayer = function(plr:Player)
	if plr:GetAttribute("SRX_SETUP") == (false or nil) then

		for attr,aVal in pairs(default_attributes) do
			plr:SetAttribute(attr,aVal)
		end

		trackedUsers[plr.UserId] = {}

		OverheadTagStatus[plr.UserId] = false

		playerJoinTime[plr.UserId] = {}



		for idx,v in pairs(SETTINGS["BanSettings"]["BannedUsers"]) do
			if string.lower(plr.Name) == string.lower(tostring(idx)) or plr.UserId == idx then
				local reason = v
				if reason == nil then
					reason = "No Reason"
				end
				reason = tostring(reason)
				plr:Kick("You are not permitted to join this game | Reason: "..tostring(reason))
				return
			end
		end

		local pChar = plr.Character or plr.CharacterAdded:Wait()

		local b_srx_attach = Instance.new("Attachment")
		b_srx_attach.Name = "SRX_ATTACHMENT"
		b_srx_attach.Parent = pChar:WaitForChild("HumanoidRootPart")

		local joins = serverUtil.UpdateDataInDDS(tostring(plr.UserId),PlayerJoinsDDS,function(oldJoins)
			return (tonumber(oldJoins) or 0) + 1
		end)
		joins = tonumber(joins) or 0

		local playTime,playTimeLoaded = serverUtil.GetDataFromDDS(tostring(plr.UserId),PlayerPlayTimeDDS)
		playTime = tonumber(tostring(playTime)) or 0

		playerJoinTime[plr.UserId]["PreviousTotalTime"] = playTime
		playerJoinTime[plr.UserId]["JoinTime"] = os.time()
		-- a failed read must not be saved back over the real play time when the player leaves
		playerJoinTime[plr.UserId]["Loaded"] = playTimeLoaded



		plr:SetAttribute("SRX_JOINCOUNT",joins)

		if logJoins then
			task.defer(function()
				webhookUtil.SendLog(joinLogsWebhook,webhookUtil.FormatJoinLogWebhook(plr,"JOIN",joins,playTime))
			end)
		end
		logUtil.Join(plr,joins)

		local function setupPlayerRank()
			local userRanked = false
			local DRN,DRID,DRC,DCUP,sRank = nil,nil,nil,nil,false
			-- DRN = DesiredRankName, DRID = DesiredRankID, DRC = DesiredRankColour

			-------------------------------
			-- GAME OWNER (the experience's creator, or the owner of the group that owns it)
			if gameOwnerId ~= 0 and plr.UserId == gameOwnerId then
				DRN,DRID,DRC,DCUP,sRank = serverUtil.GetHighestRank()
				userRanked = true
			end

			-------------------------------
			-- USERS
			if not userRanked then
				for _,u in pairs(SETTINGS.RankBinds.Users) do
					if string.lower(tostring(u[1])) == string.lower(plr.Name) or tonumber(u[1]) == plr.UserId then
						DRN,DRID,DRC,DCUP,sRank = serverUtil.FindRank(tonumber(u[2]))
						if DRN and DRID then
							userRanked = true
							break
						end
					end
				end
			end

			-------------------------------
			-- GROUPS
			-- a bind value of 255 or less is the minimum rank in the group, anything higher is a role id

			if not userRanked then
				for gid,g in pairs(SETTINGS.RankBinds.Groups) do
					local succ,pRanks = pcall(function()
						return GS:GetRolesInGroupAsync(plr.UserId,tonumber(gid))
					end)
					if succ and typeof(pRanks) == "table" and typeof(pRanks.Roles) == "table" then
						local bestRankId = nil
						for rid,rgid in pairs(g) do
							local bindValue,srxRankId = tonumber(rgid),tonumber(rid)
							if bindValue ~= nil and srxRankId ~= nil and (bestRankId == nil or srxRankId > bestRankId) then
								for _,v in pairs(pRanks.Roles) do
									local qualifies = (bindValue <= 255 and tonumber(v.Rank) ~= nil and tonumber(v.Rank) >= bindValue) or (bindValue > 255 and v.Id == bindValue)
									if qualifies then
										bestRankId = srxRankId
										break
									end
								end
							end
						end
						if bestRankId ~= nil then
							DRN,DRID,DRC,DCUP,sRank = serverUtil.FindRank(bestRankId)
							if DRN and DRID then
								userRanked = true
								break
							end
						end
					end
				end
			end

			-------------------------------
			-- GAMEPASSES
			if not userRanked then
				for gpid,g in pairs(SETTINGS.RankBinds.Gamepasses) do
					local succ,ownsPass = pcall(function()
						return MPS:UserOwnsGamePassAsync(plr.UserId,tonumber(gpid))
					end)
					if succ and ownsPass then
						DRN,DRID,DRC,DCUP,sRank = serverUtil.FindRank(tonumber(g))
						if DRN and DRID then
							userRanked = true
							break
						end

					end
				end
			end

			-------------------------------
			-- OTHER ASSETS

			if not userRanked then
				for aid,a in pairs(SETTINGS.RankBinds.OtherAssets) do
					local succ,res = pcall(function()
						return MPS:PlayerOwnsAssetAsync(plr,tonumber(aid))
					end)
					if succ and res then
						DRN,DRID,DRC,DCUP,sRank = serverUtil.FindRank(tonumber(a))
						if DRN and DRID then
							userRanked = true
							break
						end
					end
				end
			end

			-------------------------------

			if not userRanked and saveRanks then
				local result = serverUtil.GetDataFromDDS(tostring(plr.UserId),RankDDS)
				local savedRankId = module.DecodeSavedRank(result)
				if savedRankId ~= nil then
					DRN,DRID,DRC,DCUP,sRank = serverUtil.FindRank(savedRankId)
					userRanked = DRN ~= nil and DRID ~= nil
				end
			end

			-------------------------------

			-- PLAYER W/ NO RANK


			if not userRanked then


				local defaultRank = SETTINGS.RankBinds.DefaultAdminRank

				if defaultRank and tonumber(tostring(defaultRank)) ~= nil then
					defaultRank = tonumber(tostring(defaultRank))

					DRN,DRID,DRC,DCUP,sRank = serverUtil.FindRank(defaultRank)
					userRanked = true
				else
					DRN,DRID,DRC,DCUP,sRank = serverUtil.GetLowestRank()
					userRanked = true
				end
			end

			-------------------------------
			-- PRIVATE SERVER OWNER
			-- only gets the configured VIP rank, and only when that is higher than the rank they already have. That rank
			-- only counts in their server (SRX_LOCAL_RANK), so it never reaches players in other servers.
			local localRank = false
			if game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0 and plr.UserId == game.PrivateServerOwnerId and plr.UserId ~= gameOwnerId then
				local vipsettings = SETTINGS.VIPServerSettings or SETTINGS.GeneralSettings.VIPServerSettings
				if typeof(vipsettings) == "table" and vipsettings.VIPCommands then
					local vRN,vRID,vRC,vCUP,vStaff = serverUtil.FindRank(tonumber(vipsettings.ServerOwnerRankId))
					if vRN and vRID and (DRID == nil or vRID > DRID) then
						DRN,DRID,DRC,DCUP,sRank = vRN,vRID,vRC,vCUP,vStaff
						localRank = true
					end
				end
			end
			plr:SetAttribute("SRX_LOCAL_RANK",if localRank then true else nil)

			-------------------------------
			-- RANKING THE PLAYER
			if DRN and DRID then
				userRanked = true
				plr:SetAttribute("SRX_RANKNAME",DRN)
				plr:SetAttribute("SRX_RANKID",DRID)

				if DRC then
					plr:SetAttribute("SRX_RANKCOLOUR",DRC)
				end

				if DCUP then
					plr:SetAttribute("SRX_CANUSEPANEL",DCUP)

					local aType = SETTINGS.SystemAccessType

					if aType == nil and SETTINGS.PanelSettings then
						aType = SETTINGS.PanelSettings.SystemAccessType
					end

					if string.lower(tostring(aType)) == "button" then
						CSC_Event:FireClient(plr,"SETUPACCESSBUTTON")
					else
						adminTool:Clone().Parent = plr.Backpack
					end

				end
			end

			if sRank then
				plr:SetAttribute("SRX_IS_STAFF",true)
				staffCount += 1
				-- evt fire
			end

		end

		setupPlayerRank()

		-- locked servers only let staff in (plus the experience owner and the private server's owner)
		if game:GetAttribute("SRX_SERVERLOCKED") and not plr:GetAttribute("SRX_IS_STAFF") and plr.UserId ~= gameOwnerId and plr.UserId ~= game.PrivateServerOwnerId then
			plr:Kick("This server has been locked by the staff team.")
			return
		end

		local function loadPlayerSettings()
			local plrSettings,loaded = serverUtil.GetDataFromDDS(tostring(plr.UserId),PlayerSettingsDDS)
			local playerSettingsTable = table.clone(defaultSettingsTable)

			if plrSettings ~= nil then
				local decoded,decodedSettings = pcall(function()
					return HTTPS:JSONDecode(plrSettings)
				end)

				if decoded and typeof(decodedSettings) == "table" then
					for vName,v in pairs(decodedSettings) do
						if playerSettingsTable[vName] ~= nil then
							playerSettingsTable[vName] = v
						end
					end
				end
			end

			-- if the read failed, the defaults below must not be saved over the player's real settings
			settingsLoaded[plr.UserId] = loaded

			for sName,st in pairs(playerSettingsTable) do
				plr:SetAttribute(sName,st)
			end

			local res,countsLoaded = serverUtil.GetDataFromDDS(tostring(plr.UserId),PlayerCommandCountDDS)
			playerCommandCount[tostring(plr.UserId)] = {}

			if countsLoaded then
				if res ~= nil and tostring(res) ~= "null" then
					local decoded,decodedCounts = pcall(function()
						return HTTPS:JSONDecode(res)
					end)
					if decoded and typeof(decodedCounts) == "table" then
						playerCommandCount[tostring(plr.UserId)] = decodedCounts
					end
				end
			else
				commandCountsUnavailable[plr.UserId] = true
			end
		end

		loadPlayerSettings()

		task.defer(function()
			PanelCSC_Event:FireClient(plr,"updatepanel")
		end)

		-- everyone is reported, so the web panel also hears about players who are no longer staff
		notifyListeners("StaffUpdated",plr)



		task.defer(function()
			module.SetupPlayerTag(plr)
		end)

		task.defer(function()
			serverUtil.RegisterClientTextChatCommands(plr)
		end)

		plr.CharacterAdded:Connect(function(char)
			plr:SetAttribute("SRX_FLYING",false)

			local hrp = char:WaitForChild("HumanoidRootPart")

			local srx_attach = Instance.new("Attachment")
			srx_attach.Name = "SRX_ATTACHMENT"
			srx_attach.Parent = hrp

			if plr:GetAttribute("SRX_CANUSEPANEL") then
				local aType = SETTINGS.SystemAccessType

				if aType == nil and SETTINGS.PanelSettings then
					aType = SETTINGS.PanelSettings.SystemAccessType
				end

				if string.lower(tostring(aType)) ~= "button" then
					if not plr.Backpack:FindFirstChild(adminTool.Name) then
						adminTool:Clone().Parent = plr.Backpack
					end
				end
			end

			task.defer(function()
				for _,p2 in pairs(trackedUsers[plr.UserId]) do
					module.TrackPlayer(plr,game.Players:GetPlayerByUserId(p2),true)
				end
			end)

			task.defer(function()
				if plr:GetAttribute("SRX_FROZEN") then
					ftag:Clone().Parent = char:WaitForChild("Head")


					if plr:GetAttribute("SRX_FREEZECFRAME") then
						hrp.CFrame = plr:GetAttribute("SRX_FREEZECFRAME")
					end
					hrp.Anchored = true
				end
			end)
			task.defer(function()
				module.SetupPlayerTag(plr)
			end)
		end)

		plr.Chatted:Connect(function(msg)
			logUtil.Chat(plr,msg)

			local ohTagSetting = SETTINGS.OverheadTags or SETTINGS.DecorativeSettings.OverheadTags
			if ohTagSetting["Enabled"] then
				if string.lower(tostring(ohTagSetting["Command"])) == string.lower(msg) then
					task.defer(function()
						module.ManagePlayerTag(plr)
					end)
					return
				end
			end

			local helpCMDSettings = SETTINGS.HelpCMDSettings or SETTINGS.AdministrativeSettings.HelpCMDSettings
			if helpCMDSettings ~= nil then
				local helpCMDEnabled = helpCMDSettings["Enabled"]
				local helpCMD = helpCMDSettings["Command"]

				if helpCMDEnabled then
					if string.lower(tostring(helpCMD)) == string.lower(msg) then
						task.defer(function()
							if module.CreatePlayerHelpRequest(plr) then
								logUtil.HelpRequest(plr)
							end
						end)
					end
				end
			end

			local fl = string.sub(msg,1,1)

			local plrCMDPrefix = plr:GetAttribute("SRX_PREFIX")
			if plrCMDPrefix == nil then plrCMDPrefix = SETTINGS.Prefix end
			plrCMDPrefix = tostring(plrCMDPrefix)

			if string.lower(fl) == string.lower(plrCMDPrefix) then
				msg = string.sub(msg,2,string.len(msg))
				local parameters = string.split(msg," ")
				task.defer(function()
					serverUtil.HandleCommandExecution(plr,parameters)
				end)
			end

			local logEntry = {plr.UserId,os.time(),msg}
			table.insert(chatlogs,logEntry)
			while #chatlogs > MAX_CHAT_LOGS do
				table.remove(chatlogs,1)
			end
			serverUtil.FireToPanelUsers("newmsglog",logEntry)

			if logMessages then
				webhookUtil.SendLog(chatlogsWebhook,webhookUtil.FormatChatLogWebhook(plr,msg))
			end
		end)
	end
end

module.PlayerLeft = function(plr:Player)
	local userId = plr.UserId

	if settingsLoaded[userId] then
		module.SavePlayerSettings(plr)
	end
	if not commandCountsUnavailable[userId] and playerCommandCount[tostring(userId)] ~= nil then
		serverUtil.SaveDataToDDS(tostring(userId),PlayerCommandCountDDS,HTTPS:JSONEncode(playerCommandCount[tostring(userId)]))
	end
	module.RemovePlayerHelpRequest(plr)

	local totalPlayTime = module.GetPlayerPlayTime(userId)
	if playerJoinTime[userId] and playerJoinTime[userId]["Loaded"] then
		serverUtil.SaveDataToDDS(tostring(userId),PlayerPlayTimeDDS,totalPlayTime)
	end

	if logJoins then
		webhookUtil.SendLog(joinLogsWebhook,webhookUtil.FormatJoinLogWebhook(plr,"LEAVE",0,totalPlayTime))
	end
	-- JoinTime is cleared below, so a second PlayerLeft (BindToClose + PlayerRemoving) isn't logged twice
	local joinedAt = playerJoinTime[userId] and tonumber(playerJoinTime[userId]["JoinTime"])
	if joinedAt then
		logUtil.Leave(plr,os.time() - joinedAt)
	end

	-- only ranks given with the SetRank command are saved, so rank binds (groups, gamepasses, ...) always stay authoritative
	if saveRanks and manualRanks[userId] ~= nil then
		serverUtil.SaveDataToDDS(tostring(userId),RankDDS,HTTPS:JSONEncode({RankId = manualRanks[userId]}))
	end

	if plr:GetAttribute("SRX_IS_STAFF") then
		staffCount -= 1
	end

	playerJoinTime[userId] = {}
	trackedUsers[userId] = {}
	-- nil (not {}) so a second PlayerLeft for the same player (BindToClose + PlayerRemoving) can't save empty counts
	playerCommandCount[tostring(userId)] = nil
	settingsLoaded[userId] = nil
	commandCountsUnavailable[userId] = nil
	manualRanks[userId] = nil

	serverUtil.ClearRemoteBudget(plr)
	notifyListeners("PlayerLeft",plr)

	for _,v in pairs(game.Players:GetChildren()) do
		task.spawn(module.UntrackPlayer,v,plr)
	end
end

-- saved ranks are { RankId = n }; v2 saved { rankName, rankId, rankColour }
module.DecodeSavedRank = function(saved)
	if saved == nil then return nil end

	local decoded = saved
	if typeof(saved) == "string" then
		local succ,res = pcall(function()
			return HTTPS:JSONDecode(saved)
		end)
		if not succ then return nil end
		decoded = res
	end

	if typeof(decoded) ~= "table" then return nil end
	return tonumber(decoded.RankId) or tonumber(decoded[2])
end

----------------------------------------------------------------


-- Finds a player by user id or name. An exact user id or name wins; a partial name only counts when it matches a single
-- player in this server (prefixes before other partial matches). Text made of digits is also tried as a user id. Players
-- who aren't in this server are looked up by exact username (or user id), in which case plrObject is nil.
module.FindPlayer = function(username:string,userid:number)
	local isValidPlayer,userID,plrObject = false,false,nil
	local userIdNumber = tonumber(userid)
	local normalizedUsername = username ~= nil and tostring(username) or ""
	if (normalizedUsername == "" and userIdNumber == nil) then return isValidPlayer,userID,plrObject end

	normalizedUsername = string.lower(normalizedUsername)
	local hasUsername = normalizedUsername ~= ""
	if userIdNumber == nil and string.match(normalizedUsername,"^%d+$") then
		userIdNumber = tonumber(normalizedUsername)
	end

	local prefixMatch,prefixMatches,partialMatch,partialMatches = nil,0,nil,0
	for _,v in ipairs(game.Players:GetPlayers()) do
		local pN = string.lower(v.Name)

		if (userIdNumber ~= nil and v.UserId == userIdNumber) or (hasUsername and pN == normalizedUsername) then
			return true,v.UserId,v
		end

		-- numbers are ids, so they never match part of a name
		if hasUsername and userIdNumber == nil then
			if string.sub(pN,1,string.len(normalizedUsername)) == normalizedUsername then
				prefixMatch,prefixMatches = v,prefixMatches + 1
			elseif string.find(pN,normalizedUsername,1,true) ~= nil then
				partialMatch,partialMatches = v,partialMatches + 1
			end
		end
	end

	local found = nil
	if prefixMatches == 1 then
		found = prefixMatch
	elseif prefixMatches == 0 and partialMatches == 1 then
		found = partialMatch
	end
	if found then
		return true,found.UserId,found
	end

	if userIdNumber ~= nil then
		local succ = pcall(function()
			return game.Players:GetNameFromUserIdAsync(userIdNumber)
		end)
		if succ then
			return true,userIdNumber,nil
		end
	end

	if hasUsername then
		local succ,temp_id = pcall(function()
			return game.Players:GetUserIdFromNameAsync(normalizedUsername)
		end)

		if succ and temp_id then
			return true,temp_id,nil
		end
	end

	return isValidPlayer,userID,plrObject
end

----------------------------------------------------------------
-- gameWide: the rank was given from outside this server (another server or the web panel). Ranks given in a private
-- server otherwise only count there (SRX_LOCAL_RANK) and aren't saved, as SaveRanks says.
module.SetPlayerRank = function(plr:Player,rank_id:number,gameWide:boolean?)
	if plr then

		local rank_name,rank_id,rank_colour,can_use_panel,sRank = serverUtil.FindRank(rank_id,nil)
		if rank_id ~= nil and rank_name ~= nil then
			local wasStaff = plr:GetAttribute("SRX_IS_STAFF") == true
			local localRank = gameWide ~= true and game.PrivateServerId ~= "" and game.PrivateServerOwnerId ~= 0

			plr:SetAttribute("SRX_RANKID",rank_id)
			plr:SetAttribute("SRX_RANKNAME",rank_name)
			plr:SetAttribute("SRX_RANKCOLOUR",rank_colour)
			plr:SetAttribute("SRX_CANUSEPANEL",can_use_panel)
			plr:SetAttribute("SRX_IS_STAFF",sRank)
			plr:SetAttribute("SRX_LOCAL_RANK",if localRank then true else nil)

			manualRanks[plr.UserId] = if localRank then nil else rank_id

			if wasStaff and not sRank then
				staffCount -= 1
			elseif sRank and not wasStaff then
				staffCount += 1
			end


			CSC_Event:FireClient(plr,"notification","RANK UPDATE","Your rank has been updated to: "..tostring(rank_name))
			PanelCSC_Event:FireClient(plr,"updatepanel")

			local aType = SETTINGS.SystemAccessType

			if aType == nil and SETTINGS.PanelSettings then
				aType = SETTINGS.PanelSettings.SystemAccessType
			end

			if can_use_panel ~= true then
				local pTool = plr.Backpack:FindFirstChild("SRXAdminTool")
				local char = plr.Character or plr.CharacterAdded:Wait()



				local cTool = char:FindFirstChild("SRXAdminTool")

				if pTool then pTool:Destroy() end
				if cTool then cTool:Destroy() end

				module.DestroyPanelGuis(plr)
				CSC_Event:FireClient(plr,"DESTROYACCESSBUTTON")

			else
				local pTool = plr.Backpack:FindFirstChild("SRXAdminTool")
				local char = plr.Character or plr.CharacterAdded:Wait()
				local cTool = char:FindFirstChild("SRXAdminTool")

				if string.lower(tostring(aType)) == "button" then
					CSC_Event:FireClient(plr,"SETUPACCESSBUTTON")
				elseif pTool == nil and cTool == nil then
					ASSETS:WaitForChild("SRXAdminTool"):Clone().Parent = plr.Backpack
				end


			end

			notifyListeners("StaffUpdated",plr)

			task.defer(function()
				module.SetupPlayerTag(plr)
			end)
			task.defer(function()
				serverUtil.RegisterClientTextChatCommands(plr)
			end)
		end
	end
end

-- the rank a user bind gives someone who isn't in this server (binds can name them by user id or username)
local function userBindRank(userId:number):number?
	local name = nil
	for _,bind in pairs(SETTINGS.RankBinds.Users or {}) do
		local matches = tonumber(bind[1]) == userId
		if not matches and tonumber(bind[1]) == nil then
			if name == nil then
				local succ,found = pcall(function()
					return game.Players:GetNameFromUserIdAsync(userId)
				end)
				name = if succ and typeof(found) == "string" then string.lower(found) else false
			end
			matches = name ~= false and string.lower(tostring(bind[1])) == name
		end
		if matches then
			local _,rankId = serverUtil.FindRank(tonumber(bind[2]))
			if rankId ~= nil then
				return rankId
			end
		end
	end
	return nil
end

-- SetRank for someone who isn't in a server: with SaveRanks on, the rank is saved for their next visit (rank binds
-- still come first when they join). Like SetRank, their rank (as far as it's known without them: a user bind, or the
-- rank saved for them) can't be higher than actorRank, or as high with rule "lower" (RequireLowerRank on SetRank's
-- TARGET). Returns true, or an SRX status.
module.SaveRankForLater = function(userId:number,rankId:number,actorRank:number,rule:string?)
	if not saveRanks then
		return "TARGET IS NOT IN A SERVER"
	end
	if gameOwnerId ~= 0 and userId == gameOwnerId then
		return "TARGET RANK IS TOO HIGH"
	end
	local function tooHighFor(knownRank:number?):boolean
		return knownRank ~= nil and (knownRank > actorRank or (rule == "lower" and knownRank == actorRank))
	end
	if tooHighFor(userBindRank(userId)) then
		return "TARGET RANK IS TOO HIGH"
	end

	local tooHigh = false
	local _,updated = serverUtil.UpdateDataInDDS(tostring(userId),RankDDS,function(stored)
		tooHigh = tooHighFor(module.DecodeSavedRank(stored))
		if tooHigh then return nil end
		return HTTPS:JSONEncode({RankId = rankId})
	end)
	if tooHigh then
		return "TARGET RANK IS TOO HIGH"
	end
	if not updated then
		return "THE RANK COULD NOT BE SAVED"
	end
	return true
end

module.SavesRanks = function():boolean
	return saveRanks == true
end

----------------------------------------------------------------
-- admin panel guis

-- SRXPanelUI is the discontinued V1 panel; it is only listed so leftover copies get cleaned up
module.PanelGuiNames = {"SRXPanelUI_V3","SRXPanelUI_V2","SRXPanelUI"}

module.GetPanelGui = function(plr:Player)
	local playerGui = plr:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then return nil end
	for _,guiName in ipairs(module.PanelGuiNames) do
		local gui = playerGui:FindFirstChild(guiName)
		if gui then return gui end
	end
	return nil
end

module.DestroyPanelGuis = function(plr:Player)
	local playerGui = plr:FindFirstChildOfClass("PlayerGui")
	if playerGui == nil then return end
	for _,guiName in ipairs(module.PanelGuiNames) do
		for _,gui in ipairs(playerGui:GetChildren()) do
			if gui.Name == guiName then
				gui:Destroy()
			end
		end
	end
end

-- the game's panel version: "v2" or "v3". V1 was discontinued in V2 and removed in V3, so "v1" now opens V2
module.GetDefaultPanelVersion = function()
	local panelSettings = SETTINGS.PanelSettings
	local configured = (typeof(panelSettings) == "table" and panelSettings.UIVersion) or SETTINGS.UIVersion
	configured = string.lower(tostring(configured or "v3"))

	if configured == "v1" or configured == "v2" then
		return "v2"
	end
	return "v3"
end

module.AllowsPanelVersionChoice = function()
	local panelSettings = SETTINGS.PanelSettings
	return not (typeof(panelSettings) == "table" and panelSettings.AllowPlayerUIChoice == false)
end

-- the panel version this player sees: their own pick (when allowed), otherwise the game's default
module.GetPanelVersion = function(plr:Player)
	if module.AllowsPanelVersionChoice() then
		local chosen = string.lower(tostring(plr:GetAttribute("SRX_UI_VERSION") or ""))
		if chosen == "v2" or chosen == "v3" then
			return chosen
		end
	end
	return module.GetDefaultPanelVersion()
end

module.GetPlayerRankInfo = function(username:string,userid:number)
	local isValidPlayer,plrID,plrObject = false,nil,nil
	if typeof(username) == "Instance" and username:IsA("Player") then
		isValidPlayer,plrObject = true,username
	else
		isValidPlayer,plrID,plrObject = module.FindPlayer(username,userid)
	end

	local rank_id,rank_name,rank_colour,can_use_panel,is_staff_rank = nil,nil,nil,nil,false

	if isValidPlayer and plrObject then
		rank_id = plrObject:GetAttribute("SRX_RANKID")
		rank_name = plrObject:GetAttribute("SRX_RANKNAME")
		rank_colour = plrObject:GetAttribute("SRX_RANKCOLOUR")
		can_use_panel = plrObject:GetAttribute("SRX_CANUSEPANEL")
		is_staff_rank = plrObject:GetAttribute("SRX_IS_STAFF")

	end


	return rank_id,rank_name,rank_colour,can_use_panel,is_staff_rank



end

----------------------------------------------------------------

-- infractions are stored per user as a JSON string of { [infractionId] = record }
local function decodeInfractions(stored)
	if stored == nil then return {} end
	if typeof(stored) == "table" then return stored end

	local succ,decoded = pcall(function()
		return HTTPS:JSONDecode(stored)
	end)
	if succ and typeof(decoded) == "table" then return decoded end

	-- unreadable data is never overwritten
	return nil
end

-- Ban commands from before V3 wrote the ban length in seconds as if it were days ("604800 Days" for a week). Nobody
-- bans for more than LEGACY_MAX_BAN_DAYS, so bigger numbers are turned back into days.
local function normalizeLegacyDuration(duration)
	if typeof(duration) ~= "string" then return duration end
	local amount = tonumber(string.match(duration,"^%s*(%d+%.?%d*)%s+Days?%s*$") or string.match(duration,"^%s*(%d+%.?%d*)%s+Day%(s%)%s*$"))
	if amount and amount > LEGACY_MAX_BAN_DAYS then
		local days = math.floor(amount / LEGACY_SECONDS_PER_DAY * 100 + 0.5) / 100
		local text = if days == math.floor(days) then string.format("%d",days) else tostring(days)
		return text.." Day(s)"
	end
	return duration
end

-- infracData = { StaffMemberID, InfractionType, Reason, Duration, Deletable, InfractionID (optional) }
-- returns the saved record, or nil when it could not be saved
module.RecordPlayerInfraction = function(userid:number,infracData:table)
	local isValidPlayer,plrID = module.FindPlayer(nil,userid)
	if not isValidPlayer or tonumber(plrID) == nil or typeof(infracData) ~= "table" then return nil end
	plrID = tonumber(plrID)

	local infractionID = infracData["InfractionID"]
	if typeof(infractionID) ~= "string" or infractionID == "" or string.len(infractionID) > 64 then
		infractionID = HTTPS:GenerateGUID(false)
	end

	local newInfraction = {
		StaffMemberID = tonumber(infracData["StaffMemberID"]);
		InfractionType = infracData["InfractionType"];
		Reason = infracData["Reason"];
		Duration = normalizeLegacyDuration(infracData["Duration"]);
		CanDelete = infracData["Deletable"] == true;
		InfractionTime = os.time();
		InfractionID = infractionID;
	}

	local wrote = false
	local _,updated = serverUtil.UpdateDataInDDS(tostring(plrID),InfractionDDS,function(stored)
		local currInfractions = decodeInfractions(stored)
		wrote = currInfractions ~= nil
		if currInfractions == nil then return nil end

		currInfractions[infractionID] = newInfraction
		return HTTPS:JSONEncode(currInfractions)
	end)

	if not (updated and wrote) then return nil end

	if logInfractions then
		task.defer(function()
			webhookUtil.SendLog(infractionsWebhook,webhookUtil.FormatInfractionLogWebhook(plrID,newInfraction,"CREATE"))
		end)
	end

	notifyListeners("InfractionCreated",plrID,newInfraction)
	return newInfraction
end

-- removes a deletable infraction (permission checks are up to the caller); returns whether it was removed
module.DeletePlayerInfraction = function(userid:number,infracID:string,staffId:number?)
	userid = tonumber(userid)
	if userid == nil or typeof(infracID) ~= "string" then return false end

	local removed = nil
	local _,updated = serverUtil.UpdateDataInDDS(tostring(userid),InfractionDDS,function(stored)
		removed = nil
		local currInfractions = decodeInfractions(stored)
		if currInfractions == nil or typeof(currInfractions[infracID]) ~= "table" or currInfractions[infracID]["CanDelete"] ~= true then
			return nil
		end

		removed = currInfractions[infracID]
		currInfractions[infracID] = nil
		return HTTPS:JSONEncode(currInfractions)
	end)

	if not updated or removed == nil then return false end

	if logInfractions then
		local tempInfracInfo = table.clone(removed)
		task.defer(function()
			webhookUtil.SendLog(infractionsWebhook,webhookUtil.FormatInfractionLogWebhook(userid,tempInfracInfo,"DELETE"))
		end)
	end

	notifyListeners("InfractionDeleted",userid,infracID,staffId)
	return true,removed
end

module.RemovePlayerInfraction = function(userid:number,infracID,staffMem:Player)
	if infracID == nil or staffMem == nil then return end

	local staffRankID = tonumber(tostring(staffMem:GetAttribute("SRX_RANKID")))
	local mfr = tonumber(SETTINGS.ManageInfractionRank or SETTINGS.AdministrativeSettings.ManageInfractionRank)
	if staffRankID ~= nil and mfr ~= nil and staffRankID >= mfr then
		local deleted,record = module.DeletePlayerInfraction(userid,tostring(infracID),staffMem.UserId)
		if deleted then
			-- deletions made on the web panel are logged by the web panel itself
			local infractionType = typeof(record) == "table" and record.InfractionType or nil
			local target = game.Players:GetPlayerByUserId(tonumber(userid) or 0)
			logUtil.Moderation({
				Kind = "infraction-deleted";
				Source = "panel";
				Actor = staffMem;
				Target = target or tonumber(userid);
				Message = staffMem.Name .. " deleted " .. (if infractionType then "a " .. tostring(infractionType) .. " infraction" else "an infraction") .. " of " .. (if target then target.Name else "user " .. tostring(userid));
				Details = {infractionId = tostring(infracID), type = if infractionType then tostring(infractionType) else nil};
			})
		end
	end
end

module.GetPlayerInfractions = function(userid:number)
	local isValidPlayer,plrID = module.FindPlayer(nil,userid)

	if isValidPlayer and tonumber(plrID) ~= nil then
		local plrInfractions,loaded = serverUtil.GetDataFromDDS(tostring(plrID),InfractionDDS)
		if not loaded then return nil end

		return decodeInfractions(plrInfractions)
	end
	return nil
end

----------------------------------------------------------------

module.TrackPlayer = function(p1:Player,p2:Player,forceTrack:boolean)
	if p1 and p2 then
		if p1 == p2 then return end
		if forceTrack then
			CSC_Event:FireClient(p1,"track",p2)
			return
		end
		if table.find(trackedUsers[p1.UserId],p2.UserId) == nil then
			table.insert(trackedUsers[p1.UserId],p2.UserId)
			CSC_Event:FireClient(p1,"track",p2)
		end
	end
end

module.UntrackPlayer = function(p1:Player,p2:Player)
	if p1 and p2 then
		local idx = table.find(trackedUsers[p1.UserId],p2.UserId)
		if idx ~= nil then
			CSC_Event:FireClient(p1,"untrack",p2)
			table.remove(trackedUsers[p1.UserId],idx)
		end
	end
end

----------------------------------------------------------------
module.GetChatLogs = function(plr:Player)
	if plr:GetAttribute("SRX_CANUSEPANEL") then
		return chatlogs
	else
		return nil
	end
end
----------------------------------------------------------------
module.SetPlayerPrefix = function(plr:Player,prefix:string)
	if plr and typeof(prefix) == "string" and string.len(prefix) == 1 then
		plr:SetAttribute("SRX_PREFIX",prefix)
		task.spawn(module.SavePlayerSettings,plr)
	end
end

module.SetPlayerTheme = function(plr:Player,theme:string)
	if plr and theme then

		local themeInfo = serverUtil.FindTheme(theme)
		if themeInfo ~= nil then
			plr:SetAttribute("SRX_THEME",themeInfo.ThemeID)
			if themeInfo.ThemeTransparency ~= nil and tonumber(tostring(themeInfo.ThemeTransparency)) ~= nil then
				plr:SetAttribute("SRX_THEME_TRANSPARENCY",themeInfo.ThemeTransparency)
			else
				plr:SetAttribute("SRX_THEME_TRANSPARENCY",0)
			end
			PanelCSC_Event:FireClient(plr,"UPDATEPANELTHEME",tostring(themeInfo.ThemeID),themeInfo.ThemeTransparency)
			task.spawn(module.SavePlayerSettings,plr)
			notifyListeners("StaffUpdated",plr)
		end

	end
end

module.SetPlayerUIVersion = function(plr:Player,uiVersion:string)
	if plr and typeof(uiVersion) == "string" then
		plr:SetAttribute("SRX_UI_VERSION",string.lower(uiVersion))
		task.spawn(module.SavePlayerSettings,plr)
		notifyListeners("StaffUpdated",plr)
	end
end

-- whether the game's owner wants notifications about SRX updates (UpdateUtilities checks who's asking)
module.SetPlayerUpdateNotifications = function(plr:Player,enabled:boolean)
	if plr and typeof(enabled) == "boolean" then
		plr:SetAttribute("SRX_UPDATE_NOTIFICATIONS",enabled)
		task.spawn(module.SavePlayerSettings,plr)
	end
end

module.SavePlayerSettings = function(plr:Player)
	-- if the saved settings couldn't be read when they joined, these are defaults and must not replace them
	if plr and settingsLoaded[plr.UserId] == true then
		local currPlrSettings = {}

		for sN,sV in pairs(defaultSettingsTable) do
			local value = plr:GetAttribute(sN)
			if value ~= nil then
				currPlrSettings[sN] = value
			else
				currPlrSettings[sN] = sV
			end
		end

		serverUtil.SaveDataToDDS(tostring(plr.UserId),PlayerSettingsDDS,HTTPS:JSONEncode(currPlrSettings))
	end
end
----------------------------------------------------------------

-- returns true when it made a new request (help tickets also make one, for the player they report)
module.CreatePlayerHelpRequest = function(plr:Player)
	local helpCMDSettings = SETTINGS.HelpCMDSettings or SETTINGS.AdministrativeSettings.HelpCMDSettings
	if plr and helpCMDSettings ~= nil and helpCMDSettings["Enabled"] then
		if activeHelpRequests[plr.UserId] == nil then
			-- the value is when the request was made (unix time), so panels can show how long it has been waiting
			local requestedAt = os.time()
			activeHelpRequests[plr.UserId] = requestedAt
			serverUtil.FireToPanelUsers("CREATEHELPREQ",plr,requestedAt)
			return true
		end
	end
	return false
end

module.RemovePlayerHelpRequest = function(plr:Player)
	if plr then

		if activeHelpRequests[plr.UserId] then
			serverUtil.FireToPanelUsers("REMOVEHELPREQ",plr)
			activeHelpRequests[plr.UserId] = nil
		end
	end
end

module.HandlePlayerHelpRequest = function(plr1:Player,plr2:Player)
	if plr1 and plr2 then
		if activeHelpRequests[plr2.UserId] ~= nil then
			local helpCMDSettings = SETTINGS.HelpCMDSettings or SETTINGS.AdministrativeSettings.HelpCMDSettings
			if tonumber(tostring(helpCMDSettings["HandlerMinRank"])) <= tonumber(tostring(plr1:GetAttribute("SRX_RANKID"))) then
				logUtil.HelpRequestHandled(plr1,plr2)
				task.defer(function()
					module.RemovePlayerHelpRequest(plr2)
				end)

				local char1 = plr1.Character or plr1.CharacterAdded:Wait()
				local hrp1 = char1:WaitForChild("HumanoidRootPart")

				local char2 = plr2.Character or plr2.CharacterAdded:Wait()
				local hrp2 = char2:WaitForChild("HumanoidRootPart")

				hrp1.CFrame = CFrame.new(hrp2.CFrame.X,hrp2.CFrame.Y+10,hrp2.CFrame.Z)
			end
		end
	end
end

module.GetAllHelpRequests = function()
	return activeHelpRequests
end
----------------------------------------------------------------

module.UpdatePlayerCommandUse = function(plr:Player,cmdName:string)
	if plr and cmdName then
		if not serverUtil.PlayerCanUseCommand(plr,cmdName) then return end
		if playerCommandCount[tostring(plr.UserId)] == nil then
			playerCommandCount[tostring(plr.UserId)] = {}
		end
		local actualCMD = serverUtil.FindCommand(cmdName)
		if actualCMD ~= nil then
			actualCMD = tostring(actualCMD)
			local c = playerCommandCount[tostring(plr.UserId)][actualCMD]

			if c then
				playerCommandCount[tostring(plr.UserId)][actualCMD] += 1
			else
				playerCommandCount[tostring(plr.UserId)][actualCMD] = 1
			end

			PanelCSC_Event:FireClient(plr,"qactupdate","home")
		end
	end
end

----------------------------------------------------------------

-- returns nil when the ban history could not be read, otherwise { Banned, StartTime, Duration, DisplayReason, PrivateReason }
module.GetPlayerBanInfo = function(userid:number)
	userid = tonumber(userid)
	if userid == nil then return nil end

	local success, pages = pcall(function()
		return game.Players:GetBanHistoryAsync(userid)
	end)

	if not success or not pages then
		logUtil.Warn("Bans","Couldn't read a player's ban history from Roblox",{
			Print = "debug";
			Details = {userId = userid, error = tostring(pages)};
		})
		return nil
	end

	local firstEntry = pages:GetCurrentPage()[1]

	if firstEntry == nil or not firstEntry.Ban then
		return {Banned = false}
	end

	local info = {
		Banned = true,
		StartTime = firstEntry.StartTime,
		Duration = tonumber(firstEntry.Duration) or -1,
		DisplayReason = firstEntry.DisplayReason,
		PrivateReason = firstEntry.PrivateReason,
	}

	if info.Duration ~= -1 then
		local startDate = typeof(firstEntry.StartTime) == "string" and DateTime.fromIsoDate(firstEntry.StartTime) or nil
		if startDate == nil then
			logUtil.Warn("Bans","Roblox sent a ban start time that couldn't be read",{
				Print = "debug";
				Details = {userId = userid, startTime = tostring(firstEntry.StartTime)};
			})
			info.Banned = false
		else
			info.Banned = os.time() - startDate.UnixTimestamp < info.Duration
		end
	end

	return info
end

module.IsPlayerBanned = function(userid:number)
	if userid then
		local info = module.GetPlayerBanInfo(userid)
		if info == nil then return nil end
		return info.Banned
	end
	return false
end

-- duration is in days; nil, 0 or a negative number bans permanently
module.BanPlayer = function(userid:number,reason:string,privateReason:string,duration:number,excludeAlts:boolean)
	local succ,err = false,nil
	if tonumber(tostring(userid)) then

		if typeof(excludeAlts) ~= 'boolean' then
			excludeAlts = false
		end

		-- in days; nothing, 0 or less bans permanently. Ban commands from before V3 (which games keep, as SRX_Commands isn't
		-- part of the package) pass seconds instead, so values that big can only be seconds
		local days = tonumber(tostring(duration))
		if days == nil or days <= 0 then
			duration = -1
		elseif days > LEGACY_MAX_BAN_DAYS then
			duration = math.floor(days)
		else
			duration = math.max(1,math.floor(days * 86400))
		end

		reason = string.sub(reason ~= nil and tostring(reason) or "No Reason",1,400)
		privateReason = string.sub(privateReason ~= nil and tostring(privateReason) or "",1,1000)

		local banConfig = {
			UserIds = {tonumber(tostring(userid))},
			Duration = duration,
			DisplayReason = reason,
			PrivateReason = privateReason,
			ExcludeAltAccounts = excludeAlts,
			ApplyToUniverse = true,
		}

		succ,err = pcall(function()
			game.Players:BanAsync(banConfig)
		end)

	end
	return succ,err
end
module.UnbanPlayer = function(userid:number)
	local succ,err = false,nil
	if tonumber(tostring(userid)) then
		if module.IsPlayerBanned(userid) then
			local unbanConfig = {
				UserIds = {tonumber(tostring(userid))},
				ApplyToUniverse = true,
			}
			succ,err = pcall(function()
				game.Players:UnbanAsync(unbanConfig)
			end)

		else
			err = "PLAYER IS NOT BANNED"
		end
	end
	return succ,err
end

----------------------------------------------------------------
module.GetPlayerJoinCount = function(userid:number)
	if tonumber(tostring(userid)) == nil then return 0 end

	local joins = serverUtil.GetDataFromDDS(tostring(userid),PlayerJoinsDDS)

	if tonumber(tostring(joins)) == nil then joins = 0 end
	return joins
end

module.GetPlayerPlayTime = function(userid:number)
	if tonumber(tostring(userid)) == nil then return 0 end
	userid = tonumber(tostring(userid))
	if not playerJoinTime[userid] then return 0 end
	local pPTTime = tonumber(playerJoinTime[userid]["PreviousTotalTime"]) or 0
	local pJTime = tonumber(playerJoinTime[userid]["JoinTime"])

	if pJTime == nil then return pPTTime end

	return (os.time() - pJTime) + pPTTime
end
----------------------------------------------------------------
module.GetPlayerInformation = function(user)
	if user == nil or user == "" or user == 0 or user == "0" then return nil end

	if tonumber(user) then
		user = tonumber(user)
	else
		local succ1,uid = pcall(function()
			return game.Players:GetUserIdFromNameAsync(user)
		end)

		if succ1 == false or uid == nil then return nil end
		user = uid
	end

	local data = {
		DisplayName = nil;
		Username = nil;
		UserID = nil;
		IsBanned = nil;
		JoinCount = nil;
		AccountAge = nil;
		PlayTime = nil;
		IsOnline = false;
		IsInDifferentServer = false;
		ServerID = nil;
		RankID = nil;
		RankName = nil;
		RankColour = nil;
		CanUsePanel = nil;
		IsStaff = nil;
	}

	local succ,info = pcall(function()
		return US:GetUserInfosByUserIdsAsync({user})
	end)


	if succ and info ~= nil then
		for _,v in pairs(info) do
			data.DisplayName = v.DisplayName
			data.Username = v.Username
			data.UserID = v.Id
		end

		data.IsBanned = module.IsPlayerBanned(data.UserID)

		if data.IsBanned == nil then data.IsBanned = false end
		data.JoinCount = module.GetPlayerJoinCount(data.UserID)
		data.PlayTime = module.GetPlayerPlayTime(data.UserID)


		local _,_,plrObject = module.FindPlayer(nil,data.UserID)
		if plrObject then
			data.AccountAge = tostring(plrObject.AccountAge).." Days Old"
			data.IsOnline = true
			data.ServerID = currentServerID
			data.RankID = plrObject:GetAttribute("SRX_RANKID")
			data.RankName = plrObject:GetAttribute("SRX_RANKNAME")
			data.RankColour = plrObject:GetAttribute("SRX_RANKCOLOUR")
			data.CanUsePanel = plrObject:GetAttribute("SRX_CANUSEPANEL")
			data.IsStaff = plrObject:GetAttribute("SRX_IS_STAFF")
		else
			local serverInfo = getCrossServerPlayerInfo(data.UserID)
			if serverInfo ~= nil and serverInfo["ServerID"] ~= nil then
				data.IsOnline = true
				data.ServerID = serverInfo["ServerID"]
				data.IsInDifferentServer = tostring(serverInfo["ServerID"]) ~= tostring(currentServerID)
				data.RankID = serverInfo["RankID"]
				data.RankName = serverInfo["RankName"]
				data.RankColour = serverInfo["RankColour"]
				data.CanUsePanel = serverInfo["CanUsePanel"]
				data.IsStaff = serverInfo["IsStaff"]
			elseif saveRanks then
				local savedRankId = module.DecodeSavedRank(serverUtil.GetDataFromDDS(tostring(data.UserID),RankDDS))
				if savedRankId ~= nil then
					data.RankName,data.RankID,data.RankColour,data.CanUsePanel,data.IsStaff = serverUtil.FindRank(savedRankId)
				end
			end
		end
	end


	return data
end
----------------------------------------------------------------

module.GetStaffCount = function()
	return staffCount
end

----------------------------------------------------------------

module.GetMostUsedCommands = function(plr:Player,numOfCmd:number)
	if plr and numOfCmd then
		local uid = tostring(plr.UserId)
		local counts = playerCommandCount[uid]

		if counts == nil then return {} end

		local sorted = {}
		for cmdName,uses in pairs(counts) do
			if serverUtil.PlayerCanUseCommand(plr,cmdName) then
				table.insert(sorted,{Command = cmdName, Uses = uses})
			end
		end

		table.sort(sorted,function(a,b)
			return a.Uses > b.Uses
		end)

		local result = {}
		for i=1,math.min(numOfCmd,#sorted) do
			table.insert(result,sorted[i])
		end


		return result
	end

	return nil
end

----------------------------------------------------------------


return module
