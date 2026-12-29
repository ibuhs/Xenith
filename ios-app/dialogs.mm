#import "dialogs.h"
#import "edition.h"

#import <objc/runtime.h>

namespace {

// The question on screen, so that a controller can answer it too.
struct Question {
  __weak UIAlertController* alert;
  void (^confirm)(void);
  bool destructive;
};
Question g_question;

}  // namespace

NSString* Str(const std::string& text) { return [NSString stringWithUTF8String:text.c_str()] ?: @""; }

NSString* ByteText(uint64_t bytes) {
  return [NSByteCountFormatter stringFromByteCount:int64_t(bytes) countStyle:NSByteCountFormatterCountStyleFile];
}

UIViewController* TopPage(UIViewController* from) {
  while (from.presentedViewController && !from.presentedViewController.beingDismissed) {
    from = from.presentedViewController;
  }
  return from;
}

void Ask(UIViewController* from, NSString* title, NSString* message, NSString* yes, NSString* no, bool destructive,
         void (^confirm)(void)) {
  UIAlertController* alert = [UIAlertController alertControllerWithTitle:title message:message
                                                          preferredStyle:UIAlertControllerStyleAlert];
  alert.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  if (no) {
    [alert addAction:[UIAlertAction actionWithTitle:no style:UIAlertActionStyleCancel handler:nil]];
  }
  UIAlertAction* action = [UIAlertAction actionWithTitle:yes
                                                   style:destructive ? UIAlertActionStyleDestructive : UIAlertActionStyleDefault
                                                 handler:^(UIAlertAction*) {
                                                   if (confirm) {
                                                     confirm();
                                                   }
                                                 }];
  [alert addAction:action];
  if (!destructive) {
    alert.preferredAction = action;
  }
  g_question = {alert, confirm, destructive};
  [TopPage(from) presentViewController:alert animated:YES completion:nil];
}

void ShowText(UIViewController* from, NSString* title, NSString* message) {
  Ask(from, title, message, @"OK", nil, false, nil);
}

void AnswerWithController(UIAlertController* alert, PadButton button) {
  const Question question = g_question;
  if (alert != question.alert || alert.beingPresented || alert.beingDismissed) {
    return;
  }
  const bool yes = button == (question.destructive ? PadX : PadA);
  if (yes || button == PadB) {
    [alert dismissViewControllerAnimated:YES completion:^{
      if (yes && question.confirm) {
        question.confirm();
      }
    }];
  }
}

NSString* WithControllerHint(NSString* message, NSString* yes, NSString* no) {
  return ControllerInput.connected
      ? [message stringByAppendingFormat:@"\n\nOn the controller, X: %@. B: %@.", yes, no]
      : message;
}

@interface FilePicker : NSObject <UIDocumentPickerDelegate, UIAdaptivePresentationControllerDelegate>
@property(nonatomic, copy) void (^picked)(NSArray<NSURL*>* urls);
@property(nonatomic, copy) void (^ended)(void);  // after a choice or a cancel
@property(nonatomic, copy) void (^cancelled)(void);
@end

@implementation FilePicker
- (void)documentPicker:(UIDocumentPickerViewController*)picker didPickDocumentsAtURLs:(NSArray<NSURL*>*)urls {
  self.cancelled = nil;
  if (self.picked && urls.count) {
    self.picked(urls);
  }
  if (self.ended) {
    self.ended();
  }
}
- (void)closedWithoutChoice {
  void (^cancelled)(void) = self.cancelled;
  self.cancelled = nil;  // once: both of the calls below may come
  if (cancelled) {
    // When the page is gone, so that something can come up in its place.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC * 7 / 10), dispatch_get_main_queue(), cancelled);
  }
}
- (void)presentationControllerDidDismiss:(UIPresentationController*)controller {
  [self closedWithoutChoice];  // pulled down, which a page that stayed blank does not report itself
}
- (void)documentPickerWasCancelled:(UIDocumentPickerViewController*)picker {
  [self closedWithoutChoice];
  if (self.ended) {
    self.ended();
  }
}
@end

static void Present(UIViewController* from, UIDocumentPickerViewController* picker, void (^picked)(NSArray<NSURL*>*),
                    void (^ended)(void) = nil, void (^cancelled)(void) = nil) {
  FilePicker* answer = [FilePicker new];
  answer.picked = picked;
  answer.ended = ended;
  answer.cancelled = cancelled;
  picker.delegate = answer;
  static const char key = 0;  // the picker does not keep its delegate
  objc_setAssociatedObject(picker, &key, answer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  picker.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
  if (cancelled) {
    picker.presentationController.delegate = answer;
  }
  [TopPage(from) presentViewController:picker animated:YES completion:nil];
}

void PickFiles(UIViewController* from, NSArray<UTType*>* types, bool several, void (^picked)(NSArray<NSURL*>*),
               void (^cancelled)(void)) {
  UIDocumentPickerViewController* picker =
      [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:types asCopy:NO];
  picker.allowsMultipleSelection = several;
  Present(from, picker, picked, nil, cancelled);
}

bool IsPickedCopy(NSURL* file) {
  NSString* const temporary = [NSURL fileURLWithPath:NSTemporaryDirectory()].URLByResolvingSymlinksInPath.path;
  return file.fileURL && [file.URLByResolvingSymlinksInPath.path hasPrefix:[temporary stringByAppendingString:@"/"]];
}

#if !XENITH_NATIVE
// Signed again by a sideloading tool, an app may not get the right to files elsewhere on the phone: the Files page then stays
// open and its Open button does nothing. A copy that iOS makes needs no such right, which is how other sideloaded apps do it.
// This holds for every page of files in the app, the emulators' own included. Folders are always opened where they are.
static __attribute__((constructor)) void PickCopies() {
  using Make = id (*)(id, SEL, NSArray<UTType*>*, BOOL);
  const SEL making = @selector(initForOpeningContentTypes:asCopy:);
  Method method = class_getInstanceMethod(UIDocumentPickerViewController.class, making);
  const Make make = reinterpret_cast<Make>(method_getImplementation(method));
  static id (^const pick)(id, NSArray<UTType*>*) = ^id(id page, NSArray<UTType*>* types) {
    NSArray<UTType*>* const files = [types filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(UTType* type, NSDictionary*) {
      return ![type conformsToType:UTTypeFolder] && ![type isEqual:UTTypeDirectory];
    }]];
    return files.count ? make(page, making, files, YES) : make(page, making, types, NO);
  };
  method_setImplementation(method, imp_implementationWithBlock(^id(id page, NSArray<UTType*>* types, BOOL) { return pick(page, types); }));
  method_setImplementation(class_getInstanceMethod(UIDocumentPickerViewController.class, @selector(initForOpeningContentTypes:)),
                           imp_implementationWithBlock(^id(id page, NSArray<UTType*>* types) { return pick(page, types); }));
}
#endif

void SaveFile(UIViewController* from, NSURL* file) {
  Present(from, [[UIDocumentPickerViewController alloc] initForExportingURLs:@[ file ] asCopy:YES], nil);
}

void ExportFiles(UIViewController* from, NSArray<NSURL*>* files, void (^ended)(void)) {
  Present(from, [[UIDocumentPickerViewController alloc] initForExportingURLs:files asCopy:YES], nil, ended);
}

void ShareFiles(UIViewController* from, NSArray<NSURL*>* files) {
  UIViewController* page = TopPage(from);
  UIActivityViewController* sheet = [[UIActivityViewController alloc] initWithActivityItems:files applicationActivities:nil];
  sheet.popoverPresentationController.sourceView = page.view;
  sheet.popoverPresentationController.sourceRect =
      CGRectMake(CGRectGetMidX(page.view.bounds), CGRectGetMidY(page.view.bounds), 1, 1);
  [page presentViewController:sheet animated:YES completion:nil];
}
