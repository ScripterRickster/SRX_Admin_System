--[[
	Update checker: compares this game's SRX version with the latest release on GitHub and tells the game's owner when
	there's a newer one (UpdateCheckerSettings in SRXAdminSettings).

	- The owner gets a notification when they join (unless they turned update notifications off in the V3 panel), and
	  the V3 panel shows them an update card. Nobody else sees any of it.
	- A server only asks GitHub while the owner is in it, at most every few hours, because GitHub allows few requests
	  without an account and Roblox servers share their addresses. It needs "Allow HTTP Requests".
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")

local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))
local EVENTS = _G.SRX_EVENTS
local UTILITIES = _G.SRX_UTILITIES

local webhookUtil = require(UTILITIES.WebhookUtilities)
local playerUtil = require(UTILITIES.PlayerUtilities)

local CSC_Event = EVENTS:WaitForChild("CSC_Event")
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")

local module = {}

----------------------------------------------------------------

local LATEST_RELEASE_API = "https://api.github.com/repos/ScripterRickster/SRX_Admin_System/releases/latest"
local RELEASES_PAGE = "https://github.com/ScripterRickster/SRX_Admin_System/releases/latest"
local CHECK_EVERY = 6 * 60 * 60
local RETRY_AFTER_FAILURE = 30 * 60
-- how long to wait for a joining owner's saved settings before going ahead without them
local SETTINGS_WAIT = 60

local latestRelease = nil -- { Version, Name, Url, PublishedAt } from the last successful check
local checkedAt,failedAt = nil,nil
local checking = false
local notifiedVersion = {} -- [userId] = the version they were already told about in this server
local started = false

----------------------------------------------------------------

local function getSettings()
	local updateSettings = SETTINGS.UpdateCheckerSettings
	if typeof(updateSettings) ~= "table" then
		updateSettings = {}
	end
	-- both default to on, including for settings files from before the update checker
	return {
		Enabled = updateSettings.Enabled ~= false;
		NotifyOwner = updateSettings.NotifyOwner ~= false;
	}
end

-- "v3.1.0", "3.1" or "SRX 3.1.0" -> {3,1,0}
local function parseVersion(text:any):{number}?
	local parts = {}
	for number in string.gmatch(tostring(text or ""),"%d+") do
		table.insert(parts,tonumber(number))
		if #parts == 3 then break end
	end
	return if #parts > 0 then parts else nil
end

local function isNewer(candidate:{number},current:{number}):boolean
	for i = 1,math.max(#candidate,#current) do
		local a,b = candidate[i] or 0,current[i] or 0
		if a ~= b then
			return a > b
		end
	end
	return false
end

module.GetCurrentVersion = function():string
	return tostring(_G.SRX_ADMINSYS:GetAttribute("ADMIN_VERSION") or "")
end

module.IsGameOwner = function(plr:Player?):boolean
	local ownerId = tonumber(webhookUtil.getGameOwnerId()) or 0
	return plr ~= nil and ownerId ~= 0 and plr.UserId == ownerId
end

----------------------------------------------------------------

local function fetchLatestRelease()
	local succ,response = pcall(function()
		return HttpService:RequestAsync({
			Url = LATEST_RELEASE_API;
			Method = "GET";
			Headers = {["Accept"] = "application/vnd.github+json"};
		})
	end)
	if not succ then
		return nil,tostring(response)
	end
	if not response.Success then
		return nil,"GitHub responded with "..tostring(response.StatusCode)
	end

	local decoded,release = pcall(function()
		return HttpService:JSONDecode(response.Body)
	end)
	if not decoded or typeof(release) ~= "table" or typeof(release.tag_name) ~= "string" or release.draft or release.prerelease then
		return nil,"GitHub sent an unexpected response"
	end

	return {
		Version = (string.gsub(release.tag_name,"^[vV]",""));
		Name = typeof(release.name) == "string" and release.name ~= "" and release.name or release.tag_name;
		Url = typeof(release.html_url) == "string" and release.html_url or RELEASES_PAGE;
		PublishedAt = typeof(release.published_at) == "string" and release.published_at or nil;
	},nil
end

-- asks GitHub unless it was asked recently (or another check is already running)
local function checkForUpdate()
	if checking then
		while checking do
			task.wait(0.5)
		end
		return
	end

	local now = os.time()
	if checkedAt and now - checkedAt < CHECK_EVERY then return end
	if failedAt and now - failedAt < RETRY_AFTER_FAILURE then return end

	checking = true
	local release,problem = fetchLatestRelease()
	checking = false

	if release then
		latestRelease = release
		checkedAt = os.time()
		failedAt = nil
	else
		-- no "Allow HTTP Requests", GitHub's limit for shared server addresses, or no release yet: try again later
		failedAt = os.time()
		if SETTINGS.EnableDebugComments or (SETTINGS.GeneralSettings and SETTINGS.GeneralSettings.EnableDebugComments) then
			warn("SRX ADMIN SYSTEM | couldn't check GitHub for updates: "..tostring(problem))
		end
	end
end

-- what the V3 panel shows the owner (nil for everyone else, or when the update checker is off)
module.GetUpdateInfo = function(plr:Player?)
	local updateSettings = getSettings()
	if not updateSettings.Enabled or not module.IsGameOwner(plr) then
		return nil
	end

	local current = module.GetCurrentVersion()
	local currentParts = parseVersion(current)
	local latestParts = latestRelease and parseVersion(latestRelease.Version)

	return {
		Current = current;
		Latest = latestRelease and latestRelease.Version or nil;
		Name = latestRelease and latestRelease.Name or nil;
		Url = latestRelease and latestRelease.Url or RELEASES_PAGE;
		PublishedAt = latestRelease and latestRelease.PublishedAt or nil;
		UpdateAvailable = currentParts ~= nil and latestParts ~= nil and isNewer(latestParts,currentParts);
		CheckedAt = checkedAt;
		-- whether the game allows update notifications at all, and whether this owner wants them
		NotificationsAllowed = updateSettings.NotifyOwner;
		NotificationsEnabled = plr ~= nil and plr:GetAttribute("SRX_UPDATE_NOTIFICATIONS") ~= false;
	}
end

local function sendUpdateInfo(plr:Player)
	local info = module.GetUpdateInfo(plr)
	if info == nil or plr.Parent ~= Players then return end

	-- the V3 panel shows the update card whether or not notifications are on
	PanelCSC_Event:FireClient(plr,"updateinfo",info)

	if info.UpdateAvailable and info.NotificationsAllowed and info.NotificationsEnabled and notifiedVersion[plr.UserId] ~= info.Latest then
		notifiedVersion[plr.UserId] = info.Latest
		CSC_Event:FireClient(plr,"NOTIFICATION","SRX UPDATE AVAILABLE",
			"SRX "..tostring(info.Latest).." is out (this game runs "..tostring(info.Current).."). Update the SRX package in Studio and publish to get it.")
	end
end

local function ownerJoined(plr:Player)
	-- the owner's saved settings (including whether they want update notifications) load as they join
	local waited = 0
	while plr.Parent == Players and plr:GetAttribute("SRX_UPDATE_NOTIFICATIONS") == nil and waited < SETTINGS_WAIT do
		task.wait(1)
		waited += 1
	end
	if plr.Parent ~= Players then return end

	checkForUpdate()
	sendUpdateInfo(plr)
end

-- the V3 panel asks for update info when it opens; the owner gets it pushed again once a check finishes
module.RefreshForPanel = function(plr:Player)
	if not module.IsGameOwner(plr) or not getSettings().Enabled then return end
	task.spawn(function()
		checkForUpdate()
		sendUpdateInfo(plr)
	end)
end

-- the owner's own switch for update notifications (V3 panel settings)
module.SetNotificationsEnabled = function(plr:Player,enabled:boolean)
	if not module.IsGameOwner(plr) or not getSettings().Enabled then return end
	playerUtil.SetPlayerUpdateNotifications(plr,enabled == true)
	sendUpdateInfo(plr)
end

module.Start = function()
	if started or not getSettings().Enabled then return end
	started = true

	Players.PlayerAdded:Connect(function(plr)
		if module.IsGameOwner(plr) then
			task.spawn(ownerJoined,plr)
		end
	end)
	Players.PlayerRemoving:Connect(function(plr)
		notifiedVersion[plr.UserId] = nil
	end)
	for _,plr in ipairs(Players:GetPlayers()) do
		if module.IsGameOwner(plr) then
			task.spawn(ownerJoined,plr)
		end
	end

	-- servers that stay up for a long time look again while the owner is around
	task.spawn(function()
		while true do
			task.wait(CHECK_EVERY)
			for _,plr in ipairs(Players:GetPlayers()) do
				if module.IsGameOwner(plr) then
					task.spawn(function()
						checkForUpdate()
						sendUpdateInfo(plr)
					end)
				end
			end
		end
	end)
end

return module
