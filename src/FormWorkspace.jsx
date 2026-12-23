import React, { useCallback, useEffect, useMemo, useState } from "react";
import { Check, Cloud, CloudOff, FilePlus2, RefreshCw, Send } from "lucide-react";
import { biztrackDb, supabase } from "./lib/supabase.js";
import "./forms.css";

const DB_NAME = "biztrack-forms";
const STORE = "records";
const openLocal = () => new Promise((resolve, reject) => {
  const request = indexedDB.open(DB_NAME, 1);
  request.onupgradeneeded = () => {
    const db = request.result;
    if (!db.objectStoreNames.contains(STORE)) {
      const store = db.createObjectStore(STORE, { keyPath: "id" });
      store.createIndex("workspace", "businessId");
      store.createIndex("kind", "kind");
    }
  };
  request.onsuccess = () => resolve(request.result);
  request.onerror = () => reject(request.error);
});
async function localAll(businessId) {
  const db = await openLocal();
  try {
    const tx = db.transaction(STORE, "readonly");
    const rows = await new Promise((resolve, reject) => {
      const req = tx.objectStore(STORE).index("workspace").getAll(businessId);
      req.onsuccess = () => resolve(req.result || []);
      req.onerror = () => reject(req.error);
    });
    return rows;
  } finally { db.close(); }
}
async function localPut(row) {
  const db = await openLocal();
  try {
    const tx = db.transaction(STORE, "readwrite");
    tx.objectStore(STORE).put(row);
    await new Promise((resolve, reject) => { tx.oncomplete = resolve; tx.onerror = () => reject(tx.error); tx.onabort = () => reject(tx.error); });
  } finally { db.close(); }
}
function uid() { return crypto.randomUUID(); }

export default function FormWorkspace({ businessId, userId, isOwner, online }) {
  const [forms, setForms] = useState([]);
  const [pending, setPending] = useState([]);
  const [mode, setMode] = useState("list");
  const [selected, setSelected] = useState(null);
  const [title, setTitle] = useState("");
  const [fields, setFields] = useState([{ id: uid(), label: "Response", type: "text", required: true }]);
  const [answers, setAnswers] = useState({});
  const [message, setMessage] = useState("");
  const [busy, setBusy] = useState(false);

  const refresh = useCallback(async () => {
    if (!businessId) return;
    const local = await localAll(businessId);
    const localForms = local.filter(x => x.kind === "form");
    let remote = [];
    if (online) {
      try {
        const { data, error } = await biztrackDb().from("forms").select("id,business_id,title,current_version,updated_at").eq("business_id", businessId).eq("status", "published").order("updated_at", { ascending: false });
        if (error) throw error;
        remote = await Promise.all((data || []).map(async form => {
          const { data: version, error: versionError } = await biztrackDb().from("form_versions").select("id,version,definition").eq("form_id", form.id).eq("version", form.current_version).single();
          if (versionError) throw versionError;
          const row = { id: form.id, businessId, kind: "form", title: form.title, versionId: version.id, version: version.version, fields: version.definition.fields || [], status: "published", cachedAt: new Date().toISOString() };
          await localPut(row);
          return row;
        }));
      } catch (error) { setMessage(error.message || "Could not refresh published forms."); }
    }
    const merged = new Map();
    [...localForms, ...remote].forEach(form => merged.set(form.id, form));
    setForms([...merged.values()].filter(x => x.status === "published" || x.status === "draft"));
    setPending(local.filter(x => x.kind === "submission" && x.status !== "synced"));
  }, [businessId, online]);

  const sync = useCallback(async () => {
    if (!online || !userId || !businessId) return;
    setBusy(true);
    try {
      const local = await localAll(businessId);
      const queued = local.filter(x => x.kind === "submission" && x.status !== "synced");
      for (const item of queued) {
        const { data, error } = await biztrackDb().rpc("sync_form_submission", {
          p_mutation_id: item.mutationId,
          p_form_id: item.formId,
          p_form_version_id: item.formVersionId,
          p_payload: item.answers
        });
        if (error) {
          await localPut({ ...item, status: "needs_attention", lastError: error.message });
          continue;
        }
        await localPut({ ...item, status: "synced", serverId: data, syncedAt: new Date().toISOString(), lastError: null });
      }
      await refresh();
      setMessage("Sync check complete. Successfully uploaded submissions are marked synced.");
    } catch (error) { setMessage(error.message || "Sync could not complete."); }
    finally { setBusy(false); }
  }, [online, userId, businessId, refresh]);

  useEffect(() => { refresh(); }, [refresh]);
  useEffect(() => { if (online) sync(); }, [online, sync]);

  const addField = () => setFields(current => [...current, { id: uid(), label: "", type: "text", required: false }]);
  const saveForm = async (publish) => {
    if (!title.trim() || fields.some(f => !f.label.trim())) { setMessage("Add a form title and label every field."); return; }
    setBusy(true); setMessage("");
    try {
      const formId = uid();
      const definition = { fields: fields.map(({ id, label, type, required }) => ({ id, label: label.trim(), type, required: Boolean(required) })) };
      if (online && userId) {
        const { data, error } = await biztrackDb().rpc("save_form_definition", { p_business_id: businessId, p_form_id: formId, p_title: title.trim(), p_definition: definition, p_publish: publish });
        if (error) throw error;
        const version = data?.version || 1;
        const { data: versionRow, error: versionError } = await biztrackDb().from("form_versions").select("id").eq("form_id", formId).eq("version", version).single();
        if (versionError) throw versionError;
        await localPut({ id: formId, businessId, kind: "form", title: title.trim(), versionId: versionRow.id, version, fields: definition.fields, status: publish ? "published" : "draft" });
      } else {
        await localPut({ id: formId, businessId, kind: "form", title: title.trim(), fields: definition.fields, status: publish ? "draft" : "draft", localOnly: true });
        setMessage("Saved on this device. Connect to publish it to your workspace.");
      }
      setTitle(""); setFields([{ id: uid(), label: "Response", type: "text", required: true }]); setMode("list"); await refresh();
    } catch (error) { setMessage(error.message || "Form could not be saved."); }
    finally { setBusy(false); }
  };

  const publishDraft = async (form) => {
    if (!online || !userId) { setMessage("Connect to the internet to publish this saved draft."); return; }
    setBusy(true); setMessage("");
    try {
      const definition = { fields: form.fields };
      const { data, error } = await biztrackDb().rpc("save_form_definition", {
        p_business_id: businessId, p_form_id: form.id, p_title: form.title,
        p_definition: definition, p_publish: true
      });
      if (error) throw error;
      const { data: versionRow, error: versionError } = await biztrackDb().from("form_versions").select("id").eq("form_id", form.id).eq("version", data.version).single();
      if (versionError) throw versionError;
      await localPut({ ...form, versionId: versionRow.id, version: data.version, status: "published", localOnly: false });
      await refresh();
      setMessage("Form published to this workspace.");
    } catch (error) { setMessage(error.message || "Draft could not be published."); }
    finally { setBusy(false); }
  };

  const saveSubmission = async (event) => {
    event.preventDefault();
    if (!selected) return;
    const missing = selected.fields.find(field => field.required && (answers[field.id] === undefined || String(answers[field.id]).trim() === ""));
    if (missing) { setMessage(missing.label + " is required."); return; }
    const mutationId = uid();
    const row = { id: mutationId, mutationId, businessId, userId, kind: "submission", formId: selected.id, formVersionId: selected.versionId || null, answers, status: "pending", createdAt: new Date().toISOString() };
    try {
      await localPut(row);
      setAnswers({});
      setMode("list");
      setMessage("Saved securely on this device. It will sync when internet returns.");
      await refresh();
      if (online) await sync();
    } catch (error) { setMessage(error.message || "Could not save this submission locally."); }
  };

  const counts = useMemo(() => ({ pending: pending.filter(x => x.status === "pending").length, failed: pending.filter(x => x.status === "needs_attention").length }), [pending]);

  return <div className="forms-workspace">
    <div className="forms-heading"><div><span className="eyebrow">WORKSPACE FORMS</span><h2>Forms</h2><p>Create a form once. Fill it online or offline, then sync automatically.</p></div><div className="forms-status">{online ? <Cloud size={16}/> : <CloudOff size={16}/>} {online ? "Online" : "Offline"}</div></div>
    <div className="forms-toolbar"><div><b>{forms.length} forms</b><small>{counts.pending} waiting to sync · {counts.failed} need attention</small></div><div><button className="subtle-btn" onClick={sync} disabled={!online || busy}><RefreshCw size={15}/> Sync</button>{isOwner && <button className="primary" onClick={() => { setMode("create"); setMessage(""); }}><FilePlus2 size={16}/> Create form</button>}</div></div>
    {message && <div className="forms-message" role="status">{message}</div>}
    {mode === "create" && <section className="panel form-builder"><div className="form-builder-head"><h3>New form</h3><button className="text-btn" onClick={() => setMode("list")}>Cancel</button></div><label>Form name</label><input value={title} onChange={e => setTitle(e.target.value)} placeholder="e.g. Daily sales record" maxLength="120"/>{fields.map((field, index) => <div className="form-field-editor" key={field.id}><input aria-label={"Field "+(index+1)+" label"} value={field.label} onChange={e => setFields(current => current.map(x => x.id === field.id ? { ...x, label: e.target.value } : x))} placeholder="Question or field label"/><select value={field.type} onChange={e => setFields(current => current.map(x => x.id === field.id ? { ...x, type: e.target.value } : x))}><option value="text">Short text</option><option value="long_text">Long text</option><option value="number">Number</option><option value="date">Date</option><option value="yes_no">Yes / No</option></select><label className="field-required"><input type="checkbox" checked={field.required} onChange={e => setFields(current => current.map(x => x.id === field.id ? { ...x, required: e.target.checked } : x))}/> Required</label></div>)}<div className="form-builder-actions"><button type="button" className="subtle-btn" onClick={addField}>Add question</button><button type="button" className="primary" disabled={busy} onClick={() => saveForm(true)}>Publish form</button></div><p className="muted-note">Publishing requires an internet connection. Offline-created drafts stay on this device until published.</p></section>}
    {mode === "fill" && selected && <form className="panel form-fill" onSubmit={saveSubmission}><div className="form-builder-head"><div><h3>{selected.title}</h3><small>Version {selected.version || "local draft"} · Saves on this device first</small></div><button type="button" className="text-btn" onClick={() => setMode("list")}>Cancel</button></div>{selected.fields.map(field => <label className="form-answer" key={field.id}>{field.label}{field.required && " *"}{field.type === "long_text" ? <textarea required={field.required} rows="3" value={answers[field.id] || ""} onChange={e => setAnswers(x => ({ ...x, [field.id]: e.target.value }))}/> : field.type === "yes_no" ? <select required={field.required} value={answers[field.id] || ""} onChange={e => setAnswers(x => ({ ...x, [field.id]: e.target.value }))}><option value="">Choose…</option><option value="yes">Yes</option><option value="no">No</option></select> : <input required={field.required} type={field.type === "number" ? "number" : field.type === "date" ? "date" : "text"} value={answers[field.id] || ""} onChange={e => setAnswers(x => ({ ...x, [field.id]: e.target.value }))}/>}</label>)}<button className="primary" type="submit"><Send size={15}/> Save submission</button></form>}
    {mode === "list" && <div className="forms-list">{forms.map(form => form.status === "published" ? <button className="form-card" key={form.id} onClick={() => { setSelected(form); setAnswers({}); setMode("fill"); }}><span className="form-card-icon"><FilePlus2 size={18}/></span><span><b>{form.title}</b><small>{form.fields.length} questions · Version {form.version || "cached"}</small></span><span className="form-open">Open →</span></button> : <div className="form-card" key={form.id}><span className="form-card-icon"><FilePlus2 size={18}/></span><span><b>{form.title}</b><small>Unpublished draft · {form.fields.length} questions</small></span><button className="subtle-btn" disabled={!online || busy || !isOwner} onClick={() => publishDraft(form)}>Publish</button></div>)}{forms.length === 0 && <div className="empty"><FilePlus2 size={22}/><b>No forms yet</b><p>{isOwner ? "Create your first form. Published forms can be completed offline." : "Ask the owner to publish a form for this workspace."}</p></div>}</div>}
    <div className="forms-footnote"><Check size={15}/> Submissions are stored locally first. Google Forms is online-only; it is not used for offline capture.</div>
  </div>;
}
