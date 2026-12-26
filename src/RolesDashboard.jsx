import React from "react";
import { AlertTriangle, ArrowRight, CheckCircle2, Info, ShieldCheck } from "lucide-react";

const KIND_LABEL = { owner: "Owner", core: "Core role", custom: "Custom role" };
const KIND_NOTE = {
  owner: "Every permission, derived from ownership",
  core: "Protected default employee role",
  custom: "Custom role template",
};

function initials(name) {
  const letters = String(name || "").trim().split(/\s+/).slice(0, 2).map(part => part[0]?.toUpperCase() || "").join("");
  return letters || "?";
}

function coverageTone(granted, total) {
  if (!total || !granted) return "cov-0";
  const ratio = granted / total;
  if (ratio <= 0.34) return "cov-1";
  if (ratio <= 0.67) return "cov-2";
  return "cov-3";
}

function whenLabel(value) {
  const date = new Date(value);
  if (Number.isNaN(date.getTime())) return "";
  return date.toLocaleString("en-KE", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
}

export default function RolesDashboard({ model, localMode, onOpenRole, onOpenRoles, onOpenEmployees, onOpenAudit }) {
  const { summary, roles, categories, attention, recentAudit } = model;

  function openAttention(action) {
    if (!action) return onOpenAudit();
    if (action.tab === "roles") return action.roleId ? onOpenRole(action.roleId) : onOpenRoles();
    if (action.tab === "employees") return onOpenEmployees(action.filter || null);
    return onOpenAudit();
  }

  return (
    <div className="roles-dash">
      <div className="dash-metrics" role="group" aria-label="Access overview">
        <button type="button" className="dash-metric" onClick={() => onOpenEmployees(null)}>
          <span className="dash-metric-label">Active staff</span>
          <strong>{summary.activeMembers}<small> / {summary.totalMembers}</small></strong>
          <span className="dash-metric-note">{summary.suspendedMembers ? `${summary.suspendedMembers} suspended` : "No suspensions"}</span>
        </button>
        <button type="button" className="dash-metric" onClick={onOpenRoles}>
          <span className="dash-metric-label">Workspace roles</span>
          <strong>{summary.roleCount}<small> roles</small></strong>
          <span className="dash-metric-note">{summary.customRoleCount ? `${summary.customRoleCount} custom · ${summary.coreRoleCount + 1} core` : `No custom roles · ${summary.coreRoleCount + 1} core`}</span>
        </button>
        <button type="button" className="dash-metric" onClick={() => onOpenEmployees({ kind: "overrides" })}>
          <span className="dash-metric-label">Individual overrides</span>
          <strong>{summary.overrideCount}</strong>
          <span className="dash-metric-note">{summary.overrideCount ? `${summary.allowOverrides} allow · ${summary.denyOverrides} deny` : "Everyone inherits from roles"}</span>
        </button>
        <button type="button" className="dash-metric" onClick={() => onOpenEmployees(null)}>
          <span className="dash-metric-label">Pending invitations</span>
          <strong>{summary.pendingInvitations}</strong>
          <span className="dash-metric-note">{localMode ? "Invitations need cloud sync" : summary.expiringInvitations ? `${summary.expiringInvitations} expiring within 48h` : "None expiring soon"}</span>
        </button>
      </div>

      <div className="dash-grid">
        <section className="dash-panel" aria-labelledby="dash-roles-title">
          <div className="dash-panel-head">
            <div><h4 id="dash-roles-title">Roles at a glance</h4><p>Who holds each role and how much access it carries.</p></div>
            <button type="button" className="dash-link" onClick={onOpenRoles}>Manage roles <ArrowRight size={13}/></button>
          </div>
          <div className="dash-role-list">
            {roles.map(role => (
              <article className={`dash-role-card ${role.kind}`} key={role.id}>
                <div className="dash-role-main">
                  <span className={`dash-kind ${role.kind}`}>{KIND_LABEL[role.kind]}</span>
                  <h5>{role.name}</h5>
                  <p>{KIND_NOTE[role.kind]}</p>
                </div>
                <div className="dash-role-figures">
                  <div><b>{role.permissionCount}</b><small>of {summary.permissionTotal} permissions</small></div>
                  <div><b>{role.memberCount}</b><small>{role.memberCount === 1 ? "member" : "members"}</small></div>
                </div>
                <div className="dash-role-foot">
                  <div className="dash-people">
                    {role.memberCount ? (
                      <>
                        {role.members.slice(0, 4).map(member => (
                          <span className="dash-person" key={member.id}>
                            <i aria-hidden="true">{initials(member.name)}</i>{member.name}
                          </span>
                        ))}
                        {role.memberCount > 4 && <span className="dash-person-more">+{role.memberCount - 4} more</span>}
                      </>
                    ) : <span className="dash-unassigned">Not assigned to anyone yet</span>}
                  </div>
                  <div className="dash-role-actions">
                    <button type="button" className="subtle-btn" onClick={() => onOpenRole(role.id)}>{role.kind === "owner" ? "View permissions" : "Edit permissions"}</button>
                    {role.kind !== "owner" && (
                      <button type="button" className="dash-link" onClick={() => onOpenEmployees({ kind: "role", roleId: role.id })}>
                        {role.memberCount ? "View staff" : "Assign staff"} <ArrowRight size={13}/>
                      </button>
                    )}
                  </div>
                </div>
              </article>
            ))}
          </div>
        </section>

        <div className="dash-side">
          <section className="dash-panel" aria-labelledby="dash-attention-title">
            <div className="dash-panel-head">
              <div><h4 id="dash-attention-title">Needs attention</h4><p>Access gaps worth checking.</p></div>
            </div>
            {attention.length ? (
              <ul className="dash-attention-list">
                {attention.map(item => (
                  <li className={`dash-attention-item ${item.tone}`} key={item.id}>
                    <span className="dash-attention-icon" aria-hidden="true">{item.tone === "warning" ? <AlertTriangle size={15}/> : <Info size={15}/>}</span>
                    <div>
                      <b>{item.title}</b>
                      <p>{item.detail}</p>
                      <button type="button" className="dash-link" onClick={() => openAttention(item.action)}>{item.cta} <ArrowRight size={13}/></button>
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <div className="dash-clear">
                <span className="dash-clear-icon" aria-hidden="true"><CheckCircle2 size={17}/></span>
                <div><b>No access issues found</b><p>Every custom role is in use and staff access matches their roles.</p></div>
              </div>
            )}
          </section>

          <section className="dash-panel" aria-labelledby="dash-activity-title">
            <div className="dash-panel-head">
              <div><h4 id="dash-activity-title">Recent access changes</h4><p>The latest role and staff edits.</p></div>
              <button type="button" className="dash-link" onClick={onOpenAudit}>Audit history <ArrowRight size={13}/></button>
            </div>
            {recentAudit.length ? (
              <ol className="dash-activity">
                {recentAudit.map(event => (
                  <li key={event.id}>
                    <span className="dash-activity-mark" aria-hidden="true"/>
                    <div>
                      <b>{event.label}</b>
                      {event.detail && <p>{event.detail}</p>}
                      <small><time dateTime={event.createdAt}>{whenLabel(event.createdAt)}</time> · {event.actor}</small>
                    </div>
                  </li>
                ))}
              </ol>
            ) : (
              <div className="dash-clear">
                <div><b>No access changes yet</b><p>Role and staff edits are recorded here as they happen.</p></div>
              </div>
            )}
          </section>
        </div>
      </div>

      <section className="dash-panel dash-matrix" aria-labelledby="dash-matrix-title">
        <div className="dash-panel-head">
          <div><h4 id="dash-matrix-title">Permission coverage</h4><p>Granted permissions per area for every role. Select a cell to open that role.</p></div>
          <span className="dash-legend" aria-hidden="true">
            <i className="cov-0"/>None<i className="cov-1"/>Some<i className="cov-2"/>Most<i className="cov-3"/>All
          </span>
        </div>
        <div className="dash-matrix-scroll">
          <table className="dash-matrix-table">
            <caption className="role-sr-only">Granted permissions by area for each workspace role</caption>
            <thead>
              <tr>
                <th scope="col">Permission area</th>
                {roles.map(role => (
                  <th scope="col" key={role.id}>
                    <span>{role.name}</span>
                    <small>{KIND_LABEL[role.kind]}</small>
                  </th>
                ))}
              </tr>
            </thead>
            <tbody>
              {categories.map(category => (
                <tr key={category.title}>
                  <th scope="row">{category.title}<small>{category.total} {category.total === 1 ? "permission" : "permissions"}</small></th>
                  {roles.map(role => {
                    const granted = category.counts[role.id] || 0;
                    return (
                      <td key={role.id}>
                        <button
                          type="button"
                          className={`dash-cov ${coverageTone(granted, category.total)}`}
                          onClick={() => onOpenRole(role.id)}
                          aria-label={`${role.name}: ${granted} of ${category.total} ${category.title} permissions. Open role.`}
                        >
                          <b>{granted}</b><span>/{category.total}</span>
                        </button>
                      </td>
                    );
                  })}
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </section>

      <p className="dash-footnote"><ShieldCheck size={14}/> {localMode ? "Counts reflect the local staff roster saved in this browser. Cloud workspaces enforce the same role rules on the server." : "Counts reflect the workspace's current roles, memberships and pending invitations. Changes take effect on the next request."}</p>
    </div>
  );
}
