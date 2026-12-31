--[[
	Notes staff write about players, which only staff can see: on the panel's User Lookup page, and on the web panel.

	They're kept in the game's DataStore (scope PLAYERNOTES, the key is the player's user id) as JSON of
	{ [note id] = { Text, StaffMemberID, Time, Source ("game" or "web") } }, like infractions. The web panel reads that too
	when it has an Open Cloud key.

	Other staff get to see what someone writes here, so it goes through Roblox's filter first, and everyone can only write one
	a minute (see TakeTextTurn in ServerUtilities).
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
local serverUtil = require(UTILITIES.ServerUtilities)
local playerUtil = require(UTILITIES.PlayerUtilities)
local crossServer = require(UTILITIES.CrossServerUtilities)
local logUtil = require(UTILITIES.LogUtilities)
----------------------------------------------------------------
local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local DataStoreService = game:GetService("DataStoreService")
----------------------------------------------------------------
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")
----------------------------------------------------------------
local NoteDDS = DataStoreService:GetDataStore(SETTINGS.DatastoreName or SETTINGS.DatastoreSettings.DatastoreName,"PLAYERNOTES")
local MAX_NOTES = 100 -- for each player
local MAX_CHARACTERS = 500
local MAX_BYTES = 2000 -- the same, as characters can take up to 4 bytes
local TRY_AGAIN = "The note couldn't be saved. Try again in a moment."

local createdListeners,deletedListeners = {},{}
----------------------------------------------------------------

-- settings from before 3.5 don't have PlayerNotes: staff from rank 1 on can write notes then, and whoever can delete
-- infractions can delete other people's
local function noteSettings()
	local administrative = if typeof(SETTINGS.AdministrativeSettings) == "table" then SETTINGS.AdministrativeSettings else {}
	local settings = SETTINGS.PlayerNotes
	if settings == nil then
		settings = administrative.PlayerNotes
	end
	if typeof(settings) ~= "table" then
		settings = {Enabled = settings == nil or settings == true}
	end
	return settings,administrative
end

module.IsEnabled = function():boolean
	return noteSettings().Enabled ~= false
end

module.MinRank = function():number
	return serverUtil.RankSetting("PlayerNotes.MinRank",noteSettings().MinRank,1)
end

module.DeleteRank = function():number
	local settings,administrative = noteSettings()
	return serverUtil.RankSetting("PlayerNotes.DeleteRank",settings.DeleteRank,tonumber(SETTINGS.ManageInfractionRank or administrative.ManageInfractionRank) or math.huge)
end

-- whether someone sees and writes notes: staff only
module.CanUse = function(plr:Player):boolean
	return module.IsEnabled() and serverUtil.IsStaffAtLeast(plr,module.MinRank())
end

-- whether someone can delete other people's notes
module.CanDeleteAll = function(plr:Player):boolean
	return module.CanUse(plr) and (tonumber(plr:GetAttribute("SRX_RANKID")) or -math.huge) >= module.DeleteRank()
end

-- callback(userId, note) and callback(userId, noteId, staffId) for the notes this server saves and deletes
module.OnCreated = function(callback:(number,any) -> ())
	table.insert(createdListeners,callback)
end
module.OnDeleted = function(callback:(number,string,number?) -> ())
	table.insert(deletedListeners,callback)
end

----------------------------------------------------------------

local function decode(stored:any):any
	if stored == nil then return {} end
	if typeof(stored) == "table" then return stored end
	local ok,decoded = pcall(function()
		return HttpService:JSONDecode(stored)
	end)
	return if ok and typeof(decoded) == "table" then decoded else nil
end

local function present(noteId:string,record:any)
	return {
		Id = noteId;
		Text = tostring(record.Text or "");
		StaffId = tonumber(record.StaffMemberID);
		Time = tonumber(record.Time) or 0;
		Source = if record.Source == "web" then "web" else "game";
	}
end

local function toPanels(userId:number)
	for _,plr in ipairs(Players:GetPlayers()) do
		if module.CanUse(plr) then
			PanelCSC_Event:FireClient(plr,"playernotes",userId)
		end
	end
end

local function announce(userId:number)
	toPanels(userId)
	crossServer.Share("notes",{user = userId})
end

crossServer.OnShared("notes",function(data)
	local userId = tonumber(data.user)
	if userId then
		toPanels(userId)
	end
end)

-- a player's notes, newest first; nil when they couldn't be read
module.Get = function(userId:number):{any}?
	local stored,loaded = serverUtil.GetDataFromDDS(tostring(userId),NoteDDS,true)
	local records = if loaded then decode(stored) else nil
	if records == nil then return nil end
	local list = {}
	for noteId,record in pairs(records) do
		if typeof(record) == "table" then
			table.insert(list,present(tostring(noteId),record))
		end
	end
	table.sort(list,function(a,b)
		if a.Time ~= b.Time then
			return a.Time > b.Time
		end
		return a.Id < b.Id
	end)
	return list
end

-- saves a note: {Id (optional), Text (filtered already), StaffId, Source}. Returns it, or nil and why it didn't work.
module.Add = function(userId:number,note:any):(any,string?)
	if not playerUtil.FindPlayer(nil,userId) then
		return nil,"There's no player with that user ID."
	end
	local noteId = note.Id or HttpService:GenerateGUID(false)
	local record = {Text = note.Text, StaffMemberID = note.StaffId, Time = os.time(), Source = note.Source}

	-- (Roblox can report an error although the note was saved. The next try finds it then, so isAdded stays true.)
	local problem,known,isAdded = nil,nil,false
	local _,updated = serverUtil.UpdateDataInDDS(tostring(userId),NoteDDS,function(stored)
		problem,known = nil,nil
		local records = decode(stored)
		if records == nil then -- unreadable data is never overwritten
			problem = TRY_AGAIN
			return nil
		end
		known = records[noteId] -- the web panel sent it a second time
		if known then return nil end
		local count = 0
		for _ in pairs(records) do
			count += 1
		end
		if count >= MAX_NOTES then
			problem = "This player has "..MAX_NOTES.." notes already. Delete one of them first."
			return nil
		end
		records[noteId] = record
		isAdded = true
		return HttpService:JSONEncode(records)
	end)
	if known and not isAdded then
		return present(noteId,known),nil
	end
	if not updated or problem then
		return nil,problem or TRY_AGAIN
	end

	local saved = present(noteId,record)
	announce(userId)
	for _,callback in ipairs(createdListeners) do
		task.spawn(callback,userId,saved)
	end
	return saved,nil
end

-- deletes a note. onlyBy: the user id of who has to have written it (nil: anyone). Returns whether it's gone, or false and
-- why not.
module.Delete = function(userId:number,noteId:string,staffId:number?,onlyBy:number?):(boolean,string?)
	local problem,found = nil,false -- (found stays true once it was deleted, like isAdded above)
	local _,updated = serverUtil.UpdateDataInDDS(tostring(userId),NoteDDS,function(stored)
		problem = nil
		local records = decode(stored)
		if records == nil then
			problem = TRY_AGAIN
			return nil
		end
		local record = records[noteId]
		if record == nil then return nil end
		if onlyBy and tonumber(record.StaffMemberID) ~= onlyBy then
			problem = "You can only delete your own notes."
			return nil
		end
		found = true
		records[noteId] = nil
		return HttpService:JSONEncode(records)
	end)
	if not updated or problem then
		return false,problem or TRY_AGAIN
	end
	if found then
		announce(userId)
		for _,callback in ipairs(deletedListeners) do
			task.spawn(callback,userId,noteId,staffId)
		end
	end
	return true,nil
end

----------------------------------------------------------------
-- the panel's requests: nil when the player can't do this

local function nameOf(userId:number):string
	local plr = Players:GetPlayerByUserId(userId)
	if plr then return plr.Name end
	local ok,name = pcall(function()
		return Players:GetNameFromUserIdAsync(userId)
	end)
	return if ok and typeof(name) == "string" then name else "user "..userId
end

-- (what the note says stays out of the logs, as not everyone who sees those may see notes)
local function logNote(op:string,plr:Player,userId:number)
	local name = nameOf(userId)
	logUtil.Moderation({
		Kind = "note-"..op;
		Source = "panel";
		Actor = plr;
		Target = {userId = userId, username = name};
		Message = plr.Name.." "..op.." a note about "..name;
	})
end

module.GetForPanel = function(plr:Player,userId:any)
	userId = serverUtil.CleanUserId(userId)
	if userId == nil or not module.CanUse(plr) then return nil end
	local notes = module.Get(userId)
	return if notes then {Notes = notes} else nil
end

module.AddFromPanel = function(plr:Player,userId:any,text:any)
	userId = serverUtil.CleanUserId(userId)
	if userId == nil or not module.CanUse(plr) then return nil end
	local cleaned = serverUtil.CleanInput(text,MAX_CHARACTERS)
	if cleaned == nil then
		return {Ok = false, Message = "Write a note of up to "..MAX_CHARACTERS.." characters."}
	end
	local wait,giveBack = serverUtil.TakeTextTurn(plr,"notes")
	if wait > 0 then
		return {Ok = false, Message = "You can write another note in "..wait.." second"..(if wait == 1 then "" else "s")..".", Wait = wait}
	end
	local filtered = serverUtil.FilterText(cleaned,plr.UserId,MAX_BYTES)
	if filtered == nil then
		giveBack()
		return {Ok = false, Message = "Roblox couldn't filter your note, so it wasn't saved. Try again in a moment."}
	end
	local note,problem = module.Add(userId,{Text = filtered, StaffId = plr.UserId, Source = "game"})
	if note == nil then
		giveBack()
		return {Ok = false, Message = problem or TRY_AGAIN}
	end
	task.spawn(logNote,"added",plr,userId)
	return {Ok = true, Note = note}
end

module.DeleteFromPanel = function(plr:Player,userId:any,noteId:any)
	userId = serverUtil.CleanUserId(userId)
	if userId == nil or typeof(noteId) ~= "string" or not module.CanUse(plr) then return nil end
	local deleted,problem = module.Delete(userId,noteId,plr.UserId,if module.CanDeleteAll(plr) then nil else plr.UserId)
	if not deleted then
		return {Ok = false, Message = problem or TRY_AGAIN}
	end
	task.spawn(logNote,"deleted",plr,userId)
	return {Ok = true}
end

return module
