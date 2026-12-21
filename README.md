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

Features (Version 3.0.0):
- Clean, organized, and unobfuscated code
- The standard pre-made commands
- Modular system that can easily be utilized by other systems if required
- Built-in clean-looking admin panel, now with the brand-new V3 panel (staff can switch between V2 and V3 from the panel's settings)
- The SRX web panel: log in with Roblox at [sr-studios.onrender.com/srx](https://sr-studios.onrender.com/srx), pick one of your experiences and manage its bans and infractions from your browser, in the same theme you use in-game
- Customizable client settings, like themes, chat prefix, and so on
- Utilizes ROBLOX's Ban API for managing and banning users
- Protection against players spamming the admin system's remotes, with optional Discord and web panel reports
- Optional feature of including help requests, allowing players to be able to easily communicate with staff
- Optional feature of utilizing Artificial Intelligience via a chatbot-like panel into the admin system's user-interface to quickly assist staff members with their questions
- Optional feature of having overhead tags and chat tags
- Optional feature to include text slash commands in ROBLOX's default chat
- Optional feature to include webhook-logging via Discord
- Optional feature to include a console-like page to directly type commands into instead of using the default ROBLOX chat
- Option to switch between having a button at the top or using a tool to open up the admin panel
- Option to allow commands to be used across servers
- and more stuff that I forgot about
--------------------------------------------------------

## Upgrading to V3

- **The V1 panel is gone.** It was discontinued in V2 and V3 removes it. Games that still have `PanelSettings.UIVersion = "v1"` are moved onto the V2 panel automatically (a warning in the output reminds you to update the setting), and any old V1 panel a player still has open is replaced.
- **New panel versions.** `PanelSettings.UIVersion` can be `"v3"` (the new default) or `"v2"`. With `PanelSettings.AllowPlayerUIChoice` (on by default) every staff member can pick V2 or V3 in the panel's settings page, and their pick is saved.
- **Your old settings keep working.** Every new setting is optional. To use the new features, copy these sections from the new `SRXAdminSettings` into yours: `WebSettings`, `SecuritySettings`, `PanelSettings.AllowPlayerUIChoice` and `WebhookSettings.SECURITY_LOGS`.
- **Behaviour changes from bug fixes:**
  - Private server owners no longer receive the highest rank. They only get `VIPServerSettings.ServerOwnerRankId` when `VIPCommands` is on (and only if it is higher than the rank they already have). The experience owner (or the owner of the group that owns it) always gets the highest rank.
  - Group rank binds now accept a minimum group rank (`255` or lower) as documented, as well as a specific role id (anything higher).
  - Gamepass rank binds now give the rank you mapped the gamepass to (they used to look up the gamepass id as a rank).
  - With `SaveRanks` on, only ranks given with the `SetRank` command are saved, so rank binds (groups, gamepasses, ...) stay in charge.
  - Chat commands map their arguments to parameters in a fixed order (`LayoutOrder`), and the last text parameter takes the rest of the message, e.g. `!kick Builderman being rude`.
  - Commands target players more carefully: an exact username or user id wins, a partial name only works when it matches a single player in the server, and user ids now work for players who aren't in the server (e.g. `!unban 3422141408`).
  - Partial command names only run a command when they match exactly one command (`!unf` no longer picks `unfly` or `unfreeze` at random). `!anchor` now always freezes (it was also an alias of `kill`).
  - `!ban` durations are in days again (they were multiplied twice, so permanent bans failed).
  - `ServerLock` now works (and still lets staff in), and `Unview` no longer needs a target.
  - Logs are kept for the last 500 messages / commands per server and are only sent to players who can open the panel.

## Connecting the SRX web panel

1. Go to [sr-studios.onrender.com/srx](https://sr-studios.onrender.com/srx) and log in with the Roblox account that owns your experience (or owns the group that owns it).
2. Pick the experience under **Connect an experience**. The panel shows a connection key **once** - copy it.
3. Store the key. The recommended way is a secret: in the Creator Dashboard open your experience, go to **Secrets**, add a secret (for example `srx_web_key`) with the key as its value and `sr-studios.onrender.com` as the allowed domain, then set `WebSettings.ConnectionKeySecret = "srx_web_key"`. Otherwise put the key in `WebSettings.ConnectionKey` (anyone with the key can act as your game servers, so never publish it).
4. Set `WebSettings.Enabled = true` and turn on **Allow HTTP Requests** in Game Settings > Security, then publish.

Live servers then report themselves to the panel, mirror new infractions, and carry out the bans, unbans, kicks, warnings and announcements your staff make on the website. Staff can use the web panel for every experience they have panel access in, and it uses the theme they picked in-game. Optionally, the experience owner can add a Roblox Open Cloud API key (with the user restrictions and data stores permissions for the experience) on the web panel's settings page, so bans apply instantly even when no servers are running and the full ban list comes straight from Roblox.

The web panel rate limits every request. Games and users that keep hitting the limits are blocked for a while and logged for the SR Studios team.

## License

The SRX Admin System is distributed under the SR Studios Creative Asset License (SRX Admin System version) - see [LICENSE.md](LICENSE.md). It is free to use in any game, free or paid, and to modify and share, but it can't be sold or claimed as your own.