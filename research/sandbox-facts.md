# sandbox-facts.md — R2 local sandbox probe (opus, local-only, read-only)

Saved by ORCH from R2's report on 2026-11-28 (condensed; evidence kept). Tags: [LOCAL cmd: ...] observed; [INFERRED] reasoning only.

## TL;DR
- Both hosts (arm64 + x86-64) are sandboxed **and** carry `com.apple.security.temporary-exception.files.absolute-path.read-only = ["/"]` plus `com.apple.security.temporary-exception.yasb = true` → whole-filesystem read is granted by entitlement.
- The saver must build shared paths from the **real home** (`getpwuid(getuid()).pw_dir`), not `NSHomeDirectory()` (which resolves into the container). TCC / container protection still apply on top.
- The host's own container is a bad drop point: arm64 `Data/` returns `Operation not permitted` even to the owning user's shell; x86-64 host uses a different container.
- No app-group route (no `application-groups` entitlement, no screen-saver group container).

## 1. Hosts
[LOCAL cmd: sw_vers; uname -m] `ProductVersion: 27.2.1`, `BuildVersion: 26B131`, `arm64`.
[LOCAL cmd: find ... -iname '*legacyScreenSaver*']
```
/System/Library/Frameworks/ScreenSaver.framework/PlugIns/legacyScreenSaver.appex        (universal x86_64 arm64e arm64e.x1)
/System/Library/Frameworks/ScreenSaver.framework/PlugIns/legacyScreenSaver-x86_64.appex  (thin x86_64)
```
[LOCAL cmd: codesign -dvv] Identifiers `com.apple.ScreenSaver.Engine.legacyScreenSaver` and `com.apple.ScreenSaver.Engine.legacyScreenSaver.x86-64`; Authority=macOS Software Signing.

## 2. Entitlements (identical for both hosts)
[LOCAL cmd: codesign -d --entitlements - --xml <appex>]
```xml
<dict><key>com.apple.private.xpc.launchd.per-user-lookup</key><true/><key>com.apple.security.app-sandbox</key><true/><key>com.apple.security.assets.pictures.read-only</key><true/><key>com.apple.security.cs.disable-library-validation</key><true/><key>com.apple.security.files.bookmarks.app-scope</key><true/><key>com.apple.security.files.user-selected.read-only</key><true/><key>com.apple.security.network.client</key><true/><key>com.apple.security.network.server</key><true/><key>com.apple.security.temporary-exception.files.absolute-path.read-only</key><array><string>/</string></array><key>com.apple.security.temporary-exception.mach-lookup.global-name</key><array><string>com.apple.CARenderServer</string><string>com.apple.CoreDisplay.master</string><string>com.apple.nsurlstorage-cache</string><string>com.apple.ViewBridgeAuxiliary</string></array><key>com.apple.security.temporary-exception.yasb</key><true/></dict>
```
Absent: application-groups, home-relative-path.*, absolute-path.read-write, user-selected.read-write, shared-preference.*.
Note: `cs.disable-library-validation` = host will load ad-hoc / differently-signed plugins [INFERRED].

### How the profile applies them
[LOCAL cmd: sed -n '60,110p' /System/Library/Sandbox/Profiles/application.sb]
```
(when (entitlement "com.apple.security.temporary-exception.yasb")
      (read-write-and-issue-extensions (subpath "/"))
      (apply-read-and-issue-extension deny (home-subpath "/Library"))
      (apply-write-and-issue-extension deny (home-subpath "/Library")))
```
[LOCAL cmd: sed -n '900,1002p' application.sb] (~line 960, later)
```
(sandbox-array-entitlement
  "com.apple.security.temporary-exception.files.absolute-path.read-only"
  (lambda (path) (let ((filter (select-filter path safe-subpath literal)))
      (allow process-exec filter) (read-only-and-issue-extensions filter))))
```
[LOCAL cmd: awk 'NR>=940' application.sb | grep -n deny] → no output (no denies after the exception). `protect-redirected-paths` only denies symlink creation.
- [INFERRED] `"/"` → `(subpath "/")` read-only. yasb gives RW on `/` but denies RW under `$HOME/Library`; the later `/` read-only allow (last-match-wins) re-permits **reads** under `~/Library`. Writes under `~/Library` stay denied. **Unconfirmed until runtime probe.**
[LOCAL cmd: log show --last 7d ... legacyScreenSaver] `legacyScreenSaver[58839] (libsystem_secinit.dylib) AppSandbox` — host runs sandboxed.

## 3. Containers
- arm64 container: `Data/` and all subfolders → `ls: ... Operation not permitted`; has `com.apple.data-container-personality` xattr (App Data protection) [LOCAL cmd: ls -la; xattr -l].
- x86-64 container: readable; standard symlinked layout (Desktop, Downloads, Library/Fonts, Library/Keychains → real home); all entries dated 26 Nov 2024 → Intel host apparently never run [INFERRED]. No personality xattr.
- Metadata plists unreadable for both (non-POSIX block) [LOCAL cmd: plutil -p].
- [INFERRED] A non-sandboxed app writing into arm64 `Data/` would be denied or TCC-prompted ("access data from other apps").

## 4. ~/Library/Screen Savers
`drwxr-xr-x User staff`; FlipClock carries `com.apple.quarantine`; host loads from real-home path `"path" => "/Users/User/Library/Screen Savers/FlipClock_Classic.saver"` [LOCAL cmd: plutil -p ~/Library/Preferences/ByHost/com.apple.screensaver.<UUID>.plist]. Writing into a bundle breaks its code seal → not a channel.

## 5–7. Other
- No screensaver group container [LOCAL cmd: ls ~/Library/Group Containers | grep].
- `/Users/Shared` = `drwxrwxrwt root wheel`; `~/Library/Application Support` = `drwxr-xr-x User` [LOCAL cmd: ls -lde].
- Tell hosts apart via `Bundle.main.bundleIdentifier` (host id) [INFERRED]; `Bundle(for: View.self)` = saver bundle.

## Ranked candidate shared paths (same absolute path for both hosts)
| Rank | Path | Evidence | Risks |
|---|---|---|---|
| 1 | `~/Library/Application Support/<AppName>/state.json` (real home) | `/` read-only exception after yasb `~/Library` deny; nothing denies after line 940 [LOCAL]; relies on last-match-wins [INFERRED] | Must be probed. Conventional; survives container resets |
| 2 | `~/.<appname>/state.json` | Covered by both yasb RW `/` and `/` RO; no rule-order dependency [INFERRED] | Home clutter |
| 3 | `/Users/Shared/<AppName>/state-<uid>.json` | Covered by both grants [INFERRED]; sticky world-writable [LOCAL] | Visible to other users |
| 4 | host container `Data/Library/Application Support/...` (two copies) | Host can always read own container | Writer blocked `Operation not permitted` [LOCAL]; Golden Gate (see known-issues Q4) |
| 5 | `/private/tmp/...` | `/` read [INFERRED] | Wiped on reboot; squatting |
| ✗ | inside `.saver` Resources, group container, shared CFPreferences | — | Not viable |

## Write-test (from R2)
Watch denials: `log stream --style compact --predicate '(process == "kernel" OR sender == "Sandbox" OR process BEGINSWITH "legacyScreenSaver") AND (eventMessage CONTAINS[c] "legacyScreenSaver" OR eventMessage CONTAINS[c] "deny")'`. Write from the real app binary (not just the shell — different TCC rights). Reader logs `Bundle.main.bundleIdentifier`, `NSHomeDirectory()`, `pw_dir`, `urls(for:.applicationSupportDirectory)`, and per-candidate `contents(atPath:) != nil` + `errno` of `open(O_RDONLY)`.

## Open questions
1. Does the `/` RO exception override the yasb `~/Library` deny at runtime? (decides #1 vs #2)
2. Do TCC / App Data protection block the host reading `~/Library/Application Support/<other app>`?
3. Why arm64 container is locked and x86-64 isn't.
4. Is Rosetta installed / does the x86-64 host ever run?
