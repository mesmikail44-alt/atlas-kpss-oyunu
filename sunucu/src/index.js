// Atlas Masası çevrimiçi sunucusu (Cloudflare Workers + Durable Objects).
//
// Her oda kendi Durable Object'inde tek bir JSON belge olarak durur. Oyun
// kuralları uygulamada çalışır; sunucu belgeyi saklar, sürüm kontrolüyle
// (onceki sürüm eşleşmezse 409) yazar ve her değişikliği WebSocket ile odadaki
// herkese anında iletir. Salon nesnesi bekleyen odaların listesini tutar ve
// lobide bakanlara aynı şekilde yayımlar. Böylece istemci sunucuyu yoklamaz;
// ücretsiz plandaki günlük istek sınırı yalnızca gerçek hamlelerle harcanır.

import { DurableObject } from 'cloudflare:workers';

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Methods': 'GET, POST, PUT, DELETE, OPTIONS',
  'Access-Control-Allow-Headers': 'Authorization, Content-Type',
};
const json = (deger, durum = 200) =>
  new Response(JSON.stringify(deger), {
    status: durum,
    headers: { ...CORS, 'Content-Type': 'application/json; charset=utf-8' },
  });
const hata = (durum, mesaj) => json({ hata: mesaj }, durum);

const ODA_KIMLIGI = /^[A-Za-z0-9_-]{1,80}$/;
const AKTIF_SURE_MS = 60 * 1000;
const ODA_OMRU_MS = 6 * 60 * 60 * 1000;
const listelenir = (veri) =>
  !!veri && (veri.status === 'waiting' || veri.status === 'ready');

// ---- Misafir kimliği: uid + HMAC imzası, sunucu hiçbir şey saklamaz ----
const kodlayici = new TextEncoder();
async function imza(uid, gizli) {
  const anahtar = await crypto.subtle.importKey(
    'raw',
    kodlayici.encode(gizli),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const ham = new Uint8Array(await crypto.subtle.sign('HMAC', anahtar, kodlayici.encode(uid)));
  let ikili = '';
  for (const bayt of ham) ikili += String.fromCharCode(bayt);
  return btoa(ikili).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}
async function belirteciDogrula(belirtec, gizli) {
  if (typeof belirtec !== 'string') return null;
  const nokta = belirtec.indexOf('.');
  if (nokta < 1) return null;
  const uid = belirtec.slice(0, nokta);
  if (!/^[a-z0-9]{8,40}$/.test(uid)) return null;
  return (await imza(uid, gizli)) === belirtec.slice(nokta + 1) ? uid : null;
}

export default {
  async fetch(istek, env) {
    if (istek.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS });
    // AdMob uygulama doğrulaması: Play'deki "Web sitesi" bu sunucunun adresidir.
    const yol = new URL(istek.url).pathname;
    if (yol === '/app-ads.txt') {
      return new Response('google.com, pub-5399041518311094, DIRECT, f08c47fec0942fa0\n', {
        headers: { 'content-type': 'text/plain; charset=utf-8' },
      });
    }
    if (yol === '/' && istek.method === 'GET') {
      return new Response(
        '<!doctype html><meta charset="utf-8"><title>Atlas Masası</title>' +
          '<h1>Atlas Masası</h1><p>KPSS Tarih ve Coğrafya okey oyunu.</p>',
        { headers: { 'content-type': 'text/html; charset=utf-8' } },
      );
    }
    if (!env.GIZLI) return hata(500, 'Sunucu anahtarı ayarlı değil.');
    const url = new URL(istek.url);
    const parca = url.pathname.split('/').filter(Boolean);

    // POST /oturum  {uid?, belirtec?} -> {uid, belirtec}
    if (parca[0] === 'oturum' && istek.method === 'POST') {
      let govde = {};
      try { govde = await istek.json(); } catch (_) {}
      const mevcut = await belirteciDogrula(govde.belirtec, env.GIZLI);
      if (mevcut) return json({ uid: mevcut, belirtec: govde.belirtec });
      const uid = crypto.randomUUID().replace(/-/g, '').slice(0, 24);
      return json({ uid, belirtec: `${uid}.${await imza(uid, env.GIZLI)}` });
    }

    const baslik = istek.headers.get('Authorization') ?? '';
    const belirtec = baslik.startsWith('Bearer ')
      ? baslik.slice(7)
      : url.searchParams.get('belirtec');
    const uid = await belirteciDogrula(belirtec, env.GIZLI);
    if (!uid) return hata(401, 'Oturum geçersiz.');

    const salon = env.SALON.get(env.SALON.idFromName('salon'));

    if (parca[0] === 'odalar' && parca.length === 1 && istek.method === 'GET') {
      return json(await salon.liste());
    }
    if (parca[0] === 'odalar' && parca[1] === 'kod' && parca[2] && istek.method === 'GET') {
      const oda = await salon.kodla(parca[2].toUpperCase());
      return oda ? json(oda) : hata(404, 'Bu kodla açık oda yok.');
    }
    if (parca[0] === 'salon' && parca[1] === 'canli') {
      if (istek.headers.get('Upgrade') !== 'websocket') return hata(426, 'WebSocket gerekli.');
      return salon.fetch(istek);
    }

    if (parca[0] === 'oda' && parca[1]) {
      const id = parca[1];
      if (!ODA_KIMLIGI.test(id)) return hata(400, 'Oda kimliği geçersiz.');
      const oda = env.ODA.get(env.ODA.idFromName(id));
      const islem = parca[2];
      if (!islem && istek.method === 'GET') {
        const durum = await oda.oku();
        return durum ? json(durum) : hata(404, 'Oda yok.');
      }
      if (!islem && istek.method === 'PUT') {
        let govde;
        try { govde = await istek.json(); } catch (_) { return hata(400, 'Gövde okunamadı.'); }
        if (!govde || typeof govde.veri !== 'object' || govde.veri === null) {
          return hata(400, 'Veri eksik.');
        }
        const metin = JSON.stringify(govde.veri);
        if (metin.length > 200000) return hata(413, 'Oda verisi çok büyük.');
        const sonuc = await oda.yaz(id, govde.veri, govde.onceki ?? null);
        return sonuc.cakisma ? hata(409, 'Başka bir hamleyle çakıştı.') : json(sonuc);
      }
      if (!islem && istek.method === 'DELETE') {
        await oda.sil(id);
        return json({ tamam: true });
      }
      if (islem === 'aktif' && istek.method === 'POST') {
        return json({ tamam: await oda.aktif(id, uid) });
      }
      if (islem === 'canli') {
        if (istek.headers.get('Upgrade') !== 'websocket') return hata(426, 'WebSocket gerekli.');
        return oda.fetch(istek);
      }
    }
    return hata(404, 'Bulunamadı.');
  },
};

// ---- Tek oda ----
export class Oda extends DurableObject {
  async oku() {
    return (await this.ctx.storage.get('d')) ?? null;
  }

  async yaz(id, veri, onceki) {
    const eski = await this.oku();
    const uyusmaz = onceki == null ? eski != null : !eski || eski.surum !== onceki;
    if (uyusmaz) return { cakisma: true };
    const yeni = {
      veri,
      surum: `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}`,
    };
    await this.ctx.storage.put('d', yeni);
    await this.ctx.storage.setAlarm(Date.now() + ODA_OMRU_MS);
    this.yayinla(yeni);
    await this.salonaBildir(id, eski?.veri, veri);
    return { surum: yeni.surum };
  }

  async sil(id) {
    const eski = await this.oku();
    await this.ctx.storage.deleteAll();
    this.yayinla(null);
    if (listelenir(eski?.veri)) await this.salon().kaldir(id);
  }

  /// Oda sahibinin canlılığını yeniler; bekleyen odalar listede böyle kalır.
  async aktif(id, uid) {
    const eski = await this.oku();
    if (!eski || eski.veri.ownerId !== uid || !listelenir(eski.veri)) return false;
    const veri = { ...eski.veri, activeAt: new Date().toISOString() };
    const yeni = { veri, surum: `${Date.now().toString(36)}-${Math.random().toString(36).slice(2, 8)}` };
    await this.ctx.storage.put('d', yeni);
    await this.ctx.storage.setAlarm(Date.now() + ODA_OMRU_MS);
    this.yayinla(yeni);
    await this.salon().koy(id, veri);
    return true;
  }

  salon() {
    return this.env.SALON.get(this.env.SALON.idFromName('salon'));
  }

  async salonaBildir(id, eski, yeni) {
    if (listelenir(yeni)) await this.salon().koy(id, yeni);
    else if (listelenir(eski)) await this.salon().kaldir(id);
  }

  yayinla(durum) {
    const mesaj = JSON.stringify(durum);
    for (const soket of this.ctx.getWebSockets()) {
      try { soket.send(mesaj); } catch (_) {}
    }
  }

  async fetch() {
    const [istemci, sunucu] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(sunucu);
    sunucu.send(JSON.stringify(await this.oku()));
    return new Response(null, { status: 101, webSocket: istemci });
  }

  webSocketMessage(soket, mesaj) {
    if (mesaj === 'ping') soket.send('pong');
  }

  webSocketClose(soket, kod) {
    try { soket.close(kod, 'kapandı'); } catch (_) {}
  }

  async alarm() {
    // Altı saat dokunulmayan oda silinir; depolama birikmez.
    await this.ctx.storage.deleteAll();
  }
}

// ---- Salon: bekleyen odaların listesi ----
export class Salon extends DurableObject {
  async koy(id, veri) {
    await this.ctx.storage.put(`o:${id}`, { ...veri, id });
    await this.yayinla();
  }

  async kaldir(id) {
    await this.ctx.storage.delete(`o:${id}`);
    await this.yayinla();
  }

  async tumu() {
    const simdi = Date.now();
    const sonuc = [];
    const silinecek = [];
    for (const [anahtar, oda] of await this.ctx.storage.list({ prefix: 'o:' })) {
      const aktif = Date.parse(oda.activeAt ?? '') || 0;
      if (simdi - aktif > AKTIF_SURE_MS) silinecek.push(anahtar);
      else sonuc.push(oda);
    }
    if (silinecek.length) await this.ctx.storage.delete(silinecek);
    return sonuc;
  }

  /// Herkese açık odalar; özel odaların kodu listeye hiç çıkmaz.
  async liste() {
    return (await this.tumu())
      .filter((oda) => (oda.visibility ?? 'public') === 'public')
      .map(({ joinCode, ...oda }) => oda);
  }

  async kodla(kod) {
    return (await this.tumu()).find((oda) => oda.joinCode && oda.joinCode === kod) ?? null;
  }

  async yayinla() {
    const soketler = this.ctx.getWebSockets();
    if (!soketler.length) return;
    const mesaj = JSON.stringify(await this.liste());
    for (const soket of soketler) {
      try { soket.send(mesaj); } catch (_) {}
    }
  }

  async fetch() {
    const [istemci, sunucu] = Object.values(new WebSocketPair());
    this.ctx.acceptWebSocket(sunucu);
    sunucu.send(JSON.stringify(await this.liste()));
    return new Response(null, { status: 101, webSocket: istemci });
  }

  webSocketMessage(soket, mesaj) {
    if (mesaj === 'ping') soket.send('pong');
  }

  webSocketClose(soket, kod) {
    try { soket.close(kod, 'kapandı'); } catch (_) {}
  }
}
