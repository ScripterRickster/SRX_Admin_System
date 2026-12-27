--[[
	Update checker: compares this game's SRX version with the latest release on GitHub and tells the game's owner when
	there's a newer one (UpdateCheckerSettings in SRXAdminSettings).

	- Games on a full release only hear about full releases. Games running something newer than the latest full release
	  (a pre-release) also hear about newer pre-releases.
	- The owner gets a notification when they join (unless they turned update notifications off in the V3 panel), and
	  the V3 panel shows them an update card. Nobody else sees any of it.
	- A server only looks while the owner is in it, at most every few hours. It needs "Allow HTTP Requests".
]]

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")

local SETTINGS = require(_G.SRX_ADMINSYS:WaitForChild("SRXAdminSettings"))
local EVENTS = _G.SRX_EVENTS
local UTILITIES = _G.SRX_UTILITIES

local webhookUtil = require(UTILITIES.WebhookUtilities)
local playerUtil = require(UTILITIES.PlayerUtilities)
local logUtil = require(UTILITIES.LogUtilities)

local CSC_Event = EVENTS:WaitForChild("CSC_Event")
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")

local module = {}

----------------------------------------------------------------

-- where the list of releases is, pre-releases included. They're asked in this order until one has it, and all of them
-- answer like GitHub's API. GitHub itself comes last: without an account, it only takes 60 requests an hour from an address,
-- and Roblox's servers share theirs with thousands of games, so it nearly always turns game servers away (403).
local SOURCES = {
	-- .github/workflows/release-list.yml keeps this one up to date
	{Name = "jsDelivr"; Url = "https://cdn.jsdelivr.net/gh/ScripterRickster/SRX_Admin_System@release-list/releases.json"};
	{Name = "the SR Studios website"; Url = "https://sr-studios.onrender.com/api/srx/releases"};
	{Name = "GitHub"; Url = "https://api.github.com/repos/ScripterRickster/SRX_Admin_System/releases?per_page=10"};
}
local RELEASES_PAGE = "https://github.com/ScripterRickster/SRX_Admin_System/releases"
local CHECK_EVERY = 6 * 60 * 60
local RETRY_AFTER_FAILURE = 30 * 60
-- how long to wait for a joining owner's saved settings before going ahead without them
local SETTINGS_WAIT = 60

-- from the last successful check: the highest full release (Stable) and the highest release of any kind (Newest), each
-- { Version, Parts, Name, Url, PublishedAt, PreRelease }
local releases = nil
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

-- one release from a source's list, or nil for drafts and tags without a version number
local function readRelease(raw:any)
	if typeof(raw) ~= "table" or typeof(raw.tag_name) ~= "string" or raw.draft == true then
		return nil
	end
	local version = (string.gsub(raw.tag_name,"^[vV]",""))
	local parts = parseVersion(version)
	if parts == nil then
		return nil
	end
	return {
		Version = version;
		Parts = parts;
		Name = typeof(raw.name) == "string" and raw.name ~= "" and raw.name or raw.tag_name;
		Url = typeof(raw.html_url) == "string" and raw.html_url or RELEASES_PAGE;
		PublishedAt = typeof(raw.published_at) == "string" and raw.published_at or nil;
		PreRelease = raw.prerelease == true;
	}
end

-- the releases one of SOURCES has, or nil and what went wrong
local function askSource(source)
	local succ,response = pcall(function()
		return HttpService:RequestAsync({
			Url = source.Url;
			Method = "GET";
			Headers = {["Accept"] = "application/json"};
		})
	end)
	if not succ then
		return nil,source.Name.." couldn't be reached ("..tostring(response)..")"
	end
	if not response.Success then
		return nil,source.Name.." responded with "..tostring(response.StatusCode)
	end

	local decoded,list = pcall(function()
		return HttpService:JSONDecode(response.Body)
	end)
	if not decoded or typeof(list) ~= "table" then
		return nil,source.Name.." sent an unexpected response"
	end

	-- the highest versions, not the most recent releases, so a fix for an older version never counts as the latest
	local found = {}
	for _,raw in ipairs(list) do
		local release = readRelease(raw)
		if release then
			if not release.PreRelease and (found.Stable == nil or isNewer(release.Parts,found.Stable.Parts)) then
				found.Stable = release
			end
			if found.Newest == nil or isNewer(release.Parts,found.Newest.Parts) then
				found.Newest = release
			end
		end
	end
	if found.Newest == nil then
		return nil,source.Name.." has no releases yet"
	end
	return found,nil
end

local function fetchReleases()
	local problems = {}
	for _,source in ipairs(SOURCES) do
		local found,problem = askSource(source)
		if found then
			return found,nil
		end
		table.insert(problems,problem)
		-- the others can't be asked either then
		if string.find(string.lower(problem),"http requests are not enabled",1,true) then break end
	end
	return nil,table.concat(problems,", ")
end

-- the release a game on `currentParts` is compared with: games running something newer than the latest full release
-- are on a pre-release, so newer pre-releases count for them too
local function releaseFor(currentParts:{number}?)
	if releases == nil then
		return nil
	end
	local stable = releases.Stable
	if stable == nil or (currentParts ~= nil and isNewer(currentParts,stable.Parts)) then
		return releases.Newest
	end
	return stable
end

-- looks for new releases unless it did so recently (or another check is already running)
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
	local found,problem = fetchReleases()
	checking = false

	if found then
		releases = found
		checkedAt = os.time()
		failedAt = nil
	else
		-- no "Allow HTTP Requests", or none of the sources could be reached: try again later
		failedAt = os.time()
		logUtil.Warn("Updates","Couldn't check for updates: "..tostring(problem),{Print = "debug"})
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
	local latest = releaseFor(currentParts)

	return {
		Current = current;
		Latest = latest and latest.Version or nil;
		Name = latest and latest.Name or nil;
		Url = latest and latest.Url or RELEASES_PAGE;
		PublishedAt = latest and latest.PublishedAt or nil;
		PreRelease = latest ~= nil and latest.PreRelease;
		UpdateAvailable = currentParts ~= nil and latest ~= nil and isNewer(latest.Parts,currentParts);
		-- this game runs a version that isn't out yet
		Ahead = currentParts ~= nil and latest ~= nil and isNewer(currentParts,latest.Parts);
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
			"SRX "..tostring(info.Latest)..(if info.PreRelease then " (pre-release)" else "").." is out (this game runs "..tostring(info.Current).."). Update the SRX package in Studio (or get the model from the GitHub release) and publish to get it.")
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
