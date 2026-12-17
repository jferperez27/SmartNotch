<div align="center">

# SmartNotch

**Your MacBook's notch, turned into a quiet, live info surface.**

What's playing (and the words to it), how your Mac is doing, what your AI agents are up to, your
messages and inbox, and what's next, right where your eyes already are, without opening a window.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift)
![License: MIT](https://img.shields.io/badge/license-MIT-blue)

<img src="docs/images/hero.png" alt="SmartNotch expanded under the MacBook notch, showing Now Playing with album art and playback controls, with a floating tab bar underneath" width="820">

</div>

---

## Why SmartNotch

The notch sits in the middle of your screen all day doing nothing. SmartNotch makes it useful
while staying out of the way: it rests as a slim black strip that blends into the hardware
notch, peeks when you hover, and expands into a small panel when you click. Everything runs
locally, it's open source, and it costs well under 1% CPU.

<p align="center">
  <img src="docs/images/states.gif" alt="The notch morphing from idle, to a slim strip, to a hover peek, to the expanded panel" width="640">
</p>

## Features

### Now Playing, from any app

Album art, title, a scrubbable progress bar, and controls for Spotify, Apple Music, browsers, and
third-party players: anything that reports to macOS's Now Playing. When the song changes, the
notch briefly peeks with the new track, the app it's coming from, and a live visualizer.

<p align="center">
  <img src="docs/images/peek.png" alt="A hover peek showing the playing app's icon, NOW PLAYING label, a visualizer, and the track title and artist" width="680">
</p>

### Lyrics, in time with the song

Open the lyrics column in Now Playing and the words scroll along with the track. Turn on the
lyrics strip and the current line also sits in a small tab under the collapsed notch while music
plays, so you can follow along without opening anything. Lyrics come from
[LRCLIB](https://lrclib.net), a free, open lyrics database.

<p align="center">
  <img src="docs/images/lyrics.png" alt="Now Playing expanded with album art, controls and a synced lyrics column showing the current and next line" width="820">
</p>
<p align="center">
  <img src="docs/images/lyrics-strip.png" alt="The collapsed notch with album art and a visualizer, and the current lyric line in a small tab underneath" width="680">
</p>

### Always on, always changing

Turn on **ambient mode** and the notch stays open as a slim strip while you work. Album art and
the track sit on one side; the other side cycles through whatever you choose: memory, CPU,
your next meeting, a market ticker, or your running agents.

<p align="center">
  <img src="docs/images/ambient.gif" alt="The ambient strip with album art on the left and a rotating slot on the right cycling through agent progress, memory, a market price and CPU" width="760">
</p>

### Agent progress

See what Claude Code (or any long-running job) is doing without switching windows: the task,
the current step ("Editing ForecastView.swift"), real progress from its todo list ("3/7"), and how
long it's been running. When an agent finishes or needs your input, the notch tells you.

<p align="center">
  <img src="docs/images/agents.png" alt="The Agents tab listing three agents with progress rings, current steps, progress like 3/7 and 62%, and elapsed time" width="820">
</p>

### Messages and Gmail

Read and answer iMessages and texts without switching apps: conversations show up with contact
names and unread counts, and you can reply right from the notch. Connect Gmail to see your unread
inbox (Primary only, if you like), and archive, star, mark as read or reply in a click. When a
new message or email arrives, the notch shows who it's from, with a preview if you want one.

Both are off until you switch them on in Settings → Messages & Mail.

<p align="center">
  <img src="docs/images/messages.png" alt="The Messages tab listing conversations with avatars, an unread badge and the latest message, with a reply field underneath" width="820">
  <img src="docs/images/mail.png" alt="The Gmail tab with an unread inbox list on the left and the selected email on the right with Archive, Read and Reply buttons" width="820">
</p>
<p align="center">
  <img src="docs/images/alerts.png" alt="Alerts in the notch strip for a new iMessage and a new email, each showing the sender and a preview" width="620">
</p>

### System stats

CPU (with efficiency and performance cores), GPU, memory pressure, disk, network, battery health,
temperatures and fans, each with a sparkline. Tap a tile for details like top processes. Pin any
metric to the strip beside the notch.

<p align="center">
  <img src="docs/images/stats.png" alt="The Stats tab: a grid of tiles for CPU, GPU, memory, disk, network, battery, temperature and load, each with a value and sparkline" width="760">
</p>

### And more

| | |
|---|---|
| <img src="docs/images/shelf.png" alt="The file shelf holding four files with previews" width="400"> | <img src="docs/images/timer.png" alt="The timer tab with a progress ring counting down" width="400"> |
| **File shelf**: drag files onto the notch to hold them, drag them back out into any app, or AirDrop them. | **Timer & Pomodoro**: a countdown with a ring in the strip, focus/break cycles, and an alert when it's done. |

<p align="center">
  <img src="docs/images/activities.png" alt="Brief live activities in the notch strip: charging with battery percentage, AirPods connected with battery, volume level, and an agent finishing" width="620">
</p>

**Live activities** flash in the strip for a moment: charger connected, AirPods connected (with
battery), volume and brightness changes, Focus on/off, new messages and email, and agents finishing.

Also included: a **calendar** with one-click meeting joins for Zoom, Meet and Teams links, a
**market ticker** (gold futures by default, any symbol you like), a **Mirror** that uses the front
camera, an opt-in **audio-reactive visualizer**, and a **lock** that keeps the expanded view open
on one display or all of them.

## Make it yours

A first-launch setup walks you through picking a look, and everything can be changed later in
Settings, organized by task in a sidebar with search: what each side of the notch shows (drag and
drop), what the rotating slot cycles through and how fast, album-art size, lyrics, hover timing,
which tabs appear and in what order, and which displays show the notch (displays without a notch
get a pill instead). A live preview shows each change as you make it.

<p align="center">
  <img src="docs/images/welcome.png" alt="The setup window with a live preview of the notch and preset choices: Ambient, Monitor and Minimal" width="560">
  <img src="docs/images/settings.png" alt="The Settings window with a live notch preview and drag-and-drop widget slots" width="560">
</p>

## Install

SmartNotch needs macOS 14 Sonoma or newer. It's a universal app: Apple Silicon is the main
target, and Intel builds but is untested. There are two ways to install it.

### Download the app

1. Download **SmartNotch-x.y.z.zip** from the [latest release](https://github.com/jferperez27/SmartNotch/releases/latest)
   and unzip it.
2. Move **SmartNotch.app** into your **Applications** folder.
3. The app isn't notarized by Apple, so macOS blocks it the first time. Open Terminal and run:

   ```sh
   xattr -dr com.apple.quarantine /Applications/SmartNotch.app
   ```

4. Open SmartNotch. Look at your notch, and for the capsule icon in the menu bar.

System Settings → Privacy & Security → **Open Anyway** also gets the app past step 3, but the
command is better: it also clears SmartNotch's bundled Now Playing helper. Each release lists a
SHA-256 checksum if you want to verify the download.

### Build from source

Building on your own Mac needs Xcode 16 or newer. There's nothing to unblock afterwards, and you
also get the `smartnotch` command.

```sh
git clone https://github.com/jferperez27/SmartNotch.git
cd SmartNotch
./install.sh
```

The installer checks your setup, builds a Release copy, installs it in `/Applications`, adds the
`smartnotch` command, and launches the app.

```sh
smartnotch            # launch
smartnotch restart    # quit and relaunch
smartnotch update     # git pull, rebuild, relaunch
smartnotch quit
```

If `smartnotch` isn't found, add `~/.local/bin` to your `PATH` (the installer prints the line to
use). To also get a `run smartnotch` alias, install with `./install.sh --with-run-alias`.

To start SmartNotch when you log in, turn on **Launch at login** in the setup window or in
Settings → General.

### Show your Claude Code agents

If you built from source:

```sh
smartnotch agent install-hooks
```

If you downloaded the app:

```sh
/Applications/SmartNotch.app/Contents/MacOS/SmartNotch agent install-hooks
```

Then start a new Claude Code session. This adds SmartNotch's hooks to `~/.claude/settings.json`
(your existing settings and hooks are kept, and a backup is saved next to it). Each hook call
takes about 10 ms. Run the same command with `uninstall-hooks` to remove them.

Any other tool or script can report progress too (with a downloaded app, use the full path above
in place of `smartnotch`):

```sh
smartnotch agent update --id build --name Build --title "Release build" --progress 0.4 --detail "Compiling"
smartnotch agent done --id build
```

### Connect Gmail

SmartNotch doesn't ship any Google credentials and nothing goes through a server of ours: it talks
to Gmail directly with an OAuth client that you create, once, in about three minutes.

1. In the [Google Cloud Console](https://console.cloud.google.com/), create a project and enable
   the **Gmail API**.
2. Under **OAuth consent screen**, choose **External** and add your own address as a test user.
3. Under **Credentials**, create an **OAuth client ID** of type **Desktop app**.
4. In SmartNotch, open Settings → Messages & Mail, paste the client ID and secret, and click
   **Sign in with Google**.

While the Google app is in *Testing*, Google signs you out every 7 days. Publishing it (no review
is needed for your own use) keeps you signed in. The client secret and your sign-in are stored
in your keychain.

### Connect Messages

Turn on Messages in Settings → Messages & Mail and add SmartNotch under System Settings → Privacy
& Security → **Full Disk Access**. SmartNotch only ever reads the Messages database; it never
writes to it. Replies are sent through the Messages app, so macOS asks once for permission to
control it. Contacts access is optional and only used to show names instead of numbers.

## Using it

- **Hover** the notch to peek; **click** (or keep hovering) to expand.
- Switch tabs in the **floating bar** under the expanded notch.
- Click the **lock** in that bar to keep the panel open while you work.
- **Settings…**, the setup window, and **Quit** live in the menu bar capsule icon.

## Privacy and permissions

SmartNotch runs entirely on your Mac and has no accounts, analytics or telemetry. It makes
network requests only for features you turn on:

- **Lyrics**: sends the playing song's title, artist, album and length to
  [lrclib.net](https://lrclib.net) to look up its lyrics. On by default; turn it off in
  Settings → Music & Lyrics.
- **Gmail**: talks only to Google's own sign-in and Gmail APIs, using your own OAuth client.
- **Market ticker**: fetches quotes for your symbol from a public quote feed.
- **Update checker**: only if you set a feed URL in Settings.
- **Public IP**: only when you click *Show* in the network stats.

macOS asks for a permission only when you enable a feature that needs it:

| Permission | Used for |
|---|---|
| Automation (Spotify, Music) | Fallback playback control if macOS's Now Playing isn't available |
| Calendars | Next event and meeting links |
| Bluetooth | AirPods and headphones connecting |
| Focus | Showing Focus turning on and off |
| Camera | Mirror |
| Screen Recording | Audio-reactive visualizer and hiding the notch during screen sharing |
| Full Disk Access | Reading your Messages conversations (read-only) |
| Contacts | Showing names in Messages instead of phone numbers |
| Automation (Messages) | Sending replies through the Messages app |

Settings, the shelf and agent status are stored in `~/Library/Application Support/SmartNotch/`.
Your Google client secret and sign-in are kept in the macOS keychain.

## Uninstall

Downloaded the app? Quit it from the menu bar icon and drag **SmartNotch.app** from Applications
to the Trash. Your settings stay in `~/Library/Application Support/SmartNotch/` until you delete
that folder.

Built from source? From the repo folder:

```sh
./uninstall.sh            # removes the app and the smartnotch command; keeps your settings
./uninstall.sh --purge    # also deletes settings and the shelf
```

If you installed the Claude Code hooks, run `smartnotch agent uninstall-hooks` first.

## Troubleshooting

- **Nothing shows up when music plays.** Make sure the player reports to macOS (it appears in
  Control Center's Now Playing). SmartNotch restarts its Now Playing helper automatically if it
  stops, including after sleep.
- **Messages says Full Disk Access is off.** Add SmartNotch in System Settings → Privacy &
  Security → Full Disk Access (use the **+** button if it isn't listed). SmartNotch notices the
  change by itself; no restart needed.
- **No lyrics for a song.** LRCLIB doesn't have every track, especially new or very obscure ones.
  SmartNotch hides the lyrics column for songs it can't find.
- **The notch doesn't line up on an external display.** Displays without a hardware notch get a
  pill at the top center; you can turn it off per display in Settings → Displays.
- **Build fails.** Open Xcode once to accept the license and finish installing components, then
  run `sudo xcode-select -s /Applications/Xcode.app` and try `./install.sh` again. The full build
  log is in `.build.log`.

## Development

```sh
xcodebuild -scheme SmartNotch build    # Debug build
xcodebuild -scheme SmartNotch test     # unit tests
```

Open `SmartNotch.xcodeproj` in Xcode to work on it. The app is a SwiftUI + AppKit menu bar agent
with no third-party dependencies. The project uses folder-synced groups, so new Swift files under
`SmartNotch/` or `Tests/` are picked up automatically.

## Contributing

Issues and pull requests are welcome. Please include a test with behavior changes; most logic
(state machine, geometry, stats math, parsers, lyrics sync, agent mapping) is plain Swift that's easy to unit
test.

## Acknowledgments

Reading Now Playing on macOS 15.4 and later uses the technique from
[ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter): a small helper is
loaded into Apple's `/usr/bin/perl`, which is still allowed to read macOS's Now Playing data.
SmartNotch includes its own implementation of that helper.

## License

[MIT](LICENSE)
