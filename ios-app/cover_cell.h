// A game's cover in the library, with its ribbon, star and status. In library.mm.
#pragma once

#import <UIKit/UIKit.h>

#include "importer.h"

@interface CoverCell : UICollectionViewCell
- (void)showGame:(const xenith::Game&)game;
@property(nonatomic) BOOL grid;  // covers of one size, as they stand in rows
@property(nonatomic) BOOL soon;  // the cover is read away from the main thread and appears when it is there
@property(nonatomic, readonly) NSInteger fault;  // for a test: 0 its own game's cover, 1 none yet, 2 another game's
- (void)setFocus:(CGFloat)focus;  // 1 for the selected cover, 0 for the others
@end
