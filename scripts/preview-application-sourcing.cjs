const { createServer } = require("node:http");
const { createHmac } = require("node:crypto");

const email = "recruitment-preview@example.test";
const password = "local-preview-only";
const writableActions = new Set([
  "app_upsert_candidate_profile_v2", "app_create_candidate_application_v1",
  "app_set_application_sourcing_v1", "app_transfer_candidate_application_v1", "app_edit_candidate_application_v1"
]);
const identifiers = /^[a-z_][a-z_0-9]*$/;

function sessionFor(id) {
  const user = { id, email, aud: "authenticated", role: "authenticated", user_metadata: {}, app_metadata: {} };
  const encode = value => Buffer.from(JSON.stringify(value)).toString("base64url");
  const expiresAt = Math.floor(Date.now() / 1000) + 86400;
  const body = encode({ alg: "HS256", typ: "JWT" }) + "." + encode({ sub: id, aud: user.aud, role: user.role, exp: expiresAt });
  const accessToken = body + "." + createHmac("sha256", password).update(body).digest("base64url");
  return { access_token: accessToken, expires_at: expiresAt, expires_in: 86400, refresh_token: "fixture-refresh", token_type: "bearer", user };
}

async function readBody(request) {
  let body = "";
  for await (const chunk of request) {
    body += chunk;
    if (body.length > 32768) throw new Error("Preview request too large");
  }
  return body ? JSON.parse(body) : {};
}

async function runRpc(tx, name, input) {
  const allowedWrite = name === "app_candidate_action_v1" && writableActions.has(input.p_operation);
  const keys = Object.keys(input);
  if (keys.some(key => !identifiers.test(key))) throw new Error("Invalid RPC argument");
  const signature = (await tx.query(`
    select p.proretset setof from pg_proc p join pg_namespace n on n.oid=p.pronamespace
    where n.nspname='public' and p.proname=$1 and left(p.proname,4)='app_'
      and (p.provolatile in ('s','i') or $3::boolean)
      and $2::text[] <@ coalesce(p.proargnames,'{}'::text[])
      and p.pronargs-p.pronargdefaults<=cardinality($2::text[])
    order by p.pronargs limit 1`, [name, keys, allowedWrite])).rows[0];
  if (!signature) return undefined;
  const args = keys.map((key, index) => key + "=>$" + (index + 1)).join(",");
  const result = await tx.query("select public." + name + "(" + args + ") value", keys.map(key => input[key]));
  return signature.setof ? result.rows.map(row => row.value) : result.rows[0]?.value ?? null;
}

async function readTable(tx, table, url, headers) {
  const p = url.searchParams;
  const columns = new Set((await tx.query("select column_name from information_schema.columns where table_schema='public' and table_name=$1", [table])).rows.map(row => row.column_name));
  if (!columns.size) return null;
  function column(name) {
    if (!identifiers.test(name) || !columns.has(name)) throw new Error("Unknown preview field " + name);
    return name;
  }
  const values = [];
  function bind(value) { values.push(value); return "$" + values.length; }
  const filters = [];
  for (const [name, input] of p) {
    if (["select", "order", "limit", "offset"].includes(name)) continue;
    const key = column(name);
    const [operation, value] = [input.slice(0, input.indexOf(".")), input.slice(input.indexOf(".")+1)];
    if (operation === "eq") filters.push(key + "=" + bind(value));
    else if (operation === "in" && /^\(.+\)$/.test(value)) filters.push(key + " in (" + value.slice(1,-1).split(",").map(bind).join(",") + ")");
    else if (operation === "is" && value === "null") filters.push(key + " is null");
    else if (operation === "not" && value === "is.null") filters.push(key + " is not null");
    else throw new Error("Unsupported preview filter");
  }
  const fields = p.get("select") ?? "*";
  const projection = fields === "*" ? "*" : fields.split(",").map(column).join(",");
  const order = (p.get("order") ?? "").split(",").filter(Boolean).map(field => {
    const [key, direction, nulls] = field.split(".");
    return column(key) + (direction === "desc" ? " desc" : " asc")
      + (nulls === "nullsfirst" ? " nulls first" : nulls === "nullslast" ? " nulls last" : "");
  });
  const from = " from public." + table + (filters.length ? " where " + filters.join(" and ") : "");
  const range = /^(\d+)-(\d+)$/.exec(headers.range ?? "");
  const offset = Math.max(0, Number(p.get("offset") ?? range?.[1] ?? 0)) || 0;
  const requested = p.get("limit") ?? (range ? Number(range[2])-Number(range[1])+1 : 1000);
  const limit = Math.min(1000, Math.max(0, Number(requested))) || 0;
  const exact = (headers.prefer ?? "").includes("count=exact");
  const total = exact ? (await tx.query("select count(*)::int total" + from, values)).rows[0].total : "*";
  const sql = "select " + projection + from + (order.length ? " order by " + order.join(",") : "")
    + " limit " + bind(limit) + " offset " + bind(offset);
  const rows = (await tx.query(sql, values)).rows;
  return { rows, range: rows.length ? offset + "-" + (offset + rows.length - 1) + "/" + total : "*/" + total };
}

async function serve(db, admin) {
  const session = sessionFor(admin);
  const port = Number(process.env.RECRUITMENT_SOURCING_API_PORT ?? 54329);
  const server = createServer(async (request, response) => {
    const { headers, method } = request;
    const origin = headers.origin ?? "";
    if (/^http:\/\/(localhost|127\.0\.0\.1):\d+$/.test(origin)) response.setHeader("Access-Control-Allow-Origin", origin);
    response.setHeader("Access-Control-Allow-Headers", "authorization, apikey, content-type, x-client-info, x-supabase-api-version, prefer, accept-profile, content-profile, range, range-unit");
    response.setHeader("Access-Control-Allow-Methods", "GET, HEAD, POST, OPTIONS");
    response.setHeader("Access-Control-Expose-Headers", "Content-Range");
    response.setHeader("Content-Type", "application/json");
    const send = (code, body) => {
      response.statusCode = code;
      response.end(method === "HEAD" || body === undefined ? undefined : JSON.stringify(body));
    };
    const url = new URL(request.url, "http://127.0.0.1:" + port);
    try {
      if (method === "OPTIONS") return send(204);
      if (url.pathname === "/health" && method === "GET") return send(200, { synthetic: true, writable: true });
      if (url.pathname === "/auth/v1/token" && method === "POST") {
        const input = await readBody(request);
        if (input.refresh_token === session.refresh_token || (input.email === email && input.password === password)) return send(200, session);
        return send(400, { message: "Use the synthetic preview account." });
      }
      if (headers.authorization !== "Bearer " + session.access_token) return send(401, { message: "Preview sign-in required." });
      if (url.pathname === "/auth/v1/user" && method === "GET") return send(200, session.user);
      if (url.pathname === "/auth/v1/logout" && method === "POST") return send(204);
      const name = url.pathname.split("/").at(-1);
      if (!identifiers.test(name) || !url.pathname.startsWith("/rest/v1/")) return send(404, { message: "Preview route unavailable." });
      const input = method === "POST" ? await readBody(request) : {};
      const result = await db.transaction(async tx => {
        await tx.exec("set local role authenticated");
        await tx.query("select set_config('request.jwt.claim.sub',$1,true)", [admin]);
        if (method === "POST" && url.pathname.startsWith("/rest/v1/rpc/")) return { value: await runRpc(tx, name, input) };
        if (method === "GET" || method === "HEAD") return await readTable(tx, name, url, headers);
        return null;
      });
      if (!result || (!Object.hasOwn(result, "rows") && result.value === undefined)) return send(404, { code: "PGRST404", message: "Could not find the preview resource " + name });
      if (!Object.hasOwn(result, "rows")) return send(200, result.value);
      response.setHeader("Content-Range", result.range);
      if ((headers.accept ?? "").includes("vnd.pgrst.object+json")) {
        if (result.rows.length !== 1) return send(406, { code: "PGRST116", message: "Expected a single result" });
        return send(200, result.rows[0]);
      }
      return send(200, result.rows);
    } catch (error) {
      console.error(url.pathname, error.message);
      return send(400, { code: error.code ?? "PREVIEW_REQUEST_FAILED", message: error.message });
    }
  });
  await new Promise((resolve, reject) => {
    server.on("error", reject);
    server.once("close", resolve);
    server.listen(port, "127.0.0.1", () => console.log("Writable synthetic recruitment API on 127.0.0.1:" + port));
    process.once("SIGINT", () => server.close());
  });
}

module.exports = { serve };
