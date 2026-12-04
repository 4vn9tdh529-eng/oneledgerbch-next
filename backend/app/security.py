# Verify legacy credentials and signed, expiring sessions.
# This module never modifies accounts, permissions, or accounting data.
import base64
import hashlib
import hmac
import os
import time
import psycopg
from psycopg.rows import dict_row

TOKEN_TTL = 60 * 60 * 8
class InvalidConfiguration(Exception): pass

def config_ready():
    return bool(os.environ.get('ONELEDGER_DATABASE_URL') and len(os.environ.get('ONELEDGER_SESSION_SECRET','')) >= 32)

def _config():
    url=os.environ.get('ONELEDGER_DATABASE_URL','')
    secret=os.environ.get('ONELEDGER_SESSION_SECRET','')
    if not url.startswith(('postgresql://','postgres://')) or len(secret)<32:
        raise InvalidConfiguration('Set ONELEDGER_DATABASE_URL and ONELEDGER_SESSION_SECRET (>=32 chars) on backend')
    return url,secret.encode()

def _encode(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b'=').decode()

def _decode(text: str) -> bytes:
    return base64.urlsafe_b64decode(text+'='*(-len(text)%4))

def _sign(username, password_fingerprint, secret):
    payload=_encode(f'{int(time.time())}:{username}:{password_fingerprint}'.encode())
    sig=_encode(hmac.digest(secret,payload.encode(),'sha256'))
    return payload+'.'+sig

def _verify_token(token,secret):
    try:
        payload,signature=token.split('.')
        if len(token)>4096 or not hmac.compare_digest(_encode(hmac.digest(secret,payload.encode(),'sha256')),signature):
            return None
        issued,remaining=_decode(payload).decode().split(':',1)
        username,fingerprint=remaining.rsplit(':',1)
        issued=int(issued)
        if not username or issued>int(time.time())+60 or int(time.time())-issued>TOKEN_TTL:return None
        return username,fingerprint
    except (ValueError,UnicodeError,OverflowError):return None

def _password_bytes(value):
    # PostgreSQL BYTEA usually returns bytes or memoryview.
    if isinstance(value,memoryview):return value.tobytes()
    return bytes(value)

def _fingerprint(password_hash):return hashlib.sha256(password_hash).hexdigest()[:24]

def _load_user(c,username):
    return c.execute("SELECT username,salt,password_hash,role,status FROM users WHERE username=%s",(username,)).fetchone()

def authenticate(username,password):
    url,secret=_config()
    # Always do expensive hash work to reduce user existence timing leakage.
    with psycopg.connect(url, row_factory=dict_row, connect_timeout=10, prepare_threshold=None) as c:
        user=_load_user(c,username.strip())
    salt=_password_bytes(user['salt']) if user else b'\0'*16
    expected=_password_bytes(user['password_hash']) if user else b'\0'*32
    candidate=hashlib.pbkdf2_hmac('sha256',password.encode(),salt,600000)
    if not hmac.compare_digest(candidate,expected) or not user or user['status']!='approved':return None
    return _sign(user['username'],_fingerprint(expected),secret)

def get_identity(token):
    url,secret=_config()
    verified=_verify_token(token,secret)
    if verified is None:return None
    username, fingerprint=verified
    with psycopg.connect(url, row_factory=dict_row, connect_timeout=10, prepare_threshold=None) as c:
        user=_load_user(c,username)
        if not user or user['status']!='approved' or _fingerprint(_password_bytes(user['password_hash']))!=fingerprint:return None
        access=c.execute('SELECT entity_id FROM entity_access WHERE username=%s ORDER BY entity_id',(username,)).fetchall()
    entities=[r['entity_id'] for r in access]
    return {'username':user['username'],'role':user['role'],'entities':entities}


def is_operating_entity(entity_id):
    return entity_id.isascii() and entity_id.isdecimal() and len(entity_id) == 6 and '509001' <= entity_id <= '509050'


def access_for_identity(identity, entity_id, write=False):
    """Fail-closed authorization based solely on an authenticated, DB-loaded identity."""
    if not identity or identity.get('role') not in ('admin', 'accountant', 'viewer'):
        return False
    if write and identity['role'] not in ('admin', 'accountant'):
        return False
    if not isinstance(entity_id, str) or not entity_id:
        return False
    if identity['role'] == 'admin':
        return entity_id == '992580' or is_operating_entity(entity_id) or (not write and entity_id == '509000')
    assigned = identity.get('entities', [])
    if '992580' in assigned:
        return (not write and entity_id == '509000') or entity_id == '992580' or is_operating_entity(entity_id)
    return is_operating_entity(entity_id) and entity_id in assigned
