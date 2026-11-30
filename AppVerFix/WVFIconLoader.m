//
//  WVFIconLoader.m
//
//  图标提取策略（从易到难）：
//    ① Info.plist 里 CFBundleIcons / CFBundleIconFiles 指向的 png
//    ② 目录里所有 AppIcon*.png，按尺寸取最大
//    ③ iTunesArtwork / iTunesArtwork@2x
//    ④ Assets.car 通过 BOMStorage + CUICatalog 私有 API 提取（最难，放最后）
//

#import "WVFIconLoader.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

@implementation WVFIconLoader

#pragma mark - ① plist 声明的图标

+ (NSString *)declaredIconName:(NSDictionary *)info
{
    // CFBundleIcons -> CFBundlePrimaryIcon -> CFBundleIconFiles
    id icons = info[@"CFBundleIcons"];
    if ([icons isKindOfClass:[NSDictionary class]]) {
        id prim = icons[@"CFBundlePrimaryIcon"];
        if ([prim isKindOfClass:[NSDictionary class]]) {
            id files = prim[@"CFBundleIconFiles"];
            if ([files isKindOfClass:[NSArray class]] && [files count]) {
                return [files lastObject];     // 最后一个通常最大
            }
        }
    }

    // 旧格式 CFBundleIconFiles
    id old = info[@"CFBundleIconFiles"];
    if ([old isKindOfClass:[NSArray class]] && [old count]) {
        return [old lastObject];
    }

    // 单个 CFBundleIconFile
    id single = info[@"CFBundleIconFile"];
    if ([single isKindOfClass:[NSString class]]) return single;

    return nil;
}

+ (UIImage *)imageFromName:(NSString *)name inDir:(NSString *)dir
{
    if (!name.length) return nil;
    NSFileManager *fm = [NSFileManager defaultManager];

    // 可能带或不带 .png
    NSMutableArray *cands = [NSMutableArray array];
    [cands addObject:name];
    if (![name hasSuffix:@".png"]) {
        [cands addObject:[name stringByAppendingString:@".png"]];
        [cands addObject:[name stringByAppendingString:@"@2x.png"]];
        [cands addObject:[name stringByAppendingString:@"@3x.png"]];
    }

    for (NSString *c in cands) {
        NSString *p = [dir stringByAppendingPathComponent:c];
        if (![fm fileExistsAtPath:p]) continue;

        // 先用 UIImage，失败再手工解码（有些 png 带 CgBI 头，UIImage 能处理）
        UIImage *img = [UIImage imageWithContentsOfFile:p];
        if (img) return img;

        NSData *d = [NSData dataWithContentsOfFile:p];
        if (d) {
            img = [UIImage imageWithData:d];
            if (img) return img;
        }
    }
    return nil;
}

#pragma mark - ② 目录里找 AppIcon*

+ (UIImage *)largestPNGInDir:(NSString *)dir
{
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray *files = [fm contentsOfDirectoryAtPath:dir error:NULL];
    if (!files) return nil;

    NSString *best = nil;
    unsigned long long bestSize = 0;

    for (NSString *f in files) {
        NSString *lower = f.lowercaseString;

        // 只看图标相关的 png
        BOOL looksLikeIcon = ([lower containsString:@"appicon"] ||
                              [lower containsString:@"icon"] ||
                              [lower containsString:@"itunesartwork"]);
        if (!looksLikeIcon) continue;
        if (![lower hasSuffix:@".png"] && ![lower hasSuffix:@".jpg"]) continue;

        NSString *p = [dir stringByAppendingPathComponent:f];
        NSDictionary *attr = [fm attributesOfItemAtPath:p error:NULL];
        unsigned long long sz = [attr[NSFileSize] unsignedLongLongValue];

        if (sz > bestSize) {
            bestSize = sz;
            best = p;
        }
    }

    if (!best) return nil;
    UIImage *img = [UIImage imageWithContentsOfFile:best];
    if (!img) {
        NSData *d = [NSData dataWithContentsOfFile:best];
        if (d) img = [UIImage imageWithData:d];
    }
    return img;
}

#pragma mark - ③ Assets.car（私有 API）

+ (UIImage *)imageFromAssetsCar:(NSString *)dir
{
    NSString *carPath = [dir stringByAppendingPathComponent:@"Assets.car"];
    if (![[NSFileManager defaultManager] fileExistsAtPath:carPath]) return nil;

    // 加载 CoreUI（CUICatalog 在里面）
    NSArray *fw = @[
        @"/System/Library/PrivateFrameworks/CoreUI.framework/CoreUI",
        @"/System/Library/PrivateFrameworks/AssetCatalogFoundation.framework/AssetCatalogFoundation",
    ];
    for (NSString *p in fw) dlopen(p.fileSystemRepresentation, RTLD_LAZY);

    Class catalogCls = NSClassFromString(@"CUICatalog");
    if (!catalogCls) return nil;

    // 安全调用：用 NSInvocation 而不是强转的 objc_msgSend。
    // 强转签名一旦不匹配（参数个数/类型），会直接 SIGSEGV，@try 拦不住。
    id catalog = nil;
    @try {
        SEL initSel = NSSelectorFromString(@"initWithURL:error:");
        if ([catalogCls instancesRespondToSelector:initSel]) {
            NSMethodSignature *sig = [catalogCls instanceMethodSignatureForSelector:initSel];
            if (sig && sig.numberOfArguments == 4) {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                id obj = [catalogCls alloc];
                NSURL *url = [NSURL fileURLWithPath:carPath];
                id errOut = nil;
                [inv setTarget:obj];
                [inv setSelector:initSel];
                [inv setArgument:&url atIndex:2];
                [inv setArgument:&errOut atIndex:3];
                [inv invoke];
                [inv getReturnValue:&catalog];
                if (catalog == obj) {
                    // 正常返回 self
                } else if (catalog) {
                    // 有的实现返回新对象
                } else {
                    catalog = nil;
                }
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[WVF] CUICatalog init 异常: %@", e.reason);
        catalog = nil;
    }
    if (!catalog) return nil;

    NSArray *names = @[
        @"AppIcon", @"AppIcon60x60", @"AppIcon76x76",
        @"AppIconMarketing", @"AppIcon-iOS", @"Icon",
    ];

    SEL imgSel = NSSelectorFromString(@"imageWithName:scaleFactor:deviceIdiom:");
    if (![catalog respondsToSelector:imgSel]) return nil;

    NSMethodSignature *imgSig = [catalog methodSignatureForSelector:imgSel];
    if (!imgSig || imgSig.numberOfArguments != 5) return nil;

    for (NSString *n in names) {
        UIImage *out = nil;
        @try {
            NSInvocation *inv = [NSInvocation invocationWithMethodSignature:imgSig];
            NSString *name = n;
            double scale = 3.0;
            NSString *idiom = @"phone";
            id ret = nil;

            [inv setTarget:catalog];
            [inv setSelector:imgSel];
            [inv setArgument:&name atIndex:2];
            [inv setArgument:&scale atIndex:3];
            [inv setArgument:&idiom atIndex:4];
            [inv invoke];
            [inv getReturnValue:&ret];

            if (!ret) continue;

            // ret 可能是 CUIImage，也可能直接是 UIImage
            if ([ret isKindOfClass:[UIImage class]]) {
                out = (UIImage *)ret;
            } else {
                SEL cgSel = NSSelectorFromString(@"CGImage");
                if ([ret respondsToSelector:cgSel]) {
                    NSMethodSignature *cgSig = [ret methodSignatureForSelector:cgSel];
                    if (cgSig && cgSig.numberOfArguments == 2) {
                        NSInvocation *cgInv = [NSInvocation invocationWithMethodSignature:cgSig];
                        CGImageRef cg = NULL;
                        [cgInv setTarget:ret];
                        [cgInv setSelector:cgSel];
                        [cgInv invoke];
                        [cgInv getReturnValue:&cg];
                        if (cg) {
                            out = [UIImage imageWithCGImage:cg
                                                      scale:3.0
                                                orientation:UIImageOrientationUp];
                        }
                    }
                }
            }
        } @catch (NSException *e) {
            NSLog(@"[WVF] 提取图标 %@ 异常: %@", n, e.reason);
            out = nil;
        }
        if (out) return out;
    }
    return nil;
}

#pragma mark - 入口

/// 快速版：只读 Info.plist 声明 + 目录 png，不碰 Assets.car
/// 可在任意线程安全调用
+ (UIImage *)quickIconForAppPath:(NSString *)appPath
{
    @try {
        if (!appPath.length) return nil;

        NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                              [appPath stringByAppendingPathComponent:@"Info.plist"]];
        if (![info isKindOfClass:[NSDictionary class]]) info = @{};

        UIImage *img = nil;

        NSString *name = [self declaredIconName:info];
        if (name.length) {
            img = [self imageFromName:name inDir:appPath];
        }
        if (!img) {
            img = [self largestPNGInDir:appPath];
        }
        if (!img) return nil;

        return [self normalize:img to:CGSizeMake(60, 60)];
    } @catch (NSException *e) {
        NSLog(@"[WVF] quickIcon 异常: %@", e.reason);
        return nil;
    }
}

+ (UIImage *)iconForAppPath:(NSString *)appPath
{
    @try {
        return [self safeIconForAppPath:appPath];
    } @catch (NSException *e) {
        NSLog(@"[WVF] iconForAppPath 异常（已忽略）: %@ (%@)", appPath.lastPathComponent, e.reason);
        return nil;
    }
}

+ (UIImage *)safeIconForAppPath:(NSString *)appPath
{
    if (!appPath.length) return nil;

    // 缓存：同名 App 只查一次（包括"确认没有图标"的结果，避免反复重试）
    static NSMutableDictionary *cache;
    static NSMutableSet *noIcon;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        cache = [NSMutableDictionary dictionary];
        noIcon = [NSMutableSet set];
    });

    NSString *key = [appPath lastPathComponent];
    UIImage *hit = cache[key];
    if (hit) return hit;
    if ([noIcon containsObject:key]) return nil;

    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                          [appPath stringByAppendingPathComponent:@"Info.plist"]];
    if (![info isKindOfClass:[NSDictionary class]]) info = @{};

    UIImage *img = nil;

    // ① plist 里声明的名字
    @try {
        NSString *name = [self declaredIconName:info];
        if (name.length) {
            img = [self imageFromName:name inDir:appPath];
        }
    } @catch (NSException *e) {
        NSLog(@"[WVF] 图标①异常: %@", e.reason);
    }

    // ② 目录里最大的 AppIcon*.png
    if (!img) {
        @try {
            img = [self largestPNGInDir:appPath];
        } @catch (NSException *e) {
            NSLog(@"[WVF] 图标②异常: %@", e.reason);
        }
    }

    // ③ Assets.car —— 当前版本默认关闭。
    // 原因：CUICatalog 是私有 API，不同 iOS 版本签名不同，
    // 参数不匹配会直接 SIGSEGV（@try 拦不住），导致 App 启动闪退。
    // 若将来要启用，必须先确认目标系统版本的方法签名。
    // if (!img && [NSThread isMainThread]) { img = [self imageFromAssetsCar:appPath]; }

    if (img) {
        img = [self normalize:img to:CGSizeMake(60, 60)];
        if (img) cache[key] = img;
    } else {
        [noIcon addObject:key];
    }
    return img;
}

+ (UIImage *)normalize:(UIImage *)img to:(CGSize)size
{
    if (!img) return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    // 圆角
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, size.width, size.height)
                                                   cornerRadius:size.width * 0.22];
    [path addClip];
    [img drawInRect:CGRectMake(0, 0, size.width, size.height)];
    UIImage *out = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return out;
}

@end
