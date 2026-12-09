export type DashboardValues={revenue:string;expenses:string;other_income:string;net_income:string};
export type DashboardMonth=DashboardValues&{month:string;has_activity:boolean};
export type DashboardSummary={entity:string;entity_name:string|null;basis:'combined'|'adjusted';start:string;end:string;latest_activity_month:string|null;blocked:boolean;complete:boolean;has_history:boolean;warnings:string[];metrics:(DashboardValues&{cash:string})|null;months:DashboardMonth[]};
export type Batch={kind:'journal'|'import';batch_id:number;entity:string;creator:string;created:string;period:string;status:string;description:string|null;editable:boolean};
export type SearchResult={total:number;batches:Batch[]};
export type Reconciliation={integrity_errors:number;related_rows:number;exception_count:number;approved_matches?:number;pending_matches?:number;unmatched_lines?:number;pairs:{status:string}[]};
export type EliminationSummary={locked:boolean;pending:number;total:number};
export const statementHref=(entity:string,end:string,basis:string,kind='income',mode='ytd')=>'/financial-manager/financial-statements?'+new URLSearchParams({entity,end,kind,mode,...(entity==='509000'?{basis}:{})});
export const lookupHref=(entity:string,end:string,status?:string,creator?:string)=>'/journal-entries/lookup?'+new URLSearchParams({period:end,...(entity==='509000'?{}:{entity}),...(status?{status}:{}),...(creator?{creator}:{})});
