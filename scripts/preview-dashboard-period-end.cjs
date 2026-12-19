// Loopback-only preview backed by isolated PostgreSQL fixtures.
const { createServer } = require("node:http");
const { createHmac } = require("node:crypto");
const { createPeriodEndFixture, admin } = require("./rehearse-dashboard-period-end.cjs");
const pipeline = process.argv.includes("--pipeline");

const email = "recruitment-preview@example.test";
const password = "local-preview-only";
const user = { id: admin, email, role: "authenticated", aud: "authenticated", user_metadata: {}, app_metadata: {} };
const tables = {
  profiles: "select * from public.profiles where id=$1",
  rejection_reasons: "select * from public.rejection_reasons order by sort_order",
  department_section_directory: "select * from public.department_section_directory order by dep_sec_id"
};
const readableRpcs = new Set([
  "app_dashboard_performance_summary_v1", "app_dashboard_active_requisitions_page_v2",
  "app_dashboard_active_requisition_candidates_v1", "app_dashboard_company_report", "app_dashboard_filter_options_v1",
  "app_candidate_contact_lookup_v2", "app_candidate_lookup_applications_v2",
  "app_home_summary_v1", "app_home_core_summary_v1", "app_home_welcome_summary_v1", "app_home_banner_summary_v1",
  "app_recruitment_calendar_v1", "app_recruitment_notifications_list_v1", "app_recruitment_notification_center_v1"
]);
const pipelineRpcs = new Set([
  "app_recruitment_list_v1", "app_recruitment_list_count_v1", "app_pipeline_summary_v1", "app_pipeline_scoring_page_v1",
  "app_candidate_profile_detail_v1", "app_candidate_profile_capabilities_v1", "app_pipeline_card_location_v1",
  "app_dashboard_pipeline_summary_v1", "app_dashboard_rejection_summary_v1", "app_dashboard_rejection_page_v1",
  "app_dashboard_bottleneck_summary_v1", "app_dashboard_bottleneck_queue_v1", "app_home_work_queue_v1"
]);
const pipelineTables = new Set([
  "profiles", "recruitment_logs", "candidate_applications", "candidate_application_assignments", "candidates", "position_groups",
  "document_groups", "requisitions", "requisition_logs", "offers", "candidate_references", "candidate_reference_checks", "candidate_notes",
  "rejection_letter_drafts", "interview_meetings", "change_logs", "sourcing_weekly_updates", "rejection_reasons", "department_section_directory",
  "recruitment_notifications"
]);
const pipelineMutations = new Set(["app_set_application_rating_v1", "app_return_pipeline_application_v1"]);

function token() {
  const encode = value => Buffer.from(JSON.stringify(value)).toString("base64url");
  const expiresAt = Math.floor(Date.now() / 1000) + 86400;
  const body = encode({ alg: "HS256", typ: "JWT" }) + "." + encode({ sub: admin, aud: user.aud, role: user.role, exp: expiresAt });
  const accessToken = body + "." + createHmac("sha256", password).update(body).digest("base64url");
  return { access_token: accessToken, token_type: "bearer", expires_in: 86400, expires_at: expiresAt, refresh_token: "fixture-refresh", user };
}

async function rpc(db, name, input) {
  const write = pipeline && name === "app_candidate_action_v1" && pipelineMutations.has(input.p_operation);
  if (!readableRpcs.has(name) && !(pipeline && pipelineRpcs.has(name)) && !write) return [];
  const keys = Object.keys(input);
  const data = await db.query(`
    select p.proargnames names, p.proretset multiple
    from pg_proc p join pg_namespace n on p.pronamespace=n.oid
    where n.nspname='public' and p.proname=$1
      and $2::text[] <@ coalesce(p.proargnames,'{}'::text[])
      and p.pronargs-p.pronargdefaults<=cardinality($2::text[])
    order by p.pronargs limit 1`, [name, keys]);
  const signature = data.rows[0];
  if (!signature || keys.some(key => !/^[a-z_]+$/.test(key))) throw new Error("Unknown preview RPC arguments");
  const named = keys.map((key, i) => key + "=>$" + (i + 1)).join(",");
  const result = await db.query("select public." + name + "(" + named + ") value", keys.map(key => input[key]));
  return signature.multiple ? result.rows.map(row => row.value) : result.rows[0]?.value ?? null;
}

async function readPipelineTable(db, name, url) {
  const filters = [], values = [], order = [];
  const identifier = value => {
    if (!/^[a-z_][a-z_0-9]*$/.test(value)) throw new Error("Unsupported preview column");
    return `"${value}"`;
  };
  for (const [key,value] of url.searchParams) {
    if (["select","order","limit","offset"].includes(key)) continue;
    if (value.startsWith("eq.")) {
      values.push(value.slice(3));
      filters.push(`${identifier(key)}=$${values.length}`);
    } else if (value.startsWith("in.(") && value.endsWith(")")) {
      const parts = value.slice(4,-1).split(",").map(part=>part.replace(/^"|"$/g,""));
      const slots = parts.map(part=>{ values.push(part); return `$${values.length}`; });
      filters.push(`${identifier(key)} in (${slots.join(",")})`);
    } else if (value === "is.null") filters.push(`${identifier(key)} is null`);
    else throw new Error("Unsupported preview filter");
  }
  for (const term of (url.searchParams.get("order") ?? "").split(",").filter(Boolean)) {
    const [key,direction,nulls] = term.split(".");
    order.push(`${identifier(key)} ${direction === "desc" ? "desc" : "asc"}${nulls === "nullsfirst" ? " nulls first" : nulls === "nullslast" ? " nulls last" : ""}`);
  }
  const where = filters.length ? ` where ${filters.join(" and ")}` : "";
  const sort = order.length ? ` order by ${order.join(",")}` : "";
  const offset = Math.max(0, Number(url.searchParams.get("offset")) || 0);
  const limit = Math.min(1000, Math.max(1, Number(url.searchParams.get("limit")) || 1000));
  const total = Number((await db.query(`select count(*) n from public.${name}${where}`,values)).rows[0].n);
  const rows = (await db.query(`select * from public.${name}${where}${sort} limit $${values.length+1} offset $${values.length+2}`,[...values,limit,offset])).rows;
  return { rows, total, offset };
}

async function readBody(request) {
  let body = "";
  for await (const chunk of request) {
    body += chunk;
    if (body.length > 32768) throw new Error("Preview request too large");
  }
  return body ? JSON.parse(body) : {};
}

async function main() {
  const db = pipeline ? await require("./rehearse-pipeline-scoring.cjs").createPipelineFixture() : await createPeriodEndFixture();
  const session = token();
  const port = Number(process.env.RECRUITMENT_PREVIEW_API_PORT ?? 54329);
  const server = createServer(async (request, response) => {
    const origin = request.headers.origin ?? "";
    if (/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(origin)) response.setHeader("Access-Control-Allow-Origin", origin);
    response.setHeader("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info, x-supabase-api-version, prefer, accept-profile, content-profile, range, range-unit");
    response.setHeader("Access-Control-Allow-Methods", "GET, HEAD, POST, OPTIONS");
    response.setHeader("Access-Control-Expose-Headers", "content-range");
    response.setHeader("Content-Type", "application/json");
    const send = (code, value) => { response.statusCode = code; response.end(value === undefined ? undefined : JSON.stringify(value)); };
    const url = new URL(request.url, "http://127.0.0.1:" + port);
    try {
      if (request.method === "OPTIONS") return send(204);
      if (url.pathname === "/health" && request.method === "GET") return send(200, { synthetic: true });
      if (url.pathname === "/auth/v1/token" && request.method === "POST") {
        const input = await readBody(request);
        if (input.email !== email || input.password !== password) return send(400, { message: "Use the synthetic preview account." });
        return send(200, session);
      }
      if (request.headers.authorization !== "Bearer " + session.access_token) return send(401, { message: "Preview sign-in required." });
      if (url.pathname === "/auth/v1/user" && request.method === "GET") return send(200, user);
      if (url.pathname === "/auth/v1/logout" && request.method === "POST") return send(204);
      const name = url.pathname.split("/").at(-1);
      if (url.pathname.startsWith("/rest/v1/rpc/") && request.method === "POST") return send(200, await rpc(db, name, await readBody(request)));
      if (pipeline && url.pathname.startsWith("/rest/v1/") && pipelineTables.has(name) && ["GET","HEAD"].includes(request.method)) {
        const { rows, total, offset } = await readPipelineTable(db, name, url);
        response.setHeader("Content-Range", rows.length ? `${offset}-${offset+rows.length-1}/${total}` : `*/${total}`);
        if (request.method === "HEAD") return send(200);
        if (request.headers.accept === "application/vnd.pgrst.object+json") return rows.length===1 ? send(200,rows[0]) : send(406,{message:"Expected one fixture record."});
        return send(200,rows);
      }
      if (url.pathname.startsWith("/rest/v1/") && request.method === "GET") {
        const sql = Object.hasOwn(tables, name) ? tables[name] : null;
        return send(200, sql ? (await db.query(sql, name === "profiles" ? [admin] : [])).rows : []);
      }
      return send(404, { message: "Preview route unavailable." });
    } catch (error) {
      console.error(url.pathname, error.message);
      send(400, { message: error.message, code: error.code });
    }
  });
  server.listen(port, "127.0.0.1", () => console.log("Synthetic recruitment API listening on port " + port));
  process.on("SIGINT", () => server.close(() => { void db.close(); }));
}
main().catch(error => { console.error(error.message, error.cause?.message ?? error.detail ?? ""); process.exitCode = 1; });
