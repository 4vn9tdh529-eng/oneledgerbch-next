"""Offline Phase 6 CSV validation; no database access or posting.

The canonical header is documented in PHASE6_CSV_FORMAT.md.
The caller must supply server-authorized entity/month and trusted mappings.
"""
import csv
import hashlib
import io
import re
from collections import defaultdict
from dataclasses import dataclass
from datetime import date

MAX_BYTES = 2_000_000
MAX_ROWS = 5000
MAX_MINOR = 99_999_999_999_999
REQUIRED = frozenset(('transaction_id', 'account_code', 'debit_amount',
                      'credit_amount', 'transaction_date'))
OPTIONAL = frozenset(('subsidiary_id', 'notes', 'intercompany_flag', 'counterparty_id'))
AMOUNT = re.compile(r'(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,2})?\Z', re.ASCII)
ENTITY = re.compile(r'(?:992580|5090(?:0[1-9]|[1-4][0-9]|50))\Z', re.ASCII)


class ImportFormatError(ValueError):
    pass


@dataclass(frozen=True)
class ApprovedMapping:
    corporate_code: str
    revision: int
    active: bool
    intercompany: bool = False


def cents(value):
    if not value:
        return 0
    if not AMOUNT.fullmatch(value):
        raise ValueError('invalid amount')
    whole, _, fraction = value.partition('.')
    return int(whole)*100 + int(fraction.ljust(2, '0'))


def validate_csv(raw: bytes, *, entity: str, month: str,
                 registry: frozenset[str], mappings: dict[str, ApprovedMapping],
                 partner_aliases: dict[str, str] | None = None) -> dict:
    """Return all staged rows and blocking issues; never discard bad rows silently."""
    if not ENTITY.fullmatch(entity) or entity not in registry:
        raise ImportFormatError('Invalid authorized entity')
    try:
        if date.fromisoformat(month+'-01').isoformat()[:7] != month:
            raise ValueError
    except ValueError:
        raise ImportFormatError('Invalid posting month') from None
    partner_aliases = partner_aliases or {}
    if not raw or len(raw) > MAX_BYTES or b'\x00' in raw:
        raise ImportFormatError('Empty, oversized or invalid file')
    try:
        reader = csv.reader(io.StringIO(raw.decode('utf-8-sig'), newline=''), strict=True)
        header = next(reader)
        if len(set(header)) != len(header) or not REQUIRED.issubset(header) or set(header)-REQUIRED-OPTIONAL:
            raise ImportFormatError('Missing, duplicate or unsupported CSV headers')
        rows = []
        issues = []
        groups = defaultdict(list)
        total_debit = total_credit = 0
        needs_review = False
        for values in reader:
            row_number = reader.line_num
            if len(rows) >= MAX_ROWS:
                raise ImportFormatError('Too many CSV rows')
            if len(values) != len(header):
                raise ImportFormatError(f'Wrong number of columns at physical line {row_number}')
            item = dict(zip(header, values))
            row = {'source_line': row_number, 'raw': item, 'corporate_code': None,
                   'mapping_revision': None, 'debit_minor': None, 'credit_minor': None,
                   'intercompany': False, 'resolved_counterparty': None}
            rows.append(row)
            def issue(code):
                issues.append({'source_line': row_number, 'code': code})
            tx, code = item['transaction_id'], item['account_code']
            if not tx.strip() or tx!=tx.strip() or len(tx)>128 or re.fullmatch(r'J-[0-9]+-[0-9]+',tx):
                issue('invalid_transaction_id')
            else:
                groups[tx].append(row)
            if not code.strip() or len(code)>128:
                issue('invalid_account_code')
            else:
                mapped = mappings.get(code)
                if not mapped or mapped.revision < 1:
                    issue('unmapped_account')
                elif not mapped.active:
                    issue('inactive_account')
                else:
                    row.update(corporate_code=mapped.corporate_code, mapping_revision=mapped.revision)
            if item.get('subsidiary_id', entity) != entity:
                issue('wrong_entity')
            try:
                d = date.fromisoformat(item['transaction_date'])
                if d.isoformat()!=item['transaction_date'] or d.isoformat()[:7]!=month:
                    raise ValueError
            except ValueError:
                issue('invalid_or_out_of_period_date')
            try:
                debit, credit = cents(item['debit_amount']), cents(item['credit_amount'])
                if (debit>0)==(credit>0):
                    raise ValueError
                row.update(debit_minor=debit, credit_minor=credit)
                total_debit += debit
                total_credit += credit
            except ValueError:
                issue('invalid_amount_or_side')
            if len(item.get('notes',''))>2000:
                issue('notes_too_long')
            flag, cp = item.get('intercompany_flag','0'), item.get('counterparty_id','')
            if flag not in ('0','1'):
                issue('invalid_intercompany_flag')
            mapped = mappings.get(code)
            if flag=='1' or cp or (mapped and mapped.intercompany):
                needs_review = True
                row['intercompany'] = True
                normalized = cp.strip(' ').upper()
                resolved = normalized if ENTITY.fullmatch(normalized) else partner_aliases.get(normalized)
                if not resolved or resolved==entity or resolved not in registry:
                    issue('invalid_counterparty')
                else:
                    row['resolved_counterparty'] = resolved
        if not rows:
            raise ImportFormatError('No transaction rows')
    except (UnicodeError, csv.Error, StopIteration) as exc:
        raise ImportFormatError('Malformed UTF-8 CSV') from exc
    for tx, group in groups.items():
        if (len(group)<2 or any(r['debit_minor'] is None for r in group) or
            sum(r['debit_minor'] or 0 for r in group)!=sum(r['credit_minor'] or 0 for r in group)):
            issues.append({'transaction_id': tx, 'code': 'unbalanced_transaction'})
        counterparties = {r['resolved_counterparty'] for r in group if r['resolved_counterparty']}
        if len(counterparties)>1:
            issues.append({'transaction_id': tx, 'code': 'multiple_counterparties'})
    if total_debit>MAX_MINOR or total_credit>MAX_MINOR:
        issues.append({'code':'batch_total_limit'})
    return {'file_sha256': hashlib.sha256(raw).hexdigest(), 'entity': entity,
            'posting_month': month, 'rows': rows, 'issues': issues,
            'total_debit_minor': total_debit, 'total_credit_minor': total_credit,
            'transaction_count': len(groups),
            'review_transaction_count': sum(any(r['intercompany'] for r in group) for group in groups.values()),
            'requires_review': needs_review, 'validation_passed': not issues}

def derive_import_entity(raw: bytes) -> str:
    """Resolve exactly one explicit entity from every physical CSV record.
    No caller-selected entity, no implicit default, no mixed-entity files.
    """
    if not raw or len(raw)>MAX_BYTES or b'\x00' in raw:
        raise ImportFormatError('Empty, oversized or invalid file')
    try:
        reader=csv.reader(io.StringIO(raw.decode('utf-8-sig'),newline=''),strict=True)
        header=next(reader)
        if len(set(header))!=len(header) or 'subsidiary_id' not in header:
            raise ImportFormatError('CSV requires a subsidiary_id column')
        idx=header.index('subsidiary_id')
        entity=None
        for n,row in enumerate(reader,1):
            if n>MAX_ROWS or len(row)!=len(header):
                raise ImportFormatError('Invalid CSV row count or structure')
            code=row[idx]
            if not ENTITY.fullmatch(code) or (entity is not None and entity!=code):
                raise ImportFormatError('Every CSV line must contain the same valid posting entity ID')
            entity=code
        if entity is None:
            raise ImportFormatError('No transaction rows')
        return entity
    except (UnicodeError,csv.Error,StopIteration) as exc:
        raise ImportFormatError('Malformed UTF-8 CSV') from exc
