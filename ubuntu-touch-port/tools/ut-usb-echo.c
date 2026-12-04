/* One fixed-size round trip over the dedicated USB link. No file or shell access. */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>

static int transfer(int fd, unsigned char *buf, int writing)
{
    size_t i = 0;
    while (i < 32) {
        ssize_t n = writing ? write(fd, buf + i, 32 - i) : read(fd, buf + i, 32 - i);
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return -1;
        i += (size_t)n;
    }
    return 0;
}

int main(void)
{
    struct sockaddr_in local = {.sin_family = AF_INET, .sin_port = htons(49271)};
    struct sockaddr_in peer;
    socklen_t size = sizeof(peer);
    unsigned char challenge[32];
    int listener, client;
    signal(SIGPIPE, SIG_IGN);
    alarm(180);
    inet_pton(AF_INET, "192.168.247.2", &local.sin_addr);
    listener = socket(AF_INET, SOCK_STREAM, 0);
    if (listener < 0 || bind(listener, (void *)&local, sizeof(local)) || listen(listener, 1)) return 1;
    client = accept(listener, (void *)&peer, &size);
    if (client < 0 || ntohl(peer.sin_addr.s_addr) != 0xc0a8f701) return 2;
    alarm(8);
    if (transfer(client, challenge, 0) || transfer(client, challenge, 1)) return 3;
    close(client);
    close(listener);
    return 0;
}
