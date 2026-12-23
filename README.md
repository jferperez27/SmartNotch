<div align="center">

# SmartNotch

### The notch, put to work.

SmartNotch turns the black cutout at the top of your MacBook into a calm, live space for<br>
your music, your meetings, your Mac and your AI agents.

[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black?logo=apple)](#install)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange?logo=swift&logoColor=white)](#development)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

**[Download](https://github.com/jferperez27/SmartNotch/releases/latest)** ·
[Website](https://jferperez27.github.io/SmartNotch/) ·
[Features](#features) · [Install](#install) · [Privacy](#privacy-and-permissions) · [Troubleshooting](#troubleshooting)

<img src="docs/images/hero.gif" alt="The notch opens from a slim strip into widgets, then a turntable, a calendar and a list of AI agents, and closes again" width="900">

</div>

- **Out of the way.** It rests as a slim strip that blends into the hardware. Point at it to peek, click to open.
- **On your Mac.** No account, no analytics, no server of ours. Features that need a permission are off until you turn them on.
- **Light.** Native Swift with no third-party dependencies, and nothing runs for a feature you've switched off.
- **Free and open source**, under the MIT license.

## Features

### A record player for whatever's playing

Spotify, Apple Music, a browser tab: anything that reports to macOS's Now Playing goes on the turntable.
The tonearm is the progress bar, so drag the needle to seek and click the record to pause. Click the lyrics
and they fill the notch, in time with the song.

<p align="center">
  <img src="docs/images/lyrics.gif" alt="A spinning record with synced lyrics beside it, which then expand to fill the notch line by line" width="820">
</p>

With the notch closed, the current line can sit just underneath it.

<p align="center">
  <img src="docs/images/lyrics-strip.png" alt="The closed notch with album art and a visualizer, and the current lyric in a small tab below" width="680">
</p>

### Know when your AI agents need you

See what Claude Code, Codex, Gemini, Cursor or any long-running script is doing: the current step, real
progress, and how long it's been at it. When one finishes or has a question, the notch tells you, and one
click takes you to the right app to answer.

<p align="center">
  <img src="docs/images/agents.gif" alt="The Agents page: five agents in a list, one working through its steps, another asking to run a test suite" width="820">
</p>

Claude Code connects with one click. Everything else can report with [one command](#show-your-ai-agents).

### Your day at a glance

When you're free until, what's next, and a Join button for Zoom, Meet, Teams and Webex. The notch peeks a few
minutes before a meeting starts.

<p align="center">
  <img src="docs/images/calendar.png" alt="The Calendar page: Free until 11:30 AM, a strip of the week, an hour-by-hour tape of today and a Join button" width="820">
</p>

The timer knows your calendar too: a focus plan fits as many rounds as it can before your next meeting.

<p align="center">
  <img src="docs/images/timer.png" alt="The Timer page: focus until 10:23 AM, with two more rounds laid out before a design review" width="820">
</p>

### A good morning, and a quiet welcome back

The first time you unlock your Mac each day, a sun rises beside the camera. Point at it for your day on an arc:
events, weather, and what came in overnight. Step away for a while and it catches you up when you return.

<p align="center">
  <img src="docs/images/greeting.gif" alt="A sun beside the notch says good morning, then opens into a sleepy sun that wakes up and settles on an arc of the day's events" width="820">
</p>

### Your Mac, in plain words

Stats opens with a sentence, not a wall of graphs: how your Mac is doing, what's working hardest, and how long
the battery will last. Click CPU, GPU, memory, power, network, storage, battery or heat for its last ten
minutes. If memory runs short, it names the app responsible and offers to quit it.

<p align="center">
  <img src="docs/images/stats.png" alt="The Stats page: Running comfortably, with a ten-minute CPU chart, a list of metrics and the busiest apps" width="820">
</p>

### Messages and mail, without switching apps

Read and answer iMessages, and clear your Gmail inbox: archive, star, mark as read or reply. Both are off until
you connect them.

<p align="center">
  <img src="docs/images/messages.png" alt="The Messages page: two conversations, an unread badge and a reply field" width="820">
</p>
<p align="center">
  <img src="docs/images/mail.png" alt="The Gmail page: an unread inbox and the open message, with Archive, Read and Reply" width="820">
</p>

### Little things, right when they happen

Charging, headphones, volume, brightness, new messages, low battery, Wi-Fi and VPN changes, an agent finishing:
each shows for a moment, then gets out of the way. Every one has its own switch.

<p align="center">
  <img src="docs/images/activities.gif" alt="Alerts in the notch, one after another: charging, AirPods, volume, a message, an agent finishing and a low battery" width="760">
</p>

### Weather that speaks up when it matters

In the US, official warnings from the National Weather Service open the notch and say what to do first. You'll
also hear when rain is about to start.

<p align="center">
  <img src="docs/images/weather.png" alt="A test tornado warning with a red glow around the notch: Take cover now, lowest floor, interior room, away from windows" width="820">
</p>

> SmartNotch can be late or miss an alert. It does not replace Wireless Emergency Alerts, NOAA Weather Radio,
> local sirens or official sources.

### Arrange it your way

Press and hold any widget and they all start to jiggle, just like on your phone. Drag them around, resize them,
add pages, or pick new ones from the gallery.

<p align="center">
  <img src="docs/images/customize.gif" alt="Edit mode: jiggling widgets, with the CPU widget being dragged to a new place" width="820">
</p>
<p align="center">
  <img src="docs/images/gallery.png" alt="The widget gallery open over the notch's pages, with live previews of each widget" width="820">
</p>

The strip beside the notch is yours as well. Turn on **ambient mode** to keep it open, and let one side rotate
through what you care about: CPU, memory, your next event, your agents.

<p align="center">
  <img src="docs/images/ambient.gif" alt="The strip beside the notch with the current song on the left, and CPU, memory and the next event taking turns on the right" width="760">
</p>

### And also

- **File shelf.** Drop files on the notch, drag them out into any app, or AirDrop them.
- **Mirror.** Check your camera before a call.
- **Market ticker.** Any symbol you like.
- **Lock.** Keep the notch open on one display, or all of them.
- **Every display.** Screens without a notch get a pill instead, and you can turn it off for each one.
- **Hides when it should.** In fullscreen apps, or while you share your screen, if you want.

<table>
<tr>
<td width="50%"><img src="docs/images/shelf.png" alt="The file shelf holding an image, two PDFs and a note"></td>
<td width="50%"><img src="docs/images/home.png" alt="The Home page: music, CPU, memory, network, GPU and a clock"></td>
</tr>
<tr>
<td width="50%"><img src="docs/images/welcome.png" alt="The introduction, below the open notch: Each icon is a page. Click the music note."></td>
<td width="50%"><img src="docs/images/settings.png" alt="Settings, with a live preview of the notch and widgets to place on either side"></td>
</tr>
</table>

## Install

SmartNotch needs macOS 14 Sonoma or newer. It's a universal app: Apple Silicon is the main
target, and Intel builds but is untested.

### Install with one line

Open Terminal, paste this and press Return:

```sh
curl -fsSL https://jferperez27.github.io/SmartNotch/install.sh | zsh
```

It downloads the latest release, checks it against its SHA-256 checksum, puts SmartNotch in your
Applications folder and opens it. Look at your notch, and for the capsule icon in the menu bar. There's
nothing to unblock afterwards, it never asks for your password, and your settings are kept if you already
have SmartNotch. You can [read the script](https://jferperez27.github.io/SmartNotch/install.sh) first.

### Download it yourself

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

### Updates

SmartNotch tells you when there's a new version. Click **Update** and it downloads the new version,
swaps it in and reopens, with no Terminal step. It only installs updates signed by the developer.
You can also check yourself from the capsule icon in the menu bar. Versions up to 0.3.0 can't do
this, so install 0.4.0 or newer once with either method above.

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

The first time it opens, SmartNotch shows you around in about a minute, in the notch itself. You can
skip it, and replay it later from Settings → General.

To start SmartNotch when you log in, turn that on at the end of the introduction or in
Settings → General.

## Connect your things

Everything here is optional. Open a section when you need it.

<a name="show-your-ai-agents"></a>
<details>
<summary><b>AI agents</b>: Claude Code in one click, anything else in one command</summary>
<br>

Open the Agents page and click **Connect Claude Code**, or do it from Terminal. If you built from source:

```sh
smartnotch agent install-hooks
```

If you installed the released app:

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

Add `--provider codex`, `gemini` or `cursor` to show that agent's mark. SmartNotch isn't made by or
affiliated with any of these companies.

</details>

<details>
<summary><b>Gmail</b>: about three minutes, once</summary>
<br>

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

</details>

<details>
<summary><b>Messages</b>: one macOS permission</summary>
<br>

Turn on Messages in Settings → Messages & Mail and add SmartNotch under System Settings → Privacy
& Security → **Full Disk Access**. SmartNotch only ever reads the Messages database; it never
writes to it. Replies are sent through the Messages app, so macOS asks once for permission to
control it. Contacts access is optional and only used to show names instead of numbers.

</details>

## Using it

| Do this | To |
|---|---|
| **Point** at the notch | Peek |
| **Click** it, or keep pointing | Open it |
| Click an icon in the **bar below** | Switch pages |
| Click the **lock** in that bar | Keep it open while you work |
| **Press and hold** a widget | Rearrange, resize, add or remove widgets |
| Click the **capsule** in the menu bar | Open Settings, replay the introduction, or quit |

## Privacy and permissions

SmartNotch runs entirely on your Mac and has no accounts, analytics or telemetry. It makes
network requests only for these features:

- **Lyrics**: sends the playing song's title, artist, album and length to
  [lrclib.net](https://lrclib.net) to look up its lyrics. On by default; turn it off in
  Settings → Music & Lyrics.
- **Gmail**: talks only to Google's own sign-in and Gmail APIs, using your own OAuth client.
- **Weather** (off by default): sends your location, rounded to about 1 km, to
  [Open-Meteo](https://open-meteo.com) for the forecast and, in the US, to the National Weather Service for
  alerts and NOAA for radar. A typed place is looked up once with Apple.
- **Market ticker**: fetches quotes for your symbol from a public quote feed.
- **Updates**: the downloaded app asks GitHub for the latest version when it opens and once a day.
  Nothing about you or your Mac is included, and nothing is installed until you click *Update*. Turn
  it off in Settings → General. Copies built from source never check.
- **Public IP**: only when you click *Show* in the network stats.

macOS asks for a permission only when you enable a feature that needs it:

| Permission | Used for |
|---|---|
| Automation (Spotify, Music) | Fallback playback control if macOS's Now Playing isn't available |
| Calendars | Next event and meeting links |
| Location | Weather where you are (or type a city instead) |
| Reminders | Reminders due today in the morning greeting |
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

Installed the released app? Quit it from the menu bar icon and drag **SmartNotch.app** from Applications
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
  SmartNotch hides the lyrics for songs it can't find.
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
