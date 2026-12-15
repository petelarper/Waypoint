"""Holds the connections to the iPhone: one for location, one for screenshots.

Location is sent once a second over a single open connection, so speed changes and
pauses apply immediately and a dropped connection is noticed and reopened.
"""
import asyncio, bisect, math, threading, time

_loop = asyncio.new_event_loop()
threading.Thread(target=_loop.run_forever, daemon=True).start()


def pick_tunnel(tunnels, udid=""):
    """Choose a device and address from the tunnel service's listing, USB before Wi-Fi."""
    found = [(str(e.get("interface", "")).endswith("-Network"), key, e)
             for key, entries in (tunnels or {}).items() if not udid or key == udid
             for e in entries]
    if not found:
        return None
    wifi, key, entry = min(found, key=lambda item: item[0])
    return {"udid": key, "address": (entry.get("tunnel-address"), entry.get("tunnel-port")),
            "wifi": wifi}


class Link:
    """A lazily opened developer connection with one service on it."""

    def __init__(self, service, find):
        self.service, self.find = service, find
        self.open_items, self.client, self.lock = [], None, None

    async def _open(self, chosen):
        from pymobiledevice3.remote.remote_service_discovery import RemoteServiceDiscoveryService
        from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider
        if not chosen:
            raise RuntimeError("No iPhone found. Plug it in by USB, unlock it, then press Reconnect.")
        rsd = RemoteServiceDiscoveryService(chosen["address"])
        await rsd.connect()
        self.open_items.append(rsd)
        dvt = DvtProvider(rsd)
        opened = await dvt.__aenter__()
        self.open_items.append(dvt)
        client = self.service()(opened)
        self.client = await client.__aenter__()
        self.open_items.append(client)

    async def close(self):
        self.client = None
        while self.open_items:
            item = self.open_items.pop()
            try:
                closing = item.__aexit__(None, None, None) if hasattr(item, "__aexit__") else item.close()
                await asyncio.wait_for(closing, 5)
            except Exception:
                pass

    async def call(self, method, *args):
        self.lock = self.lock or asyncio.Lock()
        async with self.lock:
            try:
                if self.client is None:
                    # Setting up the phone can be slow, so it is outside the connection timeout.
                    chosen = await asyncio.get_running_loop().run_in_executor(None, self.find)
                    await asyncio.wait_for(self._open(chosen), 30)
                return await asyncio.wait_for(getattr(self.client, method)(*args), 15)
            except asyncio.TimeoutError:
                await self.close()
                raise RuntimeError("The iPhone did not answer. Unlock it, turn off any VPN on this Mac, "
                                   "then press Reconnect phone.")
            except BaseException:
                await self.close()  # reconnect next time
                raise


def _location_service():
    from pymobiledevice3.services.dvt.instruments.location_simulation import LocationSimulation
    return LocationSimulation


def _screen_service():
    from pymobiledevice3.services.dvt.instruments.screenshot import Screenshot
    return Screenshot


def meters(a, b):
    p1, p2 = math.radians(a[0]), math.radians(b[0])
    h = (math.sin((p2 - p1) / 2) ** 2
         + math.cos(p1) * math.cos(p2) * math.sin(math.radians(b[1] - a[1]) / 2) ** 2)
    return 2 * 6371000 * math.asin(math.sqrt(h))


class Route:
    """Position along a path, advanced by whatever the current speed is."""

    def __init__(self, points, speed, laps=1):
        if len(points) < 2:
            raise ValueError("A route needs at least two points")
        if not 1 <= laps <= 100:
            raise ValueError("Laps must be between 1 and 100")
        self.laps = laps
        if laps > 1:
            closed = points + ([points[0]] if points[-1] != points[0] else [])
            points = closed + closed[1:] * (laps - 1)
        self.points = points
        self.marks = [0.0]
        for a, b in zip(points, points[1:]):
            self.marks.append(self.marks[-1] + meters(a, b))
        self.total = self.marks[-1]
        self.done = 0.0
        self.paused = False
        self.set_speed(speed)

    def set_speed(self, speed):
        if not 0 < speed <= 1000:
            raise ValueError("Speed must be between 0 and 1000 km/h")
        self.speed = speed

    def advance(self, seconds):
        if not self.paused:
            self.done = min(self.total, self.done + self.speed / 3.6 * seconds)

    def position(self):
        i = bisect.bisect_left(self.marks, self.done, 1, len(self.marks) - 1)
        a, b, length = self.points[i - 1], self.points[i], self.marks[i] - self.marks[i - 1]
        f = (self.done - self.marks[i - 1]) / length if length else 1.0
        return (a[0] + (b[0] - a[0]) * f, a[1] + (b[1] - a[1]) * f)

    def status(self):
        arrived = self.done >= self.total
        lap = min(self.laps, int(self.done / self.total * self.laps) + 1) if self.total else 1
        return {"state": "done" if arrived else "paused" if self.paused else "running",
                "done": self.done, "total": self.total, "speed": self.speed,
                "left": (self.total - self.done) / (self.speed / 3.6), "lap": lap, "laps": self.laps,
                "pos": self.position()}


async def _read_info(udid):
    """Name, model, iOS version, battery and storage, read over USB or Wi-Fi."""
    from pymobiledevice3.lockdown import create_using_usbmux
    phone = await create_using_usbmux(serial=udid)
    try:
        async def get(domain=None):
            try:
                return await phone.get_value(domain=domain) or {}
            except Exception:
                return {}  # show what we can
        main = await get()
        battery = await get("com.apple.mobile.battery")
        disk = await get("com.apple.disk_usage")
        return {"name": main.get("DeviceName"), "model": phone.display_name or main.get("ProductType"),
                "ios": main.get("ProductVersion"), "battery": battery.get("BatteryCurrentCapacity"),
                "charging": bool(battery.get("BatteryIsCharging")),
                "free": disk.get("TotalDataAvailable"), "size": disk.get("TotalDiskCapacity")}
    finally:
        await phone.close()


class Device:
    def __init__(self, find):
        self.location = Link(_location_service, find)
        self.screen = Link(_screen_service, find)
        self.point = None   # fixed location being held
        self.route = None
        self.error = ""     # why the last automatic send failed
        self.last = time.monotonic()
        self.gate = None    # keeps set/clear and the once-a-second send from overlapping
        asyncio.run_coroutine_threadsafe(self._ticker(), _loop)

    def _run(self, coro):
        return asyncio.run_coroutine_threadsafe(coro, _loop).result()

    async def _ticker(self):
        self.gate = self.gate or asyncio.Lock()
        while True:
            await asyncio.sleep(1)
            async with self.gate:
                now = time.monotonic()
                step, self.last = min(now - self.last, 5), now  # no jumps after the Mac sleeps
                if self.route and not self.error:
                    self.route.advance(step)
                target = self.route.position() if self.route else self.point
                if target:
                    try:
                        await self.location.call("set", *target)
                        self.error = ""
                    except Exception as e:
                        self.error = str(e) or type(e).__name__

    async def _start(self, point, route):
        self.gate = self.gate or asyncio.Lock()
        async with self.gate:
            # Raises if the phone refuses, so the app never reports a false success.
            await self.location.call("set", *(route.position() if route else point))
            self.point, self.route, self.error, self.last = point, route, "", time.monotonic()

    async def _clear(self):
        self.gate = self.gate or asyncio.Lock()
        async with self.gate:
            self.point, self.route, self.error = None, None, ""
            await self.location.call("clear")

    async def _reset(self):
        self.gate = self.gate or asyncio.Lock()
        async with self.gate:
            await self.location.close()
            await self.screen.close()

    def set_point(self, point):
        self._run(self._start(point, None))

    def start_route(self, points, speed, laps):
        self._run(self._start(None, Route(points, speed, laps)))

    def pause(self, paused):
        if not self.route:
            raise RuntimeError("No route is running")
        self.route.paused = paused

    def set_speed(self, speed):
        if self.route:
            self.route.set_speed(speed)

    def clear(self):
        self._run(self._clear())

    def reset(self):
        self._run(self._reset())

    def holding(self):
        return bool(self.point or self.route)

    def grab(self):
        return self._run(self.screen.call("get_screenshot"))

    def info(self, udid):
        return self._run(asyncio.wait_for(_read_info(udid), 15))

    def status(self):
        route = self.route
        return {"holding": self.holding(), "error": self.error, "route": route.status() if route else None}
