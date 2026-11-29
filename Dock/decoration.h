// What noren's engine draws beside its windows (NORDecoration, DockProtocol.h), drawn by the Dock
// payload in each commit's transaction (decoration.m). Everything here runs on the payload's
// queue.
#ifndef NOREN_DOCK_DECORATION_H
#define NOREN_DOCK_DECORATION_H

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

#import "DockProtocol.h"

// Starts with the Dock's `connection`. Run once, with NORPartDrawn's calls there (skylight.h).
void NORDecorationsStart(int connection);

// Puts `count` decorations where they go in `transaction`, drawing again those whose shape
// changed, and takes off the screen those of the last call not among them. Run
// NORDecorationsCommitted once `transaction` is committed.
void NORDecorationsApply(const NORDecoration *decorations, NSUInteger count,
                         CFTypeRef transaction);

// Lets go of the Dock windows the last NORDecorationsApply's transaction took off the screen.
void NORDecorationsCommitted(void);

// Takes every decoration off the screen at once: noren's engine stopped.
void NORDecorationsClear(void);

#endif
