<div align="center">

**English** · [Français](README.fr.md)

<img src="docs/captures/logo.png" width="128" alt="Monitor Mac logo">

# Monitor Mac

**See what slows your Mac down, free up space, and remove apps cleanly,
without breaking anything.**

![macOS 13+](https://img.shields.io/badge/macOS-13%2B-0D1020?logo=apple&logoColor=white)
![Apple Silicon and Intel](https://img.shields.io/badge/Apple%20Silicon%20%2B%20Intel-universal-4351E0)
![Notarized by Apple](https://img.shields.io/badge/notarized-Apple-3DDC97?logo=apple&logoColor=white)
![Free](https://img.shields.io/badge/price-free-3DDC97)

[**⬇ Download Monitor Mac**](https://github.com/Jonathanlight/monitor_mac/releases/latest)

<img src="docs/captures/cartesSombres-surveillance.jpg" width="820" alt="Monitor Mac main screen">

</div>

> **Note:** the app itself is in French. This page explains everything in
> English, including what each screen shows.

---

## Contents

- [What is it?](#what-is-it)
- [What can it do?](#what-can-it-do)
- [Three looks to choose from](#three-looks-to-choose-from)
- [How to install](#how-to-install)
- [Permissions, and why](#permissions-and-why)
- [Is it safe?](#is-it-safe)
- [Questions](#questions)
- [For developers](#for-developers)

---

## What is it?

Monitor Mac is a free app for your Mac. It answers three everyday
questions:

1. **"Why is my Mac slow?"** It shows, in plain words, what is using your
   computer right now.
2. **"Why is my disk full?"** It finds what takes up space, and tells you
   what you can safely delete.
3. **"How do I fully remove an app?"** Dragging an app to the Trash leaves
   files behind. Monitor Mac finds those leftovers too.

You don't need to be technical to use it.

---

## What can it do?

The app has four tabs.

### 📊 Monitoring (« Surveillance »)

At the top, a simple status tells you how your Mac is doing:

| Status | Meaning |
|---|---|
| **NORMAL** | Everything is fine. |
| **ATTENTION** | Something is starting to work hard. |
| **TENDU** (tense) | Your Mac is under pressure; you may feel it slow down. |
| **CRITIQUE** (critical) | Your Mac is overloaded. |

The reason is always written next to it, in one sentence.

Below that, five gauges:

- **CPU**: how busy the processor (the "brain") is.
- **Load** (« Charge »): how many tasks are waiting their turn.
- **Memory** (« Mémoire »): how full the RAM (short-term memory) is.
- **Swap**: when memory is full, your Mac borrows space from the disk,
  which is much slower. A high number here explains a slow Mac.
- **Throttling** (« Bridage »): whether your Mac is slowing its own
  processor down, for example because of heat or a worn-out battery.

Then a list of running programs, with the heaviest first. A **Stop**
button (« Arrêter ») closes a program that misbehaves. Programs that macOS
needs are protected and can't be stopped by mistake.

There is also a **Free up memory** button (« Libérer la mémoire »). It asks
for your Mac password each time.

### 💽 Disk space (« Espace disque »)

Shows how full your disk is, then lists the places that quietly grow over
time, biggest first:

- **Caches**: copies of files that apps keep to go faster. They are
  recreated when needed, so they are usually safe to delete.
- **Logs** (« Journaux »): old activity records.
- **Trash** (« Corbeille ») and **Downloads** (« Téléchargements »).
- **Developer tools** (Docker, Xcode, npm and others), if you have them.

Every line has a label:

| Label | Meaning |
|---|---|
| **sûr** (safe) | Safe to clean. It will come back on its own if needed. |
| **à vérifier** (check first) | Read the explanation before cleaning. |
| **lecture seule** (view only) | The app only shows it to you; you decide in the Finder. |

Each line explains in one or two sentences what will be removed and what
happens afterwards. Nothing is cleaned until you click.

<img src="docs/captures/cartesSombres-espaceDisque.jpg" width="820" alt="Disk space tab">

### 🗂️ Explorer (« Explorateur »)

Scans your personal folder and shows the biggest folders first, while it
works. Click a folder to look inside. Found something big you don't need?
Select it and move it to the Trash.

<img src="docs/captures/cartesSombres-explorateur.jpg" width="820" alt="Explorer tab during a scan">

### 🧹 Apps (« Applications »)

Lists your apps, biggest first. Pick one, and Monitor Mac finds everything
it left on your Mac: settings, caches, support files, background helpers.

- Files that clearly belong to the app are ticked for you.
- Files that might be shared with something else are **not** ticked, and the
  app tells you why.
- When you confirm, the app is closed and **everything goes to the Trash**.
  Nothing is erased for good: you can still put things back from the
  Trash.
- At the end, a short summary says what was removed and what couldn't be.

<img src="docs/captures/cartesSombres-applications.jpg" width="820" alt="Apps tab">

---

## Three looks to choose from

Pick the style you like in the app's settings (press **⌘ ,**). Each one is
a full design, not just a different color.

<table>
<tr>
<td align="center" width="33%"><b>Dark cards</b><br><sub>« Cartes sombres » · the default</sub></td>
<td align="center" width="33%"><b>Clean light</b><br><sub>« Clair épuré » · light, dark or automatic</sub></td>
<td align="center" width="33%"><b>Neon console</b><br><sub>« Console néon » · retro terminal style</sub></td>
</tr>
<tr>
<td><img src="docs/captures/cartesSombres-surveillance.jpg" alt="Dark cards look"></td>
<td><img src="docs/captures/clairEpure-surveillance.jpg" alt="Clean light look"></td>
<td><img src="docs/captures/consoleNeon-surveillance.jpg" alt="Neon console look"></td>
</tr>
</table>

---

## How to install

1. **[Download the `.dmg` file](https://github.com/Jonathanlight/monitor_mac/releases/latest)**
   (under "Assets").
2. Double-click it. A window opens.
3. Drag the **Monitor Mac** icon onto the **Applications** folder.
4. Open Monitor Mac from Launchpad or your Applications folder.

That's it. The app is checked and approved by Apple ("notarized"), so it
opens without any warning.

**Works on:** macOS 13 Ventura or newer, on every Mac (Apple Silicon M1,
M2, M3, M4… and Intel).

**To update:** download the new `.dmg` and do the same steps. Choose
"Replace" when asked.

**To remove Monitor Mac:** drag it from Applications to the Trash.

---

## Permissions, and why

Monitor Mac only asks for what it needs, and works without them (with less
information).

| Permission | Why | How |
|---|---|---|
| **Full Disk Access** | To measure caches, logs and app leftovers. Without it, some sizes stay unknown, and the app says so instead of guessing. | System Settings → Privacy & Security → Full Disk Access → turn on **Monitor Mac** (use **+** if it isn't listed). |
| **Control Finder** | To move an app's system files to the Trash when you remove an app. | macOS asks the first time; click **OK**. |
| **Your Mac password** | Only for "Free up memory". | Asked every time, never stored. |

> After an update, macOS may treat the new version as a new app. If sizes
> show as unknown, open Full Disk Access again, remove the old
> "Monitor Mac" with **−**, and add it again.

---

## Is it safe?

Monitor Mac is built around a few simple promises:

- **It never deletes anything without asking.** Every clean-up is a button
  you press, with a clear explanation first.
- **Deleted files go to the Trash** whenever possible, so you can change
  your mind.
- **It never makes up a number.** If a size can't be measured, it shows
  "—" instead of a guess.
- **It stays light.** When the window is hidden, it stops working in the
  background.
- **It sends nothing to the internet.** Everything stays on your Mac.
- **The code is open:** anyone can read it in this repository.

---

## Questions

**Is it free?**
Yes.

**Is it available in English?**
Not yet: the app is in French. The labels are translated on this page.

**Why does it ask for Full Disk Access?**
macOS hides some folders (like other apps' caches) unless you allow it.
Monitor Mac only reads sizes there; it never sends anything anywhere.

**The "swap" number is high. Can the app empty it?**
No app can: macOS doesn't allow it. Swap goes down when memory pressure
goes down (close heavy apps), or after a restart. The app tells you this
honestly instead of offering a fake button.

**I removed an app by mistake.**
Open the Trash, select the files, and choose "Put Back".

---

## For developers

<details>
<summary><b>Build from source</b></summary>

No dependencies, no Xcode project: Swift Package Manager is enough
(Swift 6, macOS 13+).

```bash
cd app
./make_app.sh     # builds "Monitor Mac.app" (universal) and signs it
./make_dmg.sh     # builds the app and the disk image, then notarizes both
swift test        # runs the test suite (581 tests)
```

Signing uses the "Developer ID Application" certificate from your keychain
if there is one (otherwise an ad-hoc signature, fine for personal use).
Notarization needs a profile saved once with
`xcrun notarytool store-credentials monitor-mac`.

</details>

<details>
<summary><b>How the code is organized</b></summary>

| Module | Role |
|---|---|
| `MonitorCore` | System measurements and safe command execution |
| `MonitorApp` | Tested models and presentation logic: monitoring, disk space, explorer, uninstall, themes |
| `MonitorMac` | SwiftUI interface: one view per tab and per theme |

Design documents and plans (in French) are in
[`docs/superpowers/specs`](docs/superpowers/specs) and
[`docs/superpowers/plans`](docs/superpowers/plans). Code comments are in
French too.

</details>

<details>
<summary><b>Command-line version</b></summary>

The repository also contains `monitor_mac.sh`, the app's ancestor: an
`htop`-style monitor for the terminal, compatible with the bash that ships
with macOS.

```bash
sudo ./monitor_mac.sh                # interactive view
./monitor_mac.sh --report --no-sudo  # one-off report
./monitor_mac.sh --json              # JSON output
./monitor_mac.sh --help              # all options
```

</details>
