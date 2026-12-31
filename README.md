# SRX ADMIN SYSTEM

--------------------------------------------------------

Developed By: Scripter_Rickster

Affiliated With: [SR Studios](https://discord.gg/neTcS23xh7)

### [Devforum Post](https://devforum.roblox.com/t/srx-admin-system-a-modular-unobfuscated-simple-admin-system/3912026)

### [Testing Place](https://www.roblox.com/games/92025455885161/SRX-Admin-System)

### [Web Panel](https://sr-studios.onrender.com/srx)
--------------------------------------------------------

Modular, configurable, and clean admin system for ROBLOX

Created to replace the old SR Admin System

Features (Version 3.5.0):
- Clean, organized, and unobfuscated code
- The standard pre-made commands
- Modular system that can easily be utilized by other systems if required
- Built-in clean-looking admin panel (V3). It shows the SRX logo, or your own logo and name (`PanelSettings.Branding`), and a loading screen until its data has arrived
- The SRX web panel: log in with Roblox at [sr-studios.onrender.com/srx](https://sr-studios.onrender.com/srx), pick one of your experiences and manage its bans, infractions and ranks from your browser, in the same theme you use in-game, run its cross-server commands there, and see all of its infractions and a Logs page with moderation history, players caught by the anti-exploit, help tickets, joins, chat and the admin system's own messages. An Insights page shows how your game is being run, and its owner can export everything. You decide which ranks can use it (`WebSettings.MinRank`)
- Customizable client settings, like themes, chat prefix, and so on
- Utilizes ROBLOX's Ban API for managing and banning users
- Protection against players spamming the admin system's remotes, with optional Discord and web panel reports
- Optional feature of an [anti-exploit](#anti-exploit) against speed, teleport, fly, noclip and fling hacks, and against tampering with remotes. There's a basic version and a much stricter one that also watches clicks, prompts and the players' own games. Everyone it catches ends up in the security logs
- Gates for your own scripts: [`Protect`](#protect-your-own-remotes) only lets through what makes sense from remotes, prompts, clicks and touches
- Update checker: the game's owner is told in-game (and in the V3 panel) when a newer version of SRX is released, which they or the game can turn off. Games on a pre-release also hear about newer pre-releases; everyone else only hears about full releases
- Optional feature of including help requests, allowing players to be able to easily communicate with staff
- Optional feature of [help tickets](#help-tickets): players report someone, and staff read, answer and close the tickets on the panel, the web panel or right in Discord
- [Notes about players](#notes-about-players) that only staff can see, on the panel and the web panel
- [Preset reasons](#preset-reasons): staff pick "Exploiting · 30 days" instead of typing it every time
- Optional feature of [staff alerts](#staff-alerts-on-discord): a Discord message when the anti-exploit catches someone, a ticket comes in or a player needs help, with buttons to kick, ban or answer
- Optional feature of utilizing Artificial Intelligience via a chatbot-like panel into the admin system's user-interface to quickly assist staff members with their questions
- Optional feature of having overhead tags and chat tags
- Optional feature to include text slash commands in ROBLOX's default chat
- Optional feature to include webhook-logging via Discord
- Optional feature to include a console-like page to directly type commands into instead of using the default ROBLOX chat
- Option to switch between having a button at the top or using a tool to open up the admin panel
- Cross-server commands: `Ban`, `Unban`, `Kick`, `Warn`, `Mute`, `Unmute`, `PrivateMessage` and `SetRank` work on players in any of your game's servers (your own commands can too, with `CrossServerUse = true`), and the panel's command log shows the commands run in every server
- and more stuff that I forgot about
--------------------------------------------------------

## Upgrading to V3

- **Everyone gets the V3 panel.** V3 removed the V1 panel, and 3.3 removes the V2 one. `PanelSettings.UIVersion` and `PanelSettings.AllowPlayerUIChoice` do nothing any more, so you can delete them from your settings.
- **Your old settings keep working.** Every new setting is optional. To use the new features, copy these sections from the new `SRXAdminSettings` into yours: `WebSettings`, `SecuritySettings`, `AntiExploitSettings`, `UpdateCheckerSettings`, `PresetReasons`, `PanelSettings.Branding`, `AdministrativeSettings.PlayerNotes`, `AdministrativeSettings.HelpTickets.HandlerMinRank`, `WebhookSettings.SECURITY_LOGS` and `WebhookSettings.STAFF_ALERTS`. Without `AntiExploitSettings`, the anti-exploit is off, and without a `Version` in it (settings from before 3.4.0), it's the basic version; without `UpdateCheckerSettings`, the update checker is on; without `PanelSettings.Branding`, the panel shows the SRX logo; without `PresetReasons`, there are none to pick; without `PlayerNotes`, staff from rank 1 on can write notes, and whoever can delete infractions can delete other people's; without `STAFF_ALERTS`, there are no alerts.
- **What updates on its own.** Games that have the package's auto-updates on get the new system (`Core > SystemDefault > SRX_Admin_System`) automatically. Your `SRXAdminSettings`, `SRX_Commands`, `SRX_Loader` and `SRX_CustomizableAssets` are yours and are never replaced, so your changes to them are safe:
  - Old `Ban` commands still ban for the right length (V3 understands the seconds they pass and fixes the duration they write into infractions).
  - Old `Kick`, `Warn`, `Mute`, `Unmute`, `PrivateMessage` and `SetRank` commands reach players in other servers too: SRX does that part itself (3.2). Give a command `CrossServerUse = false` to keep it to its own server.
  - The other command fixes below (`Kill`'s `anchor` alias, `Unview`, the parameter order of chat commands) only reach you if you copy those commands from the V3 model into your `SRX_Commands` folder.
  - The in-game look was redone for V3 (rank and frozen tags, notifications, warnings, announcements and the help ticket). SRX's own designs are in `SRX_Assets > SRX_Templates`, and the copies in your `SRX_CustomizableAssets` are only used if you edited them: untouched ones never hold back a newer design. To change a design SRX has no copy of there, copy it from `SRX_Templates` into `Server` (tags and the help ticket) or `Client` (notifications, warnings and announcements).
- **Behaviour changes from bug fixes:**
  - Private server owners no longer receive the highest rank. They only get `VIPServerSettings.ServerOwnerRankId` when `VIPCommands` is on (and only if it is higher than the rank they already have). The experience owner (or the owner of the group that owns it) always gets the highest rank.
  - Ranks from `VIPServerSettings`, and ranks given with `SetRank` inside a private server, only count in that server (3.2): commands run with them can't reach players in other servers (not even `Ban` or `Unban`), and they aren't saved, as `SaveRanks` always said.
  - Group rank binds now accept a minimum group rank (`255` or lower) as documented, as well as a specific role id (anything higher).
  - Gamepass rank binds now give the rank you mapped the gamepass to (they used to look up the gamepass id as a rank).
  - With `SaveRanks` on, only ranks given with the `SetRank` command are saved, so rank binds (groups, gamepasses, ...) stay in charge.
  - Chat commands map their arguments to parameters in a fixed order (`LayoutOrder`), and the last text parameter takes the rest of the message, e.g. `!kick Builderman being rude`.
  - Commands target players more carefully: an exact username or user id wins, a partial name only works when it matches a single player in the server, and user ids now work for players who aren't in the server (e.g. `!unban 3422141408`).
  - Partial command names only run a command when they match exactly one command (`!unf` no longer picks `unfly` or `unfreeze` at random). `!anchor` now always freezes (it was also an alias of `kill`).
  - `!ban` durations are in days again (they were multiplied twice, so permanent bans failed).
  - `ServerLock` now works (and still lets staff in), and `Unview` no longer needs a target.
  - Logs are kept for the last 500 messages / commands per server and are only sent to players who can open the panel.
  - A ban's duration can also be written like `14 days`, `2 weeks` or `12 hours` (3.5). Until now, everything but a plain number was a permanent ban.
  - Players can send one help ticket a minute at most, even if `HelpTickets.Cooldown` is lower (3.5). Staff read them in the game now, and Roblox [restricts games](https://create.roblox.com/docs/ui/temporary-limits) where players can send each other text more often than that outside of its chat.

## Tools for staff

Everything here works in the game by itself. With the [web panel](#connecting-the-srx-web-panel) connected, it's there too, and both always have the same tickets and notes. What's from before you connected it gets there when the player who sent the ticket joins again, or when you look up the player a note is about.

"Staff" are people with a rank that has both `IsStaffRank` and `CanUsePanel`. Ranks that only count in one server, like the ones of private server owners, don't count here.

> [!NOTE]
> Roblox [restricts games](https://create.roblox.com/docs/ui/temporary-limits) where players can hold a conversation outside of its own chat, and that includes admin tools. So everything typed here goes through Roblox's filter, and in the game, everyone can only send one ticket, one ticket answer and one note a minute. It's also why players can't write back in a ticket: they can send a new one.

### Help tickets

Turn them on with `AdministrativeSettings.HelpTickets.Enabled = true`. Players get a button at the top of their screen to report someone, with a reason, evidence and notes, and see the staff's answers under **Your tickets** in the same window. If you changed the look of that window (`SRX_CustomizableAssets`) before 3.5, copy the new `SRXTicketHandler` script into yours: without it, it doesn't have **Your tickets**.

Staff with at least the rank `HelpTickets.HandlerMinRank` have a **Help Tickets** page on the panel with the open tickets of all servers. They can answer a ticket (up to 10 times), look up both players and close it. The player sees an answer right away, whichever server they're in, or when they join next.

A player can have five open tickets, and their last ten are kept. Tickets that nobody answered or closed for 90 days are closed by themselves.

### Notes about players

The panel's **User Lookup** page has notes about the player, like "warned twice about spamming". Only staff can see them:

- `PlayerNotes.MinRank` is the lowest rank that can read and write them.
- `PlayerNotes.DeleteRank` is the lowest rank that can delete other people's. Everyone can delete their own.

### Preset reasons

`PresetReasons` in `SRXAdminSettings` has reasons to pick from in the command forms, on the panel and on the web panel. Picking one fills in the reason, and how long a ban lasts. Both can still be changed before it's sent.

```lua
{Name = "Exploiting"; Reason = "Using exploits or cheats"; Duration = 30; Commands = {"Ban"}};
```

- `Name` is what staff pick it by, and `Reason` is what the player gets to see. Without a `Reason`, it's the name.
- `Duration` is in whole days. Without it, a ban is permanent.
- `Commands` are the commands it's for. Without it, that's `Ban`, `Kick` and `Warn`. Your own commands work too, if they have a parameter called `REASON` (and `DURATION`).

### Staff alerts on Discord

`WebhookSettings.STAFF_ALERTS` sends a message to Discord when there's something to look at right away: the anti-exploit caught someone or a player spams the remotes (`Security`), a help ticket came in (`HelpTickets`), or a player asks for help and there are no staff in their server (`HelpRequests`). It mentions the roles and users in `Mentionable_Ids`. There are two ways to get them:

| | Connect a channel on the web panel | `WebhookLink` |
| --- | --- | --- |
| **Set it up** | On the web panel: **Settings > Discord alerts > Connect a Discord channel**. Leave `WebhookLink` empty | Paste a webhook link |
| **What's in the message** | Buttons that work right in Discord: Kick, Ban, Answer, Close ticket | Links that open the web panel, with the form filled in as far as possible |
| **Who can use them** | Staff who linked their Discord and Roblox accounts on [the SR Studios website](https://sr-studios.onrender.com/account), with the same ranks and rules as in-game | Staff who can use the web panel |

Discord only allows working buttons in messages of an app, which is why they need a channel connected on the web panel. You don't have to add a bot to your server for it. If you [host the web panel yourself](#hosting-the-web-panel-yourself), or don't use it at all, use a `WebhookLink`.

Someone who keeps getting caught makes one alert every 10 minutes, and another one when they get kicked or banned.

### Where it's kept

Notes and tickets are in your game's DataStore (`DatastoreSettings.DatastoreName`), in two scopes:

- `PLAYERNOTES`: the key is the user ID of the player they're about.
- `HELPTICKETS`: the key is `u` and the user ID of who sent them. The key `open` lists the open ones of everyone, with both players' names and the start of the reason.

You need that when Roblox asks you to delete a player's data. `open` can be deleted too: tickets are back on the list once the players who sent them join.

## Anti-exploit

Turn it on with `AntiExploitSettings.Enabled = true` and pick one of the two versions with `AntiExploitSettings.Version`:

- **Version 1** is the basic one. It runs on the server only, with the checks from `Speed` to `Remotes` below. It works like before 3.4.0, with fewer false alarms (see the release notes).
- **Version 2** (3.4.0) is the advanced one. It has all of those, and watches what players click and use and what happens in their own games. It also puts everything it knows about a player together.

Settings from before 3.4.0 have no `Version`, so those games stay on version 1 until you add `Version = 2`. You can go back to `Version = 1` at any time.

| Check | Version | Catches |
| --- | --- | --- |
| `Speed` | 1 and 2 | Moving faster than their `WalkSpeed`. Version 2 also notices someone who's only a little too fast, but all the time, and who gets higher faster than anyone can climb |
| `Teleport` | 1 and 2 | Getting somewhere far away at once |
| `Fly` | 1 and 2 | Staying in the air when they should have fallen. In version 2 also getting up or onto walls that nobody can climb |
| `NoClip` | 1 and 2 | Going through walls. In version 2 also getting over walls that nobody can jump over |
| `Fling` | 1 and 2 | Spinning or moving at speeds that only serve to throw other players around |
| `Decoys` | 1 and 2 | Firing remotes that nothing uses, named after what exploiters look for. Version 2 adds some with other names in every server |
| `Remotes` | 1 and 2 | Sending the admin system's remotes something no player's game sends, like commands without having the panel |
| `Interactions` | 2 | Clicking things from too far away, and using prompts without holding them |
| `Handshake` | 2 | Stopping, copying or faking SRX's scripts in their game |
| `Tampering` | 2 | Changing their own game: replaced functions, values changed in its memory, a clock that runs too fast, bigger hitboxes |
| `Custom` | 2 | What your own scripts [report](#protect-your-own-remotes) |
| `Suspicion` | 2 | Different kinds of evidence against the same player, added up |

Everyone it catches goes in the **security logs**, together with players spamming the remotes: the **Security** tab on the panel's Logs page, the `SECURITY_LOGS` Discord webhook, and the web panel's Logs page. Staff in the server also get a notification (`NotifyStaff`). What else happens is up to each check's `Action`: `"Log"` (the default) does nothing more, `"SetBack"` puts them back where they were (`Speed`, `Teleport`, `Fly` and `NoClip`), and `"Kick"` and `"Ban"` kick or ban them once they were caught `Strikes` times within `StrikeWindow` seconds (for how they move, everything within 5 seconds counts once).

**Staff are left alone**, and so is everyone else who can open the panel. To try it on yourself, set `IgnoreStaff = false` for a moment.

> [!IMPORTANT]
> No anti-exploit is always right. Leave every check on `"Log"` for a while and go through the security logs before you let it kick or ban anyone.

> [!NOTE]
> Since June 2026, Roblox servers sometimes see a player in the wrong place ([report](https://devforum.roblox.com/t/5035329)), so innocent players can look like they teleport, fly or walk through walls. Until Roblox has fixed that, `"Kick"` and `"Ban"` only put players back for `Teleport`, `Fly` and `NoClip` in version 1. Version 2 puts them back too (also for `Speed`), and only counts it towards a kick or ban when the player's own game shows the same. With `AntiExploitSettings.AllowPositionKicks = true`, all of them count anyway, which will hit innocent players from time to time.

It knows when the game moves players itself: server scripts setting their `CFrame` or velocity (in version 2 up to 300 studs a second), seats, welds, body movers and constraints are all fine, and so are lag, long falls and lifts. Version 2 keeps checking players while that happens: they can only get as far as it can have taken them. Players who are **thrown around by someone else** are reported as well, but that never counts towards a kick or ban, and `"SetBack"` brings them back. What it can't tell apart from an exploit is movement made by LocalScripts. If your game has that:

- For **sprinting** and other `WalkSpeed` changes in LocalScripts, set `Checks.Speed.MaxWalkSpeed` to the highest speed they use.
- For **dashes, launch pads, gliders, parachutes, climbing walls** and the like, set the attribute `SRX_ANTIEXPLOIT_IGNORE` to `true` on the player from a server script, and take it off again once it's over.
- If a LocalScript puts players **somewhere else right after they spawn**, for example at their last checkpoint, set it on them for that moment as well. Without it, version 2 can put them back to where they spawned, but that never counts.
- For **karts, hoverboards and other vehicles** that LocalScripts drive, with plain `Seat`s or welded to the player, set the same attribute on the vehicle or its model (only version 2 looks at those). Animals, and anything with a `VehicleSeat` or one of Roblox's motors, are fine without it. Only something unanchored that people stand on at more than 50 studs a second needs it when nothing in it says how fast it can get: when it's moved by a force, by a script, or by an `AlignPosition` without a `MaxVelocity`.
- For **doors that only open on the player's own screen**, set it on the door or its model. Once three different players went through a wall, SRX takes it for such a door by itself. In version 2, that also has to be a fifth of everyone in the server, and a wall with the attribute set to `false`, like the one of a vault, never becomes a door. Doors that a server script opens are fine without it, also with a `NoCollisionConstraint` for a single player.

Some places are different:

- With **StreamingEnabled**, walls can be missing on a player's side for a moment, so `NoClip` never kicks or bans there. It puts players back instead.
- With **server authority** (`Workspace.AuthorityMode`), the server itself decides where players are and they can't cheat with how they move, so the checks for how they move are off.
- With Roblox's **Character Controller Library**, `Speed` goes by the speeds you set there, including sprinting.
- Players in **vehicles**, and on anything else that drives, flies or is an animal, aren't checked, so it doesn't stop someone from making a car fly. The same goes for every seat in version 1, while version 2 keeps an eye on loose chairs.

### How version 2 works

It's made to stop exploiters who have read all of this code. Nothing in it is hidden or obfuscated, and it still works when they know how.

- **The server decides.** What players do is judged by what the server sees. An exploiter can change everything in their own game, but not that. With any `Action` other than `"Log"`, whoever runs too fast, teleports, flies or walks through walls is put back every time, whether it counts against them or not. Whoever goes right back again and again can't move for up to three seconds after that.
- **Handshakes.** Two small scripts run in every player's game. The server gives each of them a random key and keeps asking them something at random moments. Every answer is signed for that one question, so an old or changed one doesn't fit. If the scripts go silent while the player keeps playing, or leave out some of the questions, that's noticed too.
- **A catcher on the outside.** The second script runs in a Luau VM of its own, where most exploits don't get to. When the two see different things, someone changed what one of them sees.
- **Second opinions.** Before `Speed`, `Teleport`, `Fly`, `NoClip` or `Interactions` count, the player's own game has to show the same: that they got there at once, stood on nothing, went through a wall that's really there, or clicked something from that far away. That clears players the server is wrong about, and doors or platforms that are different on their side. An exploiter can lie about it, but is put back either way.
- **Show me the way.** Exploiters like to pretend that they lag while they walk through a wall. When someone turns up behind a wall after a lag spike, their game has to show the way they took, and the server checks that this way exists, with every wall on it.
- **Nothing is forgotten.** When someone turns up where they can't be, dashing, sitting down or getting pushed right after that doesn't help them. Until it's clear how they got there, no [gate](#protect-your-own-remotes) lets them through, and if they couldn't have, they're put back.
- **Not someone else's doing.** Exploiters can throw and push others around. So how someone moves doesn't count while someone or something else is close enough to have caused it. And when something hits a player so fast that the server doesn't even see it, their own game still shows it.
- **What's normal in your game.** When at least three players, and a quarter of everyone, do the same thing, it's probably how your game works, so it isn't held against anyone. (That goes for everything but `Decoys`, `Remotes` and what your own scripts report.) What `Handshake` and `Tampering` find only counts a minute later: if something breaks for everyone at once, that shows by then.
- **Suspicion.** One kind of evidence is never enough for this check, however often it happens. It takes at least two, it fades after a while, and it's remembered for an hour after someone leaves, also in your other servers.

What comes from a player's own game (`Interactions`, `Handshake` and `Tampering`) can get them kicked at most, never banned: something can also go wrong there by itself. Touches aren't checked at all, as exploiters can make up those of other players. Use [`Protect`](#protect-your-own-remotes) for them.

### What it can't do

No script can see ESP or aimbots, as those only change what the exploiter sees or where they look. Your game could let people climb walls, so SRX only undoes that once there are at least five others who don't. Walls that aren't higher than about 28 studs could be low enough for your game's own jumps, so SRX lets people over those. And seats take exploiters there from anywhere. So a vault needs a roof, and shouldn't have any seats or cars in it. A door that a script closes can still be walked through for about three seconds, or ten when someone seems to lag, as that's how late players hear about it. And exploiters who work together get a bit further, for example on something the other one moves. Someone who writes a perfect copy of SRX's scripts gets past `Handshake` and `Tampering`, but still has to stay within everything the server checks. The only thing that makes cheating with movement truly impossible is Roblox's [server authority](https://create.roblox.com/docs/projects/server-authority), so use it if your game can.

It also trusts your server scripts: wherever they put a player, that player belongs there. So don't let them set a character's `CFrame` to where it already is, for example to turn it around when someone attacks. Whoever teleports at that very moment looks like your script put them there. Turn them with an `AlignOrientation` instead.

### Protect your own remotes

Most exploits don't fly: they fire your game's remotes, prompts and click detectors with whatever they want. Only your game knows what should be possible there, so SRX has gates for them. What doesn't fit the rules never reaches your code. They work with both versions, and even while the anti-exploit is off.

```lua
repeat task.wait() until _G.SRX_UTILITIES
local antiExploit = require(_G.SRX_UTILITIES.AntiExploitUtilities)

game.ReplicatedStorage.BuyItem.OnServerEvent:Connect(antiExploit.Protect({
	PerSecond = 5; -- how often each player can do this
	Arguments = {"string","integer"}; -- what has to come along (no NaN, no infinity, nothing extra)
	Near = workspace.Shop, Distance = 20; -- where they have to be
	Alive = true;
	Check = function(player,item,amount) -- and anything else you know
		return amount >= 1 and amount <= 10
	end;
},function(player,item,amount)
	-- your code, which only gets what makes sense
end))
```

It works the same way for `RemoteFunction.OnServerInvoke`, `ProximityPrompt.Triggered`, `ClickDetector.MouseClick` and `Touched` (your function then gets the player, and the part they touched it with). With `Near`, nobody collects your coins from the other side of the map. Teleporting there for a moment doesn't help either: version 2 waits until it's clear that they really are there. It usually is right away, and it never takes more than 8 seconds. (This needs any `Action` but `"Log"` for `Speed`, `Teleport`, `Fly` and `NoClip`.) With `Hold = prompt`, a prompt really takes as long as its `HoldDuration` says, one after another. Every rule is optional; they're all explained at the top of `SRX_Utilities > AntiExploitGates`. (`Distance` without a `Near` raises an error, so a shop that isn't there yet doesn't become one that's open to everyone.)

Your scripts can also tell version 2 about something that's only possible with an exploit. It counts for the `Custom` check and for `Suspicion`:

```lua
antiExploit.Report(player,"sold more items than they had")
```

With `Report = true` and a `Name` in its rules, `Protect` does this by itself when someone sends a kind of value that nobody else sends. That someone was too far away is only mentioned in the logs, as the server can be wrong about that.

## Connecting the SRX web panel

1. Go to [sr-studios.onrender.com/srx](https://sr-studios.onrender.com/srx) and log in with the Roblox account that owns your experience (or owns the group that owns it).
2. Pick the experience under **Connect an experience**. The panel shows a connection key **once** - copy it.
3. Store the key. The recommended way is a secret: in the Creator Dashboard open your experience, go to **Secrets**, add a secret (for example `srx_web_key`) with the key as its value and `sr-studios.onrender.com` as the allowed domain, then set `WebSettings.ConnectionKeySecret = "srx_web_key"`. Otherwise put the key in `WebSettings.ConnectionKey` (anyone with the key can act as your game servers, so never publish it).
4. Set `WebSettings.Enabled = true` and turn on **Allow HTTP Requests** in Game Settings > Security, then publish.

Live servers then report themselves to the panel, mirror new infractions, and carry out the bans, unbans, kicks, warnings, announcements, rank changes, commands, notes and ticket answers your staff send from the website. Staff can use the web panel for every experience they have panel access in, and it uses the theme they picked in-game. Optionally, the experience owner can add a Roblox Open Cloud API key (with the user restrictions and data stores permissions for the experience) on the web panel's settings page, so bans apply instantly even when no servers are running and the full ban list comes straight from Roblox.

**Who can use it:** everyone whose rank has `CanUsePanel`. To keep it to higher ranks, set `WebSettings.MinRank` (3.3.1) to the lowest one that should get in: ranks below it can't use the web panel, even with `CanUsePanel`. The experience's owner always can, so make it higher than all of your ranks (like `100`) to keep the web panel to yourself. The web panel's settings page shows which ranks can use it. A change counts as soon as the first updated public or private server starts, even while older ones are still running. If your experience has several places with SRX, change it in all of them and [restart their servers](https://create.roblox.com/docs/projects/update-games#restart-servers), as each place has its own settings.

**Commands it needs:** keep `Ban`, `Unban`, `Kick`, `Warn`, `GlobalAnnounce` and `SetRank` in your `SRX_Commands` folder. The web panel goes by their ranks (`ExecutionLevel`) to know which staff can do what, so without one of them only the experience's owner can do that there. The web panel shows a warning when any of them is missing, or turned off with `ExecutableCommand = false`.

**What players see is filtered:** announcements, warnings, private messages and the reasons of bans and kicks go through Roblox's text filter before anyone in the game sees them, and the web panel's **Actions** page shows it when the filter changed something. Roblox only filters text for players who are in the server, so when the staff member who wrote it isn't, a player who is stands in for them: the highest ranked staff member there, or anyone else when there's no staff.

Staff who can use `SetRank` can change a player's rank from their page on the web panel. Like `SetRank`, it applies straight away when the player is in a server; with `SaveRanks` on it's also kept for their next visits (or saved for later if they're not in a server), and rank binds still come first. Notes about players are on their page too, and the **Tickets** page has the help tickets, also the ones closed in the last 30 days (3.5, see [Tools for staff](#tools-for-staff)). The web panel's **Commands** page lists your cross-server commands so staff can run them from the browser, including your own ones with `CrossServerUse = true`. Those get a stand-in for the staff member as `EXECUTOR` (see `CMD_TEMPLATE`), since they aren't in the server.

The web panel's **Logs** page shows what your servers log, kept for 30 days and filterable by kind, player, server and text:

- **Moderation:** every command staff run (who ran it, on whom, its arguments and whether it worked; what they typed is filtered by Roblox before it leaves the game), infractions deleted in the panel, automatic kicks for spam and the actions taken on the web panel itself.
- **Security:** players caught by the [anti-exploit](#anti-exploit), if you turned it on.
- **Help tickets** and help requests, **joins and leaves**, and **chat** (filtered by Roblox before it leaves the game).
- **System:** the admin system's info, warnings and errors, including script errors in SRX's scripts. Only the experience's owner sees these, along with players caught spamming the game's remotes.

Every kind is on by default. Turn any of them off in `WebSettings.Logs`; without that table (settings from before V3), everything is sent. Each server sends at most a set number of entries a minute per kind, and repeated system messages are grouped, so a busy or broken server can't flood the panel.

The experience's owner can delete logs there, one entry at a time or everything the filters show. The web panel's **Infractions** page lists everyone's infractions, where warnings can be deleted (kicks, bans and unbans stay on record). The owner decides on the settings page from which rank staff can do either:

- **Logs:** only the owner, unless they pick a rank. Staff can never delete Moderation entries, as those show what staff did. Every deletion is logged as one of them, so nobody can delete logs without a trace.
- **Infractions:** the same as in-game (`ManageInfractionRank`), unless they pick something else.

Players caught spamming the game's remotes can't be deleted. Those reports go away on their own after 90 days.

On the **Actions** page, only the owner can delete finished actions, as they show what staff did too. That just takes them off the list: what they did stays, and ones that are still waiting for a game server can't be deleted. This is logged as well. Finished actions go away on their own after 30 days.

The web panel's **Insights** page shows how your game is being run over the last 7, 30 or 90 days, compared with the time before, or over the last 12 months:

- **Players:** how many there are on average and at most.
- **Staff coverage:** how much of the time they play has staff in the same server, by the day and hour, and your busiest times without any.
- **Infractions:** how many bans, kicks and warnings there are (also per 1,000 hours played), their most common reasons, and players who keep getting them.
- **Help and anti-exploit:** how many help requests staff answer and how long players wait, help tickets, and what the anti-exploit catches.
- **Staff activity:** how long each staff member was in game and what they did. Only the owner and staff who can use `SetRank` see this.

All but the infractions are counted from when your servers first connect, and help requests, commands and the anti-exploit come from the logs, so they need those kinds turned on in `WebSettings.Logs`. What Roblox's own [analytics](https://create.roblox.com/docs/production/analytics) already show, like retention and revenue, isn't repeated.

On the **Data** page, the experience's owner can download a **backup** of its infractions, notes, help tickets, logs, insights, staff list and settings, or a **spreadsheet** of each. A backup can be imported again into the same experience, for example after [moving to your own copy of the web panel](SRX-SELF-HOSTING.md#bringing-your-data-along). That only changes what the web panel shows, never your game. Infractions and notes from before you connected the web panel are only in these files for players who were looked up. They have names, chat messages and private notes in them, so keep them safe: you're responsible for the files you download, and SR Studios is not liable for any data leaks caused by exporting data.

The web panel rate limits every request. Games and users that keep hitting the limits are blocked for a while and logged for the SR Studios team. SR Studios can also turn the web panel off for an experience: its owner and staff then see that it's turned off, and SRX keeps working in the game itself.

> [!WARNING]
> The web panel on the SR Studios website runs on free hosting and database tiers. Once their free usage limits run out, the web panel will be removed from the SR Studios website, and a paid service might be offered in its place. You can already host your own copy for free (see below), and switching later only means changing `WebSettings.BaseUrl` and reconnecting your experience. Its history can come along as a backup.

## Hosting the web panel yourself

The web panel is part of the [SR Studios website](https://github.com/ScripterRickster/SR-Studios), which can run just the panel without the rest of the site. The full guide is [SRX-SELF-HOSTING.md](SRX-SELF-HOSTING.md). In short:

1. Fork or clone the SR-Studios repository and deploy it on any Node.js 22 host (Render's free tier works): build command `npm install`, start command `npm run srx-panel`.
2. Create a Roblox OAuth 2.0 app on the [Creator Dashboard](https://create.roblox.com/dashboard/credentials) with the `openid` and `profile` scopes and `<your panel's URL>/verify/roblox/callback` as its redirect URL.
3. Set the environment variables:

   | Variable | |
   | --- | --- |
   | `publicurl` | Your panel's address, e.g. `https://my-srx-panel.onrender.com` |
   | `robloxclientid`, `robloxclientsecret` | From your Roblox OAuth app |
   | `mongodb` | A MongoDB connection string (a free MongoDB Atlas cluster works) |
   | `azuredb` | Optional: an Azure DocumentDB connection string for the long-term history (infractions, notes, help tickets, logs, insights and the rate-limit logs). Without it, everything is kept in `mongodb` |
   | `srxencryptionkey` | A long random secret that encrypts saved Open Cloud keys. Keep it secret, and only change it as described in [Changing the encryption key](SRX-SELF-HOSTING.md#changing-the-encryption-key) |
   | `srxowners` | Optional: your Roblox user id(s), comma-separated, to see your panel's rate-limit logs and connected experiences at `/srx/admin`, and turn the panel off for any of them |
   | `srxencryptionkeyprevious` | Optional, only while changing `srxencryptionkey`: the old key, so saved Open Cloud keys are moved onto the new one |

4. In your game, set `WebSettings.BaseUrl` to your panel's address, then connect your experience on your panel as described above (for a secret, use your panel's domain as the allowed domain).

Everything works on your own copy, apart from [staff alerts](#staff-alerts-on-discord) with buttons: those need the Discord bot of the SR Studios website. Use a `WebhookLink` for alerts instead.

## License

The SRX Admin System is distributed under the SR Studios Creative Asset License (SRX Admin System version) - see [LICENSE.md](LICENSE.md). It is free to use in any game, free or paid, and to modify and share, but it can't be sold or claimed as your own.