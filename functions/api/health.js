import postgres from "postgres";

export async function onRequestGet({ env }) {
  const connectionString = env.APP_SERVER_HYPERDRIVE?.connectionString;
  if (!connectionString) {
    return Response.json(
      { ok: false, code: "DATABASE_BINDING_MISSING" },
      { status: 503, headers: { "Cache-Control": "no-store" } }
    );
  }

  const sql = postgres(connectionString, {
    max: 1,
    fetch_types: false,
    idle_timeout: 5,
    connect_timeout: 10
  });

  try {
    const rows = await sql`select 1 as connected`;
    return Response.json(
      {
        ok: rows[0]?.connected === 1,
        service: "digital-iq-api",
        database: "reachable"
      },
      { headers: { "Cache-Control": "no-store" } }
    );
  } catch {
    return Response.json(
      { ok: false, code: "DATABASE_UNAVAILABLE" },
      { status: 503, headers: { "Cache-Control": "no-store" } }
    );
  } finally {
    await sql.end({ timeout: 1 }).catch(() => {});
  }
}
