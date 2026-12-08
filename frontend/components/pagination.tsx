'use client';
export default function Pagination({total,page,size,onPage,onSize,disabled=false}:{total:number;page:number;size:number;onPage:(n:number)=>void;onSize:(n:number)=>void;disabled?:boolean}){
 const previous=page>0&&!disabled,next=(page+1)*size<total&&!disabled;
 return <div className="journal-actions"><label>Showing <select aria-label="Entries per page" value={size} disabled={disabled} onChange={e=>onSize(Number(e.target.value))}>{Array.from({length:10},(_,i)=>(i+1)*10).map(n=><option key={n} value={n}>{n}</option>)}</select> entries per page</label><span className="grow"/><button type="button" className={previous?'btn':'btn page-unavailable'} disabled={!previous} onClick={()=>onPage(page-1)}>Previous</button><button type="button" className={next?'btn':'btn page-unavailable'} disabled={!next} onClick={()=>onPage(page+1)}>Next</button><style jsx>{`.page-unavailable{border-color:transparent;box-shadow:none;opacity:.45;background:transparent;cursor:default}`}</style></div>;
}
