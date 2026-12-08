"""Workflow input contracts. Identity is always supplied by the authenticated API."""
from typing import Literal
from uuid import UUID
from pydantic import BaseModel, ConfigDict, Field, StrictInt, StrictStr, model_validator
from .draft_models import ENTITY

class JournalAction(BaseModel):
    model_config = ConfigDict(extra='forbid')
    entity: StrictStr = Field(pattern=ENTITY)
    draft_key: UUID
    expected_revision: StrictInt = Field(ge=1,le=2147483646)
    action: Literal['submit','approve','reject','reopen','post','request_post','comment','identify_partner']
    counterparty: StrictStr | None = Field(default=None,pattern=ENTITY)
    comment: StrictStr = Field(default='',max_length=2000)

    @model_validator(mode='after')
    def valid_action(self):
        if '\x00' in self.comment:
            raise ValueError('Invalid comment')
        if self.action in ('submit','identify_partner'):
            if not self.counterparty or self.counterparty == self.entity:
                raise ValueError('Choose another valid counterparty')
        elif self.action == 'request_post':
            if self.counterparty == self.entity:
                raise ValueError('Choose another valid counterparty')
        elif self.counterparty is not None:
            raise ValueError('Counterparty can only be set at submission')
        if self.action in ('approve','reject','reopen','comment','identify_partner') and not self.comment.strip():
            raise ValueError('A comment is required')
        return self

class JournalReversal(BaseModel):
    model_config = ConfigDict(extra='forbid')
    entity: StrictStr = Field(pattern=ENTITY)
    original_key: UUID
    new_key: UUID
    reversal_date: StrictStr = Field(min_length=10,max_length=10)

    @model_validator(mode='after')
    def validate_reversal(self):
        from datetime import date
        if self.original_key == self.new_key or date.fromisoformat(self.reversal_date).isoformat() != self.reversal_date:
            raise ValueError('Invalid reversal request')
        return self

class PartnerAlias(BaseModel):
    model_config = ConfigDict(extra='forbid')
    origin_entity: StrictStr = Field(pattern=ENTITY)
    partner_entity: StrictStr = Field(pattern=ENTITY)
    alias_code: StrictStr = Field(pattern=r'^[A-Za-z0-9][A-Za-z0-9._/-]{0,63}$')

    @model_validator(mode='after')
    def validate_partner(self):
        if self.origin_entity == self.partner_entity:
            raise ValueError('Choose another subsidiary')
        self.alias_code = self.alias_code.upper()
        return self
