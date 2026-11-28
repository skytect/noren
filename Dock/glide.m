// Window motion, the way yabai animates windows (window_manager_animate_window_list_async in
// src/window_manager.c, do_window_swap_proxy_in and _out in src/osax/payload.m). Before AeroSpace
// moves a window, a window of the Dock's, the cover, takes a still capture of it and its place,
// one above it in its window group, and the real window's system alpha goes to 0. AeroSpace then
// moves the real window, and the cover's transform carries the capture from the old frame to the
// new one on a critically damped spring: no overshoot, and a new target for a window still gliding
// re-aims its cover from where it is, its velocity kept. Once the real window has moved, the cover
// aims at where it really is, as an app may round the size it is given (a terminal, to whole
// cells). When the cover has settled, the real window shows again and the cover goes.
//
// AeroSpace lays out every window on every refresh, mostly to where it already is. A window glides
// only when its target differs from the one it was given last, and only on screen: a window coming
// from or going to a corner, where AeroSpace hides another workspace's windows, moves at once. So
// does every window while motion is off: noren's setting (NOR_MOTION_KEY), or Reduce Motion.
#import "glide.h"

#import <AppKit/AppKit.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

#import "DockProtocol.h"

// The spring's response, in seconds: about how long a glide takes to cover most of its way
static const double kResponse = 0.2;
// A glide has settled once it is this close to its target, in points, and this slow, in points a
// second
static const double kSettledDistance = 0.5;
static const double kSettledSpeed = 20;
// How long a settled cover waits for its window to move, and how long any glide lasts at most, in
// seconds
static const double kMoveWait = 0.4;
static const double kLongest = 0.8;
// How often the covers step
static const NSTimeInterval kFrame = 1.0 / 120;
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

static SLSGetWindowBoundsFunction gGetBounds;
static SLSGetWindowLevelFunction gGetLevel;
static SLSGetWindowSubLevelFunction gGetSubLevel;
static SLSHWCaptureWindowListFunction gCapture;
static CGSNewRegionWithRectFunction gNewRegion;
static CGRegionCreateEmptyRegionFunction gEmptyRegion;
static SLSNewWindowWithOpaqueShapeAndContextFunction gNewWindow;
static SLSReleaseWindowFunction gReleaseWindow;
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
  BOOL moved;         // the real window has left aimedFrom since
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
static dispatch_source_t gTicker;
static uint64_t gLastTick;

static double Seconds(uint64_t from, uint64_t to) {
  return (double)(to - from) * gTimebase.numer / gTimebase.denom / NSEC_PER_SEC;
}

static BOOL Close(CGRect a, CGRect b) {
  return fabs(a.origin.x - b.origin.x) <= 1 && fabs(a.origin.y - b.origin.y) <= 1 &&
         fabs(a.size.width - b.size.width) <= 1 && fabs(a.size.height - b.size.height) <= 1;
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
  double omega = 2 * M_PI / kResponse;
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

static void Aim(NORGlide *glide, CGRect frame) {
  SetTarget(glide, frame);
  CGRect real;
  glide->aimedFrom = gGetBounds(gConnection, glide->window, &real) == kCGErrorSuccess ? real : frame;
  glide->moved = NO;
  glide->aimedAt = mach_absolute_time();
}

// A cover for `window`, at `frame`, showing `image`, at the window's level; nil when the window
// server makes none
static NORGlide *Cover(uint32_t window, CGRect frame, CGImageRef image) {
  CFTypeRef region = NULL;
  if (gNewRegion(&frame, &region) != kCGErrorSuccess || !region) return nil;
  CFTypeRef empty = gEmptyRegion();
  uint64_t tags = kCoverTag;
  uint32_t cover = 0;
  gNewWindow(gConnection, 2, region, empty, 13 | (1 << 18), &tags, 0, 0, 64, &cover, NULL);
  CFRelease(region);
  if (empty) CFRelease(empty);
  if (!cover) return nil;
  uint64_t noShadow = kNoShadowTag;
  gSetTags(gConnection, cover, &noShadow, 64);
  gSetOpacity(gConnection, cover, false);
  gSetResolution(gConnection, cover, (double)CGImageGetWidth(image) / frame.size.width);
  int level = 0;
  gGetLevel(gConnection, window, &level);
  gSetLevel(gConnection, cover, level);
  gSetSubLevel(gConnection, cover, gGetSubLevel(gConnection, window));
  CGContextRef context = gContextCreate(gConnection, cover, NULL);
  if (!context) {
    gReleaseWindow(gConnection, cover);
    return nil;
  }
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

// Shows `glide`'s window again and takes its cover away
static void Finish(NORGlide *glide) {
  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (transaction) {
    gSetSystemAlpha(transaction, glide->window, 1);
    gOrderGroup(transaction, glide->cover, 0, glide->window);
    gCommit(transaction, 0);
    CFRelease(transaction);
  }
  gReleaseWindow(gConnection, glide->cover);
  [gGlides removeObjectForKey:@(glide->window)];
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
    if (!glide->moved && !Close(real, glide->aimedFrom)) glide->moved = YES;
    if (glide->moved) SetTarget(glide, real);
    BOOL settled = YES;
    for (int i = 0; i < 4; i++) {
      Step(&glide->now[i], &glide->speed[i], glide->target[i], dt);
      settled = settled && fabs(glide->now[i] - glide->target[i]) < kSettledDistance &&
                fabs(glide->speed[i]) < kSettledSpeed;
    }
    CGRect shown = CGRectMake(glide->now[0], glide->now[1], MAX(glide->now[2], 1),
                              MAX(glide->now[3], 1));
    gSetTransform(transaction, glide->cover, 0, 0, Showing(glide->home, shown));
    double elapsed = Seconds(glide->aimedAt, now);
    if ((settled && (glide->moved || elapsed > kMoveWait)) || elapsed > kLongest) {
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

void NORGlideLayout(NSData *data, NSSet<NSNumber *> *skip) {
  const NORFrame *frames = data.bytes;
  NSUInteger count = data.length / sizeof(NORFrame);
  BOOL moves = Moves();
  NSMutableDictionary<NSNumber *, NSValue *> *targets =
      [NSMutableDictionary dictionaryWithCapacity:count];
  // The windows to capture, where each is and where it goes
  uint32_t *windows = calloc(MAX(count, 1), sizeof(uint32_t));
  CGRect *from = calloc(MAX(count, 1), sizeof(CGRect));
  CGRect *to = calloc(MAX(count, 1), sizeof(CGRect));
  size_t captures = 0;
  for (NSUInteger i = 0; i < count; i++) {
    NSNumber *key = @(frames[i].window);
    CGRect frame = CGRectMake(frames[i].x, frames[i].y, frames[i].width, frames[i].height);
    targets[key] = [NSValue valueWithRect:frame];
    NSValue *last = gTargets[key];
    if (!moves || !last || Close(last.rectValue, frame) || [skip containsObject:key]) continue;
    NORGlide *glide = gGlides[key];
    if (glide) {
      Aim(glide, frame);
      continue;
    }
    CGRect bounds;
    if (gGetBounds(gConnection, frames[i].window, &bounds) != kCGErrorSuccess ||
        Close(bounds, frame) || !OnScreen(bounds) || !OnScreen(frame)) {
      continue;
    }
    windows[captures] = frames[i].window;
    from[captures] = bounds;
    to[captures] = frame;
    captures++;
  }
  gTargets = targets;

  // A capture takes tens of milliseconds for a large window: all at once
  CGImageRef *images = calloc(MAX(captures, 1), sizeof(CGImageRef));
  dispatch_apply(captures, DISPATCH_APPLY_AUTO, ^(size_t i) {
    uint32_t window = windows[i];
    CFArrayRef list = gCapture(gConnection, &window, 1, (1 << 11) | (1 << 8));
    if (!list) return;
    if (CFArrayGetCount(list) > 0) {
      images[i] = (CGImageRef)CFRetain(CFArrayGetValueAtIndex(list, 0));
    }
    CFRelease(list);
  });
  NSMutableArray<NORGlide *> *started = [NSMutableArray arrayWithCapacity:captures];
  for (size_t i = 0; i < captures; i++) {
    if (!images[i]) continue;
    NORGlide *glide = Cover(windows[i], from[i], images[i]);
    CGImageRelease(images[i]);
    if (!glide) continue;
    Aim(glide, to[i]);
    gGlides[@(windows[i])] = glide;
    [started addObject:glide];
  }
  free(images);
  free(windows);
  free(from);
  free(to);
  if (started.count == 0) return;

  CFTypeRef transaction = gTransactionCreate(gConnection);
  if (!transaction) return;
  for (NORGlide *glide in started) {
    gOrderGroup(transaction, glide->cover, 1, glide->window);
    gSetSystemAlpha(transaction, glide->window, 0);
  }
  gCommit(transaction, 0);
  CFRelease(transaction);
  StartTicking();
}

void NORGlideGrow(uint32_t window, double progress) {
  CGRect frame;
  if (gGetBounds(gConnection, window, &frame) != kCGErrorSuccess) return;
  CGRect shown = frame;
  if (progress < 1 && Moves()) {
    // The glide's spring, from kGrowFrom to 1 over the fade
    double omega = 2 * M_PI / kResponse;
    double t = progress * NOR_FADE;
    double scale = 1 - (1 - kGrowFrom) * (1 + omega * t) * exp(-omega * t);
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
  if (!gGetBounds || !gGetLevel || !gGetSubLevel || !gCapture || !gNewRegion || !gEmptyRegion ||
      !gNewWindow || !gReleaseWindow || !gSetTags || !gSetOpacity || !gSetResolution ||
      !gSetLevel || !gSetSubLevel || !gContextCreate || !gTransactionCreate || !gCommit ||
      !gSetTransform || !gOrderGroup || !gSetSystemAlpha) {
    return NO;
  }
  gConnection = connection;
  gQueue = queue;
  mach_timebase_info(&gTimebase);
  gGlides = [NSMutableDictionary dictionary];
  gTargets = @{};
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
