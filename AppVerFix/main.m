//
//  main.m
//

#import <UIKit/UIKit.h>
#import "WVFRootViewController.h"

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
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
    [self.window makeKeyAndVisible];
    return YES;
}

@end

int main(int argc, char *argv[])
{
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass([AppDelegate class]));
    }
}
