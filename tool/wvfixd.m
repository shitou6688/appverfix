//
//  wvfixd — root 助手
//
//  用法：
//    wvfixd <src> <dst>          用 src 覆盖 dst（保留原文件的 owner/mode）
//    wvfixd --kill <name>        SIGKILL 指定进程
//    wvfixd --uid                打印当前 uid
//    wvfixd --stat <path>        打印文件属性（调试用）
//
//  关键：目标文件 owner 是 mobile，root 直接 open(O_TRUNC) 在某些
//  iOS 版本会被 EPERM。这里改为写同目录临时文件 + rename 替换。
//

#import <Foundation/Foundation.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <signal.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>
#include <libgen.h>

static int copyFileBytes(const char *src, const char *dst)
{
    int in = open(src, O_RDONLY);
    if (in < 0) {
        fprintf(stderr, "open src %s: %s\n", src, strerror(errno));
        return 1;
    }

    int out = open(dst, O_WRONLY | O_CREAT | O_TRUNC, 0644);
    if (out < 0) {
        fprintf(stderr, "open dst %s: %s\n", dst, strerror(errno));
        close(in);
        return 2;
    }

    char buf[8192];
    ssize_t n;
    while ((n = read(in, buf, sizeof(buf))) > 0) {
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = write(out, buf + off, (size_t)(n - off));
            if (w <= 0) {
                fprintf(stderr, "write %s: %s\n", dst, strerror(errno));
                close(in); close(out);
                return 3;
            }
            off += w;
        }
    }
    fsync(out);
    close(in);
    close(out);
    return (n < 0) ? 4 : 0;
}

/// 安全覆盖：写临时文件 → 复制原文件属性 → rename
static int safeReplace(const char *src, const char *dst)
{
    struct stat st;
    BOOL haveStat = (stat(dst, &st) == 0);

    // 临时文件放在目标同目录，保证同一文件系统（rename 才有效）
    char dstCopy[PATH_MAX];
    strncpy(dstCopy, dst, sizeof(dstCopy) - 1);
    dstCopy[sizeof(dstCopy) - 1] = 0;

    char dirBuf[PATH_MAX];
    strncpy(dirBuf, dst, sizeof(dirBuf) - 1);
    dirBuf[sizeof(dirBuf) - 1] = 0;
    const char *dir = dirname(dirBuf);

    char tmpPath[PATH_MAX];
    snprintf(tmpPath, sizeof(tmpPath), "%s/.wvfix-%u.tmp", dir, arc4random());

    // 1) 写临时文件
    int rc = copyFileBytes(src, tmpPath);
    if (rc != 0) return rc;

    // 2) 继承原文件属性
    if (haveStat) {
        chmod(tmpPath, st.st_mode & 07777);
        chown(tmpPath, st.st_uid, st.st_gid);
    } else {
        chmod(tmpPath, 0644);
    }

    // 3) rename 替换（原子操作，不受父目录 x 权限以外的限制）
    if (rename(tmpPath, dst) != 0) {
        int e = errno;
        fprintf(stderr, "rename %s -> %s: %s\n", tmpPath, dst, strerror(e));
        unlink(tmpPath);

        // rename 失败时退回直接写
        rc = copyFileBytes(src, dst);
        if (rc == 0 && haveStat) {
            chmod(dst, st.st_mode & 07777);
            chown(dst, st.st_uid, st.st_gid);
        }
        return rc == 0 ? 0 : rc;
    }
    return 0;
}

static int killByName(const char *name)
{
    int mib[4] = { CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0 };
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0) return -1;
    struct kinfo_proc *procs = malloc(size);
    if (!procs) return -2;
    if (sysctl(mib, 4, procs, &size, NULL, 0) != 0) { free(procs); return -3; }

    int count = (int)(size / sizeof(struct kinfo_proc));
    pid_t self = getpid();
    int killed = 0;
    for (int i = 0; i < count; i++) {
        pid_t pid = procs[i].kp_proc.p_pid;
        if (pid <= 0 || pid == self) continue;
        if (strncmp(procs[i].kp_proc.p_comm, name, MAXCOMLEN) == 0) {
            if (kill(pid, SIGKILL) == 0) killed++;
        }
    }
    free(procs);
    printf("%d\n", killed);
    return killed;
}

int main(int argc, char *argv[])
{
    @autoreleasepool {
        if (argc < 2) {
            fprintf(stderr, "usage: wvfixd <src> <dst> | --kill <name> | --uid | --stat <path>\n");
            return 64;
        }

        if (strcmp(argv[1], "--uid") == 0) {
            printf("uid=%d euid=%d\n", getuid(), geteuid());
            return 0;
        }

        if (strcmp(argv[1], "--stat") == 0) {
            if (argc < 3) return 64;
            struct stat st;
            if (stat(argv[2], &st) != 0) {
                printf("stat failed: %s\n", strerror(errno));
                return 1;
            }
            printf("owner=%d group=%d mode=%o size=%lld\n",
                   st.st_uid, st.st_gid, st.st_mode, (long long)st.st_size);
            return 0;
        }

        if (strcmp(argv[1], "--kill") == 0) {
            if (argc < 3) return 64;
            int n = killByName(argv[2]);
            return n >= 0 ? 0 : 1;
        }

        if (argc < 3) {
            fprintf(stderr, "need src and dst\n");
            return 64;
        }

        // 打印自身身份，便于诊断 persona 是否生效
        fprintf(stderr, "wvfixd running as uid=%d euid=%d\n", getuid(), geteuid());

        int ret = safeReplace(argv[1], argv[2]);

        // 如果失败，尝试先改目标文件权限再重试一次
        if (ret != 0) {
            struct stat st;
            if (stat(argv[2], &st) == 0) {
                fprintf(stderr, "retry: chmod %s to 0644\n", argv[2]);
                if (chmod(argv[2], 0644) == 0) {
                    ret = safeReplace(argv[1], argv[2]);
                }
            }
        }
        return ret;
    }
}
