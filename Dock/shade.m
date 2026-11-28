// Dimming the windows under the focused one (NORMessageShade), as HazeOver does: one window of the
// Dock's a display, black at the opacity noren asks for, ordered just under the focused window, so
// every window under that one, and the desktop, shows darker. An app's own windows cannot be put
// under another app's; the Dock's can. It changes at once with focus, which changes all day, and
// goes when noren does, and as the window it is under leaves the screen on a workspace switch:
// a shade left under a hidden window would dim the whole workspace shown.
#import "shade.h"

#import "glide.h"

// The most displays shaded
enum { kMostDisplays = 16 };

typedef struct {
  uint32_t window;
  CGContextRef context;
  CGRect frame;
} Shade;

static Shade gShades[kMostDisplays];
static uint32_t gShadeCount;
static float gOpacity;
// The window the shades are under, 0 for none
static uint32_t gUnder;
static dispatch_queue_t gQueue;
// Watching noren's process, to take the shades away when it ends
static dispatch_source_t gNorenExit;
static pid_t gNoren;

static void ReleaseShades(void) {
  gUnder = 0;
  for (uint32_t i = 0; i < gShadeCount; i++) {
    NORDrawnWindowRelease(gShades[i].window, gShades[i].context);
  }
  gShadeCount = 0;
}

// The shades for the displays now, at `opacity`, made again when either changed
static void Fit(float opacity) {
  CGDirectDisplayID displays[kMostDisplays];
  uint32_t count = 0;
  if (CGGetActiveDisplayList(kMostDisplays, displays, &count) != kCGErrorSuccess) count = 0;
  BOOL same = count == gShadeCount && opacity == gOpacity;
  for (uint32_t i = 0; same && i < count; i++) {
    same = CGRectEqualToRect(CGDisplayBounds(displays[i]), gShades[i].frame);
  }
  if (same) return;
  ReleaseShades();
  gOpacity = opacity;
  for (uint32_t i = 0; i < count; i++) {
    CGRect frame = CGDisplayBounds(displays[i]);
    CGContextRef context = NULL;
    // One pixel a point: it is one flat color
    uint32_t window = NORDrawnWindowCreate(frame, 1, 0, 0, &context);
    if (!window) continue;
    CGContextSetRGBFillColor(context, 0, 0, 0, opacity);
    CGContextFillRect(context, (CGRect){CGPointZero, frame.size});
    CGContextFlush(context);
    gShades[gShadeCount++] = (Shade){window, context, frame};
  }
}

static void FollowNoren(pid_t pid) {
  if (pid == gNoren && gNorenExit) return;
  if (gNorenExit) dispatch_source_cancel(gNorenExit);
  gNoren = pid;
  gNorenExit = dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid,
                                      DISPATCH_PROC_EXIT, gQueue);
  dispatch_source_set_event_handler(gNorenExit, ^{
    ReleaseShades();
    dispatch_source_cancel(gNorenExit);
    gNorenExit = nil;
  });
  dispatch_resume(gNorenExit);
}

void NORShadeStart(dispatch_queue_t queue) { gQueue = queue; }

void NORShadeUnder(NORShade shade) {
  if (!gQueue) return;
  FollowNoren(shade.pid);
  // A window hidden in a corner: focus was read during a workspace switch
  if (!shade.window || shade.opacity <= 0 || !NORWindowShown(shade.window)) {
    ReleaseShades();
    return;
  }
  Fit(shade.opacity);
  gUnder = shade.window;
  for (uint32_t i = 0; i < gShadeCount; i++) {
    NORDrawnWindowOrderUnder(gShades[i].window, shade.window);
  }
}

void NORShadeLayout(NSData *frames) {
  if (!gUnder) return;
  const NORFrame *each = frames.bytes;
  for (NSUInteger i = 0; i < frames.length / sizeof(NORFrame); i++) {
    // Left for a corner: noren names the new workspace's focused window once AeroSpace has one
    if (each[i].window == gUnder && each[i].kind == NORFrameLeave) {
      ReleaseShades();
      return;
    }
  }
}
