//
//  wvfixd — root 助手（以 uid=0 执行文件操作）
//
//  用法：
//    wvfixd <src> <dst>      用 src 覆盖 dst
//    wvfixd --kill <name>    SIGKILL 指定进程
//    wvfixd --uid            打印当前 uid
//

#import <Foundation/Foundation.h>
#include <sys/sysctl.h>
#include <signal.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>
#include <errno.h>

static int copyFile(const char *src, const char *dst)
{
    int in = open(src, O_RDONLY);
    if (in < 0) { fprintf(stderr, "open src: %s\n", strerror(errno)); return 1; }

    int out = open(dst, O_WRONLY | O_TRUNC);
    if (out < 0) { fprintf(stderr, "open dst: %s\n", strerror(errno)); close(in); return 2; }

    char buf[8192];
    ssize_t n;
    while ((n = read(in, buf, sizeof(buf))) > 0) {
        ssize_t off = 0;
        while (off < n) {
            ssize_t w = write(out, buf + off, (size_t)(n - off));
            if (w <= 0) { close(in); close(out); return 3; }
            off += w;
        }
    }
    fsync(out);
    close(in);
    close(out);
    return n < 0 ? 4 : 0;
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
            fprintf(stderr, "usage: wvfixd <src> <dst> | --kill <name> | --uid\n");
            return 64;
        }

        if (strcmp(argv[1], "--uid") == 0) {
            printf("uid=%d euid=%d\n", getuid(), geteuid());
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

        return copyFile(argv[1], argv[2]);
    }
}
