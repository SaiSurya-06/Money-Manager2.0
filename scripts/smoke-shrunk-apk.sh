#!/usr/bin/env bash
# Starts the shrunk (R8) release APK on a running emulator and fails if it crashes at start,
# or if the widget provider cannot be created. This is a start-up check, not
# a feature test: R8 problems that a debug build hides (a removed class, a missing keep rule)
# show up here as a crash. Usage: smoke-shrunk-apk.sh <apk> <package>
set -Eeuo pipefail

# A failed run shows which command stopped it and the end of the device log as an annotation.
report() {
  local tail
  tail="$(adb logcat -d 2>/dev/null | grep -i -E "$package|AndroidRuntime|FATAL|DEBUG +:" | tail -40 | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')" || true
  echo "::error::smoke-shrunk-apk.sh line $1 failed: $2"
  echo "::warning title=Device log tail::${tail}"
}
trap 'report "$LINENO" "$BASH_COMMAND"' ERR

apk="$1"
package="$2"

adb wait-for-device
adb shell 'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done'
adb logcat -c
adb install -r "$apk"

adb shell monkey -p "$package" -c android.intent.category.LAUNCHER 1
sleep 30

pid="$(adb shell pidof "$package" | tr -d '\r')"
[[ -n "$pid" ]] || { echo "The app is not running 30 seconds after start" >&2; adb logcat -d | tail -80; exit 1; }

# The widget provider is created by the system from the manifest; a broadcast makes it
# build the class in the shrunk code.
# The command's own exit code says little (am reports a refused broadcast and a crash alike),
# so print its answer and judge by the process and the log below.
adb shell am broadcast -a android.appwidget.action.APPWIDGET_UPDATE \
  -n "$package/com.example.money_manager.MoneyWidgetProvider" || echo "am broadcast exit code $?"
sleep 5

log="$(adb logcat -d)"
if grep -E 'FATAL EXCEPTION|ClassNotFoundException|NoSuchMethodError|NoClassDefFoundError' <<< "$log"; then
  echo "The shrunk APK logged a crash or a missing class" >&2
  exit 1
fi
[[ -n "$(adb shell pidof "$package" | tr -d '\r')" ]] || { echo "The app stopped after the broadcasts" >&2; exit 1; }
adb shell cmd package query-receivers --brief -a android.appwidget.action.APPWIDGET_UPDATE | grep -q "$package"
echo "Shrunk APK started and stayed up: pid $pid"
