<img src="assets/icon.svg" width="80" alt="headroom icon">

# headroom

A simple menu bar app for your Claude, Codex, and Antigravity usage limits.

<img src="docs/menu.png" width="270" alt="The headroom menu">

The menu bar shows a row per account you're signed in to, two to a column,
each bar split in two: how much of the current session window is used on
top, and below it the weekly limit, or a model's own weekly such as
Claude's Fable weekly, dotted, when it is ahead of the general one. Without
a session, the weekly goes on top and the model's weekly below, undotted.
Settings, which has a tab per provider with a card per account, lets you
show a single window per account instead, such as the session, Claude's
weekly, or a model-scoped weekly limit, or hide the account from the menu
bar, and every window is still listed in the menu.
Rows turn orange at 75% and red at 90%.
"Show numbers in menu bar" drops the percentages and leaves just the bars,
for a narrower icon.

Click for every limit, when each resets, and a pace tick on each bar: the
tick is how far through the window the clock is, so a fill past the tick
means you are burning faster than the window refills. "Show pace marker" in
Settings hides the ticks if you would rather not see them.

"Show remaining instead of used" counts down instead: the menu bar, the
menu, and the iPhone widgets show how much of each limit is left, and the
tick how much of the window is left, so a fill short of it means you are
burning faster than the window refills. Rows then turn orange at 25% left
and red at 10%. The `headroom` command always reports usage.

It does one thing and is simple about it: no dependencies and a short
Settings window. It borrows the sessions Claude Code, Codex, and the
Antigravity CLI already have, shows you the numbers, and otherwise stays
out of the way. Being a single small native binary is a side effect of
that.

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/dittofleet/headroom/HEAD/install.sh | sh
```

Releases are universal, signed with a Developer ID, and notarized.

This puts `Headroom.app` in `/Applications`, opens it, and turns on
**Start at login**, which you can switch off and on in Settings.

If you download `Headroom.zip` from a release instead, drag the app to
`/Applications`, open it, and turn on Start at login in Settings yourself.
To build from a checkout, run `make install` inside it (needs the Xcode
command line tools).

To uninstall, quit Headroom and move it to the Trash. Nothing is installed
outside the app, and its login item goes with it. If you installed the
command line tool, uninstall it in Settings first.

On Linux, the same command installs just the [`headroom`
command](#on-linux) into `~/.local/bin`, the way every dittofleet CLI is
installed.

On Windows (PowerShell):

```powershell
irm https://raw.githubusercontent.com/dittofleet/headroom/HEAD/install.ps1 | iex
```

This installs `Headroom.exe` and its bundled Swift runtime DLLs into
`%LOCALAPPDATA%\Programs\Headroom`, adds a Start Menu shortcut and an
Installed Apps uninstall entry, turns on **Start at login**, and starts
Headroom in the system tray. To build from a checkout (needs Visual Studio
C++ build tools and the Swift for Windows toolchain), run
`scripts\build-windows.ps1` and install with `.\install.ps1 dist\Headroom`.

## Updates

headroom keeps itself current. A few times a day it asks GitHub for the
latest release, and when there is a newer one it downloads and installs it
in the background. It never restarts on its own: a dot appears on the icon
and the menu offers "Restart to Update", and the new version also simply
takes over the next time the app starts. "Check for Updates" in
Settings looks right away. From a shell, `headroom update` installs the latest
release and restarts Headroom onto it.

On macOS, because this app reads auth tokens, an update must be signed by the
same Developer ID team as the copy already running, be notarized by Apple,
carry headroom's bundle id, and be exactly the newer version that was asked
for, so a tampered, downgraded, or swapped download is refused and the
installed copy stays as it was. Windows builds are not code-signed yet and
currently verify HTTPS delivery from GitHub Releases plus the expected release
version.

A copy built from a checkout does not update itself: pull and rebuild with
`make install` (macOS) or `scripts\build-windows.ps1` (Windows).

To turn the background checks off (the button in Settings keeps working):

```sh
# macOS
defaults write io.github.dittofleet.headroom autoUpdate -bool false
```

On Windows, set `"autoUpdate": false` in `%LOCALAPPDATA%\headroom\preferences.json`.

## For agents

`headroom` prints one provider's numbers from the menu, for coding agents
and scripts:

```sh
headroom claude          # as text
headroom codex --json    # percent used and reset time per limit
headroom antigravity
```

It asks for one provider at a time so an agent only sees the limits it runs
under: the CLI's credentials.

On macOS it only reads what the app last saved and never fetches, so any
number of agents can call it without touching the endpoint's small quota (that
also means the numbers are only fresh while Headroom is running). On Windows
it reads what the app last saved while Headroom is running, and falls back to
fetching on the 5-minute schedule under a lock when the tray app is closed.

To get it, install it in Settings under "Command line tool". That links
`headroom` into `~/.local/bin` to the binary inside the app, so it updates
with the app. Headroom only ever touches a link it made, and if the app
moves it repoints that link the next time it starts.

### On Linux

There is no app on Linux, so `headroom` is the whole of it, for agents on
headless boxes. It works the same, except that it fetches the numbers
itself when the saved ones are due, on the app's schedule: at most every 5
minutes, never inside a server cooldown, and once for all the agents that
ask at the same moment, while the rest wait for what it saves. A box where
nobody asks makes no requests.

It only reads the credentials Claude Code and Codex keep on the box,
`~/.claude/.credentials.json` and `~/.codex/auth.json`, and never renews
them, like Passive mode. Antigravity's numbers come from running `agy`, as
on a Mac. There are no logins of its own.

It keeps itself current like every dittofleet CLI: once a day, after a
command run in a terminal, it installs a newer release if there is one.
Agents and scripts never wait on that check. `headroom update` updates
right away, `headroom --version` says which release this is, and
`headroom uninstall` removes it along with its saved numbers. To turn the
daily check off, set `HEADROOM_NO_UPDATE_CHECK=1`.

### Skill

[`skills/headroom`](skills/headroom/SKILL.md) is an agent skill that tells
agents how to check. Copy it into
`~/.claude/skills/` for Claude Code or `~/.agents/skills/` for Codex:

```sh
mkdir -p ~/.claude/skills/headroom
curl -fsSL https://raw.githubusercontent.com/dittofleet/headroom/HEAD/skills/headroom/SKILL.md \
  -o ~/.claude/skills/headroom/SKILL.md
```

## Where the numbers come from

Unless you give it a login of its own (below), headroom borrows the
credentials your CLIs already have:

- **Claude**: the OAuth token Claude Code keeps in the keychain (or
  `~/.claude/.credentials.json`), against the endpoint behind `/usage`.
  The plan name comes from your account profile, asked for about once an
  hour, since the one stored with the token can predate an upgrade.
- **Codex**: the token the Codex CLI keeps in `~/.codex/auth.json`, against
  the endpoint behind `/status`.
- **Antigravity**: the Antigravity CLI itself, `agy -p /usage --output-format
  json` from `~/.local/bin`, which answers without a model turn or any
  quota spent, and renews its own login when it has to. There is no plan
  name, since the CLI doesn't print one. Its models share
  limits in groups, one for Gemini and one for Claude and GPT, each with a
  session and a weekly limit. The menu bar leads with Gemini's, its
  session over its weekly.

Tokens are only sent to the provider they belong to.

Claude Code's token lasts a few hours and is normally renewed by Claude
Code itself. By default headroom only reads it, so while it is expired the
numbers wait for Claude Code to refresh it.

On a Mac where Claude Code rarely runs, the token would sit expired, so
you can turn off **Passive mode** for that login in Settings. Headroom then renews it the
same way Claude Code does: the refresh token goes to the same endpoint,
and the new tokens are stored back in the keychain item (or
`~/.claude/.credentials.json`) in the same shape, so Claude Code simply
picks them up. It takes Claude Code's own refresh lock
(`~/.claude/.oauth_refresh.lock`) while doing so, and leaves a live token
alone unless the server rejects it, so the two do not rotate the refresh
token out from under each other. When the refresh token itself has been
revoked, the menu says to sign in again with `claude login`.

Codex's token is only ever read. When it expires the menu says so, and the
numbers come back the next time you use Codex.

The keychain is read and written through `/usr/bin/security`, which Claude
Code's keychain item already trusts, so there is no password prompt.

Turn off a provider you don't use at the top of its tab in Settings, and
headroom neither shows nor fetches it.

To leave a CLI's credentials alone, or to see more than one account, click
Log In beside "Add a managed login" in that provider's tab in Settings. Your browser opens to log headroom
in on its own, like the iPhone app, as whoever the browser is logged in
as, so for another account, switch to it in the browser. Those tokens go in your login keychain and headroom
refreshes them itself. Each login gets its own row in the menu bar and
section in the menu, after the CLI's credentials, and once a provider has
more than one account they are numbered in that order, Claude 1 and Claude
2. Click an account's heading in the menu to see who it is logged in as,
and the arrow at its end to open the provider's usage page.
Switch off `~/.claude` or `~/.codex` under Data Directories to leave the
CLI's credentials out and alone entirely.

If you run Claude Code with more than one `CLAUDE_CONFIG_DIR`, or Codex
with more than one `CODEX_HOME`, headroom shows each of their logins too.
It finds the directories in your home folder by itself, any with "claude"
or "codex" in the name such as `~/.claude-work`, once the CLI has logged in
there. Add one kept elsewhere under Data Directories in Settings, and
remove one there to leave it out. Headroom reads a Claude Code login from
the keychain item Claude Code names after the directory, or from its
`.credentials.json`, and treats it like `~/.claude`'s, with a Passive mode
of its own. A Codex login comes from the directory's `auth.json` and is
only ever read, like `~/.codex`'s. A directory logged in to an account
already shown, such as the same one as `~/.claude`, joins that account in
Settings instead of getting a row of its own in the menu.

## Staying out of trouble

Claude's and Codex's endpoints are unofficial, and Claude's usage one has a
very small request quota. So headroom:

- refreshes every 5 minutes, plus when you open the menu (at most once per
  30 seconds), after wake, and when a window rolls over;
- obeys `retry-after` exactly, even for manual refreshes;
- keeps showing the last good numbers when a refresh fails, dimmed once they
  are over 20 minutes old, with the reason in the menu;
- knows a window that has passed its reset time is at 0% without asking;
- saves its state, so a restart shows numbers instantly and does not forget
  a cooldown;
- refuses to run twice.

## iPhone widgets

`iOS/` holds an iPhone app whose only job is to feed widgets: Usage for
the home screen (small, medium, large) and the lock screen (a Stacked bar
per account, or one inline line), and Gauge, a lock screen ring for one
limit of one account you pick. It holds up to four accounts in all, such
as a personal and a work account of each provider, and numbers them when
a provider has more than one: Claude 1 and Claude 2, C1 and C2 on the
lock screen. It isn't published, so you build it onto your own phone
with Xcode:

1. Put your team in `iOS/Config/Local.xcconfig`, which git ignores:
   `DEVELOPMENT_TEAM = <your team id>`.
2. Open `iOS/Headroom.xcodeproj`, pick your phone, and run the Headroom
   scheme. With someone else's team, change the bundle ids in
   `iOS/Config/*.xcconfig` and the app group in `Base.xcconfig` to ones
   you own.

A phone has no Claude Code or Codex to borrow from, so the app signs in
itself, the way `claude login` and `codex login` do: the provider's own
page opens in a sheet and redirects back to a listener on the phone's
localhost. Adding a second account of a provider opens the page without
Safari's sign-in, so you can pick another account there. That is a session of its own, so the Mac's is never touched.
The tokens stay in the phone's keychain, shared only with the widgets.
Renewals take a lock, so the app and the widgets never rotate a refresh
token out from under each other.

The widgets refresh as often as iOS lets them, which is about every 15 to
30 minutes, and the same rules as on the Mac apply. Between fetches the
pace ticks keep moving and windows that reset start over on their own.
Opening the app fetches right away.

To try it in a simulator without signing in, install a debug build there
and run `swift iOS/scripts/sim-borrow-tokens.swift`. It lends the app this
Mac's Claude Code and Codex access tokens, but never their refresh tokens,
so the simulator can't renew and rotate the Mac's sessions. Once a token
expires, the simulator shows that provider as signed out. Run it again
then.

## Diagnostics

```sh
/Applications/Headroom.app/Contents/MacOS/Headroom --print               # fetch once, print as text
/Applications/Headroom.app/Contents/MacOS/Headroom --render out.png      # draw the menu from cached state (--dark)
```

## Code layout

| Path | What it is | Used by |
| --- | --- | --- |
| `Sources/HeadroomCore` | The providers' endpoints and responses, the engine that decides when to fetch and keeps the numbers, formatting, finding our own releases. No platform code. | everything |
| `Sources/HeadroomBorrow` | Borrowing Claude Code's, the Codex CLI's, and the Antigravity CLI's sessions. Builds on Mac, Linux, and Windows. | Mac app, Windows app, CLI |
| `Sources/HeadroomMac` | Updating the Mac app, the `headroom` link. | Mac app, Mac CLI |
| `Sources/HeadroomWin` | Updating the Windows app, the `headroom` shims. | Windows app, Windows CLI |
| `Sources/HeadroomAccounts` | Sessions of our own: sign-in, keychain/DPAPI storage, renewal. | iPhone app, Mac app, Windows app |
| `Sources/HeadroomDesktop` | Shared desktop preferences, multi-account merging, provider marks, and status icon spec. | Mac app, Windows app |
| `Sources/Headroom` | The macOS menu bar app. | |
| `Sources/HeadroomWindows` | The Windows system tray app. | |
| `Sources/headroom-cli` | The `headroom` command. | |
| `iOS/` | The iPhone app and its widgets, an Xcode project on top of the package. | |
| `skills/headroom` | The agent skill. | |

Each library has its own test target in `Tests/`, so `swift test` covers
all four, and on Linux the two that build there. A new platform would need
only `HeadroomCore`, plus `HeadroomBorrow` if it has a CLI to borrow a
session from, or `HeadroomAccounts` if it has none, or should not touch
the CLI's.
