// C interface of em_proxy (github.com/jkcoxson/em_proxy, MIT), written by hand to match
// the pinned commit in build-emproxy.sh.
#include <stdint.h>

/// Starts the WireGuard loopback on bind_addr (for example "127.0.0.1:51820"). 0 on success.
int start_emotional_damage(const char *bind_addr);
/// Stops the loopback.
void stop_emotional_damage(void);
