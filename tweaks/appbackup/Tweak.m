// App-Daten sichern/wiederherstellen: three-finger long press (1 s) -> action sheet.
// Own archive format ".esbak" (no zip): "ESBAK1\n", then per file: uint32 BE path length, path (UTF-8, relative to the
// app container), uint64 BE size, raw bytes. Covers Documents/ and Library/Preferences/.
#import "../es.h"

static NSArray *roots(void) { return @[@"Documents", @"Library/Preferences"]; }
static NSData *MAGIC(void) { return [@"ESBAK1\n" dataUsingEncoding:NSASCIIStringEncoding]; }

static UIViewController *topVC(void) {
    UIWindow *w = nil;
    for (UIScene *s in UIApplication.sharedApplication.connectedScenes)
        if ([s isKindOfClass:UIWindowScene.class] && s.activationState == UISceneActivationStateForegroundActive)
            for (UIWindow *x in ((UIWindowScene *)s).windows) if (x.isKeyWindow) w = x;
    UIViewController *v = w.rootViewController;
    while (v.presentedViewController) v = v.presentedViewController;
    return v;
}

static NSURL *makeBackup(NSError **err) {
    NSString *home = NSHomeDirectory(), *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"ES-Backup.esbak"];
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm removeItemAtPath:tmp error:nil];
    [fm createFileAtPath:tmp contents:MAGIC() attributes:nil];
    NSFileHandle *out = [NSFileHandle fileHandleForWritingAtPath:tmp];
    [out seekToEndOfFile];
    for (NSString *root in roots()) {
        for (NSString *rel in [fm enumeratorAtPath:[home stringByAppendingPathComponent:root]]) {
            NSString *path = [root stringByAppendingPathComponent:rel], *full = [home stringByAppendingPathComponent:path];
            NSDictionary *a = [fm attributesOfItemAtPath:full error:nil];
            if (![a.fileType isEqualToString:NSFileTypeRegular]) continue;  // folders are recreated on restore; symlinks skipped
            NSData *p = [path dataUsingEncoding:NSUTF8StringEncoding];
            NSData *body = [NSData dataWithContentsOfFile:full options:NSDataReadingMappedIfSafe error:nil];
            if (!body) continue;
            uint32_t pl = CFSwapInt32HostToBig((uint32_t)p.length);
            uint64_t sz = CFSwapInt64HostToBig((uint64_t)body.length);
            [out writeData:[NSData dataWithBytes:&pl length:4]];
            [out writeData:p];
            [out writeData:[NSData dataWithBytes:&sz length:8]];
            [out writeData:body];
        }
    }
    [out closeFile];
    return [NSURL fileURLWithPath:tmp];
}

// Returns number of restored files, -1 if not a backup of this tweak.
static NSInteger restore(NSURL *u) {
    NSFileHandle *in = [NSFileHandle fileHandleForReadingFromURL:u error:nil];
    if (!in || ![[in readDataOfLength:7] isEqualToData:MAGIC()]) return -1;
    NSString *home = NSHomeDirectory();
    NSFileManager *fm = NSFileManager.defaultManager;
    NSInteger n = 0;
    for (;;) {
        NSData *h = [in readDataOfLength:4];
        if (h.length < 4) break;
        uint32_t pl; memcpy(&pl, h.bytes, 4); pl = CFSwapInt32BigToHost(pl);
        NSData *p = pl < 4096 ? [in readDataOfLength:pl] : nil;
        NSData *sh = p.length == pl ? [in readDataOfLength:8] : nil;
        if (sh.length < 8) break;
        uint64_t sz; memcpy(&sz, sh.bytes, 8); sz = CFSwapInt64BigToHost(sz);
        NSString *path = [[NSString alloc] initWithData:p encoding:NSUTF8StringEncoding];
        BOOL ok = path && ![path containsString:@".."] && ([path hasPrefix:@"Documents/"] || [path hasPrefix:@"Library/Preferences/"]);
        NSString *full = [home stringByAppendingPathComponent:path ?: @"x"];
        if (ok) { [fm createDirectoryAtPath:full.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil]; [fm createFileAtPath:full contents:nil attributes:nil]; }
        NSFileHandle *f = ok ? [NSFileHandle fileHandleForWritingAtPath:full] : nil;
        uint64_t left = sz;
        while (left > 0) {  // 1 MB chunks; unsafe paths are read and dropped
            NSData *c = [in readDataOfLength:(NSUInteger)MIN(left, 1u << 20)];
            if (!c.length) break;
            [f writeData:c];
            left -= c.length;
        }
        [f closeFile];
        if (ok && left == 0) n++;
    }
    [in closeFile];
    return n;
}

@interface ESBackup : NSObject <UIDocumentPickerDelegate>
@end
@implementation ESBackup
- (void)fire:(UILongPressGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateBegan) return;
    UIViewController *top = topVC();
    if (!top) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"App-Daten" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"Daten sichern" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        NSURL *u = makeBackup(nil);
        UIActivityViewController *s = [[UIActivityViewController alloc] initWithActivityItems:@[u] applicationActivities:nil];
        s.popoverPresentationController.sourceView = top.view;
        s.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMidY(top.view.bounds), 1, 1);
        [top presentViewController:s animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Daten wiederherstellen" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"] inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
        p.delegate = self;
        [top presentViewController:p animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"Abbrechen" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = top.view;
    a.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(top.view.bounds), CGRectGetMidY(top.view.bounds), 1, 1);
    [top presentViewController:a animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSInteger n = restore(urls.firstObject);
    UIWindow *w = topVC().view.window;
    es_toast(w, n < 0 ? @"Keine Sicherung dieses Tweaks" : @"Neu starten");
}
@end

__attribute__((constructor)) static void init(void) {
    static ESBackup *t;
    t = [ESBackup new];
    es_each_window(^(UIWindow *w) {
        if (objc_getAssociatedObject(w, (__bridge void *)t)) return;
        UILongPressGestureRecognizer *g = [[UILongPressGestureRecognizer alloc] initWithTarget:t action:@selector(fire:)];
        g.numberOfTouchesRequired = 3;
        g.minimumPressDuration = 1.0;
        g.cancelsTouchesInView = NO;
        [w addGestureRecognizer:g];
        objc_setAssociatedObject(w, (__bridge void *)t, g, OBJC_ASSOCIATION_RETAIN);
    });
}
