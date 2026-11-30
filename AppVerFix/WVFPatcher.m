//
//  WVFPatcher.m
//
//  写入策略（从易到难，任一成功即返回）：
//    ① 就地写（App 已是 root / 有 absolute-path 权限）
//    ② root 助手 wvfixd 以 uid=0 覆盖写
//

#import "WVFPatcher.h"
#import <UIKit/UIKit.h>
#import <spawn.h>
#import <dlfcn.h>
#import <fcntl.h>
#import <unistd.h>
#import <errno.h>
#import <string.h>
#import <sys/stat.h>

extern char **environ;

typedef int (*posix_spawnattr_persona_fn)(posix_spawnattr_t *, uid_t);

static NSString *WVFWorkDir(void)
{
    NSString *dir = @"/var/mobile/Documents/AppVerFix";
    NSFileManager *fm = [NSFileManager defaultManager];
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:NULL];
    if ([fm isWritableFileAtPath:dir]) return dir;

    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:@"AppVerFix"];
    [fm createDirectoryAtPath:tmp withIntermediateDirectories:YES attributes:nil error:NULL];
    return tmp;
}

static NSString *WVFBackupDir(void)
{
    NSString *d = [WVFWorkDir() stringByAppendingPathComponent:@"backup"];
    [[NSFileManager defaultManager] createDirectoryAtPath:d
                             withIntermediateDirectories:YES attributes:nil error:NULL];
    return d;
}

@implementation WVFPatcher

#pragma mark - 写入

+ (BOOL)writeData:(NSData *)data toPath:(NSString *)path error:(NSString **)err
{
    // ① 就地写
    int fd = open(path.UTF8String, O_WRONLY | O_TRUNC);
    if (fd >= 0) {
        const uint8_t *b = data.bytes;
        size_t left = data.length;
        BOOL ok = YES;
        while (left > 0) {
            ssize_t n = write(fd, b, left);
            if (n <= 0) { ok = NO; break; }
            b += n;
            left -= (size_t)n;
        }
        fsync(fd);
        close(fd);
        if (ok) return YES;
    }
    int e1 = errno;

    // ② 交给 root 助手
    NSString *helper = [[NSBundle mainBundle] pathForResource:@"wvfixd" ofType:nil];
    if (helper.length) {
        NSString *tmp = [[WVFWorkDir() stringByAppendingPathComponent:
                          [NSString stringWithFormat:@"patch-%u.plist", arc4random()]] copy];
        if ([data writeToFile:tmp atomically:YES]) {
            int rc = [self spawnRoot:helper args:@[tmp, path]];
            [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
            if (rc == 0) return YES;
            if (err) *err = [NSString stringWithFormat:@"root 助手失败 rc=%d", rc];
            return NO;
        }
    }

    // ③ 原子写兜底
    NSError *e = nil;
    if ([data writeToFile:path options:NSDataWritingAtomic error:&e]) return YES;

    if (err) {
        *err = [NSString stringWithFormat:@"写失败 errno=%d(%s) / %@",
                e1, strerror(e1), e.localizedDescription ?: @""];
    }
    return NO;
}

+ (int)spawnRoot:(NSString *)path args:(NSArray<NSString *> *)args
{
    NSMutableArray *argv = [NSMutableArray arrayWithObject:path];
    [argv addObjectsFromArray:args];

    char **cargv = calloc(argv.count + 1, sizeof(char *));
    for (NSUInteger i = 0; i < argv.count; i++) {
        cargv[i] = strdup([argv[i] UTF8String]);
    }
    cargv[argv.count] = NULL;

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    posix_spawnattr_setflags(&attr, POSIX_SPAWN_SETEXEC);

    // persona 动态解析（TrollStore 环境需要切到 0 号用户空间）
    void *libSystem = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
    if (libSystem) {
        posix_spawnattr_persona_fn setPersona =
            (posix_spawnattr_persona_fn)dlsym(libSystem, "posix_spawnattr_set_persona_np");
        posix_spawnattr_persona_fn setUid =
            (posix_spawnattr_persona_fn)dlsym(libSystem, "posix_spawnattr_set_persona_uid_np");
        posix_spawnattr_persona_fn setGid =
            (posix_spawnattr_persona_fn)dlsym(libSystem, "posix_spawnattr_set_persona_gid_np");
        if (setPersona) setPersona(&attr, 0);
        if (setUid)     setUid(&attr, 0);
        if (setGid)     setGid(&attr, 0);
        if (setPersona || setUid || setGid) {
            uint16_t f = 0;
            posix_spawnattr_getflags(&attr, &f);
            posix_spawnattr_setflags(&attr, f | POSIX_SPAWN_SETEXEC);
        }
    }

    pid_t pid = 0;
    int rc = posix_spawn(&pid, cargv[0], NULL, &attr, cargv, environ);
    for (NSUInteger i = 0; i < argv.count; i++) free(cargv[i]);
    free(cargv);
    posix_spawnattr_destroy(&attr);

    if (rc != 0) return -rc;
    int status = 0;
    waitpid(pid, &status, 0);
    return WIFEXITED(status) ? WEXITSTATUS(status) : -1;
}

#pragma mark - 备份

+ (NSString *)backupInfoPlist:(NSString *)appPath error:(NSString **)err
{
    NSString *plist = [appPath stringByAppendingPathComponent:@"Info.plist"];
    NSData *cur = [NSData dataWithContentsOfFile:plist];
    if (!cur) {
        if (err) *err = @"读不到 Info.plist";
        return nil;
    }

    NSString *bid = [appPath lastPathComponent];
    NSDateFormatter *df = [[NSDateFormatter alloc] init];
    df.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *name = [NSString stringWithFormat:@"%@.%@.plist",
                      [bid stringByDeletingPathExtension], [df stringFromDate:[NSDate date]]];

    NSString *dst = [WVFBackupDir() stringByAppendingPathComponent:name];
    NSError *e = nil;
    if (![cur writeToFile:dst options:NSDataWritingAtomic error:&e]) {
        if (err) *err = e.localizedDescription ?: @"备份失败";
        return nil;
    }
    return name;
}

+ (NSArray<NSString *> *)backupList
{
    NSArray *a = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:WVFBackupDir() error:NULL];
    return [a sortedArrayUsingSelector:@selector(compare:)] ?: @[];
}

+ (BOOL)restoreBackup:(NSString *)backupName toApp:(NSString *)appPath error:(NSString **)err
{
    NSString *src = [WVFBackupDir() stringByAppendingPathComponent:backupName];
    NSData *data = [NSData dataWithContentsOfFile:src];
    if (!data) {
        if (err) *err = @"备份文件不存在";
        return NO;
    }
    return [self writeData:data
                    toPath:[appPath stringByAppendingPathComponent:@"Info.plist"]
                     error:err];
}

#pragma mark - 改写

+ (BOOL)applyInfoChanges:(NSDictionary<NSString *, id> *)changes
                   toApp:(NSString *)appPath
                   error:(NSString **)err
{
    NSMutableDictionary *dict = [[NSMutableDictionary alloc]
        initWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
    if (!dict) {
        if (err) *err = @"解析 Info.plist 失败";
        return NO;
    }

    __block NSUInteger n = 0;
    [changes enumerateKeysAndObjectsUsingBlock:^(NSString *k, id v, BOOL *stop) {
        if (![k isKindOfClass:[NSString class]]) return;
        if (![v isKindOfClass:[NSString class]] && ![v isKindOfClass:[NSNumber class]]) return;
        dict[k] = v;
        n++;
    }];
    if (n == 0) {
        if (err) *err = @"没有可改的字段";
        return NO;
    }

    NSData *out = [NSPropertyListSerialization dataWithPropertyList:dict
                                                             format:NSPropertyListBinaryFormat_v1_0
                                                            options:0
                                                              error:NULL];
    if (!out) {
        if (err) *err = @"序列化失败";
        return NO;
    }

    return [self writeData:out
                    toPath:[appPath stringByAppendingPathComponent:@"Info.plist"]
                     error:err];
}

+ (BOOL)replaceInBinary:(NSString *)appPath
                 oldStr:(NSString *)oldStr
                 newStr:(NSString *)newStr
                  error:(NSString **)err
{
    if (!oldStr.length || !newStr.length) {
        if (err) *err = @"字符串为空";
        return NO;
    }
    if (oldStr.length != newStr.length) {
        if (err) *err = [NSString stringWithFormat:
                         @"长度不等（%lu vs %lu），二进制替换必须等长",
                         (unsigned long)oldStr.length, (unsigned long)newStr.length];
        return NO;
    }

    NSMutableDictionary *info = [NSMutableDictionary
        dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *exe = info[@"CFBundleExecutable"];
    if (!exe.length) {
        if (err) *err = @"没有可执行文件名";
        return NO;
    }

    NSString *binPath = [appPath stringByAppendingPathComponent:exe];
    NSMutableData *data = [NSMutableData dataWithContentsOfFile:binPath];
    if (!data) {
        if (err) *err = @"读不到二进制";
        return NO;
    }

    NSData *needle = [oldStr dataUsingEncoding:NSUTF8StringEncoding];
    NSData *repl   = [newStr dataUsingEncoding:NSUTF8StringEncoding];
    NSUInteger count = 0;
    NSRange search = NSMakeRange(0, data.length);

    while (search.length > 0) {
        NSRange r = [data rangeOfData:needle options:0 range:search];
        if (r.location == NSNotFound) break;
        [data replaceBytesInRange:r withBytes:repl.bytes length:repl.length];
        count++;
        NSUInteger next = r.location + repl.length;
        if (next >= data.length) break;
        search = NSMakeRange(next, data.length - next);
    }

    if (count == 0) {
        if (err) *err = @"二进制里没找到该字符串";
        return NO;
    }

    return [self writeData:data toPath:binPath error:err];
}

@end
