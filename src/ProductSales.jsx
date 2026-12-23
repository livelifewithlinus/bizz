import React, { useEffect, useMemo, useState } from "react";
import { Plus, Package, ShoppingCart, TrendingUp, Wifi, WifiOff, Trash2, Save } from "lucide-react";
import "./product-sales.css";

const DB_NAME = "biztrack-sales-v1";
const STORE = "records";
const money = n => new Intl.NumberFormat("en-KE",{style:"currency",currency:"KES",maximumFractionDigits:2}).format(Number(n)||0);
function openDB(){
  return new Promise((resolve,reject)=>{
    if(!("indexedDB" in window)){reject(new Error("This browser does not support offline storage."));return;}
    const req=indexedDB.open(DB_NAME,1);
    req.onupgradeneeded=()=>{const db=req.result;if(!db.objectStoreNames.contains(STORE))db.createObjectStore(STORE,{keyPath:"id"});};
    req.onsuccess=()=>resolve(req.result);req.onerror=()=>reject(req.error);
  });
}
async function readAll(){const db=await openDB();return new Promise((resolve,reject)=>{const tx=db.transaction(STORE,"readonly"),r=tx.objectStore(STORE).getAll();r.onsuccess=()=>resolve(r.result||[]);r.onerror=()=>reject(r.error);});}
async function write(row){const db=await openDB();return new Promise((resolve,reject)=>{const tx=db.transaction(STORE,"readwrite");tx.objectStore(STORE).put(row);tx.oncomplete=()=>resolve(row);tx.onerror=()=>reject(tx.error);});}

export default function ProductSales(){
  const [products,setProducts]=useState([]),[sales,setSales]=useState([]),[online,setOnline]=useState(navigator.onLine);
  const [name,setName]=useState(""),[price,setPrice]=useState(""),[cost,setCost]=useState(""),[stock,setStock]=useState("");
  const [date,setDate]=useState(new Date().toISOString().slice(0,10)),[quantities,setQuantities]=useState({});
  const [message,setMessage]=useState(""),[busy,setBusy]=useState(true);
  useEffect(()=>{let alive=true;readAll().then(rows=>{if(!alive)return;setProducts(rows.filter(x=>x.kind==="product"));setSales(rows.filter(x=>x.kind==="sale").sort((a,b)=>b.createdAt.localeCompare(a.createdAt)));}).catch(e=>setMessage(e.message)).finally(()=>alive&&setBusy(false));const up=()=>setOnline(true),down=()=>setOnline(false);addEventListener("online",up);addEventListener("offline",down);return()=>{alive=false;removeEventListener("online",up);removeEventListener("offline",down)};},[]);
  const revenue=sales.reduce((n,s)=>n+s.total,0),gross=sales.reduce((n,s)=>n+s.profit,0);
  async function addProduct(e){e.preventDefault();if(!name.trim()||Number(price)<=0||Number(cost)<0||Number(stock)<0)return;const p={id:crypto.randomUUID(),kind:"product",name:name.trim(),price:Number(price),cost:Number(cost),stock:Number(stock),createdAt:new Date().toISOString()};await write(p);setProducts(v=>[...v,p]);setName("");setPrice("");setCost("");setStock("");setMessage("Product saved on this device.");}
  async function recordSale(e){e.preventDefault();const lines=products.map(p=>({productId:p.id,name:p.name,qty:Math.floor(Number(quantities[p.id])||0),price:p.price,cost:p.cost})).filter(x=>x.qty>0);if(!lines.length){setMessage("Enter a quantity for at least one product.");return;}for(const l of lines){const p=products.find(x=>x.id===l.productId);if(p.stock<l.qty){setMessage("Not enough recorded stock for "+p.name+". Update stock before recording this sale.");return;}}
    const total=lines.reduce((n,l)=>n+l.qty*l.price,0),profit=lines.reduce((n,l)=>n+l.qty*(l.price-l.cost),0);
    const sale={id:crypto.randomUUID(),kind:"sale",date,lines,total,profit,createdAt:new Date().toISOString(),syncStatus:"local"};
    await write(sale);for(const l of lines){const p=products.find(x=>x.id===l.productId),updated={...p,stock:p.stock-l.qty};await write(updated);setProducts(v=>v.map(x=>x.id===p.id?updated:x));}
    setSales(v=>[sale,...v]);setQuantities({});setMessage("Sale saved securely on this device. Cloud sync will be connected in the next integration step.");
  }
  async function removeProduct(p){if(!confirm("Remove "+p.name+" from the product list? Past sales remain recorded."))return;const db=await openDB();await new Promise((resolve,reject)=>{const tx=db.transaction(STORE,"readwrite");tx.objectStore(STORE).delete(p.id);tx.oncomplete=resolve;tx.onerror=()=>reject(tx.error)});setProducts(v=>v.filter(x=>x.id!==p.id));}
  return <div className="ps-wrap">
    <div className="ps-heading"><div><div className="ps-eyebrow">PRODUCTS & SALES</div><h1>Sales centre</h1><p>Add your products once. Record sales whenever they happen.</p></div><span className={online?"ps-status":"ps-status offline"}>{online?<Wifi size={14}/>:<WifiOff size={14}/>} {online?"Online":"Offline — saved on device"}</span></div>
    <div className="ps-stats"><div><span>Recorded revenue</span><strong>{money(revenue)}</strong></div><div><span>Gross profit</span><strong>{money(gross)}</strong></div><div><span>Sales submissions</span><strong>{sales.length}</strong></div></div>
    {message&&<div className="ps-message" role="status">{message}</div>}
    <div className="ps-grid"><section className="ps-card"><div className="ps-card-title"><Package size={18}/><div><h2>Product catalogue</h2><p>Set selling price, cost and opening stock.</p></div></div>
      <form className="ps-product-form" onSubmit={addProduct}><label>Product name<input required value={name} onChange={e=>setName(e.target.value)} placeholder="e.g. Ice cream"/></label><div className="ps-fields"><label>Selling price (KES)<input required type="number" min="0.01" step="0.01" value={price} onChange={e=>setPrice(e.target.value)} placeholder="50"/></label><label>Cost per unit (KES)<input required type="number" min="0" step="0.01" value={cost} onChange={e=>setCost(e.target.value)} placeholder="25"/></label></div><label>Opening quantity<input required type="number" min="0" step="1" value={stock} onChange={e=>setStock(e.target.value)} placeholder="100"/></label><button className="primary"><Plus size={16}/> Add product</button></form>
      <div className="ps-product-list">{products.length===0?<p className="ps-empty">No products yet. Add your first product above.</p>:products.map(p=><div className="ps-product" key={p.id}><div><b>{p.name}</b><small>{money(p.price)} selling · {money(p.cost)} cost</small></div><strong>{p.stock} left</strong><button title="Remove product" onClick={()=>removeProduct(p)}><Trash2 size={15}/></button></div>)}</div>
    </section>
    <section className="ps-card"><div className="ps-card-title"><ShoppingCart size={18}/><div><h2>Record a sale</h2><p>Submit as often as needed, even without internet.</p></div></div>
      <form className="ps-sale-form" onSubmit={recordSale}><label>Sales date<input type="date" required value={date} onChange={e=>setDate(e.target.value)}/></label>
      {products.length===0?<p className="ps-empty">Add products before recording sales.</p>:products.map(p=><div className="ps-sale-line" key={p.id}><div><b>{p.name}</b><small>{money(p.price)} each · {p.stock} in stock</small></div><input aria-label={"Quantity sold for "+p.name} type="number" min="0" step="1" value={quantities[p.id]||""} onChange={e=>setQuantities(v=>({...v,[p.id]:e.target.value}))} placeholder="0"/></div>)}
      <button className="primary" disabled={!products.length}><Save size={16}/> Save this sale</button></form>
    </section></div>
    <section className="ps-card ps-history"><div className="ps-card-title"><TrendingUp size={18}/><div><h2>Recent sales</h2><p>Each submission is kept separately.</p></div></div>{sales.length===0?<p className="ps-empty">No sales recorded yet.</p>:sales.slice(0,20).map(s=><div className="ps-history-row" key={s.id}><div><b>{new Date(s.date+"T12:00:00").toLocaleDateString("en-KE",{day:"numeric",month:"short",year:"numeric"})}</b><small>{s.lines.map(l=>l.qty+" × "+l.name).join(" · ")}</small></div><div><strong>{money(s.total)}</strong><small>Gross profit {money(s.profit)}</small></div><span className="ps-local">{s.syncStatus==="synced"?"Synced":"On device"}</span></div>)}</section>
    <p className="ps-disclaimer">Development preview: product and sale records currently persist in this browser using IndexedDB. Cloud sync, authenticated workspace isolation and production inventory integration are not yet connected. Keep this as a test environment, not your official financial record.</p>
  </div>;
}
