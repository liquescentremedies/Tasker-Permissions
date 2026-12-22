#!/usr/bin/env bash
# Grant Tasker (and related apps) their ADB permissions from the Android device
# itself, using Termux and Wireless debugging. No computer needed.
#
#   bash grant-tasker.sh            grant
#   bash grant-tasker.sh --revoke   undo
#
# The permission list mirrors app/adbpermission/adbpermissions.js.
set -u

mode=grant
[ "${1:-}" = "--revoke" ] && mode=revoke

TASKER=net.dinglisch.android.taskerm
SETTINGS=com.joaomgcd.taskersettings
JOIN=com.joaomgcd.join
INPUT=com.joaomgcd.autoinput
TOOLS=com.joaomgcd.autotools
WEAR=com.joaomgcd.autowear
PACKAGES="$TASKER $SETTINGS $JOIN $INPUT $TOOLS $WEAR"

say() { printf '\n%s\n' "$*"; }
die() { say "STOPPED: $*"; exit 1; }
ask() { local reply; printf '%s ' "$1" >&2; read -r reply </dev/tty; printf '%s' "$reply"; }

# "Does adb run?", not "does it exist?": on a partly updated Termux, adb can install
# but fail to start until libc++ is upgraded to match it.
if ! adb version >/dev/null 2>&1; then
    say "Installing adb (android-tools)..."
    # A private apt cache: the default one can vanish mid-install when storage is nearly full.
    mkdir -p "$HOME/apt-cache/archives/partial"
    apt_() { apt-get -o Dir::Cache="$HOME/apt-cache" "$@"; }
    apt_ update
    apt_ install -y libc++ android-tools ||
        die "Could not install android-tools. Check free storage, then run this again."
fi
adb version >/dev/null 2>&1 ||
    die "adb is installed but will not start. Copy the output of: adb version"

adb start-server >/dev/null 2>&1

cat <<'TXT'

Open Settings beside Termux in SPLIT SCREEN (the pairing box closes if you leave it).
In Settings > Developer options > Wireless debugging (turn it on),
tap "Pair device with pairing code".
(No Developer options? Settings > About tablet > Software information,
 tap "Build number" 7 times.)
TXT

pair_port=$(ask "PAIRING port (digits after the colon, in the pairing box; Enter if already paired):")
if [ -n "$pair_port" ]; then
    code=$(ask "6-digit pairing code:")
    adb pair "127.0.0.1:$pair_port" "$code" </dev/null | grep -q "Successfully paired" ||
        die "Pairing failed. Open a fresh pairing box and run this again."
    say "Paired. Close the pairing box."
fi

port=$(ask "CONNECT port (on the main Wireless debugging screen, a different number):")
serial="127.0.0.1:$port"
adb connect "$serial" </dev/null
[ "$(adb -s "$serial" get-state 2>/dev/null </dev/null)" = "device" ] ||
    die "Not connected. Check the port on the Wireless debugging screen."

sh_() { adb -s "$serial" shell "$@" </dev/null 2>&1; }
installed() { sh_ pm path "$1" | grep -q '^package:'; }

ok=0
failed=""
report() { # label, command...
    local label=$1 out
    shift
    if out=$(sh_ "$@") && ! printf '%s' "$out" | grep -qE 'Exception|Error'; then
        ok=$((ok + 1)); echo "  OK      $label"
    else
        failed="$failed
  $label: $(printf '%s' "$out" | grep -m1 -E 'Exception|Error|.')"
        echo "  FAILED  $label"
    fi
}

pm_perm() { # permission, packages...
    local perm=$1 pkg
    shift
    for pkg in "$@"; do
        case " $present " in *" $pkg "*) report "$pkg $perm" pm "$mode" "$pkg" "android.permission.$perm" ;; esac
    done
}

appop() { # operation, packages...
    local op=$1 pkg value=allow
    [ "$mode" = revoke ] && value=default
    shift
    for pkg in "$@"; do
        case " $present " in *" $pkg "*) report "$pkg $op" appops set "$pkg" "$op" "$value" ;; esac
    done
}

present=""
for pkg in $PACKAGES; do installed "$pkg" && present="$present $pkg"; done
[ -n "$present" ] || die "None of the Tasker apps are installed on this device."
say "Found:$present"
say "Working ($mode)..."

appop SYSTEM_ALERT_WINDOW $TASKER $JOIN
pm_perm WRITE_SECURE_SETTINGS $TASKER $SETTINGS $JOIN $INPUT $WEAR $TOOLS
pm_perm READ_LOGS $TASKER $JOIN
pm_perm DUMP $TASKER
pm_perm SET_VOLUME_KEY_LONG_PRESS_LISTENER $TASKER
pm_perm SET_MEDIA_KEY_LISTENER $TASKER
appop PROJECT_MEDIA $TASKER $JOIN $INPUT
appop GET_USAGE_STATS $TASKER
appop WRITE_SETTINGS $TASKER
pm_perm CHANGE_CONFIGURATION $TASKER
pm_perm PACKAGE_USAGE_STATS $TASKER

case " $present " in *" $TASKER "*)
    if [ "$mode" = grant ]; then
        report "hidden_api_policy (device-wide)" settings put global hidden_api_policy 1
    else
        report "hidden_api_policy (device-wide)" settings delete global hidden_api_policy
    fi
    # Tasker only picks up some of these after a restart.
    sh_ am force-stop "$TASKER" >/dev/null
    ;;
esac

adb disconnect "$serial" >/dev/null 2>&1

say "Done: $ok succeeded."
[ -n "$failed" ] && say "These failed:$failed"
say "Now turn Wireless debugging OFF, then open Tasker."
