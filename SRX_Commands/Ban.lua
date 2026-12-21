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
repeat wait() until _G.SRX_WORKSPACE ~= nil
local SRX_WORKSPACE = _G.SRX_WORKSPACE
repeat wait() until _G.SRX_ASSETS ~= nil
local ASSETS = _G.SRX_ASSETS
----------------------------------------------------------------

local serverUtil = require(UTILITIES.ServerUtilities)
local playerUtil = require(UTILITIES.PlayerUtilities)

----------------------------------------------------------------

module.ExecutableCommand = true; -- whether you can actually even use this command or not || this parameter is not required
module.ExecutionLevel = 2; -- rank id required to execute the command
module.LockToRank = false; -- whether or not if it is only available to the rank put in "ExecutionLevel" | false -> any rank above the posted requirement can execute the rank | true -> only the required rank can execute the command
module.CrossServerUse = true; --  -- target of this command can be in a different server

module.CommandDescription = "Bans the target"; -- description of the command

module.Parameters = {
	-- put whatever parameters you need for the command to work under here
	--[[
	[PARAMETER_NAME] = { -- name of the parameter
		Description = ""; -- description of the parameter
		Required = true; -- whether or not if the user is required to input this parameter in order to execute the command
	}
	
	]]

	["TARGET"] = {
		Description = "Target of the command";
		Required = true; 
		Class = "User";
		LayoutOrder = 0;
		RequireLowerRank = true; -- target user's rank must explicitly be lower than the executor's rank

	};
	["REASON"] = {
		Description = "Reason for the ban";
		Required = false;
		LayoutOrder = 1;
	};
	["EXTRA NOTES"] = {
		Description = "Private information about the ban that the user can't see";
		Required = false;
		LayoutOrder = 2;
	};
	["DURATION"] = {
		Description = "Duration of the ban (-1 or nil = permanent) | In Days";
		Required = false;
		LayoutOrder = 3;
	};

}


module.Aliases = { -- other names that tie it to this command
	-- "alias_name1";
}

local excludeAlts = SETTINGS.BanSettings.ExcludeAltsInBans

module.SendLog = true -- whether the command is logged or not

module.Execute = function(parameters:table)
	-- !! BY DEFAULT, ALL PARAMETER TABLES WILL INCLUDE THE PERSON WHO EXECUTED THE COMMAND | IT WILL BE STORED IN AS "EXECUTOR" !!

	local execSuccess = false
	local meetsRequirements = serverUtil.CheckCommandRequirements(module.Parameters,parameters)

	if meetsRequirements then
		local executor = parameters.EXECUTOR

		if serverUtil.PlayerCanUseCommand(executor,script) then
			local isValid,userID,target = playerUtil.FindPlayer(parameters["TARGET"])
			local targetUserId = target and target.UserId or userID

			if targetUserId then
				local banReason = serverUtil.FilterMessage(executor,parameters["REASON"])
				local banPrivateReason = serverUtil.FilterMessage(executor,parameters["EXTRA NOTES"])
				if banReason == nil or banReason == "" then banReason = "No Reason" end

				-- in days; nothing, 0 or -1 bans permanently
				local banDays = tonumber(tostring(parameters["DURATION"]))
				if banDays ~= nil and banDays <= 0 then banDays = nil end

				local succ,err = playerUtil.BanPlayer(targetUserId,banReason,banPrivateReason,banDays,excludeAlts)


				if not succ and err then
					warn("Failed to ban: "..tostring(target and target.Name or targetUserId).." ("..tostring(targetUserId)..") | Error: "..tostring(err))
					execSuccess = "ERROR: "..tostring(err)
				elseif succ then
					task.defer(function()
						local durationText = "Permanent"
						if banDays ~= nil then
							durationText = tostring(banDays).." Day(s)"
						end
						local infracData = {

							StaffMemberID = executor.UserId;
							InfractionType = "Ban";
							Reason = banReason;
							Duration = durationText;

						}
						playerUtil.RecordPlayerInfraction(targetUserId,infracData)
					end)

					execSuccess = true
				end

			end
		end
	end

	return execSuccess

end

return module
