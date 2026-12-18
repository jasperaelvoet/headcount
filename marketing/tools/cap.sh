# Store screenshot capture on the iPhone 18 Pro Max simulator. source cap.sh
# S: a work folder holding group/<photo> and store/<recording>.  ADM: the agent-device command bound to the simulator.
S=${S:?set S to the work folder}
ADM=${ADM:-agent-device}
BID=com.jasperaelvoet.headcount
W() { perl -e "select(undef,undef,undef,$1)"; }
launch() { local ex=$1; shift; local x=(); for a in "$@"; do x+=(--launch-args "$a"); done
  $ADM open $BID --relaunch --launch-args -demoImage --launch-args $S/group/${IMG:-tall.jpg} --launch-args -demoRecording --launch-args $S/store/${REC:-tall.json} --launch-args -expected --launch-args $ex "${x[@]}" >/dev/null; }
shot() { mkdir -p $S/store/${RAW:-raw}; $ADM screenshot $S/store/${RAW:-raw}/$1.png --pixel-density 3 >/dev/null; }
tap() { $ADM find "$1" click 2>&1 | tail -1; }
snap() { $ADM snapshot -i 2>&1 | head -${1:-60}; }
