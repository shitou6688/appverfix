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
    Class themeCls = NSClassFromString(@"CUIImage");
    (void)themeCls;
    if (!catalogCls) return nil;

    @try {
        id catalog = ((id (*)(id, SEL, id))objc_msgSend)(
            [catalogCls alloc],
            NSSelectorFromString(@"initWithURL:error:"),
            [NSURL fileURLWithPath:carPath]);

        if (!catalog) return nil;

        // 常见图标名（不同 App 用的不一样）
        NSArray *names = @[
            @"AppIcon", @"AppIcon60x60", @"AppIcon76x76",
            @"AppIconMarketing", @"AppIcon-iOS", @"Icon",
        ];

        for (NSString *n in names) {
            // imageWithName:scaleFactor:deviceIdiom:
            SEL sel = NSSelectorFromString(@"imageWithName:scaleFactor:deviceIdiom:");
            if (![catalog respondsToSelector:sel]) continue;

            id img = ((id (*)(id, SEL, id, double, id))objc_msgSend)(
                catalog, sel, n, 3.0, @"phone");
            if (img) {
                // CUICatalog 返回的是 CUIImage，需要转 CGImage
                SEL cgSel = NSSelectorFromString(@"CGImage");
                if ([img respondsToSelector:cgSel]) {
                    CGImageRef cg = ((CGImageRef (*)(id, SEL))objc_msgSend)(img, cgSel);
                    if (cg) {
                        UIImage *out = [UIImage imageWithCGImage:cg
                                                          scale:3.0
                                                    orientation:UIImageOrientationUp];
                        if (out) return out;
                    }
                }
            }
        }
    } @catch (NSException *e) {
        NSLog(@"[WVF] Assets.car 提取异常: %@", e.reason);
    }
    return nil;
}

#pragma mark - 入口

+ (UIImage *)iconForAppPath:(NSString *)appPath
{
    if (!appPath.length) return nil;

    // 缓存：同名 App 只查一次
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });

    NSString *key = [appPath lastPathComponent];
    UIImage *hit = cache[key];
    if (hit) return hit;

    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                          [appPath stringByAppendingPathComponent:@"Info.plist"]];
    if (![info isKindOfClass:[NSDictionary class]]) info = @{};

    UIImage *img = nil;

    // ① plist 里声明的名字
    NSString *name = [self declaredIconName:info];
    if (name.length) {
        img = [self imageFromName:name inDir:appPath];
    }

    // ② 目录里最大的 AppIcon*.png
    if (!img) {
        img = [self largestPNGInDir:appPath];
    }

    // ③ Assets.car
    if (!img) {
        img = [self imageFromAssetsCar:appPath];
    }

    // ④ 统一缩放到 60x60，圆角交给 cell 处理
    if (img) {
        img = [self normalize:img to:CGSizeMake(60, 60)];
        cache[key] = img;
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
