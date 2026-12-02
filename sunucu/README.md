# Atlas Masası çevrimiçi sunucusu

Cloudflare Workers + Durable Objects (ücretsiz plan). Canlı adres:
https://atlas-masasi.mmese1106.workers.dev

- Hesap: mmese1106@gmail.com (Cloudflare hesap kimliği 3d17a20d9d3c6426bd45e3ab15f5b556).
- Wrangler oturumu diğer projelerden ayrıdır: `XDG_CONFIG_HOME=C:/Users/OfisDenizYtk/.atlas-cf`.
- Gizli anahtar `GIZLI` yalnız Cloudflare'de durur (`wrangler secret put GIZLI`). Değiştirilirse
  tüm oyuncuların kayıtlı misafir oturumu geçersiz olur ve yeni oturum açılır.

## Yayınlama

```bash
cd sunucu
XDG_CONFIG_HOME=C:/Users/OfisDenizYtk/.atlas-cf npx -y wrangler@4 deploy
```

## Yerel deneme

`.dev.vars` dosyasında `GIZLI=...` bulunur (depoya girmez).

```bash
XDG_CONFIG_HOME=C:/Users/OfisDenizYtk/.atlas-cf npx -y wrangler@4 dev --port 8787
```

Uygulamayı yerel sunucuya bağlamak için: `flutter run --dart-define=ATLAS_SUNUCU=http://127.0.0.1:8787`

## Nasıl çalışır

Her oda kendi Durable Object'inde tek JSON belgedir. Oyun kuralları uygulamadadır; sunucu
belgeyi sürüm kontrolüyle yazar (eşleşmezse 409) ve her değişikliği WebSocket ile odadakilere
yollar. Salon nesnesi son dakikada etkin, bekleyen odaların listesini tutar. İstemci yoklama
yapmaz; ücretsiz plandaki günlük istek sınırı yalnız gerçek hamlelerle harcanır. Altı saat
dokunulmayan oda kendiliğinden silinir.
