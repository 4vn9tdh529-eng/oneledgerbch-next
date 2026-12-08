from typing import Literal
from pydantic import BaseModel, ConfigDict, Field, StrictStr, StrictBool, StrictInt, field_validator

class CorporateAccountSave(BaseModel):
    model_config=ConfigDict(extra='forbid')
    code: StrictStr = Field(pattern=r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$')
    expected_revision: StrictInt = Field(ge=0,le=9007199254740990)
    name: StrictStr = Field(min_length=1,max_length=200)
    category: Literal['Assets','Liabilities','Equity','Revenue','Expenses']
    normal_balance: Literal['Debit','Credit']
    active: StrictBool
    intercompany: StrictBool

    @field_validator('name')
    @classmethod
    def validate_name(cls,value):
        if not value.strip() or '\x00' in value:
            raise ValueError('Account name is required')
        return value.strip()
