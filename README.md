# HealthyPaws

A free, open-source virus and malware scanner for the Mac, from PuggleSoft.

[Download HealthyPaws](https://github.com/StaticPrime/HealthyPaws/releases/latest/download/HealthyPaws.pkg), or read
about it at [pugglesoft.com](https://pugglesoft.com/healthypaws.html). It's free, and needs a Mac with Apple silicon and
macOS 14 or later.

## What it does

- **Automatic protection** checks files as they arrive and change: downloads, browsers' downloads and caches, temporary
  folders, the places things start by themselves or hide, apps, every disk you attach, and anything downloaded or made
  executable in your home folder. Only what changes is read. A threat goes straight to the Dog House.
- **Quick Scan** goes through those same high-risk places, the startup items and the running programs, for Mac threats.
- **System Scan** checks your whole Mac and attached disks: startup items and running programs first, then apps,
  browsers and your files. A **Deep Scan** is the same with the most definitions.
- **You choose what each looks for.** Mac threats are always checked. Windows, Linux and Unix, phones, documents, email
  and the other types can go in the System Scan, the Deep Scan, both or neither. A Quick Scan stays Mac only.
- **Malware for other systems** (Windows, Linux and Unix, Android, iPhone and iPad) can't harm your Mac unless you run
  that system's programs on it, so it's treated differently:
  - When a scan looks for it, it looks in files that arrive or get passed on: downloads, mail and message attachments,
    other disks and network shares, cloud folders, and anything you scan by hand. Settings can have it look through your
    whole Mac instead.
  - Each find shows which system it's for. It's never moved by itself and the menu bar doesn't turn red: you choose
    **Move to Dog House** or **Mark as Safe**.
  - A file marked safe isn't flagged again unless it changes. History lists what you've allowed, and takes it back.
  - Documents, web pages, email, scripts and anything that also works on a Mac are ordinary threats.
- **Community rules** are an extra you can turn on, on the Definitions page. Security researchers' rules add more
  malware, spyware and adware, for the Mac and other systems, along with a list of Android stalkerware. While they're on,
  they're kept up to date at least once a day, and a scan uses those of the types it checks. They're newer and less tried, so they can
  flag files that are fine: what they find is reported for you to decide about, never moved by itself.
- **Scan profiles** of your own: what to check (files, folders and disks, the high-risk places, or the whole Mac), what
  to look for, and whether to start by itself.
- **Scan Files** checks what you choose. Gather files and folders on the Scan page (add them, or drop them on the
  window), tick Deep Scan if you want, and start. Dropping on the Dock icon, or "Scan with HealthyPaws" in Finder's
  Services menu, checks at once.
- It checks files against **Apple's own malware rules**, which macOS already carries, and against **ClamAV's virus
  definitions**, with its list of potentially unwanted apps, which it keeps up to date by itself, at least once a day.
- The **Dog House** holds what's been moved out of harm's way. Restore an item exactly as it was, or delete it.
  Nothing is deleted unless you say so.
- **History** lists every scan and what was found, **Statistics** charts what they add up to, and **Definitions** shows
  what files are checked against.
- A **paw in the menu bar** shows how your Mac stands: yellow when a scan is due, orange when it's overdue, red when a
  threat needs you.
- **Schedules:** each scan can run every day, week or month at a time you set; the System Scan is weekly and the Deep
  Scan monthly to begin with. A scan starts when its time comes with the Mac on. One missed shows as due instead.
- **Mac Health** looks at things no virus definition covers, and reports them. It moves nothing, and changes only what
  you ask it to under Startup Items and Privacy:
  - **Startup Items:** what starts by itself, including launch agents and daemons, background items, cron, shell
    profiles, sign-in modules, configuration profiles, and browser add-ons, their helper programs and browser rules.
    A launch agent or daemon, or a cron job, can be **switched off** and on again, or **removed**: a launch agent or
    daemon goes to the Dog House, to put back if you need it. Daemons, and agents for everyone, ask for an
    administrator's password. Background items that apps add can only be taken away in System Settings.
  - **App Trust:** whether each app is signed, notarised and unchanged since, and which were opened although macOS
    couldn't check them.
  - **Privacy:** which apps may see your screen, read what you type, control your Mac, read all your files, or use the
    camera and microphone, with the way to take that away. macOS 27 keeps the camera and microphone lists to itself,
    so for those it opens System Settings. An app you've removed can keep a permission that System Settings doesn't show:
    **Remove** takes it away.

  It runs with every System Scan and Deep Scan, and looks again daily and when startup items change. It tells you when
  something new starts by itself. When what's found is malware that steals passwords, it says what to do next.
- **Reminders** say when a scan is due. The paw's panel always offers a Quick Scan, and the other two when they're due.
- **Home** asks for one scan at a time when it's due: a Quick Scan (daily) first, then a System Scan, then a Deep Scan.
  It offers any update too, and the definitions are brought up to date as the window opens.

- **Works with GuardDog, PMail and TidyPaws**, PuggleSoft's other apps, once you say yes. HealthyPaws looks for GuardDog
  and PMail each time it starts, so one installed later is found without reinstalling anything, and asks until you
  answer. Say no and it doesn't ask again; you can turn it on later in Settings ▸ Integrations. TidyPaws asks in its own
  window instead. One answer covers both apps' sides, and turning it off in one turns it off in the other.
  - PMail can have attachments checked before they're opened or saved, and new mail checked for phishing, which looks
    for the definitions of scams that arrive by email and for links that don't go where they say.
  - GuardDog can send a program to be checked. HealthyPaws checks it and what starts it, keeps what GuardDog saw with
    anything it finds, and tells you.
  - HealthyPaws can ask GuardDog what a flagged program has been doing, and have it cut off from the internet if you
    say so.
  - TidyPaws shows how HealthyPaws is protecting your Mac on its Tidy Up page, and can start a Quick Scan. It's the
    same Quick Scan as HealthyPaws' own, for Mac threats only: the paw shows it, History keeps it, and you're told what
    it finds.
  - You choose what's looked for in what GuardDog sends and in PMail's attachments, in a column for each on the
    Definitions page. Both start with every type ticked. Mac threats are always checked.

  They talk over **HealthyPaws Link**, which no other program can use.

Working together needs GuardDog 1.1.0 or later, or PMail 1.2.0 or later.

## What it can't do

- It can't stop a program the instant it starts: no scanner can without Apple's approval.
- A file downloaded, run and deleted within a second can slip by.
- It doesn't watch what programs do.
- Mac Health can't list every login item: macOS keeps that list in System Settings.
- Brand-new malware can get past any definitions for a while.
- Without Full Disk Access it can check only part of your Mac.

## Privacy

Files are checked on your Mac. Nothing about them is sent anywhere, and there are no accounts or analytics.
HealthyPaws connects only to Cisco, for the virus definitions, and to GitHub, to look for new versions of itself and,
if you turn community rules on, to fetch them.
For Mac Health, macOS may ask Apple whether a developer's certificate has been withdrawn, as it does when you open
an app. "Look It Up Online" opens a web search for a threat's name in your browser, only when you click it.

HealthyPaws never opens your browsers' history, cookies, saved passwords, form data or sessions. For Mac Health it
reads your browsers' lists of add-ons, and macOS's records of what apps have been allowed to do.

What PMail, GuardDog and TidyPaws ask through HealthyPaws Link, and what HealthyPaws asks GuardDog, stays on your Mac.

## How it's put together

| Part | What it does |
|---|---|
| HealthyPaws (`HealthyPaws/`) | The window. It asks the Helper to do things and shows what the Helper says. |
| HealthyPaws Helper (`Helper/`) | Starts at login (you can turn that off). It watches for changes, opens files, runs scans and reminders, and keeps the Dog House and History. It quits when HealthyPaws goes to the Trash; Help ▸ Uninstall HealthyPaws… also takes it out of the login items. |
| Scanner, Engine, Updater (`Scanner/`, `Engine/`, `Updater/`) | Sandboxed services. The Scanner (ClamAV) and the Engine (YARA-X) are handed open files and have no network. The Updater has the network and writes only the definitions. |
| UpdateInstaller (`UpdateInstaller/`) | Installs a new version of HealthyPaws. |
| `healthypaws` (`CommandLine/`) | Asks the Helper what GuardDog and PMail will, to try the Link with. It's in `HealthyPaws.app/Contents/Helpers`. |
| `Packages/HealthyPawsKit/` | What they share. [PuggleLink.swift](Packages/HealthyPawsKit/Sources/PuggleLink/PuggleLink.swift) is the Link, which GuardDog, PMail and TidyPaws keep a copy of. |

## Building

You need Xcode 27, `rustup`, and a team to sign with.

1. Build the engines (once, and again when their versions change). This takes a while:
   `Tools/build-engines.sh`
2. Put your team's ID in `Config/Signing.xcconfig` (see `Config/Debug.xcconfig`).
3. Open `HealthyPaws.xcodeproj` and run, or use `Tools/dev-install.sh` to put the build in Applications.

Running the app registers HealthyPaws Helper as a login item. To take that back:
`HealthyPaws.app/Contents/MacOS/HealthyPaws -HPUnregister YES`. macOS checks the Helper against the signature of the
copy that registered it, so after a copy signed another way the Helper won't open until it's registered afresh:
`Tools/dev-install.sh` and the installer see to that, the app does it once if the Helper doesn't answer, and
`HealthyPaws -HPRefreshHelper YES` does it by hand.

### Tests

- `swift test --package-path Packages/HealthyPawsKit`
- A debug build of the Helper scans test files it makes itself, with the real engines:
  `"HealthyPaws Helper.app/Contents/MacOS/HealthyPaws Helper" -HPSelfTest <an empty folder>`. Use a folder in your home
  folder (some checks fail under `/tmp`), and pause an installed HealthyPaws Helper (`kill -STOP`) until you've deleted
  the folder, or it will move the test files to its own Dog House.
- With HealthyPaws installed, `HealthyPaws.app/Contents/Helpers/healthypaws help` lists what the Link can be asked.
- A debug build also flags a harmless script: one under 4 KB that starts with `#!` and holds the line
  `# HEALTHYPAWS-HARMLESS-TEST-MARKER`.
- To try the reminders, a debug build can pretend days have passed:
  `defaults write com.pugglesoft.HealthyPaws.Helper HPDaysAhead -int 8` (and `defaults delete` it afterwards).
- A debug build of the app draws its screens with made-up records, in light and in dark:
  `open -W -n HealthyPaws.app --args -HPSnapshots <folder>` (`-HPShots home-healthy,dog-house` draws only those, and
  `-HPLight YES` only the light ones)

### Releasing

Run the tests first (`swift test --package-path Packages/HealthyPawsKit`). `Tools/release.sh` then raises the version,
tags it and pushes. The Release workflow builds, signs and notarizes the installer and publishes it with the engines'
source.

## Contributing

Contributions are welcome. Before your first pull request can be merged, you'll be asked to agree to the PuggleSoft
Contributor License Agreement; see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

HealthyPaws is free software, released under the GNU General Public License v3.0 (see [LICENSE](LICENSE)). The parts
built on ClamAV are under version 2 or later. See [LICENSING.md](LICENSING.md).

HealthyPaws scans with [ClamAV](https://www.clamav.net) by Cisco Talos and [YARA-X](https://github.com/VirusTotal/yara-x)
by VirusTotal.

The community rules aren't part of HealthyPaws. Each Mac downloads them from their authors, under their own licences:
[Elastic's rules](https://github.com/elastic/protections-artifacts) (Elastic License 2.0),
[YARA Forge](https://github.com/YARAHQ/yara-forge)'s core set (each rule under its source's licence), and
[Echap's stalkerware list](https://github.com/AssoEchap/stalkerware-indicators) (CC BY 4.0).

The Android robot is reproduced or modified from work created and shared by Google and used according to terms described
in the [Creative Commons 3.0 Attribution License](https://creativecommons.org/licenses/by/3.0/). Tux, the penguin, was
drawn by Larry Ewing (lewing@isc.tamu.edu) using The GIMP.
Windows and the Windows logo are trademarks of the Microsoft group of companies.
