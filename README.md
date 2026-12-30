<p align="center"><img src="docs/images/icon.png" alt="Splash Button icon" width="128"></p>

# Splash Button

A Dock button for [Splash](https://github.com/incoai/splash), the local inference engine for Apple silicon. One click starts your model in the background and opens the chat. No terminal window to keep open.

This is an independent project. It works only with Splash and is not affiliated with its authors.

<p align="center"><img src="docs/images/menu.png" alt="The Dock menu of Splash Button: memory used and free, two models, Open Chat, Stop Model, Settings" width="280"></p>

## What it does

- **Click the icon:** starts the default model and opens its chat page when it is ready. If the model already runs, the click just opens the chat, so it is never loaded twice.
- **Right-click the icon:** shows how much memory the model uses and how much is free, switches between your models, stops the model, opens the settings.
- **Quit the app:** the model keeps running.
- **Load models on request:** programs that use the switching port get the model they ask for. Splash Button stops the current model and starts theirs, one at a time. It waits for answers in progress to finish first.

## Install

You need a Mac that [runs Splash](https://github.com/incoai/splash#readme) and Splash itself:

```sh
brew install incoai/tap/splash
```

Then download the `.dmg` file from the [latest release](https://github.com/iiw/splash-button/releases/latest), open it and drag **Splash Button** to **Applications**. Start it from there, and drag its icon to stay in the Dock.

**The first time, macOS refuses to open it,** because the app is not notarized by Apple. Close that message, go to **System Settings → Privacy & Security**, scroll down and click **Open Anyway**. The releases are built from this repository by [GitHub Actions](.github/workflows/release.yml).

### Build it yourself

A copy built on your own Mac opens without that step. Apple's Command Line Tools are enough (`xcode-select --install`), Xcode is not needed:

```sh
git clone https://github.com/iiw/splash-button.git
cd splash-button
make install
```

This puts **Splash Button** into `/Applications`.

## Settings

The first start opens the settings. Later, right-click the icon and choose **Settings…**, or press `⌘,`.

**Models**

| Setting | Meaning |
|---|---|
| Name | What the menu shows |
| Model ID | A Hugging Face model as in `splash serve --model`, such as `unsloth/Qwen4-35B-A3B-GGUF:UD-Q4_K_M`. Splash downloads it on the first start |
| Model file, Vision file | Optional: a GGUF file already on your Mac, and its `mmproj` file for images |
| Extra options | Any other `splash serve` options for this model |

The model marked **Default** is the one a click starts.

**Server**

| Setting | Default | Meaning |
|---|---|---|
| Port | `12800` | The chat page and the API of Splash |
| Load models on request | on | Whether programs can choose the model |
| Switching port | `12801` | Where they do it |
| Other host names | none | More host names the switching port answers to, separated by commas, such as `host.docker.internal`. See [Docker containers](#docker-containers) |
| Context, Memory limit, KV cache format | automatic | Passed to Splash as `--max-context`, `--max-memory`, `--kv-format` |
| Keep the chat cache on the SSD | on | `--persistent-cache` |
| Splash program | found automatically | Set it if Splash is not installed with Homebrew |

The settings are kept in `~/Library/Application Support/Splash Button/settings.json`, the log of Splash in `~/Library/Logs/Splash Button.log`.

## Use it from other programs

Point any program that speaks the OpenAI API at the switching port:

- Base URL: `http://127.0.0.1:12801/v1`
- API key: any text, unless you start Splash with `--api-key`
- Model: a model ID from your settings; the program can also fetch the list

The first answer after a switch waits until the model has loaded. Two programs that keep asking for different models will keep swapping them, so settle on one at a time.

Both ports accept connections only from your own Mac.

### Docker containers

With Docker Desktop, a container reaches your Mac as `host.docker.internal`. The switching port refuses that name until you allow it:

1. In **Settings… → Server**, add `host.docker.internal` to **Other host names**.
2. In the container, use the base URL `http://host.docker.internal:12801/v1`.

Names must match exactly, there are no wildcards. Web pages are still refused, also those from an allowed host name.

## Development

```sh
make        # build/Splash Button.app
make test   # needs no model: the tests run the app against a fake Splash
make dist   # the disk image of a release, signed ad hoc
make dmg-layout   # after a change of the disk image window: saves its look again
```

To release a version, raise both version numbers in `Resources/Info.plist`, merge that into `main`, and push a tag with the same number, such as `v2`. GitHub Actions tests the app, builds it and publishes the release. How to have the releases signed and notarized by Apple: [docs/releasing.md](docs/releasing.md).

How it works inside: [docs/architecture.md](docs/architecture.md).

## License

[MIT](LICENSE). The icon shows the Splash logo, see [NOTICE](NOTICE).
