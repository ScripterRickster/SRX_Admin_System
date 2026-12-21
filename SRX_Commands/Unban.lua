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

module.ExecutionLevel = 2; -- rank id required to execute the command
module.LockToRank = false; -- whether or not if it is only available to the rank put in "ExecutionLevel" | false -> any rank above the posted requirement can execute the rank | true -> only the required rank can execute the command
module.CrossServerUse = true; --  -- target of this command can be in a different server

module.CommandDescription = "Unbans the target if they're banned"; -- description of the command

module.Parameters = {
	-- put whatever parameters you need for the command to work under here
	--[[
	[PARAMETER_NAME] = { -- name of the parameter
		Description = ""; -- description of the parameter
		Required = true; -- whether or not if the user is required to input this parameter in order to execute the command
	}
	
	]]
	
	["TARGET"] = {
		Description = "Target user ID"; 
		Required = true; 
		Class = "User";
		LayoutOrder = 0;
		AnyRank = true; -- can be used on anybody -> ignores rank checks

	};
	
	["REASON"] = {
		Description = "Reason for the unban";
		Required = false;
		LayoutOrder = 1;
	}
	
	
}


module.Aliases = { -- other names that tie it to this command
	-- "alias_name1";
}

module.SendLog = true -- whether the command is logged or not

local excludeAlts = SETTINGS.BanSettings.ExcludeAltsInBans

module.Execute = function(parameters:table)
	-- !! BY DEFAULT, ALL PARAMETER TABLES WILL INCLUDE THE PERSON WHO EXECUTED THE COMMAND | IT WILL BE STORED IN AS "EXECUTOR" !!
	
	local execSuccess = false
	local meetsRequirements = serverUtil.CheckCommandRequirements(module.Parameters,parameters)
	
	if meetsRequirements then
		local executor = parameters.EXECUTOR
		
		if serverUtil.PlayerCanUseCommand(executor,script) then
			local isValid,userID,target = playerUtil.FindPlayer(parameters["TARGET"])
			userID = tonumber(tostring(userID))
			
			local reason = parameters["REASON"]
			if reason == nil then reason = "N/A" end
			reason = serverUtil.FilterMessage(executor,reason)
			
			if isValid and userID then
				local succ,err = playerUtil.UnbanPlayer(userID)
					

				if not succ and err then
					warn("Failed to unban:",tostring(userID),"| Error: "..tostring(err))
					execSuccess = "ERROR: "..tostring(err)
				elseif succ then
					task.defer(function()
						local durationText = "Not Applicable"
							
						local infracData = {

							StaffMemberID = executor.UserId;
							InfractionType = "Unban";
							Reason = reason;
							Duration = durationText;

						}
							playerUtil.RecordPlayerInfraction(userID,infracData)
					end)
					execSuccess = true
				end

			end
		end
	end
	
	return execSuccess
	
end

return module
