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

Features (Version 3.3.3):
- Clean, organized, and unobfuscated code
- The standard pre-made commands
- Modular system that can easily be utilized by other systems if required
- Built-in clean-looking admin panel (V3). It shows the SRX logo, or your own logo and name (`PanelSettings.Branding`), and a loading screen until its data has arrived
- The SRX web panel: log in with Roblox at [sr-studios.onrender.com/srx](https://sr-studios.onrender.com/srx), pick one of your experiences and manage its bans, infractions and ranks from your browser, in the same theme you use in-game, run its cross-server commands there, and see all of its infractions and a Logs page with moderation history, players caught by the anti-exploit, help tickets, joins, chat and the admin system's own messages. An Insights page shows how your game is being run, and its owner can export everything. You decide which ranks can use it (`WebSettings.MinRank`)
- Customizable client settings, like themes, chat prefix, and so on
- Utilizes ROBLOX's Ban API for managing and banning users
- Protection against players spamming the admin system's remotes, with optional Discord and web panel reports
- Optional feature of an [anti-exploit](#anti-exploit) against speed, teleport, fly, noclip and fling hacks, and against tampering with remotes. Everyone it catches ends up in the security logs
- Update checker: the game's owner is told in-game (and in the V3 panel) when a newer version of SRX is released, which they or the game can turn off. Games on a pre-release also hear about newer pre-releases; everyone else only hears about full releases
- Optional feature of including help requests, allowing players to be able to easily communicate with staff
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
- **Your old settings keep working.** Every new setting is optional. To use the new features, copy these sections from the new `SRXAdminSettings` into yours: `WebSettings`, `SecuritySettings`, `AntiExploitSettings`, `UpdateCheckerSettings`, `PanelSettings.Branding` and `WebhookSettings.SECURITY_LOGS`. Without `AntiExploitSettings`, the anti-exploit is off; without `UpdateCheckerSettings`, the update checker is on; without `PanelSettings.Branding`, the panel shows the SRX logo.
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

## Anti-exploit

Turn it on with `AntiExploitSettings.Enabled = true`. Everything runs on the server, so exploiters can't switch it off. It has seven checks, each with its own settings:

| Check | Catches |
| --- | --- |
| `Speed` | Moving faster than their `WalkSpeed` |
| `Teleport` | Jumping somewhere else at once |
| `Fly` | Staying in the air when they should have fallen |
| `NoClip` | Going through walls |
| `Fling` | Spinning or moving at speeds that only serve to throw other players around |
| `Decoys` | Firing remotes that nothing uses, named after what exploiters look for |
| `Remotes` | Sending the admin system's remotes something no player's game sends, like commands without having the panel |

Everyone it catches goes in the **security logs**, together with players spamming the remotes: the **Security** tab on the panel's Logs page, the `SECURITY_LOGS` Discord webhook, and the web panel's Logs page. Staff in the server also get a notification (`NotifyStaff`). What else happens is up to each check's `Action`: `"Log"` (the default) does nothing more, `"SetBack"` puts them back where they were, and `"Kick"` and `"Ban"` do so once they were caught `Strikes` times within `StrikeWindow` seconds (for how they move, everything within 5 seconds counts once).

> [!IMPORTANT]
> No anti-exploit is always right. Leave every check on `"Log"` for a while and go through the security logs before you let it kick or ban anyone.

> [!NOTE]
> Since June 2026, Roblox servers sometimes see a player in the wrong place ([report](https://devforum.roblox.com/t/5035329)), so innocent players can look like they teleport, fly or walk through walls. Until Roblox has fixed that, `"Kick"` and `"Ban"` only put players back for `Teleport`, `Fly` and `NoClip`. Set `AntiExploitSettings.AllowPositionKicks = true` if you want those three to kick and ban anyway.

It knows when the game moves players itself: server scripts setting their `CFrame` or velocity, seats, welds, body movers and constraints are all fine, and so are lag, long falls and lifts. Players who are **thrown around by someone else** are reported as well, but that never counts towards a kick or ban, and `"SetBack"` brings them back. What it can't tell apart from an exploit is movement made by LocalScripts. If your game has that:

- For **sprinting** and other `WalkSpeed` changes in LocalScripts, set `Checks.Speed.MaxWalkSpeed` to the highest speed they use.
- For **dashes, launch pads, gliders** and the like, set the attribute `SRX_ANTIEXPLOIT_IGNORE` to `true` on the player from a server script, and take it off again once it's over.
- For **doors that only open on the player's own screen**, set the same attribute on the door. (Once three different players went through a wall, SRX takes it for such a door by itself.)

Some places are different:

- With **StreamingEnabled**, walls can be missing on a player's side for a moment, so `NoClip` never kicks or bans there. It puts players back instead.
- With **server authority** (`Workspace.AuthorityMode`), the server itself decides where players are and they can't cheat with how they move, so only `Decoys` and `Remotes` are on.
- With Roblox's **Character Controller Library**, `Speed` goes by the speeds you set there, including sprinting.
- Players in **seats and vehicles** aren't checked, so it doesn't stop someone from making a car fly.

## Connecting the SRX web panel

1. Go to [sr-studios.onrender.com/srx](https://sr-studios.onrender.com/srx) and log in with the Roblox account that owns your experience (or owns the group that owns it).
2. Pick the experience under **Connect an experience**. The panel shows a connection key **once** - copy it.
3. Store the key. The recommended way is a secret: in the Creator Dashboard open your experience, go to **Secrets**, add a secret (for example `srx_web_key`) with the key as its value and `sr-studios.onrender.com` as the allowed domain, then set `WebSettings.ConnectionKeySecret = "srx_web_key"`. Otherwise put the key in `WebSettings.ConnectionKey` (anyone with the key can act as your game servers, so never publish it).
4. Set `WebSettings.Enabled = true` and turn on **Allow HTTP Requests** in Game Settings > Security, then publish.

Live servers then report themselves to the panel, mirror new infractions, and carry out the bans, unbans, kicks, warnings, announcements, rank changes and commands your staff send from the website. Staff can use the web panel for every experience they have panel access in, and it uses the theme they picked in-game. Optionally, the experience owner can add a Roblox Open Cloud API key (with the user restrictions and data stores permissions for the experience) on the web panel's settings page, so bans apply instantly even when no servers are running and the full ban list comes straight from Roblox.

**Who can use it:** everyone whose rank has `CanUsePanel`. To keep it to higher ranks, set `WebSettings.MinRank` (3.3.1) to the lowest one that should get in: ranks below it can't use the web panel, even with `CanUsePanel`. The experience's owner always can, so make it higher than all of your ranks (like `100`) to keep the web panel to yourself. The web panel's settings page shows which ranks can use it. A change counts as soon as the first updated public or private server starts, even while older ones are still running. If your experience has several places with SRX, change it in all of them and [restart their servers](https://create.roblox.com/docs/projects/update-games#restart-servers), as each place has its own settings.

**Commands it needs:** keep `Ban`, `Unban`, `Kick`, `Warn`, `GlobalAnnounce` and `SetRank` in your `SRX_Commands` folder. The web panel goes by their ranks (`ExecutionLevel`) to know which staff can do what, so without one of them only the experience's owner can do that there. The web panel shows a warning when any of them is missing, or turned off with `ExecutableCommand = false`.

**What players see is filtered:** announcements, warnings, private messages and the reasons of bans and kicks go through Roblox's text filter before anyone in the game sees them, and the web panel's **Actions** page shows it when the filter changed something. Roblox only filters text for players who are in the server, so when the staff member who wrote it isn't, a player who is stands in for them: the highest ranked staff member there, or anyone else when there's no staff.

Staff who can use `SetRank` can change a player's rank from their page on the web panel. Like `SetRank`, it applies straight away when the player is in a server; with `SaveRanks` on it's also kept for their next visits (or saved for later if they're not in a server), and rank binds still come first. The web panel's **Commands** page lists your cross-server commands so staff can run them from the browser, including your own ones with `CrossServerUse = true`. Those get a stand-in for the staff member as `EXECUTOR` (see `CMD_TEMPLATE`), since they aren't in the server.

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

On the **Data** page, the experience's owner can download a **backup** of its infractions, logs, insights, staff list and settings, or a **spreadsheet** of each. A backup can be imported again into the same experience, for example after [moving to your own copy of the web panel](SRX-SELF-HOSTING.md#bringing-your-data-along). That only changes what the web panel shows, never your game. Infractions from before you connected the web panel are only in these files for players who were looked up. They have names, chat messages and private notes in them, so keep them safe: you're responsible for the files you download, and SR Studios is not liable for any data leaks caused by exporting data.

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
   | `azuredb` | Optional: an Azure DocumentDB connection string for the long-term history (infractions, logs, insights and the rate-limit logs). Without it, everything is kept in `mongodb` |
   | `srxencryptionkey` | A long random secret that encrypts saved Open Cloud keys. Keep it secret, and only change it as described in [Changing the encryption key](SRX-SELF-HOSTING.md#changing-the-encryption-key) |
   | `srxowners` | Optional: your Roblox user id(s), comma-separated, to see your panel's rate-limit logs and connected experiences at `/srx/admin`, and turn the panel off for any of them |
   | `srxencryptionkeyprevious` | Optional, only while changing `srxencryptionkey`: the old key, so saved Open Cloud keys are moved onto the new one |

4. In your game, set `WebSettings.BaseUrl` to your panel's address, then connect your experience on your panel as described above (for a secret, use your panel's domain as the allowed domain).

## License

The SRX Admin System is distributed under the SR Studios Creative Asset License (SRX Admin System version) - see [LICENSE.md](LICENSE.md). It is free to use in any game, free or paid, and to modify and share, but it can't be sold or claimed as your own.