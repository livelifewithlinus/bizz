import { biztrackDb } from "./supabase.js";

// Role changes are executed only through owner-checked database RPCs.
export async function createWorkspaceRole(businessId,name,permissionKeys=[]){
  const {data,error}=await biztrackDb().rpc("create_role",{p_business:businessId,p_name:name,p_permission_keys:permissionKeys});
  if(error)throw error;return data;
}
export async function duplicateWorkspaceRole(businessId,roleId,name){
  const {data,error}=await biztrackDb().rpc("duplicate_role",{p_business:businessId,p_role:roleId,p_name:name});
  if(error)throw error;return data;
}
export async function saveWorkspaceRolePermissions(businessId,roleId,permissionKeys){
  const {error}=await biztrackDb().rpc("set_role_permissions",{p_business:businessId,p_role:roleId,p_permission_keys:permissionKeys});
  if(error)throw error;
}
export async function assignWorkspaceMemberRoles(businessId,membershipId,roleIds){
  const {error}=await biztrackDb().rpc("assign_member_roles",{p_business:businessId,p_membership:membershipId,p_role_ids:roleIds});
  if(error)throw error;
}
