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

// 真实签名（三参数！之前漏了 persona ID 导致整串调用错位）
//   int posix_spawnattr_set_persona_np(posix_spawnattr_t *attr,
//                                      int persona, uint32_t flags);
//   int posix_spawnattr_set_persona_uid_np(posix_spawnattr_t *attr, int uid);
//   int posix_spawnattr_set_persona_gid_np(posix_spawnattr_t *attr, int gid);
typedef int (*persona_np_fn)(posix_spawnattr_t *, int, uint32_t);
typedef int (*persona_id_fn)(posix_spawnattr_t *, int);

#define WVF_PERSONA_FLAGS_OVERRIDE 1
#define WVF_PERSONA_ID             99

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
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSString *desc = [self describePath:path];

    // ---------- ① 就地写 ----------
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

    // ---------- ② 同目录临时文件 + rename ----------
    NSString *tmp = [dir stringByAppendingPathComponent:
                     [NSString stringWithFormat:@".wvfix-%u.tmp", arc4random()]];
    if ([data writeToFile:tmp atomically:NO]) {
        // 继承原文件权限
        NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
        if (attrs) {
            NSNumber *mode = attrs[NSFilePosixPermissions];
            if (mode) chmod(tmp.UTF8String, (mode_t)mode.unsignedShortValue);
        }
        if (rename(tmp.UTF8String, path.UTF8String) == 0) return YES;
        int e2 = errno;
        [[NSFileManager defaultManager] removeItemAtPath:tmp error:NULL];
        if (err) *err = [NSString stringWithFormat:
                         @"就地写失败 errno=%d；写临时文件成功但 rename 失败 errno=%d\n%@",
                         e1, e2, desc];
    } else {
        if (err) *err = [NSString stringWithFormat:
                         @"就地写失败 errno=%d(%s)；临时文件也写不进\n%@",
                         e1, strerror(e1), desc];
    }

    // ---------- ③ root 助手（写临时文件 + rename，保留原 owner）----------
    NSString *helper = [[NSBundle mainBundle] pathForResource:@"wvfixd" ofType:nil];
    if (helper.length) {
        NSString *srcTmp = [[WVFWorkDir() stringByAppendingPathComponent:
                             [NSString stringWithFormat:@"patch-%u.plist", arc4random()]] copy];
        if ([data writeToFile:srcTmp atomically:YES]) {
            int rc = [self spawnRoot:helper args:@[srcTmp, path]];
            [[NSFileManager defaultManager] removeItemAtPath:srcTmp error:NULL];
            if (rc == 0) return YES;

            NSString *hint = @"";
            if (rc == 2) hint = @"（目标文件打不开，可能没有写权限）";
            else if (rc == 1) hint = @"（源文件打不开）";
            else if (rc == 3) hint = @"（写入过程失败）";

            if (err) *err = [NSString stringWithFormat:
                             @"root 助手失败 rc=%d%@\n%@", rc, hint, desc];
            return NO;
        }
    }

    // ---------- ④ 原子写兜底 ----------
    NSError *e = nil;
    if ([data writeToFile:path options:NSDataWritingAtomic error:&e]) return YES;

    if (err) {
        *err = [NSString stringWithFormat:@"全部写入方式失败 errno=%d(%s)\n%@\n原子写: %@",
                e1, strerror(e1), desc, e.localizedDescription ?: @"-"];
    }
    return NO;
}

/// 诊断用：描述文件属主/权限/可写性
+ (NSString *)describePath:(NSString *)path
{
    NSMutableString *s = [NSMutableString string];
    NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:NULL];
    if (attrs) {
        [s appendFormat:@"文件: owner=%@ group=%@ perm=%o\n",
         attrs[NSFileOwnerAccountID], attrs[NSFileGroupOwnerAccountID],
         (unsigned int)[attrs[NSFilePosixPermissions] unsignedShortValue]];
    } else {
        [s appendString:@"文件: 读不到属性\n"];
    }
    NSString *dir = [path stringByDeletingLastPathComponent];
    NSDictionary *dattrs = [[NSFileManager defaultManager] attributesOfItemAtPath:dir error:NULL];
    if (dattrs) {
        [s appendFormat:@"目录: owner=%@ perm=%o 可写=%@",
         dattrs[NSFileOwnerAccountID],
         (unsigned int)[dattrs[NSFilePosixPermissions] unsignedShortValue],
         [[NSFileManager defaultManager] isWritableFileAtPath:dir] ? @"是" : @"否"];
    }
    return s;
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

    // 把 helper 的 stderr 重定向到文件，便于回读诊断信息
    NSString *stderrPath = [WVFWorkDir() stringByAppendingPathComponent:@"helper.log"];
    [[NSFileManager defaultManager] removeItemAtPath:stderrPath error:NULL];
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_addopen(&fa, 2, stderrPath.UTF8String,
                                     O_WRONLY | O_CREAT | O_APPEND, 0644);

    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);

    // 注意：不要用 POSIX_SPAWN_SETEXEC，那会替换掉当前 App 进程。
    // 这里只设置 persona，让子进程以 root 身份运行。
    void *libSystem = dlopen("/usr/lib/libSystem.B.dylib", RTLD_LAZY);
    BOOL personaOK = NO;
    if (libSystem) {
        persona_np_fn setPersona = (persona_np_fn)dlsym(libSystem, "posix_spawnattr_set_persona_np");
        persona_id_fn setUid    = (persona_id_fn)dlsym(libSystem, "posix_spawnattr_set_persona_uid_np");
        persona_id_fn setGid    = (persona_id_fn)dlsym(libSystem, "posix_spawnattr_set_persona_gid_np");

        if (setPersona && setUid && setGid) {
            // 三参数：persona=99, flags=OVERRIDE
            int r1 = setPersona(&attr, WVF_PERSONA_ID, WVF_PERSONA_FLAGS_OVERRIDE);
            int r2 = setUid(&attr, 0);
            int r3 = setGid(&attr, 0);
            personaOK = (r1 == 0 && r2 == 0 && r3 == 0);
            NSLog(@"[WVF] persona set(99,OVERRIDE): r1=%d r2=%d r3=%d", r1, r2, r3);
        }
    }

    pid_t pid = 0;
    int rc = posix_spawn(&pid, cargv[0], &fa, &attr, cargv, environ);

    for (NSUInteger i = 0; i < argv.count; i++) free(cargv[i]);
    free(cargv);
    posix_spawnattr_destroy(&attr);
    posix_spawn_file_actions_destroy(&fa);

    if (rc != 0) {
        NSLog(@"[WVF] posix_spawn failed rc=%d (%s) personaOK=%d",
              rc, strerror(rc), personaOK);
        return -rc;
    }

    int status = 0;
    waitpid(pid, &status, 0);
    if (WIFEXITED(status)) {
        int code = WEXITSTATUS(status);
        NSLog(@"[WVF] helper exit=%d", code);
        return code;
    }
    NSLog(@"[WVF] helper killed by signal %d", WTERMSIG(status));
    return -1;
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

/// 查指定 App 的最新备份（重新进入 App 时用来恢复"可还原"状态）
+ (NSString *)latestBackupForApp:(NSString *)appPath
{
    NSString *base = [[appPath lastPathComponent] stringByDeletingPathExtension];   // Aweme
    NSArray *all = [self backupList];
    NSString *found = nil;
    for (NSString *name in all) {
        if (![name hasPrefix:base]) continue;
        if (!found || [name compare:found] == NSOrderedDescending) found = name;
    }
    return found;
}

/// 判断当前 Info.plist 是否还是备份时的内容（用来决定"是否需要还原"）
+ (BOOL)appInfoMatchesBackup:(NSString *)backupName forApp:(NSString *)appPath
{
    if (!backupName.length) return YES;
    NSString *bk = [WVFBackupDir() stringByAppendingPathComponent:backupName];
    NSData *bak = [NSData dataWithContentsOfFile:bk];
    NSData *cur = [NSData dataWithContentsOfFile:
                   [appPath stringByAppendingPathComponent:@"Info.plist"]];
    if (!bak || !cur) return YES;
    return [bak isEqualToData:cur];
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
