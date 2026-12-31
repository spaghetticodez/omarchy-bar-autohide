#!/bin/bash

# Isolated tests for dev-install.sh / dev-uninstall.sh. Each case runs in a
# throwaway HOME with stub omarchy / omarchy-toggle-bar binaries, so no live
# shell config, plugin directory or bar is touched.

set -uo pipefail

ROOT=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
TMPROOT=$(mktemp -d "${TMPDIR:-/tmp}/autohide-dev-scripts.XXXXXXXX")
trap 'rm -rf "$TMPROOT"' EXIT

failures=0

ok() { echo "PASS: $*"; }
bad() { echo "FAIL: $*"; failures=$((failures + 1)); }

assert_exit_nonzero() { # actual_exit description
  if [[ $1 -ne 0 ]]; then ok "$2"; else bad "$2 (exit was 0)"; fi
}
assert_exit_zero() { # actual_exit description
  if [[ $1 -eq 0 ]]; then ok "$2"; else bad "$2 (exit was $1)"; fi
}
assert_file_contains() { # file text description
  if grep -qF "$2" "$1" 2>/dev/null; then ok "$3"; else bad "$3 ($1 lacks: $2)"; fi
}
assert_file_not_contains() { # file text description
  if grep -qF "$2" "$1" 2>/dev/null; then bad "$3 ($1 contains: $2)"; else ok "$3"; fi
}
assert_path_absent() { # path description
  if [[ ! -e $1 && ! -L $1 ]]; then ok "$2"; else bad "$2 (still exists: $1)"; fi
}
assert_path_present() { # path description
  if [[ -e $1 ]]; then ok "$2"; else bad "$2 (missing: $1)"; fi
}
assert_same_file() { # file other description
  if cmp -s "$1" "$2"; then ok "$3"; else bad "$3 ($1 changed)"; fi
}

new_case() {
  local name=$1
  CASE=$TMPROOT/$name
  mkdir -p "$CASE/home" "$CASE/config/omarchy" "$CASE/bin" "$CASE/repo/scripts" \
    "$CASE/omarchy-path/config/omarchy"
  cp "$ROOT/manifest.json" "$ROOT/Service.qml" "$CASE/repo/"
  cp "$ROOT"/scripts/*.sh "$CASE/repo/scripts/"
  printf '{"version": 1, "plugins": []}\n' > "$CASE/omarchy-path/config/omarchy/shell.json"
  cat > "$CASE/bin/omarchy" <<'STUB'
#!/bin/bash
echo "omarchy $*" >> "$STUB_LOG"
if [[ ${1:-} == plugin && ${2:-} == validate ]]; then
  grep -q BROKEN "$3/Service.qml" 2>/dev/null && exit 1
  exit 0
fi
exit 0
STUB
  cat > "$CASE/bin/omarchy-toggle-bar" <<'STUB'
#!/bin/bash
echo "omarchy-toggle-bar $*" >> "$STUB_LOG"
exit 0
STUB
  chmod +x "$CASE/bin/omarchy" "$CASE/bin/omarchy-toggle-bar"
  : > "$CASE/stub.log"
}

run_install() { # case [args...]
  local case=$1; shift
  env HOME="$case/home" XDG_CONFIG_HOME="$case/config" \
    OMARCHY_PATH="$case/omarchy-path" STUB_LOG="$case/stub.log" \
    PATH="$case/bin:/usr/local/bin:/usr/bin:/bin" \
    bash "$case/repo/scripts/dev-install.sh" "$@" > "$case/install.out" 2>&1
  return $?
}

run_uninstall() { # case [args...]
  local case=$1; shift
  env HOME="$case/home" XDG_CONFIG_HOME="$case/config" \
    OMARCHY_PATH="$case/omarchy-path" STUB_LOG="$case/stub.log" \
    PATH="$case/bin:/usr/local/bin:/usr/bin:/bin" \
    bash "$case/repo/scripts/dev-uninstall.sh" "$@" > "$case/uninstall.out" 2>&1
  return $?
}

run_uninstall_no_omarchy() { # case [args...]
  local case=$1; shift
  # A private PATH with only the tools the script needs before its omarchy
  # check, so the real /usr/bin/omarchy cannot leak in.
  mkdir -p "$case/no-omarchy-bin"
  ln -sf "$(command -v python3)" "$case/no-omarchy-bin/python3"
  ln -sf "$(command -v rm)" "$case/no-omarchy-bin/rm"
  env HOME="$case/home" XDG_CONFIG_HOME="$case/config" \
    OMARCHY_PATH="$case/omarchy-path" STUB_LOG="$case/stub.log" \
    PATH="$case/no-omarchy-bin" \
    /usr/bin/bash "$case/repo/scripts/dev-uninstall.sh" "$@" > "$case/uninstall.out" 2>&1
  return $?
}

# 1. A string plugins value must be rejected without touching anything.
new_case string-plugins
printf '{"version": 1, "plugins": "not-a-list"}\n' > "$CASE/config/omarchy/shell.json"
cp "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before"
run_install "$CASE" --no-restart
assert_exit_nonzero $? "install rejects a string plugins value"
assert_same_file "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before" \
  "string plugins: shell.json unchanged"
assert_path_absent "$CASE/config/omarchy/plugins/ericvrp.bar-autohide" \
  "string plugins: plugin directory not created"

# 2. A dict plugins value must be rejected without touching anything.
new_case dict-plugins
printf '{"version": 1, "plugins": {"ericvrp.bar-autohide": true}}\n' > "$CASE/config/omarchy/shell.json"
cp "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before"
run_install "$CASE" --no-restart
assert_exit_nonzero $? "install rejects a dict plugins value"
assert_same_file "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before" \
  "dict plugins: shell.json unchanged"

# 3. Invalid JSON must be rejected without touching anything.
new_case invalid-json
printf '{"version": 1, "plugins": [\n' > "$CASE/config/omarchy/shell.json"
cp "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before"
run_install "$CASE" --no-restart
assert_exit_nonzero $? "install rejects invalid JSON"
assert_same_file "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before" \
  "invalid JSON: shell.json unchanged"

# 4. Normal install enables once, validates, and is idempotent.
new_case normal-install
run_install "$CASE" --no-restart
assert_exit_zero $? "install enables the plugin"
assert_file_contains "$CASE/config/omarchy/shell.json" "ericvrp.bar-autohide" \
  "install wrote the plugin entry"
assert_file_contains "$CASE/stub.log" "omarchy plugin validate" \
  "install validated the copied plugin"
run_install "$CASE" --no-restart
assert_exit_zero $? "second install still succeeds"
count=$(grep -c '"id": "ericvrp.bar-autohide"' "$CASE/config/omarchy/shell.json")
if [[ $count -eq 1 ]]; then ok "second install adds no duplicate entry"; else bad "second install added a duplicate entry (count=$count)"; fi

# 5. A broken Service.qml must be caught before the config is enabled.
new_case broken-qml
printf '\n// BROKEN\n' >> "$CASE/repo/Service.qml"
run_install "$CASE" --no-restart
assert_exit_nonzero $? "install rejects a broken Service.qml"
assert_path_absent "$CASE/config/omarchy/shell.json" \
  "broken QML: shell.json was not created"

# 6. Uninstall shows the bar, removes the entry and the directory.

new_case uninstall-normal
run_install "$CASE" --no-restart
: > "$CASE/stub.log"
run_uninstall "$CASE" --no-restart
assert_exit_zero $? "uninstall succeeds"
assert_file_not_contains "$CASE/config/omarchy/shell.json" "ericvrp.bar-autohide" \
  "uninstall removed the plugin entry"
assert_path_absent "$CASE/config/omarchy/plugins/ericvrp.bar-autohide" \
  "uninstall removed the plugin directory"
assert_file_contains "$CASE/stub.log" "omarchy-toggle-bar off" \
  "uninstall showed the bar explicitly"

# 7. Uninstall with a missing omarchy (restart mode) must fail before deleting.
new_case uninstall-no-omarchy
run_install "$CASE" --no-restart
run_uninstall_no_omarchy "$CASE"
assert_exit_nonzero $? "uninstall without omarchy fails"
assert_path_present "$CASE/config/omarchy/plugins/ericvrp.bar-autohide" \
  "uninstall without omarchy left the plugin directory in place"
assert_file_contains "$CASE/config/omarchy/shell.json" "ericvrp.bar-autohide" \
  "uninstall without omarchy left the plugin entry in place"

# 8. Uninstall with a dict plugins value must be rejected without deleting.
new_case uninstall-dict-plugins
mkdir -p "$CASE/config/omarchy/plugins/ericvrp.bar-autohide"
printf '{"version": 1, "plugins": {"ericvrp.bar-autohide": true}}\n' > "$CASE/config/omarchy/shell.json"
cp "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before"
run_uninstall "$CASE" --no-restart
assert_exit_nonzero $? "uninstall rejects a dict plugins value"
assert_same_file "$CASE/config/omarchy/shell.json" "$CASE/shell.json.before" \
  "uninstall dict plugins: shell.json unchanged"
assert_path_present "$CASE/config/omarchy/plugins/ericvrp.bar-autohide" \
  "uninstall dict plugins: plugin directory left in place"

if [[ $failures -eq 0 ]]; then
  echo "All dev-script checks passed"
else
  echo "$failures dev-script check(s) failed"
fi
exit $((failures > 0))
