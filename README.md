# SpaceHog

A visual disk usage analyzer for the Mac. Point it at a folder or a whole drive, get a size-sorted tree of everything in it on the left and a treemap on the right, where every file is a colored block sized by how much disk it actually uses. Native SwiftUI, no dependencies, scans a few hundred thousand files in seconds.

![SpaceHog scanning a disk: a size-sorted folder list on the left, a colored treemap on the right](Assets/screenshot.png)

## Download

Grab `SpaceHog.zip` from the [latest release](../../releases/latest), unzip it, and drag `SpaceHog.app` to /Applications. No Xcode needed.

The app is signed locally but not notarized by Apple, so the first launch is gated. Either right-click the app and choose **Open**, then confirm, or clear the download quarantine from the terminal:

```sh
xattr -dr com.apple.quarantine /Applications/SpaceHog.app
```

## Build and run

You need Xcode or the Command Line Tools (Swift 5.9+, macOS 13+).

```sh
swift run -c release
```

Or build a proper app bundle you can drop in /Applications:

```sh
./make-app.sh
open SpaceHog.app
```

## Using it

- On launch, every mounted disk (startup volume, externals, secondary data drives) gets its own scan button with capacity and free space shown; the list updates live as drives mount and unmount. Or **Choose Folder…** (**Cmd-O** at any time) to scan somewhere specific. The left pane lists folders largest-first with a size bar and percent-of-parent. The right pane is the treemap.
- **Hover** the treemap to see the file under the cursor in the status bar. **Click** selects it, **double-click** zooms into that directory, **Cmd-Up** (or the toolbar button) zooms back out.
- **Right-click** a row in the list to reveal it in Finder, jump to it in the treemap, rescan just that folder (after deleting things, so you skip a full rescan), or move it to the Trash (with confirmation, and the tree updates without a rescan).
- Treemap colors are keyed to file extension, so a wall of one color usually means a cache or a media library. The status bar legend shows the biggest extensions in the scan.

## Permissions

macOS gates access to Documents, Desktop, Downloads, and a few other places per app. The first scan that touches them will trigger a prompt; deny it and those folders silently report as empty. For a full home-folder scan, give SpaceHog.app (or your terminal, if running via `swift run`) Full Disk Access in System Settings > Privacy & Security.

## How it measures

Sizes come from `totalFileAllocatedSize`, the blocks a file actually occupies on disk, not its logical length. That matters on APFS: sparse files and cloned files report what they really cost. Symlinks are skipped, never followed, so there are no cycles and no double counting through links. Scanning `/` skips `/System/Volumes/Data` (a firmlink that would double-count the whole data volume), `/Volumes`, `/dev`, and the synthetic kernel directories `/.nofollow`, `/.resolve`, and `/.vol`, which mirror the entire filesystem under an alternate path prefix and would double-count everything.

Two caveats: hard-linked files count once per link, and files in iCloud that are not downloaded locally count at their on-disk (evicted) size.
