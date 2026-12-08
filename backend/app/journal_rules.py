"""Pure Phase 5 rules; no DB access, API endpoints, or posting side effects.

Inputs describing account resolution, permissions and periods MUST be obtained
from trusted server-side state. A future transactional adapter must recheck
these under lock; these helpers alone do not authorize or persist anything.
"""
from dataclasses import dataclass
from hashlib import sha256
import json
import re


class JournalRuleError(ValueError):
    pass


# Proposed bound, to be reconciled with actual database precision before rollout.
MAX_MINOR = 99_999_999_999_999
_AMOUNT = re.compile(r"(?:0|[1-9][0-9]{0,11})(?:\.[0-9]{1,2})?\Z", re.ASCII)


def minor_units(value: str) -> int:
    """Accept nonnegative decimal strings only; never round or accept floats."""
    if not isinstance(value, str) or not _AMOUNT.fullmatch(value):
        raise JournalRuleError("Amount must be a nonnegative decimal with at most two places")
    whole, _, fraction = value.partition(".")
    return int(whole) * 100 + int(fraction.ljust(2, "0"))


def posting_entity(entity: str) -> bool:
    return isinstance(entity, str) and (entity == "992580" or (
        bool(re.fullmatch(r"[0-9]{6}", entity)) and "509001" <= entity <= "509050"
    ))


@dataclass(frozen=True)
class ResolvedLine:
    corporate_code: str
    debit: str
    credit: str
    active: bool
    intercompany_account: bool
    source_code: str | None = None
    mapping_revision: int | None = None
    counterparty: str | None = None
    notes: str = ""


@dataclass(frozen=True)
class ValidatedJournal:
    total_minor: int
    requires_review: bool
    fingerprint: str


def validate_journal(*, entity: str, posting_date: str, lines: list[ResolvedLine],
                     registry: frozenset[str], period_open: bool) -> ValidatedJournal:
    """Validate a resolved single-entity batch and bind review to its content."""
    from datetime import date
    if not posting_entity(entity) or entity not in registry:
        raise JournalRuleError("Invalid posting entity")
    try:
        if date.fromisoformat(posting_date).isoformat() != posting_date:
            raise ValueError
    except (TypeError, ValueError):
        raise JournalRuleError("Invalid posting date") from None
    if period_open is not True:
        raise JournalRuleError("Posting period is not open")
    if not 2 <= len(lines) <= 1000:
        raise JournalRuleError("A batch needs 2–1000 populated lines")
    debit_total = credit_total = 0
    review = False
    snapshot = []
    for line in lines:
        if not isinstance(line.corporate_code, str) or not line.corporate_code.strip() or line.active is not True:
            raise JournalRuleError("Account must exist and be active")
        if line.source_code is not None:
            if (not isinstance(line.source_code, str) or not line.source_code.strip()
                    or type(line.mapping_revision) is not int or line.mapping_revision < 1):
                raise JournalRuleError("Source account requires an approved mapping revision")
        elif line.mapping_revision is not None:
            raise JournalRuleError("Mapping revision requires a source account")
        debit, credit = minor_units(line.debit), minor_units(line.credit)
        if (debit > 0) == (credit > 0):
            raise JournalRuleError("Exactly one side of each line must be positive")
        if type(line.intercompany_account) is not bool:
            raise JournalRuleError("Account classification is required")
        if line.intercompany_account:
            if (not posting_entity(line.counterparty) or line.counterparty == entity
                    or line.counterparty not in registry):
                raise JournalRuleError("Intercompany account requires a valid other entity")
            review = True
        elif line.counterparty is not None:
            raise JournalRuleError("Counterparty requires an intercompany account")
        debit_total += debit
        credit_total += credit
        snapshot.append([line.corporate_code, debit, credit, line.source_code,
                         line.mapping_revision, line.intercompany_account, line.counterparty, line.notes])
    if debit_total != credit_total or debit_total > MAX_MINOR:
        raise JournalRuleError("Batch must balance within the supported amount limit")
    canonical = json.dumps([entity, posting_date, snapshot], ensure_ascii=True, separators=(",", ":"))
    return ValidatedJournal(debit_total, review, sha256(canonical.encode()).hexdigest())


@dataclass(frozen=True)
class ReviewDecision:
    journal_id: str
    revision: int
    fingerprint: str
    reviewer: str
    approved: bool
    comment: str


def decide_review(*, journal_id: str, revision: int, expected_revision: int,
                  status: str, validated: ValidatedJournal, creator: str, submitter: str,
                  reviewer: str, reviewer_role: str, reviewer_is_hq: bool,
                  scope_authorized: bool, approved: bool, comment: str) -> ReviewDecision:
    """Proposed admin/HQ-accountant policy. Scope must come from server authorization."""
    if not journal_id or type(revision) is not int or revision < 1 or revision != expected_revision:
        raise JournalRuleError("Stale or invalid journal revision")
    if status != "pending_review" or not validated.requires_review:
        raise JournalRuleError("Journal is not awaiting intercompany review")
    if (not reviewer or reviewer in (creator, submitter) or scope_authorized is not True
            or not (reviewer_role == "admin" or (reviewer_role == "accountant" and reviewer_is_hq is True))):
        raise JournalRuleError("Independent authorized reviewer required")
    if type(approved) is not bool or not isinstance(comment, str) or not comment.strip() or len(comment) > 2000:
        raise JournalRuleError("A decision and review comment are required")
    return ReviewDecision(journal_id, revision, validated.fingerprint, reviewer, approved, comment.strip())


def require_posting_review(*, journal_id: str, revision: int, status: str,
                           validated: ValidatedJournal, decision: ReviewDecision | None) -> None:
    """Reject stale approval, re-posting and bypass; actual posting is not implemented."""
    if type(revision) is not int or revision < 1 or not journal_id:
        raise JournalRuleError("Invalid journal identity or revision")
    if not validated.requires_review:
        if status != "draft" or decision is not None:
            raise JournalRuleError("Ordinary journal must be an unreviewed draft")
        return
    if (status != "approved" or decision is None or not decision.approved
            or decision.journal_id != journal_id or decision.revision != revision
            or decision.fingerprint != validated.fingerprint):
        raise JournalRuleError("Current journal content requires independent approval")
