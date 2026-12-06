// Servidor de Bus a Tiempo (Cloudflare Workers, plan gratuito).
//
//  · Sirve la versión web de la app (carpeta build/web).
//  · /api/emt/...   → EMT Madrid, con las claves guardadas como secretos.
//  · /api/crtm/...  → Consorcio de Transportes (que no deja llamarle desde
//                     el navegador).
//  · /api/push/key  → clave pública para las notificaciones push.
//  · /api/watch     → sigue un bus/metro y manda la notificación a los 3 min,
//                     aunque la app esté cerrada (lo hace el objeto Watcher).

import { generateVapidKeys, sendPush } from './webpush.js';

const EMT = 'https://openapi.emtmadrid.es';
const CRTM = 'https://crtm.es/widgets/api';
const RENFE_RT = 'https://gtfsrt.renfe.com/trip_updates.json';
const ALERT_SECONDS = 180;
const POLL_MS = 20_000;

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Content-Type',
};

const json = (data, status = 200) =>
  new Response(JSON.stringify(data), {
    status,
    headers: { 'Content-Type': 'application/json; charset=utf-8', ...CORS },
  });

// ───────────────────────── EMT ─────────────────────────

let emtToken = null;
let emtTokenExpiry = 0;
let emtLogin = null;

/** Prueba las credenciales que haya (clave de aplicación y/o email). */
async function emtLoginNow(env) {
  const options = [];
  if (env.EMT_CLIENT_ID && env.EMT_PASSKEY) {
    options.push({ 'X-ClientId': env.EMT_CLIENT_ID.trim(), passKey: env.EMT_PASSKEY.trim() });
  }
  if (env.EMT_EMAIL && env.EMT_PASSWORD) {
    options.push({ email: env.EMT_EMAIL.trim(), password: env.EMT_PASSWORD });
  }
  if (!options.length) throw new Error('EMT login sin credenciales');
  const codes = [];
  for (const headers of options) {
    const res = await fetch(`${EMT}/v1/mobilitylabs/user/login/`, { headers });
    const j = await res.json().catch(() => ({}));
    if (j.code === '00' || j.code === '01') {
      const d = j.data[0];
      emtToken = d.accessToken;
      emtTokenExpiry = Date.now() + ((d.tokenSecExpiration || 3600) - 120) * 1000;
      return;
    }
    codes.push(`${headers.email ? 'email' : 'clave'}: ${j.code} ${j.description || ''}`.trim());
  }
  throw new Error(`EMT login ${codes.join(' | ')}`);
}

async function emtTokenFor(env) {
  if (!emtToken || Date.now() > emtTokenExpiry) {
    emtLogin ??= emtLoginNow(env).finally(() => (emtLogin = null));
    await emtLogin;
  }
  return emtToken;
}

/** Petición a EMT con token (repite una vez si el token ha caducado). */
async function emtFetch(env, path, init = {}, retried = false) {
  const token = await emtTokenFor(env);
  const res = await fetch(`${EMT}${path}`, {
    method: init.method || 'GET',
    headers: { accessToken: token, 'Content-Type': 'application/json' },
    body: init.body,
  });
  const text = await res.text();
  let j = null;
  try {
    j = JSON.parse(text);
  } catch (_) {}
  if (j && j.code === '80' && !retried) {
    emtToken = null;
    return emtFetch(env, path, init, true);
  }
  return { status: res.status, text, json: j };
}

// ───────────────────────── llegadas (para el seguimiento) ─────────────────────────

/** Llegadas a una parada de bus: [{line, busId, eta(ms), dest}] */
async function busArrivals(env, stopId) {
  const now = Date.now();
  if (env.EMT_CLIENT_ID || env.EMT_EMAIL) {
    try {
      const r = await emtFetch(env, `/v2/transport/busemtmad/stops/${stopId}/arrives/`, {
        method: 'POST',
        body: JSON.stringify({
          cultureInfo: 'ES',
          Text_StopRequired_YN: 'N',
          Text_EstimationsRequired_YN: 'Y',
          Text_IncidencesRequired_YN: 'N',
        }),
      });
      const arr = r.json?.data?.[0]?.Arrive;
      if (Array.isArray(arr)) {
        return arr
          .filter((a) => typeof a.estimateArrive === 'number' && a.estimateArrive < 999999)
          .map((a) => ({
            line: String(a.line),
            busId: String(a.bus ?? ''),
            eta: now + a.estimateArrive * 1000,
            dest: String(a.destination ?? ''),
          }));
      }
    } catch (_) {}
  }
  return crtmTimes(`6_${stopId}`);
}

function asList(v) {
  if (v == null) return [];
  return Array.isArray(v) ? v : [v];
}

async function crtmTimes(cod) {
  const u = `${CRTM}/GetStopsTimes.php?codStop=${encodeURIComponent(cod)}&type=1&orderBy=2&stopTimesByIti=3`;
  const j = await fetch(u).then((r) => r.json());
  return asList(j?.stopTimes?.times?.Time)
    .map((t) => ({
      line: String(t?.line?.shortDescription ?? ''),
      busId: String(t?.codVehicle ?? ''),
      eta: Date.parse(t?.time),
      dest: String(t?.destination ?? ''),
    }))
    .filter((a) => !Number.isNaN(a.eta));
}

const norm = (s) =>
  String(s || '')
    .toLowerCase()
    .normalize('NFD')
    .replace(/[̀-ͯ]/g, '')
    .trim();

/** Busca el bus/tren que seguimos entre las llegadas nuevas. */
function match(target, arrivals) {
  const same = arrivals.filter((a) => a.line === target.line);
  if (target.busId) {
    const byId = same.find((a) => a.busId === target.busId);
    if (byId) return byId;
  }
  let pool = same;
  if (target.kind === 'metro' && target.destination) {
    const d = same.filter((a) => norm(a.dest) === norm(target.destination));
    if (d.length) pool = d;
  }
  let best = null;
  let bestDiff = Infinity;
  for (const a of pool) {
    const diff = Math.abs(a.eta - target.eta);
    if (diff < bestDiff) {
      best = a;
      bestDiff = diff;
    }
  }
  return bestDiff <= 300_000 ? best : null;
}

// ───────────────────────── mensajes ─────────────────────────

const pick = (a) => a[Math.floor(Math.random() * a.length)];

function hurry(target, leftSec) {
  const v = target.kind === 'metro' ? 'El metro' : `El autobús ${target.line}`;
  const title = pick([
    `${v} está a punto de llegar`,
    `Es hora de salir: ${v} se acerca`,
    `${v} llega en breve`,
  ]);
  const stop = target.stopName;
  if (target.walk > 0 && leftSec > 60) {
    const walk = Math.ceil(target.walk / 60);
    return { title, body: `Salga ahora: tarda ${walk} min andando y el autobús llega a ${stop} en ${Math.ceil(leftSec / 60)} min.` };
  }
  if (leftSec < 60) {
    return { title, body: `Está llegando a ${stop} en este momento.` };
  }
  const mins = Math.ceil(leftSec / 60);
  const body = pick([
    `Quedan ${mins} minutos para que llegue a ${stop}.`,
    `Llegará a ${stop} dentro de ${mins} minutos.`,
    `En ${mins} minutos pasa por ${stop}. Le recomendamos salir ya.`,
  ]);
  return { title, body };
}

// ───────────────────────── Worker ─────────────────────────

/** Remitente de los avisos (Apple exige una URL https o un mailto válido). */
const pushSubject = (env) => env.VAPID_SUBJECT || 'https://workers.dev';

async function vapidKeys(env) {
  const stub = env.WATCHER.get(env.WATCHER.idFromName('__vapid__'));
  return stub.fetch('https://do/vapid').then((r) => r.json());
}

/** Registro de los últimos eventos del seguimiento (para depurar). */
async function logEvent(env, event) {
  try {
    const stub = env.WATCHER.get(env.WATCHER.idFromName('__log__'));
    await stub.fetch('https://do/log', { method: 'POST', body: JSON.stringify(event) });
  } catch (_) {}
}

async function sha(text) {
  const h = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text));
  return [...new Uint8Array(h)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

async function handleApi(request, env, url) {
  const path = url.pathname.slice('/api'.length);

  if (request.method === 'OPTIONS') return new Response(null, { headers: CORS });

  // EMT: solo consultas de transporte (nada de cuentas ni tokens).
  if (path.startsWith('/emt/')) {
    const emtPath = path.slice('/emt'.length);
    if (!/^\/v[12]\/transport\//.test(emtPath)) return json({ error: 'ruta no permitida' }, 403);
    if (!env.EMT_CLIENT_ID && !env.EMT_EMAIL) return json({ code: '99', description: 'Servidor sin claves de EMT' }, 503);
    try {
      const r = await emtFetch(env, emtPath + url.search, {
        method: request.method === 'POST' ? 'POST' : 'GET',
        body: request.method === 'POST' ? await request.text() : undefined,
      });
      return new Response(r.text, {
        status: r.status,
        headers: { 'Content-Type': 'application/json; charset=utf-8', ...CORS },
      });
    } catch (e) {
      return json({ code: '99', description: String(e) }, 502);
    }
  }

  // Consorcio de Transportes
  if (path.startsWith('/crtm/')) {
    const endpoint = path.slice('/crtm/'.length);
    if (!/^[A-Za-z]+\.php$/.test(endpoint)) return json({ error: 'ruta no permitida' }, 403);
    const res = await fetch(`${CRTM}/${endpoint}${url.search}`, {
      cf: { cacheTtl: 5 },
    });
    return new Response(res.body, {
      status: res.status,
      headers: { 'Content-Type': 'application/json; charset=utf-8', ...CORS },
    });
  }

  // Cercanías en tiempo real (Renfe): retrasos y cancelaciones de cada
  // tren. Solo se devuelven los de Madrid (sus viajes empiezan por "10").
  if (path === '/renfe/retrasos') {
    const res = await fetch(RENFE_RT, { cf: { cacheTtl: 20, cacheEverything: true } });
    if (!res.ok) return json({ error: `Renfe ${res.status}` }, 502);
    const data = await res.json();
    const trenes = {};
    for (const e of data.entity ?? []) {
      const tu = e.tripUpdate;
      const id = tu?.trip?.tripId;
      if (!id || !id.startsWith('10')) continue;
      trenes[id] = tu.trip.scheduleRelationship === 'CANCELED' ? 'X' : Number(tu.delay ?? 0);
    }
    return new Response(JSON.stringify({ hora: Number(data.header?.timestamp ?? 0), trenes }), {
      headers: { 'Content-Type': 'application/json; charset=utf-8', 'Cache-Control': 'max-age=15', ...CORS },
    });
  }

  if (path === '/debug') {
    const stub = env.WATCHER.get(env.WATCHER.idFromName('__log__'));
    return stub.fetch('https://do/log');
  }

  if (path === '/push/key') {
    const v = await vapidKeys(env);
    return json({ key: v.publicKey });
  }

  if (path === '/push/test' && request.method === 'POST') {
    const body = await request.json().catch(() => null);
    const sub = body?.subscription;
    if (!sub?.endpoint || !/^https:\/\//.test(sub.endpoint)) return json({ error: 'falta la suscripción' }, 400);
    const v = await vapidKeys(env);
    const status = await sendPush(
      sub,
      { title: 'Prueba de aviso', body: 'Así le llegará el aviso del autobús.' },
      v,
      pushSubject(env),
    );
    if (status >= 300) return json({ error: `push ${status}` }, 502);
    const stub = env.WATCHER.get(env.WATCHER.idFromName('test:' + (await sha(sub.endpoint))));
    await stub.fetch('https://do/test', { method: 'POST', body: JSON.stringify({ subscription: sub }) });
    return json({ ok: true });
  }

  // Recordatorio "hora de salir" a una hora concreta.
  if (path === '/remind' && request.method === 'POST') {
    const body = await request.json().catch(() => null);
    const sub = body?.subscription;
    const at = Number(body?.at);
    if (!sub?.endpoint || !/^https:\/\//.test(sub.endpoint)) return json({ error: 'falta la suscripción' }, 400);
    if (!Number.isFinite(at) || at < Date.now() - 60_000 || at > Date.now() + 62 * 86400_000) {
      return json({ error: 'hora incorrecta' }, 400);
    }
    const stub = env.WATCHER.get(env.WATCHER.idFromName('remind:' + (await sha(sub.endpoint))));
    return stub.fetch('https://do/remind', {
      method: 'POST',
      body: JSON.stringify({
        subscription: sub,
        at,
        title: String(body.title || 'Hora de salir').slice(0, 120),
        body: String(body.body || '').slice(0, 240),
      }),
    });
  }

  if (path === '/watch' && (request.method === 'POST' || request.method === 'DELETE')) {
    const body = await request.json().catch(() => null);
    const endpoint = body?.subscription?.endpoint || body?.endpoint;
    if (!endpoint || !/^https:\/\//.test(endpoint)) return json({ error: 'falta la suscripción' }, 400);
    const stub = env.WATCHER.get(env.WATCHER.idFromName(await sha(endpoint)));
    return stub.fetch('https://do/watch', {
      method: request.method,
      body: JSON.stringify(body),
    });
  }

  if (path === '/health') {
    let login = 'sin claves';
    if (env.EMT_CLIENT_ID || env.EMT_EMAIL) {
      try {
        emtToken = null;
        await emtTokenFor(env);
        login = 'ok';
      } catch (e) {
        login = String(e.message || e);
      }
    }
    return json({
      ok: true,
      emt: login === 'ok',
      emtLogin: login,
      claves: {
        clientId: !!env.EMT_CLIENT_ID,
        passKey: !!env.EMT_PASSKEY,
        email: !!env.EMT_EMAIL,
        password: !!env.EMT_PASSWORD,
      },
    });
  }

  return json({ error: 'no encontrado' }, 404);
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    if (url.pathname.startsWith('/api/')) {
      try {
        return await handleApi(request, env, url);
      } catch (e) {
        return json({ error: String(e) }, 500);
      }
    }
    return env.ASSETS.fetch(request);
  },
};

// ───────────────────────── seguimiento en segundo plano ─────────────────────────

export class Watcher {
  constructor(ctx, env) {
    this.ctx = ctx;
    this.env = env;
  }

  async fetch(request) {
    const url = new URL(request.url);

    // Claves VAPID: se crean una vez y se guardan para siempre.
    if (url.pathname === '/vapid') {
      let v = await this.ctx.storage.get('vapid');
      if (!v) {
        v = await generateVapidKeys();
        await this.ctx.storage.put('vapid', v);
      }
      return json(v);
    }

    if (url.pathname === '/log') {
      const log = (await this.ctx.storage.get('log')) || [];
      if (request.method === 'POST') {
        const e = await request.json();
        log.push({ hora: new Date().toLocaleTimeString('es-ES', { timeZone: 'Europe/Madrid' }), ...e });
        await this.ctx.storage.put('log', log.slice(-40));
        return json({ ok: true });
      }
      return json(log.slice().reverse());
    }

    if (url.pathname === '/remind') {
      const body = await request.json();
      await this.ctx.storage.put('state', {
        subscription: body.subscription,
        remind: { title: body.title, body: body.body },
        since: Date.now(),
      });
      await this.ctx.storage.setAlarm(Math.max(Date.now() + 1000, body.at));
      await logEvent(this.env, {
        evento: 'recordatorio programado',
        para: new Date(body.at).toLocaleTimeString('es-ES', { timeZone: 'Europe/Madrid' }),
      });
      return json({ ok: true });
    }

    if (url.pathname === '/test') {
      const body = await request.json();
      await this.ctx.storage.put('state', { subscription: body.subscription, test: true, since: Date.now() });
      await this.ctx.storage.setAlarm(Date.now() + 30_000);
      return json({ ok: true });
    }

    if (url.pathname === '/watch') {
      if (request.method === 'DELETE') {
        const st = await this.ctx.storage.get('state');
        if (st) await logEvent(this.env, { evento: 'seguimiento cancelado', linea: st.target?.line });
        await this.ctx.storage.deleteAll();
        await this.ctx.storage.deleteAlarm();
        return json({ ok: true });
      }
      const body = await request.json();
      const t = body.target || {};
      const target = {
        kind: t.kind === 'metro' ? 'metro' : 'bus',
        stopId: String(t.stopId || ''),
        codes: Array.isArray(t.codes) ? t.codes.map(String).slice(0, 8) : [],
        line: String(t.line || ''),
        busId: String(t.busId || ''),
        destination: String(t.destination || ''),
        stopName: String(t.stopName || 'la parada').slice(0, 80),
        eta: Number(t.eta),
        // Antelación del aviso elegida en la app (entre 30 s y 40 min).
        alert: Math.min(2400, Math.max(30, Number(t.alert) || ALERT_SECONDS)),
        walk: Math.min(2400, Math.max(0, Number(t.walk) || 0)),
      };
      if (!target.line || !Number.isFinite(target.eta) || (target.kind === 'bus' && !/^\d+$/.test(target.stopId))) {
        return json({ error: 'datos del seguimiento incorrectos' }, 400);
      }
      await this.ctx.storage.put('state', { subscription: body.subscription, target, since: Date.now() });
      await this.ctx.storage.setAlarm(this.nextAlarm(target));
      await logEvent(this.env, {
        evento: 'seguimiento activado',
        tipo: target.kind,
        linea: target.line,
        parada: target.stopId,
        bus: target.busId,
        faltan: Math.round((target.eta - Date.now()) / 1000) + ' s',
      });
      return json({ ok: true, eta: target.eta });
    }

    return json({ error: 'no encontrado' }, 404);
  }

  nextAlarm(target) {
    const now = Date.now();
    const alertAt = target.eta - (target.alert || ALERT_SECONDS) * 1000;
    return Math.max(now + 1000, Math.min(now + POLL_MS, alertAt));
  }

  async alarm() {
    const state = await this.ctx.storage.get('state');
    if (!state) return;
    const { target, subscription } = state;
    const now = Date.now();

    if (state.remind) {
      const v = await vapidKeys(this.env);
      let status;
      try {
        status = await sendPush(subscription, state.remind, v, pushSubject(this.env));
      } catch (e) {
        status = 'error ' + String(e.message || e).slice(0, 80);
      }
      await logEvent(this.env, { evento: 'recordatorio enviado', respuestaPush: status });
      await this.ctx.storage.deleteAll();
      return;
    }

    if (state.test) {
      const v = await vapidKeys(this.env);
      try {
        await sendPush(
          subscription,
          { title: 'Prueba con la app cerrada', body: 'Si ve esto, los avisos funcionan aunque la app no esté abierta.' },
          v,
          pushSubject(this.env),
        );
      } catch (_) {}
      await this.ctx.storage.deleteAll();
      return;
    }

    // Seguridad: nunca más de 3 horas siguiendo lo mismo.
    if (now - state.since > 3 * 3600 * 1000) {
      await this.ctx.storage.deleteAll();
      return;
    }

    let found = '';
    try {
      let arrivals = [];
      if (target.kind === 'metro') {
        const lists = await Promise.all(target.codes.map((c) => crtmTimes(c).catch(() => [])));
        arrivals = lists.flat();
      } else {
        arrivals = await busArrivals(this.env, target.stopId);
      }
      const m = match(target, arrivals);
      if (m) target.eta = m.eta;
      found = m ? 'encontrado' : `no encontrado (${arrivals.length} llegadas)`;
    } catch (e) {
      // Sin datos: seguimos con la última hora conocida.
      found = 'error: ' + String(e.message || e).slice(0, 80);
    }

    const left = Math.round((target.eta - Date.now()) / 1000);
    if (left <= (target.alert || ALERT_SECONDS)) {
      if (left > -180) {
        const v = await vapidKeys(this.env);
        const subject = pushSubject(this.env);
        let status;
        try {
          status = await sendPush(subscription, hurry(target, Math.max(left, 0)), v, subject);
        } catch (e) {
          status = 'error ' + String(e.message || e).slice(0, 80);
        }
        await logEvent(this.env, { evento: 'aviso enviado', linea: target.line, faltan: left + ' s', respuestaPush: status });
      } else {
        await logEvent(this.env, { evento: 'ya había pasado, sin aviso', linea: target.line, faltan: left + ' s' });
      }
      await this.ctx.storage.deleteAll();
      return;
    }

    await this.ctx.storage.put('state', { ...state, target });
    await this.ctx.storage.setAlarm(this.nextAlarm(target));
    await logEvent(this.env, { evento: 'consulta', linea: target.line, bus: found, faltan: left + ' s' });
  }
}
