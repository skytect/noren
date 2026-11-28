// M0 spike payload (niri plan, NIRI-PLAN.md section 4): runs in the Dock beside noren's own
// payload and does what the window server allows only the Dock's connection to do to another app's
// windows, one text command at a time, on port local.noren.spike. Never shipped; only the spike
// app's own windows are named to it.
//
//   hide W...            ignore-events tag on, then system alpha 0, all in one transaction
//   show W...            system alpha 1 in one transaction, then the tag off
//   alpha A W...         system alpha only, one transaction
//   tag 0|1 W...         ignore-events tag only
//   move X Y W           SLSMoveWindowWithGroup, then reassociate spaces by geometry
//   tmove W X Y ...      one transaction of SLSTransactionMoveWindowWithGroup
//   bench F DX W...      F frames at 120 Hz, each one transaction moving every W by DX more; back
//   transform W S X Y    show W at scale S with its top-left at X,Y; "transform W reset" undoes it
//   info W               server bounds, tags, ordered in
//   chain X Y            every window at X,Y from the top down, as id/owner pid
//   hit X Y [W]          the window the server routes a click at X,Y to; under W if given
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach/mach_time.h>

static const uint64_t kIgnoreForEvents = 1ULL << 9;

static int (*MainConnection)(void);
static CGError (*SetTags)(int, uint32_t, uint64_t *, int);
static CGError (*ClearTags)(int, uint32_t, uint64_t *, int);
static CFTypeRef (*TransactionCreate)(int);
static CGError (*TransactionCommit)(CFTypeRef, int);
static CGError (*TransactionSystemAlpha)(CFTypeRef, uint32_t, float);
static void (*TransactionMove)(CFTypeRef, uint32_t, CGPoint);
static CGError (*MoveWithGroup)(int, uint32_t, CGPoint *);
static void (*Reassociate)(int, CFArrayRef);
static CGError (*GetBounds)(int, uint32_t, CGRect *);
static CGError (*SetTransform)(int, uint32_t, CGAffineTransform);
static CGError (*IsOrderedIn)(int, uint32_t, uint8_t *);
static CFTypeRef (*QueryWindows)(int, CFArrayRef, uint32_t);
static CFTypeRef (*QueryCopy)(CFTypeRef);
static bool (*Advance)(CFTypeRef);
static uint64_t (*GetTagsOf)(CFTypeRef);
static float (*GetAlphaOf)(CFTypeRef);
static CGError (*ConnectionPid)(int, pid_t *);
static CGError (*FindWindow)(int, uint32_t, int, int, CGPoint *, CGPoint *, uint32_t *, int *);

static int gCid;
static CFMessagePortRef gPort;

static double Ms(uint64_t ticks) {
  static mach_timebase_info_data_t base;
  if (!base.denom) mach_timebase_info(&base);
  return (double)ticks * base.numer / base.denom / 1e6;
}

static NSArray<NSNumber *> *Ids(NSArray<NSString *> *words, NSUInteger from) {
  NSMutableArray *ids = [NSMutableArray array];
  for (NSUInteger i = from; i < words.count; i++) [ids addObject:@(words[i].longLongValue)];
  return ids;
}

static void Alpha(NSArray<NSNumber *> *ids, float alpha) {
  CFTypeRef t = TransactionCreate(gCid);
  for (NSNumber *w in ids) TransactionSystemAlpha(t, w.unsignedIntValue, alpha);
  TransactionCommit(t, 0);
  CFRelease(t);
}

static void Tag(NSArray<NSNumber *> *ids, BOOL on) {
  for (NSNumber *w in ids) {
    uint64_t tags = kIgnoreForEvents;
    if (on) {
      SetTags(gCid, w.unsignedIntValue, &tags, 64);
    } else {
      ClearTags(gCid, w.unsignedIntValue, &tags, 64);
    }
  }
}

static NSString *Info(uint32_t w) {
  CGRect b = CGRectZero;
  CGError e = GetBounds(gCid, w, &b);
  uint8_t in = 0;
  IsOrderedIn(gCid, w, &in);
  uint64_t tags = 0;
  float alpha = -1;
  CFTypeRef q = QueryWindows(gCid, (__bridge CFArrayRef) @[ @(w) ], 0);
  if (q) {
    CFTypeRef it = QueryCopy(q);
    if (it && Advance(it)) {
      tags = GetTagsOf(it);
      if (GetAlphaOf) alpha = GetAlphaOf(it);
    }
    if (it) CFRelease(it);
    CFRelease(q);
  }
  return [NSString stringWithFormat:@"%u err=%d bounds=%.0f,%.0f %.0fx%.0f orderedIn=%d ignoreEvents=%d tags=0x%llx appAlpha=%.2f",
                                    w, e, b.origin.x, b.origin.y, b.size.width, b.size.height, in,
                                    (tags & kIgnoreForEvents) != 0, tags, alpha];
}

static NSString *Bench(NSArray<NSString *> *words) {
  int frames = words[1].intValue;
  double dx = words[2].doubleValue;
  NSArray<NSNumber *> *ids = Ids(words, 3);
  NSMutableArray<NSValue *> *origins = [NSMutableArray array];
  for (NSNumber *w in ids) {
    CGRect b;
    GetBounds(gCid, w.unsignedIntValue, &b);
    [origins addObject:[NSValue valueWithPoint:b.origin]];
  }
  double worst = 0, total = 0;
  uint64_t start = mach_absolute_time();
  for (int f = 1; f <= frames; f++) {
    uint64_t t0 = mach_absolute_time();
    CFTypeRef t = TransactionCreate(gCid);
    for (NSUInteger i = 0; i < ids.count; i++) {
      NSPoint o = origins[i].pointValue;
      TransactionMove(t, ids[i].unsignedIntValue, CGPointMake(o.x + dx * f, o.y));
    }
    TransactionCommit(t, 0);
    CFRelease(t);
    double took = Ms(mach_absolute_time() - t0);
    total += took;
    worst = MAX(worst, took);
    // Next frame at f / 120 s from the start
    double wait = f * 1000.0 / 120 - Ms(mach_absolute_time() - start);
    if (wait > 0) usleep((useconds_t)(wait * 1000));
  }
  // Where each window is once the last commit is in, then back in one transaction
  NSMutableString *after = [NSMutableString string];
  for (NSUInteger i = 0; i < ids.count; i++) {
    CGRect b;
    GetBounds(gCid, ids[i].unsignedIntValue, &b);
    [after appendFormat:@" %u:%.0f", ids[i].unsignedIntValue, b.origin.x - origins[i].pointValue.x];
  }
  CFTypeRef t = TransactionCreate(gCid);
  for (NSUInteger i = 0; i < ids.count; i++) {
    TransactionMove(t, ids[i].unsignedIntValue, NSPointToCGPoint(origins[i].pointValue));
  }
  TransactionCommit(t, 0);
  CFRelease(t);
  return [NSString stringWithFormat:@"frames=%d windows=%lu commit mean=%.3fms max=%.3fms wall=%.0fms moved(dx)%@",
                                    frames, (unsigned long)ids.count, total / frames, worst,
                                    Ms(mach_absolute_time() - start), after];
}

static NSString *Run(NSString *line) {
  NSArray<NSString *> *words = [line componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSString *verb = words.firstObject;
  if ([verb isEqual:@"hide"]) {
    Tag(Ids(words, 1), YES);
    Alpha(Ids(words, 1), 0);
  } else if ([verb isEqual:@"show"]) {
    Alpha(Ids(words, 1), 1);
    Tag(Ids(words, 1), NO);
  } else if ([verb isEqual:@"alpha"]) {
    Alpha(Ids(words, 2), words[1].floatValue);
  } else if ([verb isEqual:@"tag"]) {
    Tag(Ids(words, 2), words[1].boolValue);
  } else if ([verb isEqual:@"move"]) {
    CGPoint p = CGPointMake(words[1].doubleValue, words[2].doubleValue);
    uint32_t w = (uint32_t)words[3].longLongValue;
    CGError e = MoveWithGroup(gCid, w, &p);
    Reassociate(gCid, (__bridge CFArrayRef) @[ @(w) ]);
    return [NSString stringWithFormat:@"err=%d %@", e, Info(w)];
  } else if ([verb isEqual:@"tmove"]) {
    CFTypeRef t = TransactionCreate(gCid);
    for (NSUInteger i = 1; i + 2 < words.count; i += 3) {
      TransactionMove(t, (uint32_t)words[i].longLongValue,
                      CGPointMake(words[i + 1].doubleValue, words[i + 2].doubleValue));
    }
    TransactionCommit(t, 0);
    CFRelease(t);
  } else if ([verb isEqual:@"bench"]) {
    return Bench(words);
  } else if ([verb isEqual:@"transform"]) {
    uint32_t w = (uint32_t)words[1].longLongValue;
    CGRect b;
    GetBounds(gCid, w, &b);
    CGAffineTransform m = CGAffineTransformMakeTranslation(-b.origin.x, -b.origin.y);
    if (![words[2] isEqual:@"reset"]) {
      // Screen to window: from the shown top-left, then up by 1/scale
      double s = words[2].doubleValue;
      m = CGAffineTransformConcat(CGAffineTransformMakeTranslation(-words[3].doubleValue, -words[4].doubleValue),
                                  CGAffineTransformMakeScale(1 / s, 1 / s));
    }
    CGError e = SetTransform(gCid, w, m);
    return [NSString stringWithFormat:@"err=%d", e];
  } else if ([verb isEqual:@"info"]) {
    NSMutableArray *lines = [NSMutableArray array];
    for (NSNumber *w in Ids(words, 1)) [lines addObject:Info(w.unsignedIntValue)];
    return [lines componentsJoinedByString:@"\n"];
  } else if ([verb isEqual:@"hit"]) {
    CGPoint p = CGPointMake(words[1].doubleValue, words[2].doubleValue), local;
    uint32_t w = 0;
    int owner = 0;
    // With a window id after the point: the window under that one there, as yabai finds the
    // window below the cursor (window_manager_find_window_below_cursor)
    uint32_t below = words.count > 3 ? (uint32_t)words[3].longLongValue : 0;
    CGError e = FindWindow(gCid, below, below ? -1 : 1, 0, &p, &local, &w, &owner);
    return [NSString stringWithFormat:@"err=%d window=%u owner=%d", e, w, owner];
  } else if ([verb isEqual:@"chain"]) {
    // Every window at X,Y from the top down, as clicks would fall through them: id and owner pid
    CGPoint p = CGPointMake(words[1].doubleValue, words[2].doubleValue), local;
    NSMutableArray *chain = [NSMutableArray array];
    uint32_t below = 0;
    for (int i = 0; i < 24; i++) {
      uint32_t w = 0;
      int owner = 0;
      if (FindWindow(gCid, below, below ? -1 : 1, 0, &p, &local, &w, &owner) || !w || w == below) break;
      pid_t pid = 0;
      ConnectionPid(owner, &pid);
      [chain addObject:[NSString stringWithFormat:@"%u/%d", w, pid]];
      below = w;
    }
    return [chain componentsJoinedByString:@" "];
  } else {
    return @"unknown";
  }
  return @"ok";
}

static CFDataRef Received(CFMessagePortRef port, SInt32 message, CFDataRef data, void *info) {
  NSString *line = [[NSString alloc] initWithData:(__bridge NSData *)data encoding:NSUTF8StringEncoding];
  NSString *reply = Run(line);
  NSLog(@"noren-spike: %@ -> %@", line, reply);
  return CFBridgingRetain([reply dataUsingEncoding:NSUTF8StringEncoding]);
}

__attribute__((constructor)) static void SpikeStart(void) {
  void *sl = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY);
  MainConnection = dlsym(sl, "SLSMainConnectionID");
  SetTags = dlsym(sl, "SLSSetWindowTags");
  ClearTags = dlsym(sl, "SLSClearWindowTags");
  TransactionCreate = dlsym(sl, "SLSTransactionCreate");
  TransactionCommit = dlsym(sl, "SLSTransactionCommit");
  TransactionSystemAlpha = dlsym(sl, "SLSTransactionSetWindowSystemAlpha");
  TransactionMove = dlsym(sl, "SLSTransactionMoveWindowWithGroup");
  MoveWithGroup = dlsym(sl, "SLSMoveWindowWithGroup");
  Reassociate = dlsym(sl, "SLSReassociateWindowsSpacesByGeometry");
  GetBounds = dlsym(sl, "SLSGetWindowBounds");
  SetTransform = dlsym(sl, "SLSSetWindowTransform");
  IsOrderedIn = dlsym(sl, "SLSWindowIsOrderedIn");
  QueryWindows = dlsym(sl, "SLSWindowQueryWindows");
  QueryCopy = dlsym(sl, "SLSWindowQueryResultCopyWindows");
  Advance = dlsym(sl, "SLSWindowIteratorAdvance");
  GetTagsOf = dlsym(sl, "SLSWindowIteratorGetTags");
  FindWindow = dlsym(sl, "SLSFindWindowAndOwner");
  // Optional: printed as -1 when missing
  GetAlphaOf = dlsym(sl, "SLSWindowIteratorGetAlpha");
  ConnectionPid = dlsym(sl, "SLSConnectionGetPID");
  void *all[] = {MainConnection, SetTags, ClearTags, TransactionCreate, TransactionCommit,
                 TransactionSystemAlpha, TransactionMove, MoveWithGroup, Reassociate, GetBounds,
                 SetTransform, IsOrderedIn, QueryWindows, QueryCopy, Advance, GetTagsOf, FindWindow};
  for (size_t i = 0; i < sizeof all / sizeof *all; i++) {
    if (!all[i]) {
      NSLog(@"noren-spike: SkyLight symbol %zu missing; not listening", i);
      return;
    }
  }
  gCid = MainConnection();
  // Off the Dock's main thread, so a bench never stalls the Dock
  gPort = CFMessagePortCreateLocal(NULL, CFSTR("local.noren.spike"), Received, NULL, NULL);
  CFMessagePortSetDispatchQueue(gPort, dispatch_queue_create("local.noren.spike", DISPATCH_QUEUE_SERIAL));
  NSLog(@"noren-spike: listening");
}
