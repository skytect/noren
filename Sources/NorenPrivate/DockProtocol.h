// What the noren app, its bundled AeroSpace and its Dock payload (Dock/payload.m) say to each other
// about windows, over two CFMessagePorts in the user's session. A message's data is an array of
// uint32_t window server ids (CGWindowID), but NORMessageMove's, one NORMove, NORMessageLayout's,
// an array of NORFrame, and NORMessageShade's, one NORShade. Only AeroSpace waits for a reply, to NORMessageLayout.
#ifndef NOREN_DOCK_PROTOCOL_H
#define NOREN_DOCK_PROTOCOL_H

#include <CoreFoundation/CoreFoundation.h>

// The payload's port, in the Dock: noren's messages to the payload arrive here
#define NOR_DOCK_PORT "local.noren.dock"
// noren's port: the payload's NORMessageHeld arrives here. The payload hides no window while it is
// gone.
#define NOR_APP_PORT "local.noren.app"

typedef CF_ENUM(SInt32, NORMessage) {
  NORMessageHeld = 1,  // payload to noren: these new windows are hidden until noren says otherwise
  NORMessageShow = 2,  // noren to payload: show these at once, if hidden
  NORMessageReveal = 3,  // noren to payload: fade these in over NOR_FADE, if hidden
  NORMessageMove = 4,    // noren to payload: move a window (Ctrl+drag)
  NORMessageBelow = 5,   // noren to payload: put these under the other windows
  NORMessageNormal = 6,  // noren to payload: bring these back among the others
  NORMessageLayout = 7,  // AeroSpace to payload: these windows are about to get these frames
  NORMessageShade = 8,   // noren to payload: dim the windows under this one
  NORMessagePlace = 9,   // noren to payload: show these at once when where AeroSpace put them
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
