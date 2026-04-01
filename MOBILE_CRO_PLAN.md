# Cypien Mobile SDK - CRO Ozellik Plani

> **Proje:** Web CRO ozelliklerini (interest, content delivery, A/B test, dynamic content, trigger) mobile SDK'ya tasima
> **Repolar:** `calculation-engine` (backend), `cypien-cro-client-script` (web), `cypien-mobile-sdk` (iOS/Android/RN)
> **Son Guncelleme:** 2026-03-31

---

## DURUM OZETI

| Faz | Aciklama | Durum |
|-----|----------|-------|
| **FAZ 1** | Firebase analitik verilerin hesaplanmasi ve cekilmesi | ✅ TAMAMLANDI |
| **FAZ 2** | Interest sistemi + Content delivery (description, image) | ✅ TAMAMLANDI |
| **FAZ 3** | A/B test yonetimi + Dynamic content | ✅ TAMAMLANDI |
| **FAZ 4** | UTM override + Tetikleyici sistem (popup, ghost div, banner) | ✅ TAMAMLANDI |
| **FAZ 5** | React Native/Flutter bridge genisletme + E2E testler | ✅ TAMAMLANDI |
| **FAZ 6** | Platform ayrimi (web/ios/android) + API key guvenlik + workspace onboarding | ✅ TAMAMLANDI |

---

## FAZ 1: FIREBASE ANALITIK - HESAPLAMA VE CEKILME ✅

### Amac
Backend (calculation-engine) ile duzgun iletisim icin mobil SDK'nin event payload'unu TrackEventDto formatina uyumlu hale getirmek. GA4'e eksik custom dimension'lari eklemek. Remote config altyapisini hazirlamak.

### Tamamlanan Isler

#### 1.1 ProcessorManager Payload Metodlari (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Processors/ProcessorManager.swift` (line 149, 162)
- **Android:** `android/.../processors/ProcessorManager.kt` (line 89, 103)
- `segmentPayload()` -> `{QUICK_SCANNER, SIMPLE_VISITOR, DETAIL_ORIENTED, dominant_segment, confidence, count}`
- `patternPayload()` -> `{F_PATTERN, Z_PATTERN, LAYER_CAKE_PATTERN, ..., dominant_pattern, confidence}`

#### 1.2 Emitter Payload Genisletme (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Emitters/Emitter.swift` (line 195-250)
- **Android:** `android/.../emitters/Emitter.kt` (line 195-222)
- Eklenen alanlar: `temp_uid`, `userId`, `sessionId`, `session`, `sessionMetrics`, `segmentScores`, `patternScores`, `bounceRisk`, `conversionIntent`
- FAZ 2 icin yorum satiri: `interest`, FAZ 3 icin: `cyVariant`, `abTestExposures`

#### 1.3 GA4Bridge cypien_workspace (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Emitters/GA4Bridge.swift` (line 122, 150)
- **Android:** `android/.../emitters/GA4Bridge.kt` (line 140, 172)
- `cypien_workspace` dimension'i `buildGA4Params()` ve `fireCypienSessionInit()`'e eklendi

#### 1.4 CypienWorkspaceSettings Yeni Struct'lar (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Core/CypienWorkspaceSettings.swift`
- **Android:** `android/.../core/CypienWorkspaceSettings.kt`
- Eklenen tipler: `CypienMobileContentSettings`, `CypienContentSlotConfig`, `CypienInterestHierarchy`, `CypienInterestNode`, `CypienInterestDetectRule`, `CypienABTestConfig`, `CypienDynamicContentRule`, `CypienDynamicConditions`, `CypienDynamicContentPayload`, `CypienDynamicImageRule`, `CypienUTMOverrideRule`, `CypienTriggerConfig`, `CypienTriggerCondition`, `CypienTriggerContent`
- Tum yeni alanlar default degerli -> geriye uyumlu

#### 1.5 WorkspaceSettingsFetcher Genisletme (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Core/WorkspaceSettingsFetcher.swift`
- **Android:** `android/.../core/WorkspaceSettingsFetcher.kt`
- Cache key: `cypien_ws_settings_v1` -> `cypien_ws_settings_v2`
- Fallback strateji: once `/script/workspace/mobile-settings`, basarisizsa `/script/workspace/conversion-settings`
- Tum yeni DTO tipleri eklendi ve `toSettings()` icinde parse ediliyor

#### 1.6 Bekleyen Isler
- [ ] Backend: `GET /script/workspace/mobile-settings` endpoint'i (calculation-engine veya CRO core'da)
- [ ] Faz 1 entegrasyon testleri

---

## FAZ 2: INTEREST SISTEMI VE CONTENT DELIVERY ✅

### Amac
Kullanicinin interest'ini backend'den cekip cache'lemek, gelistiricinin `interestDetect()` ile manuel interest tespiti yapabilmesi, ve tag bazli content slot sistemi ile description/image teslimi.

### Tamamlanan Isler

#### 2.1 InterestManager Modulu (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Managers/InterestManager.swift` (YENI)
- **Android:** `android/.../managers/InterestManager.kt` (YENI)
- Backend fetch: `GET {baseURL}/script/user/insterest-data/{userId}`
- Cache: UserDefaults/SharedPreferences (key: `cypien_interest_data_v1`)
- 20 dakika refresh, 30 gun override expiry
- Sub-interest hesaplama (interestHierarchy'den)
- Callback sistemi (`onInterestUpdated`)

#### 2.2 CypienSDK Entegrasyonu + interestDetect API (iOS + Android) ✅
- `CypienSDK.shared.currentInterest` / `CypienSDK.currentInterest` (public property)
- `CypienSDK.shared.interestDetect(source:userType:trigger:)` (public metod)
- `CypienSDK.shared.onInterestUpdated()` (callback registration)
- initialize() icinde InterestManager olusturma + background fetch
- GDPR deleteUserData()'ya interest reset ekleme

#### 2.3 ContentManager + ContentSlot (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Content/ContentManager.swift` + `ContentSlot.swift` (YENI)
- **Android:** `android/.../content/ContentManager.kt` + `ContentSlot.kt` (YENI)
- Tag bazli callback: `onContentReady(tag:callback:)`
- CypienContentResult: `.description`, `.image`, `.empty`, `.error`
- CypienContentAPI wrapper: `CypienSDK.shared.content.fetchDescription/fetchImage`

#### 2.4 Description Fetch Flow (iOS + Android) ✅
- Endpoint: `GET /script/description/{sku}/{segment}/{interest}/{category}?lang=X&subInterests=X,Y`
- SKU sanitization (space split)
- Interest + segment + subInterests otomatik ekleniyor

#### 2.5 Image Fetch Flow (iOS + Android) ✅
- Endpoint: `POST /script/dynamic-content/dynamic-image/get/v2`
- Body: `{ interest, slotTag, type: "mobile", platform: "ios"/"android" }`
- Web'deki xPath yerine slotTag kullaniliyor

#### 2.6 Emitter + GA4 Interest Entegrasyonu (iOS + Android) ✅
- Emitter payload'da `interest` alani artik InterestManager'dan dolu geliyor
- GA4Bridge'de `cypien_interest` zaten event payload'undan okunuyordu, artik dolu

#### 2.7 Bekleyen Isler
- [ ] Backend: dynamic-image endpoint'ine `slotTag` destegi (web xPath yerine)
- [ ] Faz 2 entegrasyon testleri

### Test Plani
1. Interest fetch -> cache -> 20dk refresh
2. interestDetect -> kural eslestirme -> interest set
3. Description fetch -> endpoint dogru URL
4. Image fetch -> slotTag body'de
5. Emitter payload -> interest dolu
6. GA4 -> cypien_interest dolu

---

## FAZ 3: A/B TEST VE DYNAMIC CONTENT ✅

### Amac
Dashboard'dan tanimlanan A/B testleri evaluate etmek, variant atamalari yapmak. Dynamic content kurallarini kosullara gore evaluate edip show/hide/replace kararlari uretmek.

### Tamamlanan Isler

#### 3.1 ABTestManager (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Managers/ABTestManager.swift` (YENI)
- **Android:** `android/.../managers/ABTestManager.kt` (YENI)
- Test tipleri: `PRODUCT_DESCRIPTION_DISABLE`, `PRODUCT_DESCRIPTION`, `PRODUCT_IMAGE`, `DYNAMIC_CONTENT`
- `fromInterest` + `fromSegment` + SKU filtresi
- `random(0-100) < test.percent` -> variant/control assignment
- Variant atamasi: `POST /script/ab-test/save { uid, userId }`
- Cache: UserDefaults/SharedPreferences (key: `cypien_ab_tests_v1`)
- Exposure kaydi otomatik

#### 3.2 DynamicContentManager (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Content/DynamicContentManager.swift` (YENI)
- **Android:** `android/.../content/DynamicContentManager.kt` (YENI)
- Kosullar: screenContains, screenEquals, sessionTimeGte/Lte, scrollDepthGte, inactivityMs, rageTapCount
- Aksiyonlar: `.show(tag, content)`, `.hide(tag)`, `.replace(tag, content)`
- A/B test filtreleme: variant kullanicilari icin linked abTestId kontrolu
- Interest filtreleme: interestId + subInterests eslestirmesi

#### 3.3 CypienSDK Entegrasyonu (iOS + Android) ✅
- `CypienSDK.shared.abTest.isInVariant("exp_123")` / `getVariant("exp_123")`
- `CypienSDK.shared.abTest.evaluate(screenName:sku:)`
- `CypienSDK.shared.dynamicContent.onAction { action in ... }`
- `CypienSDK.shared.dynamicContent.evaluate(screenName:scrollDepth:)`
- initialize() icinde ABTestManager + DynamicContentManager olusturma
- GDPR deleteUserData()'ya reset ekleme

#### 3.4 Emitter Payload Genisletme (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Emitters/Emitter.swift` - interest, cyVariant, abTestExposures aktif
- **Android:** `android/.../emitters/Emitter.kt` - ayni degisiklikler
- `cyVariant` -> `[{experiment_id, variant_id}]`
- `abTestExposures` -> `[{experiment_id, variant_id, exposed_at, page_path}]`

#### 3.5 Bekleyen Isler
- [ ] Faz 3 entegrasyon testleri

### Test Plani
1. A/B test evaluate -> random assignment -> variant/control
2. A/B test save -> backend POST dogru payload
3. DynamicContent evaluate -> kosul eslestirme -> dogru aksiyon
4. A/B test + dynamic content entegrasyonu (variant filtreleme)
5. Emitter payload -> cyVariant + abTestExposures dolu

---

## FAZ 4: UTM OVERRIDE VE TETIKLEYICI SISTEM ✅

### Amac
Deep link parametreleri ile interest/segment override. Kosul bazli tetikleyici icerikler (popup, banner, ghost div, bottom sheet).

### Tamamlanan Isler

#### 4.1 UTM Override (DeepLinkManager Genisletme) (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Managers/DeepLinkManager.swift` (GUNCELLENDI)
- **Android:** `android/.../managers/DeepLinkManager.kt` (GUNCELLENDI)
- Override tipleri: QUERY (deep link query params), PATH (path segment index), STORAGE (UserDefaults/SharedPreferences)
- Regex pattern destegi: `/pattern/flags` formati
- Interest child validation (web ile ayni — interestHierarchy kontrolu)
- Segment override: `ProcessorManager.setSegmentOverride()` (YENI metod)
- Interest override: `InterestManager.setOverride(30 gun)`
- Server sync: `POST /script/utm-overrides { overrideUid }` (fire-and-forget)

#### 4.2 ProcessorManager Segment Override (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Processors/ProcessorManager.swift` (setSegmentOverride eklendi)
- **Android:** `android/.../processors/ProcessorManager.kt` (setSegmentOverride eklendi)
- Dominant segment'i override edip confidence=1.0 ile set eder

#### 4.3 TriggerManager (iOS + Android) ✅
- **iOS:** `ios/Sources/CypienSDK/Content/TriggerManager.swift` (YENI)
- **Android:** `android/.../content/TriggerManager.kt` (YENI)
- Trigger tipleri: popup, banner, toast, bottomSheet, ghostDiv
- 7 kosul tipi: screenView, sessionTime, scrollDepth, inactivity, rageTap, segmentMatch, interestMatch
- Gosterim kontrolu: maxShowCount + cooldownHours (UserDefaults/SharedPreferences ile persist)
- Session bazli duplicate onleme (firedThisSession set)
- Reevaluate metodu: scroll/inactivity degisikliklerinde yeniden degerlendirme

#### 4.4 CypienSDK Entegrasyonu (iOS + Android) ✅
- `CypienSDK.shared.triggers.onTrigger { trigger in ... }` / `CypienSDK.triggers.onTrigger { ... }`
- `CypienSDK.shared.triggers.evaluate(forScreen:)` / `CypienSDK.triggers.evaluate(forScreen:)`
- initialize() icinde TriggerManager olusturma
- GDPR deleteUserData()'ya trigger reset ekleme

#### 4.5 Diger Degisiklikler ✅
- Android `CypienSDK.config` -> `private` -> `internal` (DeepLinkManager erisimi icin)

#### 4.6 Bekleyen Isler
- [ ] Backend: `POST /script/utm-overrides` endpoint'i (calculation-engine)
- [ ] Faz 4 entegrasyon testleri

### Test Plani
1. Deep link QUERY override -> query param eslesmesi -> interest/segment override
2. Deep link PATH override -> path segment eslesmesi -> interest/segment override
3. STORAGE override -> UserDefaults deger eslesmesi -> override
4. Regex pattern destegi -> `/^foo/i` eslesmesi
5. Interest child validation -> interestHierarchy kontrolu
6. TriggerManager evaluate -> kosul eslesmesi -> callback tetiklenmesi
7. maxShowCount asildiginda trigger engellenmesi
8. cooldownHours suresi icinde tekrar engellenmesi
9. Session icinde duplicate fire onlenmesi

---

## FAZ 5: REACT NATIVE BRIDGE GENISLETME ✅

### Amac
Tum yeni ozellikleri (FAZ 2-4) React Native bridge'ine tasimak. NativeEventEmitter ile JS tarafina event gondermek.

### Tamamlanan Isler

#### 5.1 TypeScript Types Genisletme ✅
- **Dosya:** `react-native/src/types.ts` (GUNCELLENDI)
- Yeni tipler: `InterestDetectParams`, `ContentResult`, `FetchDescriptionParams`, `FetchImageParams`, `ABTestVariant`, `DynamicAction`, `TriggerEvent`

#### 5.2 TypeScript API Genisletme ✅
- **Dosya:** `react-native/src/index.ts` (GUNCELLENDI)
- Interest: `getCurrentInterest()`, `getCurrentSubInterests()`, `interestDetect()`
- Content: `content.fetchDescription()`, `content.fetchImage()`
- A/B Test: `abTest.isInVariant()`, `abTest.getVariant()`, `abTest.evaluate()`
- Event Listeners: `onInterestUpdated()`, `onDynamicAction()`, `onTrigger()` (NativeEventEmitter)

#### 5.3 iOS Bridge Genisletme ✅
- **Dosya:** `react-native/ios/CypienRNBridge.swift` (GUNCELLENDI)
- Interest: `getCurrentInterest`, `getCurrentSubInterests`, `interestDetect`
- Content: `fetchDescription` (Promise + onContentReady), `fetchImage`
- A/B Test: `abTestIsInVariant`, `abTestGetVariant`, `abTestEvaluate`
- Event wiring: `wireEventListeners(emitter:)` — interest, dynamic action, trigger event'leri JS'e emit

- **Dosya:** `react-native/ios/CypienSDKModule.h` (GUNCELLENDI)
- `NSObject<RCTBridgeModule>` -> `RCTEventEmitter<RCTBridgeModule>` (event emit destegi)
- `supportedEvents` eklendi: `CypienInterestUpdated`, `CypienDynamicAction`, `CypienTrigger`

- **Dosya:** `react-native/ios/CypienSDKModule.mm` (GUNCELLENDI)
- Yeni ObjC method export'lari (interest, content, abTest)
- `wireEventListenersWithEmitter:` cagirma

#### 5.4 Android Bridge Genisletme ✅
- **Dosya:** `react-native/android/.../CypienSDKModule.kt` (GUNCELLENDI)
- Interest: `getCurrentInterest`, `getCurrentSubInterests`, `interestDetect`
- Content: `fetchDescription` (Promise + onContentReady), `fetchImage`
- A/B Test: `abTestIsInVariant`, `abTestGetVariant`, `abTestEvaluate`
- Event wiring: `wireEventListeners()` — `DeviceEventManagerModule.RCTDeviceEventEmitter` ile JS'e emit
- Content result mapping: `contentResultToMap()` helper

#### 5.5 Native SDK Duzeltmeleri ✅
- iOS `CypienABTestAPI.evaluate(screenName:sku:)` eklendi
- Android `CypienABTestAPI.evaluate(screenName:sku:)` eklendi

#### 5.6 Bekleyen Isler
- [ ] End-to-End testler (mock server + tam flow)
- [ ] Gelistirici entegrasyon dokumantasyonu
- [ ] Flutter bridge (opsiyonel)

---

## FAZ 6: PLATFORM AYRIMI + API KEY GUVENLIK ✅

### Amac
Web ve mobil verileri backend'de ayirt edebilmek icin `platform` alani eklemek. Workspace basina API key generate edip SDK isteklerini dogrulamak.

### Tamamlanan Isler

#### 6.1 Platform Alani (Backend + SDK) ✅
- **Backend:** `calculation-engine/src/tracking/dto/track-event.dto.ts` — `platform?: string` alani eklendi
- **Backend:** `calculation-engine/src/tracking/tracking.service.ts` — `plainEventData`'ya `platform: dto.platform || 'web'` eklendi
- **iOS SDK:** `Emitter.swift` — body'ye `"platform": "ios"` eklendi
- **Android SDK:** `Emitter.kt` — body'ye `"platform": "android"` eklendi
- **Web:** Platform gondermeyen istekler otomatik `"web"` olarak kaydedilir (geriye uyumlu)

#### 6.2 API Key Generate + Dogrulama ✅
- **Backend:** `calculation-engine/src/workspace/workspace.service.ts` (GUNCELLENDI)
  - `getApiKey(workspaceId)` — workspace settings JSON'dan API key okur
  - `generateApiKey(workspaceId)` — `cyp_` + 32 hex char formatinda key uretir
  - `revokeApiKey(workspaceId)` — API key'i siler
- **Backend:** `calculation-engine/src/workspace/workspace.controller.ts` (GUNCELLENDI)
  - `POST /workspace/:id/api-key` — yeni key generate et
  - `GET /workspace/:id/api-key` — key var mi kontrol et (prefix goster, full key gostermez)
  - `DELETE /workspace/:id/api-key` — key'i iptal et
- **Backend:** `calculation-engine/src/tracking/guards/api-key.guard.ts` (YENI)
  - `X-Cypien-Api-Key` header'i + body `api_key` degeri dogrulama
  - 5 dakika in-memory cache (DB'yi her istekte sorgulamaz)
  - Geriye uyumlu: key yoksa istek geciriliyor
  - Fail-open: DB hatasi durumunda tracking durmaz
- **Backend:** `calculation-engine/src/tracking/tracking.controller.ts` — `@UseGuards(ApiKeyGuard)` eklendi
- **Backend:** `calculation-engine/src/tracking/tracking.module.ts` — `ApiKeyGuard` provider olarak eklendi
- **Mobile SDK:** `X-Cypien-Api-Key` header'i zaten her emit'te gonderiliyor (mevcut)

#### 6.3 Bekleyen Isler
- [ ] Dashboard: API key gosterim + yenileme UI
- [ ] Dashboard: "Mobil SDK Kurulum" sayfasi (workspaceId + apiKey + snippet'ler)

---

## MIMARI NOTLAR

### Remote Config Sistemi
- Dashboard'dan degistirilebilir, SDK update gerektirmez
- Endpoint: `GET /script/workspace/mobile-settings?workspace_id=X`
- Cache: UserDefaults, TTL 1 saat, stale-while-revalidate
- Tum fazlardaki kurallar bu config'den gelir

### Tag Bazli Content Slot (Web'deki XPath'in Karsiligi)
- Web: XPath ile DOM element bul -> innerHTML degistir
- Mobil: Gelistirici sabit tag koyar -> SDK callback ile icerik verir
- Neden: Mobilde DOM yok, native view'lar var

### 3 Temel Icerik Metrigi
1. **Description** - Segment + interest bazli kisisellestirilmis metin
2. **Image/Thumbnail** - Interest bazli degisen gorseller (3 boyut: thumb, main, zoom)
3. **Trigger** - Kosul bazli popup/banner/ghost div/bottom sheet

### Backend Payload (TrackEventDto)
Mobile SDK'nin gonderdigi payload calculation-engine'in beklentisine uyumlu olmali:
```
workspaceId, temp_uid, userId, sessionId, session, sessionMetrics,
pageData, conversionData, segmentScores, patternScores,
interest (FAZ 2), bounceRisk, conversionIntent,
cyVariant (FAZ 3), abTestExposures (FAZ 3), utmData (FAZ 4)
```
