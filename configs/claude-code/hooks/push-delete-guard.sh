# push-delete-guard.sh — starts push-delete-guard.py (S019.T037).
#
# Run as `bash push-delete-guard.sh` by the PreToolUse hook that install.sh
# merges from settings.hooks.json (no shebang, so it needs no executable bit).
# With no working python (3.8 or newer) it gives no decision: the guard sits
# beside the `ask` rule for every push, so failing open here asks, not allows.
input=$(cat)
dir=$(dirname "$0")
for py in python3 python; do
  if command -v "$py" >/dev/null 2>&1 &&
     "$py" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
    printf '%s' "$input" | "$py" "$dir/push-delete-guard.py"
    exit 0
  fi
done
exit 0
