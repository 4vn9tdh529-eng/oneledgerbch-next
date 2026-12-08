# OneLedger CSV Import — Format v1

Adopted December 7, 2026. User confirmed there is no pre-existing required CSV format. This is OneLedger's own standard, aligned with the journal worksheet; it is not a Yardi file format. The blank template and synthetic example are in frontend/public/templates/. No live migration, import posting or deployment authorized.

| Header | Meaning |
| --- | --- |
| transaction_id | Stable source transaction reference, identical across all lines of one transaction. Unique per originating entity across uploads, not an assigned OneLedger batch ID. |
| subsidiary_id | Posting entity, must match the authorized entity selected for the upload. |
| account_code | Original local ERP account code, stored as text; resolve by the originating entity's registry tier. Subsidiary imports use local ERP codes even for corporate uploaders. HQ 992580 uses corporate codes directly (native tier 0). |
| debit_amount | Nonnegative decimal USD amount, max two decimal places. |
| credit_amount | Nonnegative decimal USD amount, max two decimal places. Exactly one side positive per populated row; leave the other blank or zero. |
| notes | Transaction explanation, optional. Account description is derived from the mapped chart, not supplied as authoritative CSV data. |
| transaction_date | YYYY-MM-DD; all rows must fall within the selected posting month. |
| intercompany_flag | 0 for ordinary, 1 for declared intercompany. Set 1 only on applicable intercompany rows; ordinary rows remain 0. Classified accounts and a supplied partner also trigger detection. |
| counterparty_id | Blank for ordinary rows; valid different registry entity, canonical V-code or configured origin-specific ERP alias for applicable intercompany rows. At most one resolved partner per transaction. |

Use UTF-8, comma delimiters, one header row, no totals/footer or extra blank rows, quote notes containing commas or quotes. Preserve original account codes as text in Excel; avoid currency symbols, thousands separators or rounded values. Blank template contains header only; add actual lines before uploading. Five required parser headers are transaction_id, account_code, debit_amount, credit_amount, transaction_date; all nine canonical template columns are recommended. Optional columns are supported by the existing parser; absent subsidiary_id means selected entity, absent notes blank, absent flag 0, absent counterparty blank. Missing intercompany details must block validation when known designated accounts indicate intercompany activity.

Upload one entity and month per file. Each transaction must balance independently. Example is synthetic and uses verified Tier 1 local codes for subsidiary 509004; transaction 001 is $5,000 cash sales, transaction 002 is a $1,500 intercompany advance to 509024. Both balance; total debits and credits $6,500 each. The second requires review before posting. Use fresh transaction IDs for unrelated transactions; never change IDs simply to bypass duplicate protection.

Proposed overlap control: enforce unique accepted source transaction identity (originating entity, transaction_id) across imported transactions, in addition to the file SHA-256, so reordered/edited copies cannot post the same source transaction twice. Implemented as an unverified candidate; correction after posting uses a separate auditable reversal. Source IDs matching the reserved native journal pattern J-number-number are invalid. Distinct lines with equal amounts are not automatically duplicate transactions.

The revised Phase 6 implementation processes balanced transactions independently. Valid ordinary groups post; valid IC groups require approval; blocked groups remain unposted. Invalid source identifiers or global file errors block all groups. Same raw file can revalidate unresolved groups only; posted group snapshots are preserved. No source employee field is trusted; uploader is recorded by the server. Source IDs must have no surrounding whitespace. See PHASE6_PLAN.md for migration and tests.
