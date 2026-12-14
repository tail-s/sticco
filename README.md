<p align="center">
  <img src="docs/screenshots/icon.png" width="128" alt="Sticco icon">
</p>

<h1 align="center">Sticco</h1>

<p align="center">
  <b>Little notes that stick around.</b><br>
  Free, open-source sticky notes for your Mac.
</p>

<p align="center">
  <a href="https://github.com/tail-s/sticco/releases/latest"><b>⬇︎ Download for macOS</b></a>
  &nbsp;·&nbsp; English &nbsp;·&nbsp; <a href="README.ko.md">한국어</a>
</p>

![Sticco notes in the Default, Paper, Ink and Pop themes](docs/screenshots/themes.png)

## Why Sticco

- **Notes live on your desktop.** Every note is its own little window. Leave it where you'll see it, or pin it above everything else.
- **Know where each task stands.** Each note shows a short subtitle and a stage: *Not started → In progress → Done*. Click the stage to move it along.
- **Checklists without menus.** Start a line with `[ ]` for a checkbox or `-` for a bullet, and press Return to start
  the next item. Everything else is plain text.
- **Never miss it.** Give any note an alarm — once, every day, on weekdays, or every week. Snooze it for 10 minutes
  or mark the note as done right from the notification.
- **Hard to lose.** Deleted notes wait 30 days in Recently Deleted, your notes are backed up every day, and you can
  export them all to Markdown.
- **See everything at once.** The dashboard shows all notes as a board or a list, with search, filters and sorting.
  Select several notes to open, recolor or delete them together.
- **Make it yours.** Five looks — Default, Glass, Paper, Ink and Pop — six font styles, light and dark mode. Fold a
  note down to its title, or let your desktop show through it.
- **Speaks your language.** English, 한국어 and 日本語. Sticco starts in your Mac's language, and you can switch any time.
- **Coming from Stickies?** Bring your notes along with **File → Import from Stickies…**.
- **Stays up to date.** When a new version is out, Sticco tells you and installs it from inside the app.
- **Private by design.** No account, no cloud, no tracking. Your notes stay on your Mac. The only thing Sticco
  asks the internet is whether a newer version is out (when it starts and once a day, from GitHub; you can turn it
  off), and when you choose to update, it downloads the new version from GitHub.

<p align="center">
  <img src="docs/screenshots/dashboard.png" width="49%" alt="The dashboard showing every note on a board, by stage">
  <img src="docs/screenshots/dashboard-dark.png" width="49%" alt="The dashboard as a list with a note's details, in dark mode">
</p>
<p align="center"><sub>The dashboard as a board, and as a list with the note's details in dark mode.</sub></p>

## What's new

**0.3.0** — sort the dashboard and work on several notes at once, fold a sticky down to its title or let your desktop
show through it, click links in your notes, use the Note menu's shortcuts for the sticky in front, choose your own new
note shortcut, and bring your notes over from macOS Stickies. Clicking a sticky while you're in another app no longer
ticks a box. See the [full changelog](CHANGELOG.md).

Using 0.2.0? Choose **Sticco → Check for Updates…**. Using 0.1? [Download the latest version](https://github.com/tail-s/sticco/releases/latest)
once; after that, new versions install from inside Sticco.

## Install

1. [Download the latest **Sticco.dmg**](https://github.com/tail-s/sticco/releases/latest).
2. Open it and drag **Sticco** into the **Applications** folder.
3. Open Sticco from Applications or Launchpad.

Or with [Homebrew](https://brew.sh) (the second line lets Homebrew load a cask from outside its own collection):

```bash
brew tap tail-s/sticco https://github.com/tail-s/sticco
brew trust --cask tail-s/sticco/sticco
brew install --cask tail-s/sticco/sticco
```

Needs macOS 14 Sonoma or later. Works on Apple silicon and Intel Macs. When a new version is out, Sticco tells you,
and **Sticco → Check for Updates…** installs it.

## Getting started

| To… | Do this |
|---|---|
| Create a note | Press **⌥⌘N** anywhere (change it in Settings → General), or click the menu bar icon → **New Note**. Type the subtitle, then press Return to write the note |
| Write a checklist | Start a line with `[ ]` — click the box to tick it (`[x]`). Press Return and the next item is started for you |
| Add bullets | Start a line with `- `. Return continues the list; Return on an empty item ends it |
| Edit text | Click anywhere in the note; press **Esc** or click elsewhere when you're done |
| Change the stage | Click the stage label, or right-click it to pick one |
| Set an alarm | Click the bell at the bottom of the note, choose a time and how often. When it rings you can snooze it for 10 minutes or mark the note as done |
| Make text bigger or smaller | **⌘+** / **⌘−**, or Settings → Appearance → Text size |
| Open a link | Click a web or email address in the note |
| Keep a note on top | Click the pin, or press **⌥⌘F** |
| Fold a note down to its title | Double-click the empty strip at the top of the note, or press **⌥⌘C**. Do it again to unfold |
| Let the desktop show through | **⋯** → Opacity |
| Change the color | Click **⋯** → Color, or press **⌘1**–**⌘6** |
| Put a note away | Click **×** — it stays in the dashboard, double-click it to bring it back |
| Delete a note | **⋯** → Delete Note, or press **⌥⌘⌫**. It waits in **Recently Deleted** in the dashboard for 30 days, in case you want it back |
| Bring your notes to the front | Click Sticco in the Dock |
| Open the dashboard | **⌘0** or the menu bar icon (the Dock opens it when no note is on the desktop) |
| Find a note | **⌘F** opens the dashboard with the cursor in the search field; **Esc** clears the search |
| Sort the dashboard | Click the sort button next to the search field, or **View → Sort By** |
| Work on several notes at once | In the list, **⌘**-click or **⇧**-click notes (or press **⌘A**), then open, recolor, move or delete them together |
| Use the dashboard list from the keyboard | **↑ ↓** to move (**⇧↑ ⇧↓** to select more), **Return** to open the selected notes as stickies, **Delete** to delete them |

The commands for the sticky in front are also in the **Note** menu in the menu bar. When you're using another app,
clicking a sticky only brings it forward, so a stray click doesn't tick a box.

When you turn on your first alarm, macOS asks whether Sticco may send notifications. Choose **Allow** so alarms can reach you.
You can change this later in **System Settings → Notifications → Sticco**.

## Make it yours

Open **Settings** with ⌘, or from the bottom of the dashboard sidebar:

- **General** — language, the new note shortcut, open at login, stickies on all desktops, alarm sound, backups.
- **Appearance** — light or dark mode, a theme, a font style and the text size.
- **Stages** — rename stages, change their order, or add your own (for example *Waiting*).

| Default | Glass | Paper | Ink | Pop |
|---|---|---|---|---|
| Clean and calm, like a built-in Mac app | See-through notes that let your desktop shine through | Real sticky-note paper, handwritten feel | Black-and-white, plain-text focused | Bright, bold and playful |

Want your own look? A theme is one small file — see [how to make a theme](docs/THEMES.md).

## Questions

**Where are my notes saved?**
In `~/Library/Application Support/Sticco/notes.json` on your Mac. Nothing is sent anywhere.
Sticco also keeps a backup for each of the last 14 days you used it, in the `Backups` folder next to that file.
To go back to one, use **Settings → General → Restore from Backup…**.

**I deleted a note by mistake.**
Open the dashboard and look in **Recently Deleted**: notes stay there for 30 days. Click **Restore**.

**Can I take my notes somewhere else?**
Yes. **File → Export as Markdown…** writes one Markdown file per note.

**Can I bring my notes over from Stickies?**
Yes. **File → Import from Stickies…** adds your Stickies notes to Sticco as new notes, and Stickies keeps its own
copies. The text comes over; colors and positions don't. If macOS asks whether Sticco may use another app's data,
choose **Allow**, or pick the Stickies folder yourself when Sticco asks.

**I closed a note. Is it gone?**
No. Closing only takes it off the desktop. Find it in the dashboard and double-click it.

**The alarm didn't make a sound.**
Check **System Settings → Notifications → Sticco**, and that **Settings → General → Alarm sound** is on.

**How do I update Sticco?**
When a new version is out, Sticco tells you. Click the notice or choose **Sticco → Check for Updates…**: Sticco shows
what's new, downloads the update, checks its signature and installs it. If you installed it with Homebrew,
`brew upgrade --cask sticco` works too.

**How do I uninstall Sticco?**
Quit Sticco, move it from Applications to the Trash (or run `brew uninstall --cask sticco` if you installed it with
Homebrew), and delete the folder `~/Library/Application Support/Sticco` if you also want to remove your notes.

**Something isn't working, or I have an idea.**
Please [open an issue](https://github.com/tail-s/sticco/issues) — feedback is very welcome.

## For developers

Sticco is written in Swift and SwiftUI. To build it yourself, contribute, or publish a release, see
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## License

Sticco is free software under the [MIT License](LICENSE). Bundled fonts use the SIL Open Font License 1.1.
