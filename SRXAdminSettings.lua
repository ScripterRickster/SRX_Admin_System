local module = {}



module.Prefix = "!" -- default prefix for the admin system || staff members will be able to set their own prefixes

module.Ranks = { -- ranks for the admin system to use
	
	--[[
	
	[rank_name] = { -- rank name
		RankId = 0; -- rank id
		RankColour = Color3.fromRGB(255,255,255); -- rank colour (optional parameter) | not including this means the user will not have a chat tag and an overhead tag if enabled
		CanUsePanel = false; -- whether the person at this rank can use the built-in admin panel
		IsStaffRank = false; -- whether this rank is officially considered as a staff rank for the game or not (for example, scenario's with games that contain contributor and VIP ranks)
	}
	
	]]
	
	["Owner"] = { 
		RankId = 5;
		RankColour = Color3.fromRGB(0, 120, 180);
		CanUsePanel = true;
		IsStaffRank = true;
		
	};
	["Head Administrator"] = { 
		RankId = 4;
		RankColour = Color3.fromRGB(85, 255, 0);
		CanUsePanel = true;
		IsStaffRank = true;

	};
	["Developer"] = { 
		RankId = 3;
		RankColour = Color3.fromRGB(255, 170, 0);
		CanUsePanel = true;
		IsStaffRank = true;

	};
	["Administrator"] = { 
		RankId = 2;
		RankColour = Color3.fromRGB(255, 0, 0);
		CanUsePanel = true;
		IsStaffRank = true;

	};
	["Moderator"] = { 
		RankId = 1;
		RankColour = Color3.fromRGB(255, 255, 0);
		CanUsePanel = true;
		IsStaffRank = true;

	};
	["Regular"] = { 
		RankId = 0;
		CanUsePanel = false;

	};
	
}

module.RankBinds = {
	Users = {
		--{user_id OR username, rank id}
		--{"Scripter_Rickster",0};
		--{3422141408,0};

	};
	Groups = {
		--[[
		
		[group_id] = {
			[rankid] = group_rank_or_role_id; -- 255 or lower = the minimum rank in the group, anything higher = a specific role id
			[rankid] = group_rank_or_role_id;
		};
		
		[0] = {
			[0] = 0;
			[1] = 123;
		}
		]]
	};
	
	Gamepasses = {
		--[gamepass id] = rank id
		--[0] = 0;
	};
	OtherAssets = {
		--[asset id] = rank id
		--[0] = 0;
	};
	
	DefaultAdminRank = 0; -- what rank you want everybody who isn't already ranked to be at
};

module.BanSettings = { -- ban settings
	BannedUsers = { -- who you want to manually perm-ban from your game (THIS DOES NOT GET RUN THROUGH ROBLOX'S BAN API
		-- [username] = reason;
		-- [userid] = reason;
		--[[
		EXAMPLE
		
		
		
		["Scripter_Rickster"] = "banned because why not";
		[3422141408] = "banned because why not";
		
		]]


	};

	ExcludeAltsInBans = false; -- whether you want to not ban their alt accounts as well | false = ban alts | true = don't ban alts
}


module.DatastoreSettings = {
	DatastoreName = "SRX_DEFAULT_DS0001"; -- !! CHANGE THIS TO WHATEVER YOU NEED IT TO BE || DO NOT LEAVE THE DATASTORE NAME AS IT CURRENTLY IS !!

	SaveRanks = false; -- whether or not if ranks transfer from server to server (permanent rank changes) || PRIVATE SERVER RANKS WILL NOT SAVE
}


module.CommandSettings = {
	
	CommandCooldown = 5; -- how long the cooldown is in-between each command execution
	
	IncludeChatSlashCommands = false; -- whether or not if you want to include the "/" commands in the chat instead of relying just on the prefix (these slash commands also don't appear in the chat)
	
};

module.AdministrativeSettings = {
	
	ManageInfractionRank = 0; -- the rank required to manage other infractions (I.E. being able to delete other people's infractions if said infraction is deletable)
	
	HelpCMDSettings = { -- settings for the help requests feature
		Enabled = false; -- whether this feature is enabled or not
		Command = "/help"; -- the command to use the help feature
		HandlerMinRank = 1; -- the minimum rank to respond to help requests
	};

	HelpTickets = { -- help tickets allow users to submit reports that get directly sent to the staff, who can answer them on the panel (and on the web panel, if you use it)
		Enabled = false; -- whether this feature is enabled or not
		HandlerMinRank = 1; -- the minimum rank to see and answer help tickets (they need CanUsePanel and IsStaffRank too)
		Cooldown = 60; -- cooldown (in seconds) between every help ticket submission || always at least 60: Roblox restricts games where players can send each other text more than once a minute outside of its chat
		BackgroundImage = "rbxassetid://89822929422262"; -- the background image for the help ticket ui
		BackgroundImageTransparency = 0.5; -- the background image transparency for the help ticket ui
	};

	PlayerNotes = { -- notes staff can write about players, on the panel's User Lookup page (and on the web panel, if you use it) || only staff can see them
		Enabled = true; -- whether this feature is enabled or not
		MinRank = 1; -- the minimum rank to see and write notes (they need CanUsePanel and IsStaffRank too)
		DeleteRank = 2; -- the minimum rank to delete other people's notes || everyone can delete their own
	};
	
};


module.PresetReasons = { -- reasons staff can pick from a list instead of typing them, in the command forms of the panel (and on the web panel, if you use it) || what they picked can still be changed before they send it
	Enabled = true; -- whether this feature is enabled or not
	Reasons = {
		--[[

		{
			Name = "Exploiting"; -- what staff pick it by
			Reason = "Using exploits or cheats"; -- the reason that's filled in, which the player gets to see || optional: without it, it's the name
			Duration = 30; -- how many days a ban with this reason lasts || optional: without it, the ban is permanent. It doesn't do anything for kicks and warnings
			Commands = {"Ban","Kick"}; -- the commands it can be picked for: any command with a REASON (and DURATION) parameter, including your own || optional: without it, it's for Ban, Kick and Warn
		};

		]]

		{Name = "Exploiting"; Reason = "Using exploits or cheats"; Duration = 30; Commands = {"Ban"}};
		{Name = "Exploiting again"; Reason = "Using exploits or cheats again after a ban"; Commands = {"Ban"}};
		{Name = "Bullying"; Reason = "Bullying or harassing other players"; Duration = 7};
		{Name = "Inappropriate language"; Reason = "Inappropriate language"; Duration = 1};
		{Name = "Spamming"; Reason = "Spamming"; Duration = 1};
		{Name = "Scamming"; Reason = "Scamming other players"; Duration = 14};
		{Name = "Abusing bugs"; Reason = "Abusing bugs instead of reporting them"; Duration = 3};
		{Name = "Appeal accepted"; Reason = "Your appeal was accepted"; Commands = {"Unban"}};
		{Name = "Banned by mistake"; Reason = "The ban was a mistake"; Commands = {"Unban"}};
	};
};


module.GeneralSettings = {
	
	RequestTimeout = 60; -- how long the system waits to receive a response back from a request across all the servers before deleting the request (in seconds) || Higher value = longer wait times (which could lead to delayed actions and a ton of backlog)
	
	ToolLocations = { -- locations of where the tools are at in the game
		game.ReplicatedStorage,
		game.ServerStorage,
	};
	
	VIPServerSettings = { -- settings for VIP servers
		VIPCommands = false; -- whether vip server owners get commands or not
		ServerOwnerRankId = 0; -- rank id for vip server owners
	};
	
	EnableDebugComments = false; -- whether or not if you want debug information to be printed out or not
	
};


module.AI_Services = { -- if you wish to include a "chatbot" in the admin panel || THIS SERVICE USES OPENROUTER: https://openrouter.ai/
	Enabled = false; -- whether this feature is enabled
	OpenCloudAPI_Key = ""; -- put your OpenRouter API key here
	MinRank = 0; -- minimum rank required to be able to use this feature if enabled
	AI_Model = ""; -- the model of which is used through OpenRouter | Ex: "nvidia/nemotron-3.5-super-vl:free"
	Max_Tokens = 2048; -- how long the response is based on tokens || higher the token amount, the longer the response and vice versa || models that think before they answer (like the example above) use some of these tokens for that, so raise this if you get blank messages
	FilterAIMessages = true; -- whether to filter AI messages or not through Roblox's Filtering System
}


module.DecorativeSettings = {

	ChatTags = true; -- whether or not if chat  tags should appear for each staff rank (any rank with an id > 0)

	OverheadTags = {
		Enabled = true; -- whether or not if there should be a tag over the player's head (any rank with an id > 0)
		Command = "/tag"; -- what command can be used to enable or disable the tag
	};

};


module.PanelSettings = { 
	Branding = { -- the logo and name in the top-left corner of the panel (also shown while it loads)
		Logo = "rbxthumb://type=GameIcon&id=8070304115&w=150&h=150"; -- default: the SRX logo || any image ("rbxassetid://123..."), your group's icon ("rbxthumb://type=GroupIcon&id=YOUR GROUP ID&w=150&h=150"), or "" for no logo
		Title = ""; -- default: "" || text next to the logo, like your game's name
		Subtitle = ""; -- default: "" || smaller, dimmed text after the title, like "ADMIN"
	};
	
	SystemAccessType = "Tool"; -- whether you use a tool to bring up the UI, or you click on a button at the top || "Tool" -> a tool that you equip to bring up the UI, "Button"  -> a button that you click at the top of your screen to bring up the UI || any invalid options will be treated by the default option of a "tool"
	
	UpdateLog = { -- update log description area
		Enabled = true; -- whether to show the update log inside of the admin panel
		Text = "SRX Admin V3.5 🔥 | Answer help tickets, write notes about players, pick preset reasons and get alerts on Discord"; -- description for the update log - supports richtext
	};
	
	CommandConsoleSettings = { -- settings for the built-in command console
		Enabled = false; -- whether this feature is enabled or not
		MinRank = 1; -- the minimum rank to access this feature on the panel
	};
	
	ClientThemes = { -- themes for the admin panel that people can chose from
		["NO THEME"] = {
			ThemeID = "";
			ThemeTransparency = 0;
		};

		["SRX THEME"] = {
			ThemeID = "rbxassetid://117504597000768";
			ThemeTransparency = 0.8;
		};

		["SRX THEME 2"] = {
			ThemeID = "rbxassetid://86679539820484";
			ThemeTransparency = 0.8;
		};
	};
};



module.WebSettings = { -- the SRX web panel: manage bans, infractions, ranks and more for this experience from your browser || https://sr-studios.onrender.com/srx
	-- 1. Log in on the web panel with the Roblox account that owns this experience (or owns the group that owns it) and connect the experience
	-- 2. Put the connection key it shows you below (or, better, in a secret - see ConnectionKeySecret)
	-- 3. Turn on "Allow HTTP Requests" in Game Settings > Security
	-- NOTE: the web panel on the SR Studios website runs on free hosting and database tiers. Once their free usage limits run out, it will be
	-- removed from the SR Studios website, and a paid service might be offered in its place. You can host your own copy for free - see "Hosting
	-- the web panel yourself" in the README (https://github.com/ScripterRickster/SRX_Admin_System#hosting-the-web-panel-yourself)
	Enabled = false; -- whether this experience talks to the web panel
	MinRank = 0; -- the minimum rank required to use the web panel (they need CanUsePanel too) || the owner of this experience (or of the group that owns it) can always use it, so make this higher than all of your ranks (like 100) if only they should
	ConnectionKey = ""; -- the connection key from the web panel ("srxk_...") || anyone with this key can act as your game servers, so never share it or put it in a public place file
	ConnectionKeySecret = ""; -- recommended instead of ConnectionKey: the name of a secret in your experience's Secrets Store (Creator Dashboard > Secrets) that holds the key, restricted to the web panel's domain
	BaseUrl = "https://sr-studios.onrender.com"; -- where the web panel is hosted || the SR Studios website, or your own copy (e.g. "https://my-srx-panel.onrender.com")
	DefaultTheme = "SRX THEME"; -- the ClientThemes entry the web panel uses for staff who haven't picked a theme in-game
	SyncInfractions = true; -- send new and removed infractions to the web panel
	ProcessWebActions = true; -- carry out the bans, unbans, kicks, warnings, announcements, ticket answers, notes and so on made on the web panel (and with the buttons of the Discord alerts)
	EnableInStudio = false; -- whether Studio test servers connect too (they will process web actions like live servers do)
	Logs = { -- what the web panel's Logs page gets from this experience (kept there for 30 days). Staff with web panel access see these, except System, which only the experience's owner sees
		System = true; -- the admin system's info, warnings and errors, including script errors in SRX's scripts
		Moderation = true; -- commands staff run (with what they were run on and whether they worked), infractions deleted in the panel and automatic kicks for spam
		HelpTickets = true; -- help tickets and help requests
		Joins = true; -- players joining and leaving
		Chat = true; -- chat messages, filtered by Roblox before they're sent
		Security = true; -- players caught by the anti-exploit (see AntiExploitSettings)
	};
};

module.SecuritySettings = { -- protection against players spamming the admin system's remotes
	RemoteRateLimits = {
		Enabled = true; -- whether requests over the limits below are dropped
		FunctionCalls = 120; -- data requests (RemoteFunction) each player can make...
		EventCalls = 40; -- ...and actions (RemoteEvent) each player can send...
		Window = 10; -- ...within this many seconds
		KickThreshold = 0; -- kick a player once this many of their requests were dropped in one burst (0 = never kick)
	};

	ReportSpam = true; -- report detected spam to the security logs: the panel's Logs page, and the SECURITY_LOGS webhook and the web panel (when those are turned on)
};

module.AntiExploitSettings = { -- catches common exploits: speed, teleport, fly, noclip and fling hacks, players tampering with remotes, and a lot more with version 2 || everyone it catches goes in the security logs: the panel's Logs page, and the SECURITY_LOGS webhook and the web panel (when those are turned on)
	-- NOTE: no anti-exploit is always right. Leave every Action on "Log" at first and look through the security logs for a while, before you let it kick or ban anyone.
	-- It can't tell movement that LocalScripts make from an exploit: for dashes, launch pads, gliders and so on, set the attribute SRX_ANTIEXPLOIT_IGNORE to true on the
	-- player (from a server script) while it lasts, also when a LocalScript puts them somewhere else right after they spawn. Put the same attribute on parts (or models) that players may walk
	-- through, like doors that only open on their own screen. In version 2, it's also for vehicles that LocalScripts drive, and walls where it's false can never become such a door
	-- Players who are thrown around by someone else are reported as well, but that never counts towards a kick or ban
	Enabled = false; -- whether the anti-exploit is on
	-- Which anti-exploit your game uses (3.4.0 and newer) || without this line, it's 1
	-- 1 -> the basic one. Everything runs on the server, and it has the checks from Speed to Remotes below
	-- 2 -> the advanced one. It does all of that, and has the other checks below as well. It also puts two small scripts in every player's game, which the server keeps asking questions. Their answers
	--      are signed, so it shows when exploiters turn the scripts off or change what they say. With "Kick" and "Ban", it also puts players back for Speed, Teleport, Fly and NoClip every time,
	--      and whoever goes right back again and again can't move for up to 3 seconds
	Version = 2;
	IgnoreStaff = true; -- whether staff, and anyone else who can open the panel, are left alone
	NotifyStaff = true; -- whether staff in the server get a notification when someone is caught
	StrikeWindow = 120; -- how many seconds each time someone is caught counts towards Strikes
	BanDays = 7; -- how many days "Ban" bans someone for || 0 = permanently
	-- Since June 2026, Roblox servers sometimes see a player in the wrong place (https://devforum.roblox.com/t/5035329), so innocent players can look like they teleport, fly or
	-- walk through walls. Until Roblox has fixed that, "Kick" and "Ban" only put players back for Teleport, Fly and NoClip in version 1. In version 2 they (and Speed) only count when
	-- the player's own game shows the same
	AllowPositionKicks = false; -- true -> let them kick and ban anyway, which will hit innocent players from time to time

	Checks = {
		-- every check has these settings (only Suspicion has a Score instead of Strikes):
		-- Enabled: whether the check is on
		-- Action: what happens to someone it catches, besides ending up in the security logs || "Log" -> nothing else, "SetBack" -> they're put back where they were (Speed, Teleport, Fly and NoClip), "Kick" -> they're kicked, "Ban" -> they're banned
		-- Strikes: how many times it has to catch someone within StrikeWindow before they're kicked or banned || for how they move (Speed to Fling), everything within 5 seconds counts once

		Speed = { -- moving faster than their WalkSpeed, and in version 2 also getting higher faster than anyone can climb
			Enabled = true;
			Action = "Log";
			Strikes = 3;
			Tolerance = 1.3; -- how far over their WalkSpeed is still fine (1.3 = 30%) || version 2 also catches whoever is 15% too fast for a whole minute
			MaxWalkSpeed = 0; -- if LocalScripts change WalkSpeed in your game (like sprinting), the highest they set it to || 0 = they don't
		};
		Teleport = { -- getting somewhere far away at once
			Enabled = true;
			Action = "Log";
			Strikes = 3;
			Distance = 80; -- how many studs at once
		};
		Fly = { -- staying in the air when they should have fallen, and in version 2 also getting up or onto walls that nobody can climb
			Enabled = true;
			Action = "Log";
			Strikes = 3;
			Seconds = 3; -- for how long
		};
		NoClip = { -- going through walls, and in version 2 also over walls that nobody can jump over || in places with StreamingEnabled, "Kick" and "Ban" put them back instead, as walls can be missing on a player's side for a moment there
			Enabled = true;
			Action = "Log";
			Strikes = 3;
		};
		Fling = { -- spinning or moving at speeds that only serve to throw other players around
			Enabled = true;
			Action = "Log";
			Strikes = 3;
		};
		Decoys = { -- remotes that nothing uses, named after what exploiters look for: only an exploiter would fire them
			Enabled = true;
			Action = "Log";
			Strikes = 1;
			Names = {"GiveAdmin","SetPlayerRank","RunServerCommand"}; -- change these to something that fits your game, as exploiters can find the ones above on GitHub
		};
		Remotes = { -- requests to the admin system's own remotes that no player's game makes by itself, like running commands without the panel
			Enabled = true;
			Action = "Log";
			Strikes = 3;
		};

		-- these are only in version 2:

		Interactions = { -- clicking things (ClickDetectors) from too far away, and using prompts without holding them || only counts when the player's own game shows the same, and "Ban" only kicks
			Enabled = true;
			Action = "Log";
			Strikes = 3;
			ExtraDistance = 25; -- how many studs further away than it should work is still fine, as the server always sees players a bit late
		};
		Handshake = { -- SRX's scripts in a player's game stopped answering or left out questions while they kept playing, or someone sent messages in their name || it can also be a problem with their device, so "Ban" only kicks
			Enabled = true;
			Action = "Log";
			Strikes = 1;
		};
		Tampering = { -- what exploits change in a player's game: replaced functions, values that changed behind the game's back, a clock that runs too fast, bigger hitboxes || "Ban" only kicks here too
			Enabled = true;
			Action = "Log";
			Strikes = 2;
		};
		Custom = { -- what your own server scripts find: require(_G.SRX_UTILITIES.AntiExploitUtilities).Report(player,"what they did")
			Enabled = true;
			Action = "Log";
			Strikes = 3;
		};
		Suspicion = { -- different things point at the same player, even when none of them is enough by itself. Every check that's on counts, also with "Log". Half of it is forgotten after 10 minutes, and rejoining or changing servers doesn't help
			Enabled = true;
			Action = "Log";
			Score = 100; -- how much is too much || each time someone is caught adds 20 (Interactions 25, Tampering 30, Decoys 60). One kind of thing adds up to 60 at most, so it always takes at least two
		};
	};
};

module.UpdateCheckerSettings = { -- lets the game's owner know when a newer version of SRX is released on GitHub || needs "Allow HTTP Requests" in Game Settings > Security
	Enabled = true; -- default: true || whether servers look for a newer SRX release while the game's owner is in them. Only the owner sees the update card in the V3 panel
	NotifyOwner = true; -- default: true || whether the game's owner gets a notification when they join while an update is out. The owner can also turn these off for themselves in the V3 panel's settings
};



module.WebhookProxies = { -- proxies for the webhooks
	-- {proxy link, can queue (so like adding /queue to the end of the link, but make sure the proxy service supports links with /queue)}
	-- only use HTTPS proxies: the webhook link (including its secret token) is sent to the proxy

	{"https://webhook.newstargeted.com/api/webhooks/",false},
	{"https://webhook.lewisakura.moe/api/webhooks/",true},
}

module.WebhookSettings = { -- settings for discord webhooks
	["STAFF_ALERTS"] = { -- messages on Discord about what staff should look at right away, with buttons to look into it, kick or ban the player, or answer the ticket
		-- There are two ways to get them. The buttons need the web panel (see WebSettings):
		-- 1. Connect a Discord channel on the web panel (Settings > Discord alerts) and leave WebhookLink empty. The buttons then work right in Discord, for staff who linked their Discord and
		--    Roblox accounts on the SR Studios website (https://sr-studios.onrender.com/account), with the same ranks as in-game
		-- 2. Put a webhook link below. Discord doesn't allow working buttons there, so these alerts have links that open the web panel instead
		Enabled = false; -- whether to send alerts or not
		Security = true; -- when the anti-exploit catches someone or a player spams the admin system's remotes || at most once every 10 minutes for each player
		HelpTickets = true; -- when a player sends a help ticket
		HelpRequests = true; -- when a player asks for help while there are no staff in their server
		EmbedColour = Color3.fromRGB(255,77,79);
		WebhookLink = ""; -- webhook link || only used while no Discord channel is connected on the web panel
		Mentionable_Ids = { --ids to mention when an alert is sent

			Roles = {
				-- discord role id's (as a string)
				-- Ex: "123456789"
			};

			Users = {
				-- discord user id's (as a string)
				-- Ex: "987654321"
			};

		};
	};
	["COMMANDS"] = {
		Enabled = false; -- whether to log commands or not
		EmbedColour = Color3.fromRGB(255,255,255);
		WebhookLink = ""; -- webhook link
		Mentionable_Ids = { --ids to mention when the webhook is sent
			
			Roles = {
				-- discord role id's (as a string)
				-- Ex: "123456789"
			};
			
			Users = {
				-- discord user id's (as a string)
				-- Ex: "987654321"
			};
			
		};
	};
	["DEV_CONSOLE"] = {
		Enabled = false; -- whether to log commands that goes through the developer console or not || note that it is currently impossible to detect who inputted what into roblox's developer console
		EmbedColour = Color3.fromRGB(255,255,255);
		WebhookLink = ""; -- webhook link
		Mentionable_Ids = { --ids to mention when the webhook is sent

			Roles = {
				-- discord role id's
				-- Ex: 123456789
			};

			Users = {
				-- discord user id's
				-- Ex: 987654321
			};

		};
	};
	["INFRACTION_LOGS"] = { 
		Enabled = false; -- whether or not if the system sends a log every time an infraction is created or removed
		EmbedColour = Color3.fromRGB(255,255,255);
		WebhookLink = ""; -- webhook link
		Mentionable_Ids = { --ids to mention when the webhook is sent

			Roles = {
				-- discord role id's
				-- Ex: 123456789
			};

			Users = {
				-- discord user id's
				-- Ex: 987654321
			};

		};
	};
	["JOIN_LOGS"] = { 
		Enabled = false; -- whether or not if the system sends a log every time a user joins / leaves || NOT RECOMMENDED TO HAVE ENABLED DUE TO POTENTIAL RATELIMIT ISSUES
		EmbedColour = Color3.fromRGB(255,255,255);
		WebhookLink = ""; -- webhook link
		Mentionable_Ids = { --ids to mention when the webhook is sent

			Roles = {
				-- discord role id's
				-- Ex: 123456789
			};

			Users = {
				-- discord user id's
				-- Ex: 987654321
			};

		};
	};
	["CHAT_LOGS"] = {
		Enabled = false; -- whether or not if the system sends a log every time a user sends a message || HEAVILY NOT RECOMMENDED TO HAVE ENABLED DUE TO POTENTIAL RATELIMIT ISSUES
		EmbedColour = Color3.fromRGB(255,255,255);
		WebhookLink = "";
		Mentionable_Ids = { --ids to mention when the webhook is sent

			Roles = {
				-- discord role id's
				-- Ex: 123456789
			};

			Users = {
				-- discord user id's
				-- Ex: 987654321
			};

		};
	};
	["HELP_TICKET_LOGS"] = {
		Enabled = false; -- whether or not if the system sends a log every time a user submits a help ticket
		EmbedColour = Color3.fromRGB(255,255,255);
		WebhookLink = "";
		Mentionable_Ids = { --ids to mention when the webhook is sent

			Roles = {
				-- discord role id's
				-- Ex: 123456789
			};

			Users = {
				-- discord user id's
				-- Ex: 987654321
			};

		};
	};
	["SECURITY_LOGS"] = {
		Enabled = false; -- whether or not if the system sends a log when a player is caught spamming the admin system's remotes (see SecuritySettings) or by the anti-exploit (see AntiExploitSettings)
		EmbedColour = Color3.fromRGB(255,77,79);
		WebhookLink = "";
		Mentionable_Ids = { --ids to mention when the webhook is sent

			Roles = {
				-- discord role id's
				-- Ex: 123456789
			};

			Users = {
				-- discord user id's
				-- Ex: 987654321
			};

		};
	};
}



return module
