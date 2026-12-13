"""
BananaHub_Relay.py — Local SSE -> REST JSON bridge for GeminiKaitun.

Streams confirmed `event: buy_data` payloads from https://raw.banana-hub.xyz/events?key=
into an in-memory TTL cache and exposes a lightweight REST JSON API on RELAY_HOST:RELAY_PORT:
  - GET /health
  - GET /jobids?target=<TAG>&placeid=<OPT>&max_players=10&max_age=300
  - GET /names

Note on Cloudflare/Session expiry:
  Never automates anti-bot/CAPTCHA bypasses. On HTTP 401/403/503 or `loggedIn: false`,
  surfaces `CF_EXPIRED` or `SESSION_EXPIRED` via `/health` so the operator can refresh
  cookies in `.env` while Luau falls back cleanly to Tier-2 public servers.
"""

from __future__ import annotations

import json
import logging
import os
import signal
import sys
import threading
import time
from datetime import datetime, timezone
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Callable, Dict, Iterable, List, Optional, Tuple
from urllib.parse import parse_qs, urlparse

try:
    from dotenv import load_dotenv  # type: ignore
except ImportError:
    load_dotenv = None  # Fallback parser included below

try:
    from curl_cffi import requests as cf_requests  # type: ignore
except ImportError:
    cf_requests = None


BASE_URL = "https://raw.banana-hub.xyz"
DEFAULT_UA = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) "
    "AppleWebKit/537.36 (KHTML, like Gecko) "
    "Chrome/131.0.0.0 Safari/537.36"
)

logging.basicConfig(
    level=logging.INFO,
    format="[%(asctime)s] [%(levelname)s] %(message)s",
    datefmt="%H:%M:%S",
)
log = logging.getLogger("BananaHubRelay")


def load_env_file(env_path: Path) -> None:
    """Load .env variables safely without overwriting existing process env."""
    if load_dotenv is not None:
        if env_path.exists():
            load_dotenv(dotenv_path=env_path, override=False)
        return
    if not env_path.exists():
        return
    for raw_line in env_path.read_text(encoding="utf-8").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, val = line.split("=", 1)
        key = key.strip()
        val = val.strip().strip('"').strip("'")
        if key and key not in os.environ:
            os.environ[key] = val


def parse_iso_timestamp(value: Optional[str]) -> float:
    """Parse ISO-8601 UTC timestamp like 2026-12-13T15:27:37.288Z into Unix epoch."""
    if not value or not isinstance(value, str):
        return time.time()
    cleaned = value.strip()
    if cleaned.endswith("Z"):
        cleaned = cleaned[:-1] + "+00:00"
    try:
        dt = datetime.fromisoformat(cleaned)
        if dt.tzinfo is None:
            dt = dt.replace(tzinfo=timezone.utc)
        return dt.timestamp()
    except ValueError:
        return time.time()


def classify_event_name(name: str) -> str:
    """Map raw BananaHub event `name` to canonical GeminiKaitun target tags."""
    s = (name or "").strip().lower()
    if not s:
        return "UNKNOWN"
    if "rip_indra" in s or "indra" in s:
        return "RIP_INDRA"
    if "full moon" in s or "fullmoon" in s:
        return "FULL_MOON"
    if "dough king" in s:
        return "DOUGH_KING"
    if "soul reaper" in s:
        return "SOUL_REAPER"
    if "cake queen" in s:
        return "CAKE_QUEEN"
    if "pirate raid" in s or "castle" in s:
        return "PIRATE_RAID"
    if "darkbeard" in s:
        return "DARKBEARD"
    if "tyrant" in s:
        return "TYRANT_SKIES"
    if any(k in s for k in ("sword", "oroshi", "saishi", "shizu", "wando", "saddi", "shisui", "near4hours")):
        return "LEGENDARY_SWORD_DEALER"
    if "mirage" in s:
        return "MIRAGE_ISLAND"
    if any(k in s for k in ("snow white", "winter sky", "pure red", "haki")):
        return "HAKI_COLOR"
    if "cursed captain" in s:
        return "CURSED_CAPTAIN"
    if "cake prince" in s:
        return "CAKE_PRINCE"
    if "awakened" in s:
        upper = name.strip().upper().replace(" ", "_")
        return upper if upper.startswith("U30_AWAKENED:") else f"U30_AWAKENED:{name.strip()}"
    return name.strip().upper().replace(" ", "_")


def matches_target(entry: Dict[str, Any], target: str) -> bool:
    """Case-insensitive matching between canonical tag / substring and event entry."""
    t = (target or "").strip().upper()
    if not t or t == "ALL":
        return True
    tag = str(entry.get("tag") or "").upper()
    raw_name = str(entry.get("name") or "").upper()
    if tag == t:
        return True
    if t.startswith("U30_AWAKENED:") and tag.startswith("U30_AWAKENED"):
        suffix = t.split(":", 1)[1].strip()
        return not suffix or suffix in raw_name or suffix in tag
    if t in raw_name:
        return True
    # Substring fallback for specific haki colors or sword names
    if t == "HAKI_COLOR" and any(c in raw_name for c in ("SNOW WHITE", "WINTER SKY", "PURE RED")):
        return True
    if t == "LEGENDARY_SWORD_DEALER" and any(c in raw_name for c in ("OROSHI", "SAISHI", "SHIZU", "WANDO", "SADDI", "SHISUI", "SWORD", "NEAR4HOURS")):
        return True
    return False


class RelayStore:
    """Thread-safe TTL cache and health state for streamed BananaHub events."""

    def __init__(self, default_ttl: int = 300) -> None:
        self._lock = threading.RLock()
        self._default_ttl = max(30, default_ttl)
        self._entries: Dict[str, Dict[str, Any]] = {}
        self._observed_names: Dict[str, int] = {}
        self.status: str = "INITIALIZING"
        self.connected: bool = False
        self.logged_in: bool = False
        self.user: Optional[str] = None
        self.last_event_at: Optional[str] = None
        self.last_error: Optional[str] = None

    def set_auth_state(
        self,
        *,
        status: str,
        connected: bool,
        logged_in: bool,
        user: Optional[str] = None,
        error: Optional[str] = None,
    ) -> None:
        with self._lock:
            self.status = status
            self.connected = connected
            self.logged_in = logged_in
            if user is not None:
                self.user = user
            self.last_error = error

    def ingest_payload(self, raw_payload: Dict[str, Any], now_ts: Optional[float] = None) -> Optional[Dict[str, Any]]:
        """Normalize, deduplicate by jobid, and store a `buy_data` payload."""
        if not isinstance(raw_payload, dict):
            return None
        jobid = str(raw_payload.get("jobid") or "").strip()
        if not jobid:
            return None
        try:
            placeid = int(raw_payload.get("placeid") or 0)
        except (TypeError, ValueError):
            placeid = 0
        if placeid <= 0:
            return None
        try:
            players = int(raw_payload.get("Players") if raw_payload.get("Players") is not None else raw_payload.get("players", 0))
        except (TypeError, ValueError):
            players = 0

        name = str(raw_payload.get("name") or "").strip()
        created_at = str(raw_payload.get("createdAt") or "").strip()
        event_ts = parse_iso_timestamp(created_at)
        received_ts = now_ts if now_ts is not None else time.time()

        entry: Dict[str, Any] = {
            "_id": raw_payload.get("_id"),
            "Players": players,
            "jobid": jobid,
            "originalJobid": raw_payload.get("originalJobid"),
            "name": name,
            "tag": classify_event_name(name),
            "placeid": placeid,
            "createdAt": created_at or datetime.fromtimestamp(event_ts, tz=timezone.utc).isoformat(),
            "_eventTs": event_ts,
            "_receivedTs": received_ts,
        }

        with self._lock:
            self._entries[jobid] = entry
            if name:
                self._observed_names[name] = self._observed_names.get(name, 0) + 1
            self.last_event_at = datetime.fromtimestamp(received_ts, tz=timezone.utc).isoformat()
            self._prune_locked(received_ts)
        return entry

    def _prune_locked(self, now_ts: float) -> None:
        cutoff = now_ts - self._default_ttl
        expired = [
            jid
            for jid, item in self._entries.items()
            if max(float(item.get("_eventTs", 0.0)), float(item.get("_receivedTs", 0.0))) < cutoff
        ]
        for jid in expired:
            del self._entries[jid]

    def get_health(self, now_ts: Optional[float] = None) -> Dict[str, Any]:
        ts = now_ts if now_ts is not None else time.time()
        with self._lock:
            self._prune_locked(ts)
            return {
                "status": self.status,
                "connected": self.connected,
                "loggedIn": self.logged_in,
                "cachedCount": len(self._entries),
                "lastEventAt": self.last_event_at,
                "user": self.user,
                "error": self.last_error,
            }

    def query_jobids(
        self,
        *,
        target: str = "ALL",
        placeid: Optional[int] = None,
        max_players: int = 10,
        max_age: int = 300,
        now_ts: Optional[float] = None,
    ) -> List[Dict[str, Any]]:
        ts = now_ts if now_ts is not None else time.time()
        effective_age = max(1, min(max_age, self._default_ttl))
        with self._lock:
            self._prune_locked(ts)
            out: List[Dict[str, Any]] = []
            for item in self._entries.values():
                age = ts - float(item.get("_eventTs", ts))
                if age > effective_age:
                    continue
                if int(item.get("Players", 0)) > max_players:
                    continue
                if placeid is not None and int(item.get("placeid", 0)) != placeid:
                    continue
                if not matches_target(item, target):
                    continue
                out.append({
                    "_id": item["_id"],
                    "Players": item["Players"],
                    "jobid": item["jobid"],
                    "originalJobid": item["originalJobid"],
                    "name": item["name"],
                    "tag": item["tag"],
                    "placeid": item["placeid"],
                    "createdAt": item["createdAt"],
                    "ageSeconds": max(0, int(age)),
                })
            out.sort(key=lambda x: x["createdAt"], reverse=True)
            return out

    def get_names(self) -> Dict[str, Any]:
        with self._lock:
            ordered = sorted(self._observed_names.items(), key=lambda kv: (-kv[1], kv[0]))
            return {
                "names": [{"name": k, "tag": classify_event_name(k), "count": v} for k, v in ordered],
                "totalUnique": len(ordered),
            }


def parse_sse_lines(lines: Iterable[str]) -> Iterable[Tuple[str, str]]:
    """Incremental SSE parser yielding (event_name, data_string) tuples."""
    event_name = "message"
    data_lines: List[str] = []
    for raw in lines:
        line = raw.rstrip("\r\n")
        if line == "":
            if data_lines:
                yield event_name, "\n".join(data_lines)
            event_name = "message"
            data_lines = []
            continue
        if line.startswith(":"):
            continue
        if ":" in line:
            field, value = line.split(":", 1)
            if value.startswith(" "):
                value = value[1:]
        else:
            field, value = line, ""
        if field == "event":
            event_name = value.strip() or "message"
        elif field == "data":
            data_lines.append(value)
    if data_lines:
        yield event_name, "\n".join(data_lines)


class BananaHubClient:
    """Background SSE consumer for raw.banana-hub.xyz."""

    def __init__(
        self,
        store: RelayStore,
        *,
        session_cookie: str,
        cf_clearance: str,
        user_agent: str,
        api_key: str,
        stop_event: threading.Event,
    ) -> None:
        self.store = store
        self.session_cookie = session_cookie
        self.cf_clearance = cf_clearance
        self.user_agent = user_agent or DEFAULT_UA
        self.api_key = api_key
        self.stop_event = stop_event

    def _build_headers(self, accept: str) -> Dict[str, str]:
        cookie_parts: List[str] = []
        if self.cf_clearance:
            cookie_parts.append(f"cf_clearance={self.cf_clearance}")
        if self.session_cookie:
            cookie_parts.append(f"session={self.session_cookie}")
        headers = {
            "Accept": accept,
            "Referer": f"{BASE_URL}/",
            "Origin": BASE_URL,
            "User-Agent": self.user_agent,
        }
        if cookie_parts:
            headers["Cookie"] = "; ".join(cookie_parts)
        return headers

    def check_auth(self, session: Any) -> bool:
        """Verify /api/me before opening SSE and surface exact expiry states."""
        if not self.session_cookie:
            self.store.set_auth_state(
                status="SESSION_EXPIRED",
                connected=False,
                logged_in=False,
                error="Missing BANANA_SESSION in .env",
            )
            return False
        try:
            resp = session.get(
                f"{BASE_URL}/api/me",
                headers=self._build_headers("application/json"),
                timeout=15,
            )
        except Exception as exc:
            self.store.set_auth_state(
                status="NETWORK_ERROR",
                connected=False,
                logged_in=False,
                error=str(exc),
            )
            return False

        if resp.status_code in (403, 503):
            self.store.set_auth_state(
                status="CF_EXPIRED",
                connected=False,
                logged_in=False,
                error=f"Cloudflare clearance rejected (HTTP {resp.status_code}); update BANANA_CF_CLEARANCE in .env",
            )
            return False
        if resp.status_code == 401:
            self.store.set_auth_state(
                status="SESSION_EXPIRED",
                connected=False,
                logged_in=False,
                error="Session rejected (HTTP 401); update BANANA_SESSION in .env",
            )
            return False
        if resp.status_code != 200:
            self.store.set_auth_state(
                status="UPSTREAM_ERROR",
                connected=False,
                logged_in=False,
                error=f"/api/me returned HTTP {resp.status_code}",
            )
            return False

        try:
            data = resp.json()
        except Exception:
            self.store.set_auth_state(
                status="CF_EXPIRED",
                connected=False,
                logged_in=False,
                error="Non-JSON response from /api/me (likely Cloudflare interstitial)",
            )
            return False

        if not data.get("loggedIn"):
            self.store.set_auth_state(
                status="SESSION_EXPIRED",
                connected=False,
                logged_in=False,
                user=data.get("name"),
                error="loggedIn=false; refresh BANANA_SESSION in .env",
            )
            return False

        self.store.set_auth_state(
            status="AUTH_OK",
            connected=False,
            logged_in=True,
            user=str(data.get("name") or ""),
            error=None,
        )
        return True

    def run_forever(self) -> None:
        if cf_requests is None:
            self.store.set_auth_state(
                status="MISSING_DEPENDENCY",
                connected=False,
                logged_in=False,
                error="curl_cffi not installed; run: pip install -r requirements.txt",
            )
            log.error("curl_cffi is not installed. Run: pip install -r requirements.txt")
            return

        backoff = 2.0
        while not self.stop_event.is_set():
            try:
                with cf_requests.Session(impersonate="chrome") as session:
                    if not self.check_auth(session):
                        log.warning("Auth check failed: %s (%s)", self.store.status, self.store.last_error)
                        self.stop_event.wait(min(backoff, 30.0))
                        backoff = min(backoff * 2.0, 30.0)
                        continue

                    stream_url = f"{BASE_URL}/events?key={self.api_key}"
                    resp = session.get(
                        stream_url,
                        headers=self._build_headers("text/event-stream"),
                        stream=True,
                        timeout=60,
                    )
                    if resp.status_code in (403, 503):
                        self.store.set_auth_state(
                            status="CF_EXPIRED",
                            connected=False,
                            logged_in=False,
                            error=f"SSE HTTP {resp.status_code}; refresh BANANA_CF_CLEARANCE in .env",
                        )
                        self.stop_event.wait(min(backoff, 30.0))
                        backoff = min(backoff * 2.0, 30.0)
                        continue
                    if resp.status_code == 401:
                        self.store.set_auth_state(
                            status="SESSION_EXPIRED",
                            connected=False,
                            logged_in=False,
                            error="SSE HTTP 401; refresh BANANA_SESSION in .env",
                        )
                        self.stop_event.wait(min(backoff, 30.0))
                        backoff = min(backoff * 2.0, 30.0)
                        continue
                    if resp.status_code != 200:
                        self.store.set_auth_state(
                            status="UPSTREAM_ERROR",
                            connected=False,
                            logged_in=True,
                            error=f"SSE returned HTTP {resp.status_code}",
                        )
                        self.stop_event.wait(min(backoff, 30.0))
                        backoff = min(backoff * 2.0, 30.0)
                        continue

                    backoff = 2.0
                    self.store.set_auth_state(
                        status="OK",
                        connected=True,
                        logged_in=True,
                        user=self.store.user,
                        error=None,
                    )
                    log.info("Connected to BananaHub SSE as user=%s", self.store.user or "unknown")

                    line_iter = (
                        chunk.decode("utf-8", errors="replace") if isinstance(chunk, (bytes, bytearray)) else str(chunk)
                        for chunk in resp.iter_lines()
                    )
                    for event_name, data_str in parse_sse_lines(line_iter):
                        if self.stop_event.is_set():
                            break
                        if event_name not in ("buy_data", "message"):
                            continue
                        try:
                            payload = json.loads(data_str)
                        except json.JSONDecodeError:
                            continue
                        entry = self.store.ingest_payload(payload)
                        if entry:
                            log.debug("Event [%s] %s (%s) place=%s", entry["tag"], entry["name"], entry["jobid"], entry["placeid"])

                    # Stream closed cleanly — verify auth and reconnect
                    self.store.set_auth_state(
                        status="RECONNECTING",
                        connected=False,
                        logged_in=self.store.logged_in,
                        user=self.store.user,
                        error="SSE stream closed; reconnecting",
                    )
            except Exception as exc:
                self.store.set_auth_state(
                    status="RECONNECTING",
                    connected=False,
                    logged_in=self.store.logged_in,
                    user=self.store.user,
                    error=str(exc),
                )
                log.warning("SSE loop error: %s", exc)

            self.stop_event.wait(min(backoff, 30.0))
            backoff = min(backoff * 2.0, 30.0)


def make_handler(store: RelayStore) -> type[BaseHTTPRequestHandler]:
    """Create HTTP handler class bound to a RelayStore instance."""

    class RelayHTTPHandler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def log_message(self, format: str, *args: Any) -> None:
            log.debug("HTTP %s - %s", self.address_string(), format % args)

        def _send_json(self, code: int, payload: Any) -> None:
            body = json.dumps(payload, separators=(",", ":")).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Access-Control-Allow-Origin", "*")
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self) -> None:  # noqa: N802
            parsed = urlparse(self.path)
            qs = parse_qs(parsed.query)

            if parsed.path == "/health":
                self._send_json(HTTPStatus.OK, store.get_health())
                return

            if parsed.path == "/names":
                self._send_json(HTTPStatus.OK, store.get_names())
                return

            if parsed.path == "/jobids":
                target = (qs.get("target", ["ALL"])[0] or "ALL").strip()
                placeid_raw = (qs.get("placeid", [""])[0] or "").strip()
                placeid: Optional[int] = None
                if placeid_raw:
                    try:
                        val = int(placeid_raw)
                        if val > 0:
                            placeid = val
                    except ValueError:
                        self._send_json(HTTPStatus.BAD_REQUEST, {"error": "Invalid placeid"})
                        return
                try:
                    max_players = max(1, int(qs.get("max_players", ["10"])[0]))
                except ValueError:
                    max_players = 10
                try:
                    max_age = max(1, int(qs.get("max_age", ["300"])[0]))
                except ValueError:
                    max_age = 300

                results = store.query_jobids(
                    target=target,
                    placeid=placeid,
                    max_players=max_players,
                    max_age=max_age,
                )
                self._send_json(HTTPStatus.OK, results)
                return

            self._send_json(HTTPStatus.NOT_FOUND, {"error": "Not found"})

    return RelayHTTPHandler


def create_server(host: str, port: int, store: RelayStore) -> ThreadingHTTPServer:
    ThreadingHTTPServer.allow_reuse_address = True
    return ThreadingHTTPServer((host, port), make_handler(store))


def main() -> int:
    env_path = Path(__file__).resolve().parent / ".env"
    load_env_file(env_path)

    host = os.environ.get("RELAY_HOST", "0.0.0.0").strip() or "0.0.0.0"
    port = int(os.environ.get("RELAY_PORT", "8765"))
    ttl = int(os.environ.get("MAX_EVENT_AGE_SECONDS", "300"))
    session_cookie = os.environ.get("BANANA_SESSION", "").strip()
    cf_clearance = os.environ.get("BANANA_CF_CLEARANCE", "").strip()
    user_agent = os.environ.get("BANANA_UA", DEFAULT_UA).strip() or DEFAULT_UA
    api_key = os.environ.get("BANANA_KEY", "").strip()

    store = RelayStore(default_ttl=ttl)
    stop_event = threading.Event()

    client = BananaHubClient(
        store,
        session_cookie=session_cookie,
        cf_clearance=cf_clearance,
        user_agent=user_agent,
        api_key=api_key,
        stop_event=stop_event,
    )
    sse_thread = threading.Thread(target=client.run_forever, name="BananaHubSSE", daemon=True)
    sse_thread.start()

    server = create_server(host, port, store)
    log.info("BananaHub Relay listening on http://%s:%d", host, port)

    def _shutdown(signum: int, _frame: Any) -> None:
        log.info("Shutting down relay (signal %s)...", signum)
        stop_event.set()
        threading.Thread(target=server.shutdown, daemon=True).start()

    signal.signal(signal.SIGINT, _shutdown)
    signal.signal(signal.SIGTERM, _shutdown)

    try:
        server.serve_forever()
    finally:
        stop_event.set()
        server.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
