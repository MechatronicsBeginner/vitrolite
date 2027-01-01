#!/bin/bash
# Fast local check without a Mac: runs the engine tests, then type-checks every
# screen against small stand-ins for Apple's frameworks. Prints only problems.
#   Tools/check.sh          everything
#   Tools/check.sh types    types only (a few seconds)
# The stand-ins catch wrong names, types and arguments in our own code. They do not
# prove Apple's real API agrees, so a green Mac build is still required before "done".
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

if [ -z "${IN_BOX:-}" ] && ! command -v swiftc >/dev/null; then
  # No Swift here: put Ubuntu 26.04, which packages it, in a contained folder. About 3 minutes, once.
  BOX="${SWIFT_BOX:-/opt/swift-box}"
  # Mounts can vanish between runs while the folder stays, and swiftc cannot start without /proc.
  mount_box() {
    mountpoint -q "$BOX/proc" || mount -t proc proc "$BOX/proc"
    mountpoint -q "$BOX/dev" || mount --bind /dev "$BOX/dev"
  }
  if [ ! -x "$BOX/usr/bin/swiftc" ]; then
    echo "Installing Swift in $BOX (first run only)"
    { apt-get update; apt-get install -y debootstrap
      S=/usr/share/debootstrap/scripts; [ -e $S/resolute ] || ln -s gutsy $S/resolute
      debootstrap --variant=minbase --components=main,universe resolute "$BOX" http://archive.ubuntu.com/ubuntu
      cp /etc/resolv.conf "$BOX/etc/"; mount_box
      chroot "$BOX" env http_proxy="${http_proxy:-}" https_proxy="${https_proxy:-}" DEBIAN_FRONTEND=noninteractive \
        apt-get install -y --no-install-recommends swiftlang libc6-dev libstdc++-15-dev ca-certificates
    } >/tmp/swift-box.log 2>&1 || { tail -5 /tmp/swift-box.log; exit 1; }
  fi
  mount_box; mkdir -p "$BOX/repo"; mountpoint -q "$BOX/repo" || mount --bind "$ROOT" "$BOX/repo"
  exec chroot "$BOX" env IN_BOX=1 bash /repo/Tools/check.sh "$@"
fi

cd "$ROOT"
OUT=/tmp/vitrolite-check; mkdir -p $OUT/mod; rm -rf $OUT/src; mkdir -p $OUT/src
for m in CoreLocation CoreSpotlight UIKit MapKit SwiftUI AppIntents ActivityKit WidgetKit UserNotifications BackgroundTasks; do
  f=Tools/AppleStubs/$m.swift
  [ $OUT/mod/$m.swiftmodule -nt $f ] || swiftc -emit-module -parse-as-library -swift-version 5 -module-name $m $f -I $OUT/mod -o $OUT/mod/$m.swiftmodule
done
cp -r Vitrolite/{App,Map,Screens,Core,Widget,Intents} VitroliteWidget $OUT/src/
sed -i 's/@objc dynamic //; s/@objc //; s/#selector(\([a-z]*\))/Selector("\1")/' $OUT/src/Map/*.swift
# Apple's macros have no stand-ins.
sed -i '/^@AppIntent(/d' $OUT/src/Intents/*.swift
# The widget is built from its own folder, Core, and the files project.pbxproj shares with it.
typecheck() { # log file, sources
  local log="$1"; shift
  swiftc -typecheck -parse-as-library -swift-version 5 -I $OUT/mod "$@" 2>"$log" && return
  { grep -E "^/.*error:" "$log" || tail -5 "$log"; } | sed "s#$OUT/src/#Vitrolite/#; s#Vitrolite/VitroliteWidget#VitroliteWidget#" | sort -u | head -25; return 1
}
typecheck $OUT/types.log $OUT/src/{App,Map,Screens,Core,Widget,Intents}/*.swift & APP=$!
typecheck $OUT/widget.log $OUT/src/VitroliteWidget/*.swift $OUT/src/Core/*.swift $OUT/src/App/Palette.swift $OUT/src/Widget/{BoardView,RideView}.swift & WIDGET=$!
OK=1; wait $APP || OK=0; wait $WIDGET || OK=0
if [ $OK = 1 ]; then echo "types: ok"; else echo "types: FAILED"; exit 1; fi
[ "${1:-}" = types ] && exit 0
if swift test --scratch-path $OUT/build >$OUT/test.log 2>&1; then grep "Executed" $OUT/test.log | tail -1 | xargs echo "tests:"; else
  { grep -E "error:" $OUT/test.log || tail -5 $OUT/test.log; } | sort -u | head -25; echo "tests: FAILED"; exit 1; fi
