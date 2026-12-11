// Window motion, the way yabai animates windows (window_manager_animate_window_list_async in
// src/window_manager.c, do_window_swap_proxy_in and _out in src/osax/payload.m). Before AeroSpace
// moves a window, a window of the Dock's, the cover, takes a still capture of it and its place,
// one above it in its window group, and the real window's system alpha goes to 0. AeroSpace then
// moves the real window, and the cover's transform carries the capture from the old frame to the
// new one on a critically damped spring. The capture is never stretched: the cover is as large as
// the larger of the two frames, the capture at its top-left and the rest the colour at the
// window's edge, and it is clipped to the frame it shows (SLSSetWindowClipShape, in the cover's
// own coordinates), so a window making room shows its content cut, not squashed, as it does once
// its app has drawn it at its new size. Only a cover aimed further than it reaches stretches. The
// spring has no overshoot, and a new target for a window still gliding re-aims its cover from
// where it is, its velocity kept. The real window shows again only once it is where its cover
// shows it, however long its app takes to be moved there (up to kCoverLimit): shown sooner, it
// would show where it was, or leave its place empty while an app slow to answer Accessibility is
// still being asked to move it. It is there once its top-left is, and the settled cover then goes
// on to its size, if that is another: an app may round the size it is given (a terminal, to whole
// cells). Not on to its top-left: Accessibility sets a frame in steps (size, position, size
// again), and the steps between are no place to aim at. Then the real window shows again, and a
// moment later the cover goes.
//
// AeroSpace lays out every window on every refresh, mostly to where it already is. A window glides
// only when its target differs from the one it was given last, and only on screen. A workspace
// switch has AeroSpace hide the old workspace's windows in a corner and bring the new one's back:
// the screen pans, as Spaces do. The windows leaving slide off it by its width, the way the switch
// goes, and the ones coming slide in from the other side, all on the same spring; a cover shows its
// window where it belongs while the app is still being asked to move it, which may take a moment.
// A window leaving shows again only once it is off the screen, however long its app takes to be
// moved there (up to kCoverLimit): shown sooner, it would flash where it was.
// The windows panning across a screen are one strip: each is as far from its target across, and
// as fast, as the others, and critically damped springs alike so follow one path. A switch while
// one pans goes on with the strip rather than starting anew: every window in it is aimed a screen's
// width on from its target (or, for one coming back, at its frame), keeping where it is and its
// speed, and the windows coming in join the strip there, next to the ones going. So steps pressed
// quickly pan as one, and a step back turns the strip round from its speed.
// A window hidden in a corner cannot be captured (the window server gives the sliver on screen), so
// each window's latest capture is kept (gShots, the kShotsKept latest), and a window panning in
// shows the one taken as it last left or moved. One with none, none being kept since the Dock
// started, is panned in itself, live: hidden until its app has it where AeroSpace put it, then shown
// there through a transform that carries it in from the side. Not sooner: the window server shifts a
// window's transform along with the window when its app moves it, so a move during the pan would
// jump it.
//
// A window closing leaves its last image behind, which shrinks a little and fades out, quicker than
// a window grows in. The window server says a window is gone (notification 1326) only once it is:
// nothing is left to capture or ask where it was. So the latest capture is kept with the frame it
// was taken at, taken again as each glide ends and as each new window has shown, and a window
// closes this way only while that capture is of where AeroSpace last put it. Every window moves at
// once while motion is off: noren's setting (NOR_MOTION_KEY), or Reduce Motion.
//
// No cover outlives kCoverLimit: it goes then, whatever else happened, and its window shows.
#import "glide.h"

#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

#import "DockProtocol.h"

// A glide has settled once it is this close to its target, in points, and this slow, in points a
// second
static const double kSettledDistance = 0.5;
static const double kSettledSpeed = 20;
// How many windows' latest captures are kept for panning back in
static const NSUInteger kShotsKept = 48;
// How often the covers step
static const NSTimeInterval kFrame = 1.0 / 120;
// How long a cover stays after its window shows again on a tile glide
static const NSTimeInterval kCoverLinger = 1.0 / 30;
// How long a cover stays after a workspace-enter window becomes visible (alpha = 1): Chromium/Yab
// (VizBufferQueueDiscardOnVisibilityChange) discards its GPU buffer while corner-parked and only
// starts re-compositing once alpha = 1; clicks already pass through the cover meanwhile.
static const NSTimeInterval kEnterCoverLinger = 0.38;
// How long after a cover drops before NORGlideKeep recaptures the window, so Chromium has finished
// re-rastering and we never cache a blank frame into gShots
static const NSTimeInterval kKeepDelay = 0.25;
// The scale a window grows in from, and the one a closing window's image shrinks to
static const double kGrowFrom = 0.96;
// How long a closing window's image takes to fade out, in seconds: quicker than a window grows in
static const double kCloseFade = 0.8 * NOR_FADE;
// How long a cover stays at most, in seconds, from when it goes up; leaving windows keep alpha = 0
// longer so a 100%-CPU app slow to execute hideInCorner does not pop back onto the new workspace.
static const double kCoverLimit = 2.0;
static const double kLeaveCoverLimit = 6.0;

// The cover's tags at creation, as yabai's proxies (window_manager_create_window_proxy), and "no
// shadow", as the payload gives every app window
static const uint64_t kCoverTag = 1ULL << 46;
static const uint64_t kNoShadowTag = 1ULL << 3;

typedef CGError (*SLSGetWindowBoundsFunction)(int, uint32_t, CGRect *);
typedef CGError (*SLSGetWindowLevelFunction)(int, uint32_t, int *);
typedef int (*SLSGetWindowSubLevelFunction)(int, uint32_t);
typedef CFArrayRef (*SLSHWCaptureWindowListFunction)(int, uint32_t *, int, uint32_t);
typedef CGError (*CGSNewRegionWithRectFunction)(const CGRect *, CFTypeRef *);
typedef CFTypeRef (*CGRegionCreateEmptyRegionFunction)(void);
typedef CGError (*SLSNewWindowWithOpaqueShapeAndContextFunction)(int, int, CFTypeRef, CFTypeRef,
                                                                  int, uint64_t *, float, float,
                                                                  int, uint32_t *, void *);
typedef CGError (*SLSReleaseWindowFunction)(int, uint32_t);
typedef CGError (*SLSOrderWindowFunction)(int, uint32_t, int, uint32_t);
typedef CGError (*SLSSetWindowEventShapeFunction)(int, uint32_t, CFTypeRef);
typedef CGError (*SLSSetWindowTagsFunction)(int, uint32_t, uint64_t *, int);
typedef CGError (*SLSSetWindowOpacityFunction)(int, uint32_t, bool);
typedef CGError (*SLSSetWindowResolutionFunction)(int, uint32_t, double);
typedef CGError (*SLSSetWindowColorSpaceFunction)(int, uint32_t, CGColorSpaceRef);
typedef CGError (*SLSSetWindowLevelFunction)(int, uint32_t, int);
typedef CGContextRef (*SLWindowContextCreateFunction)(int, uint32_t, CFDictionaryRef);
typedef CFTypeRef (*SLSTransactionCreateFunction)(int);
typedef CGError (*SLSTransactionCommitFunction)(CFTypeRef, int);
typedef CGError (*SLSTransactionSetWindowTransformFunction)(CFTypeRef, uint32_t, int, int,
                                                             CGAffineTransform);
typedef CGError (*SLSTransactionOrderWindowGroupFunction)(CFTypeRef, uint32_t, int, uint32_t);
typedef CGError (*SLSTransactionOrderWindowFunction)(CFTypeRef, uint32_t, int, uint32_t);
typedef CGError (*SLSTransactionMoveWindowWithGroupFunction)(CFTypeRef, uint32_t, CGPoint);
typedef CGError (*SLSTransactionSetWindowSystemAlphaFunction)(CFTypeRef, uint32_t, float);
typedef CGError (*SLSGetWindowTransformFunction)(int, uint32_t, CGAffineTransform *);
typedef CGError (*SLSSetWindowClipShapeFunction)(int, uint32_t, CFTypeRef);

static SLSGetWindowBoundsFunction gGetBounds;
static SLSGetWindowLevelFunction gGetLevel;
static SLSGetWindowSubLevelFunction gGetSubLevel;
static SLSHWCaptureWindowListFunction gCapture;
static CGSNewRegionWithRectFunction gNewRegion;
static CGRegionCreateEmptyRegionFunction gEmptyRegion;
static SLSNewWindowWithOpaqueShapeAndContextFunction gNewWindow;
static SLSReleaseWindowFunction gReleaseWindow;
static SLSOrderWindowFunction gOrderWindow;
static SLSSetWindowEventShapeFunction gSetEventShape;
static SLSSetWindowTagsFunction gSetTags;
static SLSSetWindowOpacityFunction gSetOpacity;
static SLSSetWindowResolutionFunction gSetResolution;
static SLSSetWindowColorSpaceFunction gSetColorSpace;
static SLSSetWindowLevelFunction gSetLevel;
static SLSSetWindowLevelFunction gSetSubLevel;
static SLWindowContextCreateFunction gContextCreate;
static SLSTransactionCreateFunction gTransactionCreate;
static SLSTransactionCommitFunction gCommit;
static SLSTransactionSetWindowTransformFunction gSetTransform;
static SLSTransactionOrderWindowGroupFunction gOrderGroup;
static SLSTransactionOrderWindowFunction gTxOrderWindow;
static SLSTransactionMoveWindowWithGroupFunction gTxMoveWindow;
static SLSTransactionSetWindowSystemAlphaFunction gSetSystemAlpha;
static SLSGetWindowTransformFunction gGetTransform;
static SLSSetWindowClipShapeFunction gSetClip;

// A window gliding under its cover
@interface NORGlide : NSObject {
 @public
  uint32_t window;
  uint32_t cover;
  CGContextRef context;
  CGRect home;        // the cover's own frame: where the window was when captured, as large as
                      // the larger of that frame and the one it was first aimed at
  CGSize clipped;     // the size the cover's clip shape is currently set to
  double now[4];      // the frame the cover shows: x, y, width, height
  double speed[4];    // and how fast each changes, a second
  double target[4];
  BOOL realAimed;     // aimed at the size the real window took, after settling
  NORFrameKind kind;  // gliding, sliding in or sliding out
  // The screen it shows on, or slides off
  CGDirectDisplayID display;
  BOOL live;          // panning in itself, through its transform, with no cover (cover is 0)
  BOOL arrived;       // a live one: its app has it where it goes, and the pan is under way
  CGRect start;       // a live one: where its pan starts
  BOOL closing;       // its window is gone, and the cover fades out where it was
  CGSize closedAt;    // a closing one: the size it showed as its window went
  double resolution;  // the cover's backing resolution
  CGColorSpaceRef colorSpace;  // the cover's backing color space, matching its captured image
  int level;          // the cover's window level
  int subLevel;       // the cover's window sublevel
  CGSize drawnSize;   // the image size drawn at the cover's top-left
  uint64_t shotSeq;   // NORShot seq drawn in cover, or 0
  CGImageRef pendingImage;  // deferred image for parallel draw in NORGlideLayout
  CGSize pendingReach;
  uint64_t aimedAt;   // mach time
}
@end

@implementation NORGlide
- (void)dealloc {
  if (context) CGContextRelease(context);
  if (colorSpace) CGColorSpaceRelease(colorSpace);
  if (pendingImage) CGImageRelease(pendingImage);
}
@end

// A window's latest capture, and its stashed cover window (ordered out) for reuse across switches
@interface NORShot : NSObject {
 @public
  CGImageRef image;
  CGRect frame;            // the window's frame when taken
  CGRect given;            // the frame AeroSpace had given it then
  BOOL current;            // of the window where it still is: AeroSpace has given it no other frame since
  uint64_t seq;            // monotonic id for matching a stashed cover's drawn image
  uint64_t capturedAt;     // mach time when `image` was captured
  uint64_t shownAt;        // mach time when this window last finished entering on screen
  uint32_t cover;          // stashed SkyLight cover window (0 when none or lent to an active glide)
  CGContextRef context;    // context for `cover`
  CGRect coverHome;        // `cover`'s home frame
  CGSize coverClipped;     // `cover`'s current clip size
  double coverResolution;  // `cover`'s backing resolution
  CGColorSpaceRef coverColorSpace;  // `cover`'s backing color space
  int coverLevel;          // `cover`'s window level
  int coverSubLevel;       // `cover`'s window sublevel
  CGSize coverDrawnSize;   // image size currently drawn in `cover`
  BOOL coverDrawn;         // YES when `cover` already holds `image` at `coverDrawnSize`
}
@end

@implementation NORShot
- (void)dealloc {
  CGImageRelease(image);
  if (coverColorSpace) CGColorSpaceRelease(coverColorSpace);
  if (cover) NORDrawnWindowRelease(cover, context);
}
@end

static int gConnection;
static dispatch_queue_t gQueue;
static mach_timebase_info_data_t gTimebase;
static BOOL gMotion = YES;
// The glides under way, by window id
static NSMutableDictionary<NSNumber *, NORGlide *> *gGlides;
// Finished glides whose cover is still lingering for kCoverLinger, by window id
static NSMutableDictionary<NSNumber *, NORGlide *> *gLingering;
// The frame each window on screen was last given, by window id
static NSDictionary<NSNumber *, NSValue *> *gTargets;
// The latest capture of each window, by window id, and the ids from least to most recent
static NSMutableDictionary<NSNumber *, NORShot *> *gShots;
static NSMutableArray<NSNumber *> *gShotOrder;
static uint64_t gShotSeq;
static dispatch_source_t gTicker;
static uint64_t gLastTick;
static uint64_t gLastLayoutAt;

static double Seconds(uint64_t from, uint64_t to) {
  return (double)(to - from) * gTimebase.numer / gTimebase.denom / NSEC_PER_SEC;
}

static BOOL Close(CGRect a, CGRect b) {
  return fabs(a.origin.x - b.origin.x) <= 1 && fabs(a.origin.y - b.origin.y) <= 1 &&
         fabs(a.size.width - b.size.width) <= 1 && fabs(a.size.height - b.size.height) <= 1;
}

// Keeps `image` of `window`, taken at `frame`; `current` when the window stays there
static void KeepShot(uint32_t window, CGImageRef image, CGRect frame, BOOL current) {
  NSNumber *key = @(window);
  NORShot *previous = gShots[key];
  [gShotOrder removeObject:key];
  [gShotOrder addObject:key];
  NORShot *shot = [NORShot new];
  shot->image = CGImageRetain(image);
  shot->frame = frame;
  NSValue *given = gTargets[key];
  shot->given = given ? given.rectValue : CGRectNull;
  shot->current = current && given;
  shot->seq = ++gShotSeq;
  shot->capturedAt = mach_absolute_time();
  shot->shownAt = shot->capturedAt;
  // Preserve any stashed cover window so the next glide reuses its backing store
  if (previous && previous->cover) {
    shot->cover = previous->cover;
    shot->context = previous->context;
    shot->coverHome = previous->coverHome;
    shot->coverClipped = previous->coverClipped;
    shot->coverResolution = previous->coverResolution;
    shot->coverColorSpace = previous->coverColorSpace;
    shot->coverLevel = previous->coverLevel;
    shot->coverSubLevel = previous->coverSubLevel;
    shot->coverDrawnSize = previous->coverDrawnSize;
    shot->coverDrawn = NO;
    previous->cover = 0;
    previous->context = NULL;
    previous->coverColorSpace = NULL;
  }
  gShots[key] = shot;
  while (gShotOrder.count > kShotsKept) {
    [gShots removeObjectForKey:gShotOrder[0]];
    [gShotOrder removeObjectAtIndex:0];
  }
}

// The screen under the middle of `frame`, or the main one
static CGDirectDisplayID DisplayOf(CGRect frame) {
  CGDirectDisplayID display;
  uint32_t count = 0;
  CGPoint centre = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
  if (CGGetDisplaysWithPoint(centre, 1, &display, &count) != kCGErrorSuccess || count == 0) {
    display = CGMainDisplayID();
  }
  return display;
}

// How far a window slides across `display`, the way a switch goes: the screen's width, or the main
// one's once that screen is gone, so a window still leaves it
static double SlideDistance(CGDirectDisplayID display, int direction) {
  double width = CGDisplayBounds(display).size.width;
  return direction * (width > 0 ? width : CGDisplayBounds(CGMainDisplayID()).size.width);
}

// Cached active display bounds so 120 Hz Tick() does not query CGGetActiveDisplayList per cover
static CGRect gDisplayBounds[16];
static uint32_t gDisplayCount = 0;
static uint64_t gDisplaysReadAt = 0;

static void RefreshDisplaysIfNeeded(void) {
  uint64_t now = mach_absolute_time();
  if (gDisplayCount > 0 && Seconds(gDisplaysReadAt, now) < 1.0) return;
  CGDirectDisplayID displays[16];
  uint32_t count = 0;
  if (CGGetActiveDisplayList(16, displays, &count) != kCGErrorSuccess) return;
  for (uint32_t i = 0; i < count; i++) gDisplayBounds[i] = CGDisplayBounds(displays[i]);
  gDisplayCount = count;
  gDisplaysReadAt = now;
}

// Whether at least half of `frame` is on a screen
static BOOL OnScreen(CGRect frame) {
  double area = frame.size.width * frame.size.height;
  if (area <= 0) return NO;
  RefreshDisplaysIfNeeded();
  for (uint32_t i = 0; i < gDisplayCount; i++) {
    CGRect shown = CGRectIntersection(frame, gDisplayBounds[i]);
    if (shown.size.width * shown.size.height >= area / 2) return YES;
  }
  return NO;
}

static BOOL Moves(void) {
  return gMotion && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
}

static void ForgetShot(NSNumber *key) {
  [gShots removeObjectForKey:key];
  [gShotOrder removeObject:key];
}

static void ReadMotion(void) {
  CFPreferencesAppSynchronize(CFSTR("local.noren"));
  CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR(NOR_MOTION_KEY), CFSTR("local.noren"));
  gMotion = value && CFGetTypeID(value) == CFBooleanGetTypeID() ? CFBooleanGetValue(value) : YES;
  if (value) CFRelease(value);
}

// One step of `dt` seconds of a critically damped spring at `value`, moving at `speed`, to `target`
static void Step(double *value, double *speed, double target, double dt) {
  double omega = 2 * M_PI / NOR_GLIDE_RESPONSE;
  double offset = *value - target;
  double rate = *speed + omega * offset;
  double decay = exp(-omega * dt);
  *value = target + (offset + rate * dt) * decay;
  *speed = (*speed - omega * rate * dt) * decay;
}

// The transform that shows a window whose frame is `frame` at `shown`, both in global coordinates:
// the window server's transforms map the screen to the window
static CGAffineTransform Showing(CGRect frame, CGRect shown) {
  return CGAffineTransformConcat(
      CGAffineTransformMakeTranslation(-shown.origin.x, -shown.origin.y),
      CGAffineTransformMakeScale(frame.size.width / shown.size.width,
                                 frame.size.height / shown.size.height));
}

// Clips `glide`'s cover to `size` from its top-left, in its own coordinates. When `size` covers
// the whole cover (`home.size`), clears the clip shape (NULL) so SLSDeviceLock avoids querying a
// custom clip shape over IPC on every draw.
static void Clip(NORGlide *glide, CGSize size) {
  BOOL full = size.width >= glide->home.size.width && size.height >= glide->home.size.height;
  CGSize target = full ? glide->home.size : size;
  if (CGSizeEqualToSize(glide->clipped, target)) return;
  if (full) {
    if (!CGSizeEqualToSize(glide->clipped, CGSizeZero)) {
      gSetClip(gConnection, glide->cover, NULL);
    }
    glide->clipped = target;
    return;
  }
  CGRect shown = {CGPointZero, target};
  CFTypeRef region = NULL;
  if (gNewRegion(&shown, &region) != kCGErrorSuccess || !region) return;
  gSetClip(gConnection, glide->cover, region);
  CFRelease(region);
  glide->clipped = target;
}

// The transform that shows `glide`'s cover as it is at `size`, unstretched and clipped to it
// (stretched only where `size` is larger than the cover), then scaled to fill `shown`
static CGAffineTransform Cropping(NORGlide *glide, CGSize size, CGRect shown) {
  CGSize home = glide->home.size;
  Clip(glide, CGSizeMake(MIN(size.width, home.width), MIN(size.height, home.height)));
  return CGAffineTransformConcat(
      CGAffineTransformMakeTranslation(-shown.origin.x, -shown.origin.y),
      CGAffineTransformMakeScale(MIN(home.width / size.width, 1) * size.width / shown.size.width,
                                 MIN(home.height / size.height, 1) * size.height /
                                     shown.size.height));
}

static void SetTarget(NORGlide *glide, CGRect frame) {
  glide->target[0] = frame.origin.x;
  glide->target[1] = frame.origin.y;
  glide->target[2] = frame.size.width;
  glide->target[3] = frame.size.height;
}

// Sets `glide` off for its target, if it has all but stopped, at the speed that has it ease out
// from where it is (a critically damped spring at rest would ease in, which reads as a delay); one
// moving keeps its speed. `starting`, it sets off so whatever its speed.
static void SetOff(NORGlide *glide, BOOL starting) {
  BOOL resting = YES;
  for (int i = 0; i < 4; i++) resting = resting && fabs(glide->speed[i]) < kSettledSpeed;
  if (!starting && !resting) return;
  double omega = 2 * M_PI / NOR_GLIDE_RESPONSE;
  for (int i = 0; i < 4; i++) glide->speed[i] = -omega * (glide->now[i] - glide->target[i]);
}

// Aims `glide` at `frame`, setting it off (SetOff)
static void Aim(NORGlide *glide, CGRect frame, BOOL starting) {
  SetTarget(glide, frame);
  SetOff(glide, starting);
  glide->realAimed = NO;
  glide->aimedAt = mach_absolute_time();
}

// Whether `glide` is in the strip panning across its screen: sliding in or out, and moving
static BOOL Panning(NORGlide *glide) {
  return glide->kind != NORFrameTile && !glide->closing && (!glide->live || glide->arrived);
}

// The strip panning across `display`: how far its windows are from their targets across, and how
// fast they go; NO when none pans there
static BOOL Pan(CGDirectDisplayID display, double *offset, double *speed) {
  for (NORGlide *glide in gGlides.objectEnumerator) {
    if (!Panning(glide) || glide->display != display) continue;
    *offset = glide->now[0] - glide->target[0];
    *speed = glide->speed[0];
    return YES;
  }
  return NO;
}

// Blocks clicks while a gliding window is hidden at alpha 0 so clicks during the pan never fall
// through to the desktop (which would activate Finder or trigger Show Desktop); restores
// click-through once Finish() restores alpha = 1 so clicks reach the real window during linger.
static void SetCoverClickThrough(uint32_t cover, CGRect home, BOOL clickThrough) {
  if (!cover) return;
  if (clickThrough) {
    CFTypeRef empty = gEmptyRegion();
    if (empty) {
      gSetEventShape(gConnection, cover, empty);
      CFRelease(empty);
    }
    return;
  }
  CGRect local = {CGPointZero, home.size};
  CFTypeRef full = NULL;
  if (gNewRegion(&local, &full) == kCGErrorSuccess && full) {
    gSetEventShape(gConnection, cover, full);
    CFRelease(full);
  }
}

static uint32_t CreateDrawnWindow(CGRect frame, double resolution, int level, int subLevel,
                                  CGColorSpaceRef colorSpace, CGContextRef *context) {
  CFTypeRef region = NULL;
  if (gNewRegion(&frame, &region) != kCGErrorSuccess || !region) return 0;
  CFTypeRef empty = gEmptyRegion();
  uint64_t tags = kCoverTag;
  uint32_t drawn = 0;
  gNewWindow(gConnection, 2, region, empty, 13 | (1 << 18), &tags, 0, 0, 64, &drawn, NULL);
  CFRelease(region);
  if (!drawn) {
    if (empty) CFRelease(empty);
    return 0;
  }
  // Clicks go through to whatever is under it
  if (empty) {
    gSetEventShape(gConnection, drawn, empty);
    CFRelease(empty);
  }
  uint64_t noShadow = kNoShadowTag;
  gSetTags(gConnection, drawn, &noShadow, 64);
  gSetOpacity(gConnection, drawn, false);
  gSetResolution(gConnection, drawn, resolution);
  // Match the captured image's display ICC color space so CGContextDrawImage blits without a
  // 16-bit CPU color-space conversion on every pixel
  if (gSetColorSpace && colorSpace) gSetColorSpace(gConnection, drawn, colorSpace);
  gSetLevel(gConnection, drawn, level);
  gSetSubLevel(gConnection, drawn, subLevel);
  *context = gContextCreate(gConnection, drawn, NULL);
  if (!*context) {
    gReleaseWindow(gConnection, drawn);
    return 0;
  }
  return drawn;
}

uint32_t NORDrawnWindowCreate(CGRect frame, double resolution, int level, int subLevel,
                              CGContextRef *context) {
  return CreateDrawnWindow(frame, resolution, level, subLevel, NULL, context);
}

void NORDrawnWindowOrderUnder(uint32_t drawn, uint32_t window) {
  if (!window) {
    gOrderWindow(gConnection, drawn, 0, 0);
    return;
  }
  int level = 0;
  if (gGetLevel(gConnection, window, &level) != kCGErrorSuccess) {
    gOrderWindow(gConnection, drawn, 0, 0);
    return;
  }
  gSetLevel(gConnection, drawn, level);
  gSetSubLevel(gConnection, drawn, gGetSubLevel(gConnection, window));
  gOrderWindow(gConnection, drawn, -1, window);
}

void NORDrawnWindowRelease(uint32_t drawn, CGContextRef context) {
  // Ordered out before it is let go: letting go alone may leave it on screen
  gOrderWindow(gConnection, drawn, 0, 0);
  if (context) CGContextRelease(context);
  gReleaseWindow(gConnection, drawn);
}

// Takes `glide`'s cover away, if it is still up; stashes it on the window's NORShot for reuse
// instead of destroying and reallocating its SkyLight backing store on the next switch
static void ReleaseCover(NORGlide *glide) {
  NSNumber *key = @(glide->window);
  if (gLingering[key] == glide) [gLingering removeObjectForKey:key];
  if (!glide->cover) return;
  // Out of its window's group and ordered out in one transaction (avoiding a second synchronous
  // SLSOrderWindow round-trip per cover)
  NORShot *shot = !glide->closing ? gShots[@(glide->window)] : nil;
  BOOL stash = (shot && !shot->cover);
  CFTypeRef out = gTransactionCreate(gConnection);
  if (out) {
    gOrderGroup(out, glide->cover, 0, glide->window);
    if (stash && gTxOrderWindow) gTxOrderWindow(out, glide->cover, 0, 0);
    gCommit(out, 0);
    CFRelease(out);
  }
  if (stash) {
    if (!gTxOrderWindow) gOrderWindow(gConnection, glide->cover, 0, 0);
    shot->cover = glide->cover;
    shot->context = glide->context;
    shot->coverHome = glide->home;
    shot->coverClipped = glide->clipped;
    shot->coverResolution = glide->resolution;
    if (shot->coverColorSpace) CGColorSpaceRelease(shot->coverColorSpace);
    shot->coverColorSpace = glide->colorSpace;
    shot->coverLevel = glide->level;
    shot->coverSubLevel = glide->subLevel;
    shot->coverDrawnSize = glide->drawnSize;
    shot->coverDrawn = (glide->shotSeq != 0 && glide->shotSeq == shot->seq);
    glide->cover = 0;
    glide->context = NULL;
    glide->colorSpace = NULL;
    return;
  }
  NORDrawnWindowRelease(glide->cover, glide->context);
  glide->cover = 0;
  glide->context = NULL;
}

typedef struct {
  uint32_t cover;
  uint32_t window;
  CGContextRef context;
  BOOL stashed;
} LingeringCover;

// Detaches `glide` from `gLingering` and stashes its cover on `gShots` for reuse WITHOUT ordering
// it out yet, so `NORGlideLayout` can reuse it in-place or order it out atomically in the same
// SLSTransaction that starts the new glides (preventing a 1-3 frame flash of the underlying
// window while captures/draws run).
static BOOL DeferReleaseCover(NORGlide *glide, LingeringCover *out) {
  NSNumber *key = @(glide->window);
  if (gLingering[key] == glide) [gLingering removeObjectForKey:key];
  if (!glide->cover) return NO;
  out->cover = glide->cover;
  out->window = glide->window;
  NORShot *shot = !glide->closing ? gShots[key] : nil;
  if (shot && !shot->cover) {
    shot->cover = glide->cover;
    shot->context = glide->context;
    shot->coverHome = glide->home;
    shot->coverClipped = glide->clipped;
    shot->coverResolution = glide->resolution;
    if (shot->coverColorSpace) CGColorSpaceRelease(shot->coverColorSpace);
    shot->coverColorSpace = glide->colorSpace;
    shot->coverLevel = glide->level;
    shot->coverSubLevel = glide->subLevel;
    shot->coverDrawnSize = glide->drawnSize;
    shot->coverDrawn = (glide->shotSeq != 0 && glide->shotSeq == shot->seq);
    glide->colorSpace = NULL;
    out->context = NULL;
    out->stashed = YES;
  } else {
    out->context = glide->context;
    out->stashed = NO;
  }
  glide->cover = 0;
  glide->context = NULL;
  return YES;
}

// Orders out any deferred lingering covers that were not reused by `started`, inside `transaction`.
static void OrderOutDeferredLingering(CFTypeRef transaction, LingeringCover *deferred,
                                      size_t count) {
  for (size_t i = 0; i < count; i++) {
    if (deferred[i].stashed) {
      NORShot *shot = gShots[@(deferred[i].window)];
      if (!shot || shot->cover != deferred[i].cover) {
        deferred[i].cover = 0;
        continue;
      }
    }
    if (transaction) {
      gOrderGroup(transaction, deferred[i].cover, 0, deferred[i].window);
      if (gTxOrderWindow) gTxOrderWindow(transaction, deferred[i].cover, 0, 0);
    }
  }
}

// Releases any non-stashed deferred lingering covers after their order-out transaction commits.
static void ReleaseDeferredLingering(LingeringCover *deferred, size_t count, BOOL orderedInTx) {
  for (size_t i = 0; i < count; i++) {
    if (!deferred[i].cover) continue;
    if (!orderedInTx || !gTxOrderWindow) gOrderWindow(gConnection, deferred[i].cover, 0, 0);
    if (deferred[i].stashed) continue;
    if (deferred[i].context) CGContextRelease(deferred[i].context);
    gReleaseWindow(gConnection, deferred[i].cover);
  }
  free(deferred);
}

// Shows `glide`'s window again, and takes its cover away a moment later (at once for a window that
// left, as it is in its corner, or closed). A live one is shown where it is, its transform its own
// again. One that stays where it glided to is captured there anew.
static void Finish(NORGlide *glide) {
  [gGlides removeObjectForKey:@(glide->window)];
  if (glide->live) {
    CFTypeRef transaction = gTransactionCreate(gConnection);
    if (!transaction) return;
    CGRect real;
    if (gGetBounds(gConnection, glide->window, &real) == kCGErrorSuccess) {
      gSetTransform(transaction, glide->window, 0, 0, Showing(real, real));
    }
    gSetSystemAlpha(transaction, glide->window, 1);
    gCommit(transaction, 0);
    CFRelease(transaction);
    uint32_t window = glide->window;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kKeepDelay * NSEC_PER_SEC)), gQueue,
                   ^{
                     if (!gGlides[@(window)]) NORGlideKeep(window);
                   });
    return;
  }
  if (glide->closing) {
    ReleaseCover(glide);
    return;
  }
  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (transaction) {
    gSetSystemAlpha(transaction, glide->window, 1);
    gCommit(transaction, 0);
    CFRelease(transaction);
  }
  SetCoverClickThrough(glide->cover, glide->home, YES);
  if (glide->kind == NORFrameLeave) {
    ReleaseCover(glide);
    return;
  }
  uint32_t window = glide->window;
  if (glide->kind == NORFrameEnter) {
    NORShot *shot = gShots[@(window)];
    if (shot) shot->shownAt = mach_absolute_time();
  }
  NSTimeInterval linger = glide->kind == NORFrameEnter ? kEnterCoverLinger : kCoverLinger;
  gLingering[@(window)] = glide;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(linger * NSEC_PER_SEC)), gQueue,
                 ^{
                   // Skip if a later layout already detached/reused this lingering cover;
                   // otherwise a stale timer would schedule NORGlideKeep while a newer cover
                   // is still lingering and poison gShots with a blank Chromium frame.
                   if (gLingering[@(window)] != glide) return;
                   ReleaseCover(glide);
                   dispatch_after(
                       dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kKeepDelay * NSEC_PER_SEC)),
                       gQueue, ^{
                         if (!gGlides[@(window)] && !gLingering[@(window)]) NORGlideKeep(window);
                       });
                 });
}

// A still capture of `window`, NULL when the window server gives none. Uses nominal (1x)
// resolution (1 << 9) instead of best/Retina (1 << 11): covers only show during the 120 ms pan,
// and 1x cuts backing-store memmove/blit volume by 4x (7-10x faster CGContextDrawImage) before the
// real full-Retina window takes over.
static CGImageRef Capture(uint32_t window) {
  CFArrayRef list = gCapture(gConnection, &window, 1, (1 << 9) | (1 << 8));
  if (!list) return NULL;
  CGImageRef image = NULL;
  if (CFArrayGetCount(list) > 0) image = (CGImageRef)CFRetain(CFArrayGetValueAtIndex(list, 0));
  CFRelease(list);
  return image;
}

// The colour at the middle of `image`'s right edge, a little in: what a window shows where it
// grows, mostly
static void FillEdge(CGContextRef context, CGImageRef image, CGRect area) {
  size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
  CGImageRef pixel = CGImageCreateWithImageInRect(
      image, CGRectMake(width > 8 ? width - 8 : 0, height / 2, 1, 1));
  uint8_t rgba[4] = {0};
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef one = CGBitmapContextCreate(rgba, 1, 1, 8, 4, space,
                                           (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
  if (one && pixel) CGContextDrawImage(one, CGRectMake(0, 0, 1, 1), pixel);
  if (one) CGContextRelease(one);
  if (pixel) CGImageRelease(pixel);
  CGColorSpaceRelease(space);
  CGContextSetRGBFillColor(context, rgba[0] / 255.0, rgba[1] / 255.0, rgba[2] / 255.0,
                           rgba[3] / 255.0);
  CGContextFillRect(context, area);
}

static void DrawIntoCover(CGContextRef context, CGRect home, CGImageRef image, CGSize frameSize,
                          CGSize reach) {
  CGContextSetBlendMode(context, kCGBlendModeCopy);
  CGContextSetInterpolationQuality(context, kCGInterpolationNone);
  // Only fill the edge when the cover will grow beyond `frameSize` (tiling resize); workspace
  // pans keep `reach == frameSize` and clip to `frameSize`, so pixels outside are never shown.
  if (reach.width > frameSize.width + 0.5 || reach.height > frameSize.height + 0.5) {
    FillEdge(context, image, (CGRect){CGPointZero, home.size});
  }
  // At the top-left: the context's y grows up
  CGContextDrawImage(context,
                     CGRectMake(0, home.size.height - frameSize.height, frameSize.width,
                                frameSize.height),
                     image);
  CGContextFlush(context);
}

// Bounds how long `glide` can hold a window hidden, measured from its latest `aimedAt` so
// re-aimed glides during rapid switching are not cut short at 2 s from initial creation.
static void ScheduleCoverLimit(NORGlide *glide) {
  uint32_t window = glide->window;
  double limit = glide->kind == NORFrameLeave ? kLeaveCoverLimit : kCoverLimit;
  double elapsed = glide->aimedAt ? Seconds(glide->aimedAt, mach_absolute_time()) : 0;
  double remaining = MAX(limit - elapsed, 0.05);
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(remaining * NSEC_PER_SEC)), gQueue, ^{
    if (gGlides[@(window)] != glide) return;
    double curLimit = glide->kind == NORFrameLeave ? kLeaveCoverLimit : kCoverLimit;
    double curElapsed = Seconds(glide->aimedAt, mach_absolute_time());
    if (curElapsed + 0.05 < curLimit) {
      ScheduleCoverLimit(glide);
      return;
    }
    Finish(glide);
  });
}

// A cover for `window`, at `frame`, showing `image`, at the window's level, large enough to show
// it at `reach` too without stretching it; nil when the window server makes none. Reuses the
// window's stashed cover from `gShots` when it fits, skipping backing-store creation and (when
// `shotSeq` matches the already-drawn image) skipping `CGContextDrawImage` altogether. When
// `deferDraw` is YES and drawing is needed, `pendingImage` is left on the returned glide so
// `NORGlideLayout` can draw all covers in parallel.
static NORGlide *Cover(uint32_t window, CGRect frame, CGImageRef image, CGSize reach,
                       uint64_t shotSeq, BOOL deferDraw) {
  double resolution = (double)CGImageGetWidth(image) / frame.size.width;
  CGColorSpaceRef colorSpace = CGImageGetColorSpace(image);
  CGSize need = {MAX(frame.size.width, reach.width), MAX(frame.size.height, reach.height)};
  CGRect home = {frame.origin, need};
  int level = 0;
  int subLevel = 0;
  uint32_t cover = 0;
  CGContextRef context = NULL;
  CGColorSpaceRef coverColorSpace = NULL;
  CGSize clipped = CGSizeZero;
  BOOL alreadyDrawn = NO;
  NORShot *shot = gShots[@(window)];
  if (shot && shot->cover) {
    BOOL sameColorSpace =
        (!colorSpace && !shot->coverColorSpace) ||
        (colorSpace && shot->coverColorSpace && CFEqual(shot->coverColorSpace, colorSpace));
    if (sameColorSpace && fabs(shot->coverResolution - resolution) < 0.05 &&
        shot->coverHome.size.width + 2 >= need.width &&
        shot->coverHome.size.height + 2 >= need.height) {
      cover = shot->cover;
      context = shot->context;
      coverColorSpace = shot->coverColorSpace;
      level = shot->coverLevel;
      subLevel = shot->coverSubLevel;
      home = shot->coverHome;
      clipped = shot->coverClipped;
      alreadyDrawn = shot->coverDrawn && shotSeq != 0 && shotSeq == shot->seq &&
                     fabs(shot->coverDrawnSize.width - frame.size.width) <= 2 &&
                     fabs(shot->coverDrawnSize.height - frame.size.height) <= 2;
      shot->cover = 0;
      shot->context = NULL;
      shot->coverColorSpace = NULL;
      shot->coverDrawn = NO;
    } else {
      NORDrawnWindowRelease(shot->cover, shot->context);
      if (shot->coverColorSpace) CGColorSpaceRelease(shot->coverColorSpace);
      shot->cover = 0;
      shot->context = NULL;
      shot->coverColorSpace = NULL;
      shot->coverDrawn = NO;
    }
  }
  if (!cover) {
    gGetLevel(gConnection, window, &level);
    subLevel = gGetSubLevel(gConnection, window);
    cover = CreateDrawnWindow(home, resolution, level, subLevel, colorSpace, &context);
    if (!cover) return nil;
    coverColorSpace = colorSpace ? CGColorSpaceRetain(colorSpace) : NULL;
  }
  if (!alreadyDrawn && !deferDraw) {
    DrawIntoCover(context, home, image, frame.size, reach);
  }

  NORGlide *glide = [NORGlide new];
  glide->window = window;
  glide->cover = cover;
  glide->context = context;
  glide->home = home;
  glide->clipped = clipped;
  glide->resolution = resolution;
  glide->colorSpace = coverColorSpace;
  glide->level = level;
  glide->subLevel = subLevel;
  glide->drawnSize = frame.size;
  glide->shotSeq = shotSeq;
  if (!alreadyDrawn && deferDraw) {
    glide->pendingImage = CGImageRetain(image);
    glide->pendingReach = reach;
  }
  Clip(glide, frame.size);
  SetCoverClickThrough(cover, (CGRect){CGPointZero, frame.size}, NO);
  glide->now[0] = frame.origin.x;
  glide->now[1] = frame.origin.y;
  glide->now[2] = frame.size.width;
  glide->now[3] = frame.size.height;
  ScheduleCoverLimit(glide);
  return glide;
}

// `glide`'s window is gone: its cover shrinks about its middle from where it is, and fades out
static void FadeOut(NORGlide *glide) {
  glide->closing = YES;
  SetCoverClickThrough(glide->cover, glide->home, YES);
  CGRect from = CGRectMake(glide->now[0], glide->now[1], glide->now[2], glide->now[3]);
  glide->closedAt = CGSizeMake(MAX(from.size.width, 1), MAX(from.size.height, 1));
  Aim(glide,
      CGRectInset(from, from.size.width * (1 - kGrowFrom) / 2,
                  from.size.height * (1 - kGrowFrom) / 2),
      YES);
}

static void Tick(void) {
  uint64_t now = mach_absolute_time();
  double dt = MIN(Seconds(gLastTick, now), 4 * kFrame);
  gLastTick = now;
  NSMutableArray<NORGlide *> *finished = [NSMutableArray array];
  NSMutableArray<NORGlide *> *arriving = [NSMutableArray array];
  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (!transaction) return;
  for (NORGlide *glide in gGlides.allValues) {
    double elapsed = Seconds(glide->aimedAt, now);
    if (glide->closing) {
      for (int i = 0; i < 4; i++) Step(&glide->now[i], &glide->speed[i], glide->target[i], dt);
      CGRect shown = CGRectMake(glide->now[0], glide->now[1], glide->now[2], glide->now[3]);
      // As it was when its window went, shrinking
      gSetTransform(transaction, glide->cover, 0, 0, Cropping(glide, glide->closedAt, shown));
      // Eased out: most of it gone at once
      double left = MAX(1 - elapsed / kCloseFade, 0);
      gSetSystemAlpha(transaction, glide->cover, (float)(left * left));
      if (left == 0) [finished addObject:glide];
      continue;
    }
    CGRect real;
    if (gGetBounds(gConnection, glide->window, &real) != kCGErrorSuccess) {
      // Closed meanwhile; the window server may not have said so yet (NORGlideClose)
      if (glide->live) {
        [finished addObject:glide];
      } else {
        FadeOut(glide);
      }
      continue;
    }
    CGRect aimed = CGRectMake(glide->target[0], glide->target[1], glide->target[2],
                              glide->target[3]);
    if (glide->live && !glide->arrived) {
      if (glide->kind == NORFrameLeave) {
        // Left again before it came: it shows once in its corner, never passing through
        if (!OnScreen(real) || elapsed > kCoverLimit) [finished addObject:glide];
        continue;
      }
      // There once its top-left is: an app may round the size it is given
      if (fabs(real.origin.x - aimed.origin.x) <= 1 && fabs(real.origin.y - aimed.origin.y) <= 1) {
        // At the side, from where the pan sets off at speed; shown once the others have stepped
        glide->now[0] = glide->start.origin.x;
        glide->now[1] = glide->start.origin.y;
        glide->now[2] = real.size.width;
        glide->now[3] = real.size.height;
        Aim(glide, real, YES);
        [arriving addObject:glide];
      } else if (elapsed > kCoverLimit) {
        [finished addObject:glide];
      }
      continue;
    }
    BOOL settled = YES;
    for (int i = 0; i < 4; i++) {
      Step(&glide->now[i], &glide->speed[i], glide->target[i], dt);
      settled = settled && fabs(glide->now[i] - glide->target[i]) < kSettledDistance &&
                fabs(glide->speed[i]) < kSettledSpeed;
    }
    CGRect shown = CGRectMake(glide->now[0], glide->now[1], MAX(glide->now[2], 1),
                              MAX(glide->now[3], 1));
    if (glide->live) {
      gSetTransform(transaction, glide->window, 0, 0, Showing(real, shown));
      if (settled) [finished addObject:glide];
      continue;
    }
    gSetTransform(transaction, glide->cover, 0, 0, Cropping(glide, shown.size, shown));
    // Each shows again only once it is where its cover shows it: AeroSpace moves windows one at a
    // time, each as its app answers, so a slow one would show where it was, or leave its place
    // empty. kCoverLimit (Cover) bounds the wait.
    if (glide->kind == NORFrameLeave) {
      if (settled && !OnScreen(real)) [finished addObject:glide];
    } else if (glide->kind == NORFrameTile && !OnScreen(real)) {
      // Hidden in a corner meanwhile (moved to another workspace, with no switch to pan): it
      // will not come to where it was aimed
      [finished addObject:glide];
    } else if (glide->kind == NORFrameEnter && settled && !OnScreen(real) &&
               !gTargets[@(glide->window)]) {
      // Orphaned entering cover whose window is no longer targeted on screen
      [finished addObject:glide];
    } else if (settled && fabs(real.origin.x - aimed.origin.x) <= 1 &&
               fabs(real.origin.y - aimed.origin.y) <= 1) {
      if (!glide->realAimed && !Close(real, aimed)) {
        // Its app rounded the size: the cover goes on to it before the window shows
        glide->realAimed = YES;
        SetTarget(glide, real);
      } else {
        [finished addObject:glide];
      }
    }
  }
  // A window arriving joins the strip panning across its screen, if one does, where it is now
  for (NORGlide *glide in arriving) {
    double offset, speed;
    if (Pan(glide->display, &offset, &speed)) {
      glide->now[0] = glide->target[0] + offset;
      glide->speed[0] = speed;
    }
    glide->arrived = YES;
    CGRect real =
        CGRectMake(glide->target[0], glide->target[1], glide->target[2], glide->target[3]);
    CGRect shown = CGRectMake(glide->now[0], glide->now[1], glide->now[2], glide->now[3]);
    gSetTransform(transaction, glide->window, 0, 0, Showing(real, shown));
    gSetSystemAlpha(transaction, glide->window, 1);
  }
  gCommit(transaction, 0);
  CFRelease(transaction);
  for (NORGlide *glide in finished) Finish(glide);
  if (gGlides.count == 0) {
    dispatch_source_cancel(gTicker);
    gTicker = nil;
  }
}

static void StartTicking(void) {
  if (gTicker || gGlides.count == 0) return;
  gLastTick = mach_absolute_time();
  dispatch_source_t ticker = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
  dispatch_source_set_timer(ticker, dispatch_time(DISPATCH_TIME_NOW, 0),
                            (uint64_t)(kFrame * NSEC_PER_SEC), 0);
  dispatch_source_set_event_handler(ticker, ^{
    Tick();
  });
  gTicker = ticker;
  dispatch_resume(ticker);
}

// A window to cover: where its cover starts, where it goes, and how; a move `carried` on sets off
// across at `speed`, as the glide it goes on from
typedef struct {
  uint32_t window;
  CGRect from;
  CGRect to;
  NORFrameKind kind;
  CGDirectDisplayID display;
  BOOL live;
  BOOL carried;
  double speed;
} Move;

// The move for `frame`, if it moves with motion; `targets` takes the frame a window on screen gets
static BOOL Plan(const NORFrame *frame, NSMutableDictionary<NSNumber *, NSValue *> *targets,
                 Move *move) {
  NSNumber *key = @(frame->window);
  CGRect bounds;
  if (gGetBounds(gConnection, frame->window, &bounds) != kCGErrorSuccess) {
    ForgetShot(key);
    return NO;
  }
  CGRect to = CGRectMake(frame->x, frame->y, frame->width, frame->height);
  if (to.size.width <= 0 || to.size.height <= 0) to.size = bounds.size;
  if (frame->kind != NORFrameLeave) targets[key] = [NSValue valueWithRect:to];
  *move = (Move){.window = frame->window,
                 .from = bounds,
                 .to = to,
                 .kind = frame->kind,
                 .display = DisplayOf(to)};
  switch (frame->kind) {
    case NORFrameTile: {
      NSValue *last = gTargets[key];
      if (!last || Close(last.rectValue, to) || !OnScreen(to)) return NO;
      // One still gliding is re-aimed even back to where the window is: its cover would wait for
      // the window where it was aimed before, and AeroSpace leaves a window already in place be
      NORGlide *under = gGlides[key];
      return (under && !under->closing) || (!Close(bounds, to) && OnScreen(bounds));
    }
    case NORFrameEnter:
      if (frame->direction == 0 || !OnScreen(to)) return NO;
      move->from = CGRectOffset(to, SlideDistance(move->display, frame->direction), 0);
      move->live = !gShots[key];
      return YES;
    case NORFrameLeave: {
      // Off to a corner: closed there, it must not fade out where it was
      NORShot *left = gShots[key];
      if (left) left->current = NO;
      // One panning in live that its app has not yet brought back now leaves instead: it must not
      // pan in when its app passes through the frame it was first given
      NORGlide *coming = gGlides[key];
      if (coming && coming->live && !coming->arrived) {
        coming->kind = NORFrameLeave;
        coming->aimedAt = mach_absolute_time();
        return NO;
      }
      if (frame->direction == 0) return NO;
      // A window still moving, maybe coming in, leaves for a screen's width on from where it was
      // going, wherever its cover or the real window is now: it keeps its place in the strip
      NORGlide *glide = gGlides[key];
      if (glide && !glide->closing && (!glide->live || glide->arrived)) {
        CGRect going =
            CGRectMake(glide->target[0], glide->target[1], glide->target[2], glide->target[3]);
        move->display = glide->display;
        move->to = CGRectOffset(going, -SlideDistance(glide->display, frame->direction), 0);
        return YES;
      }
      if (!OnScreen(bounds)) return NO;
      move->display = DisplayOf(bounds);
      move->to = CGRectOffset(bounds, -SlideDistance(move->display, frame->direction), 0);
      return YES;
    }
  }
  return NO;
}

void NORGlideLayout(NSData *data, NSSet<NSNumber *> *skip) {
  gLastLayoutAt = mach_absolute_time();
  const NORFrame *frames = data.bytes;
  NSUInteger count = data.length / sizeof(NORFrame);
  BOOL moves = Moves();
  NSMutableDictionary<NSNumber *, NSValue *> *targets =
      [NSMutableDictionary dictionaryWithCapacity:count];
  Move *planned = calloc(MAX(count, 1), sizeof(Move));
  size_t captures = 0;
  // A window named twice is moved once, by its last frame
  NSMutableSet<NSNumber *> *seen = [NSMutableSet setWithCapacity:count];
  // The windows aimed anew, and the screens that pan, the way `direction` goes
  NSMutableSet<NSNumber *> *aimed = [NSMutableSet setWithCapacity:count];
  NSMutableSet<NSNumber *> *panning = [NSMutableSet set];
  int direction = 0;
  for (NSUInteger i = count; i-- > 0;) {
    if ([seen containsObject:@(frames[i].window)]) continue;
    [seen addObject:@(frames[i].window)];
    Move move;
    if (!Plan(&frames[i], targets, &move) || !moves || [skip containsObject:@(move.window)]) {
      continue;
    }
    [aimed addObject:@(move.window)];
    if (move.kind != NORFrameTile) {
      [panning addObject:@(move.display)];
      direction = frames[i].direction;
    }
    NORGlide *glide = gGlides[@(move.window)];
    if (glide && !glide->live) {
      // Under way: on from where its cover is
      glide->kind = move.kind;
      glide->display = move.display;
      Aim(glide, move.to, NO);
      continue;
    }
    // A live pan has no cover to go on with: one goes up (planned), from where the window shows
    // and as fast once it pans, or its window just shows. Until then it is aimed as its cover will
    // be, for the strip it is in
    if (glide && glide->arrived) {
      move.from = CGRectMake(glide->now[0], glide->now[1], glide->now[2], glide->now[3]);
      move.carried = YES;
      move.speed = glide->speed[0];
    }
    if (glide) SetTarget(glide, move.to);
    planned[captures++] = move;
  }
  gTargets = targets;
  [targets enumerateKeysAndObjectsUsingBlock:^(NSNumber *key, NSValue *to, BOOL *stop) {
    NORShot *shot = gShots[key];
    if (shot && !Close(shot->given, to.rectValue)) shot->current = NO;
  }];
  // Any non-closing cover still on a panning display that is not aimed on screen in this layout
  // (including windows already sliding out AND any orphaned entering/tiling cover from a rapid
  // switch) slides off with the strip so it never lingers on top of the new workspace.
  for (NORGlide *glide in gGlides.objectEnumerator) {
    if (glide->closing || (glide->live && !glide->arrived) ||
        [aimed containsObject:@(glide->window)] || ![panning containsObject:@(glide->display)]) {
      continue;
    }
    glide->kind = NORFrameLeave;
    glide->target[0] -= SlideDistance(glide->display, direction);
    SetOff(glide, NO);
    glide->aimedAt = mach_absolute_time();
  }
  // The windows coming in join the strip where it is, if one pans across their screen, clamped to
  // at most one screen width off-screen so rapid switches through an uncaptured/empty workspace
  // never leave a black gap between the leaving and entering workspaces.
  for (size_t i = 0; i < captures; i++) {
    double offset, speed;
    if (planned[i].kind != NORFrameEnter || !Pan(planned[i].display, &offset, &speed)) continue;
    double maxOffset = fabs(SlideDistance(planned[i].display, 1));
    if (offset > maxOffset) offset = maxOffset;
    if (offset < -maxOffset) offset = -maxOffset;
    planned[i].from.origin.x = planned[i].to.origin.x + offset;
    planned[i].carried = YES;
    planned[i].speed = speed;
  }

  // Detach any lingering covers for windows about to move (or on a panning display) so Cover()
  // can reuse them in-place, without ordering them out yet: ordering them out before Capture() /
  // DrawIntoCover() exposes the underlying window for 1-3 frames (flashing black if Chromium is
  // still re-compositing). Any cover not reused by `started` is ordered out atomically in the
  // same final SLSTransaction below.
  LingeringCover *deferred = calloc(MAX(gLingering.count, 1), sizeof(LingeringCover));
  size_t deferredCount = 0;
  for (size_t i = 0; i < captures; i++) {
    NORGlide *lingering = gLingering[@(planned[i].window)];
    if (lingering && DeferReleaseCover(lingering, &deferred[deferredCount])) deferredCount++;
  }
  for (NORGlide *lingering in gLingering.allValues) {
    if ([panning containsObject:@(lingering->display)] &&
        DeferReleaseCover(lingering, &deferred[deferredCount])) {
      deferredCount++;
    }
  }

  // A capture takes tens of milliseconds for a large window: capture in parallel, then create
  // covers serially on gQueue (gConnection / SLSNewWindow is not thread-safe)
  uint64_t now = mach_absolute_time();
  CGImageRef *images = calloc(MAX(captures, 1), sizeof(CGImageRef));
  BOOL *reusedShot = calloc(MAX(captures, 1), sizeof(BOOL));
  for (size_t i = 0; i < captures; i++) {
    if (planned[i].live) continue;
    NORShot *shot = gShots[@(planned[i].window)];
    if (planned[i].kind == NORFrameEnter && shot && shot->image) {
      images[i] = CGImageRetain(shot->image);
      reusedShot[i] = YES;
    } else if (planned[i].kind == NORFrameLeave && shot && shot->image &&
               fabs(shot->frame.size.width - planned[i].from.size.width) <= 2 &&
               fabs(shot->frame.size.height - planned[i].from.size.height) <= 2 &&
               Seconds(MAX(shot->capturedAt, shot->shownAt), now) < 0.8) {
      // Rapid switch: reuse the existing shot instead of capturing a window that may still be
      // re-compositing after alpha = 1 (which would poison gShots with a black Chromium frame).
      images[i] = CGImageRetain(shot->image);
      reusedShot[i] = YES;
    }
  }
  dispatch_apply(captures, DISPATCH_APPLY_AUTO, ^(size_t i) {
    if (!images[i] && !planned[i].live) images[i] = Capture(planned[i].window);
  });
  // If SLSHWCaptureWindowList transiently returned NULL for a window that has a cached shot,
  // reuse that shot rather than leaving the window uncovered (which flashes black on leave).
  for (size_t i = 0; i < captures; i++) {
    if (!images[i] && !planned[i].live) {
      NORShot *shot = gShots[@(planned[i].window)];
      if (shot && shot->image) {
        images[i] = CGImageRetain(shot->image);
        reusedShot[i] = YES;
      }
    }
  }
  NSMutableArray<NORGlide *> *started = [NSMutableArray arrayWithCapacity:captures];
  NSMutableArray<NORGlide *> *toDraw = [NSMutableArray arrayWithCapacity:captures];
  // The windows of live pans a new glide takes on from, to show through their own transform
  // again as the new glide hides them, so they do not flash where they belong first
  NSMutableArray<NSNumber *> *unpanned = [NSMutableArray array];
  for (size_t i = 0; i < captures; i++) {
    NSNumber *key = @(planned[i].window);
    // Only a live pan is under way for a planned window: the others were aimed anew
    NORGlide *under = gGlides[key];
    NORGlide *glide = nil;
    if (planned[i].live) {
      glide = [NORGlide new];
      glide->window = planned[i].window;
      glide->live = YES;
      glide->start = planned[i].from;
    } else if (images[i]) {
      if (planned[i].kind != NORFrameEnter && !reusedShot[i]) {
        // Of where the window was: it is moving
        KeepShot(planned[i].window, images[i], planned[i].from, NO);
      }
      NORShot *shot = gShots[key];
      glide = Cover(planned[i].window, planned[i].from, images[i], planned[i].to.size,
                    shot ? shot->seq : 0, YES);
      CGImageRelease(images[i]);
    }
    if (!glide) {
      if (under) Finish(under);
      continue;
    }
    if (glide->pendingImage) [toDraw addObject:glide];
    if (under) [unpanned addObject:key];
    glide->kind = planned[i].kind;
    glide->display = planned[i].display;
    Aim(glide, planned[i].to, YES);
    if (planned[i].carried) glide->speed[0] = planned[i].speed;
    gGlides[key] = glide;
    [started addObject:glide];
  }
  free(images);
  free(reusedShot);
  free(planned);
  if (started.count == 0) {
    BOOL orderedInTx = NO;
    if (deferredCount > 0) {
      CFTypeRef out = gTransactionCreate(gConnection);
      OrderOutDeferredLingering(out, deferred, deferredCount);
      if (out) {
        gCommit(out, 0);
        CFRelease(out);
        orderedInTx = YES;
      }
    }
    ReleaseDeferredLingering(deferred, deferredCount, orderedInTx);
    return;
  }

  // Draw all uncached covers in parallel (each has its own CGContextRef and SkyLight window)
  if (toDraw.count > 0) {
    dispatch_apply(toDraw.count, DISPATCH_APPLY_AUTO, ^(size_t i) {
      NORGlide *g = toDraw[i];
      DrawIntoCover(g->context, g->home, g->pendingImage, g->drawnSize, g->pendingReach);
      CGImageRelease(g->pendingImage);
      g->pendingImage = NULL;
    });
  }

  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (!transaction) {
    OrderOutDeferredLingering(NULL, deferred, deferredCount);
    ReleaseDeferredLingering(deferred, deferredCount, NO);
    return;
  }
  OrderOutDeferredLingering(transaction, deferred, deferredCount);
  for (NSNumber *window in unpanned) {
    CGRect real;
    if (gGetBounds(gConnection, window.unsignedIntValue, &real) == kCGErrorSuccess) {
      gSetTransform(transaction, window.unsignedIntValue, 0, 0, Showing(real, real));
    }
  }
  for (NORGlide *glide in started) {
    if (!glide->live) {
      CGRect initial = CGRectMake(glide->now[0], glide->now[1], glide->now[2], glide->now[3]);
      gSetTransform(transaction, glide->cover, 0, 0, Cropping(glide, initial.size, initial));
      gSetSystemAlpha(transaction, glide->cover, 1);
      gOrderGroup(transaction, glide->cover, 1, glide->window);
    }
    gSetSystemAlpha(transaction, glide->window, 0);
    // Move entering windows immediately in WindowServer so even a slow/100%-CPU app is already
    // at its target origin when the cover lands; AeroSpace still syncs AX (and any resize) in the
    // background. Skip live glides (no cover), which wait for AX arrival before setting alpha = 1.
    if (gTxMoveWindow && glide->kind == NORFrameEnter && !glide->live) {
      gTxMoveWindow(transaction, glide->window, CGPointMake(glide->target[0], glide->target[1]));
    }
  }
  gCommit(transaction, 0);
  CFRelease(transaction);
  ReleaseDeferredLingering(deferred, deferredCount, YES);
  StartTicking();
}

BOOL NORWindowShown(uint32_t window) {
  if (!gGlides || gGlides[@(window)]) return NO;
  CGRect frame;
  return gGetBounds(gConnection, window, &frame) == kCGErrorSuccess && OnScreen(frame);
}

BOOL NORGlidePlaced(uint32_t window) {
  NSValue *target = gTargets[@(window)];
  CGRect frame;
  if (!target || gGetBounds(gConnection, window, &frame) != kCGErrorSuccess) return NO;
  CGRect to = target.rectValue;
  return fabs(frame.origin.x - to.origin.x) <= 1 && fabs(frame.origin.y - to.origin.y) <= 1 &&
         OnScreen(frame);
}

void NORGlideSetSubLevel(uint32_t window, int subLevel) {
  if (!gShots) return;
  NORShot *shot = gShots[@(window)];
  if (shot && shot->cover && shot->coverSubLevel != subLevel) {
    shot->coverSubLevel = subLevel;
    gSetSubLevel(gConnection, shot->cover, subLevel);
  }
  NORGlide *glide = gGlides[@(window)];
  if (glide && glide->cover && glide->subLevel != subLevel) {
    glide->subLevel = subLevel;
    gSetSubLevel(gConnection, glide->cover, subLevel);
  }
  NORGlide *lingering = gLingering[@(window)];
  if (lingering && lingering->cover && lingering->subLevel != subLevel) {
    lingering->subLevel = subLevel;
    gSetSubLevel(gConnection, lingering->cover, subLevel);
  }
}

void NORGlideKeep(uint32_t window) {
  if (!gGlides || !Moves() || gGlides[@(window)] || gLingering[@(window)]) return;
  CGRect frame;
  if (gGetBounds(gConnection, window, &frame) != kCGErrorSuccess || !OnScreen(frame)) return;
  // Off the payload's queue, which answers AeroSpace
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    CGImageRef image = Capture(window);
    if (!image) return;
    dispatch_async(gQueue, ^{
      CGRect now;
      // Only of the window as it is, shown: not if it moved meanwhile, or is under a cover
      if (!gGlides[@(window)] && !gLingering[@(window)] &&
          gGetBounds(gConnection, window, &now) == kCGErrorSuccess &&
          CGRectEqualToRect(now, frame)) {
        KeepShot(window, image, frame, YES);
        // Pre-draw into the stashed cover off gQueue while idle so the next workspace switch skips
        // CGContextDrawImage / SLSDeviceLock on the critical path without ever blocking gQueue
        // (43-93 ms per window) when a switch arrives.
        NORShot *shot = gShots[@(window)];
        CGColorSpaceRef cs = CGImageGetColorSpace(image);
        BOOL sameCS = (!cs && !shot->coverColorSpace) ||
                      (cs && shot->coverColorSpace && CFEqual(shot->coverColorSpace, cs));
        if (gGlides.count == 0 && Seconds(gLastLayoutAt, mach_absolute_time()) >= 0.6 &&
            shot && shot->cover && shot->context && sameCS &&
            shot->coverHome.size.width + 2 >= frame.size.width &&
            shot->coverHome.size.height + 2 >= frame.size.height) {
          static dispatch_queue_t preDrawQueue;
          static dispatch_once_t once;
          dispatch_once(&once, ^{
            preDrawQueue = dispatch_queue_create("noren.dock.predraw", DISPATCH_QUEUE_SERIAL);
          });
          uint32_t cover = shot->cover;
          CGContextRef context = shot->context;
          CGRect home = shot->coverHome;
          CGSize clipped = shot->coverClipped;
          double resolution = shot->coverResolution;
          CGColorSpaceRef coverCS = shot->coverColorSpace;
          int level = shot->coverLevel;
          int subLevel = shot->coverSubLevel;
          uint64_t seq = shot->seq;
          shot->cover = 0;
          shot->context = NULL;
          shot->coverColorSpace = NULL;
          shot->coverDrawn = NO;
          CGImageRetain(image);
          dispatch_async(preDrawQueue, ^{
            DrawIntoCover(context, home, image, frame.size, frame.size);
            CGImageRelease(image);
            dispatch_async(gQueue, ^{
              NORShot *cur = gShots[@(window)];
              if (cur && !cur->cover && cur->seq == seq) {
                cur->cover = cover;
                cur->context = context;
                cur->coverHome = home;
                cur->coverClipped = clipped;
                cur->coverResolution = resolution;
                cur->coverColorSpace = coverCS;
                cur->coverLevel = level;
                cur->coverSubLevel = subLevel;
                cur->coverDrawnSize = frame.size;
                cur->coverDrawn = YES;
              } else {
                if (coverCS) CGColorSpaceRelease(coverCS);
                NORDrawnWindowRelease(cover, context);
              }
            });
          });
        }
      }
      CGImageRelease(image);
    });
  });
}

void NORGlideClose(uint32_t window) {
  if (!gGlides) return;
  NSNumber *key = @(window);
  NORShot *shot = gShots[key];
  ForgetShot(key);
  NORGlide *glide = gGlides[key];
  if (glide && glide->live) {
    // Nothing of it is left to show
    Finish(glide);
    glide = nil;
  }
  if (glide) {
    // Its cover goes on from where it is
    if (!glide->closing) FadeOut(glide);
    return;
  }
  NORGlide *lingering = gLingering[key];
  if (lingering) {
    [gLingering removeObjectForKey:key];
    if (lingering->cover) {
      gGlides[key] = lingering;
      FadeOut(lingering);
      StartTicking();
      return;
    }
  }
  // Its capture, if that is of it where it was, on screen
  if (!Moves() || !shot || !shot->current || !OnScreen(shot->frame)) return;
  glide = Cover(window, shot->frame, shot->image, shot->frame.size, 0, NO);
  if (!glide) return;
  gGlides[key] = glide;
  // In front of its level: the window it stood for, mostly the focused one, is gone
  gOrderWindow(gConnection, glide->cover, 1, 0);
  FadeOut(glide);
  StartTicking();
}

void NORGlideRepair(void) {
  // Started (NORGlideStart), or the calls below are not there; skip while glides are animating
  // so synchronous SkyLight IPCs never stall the 120 Hz ticker on gQueue.
  if (!gGlides || gGlides.count > 0) return;
  pid_t dock = getpid();
  NSArray<NSDictionary *> *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
      kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
  CFTypeRef transaction = NULL;
  for (NSDictionary *info in windows) {
    // The Dock's own windows (covers, shades) are where they are drawn
    if ([info[(id)kCGWindowLayer] intValue] != 0 || [info[(id)kCGWindowOwnerPID] intValue] == dock) {
      continue;
    }
    uint32_t window = [info[(id)kCGWindowNumber] unsignedIntValue];
    if (gGlides[@(window)]) continue;
    CGRect frame;
    CGAffineTransform now;
    if (gGetBounds(gConnection, window, &frame) != kCGErrorSuccess ||
        gGetTransform(gConnection, window, &now) != kCGErrorSuccess) {
      continue;
    }
    CGAffineTransform own = Showing(frame, frame);
    if (fabs(now.a - own.a) < 0.001 && fabs(now.d - own.d) < 0.001 && fabs(now.b) < 0.001 &&
        fabs(now.c) < 0.001 && fabs(now.tx - own.tx) < 0.5 && fabs(now.ty - own.ty) < 0.5) {
      continue;
    }
    if (!transaction) transaction = gTransactionCreate(gConnection);
    if (!transaction) return;
    gSetTransform(transaction, window, 0, 0, own);
  }
  if (!transaction) return;
  gCommit(transaction, 0);
  CFRelease(transaction);
}

void NORGlideGrow(uint32_t window, double progress) {
  CGRect frame;
  if (gGetBounds(gConnection, window, &frame) != kCGErrorSuccess) return;
  CGRect shown = frame;
  if (progress < 1 && Moves()) {
    // The glide's spring, from kGrowFrom to 1 over the fade
    double omega = 2 * M_PI / NOR_GLIDE_RESPONSE;
    double t = progress * NOR_FADE;
    // Setting off at speed, as a glide does (Aim)
    double scale = 1 - (1 - kGrowFrom) * exp(-omega * t);
    shown = CGRectInset(frame, frame.size.width * (1 - scale) / 2,
                        frame.size.height * (1 - scale) / 2);
  }
  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (!transaction) return;
  gSetTransform(transaction, window, 0, 0, Showing(frame, shown));
  gCommit(transaction, 0);
  CFRelease(transaction);
}

BOOL NORGlideStart(void *skyLight, int connection, dispatch_queue_t queue) {
  gGetBounds = dlsym(skyLight, "SLSGetWindowBounds");
  gGetLevel = dlsym(skyLight, "SLSGetWindowLevel");
  gGetSubLevel = dlsym(skyLight, "SLSGetWindowSubLevel");
  gCapture = dlsym(skyLight, "SLSHWCaptureWindowList");
  gNewRegion = dlsym(RTLD_DEFAULT, "CGSNewRegionWithRect");
  gEmptyRegion = dlsym(RTLD_DEFAULT, "CGRegionCreateEmptyRegion");
  gNewWindow = dlsym(skyLight, "SLSNewWindowWithOpaqueShapeAndContext");
  gReleaseWindow = dlsym(skyLight, "SLSReleaseWindow");
  gOrderWindow = dlsym(skyLight, "SLSOrderWindow");
  gSetEventShape = dlsym(skyLight, "SLSSetWindowEventShape");
  gSetTags = dlsym(skyLight, "SLSSetWindowTags");
  gSetOpacity = dlsym(skyLight, "SLSSetWindowOpacity");
  gSetResolution = dlsym(skyLight, "SLSSetWindowResolution");
  gSetColorSpace = dlsym(skyLight, "SLSSetWindowColorSpace");
  gSetLevel = dlsym(skyLight, "SLSSetWindowLevel");
  gSetSubLevel = dlsym(skyLight, "SLSSetWindowSubLevel");
  gContextCreate = dlsym(skyLight, "SLWindowContextCreate");
  gTransactionCreate = dlsym(skyLight, "SLSTransactionCreate");
  gCommit = dlsym(skyLight, "SLSTransactionCommit");
  gSetTransform = dlsym(skyLight, "SLSTransactionSetWindowTransform");
  gOrderGroup = dlsym(skyLight, "SLSTransactionOrderWindowGroup");
  gTxOrderWindow = dlsym(skyLight, "SLSTransactionOrderWindow");
  gTxMoveWindow = dlsym(skyLight, "SLSTransactionMoveWindowWithGroup");
  gSetSystemAlpha = dlsym(skyLight, "SLSTransactionSetWindowSystemAlpha");
  gGetTransform = dlsym(skyLight, "SLSGetWindowTransform");
  gSetClip = dlsym(skyLight, "SLSSetWindowClipShape");
  if (!gGetBounds || !gGetLevel || !gGetSubLevel || !gCapture || !gNewRegion || !gEmptyRegion ||
      !gNewWindow || !gReleaseWindow || !gOrderWindow || !gSetEventShape || !gSetTags ||
      !gSetOpacity || !gSetResolution ||
      !gSetLevel || !gSetSubLevel || !gContextCreate || !gTransactionCreate || !gCommit ||
      !gSetTransform || !gOrderGroup || !gSetSystemAlpha || !gGetTransform ||
      !gSetClip) {
    return NO;
  }
  gConnection = connection;
  gQueue = queue;
  mach_timebase_info(&gTimebase);
  gGlides = [NSMutableDictionary dictionary];
  gLingering = [NSMutableDictionary dictionary];
  gTargets = @{};
  gShots = [NSMutableDictionary dictionary];
  gShotOrder = [NSMutableArray array];
  ReadMotion();
  // Distributed notifications come through the main run loop
  dispatch_async(dispatch_get_main_queue(), ^{
    [NSDistributedNotificationCenter.defaultCenter addObserverForName:@NOR_MOTION_CHANGED
                                                               object:nil
                                                                queue:nil
                                                           usingBlock:^(NSNotification *note) {
                                                             dispatch_async(queue, ^{
                                                               ReadMotion();
                                                             });
                                                           }];
  });
  return YES;
}
