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
    action: Literal['submit','approve','reject','reopen','post']
    counterparty: StrictStr | None = Field(default=None,pattern=ENTITY)
    comment: StrictStr = Field(default='',max_length=2000)

    @model_validator(mode='after')
    def valid_action(self):
        if '\x00' in self.comment:
            raise ValueError('Invalid comment')
        if self.action == 'submit':
            if not self.counterparty or self.counterparty == self.entity:
                raise ValueError('Choose another valid counterparty')
        elif self.counterparty is not None:
            raise ValueError('Counterparty can only be set at submission')
        if self.action in ('approve','reject','reopen') and not self.comment.strip():
            raise ValueError('A comment is required')
        return self
