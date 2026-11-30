//
//  WVFAnalyzer.m
//
//  识别规则（按优先级）：
//    显示版本：CFBundleShortVersionString（几乎所有 App 都用这个）
//    上报版本：形如 XxxVersion / XXXBundleVersion 的自定义键（微信的 WeChatBundleVersion）
//    绝对不动：CFBundleInfoDictionaryVersion / DTPlatformVersion / MinimumOSVersion / SDKVersion
//    构建号：CFBundleVersion（多数情况不需要改，改了可能影响增量更新）
//

#import "WVFAnalyzer.h"

@implementation WVFAnalysis
@end

@implementation WVFAnalyzer

/// 绝对不该改的键
+ (NSSet<NSString *> *)protectedKeys
{
    static NSSet *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        s = [NSSet setWithArray:@[
            @"CFBundleInfoDictionaryVersion",
            @"DTPlatformVersion",
            @"DTSDKName",
            @"DTSDKBuild",
            @"DTXcode",
            @"DTXcodeBuild",
            @"MinimumOSVersion",
            @"LSMinimumSystemVersion",
            @"BuildMachineOSBuild",
            @"CFBundleSignature",
            @"CFBundleSupportedPlatforms",
        ]];
    });
    return s;
}

/// 可能是"上报版本"的键名特征
+ (BOOL)looksLikeReportKey:(NSString *)key
{
    if (![key isKindOfClass:NSString.class]) return NO;
    NSString *lower = key.lowercaseString;
    if (![lower containsString:@"version"]) return NO;
    if ([[self protectedKeys] containsObject:key]) return NO;
    if ([key isEqualToString:@"CFBundleShortVersionString"]) return NO;
    if ([key isEqualToString:@"CFBundleVersion"]) return NO;

    // 形如 WeChatBundleVersion / AppVersion / ClientVersion
    return YES;
}

+ (WVFAnalysis *)analyze:(NSString *)appPath
{
    WVFAnalysis *a = [WVFAnalysis new];
    NSDictionary *all = [WVFAppScanner versionKeysAtPath:appPath];
    if (!all.count) {
        a.canPatch = NO;
        a.hint = @"这个 App 的 Info.plist 里没有版本字段";
        a.roles = @{};
        return a;
    }

    NSMutableDictionary *roles = [NSMutableDictionary dictionary];
    NSString *displayKey = nil;
    NSString *reportKey = nil;
    NSString *reportBest = nil;

    NSSet *protected = [self protectedKeys];

    for (NSString *k in all) {
        id v = all[k];
        NSString *vs = [v description];

        if ([protected containsObject:k]) {
            roles[k] = @(WVFFieldRoleIgnore);
            continue;
        }
        if ([k isEqualToString:@"CFBundleShortVersionString"]) {
            roles[k] = @(WVFFieldRoleDisplay);
            displayKey = k;
            a.displayValue = vs;
            continue;
        }
        if ([k isEqualToString:@"CFBundleVersion"]) {
            roles[k] = @(WVFFieldRoleBuild);
            continue;
        }
        if ([self looksLikeReportKey:k]) {
            roles[k] = @(WVFFieldRoleReport);
            // 选最像的：键名越具体越好（含 Bundle 的优先，长度长的优先）
            NSInteger score = 0;
            if ([k containsString:@"Bundle"]) score += 10;
            if ([k containsString:@"Client"]) score += 5;
            score += (NSInteger)k.length;
            if (!reportBest || score > [self scoreOf:reportBest]) {
                reportBest = k;
                reportKey = k;
                a.reportValue = vs;
            }
            continue;
        }
        roles[k] = @(WVFFieldRoleIgnore);
    }

    a.roles = roles;
    a.displayKey = displayKey;
    a.reportKey = reportKey;

    if (!displayKey) {
        a.canPatch = NO;
        a.hint = @"没找到 CFBundleShortVersionString，这个 App 可能不按常规方式存版本";
        return a;
    }

    a.canPatch = YES;
    if (reportKey) {
        a.hint = [NSString stringWithFormat:
                  @"建议同时改「显示版本」和「%@」（登录校验通常看后者）",
                  reportKey];
    } else {
        a.hint = @"建议改「显示版本」即可";
    }
    return a;
}

+ (NSInteger)scoreOf:(NSString *)key
{
    NSInteger score = 0;
    if ([key containsString:@"Bundle"]) score += 10;
    if ([key containsString:@"Client"]) score += 5;
    score += (NSInteger)key.length;
    return score;
}

#pragma mark - 版本号运算

+ (NSArray<NSString *> *)parts:(NSString *)v
{
    if (!v.length) return @[];
    return [v componentsSeparatedByString:@"."];
}

+ (NSString *)bumpTo:(NSString *)version lastPart:(NSString *)lastPart
{
    if (!version.length) return lastPart ?: @"1.0.0";
    NSMutableArray *p = [[self parts:version] mutableCopy];
    if (!p.count) return lastPart ?: @"1.0.0";
    if (lastPart.length) {
        p[p.count - 1] = lastPart;
    }
    return [p componentsJoinedByString:@"."];
}

+ (NSString *)recommendFor:(NSString *)current
{
    if (!current.length) return @"1.0.0";

    NSMutableArray *p = [[self parts:current] mutableCopy];
    if (p.count < 3) {
        while (p.count < 3) [p addObject:@"0"];
    }

    // 把最后一段推到 99（三段版本），或倒数第二段 +1（四段版本）
    if (p.count == 3) {
        NSInteger last = [p[2] integerValue];
        p[2] = last < 99 ? @"99" : [NSString stringWithFormat:@"%ld", (long)(last + 1)];
    } else {
        // 四段（如 8.0.80.34）：倒数第二段推到 99，末段保留
        NSInteger second = [p[2] integerValue];
        p[2] = second < 99 ? @"99" : [NSString stringWithFormat:@"%ld", (long)(second + 1)];
    }
    return [p componentsJoinedByString:@"."];
}

+ (BOOL)versionAtLeast:(NSString *)a than:(NSString *)b
{
    NSArray *pa = [self parts:a];
    NSArray *pb = [self parts:b];
    NSUInteger n = MAX(pa.count, pb.count);
    for (NSUInteger i = 0; i < n; i++) {
        NSInteger x = (i < pa.count) ? [pa[i] integerValue] : 0;
        NSInteger y = (i < pb.count) ? [pb[i] integerValue] : 0;
        if (x > y) return YES;
        if (x < y) return NO;
    }
    return YES;   // 相等
}

@end
