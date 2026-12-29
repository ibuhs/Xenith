#pragma once

#import "importer.h"
#import "page.h"

// Fills in a report for Xenith's issues on GitHub, shows all of it, and opens it there. The player sends it, with an
// account of their own: nothing leaves the phone before that.
@interface ReportPage : RowsPage
- (instancetype)initWithGame:(const xenith::Game*)game;  // null: something played lately, or Xenith itself
@end
