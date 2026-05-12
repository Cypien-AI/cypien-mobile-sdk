# TODO: Mobile Content Modules — category_description, product_title, product_subtitle

## Durum
`product_description` ve `product_image` modülleri tam çalışıyor.  
Aşağıdaki 3 modül web'de destekleniyor ama mobil stack'te henüz endpoint yok.

---

## Eksik Modüller

| Modül | calc-engine endpoint | gateway endpoint | iOS SDK |
|-------|---------------------|-----------------|---------|
| `category_description` | ❌ yok | ❌ yok | ❌ yok |
| `product_title` | ❌ yok | ❌ yok | ❌ yok |
| `product_subtitle` | ❌ yok | ❌ yok | ❌ yok |

---

## Web'deki Akış (referans)

- Endpoint: `POST /script/dynamic-content/v2/get`
- Request body:
  ```json
  {
    "type": "category_description | product_title | product_subtitle",
    "sku": "<ürün SKU>",
    "category": "<opsiyonel>",
    "interest": "<interest ID>",
    "subInterests": ["..."],
    "lang": "<dil kodu>"
  }
  ```
- Response:
  ```json
  { "data": "<metin içeriği>", "interestId": "<serve edilen interest ID>" }
  ```
- `fireContentViewedEvent` → `cypien_content_viewed` event'i fırlatılıyor
  - Param key: `cypien_product_title_interest_id`, `cypien_category_description_interest_id`, `cypien_product_subtitle_interest_id`
  - `showing-interest.sql.ts`'in `SHOWING_INTEREST_COLS` listesinde bu key'ler var

---

## Yapılacaklar

### 1. calculation-engine — `workspace.service.ts` + `workspace.controller.ts`

Mevcut `getMobileDescription` metodunu model olarak kullan.  
DB tabloları tespit edilmeli (muhtemelen `ProductTitle`, `ProductTitleVariant`, `CategoryDescription`, vb.).

```
GET /workspace/mobile/content/:type/:sku/:segment/:interest/:category
  ?workspaceId=X&subInterests=X,Y
```

veya ayrı endpoint'ler:
```
GET /workspace/mobile/title/:sku/:segment/:interest/:category
GET /workspace/mobile/subtitle/:sku/:segment/:interest/:category
GET /workspace/mobile/category-description/:sku/:segment/:interest/:category
```

### 2. cypien-cro-gateway — `mobile.controller.ts` + `mobile.service.ts`

`getDescription` metodunu model olarak kullan. Gateway sadece proxy — calc-engine'e yönlendirir.

```
GET /script/mobile/title/:sku/:segment/:interest/:category
GET /script/mobile/subtitle/:sku/:segment/:interest/:category
GET /script/mobile/category-description/:sku/:segment/:interest/:category
```

### 3. cypien-mobile-sdk — `ContentManager.swift`

`fetchDescription` metodunu model olarak kullan. Her modül için:
- API'den `data` + `interestId` al
- `deliverResult(tag:, result: .description(text:))` çağır
- `fireContentViewedEvent(interestId:, module: "product_title")` çağır

```swift
func fetchProductTitle(sku: String, tag: String, category: String? = nil, lang: String? = nil) async
func fetchProductSubtitle(sku: String, tag: String, category: String? = nil, lang: String? = nil) async
func fetchCategoryDescription(sku: String, tag: String, category: String? = nil, lang: String? = nil) async
```

`autoFetchContent` switch'ine de yeni case'ler eklenecek:
```swift
case "product_title":    // SKU gerekli — developer manuel çağırır
case "product_subtitle": // SKU gerekli — developer manuel çağırır
case "category_description": // SKU gerekli — developer manuel çağırır
```

---

## Öncelik

Düşük — `product_description` ve `product_image` çalıştığı sürece showing-interest zinciri işliyor.  
Bu modüller ek kişiselleştirme kanalları açar ama zorunlu değil.
