"""Authentication throttling for local and serverless execution."""
from collections import defaultdict, deque
from hashlib import sha256
import os
from threading import Lock
import time

from fastapi import HTTPException
import psycopg

from .accounts import db
from .security import InvalidConfiguration

_lock = Lock()
_attempts = defaultdict(deque)


def check_and_record(*keys):
    if os.getenv('VERCEL') == '1' or os.getenv('ONELEDGER_SHARED_RATE_LIMIT') == '1':
        return _shared_check(keys)
    return _local_check(*keys)


def _shared_check(keys):
    hashed = {kind: sha256(value.encode('utf-8')).hexdigest()
              for kind, value in (key.split(':', 1) for key in keys)}
    try:
        with db() as connection:
            row = connection.execute(
                'SELECT oneledger_rate_private.check_and_record(%s, %s) AS retry',
                (hashed['ip'], hashed.get('user')),
            ).fetchone()
        return row['retry']
    except (psycopg.Error, InvalidConfiguration):
        raise HTTPException(status_code=503, detail='Authentication throttling unavailable') from None


def _local_check(*keys):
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
