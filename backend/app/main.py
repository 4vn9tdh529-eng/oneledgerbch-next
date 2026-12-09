"""OneLedger authentication gateway — existing Postgres users; read-only in this phase."""
from contextlib import asynccontextmanager
from pathlib import Path as FilePath
from typing import Annotated
import hashlib
import logging
import os
import psycopg
from .limiter import check_and_record
from fastapi import FastAPI, Depends, HTTPException, Path, Query, Request, Response
from pydantic import BaseModel, Field
from . import accounting, accounts, mappings
from .release_check import verify_release
from .security import authenticate, get_identity, config_ready, InvalidConfiguration, access_for_identity

logger = logging.getLogger(__name__)

@asynccontextmanager
async def lifespan(_app: FastAPI):
    if os.getenv('VERCEL') == '1':
        os.environ.setdefault('PGSSLMODE', 'verify-full')
        os.environ.setdefault('PGSSLROOTCERT', str(FilePath(__file__).with_name('supabase-ca.crt')))
        try:
            verify_release()
        except SystemExit as error:
            raise RuntimeError(str(error)) from None
    yield


app = FastAPI(title='OneLedger API', version='1.0.0-alpha.2', docs_url=None, redoc_url=None, lifespan=lifespan)

class LoginRequest(BaseModel):
    username: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=1, max_length=512)

@app.get('/health')
def health():
    return {'status':'ok','service':'oneledger-api','auth_configured': config_ready()}

@app.get('/api/v1/status')
def status():
    return {'version':'1.0.0-alpha.2','auth_configured':config_ready(),'posting_enabled':False}

@app.post('/api/v1/auth/login')
def login(payload:LoginRequest, request:Request):
    # No trust in arbitrary X-Forwarded-For values sent by clients.
    origin_ip = request.client.host if request.client else 'unknown'
    user_key = hashlib.sha256(payload.username.strip().lower().encode('utf-8')).hexdigest()
    retry = check_and_record('user:' + user_key, 'ip:' + origin_ip)
    if retry:
        raise HTTPException(status_code=429, detail='Too many attempts. Try again later.',
                            headers={'Retry-After': str(retry)})
    try:
        token=authenticate(payload.username,payload.password)
    except InvalidConfiguration:
        raise HTTPException(status_code=503,detail='Authentication unavailable')
    except Exception:
        logger.exception('Login database request failed')
        raise HTTPException(status_code=503,detail='Authentication unavailable')
    if token is None:
        raise HTTPException(status_code=401,detail='Invalid credentials or account not approved')
    return {'access_token':token,'token_type':'bearer','expires_in':28800}

@app.get('/api/v1/auth/me')
def me(request:Request):
    authorization=request.headers.get('authorization','')
    if not authorization.startswith('Bearer '):
        raise HTTPException(status_code=401,detail='Authentication required')
    try:
        identity=get_identity(authorization[7:])
    except InvalidConfiguration:
        raise HTTPException(status_code=503,detail='Authentication unavailable')
    except Exception:
        logger.exception('Identity lookup failed')
        raise HTTPException(status_code=503,detail='Authentication unavailable')
    if identity is None:
        raise HTTPException(status_code=401,detail='Session expired or invalid')
    return identity


# All protected API routes must derive identity from an authenticated token,
# never a username/role/entity supplied by the browser.
def current_identity(request: Request):
    authorization=request.headers.get('authorization','')
    if not authorization.startswith('Bearer '):
        raise HTTPException(status_code=401,detail='Authentication required')
    try:
        identity=get_identity(authorization[7:])
    except InvalidConfiguration:
        raise HTTPException(status_code=503,detail='Authentication unavailable')
    except Exception:
        logger.exception('Protected identity lookup failed')
        raise HTTPException(status_code=503,detail='Authentication unavailable')
    if identity is None:
        raise HTTPException(status_code=401,detail='Session expired or invalid')
    return identity

@app.get('/api/v1/access/me')
def access_me(identity=Depends(current_identity)):
    # Do not include any financial data or password information.
    return {'username':identity['username'],'role':identity['role'],
            'entities':identity['entities'],
            'can_manage_users':identity['role']=='admin',
            'can_post_journals':identity['role'] in ('admin','accountant')}

@app.get('/api/v1/access/entities/{entity_id}')
def access_entity(entity_id: str, action: str='read', identity=Depends(current_identity)):
    if action not in ('read','write'):
        raise HTTPException(status_code=422,detail='Action must be read or write')
    # Deny without revealing whether a forbidden entity has records.
    if not access_for_identity(identity,entity_id,write=action=='write'):
        raise HTTPException(status_code=403,detail='No access to this entity')
    return {'entity_id':entity_id,'authorized':True,'action':action}

@app.get('/api/v1/admin/access-status')
def admin_access_status(identity=Depends(current_identity)):
    if identity['role']!='admin':
        raise HTTPException(status_code=403,detail='Administrator required')
    return {'authorized':True,'status':'ready','note':'Live administrative mutation not enabled'}


# Employee onboarding / recovery. All mutation endpoints use the existing
# Postgres DB and server-derived identity; no browser-supplied admin roles.
class AccountRequest(BaseModel):
    full_name: str = Field(min_length=1,max_length=150)
    username: str = Field(min_length=3,max_length=50)
    email: str = Field(min_length=3,max_length=200)
    password: str = Field(min_length=12,max_length=512)

class RecoveryRequest(BaseModel):
    email: str = Field(min_length=3,max_length=200)
    username_hint: str = Field(default='',max_length=100)

class ResetRequest(BaseModel):
    token: str = Field(min_length=20,max_length=256)
    new_password: str = Field(min_length=12,max_length=512)

class EmployeeDecision(BaseModel):
    username: str
    role: str = 'viewer'
    entities: list[str] = Field(default_factory=list)
    decision: str

class EmployeePermissions(BaseModel):
    username: str
    role: str
    entities: list[str]

class IssueReset(BaseModel):
    request_id: int
    username: str


def admin_only(identity):
    if identity['role']!='admin':
        raise HTTPException(status_code=403,detail='Administrator required')
    return identity


def account_action(fn,*args):
    try:
        return fn(*args)
    except ValueError as exc:
        raise HTTPException(status_code=400,detail=str(exc))
    except InvalidConfiguration:
        raise HTTPException(status_code=503,detail='Database configuration unavailable')
    except Exception:
        logger.exception('Account management operation failed')
        raise HTTPException(status_code=503,detail='Account service unavailable')

@app.post('/api/v1/accounts/request',status_code=202)
def request_new_account(payload:AccountRequest,request:Request):
    origin_ip=request.client.host if request.client else 'unknown'
    retry=check_and_record('ip:'+origin_ip)
    if retry:raise HTTPException(status_code=429,detail='Please try again later')
    return account_action(accounts.request_account,payload.full_name,payload.username,payload.email,payload.password)

@app.post('/api/v1/accounts/recovery',status_code=202)
def request_account_recovery(payload:RecoveryRequest,request:Request):
    origin_ip=request.client.host if request.client else 'unknown'
    retry=check_and_record('ip:'+origin_ip)
    if retry:raise HTTPException(status_code=429,detail='Please try again later')
    return account_action(accounts.request_recovery,payload.email,payload.username_hint)

@app.post('/api/v1/accounts/reset')
def account_password_reset(payload:ResetRequest,request:Request):
    origin_ip=request.client.host if request.client else 'unknown'
    retry=check_and_record('ip:'+origin_ip)
    if retry:raise HTTPException(status_code=429,detail='Please try again later')
    return account_action(accounts.reset_password,payload.token,payload.new_password)

@app.get('/api/v1/admin/employees')
def employees(identity=Depends(current_identity)):
    admin_only(identity)
    return {'employees':account_action(accounts.list_employees)}

@app.post('/api/v1/admin/employees/decision')
def decide_employee(payload:EmployeeDecision,identity=Depends(current_identity)):
    admin_only(identity)
    return account_action(accounts.approve,identity['username'],payload.username,payload.role,payload.entities,payload.decision)

@app.post('/api/v1/admin/employees/permissions')
def set_employee_permissions(payload:EmployeePermissions,identity=Depends(current_identity)):
    admin_only(identity)
    return account_action(accounts.update_employee,identity['username'],payload.username,payload.role,payload.entities)

@app.get('/api/v1/admin/recoveries')
def list_recoveries(identity=Depends(current_identity)):
    admin_only(identity)
    return {'requests':account_action(accounts.recovery_requests)}

@app.post('/api/v1/admin/recoveries/issue')
def issue_reset(payload:IssueReset,identity=Depends(current_identity)):
    admin_only(identity)
    return account_action(accounts.issue_recovery,identity['username'],payload.request_id,payload.username)


def accounting_read(query, *args):
    try:
        return query(*args)
    except InvalidConfiguration:
        raise HTTPException(status_code=503, detail='Accounting service unavailable')
    except Exception as exc:
        logger.error('Accounting read failed (%s)', type(exc).__name__)
        raise HTTPException(status_code=503, detail='Accounting service unavailable')


@app.get('/api/v1/accounting/subsidiaries', response_model=list[accounting.Subsidiary])
def subsidiary_registry(identity=Depends(current_identity)):
    admin_only(identity)
    return accounting_read(accounting.list_subsidiaries)


@app.get('/api/v1/accounting/corporate-accounts', response_model=list[accounting.CorporateAccount])
def corporate_accounts(identity=Depends(current_identity)):
    if not access_for_identity(identity, '992580'):
        raise HTTPException(status_code=403, detail='Corporate access required')
    return accounting_read(accounting.list_corporate_accounts)


@app.get('/api/v1/admin/erp-mappings/{tier}', response_model=accounting.MappingTier)
def erp_mappings(tier: Annotated[int, Path(ge=1, le=4)], response: Response, identity=Depends(current_identity)):
    admin_only(identity)
    response.headers['Cache-Control'] = 'no-store'
    return accounting_read(mappings.list_mappings, tier)


@app.post('/api/v1/admin/erp-mappings/{tier}/approvals', response_model=mappings.ApprovalResult)
def approve_mapping(tier: Annotated[int, Path(ge=1, le=4)], payload: mappings.Approval,
                    response: Response, identity=Depends(current_identity)):
    admin_only(identity)
    response.headers['Cache-Control'] = 'no-store'
    try:
        return mappings.approve(tier, payload, identity['username'])
    except psycopg.Error as exc:
        if exc.sqlstate == 'OL409':
            raise HTTPException(status_code=409, detail='Mapping changed. Reload before approving.')
        if exc.sqlstate in ('22023', '22021'):
            raise HTTPException(status_code=422, detail='Enter a valid source code and select an active corporate account.')
        if exc.sqlstate == '42501':
            raise HTTPException(status_code=403, detail='Mapping approval permission denied.')
        logger.error('Mapping approval failed (%s)', type(exc).__name__)
    except InvalidConfiguration:
        pass
    raise HTTPException(status_code=503, detail='Mapping approvals are unavailable.')


@app.get('/api/v1/admin/erp-mappings/{tier}/history', response_model=list[mappings.HistoryEvent])
def mapping_history(tier: Annotated[int, Path(ge=1, le=4)],
                    source_code: Annotated[str, Query(min_length=1, max_length=128)],
                    response: Response, identity=Depends(current_identity)):
    admin_only(identity)
    response.headers['Cache-Control'] = 'no-store'
    return accounting_read(mappings.history, tier, source_code)


@app.get('/api/v1/accounting/journal-catalog')
def journal_account_catalog(response: Response, identity=Depends(current_identity)):
    if identity.get('role') not in ('admin', 'accountant', 'viewer'):
        raise HTTPException(status_code=403, detail='Journal access required')
    response.headers['Cache-Control'] = 'no-store'
    return accounting_read(accounting.journal_catalog, identity)


# Phase 5: draft-only persistence, disabled unless explicitly configured.
from uuid import UUID
from . import journal_drafts
from .draft_models import DraftSave, DraftDiscard, ENTITY as DRAFT_ENTITY


def draft_gate(identity, entity, *, write=False):
    if entity == '509000' or not access_for_identity(identity, entity, write=write):
        raise HTTPException(status_code=403, detail='No access to this draft entity')
    if not journal_drafts.enabled():
        raise HTTPException(status_code=503, detail='Persistent drafts are not enabled')


def draft_operation(fn, *args):
    try:
        return fn(*args)
    except psycopg.Error as exc:
        if exc.sqlstate == 'OL422':
            raise HTTPException(status_code=422, detail='Intercompany journal: enter a counterparty and submit for independent approval.')
        if exc.sqlstate == 'OL423':
            raise HTTPException(status_code=422, detail='The accounting period is locked.')
        if exc.sqlstate == 'OL409':
            raise HTTPException(status_code=409, detail='Record or account mapping changed. Refresh before retrying.')
        if exc.sqlstate == '42501':
            raise HTTPException(status_code=403, detail='Draft not accessible')
        if exc.sqlstate in ('22023','22007','22008','22021','22P02'):
            raise HTTPException(status_code=422, detail='Check the draft fields and available accounts.')
        logger.error('Draft operation failed (%s)', type(exc).__name__)
    except InvalidConfiguration:
        pass
    raise HTTPException(status_code=503, detail='Persistent drafts unavailable')


@app.get('/api/v1/accounting/journal-drafts')
def read_journal_drafts(response: Response, entity: Annotated[str, Query(pattern=DRAFT_ENTITY)],
                        draft_key: UUID | None = None, identity=Depends(current_identity)):
    draft_gate(identity, entity)
    response.headers['Cache-Control'] = 'no-store'
    rows = draft_operation(journal_drafts.read, identity['username'], entity, draft_key)
    if draft_key is not None and not rows:
        raise HTTPException(status_code=404, detail='Draft not found')
    return {'drafts': rows}


@app.post('/api/v1/accounting/journal-drafts')
def save_journal_draft(payload: DraftSave, response: Response, identity=Depends(current_identity)):
    draft_gate(identity, payload.entity, write=True)
    response.headers['Cache-Control'] = 'no-store'
    return draft_operation(journal_drafts.save, identity['username'], payload)


@app.post('/api/v1/accounting/journal-drafts/discard')
def discard_journal_draft(payload: DraftDiscard, response: Response, identity=Depends(current_identity)):
    draft_gate(identity, payload.entity, write=True)
    response.headers['Cache-Control'] = 'no-store'
    return draft_operation(journal_drafts.discard, identity['username'], payload)


from . import journal_workflow
from .workflow_models import JournalAction, PartnerAlias
from . import ledger_reporting, import_preview, import_workflow
from .import_validation import ImportFormatError, derive_import_entity, MAX_BYTES as MAX_CSV_BYTES

@app.post('/api/v1/accounting/import-preview')
async def csv_import_preview(request: Request, response: Response,
    period: Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
    filename: Annotated[str | None,Query(min_length=1,max_length=255)]=None,
    entity: Annotated[str | None,Query(pattern=DRAFT_ENTITY)]=None,identity=Depends(current_identity)):
    # A legacy query entity is accepted only as an assertion, never as the source of scope.
    if os.getenv('ONELEDGER_IMPORT_PREVIEW')!='1':
        raise HTTPException(status_code=503,detail='CSV preview is not enabled')
    if request.headers.get('content-type','').split(';',1)[0].strip().lower()!='text/csv':
        raise HTTPException(status_code=415,detail='Upload a CSV file')
    declared=request.headers.get('content-length')
    if declared is not None and (not declared.isascii() or not declared.isdecimal() or len(declared)>10):
        raise HTTPException(status_code=400,detail='Invalid content length')
    if declared is not None and int(declared)>MAX_CSV_BYTES:
        raise HTTPException(status_code=413,detail='CSV exceeds 2 MB')
    raw=bytearray()
    async for chunk in request.stream():
        if len(raw)+len(chunk)>MAX_CSV_BYTES:
            raise HTTPException(status_code=413,detail='CSV exceeds 2 MB')
        raw.extend(chunk)
    from starlette.concurrency import run_in_threadpool
    try:
        derived=await run_in_threadpool(derive_import_entity,bytes(raw))
        if entity is not None and entity!=derived:
            raise ImportFormatError('Selected entity does not match CSV')
        entity=derived
        if not access_for_identity(identity,entity,write=True):
            raise PermissionError('Import entity not accessible')
        if filename is not None:
            if os.getenv('ONELEDGER_IMPORT_WORKFLOW')!='1':
                raise HTTPException(status_code=503,detail='Import staging is not enabled')
            result=await run_in_threadpool(import_workflow.stage,identity,entity,period,filename,bytes(raw))
        else:
            result=await run_in_threadpool(import_preview.preview,identity,entity,period,bytes(raw))
    except ImportFormatError as exc:
        raise HTTPException(status_code=422,detail=str(exc)) from None
    except PermissionError:
        raise HTTPException(status_code=403,detail='Import entity not accessible') from None
    except psycopg.Error as exc:
        if exc.sqlstate=='OL409':
            raise HTTPException(status_code=409,detail='File already exists or import changed') from None
        if exc.sqlstate=='42501':
            raise HTTPException(status_code=403,detail='Import not accessible') from None
        if exc.sqlstate=='22023':
            raise HTTPException(status_code=422,detail='Invalid import') from None
        logger.error('CSV preview failed (%s)',type(exc).__name__)
        raise HTTPException(status_code=503,detail='CSV preview unavailable') from None
    except (InvalidConfiguration,RuntimeError) as exc:
        logger.error('CSV preview failed (%s)',type(exc).__name__)
        raise HTTPException(status_code=503,detail='CSV preview unavailable') from None
    response.headers['Cache-Control']='no-store'
    return result


@app.get('/api/v1/accounting/ledger-report')
def ledger_report(response: Response,
                  entity: Annotated[str,Query(pattern=DRAFT_ENTITY)],
                  period: Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
                  account: Annotated[str | None,Query(max_length=136)] = None,
                  offset: Annotated[int,Query(ge=0,le=1000000)] = 0,
                  limit: Annotated[int,Query(ge=1,le=250)] = 100,
                  identity=Depends(current_identity)):
    if not access_for_identity(identity,entity):
        raise HTTPException(status_code=403,detail='Entity not accessible')
    if period.startswith('0000') or (account is not None and account!='missing:' and not account.startswith('account:')):
        raise HTTPException(status_code=422,detail='Invalid report filter')
    if not ledger_reporting.enabled():
        raise HTTPException(status_code=503,detail='Ledger reporting is not enabled')
    response.headers['Cache-Control']='no-store'
    return draft_operation(ledger_reporting.report,identity['username'],entity,period,account,offset,limit)


@app.get('/api/v1/accounting/journal-workflow')
def journal_workflow_queue(response: Response, entity: Annotated[str,Query(pattern=DRAFT_ENTITY)],identity=Depends(current_identity)):
    draft_gate(identity,entity)
    if not journal_workflow.enabled():
        raise HTTPException(status_code=503,detail='Journal workflow is not enabled')
    response.headers['Cache-Control']='no-store'
    return {'journals':draft_operation(journal_workflow.queue,identity['username'],entity)}

@app.get('/api/v1/accounting/journal-workflow/count')
def journal_review_count(response: Response, identity=Depends(current_identity)):
    if not journal_workflow.enabled():
        raise HTTPException(status_code=503,detail='Journal workflow is not enabled')
    response.headers['Cache-Control']='no-store'
    result=draft_operation(journal_workflow.review_count,identity['username'])
    if os.getenv('ONELEDGER_IMPORT_WORKFLOW')=='1':
        imports=import_operation(import_workflow.review_count,identity['username'])
        result={**result,'journal_count':result['count'],'import_count':imports,'count':result['count']+imports}
    return result

@app.get('/api/v1/accounting/journal-workflow/partners')
def journal_partner_catalog(response: Response, entity: Annotated[str,Query(pattern=DRAFT_ENTITY)],identity=Depends(current_identity)):
    draft_gate(identity,entity)
    if not journal_workflow.enabled():
        raise HTTPException(status_code=503,detail='Journal workflow is not enabled')
    response.headers['Cache-Control']='no-store'
    return draft_operation(journal_workflow.partner_catalog,identity['username'],entity)

@app.post('/api/v1/accounting/journal-workflow/partner-alias')
def journal_partner_alias(payload:PartnerAlias,response:Response,identity=Depends(current_identity)):
    if identity['role']!='admin':
        raise HTTPException(status_code=403,detail='Administrator required')
    draft_gate(identity,payload.origin_entity,write=True)
    if not journal_workflow.enabled():
        raise HTTPException(status_code=503,detail='Journal workflow is not enabled')
    response.headers['Cache-Control']='no-store'
    return draft_operation(journal_workflow.partner_alias_add,identity['username'],payload)

@app.post('/api/v1/accounting/journal-workflow')
def journal_workflow_action(payload:JournalAction,response:Response,identity=Depends(current_identity)):
    draft_gate(identity,payload.entity,write=True)
    if not journal_workflow.enabled():
        raise HTTPException(status_code=503,detail='Journal workflow is not enabled')
    response.headers['Cache-Control']='no-store'
    return draft_operation(journal_workflow.act,identity['username'],payload)


from . import coa_management
from .coa_models import CorporateAccountSave

@app.get('/api/v1/admin/corporate-account-management')
def manage_coa_list(response:Response,identity=Depends(current_identity)):
    admin_only(identity)
    if not coa_management.enabled():
        raise HTTPException(status_code=503,detail='Corporate account management is not enabled')
    response.headers['Cache-Control']='no-store'
    return {'accounts':draft_operation(coa_management.list_accounts,identity['username'])}

@app.post('/api/v1/admin/corporate-account-management')
def manage_coa_save(payload:CorporateAccountSave,response:Response,identity=Depends(current_identity)):
    admin_only(identity)
    if not coa_management.enabled():
        raise HTTPException(status_code=503,detail='Corporate account management is not enabled')
    response.headers['Cache-Control']='no-store'
    return draft_operation(coa_management.save,identity['username'],payload)

from .workflow_models import JournalReversal

@app.post('/api/v1/accounting/journal-workflow/reversal')
def prepare_reversal(payload:JournalReversal,response:Response,identity=Depends(current_identity)):
    draft_gate(identity,payload.entity,write=True)
    if identity['role'] != 'admin' and '992580' not in identity['entities']:
        raise HTTPException(status_code=403,detail='Corporate reversal permission required')
    if not journal_workflow.enabled():
        raise HTTPException(status_code=503,detail='Journal workflow is not enabled')
    response.headers['Cache-Control']='no-store'
    return draft_operation(journal_workflow.reverse,identity['username'],payload)

# Durable imports: authenticated, bounded actions; all financial mutations are private SQL.
from typing import Literal
from pydantic import ConfigDict, StrictInt, StrictStr
class ImportAction(BaseModel):
    model_config=ConfigDict(extra='forbid')
    entity: StrictStr=Field(pattern=DRAFT_ENTITY)
    batch_id: StrictInt=Field(ge=1,le=2147483647)
    revision: StrictInt=Field(ge=1,le=2147483646)
    action: Literal['request_post','approve','reject','post','dismiss']
    group_no: StrictInt | None=Field(default=None,ge=1,le=5000)
    comment: StrictStr=Field(default='',max_length=2000)

def import_gate(identity,entity,write=False):
    if entity=='509000' or not access_for_identity(identity,entity,write=write):
        raise HTTPException(status_code=403,detail='Import not accessible')
    if os.getenv('ONELEDGER_IMPORT_WORKFLOW')!='1':
        raise HTTPException(status_code=503,detail='Import workflow disabled')

def import_operation(fn,*args):
    try:
        return fn(*args)
    except psycopg.Error as exc:
        if exc.sqlstate in ('OL409','23505'):
            raise HTTPException(status_code=409,detail='Duplicate source transaction, changed mapping or stale revision. Refresh or revalidate.') from None
        if exc.sqlstate=='42501':
            raise HTTPException(status_code=403,detail='Import action not permitted') from None
        if exc.sqlstate in ('22023','22007','22008','22P02','OL422','OL423'):
            raise HTTPException(status_code=422,detail='Unresolved import validation, partner or period lock') from None
        logger.error('Import action failed (%s)',type(exc).__name__)
    except InvalidConfiguration:
        pass
    raise HTTPException(status_code=503,detail='Import service unavailable')

@app.get('/api/v1/accounting/import-batches')
def import_batches(response:Response,entity:Annotated[str,Query(pattern=DRAFT_ENTITY)],
 batch:Annotated[int | None,Query(ge=1,le=2147483647)]=None,
 offset:Annotated[int,Query(ge=0,le=10000000)]=0,limit:Annotated[int,Query(ge=10,le=100)]=100,review:bool=False,identity=Depends(current_identity)):
    import_gate(identity,entity)
    response.headers['Cache-Control']='no-store'
    return {'batches':import_operation(import_workflow.read,identity['username'],entity,batch,offset,limit,review)}

@app.post('/api/v1/accounting/import-batches')
def import_action(payload:ImportAction,response:Response,identity=Depends(current_identity)):
    import_gate(identity,payload.entity,True)
    response.headers['Cache-Control']='no-store'
    if '\x00' in payload.comment:
        raise HTTPException(status_code=422,detail='Invalid comment')
    return import_operation(import_workflow.act,identity['username'],payload.entity,payload.batch_id,payload.revision,payload.action,payload.comment,payload.group_no)

@app.get('/api/v1/accounting/import-source')
def import_source(response:Response,entity:Annotated[str,Query(pattern=DRAFT_ENTITY)],batch:Annotated[int,Query(ge=1,le=2147483647)],
 offset:Annotated[int,Query(ge=0,le=10000000)]=0,identity=Depends(current_identity)):
    import_gate(identity,entity)
    response.headers['Cache-Control']='no-store'
    return import_operation(import_workflow.source,identity['username'],entity,batch,offset)

class ImportReversal(BaseModel):
    model_config=ConfigDict(extra='forbid')
    entity: StrictStr=Field(pattern=DRAFT_ENTITY)
    batch_id: StrictInt=Field(ge=1,le=2147483647)
    transaction_id: StrictStr=Field(min_length=1,max_length=128)
    new_key: UUID
    reversal_date: StrictStr=Field(pattern=r'^[0-9]{4}-[0-9]{2}-[0-9]{2}$')

@app.post('/api/v1/accounting/import-reversal')
def import_reversal(payload:ImportReversal,response:Response,identity=Depends(current_identity)):
    import_gate(identity,payload.entity,True)
    if not access_for_identity(identity,'992580',write=True) or not journal_workflow.enabled():
        raise HTTPException(status_code=403,detail='Corporate reversal permission required')
    response.headers['Cache-Control']='no-store'
    return import_operation(import_workflow.reverse,identity['username'],payload.entity,payload.batch_id,payload.transaction_id,payload.new_key,payload.reversal_date)

from . import journal_search

@app.get('/api/v1/accounting/journal-search')
def search_journals(response:Response,entity:Annotated[str|None,Query(pattern=DRAFT_ENTITY)]=None,
 batch:Annotated[int|None,Query(ge=1,le=2147483647)]=None,
 creator:Annotated[str|None,Query(min_length=1,max_length=100)]=None,
 period:Annotated[str|None,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')]=None,
 status:Literal['draft','rejected','blocked','pending_review','approved','partial','posted','dismissed']|None=None,
 transaction:Annotated[str|None,Query(min_length=1,max_length=128)]=None,
 edit:bool=False,offset:Annotated[int,Query(ge=0,le=10000000)]=0,limit:Annotated[int,Query(ge=10,le=100)]=10,
 identity=Depends(current_identity)):
    if entity is not None and not access_for_identity(identity,entity):
        raise HTTPException(status_code=403,detail='Entity not accessible')
    response.headers['Cache-Control']='no-store'
    return import_operation(journal_search.search,identity['username'],entity,batch,creator,period,status,transaction,edit,offset,limit)

@app.get('/api/v1/accounting/journal-lookup')
def lookup_journal(response:Response,entity:Annotated[str,Query(pattern=DRAFT_ENTITY)],
 kind:Literal['journal','import'],batch:Annotated[int,Query(ge=1,le=2147483647)],identity=Depends(current_identity)):
    if not access_for_identity(identity,entity):
        raise HTTPException(status_code=403,detail='Entity not accessible')
    response.headers['Cache-Control']='no-store'
    return import_operation(journal_search.lookup,identity['username'],entity,kind,batch)

class ImportCorrectionLine(BaseModel):
    model_config=ConfigDict(extra='forbid')
    account_code: StrictStr=Field(max_length=128)
    debit_amount: StrictStr=Field(max_length=32)
    credit_amount: StrictStr=Field(max_length=32)
    transaction_date: StrictStr=Field(max_length=10)
    notes: StrictStr=Field(default='',max_length=2000)
    intercompany_flag: Literal['0','1']='0'
    counterparty_id: StrictStr=Field(default='',max_length=128)

class ImportCorrection(BaseModel):
    model_config=ConfigDict(extra='forbid')
    entity: StrictStr=Field(pattern=DRAFT_ENTITY)
    batch_id: StrictInt=Field(ge=1,le=2147483647)
    group_no: StrictInt=Field(ge=1,le=5000)
    revision: StrictInt=Field(ge=1,le=2147483646)
    comment: StrictStr=Field(min_length=1,max_length=2000)
    lines:list[ImportCorrectionLine]=Field(min_length=2,max_length=5000)

@app.post('/api/v1/accounting/import-correction')
def import_correction(payload:ImportCorrection,response:Response,identity=Depends(current_identity)):
    import_gate(identity,payload.entity,True)
    response.headers['Cache-Control']='no-store'
    if '\x00' in payload.comment:
        raise HTTPException(status_code=422,detail='Invalid comment')
    try:
        return import_operation(import_workflow.correct,identity,payload.entity,payload.batch_id,payload.group_no,payload.revision,[l.model_dump() for l in payload.lines],payload.comment)
    except ImportFormatError as exc:
        raise HTTPException(status_code=422,detail=str(exc)) from None
    except PermissionError:
        raise HTTPException(status_code=403,detail='Import correction not accessible') from None

from . import financial_statements, statement_xlsx, eliminations
from uuid import UUID

STATEMENT_ENTITY=r'^(?:992580|509000|5090(?:0[1-9]|[1-4][0-9]|50))$'

def statement_gate(identity,entity):
    if not access_for_identity(identity,entity):
        raise HTTPException(status_code=403,detail='Entity not accessible')
    if not financial_statements.enabled():
        raise HTTPException(status_code=503,detail='Financial statements are not enabled')
    if entity=='509000' and not financial_statements.combined_enabled():
        raise HTTPException(status_code=503,detail='Combined reporting is not enabled')

def statement_operation(fn,*args):
    try:
        return fn(*args)
    except ValueError as exc:
        raise HTTPException(status_code=422,detail=str(exc)) from None
    except psycopg.Error as exc:
        if exc.sqlstate=='42501':
            raise HTTPException(status_code=403,detail='Entity not accessible') from None
        if exc.sqlstate=='22023':
            raise HTTPException(status_code=422,detail='Invalid statement selection') from None
        if exc.sqlstate in ('OL409','23505'):
            raise HTTPException(status_code=409,detail='Conflicting adjustment; refresh before retrying') from None
        if exc.sqlstate=='OL423':
            raise HTTPException(status_code=423,detail='Accounting period locked') from None
        logger.error('Financial statement operation failed (%s)',type(exc).__name__)
    except (InvalidConfiguration,RuntimeError) as exc:
        logger.error('Financial statement operation failed (%s)',type(exc).__name__)
    raise HTTPException(status_code=503,detail='Financial statements unavailable')

@app.get('/api/v1/accounting/financial-statements')
def financial_report(response:Response,entity:Annotated[str,Query(pattern=STATEMENT_ENTITY)],
 kind:Literal['income','balance','trailing','cashflow','equity'],
 mode:Literal['monthly','quarterly','ytd','annual','asof','trailing'],
 end:Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
 compare:Annotated[str|None,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')]=None,
 export:Literal['json','xlsx']='json',basis:Literal['combined','adjusted']='combined',identity=Depends(current_identity)):
    statement_gate(identity,entity)
    adjusted_gate(entity,basis)
    response.headers['Cache-Control']='no-store'
    data=statement_operation(financial_statements.report,identity['username'],entity,kind,mode,end,compare,*(['adjusted'] if basis=='adjusted' else []))
    if export=='xlsx':
        if data['blocked']:
            raise HTTPException(status_code=422,detail='Statement withheld; resolve ledger integrity issues')
        content=statement_xlsx.workbook(data)
        return Response(content=content,media_type='application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
            headers={'Cache-Control':'no-store','Content-Disposition':f'attachment; filename="OneLedger-{entity}-{kind}-{end}.xlsx"'})
    return data

@app.get('/api/v1/accounting/financial-statement-detail')
def financial_statement_detail(response:Response,entity:Annotated[str,Query(pattern=STATEMENT_ENTITY)],
 start:Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
 end:Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
 section:Annotated[str,Query(max_length=40)],account:Annotated[str,Query(max_length=136)],
 side:Literal['net','debit','credit']='net',offset:Annotated[int,Query(ge=0,le=10000000)]=0,
 limit:Annotated[int,Query(ge=1,le=100)]=10,basis:Literal['combined','adjusted']='combined',identity=Depends(current_identity)):
    statement_gate(identity,entity)
    adjusted_gate(entity,basis)
    response.headers['Cache-Control']='no-store'
    return statement_operation(financial_statements.detail,identity['username'],entity,start,end,section,account,side,offset,limit,*(['adjusted'] if basis=='adjusted' else []))

# Corporate reconciliation has an independent rollout flag. No write endpoint.
from . import intercompany_reconciliation

@app.get('/api/v1/accounting/intercompany-reconciliation')
def intercompany_report(response:Response,
 end:Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
 pair:Annotated[str|None,Query(max_length=13)]=None,
 offset:Annotated[int,Query(ge=0,le=10000000)]=0,
 limit:Annotated[int,Query(ge=1,le=100)]=25,
 identity=Depends(current_identity)):
    statement_gate(identity,'509000')
    if not intercompany_reconciliation.enabled():
        raise HTTPException(status_code=503,detail='Intercompany reconciliation is not enabled')
    response.headers['Cache-Control']='no-store'
    return statement_operation(intercompany_reconciliation.report,identity['username'],end,pair,offset,limit)

def adjusted_gate(entity,basis):
    if basis=='adjusted':
        if entity!='509000':raise HTTPException(status_code=422,detail='Adjustments are group-only')
        if not eliminations.enabled():raise HTTPException(status_code=503,detail='Eliminations not enabled')

def elimination_gate(identity,write=False):
    statement_gate(identity,'509000')
    adjusted_gate('509000','adjusted')
    if write and (identity.get('role') not in ('admin','accountant') or not access_for_identity(identity,'992580',write=True)):
        raise HTTPException(status_code=403,detail='Corporate accountant required')

@app.get('/api/v1/accounting/eliminations')
def elimination_workspace(response:Response,period:Annotated[str,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')],
 offset:Annotated[int,Query(ge=0,le=10000000)]=0,limit:Annotated[int,Query(ge=1,le=100)]=25,entry_id:UUID|None=None,identity=Depends(current_identity)):
    elimination_gate(identity)
    response.headers['Cache-Control']='no-store'
    return statement_operation(eliminations.workspace,identity['username'],period,offset,limit,entry_id)

@app.post('/api/v1/accounting/eliminations')
def elimination_submit(payload:eliminations.Proposal,response:Response,identity=Depends(current_identity)):
    elimination_gate(identity,True)
    response.headers['Cache-Control']='no-store'
    return statement_operation(eliminations.submit,identity['username'],payload)

@app.post('/api/v1/accounting/eliminations/decision')
def elimination_decide(payload:eliminations.Decision,response:Response,identity=Depends(current_identity)):
    elimination_gate(identity,True)
    response.headers['Cache-Control']='no-store'
    return statement_operation(eliminations.decide,identity['username'],payload)

# Read-only homepage summary; same scope and accounting data as financial statements.
from . import dashboard

@app.get('/api/v1/accounting/dashboard')
def accounting_dashboard(response:Response,entity:Annotated[str,Query(pattern=STATEMENT_ENTITY)],
 end:Annotated[str|None,Query(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')]=None,
 basis:Literal['combined','adjusted']='combined',identity=Depends(current_identity)):
    statement_gate(identity,entity)
    adjusted_gate(entity,basis)
    response.headers['Cache-Control']='no-store'
    return statement_operation(dashboard.report,identity['username'],entity,end,basis)
