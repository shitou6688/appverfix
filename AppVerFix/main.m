//
//  main.m
//

#import <UIKit/UIKit.h>
#import "WVFRootViewController.h"
#import "WVFLicense.h"
#import "WVFGateViewController.h"

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) UIViewController *gateVC;
@end

@implementation AppDelegate

- (BOOL)application:(UIApplication *)application
didFinishLaunchingWithOptions:(NSDictionary *)launchOptions {

    self.window = [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];

    WVFRootViewController *root = [[WVFRootViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];

    // 关键：不要设 translucent = NO。设成 NO 后导航栏会把内容整体下推，
    // 而窗口顶部没有颜色填充，就露出黑块。
    nav.navigationBar.translucent = YES;
    nav.navigationBar.barTintColor = [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0];
    nav.navigationBar.backgroundColor = [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0];
    nav.navigationBar.tintColor = [UIColor colorWithRed:0.20 green:0.55 blue:0.90 alpha:1.0];

    if (@available(iOS 13.0, *)) {
        UINavigationBarAppearance *ap = [[UINavigationBarAppearance alloc] init];
        [ap configureWithOpaqueBackground];
        ap.backgroundColor = [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0];
        ap.titleTextAttributes = @{
            NSForegroundColorAttributeName: [UIColor colorWithRed:0.13 green:0.16 blue:0.20 alpha:1.0],
            NSFontAttributeName: [UIFont boldSystemFontOfSize:17]
        };
        nav.navigationBar.standardAppearance = ap;
        nav.navigationBar.scrollEdgeAppearance = ap;
        nav.navigationBar.compactAppearance = ap;
    }

    // 窗口背景也设成同色，彻底避免黑边
    self.window.backgroundColor = [UIColor colorWithRed:0.96 green:0.97 blue:0.98 alpha:1.0];

    self.window.rootViewController = nav;

    // 关键：窗口创建前就发一个极轻量请求。
    // 系统「允许无线数据」弹窗只在 App 首次发起真实网络请求时出现，
    // 提前触发可以让它在打开 App 的瞬间弹出，而不是等到点激活卡密。
    [[WVFLicense shared] warmUpNetwork];

    [self.window makeKeyAndVisible];

    // 卡密校验：未激活则弹出激活窗
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        [self checkLicense];
    });
    return YES;
}

- (void)checkLicense
{
    WVFLicense *lic = [WVFLicense shared];

    if (![lic activated]) {
        [self showGate:@"请输入卡密激活后使用"];
        return;
    }

    // 已激活：后台静默校验一次
    __weak typeof(self) weakSelf = self;
    [lic refreshWithCompletion:^(BOOL ok, NSString *msg) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) {
                [weakSelf showGate:msg ?: @"授权校验失败"];
            }
        });
    }];
}

- (void)showGate:(NSString *)message
{
    if (self.gateVC) return;

    UIViewController *top = self.window.rootViewController;
    if (!top) return;

    WVFGateViewController *vc = [[WVFGateViewController alloc] init];
    vc.initialMessage = message;

    __weak typeof(self) weakSelf = self;
    vc.onFinish = ^{
        // 激活成功：关闭弹窗，进入主界面
        dispatch_async(dispatch_get_main_queue(), ^{
            UIViewController *g = weakSelf.gateVC;
            if (!g) return;
            weakSelf.gateVC = nil;
            [g dismissViewControllerAnimated:YES completion:nil];
            NSLog(@"[AppVerFix] 激活完成，已关闭弹窗");
        });
    };

    vc.modalPresentationStyle = UIModalPresentationOverFullScreen;
    vc.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    self.gateVC = vc;

    @try {
        [top presentViewController:vc animated:YES completion:nil];
    } @catch (NSException *e) {
        NSLog(@"[AppVerFix] presentGate 异常: %@", e.reason);
        self.gateVC = nil;
    }
}

@end

int main(int argc, char *argv[])
{
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
