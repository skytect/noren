// noren's engine through the Dock (NIRI-PLAN.md 2.1, 2.2): noren decides where every window is and
// how it is seen, and the payload only applies that, one display frame at a time. A frame is one
// NORMessageCommit, an array of NOROp, applied in one window server transaction, so every window
// it names changes in the same frame of the screen, as yabai swaps its proxies for many windows in
// one transaction (do_window_swap_proxy_in in src/osax/payload.m, since aeafd88). The window server
// moves a window itself (SLSTransactionMoveWindowWithGroup), as it does one dragged by its title
// bar, so no app is asked and none is waited on.
//
// A window out of view keeps its frame, at system alpha 0 and with the window server's
// ignore-for-events tag (CGSInternal's kCGSIgnoreForEventsTagBit, 1 << 9), so it is not seen and
// clicks go through it. Where a window changes size, which only its app can do, noren covers it:
// a still capture of it, drawn by the Dock (NORCover, glide.h), shown unstretched and clipped to
// the size noren presents, while the real window, at alpha 0, is resized under it. A covered
// window's alpha and presented frame are its cover's. As the resize ends noren lets the window
// show through its cover (`coverAlpha`), at the presented frame, scaled down where the window is
// larger and at its own size where it is smaller, never stretched up.
//
// A window closing shrinks a little and fades out where it was seen, as niri's do. The window
// server says a window is gone (notification 1326) only once it is, with nothing left to capture,
// so a capture of each window shown is kept, taken when noren says it has come to rest
// (NOROpKeep), following it as it moves and dropped as it is covered or hidden. An app that
// animates its own close (AppKit fades a document window out as it closes it) has faded the
// window by then, and it is left to that: the capture, at full alpha, would show it again.
//
// A commit carries the decorations shown with its windows too, the focus rings, tab indicators and
// insert hint (decoration.m), put in place in the same transaction.
//
// Windows made and gone come back to noren as facts (NORMessageFacts), from the notifications
// payload.m hears (1325 and 1326), as the payload acts on them first: a new window is hidden before
// noren hears of it. noren hears moves and sizes (806 and 807) on its own connection, as
// JankyBorders does (src/events.c): they come only for windows a connection asks about
// (SLSRequestNotificationsForWindows), each ask replaces the connection's last, and the Dock's
// connection is the Dock's. A second connection made in the Dock hears none (tried on macOS 27.2).
//
// When noren's process ends, every window it hid, transformed or covered is shown where it is, or
// on the main display when where it is lies off every display, and the decorations go.
#import "engine.h"

#import <stdatomic.h>

#import "decoration.h"
#import "glide.h"
#import "skylight.h"

// Clicks, scrolls and hovers go through a window with this tag (CGSInternal, CGSWindow.h)
static const uint64_t kIgnoresEventsTag = 1ULL << 9;

static int gConnection;  // the Dock's
static dispatch_queue_t gQueue;
static BOOL gCovers;
// noren's process while its engine is on, 0 while off, read on any thread; and the watch on it
static _Atomic pid_t gNoren;
static dispatch_source_t gNorenExit;
// Windows the engine has changed from how their app left them: hidden, transformed or covered
static NSMutableSet<NSNumber *> *gChanged;
// Windows the engine ordered out of the window list (HideMethod orderedOut)
static NSMutableSet<NSNumber *> *gOrderedOut;
// The windows the engine moved: only these are brought back onto a display when noren goes. An
// app may keep a window of its own off every display (Yab does), and one the engine only showed
// stays where its app has it
static NSMutableSet<NSNumber *> *gMoved;
// Covers up, by window id
static NSMutableDictionary<NSNumber *, NORCover *> *gCovered;
// The system alpha the engine gave each window it did not leave at 1, by window id: the cover's
// while the window is covered, the window's own otherwise
static NSMutableDictionary<NSNumber *, NSNumber *> *gAlpha;
// How much of each cover shows over its window, where not all of it, by window id
static NSMutableDictionary<NSNumber *, NSNumber *> *gCoverAlpha;

// A capture of a shown window at rest, kept to show it closing: the frame it was taken at, where
// the window is now, and where it is seen, which a transform from the screen keeps moving with it
@interface NORKept : NSObject {
 @public
  CGImageRef image;
  CGRect frame;
  CGPoint origin;
  CGRect seen;
}
@end

@implementation NORKept
- (void)dealloc {
  CGImageRelease(image);
}
@end

// The latest capture of each window shown, by window id
static NSMutableDictionary<NSNumber *, NORKept *> *gKept;
// niri's close animation: 150 ms, eased out quadratically, to 0.8 of the size (niri-config
// src/animations.rs:240-250, src/layout/closing_window.rs:273-289)
static const double kCloseDuration = 0.15;
static const double kCloseScale = 0.8;

// Facts heard and not yet sent, on gQueue
static NSMutableData *gFacts;

BOOL NOREngineOn(void) { return gNoren != 0; }

static void SetTagged(uint32_t window, BOOL on) {
  uint64_t tags = kIgnoresEventsTag;
  if (on) {
    SLSSetWindowTags(gConnection, window, &tags, 64);
  } else {
    SLSClearWindowTags(gConnection, window, &tags, 64);
  }
}

static void SetAlpha(uint32_t window, float alpha) {
  CFTypeRef transaction = SLSTransactionCreate(gConnection);
  if (!transaction) return;
  SLSTransactionSetWindowSystemAlpha(transaction, window, alpha);
  SLSTransactionCommit(transaction, 0);
  CFRelease(transaction);
}

void NOREngineHide(uint32_t window) {
  // Tagged first: never seen and clickable at once
  SetTagged(window, YES);
  SetAlpha(window, 0);
  dispatch_async(gQueue, ^{
    [gChanged addObject:@(window)];
    gAlpha[@(window)] = @0;
  });
}

void NOREngineShow(uint32_t window) {
  SetAlpha(window, 1);
  SetTagged(window, NO);
  dispatch_async(gQueue, ^{
    [gAlpha removeObjectForKey:@(window)];
  });
}

// The alpha `window` is seen at, as the engine left it
static float Alpha(NSNumber *window) { return gAlpha[window] ? gAlpha[window].floatValue : 1; }

// How much of `window`'s cover shows over it
static float CoverAlpha(NSNumber *window) {
  return gCoverAlpha[window] ? gCoverAlpha[window].floatValue : 1;
}

// Gives `window` and its `cover`, if it has one, the system alphas it is seen at: a whole cover
// hides the window under it, a partial one lets the window show through
static void SetSeen(CFTypeRef transaction, NSNumber *window, NORCover *cover) {
  float alpha = Alpha(window);
  if (!cover) {
    SLSTransactionSetWindowSystemAlpha(transaction, window.unsignedIntValue, alpha);
    return;
  }
  float over = CoverAlpha(window);
  SLSTransactionSetWindowSystemAlpha(transaction, cover.drawn, alpha * over);
  SLSTransactionSetWindowSystemAlpha(transaction, window.unsignedIntValue, over < 1 ? alpha : 0);
}

// Where a window of `size` is seen under its cover presented at `presented`: there, scaled down
// where it is larger, at its own size where it is smaller (a transform only scales down)
static CGRect Under(CGSize size, CGRect presented) {
  return CGRectMake(presented.origin.x, presented.origin.y,
                    MIN(size.width, presented.size.width), MIN(size.height, presented.size.height));
}

// `image` drawn at `size` pixels when it has more: a closing image fades and shrinks in 150 ms,
// where a quarter of a Retina capture's pixels does not show and a Retina window's costs 16 MB
static CGImageRef Reduced(CGImageRef image, CGSize size) CF_RETURNS_RETAINED {
  size_t width = (size_t)size.width, height = (size_t)size.height;
  if (CGImageGetWidth(image) <= width || width == 0 || height == 0) return CGImageRetain(image);
  CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
  CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, space,
                                               (CGBitmapInfo)kCGImageAlphaPremultipliedFirst |
                                                   kCGBitmapByteOrder32Little);
  CGColorSpaceRelease(space);
  if (!context) return CGImageRetain(image);
  CGContextSetInterpolationQuality(context, kCGInterpolationMedium);
  CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
  CGImageRef reduced = CGBitmapContextCreateImage(context);
  CGContextRelease(context);
  return reduced ? reduced : CGImageRetain(image);
}

// Keeps a capture of `window` as it is now, if it stays so: where it is, uncovered and shown
static void Keep(uint32_t window) {
  CGRect frame;
  if (!gCovers || SLSGetWindowBounds(gConnection, window, &frame) != kCGErrorSuccess) return;
  // Off the payload's queue, which applies frames: a large window takes tens of milliseconds
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    CGImageRef captured = NORCapture(window);
    if (!captured) return;
    CGImageRef image = Reduced(captured, frame.size);
    CGImageRelease(captured);
    dispatch_async(gQueue, ^{
      NSNumber *key = @(window);
      CGRect now;
      if (gNoren && !gCovered[key] && !gAlpha[key] &&
          SLSGetWindowBounds(gConnection, window, &now) == kCGErrorSuccess &&
          CGRectEqualToRect(now, frame)) {
        NORKept *kept = [NORKept new];
        kept->image = CGImageRetain(image);
        kept->frame = frame;
        kept->origin = frame.origin;
        kept->seen = frame;
        gKept[key] = kept;
      }
      CGImageRelease(image);
    });
  });
}

// The window `key`, if it has a capture, moved to `origin`, and seen at `seen` (CGRectNull: where
// it was, moved with it)
static void Follow(NSNumber *key, CGPoint origin, CGRect seen) {
  NORKept *kept = gKept[key];
  if (!kept) return;
  kept->seen = CGRectIsNull(seen) ? CGRectOffset(kept->seen, origin.x - kept->origin.x,
                                                 origin.y - kept->origin.y)
                                  : seen;
  kept->origin = origin;
}

// Whether `window`, of which 1326 just came, is closed: not gone to another space (a move onto
// another display), and not faded out by its app as it closed it. A window the window server has
// let go of has neither alpha nor spaces.
static BOOL Closed(uint32_t window) {
  float alpha = 1;
  if (SLSGetWindowAlpha(gConnection, window, &alpha) == kCGErrorSuccess && alpha < 1) return NO;
  CFArrayRef spaces = SLSCopySpacesForWindows(gConnection, 0x7, (__bridge CFArrayRef) @[ @(window) ]);
  CFIndex count = spaces ? CFArrayGetCount(spaces) : 0;
  if (spaces) CFRelease(spaces);
  return count == 0;
}

// `kept`, of `window` just closed, over where it was seen, shrinks about its centre and fades out
static void Close(uint32_t window, NORKept *kept) {
  CGRect frame = kept->frame, seen = kept->seen;
  NORCover *cover = NORCoverCreate(window, frame, kept->image, frame.size);
  if (!cover) return;
  // Where the window was seen and, in the same frame, in front of its level: the window it stands
  // for, mostly the focused one, is gone
  CFTypeRef ordering = SLSTransactionCreate(gConnection);
  if (!ordering) {
    NORCoverRelease(cover);
    return;
  }
  SLSTransactionSetWindowTransform(ordering, cover.drawn, 0, 0,
                                   NORCoverCropping(cover, frame.size, seen));
  SLSTransactionOrderWindowGroup(ordering, cover.drawn, 1, 0);
  SLSTransactionCommit(ordering, 0);
  CFRelease(ordering);
  NSDate *began = [NSDate date];
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
  dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 120, 0);
  dispatch_source_set_event_handler(timer, ^{
    double linear = MIN(-began.timeIntervalSinceNow / kCloseDuration, 1);
    double progress = 1 - (1 - linear) * (1 - linear);
    double scale = 1 - (1 - kCloseScale) * progress;
    CGRect shown = CGRectInset(seen, seen.size.width * (1 - scale) / 2,
                               seen.size.height * (1 - scale) / 2);
    CFTypeRef transaction = SLSTransactionCreate(gConnection);
    if (transaction) {
      SLSTransactionSetWindowTransform(transaction, cover.drawn, 0, 0,
                                       NORCoverCropping(cover, frame.size, shown));
      SLSTransactionSetWindowSystemAlpha(transaction, cover.drawn, (float)(1 - progress));
      SLSTransactionCommit(transaction, 0);
      CFRelease(transaction);
    }
    if (linear < 1) return;
    // Cancelling lets go of this handler, and with it the timer
    dispatch_source_cancel(timer);
    NORCoverRelease(cover);
  });
  dispatch_resume(timer);
}

// Where a window left off every display goes back to: the main display's top-left, as far in
// as its size allows. Its workspace's place was off the screens (another workspace, a column
// scrolled away), and nothing would bring it back once noren is gone.
static CGPoint OnScreen(CGRect frame) {
  uint32_t count = 0;
  CGDirectDisplayID displays[16];
  if (CGGetActiveDisplayList(16, displays, &count) != kCGErrorSuccess || count == 0) {
    return frame.origin;
  }
  for (uint32_t i = 0; i < count; i++) {
    if (CGRectIntersectsRect(CGRectInset(CGDisplayBounds(displays[i]), 40, 40), frame)) {
      return frame.origin;
    }
  }
  CGRect main = CGDisplayBounds(CGMainDisplayID());
  return CGPointMake(main.origin.x + 40, main.origin.y + 40);
}

// Every window the engine changed shown as it is, and on a display, and every cover down. Runs
// on gQueue.
static void Restore(void) {
  CFTypeRef transaction = SLSTransactionCreate(gConnection);
  if (!transaction) return;
  for (NSNumber *key in gChanged) {
    uint32_t window = key.unsignedIntValue;
    CGRect frame;
    if (SLSGetWindowBounds(gConnection, window, &frame) != kCGErrorSuccess) continue;
    CGPoint origin = [gMoved containsObject:key] ? OnScreen(frame) : frame.origin;
    if (!CGPointEqualToPoint(origin, frame.origin)) {
      SLSTransactionMoveWindowWithGroup(transaction, window, origin);
      frame.origin = origin;
    }
    SLSTransactionSetWindowTransform(transaction, window, 0, 0, NORShowing(frame, frame));
    SLSTransactionSetWindowSystemAlpha(transaction, window, 1);
    if ([gOrderedOut containsObject:key]) SLSTransactionOrderWindowGroup(transaction, window, 1, 0);
    SetTagged(window, NO);
  }
  SLSTransactionCommit(transaction, 0);
  CFRelease(transaction);
  for (NORCover *cover in gCovered.objectEnumerator) NORCoverRelease(cover);
  [gCovered removeAllObjects];
  [gCoverAlpha removeAllObjects];
  [gKept removeAllObjects];
  [gChanged removeAllObjects];
  [gOrderedOut removeAllObjects];
  [gMoved removeAllObjects];
  [gAlpha removeAllObjects];
  NORDecorationsClear();
}

// noren's engine is off: every window it changed shows as it is. Runs on gQueue.
static void Ended(void) {
  if (gNorenExit) dispatch_source_cancel(gNorenExit);
  gNorenExit = nil;
  gNoren = 0;
  [gFacts setLength:0];
  Restore();
}

void NOREngineFollow(pid_t pid) {
  if (pid <= 0) {
    NSLog(@"noren: noren (%d) stops its engine; the windows it changed show as they are", gNoren);
    Ended();
    return;
  }
  if (pid == gNoren && gNorenExit) return;
  if (gNorenExit) dispatch_source_cancel(gNorenExit);
  gNoren = pid;
  gNorenExit =
      dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, gQueue);
  dispatch_source_set_event_handler(gNorenExit, ^{
    NSLog(@"noren: noren (%d) ended; the windows its engine changed show as they are", gNoren);
    Ended();
  });
  dispatch_resume(gNorenExit);
  NSLog(@"noren: noren's engine (%d) places windows", pid);
}

// Puts a cover over `window` as it is now, ordered just above it and seen as the window was, large
// enough to be presented at `reach` unstretched; nil when it cannot be captured
static NORCover *Cover(uint32_t window, CGSize reach, CFTypeRef transaction) {
  CGRect frame;
  if (SLSGetWindowBounds(gConnection, window, &frame) != kCGErrorSuccess) return nil;
  CGImageRef image = NORCapture(window);
  if (!image) return nil;
  NORCover *cover = NORCoverCreate(window, frame, image, reach);
  CGImageRelease(image);
  if (!cover) return nil;
  SLSTransactionOrderWindowGroup(transaction, cover.drawn, 1, window);
  return cover;
}

NSArray<NSNumber *> *NOREngineCommit(NSData *data) {
  if (!gNoren || data.length < sizeof(NORCommit)) return @[];
  NORCommit commit;
  memcpy(&commit, data.bytes, sizeof commit);
  if (data.length < sizeof commit + commit.ops * sizeof(NOROp) +
                        commit.decorations * sizeof(NORDecoration)) {
    return @[];
  }
  const NOROp *ops = (const NOROp *)((const uint8_t *)data.bytes + sizeof commit);
  NSUInteger count = commit.ops;
  NSMutableArray<NSNumber *> *alphaSet = [NSMutableArray array];
  NSMutableArray<NORCover *> *uncovered = [NSMutableArray array];
  CFTypeRef transaction = SLSTransactionCreate(gConnection);
  if (!transaction) return @[];
  for (NSUInteger i = 0; i < count; i++) {
    NOROp op = ops[i];
    NSNumber *key = @(op.window);
    // Tagged before the transaction and untagged after it, so a window is never seen and
    // clickable through in the same frame. A hidden window's tag is set again with every op on it:
    // its app may have cleared it (AppKit's setIgnoresMouseEvents does).
    BOOL hidden = op.changes & NOROpEvents ? op.passThrough : [gAlpha[key] isEqual:@0];
    if (hidden) SetTagged(op.window, YES);
    // Its frame once this op applies: a transform is from the screen, so it goes with the move
    CGRect frame = CGRectNull;
    BOOL bounded = op.changes & (NOROpPresent | NOROpUncover) &&
                   SLSGetWindowBounds(gConnection, op.window, &frame) == kCGErrorSuccess;
    // In an op: move, then cover, then alpha
    if (op.changes & NOROpMove) {
      SLSTransactionMoveWindowWithGroup(transaction, op.window, op.origin);
      [gMoved addObject:key];
      frame.origin = op.origin;
      Follow(key, op.origin, CGRectNull);
    }
    NORCover *cover = gCovered[key];
    if (op.changes & NOROpCover && !cover && gCovers) {
      cover = Cover(op.window, op.reach, transaction);
      if (cover) gCovered[key] = cover;
      [gKept removeObjectForKey:key];
    }
    if (op.changes & NOROpOrder) {
      SLSTransactionOrderWindowGroup(transaction, op.window, op.order, op.relative);
      if (op.order == 0) {
        [gOrderedOut addObject:key];
      } else {
        [gOrderedOut removeObject:key];
      }
    }
    if (op.changes & NOROpAlpha) {
      gAlpha[key] = op.alpha < 1 ? @(op.alpha) : nil;
      [alphaSet addObject:key];
      if (op.alpha == 0) [gKept removeObjectForKey:key];
    }
    if (op.changes & NOROpCoverAlpha) gCoverAlpha[key] = op.coverAlpha < 1 ? @(op.coverAlpha) : nil;
    if (op.changes & NOROpUncover && cover) {
      // The window takes back the alpha its cover had, seen where it is
      [gCovered removeObjectForKey:key];
      [gCoverAlpha removeObjectForKey:key];
      [uncovered addObject:cover];
      cover = nil;
      if (bounded) SLSTransactionSetWindowTransform(transaction, op.window, 0, 0, NORShowing(frame, frame));
    }
    if (op.changes & (NOROpAlpha | NOROpCover | NOROpCoverAlpha | NOROpUncover)) {
      SetSeen(transaction, key, cover);
    }
    if (op.changes & NOROpPresent && (op.presented.size.width <= 0 || op.presented.size.height <= 0)) {
      // Back as it is: shown at its own bounds, as Restore does (a window transform is from the
      // screen, so the identity would put it at the screen's corner). Its cover, if it still has
      // one, comes down on its own
      if (!cover && bounded) {
        SLSTransactionSetWindowTransform(transaction, op.window, 0, 0, NORShowing(frame, frame));
        Follow(key, frame.origin, frame);
      }
    } else if (op.changes & NOROpPresent) {
      if (bounded) Follow(key, frame.origin, op.presented);
      if (cover) {
        SLSTransactionSetWindowTransform(transaction, cover.drawn, 0, 0,
                                         NORCoverCropping(cover, op.presented.size, op.presented));
      }
      if (bounded && (!cover || CoverAlpha(key) < 1)) {
        CGRect seen = cover ? Under(frame.size, op.presented) : op.presented;
        SLSTransactionSetWindowTransform(transaction, op.window, 0, 0, NORShowing(frame, seen));
      }
    }
    [gChanged addObject:key];
  }
  if (gCovers) {
    NORDecorationsApply((const NORDecoration *)(ops + count), commit.decorations, transaction);
  }
  SLSTransactionCommit(transaction, 0);
  CFRelease(transaction);
  if (gCovers) NORDecorationsCommitted();
  for (NSUInteger i = 0; i < count; i++) {
    if (ops[i].changes & NOROpEvents && !ops[i].passThrough) SetTagged(ops[i].window, NO);
    if (ops[i].changes & NOROpKeep && NORGlideMoves()) Keep(ops[i].window);
  }
  if (uncovered.count) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NORCoverLinger * NSEC_PER_SEC)),
                   gQueue, ^{
                     for (NORCover *cover in uncovered) NORCoverRelease(cover);
                   });
  }
  return alphaSet;
}

// Hands noren the facts heard so far. Runs on gQueue.
static void SendFacts(void) {
  if (!gFacts.length) return;
  NSData *facts = [gFacts copy];
  [gFacts setLength:0];
  CFMessagePortRef port = CFMessagePortCreateRemote(NULL, CFSTR(NOR_APP_PORT));
  if (!port) return;
  CFMessagePortSendRequest(port, NORMessageFacts, (__bridge CFDataRef)facts, 0.1, 0, NULL, NULL);
  CFRelease(port);
}

void NOREngineTell(NORFact fact) {
  if (!gNoren) return;
  dispatch_async(gQueue, ^{
    if (!gNoren) return;
    if (fact.kind == NORFactDestroyed) {
      NSNumber *key = @(fact.window);
      // Its cover would stay on screen with nothing under it
      NORCoverRelease(gCovered[key]);
      [gCovered removeObjectForKey:key];
      [gCoverAlpha removeObjectForKey:key];
      [gChanged removeObject:key];
      [gOrderedOut removeObject:key];
      [gMoved removeObject:key];
      [gAlpha removeObjectForKey:key];
      NORKept *kept = gKept[key];
      [gKept removeObjectForKey:key];
      if (kept && NORGlideMoves() && Closed(fact.window)) Close(fact.window, kept);
    }
    BOOL due = gFacts.length == 0;
    [gFacts appendBytes:&fact length:sizeof fact];
    // After whatever else is already on its way here
    if (due) {
      dispatch_async(gQueue, ^{
        SendFacts();
      });
    }
  });
}

void NOREngineStart(int connection, dispatch_queue_t queue, BOOL covers) {
  gConnection = connection;
  gQueue = queue;
  gCovers = covers;
  gChanged = [NSMutableSet set];
  gOrderedOut = [NSMutableSet set];
  gMoved = [NSMutableSet set];
  gCovered = [NSMutableDictionary dictionary];
  gAlpha = [NSMutableDictionary dictionary];
  gCoverAlpha = [NSMutableDictionary dictionary];
  gKept = [NSMutableDictionary dictionary];
  gFacts = [NSMutableData data];
  if (covers) NORDecorationsStart(connection);
}
