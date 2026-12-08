import {readAccounting,type JournalCatalog} from './accounting';

export type ReportQuery = {entity?:string;period?:string;account?:string;offset?:string};
export type LedgerAccount={key:string;code:string|null;name:string;opening:string;period_debit:string;period_credit:string;ending:string;debit_balance:string;credit_balance:string};
export type LedgerRow={record_id:number;transaction_id:string;account_key:string;code:string|null;name:string;debit:string;credit:string;date:string;notes:string|null;intercompany:boolean;counterparty:string|null;mapping_revision:number|null;reverses_record_id:number|null;batch_origin:string|null;batch_number:number|null;user_id:string;posted_by:string|null;posted_at:string|null;source_links:{type:string;batch:number;line:number}[]};
export type LedgerReport={entity:string;period:string;mode:'corporate'|'local';account:string|null;integrity_errors:number;inferred_period_rows:number;missing_source_rows:number;accounts:LedgerAccount[];tb_debit:string;tb_credit:string;opening:string;period_debit:string;period_credit:string;ending:string;row_count:number;rows:LedgerRow[]};

export const PAGE_SIZE=100;
// SQL uses numeric; amounts stay decimal strings to avoid JavaScript precision loss.
export function money(amount:string){
 const match=/^(-?)(\d+)(?:\.(\d+))?$/.exec(amount);
 if(!match)return '—';
 const [,sign,whole,fraction='']=match;
 return (sign==='-'?'-':'')+'$'+whole.replace(/\B(?=(\d{3})+(?!\d))/g,',')+'.'+fraction.padEnd(2,'0').slice(0,2);
}
export function cents(amount:string):bigint{
 const m=/^(-?)(\d+)(?:\.(\d+))?$/.exec(amount);
 if(!m)throw Error('Invalid report amount');
 return (BigInt(m[2])*BigInt(100)+BigInt((m[3]??'').padEnd(2,'0').slice(0,2)))*(m[1]==='-'?BigInt(-1):BigInt(1));
}
export function ledgerUrl(entity:string,period:string,account?:string,offset=0){
 const q=new URLSearchParams({entity,period});
 if(account)q.set('account',account);
 if(offset)q.set('offset',String(offset));
 return '/financial-manager/general-ledger?'+q.toString();
}
export async function loadLedger(query:ReportQuery,trialBalance=false){
 // Next can supply arrays for repeated query keys. Ignore them only after validating their shape.
 const badQuery=Object.values(query).some(value=>value!==undefined&&typeof value!=='string');
 if(badQuery)query={};
 const catalog=await readAccounting<JournalCatalog>('/api/v1/accounting/journal-catalog');
 const entities=catalog?.entities??[];
 const entity=query.entity??(entities.length===1?entities[0].entity_id:entities.find(e=>e.entity_id==='992580')?.entity_id??entities[0]?.entity_id??'');
 const period=query.period??new Date().toISOString().slice(0,7);
 const account=trialBalance?undefined:query.account;
 const offset=trialBalance?0:Number(query.offset??'0');
 if(badQuery||!entities.some(e=>e.entity_id===entity)||!/^\d{4}-(0[1-9]|1[0-2])$/.test(period)||period.startsWith('0000')||
   !Number.isSafeInteger(offset)||offset<0||offset>1000000||
   (account!==undefined&&(account.length>136||(!account.startsWith('account:')&&account!=='missing:')))){
  return {entities,entity,period,account,offset:0,report:null,error:catalog?'Select an authorized entity and valid report filters.':'Entity catalog unavailable.'};
 }
 const q=new URLSearchParams({entity,period,offset:String(offset),limit:String(trialBalance?1:PAGE_SIZE)});
 if(account)q.set('account',account);
 const report=await readAccounting<LedgerReport>(`/api/v1/accounting/ledger-report?${q.toString()}`);
 return {entities,entity,period,account,offset,report,error:report?null:'Live ledger reporting unavailable. No demo balances are shown.'};
}
