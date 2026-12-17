#include <unistd.h>
#include <errno.h>
#include <stdio.h>

void pipe_write(const char *s, int len) {
    if (len > 0) {
        fwrite(s, 1, (size_t)len, stdout);
        fflush(stdout);
    }
}

int pipe_read_blocking(void) {
    unsigned char c;
    for (;;) {
        ssize_t n = read(STDIN_FILENO, &c, 1);
        if (n == 1) return (int)c;
        if (n == 0) return -2;
        if (errno == EINTR) continue;
        return -1;
    }
}
