//
//  WVFAppScanner.m
//  枚举设备 App + 探测版本字段
//
//  扫描思路：
//    1. 遍历 /var/containers/Bundle/Application/<UUID>/Xxx.app（用户安装的）
//    2. 遍历 /Applications/（系统 App 和越狱装的）
//    3. 读每个 .app/Info.plist 取 bundleID / 显示名 / 版本
//    4. 从 Assets.car 或图标文件取图标
//

#import "WVFAppScanner.h"
#import "WVFIconLoader.h"
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>

@implementation WVFAppInfo
@end

@implementation WVFAppScanner

+ (NSArray<NSString *> *)searchRoots
{
    return @[
        @"/var/containers/Bundle/Application",
        @"/Applications",
        @"/var/jb/Applications",
    ];
}

+ (NSArray<WVFAppInfo *> *)scanAllApps
{
    NSMutableArray<WVFAppInfo *> *result = [NSMutableArray array];
    NSFileManager *fm = [NSFileManager defaultManager];
    NSBundle *selfBundle = [NSBundle mainBundle];
    NSString *selfID = [selfBundle bundleIdentifier];

    for (NSString *root in [self searchRoots]) {
        NSArray *subs = [fm contentsOfDirectoryAtPath:root error:NULL];
        for (NSString *sub in subs) {
            NSString *dir = [root stringByAppendingPathComponent:sub];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:dir isDirectory:&isDir] || !isDir) continue;

            NSArray *appDirs = nil;
            if ([sub hasSuffix:@".app"]) {
                appDirs = @[dir];                     // /Applications/Xxx.app
            } else {
                // /var/containers/Bundle/Application/<UUID>/Xxx.app
                NSMutableArray *tmp = [NSMutableArray array];
                for (NSString *inner in [fm contentsOfDirectoryAtPath:dir error:NULL]) {
                    if ([inner hasSuffix:@".app"]) {
                        [tmp addObject:[dir stringByAppendingPathComponent:inner]];
                    }
                }
                appDirs = tmp;
            }

            for (NSString *appPath in appDirs) {
                NSString *plist = [appPath stringByAppendingPathComponent:@"Info.plist"];
                if (![fm fileExistsAtPath:plist]) continue;

                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plist];
                if (![info isKindOfClass:[NSDictionary class]]) continue;

                NSString *bid = info[@"CFBundleIdentifier"];
                if (!bid.length) continue;
                if ([bid isEqualToString:selfID]) continue;   // 排除自己

                WVFAppInfo *a = [WVFAppInfo new];
                a.bundleID    = bid;
                a.bundlePath  = appPath;
                a.executable  = info[@"CFBundleExecutable"] ?: @"";

                NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"];
                a.displayName = name.length ? name : bid;

                a.shortVersion  = [info[@"CFBundleShortVersionString"] description] ?: @"";
                a.bundleVersion = [info[@"CFBundleVersion"] description] ?: @"";
                a.isSystemApp   = [appPath hasPrefix:@"/Applications"] ||
                                   [appPath hasPrefix:@"/var/jb/Applications"];

                [result addObject:a];
            }
        }
    }

    // 这里只加载「目录里能直接找到的 png」图标（可在后台线程安全执行）。
    // Assets.car 那一步依赖 CUICatalog 私有 API，必须在主线程，交给界面层按需加载。
    for (WVFAppInfo *a in result) {
        @autoreleasepool {
            a.icon = [WVFIconLoader quickIconForAppPath:a.bundlePath];
        }
    }

    // 按名字排序，系统 App 靠后
    [result sortUsingComparator:^NSComparisonResult(WVFAppInfo *a, WVFAppInfo *b) {
        if (a.isSystemApp != b.isSystemApp) return a.isSystemApp ? NSOrderedDescending : NSOrderedAscending;
        return [a.displayName localizedCaseInsensitiveCompare:b.displayName];
    }];

    return result;
}

+ (NSMutableDictionary *)infoDictAtPath:(NSString *)appPath
{
    NSString *plist = [appPath stringByAppendingPathComponent:@"Info.plist"];
    NSData *data = [NSData dataWithContentsOfFile:plist];
    if (!data) return nil;

    id obj = [NSPropertyListSerialization propertyListWithData:data
                                                      options:NSPropertyListMutableContainersAndLeaves
                                                       format:NULL
                                                        error:NULL];
    return [obj isKindOfClass:[NSMutableDictionary class]] ? obj : nil;
}

+ (NSDictionary<NSString *, id> *)versionKeysAtPath:(NSString *)appPath
{
    NSDictionary *dict = [self infoDictAtPath:appPath];
    if (!dict) return @{};

    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSString *k in dict) {
        if (![k isKindOfClass:[NSString class]]) continue;
        if (![k.lowercaseString containsString:@"version"]) continue;

        id v = dict[k];
        if ([v isKindOfClass:[NSString class]] || [v isKindOfClass:[NSNumber class]]) {
            out[k] = v;
        }
    }
    return out;
}

+ (NSArray<NSString *> *)versionStringsInBinary:(NSString *)appPath
{
    NSDictionary *info = [self infoDictAtPath:appPath];
    NSString *exe = info[@"CFBundleExecutable"];
    if (!exe.length) return @[];

    NSString *binPath = [appPath stringByAppendingPathComponent:exe];
    NSData *data = [NSData dataWithContentsOfFile:binPath options:0 error:NULL];
    if (!data || data.length < 16) return @[];

    // 提取所有可打印 ASCII 串（长度 3~20），再用正则筛 x.y.z
    const uint8_t *bytes = data.bytes;
    NSUInteger len = data.length;
    NSMutableString *cur = [NSMutableString string];
    NSMutableSet *found = [NSMutableSet set];

    NSRegularExpression *re = [NSRegularExpression
        regularExpressionWithPattern:@"^\\d{1,3}(\\.\\d{1,4}){1,3}$"
                             options:0 error:NULL];

    for (NSUInteger i = 0; i <= len; i++) {
        uint8_t c = (i < len) ? bytes[i] : 0;
        BOOL printable = (c >= 0x20 && c < 0x7F);
        if (printable && cur.length < 24) {
            [cur appendFormat:@"%c", c];
        } else {
            if (cur.length >= 3 && cur.length <= 20) {
                NSRange r = NSMakeRange(0, cur.length);
                if ([re numberOfMatchesInString:cur options:0 range:r] > 0) {
                    [found addObject:[cur copy]];
                }
            }
            [cur setString:@""];
        }
    }

    return [[found allObjects] sortedArrayUsingSelector:@selector(compare:)];
}

@end
