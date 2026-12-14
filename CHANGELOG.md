# Changelog

All notable changes to Sticco are listed here, newest first.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org).

## [Unreleased]

## [0.3.0] - 2026-12-14

### Added
- **Sort the dashboard** by date edited, date created or title, from the button next to the search field or
  View → Sort By. The board follows the same order, and a card stays put while you tick its boxes.
- **Select several notes** in the dashboard list with ⌘-click, ⇧-click, ⇧↑ ⇧↓ or ⌘A, then open them as stickies,
  close them, change their stage or color, or delete them together. Undo brings them all back.
- **Fold a sticky** down to its title: double-click the empty strip at the top, choose ⋯ → Collapse, or press ⌥⌘C.
- **Opacity**: let your desktop show through a sticky (⋯ → Opacity).
- A **Note** menu for the sticky in front: Keep on Top (⌥⌘F), Collapse (⌥⌘C), Opacity, Color (⌘1–⌘6), Stage and
  Delete Note (⌥⌘⌫).
- Web and email addresses in a note are links.
- **Import from Stickies** (File menu): your macOS Stickies notes are added to Sticco as new notes. Stickies keeps its
  own copies.
- **Choose the new note shortcut** in Settings → General, or turn it off.

### Changed
- On first launch, Sticco starts in your Mac's language (English, Korean or Japanese). If you already use Sticco,
  your language doesn't change.
- When you're using another app, clicking a sticky only brings it forward, so a stray click doesn't tick a box.
- Light/Dark moved from Settings → General to Settings → Appearance.

## [0.2.0] - 2026-12-13

> 0.1.2 was never released as a download, so this version also brings its changes: your notes file is protected if it
> can't be read, Sticco tells you when a new version is out, new notes start in the subtitle, and a Dock click brings
> your notes to the front.

### Added
- **Update from inside Sticco**: when a new version is out, click the notice or choose Sticco → Check for Updates… to see
  what's new and install it from inside Sticco. Sticco checks the download's signature first. Sticco still only asks
  GitHub whether there is a new version (when it starts and once a day while it runs), and nothing is downloaded until
  you choose to update.
- **Install with Homebrew**: `brew tap tail-s/sticco https://github.com/tail-s/sticco`, then
  `brew install --cask tail-s/sticco/sticco` (see the README).
- Use the dashboard from the keyboard: ↑ ↓ move through the list, Return opens the note as a sticky, Delete deletes it,
  and Esc clears the search. ⌘F (File → Search Notes) opens the dashboard's search from any Sticco window.
- **Recently Deleted**: a deleted note is kept for 30 days and can be restored from the dashboard. Right after deleting,
  an Undo button puts it back. Deleting therefore no longer asks first; deleting for good still does.
- **Automatic backups**: Sticco keeps a copy of your notes for each of the last 14 days you used it. Settings → General
  shows the last backup, opens the folder, and can restore from a backup (your current notes are set aside first).
- **Export as Markdown** (File menu): one `.md` file per note, with checklists as task lists.
- If the notes file can't be saved, Sticco says so and keeps trying.
- **Lists continue by themselves**: press Return on a `[ ]` or `- ` line and the next item is started for you;
  Return on an empty item ends the list.
- **Text size**: View → Bigger Text / Smaller Text (⌘+ / ⌘−), or Settings → Appearance → Text size.
- **Show stickies on all desktops** (Settings → General), so they stay with you when you switch desktops.
- Alarms have two buttons: **Remind Me in 10 Minutes** and **Mark as Done** (moves the note to the done stage).
- Removing a stage that still has notes asks first.
- An alarm whose time has passed is shown crossed out, on the sticky and in the dashboard.
- Where you set an alarm, Sticco tells you when notifications are turned off for it and offers a button to System Settings.
- Stickies have names in the Window menu, Mission Control and VoiceOver, and icon-only buttons are labelled for VoiceOver.
- On GitHub: forms for bug reports and ideas, and a [guide for contributors](CONTRIBUTING.md).

### Changed
- Click anywhere in a note's body to start typing, not only on a line of text.
- Text no longer shifts when you start editing a note: the editor keeps the note's line spacing.
- The pin, ⋯ and close buttons are easier to hit and react to the pointer; a pinned note shows a highlighted pin.
- The alarm switch sits next to the bell it belongs to.
- Board: columns share the window's width, so every stage is visible; the column you drag over lights up; empty columns
  show a drop slot; cards stay put when you tick a checkbox.
- Dashboard: Settings stay pinned at the bottom of the sidebar; an empty list shows one message with a New Note button,
  and a search without hits says so; click the note body in the inspector to edit it; color chips are easier to tell apart.
- Settings follow the theme's colors. The Stages editor is redesigned, the Glass thumbnail looks like glass, and the
  theme and font grids no longer leave a lone tile.
- Dates and times follow your Mac's region and 12/24-hour setting in every app language.
- Paper theme: Peach is a peach tone (it was a second yellow).
- In a delete confirmation, Return no longer triggers the delete; Esc cancels.

### Fixed
- Switching on an alarm whose time had passed armed nothing. It now moves to the next full hour and shows the time picker.
  New alarms also start at the next full hour instead of up to two hours away.
- Changing a repeating alarm to "Never" could leave it on a day that had passed.
- A long subtitle or stage name could run past the edge of a note.
- Checkmarks were invisible on some colors (Pop's Graphite), and the DONE stamp was hard to read in Paper's dark mode.
- Checkboxes sit on the text line in every font (they floated above Paper's handwriting).
- With a mouse connected, a scroll bar track cut through long notes.
- Board cards broke titles in the middle of a word and cut off the alarm time.
- After deleting a note the inspector said there were no notes while the list still had some.
- A stage renamed to nothing showed up blank.
- Undo while editing a note changed the text on screen but not the saved note.
- Stickies could be resized smaller than their minimum size; it now also grows with bigger text.

## [0.1.2] - 2026-11-26

### Added
- Sticco tells you when a new version is out (it checks GitHub once a day; turn it off in Settings → General).

### Fixed
- Your notes are never replaced by an empty list. If the notes file can't be read, Sticco leaves it untouched,
  saves a copy next to it, stops saving and tells you.
- A notes file saved by a newer Sticco opens without saving changes, so nothing the newer version wrote is lost.
- Opening a second copy of Sticco (for example one still inside the DMG) hands over to the copy already running
  instead of both writing the same file.
- A new note puts the cursor in its subtitle, and Return moves on to the body.
- "Show All Stickies" brings back only the notes "Hide All" put away, not every note you ever closed.
- Notes closed without any content are removed instead of piling up in the dashboard.
- A note saved on a display that's no longer connected opens on screen.
- "Quit Sticco" in the menu bar is translated.

### Changed
- Clicking Sticco in the Dock brings the notes on your desktop to the front. The dashboard opens from the Dock only
  when no note is on the desktop; ⌘0 and the menu bar icon still open it any time.

## [0.1.1] - 2026-11-04

### Added
- **Default** theme: clean, opaque and calm. It is now the theme new installs start with.
- Settings now live inside the dashboard: pick General, Appearance, Stages or About from the bottom of the sidebar.
  ⌘, and the menu bar's Settings open them there.
- New app icon.

### Changed
- **Glass** is now truly see-through: your desktop shows through the notes (Liquid Glass on macOS 26 and later).
- The dashboard has three columns: sidebar filters, a note list and an inspector where you can edit the selected
  note's title, stage, checklist, alarm, color and pin. Search, list/board view and New Note sit at the top.
- Settings are reorganized into grouped sections with live previews of themes and font styles.

### Fixed
- Notes couldn't be moved: drag a note by its top bar or any empty area.
- A note stayed in editing mode after clicking elsewhere. Editing now ends when you click another window or app,
  an empty part of the note, or press Esc.

## [0.1.0] - 2026-11-03

First release.

- Every note is its own window: float it on the desktop or pin it on top.
- Subtitle and stage on each note (Not started → In progress → Done, customizable).
- `[ ]` checkboxes, `- ` bullets and plain text in one note.
- Per-note alarms: once, daily, weekdays or weekly.
- Dashboard with board and list views, filters and search.
- Glass, Paper, Ink and Pop themes, custom themes via `theme.json`, and six font styles.
- English, 한국어 and 日本語.

[Unreleased]: https://github.com/tail-s/sticco/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/tail-s/sticco/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/tail-s/sticco/compare/v0.1.2...v0.2.0
[0.1.2]: https://github.com/tail-s/sticco/compare/v0.1.1...v0.1.2
[0.1.1]: https://github.com/tail-s/sticco/compare/v0.1.0...v0.1.1
[0.1.0]: https://github.com/tail-s/sticco/releases/tag/v0.1.0
