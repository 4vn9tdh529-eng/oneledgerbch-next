"""Employee onboarding, scoped approvals, and single-use account recovery.

This module stores only hashed passwords and hashed recovery tokens.
No mail service is configured: admins must deliver recovery links privately.
"""
import hashlib
import hmac
import re
import secrets
from datetime import datetime, timedelta, timezone

import psycopg
from psycopg.rows import dict_row
from .security import _config, is_operating_entity

USERNAME_RE = re.compile(r'^[a-zA-Z][a-zA-Z0-9_.-]{2,49}$')
EMAIL_RE = re.compile(r'^[^\s@]+@[^\s@]+\.[^\s@]+$')
ROLES = ('viewer', 'accountant', 'admin')
RECOVERY_TTL_MINUTES = 30


def db():
    url, _ = _config()
    return psycopg.connect(url, row_factory=dict_row, connect_timeout=10, prepare_threshold=None)


def initialize():
    # Additive migration only. Existing rows / credentials remain intact.
    with db() as c:
        c.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS full_name TEXT')
        c.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS email TEXT')
        c.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS requested_at TEXT')
        c.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS reviewed_at TEXT')
        c.execute('ALTER TABLE users ADD COLUMN IF NOT EXISTS reviewed_by TEXT')
        c.execute('''CREATE TABLE IF NOT EXISTS oneledger_recovery_requests (
            request_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
            email TEXT NOT NULL, username_hint TEXT NOT NULL DEFAULT '',
            status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','issued','closed')),
            requested_at TIMESTAMPTZ NOT NULL DEFAULT now(),
            reviewed_by TEXT, reviewed_at TIMESTAMPTZ
        )''')
        c.execute('''CREATE TABLE IF NOT EXISTS oneledger_reset_tokens (
            token_hash TEXT PRIMARY KEY, username TEXT NOT NULL REFERENCES users(username),
            expires_at TIMESTAMPTZ NOT NULL, used_at TIMESTAMPTZ,
            issued_by TEXT NOT NULL, created_at TIMESTAMPTZ NOT NULL DEFAULT now()
        )''')
        c.execute('''CREATE TABLE IF NOT EXISTS oneledger_account_audit (
            audit_id BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
            actor TEXT NOT NULL, username TEXT NOT NULL, action TEXT NOT NULL,
            occurred_at TIMESTAMPTZ NOT NULL DEFAULT now()
        )''')


def strong_password(p):
    return 12 <= len(p) <= 512


def request_account(name, username, email, password):
    name = name.strip()[:150]
    username = username.strip()
    email = email.strip().lower()
    if not name or not USERNAME_RE.fullmatch(username) or not EMAIL_RE.fullmatch(email) or not strong_password(password):
        raise ValueError('Use a valid name, username (3–50 letters/numbers), email, and password (at least 12 characters).')
    salt = secrets.token_bytes(16)
    digest = hashlib.pbkdf2_hmac('sha256', password.encode(), salt, 600000)
    try:
        with db() as c:
            c.execute('''INSERT INTO users(username,salt,password_hash,role,email,full_name,status,requested_at)
                         VALUES (%s,%s,%s,'viewer',%s,%s,'pending',%s)''',
                      (username,salt,digest,email,name,datetime.now(timezone.utc).isoformat()))
    except psycopg.errors.UniqueViolation:
        raise ValueError('This username is unavailable.') from None
    return {'message':'Account request submitted for administrator approval.'}


def list_employees():
    with db() as c:
        users = c.execute('''SELECT username,full_name,email,role,status,requested_at
                             FROM users ORDER BY CASE WHEN status='pending' THEN 0 ELSE 1 END, username''').fetchall()
        grants = c.execute('SELECT username,entity_id FROM entity_access ORDER BY username,entity_id').fetchall()
    by_username = {}
    for g in grants:
        by_username.setdefault(g['username'],[]).append(g['entity_id'])
    return [{**u,'entities':by_username.get(u['username'],[])} for u in users]


def _check_entities(c, entities):
    if not isinstance(entities,list) or len(entities)>51 or any(not isinstance(x,str) for x in entities):
        raise ValueError('Invalid subsidiary assignments.')
    requested = set(entities)
    if len(requested)!=len(entities):
        raise ValueError('Duplicate subsidiary assignment.')
    if not requested: return []
    rows = c.execute('SELECT subsidiary_id FROM subsidiaries WHERE subsidiary_id=ANY(%s)', (list(requested),)).fetchall()
    if {r['subsidiary_id'] for r in rows} != requested:
        raise ValueError('One or more subsidiaries do not exist.')
    if any(x != '992580' and not is_operating_entity(x) for x in requested):
        raise ValueError('Invalid operating subsidiary.')
    return sorted(requested)


def approve(actor, target, role, entities, decision):
    if decision not in ('approve','deny') or role not in ROLES:
        raise ValueError('Invalid approval action.')
    with db() as c:
        current = c.execute('SELECT status FROM users WHERE username=%s FOR UPDATE', (target,)).fetchone()
        if not current or current['status'] != 'pending':
            raise ValueError('Account is not awaiting approval.')
        entity_ids = _check_entities(c,entities) if decision=='approve' else []
        if decision=='approve' and role != 'admin' and not entity_ids:
            raise ValueError('Assign at least one subsidiary before approving this employee.')
        c.execute('''UPDATE users SET status=%s,role=%s,reviewed_by=%s,reviewed_at=%s WHERE username=%s''',
                  ('approved' if decision=='approve' else 'denied',role if decision=='approve' else 'viewer',actor,datetime.now(timezone.utc).isoformat(),target))
        if decision=='approve':
            for eid in entity_ids:
                c.execute('''INSERT INTO entity_access(username,entity_id,granted_by,granted_at)
                             VALUES (%s,%s,%s,%s) ON CONFLICT(username,entity_id) DO NOTHING''',
                          (target,eid,actor,datetime.now(timezone.utc).isoformat()))
        c.execute('INSERT INTO oneledger_account_audit(actor,username,action) VALUES (%s,%s,%s)',
                  (actor,target,f'{decision}:{role}'))
    return {'ok':True}


def update_employee(actor,target,role,entities):
    if role not in ROLES: raise ValueError('Invalid role.')
    if target==actor and role!='admin': raise ValueError('You cannot remove your own administrator access.')
    with db() as c:
        row = c.execute("SELECT status FROM users WHERE username=%s FOR UPDATE",(target,)).fetchone()
        if not row or row['status']!='approved':raise ValueError('Approved employee not found.')
        ids = _check_entities(c,entities)
        if role!='admin' and not ids:raise ValueError('Assign at least one subsidiary.')
        c.execute('UPDATE users SET role=%s,reviewed_by=%s,reviewed_at=%s WHERE username=%s',
                  (role,actor,datetime.now(timezone.utc).isoformat(),target))
        c.execute('DELETE FROM entity_access WHERE username=%s',(target,))
        for eid in ids:
            c.execute('INSERT INTO entity_access(username,entity_id,granted_by,granted_at) VALUES(%s,%s,%s,%s)',
                      (target,eid,actor,datetime.now(timezone.utc).isoformat()))
        c.execute('INSERT INTO oneledger_account_audit(actor,username,action) VALUES(%s,%s,%s)',
                  (actor,target,f'permissions:{role}'))
    return {'ok':True}


def request_recovery(email,username_hint):
    email = email.strip().lower()
    if not EMAIL_RE.fullmatch(email):raise ValueError('Enter a valid email address.')
    with db() as c:
        c.execute('''INSERT INTO oneledger_recovery_requests(email,username_hint) VALUES(%s,%s)''',
                  (email,username_hint.strip()[:100]))
    # Uniform response whether the email belongs to any account or not.
    return {'message':'If this account can be recovered, an administrator will review the request.'}


def recovery_requests():
    with db() as c:
        return c.execute('''SELECT request_id,email,username_hint,status,requested_at
                            FROM oneledger_recovery_requests WHERE status='pending' ORDER BY requested_at''').fetchall()


def issue_recovery(actor,request_id,username):
    with db() as c:
        req = c.execute('SELECT * FROM oneledger_recovery_requests WHERE request_id=%s FOR UPDATE',(request_id,)).fetchone()
        target = c.execute('SELECT username,email FROM users WHERE username=%s AND status=\'approved\' FOR UPDATE',(username,)).fetchone()
        if not req or req['status']!='pending' or not target:
            raise ValueError('Request or approved employee not found.')
        if not target['email'] or target['email'].strip().lower()!=req['email'].strip().lower():
            raise ValueError('Employee email does not match the recovery request.')
        token=secrets.token_urlsafe(40)
        token_hash=hashlib.sha256(token.encode()).hexdigest()
        c.execute('''INSERT INTO oneledger_reset_tokens(token_hash,username,expires_at,issued_by)
                     VALUES(%s,%s,%s,%s)''',
                  (token_hash,username,datetime.now(timezone.utc)+timedelta(minutes=RECOVERY_TTL_MINUTES),actor))
        c.execute('''UPDATE oneledger_recovery_requests SET status='issued', reviewed_by=%s,reviewed_at=now()
                     WHERE request_id=%s''',(actor,request_id))
        c.execute('INSERT INTO oneledger_account_audit(actor,username,action) VALUES(%s,%s,%s)',
                  (actor,username,'reset_link_issued'))
    return {'token':token,'expires_minutes':RECOVERY_TTL_MINUTES}


def reset_password(token,password):
    if not strong_password(password):raise ValueError('Password must contain at least 12 characters.')
    token_hash=hashlib.sha256(token.encode()).hexdigest()
    with db() as c:
        owner = c.execute('SELECT username FROM oneledger_reset_tokens WHERE token_hash=%s',
                          (token_hash,)).fetchone()
        if not owner:
            raise ValueError('This reset link is invalid or expired.')
        # Take the user lock before touching tokens so resets for this user serialize.
        user = c.execute("SELECT username FROM users WHERE username=%s AND status='approved' FOR UPDATE",
                         (owner['username'],)).fetchone()
        row = c.execute('''SELECT username FROM oneledger_reset_tokens
                           WHERE token_hash=%s AND used_at IS NULL AND expires_at>clock_timestamp()
                           FOR UPDATE''', (token_hash,)).fetchone()
        if not user or not row:
            raise ValueError('This reset link is invalid or expired.')
        salt=secrets.token_bytes(16)
        digest=hashlib.pbkdf2_hmac('sha256',password.encode(),salt,600000)
        c.execute('UPDATE users SET salt=%s,password_hash=%s WHERE username=%s',
                  (salt,digest,row['username']))
        c.execute('UPDATE oneledger_reset_tokens SET used_at=now() WHERE username=%s AND used_at IS NULL',
                  (row['username'],))
        c.execute('INSERT INTO oneledger_account_audit(actor,username,action) VALUES(%s,%s,%s)',
                  (row['username'],row['username'],'password_reset'))
    return {'ok':True}
