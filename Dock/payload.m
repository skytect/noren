// noren's Dock payload: new app windows stay hidden until AeroSpace has put them in place, and no
// app window has a shadow. Only the Dock's connection to the window server may change other apps'
// windows, so this runs inside the Dock, put there by inject.m.
//
// The window server tells every connection that asks of each window it creates: notification
// 1325, whose data is the window's space (a uint64_t) and then the window id, as JankyBorders reads
// it (src/events.c). Each new app window (layer 0) is tagged "no shadow" then; a tag stays with its
// window. A slow look at the windows on screen catches the rest: windows from before the payload
// came, and any whose app reset its tags. A new standalone document window, not a sheet or a
// panel, is also hidden, by setting its
// system alpha to 0: the window server's own factor on top of the alpha the app sets, the way
// yabai's scripting addition hides a window while it animates (do_window_swap_proxy_in in
// src/osax/payload.m). noren is told (NORMessageHeld, DockProtocol.h), and once AeroSpace has
// placed the window noren asks for it back: at once, or faded in over NOR_FADE. Or noren asks for
// it once it is where AeroSpace put it (NORMessagePlace): AeroSpace sets frames through
// Accessibility after telling the payload of them, so only here are both known. The window shows
// at once then, in its first tile, and a later layout nesting it glides it on.
//
// The window server says as well when a window is gone, notification 1326 with the same data
// (JankyBorders' EVENT_WINDOW_DESTROY, src/events.h); a window AeroSpace placed then fades out
// (glide.m). It is not asked for notification 804, which yabai takes as a window destroyed
// (src/yabai.c): that needs SLSRequestNotificationsForWindows, whose list may be the Dock's own.
//
// A window never stays hidden: one held for NOR_HOLD_LIMIT is shown regardless, one noren cannot be
// told about is shown at once, and while noren's port is missing (noren not running) no window is
// hidden at all.
//
// noren's Ctrl+drag (Drag.swift) moves windows through here too (NORMessageMove): the window server
// moves the window as it does one dragged by its title bar, in any app, where an app's own
// Accessibility answers lag behind the pointer.
//
// Tiled windows sit under the other windows of their level (NORMessageBelow, Layers.swift), so
// floating ones stay above them: the window's sublevel, as yabai's scripting addition sets a
// window's layer (do_window_layer in src/osax/payload.m). The windows a sunk window owns, its
// sheets and popups, stay at the normal level, as yabai keeps them (window_manager_set_window_layer
// in src/window_manager.c), so they still show over the floating windows.
//
// With noren's engine on (NORMessageEngine, engine.m), noren places every window itself: a new
// document window is still hidden as it is made, and clicks go through it, but noren hears of it
// as a fact, not as NORMessageHeld, and shows it with the frame it commits for it. The hold's
// deadline still shows it at the latest.
//
// Needs System Integrity Protection partly off: see docs/dock.md.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#import "DockProtocol.h"
#import "engine.h"
#import "glide.h"
#import "shade.h"
#import "skylight.h"

// The window server's notifications of a new window and of one gone
static const uint32_t kWindowCreated = 1325;
static const uint32_t kWindowDestroyed = 1326;
// Window server tags, as JankyBorders names them (src/misc/window.h), and "no shadow"
static const uint64_t kDocumentTag = 1ULL << 0;
static const uint64_t kNoShadowTag = 1ULL << 3;
static const uint64_t kAttachedTag = 1ULL << 7;
static const uint64_t kIgnoresCycleTag = 1ULL << 18;
// How often a fade steps the alpha
static const NSTimeInterval kFadeFrame = 1.0 / 120;
// A window shown from the start is tagged again this much later, in case its app set the window's
// tags only after the window server reported it
static const NSTimeInterval kRetagDelay = 0.5;
// How long the payload waits to hand noren a message
static const NSTimeInterval kSendTimeout = 0.1;
// How often the windows on screen are looked at for ones without the tag
static const int64_t kSweepInterval = 2 * NSEC_PER_SEC;

static int gConnection;  // the Dock's
static BOOL gHides;      // NO when noren could not reach the payload: then nothing is hidden
static BOOL gEngine;     // whether noren's engine can place windows (engine.m)
static dispatch_queue_t gQueue;  // the state below, and the messages both ways
// Hidden windows, by window id: when each was hidden
static NSMutableDictionary<NSNumber *, NSDate *> *gHeld;
// Fades under way, by window id
static NSMutableDictionary<NSNumber *, dispatch_source_t> *gFades;
// Held windows to show once where AeroSpace put them, and the timer looking until none is left
static NSMutableSet<NSNumber *> *gPlacing;
static dispatch_source_t gPlacingTimer;
static CFMessagePortRef gPort;

typedef enum {
  kNotAppWindow,  // another layer's window, or the Dock's own
  kAppWindow,     // a sheet, a panel, a child window
  kDocumentWindow,
} WindowKind;

static WindowKind Kind(uint32_t window) {
  int owner = 0;
  if (SLSGetWindowOwner(gConnection, window, &owner) != kCGErrorSuccess || owner == gConnection) {
    return kNotAppWindow;
  }
  CFTypeRef query = SLSWindowQueryWindows(gConnection, (__bridge CFArrayRef) @[ @(window) ], 0);
  if (!query) return kNotAppWindow;
  WindowKind kind = kNotAppWindow;
  CFTypeRef iterator = SLSWindowQueryResultCopyWindows(query);
  if (iterator && SLSWindowIteratorAdvance(iterator) && SLSWindowIteratorGetLevel(iterator) == 0) {
    uint64_t tags = SLSWindowIteratorGetTags(iterator);
    BOOL standalone =
        SLSWindowIteratorGetParentID(iterator) == 0 && !(tags & (kAttachedTag | kIgnoresCycleTag));
    kind = standalone && (tags & kDocumentTag) ? kDocumentWindow : kAppWindow;
  }
  if (iterator) CFRelease(iterator);
  CFRelease(query);
  return kind;
}

static void TurnOffShadow(uint32_t window) {
  uint64_t tags = kNoShadowTag;
  SLSSetWindowTags(gConnection, window, &tags, 64);
}

static void SetSystemAlpha(uint32_t window, float alpha) {
  CFTypeRef transaction = SLSTransactionCreate(gConnection);
  if (!transaction) return;
  SLSTransactionSetWindowSystemAlpha(transaction, window, alpha);
  SLSTransactionCommit(transaction, 0);
  CFRelease(transaction);
}

// Whether noren's port is there to be told of a hidden window
static BOOL NorenListens(void) {
  CFMessagePortRef port = CFMessagePortCreateRemote(NULL, CFSTR(NOR_APP_PORT));
  if (!port) return NO;
  CFRelease(port);
  return YES;
}

static BOOL TellNoren(NORMessage message, uint32_t window) {
  CFMessagePortRef port = CFMessagePortCreateRemote(NULL, CFSTR(NOR_APP_PORT));
  if (!port) return NO;
  NSData *data = [NSData dataWithBytes:&window length:sizeof window];
  SInt32 status = CFMessagePortSendRequest(port, message, (__bridge CFDataRef)data, kSendTimeout, 0,
                                           NULL, NULL);
  CFRelease(port);
  return status == kCFMessagePortSuccess;
}

// Shows `window` if it is hidden, faded in or at once. Runs on gQueue.
static void Show(uint32_t window, BOOL fade) {
  NSNumber *key = @(window);
  if (!gHeld[key]) return;
  [gHeld removeObjectForKey:key];
  TurnOffShadow(window);
  if (NOREngineOn()) {
    NOREngineShow(window);
    return;
  }
  if (!fade) {
    SetSystemAlpha(window, 1);
    NORGlideKeep(window);
    return;
  }
  int steps = MAX(1, (int)round(NOR_FADE / kFadeFrame));
  __block int step = 0;
  dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
  dispatch_source_set_timer(timer, DISPATCH_TIME_NOW, (uint64_t)(kFadeFrame * NSEC_PER_SEC), 0);
  NORGlideGrow(window, 0);
  dispatch_source_set_event_handler(timer, ^{
    step++;
    NORGlideGrow(window, (double)step / steps);
    SetSystemAlpha(window, (float)step / steps);
    if (step < steps) return;
    // Cancelling lets go of this handler, and with it the timer
    dispatch_source_cancel(timer);
    [gFades removeObjectForKey:key];
    NORGlideKeep(window);
  });
  gFades[key] = timer;
  dispatch_resume(timer);
}

// Shows each window of gPlacing that is where AeroSpace put it; forgets those shown meanwhile. Runs
// on gQueue.
static void ShowPlaced(void) {
  for (NSNumber *key in gPlacing.allObjects) {
    if (!gHeld[key]) {
      [gPlacing removeObject:key];
    } else if (NORGlidePlaced(key.unsignedIntValue)) {
      [gPlacing removeObject:key];
      Show(key.unsignedIntValue, NO);
    }
  }
  if (gPlacing.count == 0 && gPlacingTimer) {
    dispatch_source_cancel(gPlacingTimer);
    gPlacingTimer = nil;
  }
}

// NORMessagePlace: shows `window`, if held, once it is where AeroSpace put it, looking each frame
// of the display; the hold's own deadline still shows it at the latest. Runs on gQueue.
static void Place(uint32_t window) {
  if (!gHeld[@(window)]) return;
  [gPlacing addObject:@(window)];
  ShowPlaced();
  if (gPlacing.count == 0 || gPlacingTimer) return;
  gPlacingTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
  dispatch_source_set_timer(gPlacingTimer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 120, 0);
  dispatch_source_set_event_handler(gPlacingTimer, ^{
    ShowPlaced();
  });
  dispatch_resume(gPlacingTimer);
}

// Keeps the just hidden `window` hidden until noren asks for it, or NOR_HOLD_LIMIT has passed.
// Runs on gQueue.
static void Hold(uint32_t window) {
  NSNumber *key = @(window);
  dispatch_source_t fade = gFades[key];
  if (fade) {
    dispatch_source_cancel(fade);
    [gFades removeObjectForKey:key];
  }
  NSDate *since = [NSDate date];
  gHeld[key] = since;
  // The engine hears of it as a fact (WindowCreated)
  if (!NOREngineOn() && !TellNoren(NORMessageHeld, window)) {
    Show(window, NO);
    return;
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NOR_HOLD_LIMIT * NSEC_PER_SEC)), gQueue,
                 ^{
                   if (gHeld[key] != since) return;
                   NSLog(@"noren: window %u was not placed in time; showing it", window);
                   Show(window, YES);
                 });
}

// The window a notification 1325 or 1326 is about, 0 for none: its data is the window's space,
// then the window
static uint32_t NotifiedWindow(const void *data, size_t length) {
  uint32_t window = 0;
  if (data && length >= sizeof(uint64_t) + sizeof window) {
    memcpy(&window, (const uint8_t *)data + sizeof(uint64_t), sizeof window);
  }
  return window;
}

// Notification 1325. The window server's notifications come on the Dock's main thread; the
// window is hidden there and then, and the rest is left to gQueue.
static void WindowCreated(uint32_t event, void *data, size_t length, void *context) {
  uint32_t window = NotifiedWindow(data, length);
  if (event != kWindowCreated || !window) return;
  @autoreleasepool {
    WindowKind kind = Kind(window);
    if (kind == kNotAppWindow) return;
    TurnOffShadow(window);
    BOOL engine = NOREngineOn();
    BOOL hide = gHides && kind == kDocumentWindow && (engine || NorenListens());
    if (hide && engine) {
      NOREngineHide(window);
    } else if (hide) {
      SetSystemAlpha(window, 0);
    }
    if (engine) {
      NORFact fact = {
          .window = window,
          .kind = NORFactCreated,
          .flags = (kind == kDocumentWindow ? NORFactDocument : 0) | (hide ? NORFactHidden : 0)};
      SLSGetWindowBounds(gConnection, window, &fact.frame);
      NOREngineTell(fact);
    }
    dispatch_async(gQueue, ^{
      if (hide) {
        Hold(window);
        return;
      }
      dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(kRetagDelay * NSEC_PER_SEC)),
                     gQueue, ^{
                       TurnOffShadow(window);
                     });
    });
  }
}

// Notification 1326: the window is already gone, its frame and image with it.
static void WindowDestroyed(uint32_t event, void *data, size_t length, void *context) {
  uint32_t window = NotifiedWindow(data, length);
  if (event != kWindowDestroyed || !window) return;
  if (NOREngineOn()) {
    NOREngineTell((NORFact){.window = window, .kind = NORFactDestroyed});
    return;
  }
  dispatch_async(gQueue, ^{
    NORGlideClose(window);
  });
}

// Moves `move.window` to `move`'s point, and onto the space of the screen it is now on, as
// yabai's scripting addition does (do_window_move in src/osax/payload.m). Runs on gQueue.
static void Move(NORMove move) {
  CGPoint point = CGPointMake(move.x, move.y);
  SLSMoveWindowWithGroup(gConnection, move.window, &point);
  SLSReassociateWindowsSpacesByGeometry(gConnection, (__bridge CFArrayRef) @[ @(move.window) ]);
}

// Puts `window` at the backstop sublevel, under the other windows of its level, or back at the
// normal one; the windows it owns stay at the normal sublevel. Runs on gQueue.
static void SetLayer(uint32_t window, BOOL below) {
  int normal = CGWindowLevelForKey(kCGNormalWindowLevelKey);
  SLSSetWindowSubLevel(gConnection, window,
                       below ? CGWindowLevelForKey(kCGBackstopMenuLevelKey) : normal);
  CFArrayRef associated = SLSCopyAssociatedWindows(gConnection, window);
  if (!associated) return;
  CFTypeRef query =
      SLSWindowQueryWindows(gConnection, associated, (uint32_t)CFArrayGetCount(associated));
  CFRelease(associated);
  if (!query) return;
  // Each window owned by `window` or by one of its own, found as the walk reaches its owner
  NSMutableArray<NSArray<NSNumber *> *> *relations = [NSMutableArray array];
  CFTypeRef iterator = SLSWindowQueryResultCopyWindows(query);
  while (iterator && SLSWindowIteratorAdvance(iterator)) {
    [relations addObject:@[
      @(SLSWindowIteratorGetParentID(iterator)), @(SLSWindowIteratorGetWindowID(iterator))
    ]];
  }
  if (iterator) CFRelease(iterator);
  CFRelease(query);
  NSMutableArray<NSNumber *> *owners = [NSMutableArray arrayWithObject:@(window)];
  for (NSUInteger i = 0; i < owners.count; i++) {
    for (NSArray<NSNumber *> *relation in relations) {
      if (![relation[0] isEqual:owners[i]] || [owners containsObject:relation[1]]) continue;
      SLSSetWindowSubLevel(gConnection, relation[1].unsignedIntValue, normal);
      [owners addObject:relation[1]];
    }
  }
}

// noren's messages, on gQueue
static CFDataRef Received(CFMessagePortRef port, SInt32 message, CFDataRef data, void *info) {
  if (!data) return NULL;
  if (message == NORMessageMove) {
    if (CFDataGetLength(data) < (CFIndex)sizeof(NORMove)) return NULL;
    NORMove move;
    memcpy(&move, CFDataGetBytePtr(data), sizeof move);
    Move(move);
    return NULL;
  }
  if (message == NORMessageEngine) {
    int32_t pid = 0;
    if (CFDataGetLength(data) < (CFIndex)sizeof pid) return NULL;
    memcpy(&pid, CFDataGetBytePtr(data), sizeof pid);
    if (gEngine) NOREngineFollow(pid);
    return NULL;
  }
  if (message == NORMessageCommit) {
    // A window the engine has given an alpha is no longer held
    for (NSNumber *key in NOREngineCommit((__bridge NSData *)data)) {
      [gHeld removeObjectForKey:key];
      [gPlacing removeObject:key];
    }
    return NULL;
  }
  if (message == NORMessageShade) {
    if (CFDataGetLength(data) < (CFIndex)sizeof(NORShade)) return NULL;
    NORShade shade;
    memcpy(&shade, CFDataGetBytePtr(data), sizeof shade);
    NORShadeUnder(shade);
    return NULL;
  }
  NSData *bytes = (__bridge NSData *)data;
  if (message == NORMessageLayout) {
    // Windows hidden as they open, or fading in, show where they are
    NSMutableSet<NSNumber *> *appearing = [NSMutableSet setWithArray:gHeld.allKeys];
    [appearing addObjectsFromArray:gFades.allKeys];
    NORShadeLayout(bytes);
    NORGlideLayout(bytes, appearing);
    return NULL;
  }
  const uint32_t *windows = bytes.bytes;
  for (NSUInteger i = 0; i < bytes.length / sizeof(uint32_t); i++) {
    switch (message) {
      case NORMessageShow:
      case NORMessageReveal:
        Show(windows[i], message == NORMessageReveal);
        break;
      case NORMessagePlace:
        Place(windows[i]);
        break;
      case NORMessageBelow:
      case NORMessageNormal:
        SetLayer(windows[i], message == NORMessageBelow);
        break;
      default:
        return NULL;
    }
  }
  return NULL;
}

__attribute__((constructor)) static void NORDockPayloadStart(void) {
  NORPart parts = NORSkyLightLoad();
  if (!(parts & NORPartWindows)) return;
  gConnection = SLSMainConnectionID();
  gQueue = dispatch_queue_create("noren.dock", DISPATCH_QUEUE_SERIAL);
  gHeld = [NSMutableDictionary dictionary];
  gPlacing = [NSMutableSet set];
  gFades = [NSMutableDictionary dictionary];
  if (parts & NORPartDrawn) {
    NORGlideStart(gConnection, gQueue);
    NORShadeStart(gQueue);
    dispatch_async(gQueue, ^{
      NORGlideRepair();
    });
  }
  gEngine = parts & NORPartEngine;
  if (gEngine) NOREngineStart(gConnection, gQueue, parts & NORPartDrawn);

  gPort = CFMessagePortCreateLocal(NULL, CFSTR(NOR_DOCK_PORT), Received, NULL, NULL);
  if (gPort) {
    CFMessagePortSetDispatchQueue(gPort, gQueue);
    gHides = YES;
    // A Dock that restarted forgot what the engine applied: noren sends it all again
    if (gEngine) {
      dispatch_async(gQueue, ^{
        TellNoren(NORMessageHello, 0);
      });
    }
  } else {
    NSLog(@"noren: could not open %@; new windows show as they open", @NOR_DOCK_PORT);
  }

  // The windows on screen, now and every kSweepInterval; each is tagged once while it stays
  NSMutableSet<NSNumber *> *tagged = [NSMutableSet set];
  dispatch_source_t sweep = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQueue);
  dispatch_source_set_timer(sweep, DISPATCH_TIME_NOW, kSweepInterval, kSweepInterval / 4);
  dispatch_source_set_event_handler(sweep, ^{
    NSArray<NSDictionary *> *windows = CFBridgingRelease(CGWindowListCopyWindowInfo(
        kCGWindowListOptionOnScreenOnly | kCGWindowListExcludeDesktopElements, kCGNullWindowID));
    NSMutableSet<NSNumber *> *onScreen = [NSMutableSet setWithCapacity:windows.count];
    for (NSDictionary *window in windows) {
      if ([window[(id)kCGWindowLayer] intValue] != 0) continue;
      NSNumber *number = window[(id)kCGWindowNumber];
      [onScreen addObject:number];
      if (![tagged containsObject:number]) TurnOffShadow(number.unsignedIntValue);
    }
    [tagged setSet:onScreen];
    // The engine's transforms are its own
    if (!NOREngineOn()) NORGlideRepair();
  });
  dispatch_resume(sweep);
  // The timer lives as long as the Dock
  CFBridgingRetain(sweep);
  // Registered from the main thread, where the Dock takes its window server notifications
  dispatch_async(dispatch_get_main_queue(), ^{
    CGError error = SLSRegisterNotifyProc(WindowCreated, kWindowCreated, NULL);
    if (error != kCGErrorSuccess) {
      NSLog(@"noren: no window server notifications (error %d); new windows keep shadows", error);
      return;
    }
    error = SLSRegisterNotifyProc(WindowDestroyed, kWindowDestroyed, NULL);
    if (error != kCGErrorSuccess) {
      NSLog(@"noren: no window server notifications of closing (error %d); windows close at once",
            error);
    }
    NSLog(@"noren: window shadows off%@", gHides ? @", new windows hidden until placed" : @"");
  });
}
