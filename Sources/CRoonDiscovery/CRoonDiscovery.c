#include "CRoonDiscovery.h"

#include <stdlib.h>
#include <string.h>

#ifdef _WIN32
#ifndef _WIN32_WINNT
#define _WIN32_WINNT 0x0600
#endif
#include <winsock2.h>
#include <ws2tcpip.h>
#include <iphlpapi.h>
typedef SOCKET rd_socket;
typedef WSAPOLLFD rd_pollfd;
typedef ULONG rd_poll_count;
typedef int rd_socklen;
#define RD_INVALID_SOCKET INVALID_SOCKET
#define RD_INTERRUPTED WSAEINTR
#define RD_WOULD_BLOCK WSAEWOULDBLOCK
#define RD_NO_MEMORY WSA_NOT_ENOUGH_MEMORY
#define RD_UNREACHABLE WSAENETUNREACH
#define rd_socket_error WSAGetLastError
#define rd_close_socket closesocket
#define rd_poll WSAPoll
#else
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <poll.h>
#include <sys/socket.h>
#include <unistd.h>
typedef int rd_socket;
typedef struct pollfd rd_pollfd;
typedef nfds_t rd_poll_count;
typedef socklen_t rd_socklen;
#define RD_INVALID_SOCKET (-1)
#define RD_INTERRUPTED EINTR
#define RD_WOULD_BLOCK EAGAIN
#define RD_NO_MEMORY ENOMEM
#define RD_UNREACHABLE ENETUNREACH
#define rd_socket_error() errno
#define rd_close_socket close
#define rd_poll poll
#endif

#define RD_PORT 9003
#define RD_MULTICAST "239.255.90.90"

typedef struct {
    struct in_addr address;
    struct in_addr broadcast;
    int sender;
} rd_interface;

struct rd_socket_set {
    rd_pollfd *pollfds;
    rd_interface *interfaces;
    size_t count;
    size_t capacity;
    uint64_t interface_signature;
};

static struct sockaddr_in rd_address(struct in_addr ip, uint16_t port)
{
    struct sockaddr_in address = {0};
#ifdef __APPLE__
    address.sin_len = sizeof(address);
#endif
    address.sin_family = AF_INET;
    address.sin_port = htons(port);
    address.sin_addr = ip;
    return address;
}

static rd_socket rd_bind(struct in_addr ip, uint16_t port)
{
    rd_socket fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (fd == RD_INVALID_SOCKET) {
        return fd;
    }

    int enabled = 1;
    if (port == RD_PORT) {
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, (const char *)&enabled, sizeof(enabled));
#ifdef SO_REUSEPORT
        setsockopt(fd, SOL_SOCKET, SO_REUSEPORT, (const char *)&enabled, sizeof(enabled));
#endif
    }
    struct sockaddr_in address = rd_address(ip, port);
    if (bind(fd, (const struct sockaddr *)&address, sizeof(address)) != 0) {
        rd_close_socket(fd);
        return RD_INVALID_SOCKET;
    }

#ifdef _WIN32
    u_long nonblocking = 1;
    int result = ioctlsocket(fd, FIONBIO, &nonblocking);
#else
    int result = fcntl(fd, F_SETFL, O_NONBLOCK);
#endif
    if (result != 0) {
        rd_close_socket(fd);
        return RD_INVALID_SOCKET;
    }

    return fd;
}

static int rd_append(rd_socket_set *set, rd_socket fd, rd_interface entry)
{
    if (set->count == set->capacity) {
        size_t capacity = set->capacity ? set->capacity * 2 : 8;
        rd_pollfd *pollfds = realloc(set->pollfds, capacity * sizeof(*set->pollfds));
        if (!pollfds) {
            return 0;
        }
        set->pollfds = pollfds;
        rd_interface *interfaces = realloc(set->interfaces, capacity * sizeof(*set->interfaces));
        if (!interfaces) {
            return 0;
        }
        set->interfaces = interfaces;
        set->capacity = capacity;
    }

    set->pollfds[set->count] = (rd_pollfd){.fd = fd, .events = POLLIN};
    set->interfaces[set->count++] = entry;
    return 1;
}

static int rd_add_interface(rd_socket_set *set, rd_socket listener, struct in_addr ip,
                            struct in_addr broadcast)
{
    for (size_t i = 0; i < set->count; ++i) {
        if (set->interfaces[i].sender && set->interfaces[i].address.s_addr == ip.s_addr) {
            return 1;
        }
    }

    rd_socket fd = rd_bind(ip, 0);
    if (fd == RD_INVALID_SOCKET) {
        return 1;
    }

    int enabled = 1;
#ifdef _WIN32
    DWORD ttl = 1;
#else
    unsigned char ttl = 1;
#endif
    setsockopt(fd, SOL_SOCKET, SO_BROADCAST, (const char *)&enabled, sizeof(enabled));
    setsockopt(fd, IPPROTO_IP, IP_MULTICAST_TTL, (const char *)&ttl, sizeof(ttl));
    if (ip.s_addr != INADDR_ANY) {
        setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, (const char *)&ip, sizeof(ip));
    }
    if (listener != RD_INVALID_SOCKET) {
        struct ip_mreq membership = {.imr_interface = ip};
        inet_pton(AF_INET, RD_MULTICAST, &membership.imr_multiaddr);
        setsockopt(listener, IPPROTO_IP, IP_ADD_MEMBERSHIP, (const char *)&membership, sizeof(membership));
    }

    if (!rd_append(set, fd, (rd_interface){.address = ip, .broadcast = broadcast, .sender = 1})) {
        rd_close_socket(fd);
        return 0;
    }
    return 1;
}

// Order-independent signature of active IPv4 addresses and their broadcast networks.
// Passing a null set only enumerates addresses, without opening new sockets.
static int rd_record_interface(rd_socket_set *set, rd_socket listener, struct in_addr ip,
                               struct in_addr broadcast, uint64_t *signature)
{
    uint64_t value = ((uint64_t)ip.s_addr << 32) | broadcast.s_addr;
    value ^= value >> 30;
    value *= UINT64_C(0xbf58476d1ce4e5b9);
    value ^= value >> 27;
    *signature += value;
    return !set || rd_add_interface(set, listener, ip, broadcast);
}

static int rd_network_interfaces(rd_socket_set *set, rd_socket listener, uint64_t *signature)
{
    int success = 1;
#ifdef _WIN32
    const ULONG flags = GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST | GAA_FLAG_SKIP_DNS_SERVER;
    ULONG size = 0;
    if (GetAdaptersAddresses(AF_INET, flags, NULL, NULL, &size) != ERROR_BUFFER_OVERFLOW) {
        return 1;
    }
    IP_ADAPTER_ADDRESSES *adapters = malloc(size);
    if (!adapters) {
        return 0;
    }
    if (GetAdaptersAddresses(AF_INET, flags, NULL, adapters, &size) == NO_ERROR) {
        for (const IP_ADAPTER_ADDRESSES *adapter = adapters; success && adapter; adapter = adapter->Next) {
            if (adapter->OperStatus != IfOperStatusUp) {
                continue;
            }
            for (const IP_ADAPTER_UNICAST_ADDRESS *entry = adapter->FirstUnicastAddress;
                 success && entry; entry = entry->Next) {
                if (!entry->Address.lpSockaddr || entry->Address.lpSockaddr->sa_family != AF_INET) {
                    continue;
                }
                struct in_addr ip = ((const struct sockaddr_in *)entry->Address.lpSockaddr)->sin_addr;
                struct in_addr broadcast = {0};
                unsigned length = entry->OnLinkPrefixLength;
                if (length > 0 && length < 31) {
                    uint32_t host_mask = UINT32_MAX >> length;
                    broadcast.s_addr = ip.s_addr | htonl(host_mask);
                }
                success = rd_record_interface(set, listener, ip, broadcast, signature);
            }
        }
    }
    free(adapters);
#else
    struct ifaddrs *interfaces = NULL;
    if (getifaddrs(&interfaces) != 0) {
        return 1;
    }
    for (const struct ifaddrs *entry = interfaces; success && entry; entry = entry->ifa_next) {
        if (!entry->ifa_addr || entry->ifa_addr->sa_family != AF_INET || !(entry->ifa_flags & IFF_UP)) {
            continue;
        }
        struct in_addr ip = ((const struct sockaddr_in *)entry->ifa_addr)->sin_addr;
        struct in_addr broadcast = {0};
        if ((entry->ifa_flags & IFF_BROADCAST) && entry->ifa_broadaddr &&
            entry->ifa_broadaddr->sa_family == AF_INET) {
            broadcast = ((const struct sockaddr_in *)entry->ifa_broadaddr)->sin_addr;
        }
        success = rd_record_interface(set, listener, ip, broadcast, signature);
    }
    freeifaddrs(interfaces);
#endif
    return success;
}

rd_socket_set *rd_open(int *error)
{
#ifdef _WIN32
    WSADATA data;
    *error = WSAStartup(MAKEWORD(2, 2), &data);
    if (*error != 0) {
        return NULL;
    }
#endif

    rd_socket_set *set = calloc(1, sizeof(*set));
    if (!set) {
        *error = RD_NO_MEMORY;
#ifdef _WIN32
        WSACleanup();
#endif
        return NULL;
    }

    // A listener for replies addressed to the SOOD port is optional. Reply
    // datagrams can also be sent directly to the ephemeral sending sockets.
    struct in_addr any = {0};
    rd_socket listener = rd_bind(any, RD_PORT);
    if (listener != RD_INVALID_SOCKET && !rd_append(set, listener, (rd_interface){0})) {
        rd_close_socket(listener);
        listener = RD_INVALID_SOCKET;
    }

    struct in_addr limited_broadcast = {.s_addr = INADDR_BROADCAST};
    struct in_addr loopback = {.s_addr = htonl(INADDR_LOOPBACK)};
    if (!rd_add_interface(set, listener, any, limited_broadcast) ||
        !rd_network_interfaces(set, listener, &set->interface_signature) ||
        !rd_add_interface(set, listener, loopback, any)) {
        *error = RD_NO_MEMORY;
        rd_close(set);
        return NULL;
    }

    if (set->count == (listener == RD_INVALID_SOCKET ? 0u : 1u)) {
        *error = RD_UNREACHABLE;
        rd_close(set);
        return NULL;
    }
    return set;
}

int rd_network_changed(const rd_socket_set *set)
{
    uint64_t signature = 0;
    return rd_network_interfaces(NULL, RD_INVALID_SOCKET, &signature) && signature != set->interface_signature;
}

void rd_close(rd_socket_set *set)
{
    for (size_t i = 0; i < set->count; ++i) {
        rd_close_socket(set->pollfds[i].fd);
    }
    free(set->pollfds);
    free(set->interfaces);
    free(set);
#ifdef _WIN32
    WSACleanup();
#endif
}

static int rd_send(rd_socket fd, struct in_addr ip, const uint8_t *bytes, size_t length)
{
    struct sockaddr_in address = rd_address(ip, RD_PORT);
    return sendto(fd, (const char *)bytes, (int)length, 0,
                  (const struct sockaddr *)&address, sizeof(address)) >= 0 ? 0 : rd_socket_error();
}

int rd_send_query(const rd_socket_set *set, const uint8_t *bytes, size_t length)
{
    struct in_addr multicast = {0};
    inet_pton(AF_INET, RD_MULTICAST, &multicast);
    int sent = 0;
    int error = RD_UNREACHABLE;
    for (size_t i = 0; i < set->count; ++i) {
        rd_interface entry = set->interfaces[i];
        if (!entry.sender) {
            continue;
        }
        rd_socket fd = set->pollfds[i].fd;
        error = rd_send(fd, multicast, bytes, length);
        sent |= error == 0;
        if (entry.broadcast.s_addr != INADDR_ANY) {
            error = rd_send(fd, entry.broadcast, bytes, length);
            sent |= error == 0;
        }
        if (entry.address.s_addr == htonl(INADDR_LOOPBACK)) {
            error = rd_send(fd, entry.address, bytes, length);
            sent |= error == 0;
        }
    }
    return sent ? 0 : error;
}

int rd_receive(rd_socket_set *set, int timeout_ms, uint8_t *bytes, size_t capacity,
               size_t *length, char sender[16], int *error)
{
    int ready = rd_poll(set->pollfds, (rd_poll_count)set->count, timeout_ms);
    if (ready <= 0) {
        if (ready < 0 && (*error = rd_socket_error()) != RD_INTERRUPTED) {
            return -1;
        }
        return 0;
    }

    for (size_t i = 0; i < set->count; ++i) {
        if (!(set->pollfds[i].revents & (POLLIN | POLLERR))) {
            continue;
        }
        struct sockaddr_in source = {0};
        rd_socklen source_length = sizeof(source);
        int size = (int)recvfrom(set->pollfds[i].fd, (char *)bytes, (int)capacity, 0,
                                 (struct sockaddr *)&source, &source_length);
        if (size >= 0) {
            if (!inet_ntop(AF_INET, &source.sin_addr, sender, 16)) {
                continue;
            }
            *length = (size_t)size;
            return 1;
        }

        *error = rd_socket_error();
        if (*error == RD_INTERRUPTED || *error == RD_WOULD_BLOCK
#ifdef _WIN32
            || *error == WSAECONNRESET
#else
            || *error == EWOULDBLOCK || *error == ECONNREFUSED
#endif
        ) {
            continue;
        }
        return -1;
    }
    return 0;
}

int rd_is_ipv4(const char *text)
{
    struct in_addr address = {0};
    return inet_pton(AF_INET, text, &address) == 1;
}

int rd_is_local_ipv4(const rd_socket_set *set, const char *text)
{
    struct in_addr address = {0};
    if (inet_pton(AF_INET, text, &address) != 1 || address.s_addr == INADDR_ANY) {
        return 0;
    }
    for (size_t i = 0; i < set->count; ++i) {
        if (set->interfaces[i].address.s_addr == address.s_addr) {
            return 1;
        }
    }
    return 0;
}
