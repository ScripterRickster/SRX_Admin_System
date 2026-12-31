--[[
	Help tickets: players report someone in the ticket window, and staff read, answer and close the tickets on the panel, on
	the web panel or from Discord.

	They're kept in the game's DataStore (scope HELPTICKETS), so they work in every server and without the web panel:
	- "u<user id>" has the last tickets a player sent, with everything in them
	- "open" lists the open tickets of all players, with just enough of each for the panel's list

	Roblox restricts games where players can hold a conversation outside of its own chat (see
	https://create.roblox.com/docs/ui/temporary-limits), so this is no chat: players send a ticket at most once a minute and
	can't write back in one, staff answer at most once a minute, and all of it goes through Roblox's filter first.

	Ticket: { Id, UserId, Username, TargetId, TargetName, Reason, Evidence, Notes, CreatedAt, Status ("open" or "closed"),
	ClosedAt, ClosedBy = {UserId, Username}, Answers = {{Id, StaffId, StaffName, Text, At, Source}, ...}, Seen (how many of the
	answers the player has seen) }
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
local CSC_Event = EVENTS:WaitForChild("CSC_Event")
local PanelCSC_Event = EVENTS:WaitForChild("PanelCSC_Event")
----------------------------------------------------------------
local TicketDDS = DataStoreService:GetDataStore(SETTINGS.DatastoreName or SETTINGS.DatastoreSettings.DatastoreName,"HELPTICKETS")
local OPEN_KEY = "open"

local MAX_KEPT = 10 -- tickets kept for each player
local MAX_OPEN_EACH = 5 -- how many of those can be open
local MAX_OPEN = 200 -- open tickets on the list: past that, the oldest ones make way
local MAX_ANSWERS = 10
local MAX_CHARACTERS = 500 -- of an answer
local MAX_BYTES = 2000 -- the same, as characters can take up to 4 bytes
local PREVIEW_CHARACTERS = 120
local DAY = 86400
local OPEN_FOR = 90 * DAY -- a ticket nobody answered or closed for this long is closed
local RETRY_LIST_AFTER = 30 -- seconds until the list is saved again when that didn't work
local SEEN_AFTER = 5 -- seconds someone has to stay after an answer was shown to them for it to count as seen
local MAX_SENT_BYTES = 500 -- of an answer's text in a message to another server
-- how long what was read from the DataStore counts, in seconds. Changes made in other servers are heard of right away, so
-- this is only for the ones that got lost on the way
local LIST_FRESH_FOR = 60
local TICKETS_FRESH_FOR = 60
local MIN_READ_GAP = 5
local UNFILTERED = "(couldn't be filtered)"
local TRY_AGAIN = "The ticket couldn't be saved. Try again in a moment."
local GONE = "That ticket isn't there any more."
local CLOSED = "That ticket is closed already."

local openTickets:{[string]: any}? = nil -- [ticket id] = summary, once it was read
local openReadAt = -math.huge
local readingOpen = false
local known:{[number]: any} = {} -- [userId] = {Tickets = {...}, At = os.clock()}
local reading:{[number]: boolean} = {} -- [userId] = true while their tickets are being read
local failedAt:{[number]: number} = {} -- [userId] = os.clock() when they couldn't be read
local listeners = {}
local unsaved:{[string]: any} = {} -- [ticket id] = the ticket: what isn't on the stored list yet as it should be
local savingLater = false
----------------------------------------------------------------

local function helpTicketSettings()
	local settings = SETTINGS.HelpTickets or (SETTINGS.AdministrativeSettings and SETTINGS.AdministrativeSettings.HelpTickets)
	return if typeof(settings) == "table" then settings else {}
end

module.IsEnabled = function():boolean
	return helpTicketSettings().Enabled == true
end

-- the lowest rank that sees and answers tickets (settings from before 3.5 don't have it, so the one for help requests counts)
module.MinRank = function():number
	local requests = SETTINGS.HelpCMDSettings or (SETTINGS.AdministrativeSettings and SETTINGS.AdministrativeSettings.HelpCMDSettings)
	local forRequests = if typeof(requests) == "table" then requests.HandlerMinRank else nil
	return serverUtil.RankSetting("HelpTickets.HandlerMinRank",helpTicketSettings().HandlerMinRank,serverUtil.RankSetting("HelpCMDSettings.HandlerMinRank",forRequests,1))
end

-- whether someone sees and answers tickets on the panel: staff only
module.CanHandle = function(plr:Player):boolean
	return module.IsEnabled() and serverUtil.IsStaffAtLeast(plr,module.MinRank())
end

-- callback(op, ticket) for every ticket this server opens ("new"), answers ("answered") or closes ("closed"), and for the
-- open ones of players who join ("open")
module.OnChange = function(callback:(string,any) -> ())
	table.insert(listeners,callback)
end

----------------------------------------------------------------
-- the DataStore

local function decode(stored:any):any
	if stored == nil then return {} end
	if typeof(stored) == "table" then return stored end
	local ok,decoded = pcall(function()
		return HttpService:JSONDecode(stored)
	end)
	return if ok and typeof(decoded) == "table" then decoded else nil
end

-- when something last happened to a ticket (or to its summary on the list)
local function lastActivity(ticket:any):number
	local at = tonumber(ticket.LastAnswerAt) or tonumber(ticket.CreatedAt) or 0
	for _,answer in ipairs(if typeof(ticket.Answers) == "table" then ticket.Answers else {}) do
		at = math.max(at,tonumber(answer.At) or 0)
	end
	return at
end

-- a player's tickets from what's stored, or nil when it can't be read. Ones that were left alone for too long are closed.
local function decodeTickets(stored:any):any
	local tickets = decode(stored)
	for _,ticket in ipairs(tickets or {}) do
		local closesAt = lastActivity(ticket) + OPEN_FOR
		if ticket.Status == "open" and os.time() > closesAt then
			ticket.Status = "closed"
			ticket.ClosedAt = closesAt
		end
	end
	return tickets
end

local function keepKnown(userId:number,tickets:{any})
	known[userId] = {Tickets = tickets, At = os.clock()}
	-- players in this server stay known until they leave; others were only looked at by staff
	local others = 0
	for otherId in pairs(known) do
		if Players:GetPlayerByUserId(otherId) == nil then
			others += 1
		end
	end
	if others > 50 then
		for otherId in pairs(known) do
			if otherId ~= userId and Players:GetPlayerByUserId(otherId) == nil then
				known[otherId] = nil
			end
		end
	end
end

-- the tickets a player sent, oldest first; nil when they couldn't be read. Whoever asks while they're being read gets the
-- same answer: players can ask for theirs as often as they like, and the game's own data shares the DataStore's budget.
local function readTickets(userId:number,freshFor:number?):{any}?
	local askedAt = os.clock()
	while reading[userId] do
		task.wait(0.1)
	end
	local entry = known[userId]
	if entry and (entry.At >= askedAt or os.clock() - entry.At < (freshFor or TICKETS_FRESH_FOR)) then
		return entry.Tickets
	elseif failedAt[userId] and failedAt[userId] >= askedAt then
		return nil
	end
	reading[userId] = true
	local stored,loaded = serverUtil.GetDataFromDDS("u"..userId,TicketDDS,true)
	reading[userId] = nil
	local tickets = if loaded then decodeTickets(stored) else nil
	failedAt[userId] = if tickets == nil then os.clock() else nil
	if tickets == nil then return nil end
	keepKnown(userId,tickets)
	return tickets
end

-- changes what's stored of a player's tickets. change(tickets) returns the ticket it changed, or nil and why it can't.
-- Returns the ticket, or nil and why it didn't work.
--
-- change can run more than once: when another server saved something in between, or when Roblox reports an error. It may
-- have saved the change all the same then, so change has to know its own work when it finds it there already.
local function changeTickets(userId:number,change:({any}) -> (any,string?)):(any,string?)
	local changed,problem,tickets = nil,nil,nil
	local _,updated = serverUtil.UpdateDataInDDS("u"..userId,TicketDDS,function(stored)
		changed,problem = nil,nil
		tickets = decodeTickets(stored)
		if tickets == nil then return nil end -- unreadable data is never overwritten
		changed,problem = change(tickets)
		if changed == nil then return nil end
		return HttpService:JSONEncode(tickets)
	end)
	if not updated or tickets == nil then
		return nil,TRY_AGAIN
	end
	keepKnown(userId,tickets)
	return changed,problem
end

local function findTicket(tickets:{any},ticketId:string):any
	for _,ticket in ipairs(tickets) do
		if ticket.Id == ticketId then
			return ticket
		end
	end
	return nil
end

-- text cut to a number of characters
local function shorten(text:string,characters:number):string
	local length = utf8.len(text)
	if length == nil or length <= characters then return text end
	return string.sub(text,1,(utf8.offset(text,characters + 1) or #text + 1) - 1).."…"
end

-- a ticket as the panel's list shows it
local function summaryOf(ticket:any)
	local last = ticket.Answers[#ticket.Answers]
	return {
		Id = ticket.Id;
		UserId = ticket.UserId;
		Username = ticket.Username;
		TargetId = ticket.TargetId;
		TargetName = ticket.TargetName;
		Reason = shorten(ticket.Reason,PREVIEW_CHARACTERS);
		CreatedAt = ticket.CreatedAt;
		Answers = #ticket.Answers;
		LastAnswerAt = last and last.At;
	}
end

local listTicket

-- remembers the stored list, with what this server couldn't save to it yet
local function keepOpen(list:{[string]: any})
	openTickets,openReadAt = list,os.clock()
	for ticketId,ticket in pairs(unsaved) do
		list[ticketId] = if ticket.Status == "open" then summaryOf(ticket) else nil
	end
end

-- a ticket whose place on the list couldn't be saved gets it once that works again, as the ticket is then
local function listLater(ticket:any)
	unsaved[ticket.Id] = ticket
	if savingLater then return end
	savingLater = true
	task.spawn(function()
		while next(unsaved) do
			task.wait(RETRY_LIST_AFTER)
			for ticketId,ticket in pairs(table.clone(unsaved)) do
				local tickets = readTickets(ticket.UserId,0)
				if tickets then
					unsaved[ticketId] = nil
					listTicket(findTicket(tickets,ticketId) or {Id = ticketId, UserId = ticket.UserId, Status = "closed"})
				end
			end
		end
		savingLater = false
	end)
end

-- puts a ticket on the list of open ones as it is now, or takes a closed one off. An answer (isAnswer) only changes what's on
-- the list: when the ticket isn't, someone closed it in the meantime.
function listTicket(ticket:any,isAnswer:boolean?)
	local stored,updated = serverUtil.UpdateDataInDDS(OPEN_KEY,TicketDDS,function(stored)
		-- (a list that can't be read starts over: tickets are put back on it when their players join, see greet)
		local list = decode(stored) or {}
		local listed = list[ticket.Id]
		if ticket.Status ~= "open" then
			if listed == nil then return nil end
			list[ticket.Id] = nil
		elseif listed == nil and isAnswer then
			return nil
		elseif listed == nil or (tonumber(listed.Answers) or 0) <= #ticket.Answers then
			list[ticket.Id] = summaryOf(ticket)
		end

		local ids = {}
		for id,summary in pairs(list) do
			local at = lastActivity(summary)
			if os.time() - at > OPEN_FOR then
				list[id] = nil
			else
				table.insert(ids,{Id = id, At = at})
			end
		end
		if #ids > MAX_OPEN then
			table.sort(ids,function(a,b) return a.At > b.At end)
			for index = MAX_OPEN + 1,#ids do
				list[ids[index].Id] = nil
			end
		end
		return HttpService:JSONEncode(list)
	end)
	if not updated then
		listLater(ticket)
	end
	if stored ~= nil then
		keepOpen(decode(stored) or {})
	elseif openTickets then
		openTickets[ticket.Id] = if ticket.Status == "open" and not updated then summaryOf(ticket) else nil
	end
end

local function toHandlers(op:string,summary:any)
	for _,plr in ipairs(Players:GetPlayers()) do
		if module.CanHandle(plr) then
			PanelCSC_Event:FireClient(plr,"helpticket",op,summary)
		end
	end
end

-- the player's ticket window, when they have it open, loads their tickets again
local function toReporter(userId:number)
	local plr = Players:GetPlayerByUserId(userId)
	if plr then
		CSC_Event:FireClient(plr,"helpticketupdate")
	end
end

-- tells the panels and the player about a changed ticket, in this server and the others
local function share(op:string,summary:any)
	toHandlers(op,summary)
	toReporter(summary.UserId)
	local shared = table.clone(summary)
	shared.Reason = crossServer.Clip(shared.Reason,250) -- so it always fits in a message
	crossServer.Share("ticket",{op = op, ticket = shared})
end

local function announce(op:string,ticket:any)
	share(op,summaryOf(ticket))
	for _,callback in ipairs(listeners) do
		task.spawn(callback,op,ticket)
	end
end

-- takes a ticket off the list that's closed, or gone (like after the player's data was deleted), but still on it
local function unlist(ticketId:string)
	local summary = openTickets and openTickets[ticketId]
	if summary then
		listTicket({Id = ticketId, UserId = summary.UserId, Status = "closed"})
		share("closed",summary)
	end
end

crossServer.OnShared("ticket",function(data)
	local op,summary = data.op,data.ticket
	if typeof(op) ~= "string" or typeof(summary) ~= "table" or typeof(summary.Id) ~= "string" or tonumber(summary.UserId) == nil then return end
	-- what's known about the player's tickets is out of date now
	known[tonumber(summary.UserId) :: number] = nil
	if openTickets then
		if op == "closed" then
			openTickets[summary.Id] = nil
		elseif op == "new" or openTickets[summary.Id] then
			openTickets[summary.Id] = summary
		else
			-- the message that it's new got lost, or the one that it's closed came first: the stored list knows
			openReadAt = -math.huge
		end
	end
	toHandlers(op,summary)
	toReporter(tonumber(summary.UserId) :: number)
end)

----------------------------------------------------------------
-- players

local function countOpen(tickets:{any},listed:any):number
	local open = 0
	for _,ticket in ipairs(tickets) do
		if ticket.Status == "open" and (listed == nil or listed[ticket.Id]) then
			open += 1
		end
	end
	return open
end

-- saves the ticket a player sent, for the staff's list. When it wasn't, it returns why not and in how many seconds they can
-- try again, and true when that's because the DataStore didn't take it.
module.Open = function(plr:Player,targetId:number,targetName:string,reason:string,evidence:string,notes:string):(string?,number?,boolean?)
	local userId = plr.UserId
	-- ones that newer tickets pushed off the staff's list don't count: nobody would ever close those
	local listed = nil
	if countOpen(readTickets(userId) or {}) >= MAX_OPEN_EACH and module.GetOpen() then
		listed = openTickets
	end
	local function filtered(text:string):string
		return if text == "N/A" then text else serverUtil.FilterText(text,userId,MAX_BYTES) or UNFILTERED
	end
	-- the name as Roblox writes it, as they may have typed it in another case
	local ok,exactName = pcall(function()
		return Players:GetNameFromUserIdAsync(targetId)
	end)
	local ticket = {
		Id = HttpService:GenerateGUID(false);
		UserId = userId;
		Username = plr.Name;
		TargetId = targetId;
		TargetName = if ok and typeof(exactName) == "string" then exactName else targetName;
		Reason = filtered(reason);
		Evidence = filtered(evidence);
		Notes = filtered(notes);
		CreatedAt = os.time();
		Status = "open";
		Answers = {};
		Seen = 0;
	}
	-- both limits count in every server, so they're checked where the tickets are saved
	local cooldown,wait = serverUtil.GetHelpTicketCooldown(),0
	local saved,problem = changeTickets(userId,function(tickets)
		wait = 0
		if findTicket(tickets,ticket.Id) then
			return ticket
		elseif countOpen(tickets,listed) >= MAX_OPEN_EACH then
			wait = 10
			return nil,"You have "..MAX_OPEN_EACH.." open tickets already, so this one wasn't sent. The staff team will get to them."
		end
		for _,other in ipairs(tickets) do
			local left = (tonumber(other.CreatedAt) or 0) + cooldown - os.time()
			if left <= cooldown + 5 then -- (the clocks of two servers can be a bit apart)
				wait = math.max(wait,left)
			end
		end
		if wait > 0 then
			return nil,"You can send another ticket in "..wait.." second"..(if wait == 1 then "" else "s")..", so this one wasn't sent."
		end
		table.insert(tickets,ticket)
		while #tickets > MAX_KEPT do
			local index = 1
			for i,other in ipairs(tickets) do
				if other.Status ~= "open" then
					index = i
					break
				end
			end
			table.remove(tickets,index)
		end
		return ticket
	end)
	if saved == nil then
		if wait > 0 then
			return problem,wait
		end
		logUtil.Error("HelpTickets","Couldn't save "..plr.Name.."'s help ticket.",{Print = "debug"})
		return "Your ticket couldn't be saved, so it wasn't sent. Try again in a moment.",10,true
	end
	listTicket(ticket)
	announce("new",ticket)
	return nil
end

-- how a ticket looks to others (without what's only for SRX)
local function present(ticket:any)
	local shown = table.clone(ticket)
	shown.Seen = nil
	return shown
end

local function markSeen(userId:number,ticketIds:{[string]: number})
	changeTickets(userId,function(tickets)
		local last = nil
		for _,ticket in ipairs(tickets) do
			local seen = ticketIds[ticket.Id]
			if seen and seen > (tonumber(ticket.Seen) or 0) then
				ticket.Seen = seen
				last = ticket
			end
		end
		return last
	end)
end

-- a player's own tickets for their ticket window, newest first; nil when they couldn't be read
module.GetOwn = function(plr:Player):{any}?
	if not module.IsEnabled() then return nil end
	local tickets = readTickets(plr.UserId)
	if tickets == nil then return nil end

	local list,unseen = {},{}
	for index = #tickets,1,-1 do
		local ticket = tickets[index]
		table.insert(list,present(ticket))
		if #ticket.Answers > (tonumber(ticket.Seen) or 0) then
			unseen[ticket.Id] = #ticket.Answers
		end
	end
	if next(unseen) then
		task.spawn(markSeen,plr.UserId,unseen)
	end
	return list
end

-- answers that were shown to a player count as seen once they had the time to look at them. If they leave before that, they
-- get to see them again.
local function markSeenSoon(plr:Player,ticketIds:{[string]: number})
	task.delay(SEEN_AFTER,function()
		if Players:GetPlayerByUserId(plr.UserId) == plr then
			markSeen(plr.UserId,ticketIds)
		end
	end)
end

-- shows a player an answer to one of their tickets. data: name (of the staff member), about (who the ticket is about), text
-- (filtered already), cut (whether that's only the start of it), more (how many other new answers there are)
local function showAnswer(plr:Player,data:any)
	local function nameOr(value:any,default:string):string
		return if typeof(value) == "string" and string.match(value,"^[%w_]+$") then value else default
	end
	local about = nameOr(data.about,"")
	local more = tonumber(data.more) or 0
	local message = "<b>"..nameOr(data.name,"The staff team").."</b> answered your ticket"..(if about == "" then "" else " about <b>"..about.."</b>")
		..": <br/>"..crossServer.EscapeRichText(crossServer.Clip(data.text,MAX_BYTES))..(if data.cut then "…" else "")
	if more > 0 then
		message ..= "<br/><br/>"..more.." more answer"..(if more == 1 then "" else "s").." under Your tickets."
	elseif data.cut then
		message ..= "<br/><br/>The rest is under Your tickets."
	end
	CSC_Event:FireClient(plr,"NOTIFICATION","HELP TICKET",message,true) -- it stays until they close it
end

-- an answer from another server, for a player in this one: also has ticket (its id) and count (how many answers that has)
module.Deliver = function(plr:Player,data:any):boolean
	if typeof(data.text) ~= "string" or data.text == "" then return false end
	showAnswer(plr,data)
	if typeof(data.ticket) == "string" and tonumber(data.count) then
		markSeenSoon(plr,{[data.ticket] = tonumber(data.count) :: number})
	end
	return true
end

-- open tickets that aren't on the staff's list are put back on it, in case it couldn't be saved or had to start over
local function listAgain(tickets:{any})
	if countOpen(tickets) == 0 or module.GetOpen() == nil then return end
	local listed = 0
	for _ in pairs(openTickets or {}) do
		listed += 1
	end
	for _,ticket in ipairs(tickets) do
		if ticket.Status == "open" then
			if openTickets and openTickets[ticket.Id] == nil and listed < MAX_OPEN then
				listTicket(ticket)
				share("new",summaryOf(ticket))
				listed += 1
			end
			for _,callback in ipairs(listeners) do
				task.spawn(callback,"open",ticket)
			end
		end
	end
end

-- shows a player who joined the answers they got while they weren't in the game
local function greet(plr:Player)
	if not module.IsEnabled() then return end
	local tickets = readTickets(plr.UserId,0) -- (they may have seen some in another server a moment ago)
	if tickets == nil or Players:GetPlayerByUserId(plr.UserId) ~= plr then return end
	task.spawn(listAgain,tickets)

	local seen,shown,others = {},0,0
	for index = #tickets,1,-1 do
		local ticket = tickets[index]
		local count = #ticket.Answers
		local new = count - (tonumber(ticket.Seen) or 0)
		if new > 0 then
			seen[ticket.Id] = count
			local last = ticket.Answers[count]
			if shown < 3 then
				shown += 1
				showAnswer(plr,{name = last.StaffName, about = ticket.TargetName, text = last.Text, more = new - 1})
			else
				others += 1
			end
		end
	end
	if others > 0 then
		CSC_Event:FireClient(plr,"NOTIFICATION","HELP TICKET","There are new answers to "..others.." more of your tickets. You find them under <b>Your tickets</b> where you send tickets.",true)
	end
	if next(seen) then
		markSeenSoon(plr,seen)
	end
end

----------------------------------------------------------------
-- staff

-- the open tickets, oldest first; nil when they couldn't be read
module.GetOpen = function():{any}?
	local age = os.clock() - openReadAt
	if openTickets == nil or age >= LIST_FRESH_FOR then
		while readingOpen do
			task.wait(0.1)
		end
		age = os.clock() - openReadAt
		if age >= (if openTickets then LIST_FRESH_FOR else MIN_READ_GAP) then
			readingOpen = true
			local stored,loaded = serverUtil.GetDataFromDDS(OPEN_KEY,TicketDDS,true)
			readingOpen = false
			openReadAt = os.clock()
			if loaded then
				local list = decode(stored)
				if list == nil then
					logUtil.Error("HelpTickets","The list of open help tickets can't be read, so it starts over. Tickets are back on it once the players who sent them join.")
				end
				keepOpen(list or {})
			end
		end
	end
	if openTickets == nil then return nil end

	local list = {}
	for _,summary in pairs(openTickets) do
		table.insert(list,summary)
	end
	table.sort(list,function(a,b)
		if a.CreatedAt ~= b.CreatedAt then
			return (tonumber(a.CreatedAt) or 0) < (tonumber(b.CreatedAt) or 0)
		end
		return a.Id < b.Id
	end)
	return list
end

-- one ticket with everything in it, or nil
module.GetTicket = function(userId:number,ticketId:string):any
	local tickets = readTickets(userId,MIN_READ_GAP)
	if tickets == nil then return nil end
	local ticket = findTicket(tickets,ticketId)
	if ticket == nil or ticket.Status ~= "open" then
		task.spawn(unlist,ticketId)
	end
	return if ticket then present(ticket) else nil
end

-- adds an answer ({Id, StaffId, StaffName, Text (filtered already), Source}) to a ticket. Returns the ticket and a function
-- that shows the answer to the player if they're in a server (and returns whether they were), or nil and why it didn't work.
module.Answer = function(userId:number,ticketId:string,answer:any):(any,any)
	answer.Id = answer.Id or HttpService:GenerateGUID(false)
	answer.At = os.time()
	local isNew = false -- (and stays true once it was added: see changeTickets)
	local ticket,problem = changeTickets(userId,function(tickets)
		local found = findTicket(tickets,ticketId)
		if found == nil then
			return nil,GONE
		end
		for _,other in ipairs(found.Answers) do
			if other.Id == answer.Id then
				return found -- the web panel sent it a second time
			end
		end
		if found.Status ~= "open" then
			return nil,CLOSED
		elseif #found.Answers >= MAX_ANSWERS then
			return nil,"This ticket has "..MAX_ANSWERS.." answers already, which is the most it can have."
		end
		isNew = true
		table.insert(found.Answers,answer)
		return found
	end)
	if ticket == nil then
		if problem == GONE or problem == CLOSED then
			unlist(ticketId)
		end
		return nil,problem
	end
	if isNew then
		listTicket(ticket,true)
		announce("answered",ticket)
	end

	return present(ticket),function():boolean
		if not isNew then return false end
		local data = {name = answer.StaffName, about = ticket.TargetName, text = answer.Text, ticket = ticketId, count = #ticket.Answers}
		if Players:GetPlayerByUserId(userId) == nil then
			data.text = crossServer.FitText(answer.Text,MAX_SENT_BYTES)
			data.cut = if #data.text < #answer.Text then true else nil
		end
		return crossServer.Send("ticketanswer",userId,data) == "done"
	end
end

-- closes a ticket for good. staff is {UserId, Username}. Returns the ticket, or nil and why it didn't work.
module.Close = function(userId:number,ticketId:string,staff:any):(any,string?)
	local isNew = false -- (and stays true once it was closed: see changeTickets)
	local ticket,problem = changeTickets(userId,function(tickets)
		local found = findTicket(tickets,ticketId)
		if found == nil then
			return nil,GONE
		end
		if found.Status == "open" then
			isNew = true
			found.Status = "closed"
			found.ClosedAt = os.time()
			found.ClosedBy = staff
		end
		return found
	end)
	if ticket == nil then
		if problem == GONE then
			unlist(ticketId)
		end
		return nil,problem
	end
	if isNew then
		listTicket(ticket)
		announce("closed",ticket)
	else
		unlist(ticketId)
	end
	return present(ticket),nil
end

local function fail(message:string?,seconds:number?)
	return {Ok = false, Message = message or TRY_AGAIN, Wait = seconds}
end

-- the panel's requests: nil when the player can't do this
module.GetForPanel = function(plr:Player,ticketId:any,userId:any)
	userId = serverUtil.CleanUserId(userId)
	if userId == nil or typeof(ticketId) ~= "string" or not module.CanHandle(plr) then return nil end
	return module.GetTicket(userId,ticketId)
end

module.ListForPanel = function(plr:Player)
	local tickets = if module.CanHandle(plr) then module.GetOpen() else nil
	return if tickets then {Tickets = tickets} else nil
end

module.AnswerFromPanel = function(plr:Player,ticketId:any,userId:any,text:any)
	if not module.CanHandle(plr) then return nil end
	userId = serverUtil.CleanUserId(userId)
	local cleaned = serverUtil.CleanInput(text,MAX_CHARACTERS)
	if userId == nil or typeof(ticketId) ~= "string" then return nil end
	if cleaned == nil then
		return fail("Write an answer of up to "..MAX_CHARACTERS.." characters.")
	end
	local wait,giveBack = serverUtil.TakeTextTurn(plr,"ticket answers")
	if wait > 0 then
		return fail("You can send another answer in "..wait.." second"..(if wait == 1 then "" else "s")..".",wait)
	end
	local filtered = serverUtil.FilterText(cleaned,plr.UserId,MAX_BYTES)
	if filtered == nil then
		giveBack()
		return fail("Roblox couldn't filter your answer, so it wasn't sent. Try again in a moment.")
	end
	local ticket,deliver = module.Answer(userId,ticketId,{StaffId = plr.UserId, StaffName = plr.Name, Text = filtered, Source = "game"})
	if ticket == nil then
		giveBack()
		return fail(deliver)
	end
	task.spawn(deliver)
	logUtil.HelpTicketHandled("answered",plr,ticket)
	return {Ok = true, Ticket = ticket}
end

module.CloseFromPanel = function(plr:Player,ticketId:any,userId:any)
	if not module.CanHandle(plr) then return nil end
	userId = serverUtil.CleanUserId(userId)
	if userId == nil or typeof(ticketId) ~= "string" then return nil end
	local ticket,problem = module.Close(userId,ticketId,{UserId = plr.UserId, Username = plr.Name})
	if ticket == nil then
		return fail(problem)
	end
	logUtil.HelpTicketHandled("closed",plr,ticket)
	return {Ok = true}
end

----------------------------------------------------------------

playerUtil.AddListener("PlayerReady",greet)
playerUtil.AddListener("PlayerLeft",function(plr)
	known[plr.UserId] = nil
	failedAt[plr.UserId] = nil
end)

return module
