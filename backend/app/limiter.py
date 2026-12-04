"""Best-effort per-process login throttling for the classroom prototype.

Not distributed: use a managed rate limit / shared store before handling real users.
"""
from collections import defaultdict, deque
from threading import Lock
import time

_lock = Lock()
_attempts = defaultdict(deque)


def check_and_record(*keys):
    """Record a login attempt, or return a retry-after interval in seconds."""
    now = time.monotonic()
    limits = {'user': (8, 300), 'ip': (40, 300)}
    with _lock:
        for key in keys:
            kind = key.split(':', 1)[0]
            limit, window = limits[kind]
            q = _attempts[key]
            while q and q[0] <= now - window:
                q.popleft()
            if len(q) >= limit:
                return max(1, int(window - (now - q[0])) + 1)
        for key in keys:
            _attempts[key].append(now)
        # Evict old keys to avoid unbounded growth from arbitrary usernames.
        if len(_attempts) > 20000:
            stale = []
            for key, q in _attempts.items():
                window = limits[key.split(':', 1)[0]][1]
                while q and q[0] <= now - window:
                    q.popleft()
                if not q:
                    stale.append(key)
            for key in stale:
                _attempts.pop(key, None)
    return 0
