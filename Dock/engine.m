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
// window's alpha and presented frame are its cover's.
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
  SLSTransactionSetWindowSystemAlpha(transaction, cover.drawn, Alpha(@(window)));
  SLSTransactionSetWindowSystemAlpha(transaction, window, 0);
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
    // In an op: move, then cover, then alpha
    if (op.changes & NOROpMove) {
      SLSTransactionMoveWindowWithGroup(transaction, op.window, op.origin);
      [gMoved addObject:key];
    }
    NORCover *cover = gCovered[key];
    if (op.changes & NOROpCover && !cover && gCovers) {
      cover = Cover(op.window, op.reach, transaction);
      if (cover) gCovered[key] = cover;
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
    }
    if (op.changes & NOROpUncover && cover) {
      // The window takes back the alpha its cover had
      [gCovered removeObjectForKey:key];
      [uncovered addObject:cover];
      cover = nil;
      SLSTransactionSetWindowSystemAlpha(transaction, op.window, Alpha(key));
    } else if (op.changes & NOROpAlpha) {
      SLSTransactionSetWindowSystemAlpha(transaction, cover ? cover.drawn : op.window, op.alpha);
    }
    if (op.changes & NOROpPresent && (op.presented.size.width <= 0 || op.presented.size.height <= 0)) {
      // Back as it is: shown at its own bounds, as Restore does (a window transform is from the
      // screen, so the identity would put it at the screen's corner). Its cover, if it still has
      // one, comes down on its own
      CGRect frame;
      if (!cover && SLSGetWindowBounds(gConnection, op.window, &frame) == kCGErrorSuccess) {
        if (op.changes & NOROpMove) frame.origin = op.origin;
        SLSTransactionSetWindowTransform(transaction, op.window, 0, 0, NORShowing(frame, frame));
      }
    } else if (op.changes & NOROpPresent) {
      if (cover) {
        SLSTransactionSetWindowTransform(transaction, cover.drawn, 0, 0,
                                         NORCoverCropping(cover, op.presented.size, op.presented));
      } else {
        CGRect frame;
        if (SLSGetWindowBounds(gConnection, op.window, &frame) == kCGErrorSuccess) {
          if (op.changes & NOROpMove) frame.origin = op.origin;
          SLSTransactionSetWindowTransform(transaction, op.window, 0, 0,
                                           NORShowing(frame, op.presented));
        }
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
      // Its cover would stay on screen with nothing under it
      NORCoverRelease(gCovered[@(fact.window)]);
      [gCovered removeObjectForKey:@(fact.window)];
      [gChanged removeObject:@(fact.window)];
      [gOrderedOut removeObject:@(fact.window)];
      [gMoved removeObject:@(fact.window)];
      [gAlpha removeObjectForKey:@(fact.window)];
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
  gFacts = [NSMutableData data];
  if (covers) NORDecorationsStart(connection);
}
