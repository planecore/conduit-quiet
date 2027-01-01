// Cuts or slows the network of one simulator app, loaded into it by qa.sh launch. What it does is read from the file
// named in QA_NET_FILE, ten times a second. WebKit asks from its own process, which this does not reach.
//   absent/empty -> normal;  "off" -> fail new connects and shut every socket;  "slow <ms>" -> delay connects and sends.
#include <sys/socket.h>
#include <sys/types.h>
#include <unistd.h>
#include <errno.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <pthread.h>
#include <netinet/in.h>
#include <sys/uio.h>
#define DYLD_INTERPOSE(_r,_o) __attribute__((used)) static struct { const void* r; const void* o; } _interpose_##_o __attribute__((section("__DATA,__interpose"))) = { (const void*)(unsigned long)&_r, (const void*)(unsigned long)&_o };
static unsigned char inet_fd[65536];
static volatile int mode = 0; static volatile int slow_ms = 0;
static const char *ctl;
static void *watch(void *x) {
  for (;;) {
    int m = 0, ms = 0; char buf[64] = {0};
    FILE *f = ctl ? fopen(ctl, "r") : NULL;
    if (f) { if (fgets(buf, sizeof buf, f)) { if (!strncmp(buf, "off", 3)) m = 1; else if (!strncmp(buf, "slow", 4)) { m = 2; ms = atoi(buf + 4); } } fclose(f); }
    slow_ms = ms;
    if (m == 1) { for (int i = 3; i < 65536; i++) if (inet_fd[i]) { shutdown(i, SHUT_RDWR); } }
    mode = m;
    usleep(100000);
  }
  return NULL;
}
__attribute__((constructor)) static void init(void) { ctl = getenv("QA_NET_FILE"); pthread_t t; pthread_create(&t, NULL, watch, NULL); }
static int my_socket(int d, int t, int p) { int fd = socket(d, t, p); if (fd >= 0 && fd < 65536) inet_fd[fd] = (d == AF_INET || d == AF_INET6); return fd; }
static int my_close(int fd) { if (fd >= 0 && fd < 65536) inet_fd[fd] = 0; return close(fd); }
static int is_loop(const struct sockaddr *a) { if (!a) return 0; if (a->sa_family == AF_INET) return (ntohl(((const struct sockaddr_in *)a)->sin_addr.s_addr) >> 24) == 127; if (a->sa_family == AF_INET6) return IN6_IS_ADDR_LOOPBACK(&((const struct sockaddr_in6 *)a)->sin6_addr); return 1; }
static int my_connect(int fd, const struct sockaddr *a, socklen_t l) {
  if (!is_loop(a)) { if (mode == 1) { errno = ENETUNREACH; return -1; } if (mode == 2) usleep(slow_ms * 1000); }
  return connect(fd, a, l);
}
static int my_connectx(int fd, const sa_endpoints_t *e, sae_associd_t as, unsigned int fl, const struct iovec *iov, unsigned int n, size_t *len, sae_connid_t *cid) {
  if (e && !is_loop(e->sae_dstaddr)) { if (mode == 1) { errno = ENETUNREACH; return -1; } if (mode == 2) usleep(slow_ms * 1000); }
  return connectx(fd, e, as, fl, iov, n, len, cid);
}
static ssize_t my_sendmsg(int fd, const struct msghdr *m, int fl) { if (mode == 2 && fd >= 0 && fd < 65536 && inet_fd[fd]) usleep(slow_ms * 1000); return sendmsg(fd, m, fl); }
static ssize_t my_sendto(int fd, const void *b, size_t n, int fl, const struct sockaddr *a, socklen_t l) { if (mode == 2 && fd >= 0 && fd < 65536 && inet_fd[fd]) usleep(slow_ms * 1000); return sendto(fd, b, n, fl, a, l); }
static ssize_t my_write(int fd, const void *b, size_t n) { if (mode == 2 && fd >= 0 && fd < 65536 && inet_fd[fd]) usleep(slow_ms * 1000); return write(fd, b, n); }
static ssize_t my_writev(int fd, const struct iovec *v, int c) { if (mode == 2 && fd >= 0 && fd < 65536 && inet_fd[fd]) usleep(slow_ms * 1000); return writev(fd, v, c); }
#include <sys/uio.h>
DYLD_INTERPOSE(my_socket, socket)
DYLD_INTERPOSE(my_close, close)
DYLD_INTERPOSE(my_connect, connect)
DYLD_INTERPOSE(my_connectx, connectx)
DYLD_INTERPOSE(my_sendmsg, sendmsg)
DYLD_INTERPOSE(my_sendto, sendto)
DYLD_INTERPOSE(my_write, write)
DYLD_INTERPOSE(my_writev, writev)
