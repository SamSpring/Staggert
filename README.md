<img src="Resources/Staggert.png" width="100" alt="Staggert icon">

# Staggert

A macOS menu bar app that reopens your apps in stages after login. Put essential tools first, space out the rest and check the schedule before you restart.

## Download

[**Download the latest release for Mac**](https://github.com/SamSpring/Staggert/releases/latest) · [Website](https://samspring.github.io/Staggert/) · [Releases and checksums](https://github.com/SamSpring/Staggert/releases) · [Report an issue](https://github.com/SamSpring/Staggert/issues)

The signed and notarized download supports Apple silicon on macOS 14 or later. Unzip it, move Staggert to Applications and open it.

Click the menu bar icon to search **Session Restore** and **Login Items**, see when each app is due and change its rule. Changes apply to the next login. Choose **Open Staggert** for ordering, timing and history.

Public builds include [Sparkle](https://sparkle-project.org/). Open **About → Check for Updates** or right-click the menu bar icon. Automatic checks are on by default and can be switched off in About. Staggert waits for the launch queue to finish before starting the updater. You choose when to download and install. Both the update list and the archive are signed.

## Switch who opens your apps

Open **Login** and choose **Hand off to macOS** to move eligible **First** and **Always** apps from both lists to Open at Login without delays. **Bring back to Staggert** restores their rules and order and removes matching macOS entries, including existing matches. **If open** stays with Session Restore. While a handoff is active, rule editing and automatic imports pause. Review any skipped apps before retrying.

**Automatically manage new login items** is off by default. When you turn it on, existing visible apps become exceptions. New eligible apps in Applications get an **Always** rule unless already scheduled. Staggert verifies the saved plan before removing the macOS entry. Apps that register again within an hour become exceptions.

An app’s own **Open at Login** switch may show as off once Staggert takes over. Check **Next login** to see when Staggert will open it.

With **Start at login** on, Staggert listens for changes while it runs. It waits briefly for macOS to finish updating, then asks System Events for the login list. It uses a folder change as a hint without reading the system database. There’s no separate monitoring app. A flexible backup check runs roughly every 30 minutes, or about every 15 minutes if the signal is unavailable or unreliable. Changes just before logout may still take effect through macOS at the next login. Choose **Scan macOS** to check now and review the **Detected** list.

These controls require permission to use System Events. Only direct login items it can read are supported. Hidden items, embedded helpers and background services stay separate. Exceptions and handoff state stay on this Mac.

## Plan your next login

These examples use sample apps in Staggert 1.3. Click a screenshot to enlarge it.

| Choose what reopens | Set the delays | Preview the order |
| --- | --- | --- |
| [![Session Restore rules](docs/screenshots/Apps.png)](docs/screenshots/Apps.png) | [![Launch timing](docs/screenshots/Timing.png)](docs/screenshots/Timing.png) | [![Next login schedule](docs/screenshots/Next-login.png)](docs/screenshots/Next-login.png) |

## Build locally

Requires macOS 14 or newer and a recent Xcode toolchain. The script builds for the current Mac. Local builds have no package dependencies and do not check for public updates.

```sh
./build.sh
open .build
```

Move Staggert.app to Applications before opening it. The script uses a local ad hoc signature by default. For a stable signing identity, set `SIGN_IDENTITY` to your code signing identity when running the script.

## Plan the next login

1. Open Staggert from Applications or click the ascending bars in the menu bar and choose **Open Staggert**. Turn on **Start at login**. Approve it in System Settings if macOS asks.
2. In **Apps**, select **Session Restore** or **Login Items**. Add apps or change a rule in the selected list. Changes save immediately.
3. Use **Timing** to adjust the pause and spacing. Check **Next login** for a preview.
4. Keep Staggert running. Save your work and uncheck **Reopen windows when logging back in** in the macOS restart dialog so macOS doesn't launch the same apps first.
5. Check **Last login** for launch results. **Stop queue** cancels pending launches without closing apps.

### Two lists, one launch per app

**Session Restore** follows regular apps you had open at logout. You can pin rules for individual apps, including closed apps. **Login Items** holds the apps you add to start at login independently of your last session. These are managed by Staggert. Your Mac’s own Login Items remain separate by default.

Each list has its own controls. For example, set an app to **If open** in Session Restore and **Always** in Login Items. It will open even if you quit it before logging out. Turn off its Login Items rule to restore it only when previously open. Exclude it from both lists to prevent Staggert from opening it.

Both lists share one timeline. An app requested twice gets one slot, with **First** taking priority. Its other rule appears below its name. The arrows swap positions in the selected list, so moving a shared app also moves its single scheduled time in the other view.

| Rule | When Staggert opens the app |
| --- | --- |
| First | Every login, half a second apart, before the main queue |
| Always | Every login, in the main queue |
| If open | When it was open during the previous session and session restoration is enabled |
| Exclude | This list never requests the app. The other list can still open it. |

The Apps tab shows the planned time beside each app. The list runs from top to bottom. First apps run ahead of the rest. Always and If open apps share the remaining order.

The default pause after the First group is 12 seconds. Other apps are scheduled 2.5 seconds apart. Times are relative to Staggert starting. macOS, other utilities and independent login items may open apps sooner. Exclusions only affect Staggert. The app skips running apps and checks bundle identifiers at saved paths. Add a moved app again to update its path.

## Back up your settings

Choose **About → Back Up Settings** to save a private JSON file with your rules, app paths, order and timing. To review a trusted file before applying it, choose **Restore Settings**. Staggert saves your previous settings for **Undo Restore**. The login switch, open session and launch history stay on the Mac. A backup does not install apps or change macOS Login Items.

## What gets restored

Staggert tracks regular Mac applications. Finder, background services and most menu bar utilities are outside automatic tracking. You can add standalone menu bar apps manually. The snapshot updates after a short delay, so very recent changes may be missed. Each app controls its own documents, windows and tabs. Launch results do not guarantee that an app finished loading.

## Privacy and removal

Staggert stores app paths, bundle identifiers, rules, a session identifier and the most recent launch results locally in `~/Library/Application Support/Staggert`. It does not record window contents or send telemetry. Update checks contact GitHub Pages and downloads use GitHub Releases. These requests expose normal web connection information such as your IP address and app version. System profiling is disabled. Your app list is never included. The optional coffee button opens Ko-fi in your browser. Keep these files private when filing issues.

To keep your scheduled apps starting after uninstalling, hand them off to macOS first. To remove Staggert, turn off **Start at login**, quit from the gear menu, and move the app to the Trash. You can turn Apple's reopen option back on at your next restart.

## Check the scheduling rules

```sh
mkdir -p .build
swiftc Sources/Plan.swift Tests/main.swift -o .build/check
.build/check
swiftc Sources/{Plan,LoginMonitor,LoginBridge,LoginReader}.swift Tests/Monitoring.swift -o .build/monitor-check
.build/monitor-check
```

## License

Copyright © 2026 Samuel Aviv / SamSpring. [MIT](LICENSE). Release builds include Sparkle and its license in the app’s Resources folder.
