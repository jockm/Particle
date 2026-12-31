//act:build llvm && (macos || linux)

/* The UDP sockets of psim's devices, on 127.0.0.1. sockets_posix.act declares
 * these functions. An address is as it travels: its first byte is the lowest. */

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <stdint.h>
#include <string.h>
#include <sys/select.h>
#include <sys/socket.h>
#include <unistd.h>

/* A socket on 127.0.0.1 and the port, or any free one for 0; -1 when that
 * doesn't work */
int32_t action_psim_open(uint32_t port) {
    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) return -1;
    struct sockaddr_in at;
    memset(&at, 0, sizeof at);
    at.sin_family = AF_INET;
    at.sin_port = htons((uint16_t)port);
    at.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (fd >= FD_SETSIZE || bind(fd, (struct sockaddr *)&at, sizeof at) != 0) {
        close(fd);
        return -1;
    }
    /* What thinsrv sends at once while the cores are busy */
    int room = 1 << 20;
    setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &room, sizeof room);
    fcntl(fd, F_SETFD, FD_CLOEXEC);
    fcntl(fd, F_SETFL, O_NONBLOCK);
    return fd;
}

void action_psim_close(uint32_t fd) { close((int)fd); }

uint32_t action_psim_port(uint32_t fd) {
    struct sockaddr_in at;
    socklen_t size = sizeof at;
    return getsockname((int)fd, (struct sockaddr *)&at, &size) == 0 ? ntohs(at.sin_port) : 0;
}

void action_psim_send(uint32_t fd, uint32_t address, uint32_t port, const void *data, uint32_t size) {
    struct sockaddr_in to;
    memset(&to, 0, sizeof to);
    to.sin_family = AF_INET;
    to.sin_port = htons((uint16_t)port);
    to.sin_addr.s_addr = address;
    ssize_t n;
    do n = sendto((int)fd, data, size, 0, (struct sockaddr *)&to, sizeof to); while (n < 0 && errno == EINTR);
}

/* The bytes of a datagram that has come, or -1 when there is none. from gets
 * the address and the port of its sender. */
int32_t action_psim_receive(uint32_t fd, void *data, uint32_t size, uint32_t *from) {
    struct sockaddr_in at;
    socklen_t length = sizeof at;
    ssize_t n;
    /* A refused datagram, sent before, shows here as an error: go on */
    do n = recvfrom((int)fd, data, size, 0, (struct sockaddr *)&at, &length);
    while (n < 0 && (errno == EINTR || errno == ECONNREFUSED));
    if (n < 0) return -1;
    from[0] = at.sin_addr.s_addr;
    from[1] = ntohs(at.sin_port);
    return (int32_t)n;
}

/* Waits until something comes on one of the files, or for so many ms */
void action_psim_wait(const uint32_t *files, uint32_t count, uint32_t milliseconds) {
    fd_set set;
    FD_ZERO(&set);
    int most = -1;
    for (uint32_t i = 0; i < count; i++) {
        FD_SET((int)files[i], &set);
        if ((int)files[i] > most) most = (int)files[i];
    }
    struct timeval time = {milliseconds / 1000, (int)(milliseconds % 1000) * 1000};
    select(most + 1, &set, NULL, NULL, &time);
}
