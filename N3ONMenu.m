#import <UIKit/UIKit.h>
#import <objc/runtime.h>

@interface N3ONController : NSObject
@property (nonatomic, assign) BOOL blockSentry;
@property (nonatomic, strong) NSMutableArray<NSString *> *netLogs;
+ (instancetype)shared;
- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture;
- (void)presentMenu;
@end

static NSURLSessionDataTask * (*orig_dataTaskWithRequest)(id, SEL, NSURLRequest *, void (^)(NSData *, NSURLResponse *, NSError *));

static NSURLSessionDataTask * hooked_dataTaskWithRequest(id self, SEL _cmd, NSURLRequest *req, void (^completion)(NSData *, NSURLResponse *, NSError *)) {
    N3ONController *ctrl = [N3ONController shared];
    NSString *urlStr = req.URL.absoluteString ?: @"";

    if (ctrl.blockSentry && [urlStr containsString:@"ingest.sentry.io"]) {
        @synchronized (ctrl.netLogs) {
            [ctrl.netLogs insertObject:[NSString stringWithFormat:@"[BLOCKED SENTRY] %@", urlStr] atIndex:0];
            if (ctrl.netLogs.count > 100) [ctrl.netLogs removeLastObject];
        }
        if (completion) {
            NSHTTPURLResponse *resp = [[NSHTTPURLResponse alloc] initWithURL:req.URL
                                                                statusCode:200
                                                               HTTPVersion:@"HTTP/1.1"
                                                              headerFields:@{}];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion([NSData data], resp, nil);
            });
        }
        return nil;
    }

    @synchronized (ctrl.netLogs) {
        NSString *method = req.HTTPMethod ?: @"GET";
        [ctrl.netLogs insertObject:[NSString stringWithFormat:@"[REQ %@] %@", method, urlStr] atIndex:0];
        if (ctrl.netLogs.count > 100) [ctrl.netLogs removeLastObject];
    }

    void (^wrappedCompletion)(NSData *, NSURLResponse *, NSError *) = ^(NSData *data, NSURLResponse *response, NSError *error) {
        NSInteger code = 0;
        if ([response isKindOfClass:[NSHTTPURLResponse class]]) {
            code = [(NSHTTPURLResponse *)response statusCode];
        }

        NSString *bodySnippet = @"";
        if (data.length > 0 && [[urlStr lowercaseString] containsString:@"order"]) {
            NSString *raw = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
            if (raw.length > 0) {
                if (raw.length > 1500) {
                    raw = [[raw substringToIndex:1500] stringByAppendingString:@"..."];
                }
                bodySnippet = [NSString stringWithFormat:@"\nBODY: %@", raw];
            }
        }

        @synchronized (ctrl.netLogs) {
            NSString *errText = error ? [NSString stringWithFormat:@" err=%@", error.localizedDescription] : @"";
            [ctrl.netLogs insertObject:[NSString stringWithFormat:@"[RES %ld]%@ %@%@", (long)code, errText, urlStr, bodySnippet] atIndex:0];
            if (ctrl.netLogs.count > 100) [ctrl.netLogs removeLastObject];
        }
        if (completion) {
            completion(data, response, error);
        }
    };

    return orig_dataTaskWithRequest(self, _cmd, req, wrappedCompletion);
}

@implementation N3ONController

+ (instancetype)shared {
    static N3ONController *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[N3ONController alloc] init];
        instance.blockSentry = YES;
        instance.netLogs = [NSMutableArray array];
    });
    return instance;
}

- (UIWindow *)activeWindow {
    for (UIScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]]) {
            UIWindowScene *ws = (UIWindowScene *)scene;
            for (UIWindow *w in ws.windows) {
                if (w.isKeyWindow) return w;
            }
            if (ws.windows.firstObject) return ws.windows.firstObject;
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [UIApplication sharedApplication].keyWindow ?: [UIApplication sharedApplication].windows.firstObject;
#pragma clang diagnostic pop
}

- (UIViewController *)topViewController {
    UIViewController *vc = [self activeWindow].rootViewController;
    while (vc.presentedViewController) {
        vc = vc.presentedViewController;
    }
    if ([vc isKindOfClass:[UINavigationController class]]) {
        vc = [(UINavigationController *)vc topViewController] ?: vc;
    } else if ([vc isKindOfClass:[UITabBarController class]]) {
        vc = [(UITabBarController *)vc selectedViewController] ?: vc;
    }
    return vc;
}

- (void)attachGestureToActiveWindow {
    UIWindow *win = [self activeWindow];
    if (!win) return;
    for (UIGestureRecognizer *gr in win.gestureRecognizers) {
        if ([gr.name isEqualToString:@"N3ONThreeFinger3Sec"]) return;
    }
    UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(handleThreeFingerLongPress:)];
    lp.name = @"N3ONThreeFinger3Sec";
    lp.numberOfTouchesRequired = 2;
    lp.minimumPressDuration = 3.0;
    lp.cancelsTouchesInView = NO;
    [win addGestureRecognizer:lp];
}

- (void)handleThreeFingerLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [self presentMenu];
    }
}

- (void)showAlertTitle:(NSString *)title message:(NSString *)message {
    UIViewController *top = [self topViewController];
    if (!top) return;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"Đóng" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:alert animated:YES completion:nil];
}

- (void)presentMenu {
    UIViewController *top = [self topViewController];
    if (!top) return;

    NSString *sentryLabel = self.blockSentry ? @"Chặn Sentry: ĐANG BẬT (Bấm để tắt)" : @"Chặn Sentry: ĐANG TẮT (Bấm để bật)";
    NSString *logCountLabel = [NSString stringWithFormat:@"Xem Network Log (%lu)", (unsigned long)self.netLogs.count];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"N3ON Dylib Menu"
                                                                  message:@"Giữ 3 ngón tay 3 giây để mở"
                                                           preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:sentryLabel style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        self.blockSentry = !self.blockSentry;
        [self showAlertTitle:@"Sentry" message:(self.blockSentry ? @"Đã bật chặn ingest.sentry.io" : @"Đã tắt chặn ingest.sentry.io")];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:logCountLabel style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *joined = self.netLogs.count > 0 ? [[self.netLogs subarrayWithRange:NSMakeRange(0, MIN((NSUInteger)25, self.netLogs.count))] componentsJoinedByString:@"\n"] : @"Chưa có log mạng.";
        [self showAlertTitle:@"Network Log (25 gần nhất)" message:joined];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Copy toàn bộ Network Log" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSString *allText = [self.netLogs componentsJoinedByString:@"\n----------------\n"];
        [UIPasteboard generalPasteboard].string = allText ?: @"";
        [self showAlertTitle:@"Clipboard" message:[NSString stringWithFormat:@"Đã copy %lu dòng log.", (unsigned long)self.netLogs.count]];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Xóa Network Log" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *action) {
        @synchronized (self.netLogs) {
            [self.netLogs removeAllObjects];
        }
        [self showAlertTitle:@"Log" message:@"Đã xóa log trong phiên hiện tại."];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Thông tin App & Bundle" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *action) {
        NSDictionary *info = [NSBundle mainBundle].infoDictionary;
        NSString *bid = [NSBundle mainBundle].bundleIdentifier ?: @"?";
        NSString *ver = info[@"CFBundleShortVersionString"] ?: @"?";
        NSString *bld = info[@"CFBundleVersion"] ?: @"?";
        NSString *msg = [NSString stringWithFormat:@"Bundle ID: %@\nVersion: %@ (%@)", bid, ver, bld];
        [self showAlertTitle:@"App Info" message:msg];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"Hủy" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = top.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMidY(top.view.bounds), 1, 1);
    }

    [top presentViewController:sheet animated:YES completion:nil];
}

@end

__attribute__((constructor))
static void N3ONInit(void) {
    Class cls = [NSURLSession class];
    SEL sel = @selector(dataTaskWithRequest:completionHandler:);
    Method m = class_getInstanceMethod(cls, sel);
    if (m) {
        orig_dataTaskWithRequest = (typeof(orig_dataTaskWithRequest))method_getImplementation(m);
        method_setImplementation(m, (IMP)hooked_dataTaskWithRequest);
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [[N3ONController shared] attachGestureToActiveWindow];
    });
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                     object:nil
                                                      queue:[NSOperationQueue mainQueue]
                                                 usingBlock:^(__unused NSNotification *note) {
        [[N3ONController shared] attachGestureToActiveWindow];
    }];
}
