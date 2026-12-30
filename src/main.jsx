import React, { useEffect, useMemo, useRef, useState } from "react";
import { createRoot } from "react-dom/client";
import { Activity, ArrowDownLeft, ArrowUpRight, BarChart3, Bell, BriefcaseBusiness, CalendarDays, Check, ChevronDown, CircleHelp, Download, FilePlus2, Filter, LayoutDashboard, LogOut, Menu, MoreHorizontal, Plus, Search, Settings, ShieldCheck, ShoppingBag, ShoppingCart, Sparkles, TrendingUp, Users, Wallet, Wifi, WifiOff, X } from "lucide-react";
import "./styles.css";
import PointOfSale from "./PointOfSale.jsx";
import ProductSales from "./ProductSales.jsx";
import PaymentMethodReport from "./PaymentMethodReport.jsx";
import FormWorkspace from "./FormWorkspace.jsx";
import RoleManagement from "./RoleManagement.jsx";
import WorkspaceSettings from "./WorkspaceSettings.jsx";
import DeveloperStudio from "./DeveloperStudio.jsx";
import { supabase, supabaseConfigured, biztrackDb, createWorkspace, getMyWorkspaces, getMyWorkspaceAccess, signIn, sendStaffLoginLink, getMyPlatformRole, getSystemSettings } from "./lib/supabase.js";
import { applySystemTheme, normalizeSystemSettings } from "./lib/systemSettings.js";
import { defaultScreen, employeeScreens, hasPermission, normalizeAccess, roleLabel, screenLabel } from "./lib/access.js";
import { queueEntry, getQueuedEntries, syncQueuedEntries, retryQueuedEntry } from "./lib/offlineQueue.js";
import { createEmployeeInvitation, acceptEmployeeInvitation, getWorkspaceTeam, setEmployeeStatus, setEmployeePermission } from "./lib/supabase.js";

const starter = [
  {id:"1",type:"sale",title:"Walk-in sale",category:"Sales",amount:12500,note:"Daily counter sales",date:new Date().toISOString(),createdBy:"You"},
  {id:"2",type:"expense",title:"Stock purchase",category:"Operations",amount:4200,note:"Restocking supplies",date:new Date(Date.now()-86400000).toISOString(),createdBy:"You"},
  {id:"3",type:"sale",title:"Customer order",category:"Sales",amount:6800,note:"Order #104",date:new Date(Date.now()-2*86400000).toISOString(),createdBy:"You"}
];
const money = n => new Intl.NumberFormat("en-KE",{style:"currency",currency:"KES",maximumFractionDigits:0}).format(Number(n)||0);
const dateLabel = d => new Date(d).toLocaleDateString("en-KE",{day:"numeric",month:"short",year:"numeric"});
function App(){
  const [entries,setEntries] = useState(()=>{if(supabaseConfigured)return [];try{return JSON.parse(localStorage.getItem("biztrack.entries"))||starter}catch{return starter}});
  const [posRoute,setPosRoute] = useState(()=>window.location.pathname.replace(/\/+$/,"")==="/pos");
  const [tab,setTab] = useState(()=>{const path=window.location.pathname.replace(/\/+$/,"");return path==="/staff"?"Staff":path==="/inventory"?"Inventory":"Overview"});
  const landedRef = useRef(false);
  const [modal,setModal] = useState(false);
  const [online,setOnline] = useState(navigator.onLine);
  const [query,setQuery] = useState("");
  const [filter,setFilter] = useState("all");
  const [currency,setCurrency] = useState(localStorage.getItem("biztrack.currency")||"KES");
  const [business,setBusiness] = useState(localStorage.getItem("biztrack.business")||"My Business");
  const [inventory,setInventory] = useState(localStorage.getItem("biztrack.inventory")==="true");
  const [authReady,setAuthReady] = useState(!supabaseConfigured);
  const [user,setUser] = useState(null);
  const [signingOut,setSigningOut] = useState(false);
  const [authMode,setAuthMode] = useState("owner");
  const [systemSettings,setSystemSettings] = useState(()=>normalizeSystemSettings(null));
  const [platformRole,setPlatformRole] = useState(null);
  const [platformRoleReady,setPlatformRoleReady] = useState(!supabaseConfigured);
  const [staffLinkSent,setStaffLinkSent] = useState(false);
  const [authEmail,setAuthEmail] = useState("");
  const [authPassword,setAuthPassword] = useState("");
  const [authName,setAuthName] = useState("");
  const [authError,setAuthError] = useState("");
  const [newBusinessName,setNewBusinessName] = useState("");
  const [workspaces,setWorkspaces] = useState([]);
  const [activeWorkspaceId,setActiveWorkspaceId] = useState("");
  const [inviteToken] = useState(()=>new URLSearchParams(window.location.search).get("invite")||"");
  const [invitePending,setInvitePending] = useState(()=>Boolean(new URLSearchParams(window.location.search).get("invite")));
  const [team,setTeam] = useState([]);
  const [queueItems,setQueueItems] = useState([]);
  const [teamRoles,setTeamRoles] = useState([]);
  const [inviteEmail,setInviteEmail] = useState("");
  const [inviteRoleId,setInviteRoleId] = useState("");
  const [inviteUrl,setInviteUrl] = useState("");
  const [inviteLink,setInviteLink] = useState("");
  const [inviteCopied,setInviteCopied] = useState(false);
  const [inviteRoleName,setInviteRoleName] = useState("");
  const [teamBusy,setTeamBusy] = useState(false);
  const [access,setAccess] = useState(null);
  const [accessWorkspaceId,setAccessWorkspaceId] = useState("");
  const [accessError,setAccessError] = useState("");
  const [workspacesReady,setWorkspacesReady] = useState(!supabaseConfigured);
  const [form,setForm] = useState({type:"sale",title:"",category:"Sales",amount:"",note:"",date:new Date().toISOString().slice(0,10)});
  useEffect(()=>{const current=window.location.pathname.replace(/\/+$/,"");if(current==="/pos")return;const path=tab==="Staff"?"/staff":tab==="Inventory"?"/inventory":"/";if(current!==path)window.history.pushState({}, "", path)},[tab]);
  useEffect(()=>{const onPop=()=>{const path=window.location.pathname.replace(/\/+$/,"");setPosRoute(path==="/pos");setTab(path==="/staff"?"Staff":path==="/inventory"?"Inventory":"Overview")};window.addEventListener("popstate",onPop);return()=>window.removeEventListener("popstate",onPop)},[]);
  useEffect(()=>{if(!supabaseConfigured)localStorage.setItem("biztrack.entries",JSON.stringify(entries))},[entries]);
  useEffect(()=>{const up=()=>setOnline(true),down=()=>setOnline(false);addEventListener("online",up);addEventListener("offline",down);if(import.meta.env.PROD&&"serviceWorker"in navigator)navigator.serviceWorker.register("/sw.js").catch(()=>{});return()=>{removeEventListener("online",up);removeEventListener("offline",down)}},[]);
  useEffect(()=>{
    if(!supabaseConfigured)return;
    let alive=true;
    getSystemSettings().then(raw=>{if(alive)setSystemSettings(normalizeSystemSettings(raw))}).catch(()=>{});
    return()=>{alive=false};
  },[]);
  useEffect(()=>{applySystemTheme(systemSettings)},[systemSettings]);
  useEffect(()=>{
    if(!supabaseConfigured||!user){setPlatformRole(null);setPlatformRoleReady(true);return}
    let alive=true;setPlatformRoleReady(false);
    getMyPlatformRole().then(role=>{if(alive){setPlatformRole(role);setPlatformRoleReady(true)}}).catch(()=>{if(alive){setPlatformRole(null);setPlatformRoleReady(true)}});
    return()=>{alive=false};
  },[user]);
  useEffect(()=>{if(!supabaseConfigured){localStorage.setItem("biztrack.currency",currency);localStorage.setItem("biztrack.business",business);localStorage.setItem("biztrack.inventory",String(inventory))}},[currency,business,inventory]);
  useEffect(()=>{
    if(!supabaseConfigured)return;
    let alive=true;
    const loadWorkspaces=async currentUser=>{
      if(!currentUser)return;
      setWorkspacesReady(false);
      try{
        const rows=await getMyWorkspaces();
        if(!alive)return;
        setWorkspaces(rows);
        const saved=localStorage.getItem("biztrack.activeWorkspace");
        const chosen=rows.find(x=>x.id===saved)||rows[0];
        setActiveWorkspaceId(chosen?.id||"");
        if(chosen){setBusiness(chosen.name);setCurrency(chosen.currency_code||"KES")}
      }catch(error){if(alive)setAuthError(error.message||"Could not load workspaces")}
      finally{if(alive)setWorkspacesReady(true)}
    };
    supabase.auth.getSession().then(({data})=>{if(!alive)return;setUser(data.session?.user||null);setAuthReady(true);if(data.session?.user)loadWorkspaces(data.session.user)});
    const {data:{subscription}}=supabase.auth.onAuthStateChange((_event,session)=>{setUser(session?.user||null);if(session?.user)loadWorkspaces(session.user);else{setWorkspaces([]);setActiveWorkspaceId("")}});
    return()=>{alive=false;subscription.unsubscribe()};
  },[]);
  useEffect(()=>{
    if(!supabaseConfigured||!user||!activeWorkspaceId){setAccess(null);setAccessWorkspaceId("");setAccessError("");return}
    if(accessWorkspaceId===activeWorkspaceId&&access)return;
    let alive=true;
    setAccess(null);setAccessError("");
    getMyWorkspaceAccess(activeWorkspaceId)
      .then(result=>{if(alive){setAccess(normalizeAccess(result));setAccessWorkspaceId(activeWorkspaceId)}})
      .catch(error=>{if(alive)setAccessError(error.message||"Could not load your workspace role")});
    return()=>{alive=false};
  },[user,activeWorkspaceId,access,accessWorkspaceId]);
  useEffect(()=>{
    if(!supabaseConfigured||!user||!activeWorkspaceId)return;
    let alive=true;
    (async()=>{
      try{
        if(navigator.onLine)await syncQueuedEntries(supabase,activeWorkspaceId,user.id);
        const queued=await getQueuedEntries(user.id);
        if(navigator.onLine){
          try{const {data:moduleRow,error}=await biztrackDb().from("module_settings").select("enabled").eq("business_id",activeWorkspaceId).eq("module_key","inventory").maybeSingle();if(error)throw error;if(alive)setInventory(Boolean(moduleRow?.enabled))}
          catch(moduleError){console.warn("Could not refresh workspace module settings:",moduleError)}
        }
        const pending=queued.filter(x=>x.businessId===activeWorkspaceId&&x.status!=="synced").map(x=>({id:x.recordId,...x.payload,type:x.payload.entry_type,date:x.payload.occurred_at,createdBy:"You",amount:Number(x.payload.amount)||0}));
        let server=[];
        if(navigator.onLine){
          try{
            const {data,error}=await biztrackDb().from("entries").select("id,entry_type,title,category,amount,note,occurred_at,created_by,status").eq("business_id",activeWorkspaceId).order("occurred_at",{ascending:false});
            if(error)throw error;
            server=(data||[]).map(x=>({id:x.id,type:x.entry_type,title:x.title,category:x.category,amount:Number(x.amount)||0,note:x.note||"",date:x.occurred_at,createdBy:x.created_by===user.id?"You":"Team member"}));
          }catch(fetchError){console.warn("BizTrack is showing the local outbox while cloud data is unavailable:",fetchError)}
        }
        if(!alive)return;
        const ids=new Set(server.map(x=>x.id));
        setEntries([...pending.filter(x=>!ids.has(x.id)),...server]);
      }catch(error){console.error("BizTrack cloud load:",error)}
    })();
    return()=>{alive=false};
  },[user,activeWorkspaceId,online]);
  useEffect(()=>{
    if(!supabaseConfigured||!user||!inviteToken||!invitePending)return;
    let alive=true;
    (async()=>{
      try{
        const businessId=await acceptEmployeeInvitation(inviteToken);
        if(!alive)return;
        window.history.replaceState({},document.title,window.location.pathname);
        const rows=await getMyWorkspaces();
        if(!alive)return;
        setWorkspaces(rows);
        setActiveWorkspaceId(businessId);
        const joined=rows.find(x=>x.id===businessId);
        if(joined){setBusiness(joined.name);setCurrency(joined.currency_code||"KES")}
        setInvitePending(false);
        setAuthError("");
      }catch(error){if(alive){setAuthError(error.message||"Invitation could not be accepted");setInvitePending(false)}}
    })();
    return()=>{alive=false};
  },[user,inviteToken,invitePending]);
  async function submitAuth(e){e.preventDefault();setAuthError("");try{const result=await signIn(authEmail,authPassword);setUser(result.user)}catch(error){setAuthError(error.message||"Authentication failed")}}
  async function requestStaffLoginLink(e){e.preventDefault();setAuthError("");setStaffLinkSent(false);try{await sendStaffLoginLink(authEmail);setStaffLinkSent(true)}catch(error){setAuthError(error.message||"Login link could not be sent")}}
  async function makeWorkspace(e){e.preventDefault();setAuthError("");try{const id=await createWorkspace(newBusinessName,currency);const rows=await getMyWorkspaces();setWorkspaces(rows);setActiveWorkspaceId(id);setBusiness(newBusinessName);localStorage.setItem("biztrack.activeWorkspace",id)}catch(error){setAuthError(error.message||"Could not create workspace")}}
  async function signOut(){
    if(signingOut)return;
    setSigningOut(true);
    setAuthError("");
    try{
      const {error}=await supabase.auth.signOut();
      if(error)throw error;
      setUser(null);
      setActiveWorkspaceId("");
      setWorkspaces([]);
      setQueueItems([]);
      setEntries([]);
      setAccess(null);
      setAccessWorkspaceId("");
      setAccessError("");
      setWorkspacesReady(false);
      setAuthPassword("");
      setAuthEmail("");
      setInvitePending(false);
      localStorage.removeItem("biztrack.activeWorkspace");
    }catch(error){
      setAuthError(error.message||"Could not sign out. Please try again.");
    }finally{
      setSigningOut(false);
    }
  }
  async function retryEntry(item){setAuthError("");try{await retryQueuedEntry(item.mutationId,user.id);await syncQueuedEntries(supabase,activeWorkspaceId,user.id);const current=await getQueuedEntries(user.id);setQueueItems(current.filter(x=>x.businessId===activeWorkspaceId))}catch(error){setAuthError(error.message||"Entry could not be retried")}}
  async function toggleInventory(next){try{if(supabaseConfigured&&user&&activeWorkspaceId){const {error}=await biztrackDb().rpc("set_inventory_enabled",{p_business_id:activeWorkspaceId,p_enabled:next});if(error)throw error}setInventory(next)}catch(error){setAuthError(error.message||"Inventory setting could not be changed")}}
  const totalSales=entries.filter(x=>x.type==="sale").reduce((s,x)=>s+Number(x.amount),0);
  const totalExpenses=entries.filter(x=>x.type==="expense").reduce((s,x)=>s+Number(x.amount),0);
  const net=totalSales-totalExpenses;
  const visible=useMemo(()=>entries.filter(x=>(filter==="all"||x.type===filter)&&[x.title,x.category,x.note].join(" ").toLowerCase().includes(query.toLowerCase())).sort((a,b)=>new Date(b.date)-new Date(a.date)),[entries,filter,query]);
  const fmt=n=>new Intl.NumberFormat("en-KE",{style:"currency",currency,maximumFractionDigits:0}).format(Number(n)||0);
  async function save(e){e.preventDefault();if(!form.title.trim()||(form.type!=="activity"&&(!form.amount||Number(form.amount)<=0)))return;const entry={...form,id:crypto.randomUUID(),amount:Number(form.amount)||null,date:new Date(form.date+"T12:00:00").toISOString(),createdBy:"You"};if(supabaseConfigured&&user&&activeWorkspaceId){try{const queued=await queueEntry(form,activeWorkspaceId,user.id);setEntries(prev=>[{...entry,id:queued.recordId,date:queued.payload.occurred_at},...prev]);if(navigator.onLine)await syncQueuedEntries(supabase,activeWorkspaceId,user.id);const currentQueue=await getQueuedEntries(user.id);setQueueItems(currentQueue.filter(x=>x.businessId===activeWorkspaceId))}catch(error){setAuthError(error.message||"Entry could not be queued");return}}else setEntries(prev=>[entry,...prev]);setForm({type:"sale",title:"",category:"Sales",amount:"",note:"",date:new Date().toISOString().slice(0,10)});setModal(false)}
  function exportCSV(){const rows=[["Date","Type","Title","Category","Amount","Note"],...visible.map(x=>[dateLabel(x.date),x.type,x.title,x.category,x.amount,x.note])];const csv=rows.map(r=>r.map(v=>'"'+String(v??"").replaceAll('"','""')+'"').join(",")).join("\n");const a=document.createElement("a");a.href=URL.createObjectURL(new Blob([csv],{type:"text/csv"}));a.download="biztrack-entries.csv";a.click();URL.revokeObjectURL(a.href)}
  const activeWorkspace=workspaces.find(w=>w.id===activeWorkspaceId);
  const isOwner=!supabaseConfigured||(access?access.isOwner:activeWorkspace?.owner_id===user?.id);
  const isDeveloper=platformRole==="DEVELOPER";
  const appName=systemSettings.brand.app_name||"BizTrack";
  const posEnabled=systemSettings.features.pos!==false;
  const can=(...keys)=>!supabaseConfigured||isOwner||hasPermission(access,...keys);
  const canUsePos=!supabaseConfigured||isOwner||(hasPermission(access,"sales.create")&&hasPermission(access,"products.read","inventory.read","inventory.manage"));
  const openPos=()=>{if(!posEnabled)return;setPosRoute(true);if(window.location.pathname!=="/pos")window.history.pushState({},"","/pos")};
  const leavePos=()=>{setPosRoute(false);const path=tab==="Staff"?"/staff":tab==="Inventory"?"/inventory":"/";if(window.location.pathname!==path)window.history.pushState({},"",path)};
  const screenIcons={Inventory:ShoppingBag,Entries:Activity,Forms:FilePlus2,Reports:BarChart3,Overview:LayoutDashboard,Staff:Users,Settings};
  const nav=isOwner?[["Overview",LayoutDashboard],["Entries",Activity],["Forms",FilePlus2],["Reports",BarChart3],["Inventory",ShoppingBag],["Staff",Users],["Settings",Settings]]:employeeScreens(access).map(screen=>[screen.name,screenIcons[screen.name]]);
  const hasScreen=name=>nav.some(([n])=>n===name);
  const navLabel=name=>screenLabel(name,access);
  const canManageStaff=can("staff.invite","staff.suspend","staff.manage","members.manage");
  const showRevenue=can("reports.read","reports.revenue.read");
  const showCosts=can("reports.read","reports.costs.read");
  const showProfit=can("reports.read","reports.profit.read");
  useEffect(()=>{
    if(!supabaseConfigured||!user||!activeWorkspaceId||!access||access.status!=="active")return;
    if(!hasScreen(tab))setTab(defaultScreen(access));
  },[user,activeWorkspaceId,access,tab]);
  useEffect(()=>{
    if(!supabaseConfigured||!user||!activeWorkspaceId||!access||access.status!=="active")return;
    const path=window.location.pathname.replace(/\/+$/,"");
    if(path==="/pos")return;
    setTab(path==="/staff"&&isOwner?"Staff":path==="/inventory"?"Inventory":defaultScreen(access));
  },[user?.id,activeWorkspaceId,access,isOwner]);
  useEffect(()=>{
    if(landedRef.current||!supabaseConfigured||!user||!activeWorkspaceId||!access||access.status!=="active")return;
    landedRef.current=true;
    const path=window.location.pathname.replace(/\/+$/,"")||"/";
    if(path==="/"&&!isOwner&&hasPermission(access,"sales.create")&&posEnabled){setPosRoute(true);window.history.replaceState({},"","/pos")}
  },[user,activeWorkspaceId,access,isOwner,posEnabled]);
  useEffect(()=>{
    if(!supabaseConfigured||!user||!activeWorkspaceId||!access||!canManageStaff||isOwner)return;
    let alive=true;
    setTeamBusy(true);
    getWorkspaceTeam(activeWorkspaceId,isOwner).then(result=>{if(alive){setTeam(result.members);setTeamRoles(result.roles);if(!inviteRoleId&&result.roles[0])setInviteRoleId(result.roles[0].id)}})
      .catch(error=>{if(alive)setAuthError(error.message||"Could not load team")})
      .finally(()=>{if(alive)setTeamBusy(false)});
    return()=>{alive=false};
  },[user,activeWorkspaceId,isOwner,access,canManageStaff]);
  async function sendEmployeeInvite(e){
    e.preventDefault();setAuthError("");setInviteUrl("");setInviteLink("");setInviteCopied(false);
    try{const roleId=inviteRoleId||teamRoles[0]?.id;if(!roleId)throw new Error("No employee role is available for this workspace.");const result=await createEmployeeInvitation(activeWorkspaceId,inviteEmail,roleId);setInviteRoleName(teamRoles.find(role=>role.id===roleId)?.name||"Salesperson");setInviteUrl(result.email);setInviteLink(result.inviteUrl||"");setInviteEmail("")}
    catch(error){setAuthError(error.message||"Invitation could not be created")}
  }
  async function copyInviteLink(){
    if(!inviteLink)return;
    try{await navigator.clipboard.writeText(inviteLink);setInviteCopied(true)}catch{setInviteCopied(false)}
  }
  async function changeEmployeeStatus(member,status){
    setAuthError("");
    try{await setEmployeeStatus(activeWorkspaceId,member.id,status);const result=await getWorkspaceTeam(activeWorkspaceId,isOwner);setTeam(result.members)}
    catch(error){setAuthError(error.message||"Member status could not be changed")}
  }
  async function toggleEmployeeReadAll(member){
    setAuthError("");
    try{await setEmployeePermission(activeWorkspaceId,member.id,"entries.read_all",!member.canReadAll);const result=await getWorkspaceTeam(activeWorkspaceId);setTeam(result.members)}
    catch(error){setAuthError(error.message||"Employee permission could not be changed")}
  }
  if(supabaseConfigured&&!authReady)return <div className="auth-screen"><div className="auth-card"><h1>BizTrack</h1><p>Securing your workspace…</p></div></div>;
  if(supabaseConfigured&&!user)return <div className="auth-screen"><form className="auth-card" onSubmit={authMode==="owner"?submitAuth:requestStaffLoginLink}><div className="brandmark"><Activity size={22}/></div><div className="eyebrow">{appName.toUpperCase()} ACCESS</div><h1>{authMode==="owner"?"Sign in":"Staff login link"}</h1><p>{authMode==="owner"?"Use the email and password for your Owner, Developer or Salesperson account.":"Use the email address the Owner invited. We will send you a secure, passwordless login link."}</p><input required type="email" autoComplete="email" placeholder="Email address" value={authEmail} onChange={e=>{setAuthEmail(e.target.value);setStaffLinkSent(false)}}/>{authMode==="owner"&&<input required type="password" autoComplete="current-password" placeholder="Password" value={authPassword} onChange={e=>setAuthPassword(e.target.value)}/>}{authError&&<p className="form-error">{authError}</p>}{staffLinkSent&&<p className="auth-success" role="status">A secure login link has been sent. Check your inbox. You can use Resend login link if it expires.</p>}<button className="primary submit-btn" disabled={authMode==="staff"&&staffLinkSent}>{authMode==="owner"?"Sign in":"Send login link"}</button>{authMode==="staff"&&staffLinkSent&&<button type="button" className="text-btn" onClick={requestStaffLoginLink}>Resend login link</button>}<button type="button" className="text-btn" onClick={()=>{setAuthMode(authMode==="owner"?"staff":"owner");setAuthError("");setStaffLinkSent(false);setAuthPassword("")}}>{authMode==="owner"?"Staff? Get a login link":"Sign in with password"}</button></form></div>;
  if(supabaseConfigured&&user&&platformRoleReady&&isDeveloper&&!activeWorkspaceId&&!invitePending)return <DeveloperStudio user={user} settings={systemSettings} onSettingsSaved={next=>setSystemSettings(next)} onSignOut={signOut}/>;
  if(supabaseConfigured&&user&&!workspacesReady)return <div className="auth-screen"><div className="auth-card"><div className="brandmark"><BriefcaseBusiness size={22}/></div><div className="eyebrow">LOADING WORKSPACES</div><h1>Opening your workspace…</h1><p>Checking which BizTrack workspaces your account can access.</p></div></div>;
  if(supabaseConfigured&&user&&!activeWorkspaceId&&invitePending)return <div className="auth-screen"><div className="auth-card"><h1>Joining workspace…</h1><p>Verifying your invitation and setting up access.</p>{authError&&<p className="form-error">{authError}</p>}</div></div>;
  if(supabaseConfigured&&user&&activeWorkspaceId&&access&&access.status!=="active")return <div className="auth-screen"><div className="auth-card"><div className="brandmark"><ShieldCheck size={22}/></div><div className="eyebrow">ACCESS {access.status==="suspended"?"SUSPENDED":"UNAVAILABLE"}</div><h1>{access.status==="suspended"?"Your access is suspended":"No active workspace access"}</h1><p>{access.status==="suspended"?"The Owner has suspended your workspace access. Ask them to reactivate your account to sign in again.":"This account does not have active access to this workspace."}</p><button type="button" className="primary submit-btn" onClick={signOut}>Sign out</button></div></div>;
  if(supabaseConfigured&&user&&activeWorkspaceId&&access&&access.status==="active"&&!isOwner&&nav.length===0)return <div className="auth-screen"><div className="auth-card"><div className="brandmark"><ShieldCheck size={22}/></div><div className="eyebrow">ROLE NOT CONFIGURED</div><h1>No workspace tools assigned</h1><p>Your role does not include any workspace screens yet. Ask the Owner to add permissions to your assigned role.</p><button type="button" className="primary submit-btn" onClick={signOut}>Sign out</button></div></div>;
  if(supabaseConfigured&&user&&activeWorkspaceId&&!access)return <div className="auth-screen"><div className="auth-card"><div className="brandmark"><ShieldCheck size={22}/></div><div className="eyebrow">ROLE-BASED ACCESS</div><h1>{accessError?"Access could not be verified":"Checking your access…"}</h1><p>{accessError||"Loading the role and permissions assigned to your account."}</p>{accessError&&<button type="button" className="primary submit-btn" onClick={signOut}>Sign out</button>}</div></div>;
  if(supabaseConfigured&&user&&!activeWorkspaceId)return <div className="auth-screen"><div className="auth-card"><div className="brandmark"><BriefcaseBusiness size={22}/></div><div className="eyebrow">NO BUSINESS ACCESS</div><h1>Ask Joy for an invitation</h1><p>This account is not linked to an active BizTrack workspace. Ask the business Owner to send a fresh invitation to this email address.</p>{authError&&<p className="form-error">{authError}</p>}<button type="button" className="primary submit-btn" onClick={signOut}>Sign out</button></div></div>;
  if(posRoute)return <PointOfSale businessId={activeWorkspaceId} businessName={activeWorkspace?.name||business} currency={currency} user={user} salespersonName={user?.user_metadata?.full_name||user?.email||"Salesperson"} access={access} isOwner={isOwner} online={online} onExit={leavePos} branding={systemSettings.brand} features={systemSettings.features}/>;
  return <div className="app">
    <aside className="sidebar"><div className="brand"><div className="brandmark"><Activity size={21}/></div><div><b>{appName}</b><small>BUSINESS, IN CONTROL.</small></div></div>
      <div className="workspace"><div className="workspace-icon"><BriefcaseBusiness size={17}/></div><div className="workspace-copy"><small>WORKSPACE</small>{supabaseConfigured?<select aria-label="Choose workspace" value={activeWorkspaceId} onChange={e=>{const w=workspaces.find(x=>x.id===e.target.value);setActiveWorkspaceId(e.target.value);localStorage.setItem("biztrack.activeWorkspace",e.target.value);if(w){setBusiness(w.name);setCurrency(w.currency_code||"KES")}}}>{workspaces.map(w=><option key={w.id} value={w.id}>{w.name}</option>)}</select>:<b>{business}</b>}</div><ChevronDown size={15}/></div>
      {canUsePos&&<button type="button" className="pos-launch" onClick={openPos} aria-label="Open Point of Sale"><span className="pos-launch-icon"><ShoppingCart size={17}/></span><span className="pos-launch-copy"><b>Point of Sale</b><small>Open the till</small></span><span className="pos-launch-arrow" aria-hidden="true">→</span></button>}
      <div className="nav-label">WORKSPACE</div><nav>{nav.map(([name,Icon])=><button key={name} className={tab===name?"nav-item active":"nav-item"} onClick={()=>setTab(name)}><Icon size={18}/><span>{navLabel(name)}</span>{name==="Inventory"&&inventory&&<i className="nav-dot"/>}</button>)}</nav>
      <div className="sidebar-bottom"><div className="help-card"><div className="help-icon"><CircleHelp size={17}/></div><b>Need a hand?</b><p>{isOwner?"Your business overview, without the busywork.":"Your assigned role, ready when you are."}</p>{hasScreen("Settings")&&<button onClick={()=>setTab("Settings")}>Explore settings <span>→</span></button>}</div><div className="profile"><div className="avatar">{user?.email?.[0]?.toUpperCase()||"Y"}</div><div><b>{user?.email||"Your workspace"}</b><small>{supabaseConfigured?roleLabel(access):"Local account"}</small></div>{supabaseConfigured?<button className="icon-btn" title="Sign out" aria-label="Sign out" onClick={signOut} disabled={signingOut}><LogOut size={16}/></button>:<MoreHorizontal size={18}/>}</div></div>
    </aside>
    <main className="main"><header className="topbar"><div className="crumb"><span>Workspace</span><span className="slash">/</span><b>{navLabel(tab)}</b></div><div className="top-actions">{canUsePos&&<button type="button" className="pos-topbar-btn" onClick={openPos} aria-label="Open Point of Sale"><ShoppingCart size={15}/><span>Sell</span></button>}<div className={online?"connection":"connection offline"}>{online?<Wifi size={14}/>:<WifiOff size={14}/>}<span>{online?"Online":"Offline mode"}</span></div><button className="icon-btn" aria-label="Notifications"><Bell size={18}/></button><div className="avatar small-avatar">{user?.email?.[0]?.toUpperCase()||"Y"}</div><button type="button" className="topbar-signout" onClick={signOut} disabled={signingOut} aria-label="Sign out"><LogOut size={16}/><span>{signingOut?"Signing out…":"Sign out"}</span></button></div></header>
      <div className="content">
      {tab==="Overview"&&<><div className="welcome"><div><div className="eyebrow"><Sparkles size={13}/> YOUR BUSINESS AT A GLANCE</div><h1>Good business starts<br className="desktop-break"/> with a clear picture.</h1><p>Here’s what’s happening in {business.toLowerCase()}.</p></div>{can("entries.create")&&<button className="primary" onClick={()=>setModal(true)}><Plus size={17}/> Quick entry</button>}</div>
      <div className="stats">{showRevenue&&<Stat title="Total sales" value={fmt(totalSales)} note="All recorded sales" icon={ArrowUpRight} tone="green"/>}{showCosts&&<Stat title="Total expenses" value={fmt(totalExpenses)} note="All recorded expenses" icon={ArrowDownLeft} tone="orange"/>}{showProfit&&<Stat title="Net position" value={fmt(net)} note="Sales minus expenses" icon={Wallet} tone="dark"/>}<Stat title="Total entries" value={entries.length} note="Business activities logged" icon={Activity} tone="purple"/></div>
      <div className="section-head"><div><h2>Recent activity</h2><p>Your latest business entries in one place.</p></div>{hasScreen("Entries")&&<button className="text-btn" onClick={()=>setTab("Entries")}>View all entries <span>→</span></button>}</div>
      <div className="panel"><div className="panel-toolbar"><div className="panel-title">Latest entries <span className="count">{entries.length}</span></div>{hasScreen("Entries")&&<button className="subtle-btn" onClick={()=>setTab("Entries")}>See all</button>}</div><EntryList entries={visible.slice(0,5)} fmt={fmt}/></div>
      <div className="bottom-grid"><div className="insight-card"><div className="insight-symbol"><TrendingUp size={19}/></div><div><b>Keep your records current</b><p>Capture sales and expenses as they happen. Your totals update automatically.</p></div></div><div className="sync-card"><div className="sync-icon"><ShieldCheck size={19}/></div><div><b>{online?"Your device is connected":"You're working offline"}</b><p>{online?"Entries on this device are saved locally.":"You can keep recording. Entries remain on this device."}</p></div></div></div></>}
      {tab==="Entries"&&<><PageTitle eyebrow="YOUR BUSINESS RECORD" title="All entries" desc="Every sale, expense and activity you've recorded." action={can("entries.create")?<button className="primary" onClick={()=>setModal(true)}><Plus size={17}/> Quick entry</button>:undefined}/>{queueItems.some(x=>x.status==="needs_attention")&&<div className="notice"><ShieldCheck size={18}/><div><b>Some saved entries need attention</b><p>These entries remain on this device and were not silently discarded. Resolve the issue, then retry synchronisation.</p>{queueItems.filter(x=>x.status==="needs_attention").map(item=><div className="setting-row" key={item.mutationId}><div><b>{item.payload.title}</b><p>{item.lastError||"Synchronisation needs attention."}</p></div><button type="button" className="subtle-btn" onClick={()=>retryEntry(item)}>Retry sync</button></div>)}</div></div>}<div className="panel"><div className="entries-tools"><div className="searchbox"><Search size={16}/><input placeholder="Search entries..." value={query} onChange={e=>setQuery(e.target.value)}/></div><select value={filter} onChange={e=>setFilter(e.target.value)}><option value="all">All entries</option><option value="sale">Sales</option><option value="expense">Expenses</option><option value="activity">Activities</option></select><button className="subtle-btn" onClick={exportCSV}><Download size={15}/> Export CSV</button></div><EntryList entries={visible} fmt={fmt} empty="No entries match your search."/></div></>}
      {tab==="Forms"&&<FormWorkspace businessId={activeWorkspaceId} userId={user?.id} isOwner={isOwner} online={online}/>}
      {tab==="Reports"&&<><PageTitle eyebrow="BUSINESS PERFORMANCE" title="Reports" desc="A simple picture of your recorded business activity."/>{isOwner&&<PaymentMethodReport businessId={activeWorkspaceId} currency={currency}/>}<div className="stats">{showRevenue&&<Stat title="Sales" value={fmt(totalSales)} note="Recorded revenue" icon={ArrowUpRight} tone="green"/>}{showCosts&&<Stat title="Expenses" value={fmt(totalExpenses)} note="Recorded outflow" icon={ArrowDownLeft} tone="orange"/>}{showProfit&&<Stat title="Net position" value={fmt(net)} note="Sales less expenses" icon={Wallet} tone="dark"/>}</div><div className="panel report-panel"><h3>Performance summary</h3>{showRevenue&&<div className="bar-row"><span>Sales</span><div className="bar-track"><i style={{width:(totalSales+totalExpenses?totalSales/(totalSales+totalExpenses)*100:0)+"%"}}/></div><b>{fmt(totalSales)}</b></div>}{showCosts&&<div className="bar-row"><span>Expenses</span><div className="bar-track expense"><i style={{width:(totalSales+totalExpenses?totalExpenses/(totalSales+totalExpenses)*100:0)+"%"}}/></div><b>{fmt(totalExpenses)}</b></div>}<p className="muted-note">Summary is based on all entries currently stored on this device.</p><button className="subtle-btn" onClick={exportCSV}><Download size={15}/> Download entries CSV</button></div></>}
      {tab==="Inventory"&&<ProductSales businessId={activeWorkspaceId} userId={user?.id} currency={currency} inventoryEnabled={inventory} isOwner={isOwner} permissions={access?.permissions||[]} onEnableInventory={()=>toggleInventory(true)} onOpenPos={posEnabled?openPos:undefined}/>}
      {tab==="Staff"&&<><PageTitle eyebrow="PEOPLE & ACCESS" title="Staff & roles" desc="Invite employees, assign roles and control workspace permissions."/><div className="panel settings-panel">{supabaseConfigured&&isOwner?<RoleManagement businessId={activeWorkspaceId} ownerName={user?.user_metadata?.full_name||user?.email||"Workspace owner"} ownerEmail={user?.email}/>:supabaseConfigured&&canManageStaff?<><section className="team-manager"><div className="team-heading"><div><div className="eyebrow">PEOPLE & ACCESS</div><h3>Team members</h3><p>Invite employees and control what they can see.</p></div><span className="team-count">{team.length} members</span></div>{isOwner&&<div className="team-member owner-member"><div className="team-member-info"><b>{user?.user_metadata?.full_name||"Joy"}</b><small>{user?.email} · Owner</small></div><span className="role-pill owner-pill">OWNER</span></div>}{(isOwner||can("staff.invite","staff.manage"))&&<><form className="invite-form" onSubmit={sendEmployeeInvite}><input required type="email" placeholder="Employee email address" value={inviteEmail} onChange={e=>setInviteEmail(e.target.value)}/><select aria-label="Employee role" value={inviteRoleId} onChange={e=>setInviteRoleId(e.target.value)}>{teamRoles.map(role=><option key={role.id} value={role.id}>{role.name}</option>)}</select><button className="primary" type="submit">Create invitation</button></form>{inviteUrl&&<div className="invite-link"><div><b>Invitation email sent</b><small>A secure, one-time sign-in link was sent to {inviteUrl}. Assigned role: {inviteRoleName}. The invitation expires in 7 days.</small>{inviteLink&&<span className="invite-link-actions"><input readOnly aria-label="Invitation link" value={inviteLink} onFocus={e=>e.target.select()}/><button type="button" className="subtle-btn" onClick={copyInviteLink}>{inviteCopied?"Link copied":"Copy link"}</button>{inviteCopied&&<span className="sr-only" role="status">Invitation link copied</span>}</span>}</div></div>}</>}{teamBusy?<p className="muted-note">Loading team…</p>:team.length===0?<p className="muted-note">No employees have joined this workspace yet.</p>:<div className="team-list">{team.map(member=><div className="team-member" key={member.id}><div className="team-member-info"><b>{member.profile?.full_name||"Team member"}</b><small>{member.roleNames?.join(" + ")||member.role?.name||"Salesperson"} · {member.status}</small><span className="role-pill salesperson-pill">{member.roleNames?.join(" / ")||member.role?.name||"SALESPERSON"}</span></div>{isOwner&&<button type="button" className="subtle-btn" onClick={()=>toggleEmployeeReadAll(member)}>{member.canReadAll?"Revoke view all":"Allow view all"}</button>}{(isOwner||can("staff.suspend","staff.manage"))&&(member.status==="active"?<button type="button" className="danger-btn" onClick={()=>changeEmployeeStatus(member,"suspended")}>Suspend</button>:member.status==="suspended"?<button type="button" className="subtle-btn" onClick={()=>changeEmployeeStatus(member,"active")}>Reactivate</button>:<span className="muted-note">Removed</span>)}</div>)}</div>}</section><p className="muted-note">Role creation and permission editing is restricted to the workspace Owner.</p></>:supabaseConfigured?<div className="role-empty">Your assigned role does not include managing staff.</div>:<><div className="notice"><ShieldCheck size={18}/><div><b>Local workspace roles</b><p>This device is running without cloud sync, so the roles console and staff roster are saved in this browser. Employee sign-in, invitations and server-enforced permissions require the cloud workspace.</p></div></div><RoleManagement/></>}</div>{authError&&<p className="form-error">{authError}</p>}</>}
      {tab==="Settings"&&<><PageTitle eyebrow="PREFERENCES" title="Workspace settings" desc="Manage your business workspace and team access."/><WorkspaceSettings localMode={!supabaseConfigured} workspaceId={activeWorkspaceId} businessName={business} currency={currency} isOwner={isOwner} canManageSettings={can("settings.manage")} inventoryEnabled={inventory} onToggleInventory={toggleInventory} error={authError} onSaved={({name,currency_code})=>{setBusiness(name);setCurrency(currency_code);setWorkspaces(previous=>previous.map(w=>w.id===activeWorkspaceId?{...w,name,currency_code}:w))}} onClearLocal={()=>{if(confirm("Delete all BizTrack entries stored in this browser?"))setEntries([])}}/></>}
      <footer>{appName} <span>·</span> A simpler way to stay on top of business.</footer>
      </div>
    </main>
    <nav className="mobile-nav">{nav.map(([n,I])=><button className={tab===n?"selected":""} onClick={()=>setTab(n)} key={n}><I size={18}/><small>{navLabel(n)}</small></button>)}</nav>
    {modal&&<div className="modal-backdrop" onMouseDown={e=>{if(e.target===e.currentTarget)setModal(false)}}><form className="modal" onSubmit={save}><div className="modal-head"><div><div className="eyebrow">ADD TO YOUR RECORDS</div><h2>Quick entry</h2></div><button type="button" className="icon-btn" onClick={()=>setModal(false)}><X size={19}/></button></div><label>Entry type</label><div className="type-switch">{["sale","expense","activity"].map(t=><button type="button" className={form.type===t?"chosen":""} onClick={()=>setForm({...form,type:t,category:t==="sale"?"Sales":t==="expense"?"Operations":"General"})} key={t}>{t[0].toUpperCase()+t.slice(1)}</button>)}</div><label>What was it?</label><input required placeholder="e.g. Customer payment" value={form.title} onChange={e=>setForm({...form,title:e.target.value})}/>{form.type!=="activity"&&<><label>Amount ({currency})</label><input required type="number" min="1" step="0.01" placeholder="0.00" value={form.amount} onChange={e=>setForm({...form,amount:e.target.value})}/></>}<label>Category</label><input value={form.category} onChange={e=>setForm({...form,category:e.target.value})}/><label>Date</label><input type="date" required value={form.date} onChange={e=>setForm({...form,date:e.target.value})}/><label>Note <span className="optional">OPTIONAL</span></label><textarea rows="2" placeholder="Add a detail..." value={form.note} onChange={e=>setForm({...form,note:e.target.value})}/><button className="primary submit-btn" type="submit"><Check size={17}/> Save entry</button></form></div>}
  </div>
}
function Stat({title,value,note,icon:Icon,tone}){return <div className="stat-card"><div className="stat-top"><span>{title}</span><div className={"stat-icon "+tone}><Icon size={17}/></div></div><strong>{value}</strong><small>{note}</small></div>}
function EntryList({entries,fmt,empty="No entries yet. Add your first entry to get started."}){if(!entries.length)return <div className="empty"><div className="empty-icon"><FilePlus2 size={22}/></div><b>Nothing to show yet</b><p>{empty}</p></div>;return <div className="entry-list">{entries.map(e=><div className="entry-row" key={e.id}><div className={"entry-symbol "+e.type}>{e.type==="sale"?<ArrowUpRight size={17}/>:e.type==="expense"?<ArrowDownLeft size={17}/>:<Activity size={17}/>}</div><div className="entry-info"><b>{e.title}</b><small>{e.category} <span>·</span> {dateLabel(e.date)}</small></div><div className={"entry-amount "+e.type}>{e.type==="expense"?"−":e.type==="sale"?"+":""}{e.type==="activity"?"Activity":fmt(e.amount)}</div></div>)}</div>}
function PageTitle({eyebrow,title,desc,action}){return <div className="page-title"><div><div className="eyebrow">{eyebrow}</div><h1>{title}</h1><p>{desc}</p></div>{action}</div>}
createRoot(document.getElementById("root")).render(<App/>);
