// What the noren app, its bundled AeroSpace and its Dock payload (Dock/payload.m) say to each other
// about windows, over two CFMessagePorts in the user's session. A message's data is an array of
// uint32_t window server ids (CGWindowID), but NORMessageMove's, one NORMove, NORMessageLayout's,
// an array of NORFrame, NORMessageShade's, one NORShade, NORMessageEngine's, noren's pid (int32_t),
// NORMessageCommit's, one NORCommit followed by its NOROps and NORDecorations, and
// NORMessageFacts', an array of NORFact. Only AeroSpace waits for a reply, to NORMessageLayout.
#ifndef NOREN_DOCK_PROTOCOL_H
#define NOREN_DOCK_PROTOCOL_H

#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>

// The payload's port, in the Dock: noren's messages to the payload arrive here
#define NOR_DOCK_PORT "local.noren.dock"
// noren's port: the payload's NORMessageHeld arrives here. The payload hides no window while it is
// gone. A build of the payload for a test beside the running one may name another.
#ifndef NOR_APP_PORT
#define NOR_APP_PORT "local.noren.app"
#endif

typedef CF_ENUM(SInt32, NORMessage) {
  NORMessageHeld = 1,  // payload to noren: these new windows are hidden until noren says otherwise
  NORMessageShow = 2,  // noren to payload: show these at once, if hidden
  NORMessageReveal = 3,   // noren to payload: fade these in over NOR_FADE, if hidden
  NORMessageMove = 4,     // noren to payload: move a window (Ctrl+drag)
  NORMessageBelow = 5,    // noren to payload: put these under the other windows
  NORMessageNormal = 6,   // noren to payload: bring these back among the others
  NORMessageLayout = 7,   // AeroSpace to payload: these windows are about to get these frames
  NORMessageShade = 8,    // noren to payload: dim the windows under this one
  NORMessagePlace = 9,    // noren to payload: show these at once when where AeroSpace put them
  NORMessageEngine = 10,  // noren to payload: noren's engine places windows, until its pid ends (0: stops now)
  NORMessageCommit = 11,  // noren to payload: one display frame's window changes, applied together
  NORMessageFacts = 12,   // payload to noren, with the engine on: what the window server said
  NORMessageHello = 13,   // payload to noren: loaded into a Dock, its engine path off until turned on
};

// The window to dim the others under (0: none, and nothing is dimmed), how dark (0 to 1), and
// noren's pid: the dimming goes when noren does
typedef struct {
  uint32_t window;
  float opacity;
  int32_t pid;
} NORShade;

// A window to move, and where its top-left corner goes, in the window server's global coordinates
// (the main screen's top-left corner at 0, y down)
typedef struct {
  uint32_t window;
  double x;
  double y;
} NORMove;

// How a window gets the frame AeroSpace gives it
typedef CF_ENUM(uint16_t, NORFrameKind) {
  NORFrameTile = 0,   // laid out where it is shown: it glides there
  NORFrameEnter = 1,  // back from a corner on a workspace switch: it pans in
  NORFrameLeave = 2,  // hidden in a corner on a workspace switch: it pans out
};

// A window and the frame AeroSpace is about to give it, in the same coordinates as NORMove's. A
// width and height of 0 keep the window's own size. `direction` is 1 for a switch forward in the
// workspaces' order (the windows slide left), -1 backward, 0 for no switch.
typedef struct {
  uint32_t window;
  NORFrameKind kind;
  int16_t direction;
  double x;
  double y;
  double width;
  double height;
} NORFrame;

// What a NOROp changes about its window; each change reads only its own fields
typedef CF_OPTIONS(uint16_t, NOROpChange) {
  NOROpMove = 1 << 0,     // its top-left goes to `origin`, moved by the window server
  NOROpAlpha = 1 << 1,    // its system alpha, the window server's own factor, goes to `alpha`
  NOROpEvents = 1 << 2,   // clicks, scrolls and hovers go through it when `passThrough` is 1
  NOROpOrder = 1 << 3,    // ordered `order` against `relative`
  NOROpPresent = 1 << 4,  // seen at `presented`: its cover there if it has one, else its transform
  NOROpCover = 1 << 5,    // a still capture of it as it is now covers it, and it goes to alpha 0;
                          // presented up to `reach` without stretching
  NOROpUncover = 1 << 6,  // its cover comes down, the window taking the cover's alpha
  NOROpCoverAlpha = 1 << 7,  // its cover shows `coverAlpha` of itself over the window: under 1,
                             // the window shows through, at `presented` scaled down only
  NOROpKeep = 1 << 8,        // a capture of it as it is now is kept, to show it closing
};

// A change to one window in a NORMessageCommit, in the same coordinates as NORMove's. Every op of
// one commit is applied in one window server transaction, so they show in the same frame; a
// cover goes up before the transaction and comes down after it. A `presented` of zero size shows
// the window as it is: its transform cleared. A transform only scales down.
typedef struct {
  uint32_t window;
  NOROpChange changes;
  int16_t order;      // 1 above `relative`, -1 below it, 0 out of the screen
  uint32_t relative;  // 0: the top or bottom of the window's level
  float alpha;
  float coverAlpha;
  uint32_t passThrough;
  CGPoint origin;
  CGRect presented;
  CGSize reach;
} NOROp;

// A shape the Dock draws in a commit's transaction, with its windows (NorenCore's Decoration): a
// rounded rectangle at `frame`, filled, or ringed `width` wide inside it, its colours (sRGB, 0 to
// 1) running from `start` at `gradient`'s top-left to `end` at its bottom-right, ordered just above
// (`order` 1) or below (-1) the window `relative`. Both rects are in NORMove's coordinates.
typedef struct {
  CGRect frame;
  CGRect gradient;
  float start[4];
  float end[4];
  float radii[4];  // top-left, top-right, bottom-left, bottom-right
  float width;     // 0: filled
  uint32_t relative;
  int16_t order;
} NORDecoration;

// NORMessageCommit's data: this, then `ops` NOROps, then `decorations` NORDecorations. The
// decorations are every one shown after the commit: those of the last commit not among them go.
typedef struct {
  uint32_t ops;
  uint32_t decorations;
} NORCommit;

// What the window server said about a window
typedef CF_ENUM(uint16_t, NORFactKind) {
  NORFactCreated = 0,    // it was made (notification 1325)
  NORFactDestroyed = 1,  // it is gone (1326); `frame` is zero
};

typedef CF_OPTIONS(uint16_t, NORFactFlags) {
  NORFactDocument = 1 << 0,  // a standalone document window, not a sheet, panel or child
  NORFactHidden = 1 << 1,    // the payload hid it as it was made: alpha 0, clicks through it
};

// A NORMessageFacts entry: `frame` is the window's, in NORMove's coordinates, when the payload
// heard of it. The payload sends what it heard in batches, as soon as it can. Moves and sizes noren
// hears itself (Dock/engine.m says why).
typedef struct {
  uint32_t window;
  NORFactKind kind;
  NORFactFlags flags;
  CGRect frame;
} NORFact;

// noren's user defaults key (domain local.noren) saying whether windows move with motion: they
// glide to new frames, grow in as they appear and fade out as they close. Missing, they do. noren
// posts the distributed notification NOR_MOTION_CHANGED after changing it.
#define NOR_MOTION_KEY "motion"
#define NOR_MOTION_CHANGED "local.noren.motion"

// How long the payload keeps a window hidden at most, in seconds: it shows the window itself after
// this
#define NOR_HOLD_LIMIT 1.0
// How long a reveal's fade takes, in seconds
#define NOR_FADE 0.1
// The glide's spring response, in seconds: a glide is all but over this long after it starts
#define NOR_GLIDE_RESPONSE 0.12

#endif
