import * as webpush from "jsr:@negrel/webpush@0.5.0";

const API_URL = (Deno.env.get("SUPABASE_URL") ?? "https://fonjfgmtmyqekczyhnkp.supabase.co").replace(/\/+$/, "");
const API_KEY = "sb_publishable_gzY1d2SxeS6a4cnGcP9fYw_yryyA71l";
const SECRET = Deno.env.get("PUSH_SECRET") ?? "";

const appServer = await webpush.ApplicationServer.new({
  contactInformation: Deno.env.get("VAPID_CONTACT")!,
  vapidKeys: await webpush.importVapidKeys(JSON.parse(Deno.env.get("VAPID_KEYS")!), { extractable: false }),
});

type Row = { endpoint: string; p256dh: string; auth: string; topic: string; payload: unknown };

async function rpc(fn: string, body: unknown): Promise<unknown> {
  const headers: Record<string, string> = { "Content-Type": "application/json", apikey: API_KEY };
  if (API_KEY.startsWith("eyJ")) headers.Authorization = "Bearer " + API_KEY;
  const res = await fetch(`${API_URL}/rest/v1/rpc/${fn}`, { method: "POST", headers, body: JSON.stringify(body) });
  if (!res.ok) throw new Error(`${fn} ${res.status} ${await res.text()}`);
  return res.json();
}

async function send(r: Row): Promise<"sent" | "gone" | "failed"> {
  try {
    await appServer
      .subscribe({ endpoint: r.endpoint, keys: { p256dh: r.p256dh, auth: r.auth } })
      .pushTextMessage(JSON.stringify(r.payload), { ttl: 43200, topic: r.topic, urgency: webpush.Urgency.Normal });
    return "sent";
  } catch (e) {
    const status = (e as { response?: Response }).response?.status;
    if (status === 404 || status === 410) return "gone";
    console.error(String(e));
    return "failed";
  }
}

Deno.serve(async () => {
  try {
    let sent = 0;
    let failed = 0;
    const gone = new Set<string>();
    for (let round = 0; round < 4; round++) {
      const rows = await rpc("push_take", { secret: SECRET });
      if (!Array.isArray(rows)) return Response.json(rows, { status: 403 });
      for (let i = 0; i < rows.length; i += 25) {
        const results = await Promise.all((rows.slice(i, i + 25) as Row[]).map(async (r) => [r.endpoint, await send(r)] as const));
        for (const [endpoint, result] of results) {
          if (result === "sent") sent++;
          else if (result === "gone") gone.add(endpoint);
          else failed++;
        }
      }
      if (rows.length < 500) break;
    }
    if (gone.size) await rpc("push_drop", { secret: SECRET, endpoints: [...gone] });
    return Response.json({ sent, gone: gone.size, failed });
  } catch (e) {
    console.error(String(e));
    return Response.json({ error: String(e) }, { status: 500 });
  }
});
