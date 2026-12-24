#pragma once

#import "page.h"

// Posted by a page over the library with the files (NSURL) to import; the library closes its pages and takes them.
extern NSNotificationName const ImportFilesRequested;

// Imports without the system's Files page: what lies in Xenith's own folder, and how to put files there.
@interface ImportPage : RowsPage
// `import` gets the chosen files after the page has closed.
- (instancetype)initWithImport:(void (^)(NSArray<NSURL*>* files))import;
@end
