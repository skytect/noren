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
// What the window server says comes back to noren as facts (NORMessageFacts): windows made and gone
// (notifications 1325 and 1326, which payload.m hears), and moved and resized (806 and 807, as
// JankyBorders reads them in src/events.c). Those two come only for windows a connection asks
// about (SLSRequestNotificationsForWindows), and each ask replaces the last; the Dock's own
// connection may ask for its own windows, so this asks on a connection of its own.
//
// When noren's process ends, every window it hid, transformed or covered is shown where it is.
#import "engine.h"

#import <stdatomic.h>

#import "glide.h"
#import "skylight.h"

// The window server's notifications of a window moved and resized
static const uint32_t kWindowMoved = 806;
static const uint32_t kWindowResized = 807;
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
// Covers up, by window id
static NSMutableDictionary<NSNumber *, NORCover *> *gCovered;

// The connection asking for windows' moves and sizes, the windows it asks about, and whether a new
// ask is due. Read and written on the main thread, where the window server's notifications come.
static int gWatcher;
static NSMutableSet<NSNumber *> *gWatched;
static BOOL gAskDue;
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
  });
}

void NOREngineShow(uint32_t window) {
  SetAlpha(window, 1);
  SetTagged(window, NO);
}

// Every window the engine changed shown as it is, and every cover down. Runs on gQueue.
static void Restore(void) {
  CFTypeRef transaction = SLSTransactionCreate(gConnection);
  if (!transaction) return;
  for (NSNumber *key in gChanged) {
    uint32_t window = key.unsignedIntValue;
    CGRect frame;
    if (SLSGetWindowBounds(gConnection, window, &frame) != kCGErrorSuccess) continue;
    SLSTransactionSetWindowTransform(transaction, window, 0, 0, NORShowing(frame, frame));
    SLSTransactionSetWindowSystemAlpha(transaction, window, 1);
    SetTagged(window, NO);
  }
  SLSTransactionCommit(transaction, 0);
  CFRelease(transaction);
  for (NORCover *cover in gCovered.objectEnumerator) NORCoverRelease(cover);
  [gCovered removeAllObjects];
  [gChanged removeAllObjects];
}

static void AskSoon(void);

// Watches every app window there is, or none. Runs on the main thread.
static void WatchAll(BOOL all) {
  [gWatched removeAllObjects];
  if (all) {
    pid_t dock = getpid();
    NSArray<NSDictionary *> *windows =
        CFBridgingRelease(CGWindowListCopyWindowInfo(kCGWindowListOptionAll, kCGNullWindowID));
    for (NSDictionary *info in windows) {
      if ([info[(id)kCGWindowLayer] intValue] != 0 ||
          [info[(id)kCGWindowOwnerPID] intValue] == dock) {
        continue;
      }
      [gWatched addObject:info[(id)kCGWindowNumber]];
    }
  }
  AskSoon();
}

void NOREngineFollow(pid_t pid) {
  if (pid <= 0 || (pid == gNoren && gNorenExit)) return;
  if (gNorenExit) dispatch_source_cancel(gNorenExit);
  gNoren = pid;
  gNorenExit =
      dispatch_source_create(DISPATCH_SOURCE_TYPE_PROC, (uintptr_t)pid, DISPATCH_PROC_EXIT, gQueue);
  dispatch_source_set_event_handler(gNorenExit, ^{
    NSLog(@"noren: noren (%d) ended; the windows its engine changed show as they are", gNoren);
    dispatch_source_cancel(gNorenExit);
    gNorenExit = nil;
    gNoren = 0;
    [gFacts setLength:0];
    Restore();
    dispatch_async(dispatch_get_main_queue(), ^{
      WatchAll(NO);
    });
  });
  dispatch_resume(gNorenExit);
  dispatch_async(dispatch_get_main_queue(), ^{
    WatchAll(YES);
  });
  NSLog(@"noren: noren's engine (%d) places windows", pid);
}

// Puts a cover over `window` as it is now, ordered just above it; nil when it cannot be captured
static NORCover *Cover(uint32_t window, CFTypeRef transaction) {
  CGRect frame;
  if (SLSGetWindowBounds(gConnection, window, &frame) != kCGErrorSuccess) return nil;
  CGImageRef image = NORCapture(window);
  if (!image) return nil;
  NORCover *cover = NORCoverCreate(window, frame, image, frame.size);
  CGImageRelease(image);
  if (!cover) return nil;
  SLSTransactionOrderWindowGroup(transaction, cover.drawn, 1, window);
  SLSTransactionSetWindowSystemAlpha(transaction, window, 0);
  return cover;
}

NSArray<NSNumber *> *NOREngineCommit(NSData *data) {
  if (!gNoren) return @[];
  const NOROp *ops = data.bytes;
  NSUInteger count = data.length / sizeof(NOROp);
  NSMutableArray<NSNumber *> *alphaSet = [NSMutableArray array];
  NSMutableArray<NORCover *> *uncovered = [NSMutableArray array];
  CFTypeRef transaction = SLSTransactionCreate(gConnection);
  if (!transaction) return @[];
  for (NSUInteger i = 0; i < count; i++) {
    NOROp op = ops[i];
    NSNumber *key = @(op.window);
    // Tagged before the transaction and untagged after it, so a window is never seen and
    // clickable through in the same frame
    if (op.changes & NOROpEvents && op.passThrough) SetTagged(op.window, YES);
    NORCover *cover = gCovered[key];
    if (op.changes & NOROpCover && !cover && gCovers) {
      cover = Cover(op.window, transaction);
      if (cover) gCovered[key] = cover;
    }
    if (op.changes & NOROpMove) {
      SLSTransactionMoveWindowWithGroup(transaction, op.window, op.origin);
    }
    if (op.changes & NOROpOrder) {
      SLSTransactionOrderWindowGroup(transaction, op.window, op.order, op.relative);
    }
    if (op.changes & NOROpUncover && cover) {
      [gCovered removeObjectForKey:key];
      [uncovered addObject:cover];
      SLSTransactionSetWindowSystemAlpha(transaction, op.window,
                                         op.changes & NOROpAlpha ? op.alpha : 1);
      cover = nil;
    } else if (op.changes & NOROpAlpha) {
      SLSTransactionSetWindowSystemAlpha(transaction, cover ? cover.drawn : op.window, op.alpha);
    }
    if (op.changes & NOROpAlpha) [alphaSet addObject:key];
    if (op.changes & NOROpPresent && op.presented.size.width > 0 && op.presented.size.height > 0) {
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
  SLSTransactionCommit(transaction, 0);
  CFRelease(transaction);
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

// Asks the window server, once this turn of the main run loop is over, for the moves and sizes of
// every window watched. Runs on the main thread.
static void AskSoon(void) {
  if (gAskDue) return;
  gAskDue = YES;
  dispatch_async(dispatch_get_main_queue(), ^{
    gAskDue = NO;
    NSUInteger count = gWatched.count, i = 0;
    uint32_t *windows = calloc(MAX(count, 1), sizeof *windows);
    for (NSNumber *key in gWatched) windows[i++] = key.unsignedIntValue;
    CGError error = SLSRequestNotificationsForWindows(gWatcher, windows, (int)count);
    free(windows);
    if (error != kCGErrorSuccess) {
      NSLog(@"noren: window server refused to report moves (error %d)", error);
    }
  });
}

void NOREngineTell(NORFact fact) {
  if (!gNoren) return;
  if (fact.kind == NORFactCreated || fact.kind == NORFactDestroyed) {
    dispatch_async(dispatch_get_main_queue(), ^{
      if (fact.kind == NORFactCreated) {
        [gWatched addObject:@(fact.window)];
      } else {
        [gWatched removeObject:@(fact.window)];
      }
      AskSoon();
    });
  }
  dispatch_async(gQueue, ^{
    if (!gNoren) return;
    BOOL due = gFacts.length == 0;
    [gFacts appendBytes:&fact length:sizeof fact];
    // After whatever else is already on its way here
    if (due)
      dispatch_async(gQueue, ^{
        SendFacts();
      });
  });
}

// Notifications 806 and 807 on gWatcher: the window id comes first in the data
static void WindowChanged(uint32_t event, void *data, size_t length, void *context,
                          int connection) {
  uint32_t window = 0;
  if (!data || length < sizeof window) return;
  memcpy(&window, data, sizeof window);
  NORFact fact = {.window = window, .kind = event == kWindowMoved ? NORFactMoved : NORFactResized};
  if (SLSGetWindowBounds(gConnection, window, &fact.frame) != kCGErrorSuccess) return;
  NOREngineTell(fact);
}

void NOREngineStart(int connection, dispatch_queue_t queue, BOOL covers) {
  gConnection = connection;
  gQueue = queue;
  gCovers = covers;
  gChanged = [NSMutableSet set];
  gCovered = [NSMutableDictionary dictionary];
  gFacts = [NSMutableData data];
  dispatch_async(dispatch_get_main_queue(), ^{
    gWatched = [NSMutableSet set];
    CGError error = SLSNewConnection(0, &gWatcher);
    if (error == kCGErrorSuccess)
      error = SLSRegisterConnectionNotifyProc(gWatcher, WindowChanged, kWindowMoved, NULL);
    if (error == kCGErrorSuccess)
      error = SLSRegisterConnectionNotifyProc(gWatcher, WindowChanged, kWindowResized, NULL);
    if (error != kCGErrorSuccess) {
      NSLog(@"noren: no window server notifications of moves (error %d)", error);
    }
  });
}
