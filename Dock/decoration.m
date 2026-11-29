// The decorations noren's engine sends with each commit: niri's focus ring, tab indicator and
// insert hint (NorenCore/World/Decorations.swift). Each is drawn in windows of the Dock's
// (NORDrawnWindowCreate, glide.h) and put in place by the commit's own transaction, so it moves in
// the same frame of the screen as the windows it goes with, which noren could not do from a window
// of its own: its changes would land in another transaction, a frame early or late.
//
// A ring is four windows: a band along its top and one along its bottom, each with its two
// corners, and a strip down each side. One window around a ring would hold the pixels of the whole
// window ringed, nearly all of them clear. A filled decoration is one window. Each window is made
// larger than its piece, to whole kGrain points, and a piece that changes size within it (a ring
// through a resize) is drawn again where it is: only one that outgrows its window gets a new one,
// swapped for the old in the same transaction. A window is shown at its piece's place by a
// transform, as the payload's covers are (glide.m), so moving one draws nothing.
#import "decoration.h"

#import "glide.h"
#import "skylight.h"

// The most decorations shown at once, and pieces of one
enum { kMostDecorations = 64, kMostPieces = 4 };
// Windows are made in whole multiples of this, in points
static const double kGrain = 64;
// Pixels a point: the Retina screens'; a screen of one pixel a point shows it scaled down
static const double kResolution = 2;

typedef struct {
  uint32_t drawn;  // the Dock's window; 0 for none
  CGContextRef context;
  CGSize size;   // the window's, in points
  CGRect rect;   // the piece, in its decoration's coordinates: its top-left at 0, y down
  CGPoint at;    // where the window's top-left is shown, globally
  BOOL ordered;  // ordered against its decoration's window
} Piece;

typedef struct {
  NORDecoration decoration;
  Piece pieces[kMostPieces];
  uint32_t count;
} Shown;

static int gConnection;
static Shown gShown[kMostDecorations];
static uint32_t gShownCount;
// Windows the transaction being built takes off the screen, let go once it is committed
static NSMutableArray<NSValue *> *gLetGo;

void NORDecorationsStart(int connection) {
  gConnection = connection;
  gLetGo = [NSMutableArray array];
}

// The pieces of `decoration`, in its coordinates, into `rects`; returns how many
static uint32_t Pieces(const NORDecoration *decoration, CGRect rects[kMostPieces]) {
  CGSize size = decoration->frame.size;
  double width = decoration->width;
  if (width <= 0) {
    rects[0] = (CGRect){CGPointZero, size};
    return 1;
  }
  const float *radii = decoration->radii;
  double top = MIN(MAX(MAX(radii[0], radii[1]), width), size.height / 2);
  double bottom = MIN(MAX(MAX(radii[2], radii[3]), width), size.height / 2);
  rects[0] = CGRectMake(0, 0, size.width, top);
  rects[1] = CGRectMake(0, size.height - bottom, size.width, bottom);
  double side = size.height - top - bottom;
  if (side <= 0) return 2;
  rects[2] = CGRectMake(0, top, width, side);
  rects[3] = CGRectMake(size.width - width, top, width, side);
  return 4;
}

// Whether `a` and `b` look the same, wherever they are: same size, corners, ring, colours, and
// gradient from their own corner
static BOOL SameShape(const NORDecoration *a, const NORDecoration *b) {
  CGRect aGradient = CGRectOffset(a->gradient, -a->frame.origin.x, -a->frame.origin.y);
  CGRect bGradient = CGRectOffset(b->gradient, -b->frame.origin.x, -b->frame.origin.y);
  return CGSizeEqualToSize(a->frame.size, b->frame.size) && CGRectEqualToRect(aGradient, bGradient) &&
         a->width == b->width && !memcmp(a->radii, b->radii, sizeof a->radii) &&
         !memcmp(a->start, b->start, sizeof a->start) && !memcmp(a->end, b->end, sizeof a->end);
}

// `rect` with each corner rounded by its radius (top-left, top-right, bottom-left, bottom-right),
// in coordinates where y grows down
static CGPathRef RoundedRect(CGRect rect, const double radii[4]) {
  double most = MIN(rect.size.width, rect.size.height) / 2;
  double topLeft = MIN(radii[0], most), topRight = MIN(radii[1], most);
  double bottomLeft = MIN(radii[2], most), bottomRight = MIN(radii[3], most);
  CGFloat minX = CGRectGetMinX(rect), maxX = CGRectGetMaxX(rect);
  CGFloat minY = CGRectGetMinY(rect), maxY = CGRectGetMaxY(rect);
  CGMutablePathRef path = CGPathCreateMutable();
  CGPathMoveToPoint(path, NULL, minX + topLeft, minY);
  CGPathAddArcToPoint(path, NULL, maxX, minY, maxX, minY + topRight, topRight);
  CGPathAddArcToPoint(path, NULL, maxX, maxY, maxX - bottomRight, maxY, bottomRight);
  CGPathAddArcToPoint(path, NULL, minX, maxY, minX, maxY - bottomLeft, bottomLeft);
  CGPathAddArcToPoint(path, NULL, minX, minY, minX + topLeft, minY, topLeft);
  CGPathCloseSubpath(path);
  return path;
}

// Draws `piece` of `decoration` into its window: the decoration's shape, clipped to the piece, at
// the window's top-left
static void Draw(const Piece *piece, const NORDecoration *decoration) {
  CGContextRef context = piece->context;
  CGContextSaveGState(context);
  CGContextClearRect(context, (CGRect){CGPointZero, piece->size});
  // The context's y grows up from the window's bottom-left
  CGContextTranslateCTM(context, 0, piece->size.height);
  CGContextScaleCTM(context, 1, -1);
  CGContextTranslateCTM(context, -piece->rect.origin.x, -piece->rect.origin.y);
  CGContextClipToRect(context, piece->rect);
  CGRect bounds = {CGPointZero, decoration->frame.size};
  double outer[4], inner[4];
  for (int i = 0; i < 4; i++) {
    outer[i] = decoration->radii[i];
    inner[i] = MAX(outer[i] - decoration->width, 0);
  }
  CGPathRef shape = RoundedRect(bounds, outer);
  CGContextAddPath(context, shape);
  CGPathRelease(shape);
  if (decoration->width > 0) {
    CGPathRef hole =
        RoundedRect(CGRectInset(bounds, decoration->width, decoration->width), inner);
    CGContextAddPath(context, hole);
    CGPathRelease(hole);
    CGContextEOClip(context);
  } else {
    CGContextClip(context);
  }
  // The gradient in the unit square of its rect, top-left to bottom-right, as a CAGradientLayer
  // runs one: halfway along it is the line from the rect's top-right to its bottom-left
  CGRect gradient = CGRectOffset(decoration->gradient, -decoration->frame.origin.x,
                                 -decoration->frame.origin.y);
  CGContextTranslateCTM(context, gradient.origin.x, gradient.origin.y);
  CGContextScaleCTM(context, MAX(gradient.size.width, 1), MAX(gradient.size.height, 1));
  CGFloat components[8];
  for (int i = 0; i < 4; i++) {
    components[i] = decoration->start[i];
    components[4 + i] = decoration->end[i];
  }
  CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
  CGGradientRef colors = CGGradientCreateWithColorComponents(space, components, NULL, 2);
  CGContextDrawLinearGradient(
      context, colors, CGPointZero, CGPointMake(1, 1),
      kCGGradientDrawsBeforeStartLocation | kCGGradientDrawsAfterEndLocation);
  CGGradientRelease(colors);
  CGColorSpaceRelease(space);
  CGContextRestoreGState(context);
  CGContextFlush(context);
}

// Takes `piece`'s window off the screen in `transaction`, to let it go once that is committed
static void TakeOff(Piece *piece, CFTypeRef transaction) {
  if (!piece->drawn) return;
  SLSTransactionOrderWindowGroup(transaction, piece->drawn, 0, 0);
  [gLetGo addObject:[NSValue valueWithBytes:piece objCType:@encode(Piece)]];
  *piece = (Piece){0};
}

// Gives `piece` a window at least `size`, at `relative`'s level, taking an outgrown one off in
// `transaction`; NO when the window server makes none
static BOOL Fit(Piece *piece, CGSize size, uint32_t relative, CFTypeRef transaction) {
  if (piece->drawn && size.width <= piece->size.width && size.height <= piece->size.height) {
    return YES;
  }
  TakeOff(piece, transaction);
  int level = 0;
  SLSGetWindowLevel(gConnection, relative, &level);
  CGSize grown = {ceil(size.width / kGrain) * kGrain, ceil(size.height / kGrain) * kGrain};
  CGContextRef context = NULL;
  uint32_t drawn =
      NORDrawnWindowCreate((CGRect){CGPointZero, grown}, kResolution, level,
                           SLSGetWindowSubLevel(gConnection, relative), &context);
  if (!drawn) return NO;
  *piece = (Piece){.drawn = drawn, .context = context, .size = grown};
  return YES;
}

void NORDecorationsApply(const NORDecoration *decorations, NSUInteger count,
                         CFTypeRef transaction) {
  count = MIN(count, (NSUInteger)kMostDecorations);
  for (NSUInteger i = 0; i < count; i++) {
    const NORDecoration *decoration = &decorations[i];
    Shown *shown = &gShown[i];
    BOOL known = i < gShownCount;
    BOOL redraw = !known || !SameShape(&shown->decoration, decoration);
    BOOL reorder = !known || shown->decoration.relative != decoration->relative ||
                   shown->decoration.order != decoration->order;
    CGRect rects[kMostPieces];
    uint32_t pieces = Pieces(decoration, rects);
    for (uint32_t p = pieces; p < shown->count; p++) TakeOff(&shown->pieces[p], transaction);
    if (!known) shown->count = 0;
    for (uint32_t p = 0; p < pieces; p++) {
      Piece *piece = &shown->pieces[p];
      if (p >= shown->count) *piece = (Piece){0};
      uint32_t before = piece->drawn;
      if (!Fit(piece, rects[p].size, decoration->relative, transaction)) continue;
      if (redraw || piece->drawn != before || !CGRectEqualToRect(piece->rect, rects[p])) {
        piece->rect = rects[p];
        Draw(piece, decoration);
      }
      CGPoint at = {decoration->frame.origin.x + rects[p].origin.x,
                    decoration->frame.origin.y + rects[p].origin.y};
      if (piece->drawn != before || !CGPointEqualToPoint(at, piece->at)) {
        piece->at = at;
        CGRect window = {CGPointZero, piece->size};
        SLSTransactionSetWindowTransform(transaction, piece->drawn, 0, 0,
                                         NORShowing(window, (CGRect){at, piece->size}));
      }
      if (reorder || !piece->ordered) {
        if (reorder && piece->ordered) {
          int level = 0;
          SLSGetWindowLevel(gConnection, decoration->relative, &level);
          SLSSetWindowLevel(gConnection, piece->drawn, level);
          SLSSetWindowSubLevel(gConnection, piece->drawn,
                               SLSGetWindowSubLevel(gConnection, decoration->relative));
        }
        SLSTransactionOrderWindowGroup(transaction, piece->drawn, decoration->order,
                                       decoration->relative);
        piece->ordered = YES;
      }
    }
    shown->count = pieces;
    shown->decoration = *decoration;
  }
  for (NSUInteger i = count; i < gShownCount; i++) {
    for (uint32_t p = 0; p < gShown[i].count; p++) TakeOff(&gShown[i].pieces[p], transaction);
    gShown[i].count = 0;
  }
  gShownCount = (uint32_t)count;
}

void NORDecorationsCommitted(void) {
  for (NSValue *value in gLetGo) {
    Piece piece;
    [value getValue:&piece size:sizeof piece];
    NORDrawnWindowRelease(piece.drawn, piece.context);
  }
  [gLetGo removeAllObjects];
}

void NORDecorationsClear(void) {
  for (uint32_t i = 0; i < gShownCount; i++) {
    for (uint32_t p = 0; p < gShown[i].count; p++) {
      Piece *piece = &gShown[i].pieces[p];
      if (piece->drawn) NORDrawnWindowRelease(piece->drawn, piece->context);
      *piece = (Piece){0};
    }
    gShown[i].count = 0;
  }
  gShownCount = 0;
  NORDecorationsCommitted();
}
