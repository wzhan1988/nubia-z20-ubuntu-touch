#!/bin/bash
# patch-apparmor.sh — Patch the aichat AppArmor profile to allow tool execution.
#
# Run on the phone via:  adb shell "bash /path/to/patch-apparmor.sh"
# Or push first:         adb push tools/patch-apparmor.sh /tmp/ && adb shell "bash /tmp/patch-apparmor.sh"
#
# What it does:
#   Adds common rules (python3, env) and sources per-tool rule fragments
#   from patch-apparmor-*.sh files in the same directory.
#
# This must be re-run after each app install/upgrade (the profile is regenerated).

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

PROFILE="/var/lib/apparmor/profiles/click_aichat_aichat_*"
PROFILE_FILE=$(ls $PROFILE 2>/dev/null | sort -V | tail -1)

if [ -z "$PROFILE_FILE" ]; then
    echo "ERROR: Could not find aichat AppArmor profile."
    echo "       Expected at /var/lib/apparmor/profiles/click_aichat_aichat_*"
    exit 1
fi

echo "Found profile: $PROFILE_FILE"

# Check if already patched
if grep -q '# aichat-tool-patch' "$PROFILE_FILE"; then
    echo "Profile already patched. Re-applying to ensure latest rules..."
fi

# ---- Collect rules ----
# Common rules needed by all tools
PATCH_RULES='
  # common: allow python3 and env for tool execution
  /usr/bin/python3{,.[0-9],.[0-9][0-9]} ixr,
  /usr/bin/env ixr,
'

# Source per-tool rule fragments
for fragment in "$SCRIPT_DIR"/patch-apparmor-*.sh; do
    [ -f "$fragment" ] || continue
    echo "  Sourcing $(basename "$fragment")..."
    source "$fragment"
done

# ---- Apply patch ----
TMPFILE=$(mktemp)
# Strip old patch (between marker comments) if present
sed '/# aichat-tool-patch/,/# end-aichat-tool-patch/d' "$PROFILE_FILE" > "$TMPFILE"
# Remove the final "}", append patch rules, then re-add "}"
sed -i '$ { /^}$/d }' "$TMPFILE"
cat >> "$TMPFILE" <<EOF
  # aichat-tool-patch: auto-generated — do not edit manually
${PATCH_RULES}
  # end-aichat-tool-patch
}
EOF
cp "$TMPFILE" "$PROFILE_FILE"
rm -f "$TMPFILE"

echo "Patched profile. Reloading..."

# Reload the profile
apparmor_parser -r "$PROFILE_FILE"

echo "Done. Tool execution should now work for the current app version."
echo "NOTE: You must re-run this script after each app install/upgrade."
