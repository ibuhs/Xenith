# The tests of run.sh: go <name> <harness commands>. Keys: 27 Escape, 13 Return, 286 F5. In a 320x200 picture ScummVM's
# menu has Save at 160,62, Return to Launcher at 160,168 and Quit at 160,186; its list of saves has Save at 267,167.
SKIP_QUEEN=(run 120 key 27 run 60 key 27 run 300 key 27 run 1000 key 27 run 60 key 27 run 60 key 27 run 60 key 27 run 60 key 27 run 60 key 27 run 60 key 27 run 100)
P=scummvm_pointer_device

go detect detect "$SKY" detect "$QUEEN" detect "$LURE" detect "$HERE" detect "$G/none"
answered() { [ ! -f "$W/test/$1.txt" ] || [ "$(grep -c "$2" "$3")" = "$4" ] || { echo "== $1: $2 not $4 times"; FAILED=1; }; }
answered detect "^sky:sky" "$W/test/detect.txt" 1; answered detect "^queen:queen" "$W/test/detect.txt" 1; answered detect "^lure:lure" "$W/test/detect.txt" 2

# A finger: walks, takes a slot, types a name with capitals, saves; then the autosave, and Quit in the menu.
go queen-pointer opt $P=pointer load "$QUEEN" states "${SKIP_QUEEN[@]}" sound shot queen-room tap 160 100 run 100 changed 1 shot queen-walked \
  menu tap 160 62 run 60 tap 160 100 run 20 key 113,Q key 49,1 key 32,\  key 97,A run 10 shot queen-save tap 267 167 run 60 shot queen-saved \
  autosave menu tap 160 186 ended 300 unload

# Another process: goes on at the autosave; the mouse, Ctrl+F5, and Return to Launcher, which ends as well.
go queen-mouse opt $P=mouse opt scummvm_resume_autosave=enabled load "$QUEEN" run 200 shot queen-resumed mouse 60 130 lclick run 120 changed 1 shot queen-mouse \
  ctrl 286 run 30 shot queen-menu mouse 160 168 lclick ended 300 unload
# The pad moves the pointer.
go queen-pad opt $P=retropad opt scummvm_resume_autosave=enabled load "$QUEEN" run 200 shot pad-before pad 7 pad 7 pad 7 pad 5 pad 5 changed 0 shot pad-after unload

go sky opt $P=pointer load "$SKY" run 900 key 27 run 1200 sound shot sky-game run 60 menu shot sky-menu tap 160 186 ended 300 unload

# One process, one game after another, also unloaded before the first frame, and the same one twice.
go many opt $P=pointer load "$SKY" run 200 unload load "$QUEEN" run 200 shot many-queen unload load "$LURE" run 300 shot many-lure unload \
  load "$QUEEN" unload load "$SKY" run 300 shot many-sky unload load "$SKY" run 300 unload detect "$QUEEN" load "$QUEEN" run 200 unload

# .scummvm files, and a folder whose path is longer than the 200 signs the core once had room for.
LONG=$W/test/$(printf 'long-folder-name-%.0s' 1 2 3 4 5 6 7 8 9 10)/games; mkdir -p "$LONG"
cp -c -R "$QUEEN" "$LONG/queen"; cp -c -R "$LURE" "$LONG/lure"
printf 'queen:queen\r\n' > "$LONG/queen/The Queen.scummvm"; echo 'lure:lure#2' > "$LONG/lure/ega.scummvm"; echo 'monkey' > "$LONG/lure/wrong.scummvm"
go files opt $P=pointer load "$LONG/queen/The Queen.scummvm" run 200 unload load "$LONG/queen/queen.1c" run 100 unload load "$LONG/lure/ega.scummvm" run 300 shot lure-ega unload \
  try "$LONG/lure/wrong.scummvm" try "$HERE" try "$W/test/nothing-here" load "$LONG/lure" run 100 unload
answered files "Lure of the Temptress (EGA" "$SAVES/scummvm.ini" 1  # "#2" is the second one found

# error() in a game: a data file cut short. The app must go on, tell why, and start the next game.
mkdir -p "$W/test/broken"; cp "$SKY/sky.dnr" "$SKY/sky.cpt" "$W/test/broken/"; head -c 100000 "$SKY/sky.dsk" > "$W/test/broken/sky.dsk"
go broken load "$W/test/broken" ended 2000 unload load "$QUEEN" run 200 shot after-broken unload load "$W/test/broken" ended 2000 unload load "$SKY" run 200 unload

# No game: ScummVM's own launcher.
go launcher opt $P=pointer load - run 100 shot launcher unload
# The frontend stops for a while: the game's clock does too.
go pause load "$QUEEN" run 200 quiet 4 run 100 shot after-pause unload
# Nothing may pile up: twelve games in one process.
L=(load "$QUEEN" run 60 unload load "$LURE" run 60 unload load "$SKY" run 60 unload)
go again opt $P=pointer "${L[@]}" "${L[@]}" "${L[@]}" "${L[@]}"
