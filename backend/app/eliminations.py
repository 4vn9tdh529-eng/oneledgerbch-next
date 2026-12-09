"""Phase 10 separate consolidation adjustment workflow."""
import os
from uuid import UUID
from typing import Literal, Annotated
from pydantic import BaseModel, ConfigDict, Field, StrictInt, StrictStr, model_validator
from psycopg.types.json import Jsonb
from .accounts import db
from .financial_statements import month_num

def enabled():
    return os.getenv('ONELEDGER_ELIMINATIONS')=='1'

AnnotatedSourceId=Annotated[StrictInt,Field(ge=1,le=2147483647)]

class AdjustmentLine(BaseModel):
    model_config=ConfigDict(extra='forbid')
    account: StrictStr=Field(min_length=1,max_length=128)
    debit: StrictStr=Field(pattern=r'^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$')
    credit: StrictStr=Field(pattern=r'^(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$')

class Proposal(BaseModel):
    model_config=ConfigDict(extra='forbid')
    id: UUID
    period: StrictStr=Field(pattern=r'^[0-9]{4}-(0[1-9]|1[0-2])$')
    kind: Literal['match','manual','reversal']
    reference: StrictStr=Field(min_length=1,max_length=500)
    rationale: StrictStr=Field(min_length=1,max_length=2000)
    receivable_id: StrictInt|None=Field(default=None,ge=1,le=2147483647)
    payable_id: StrictInt|None=Field(default=None,ge=1,le=2147483647)
    original_id: UUID|None=None
    category: Literal['investment_equity','internal_income_expense','unrealized_profit','other']|None=None
    source_ids: list[AnnotatedSourceId]=Field(default_factory=list,max_length=100)
    lines: list[AdjustmentLine]=Field(default_factory=list,max_length=100)

    @model_validator(mode='after')
    def check(self):
        month_num(self.period)
        if not self.reference.strip() or not self.rationale.strip() or '\x00' in self.reference+self.rationale:
            raise ValueError('Reference and rationale required')
        if self.kind=='match':
            if self.receivable_id is None or self.payable_id is None or self.receivable_id==self.payable_id or self.original_id or self.category or self.source_ids or self.lines:
                raise ValueError('Choose two reciprocal source records')
        elif self.kind=='manual':
            if self.receivable_id is not None or self.payable_id is not None or self.original_id or not self.category or not self.source_ids or len(set(self.source_ids))!=len(self.source_ids) or len(self.lines)<2:
                raise ValueError('Manual adjustment requires category, unique source records and lines')
        elif not self.original_id or self.receivable_id is not None or self.payable_id is not None or self.category or self.source_ids or self.lines:
            raise ValueError('Choose original approved adjustment')
        return self

class Decision(BaseModel):
    model_config=ConfigDict(extra='forbid')
    id: UUID
    decision: Literal['approved','rejected']
    note: StrictStr=Field(min_length=1,max_length=2000)

    @model_validator(mode='after')
    def check(self):
        if not self.note.strip() or '\x00' in self.note:raise ValueError('Decision note required')
        return self

def workspace(actor,period,offset=0,limit=25,entry_id=None):
    month_num(period)
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        return c.execute('SELECT oneledger_draft_private.elimination_workspace(%s,%s,%s,%s,%s) AS result',(actor,period,offset,limit,entry_id)).fetchone()['result']

def submit(actor,p):
    data=p.model_dump(mode='json',exclude={'id','period','kind','reference','rationale'},exclude_none=True)
    with db() as c:
        return c.execute('SELECT oneledger_draft_private.elimination_submit(%s,%s,%s,%s,%s,%s,%s) AS result',(actor,p.id,p.period,p.kind,p.reference,p.rationale,Jsonb(data))).fetchone()['result']

def decide(actor,p):
    with db() as c:
        return c.execute('SELECT oneledger_draft_private.elimination_decide(%s,%s,%s,%s) AS result',(actor,p.id,p.decision,p.note)).fetchone()['result']
