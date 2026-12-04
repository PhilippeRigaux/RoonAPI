#ifndef C_ROON_DISCOVERY_H
#define C_ROON_DISCOVERY_H

#include <stddef.h>
#include <stdint.h>

typedef struct rd_socket_set rd_socket_set;

rd_socket_set *rd_open(int *error);
void rd_close(rd_socket_set *set);
int rd_network_changed(const rd_socket_set *set);

// Return zero when at least one datagram was sent, or a native socket error.
int rd_send_query(const rd_socket_set *set, const uint8_t *bytes, size_t length);

// Return 1 for a packet, 0 for a timeout or interrupted read, or -1 on failure.
// The sender buffer must have room for a 16-byte IPv4 address string.
int rd_receive(rd_socket_set *set, int timeout_ms, uint8_t *bytes, size_t capacity,
               size_t *length, char sender[16], int *error);

int rd_is_ipv4(const char *text);
int rd_is_local_ipv4(const rd_socket_set *set, const char *text);

#endif
