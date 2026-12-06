// Prepara los horarios de Cercanías Madrid para la app.
//
// Descarga los horarios oficiales de Renfe (GTFS, todo el país), se queda
// solo con Madrid y los guarda en archivos pequeños dentro de web/cercanias:
//   · estaciones.json    → estaciones, líneas y colores
//   · AAAAMMDD.json      → salidas de cada estación ese día
// Lo ejecuta publicar_web.bat antes de compilar. Renfe publica horarios
// para unas 4 semanas, así que hay que volver a publicar al menos una vez
// al mes para que no se queden sin horarios.
//
// Uso: node cercanias.js

import { createReadStream, existsSync, mkdirSync, readdirSync, rmSync, writeFileSync } from 'node:fs';
import { execFileSync } from 'node:child_process';
import { createInterface } from 'node:readline';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const GTFS = 'https://ssl.renfe.com/ftransit/Fichero_CER_FOMENTO/fomento_transit.zip';
const MADRID = '10T'; // las líneas de Madrid empiezan por "10T" en route_id
const here = dirname(fileURLToPath(import.meta.url));
const out = join(here, '..', 'web', 'cercanias');
const work = join(tmpdir(), 'bus_a_tiempo_cercanias');

const csv = (line) => line.split(',').map((s) => s.trim());

async function* rows(file) {
  const rl = createInterface({ input: createReadStream(join(work, file)), crlfDelay: Infinity });
  let header = null;
  for await (const line of rl) {
    if (!line.trim()) continue;
    if (!header) {
      header = csv(line.replace(/^﻿/, ''));
      continue;
    }
    const v = csv(line);
    const o = {};
    header.forEach((h, i) => (o[h] = v[i] ?? ''));
    yield o;
  }
}

const secs = (t) => {
  const [h, m, s] = t.split(':').map(Number);
  return h * 3600 + m * 60 + (s || 0);
};

async function main() {
  // 1) Descargar y descomprimir
  rmSync(work, { recursive: true, force: true });
  mkdirSync(work, { recursive: true });
  console.log('Descargando horarios de Renfe...');
  const res = await fetch(GTFS);
  if (!res.ok) throw new Error(`Renfe responde ${res.status}`);
  const zip = join(work, 'gtfs.zip');
  writeFileSync(zip, Buffer.from(await res.arrayBuffer()));
  // Windows 10+ trae tar (se usa el suyo: el de Git no entiende "C:\")
  const tar =
    process.platform === 'win32'
      ? join(process.env.SystemRoot || 'C:\\Windows', 'System32', 'tar.exe')
      : 'tar';
  execFileSync(tar, ['-xf', zip, '-C', work]);
  console.log('Procesando Madrid...');

  // 2) Líneas de Madrid
  const lines = new Map(); // route_id → {name, color}
  for await (const r of rows('routes.txt')) {
    if (!r.route_id.startsWith(MADRID)) continue;
    const name = r.route_short_name.replace(/^C(\d+)([ab])$/i, (_, n, x) => `C${n}${x.toLowerCase()}`);
    lines.set(r.route_id, { name, color: r.route_color || '555555' });
  }

  // 3) Viajes de Madrid
  const trips = new Map(); // trip_id → {line, service}
  const services = new Set();
  for await (const r of rows('trips.txt')) {
    const l = lines.get(r.route_id);
    if (!l) continue;
    trips.set(r.trip_id, { line: l.name, service: r.service_id });
    services.add(r.service_id);
  }

  // 4) Qué servicios hay cada día
  const days = new Map(); // AAAAMMDD → Set(service)
  const wd = ['sunday', 'monday', 'tuesday', 'wednesday', 'thursday', 'friday', 'saturday'];
  for await (const r of rows('calendar.txt')) {
    if (!services.has(r.service_id)) continue;
    const d = new Date(`${r.start_date.slice(0, 4)}-${r.start_date.slice(4, 6)}-${r.start_date.slice(6)}T12:00:00Z`);
    const end = r.end_date;
    for (;;) {
      const key = d.toISOString().slice(0, 10).replace(/-/g, '');
      if (key > end) break;
      if (r[wd[d.getUTCDay()]] === '1') {
        if (!days.has(key)) days.set(key, new Set());
        days.get(key).add(r.service_id);
      }
      d.setUTCDate(d.getUTCDate() + 1);
    }
  }

  // 5) Paradas de cada viaje (en orden)
  const stopsOf = new Map(); // trip_id → [[seq, stop, dep]]
  for await (const r of rows('stop_times.txt')) {
    if (!trips.has(r.trip_id)) continue;
    if (!stopsOf.has(r.trip_id)) stopsOf.set(r.trip_id, []);
    stopsOf.get(r.trip_id).push([Number(r.stop_sequence), r.stop_id, secs(r.departure_time)]);
  }

  // 6) Estaciones usadas en Madrid
  const used = new Map(); // stop_id → Set(line)
  for (const [id, list] of stopsOf) {
    for (const [, stop] of list) {
      if (!used.has(stop)) used.set(stop, new Set());
      used.get(stop).add(trips.get(id).line);
    }
  }
  const stations = [];
  const names = new Map();
  for await (const r of rows('stops.txt')) {
    if (!used.has(r.stop_id)) continue;
    names.set(r.stop_id, r.stop_name);
    stations.push({
      id: r.stop_id,
      n: r.stop_name,
      lat: Number(r.stop_lat),
      lon: Number(r.stop_lon),
      l: [...used.get(r.stop_id)].sort(lineOrder),
    });
  }
  const colors = {};
  for (const l of lines.values()) colors[l.name] = l.color;

  rmSync(out, { recursive: true, force: true });
  mkdirSync(out, { recursive: true });
  writeFileSync(join(out, 'estaciones.json'), JSON.stringify({ colores: colors, estaciones: stations }));

  // 7) Un archivo por día: viajes y salidas de cada estación
  for (const [day, svc] of [...days].sort()) {
    const tlist = []; // [trip_id, línea, estación final]
    const deps = {}; // estación → [[segundos, índice del viaje]]
    for (const [id, list] of stopsOf) {
      const t = trips.get(id);
      if (!svc.has(t.service)) continue;
      list.sort((a, b) => a[0] - b[0]);
      const idx = tlist.length;
      tlist.push([id, t.line, list[list.length - 1][1]]);
      // La última parada no es una salida
      for (let i = 0; i < list.length - 1; i++) {
        const [, stop, dep] = list[i];
        (deps[stop] ??= []).push([dep, idx]);
      }
    }
    for (const k in deps) deps[k].sort((a, b) => a[0] - b[0]);
    writeFileSync(join(out, `${day}.json`), JSON.stringify({ viajes: tlist, salidas: deps }));
  }
  const list = readdirSync(out).filter((f) => /^\d{8}\.json$/.test(f)).sort();
  console.log(`Cercanias: ${stations.length} estaciones, horarios del ${list[0]?.slice(0, 8)} al ${list.at(-1)?.slice(0, 8)}.`);
  rmSync(work, { recursive: true, force: true });
}

function lineOrder(a, b) {
  const na = parseInt(a.slice(1), 10), nb = parseInt(b.slice(1), 10);
  return na !== nb ? na - nb : a.localeCompare(b);
}

main().catch((e) => {
  console.error('No se han podido preparar los horarios de Cercanias:', e.message);
  // Si ya había horarios, se publica con los anteriores.
  process.exit(existsSync(join(out, 'estaciones.json')) ? 0 : 1);
});
