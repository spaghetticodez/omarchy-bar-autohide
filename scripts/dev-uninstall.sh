#!/bin/bash

# Local development helper. Native Omarchy plugin removals do not run this script.
set -euo pipefail

restart=true
if [[ ${1:-} == "--no-restart" ]]; then
  restart=false
elif [[ $# -gt 0 ]]; then
  echo "Usage: $0 [--no-restart]" >&2
  exit 2
fi

command -v python3 >/dev/null || { echo "python3 is required" >&2; exit 1; }
if $restart; then
  command -v omarchy >/dev/null || { echo "omarchy is required to restart the shell" >&2; exit 1; }
fi

config_home=${XDG_CONFIG_HOME:-$HOME/.config}
plugin_id="ericvrp.bar-autohide"
plugin_dir="$config_home/omarchy/plugins/$plugin_id"
legacy_plugin_dir="$config_home/omarchy/plugins/autohide"
shell_config="$config_home/omarchy/shell.json"

if [[ -f $shell_config ]]; then
  python3 - "$shell_config" <<'PY'
import json
import os
import shutil
import sys
import tempfile
import time

path = sys.argv[1]
try:
    with open(path, encoding="utf-8") as handle:
        config = json.load(handle)
except (OSError, json.JSONDecodeError) as error:
    print(f"Refusing to change an unreadable shell config at {path}: {error}", file=sys.stderr)
    sys.exit(1)
if not isinstance(config, dict):
    print(f"Refusing to change {path}: top level is not a JSON object", file=sys.stderr)
    sys.exit(1)
if "plugins" in config and not isinstance(config["plugins"], list):
    print(f"Refusing to change {path}: plugins is not a list", file=sys.stderr)
    sys.exit(1)

plugins = config.get("plugins", [])
filtered = [
    entry for entry in plugins
    if not (
        isinstance(entry, dict)
        and entry.get("id") in {"autohide", "ericvrp.bar-autohide"}
    )
]

if len(filtered) != len(plugins):
    backup = f"{path}.bak.{time.time_ns()}"
    shutil.copy2(path, backup)
    config["plugins"] = filtered

    directory = os.path.dirname(path)
    descriptor, temporary = tempfile.mkstemp(dir=directory, prefix="shell.json.")
    try:
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(config, handle, indent=2)
            handle.write("\n")
        os.chmod(temporary, os.stat(path).st_mode)
        os.replace(temporary, path)
    except BaseException:
        os.unlink(temporary)
        raise
    print(f"Disabled ericvrp.bar-autohide; backup: {backup}")
else:
    print("ericvrp.bar-autohide is already disabled")
PY
fi

# Show the bar explicitly. Do not rely on Component.onDestruction during a
# shell restart: --no-restart or a failed restart would leave it hidden
# with no plugin left to reveal it.
if command -v omarchy-toggle-bar >/dev/null; then
  omarchy-toggle-bar off || echo "Warning: omarchy-toggle-bar off failed; the bar may stay hidden" >&2
else
  echo "Warning: omarchy-toggle-bar not found; cannot show the bar" >&2
fi

# Remove only the link itself when a path is a symlink.
remove_dir() {
  if [[ -L $1 ]]; then
    rm -f "$1"
  elif [[ -e $1 ]]; then
    rm -rf "$1"
  fi
}
remove_dir "$plugin_dir"
remove_dir "$legacy_plugin_dir"

if $restart; then
  omarchy restart shell
fi

echo "Uninstalled local development build"
