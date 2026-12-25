import React, { useCallback, useEffect, useMemo, useState } from "react";
import { Archive, Check, ChevronRight, Clock3, Copy, Plus, RefreshCw, ShieldCheck, Users } from "lucide-react";
import { biztrackDb } from "./lib/supabase.js";
import "./role-management.css";

const CATEGORY_ORDER = ["Sales","Products","Inventory","Expenses","Revenue","Costs","Profit","Reports","Staff","Settings","Quick Entry","Forms","Other"];
const errorMessage = error => error?.message || "The change could not be saved. Please try again.";
const isProtectedRole = role => Boolean(role && (role.is_core || role.is_default));

export default function RoleManagement({ businessId }) {
  const [tab,setTab] = useState("roles"), [roles,setRoles] = useState([]), [permissions,setPermissions] = useState([]);
  const [rolePermissionIds,setRolePermissionIds] = useState([]), [members,setMembers] = useState([]), [audit,setAudit] = useState([]), [memberOverrides,setMemberOverrides] = useState({}), [invitations,setInvitations] = useState([]);
  const [selectedRoleId,setSelectedRoleId] = useState(""), [draftPermissions,setDraftPermissions] = useState([]);
  const [newRoleName,setNewRoleName] = useState(""), [renameValue,setRenameValue] = useState(""), [duplicateValue,setDuplicateValue] = useState("");
  const [memberDrafts,setMemberDrafts] = useState({}), [busy,setBusy] = useState(false), [loading,setLoading] = useState(true);
  const [notice,setNotice] = useState(""), [error,setError] = useState("");

  const load = useCallback(async () => {
    if (!businessId) return;
    setLoading(true); setError("");
    try {
      const db=biztrackDb();
      const results=await Promise.all([
        db.from("roles").select("id,name,is_default,is_core,is_archived,created_at").eq("business_id",businessId).eq("is_archived",false).order("is_core",{ascending:false}).order("name"),
        db.from("permissions").select("id,permission_key,description,category").order("permission_key"),
        db.from("role_permissions").select("role_id,permission_id"),
        db.from("memberships").select("id,user_id,role_id,status,joined_at").eq("business_id",businessId).order("joined_at"),
        db.from("audit_logs").select("id,actor_id,action,entity_type,entity_id,metadata,created_at").eq("business_id",businessId).order("created_at",{ascending:false}).limit(100)
      ]);
      results.forEach(result=>{if(result.error)throw result.error});
      const memberRows=results[3].data||[], memberIds=memberRows.map(m=>m.id), userIds=[...new Set([...memberRows.map(m=>m.user_id),...(results[4].data||[]).map(a=>a.actor_id).filter(Boolean)])];
      const [linkResult,profileResult,overrideResult,invitationResult]=await Promise.all([
        memberIds.length?db.from("member_roles").select("membership_id,role_id").in("membership_id",memberIds):Promise.resolve({data:[],error:null}),
        userIds.length?db.from("profiles").select("id,full_name").in("id",userIds):Promise.resolve({data:[],error:null}),
        memberIds.length?db.from("member_permissions").select("membership_id,permission_id,granted").in("membership_id",memberIds):Promise.resolve({data:[],error:null}),
        biztrackDb().rpc("list_workspace_invitations",{p_business:businessId})
      ]);
      if(linkResult.error)throw linkResult.error;
      if(profileResult.error)throw profileResult.error;
      if(overrideResult.error)throw overrideResult.error;
      if(invitationResult.error)throw invitationResult.error;
      setInvitations(invitationResult.data||[]);
      const links=linkResult.data||[], profileMap=new Map((profileResult.data||[]).map(p=>[p.id,p]));
      const nextMembers=memberRows.map(m=>({...m,profile:profileMap.get(m.user_id),roleIds:links.filter(x=>x.membership_id===m.id).map(x=>x.role_id).length?links.filter(x=>x.membership_id===m.id).map(x=>x.role_id):[m.role_id]}));
      const nextRoles=results[0].data||[];
      setRoles(nextRoles); setPermissions(results[1].data||[]); setRolePermissionIds(results[2].data||[]);
      setMembers(nextMembers);
      const actorMap=new Map((profileResult.data||[]).map(p=>[p.id,p.full_name]));
      setAudit((results[4].data||[]).map(event=>({...event,actorName:actorMap.get(event.actor_id)||"Workspace system"})));
      const permissionKeyMap=new Map((results[1].data||[]).map(p=>[p.id,p.permission_key]));
      const nextOverrides={};
      for(const row of overrideResult.data||[]){
        nextOverrides[row.membership_id]=nextOverrides[row.membership_id]||{};
        nextOverrides[row.membership_id][permissionKeyMap.get(row.permission_id)]=row.granted?"allow":"deny";
      }
      setMemberOverrides(nextOverrides);
      setMemberDrafts(Object.fromEntries(nextMembers.map(m=>[m.id,m.roleIds])));
      setSelectedRoleId(current=>nextRoles.some(r=>r.id===current)?current:(nextRoles[0]?.id||""));
    } catch(e) { setError(errorMessage(e)); }
    finally { setLoading(false); }
  },[businessId]);

  useEffect(()=>{load()},[load]);
  const selectedRole=roles.find(r=>r.id===selectedRoleId);
  const selectedRoleIsProtected=isProtectedRole(selectedRole);
  const currentRoleKeys=useMemo(()=>{
    const ids=new Set(rolePermissionIds.filter(x=>x.role_id===selectedRoleId).map(x=>x.permission_id));
    return permissions.filter(p=>ids.has(p.id)).map(p=>p.permission_key);
  },[permissions,rolePermissionIds,selectedRoleId]);
  const permissionGroups=useMemo(()=>{
    const byCategory=new Map();
    for(const permission of permissions){
      const category=permission.category||"Other";
      if(!byCategory.has(category))byCategory.set(category,[]);
      byCategory.get(category).push(permission);
    }
    const rank=category=>{const index=CATEGORY_ORDER.indexOf(category);return index===-1?CATEGORY_ORDER.length:index};
    return [...byCategory.entries()]
      .sort(([a],[b])=>rank(a)-rank(b)||a.localeCompare(b))
      .map(([title,items])=>({title,items:[...items].sort((a,b)=>a.permission_key.localeCompare(b.permission_key))}));
  },[permissions]);
  useEffect(()=>{setDraftPermissions(currentRoleKeys)},[currentRoleKeys]);
  useEffect(()=>{setRenameValue(selectedRole?.name||"")},[selectedRoleId,selectedRole?.name]);
  useEffect(()=>{setDuplicateValue(selectedRole?`${selectedRole.name} copy`:"")},[selectedRoleId,selectedRole?.name]);

  async function saveRolePermissions(){
    setBusy(true);setError("");setNotice("");
    try{const {error:e}=await biztrackDb().rpc("set_role_permissions",{p_business:businessId,p_role:selectedRoleId,p_permission_keys:draftPermissions});if(e)throw e;setNotice("Role permissions saved. Changes take effect immediately.");await load()}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function createRole(event){
    event.preventDefault();setBusy(true);setError("");setNotice("");
    try{const {data,error:e}=await biztrackDb().rpc("create_role",{p_business:businessId,p_name:newRoleName.trim(),p_permission_keys:[]});if(e)throw e;setNewRoleName("");await load();setSelectedRoleId(data);setNotice("Custom role created with no permissions. Configure its access before assigning it.")}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function duplicateRole(event){
    event.preventDefault();if(!selectedRole)return;
    setBusy(true);setError("");setNotice("");
    try{const {data,error:e}=await biztrackDb().rpc("duplicate_role",{p_business:businessId,p_role:selectedRole.id,p_name:duplicateValue.trim()});if(e)throw e;await load();setSelectedRoleId(data);setNotice("Role duplicated with the same permissions.")}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function renameRole(){
    if(!selectedRole||selectedRoleIsProtected)return;
    setBusy(true);setError("");setNotice("");
    try{const {error:e}=await biztrackDb().rpc("rename_role",{p_business:businessId,p_role:selectedRole.id,p_name:renameValue.trim()});if(e)throw e;setNotice("Role renamed.");await load()}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function archiveRole(){
    if(!selectedRole||selectedRoleIsProtected)return;
    if(!window.confirm("Archive this custom role? It must have no active employee assignments or pending invitations."))return;
    setBusy(true);setError("");setNotice("");
    try{const {error:e}=await biztrackDb().rpc("archive_role",{p_business:businessId,p_role:selectedRole.id});if(e)throw e;setNotice("Custom role archived.");await load()}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function revokeInvitation(invitation){
    if(!window.confirm(`Revoke the pending invitation for ${invitation.email}?`))return;
    setBusy(true);setError("");setNotice("");
    try{const {error:e}=await biztrackDb().rpc("revoke_invitation",{p_invitation:invitation.id});if(e)throw e;setNotice("Invitation revoked.");await load()}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function saveMemberRoles(member){
    const selected=memberDrafts[member.id]||[];
    if(!selected.length){setError("Each employee must have at least one role.");return}
    setBusy(true);setError("");setNotice("");
    try{const {error:e}=await biztrackDb().rpc("assign_member_roles",{p_business:businessId,p_membership:member.id,p_role_ids:selected});if(e)throw e;setNotice("Roles updated for "+(member.profile?.full_name||"employee")+".");await load()}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  function togglePermission(key,enabled){setDraftPermissions(current=>enabled?[...new Set([...current,key])]:current.filter(x=>x!==key))}
  async function changeOverride(member,key,value){
    setBusy(true);setError("");setNotice("");
    try{
      const rpc=value==="inherit"?"clear_member_permission":"set_member_permission";
      const args=value==="inherit"?{p_business:businessId,p_membership:member.id,p_permission:key}:{p_business:businessId,p_membership:member.id,p_permission:key,p_granted:value==="allow"};
      const {error:e}=await biztrackDb().rpc(rpc,args);if(e)throw e;
      setNotice("Individual permission override updated.");await load();
    }catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }

  return <section className="role-console" aria-label="Roles and permissions">
    <div className="role-console-heading"><div><div className="eyebrow">OWNER ACCESS CONTROL</div><h3>Roles &amp; permissions</h3><p>Create role templates, combine roles for employees and review every access change.</p></div><button className="subtle-btn" type="button" onClick={load} disabled={loading||busy}><RefreshCw size={14}/> Refresh</button></div>
    <div className="role-tabs" role="tablist" aria-label="Access management sections">
      <button type="button" className={tab==="roles"?"active":""} onClick={()=>setTab("roles")}><ShieldCheck size={15}/> Roles</button>
      <button type="button" className={tab==="employees"?"active":""} onClick={()=>setTab("employees")}><Users size={15}/> Employee assignments</button>
      <button type="button" className={tab==="audit"?"active":""} onClick={()=>setTab("audit")}><Clock3 size={15}/> Audit history</button>
    </div>
    {error&&<div className="role-message error" role="alert">{error}</div>}
    {notice&&<div className="role-message success" role="status">{notice}</div>}
    {loading?<div className="role-empty">Loading workspace access settings…</div>:<>
      {tab==="roles"&&<div className="role-layout">
        <aside className="role-list-panel"><div className="role-subheading"><b>Workspace roles</b><span>{roles.length}</span></div>
          {roles.map(r=><button type="button" key={r.id} className={"role-list-item"+(selectedRoleId===r.id?" selected":"")} onClick={()=>setSelectedRoleId(r.id)}><span><b>{r.name}</b><small>{r.is_core?"Core role":r.is_default?"Default role":"Custom role"}</small></span><ChevronRight size={15}/></button>)}
          <form className="role-create-form" onSubmit={createRole}><label htmlFor="biztrack-new-role">Create custom role</label><input id="biztrack-new-role" value={newRoleName} onChange={e=>setNewRoleName(e.target.value)} placeholder="e.g. Cashier" minLength={2} maxLength={60} required/><button className="primary" type="submit" disabled={busy||newRoleName.trim().length<2}><Plus size={15}/> Create role</button></form>
        </aside>
        <div className="role-editor">{!selectedRole?<div className="role-empty">No roles found in this workspace.</div>:<>
          <div className="role-editor-heading"><div><div className="eyebrow">{selectedRole.is_core?"CORE ROLE":"CUSTOM ROLE"}</div><h4>{selectedRole.name}</h4></div><span className={"role-tag"+(selectedRoleIsProtected?"":" custom")}>{selectedRoleIsProtected?"Protected core role":"Custom role"}</span></div>
          <p className="role-hint">Permissions granted here combine with every other role assigned to an employee. An explicit employee-level denial always wins.</p>
          {permissionGroups.map(group=><div className="permission-group" key={group.title}><h5>{group.title}</h5><div className="permission-grid">{group.items.map(permission=><label className="permission-toggle" key={permission.permission_key}><span>{permission.description||permission.permission_key}<small>{permission.permission_key}</small></span><input type="checkbox" checked={draftPermissions.includes(permission.permission_key)} onChange={e=>togglePermission(permission.permission_key,e.target.checked)} disabled={busy}/></label>)}</div></div>)}
          <div className="role-save-row"><span>{draftPermissions.length} permissions selected</span><button className="primary" type="button" onClick={saveRolePermissions} disabled={busy}><Check size={15}/> Save permissions</button></div>
          {!selectedRoleIsProtected&&<div className="role-custom-actions"><input aria-label="Rename custom role" value={renameValue} onChange={e=>setRenameValue(e.target.value)} placeholder={selectedRole.name} minLength={2} maxLength={60}/><button type="button" className="subtle-btn" disabled={busy||renameValue.trim().length<2} onClick={renameRole}>Rename</button><button type="button" className="danger-outline" disabled={busy} onClick={archiveRole}><Archive size={14}/> Archive</button></div>}
          <form className="role-custom-actions" onSubmit={duplicateRole}><input aria-label="Duplicate role as" value={duplicateValue} onChange={e=>setDuplicateValue(e.target.value)} placeholder="New role name" minLength={2} maxLength={60}/><button type="submit" className="subtle-btn" disabled={busy||duplicateValue.trim().length<2}><Copy size={14}/> Duplicate role</button></form>
        </>}</div>
      </div>}
      {tab==="employees"&&<div className="role-employee-list"><div className="role-subheading"><b>Employee role assignment</b><span>{members.length} members</span></div><p className="role-hint">Employees can hold multiple roles. Access is the combined set of role permissions, minus explicit individual denials.</p>
        <div className="role-invitations"><div className="role-subheading"><b>Pending invitations</b><span>{invitations.length}</span></div>
          {!invitations.length?<div className="role-empty">No pending invitations.</div>:invitations.map(invitation=><article className="role-employee-card" key={invitation.id}>
            <div className="role-employee-head"><div><b>{invitation.email}</b><small>{invitation.role_name} · expires {new Date(invitation.expires_at).toLocaleDateString()}</small></div><button type="button" className="danger-outline" disabled={busy} onClick={()=>revokeInvitation(invitation)}>Revoke</button></div>
          </article>)}
        </div>
        {!members.length?<div className="role-empty">No employees have joined this workspace yet.</div>:members.map(member=>{const selected=memberDrafts[member.id]||[];return <article className="role-employee-card" key={member.id}>
          <div className="role-employee-head"><div><b>{member.profile?.full_name||"Team member"}</b><small>{member.status} · joined {new Date(member.joined_at).toLocaleDateString()}</small></div><span className="role-tag">{selected.length} roles</span></div>
          <div className="role-assign-grid">{roles.map(r=><label key={r.id} className="role-assign-option"><input type="checkbox" checked={selected.includes(r.id)} onChange={e=>setMemberDrafts(current=>({...current,[member.id]:e.target.checked?[...selected,r.id]:selected.filter(id=>id!==r.id)}))}/>{r.name}</label>)}</div>
          <div className="role-save-row"><span>At least one role required</span><button type="button" className="primary" disabled={busy||!selected.length} onClick={()=>saveMemberRoles(member)}><Check size={15}/> Save assignment</button></div>
          <details className="member-overrides"><summary>Individual permission overrides</summary>
            <p>Choose whether this employee inherits the role result, is explicitly allowed, or is explicitly denied.</p>
            {permissionGroups.map(group=><div className="override-group" key={group.title}><b>{group.title}</b>{group.items.map(permission=><label key={permission.permission_key}><span>{permission.description||permission.permission_key}</span><select value={(memberOverrides[member.id]||{})[permission.permission_key]||"inherit"} disabled={busy} onChange={e=>changeOverride(member,permission.permission_key,e.target.value)}><option value="inherit">Use role permissions</option><option value="allow">Allow</option><option value="deny">Deny</option></select></label>)}</div>)}
          </details>
        </article>})}
      </div>}
      {tab==="audit"&&<div className="role-audit-list"><div className="role-subheading"><b>Access change history</b><span>Latest {audit.length}</span></div><p className="role-hint">Role creation, permission edits, employee role assignments and other sensitive actions are recorded here.</p>
        {!audit.length?<div className="role-empty">No access activity recorded yet.</div>:audit.map(event=><article className="role-audit-item" key={event.id}><div className="role-audit-icon"><ShieldCheck size={16}/></div><div className="role-audit-copy"><b>{event.action.replaceAll("."," ")}</b><small>By {event.actorName} · {event.entity_type}{event.entity_id?" · "+event.entity_id.slice(0,8):""} · {new Date(event.created_at).toLocaleString()}</small><code>{JSON.stringify(event.metadata||{})}</code></div></article>)}
      </div>}
    </>}
    <div className="role-console-footnote"><ShieldCheck size={14}/> Only the workspace Owner can create roles, change role permissions or assign roles. Owner authority comes from ownership, and Developer access is a separate platform role.</div>
  </section>;
}
