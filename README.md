# Presto

Presto is a single-process macOS menu bar text expander. It implements the core of the clean-room spec: Espanso-compatible YAML triggers, word boundaries, case propagation, `{{var}}` templates (date, clipboard, echo, shell, random), a `$|$` cursor marker, and a menu-bar shell. The platform-independent engine lives in `ExpanderCore` and is unit-tested on Linux. AppKit, the `CGEvent` tap, Carbon, and the `.app` packager live in the `Presto` executable target and are not executed on Linux.

This is an original implementation of the written spec. It does not copy Espanso source.

## Installation

### Homebrew

Presto is a menu-bar app, so the Homebrew package is a cask at `Casks/presto.rb` in this repository. docpull publishes the same way from `Formula/docpull.rb` in the docpull repository: the release workflow commits the updated Ruby file to `main` with the default `GITHUB_TOKEN`. There is no separate `homebrew-*` repository.

After the first GitHub release exists:

```bash
brew tap dnordgren/presto https://github.com/dnordgren/presto
brew install --cask dnordgren/presto/presto
```

The one-liner `brew install --cask dnordgren/presto/presto` (the form docpull's README uses) asks Homebrew for `github.com/dnordgren/homebrew-presto`. That repository is not part of this setup. The `brew tap` command above points the tap at this repo, which is what makes the cask installable. To make the one-liner work later, add a GitHub redirect from `dnordgren/homebrew-presto` to `dnordgren/presto` (rename this repo to `homebrew-presto`, then rename it back). docpull's `brew install dnordgren/docpull/docpull` has the same requirement, and `dnordgren/homebrew-docpull` is not a separate repo either.

The cask copies `Presto.app` to `/Applications`. The build is ad-hoc signed and not notarized. If Gatekeeper blocks it, right-click Presto in Finder and choose Open. Then grant Accessibility and Input Monitoring (see below). Upgrading changes the ad-hoc signature, so macOS asks for those permissions again.

`Casks/presto.rb` stays at version `0.0.0` until the release workflow rewrites `version` and `sha256` after a tag build.

## Layout

```
VERSION                   MAJOR.MINOR.PATCH stamped into the app and the cask
Package.swift
Casks/presto.rb           Homebrew cask, updated by the release workflow
Sources/ExpanderCore/     YAML loading, ring buffer, matcher, case, templates
Sources/Presto/           macOS menu bar app (compiled out on Linux)
Tests/ExpanderCoreTests/
Samples/                  config.yml and match/base.yml
scripts/build-app.sh      macOS .app packaging
.github/workflows/release.yml
```

`ExpanderCore` links only Foundation and [Yams](https://github.com/jpsim/Yams). Every `Presto` source file is wrapped in `#if canImport(AppKit)`, except `PrestoMain.swift`, which prints an error and exits on other platforms. The entry file is not named `main.swift`, because that filename is top-level code and cannot also carry `@main`.

## Build and test on Linux

Install Swift 5.10 or newer (this tree was tested with Swift 6.4.3, tools version 5.10, Swift 5 language mode):

```bash
swift test
swift build
```

`swift build` produces a `Presto` executable that exits with status 1 and tells you it requires macOS. `swift test` runs the core suite only.

## Build and run on macOS 14+

```bash
swift test
swift build
./scripts/build-app.sh
open dist/Presto.app
```

`scripts/build-app.sh` runs `swift build -c release`, assembles `dist/Presto.app` with `LSUIElement = true` and bundle id `com.dnordgren.presto`, stamps `CFBundleShortVersionString` from the `VERSION` file, and signs it. The default is an ad-hoc signature (`codesign --force --deep --sign -`). Grant permissions to that bundle, not to a raw `swift run` binary. An ad-hoc signature changes every rebuild, so macOS drops Accessibility and Input Monitoring and asks again. Set `CODESIGN_IDENTITY` to an Apple Development certificate, or to a stable self-signed code-signing certificate, to keep those grants:

```bash
CODESIGN_IDENTITY="Apple Development: Your Name (TEAMID)" ./scripts/build-app.sh
```

A host-architecture build is the default. The release workflow passes `PRESTO_ARCHES=arm64,x86_64`, which builds each slice with `--triple` (`arm64-apple-macosx14.0` and `x86_64-apple-macosx14.0`) and combines them with `lipo`. The script exits if a requested architecture is missing from the binary. `PRESTO_SWIFT_VERBOSE=1` adds SwiftPM's `-v` log.

You can also run an unsigned debug build with `swift run Presto`. Accessibility and Input Monitoring are much more reliable against the signed `.app`.

### Permissions

1. **Accessibility.** On first launch Presto calls `AXIsProcessTrustedWithOptions` with the prompt option. If access is missing, the menu reads **Accessibility Permission Required** and retries every 2 seconds. Enable Presto under System Settings → Privacy & Security → Accessibility.
2. **Input Monitoring.** Creating the event tap needs this as well. If the tap cannot be created, the menu reads **Input Monitoring Permission Required** and the same 2-second poll continues until `CGEvent.tapCreate` succeeds. Enable Presto under System Settings → Privacy & Security → Input Monitoring, then quit and reopen the app if macOS does not apply the grant to the running process.

The status item uses `text.cursor` while expanding, `pause.circle` while paused, `lock.shield` while secure input is active, and `exclamationmark.triangle` while a permission is missing.

### Menu

- Status header (`Active — N matches loaded`, `Paused`, or `Paused (Secure Input Active)`)
- Pause Expansion / Resume Expansion
- Reload Config
- Open Config Folder
- Launch at Login (`SMAppService.mainApp`; requires the signed `.app`)
- Quit

There is no Dock icon (`LSUIElement` and `NSApp.setActivationPolicy(.accessory)`).

## Configuration

Default directory: `~/.config/presto/`. Override with `--config <path>` or `PRESTO_CONFIG`. Both accept a leading `~`.

```
~/.config/presto/
├── config.yml          optional settings
└── match/**/*.yml      triggers, also .yaml, loaded recursively
```

If that directory does not exist, the first launch creates it and writes the sample files.

`config.yml` keys (all optional):

| Key | Default |
| --- | --- |
| `disabled_apps` | empty |
| `clipboard_threshold` | 20 UTF-16 code units |
| `paste_restore_delay_ms` | 120 |
| `undo_backspace` | true |
| `shell_timeout_ms` | 2000 |
| `word_separators` | space, tab, LF, CR, and `.,;:!?()[]{}"'/-` |

Copy `Samples/` over the config directory to start from the shipped triggers (`:sig`, `:dt`, `:date`, `teh`, `:mdlink`, `:uuid`, `:greet`, `:pick`).

A YAML syntax error, a match with no trigger, or a match with no `replace` and no other body rejects the whole reload. The previous `MatchIndex` stays active and the menu shows a config error line. Saving a valid file again swaps it in. The watcher debounces 250 ms on top of the FSEvents latency, so a successful edit shows up within a second without restarting.

Espanso matches that use `form`, `markdown`, `html`, or `image_path` and have no `replace` are skipped. The rest of the file still loads, and each skip is recorded as a warning (logged, and counted in the menu). That is what makes pointing `PRESTO_CONFIG` at an Espanso config directory usable. Real YAML syntax errors still reject the reload.

Shell variables run `shell -c` (default `/bin/sh`) for whatever command is in your YAML. A `shell` value of `sh`, `bash`, `zsh`, or any other bare name is resolved to an absolute path (`/bin`, `/usr/bin`, `/usr/local/bin`, `/opt/homebrew/bin`, then `PATH`) instead of being passed to `Process` as a relative path. A missing binary, a nonzero exit, and a timeout each produce a warning. The child `PATH` is prefixed with `/opt/homebrew/bin:/usr/local/bin` so a Finder-launched app can see Homebrew tools. Treat match files as code.

`$|$` is recognized only in the replacement template. The same characters inside a variable value, including the clipboard, are inserted literally and do not move the cursor.

If you keep typing while a slow shell expansion is still rendering, Presto does not inject. The trigger stays in the app and in the buffer, because the backspaces would otherwise delete the characters you typed during the wait. Modifier-only keys do not cancel an in-flight expansion.

## Release

`VERSION` is the only version number. It is `MAJOR.MINOR.PATCH`. The release workflow (`.github/workflows/release.yml`, workflow name `Release`) reads that file.

A push of a tag named `v` plus the contents of `VERSION` builds the app and publishes the release. Pull requests run the same build as a dry run: `swift test`, the universal `Presto.app`, the zip and SHA-256, a workflow artifact, and `brew style` / `brew audit --cask` on a rendered copy of the cask. A pull request does not create a release, a tag, or a cask commit. `workflow_dispatch` is the same dry run. The job prints `sw_vers`, Xcode, the SDK, and `swift --version`, and uploads `build-log` even when the build fails.

To cut a release:

1. Set `VERSION` to the version you want, commit it, and merge to `main`. The file in this tree starts at `1.0.0`, which matches the bundle version the packager used to hardcode. Change it before tagging if the first public release should be a different number.
2. Tag the commit that is on `main` and push the tag. The tag must be exactly `v` plus `VERSION`. The workflow checks the tag against `VERSION` in the tagged commit and again against `VERSION` on `main`.

```bash
version="$(tr -d '[:space:]' < VERSION)"
git tag "v${version}"
git push origin "v${version}"
```

On that tag push the workflow:

1. Runs on `macos-latest` and builds a universal (arm64 + x86_64) `dist/Presto.app`. It fails if either slice is missing.
2. Zips it with `ditto` so `Presto.app` is at the root of the archive, writes SHA-256 files, and publishes these GitHub release assets:
   - `Presto-<version>-macos.zip` (the cask downloads this)
   - `Presto-<version>-macos.zip.sha256`
   - `Presto-macos.zip` (stable name, same bytes, same idea as docpull's `docpull_amd64.deb`)
   - `Presto-macos.zip.sha256`
3. Downloads that versioned zip back, checks the SHA-256 against the build, and commits `Casks/presto.rb` to `main` as `github-actions[bot]` (`chore: update cask for vX.Y.Z`).

Authentication is the workflow's `permissions: contents: write` token (`github.token` / `GH_TOKEN`). There is no tap token and no extra secret. The same token publishes the release and pushes the cask commit. If `main` requires pull requests or blocks the Actions bot, the cask step fails on `git push origin main`.

To compile on a Mac without publishing:

```bash
gh workflow run Release --ref main
gh run list --workflow=release.yml
gh run watch
```

If a tag build fails before a release is created, fix `main`, delete the tag, and push it again from the updated `main` commit:

```bash
version="$(tr -d '[:space:]' < VERSION)"
git push origin ":refs/tags/v${version}"
git tag -d "v${version}"
git tag "v${version}"
git push origin "v${version}"
```

Re-running a failed tag workflow from the Actions tab keeps the `push` event, so a retry of an unchanged commit still publishes. `workflow_dispatch` never publishes, including when `--ref` is a tag. That matches docpull.

## Acceptance checklist

Verified on Linux with `swift test` (99 tests, Swift 6.4.3, x86_64), including the adversarial cases:

- [x] YAML load of matches, `triggers` lists, `global_vars`, settings, nested files, and the shipped `Samples/` tree
- [x] Invalid YAML does not replace the previous snapshot; a later valid load does
- [x] Missing trigger fails the load; a missing directory fails the load
- [x] Rolling buffer capacity 128, eviction of the oldest grapheme, backspace pop, clear
- [x] Exact match, longest-trigger wins, word boundaries on both sides, separator preserved
- [x] Case propagation: as written, capitalize first, all-caps when length ≥ 2
- [x] Date via `strftime` / `localtime_r`, including +3600s and −86400s in `TZ=UTC`
- [x] Echo, clipboard, random, local-over-global shadowing, and variable chaining
- [x] Unreferenced shell variables are not executed
- [x] Shell stdout, trailing-newline trim, custom `shell` path, and timeout (process group is killed)
- [x] `$|$` grapheme cursor offset from the template only; a `$|$` inside a variable value stays literal
- [x] Unicode injection chunking at 20 UTF-16 units, newline/threshold clipboard choice
- [x] Undo-on-backspace math, the 2 second window, and suppression for pause, secure input, disabled apps, cursor markers, and an intervening key
- [x] Buffer resets for command/control, navigation key codes, mouse down, and app switch
- [x] Linux `swift build` produces a stub executable that exits 1

Needs a Mac. Not run here:

- [ ] `scripts/build-app.sh` produces `dist/Presto.app` and ad-hoc `codesign` succeeds
- [ ] One process, no Dock icon, idle RSS under 15 MB
- [ ] Cold start to an active tap under 150 ms
- [ ] Trigger expansion in Notes, Safari or Chrome, Terminal, and an Electron app
- [ ] Synthetic events do not retrigger; tap timeout re-enables the tap
- [ ] Editing `~/.config/presto/match/*.yml` reloads within 1 second
- [ ] Clipboard contents survive a multiline paste expansion
- [ ] Backspace immediately after an expansion restores the trigger in a real app
- [ ] RSS delta under 2 MB after sustained typing and menu use
- [ ] Launch at Login registers through `SMAppService`

## Spec choices

Names follow the product rename: package and executable `Presto`, bundle `Presto.app`, id `com.dnordgren.presto`, config `~/.config/presto`, env `PRESTO_CONFIG`, injection queue `com.dnordgren.presto.inject`. The library target stays `ExpanderCore`, as in the spec.

- **Config watcher** is in the macOS target. The atomic “keep the last good snapshot” policy is `ConfigStore` in `ExpanderCore`, which is what the tests cover. Parsing runs off the tap thread; the swap happens on the injection queue.
- **Magic tag** stays `0x455850414E444552` (ASCII `EXPANDER`), the constant in the spec.
- **Word matches** delete the trigger and the terminator, insert the replacement, then retype the terminator. Backspace count includes that terminator. If `$|$` sits inside the replacement, the left-arrow count includes one extra step so the cursor still lands in the replacement rather than on the terminator.
- **Undo window** is 2 seconds from the moment injection finishes, and only if Backspace is the next editing key. The tap is listen-only, so the user’s Backspace is already delivered. Undo sends the remaining backspaces and retypes the original trigger. Undo is skipped when `$|$` moved the cursor or the replacement is empty. A held Shift key does not cancel the window.
- **Return** inserts CR on macOS, so CR is a default word separator along with LF.
- **All-caps** means every cased character is uppercase and the trigger length is at least 2. A leading symbol (`:SIG`) still counts as all-caps. `:Sig` capitalizes, because case is taken from the first letter rather than the first character. A single uppercase letter (`T`) capitalizes; it is not all-caps.
- **Shorter prefix:** a trigger fires as soon as it matches, same as Espanso. `:d` expands before `:date` can be typed when both rules exist. The longest match still wins when both are fully present (`xab` beats `ab`). A replacement that ends in its own trigger can match again on a later keystroke; injected text is not fed back through the tap, so it does not loop by itself.
- **Slow shell:** rendering runs on the injection queue. If another key, click, or app switch arrives before injection, the expansion is dropped and the typed trigger is left in place.
- **Tie break:** the longest trigger wins. Equal length prefers the non-word rule.
- **Unknown `{{name}}`** is left in the output. An unknown variable type becomes empty and records a warning. Only variables reachable from the template are evaluated, in declaration order. Later match files override a `global_vars` name; paths are sorted.
- **Case** is applied after substitution and before `$|$` is stripped, so the cursor count sees the cased text. The marker is taken from the template only; it is swapped for U+E000 before variables are filled in, so a value that contains `$|$` is not a cursor.
- **Undo of a long trigger** is typed in chunks of at most 20 UTF-16 units, the same limit as a normal Unicode injection. `CGEventKeyboardSetUnicodeString` truncates a longer string.
- **Clipboard path** when the replacement contains a newline or CR, its UTF-16 length is greater than `clipboard_threshold`, or a single grapheme is longer than 20 UTF-16 units. Length equal to the threshold stays on the Unicode path. Chunks never split a grapheme.
- **Shell** stdout is capped at 1 MiB and the rest is discarded so a long command can exit. A background grandchild inherits Foundation's task socket, so `terminationHandler` and `isRunning` stay stale until that grandchild exits; exit is detected with `waitpid(WNOHANG)` instead, and the read ends are closed after a short drain. Timeout signals the process group when the shell is the leader (swift-corelibs `Process` sets `POSIX_SPAWN_SETPGROUP`) and, on Linux, children listed in `/proc/<pid>/task/<pid>/children`. Whether Apple's `Process` puts the shell in its own group still needs a check on macOS. `trim` defaults to true and removes trailing newlines, including a CRLF grapheme. A bare shell name such as `bash` is resolved to an absolute path. Nonzero exits and launch failures are warnings. The child PATH starts with `/opt/homebrew/bin:/usr/local/bin`.
- **Secure input** and user pause drop keystrokes instead of recording them. Secure input is read from `IsSecureEventInputEnabled` when the menu opens and on a 5 second timer. App switches use `NSWorkspace` notifications only.
- **Listen-only tap.** The spec requires `.listenOnly`, so the trigger character cannot be swallowed. Injection waits 8 ms, then posts backspaces 2 ms apart, so the target app has usually inserted the key first. A fast app can still win that race. Injected events are tagged and ignored. The injection flag suppresses re-entrant deliveries on the posting thread.
- **Paste restore** sleeps on the injection queue (not the tap thread), at most 60 seconds, and restores the previous pasteboard only when `changeCount` is unchanged.
- **Permission icon** `exclamationmark.triangle` is in addition to the three symbols named in the spec.
- **Right Shift** (`0x3C`) is released along with Left Shift (`0x38`) before injection.

## Memory and latency

The ring buffer is a fixed 128-grapheme array. Match walks triggers by length and compares characters in place; ASCII case-folding does not allocate. Shell output is capped. The tap callback does not run shell commands, clipboard I/O, or `usleep`. Those happen on `com.dnordgren.presto.inject`.

Idle RSS, the 24 hour soak, and the cold-start timer need Instruments or Activity Monitor on a Mac. The unit tests cover the bounded buffer and a real shell timeout, not resident memory.
