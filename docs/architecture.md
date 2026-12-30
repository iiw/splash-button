# Architecture

Splash Button is one Swift program for macOS with no dependencies. It builds with Apple's Command Line Tools alone, so the settings window avoids what needs Xcode (`@State` is a macro in recent SDKs; the window keeps its state in an `ObservableObject`).

## Files

| File | Responsibility |
|---|---|
| `Sources/main.swift` | Starts the app |
| `Sources/AppDelegate.swift` | The Dock icon, menus and notifications; starts, watches and stops the Splash server; applies new settings |
| `Sources/Switching.swift` | The queue of requests from other programs, and when to change the model for them |
| `Sources/Proxy.swift` | The HTTP side of the switching port: reads a request, passes it to Splash, streams the answer back |
| `Sources/Settings.swift` | The settings, their checks, the `splash serve` arguments made from them, the JSON file |
| `Sources/SettingsWindow.swift` | The settings window |
| `Sources/System.swift` | Processes, memory, free ports, finding the `splash` program |
| `Resources/` | `Info.plist` and the icon |
| `Resources/dmg/` | The window of the disk image: `background.swift` draws `background.tiff` and, for notarized releases, `background-notarized.tiff`, `layout.sh` has Finder save the icon positions to `DS_Store` |
| `signing/` | For the release build: `import-certificate.sh` prepares the Developer ID certificate, `notarize.sh` has Apple check the disk image |
| `tests/unit/` | Checks of the settings and of recognizing a Splash server |
| `tests/switching.py` | Runs the app against `tests/fake_splash.py` |
| `.github/workflows/ci.yml` | Tests and packages every change |
| `.github/workflows/release.yml` | Publishes a release for a version tag, signed and notarized when the secrets are there |
| `.github/workflows/claude-code-review.yml` | Has Claude review every pull request. Needs the secret `CLAUDE_CODE_OAUTH_TOKEN` |
| `.github/workflows/claude.yml` | Has Claude answer where `@claude` is mentioned. Needs the same secret |

## Decisions

- **The server outlives the app.** It is started detached, and found again by its command line: a Splash process with our `--port`. There is no PID file to go stale.
- **One model at a time.** To switch, the app stops the server (SIGINT, then SIGTERM after 10 s, SIGKILL after 30 s) and starts the next one only after the first is gone.
- **Answers are not cut off by a switch.** A request for another model waits until no request passes through the switching port and Splash reports no active work in `/status`, which covers the chat page.
- **The port may change while a model runs.** The app follows the server on its old port until it stops. New options apply after a restart, which the app offers.
- **Settings never pass through a shell as text.** Extra options are split into words with no expansion and handed over as arguments.
- **The switching port is for this Mac only.** It listens on 127.0.0.1 and refuses requests whose `Host` or web `Origin` is not local, so a web page cannot drive the models. `Origin: null` is refused too: any page can send it with a hidden form. HTML files opened from the disk send it as well, so they cannot use the port. The user can allow more `Host` names, for containers that reach the Mac as `host.docker.internal`. They match exactly, take effect at once, and change neither the address it listens on nor the check of `Origin`.
- **All state lives on the main queue.** Only the parsing of request bodies runs elsewhere.
- **Releases are notarized only with the secrets of a paid Apple Developer account** ([releasing.md](releasing.md)). Without them they are signed ad hoc, and macOS blocks the first start of a downloaded copy until the user allows it. With only some of the secrets, or when Apple refuses the app, there is no release.
- **Every build uses the hardened runtime,** which notarization asks for. So the tests run the app under the same limits as a notarized release.
- **The signing secrets belong to the environment `release`,** which only version tags may use. Pull requests and branches cannot read them.
- **The look of the disk image is made once and committed.** Only Finder can save it, and the machines of GitHub Actions should not depend on that.

## Test mode

`SPLASH_BUTTON_TEST=1` prints notifications and opened pages instead of showing them, and reloads the settings on SIGHUP. `SPLASH_BUTTON_SETTINGS` names another settings file. A test neither reads nor writes what the installed app remembers between starts, so it cannot reach the user's own server.
