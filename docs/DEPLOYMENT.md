# Deployment Guide

## 1. GitHub Secrets (CI/CD için)

GitHub repo → **Settings → Secrets and variables → Actions → New repository secret**

| Secret adı | Nereden alınır |
|---|---|
| `NPM_TOKEN` | npmjs.com → Account → Access Tokens → **Automation** type |
| `PUB_TOKEN` | `dart pub token add https://pub.dev` → çıkan token |

### NPM Token adımları
1. [npmjs.com](https://www.npmjs.com) → oturum aç
2. Avatar → **Access Tokens** → **Generate New Token** → **Automation**
3. Token'ı kopyala → GitHub secret olarak `NPM_TOKEN` adıyla kaydet

### pub.dev Token adımları
1. Terminal: `dart pub token add https://pub.dev`
2. Browser açılır, Google hesabıyla giriş yap
3. Terminalde görünen token'ı kopyala → `PUB_TOKEN` olarak kaydet

---

## 2. Event Collector Server

### Kurulum
```bash
cd server
cp .env.example .env
# .env dosyasını düzenle (bkz. aşağıdaki adımlar)
npm install
npm run build
npm start
```

### .env değerleri

**`CYPIEN_API_KEYS`**
```
CYPIEN_API_KEYS=ws_yourid:ak_yoursecretkey
```
- `ws_yourid` → workspace ID (SDK'ya `workspaceId` olarak verilen değer)
- `ak_yoursecretkey` → güçlü rastgele string (min. 32 karakter)
- Birden fazla workspace: `ws_a:ak_aaa,ws_b:ak_bbb`

**`GA4_MEASUREMENT_ID` + `GA4_API_SECRET`** (opsiyonel)
1. Google Analytics → Admin → **Data Streams** → akışı seç
2. **Measurement Protocol API Secrets** → **Create**
3. Measurement ID: `G-XXXXXXXXXX` formatında

---

## 3. SDK Konfigürasyonu

Server deploy edildikten sonra SDK'yı endpointURL ile initialize et:

### iOS / Swift
```swift
let config = CypienConfig(
    workspaceId: "ws_yourid",
    apiKey: "ak_yoursecretkey",
    endpointURL: URL(string: "https://client-watch.cypien.ai/user-watch/register")!,
    workspaceSettings: settings
)
CypienSDK.shared.initialize(config: config)
```

### Android / Kotlin
```kotlin
val config = CypienConfig(
    workspaceId = "ws_yourid",
    apiKey = "ak_yoursecretkey",
    endpointURL = "https://client-watch.cypien.ai/user-watch/register",
    workspaceSettings = settings
)
CypienSDK.initialize(application, config)
```

### React Native
```ts
await initialize({
  workspaceId: 'ws_yourid',
  apiKey: 'ak_yoursecretkey',
  endpointURL: 'https://client-watch.cypien.ai/user-watch/register',
  workspaceSettings: settings,
});
```

### Flutter
```dart
await initialize(CypienConfig(
  workspaceId: 'ws_yourid',
  apiKey: 'ak_yoursecretkey',
  endpointURL: 'https://client-watch.cypien.ai/user-watch/register',
  workspaceSettings: settings,
));
```

---

## 4. Production Notları

### Database
`server/src/routes/events.ts` içinde şu yorum satırını gerçek DB yazımıyla değiştir:
```ts
// await db.events.insertMany(batch.events.map(e => ({ ...e, device: batch.device })));
```

### Rate limiting
Varsayılan: 120 istek / dakika / API key.
`.env`'de `RATE_LIMIT_MAX_REQUESTS` ve `RATE_LIMIT_WINDOW_MS` ile değiştirilebilir.
Birden fazla server instance için Redis'e geçiş önerilir.

### HTTPS
Server doğrudan TLS terminate etmez — önüne nginx / Caddy / AWS ALB koy.

### Docker (opsiyonel)
```dockerfile
FROM node:20-alpine
WORKDIR /app
COPY package*.json ./
RUN npm ci --omit=dev
COPY dist/ ./dist/
EXPOSE 3000
CMD ["node", "dist/index.js"]
```

### Sağlık kontrolü
```
GET https://your-server.com/health
→ { "status": "ok", "ts": 1234567890000 }
```

---

## 5. Release akışı

`vX.Y.Z` tag'i push etmek tüm platformları otomatik yayınlar:

```bash
git tag v1.0.0
git push origin v1.0.0
```

GitHub Actions `release.yml` devreye girer → iOS SPM tag, Android Maven, npm, pub.dev.
