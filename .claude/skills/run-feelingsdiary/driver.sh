#!/usr/bin/env bash
# Driver for FeelingsDiary on an Android emulator (Windows host, Git Bash).
# Usage: .claude/skills/run-feelingsdiary/driver.sh <command> [args]   (run from the repo root)
# Commands: setup | boot | build | install | launch | ss <name> | ui | tap <x> <y> | text <s> |
#           key <KEYCODE> | home | drawer | logcat | stop
set -euo pipefail
export MSYS_NO_PATHCONV=1 # otherwise Git Bash rewrites /sdcard/... into C:/Program Files/Git/sdcard/...

ROOT="$(git rev-parse --show-toplevel)"
AVD="${AVD:-FeelingsDiary_API37}"
IMAGE="system-images;android-37.0;google_apis;x86_64" # matches targetSdk 37
PKG="com.wolf.feelingsdiary"
SHOTS="${SHOTS:-$ROOT/build/run-shots}"

# sdk.dir from local.properties ("C\:\\Users\\..." -> "C:/Users/...")
sdk_dir() {
    local raw
    raw=$(grep '^sdk.dir=' "$ROOT/local.properties" 2>/dev/null | cut -d= -f2-) || true
    [ -n "$raw" ] || raw="${ANDROID_HOME:-$LOCALAPPDATA/Android/Sdk}"
    # local.properties has CRLF line endings; '#' as sed delimiter avoids escaping slashes.
    printf '%s' "$raw" | tr -d '\r' | sed -e 's#\\:#:#g' -e 's#\\\\#/#g' -e 's#\\#/#g'
}
SDK="$(sdk_dir)"
ADB="$SDK/platform-tools/adb.exe"
EMU="$SDK/emulator/emulator.exe"
CLT="$SDK/cmdline-tools/latest/bin"

jdk() {
    # shellcheck source=/dev/null
    source "$ROOT/scripts/select-jdk.sh" >/dev/null
}

# Serial of the emulator running $AVD (other emulators may run in parallel, e.g. from Android Studio).
serial() {
    local s
    for s in $("$ADB" devices | awk '/^emulator-[0-9]+\tdevice/ {print $1}'); do
        if [ "$("$ADB" -s "$s" emu avd name 2>/dev/null | head -1 | tr -d '\r')" = "$AVD" ]; then
            echo "$s"
            return 0
        fi
    done
    return 1
}

dev() {
    local s
    s=$(serial) || {
        echo "✗ Emulator $AVD not running – run: driver.sh boot" >&2
        exit 1
    }
    "$ADB" -s "$s" "$@"
}

cmd_setup() {
    if [ ! -f "$CLT/avdmanager.bat" ]; then # -x is false for .bat files in Git Bash
        echo "→ installing cmdline-tools"
        local tmp name sha
        # Windows-style path: with MSYS_NO_PATHCONV, native tools (curl.exe, python) can't resolve /tmp/...
        tmp=$(cygpath -m "$(mktemp -d)")
        curl -fsSL https://dl.google.com/android/repository/repository2-3.xml -o "$tmp/repo.xml"
        # The "latest" channel entry: file name + sha1 of the Windows zip.
        read -r name sha < <(python -I -c '
import html,re,sys
s=open(sys.argv[1],encoding="utf-8").read()
m=re.search(r"<remotePackage path=\"cmdline-tools;latest\">(.*?)</remotePackage>",s,re.S).group(1)
a=re.search(r"<checksum type=\"sha1\">([0-9a-f]+)</checksum>\s*<url>(commandlinetools-win[^<]+)</url>",m)
print(a.group(2),a.group(1))' "$tmp/repo.xml")
        curl -fsSL -o "$tmp/clt.zip" "https://dl.google.com/android/repository/$name"
        echo "$sha  $tmp/clt.zip" | sha1sum -c -
        python -I -c 'import zipfile,sys;zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$tmp/clt.zip" "$tmp/unz"
        mkdir -p "$SDK/cmdline-tools"
        mv "$tmp/unz/cmdline-tools" "$SDK/cmdline-tools/latest"
        rm -rf "$tmp"
    fi
    if [ ! -d "$SDK/system-images/android-37.0/google_apis/x86_64" ]; then
        echo "→ installing $IMAGE (≈1.5 GB download, 5.3 GB unpacked)"
        jdk
        # sdkmanager is deprecated and forwards to the new android CLI; call that directly, without metrics.
        "$CLT/android.exe" --no-metrics --sdk="$SDK" sdk install "system-images/android-37.0/google_apis/x86_64"
    fi
    if ! "$EMU" -list-avds | tr -d '\r' | grep -qx "$AVD"; then
        echo "→ creating AVD $AVD"
        jdk
        echo no | "$CLT/avdmanager.bat" create avd -n "$AVD" -k "$IMAGE" -d pixel_8 >/dev/null
    fi
    # avdmanager (cmdline-tools 23) writes disk.dataPartition.path=<temp>: /data then lives in a temp file
    # and is wiped on every emulator start (app uninstalled, database gone). Drop it -> persistent userdata.
    local cfg="$HOME/.android/avd/$AVD.avd/config.ini"
    if grep -q '^disk.dataPartition.path=<temp>' "$cfg" 2>/dev/null; then
        sed -i '/^disk.dataPartition.path=<temp>/d' "$cfg"
        echo "→ made /data persistent ($cfg)"
    fi
    "$EMU" -accel-check | tail -1
    echo "✓ setup done (AVD $AVD)"
}

cmd_boot() {
    if s=$(serial); then
        echo "✓ already running: $s"
        return
    fi
    mkdir -p "$ROOT/build"
    # -no-snapshot = real cold boot. With quickboot (-no-snapshot-save alone) the emulator restores the old
    # snapshot *including /data*, silently uninstalling the app and wiping its database on every restart.
    nohup "$EMU" -avd "$AVD" -no-snapshot -no-boot-anim -gpu auto >"$ROOT/build/emulator.log" 2>&1 &
    echo "→ booting $AVD (log: build/emulator.log)"
    local i
    for i in $(seq 1 120); do
        if s=$(serial) && [ "$("$ADB" -s "$s" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = "1" ]; then
            echo "✓ booted: $s (~$((i * 3)) s)"
            return
        fi
        sleep 3
    done
    echo "✗ boot timed out, see build/emulator.log" >&2
    exit 1
}

cmd_build() {
    jdk
    (cd "$ROOT" && ./gradlew -q assembleDebug)
    echo "✓ $ROOT/app/build/outputs/apk/debug/app-debug.apk"
}

cmd_install() { dev install -r "$ROOT/app/build/outputs/apk/debug/app-debug.apk"; }

# True if the current screen is (almost) one colour: samples the decompressed PNG pixel data.
screen_blank() {
    dev exec-out screencap -p | python -I -c '
import struct,sys,zlib
d=sys.stdin.buffer.read(); i=8; idat=b""
while i<len(d):
    n=struct.unpack(">I",d[i:i+4])[0]
    if d[i+4:i+8]==b"IDAT": idat+=d[i+8:i+8+n]
    i+=12+n
sys.exit(0 if len(set(zlib.decompress(idat)[::997]))<20 else 1)'
}

# Starts the app and waits until it shows content. Right after boot the launcher can come up *after* our
# start and push the app into the background, and the first frames are just the dark window background
# while the settings load - so retry the start until a text node of our package is on screen.
cmd_launch() {
    local i
    if ! dev shell pm path "$PKG" >/dev/null 2>&1; then
        echo "✗ $PKG not installed – run: driver.sh build && driver.sh install" >&2
        exit 1
    fi
    for i in $(seq 1 30); do
        if ! dev shell dumpsys window | grep -m1 mCurrentFocus | grep -q "$PKG"; then
            dev shell am start -n "$PKG/.MainActivity" >/dev/null 2>&1
        fi
        dev shell uiautomator dump /sdcard/ui.xml >/dev/null 2>&1 || true
        # The accessibility tree is ready before the first frame is drawn (after a cold boot by several
        # seconds), so also require a screenshot that is not one flat colour.
        if dev exec-out cat /sdcard/ui.xml | grep -q "text=\"[^\"]\+\"[^>]*package=\"$PKG\"" && ! screen_blank; then
            echo "✓ $PKG shows content (~${i} s)"
            return
        fi
        sleep 1
    done
    echo "✗ $PKG shows no content after 30 s – check: driver.sh logcat" >&2
    exit 1
}

cmd_ss() {
    mkdir -p "$SHOTS"
    local f="$SHOTS/${1:-shot}.png"
    dev exec-out screencap -p >"$f"
    echo "$f"
}

# Visible texts / content descriptions with bounds; tap the centre of a bounds box.
cmd_ui() {
    dev shell uiautomator dump /sdcard/ui.xml >/dev/null
    # The Windows console is cp1252; emoji (e.g. "👥 People") would crash print() without UTF-8 mode.
    # (-I ignores PYTHONIOENCODING, so it has to be the -X utf8 flag.)
    dev exec-out cat /sdcard/ui.xml | python -I -X utf8 -c '
import html,re,sys
for m in re.finditer(r"<node [^>]*>",sys.stdin.read()):
    n=m.group(0)
    g=lambda k:(re.search(" "+k+r"=\"([^\"]*)\"",n) or [None,""])[1]
    t,d=html.unescape(g("text")),html.unescape(g("content-desc"))
    if t or d:
        x1,y1,x2,y2=map(int,re.findall(r"\d+",g("bounds")))
        print("%-40r %-40r tap %d %d" % (t,d,(x1+x2)//2,(y1+y2)//2))'
}

cmd_tap() { dev shell input tap "$1" "$2"; }
cmd_text() { dev shell input text "${1// /%s}"; }
cmd_key() { dev shell input keyevent "$1"; }
cmd_home() { dev shell input keyevent KEYCODE_HOME; }
cmd_drawer() {
    cmd_home
    sleep 1
    dev shell input swipe 540 2000 540 600 300
    sleep 1
}
cmd_logcat() { dev logcat -d --pid="$(dev shell pidof "$PKG" | tr -d '\r')" | tail -50; }
# "emu kill" is a hard power-off: without sync the guest's unflushed writes (fresh install, DB rows) are lost.
cmd_stop() {
    dev shell sync
    sleep 1
    dev emu kill
}

c="${1:-}"
shift || true
case "$c" in
    setup | boot | build | install | launch | ss | ui | tap | text | key | home | drawer | logcat | stop) "cmd_$c" "$@" ;;
    *)
        sed -n '2,5p' "$0"
        exit 2
        ;;
esac
