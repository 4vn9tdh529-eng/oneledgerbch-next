"""Phase 6 read-only upload preview. No import batch or ledger mutation."""
from .accounts import db
from .security import access_for_identity
from .import_validation import ApprovedMapping, ImportFormatError, validate_csv

def preview(identity, entity, month, raw, *, internal=False):
    if not access_for_identity(identity,entity,write=True):
        raise PermissionError('Import entity not accessible')
    with db() as c:
        c.execute('SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY')
        source=c.execute('SELECT erp_tier FROM public.subsidiaries WHERE subsidiary_id=%s',(entity,)).fetchone()
        if not source or (entity!='992580' and source['erp_tier'] not in (1,2,3,4)):
            raise ImportFormatError('Originating subsidiary requires a configured ERP tier')
        tier=0 if entity=='992580' else source['erp_tier']
        mappings={}
        rows=c.execute("""
          SELECT account_code AS source_code,account_code AS corporate_code,phase5_revision AS revision,active,phase5_intercompany
          FROM public.corporate_accounts
        """).fetchall() if entity=='992580' else c.execute("""
          SELECT m.source_code,m.corporate_code,m.revision,a.active,a.phase5_intercompany
          FROM public.tier_account_mappings m JOIN public.corporate_accounts a ON a.account_code=m.corporate_code
          WHERE m.tier=%s AND m.revision>0 AND m.approved_by IS NOT NULL AND m.approved_at IS NOT NULL
        """,(tier,)).fetchall()
        for r in rows:
            mappings[r['source_code']]=ApprovedMapping(r['corporate_code'],r['revision'],r['active']==1,r['phase5_intercompany'])
        catalog=c.execute('SELECT oneledger_draft_private.partner_catalog(%s,%s) AS result',(identity['username'],entity)).fetchone()['result']
        registry={entity}
        aliases={}
        for p in catalog['partners']:
            partner=p['entity_id']
            registry.add(partner)
            for code in [p['code'],*p['aliases']]:
                key=code.upper()
                if key in aliases and aliases[key]!=partner:
                    raise RuntimeError('Ambiguous approved partner mapping')
                aliases[key]=partner
        result=validate_csv(raw,entity=entity,month=month,registry=frozenset(registry),mappings=mappings,partner_aliases=aliases)
        result['erp_tier']=tier
        corporate=access_for_identity(identity,'992580')
        result['mode']='corporate' if corporate else 'local'
        # A local user can inspect their submitted data and mapping status, not the corporate COA.
        for row in result['rows']:
            row['mapped']=row['corporate_code'] is not None
            if not corporate and not internal:
                row.pop('corporate_code',None)
                row.pop('mapping_revision',None)
        return result
