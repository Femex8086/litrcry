import { Client } from "pg";

export async function onRequestGet({ env }) {
  const connectionString = env.APP_SERVER_HYPERDRIVE?.connectionString;
  if (!connectionString) {
    return Response.json({ ok: false, code: "DATABASE_BINDING_MISSING" }, {
      status: 503,
      headers: { "Cache-Control": "no-store" }
    });
  }

  const client = new Client({ connectionString });
  try {
    await client.connect();
    const result = await client.query("select 1 as connected");
    return Response.json({
      ok: result.rows?.[0]?.connected === 1,
      service: "digital-iq-api",
      database: "reachable"
    }, {
      headers: { "Cache-Control": "no-store" }
    });
  } catch {
    return Response.json({ ok: false, code: "DATABASE_UNAVAILABLE" }, {
      status: 503,
      headers: { "Cache-Control": "no-store" }
    });
  } finally {
    try { await client.end(); } catch {}
  }
}
