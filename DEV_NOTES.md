# 市集開單 · 開發者備註（DEV NOTES）— v40

單檔 HTML／vanilla JS／冇框架／冇 build step。呢份係 code-level 筆記；用戶向嘅說明睇 `README.md`。

---

## 檔案結構

```
index.html            主程式（全部 CSS/JS 內嵌；<script> 一個）
manifest.webmanifest  PWA 設定
sw.js                 service worker（網絡優先 + 離線快取；CACHE = 'marketpos-vNN'）
icon-192.png / icon-512.png
README.md             用戶指南
DEV_NOTES.md          本檔
```

改完流程：抽 `<script>` → `node --check` → 瀏覽器實測 → 升 `sw.js` CACHE → zip → 交付。

---

## State（`S`，存 localStorage key `marketpos.v1`）

```js
S = {
  products: [{ id, name, nameEn, price, stock, cat, catEn,
               image, archived, sortOrder, stockResetAt }],
  sales:    [{ id, time, lines:[{productId,name,nameEn,cat,catEn,
                                 unitPrice,qty,gross,discount,net}],
               payMethod, note, total, bagFee, calcTotal,
               roundAdj, roundMode, roundUnit,
               noChange, cashGiven, change, noChangePaid,
               subtotal, discount, bundleSaved,
               orderZhe, orderSaved, promos:[{desc,off}] }],
  stallName, qrCodes:{}, enabledPays:[], pendingCats:[], quickCats:[],
  round: { cash:{mode,unit}, epay:{mode,unit} },
  promo: { orderZhe, bundles:[{kind,value,fixedLimit,items,targetId,targetCat}] },
  lang: 'zh' | 'en',
  stockLog: [{ id, productId, type:'in'|'count'|'out',
               qty, time, note, expect, diff }]
}
```

**`BLANK()`** = 空預設。`load()` 逐個欄位正規化（壞值退回預設，唔會炸）；
`save()` → `localStorage.setItem(KEY, JSON.stringify(S))`，失敗 toast「儲存空間滿」。

**`load()` 要做嘅正規化（重要，唔好刪）**：
- `products[].sortOrder == null → 0`
- `sales[].lines[]`：冇 `name` → 用 `productId` 查返；冇 `cat` → `catOf(product)`
- `enabledPays` 空 → 退回 `ALL_PAYS`
- `round` → 每個 mode/unit 驗證
- `lang` → 只接受 zh／en
- `stockLog` → filter 有 productId 同 finite qty

---

## 語言（i18n）

```js
const LANGS = { zh:'中文', en:'English' };
let lang = 'zh';                        // 同一個 var（唔好再開 curLang）
const STR = { navSell:['開單','Sell'], ... };   // [zh, en]
const T = k => STR[k] ? STR[k][lang==='en'?1:0] : k;
```

- 所有新字串 → 加落 `STR`，用 `T('key')`；inline 用 `lang==='en' ? 'x' : 'y'`
- 變數名有 `E = lang === 'en'`  shorthand（部分 function 用）
- **雙語貨品**：`nameOf(p)` / `catNameOf(p)` — en 用 `nameEn`/`catEn`，冇填 fallback 中文
- **各類別**：`catEnOf(cat)` ＝ 喺 products 搵有呢個 `cat`、拎佢 `catEn`；`catDisp(c)`
- **單據行**：`lineName(l)` / `lineCat(l)`（en 用 `l.nameEn`/`l.catEn`，冇 fallback）
- 付款方式：`enPayLabel(m)` → 現金 Cash、轉數快 FPS、支付寶 AlipayHK
- 日期：`prettyDate(k)`（中 12月15日、英 Dec 15, 2026 Tuesday）；CSV 用 `csvDate(ts)`（英 `2026-12-15`）
- 折數：`zheLabel(n)`（中 九折、英 10% off）
- 抹毫子：`ROUND_MODES` / `ROUND_MODES_EN` + `rmLabel(m)`
- 全單 label：`orderLabel()`（中 全單、英 Order）

**唔好**寫死中文喺 HTML 字串入面 — 要 superset `lang==='en'? ... : ...`

---

## 計算核心

### `remaining(p)` — Stock 錨點算式

```js
function stockAnchor(p)      // 錨點 = 最後 count（有）、否則舊 stockResetAt、否則開檔 0
function stockLogOf(pid)     // 該貨品 stockLog（時間倒序）
function remaining(p){
  if(p.stock == null) return null;                  // 不限數量 → null
  const a = stockAnchor(p);
  const after = S.stockLog.filter(l => l.productId===p.id && l.time > a.time);
  let ins=0, outs=0;
  for(const l of after){ if(l.type==='in') ins += l.qty; else if(l.type==='out') outs += Math.abs(l.qty); }
  return Math.max(0, a.qty + ins - outs - soldQty(p.id, a.time));
}
```

**注意 `>` 唔係 `>=`**：時間比較要用 `>`，`>=` 會將錨點嗰個 count 自己都計（bug）。

### `pushStockLog(productId, type, qty, note)`
- `type:'in' | 'count' | 'out'`
- `count` → 自動計 `expect`（錨點 + Σin − Σout − Σ賣）同 `diff = qty − expect`
- 時間 `Date.now()`；**同一毫秒多筆要小心**（測試時用 `await sleep(5)` 隔開）

### `noChangeExtraOf(s, tot)` — 多收
```js
function noChangeExtraOf(s, tot){
  if(!s || !s.noChange) return 0;
  const paid = (s.noChangePaid != null) ? s.noChangePaid : s.cashGiven;  // 舊單退回 cashGiven
  if(paid == null) return 0;
  return r2(paid - (tot != null ? tot : (s.total || 0)));
}
```
`summaryFor()`（C 段）用返呢個；`csvSales()`（B 段）都用返。

### 優惠 `calcCart()`
- 先計每件貨品組合（`pickBestCombos()` — 一件貨品最多一個組合，唔疊加）
- 再用折後小計計全單折數
- 回傳 `{ lines, subtotal, saved, bundleSaved, orderZhe, orderSaved, applied }`
- 膠袋費加喺 `calc.total + bag`；然後 `roundFor(pay, total)`

### 抹毫子
```js
S.round = { cash:{mode,unit}, epay:{mode,unit} };
const ROUND_MODES = { off:'唔抹（收足）', down:'向下抹（收少啲）', up:'向上進（收多啲）', half:'四捨五入' };
const ROUND_UNITS = [0.5,1,5,10];
roundCfg()        // 正規化壞值 → off
roundFor(pay, amt) // 回 { amount, adj, mode, unit }
roundLabel(c)      // 例如「向下抹（收少啲） · $1」
```

---

## 收款流程 / `cartStep`

```
cartStep = 'items' | 'pay'
```
- `'items'`：核對貨品 — lines + promoBox + totalRow；掣 清空 / 確認
- `'pay'`：收款 — 件數＋總數；付款方式 `#paychips`（`.chip`）；`curPay` 決定現金區定 QR
- `pickPay(el)`：非現金 → `showQrFull(curPay)`（即刻彈全螢幕 QR）；現金 → `paintCart()`
- `showQrFull()`：全螢幕 QR，`.qfbtns` = `‹ 返回` ＋ `確認收款`
- `checkout()`：寫 sale → 已收款畫面 `paintCart(sale)`

**要 reset 嘅 state**：`payOverride`、`noChangeOn`、`bagFeeOn`、`cashGiven`；`pickPay` 換方式重設。

---

## CSS 關鍵位

- 主題：`--olive:#5F6722`、`--clay:#9D7834`、`--green:#4E5A1C`、`--ink:#2B2B24`、
  `--danger:#A63A2C`、`--surface:#FFFDF2`、`--line`、`--muted`、`--safe-b`
- `#app`：`height:100vh; height:100dvh`（兩行 fallback）
- `.sheet`：`max-height:92%` ＋ `@supports (max-height:100dvh){ .sheet{max-height:92dvh} }`
- **Firefox 手機一定要**：
  ```css
  .sheet .fixedfoot{flex:0 1 auto; min-height:0; overflow-y:auto;
    overscroll-behavior:contain; -webkit-overflow-scrolling:touch}
  .sheet .sheetbody{flex-basis:auto}
  ```
  原因：Firefox 將 `.sheetbody`（`flex:1 1 auto`）計成 0 高 → 內容喺 `.fixedfoot` 全部冇得滾。
- 字級層級：`.totalrow .amt{font-size:22px}`、`.payrow .v{font-size:34px}`（實收做主角）
- 冇相卡：`.card.noimg .nm{font-size:19.5px; display:block; -webkit-line-clamp:none}`；價錢 20px 唔變
- `.noretbig`（olive 58px、17px/800、圓圈 ○/✓）；`.bagbig`（赭褐 56px）
- `.catbar/.catscroll`：sticky 橫向掃類別 chip，漸變提示
- `.stkb` / `.stab`：Stock tab（3 個）
- 圖示：**✎** 改剩量、**≡** Stock 紀錄、**📦** 收起、**🗑** 刪除

---

## CSV 四段

```js
csvNf(n)              // r2(Number(n)||0).toFixed(2)
csvRow(arr)           // CSV 一條線（自動加引號）
csvDate(ts)           // 英 2026-12-15 / 中 12月15日
csvHd('A'|'B'|'C'|'D') // 標題列（zh / en 各一套常量）
csvItems(sales)       // A · 一列一貨品（優惠按比例分攤）
csvSales(sales)       // B · 一單一行（付款方式、唔使找續、客人俾、找續、多收、應收）
csvSummary(dsets)     // C · 每日總覽（＋唔使找續單數、多收）
csvStockLog(dsets)    // D · Stock 紀錄（動作、數量、應有、差、備註）
csvBuild(dsets)       // 拼 A/B/C/D（# 標題；只有有資料嘅段加入）
csvRangeText()        // 依 csvRangeN（1/3/7/14/30）
csvDownload()         // .csv 檔（\ufeff BOM）
csvCopy()             // clipboard，失敗 fallback textarea
```

**B 段欄位（v36–v37 之後）**：
`日期,檔口,單號,時間,付款方式,件數,原價,優惠,膠袋費,抹毫子,唔使找續,客人俾,找續,多收,應收,貨品明細`
- 唔使找續 `Y`／留空；`cashGiven`／`change` 冇 → `''`（**唔好 csvNf**）
- `多收 = noChangeExtraOf(sl, tot)`（唔使找續嗰單 = cashGiven − tot）
- 應收 = `calcTotal ?? r2(lineGross − off)`；實收 = `tot`

**英文 header 一套**：`Date,Stall,Sale no,Time,Payment method,Items,Gross,Discount,Bag fee,Rounding,No change,Got,Change,Overpaid,Due,Items detail`

---

## 產出／上載

1. `cp index.html sw.js README.md DEV_NOTES.md /root/marketpos-deploy/`
2. `sw.js` 升 `CACHE = 'marketpos-vNN'`（**一定要升** — 否則 client 攞舊 cache）
3. `git add -A && git commit -m "..." && git push origin master:main`
   - deploy key 已 terminal set；remote 係 SSH `git@github.com:tamatamagin/marketpos.git`
   - 本地 branch `master` → 遠端 `main`：用 `master:main`
4. zip 交付：`zip -j 市集開單_XXX.zip index.html sw.js`
5. 單檔離線版：inline manifest data URI + icon base64，**冇 sw**（`市集開單_離線單檔.html`）

---

## 測試

```bash
# 語法檢查
/root/.venv-office/bin/python -c "
import re; src=open('/root/marketpos/index.html').read()
open('/tmp/app.js','w').write('\n'.join(re.findall(r'<script>(.*?)</script>', src, re.S)))"
node --check /tmp/app.js

# 本機 serve（cwd /root/marketpos-deploy）
python3 -m http.server 8899
```

**Playwright**（真 390px viewport）：
```
/tmp/pwvenv/bin/python
chromium: /root/.cache/ms-playwright/chromium-1208/chrome-linux64/chrome
firefox : /root/.cache/ms-playwright/firefox-1586/firefox
```
重要：Playwright 嘅 `pg.evaluate()` 如果 JS 冇 `return` 會拎唔到值；cast 寫 `()=>{ ...; return x; }`。

**「問題」陷阱（v37 → v38 那個 bug）**：
- 新功能寫落 `sale` 但舊單冇嗰個欄 → 計算要用 `!= null` 保護、退回舊欄
- 例：`noChangePaid` 冇 → 用 `cashGiven`（見 `noChangeExtraOf`）

---

## 常見改動位（逐個）

| 想改 | 搵邊度 |
|---|---|
| 開單卡片 | `sellCard(p)` |
| 類別 chip 列 | `renderSell()` `.catbar` / `sellCats()` / `setSellCat()` |
| 產品列 | `prodRow(p, dim)` |
| 產品編輯器 | `editProduct()` / `saveProduct()` / `paintCatField()` |
| 收款 sheet | `paintCart()` / `cashBlockHtml()` / `qrBlockHtml()` |
| QR 全螢幕 | `showQrFull()` / `checkout()` |
| Stock | `openStockAction()` / `saveStockAction()` / `openStockLog()` / `pushStockLog()` / `remaining()` |
| 埋數 | `renderSum()` / `summaryFor(key)` |
| 設定 | `renderSet()` / `roundRows()` / `setLang()` |
| CSV | `csvBuild()` / `csvItems()` / `csvSales()` / `csvSummary()` / `csvStockLog()` |
| 報告 | `reportText()` |

---

## 陷阱清單

1. **`>=` vs `>`** 喺時間比較 → 錨點嗰個 log 會被計埋
2. **舊單缺欄位** → 用 `!= null` fallback（唔好直接 `s.foo`）
3. **`load()` 正規化** → 新欄位要喺 `load()` 有 default
4. **`save()` 失敗** → toast 已寫；回 false
5. **`load()` 重建 S** → 要每個欄位都複製（以前漏 `round` 欄 → 存檔後唔記得）
6. **變數重複定義** → 以前 `let curLang` vs `let lang` 兩個都寫 → 用一個（`lang`）
7. **`p.name` 未 `esc()`** → 用 `nameOf(p)` + `esc()`
8. **英文 mode 漏中文** → 唔好寫死中文，見「語言」段
9. **`p.stock == null`** → 不限數量（`remaining` 回 null），唔好當 0
10. **`Date.now()` 同毫秒** → 測試時要用 `await sleep(5)` 隔開

---

## 已知限制（技術層）

- localStorage 5MB：相片壓縮後每張 4–90KB，50 件貨左右
- 冇多部電話同步（localStorage 每部獨立）
- 冇 IndexedDB fallback

---

## 參考

- 用戶向說明：`README.md`
- 用戶指南 + 開發者備註分工：用戶向睇 README，code 細節睇本檔
