#!/usr/bin/env bash
# Starts the shrunk (R8) release APK on a running emulator and fails if it crashes at start,
# logs a missing class, or if the widget provider cannot be created. This is a start-up check,
# not a feature test: R8 problems that a debug build hides (a removed class, a missing keep
# rule) show up here as a crash. Usage: smoke-shrunk-apk.sh <apk> <package>
set -Eeuo pipefail

apk="$1"
package="$2"

# The app's own log lines, as one annotation, so a failed run can be read without the full log.
show_log() {
  local lines
  lines="$(adb logcat -d 2>/dev/null | grep -i -E "$package|AndroidRuntime|FATAL|DEBUG +:" | tail -40 \
    | sed 's/%/%25/g' | awk '{printf "%s%%0A", $0}')" || true
  echo "::warning title=App log lines::${lines}"
}
fail() {
  echo "::error::$1"
  show_log
  exit 1
}
trap 'fail "smoke-shrunk-apk.sh line $LINENO failed: $BASH_COMMAND"' ERR

adb wait-for-device
adb shell 'while [ "$(getprop sys.boot_completed)" != "1" ]; do sleep 2; done'
adb logcat -c
adb install -r "$apk"

adb shell monkey -p "$package" -c android.intent.category.LAUNCHER 1
sleep 30
adb shell pidof "$package" >/dev/null || fail "The app is not running 30 seconds after start"

# The widget provider is created by the system from the manifest; a broadcast makes it
# build the class in the shrunk code. The command's exit code says little (a refused
# broadcast and a crash look alike), so its answer is printed and the log is judged below.
adb shell am broadcast -a android.appwidget.action.APPWIDGET_UPDATE \
  -n "$package/com.example.money_manager.MoneyWidgetProvider" || echo "am broadcast exit code $?"
sleep 5

pid="$(adb shell pidof "$package" | tr -d '\r')" || fail "The app stopped after the widget broadcast"
adb logcat -d -b crash | grep -q "Process: $package" && fail "The shrunk APK crashed"
# Only this app's own lines: system and Play services log missing classes that are harmless.
missing="$(adb logcat -d --pid "$pid" | grep -E 'ClassNotFoundException|NoSuchMethodError|NoClassDefFoundError' || true)"
[[ -z "$missing" ]] || fail "The shrunk APK logged a missing class: $(head -3 <<< "$missing")"
adb shell cmd package query-receivers --brief -a android.appwidget.action.APPWIDGET_UPDATE | grep -q "$package" \
  || fail "The widget provider is not registered"
echo "Shrunk APK started and stayed up: pid $pid"
