import React,{useEffect,useState} from "react";
import {Smartphone,Wallet,RefreshCw} from "lucide-react";
import {biztrackDb,supabaseConfigured} from "./lib/supabase.js";

const money=(n,currency)=>new Intl.NumberFormat("en-KE",{style:"currency",currency:currency||"KES",minimumFractionDigits:2,maximumFractionDigits:2}).format(Number(n)||0);

export default function PaymentMethodReport({businessId,currency="KES"}){
 const [from,setFrom]=useState(new Date(Date.now()-6*86400000).toLocaleDateString("en-CA"));
 const [to,setTo]=useState(new Date().toLocaleDateString("en-CA"));
 const [report,setReport]=useState(null),[loading,setLoading]=useState(false),[error,setError]=useState("");
 const [selected,setSelected]=useState("mpesa"),[ledger,setLedger]=useState([]),[ledgerLoading,setLedgerLoading]=useState(false),[ledgerError,setLedgerError]=useState("");
 useEffect(()=>{
  if(!supabaseConfigured||!businessId||!from||!to)return;
  let alive=true;setLoading(true);setError("");setReport(null);
  biztrackDb().rpc("product_sales_payment_analytics",{p_business:businessId,p_from:from,p_to:to})
   .then(({data,error:requestError})=>{if(requestError)throw requestError;if(alive)setReport(data)})
   .catch(e=>{if(alive)setError(e.message||"Payment report could not be loaded.")})
   .finally(()=>{if(alive)setLoading(false)});
  return()=>{alive=false};
 },[businessId,from,to]);
 useEffect(()=>{
  if(!supabaseConfigured||!businessId||!selected||!from||!to)return;
  let alive=true;setLedgerLoading(true);setLedgerError("");setLedger([]);
  biztrackDb().rpc("list_product_sales_by_payment",{p_business:businessId,p_payment_method:selected,p_from:from,p_to:to,p_limit:500})
   .then(({data,error:requestError})=>{if(requestError)throw requestError;if(alive)setLedger(data||[])})
   .catch(e=>{if(alive)setLedgerError(e.message||"Payment transactions could not be loaded.")})
   .finally(()=>{if(alive)setLedgerLoading(false)});
  return()=>{alive=false};
 },[businessId,selected,from,to]);
 const mpesa=selected==="mpesa";
 const selectedTotal=ledger.reduce((sum,row)=>sum+Number(row.amount||0),0);
 return <section className="payment-report-panel">
  <div className="payment-report-heading"><div><div className="eyebrow">MANUAL PAYMENT RECONCILIATION</div><h3>Payment accountability</h3><p>See what salespeople recorded as Cash or M-Pesa, then compare it with the actual account or cash collected.</p></div><RefreshCw size={18}/></div>
  <div className="payment-report-dates"><label>From<input type="date" value={from} onChange={e=>setFrom(e.target.value)}/></label><label>To<input type="date" value={to} onChange={e=>setTo(e.target.value)}/></label></div>
  {loading?<p className="payment-report-note">Loading recorded payments…</p>:error?<p className="payment-report-error">{error}</p>:report?<div className="payment-report-grid">
   <button type="button" className={mpesa?"payment-method-card selected":"payment-method-card"} onClick={()=>setSelected("mpesa")} aria-pressed={mpesa}>
    <span><Smartphone size={15}/> M-Pesa</span><strong>{money(report.mpesa_revenue,currency)}</strong><small>{report.mpesa_transactions||0} recorded sales · Tap to inspect</small>
   </button>
   <button type="button" className={!mpesa?"payment-method-card selected":"payment-method-card"} onClick={()=>setSelected("cash")} aria-pressed={!mpesa}>
    <span><Wallet size={15}/> Cash</span><strong>{money(report.cash_revenue,currency)}</strong><small>{report.cash_transactions||0} recorded sales · Tap to inspect</small>
   </button>
  </div>:null}
  <div className="payment-ledger">
   <div className="payment-ledger-heading"><div><b>{mpesa?"M-Pesa":"Cash"} transaction details</b><small>Individual sales recorded for the selected period</small></div><strong>{money(report?(mpesa?report.mpesa_revenue:report.cash_revenue):selectedTotal,currency)}</strong></div>
   {ledgerLoading?<p className="payment-report-note">Loading transactions…</p>:ledgerError?<p className="payment-report-error">{ledgerError}</p>:ledger.length?<div className="payment-ledger-list">{ledger.map(row=><article key={row.sale_id}>
    <div><b>{new Date(row.occurred_at).toLocaleString("en-KE",{dateStyle:"medium",timeStyle:"short"})}</b><small>Sale ref: {row.sale_id.slice(0,8).toUpperCase()}</small>
     {(row.items||[]).map((item,index)=><small key={index}>{item.product} × {Number(item.quantity)}</small>)}
    </div><strong>{money(row.amount,row.currency_code||currency)}</strong>
   </article>)}</div>:<p className="payment-report-note">No {mpesa?"M-Pesa":"cash"} sales were recorded in this date range.</p>}
   <p className="payment-report-footnote">These are manual records of the payment method selected by the salesperson. BizTrack does not connect to M-Pesa, verify transactions, move money or automate payments. Compare this recorded total and its individual sales against the actual M-Pesa account or physical cash.</p>
  </div>
 </section>;
}
