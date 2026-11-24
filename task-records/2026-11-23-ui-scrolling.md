# UI scrolling and audio playlist reveal

The audio drawer reset its offset to zero on opening. Wheel handlers assigned
offsets directly, producing one abrupt movement per event. The audio timer used
fixed 60 Hz, independently of display refresh, while its static visual background
shared mpv's manual-redraw limiter. Cover clipping also invalidated thumbnail
pixels at every fractional scroll position despite the atlas already clipping.

Implemented shared bounded 220 ms additive quintic scrolling, current-row reveal
on each audio playlist opening, visible-row iteration/cached filtering, offscreen
drawer preparation, and thumbnail atlas clipping/upload reuse. Audio info, EQ,
lyrics, image/video info, searchable lists and overflowing context menus share
the trajectory. A single presentation owner arbitrates camera/UI leases and
retains real display Hz separately; playing video keeps its timing unchanged.

Validation: `python -X utf8 portable_config/tests/ui-scrolling.py --output
portable_config/cache/runtime/ui-scrolling`. It creates fixtures and isolated
players; it never controls the user's player. Lua unit checks cover overlapping
impulses, reversal, bounds, reset and 30/60/120/144 Hz sampling equivalence.
Integration checks passed: current queue row reveal/reopen, scroll/reversal,
displayed-row clicks, audio/video/image info, EQ, searchable/context menus,
covered MP3 playlist, unchanged playing-video override, image zoom restoration,
and absence of Lua errors. Lyrics share the tested trajectory but did not receive
a dedicated real-media lyric interaction test.

On this 60 Hz / 200% DPI desktop, the original 100 px wheel movement had only
two observed states (0 and 100). The final run observed 15 audio scroll states,
14 video info states, 15 image info states and 16 searchable-list states.
Audio drawer render median/max was initially 9.116/17.874 ms; the final run was
8.146/9.861 ms. These are separate noisy runs, not a hardware benchmark.
Cover scrolling median fell from 14.608 to 11.155 ms after removing redundant
source cropping; the final maximum was 20.959 ms. Occasional budget overruns
remain possible; do not claim universally drop-free output under load.

Actual PrintWindow captures observed four distinct drawer positions in one run.
The final run did not resolve the moving edge (GPU capture variability and
roughly 60–100 ms full-window capture costs). This is explicitly reported, not
treated as evidence of 60 fps presentation. Sustained gaming contention and
real 120/144 Hz presentation are not verified. Screenshots/logs/reports stay in
ignored runtime output. No commit or push was requested.
