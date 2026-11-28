// Window motion, the way yabai animates windows (window_manager_animate_window_list_async in
// src/window_manager.c, do_window_swap_proxy_in and _out in src/osax/payload.m). Before AeroSpace
// moves a window, a window of the Dock's, the cover, takes a still capture of it and its place,
// one above it in its window group, and the real window's system alpha goes to 0. AeroSpace then
// moves the real window, and the cover's transform carries the capture from the old frame to the
// new one on a critically damped spring: no overshoot, and a new target for a window still gliding
// re-aims its cover from where it is, its velocity kept. When the cover has settled and the real
// window has moved, the cover goes on to where the window really is, if that is elsewhere: an app
// may round the size it is given (a terminal, to whole cells). Not sooner: Accessibility sets a
// frame in steps (size, position, size again), and the steps between are no place to aim at. Then
// the real window shows again, and a moment later the cover goes.
//
// AeroSpace lays out every window on every refresh, mostly to where it already is. A window glides
// only when its target differs from the one it was given last, and only on screen. A workspace
// switch has AeroSpace hide the old workspace's windows in a corner and bring the new one's back:
// the screen pans, as Spaces do. The windows leaving slide off it by its width, the way the switch
// goes, and the ones coming slide in from the other side, all on the same spring; a cover shows its
// window where it belongs while the app is still being asked to move it, which may take a moment.
// A window hidden in a corner cannot be captured (the window server gives the sliver on screen), so
// each window's latest capture is kept (gShots, the kShotsKept latest), and a window panning in
// shows the one taken as it last left or moved. One with none, none being kept since the Dock
// started, is panned in itself, live: hidden until its app has it where AeroSpace put it, then shown
// there through a transform that carries it in from the side. Not sooner: the window server shifts a
// window's transform along with the window when its app moves it, so a move during the pan would
// jump it. Every window moves at once while motion is off: noren's
// setting (NOR_MOTION_KEY), or Reduce Motion.
#import "glide.h"

#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

#import "DockProtocol.h"

// A glide has settled once it is this close to its target, in points, and this slow, in points a
// second
static const double kSettledDistance = 0.5;
static const double kSettledSpeed = 20;
// How long a settled cover waits for its window to move, and how long any glide lasts at most, in
// seconds; a window panning in waits the longest, as its app may be slow to bring it back, and one
// panning in live waits up to kArrival for its app before it pans
static const double kMoveWait = 0.4;
static const double kLongest = 0.8;
static const double kArrival = 1.0;
// How many windows' latest captures are kept for panning back in
static const NSUInteger kShotsKept = 24;
// How often the covers step
static const NSTimeInterval kFrame = 1.0 / 120;
// How long a cover stays after its window shows again: the window server may take a frame or two to
// draw a window back in, and the cover keeps the place meanwhile
static const NSTimeInterval kCoverLinger = 1.0 / 30;
// The scale a window grows in from
static const double kGrowFrom = 0.96;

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
typedef CGError (*SLSSetWindowLevelFunction)(int, uint32_t, int);
typedef CGContextRef (*SLWindowContextCreateFunction)(int, uint32_t, CFDictionaryRef);
typedef CFTypeRef (*SLSTransactionCreateFunction)(int);
typedef CGError (*SLSTransactionCommitFunction)(CFTypeRef, int);
typedef CGError (*SLSTransactionSetWindowTransformFunction)(CFTypeRef, uint32_t, int, int,
                                                             CGAffineTransform);
typedef CGError (*SLSTransactionOrderWindowGroupFunction)(CFTypeRef, uint32_t, int, uint32_t);
typedef CGError (*SLSTransactionSetWindowSystemAlphaFunction)(CFTypeRef, uint32_t, float);
typedef CGError (*SLSGetWindowTransformFunction)(int, uint32_t, CGAffineTransform *);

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
static SLSSetWindowLevelFunction gSetLevel;
static SLSSetWindowLevelFunction gSetSubLevel;
static SLWindowContextCreateFunction gContextCreate;
static SLSTransactionCreateFunction gTransactionCreate;
static SLSTransactionCommitFunction gCommit;
static SLSTransactionSetWindowTransformFunction gSetTransform;
static SLSTransactionOrderWindowGroupFunction gOrderGroup;
static SLSTransactionSetWindowSystemAlphaFunction gSetSystemAlpha;
static SLSGetWindowTransformFunction gGetTransform;

// A window gliding under its cover
@interface NORGlide : NSObject {
 @public
  uint32_t window;
  uint32_t cover;
  CGContextRef context;
  CGRect home;        // the cover's own frame: where the window was when captured
  double now[4];      // the frame the cover shows: x, y, width, height
  double speed[4];    // and how fast each changes, a second
  double target[4];
  CGRect aimedFrom;   // the real window's frame when the cover was last aimed
  BOOL realAimed;     // aimed at where the real window really is, after settling
  NORFrameKind kind;  // gliding, sliding in or sliding out
  BOOL live;          // panning in itself, through its transform, with no cover (cover is 0)
  BOOL arrived;       // a live one: its app has it where it goes, and the pan is under way
  CGRect start;       // a live one: where its pan starts
  uint64_t aimedAt;   // mach time
}
@end

@implementation NORGlide
- (void)dealloc {
  if (context) CGContextRelease(context);
}
@end

static int gConnection;
static dispatch_queue_t gQueue;
static mach_timebase_info_data_t gTimebase;
static BOOL gMotion = YES;
// The glides under way, by window id
static NSMutableDictionary<NSNumber *, NORGlide *> *gGlides;
// The frame each window on screen was last given, by window id
static NSDictionary<NSNumber *, NSValue *> *gTargets;
// The latest capture of each window, by window id, and the ids from least to most recent
static NSMutableDictionary<NSNumber *, id> *gShots;
static NSMutableArray<NSNumber *> *gShotOrder;
static dispatch_source_t gTicker;
static uint64_t gLastTick;

static double Seconds(uint64_t from, uint64_t to) {
  return (double)(to - from) * gTimebase.numer / gTimebase.denom / NSEC_PER_SEC;
}

static BOOL Close(CGRect a, CGRect b) {
  return fabs(a.origin.x - b.origin.x) <= 1 && fabs(a.origin.y - b.origin.y) <= 1 &&
         fabs(a.size.width - b.size.width) <= 1 && fabs(a.size.height - b.size.height) <= 1;
}

static void KeepShot(uint32_t window, CGImageRef image) {
  NSNumber *key = @(window);
  [gShotOrder removeObject:key];
  [gShotOrder addObject:key];
  gShots[key] = (__bridge id)image;
  while (gShotOrder.count > kShotsKept) {
    [gShots removeObjectForKey:gShotOrder[0]];
    [gShotOrder removeObjectAtIndex:0];
  }
}

// How far a window at `frame` slides: its screen's width
static double SlideDistance(CGRect frame) {
  CGDirectDisplayID display;
  uint32_t count = 0;
  CGPoint centre = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
  if (CGGetDisplaysWithPoint(centre, 1, &display, &count) != kCGErrorSuccess || count == 0) {
    display = CGMainDisplayID();
  }
  return CGDisplayBounds(display).size.width;
}

// Whether at least half of `frame` is on a screen
static BOOL OnScreen(CGRect frame) {
  double area = frame.size.width * frame.size.height;
  if (area <= 0) return NO;
  CGDirectDisplayID displays[16];
  uint32_t count = 0;
  if (CGGetActiveDisplayList(16, displays, &count) != kCGErrorSuccess) return NO;
  for (uint32_t i = 0; i < count; i++) {
    CGRect shown = CGRectIntersection(frame, CGDisplayBounds(displays[i]));
    if (shown.size.width * shown.size.height >= area / 2) return YES;
  }
  return NO;
}

static BOOL Moves(void) {
  return gMotion && !NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion;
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

static void SetTarget(NORGlide *glide, CGRect frame) {
  glide->target[0] = frame.origin.x;
  glide->target[1] = frame.origin.y;
  glide->target[2] = frame.size.width;
  glide->target[3] = frame.size.height;
}

// Aims `glide` at `frame`. A glide `starting` sets off at the speed that has it ease out from its
// first frame (a critically damped spring at rest would ease in, which reads as a delay); one under
// way keeps its speed.
static void Aim(NORGlide *glide, CGRect frame, BOOL starting) {
  SetTarget(glide, frame);
  if (starting) {
    double omega = 2 * M_PI / NOR_GLIDE_RESPONSE;
    for (int i = 0; i < 4; i++) glide->speed[i] = -omega * (glide->now[i] - glide->target[i]);
  }
  CGRect real;
  glide->aimedFrom = gGetBounds(gConnection, glide->window, &real) == kCGErrorSuccess ? real : frame;
  glide->realAimed = NO;
  glide->aimedAt = mach_absolute_time();
}

uint32_t NORDrawnWindowCreate(CGRect frame, double resolution, int level, int subLevel,
                              CGContextRef *context) {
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
  gSetLevel(gConnection, drawn, level);
  gSetSubLevel(gConnection, drawn, subLevel);
  *context = gContextCreate(gConnection, drawn, NULL);
  if (!*context) {
    gReleaseWindow(gConnection, drawn);
    return 0;
  }
  return drawn;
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

// A cover for `window`, at `frame`, showing `image`, at the window's level; nil when the window
// server makes none
static NORGlide *Cover(uint32_t window, CGRect frame, CGImageRef image) {
  int level = 0;
  gGetLevel(gConnection, window, &level);
  CGContextRef context = NULL;
  uint32_t cover =
      NORDrawnWindowCreate(frame, (double)CGImageGetWidth(image) / frame.size.width, level,
                           gGetSubLevel(gConnection, window), &context);
  if (!cover) return nil;
  CGRect local = {CGPointZero, frame.size};
  CGContextClearRect(context, local);
  CGContextDrawImage(context, local, image);
  CGContextFlush(context);

  NORGlide *glide = [NORGlide new];
  glide->window = window;
  glide->cover = cover;
  glide->context = context;
  glide->home = frame;
  glide->now[0] = frame.origin.x;
  glide->now[1] = frame.origin.y;
  glide->now[2] = frame.size.width;
  glide->now[3] = frame.size.height;
  return glide;
}

// Shows `glide`'s window again, and takes its cover away a moment later (at once for a window that
// left: it is in its corner). A live one is shown where it is, its transform its own again.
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
    return;
  }
  NSTimeInterval linger = glide->kind == NORFrameLeave ? 0 : kCoverLinger;
  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (transaction) {
    gSetSystemAlpha(transaction, glide->window, 1);
    gCommit(transaction, 0);
    CFRelease(transaction);
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(linger * NSEC_PER_SEC)), gQueue, ^{
    // Out of its window's group first, then out and let go
    CFTypeRef out = gTransactionCreate(gConnection);
    if (out) {
      gOrderGroup(out, glide->cover, 0, glide->window);
      gCommit(out, 0);
      CFRelease(out);
    }
    NORDrawnWindowRelease(glide->cover, glide->context);
    glide->context = NULL;
  });
}

static void Tick(void) {
  uint64_t now = mach_absolute_time();
  double dt = MIN(Seconds(gLastTick, now), 4 * kFrame);
  gLastTick = now;
  NSMutableArray<NORGlide *> *finished = [NSMutableArray array];
  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (!transaction) return;
  for (NORGlide *glide in gGlides.allValues) {
    CGRect real;
    if (gGetBounds(gConnection, glide->window, &real) != kCGErrorSuccess) {
      // Closed meanwhile
      [finished addObject:glide];
      continue;
    }
    double elapsed = Seconds(glide->aimedAt, now);
    CGRect aimed = CGRectMake(glide->target[0], glide->target[1], glide->target[2],
                              glide->target[3]);
    if (glide->live && !glide->arrived) {
      // There once its top-left is: an app may round the size it is given
      if (fabs(real.origin.x - aimed.origin.x) <= 1 && fabs(real.origin.y - aimed.origin.y) <= 1) {
        // Shown at the side, from where the pan sets off at speed
        glide->arrived = YES;
        glide->now[0] = glide->start.origin.x;
        glide->now[1] = glide->start.origin.y;
        glide->now[2] = real.size.width;
        glide->now[3] = real.size.height;
        Aim(glide, real, YES);
        gSetTransform(transaction, glide->window, 0, 0, Showing(real, glide->start));
        gSetSystemAlpha(transaction, glide->window, 1);
      } else if (elapsed > kArrival) {
        [finished addObject:glide];
      }
      continue;
    }
    BOOL moved = !Close(real, glide->aimedFrom);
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
    gSetTransform(transaction, glide->cover, 0, 0, Showing(glide->home, shown));
    if (settled && moved && glide->kind != NORFrameLeave && !glide->realAimed &&
        !Close(real, aimed) && elapsed < kLongest) {
      glide->realAimed = YES;
      SetTarget(glide, real);
    } else if ((settled && (moved || (glide->kind != NORFrameEnter && elapsed > kMoveWait))) ||
               elapsed > kLongest) {
      [finished addObject:glide];
    }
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

// A window to cover: where its cover starts, where it goes, and how
typedef struct {
  uint32_t window;
  CGRect from;
  CGRect to;
  NORFrameKind kind;
  BOOL live;
} Move;

// The move for `frame`, if it moves with motion; `targets` takes the frame a window on screen gets
static BOOL Plan(const NORFrame *frame, NSMutableDictionary<NSNumber *, NSValue *> *targets,
                 Move *move) {
  NSNumber *key = @(frame->window);
  CGRect bounds;
  if (gGetBounds(gConnection, frame->window, &bounds) != kCGErrorSuccess) {
    [gShots removeObjectForKey:key];
    [gShotOrder removeObject:key];
    return NO;
  }
  CGRect to = CGRectMake(frame->x, frame->y, frame->width, frame->height);
  if (to.size.width <= 0 || to.size.height <= 0) to.size = bounds.size;
  if (frame->kind != NORFrameLeave) targets[key] = [NSValue valueWithRect:to];
  *move = (Move){.window = frame->window, .from = bounds, .to = to, .kind = frame->kind};
  switch (frame->kind) {
    case NORFrameTile: {
      NSValue *last = gTargets[key];
      return last && !Close(last.rectValue, to) && !Close(bounds, to) && OnScreen(bounds) &&
             OnScreen(to);
    }
    case NORFrameEnter:
      if (frame->direction == 0 || !OnScreen(to)) return NO;
      move->from = CGRectOffset(to, frame->direction * SlideDistance(to), 0);
      move->live = !gShots[key];
      return YES;
    case NORFrameLeave: {
      // A window still coming in leaves from where its cover is, the real one maybe not there yet
      NORGlide *glide = gGlides[key];
      CGRect shown = glide && !glide->live ? CGRectMake(glide->now[0], glide->now[1], glide->now[2],
                                        glide->now[3])
                           : bounds;
      if (frame->direction == 0 || !OnScreen(shown)) return NO;
      move->to = CGRectOffset(shown, -frame->direction * SlideDistance(shown), 0);
      return YES;
    }
  }
  return NO;
}

void NORGlideLayout(NSData *data, NSSet<NSNumber *> *skip) {
  const NORFrame *frames = data.bytes;
  NSUInteger count = data.length / sizeof(NORFrame);
  BOOL moves = Moves();
  NSMutableDictionary<NSNumber *, NSValue *> *targets =
      [NSMutableDictionary dictionaryWithCapacity:count];
  Move *planned = calloc(MAX(count, 1), sizeof(Move));
  size_t captures = 0;
  // A window named twice is moved once, by its last frame
  NSMutableSet<NSNumber *> *seen = [NSMutableSet setWithCapacity:count];
  for (NSUInteger i = count; i-- > 0;) {
    if ([seen containsObject:@(frames[i].window)]) continue;
    [seen addObject:@(frames[i].window)];
    Move move;
    if (!Plan(&frames[i], targets, &move) || !moves || [skip containsObject:@(move.window)]) {
      continue;
    }
    NORGlide *glide = gGlides[@(move.window)];
    if (glide && glide->live) {
      // A live pan has no cover to go on with: the window is shown, and moves anew
      Finish(glide);
      glide = nil;
    }
    if (glide) {
      // Under way: on from where its cover is
      glide->kind = move.kind;
      Aim(glide, move.to, NO);
      continue;
    }
    planned[captures++] = move;
  }
  gTargets = targets;

  // A capture takes tens of milliseconds for a large window: all at once
  CGImageRef *images = calloc(MAX(captures, 1), sizeof(CGImageRef));
  for (size_t i = 0; i < captures; i++) {
    if (planned[i].kind == NORFrameEnter && !planned[i].live) {
      images[i] = CGImageRetain((__bridge CGImageRef)gShots[@(planned[i].window)]);
    }
  }
  dispatch_apply(captures, DISPATCH_APPLY_AUTO, ^(size_t i) {
    if (images[i] || planned[i].live) return;
    uint32_t window = planned[i].window;
    CFArrayRef list = gCapture(gConnection, &window, 1, (1 << 11) | (1 << 8));
    if (!list) return;
    if (CFArrayGetCount(list) > 0) {
      images[i] = (CGImageRef)CFRetain(CFArrayGetValueAtIndex(list, 0));
    }
    CFRelease(list);
  });
  NSMutableArray<NORGlide *> *started = [NSMutableArray arrayWithCapacity:captures];
  for (size_t i = 0; i < captures; i++) {
    NORGlide *glide;
    if (planned[i].live) {
      glide = [NORGlide new];
      glide->window = planned[i].window;
      glide->live = YES;
      glide->start = planned[i].from;
    } else {
      if (!images[i]) continue;
      if (planned[i].kind != NORFrameEnter) KeepShot(planned[i].window, images[i]);
      glide = Cover(planned[i].window, planned[i].from, images[i]);
      CGImageRelease(images[i]);
      if (!glide) continue;
    }
    NORGlide *under = gGlides[@(planned[i].window)];
    if (under) Finish(under);
    glide->kind = planned[i].kind;
    Aim(glide, planned[i].to, YES);
    gGlides[@(planned[i].window)] = glide;
    [started addObject:glide];
  }
  free(images);
  free(planned);
  if (started.count == 0) return;

  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (!transaction) return;
  for (NORGlide *glide in started) {
    if (!glide->live) gOrderGroup(transaction, glide->cover, 1, glide->window);
    gSetSystemAlpha(transaction, glide->window, 0);
  }
  gCommit(transaction, 0);
  CFRelease(transaction);
  StartTicking();
}

BOOL NORWindowShown(uint32_t window) {
  CGRect frame;
  return gGlides && gGetBounds(gConnection, window, &frame) == kCGErrorSuccess && OnScreen(frame);
}

void NORGlideRepair(void) {
  // Started (NORGlideStart), or the calls below are not there
  if (!gGlides) return;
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
  gSetLevel = dlsym(skyLight, "SLSSetWindowLevel");
  gSetSubLevel = dlsym(skyLight, "SLSSetWindowSubLevel");
  gContextCreate = dlsym(skyLight, "SLWindowContextCreate");
  gTransactionCreate = dlsym(skyLight, "SLSTransactionCreate");
  gCommit = dlsym(skyLight, "SLSTransactionCommit");
  gSetTransform = dlsym(skyLight, "SLSTransactionSetWindowTransform");
  gOrderGroup = dlsym(skyLight, "SLSTransactionOrderWindowGroup");
  gSetSystemAlpha = dlsym(skyLight, "SLSTransactionSetWindowSystemAlpha");
  gGetTransform = dlsym(skyLight, "SLSGetWindowTransform");
  if (!gGetBounds || !gGetLevel || !gGetSubLevel || !gCapture || !gNewRegion || !gEmptyRegion ||
      !gNewWindow || !gReleaseWindow || !gOrderWindow || !gSetEventShape || !gSetTags ||
      !gSetOpacity || !gSetResolution ||
      !gSetLevel || !gSetSubLevel || !gContextCreate || !gTransactionCreate || !gCommit ||
      !gSetTransform || !gOrderGroup || !gSetSystemAlpha || !gGetTransform) {
    return NO;
  }
  gConnection = connection;
  gQueue = queue;
  mach_timebase_info(&gTimebase);
  gGlides = [NSMutableDictionary dictionary];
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
