// fps: small overlay with frames per second and the app's memory use (handy for emulators and "Mehr Speicher").
#import <mach/mach.h>
#import "../es.h"

@interface ESFps : NSObject
@property UILabel *label;
@property NSInteger frames;
@property CFTimeInterval start;
@end

@implementation ESFps
- (void)tick:(CADisplayLink *)link {
    if (!self.start) self.start = link.timestamp;
    self.frames++;
    CFTimeInterval dt = link.timestamp - self.start;
    if (dt < 1) return;
    task_vm_info_data_t vm;
    mach_msg_type_number_t n = TASK_VM_INFO_COUNT;
    double mb = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &n) == KERN_SUCCESS ? vm.phys_footprint / 1048576.0 : 0;
    self.label.text = [NSString stringWithFormat:@" %.0f FPS · %.0f MB ", self.frames / dt, mb];
    [self.label sizeToFit];
    UIView *w = self.label.superview;
    [w bringSubviewToFront:self.label];
    self.label.frame = CGRectMake(w.bounds.size.width - self.label.frame.size.width - 8, w.safeAreaInsets.top + 4, self.label.frame.size.width, 20);
    self.frames = 0;
    self.start = link.timestamp;
}
@end

static ESFps *fps;

__attribute__((constructor)) static void init(void) {
    es_each_window(^(UIWindow *w) {
        if (fps || w.windowLevel != UIWindowLevelNormal) return;
        fps = [ESFps new];
        fps.label = [UILabel new];
        fps.label.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightBold];
        fps.label.textColor = UIColor.greenColor;
        fps.label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
        fps.label.layer.cornerRadius = 6;
        fps.label.clipsToBounds = YES;
        fps.label.userInteractionEnabled = NO;
        [w addSubview:fps.label];
        [[CADisplayLink displayLinkWithTarget:fps selector:@selector(tick:)] addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    });
}
