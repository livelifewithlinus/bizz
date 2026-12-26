import React,{useCallback,useEffect,useMemo,useState} from "react";
import {AlertTriangle,CheckCircle2,ClipboardCheck,RefreshCw,Search,ShieldCheck,Wallet} from "lucide-react";
import {biztrackDb,supabaseConfigured} from "./lib/supabase.js";
import "./daily-sales-batches.css";

const today=()=>new Date().toLocaleDateString("en-CA");
const money=(value,currency)=>new Intl.NumberFormat("en-KE",{style:"currency",currency:currency||"KES",maximumFractionDigits:2}).format(Number(value)||0);
const amount=value=>value===null||value===undefined?"":String(value);

export default function DailySalesBatches({businessId,currency="KES"}){
 const [date,setDate]=useState(today),[batch,setBatch]=useState(null),[loading,setLoading]=useState(true);
 const [saving,setSaving]=useState(false),[actualCash,setActualCash]=useState(""),[verifiedMpesa,setVerifiedMpesa]=useState(""),[reconciliationSaved,setReconciliationSaved]=useState(false);
 const [notes,setNotes]=useState(""),[error,setError]=useState(""),[notice,setNotice]=useState(""),[query,setQuery]=useState("");
 const [online,setOnline]=useState(()=>typeof navigator==="undefined"||navigator.onLine);
 useEffect(()=>{const up=()=>setOnline(true),down=()=>setOnline(false);window.addEventListener("online",up);window.addEventListener("offline",down);return()=>{window.removeEventListener("online",up);window.removeEventListener("offline",down)}},[]);
 const load=useCallback(async()=>{
  if(!businessId||!supabaseConfigured){setBatch(null);setLoading(false);return}
  setLoading(true);setError("");
  try{
   const {data,error:rpcError}=await biztrackDb().rpc("get_daily_sales_batch",{p_business:businessId,p_date:date});
   if(rpcError)throw rpcError;
   setBatch(data||null);
   setReconciliationSaved(data?.actual_cash!==null&&data?.actual_cash!==undefined&&data?.verified_mpesa!==null&&data?.verified_mpesa!==undefined);
   setActualCash(amount(data?.actual_cash));
   setVerifiedMpesa(amount(data?.verified_mpesa));
   setNotes(data?.reconciliation_notes||"");
  }catch(e){setError(e.message||"Daily batch could not be loaded. Apply the BizTrack daily-batch migration first.")}
  finally{setLoading(false)}
 },[businessId,date]);
 useEffect(()=>{load()},[load]);
 const transactions=useMemo(()=>{const rows=batch?.transactions||[];const q=query.trim().toLowerCase();return q?rows.filter(row=>[row.sale_reference,row.salesperson,row.payment_method,...(row.lines||[]).map(line=>line.product)].join(" ").toLowerCase().includes(q)):rows},[batch,query]);
 const cashDifference=actualCash===""?null:Number(actualCash)-Number(batch?.cash_sales||0);
 const mpesaDifference=verifiedMpesa===""?null:Number(verifiedMpesa)-Number(batch?.mpesa_sales||0);
 const hasDifference=cashDifference!==null&&mpesaDifference!==null&&(cashDifference!==0||mpesaDifference!==0);
 async function saveReconciliation(){
  if(!online){setError("Connect to the internet to save Owner reconciliation.");return}
  setSaving(true);setError("");setNotice("");
  try{
   const {error:rpcError}=await biztrackDb().rpc("save_daily_sales_reconciliation",{p_business:businessId,p_date:date,p_actual_cash:Number(actualCash),p_verified_mpesa:Number(verifiedMpesa),p_notes:notes.trim()||null});
   if(rpcError)throw rpcError;
   await load();setReconciliationSaved(true);setNotice("Reconciliation saved. The batch is ready for Owner review.");
  }catch(e){setError(e.message||"Reconciliation could not be saved.")}
  finally{setSaving(false)}
 }
 async function approve(){
  if(!online){setError("Connect to the internet before approving this batch.");return}
  if(!window.confirm("Approve the complete business-day sales batch? This records your reconciliation and locks the batch for normal editing."))return;
  setSaving(true);setError("");setNotice("");
  try{
   const {error:rpcError}=await biztrackDb().rpc("approve_daily_sales_batch",{p_business:businessId,p_date:date});
   if(rpcError)throw rpcError;
   await load();setNotice("Daily sales batch approved. The approval is recorded in the audit history.");
  }catch(e){setError(e.message||"Batch approval failed.")}
  finally{setSaving(false)}
 }
 async function reject(){
  if(!online){setError("Connect to the internet before rejecting this batch.");return}
  const reason=window.prompt("Enter the reason for rejecting this daily sales batch:");
  if(reason===null)return;
  if(!reason.trim()){setError("A rejection reason is required.");return}
  setSaving(true);setError("");setNotice("");
  try{
   const {error:rpcError}=await biztrackDb().rpc("reject_daily_sales_batch",{p_business:businessId,p_date:date,p_reason:reason.trim()});
   if(rpcError)throw rpcError;
   await load();setNotice("Batch rejected. The original transactions remain unchanged.");
  }catch(e){setError(e.message||"Batch could not be rejected.")}
  finally{setSaving(false)}
 }
 const status=batch?.status||"pending_review";
 const statusLabel=({pending_review:"Pending review",approved:"Approved",rejected:"Rejected",needs_reapproval:"Needs re-approval"})[status]||status;
 return <section className="daily-batches">
  <header className="db-heading"><div><div className="db-eyebrow">OWNER CONTROL · SALES RECONCILIATION</div><h1>Daily sales approval</h1><p>Review one combined batch for this business, including every salesperson's transactions.</p></div><button className="db-refresh" type="button" onClick={load} disabled={loading||saving}><RefreshCw size={15}/> Refresh</button></header>
  <div className="db-toolbar"><label>Business date<input type="date" value={date} onChange={e=>setDate(e.target.value)}/></label><span className={"db-status "+status}><i/> {statusLabel}</span></div>
  {error&&<div className="db-alert error"><AlertTriangle size={17}/>{error}</div>}
  {notice&&<div className="db-alert success"><CheckCircle2 size={17}/>{notice}</div>}
  {loading?<div className="db-panel db-loading">Loading daily sales batch…</div>:!batch?<div className="db-panel db-loading">No batch information is available.</div>:<>
   <div className="db-metrics">
    <article><span>Total recorded sales</span><strong>{money(batch.total_sales,currency)}</strong><small>{batch.sales_count||0} transactions</small></article>
    <article><span>Cash recorded</span><strong>{money(batch.cash_sales,currency)}</strong><small>{batch.cash_transactions||0} transactions</small></article>
    <article><span>M-Pesa recorded</span><strong>{money(batch.mpesa_sales,currency)}</strong><small>{batch.mpesa_transactions||0} transactions</small></article>
    <article><span>Unclassified</span><strong>{money(batch.unclassified_sales,currency)}</strong><small>{batch.unclassified_transactions||0} transactions</small></article>
   </div>
   <section className="db-panel">
    <div className="db-section-title"><div><Wallet size={18}/><div><h2>Cash & M-Pesa reconciliation</h2><p>Enter the actual amounts checked by the Owner.</p></div></div></div>
    <div className="db-reconcile-grid">
     <label>Actual cash physically counted ({currency})<input type="number" min="0" step="0.01" value={actualCash} onChange={e=>{setActualCash(e.target.value);setReconciliationSaved(false)}} placeholder="Enter counted cash" disabled={status==="approved"}/><small>Recorded: {money(batch.cash_sales,currency)}</small><b className={cashDifference===0?"balanced":cashDifference<0?"negative":"positive"}>{cashDifference===null?"Not entered":cashDifference===0?"Balanced":cashDifference<0?"Short by ":"Surplus "}{cashDifference===null||cashDifference===0?"":money(Math.abs(cashDifference),currency)}</b></label>
     <label>Actual M-Pesa verified ({currency})<input type="number" min="0" step="0.01" value={verifiedMpesa} onChange={e=>{setVerifiedMpesa(e.target.value);setReconciliationSaved(false)}} placeholder="Enter statement total" disabled={status==="approved"}/><small>Recorded: {money(batch.mpesa_sales,currency)}</small><b className={mpesaDifference===0?"balanced":mpesaDifference<0?"negative":"positive"}>{mpesaDifference===null?"Not entered":mpesaDifference===0?"Balanced":mpesaDifference<0?"Short by ":"Surplus "}{mpesaDifference===null||mpesaDifference===0?"":money(Math.abs(mpesaDifference),currency)}</b></label>
    </div>
    <label className="db-notes">Owner's reconciliation notes<textarea rows="3" value={notes} onChange={e=>{setNotes(e.target.value);setReconciliationSaved(false)}} placeholder="Explain any difference, missing receipt or unusual transaction…" disabled={status==="approved"}/></label>
    {hasDifference&&<div className="db-discrepancy"><AlertTriangle size={16}/> A discrepancy exists. Add an explanation before approval.</div>}
    {batch.rejection_reason&&<div className="db-discrepancy">Previous rejection: {batch.rejection_reason}</div>}
    {status!=="approved"&&<div className="db-actions"><button type="button" className="db-secondary" onClick={saveReconciliation} disabled={saving||!online}>{saving?"Saving…":"Save reconciliation"}</button><button type="button" className="db-danger" onClick={reject} disabled={saving||!online}>Reject batch</button><button type="button" className="db-approve" onClick={approve} disabled={saving||!online||!batch.sales_count||Number(batch.unclassified_sales)>0||!reconciliationSaved||actualCash===""||verifiedMpesa===""||(hasDifference&&!notes.trim())}>{saving?"Processing…":"Approve daily batch"}</button></div>}
    {status==="approved"&&<div className="db-approved"><ShieldCheck size={18}/><div><b>Approved by Owner</b><span>{batch.approved_at?new Date(batch.approved_at).toLocaleString("en-KE"):"Approval recorded"}</span></div></div>}
    {batch.approved_by&&status!=="approved"&&<p className="db-muted">This batch was previously approved and now requires renewed review because its transaction set changed.</p>}
   </section>
   <section className="db-panel">
    <div className="db-transactions-head"><div><div className="db-section-title"><div><ClipboardCheck size={18}/><div><h2>Individual transactions</h2><p>Inspect every sale included in this business-day batch.</p></div></div></div></div><div className="db-search"><Search size={15}/><input value={query} onChange={e=>setQuery(e.target.value)} placeholder="Search reference, product or salesperson"/></div></div>
    <div className="db-table-wrap"><table className="db-table"><thead><tr><th>Sale</th><th>Salesperson</th><th>Items</th><th>Payment</th><th>Amount</th><th>Time</th></tr></thead><tbody>{transactions.map(row=><tr key={row.sale_id}><td><b>{row.sale_reference}</b></td><td>{row.salesperson||"Team member"}</td><td>{(row.lines||[]).map((line,index)=><span className="db-line" key={index}>{line.product} × {line.quantity}</span>)}</td><td><span className={"db-payment "+(row.payment_method||"unknown")}>{row.payment_method==="mpesa"?"M-Pesa":row.payment_method==="cash"?"Cash":"Unclassified"}</span></td><td><b>{money(row.amount,currency)}</b></td><td>{row.occurred_at?new Date(row.occurred_at).toLocaleTimeString("en-KE",{hour:"2-digit",minute:"2-digit"}):"—"}</td></tr>)}</tbody></table>{transactions.length===0&&<div className="db-empty">No transactions found for this date or search.</div>}</div>
   </section>
   <p className="db-footnote">Sales are recorded independently of approval. Reconciliation never changes or deletes original transactions. Cash and M-Pesa totals are declarations until the Owner verifies them.</p>
  </>}
 </section>;
}
