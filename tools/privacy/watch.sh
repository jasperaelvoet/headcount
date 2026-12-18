#!/bin/zsh
# Evidence that a count stays on the device and leaves nothing behind. Simulator only: it reads the app's
# process and data folder from the Mac. Source it, then call the steps around a count you drive by hand
# or with agent-device:
#
#   source tools/privacy/watch.sh <simulator id> <output folder>
#   net_start      begin recording every network socket and byte of the app (call after launch)
#   mark <label>   record the files in the app's data folder and the objects in its memory
#   net_stop       stop recording and print what the app sent or received
#   report         compare the marks
D=$1; OUT=$2; BID=com.jasperaelvoet.headcount; mkdir -p $OUT
pid() { pgrep -f "$D/data/Containers/Bundle/Application/.*/HeadCount.app/HeadCount" | head -1 }
box() { xcrun simctl get_app_container $D $BID data }
net_start() {
  local p=$(pid); echo "watching pid $p"
  : > $OUT/sockets.log; : > $OUT/nettop.log; : > $OUT/samples.log
  ( while kill -0 $p 2>/dev/null && [[ ! -e $OUT/stop ]]; do
      lsof -a -p $p -i -n -P 2>/dev/null | tail -n +2 >> $OUT/sockets.log
      echo . >> $OUT/samples.log
      perl -e 'select(undef,undef,undef,0.2)'
    done ) >/dev/null 2>&1 &!
  # One line per network flow of the app, with its byte counts. No flows, no lines.
  ( while kill -0 $p 2>/dev/null && [[ ! -e $OUT/stop ]]; do nettop -P -x -L 1 -p $p 2>/dev/null | tail -n +2 >> $OUT/nettop.log; echo n >> $OUT/samples.log; done ) >/dev/null 2>&1 &!
}
net_stop() {
  touch $OUT/stop; perl -e 'select(undef,undef,undef,1.5)'
  echo "socket checks: $(grep -c '^\.' $OUT/samples.log), internet sockets seen: $(sort -u $OUT/sockets.log | grep -c .)"; sort -u $OUT/sockets.log | head
  echo "traffic checks: $(grep -c '^n' $OUT/samples.log), flows seen: $(grep -c . $OUT/nettop.log)"
  awk -F, '{i+=$5; o+=$6} END {print "bytes in " i+0 ", bytes out " o+0}' $OUT/nettop.log
  /bin/rm -f $OUT/stop
}
mark() {
  local b=$(box) p=$(pid)
  ( cd $b && find . -type f -not -name '.com.apple.mobile_container_manager.metadata.plist' -print0 | xargs -0 shasum -a 256 2>/dev/null | sed -E 's/^([0-9a-f]{64})  (.*)$/\2  \1/' | sort ) > $OUT/files_$1.txt
  : > $OUT/heap_$1.txt; [[ -n $p ]] && heap $p 2>/dev/null > $OUT/heap_$1.txt
  [[ -n $p ]] && footprint $p 2>/dev/null | grep -E "phys_footprint:|IOSurface|CoreAnimation|MALLOC_LARGE" | head -5 > $OUT/mem_$1.txt
  echo "$1: $(grep -c . $OUT/files_$1.txt) files | scans $(count $1 'ScanModel') | people lists $(count $1 'Swift._ContiguousArrayStorage<HeadCountCore.Person>') | face sightings $(count $1 'Swift._ContiguousArrayStorage<HeadCountCore.Sighting>') | tracks $(count $1 'Swift._ContiguousArrayStorage<HeadCountCore.HeadCounter.Track>') | face engines $(count $1 'FaceEngine') | number arrays $(count $1 'Swift._ContiguousArrayStorage<Swift.Float>') | images $(count $1 'CGImage') | memory $(awk '/phys_footprint:/ {print $2, $3}' $OUT/mem_$1.txt)"
}
# Number of live objects of a class in a heap listing.
count() { awk -v pat="^($2)$" '$1 ~ /^[0-9]+$/ && $4 ~ pat {n+=$1} END {print n+0}' $OUT/heap_$1.txt }
report() {
  local first=$(ls -tr $OUT/files_*.txt | head -1)
  for f in $(ls -tr $OUT/files_*.txt | tail -n +2); do echo "== files changed, ${first:t:r} -> ${f:t:r}"; diff $first $f | grep '^[<>]' | cut -c1-150; done
}
