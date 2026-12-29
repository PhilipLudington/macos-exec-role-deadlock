// Spends nearly all its time inside execve(), to give the race as many chances as possible.
//   spinner run <counters-file> <workers> <seconds> <idle>   start workers and watch them
//   spinner self|fork|idle <counters-file> <slot>            one worker (started by "run")
// "self" workers replace themselves with a new copy again and again. "fork" workers fork and
// exec /usr/bin/true, like a shell. "idle" workers only sleep: they make the app's group of
// processes bigger, so macOS takes longer to change the role of all of them. A worker that makes no progress for 10 s is stuck.
#include <errno.h>
#include <fcntl.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define SLOTS 64
struct shared { atomic_int stop; atomic_ulong count[SLOTS]; };

static struct shared *map(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT | O_CLOEXEC, 0600);
    if (fd < 0 || ftruncate(fd, sizeof(struct shared)) != 0) { perror(path); exit(1); }
    void *m = mmap(NULL, sizeof(struct shared), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    if (m == MAP_FAILED) { perror("mmap"); exit(1); }
    close(fd);
    return m;
}

static int logfd = -1;
static void say(const char *msg) { // to the screen and, flushed to disk, to the log
    char when[32], line[400];
    time_t t = time(NULL);
    strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime(&t));
    int n = snprintf(line, sizeof line, "%s %s\n", when, msg);
    write(1, line, n);
    if (logfd >= 0) { write(logfd, line, n); fcntl(logfd, F_FULLFSYNC); }
}

int main(int argc, char **argv) {
    if (argc == 4 && !strcmp(argv[1], "self")) {
        struct shared *s = map(argv[2]);
        if (s->stop || getppid() == 1) return 0;
        atomic_fetch_add(&s->count[atoi(argv[3])], 1);
        execv(argv[0], argv);
        perror("execv"); return 1;
    }
    if (argc == 4 && !strcmp(argv[1], "idle")) {
        struct shared *s = map(argv[2]);
        while (!s->stop && getppid() != 1) sleep(1);
        return 0;
    }
    if (argc == 4 && !strcmp(argv[1], "fork")) {
        struct shared *s = map(argv[2]);
        while (!s->stop && getppid() != 1) {
            pid_t p = fork();
            if (p == 0) { execl("/usr/bin/true", "true", NULL); _exit(127); }
            int st = 1;
            if (p > 0) while (waitpid(p, &st, 0) < 0 && errno == EINTR) {}
            if (st == 0) atomic_fetch_add(&s->count[atoi(argv[3])], 1); else usleep(1000);
        }
        return 0;
    }
    if (argc != 6 || strcmp(argv[1], "run")) { fprintf(stderr, "use run.sh\n"); return 64; }
    int workers = atoi(argv[3]), seconds = atoi(argv[4]), idle = atoi(argv[5]);
    if (workers < 1 || workers > SLOTS || seconds < 1 || idle < 0 || idle > 1000) return 64;
    char path[1024], msg[300];
    snprintf(path, sizeof path, "%s/Library/Logs/ExecRoleDeadlock.log", getenv("HOME"));
    logfd = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0644);
    unlink(argv[2]);
    struct shared *s = map(argv[2]);
    pid_t pid[SLOTS];
    unsigned long last[SLOTS] = {0};
    time_t moved[SLOTS], start = time(NULL);
    char *sleeper[] = {argv[0], "idle", argv[2], "0", NULL};
    for (int i = 0; i < idle; i++) if (fork() == 0) { execv(argv[0], sleeper); _exit(127); }
    for (int i = 0; i < workers; i++) {
        char slot[8];
        snprintf(slot, sizeof slot, "%d", i);
        char *a[] = {argv[0], i % 2 ? "fork" : "self", argv[2], slot, NULL};
        if ((pid[i] = fork()) == 0) { execv(argv[0], a); _exit(127); }
        moved[i] = start;
    }
    snprintf(msg, sizeof msg, "spinner start workers=%d seconds=%d idle=%d", workers, seconds, idle);
    say(msg);
    for (int tick = 1;; tick++) {
        sleep(1);
        time_t now = time(NULL);
        unsigned long total = 0;
        for (int i = 0; i < workers; i++) {
            unsigned long c = s->count[i];
            total += c;
            if (c != last[i]) { last[i] = c; moved[i] = now; }
            else if (now - moved[i] >= 10) {
                snprintf(msg, sizeof msg, "STUCK: %s worker pid %d made no progress for 10 s, total launches=%lu. Restart this Mac now.",
                         i % 2 ? "fork" : "self", pid[i], total);
                say(msg);
                s->stop = 1;
                snprintf(path, sizeof path, "%s/Library/Logs/ExecRoleDeadlock.log.stuck", getenv("HOME"));
                close(open(path, O_WRONLY | O_CREAT, 0644));
                return 2; // never wait for the workers: the stuck one cannot finish
            }
        }
        if (tick % 10 == 0 || now - start >= seconds) { snprintf(msg, sizeof msg, "spinner launches=%lu", total); say(msg); }
        if (now - start >= seconds) break;
    }
    s->stop = 1;
    for (int i = 0; i < workers; i++) waitpid(pid[i], NULL, 0);
    while (wait(NULL) > 0 || errno == EINTR) {}
    say("spinner finished, no stuck exec");
    return 0;
}
