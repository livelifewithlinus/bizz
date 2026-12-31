import React, { useCallback, useEffect, useMemo, useState } from "react";
import { Archive, Check, ChevronRight, Clock3, Copy, KeyRound, LayoutDashboard, MailPlus, Plus, RefreshCw, ShieldCheck, UserMinus, UserPlus, Users } from "lucide-react";
import { biztrackDb, createEmployeeInvitation, setStaffPassword, supabaseConfigured } from "./lib/supabase.js";
import {
  CORE_ROLES,
  loadLocalRoleSnapshot,
  createLocalRole,
  duplicateLocalRole,
  renameLocalRole,
  archiveLocalRole,
  setLocalRolePermissions,
  addLocalMember,
  assignLocalMemberRoles,
  setLocalMemberStatus,
  setLocalMemberPermission,
  removeLocalMember,
} from "./lib/localRoles.js";
import { buildRolesDashboard, groupPermissionsByCategory } from "./lib/rolesDashboard.js";
import RolesDashboard from "./RolesDashboard.jsx";
import "./role-management.css";

const TABS = [
  ["dashboard", "Dashboard", LayoutDashboard],
  ["roles", "Roles", ShieldCheck],
  ["employees", "Employee assignments", Users],
  ["audit", "Audit history", Clock3],
];
const errorMessage = error => error?.message || "The change could not be saved. Please try again.";
const isProtectedRole = role => Boolean(role && (role.is_core || role.is_default));
const PASSWORD_LETTERS = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz";
const PASSWORD_DIGITS = "23456789";
const PASSWORD_CHARS = PASSWORD_LETTERS + PASSWORD_DIGITS;

function generatePassword(length = 14) {
  const bytes = crypto.getRandomValues(new Uint32Array(length + 2));
  const chars = [PASSWORD_LETTERS[bytes[0] % PASSWORD_LETTERS.length], PASSWORD_DIGITS[bytes[1] % PASSWORD_DIGITS.length]];
  for (let i = 2; i < length; i++) chars.push(PASSWORD_CHARS[bytes[i] % PASSWORD_CHARS.length]);
  for (let i = chars.length - 1; i > 0; i--) {
    const j = bytes[i] % (i + 1);
    [chars[i], chars[j]] = [chars[j], chars[i]];
  }
  return chars.join("");
}

function passwordProblem(password, confirm) {
  if (password.length < 8) return "Use at least 8 characters.";
  if (password.length > 72) return "Use 72 characters or fewer.";
  if (!/[A-Za-z]/.test(password) || !/[0-9]/.test(password)) return "Include at least one letter and one number.";
  if (password !== confirm) return "The passwords do not match.";
  return "";
}

async function loadCloudSnapshot(businessId) {
  const db=biztrackDb();
  const results=await Promise.all([
    db.from("roles").select("id,name,is_default,is_core,is_archived,created_at").eq("business_id",businessId).eq("is_archived",false).order("is_core",{ascending:false}).order("name"),
    db.from("permissions").select("id,permission_key,description,category").order("permission_key"),
    db.from("role_permissions").select("role_id,permission_id"),
    db.from("memberships").select("id,user_id,role_id,status,joined_at").eq("business_id",businessId).neq("status","removed").order("joined_at"),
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
  const links=linkResult.data||[], profileMap=new Map((profileResult.data||[]).map(p=>[p.id,p]));
  const nextMembers=memberRows.map(m=>({...m,profile:profileMap.get(m.user_id),roleIds:links.filter(x=>x.membership_id===m.id).map(x=>x.role_id).length?links.filter(x=>x.membership_id===m.id).map(x=>x.role_id):[m.role_id]}));
  const permissionKeyMap=new Map((results[1].data||[]).map(p=>[p.id,p.permission_key]));
  const memberOverrides={};
  for(const row of overrideResult.data||[]){
    memberOverrides[row.membership_id]=memberOverrides[row.membership_id]||{};
    memberOverrides[row.membership_id][permissionKeyMap.get(row.permission_id)]=row.granted?"allow":"deny";
  }
  const cloudRoles=results[0].data||[], cloudPermissions=results[1].data||[];
  // Ownership is derived on the server, so the cloud console mirrors the local
  // Owner role card to keep both modes showing the same role set.
  const ownerRole={id:"core-owner",name:"Owner",is_core:true,is_default:false,is_owner:true,is_archived:false};
  const ownerLinks=cloudPermissions.map(permission=>({role_id:ownerRole.id,permission_id:permission.id}));
  return {
    roles: [ownerRole,...cloudRoles],
    permissions: cloudPermissions,
    rolePermissions: [...ownerLinks,...(results[2].data||[])],
    members: nextMembers,
    memberOverrides,
    audit: (results[4].data||[]).map(event=>({...event,actorName:profileMap.get(event.actor_id)?.full_name||"Workspace system"})),
    invitations: invitationResult.data||[],
  };
}

export default function RoleManagement({ businessId, ownerName, ownerEmail }) {
  const localMode = !supabaseConfigured || !businessId;
  const [tab,setTab] = useState("dashboard"), [roles,setRoles] = useState([]), [permissions,setPermissions] = useState([]);
  const [rolePermissionIds,setRolePermissionIds] = useState([]), [members,setMembers] = useState([]), [audit,setAudit] = useState([]), [memberOverrides,setMemberOverrides] = useState({}), [invitations,setInvitations] = useState([]);
  const [selectedRoleId,setSelectedRoleId] = useState(""), [draftPermissions,setDraftPermissions] = useState([]);
  const [newRoleName,setNewRoleName] = useState(""), [renameValue,setRenameValue] = useState(""), [duplicateValue,setDuplicateValue] = useState("");
  const [newMemberName,setNewMemberName] = useState(""), [newMemberRoleId,setNewMemberRoleId] = useState("");
  const [inviteEmail,setInviteEmail] = useState(""), [inviteRoleId,setInviteRoleId] = useState("");
  const [employeeFilter,setEmployeeFilter] = useState(null);
  const [memberDrafts,setMemberDrafts] = useState({}), [busy,setBusy] = useState(false), [loading,setLoading] = useState(true);
  const [notice,setNotice] = useState(""), [error,setError] = useState("");
  const [passwordMemberId,setPasswordMemberId] = useState(""), [passwordDraft,setPasswordDraft] = useState({password:"",confirm:""}), [revealPassword,setRevealPassword] = useState(false);
  const [passwordShare,setPasswordShare] = useState(null), [copiedPassword,setCopiedPassword] = useState(false);

  const load = useCallback(async () => {
    if (!localMode && !businessId) return;
    setLoading(true); setError("");
    try {
      const snapshot = localMode ? loadLocalRoleSnapshot() : await loadCloudSnapshot(businessId);
      setInvitations(snapshot.invitations);
      setRoles(snapshot.roles); setPermissions(snapshot.permissions); setRolePermissionIds(snapshot.rolePermissions);
      setMembers(snapshot.members); setMemberOverrides(snapshot.memberOverrides); setAudit(snapshot.audit);
      setMemberDrafts(Object.fromEntries(snapshot.members.map(m=>[m.id,m.roleIds])));
      const assignableRoles = snapshot.roles.filter(role => !role.is_owner);
      setNewMemberRoleId(current => assignableRoles.some(role => role.id === current) ? current : (assignableRoles[0]?.id || ""));
      setInviteRoleId(current => assignableRoles.some(role => role.id === current) ? current : (assignableRoles[0]?.id || ""));
      setSelectedRoleId(current => snapshot.roles.some(r=>r.id===current) ? current : (snapshot.roles.find(role => !role.is_owner)?.id || snapshot.roles[0]?.id || ""));
    } catch(e) { setError(errorMessage(e)); }
    finally { setLoading(false); }
  },[businessId, localMode]);

  useEffect(()=>{load()},[load]);
  const selectedRole=roles.find(r=>r.id===selectedRoleId);
  const selectedRoleIsProtected=isProtectedRole(selectedRole);
  const assignableRoles=useMemo(()=>roles.filter(role=>!role.is_owner),[roles]);
  const currentRoleKeys=useMemo(()=>{
    const ids=new Set(rolePermissionIds.filter(x=>x.role_id===selectedRoleId).map(x=>x.permission_id));
    return permissions.filter(p=>ids.has(p.id)).map(p=>p.permission_key);
  },[permissions,rolePermissionIds,selectedRoleId]);
  const permissionGroups=useMemo(()=>groupPermissionsByCategory(permissions),[permissions]);
  const dashboard=useMemo(()=>buildRolesDashboard({
    roles, permissions, rolePermissions: rolePermissionIds, members, memberOverrides, invitations, audit,
    owner: { name: ownerName || "Workspace owner", email: ownerEmail || "" },
  }),[roles,permissions,rolePermissionIds,members,memberOverrides,invitations,audit,ownerName,ownerEmail]);
  useEffect(()=>{setDraftPermissions(currentRoleKeys)},[currentRoleKeys]);
  useEffect(()=>{setRenameValue(selectedRole?.name||"")},[selectedRoleId,selectedRole?.name]);
  useEffect(()=>{setDuplicateValue(selectedRole?`${selectedRole.name} copy`:"")},[selectedRoleId,selectedRole?.name]);

  function clearMessages(){
    setError("");setNotice("");
    setPasswordMemberId("");setPasswordDraft({password:"",confirm:""});setRevealPassword(false);setPasswordShare(null);setCopiedPassword(false);
  }
  function goTab(next){setTab(next);setEmployeeFilter(null);clearMessages()}
  function openRole(roleId){
    if(roleId&&roles.some(role=>role.id===roleId))setSelectedRoleId(roleId);
    setEmployeeFilter(null);setTab("roles");clearMessages();
  }
  function openRoles(){goTab("roles")}
  function openEmployees(filter=null){
    if(filter?.kind==="role"&&assignableRoles.some(role=>role.id===filter.roleId))setInviteRoleId(filter.roleId);
    setEmployeeFilter(filter);setTab("employees");clearMessages();
  }
  function openAudit(){goTab("audit")}

  async function rpc(name,args){
    const {data,error:e}=await biztrackDb().rpc(name,args);
    if(e)throw e;
    return data;
  }
  async function saveRolePermissions(){
    if(!selectedRole||selectedRole.is_owner)return;
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)setLocalRolePermissions(selectedRoleId,draftPermissions);
      else await rpc("set_role_permissions",{p_business:businessId,p_role:selectedRoleId,p_permission_keys:draftPermissions});
      setNotice("Role permissions saved. Changes take effect immediately.");
      await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function createRole(event){
    event.preventDefault();setBusy(true);setError("");setNotice("");
    try{
      const id=localMode?createLocalRole(newRoleName.trim()):await rpc("create_role",{p_business:businessId,p_name:newRoleName.trim(),p_permission_keys:[]});
      setNewRoleName("");await load();setSelectedRoleId(id);
      setNotice("Custom role created with no permissions. Configure its access before assigning it.");
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function duplicateRole(event){
    event.preventDefault();if(!selectedRole)return;
    setBusy(true);setError("");setNotice("");
    try{
      let id;
      if(localMode)id=duplicateLocalRole(selectedRole.id,duplicateValue.trim());
      else if(selectedRole.is_owner)id=await rpc("create_role",{p_business:businessId,p_name:duplicateValue.trim(),p_permission_keys:permissions.map(permission=>permission.permission_key)});
      else id=await rpc("duplicate_role",{p_business:businessId,p_role:selectedRole.id,p_name:duplicateValue.trim()});
      await load();setSelectedRoleId(id);setNotice("Role duplicated with the same permissions.");
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function renameRole(){
    if(!selectedRole||selectedRoleIsProtected)return;
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)renameLocalRole(selectedRole.id,renameValue.trim());
      else await rpc("rename_role",{p_business:businessId,p_role:selectedRole.id,p_name:renameValue.trim()});
      setNotice("Role renamed.");await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function archiveRole(){
    if(!selectedRole||selectedRoleIsProtected)return;
    if(!window.confirm("Archive this custom role? It must have no active employee assignments or pending invitations."))return;
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)archiveLocalRole(selectedRole.id);
      else await rpc("archive_role",{p_business:businessId,p_role:selectedRole.id});
      setNotice("Custom role archived.");await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function revokeInvitation(invitation){
    if(!window.confirm(`Revoke the pending invitation for ${invitation.email}?`))return;
    setBusy(true);setError("");setNotice("");
    try{await rpc("revoke_invitation",{p_invitation:invitation.id});setNotice("Invitation revoked.");await load()}
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function sendInvitation(event){
    event.preventDefault();
    const email=inviteEmail.trim().toLowerCase();
    const roleId=inviteRoleId||assignableRoles[0]?.id;
    if(!email||!roleId)return;
    setBusy(true);setError("");setNotice("");
    try{
      await createEmployeeInvitation(businessId,email,roleId);
      const roleLabel=roles.find(role=>role.id===roleId)?.name||"employee role";
      setInviteEmail("");
      setNotice(`Invitation email sent to ${email} as ${roleLabel}. The one-time link expires in 7 days.`);
      await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function addEmployee(event){
    event.preventDefault();
    if(newMemberName.trim().length<2)return;
    setBusy(true);setError("");setNotice("");
    try{
      addLocalMember(newMemberName.trim(),[newMemberRoleId||assignableRoles[0]?.id]);
      setNewMemberName("");await load();setNotice("Employee added to the staff roster.");
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function saveMemberRoles(member){
    const selected=memberDrafts[member.id]||[];
    if(!selected.length){setError("Each employee must have at least one role.");return}
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)assignLocalMemberRoles(member.id,selected);
      else await rpc("assign_member_roles",{p_business:businessId,p_membership:member.id,p_role_ids:selected});
      setNotice("Roles updated for "+(member.profile?.full_name||"employee")+".");await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function changeMemberStatus(member){
    const next=member.status==="active"?"suspended":"active";
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)setLocalMemberStatus(member.id,next);
      else await rpc("set_member_status",{p_business:businessId,p_membership:member.id,p_status:next});
      setNotice(next==="suspended"?"Employee suspended. They lose workspace access until reactivated.":"Employee reactivated.");
      await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function removeMember(member){
    const name=member.profile?.full_name||"this employee";
    if(!window.confirm(localMode?`Remove ${name} from the staff roster?`:`Remove ${name} from this workspace? Their access ends immediately.`))return;
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)removeLocalMember(member.id);
      else await rpc("set_member_status",{p_business:businessId,p_membership:member.id,p_status:"removed"});
      setNotice("Employee removed from the workspace.");
      await load();
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  function openPasswordForm(member){
    if(passwordMemberId===member.id){clearMessages();return}
    clearMessages();
    setPasswordMemberId(member.id);
  }
  function generateDraftPassword(){
    const password=generatePassword();
    setError("");setNotice("");
    setPasswordDraft({password,confirm:password});
    setRevealPassword(true);
  }
  async function savePassword(event,member){
    event.preventDefault();
    const {password,confirm}=passwordDraft;
    const problem=passwordProblem(password,confirm);
    if(problem){setError(problem);return}
    clearMessages();
    setBusy(true);
    try{
      await setStaffPassword(businessId,member.id,password);
      const name=member.profile?.full_name||"employee";
      await load();
      setNotice(`Password updated for ${name}.`);
      setPasswordShare({name,password});
    }
    catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }
  async function copySharedPassword(){
    if(!passwordShare)return;
    try{
      await navigator.clipboard.writeText(passwordShare.password);
      setCopiedPassword(true);
      window.setTimeout(()=>setCopiedPassword(false),2000);
    }catch{
      setError("Copy failed. Select the password and copy it manually.");
    }
  }
  function togglePermission(key,enabled){setDraftPermissions(current=>enabled?[...new Set([...current,key])]:current.filter(x=>x!==key))}
  async function changeOverride(member,key,value){
    setBusy(true);setError("");setNotice("");
    try{
      if(localMode)setLocalMemberPermission(member.id,key,value);
      else if(value==="inherit")await rpc("clear_member_permission",{p_business:businessId,p_membership:member.id,p_permission:key});
      else await rpc("set_member_permission",{p_business:businessId,p_membership:member.id,p_permission:key,p_granted:value==="allow"});
      setNotice("Individual permission override updated.");await load();
    }catch(e){setError(errorMessage(e))}finally{setBusy(false)}
  }

  const visibleMembers=useMemo(()=>{
    if(!employeeFilter)return members;
    if(employeeFilter.kind==="role")return members.filter(member=>(member.roleIds||[]).includes(employeeFilter.roleId));
    if(employeeFilter.kind==="status")return members.filter(member=>member.status===employeeFilter.status);
    if(employeeFilter.kind==="overrides")return members.filter(member=>Object.keys(memberOverrides[member.id]||{}).length>0);
    return members;
  },[members,employeeFilter,memberOverrides]);
  const employeeFilterLabel=!employeeFilter?"":employeeFilter.kind==="role"
    ? `Role · ${roles.find(role=>role.id===employeeFilter.roleId)?.name||"selected role"}`
    : employeeFilter.kind==="status"
      ? `Status · ${employeeFilter.status}`
      : "Has individual overrides";
  const inviteRole=assignableRoles.find(role=>role.id===inviteRoleId);
  const inviteRolePermissionCount=inviteRole?dashboard.roles.find(role=>role.id===inviteRole.id)?.permissionCount||0:0;

  return <section className="role-console" aria-label="Roles and permissions">
    <div className="role-console-heading"><div><div className="eyebrow">OWNER ACCESS CONTROL</div><h3>Roles &amp; permissions</h3><p>See who has access at a glance, shape role templates and review every access change.</p></div><button className="subtle-btn" type="button" onClick={load} disabled={loading||busy}><RefreshCw size={14}/> Refresh</button></div>
    <nav className="role-tabs" aria-label="Access management sections">
      {TABS.map(([key,label,Icon])=><button type="button" key={key} className={tab===key?"active":""} aria-current={tab===key?"page":undefined} onClick={()=>goTab(key)}><Icon size={15}/> {label}</button>)}
    </nav>
    {error&&<div className="role-message error" role="alert">{error}</div>}
    {notice&&<div className="role-message success" role="status">{notice}</div>}
    {passwordShare&&<div className="role-share-card" role="status">
      <div><b>New password for {passwordShare.name}</b><small>Copy it now and hand it over privately. It disappears when you dismiss this message and is never saved in this console.</small><code>{passwordShare.password}</code></div>
      <div className="role-share-actions"><button type="button" className="primary" onClick={copySharedPassword}>{copiedPassword?<Check size={14}/>:<Copy size={14}/>} {copiedPassword?"Copied":"Copy password"}</button><button type="button" className="subtle-btn" onClick={()=>{setPasswordShare(null);setCopiedPassword(false)}}>Dismiss</button></div>
    </div>}
    {loading?<div className="role-empty">Loading workspace access settings…</div>:<>
      {tab==="dashboard"&&<RolesDashboard model={dashboard} localMode={localMode} onOpenRole={openRole} onOpenRoles={openRoles} onOpenEmployees={openEmployees} onOpenAudit={openAudit}/>}
      {tab==="roles"&&<>
        <div className="core-role-strip" aria-label="Core roles">
          {CORE_ROLES.map(core=><article className="core-role-card" key={core.code}>
            <div><b>{core.name}</b><span>{core.scope==="platform"?"Platform role":core.assignable?"Core employee role":"Workspace authority"}</span></div>
            <p>{core.summary}</p>
          </article>)}
        </div>
        <div className="role-layout">
        <aside className="role-list-panel"><div className="role-subheading"><b>Workspace roles</b><span>{roles.length}</span></div>
          {roles.map(r=><button type="button" key={r.id} className={"role-list-item"+(selectedRoleId===r.id?" selected":"")} onClick={()=>{setSelectedRoleId(r.id);clearMessages()}}><span><b>{r.name}</b><small>{r.is_owner?"Core role · from ownership":r.is_core?"Core role":r.is_default?"Default role":"Custom role"}</small></span><ChevronRight size={15}/></button>)}
          <form className="role-create-form" onSubmit={createRole}><label htmlFor="biztrack-new-role">Create custom role</label><input id="biztrack-new-role" value={newRoleName} onChange={e=>setNewRoleName(e.target.value)} placeholder="e.g. Cashier" minLength={2} maxLength={60} required/><button className="primary" type="submit" disabled={busy||newRoleName.trim().length<2}><Plus size={15}/> Create role</button></form>
        </aside>
        <div className="role-editor">{!selectedRole?<div className="role-empty">No roles found in this workspace.</div>:<>
          <div className="role-editor-heading"><div><div className="eyebrow">{selectedRole.is_owner?"OWNER AUTHORITY":selectedRole.is_core?"CORE ROLE":"CUSTOM ROLE"}</div><h4>{selectedRole.name}</h4></div><span className={"role-tag"+(selectedRoleIsProtected?"":" custom")}>{selectedRole.is_owner?"Derived from ownership":selectedRoleIsProtected?"Protected core role":"Custom role"}</span></div>
          <p className="role-hint">{selectedRole.is_owner?"Owner authority comes from workspace ownership, always includes every permission and cannot be edited, renamed or archived.":"Permissions granted here combine with every other role assigned to an employee. An explicit employee-level denial always wins."}</p>
          {permissionGroups.map(group=><div className="permission-group" key={group.title}><h5>{group.title}</h5><div className="permission-grid">{group.items.map(permission=><label className="permission-toggle" key={permission.permission_key}><span>{permission.description||permission.permission_key}<small>{permission.permission_key}</small></span><input type="checkbox" checked={draftPermissions.includes(permission.permission_key)} onChange={e=>togglePermission(permission.permission_key,e.target.checked)} disabled={busy||selectedRole.is_owner}/></label>)}</div></div>)}
          {selectedRole.is_owner?<div className="role-save-row"><span>Owner authority always includes all {permissions.length} permissions and cannot be edited.</span></div>:<div className="role-save-row"><span>{draftPermissions.length} permissions selected</span><button className="primary" type="button" onClick={saveRolePermissions} disabled={busy}><Check size={15}/> Save permissions</button></div>}
          {!selectedRoleIsProtected&&<div className="role-custom-actions"><input aria-label="Rename custom role" value={renameValue} onChange={e=>setRenameValue(e.target.value)} placeholder={selectedRole.name} minLength={2} maxLength={60}/><button type="button" className="subtle-btn" disabled={busy||renameValue.trim().length<2} onClick={renameRole}>Rename</button><button type="button" className="danger-outline" disabled={busy} onClick={archiveRole}><Archive size={14}/> Archive</button></div>}
          <form className="role-custom-actions" onSubmit={duplicateRole}><input aria-label="Duplicate role as" value={duplicateValue} onChange={e=>setDuplicateValue(e.target.value)} placeholder="New role name" minLength={2} maxLength={60}/><button type="submit" className="subtle-btn" disabled={busy||duplicateValue.trim().length<2}><Copy size={14}/> Duplicate role</button></form>
        </>}</div>
        </div>
      </>}
      {tab==="employees"&&<div className="role-employee-list"><div className="role-subheading"><b>Employee role assignment</b><span>{members.length} {members.length===1?"member":"members"}</span></div><p className="role-hint">Employees can hold multiple roles. Access is the combined set of role permissions, minus explicit individual denials.</p>
        {!localMode&&<>
          <form className="role-local-add" onSubmit={sendInvitation}>
            <div><label htmlFor="biztrack-invite-email">Invite an employee</label><input id="biztrack-invite-email" type="email" autoComplete="off" value={inviteEmail} onChange={e=>setInviteEmail(e.target.value)} placeholder="Employee email address" required/></div>
            <div><label htmlFor="biztrack-invite-role">Workspace role</label><select id="biztrack-invite-role" value={inviteRoleId} onChange={e=>setInviteRoleId(e.target.value)} disabled={!assignableRoles.length}>{assignableRoles.map(r=><option key={r.id} value={r.id}>{r.name}</option>)}</select></div>
            <button className="primary" type="submit" disabled={busy||!inviteEmail.trim()||!inviteRoleId}><MailPlus size={15}/> Create invitation</button>
          </form>
          {inviteRole&&<p className="role-invite-hint">The invitation gives <b>{inviteRole.name}</b> access with <b>{inviteRolePermissionCount}</b> {inviteRolePermissionCount===1?"permission":"permissions"}. The employee signs in with a one-time email link.</p>}
        </>}
        {localMode&&<form className="role-local-add" onSubmit={addEmployee}>
          <div><label htmlFor="biztrack-staff-name">Add an employee</label><input id="biztrack-staff-name" value={newMemberName} onChange={e=>setNewMemberName(e.target.value)} placeholder="e.g. Amina Wanjiru" minLength={2} maxLength={80} required/></div>
          <div><label htmlFor="biztrack-staff-role">Starting role</label><select id="biztrack-staff-role" value={newMemberRoleId} onChange={e=>setNewMemberRoleId(e.target.value)}>{assignableRoles.map(r=><option key={r.id} value={r.id}>{r.name}</option>)}</select></div>
          <button className="primary" type="submit" disabled={busy||newMemberName.trim().length<2}><UserPlus size={15}/> Add employee</button>
        </form>}
        <article className="role-employee-card owner-card">
          <div className="role-employee-head">
            <div><b>{localMode?"Workspace owner":(ownerName||"Workspace owner")}</b><small>{localMode?"Local account":(ownerEmail||"Owner")} · Business owner</small></div>
            <span className="role-tag owner-tag">Owner authority</span>
          </div>
          <p className="role-hint">Ownership is held on the business itself. The Owner always has every permission, cannot be suspended and is not an assignable role.</p>
        </article>
        {!localMode&&<div className="role-invitations"><div className="role-subheading"><b>Pending invitations</b><span>{invitations.length}</span></div>
          {!invitations.length?<div className="role-empty">No pending invitations.</div>:invitations.map(invitation=><article className="role-employee-card" key={invitation.id}>
            <div className="role-employee-head"><div><b>{invitation.email}</b><small>{invitation.role_name} · expires {new Date(invitation.expires_at).toLocaleDateString()}</small></div><button type="button" className="danger-outline" disabled={busy} onClick={()=>revokeInvitation(invitation)}>Revoke</button></div>
          </article>)}
        </div>}
        {employeeFilter&&<div className="role-filter-bar"><span>Showing: <b>{employeeFilterLabel}</b></span><button type="button" className="subtle-btn" onClick={()=>setEmployeeFilter(null)}>Clear filter</button></div>}
        {!visibleMembers.length?<div className="role-empty">{employeeFilter?"No employees match this filter.":localMode?"No employees on the local staff roster yet.":"No employees have joined this workspace yet."}</div>:visibleMembers.map(member=>{const selected=memberDrafts[member.id]||[];const selectedRoles=selected.map(id=>roles.find(role=>role.id===id)).filter(Boolean);return <article className={"role-employee-card"+(member.status==="suspended"?" suspended":"")} key={member.id}>
          <div className="role-employee-head"><div><b>{member.profile?.full_name||"Team member"}</b><small>{member.status} · joined {new Date(member.joined_at).toLocaleDateString()}</small></div><div className="role-employee-actions"><span className="role-tag">{selectedRoles.length?selectedRoles.map(role=>role.name).join(" + "):"No role"}</span>{member.status==="active"&&<button type="button" className="subtle-btn" disabled={busy} onClick={()=>changeMemberStatus(member)}>Suspend</button>}{member.status==="suspended"&&<button type="button" className="subtle-btn" disabled={busy} onClick={()=>changeMemberStatus(member)}>Reactivate</button>}{!localMode&&<button type="button" className="subtle-btn" disabled={busy} aria-expanded={passwordMemberId===member.id} aria-controls={`biztrack-password-${member.id}`} onClick={()=>openPasswordForm(member)}><KeyRound size={14}/> Password</button>}<button type="button" className="danger-outline" disabled={busy} onClick={()=>removeMember(member)}><UserMinus size={14}/> Remove</button></div></div>
          <div className="role-assign-grid">{assignableRoles.map(r=><label key={r.id} className="role-assign-option"><input type="checkbox" checked={selected.includes(r.id)} onChange={e=>setMemberDrafts(current=>({...current,[member.id]:e.target.checked?[...selected,r.id]:selected.filter(id=>id!==r.id)}))}/>{r.name}</label>)}</div>
          <div className="role-save-row"><span>At least one role required</span><button type="button" className="primary" disabled={busy||!selected.length} onClick={()=>saveMemberRoles(member)}><Check size={15}/> Save assignment</button></div>
          {!localMode&&passwordMemberId===member.id&&<form id={`biztrack-password-${member.id}`} className="member-password" onSubmit={event=>savePassword(event,member)}>
            <div className="member-password-head"><b>Set a new password</b><small>{member.profile?.full_name||"This employee"} keeps the same role and access, but signs in with this new password from now on.</small></div>
            <div className="member-password-fields">
              <div><label htmlFor={`biztrack-pw-${member.id}`}>New password</label><input id={`biztrack-pw-${member.id}`} type={revealPassword?"text":"password"} autoComplete="new-password" value={passwordDraft.password} onChange={event=>setPasswordDraft(current=>({...current,password:event.target.value}))} placeholder="At least 8 characters" minLength={8} maxLength={72} required aria-describedby={`biztrack-pw-hint-${member.id}`}/></div>
              <div><label htmlFor={`biztrack-pw-confirm-${member.id}`}>Confirm password</label><input id={`biztrack-pw-confirm-${member.id}`} type={revealPassword?"text":"password"} autoComplete="new-password" value={passwordDraft.confirm} onChange={event=>setPasswordDraft(current=>({...current,confirm:event.target.value}))} placeholder="Repeat the password" minLength={8} maxLength={72} required/></div>
            </div>
            <p className="member-password-hint" id={`biztrack-pw-hint-${member.id}`}>Use 8 to 72 characters with at least one letter and one number. Only the workspace Owner can change staff passwords.</p>
            <div className="member-password-actions">
              <button type="button" className="subtle-btn" disabled={busy} onClick={generateDraftPassword}><RefreshCw size={13}/> Generate password</button>
              <button type="button" className="subtle-btn" disabled={busy} aria-pressed={revealPassword} onClick={()=>setRevealPassword(current=>!current)}>{revealPassword?"Hide":"Show"} password</button>
              <button type="submit" className="primary" disabled={busy||!passwordDraft.password||!passwordDraft.confirm}><KeyRound size={14}/> Save password</button>
            </div>
          </form>}
          <details className="member-overrides" key={employeeFilter?.kind==="overrides"?"open":"closed"} open={employeeFilter?.kind==="overrides"||undefined}><summary>Individual permission overrides</summary>
            <p>Choose whether this employee inherits the role result, is explicitly allowed, or is explicitly denied.</p>
            {permissionGroups.map(group=><div className="override-group" key={group.title}><b>{group.title}</b>{group.items.map(permission=><label key={permission.permission_key}><span>{permission.description||permission.permission_key}</span><select value={(memberOverrides[member.id]||{})[permission.permission_key]||"inherit"} disabled={busy} onChange={e=>changeOverride(member,permission.permission_key,e.target.value)}><option value="inherit">Use role permissions</option><option value="allow">Allow</option><option value="deny">Deny</option></select></label>)}</div>)}
          </details>
        </article>})}
      </div>}
      {tab==="audit"&&<div className="role-audit-list"><div className="role-subheading"><b>Access change history</b><span>Latest {audit.length}</span></div><p className="role-hint">Role creation, permission edits, employee role assignments and other sensitive actions are recorded here.</p>
        {!audit.length?<div className="role-empty">No access activity recorded yet.</div>:audit.map(event=><article className="role-audit-item" key={event.id}><div className="role-audit-icon"><ShieldCheck size={16}/></div><div className="role-audit-copy"><b>{event.action.replaceAll("."," ")}</b><small>By {event.actorName} · {event.entity_type}{event.entity_id?" · "+event.entity_id.slice(0,8):""} · {new Date(event.created_at).toLocaleString()}</small><code>{JSON.stringify(event.metadata||{})}</code></div></article>)}
      </div>}
    </>}
    <div className="role-console-footnote"><ShieldCheck size={14}/> {localMode?"Local mode saves roles and the staff roster on this device only. Employee sign-in, invitations and server-enforced permissions activate when this workspace is connected to the cloud.":"Only the workspace Owner can create roles, change role permissions or assign roles. Owner authority comes from ownership, and Developer access is a separate platform role."}</div>
  </section>;
}
