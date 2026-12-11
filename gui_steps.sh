# What tools/ci/mac.sh does to the window once it is up, apart so a run can
# be given other clicks: /tmp/click X Y and /tmp/key CODE, in screen points.
/tmp/key 49 # Space
sleep 5
screencapture -x "$out/screen-playing.png"
