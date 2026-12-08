"""Strict input contracts for Phase 5 draft storage; no database access."""
from datetime import date
import re
from uuid import UUID
from pydantic import BaseModel, ConfigDict, Field, StrictInt, StrictStr, StrictBool, field_validator, model_validator

ENTITY = r'^(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))$'
MONTH = r'^[0-9]{4}-(?:0[1-9]|1[0-2])$'
AMOUNT = re.compile(r'(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,2})?\Z', re.ASCII)


class DraftLine(BaseModel):
    model_config = ConfigDict(extra='forbid')
    account: StrictStr = Field(max_length=128)
    debit: StrictStr = Field(max_length=15)
    credit: StrictStr = Field(max_length=15)
    notes: StrictStr = Field(max_length=2000)
    date: StrictStr = Field(min_length=10, max_length=10)
    partner_entity: StrictStr | None = Field(default=None,pattern=ENTITY)

    @field_validator('account', 'notes')
    @classmethod
    def text_valid(cls, value: str) -> str:
        if '\x00' in value:
            raise ValueError('NUL bytes are not allowed')
        return value

    @field_validator('debit', 'credit')
    @classmethod
    def valid_amount(cls, value: str) -> str:
        if value and not AMOUNT.fullmatch(value):
            raise ValueError('Enter a nonnegative amount with at most two decimal places')
        return value

    @field_validator('date')
    @classmethod
    def valid_date(cls, value: str) -> str:
        if date.fromisoformat(value).isoformat() != value:
            raise ValueError('Use YYYY-MM-DD')
        return value

    @model_validator(mode='after')
    def one_side(self):
        # Incomplete and unbalanced drafts are allowed; dual-sided lines are not.
        if any(ch in '123456789' for ch in self.debit) and any(ch in '123456789' for ch in self.credit):
            raise ValueError('A line cannot contain both a positive debit and credit')
        return self


class DraftSave(BaseModel):
    model_config = ConfigDict(extra='forbid')
    draft_key: UUID
    entity: StrictStr = Field(pattern=ENTITY)
    expected_revision: StrictInt = Field(ge=0, le=2147483646)
    posting_month: StrictStr = Field(pattern=MONTH)
    description: StrictStr = Field(max_length=500)
    lines: list[DraftLine] = Field(max_length=1000)
    line_partner_mode: StrictBool = False
    manual_intercompany: StrictBool | None = None
    partner_entity: StrictStr | None = Field(default=None,pattern=ENTITY)

    @field_validator('description')
    @classmethod
    def description_valid(cls, value: str) -> str:
        if '\x00' in value:
            raise ValueError('NUL bytes are not allowed')
        return value

    @model_validator(mode='after')
    def validate_month(self):
        partners = {line.partner_entity for line in self.lines if line.partner_entity is not None}
        if self.line_partner_mode:
            if self.manual_intercompany is None or self.partner_entity is not None or self.entity in partners or len(partners)>1:
                raise ValueError('Choose at most one valid partner per journal')
        elif partners:
            raise ValueError('Line partner mode required')
        if self.partner_entity == self.entity or (self.partner_entity is not None and self.manual_intercompany is None):
            raise ValueError('Invalid partner selection')
        if self.posting_month.startswith('0000') or any(
            not line.date.startswith(self.posting_month + '-') for line in self.lines
        ):
            raise ValueError('All line dates must fall in the selected posting month')
        return self


class DraftDiscard(BaseModel):
    model_config = ConfigDict(extra='forbid')
    draft_key: UUID
    entity: StrictStr = Field(pattern=ENTITY)
    expected_revision: StrictInt = Field(ge=1, le=2147483646)
