#pragma once

#import "importer.h"
#import "page.h"

// What was played: the last seven days, streaks and the year.
@interface StatisticsPage : RowsPage
- (instancetype)init;
@end

// Frame rate, longest frame and heat of a native game's sessions, from its logs.
@interface PerformancePage : RowsPage
- (instancetype)initWithGame:(const xenith::Game&)game;
@end
