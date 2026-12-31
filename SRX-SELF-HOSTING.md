# Hosting the SRX Web Panel yourself

<!-- This guide is in both the SR-Studios and SRX_Admin_System repositories. Keep the two copies the same. -->

The SRX Web Panel lets you moderate a Roblox experience that uses the SRX Admin System from your browser: look up
players, ban, unban, kick and warn them, write notes about them, answer help tickets, change ranks, run your cross-server
commands, make announcements, see your servers, read your game's logs and see how it's doing, kept in sync with the game.
This guide sets up your own copy of it, for free.

> [!WARNING]
> The SRX Web Panel on the SR Studios website runs on free hosting and database tiers. Once their free usage limits run
> out, the web panel will be removed from the SR Studios website, and a paid service might be offered in its place.
> Hosting your own copy keeps it free for you, and moving to it later only means changing `WebSettings.BaseUrl` and
> connecting your experience again. You can [bring its history along](#bringing-your-data-along).

Your copy runs only the panel (`npm run srx-panel`): its pages, logging in with Roblox, the game server API, the
rate-limit logs and the files the pages use. It doesn't include the SR Studios Discord bot, logging in with Discord,
linking Discord and Roblox accounts, verification or the tickets of our Discord server. (The help tickets of your game are
part of the panel.)

Staff alerts with buttons that work right in Discord need that bot too. On your own copy, put a webhook link in
`WebhookSettings.STAFF_ALERTS` of your SRXAdminSettings instead: those alerts have links that open your panel.

## What you need

- A GitHub account, to fork the SR-Studios repository, which has the panel's code (or Git, to clone it).
- A host for Node.js 22 web apps. [Render](https://render.com)'s free tier works, and this guide uses it.
- A MongoDB database. A free [MongoDB Atlas](https://www.mongodb.com/products/platform/atlas-database) cluster works.
- The Roblox account that owns your experience, or owns the group that owns it.

## 1. Get the code

[Fork](https://github.com/ScripterRickster/SR-Studios/fork) the
[SR-Studios repository](https://github.com/ScripterRickster/SR-Studios) on GitHub, or clone it:

```sh
git clone https://github.com/ScripterRickster/SR-Studios.git
```

## 2. Create the web service

On Render: **New** > **Web Service**, connect your fork and use:

| Setting | Value |
| --- | --- |
| Runtime | Node |
| Build command | `npm install` |
| Start command | `npm run srx-panel` |

Add an environment variable `NODE_VERSION` = `22` so Render uses Node.js 22. Render shows the service's address (like
`https://my-srx-panel.onrender.com`) straight away: that's your panel's public URL, `publicurl` below. The first deploy
fails until the environment variables are set, which is fine.

On any other host: run `npm install`, then `npm run srx-panel`, with the environment variables below set (or in a
`.env` file next to `package.json`, see `.env.example` in the SR-Studios repository). The panel expects to run behind
one reverse proxy that handles HTTPS (like Render's, or nginx or Caddy on your own server).

## 3. Create a Roblox OAuth 2.0 app

Logging in to your panel uses your own Roblox OAuth app:

1. Open the [Creator Dashboard](https://create.roblox.com/dashboard/credentials) > **OAuth 2.0 Apps** > **Create OAuth App**.
2. Give it the `openid` and `profile` scopes.
3. Add the redirect URL `<publicurl>/verify/roblox/callback`, for example
   `https://my-srx-panel.onrender.com/verify/roblox/callback`. The path has to be exactly this.
4. Copy the client ID and the client secret: they're `robloxclientid` and `robloxclientsecret`.

## 4. Get a MongoDB connection string

In MongoDB Atlas, create a free cluster and a database user, then open **Connect** > **Drivers** and copy the connection
string (`mongodb+srv://...`) with the user's password filled in. That's `mongodb`. Under **Network Access**, allow
connections from your host (Render's free instances don't have fixed addresses, so that means `0.0.0.0/0`).

Optionally, the history (infractions, notes, help tickets, logs and insights from your experiences, and the rate-limit
logs) can go to a second database, like a free Azure DocumentDB cluster: put its connection string in `azuredb`. Without it, everything is
kept in `mongodb`. The Logs pages take the most room: each experience keeps up to 30 days of entries, and at most 230,000
of them (and 100,000 more from imported backups), so with busy games a free MongoDB Atlas cluster can fill up without the
second database.

## 5. Generate an encryption key

`srxencryptionkey` encrypts the Roblox Open Cloud API keys that experience owners save on the panel, and is mixed into
the hashes stored instead of IP addresses. Generate a long random one:

```sh
node -e "console.log(require('crypto').randomBytes(48).toString('base64url'))"
```

## 6. Set the environment variables

| Variable | Required | What it is |
| --- | --- | --- |
| `publicurl` | Yes | Your panel's public URL, like `https://my-srx-panel.onrender.com` |
| `robloxclientid` | Yes | The client ID of your Roblox OAuth app |
| `robloxclientsecret` | Yes | The client secret of your Roblox OAuth app |
| `mongodb` | Yes | Your MongoDB connection string |
| `srxencryptionkey` | Yes | The key from step 5 |
| `PORT` | Yes | The port to listen on. Render sets it for you; elsewhere, for example `3000` |
| `azuredb` | No | A second database for infractions, notes, help tickets, logs, insights and the rate-limit logs (see step 4) |
| `srxowners` | No | Your Roblox user ID (or several, comma-separated). They can see the rate-limit logs at `<publicurl>/srx/admin`, and which experiences are connected, and turn your panel off for any of them |
| `srxencryptionkeyprevious` | No | Only while changing `srxencryptionkey`: the old key (see [Changing the encryption key](#changing-the-encryption-key)) |

If a required variable is missing, the panel lists what to set and stops. Once they're all set, deploy again and open
`<publicurl>/srx`.

## 7. Connect your experience

1. Open `<publicurl>/srx` and log in with the Roblox account that owns your experience (or owns the group that owns it).
2. Pick the experience under **Connect an experience**. The panel shows its connection key **once**: copy it.
3. Store the key. The recommended way is a secret: in the Creator Dashboard, open your experience > **Secrets**, add a
   secret (for example `srx_web_key`) with the key as its value and **your panel's domain** (like
   `my-srx-panel.onrender.com`) as the allowed domain. Otherwise, put the key in `WebSettings.ConnectionKey`.
4. In the `SRXAdminSettings` module of your game, set `WebSettings`:

   ```lua
   module.WebSettings = {
   	Enabled = true;
   	ConnectionKeySecret = "srx_web_key"; -- or ConnectionKey = "srxk_..." without a secret
   	BaseUrl = "https://my-srx-panel.onrender.com"; -- your publicurl
   	-- keep the other WebSettings as they are
   };
   ```

5. Turn on **Allow HTTP Requests** in Game Settings > Security, and publish the game.

New servers connect within a minute of starting, and your staff can log in to your panel with their Roblox accounts.
What SRX logs in your game shows up on each experience's **Logs** page (`WebSettings.Logs` turns each kind of log on or
off).

## Bringing your data along

If your experience was connected to another copy of the panel before, like the one on the SR Studios website, you can
bring its history with you:

1. On the old copy, open the experience and download a backup from its **Data** page. Do this before the old copy goes
   away.
2. Connect the experience to your copy (step 7).
3. On your copy, open the experience's **Data** page and import the backup.

That adds the infractions, notes, help tickets, logs and insights the old copy knows. The staff list and settings come from
your game, so they aren't imported. Imported logs are kept for 30 days. Infractions and notes from before the experience was
connected are only in a backup for players who were looked up, but your game keeps all of them itself: looking a player up
on your copy gets theirs. Backups only work for the experience they're from. They have names, chat messages and private notes in them, so
keep them safe.

## Changing the encryption key

If `srxencryptionkey` leaked, or you just want a new one, change it like this so the saved Open Cloud keys keep
working:

1. Generate a new key (see step 5).
2. Set `srxencryptionkeyprevious` to the current `srxencryptionkey`, set `srxencryptionkey` to the new key, and deploy.
3. When the panel starts, it encrypts the saved Open Cloud keys again with the new key. Once its log says
   `srxencryptionkeyprevious can be removed`, remove `srxencryptionkeyprevious` and deploy again.

New IP hashes use the new key straight away, so the rate-limit logs don't group incidents from before and after the
change together (incidents are deleted 90 days after they last happened).

If the old key leaked, anyone who also got into your database could decrypt the Open Cloud keys saved with it, so
replace those too: create new Open Cloud keys in the Creator Dashboard, save them in each experience's **Settings** on
the panel and delete the old ones. If your database might have been accessed, change its password as well (and update
`mongodb`/`azuredb`).

## Security notes

- Keep `srxencryptionkey` secret, and only change it as described in
  [Changing the encryption key](#changing-the-encryption-key). If it changes any other way, or is lost, the Open Cloud
  keys saved on the panel can't be read any more and have to be saved again.
- Never publish connection keys or Open Cloud keys, for example in a public repository or an uncopylocked place file:
  anyone with a connection key can act as your game servers. If a key leaks, replace it in the experience's
  **Settings** on the panel (and update the secret or `WebSettings`).
- Never commit your `.env` file or share your environment variables. The SR-Studios `.gitignore` already leaves `.env`
  out.
- Use an `https://` URL for `publicurl` (Render gives you one).
- Log-ins are kept in memory, so everyone is logged out when the panel restarts. Render's free instances also go to sleep
  after 15 minutes without requests and take up to a minute to wake up. Running game servers check in every minute,
  which keeps the panel awake while your game has servers.

## Updating

Sync your fork with the original repository (**Sync fork** on GitHub), and Render deploys the new version. The panel's
pages show the SR Studios header, footer and policies; edit the files in your fork's `website/` folder if you want your
own.
