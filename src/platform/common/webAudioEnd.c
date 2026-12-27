// How the render thread tells msc's loop that a sound has ended: a byte on a socket the loop reads, the way a
// thread of its own (fs.watch) reaches it. One byte stands for every end since the last one was heard.

#ifdef _WIN32
#include <winsock2.h>
#include <ws2tcpip.h>
typedef SOCKET Socket;
#else
#include <fcntl.h>
#include <sys/socket.h>
#include <unistd.h>
typedef int Socket;
#endif
#include "../bridge.h"
#include <stdatomic.h>

static Socket g_ends[2];   // read, written
static atomic_int g_open, g_told;

#ifdef _WIN32
static int openPair(void) {
	struct sockaddr_in at[2];
	WSADATA data;
	if (WSAStartup(MAKEWORD(2, 2), &data) != 0) return 0;
	for (int i = 0; i < 2; i++) {
		int size = sizeof at[i];
		at[i] = (struct sockaddr_in){ .sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK) };
		g_ends[i] = socket(AF_INET, SOCK_DGRAM, 0);
		if (g_ends[i] == INVALID_SOCKET || bind(g_ends[i], (struct sockaddr *)&at[i], size) != 0
			|| getsockname(g_ends[i], (struct sockaddr *)&at[i], &size) != 0) return 0;
	}
	for (int i = 0; i < 2; i++) if (connect(g_ends[i], (struct sockaddr *)&at[1 - i], sizeof at[i]) != 0) return 0;
	u_long on = 1;
	return ioctlsocket(g_ends[1], FIONBIO, &on) == 0;
}
#else
static int openPair(void) {
	if (socketpair(AF_UNIX, SOCK_STREAM, 0, g_ends) != 0) return 0;
	for (int i = 0; i < 2; i++) fcntl(g_ends[i], F_SETFD, FD_CLOEXEC);
	return fcntl(g_ends[1], F_SETFL, O_NONBLOCK) == 0;
}
#endif

int ionWebEndsSocket(void) {
	if (!atomic_load(&g_open)) {
		if (!openPair()) return -1;
		atomic_store(&g_open, 1);
	}
	return (int)g_ends[0];
}

void ionWebEndsTell(void) {
	if (atomic_load(&g_open) && !atomic_exchange(&g_told, 1)) send(g_ends[1], "", 1, 0);
}

void ionWebEndsHeard(void) { atomic_store(&g_told, 0); }
