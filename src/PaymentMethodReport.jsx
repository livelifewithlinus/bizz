import React,{useEffect,useState} from "react";
import {ArrowDownToLine, Smartphone, Wallet} from "lucide-react";
import {biztrackDb,supabaseConfigured} from "./lib/supabase.js";

const money=(n,currency)=>new Intl.NumberFormat("en-KE",{style:"currency",currency:currency||"KES",maximumFractionDigits:0}).format(Number(n)||0);

export default function PaymentMethodReport({businessId,currency="KES"}){
 const [from,setFrom]=useState(new Date(Date.now()-6*86400000).toLocaleDateString("en-CA"));
 const [to,setTo]=useState(new Date().toLocaleDateString("en-CA"));
 const [report,setReport]=useState(null),[loading,setLoading]=useState(false),[error,setError]=useState("");
 useEffect(()=>{
  if(!supabaseConfigured||!businessId||!from||!to)return;
  let alive=true;
  setLoading(true);setError("");
  biztrackDb().rpc("product_sales_payment_analytics",{p_business:businessId,p_from:from,p_to:to})
   .then(({data,error:requestError})=>{if(requestError)throw requestError;if(alive)setReport(data)})
   .catch(e=>{if(alive)setError(e.message||"Payment report could not be loaded.")})
   .finally(()=>{if(alive)setLoading(false)});
  return()=>{alive=false};
 },[businessId,from,to]);
 return <section className="payment-report-panel">
  <div className="payment-report-heading"><div><div className="eyebrow">SALES COLLECTIONS</div><h3>Payment methods</h3><p>Recorded cash and M-Pesa collections from completed product sales.</p></div><ArrowDownToLine size={18}/></div>
  <div className="payment-report-dates"><label>From<input type="date" value={from} onChange={e=>setFrom(e.target.value)}/></label><label>To<input type="date" value={to} onChange={e=>setTo(e.target.value)}/></label></div>
  {loading?<p className="payment-report-note">Loading collections…</p>:error?<p className="payment-report-error">{error}</p>:report?<div className="payment-report-grid">
   <article><span><Smartphone size={15}/> M-Pesa</span><strong>{money(report.mpesa_revenue,currency)}</strong><small>{report.mpesa_transactions||0} transactions</small></article>
   <article><span><Wallet size={15}/> Cash</span><strong>{money(report.cash_revenue,currency)}</strong><small>{report.cash_transactions||0} transactions</small></article>
   <article><span>Unclassified</span><strong>{money(report.unclassified_revenue,currency)}</strong><small>{report.unclassified_transactions||0} older transactions</small></article>
  </div>:<p className="payment-report-note">No payment report is available yet.</p>}
  <p className="payment-report-footnote">M-Pesa here means the salesperson recorded M-Pesa as the payment method; it is not an automatic Safaricom payment verification.</p>
 </section>;
}
