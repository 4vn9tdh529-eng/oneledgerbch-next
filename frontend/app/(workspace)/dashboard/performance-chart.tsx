import Link from 'next/link';
import {cents,money} from '../../../lib/ledger-report';
import {statementHref,type DashboardMonth} from './dashboard-types';
const series=[{key:'revenue',label:'Revenue',color:'#285d8e'},{key:'expenses',label:'Expenses',color:'#8399ad'},{key:'net_income',label:'Net income',color:'#16805e'}] as const;
export default function PerformanceChart({months,entity,basis}:{months:DashboardMonth[];entity:string;basis:string}){
 const zero=BigInt(0);
 const values=months.flatMap(m=>series.map(s=>cents(m[s.key])));
 const lo=values.reduce((a,b)=>a<b?a:b,zero),hi=values.reduce((a,b)=>a>b?a:b,zero);
 const range=hi-lo||BigInt(1);
 const x0=64,x1=760,y0=16,y1=200,step=(x1-x0)/Math.max(1,months.length),w=Math.min(17,step/4);
 const y=(v:bigint)=>y0+Number((hi-v)*BigInt(1000000)/range)/1000000*(y1-y0);
 const baseline=y(zero);
 const fmt=(n:bigint)=>money((n<BigInt(0)?'-':'')+(n<BigInt(0)?-n:n)/BigInt(100)+'.'+String((n<BigInt(0)?-n:n)%BigInt(100)).padStart(2,'0'));
 return <section className="panel dashboard-chart"><div className="table-header"><div><h2>Financial performance</h2><p>Monthly posted movements · calendar year to date · USD</p></div>{months.length>0&&<Link className="btn" href={statementHref(entity,months[months.length-1].month,basis)}>Income Statement</Link>}</div>
 <div className="dashboard-legend">{series.map(s=><span key={s.key}><i style={{background:s.color}}/>{s.label}</span>)}</div>
 <div className="table-scroll dashboard-plot" tabIndex={0} role="region" aria-label="Monthly financial performance chart">
 <svg viewBox="0 0 780 232" role="img" aria-label="Revenue, expenses and net income by month, with a zero baseline. Exact amounts in the following table.">
 <line x1={x0} y1={baseline} x2={x1} y2={baseline} stroke="#8294a5" strokeWidth="1"/>
 <text x={x0-6} y={Math.max(12,baseline-3)} textAnchor="end" fontSize="10" fill="#536b80">0</text>
 {months.map((m,i)=><g key={m.month}>{series.map((s,j)=>{const v=cents(m[s.key]),yy=y(v);return <rect key={s.key} x={x0+i*step+(step-3*w)/2+j*w} y={Math.min(yy,baseline)} width={Math.max(1,w-2)} height={Math.abs(yy-baseline)} fill={s.color}><title>{m.month} · {s.label}: {money(m[s.key])}</title></rect>;})}<text x={x0+(i+.5)*step} y={218} textAnchor="middle" fontSize="10" fill="#536b80">{m.month.slice(5)}</text></g>)}
 </svg></div>
 <p className="muted">Displayed scale: {fmt(lo)} to {fmt(hi)}. Other income is separate from revenue and expenses. No-activity months show zero posted movement, not proof of complete records.</p>
 <details className="dashboard-exact"><summary>View exact monthly amounts</summary><div className="table-scroll" tabIndex={0} role="region" aria-label="Monthly financial performance amounts"><table className="ledger-table"><thead><tr><th>Month</th><th>Posted activity</th>{series.map(s=><th className="numeric" key={s.key}>{s.label}</th>)}<th className="numeric">Other income</th></tr></thead><tbody>{months.map(m=><tr key={m.month}><td><Link className="amount-link" href={statementHref(entity,m.month,basis,'income','monthly')}>{m.month}</Link></td><td>{m.has_activity?'Recorded':'None recorded'}</td>{series.map(s=><td key={s.key} className="numeric">{money(m[s.key])}</td>)}<td className="numeric">{money(m.other_income)}</td></tr>)}</tbody></table></div></details></section>;
}
