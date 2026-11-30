//
//  WVFIconCache.m
//
//  与 TrollStore refresh-all 一致的顺序（必须在 App 进程内）：
//    ① cleanRestrictions()      清理失效系统 App 记录
//    ② 删 lsd.iconscache 下的 IconsCache
//    ③ _LSPrivateRebuildApplicationDatabasesForSystemApps
//    ④ 注销指向已删除 App 的记录
//    ⑤ SIGTERM 结束 backboardd
//

#import "WVFIconCache.h"
#import <UIKit/UIKit.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <signal.h>
#import <sys/sysctl.h>
#import <string.h>

#pragma mark - 工具

static id WVFLSWorkspace(void)
{
    static id cached = nil;
    static BOOL tried = NO;
    if (cached) return cached;
    if (tried) return nil;
    tried = YES;

    // 关键：LSApplicationWorkspace 在 CoreServicesStore 里，不在 MobileCoreServices
    NSArray *paths = @[
        @"/System/Library/PrivateFrameworks/CoreServicesStore.framework/CoreServicesStore",
        @"/System/Library/Frameworks/CoreServices.framework/CoreServices",
        @"/System/Library/PrivateFrameworks/MobileCoreServices.framework/MobileCoreServices",
        @"/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices",
    ];
    for (NSString *p in paths) {
        dlopen(p.fileSystemRepresentation, RTLD_LAZY);
    }

    Class cls = NSClassFromString(@"LSApplicationWorkspace");
    if (!cls) return nil;

    @try {
        cached = ((id (*)(id, SEL))objc_msgSend)(cls, @selector(defaultWorkspace));
    } @catch (NSException *e) {
        cached = nil;
    }
    return cached;
}

static int WVFKillSignal(const char *name, int sig)
{
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0) return -1;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return -2;
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) { free(procs); return -3; }

    int count = (int)(size / sizeof(struct kinfo_proc));
    int killed = 0;
    pid_t self = getpid();
    for (int i = 0; i < count; i++) {
        pid_t pid = procs[i].kp_proc.p_pid;
        if (pid <= 0 || pid == self) continue;
        if (strncmp(procs[i].kp_proc.p_comm, name, MAXCOMLEN) == 0) {
            if (kill(pid, sig) == 0) killed++;
        }
    }
    free(procs);
    return killed;
}

static void WVFCleanRestrictions(void)
{
    NSString *path = @"/private/var/containers/Shared/SystemGroup/"
                      "systemgroup.com.apple.configurationprofiles/Library/"
                      "ConfigurationProfiles/ClientTruth.plist";
    NSURL *url = [NSURL fileURLWithPath:path];
    NSDictionary *dict = [NSDictionary dictionaryWithContentsOfURL:url];
    if (!dict) return;

    NSArray *values = nil;
    NSDictionary *removal = dict[@"com.apple.lsd.appremoval"];
    if ([removal isKindOfClass:NSDictionary.class]) {
        NSDictionary *cr = removal[@"clientRestrictions"];
        if ([cr isKindOfClass:NSDictionary.class]) {
            NSDictionary *uni = cr[@"union"];
            if ([uni isKindOfClass:NSDictionary.class]) {
                NSDictionary *rm = uni[@"removedSystemAppBundleIDs"];
                if ([rm isKindOfClass:NSDictionary.class]) values = rm[@"values"];
            }
        }
    }
    if (!values.count) return;

    NSMutableArray *arr = values.mutableCopy;
    __block BOOL changed = NO;
    [arr enumerateObjectsWithOptions:NSEnumerationReverse
                          usingBlock:^(NSString *v, NSUInteger idx, BOOL *stop) {
        BOOL keep = NO;
        if ([v isKindOfClass:NSString.class]) {
            keep = [[NSFileManager defaultManager]
                    fileExistsAtPath:[@"/System/Library/AppSignatures"
                    stringByAppendingPathComponent:v]];
        }
        if (!keep) { [arr removeObjectAtIndex:idx]; changed = YES; }
    }];
    if (!changed) return;

    NSMutableDictionary *mut = (__bridge_transfer NSMutableDictionary *)
        CFPropertyListCreateDeepCopy(kCFAllocatorDefault,
                                     (__bridge CFDictionaryRef)dict,
                                     kCFPropertyListMutableContainersAndLeaves);
    mut[@"com.apple.lsd.appremoval"][@"clientRestrictions"][@"union"]
       [@"removedSystemAppBundleIDs"][@"values"] = arr;
    [mut writeToURL:url error:nil];
}

static int WVFPurgeMissingApps(void)
{
    id ws = WVFLSWorkspace();
    if (!ws) return -1;
    int removed = 0;
    @try {
        NSArray *all = ((id (*)(id, SEL))objc_msgSend)(ws, @selector(allApplications));
        for (id proxy in all) {
            NSURL *url = [proxy valueForKey:@"bundleURL"];
            NSString *p = url.path;
            if (!p.length) continue;
            if ([[NSFileManager defaultManager] fileExistsAtPath:p]) continue;
            if (((BOOL (*)(id, SEL, id))objc_msgSend)(ws, @selector(unregisterApplication:), url)) {
                removed++;
            }
        }
    } @catch (NSException *e) { return -2; }
    return removed;
}

static BOOL WVFRebuildLSDatabase(void)
{
    id ws = WVFLSWorkspace();
    if (!ws) return NO;
    SEL sel = NSSelectorFromString(@"_LSPrivateRebuildApplicationDatabasesForSystemApps:internal:user:");
    if (![ws respondsToSelector:sel]) return NO;
    @try {
        NSMethodSignature *sig = [ws methodSignatureForSelector:sel];
        if (!sig) return NO;
        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
        [inv setTarget:ws];
        [inv setSelector:sel];
        BOOL yes = YES;
        [inv setArgument:&yes atIndex:2];
        [inv setArgument:&yes atIndex:3];
        [inv setArgument:&yes atIndex:4];
        [inv invoke];
    } @catch (NSException *e) { return NO; }
    return YES;
}

@implementation WVFIconCache

+ (void)rebuildWithLog:(void (^)(NSString *))log
            completion:(void (^)(BOOL, NSString *))completion
{
    dispatch_async(dispatch_get_global_queue(0, 0), ^{

        void (^L)(NSString *) = ^(NSString *s) {
            dispatch_async(dispatch_get_main_queue(), ^{ if (log) log(s); });
        };

        // ① cleanRestrictions
        @try {
            WVFCleanRestrictions();
            L(@"① 清理失效记录 完成");
        } @catch (NSException *e) {
            L([NSString stringWithFormat:@"① 异常：%@", e.reason]);
        }

        // ② 删图标缓存
        NSArray *caches = @[
            @"/var/containers/Shared/SystemGroup/"
            @"systemgroup.com.apple.lsd.iconscache/Library/Caches/com.apple.IconsCache",
            @"/var/mobile/Library/Caches/com.apple.IconsCache",
        ];
        for (NSString *c in caches) {
            NSError *e = nil;
            [[NSFileManager defaultManager] removeItemAtPath:c error:&e];
            L([NSString stringWithFormat:@"② 删缓存 %@ → %@",
               c.lastPathComponent, e ? e.localizedDescription : @"成功"]);
        }

        // ③ 重建 LS 数据库
        BOOL lsOK = WVFRebuildLSDatabase();
        L([NSString stringWithFormat:@"③ LS 数据库重建 → %@", lsOK ? @"已调用" : @"失败"]);

        // ④ 注销失效记录
        int purged = WVFPurgeMissingApps();
        L([NSString stringWithFormat:@"④ 注销失效记录 → %d 项", purged]);

        // ⑤ 重启桌面
        int killed = WVFKillSignal("backboardd", SIGTERM);
        L([NSString stringWithFormat:@"⑤ 重启桌面 → %d 个进程", killed]);

        dispatch_async(dispatch_get_main_queue(), ^{
            if (completion) {
                completion(killed > 0,
                           killed > 0 ? @"✓ 重建完成，屏幕将黑一下"
                                      : @"✗ 重启桌面失败");
            }
        });
    });
}

+ (BOOL)refreshApp:(NSString *)appPath
{
    if (!appPath.length) return NO;
    id ws = WVFLSWorkspace();
    if (!ws) return NO;

    @try {
        // 先注销再登记，让系统重读 Info.plist
        NSURL *url = [NSURL fileURLWithPath:appPath];
        SEL unreg = NSSelectorFromString(@"unregisterApplication:");
        if ([ws respondsToSelector:unreg]) {
            ((BOOL (*)(id, SEL, id))objc_msgSend)(ws, unreg, url);
        }

        typedef Boolean (*RegFn)(CFURLRef, Boolean);
        RegFn fn = (RegFn)dlsym(RTLD_DEFAULT, "LSRegisterURL");
        if (fn) {
            fn((__bridge CFURLRef)url, true);
        }
        return YES;
    } @catch (NSException *e) {
        return NO;
    }
}

@end
