# Developing Omarchy Bar Autohide

## Requirements

- Omarchy with the Quickshell bar
- Hyprland
- Python 3 for the local development helpers

## Local Testing

The scripts under `scripts/` are local development helpers. Omarchy does not
run them during normal plugin installation, updates, or removal.

Run `python3 scripts/test-visibility.py` to check edge reveal, delayed
hide, and manual hide, and `python3 scripts/test-geometry.py` to check
the bar band geometry and cursor parsing, with Qt 6's `qmltestrunner`.
They run off-screen and do not change your bar. `scripts/test-dev-scripts.sh`
checks the development installer and uninstaller in isolated homes.

GitHub Actions runs only the portable checks: shell syntax, manifest
JSON, Python syntax, and `scripts/test-dev-scripts.sh`. The
`qmltestrunner` tests and `qmllint` need this host's Qt and Quickshell,
so run them locally before pushing QML changes.

Install the current working tree:

```bash
./scripts/dev-install.sh
```

The development installer:

- Copies the plugin to `~/.config/omarchy/plugins/ericvrp.bar-autohide`.
- Validates the copied plugin and refuses a malformed `shell.json`
  (a non-object top level, or a `plugins` value that is not a list)
  before changing anything.
- Adds `{ "id": "ericvrp.bar-autohide" }` to the existing `plugins` array in
  `~/.config/omarchy/shell.json` without replacing other settings.
- Removes the legacy `autohide` development installation and configuration.
- Creates a timestamped backup before changing an existing shell config.
- Restarts the Omarchy shell.

Running the installer again updates the installed development build without
adding a duplicate configuration entry.

Remove the local development installation with:

```bash
./scripts/dev-uninstall.sh
```

The uninstaller shows the bar, removes both current and legacy development
installations, updates the shell configuration, and restarts the shell.

Pass `--no-restart` to either helper when testing configuration changes without
restarting the live shell.

## Configuration

Defaults are near the top of `Service.qml`:

```qml
readonly property int revealThickness: 1
readonly property int hideDelayMs: 1000
```

The active edge is detected from `shell.bar.position`. Increasing
`revealThickness` makes the invisible edge trigger easier to reach, but also
makes that many pixels intercept pointer input while the bar is hidden or was
revealed by the edge trigger.

Re-run `./scripts/dev-install.sh` after editing the working tree.
