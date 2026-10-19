# 交接 state 合併：每個 vertex 再省 2 拍、triangle 再省 1 拍

本次接在 index 與原始 x／y／z 五拍讀取之後，合併三處交接。核心是讓同一個上升緣完成可並行的工作，同時保留 SRAM 必要的提交時間。

## 1. SCREEN_CAPTURE 直接送出 x 寫入

原本先把螢幕座標存入 `screen_x/y`，下一拍 `WRITE_X` 才送到 SRAM 輸出暫存器。現在由 `SCREEN_CAPTURE` 直接保存到 `addrv/wdatav/wev`，不再經過 `screen_x/y` 暫存器：

```verilog
addrv  <= vertex_base;
wdatav <= screen_x_result;
wev    <= 1'b1;
```

下一拍 `WRITE_Y` 使用 `screen_y_result` 送出 y 寫入。這段期間 `ndc_x/y` 不變，因此兩個 screen 組合結果穩定；原本的浮點計算順序與精度相同。

輸出仍全部在上升緣更新。`SCREEN_CAPTURE` 是送出 x 寫入的那拍，SRAM 於下一個上升緣才提交 x。

## 2. WRITE_DONE 同時推進 vertex

原本 `WRITE_DONE` 提交 y、拉低 `wev`，再由 `NEXT_VERTEX` 更新索引。現在這兩項工作同拍完成：SRAM 使用上升緣前的地址／資料提交 y；Core 的 `<=` 更新在之後生效，不會改掉本次提交的地址。

| 上升緣前的 state | Core 此拍動作 | Vertex SRAM 此拍動作 |
|---|---|---|
| `SCREEN_CAPTURE` | 送出 x 地址／結果、`wev=1` | 仍是讀取 |
| `WRITE_Y` | 送出 y 地址／結果、`wev=1` | 提交 x |
| `WRITE_DONE` | `wev=0`；若還有頂點，index 加 1、base 加 3 | 使用舊輸出提交 y |
| 下一個入口 state | 開始下一頂點，或開始三角形，或保持完成 | `wev=0`，不重複寫入 |

最後頂點保留其 index/base。若沒有 triangle，`WRITE_DONE` 可直接進入 `HOLD`；y 已在該上升緣提交，`finish` 在同一個 edge 的 nonblocking 更新後才變成 1。

頂點流程從：

```text
五拍讀取 → VIEW → PROJ → NDC → SCREEN → WRITE_X → WRITE_Y → WRITE_DONE → NEXT_VERTEX
```

變成：

```text
五拍讀取 → VIEW → PROJ → NDC → SCREEN（送 x）→ WRITE_Y → WRITE_DONE（交接）
```

每個頂點由 **13 → 11 拍**。`WRITE_X` 與 `NEXT_VERTEX` 已移除，其餘 state 編碼保留。

## 3. BBOX_CAPTURE 同時設定第一個 pixel

現在 `BBOX_CAPTURE` 保存 bbox、outside 與整數界限時，也載入有效 bbox 的第一個 pixel：

```verilog
bbox_x_start <= bbox_x_start_result;
bbox_y_start <= bbox_y_start_result;
pixel_x      <= bbox_x_start_result;
pixel_y      <= bbox_y_start_result;
```

右側必須用 **`_result`**。在這個 edge 中，直接讀 `bbox_x_start/y_start` 仍會拿到上一個三角形的界限。

跳轉也使用 `bbox_outside_result`，避免誤用舊的 `bbox_outside`：

```text
有效 bbox：BBOX_CAPTURE（保存界限、載入起點）→ PIXEL_SCAN
畫面外：  BBOX_CAPTURE → NEXT_TRIANGLE
```

第一個 `PIXEL_SCAN` edge 之前，起點已穩定一整拍，可供中心座標與外積計算。原本的 `PIXEL_INIT` 已移除，因此所有三角形都省 1 拍，包含畫面外者；每個 triangle 由 **`26 + Nscan` → `25 + Nscan`**。

## 4. 最後 Frame 寫入仍在 NEXT_TRIANGLE 提交

`NEXT_TRIANGLE` 保留一拍。最後候選點在 `PIXEL_SCAN` 登錄寫入，下一個 `NEXT_TRIANGLE` edge 才真正提交；最後一個三角形也在這個 edge 之後才拉高 `finish`。

```text
最後 PIXEL_SCAN：保存最後寫入輸出 → 進入 NEXT_TRIANGLE
NEXT_TRIANGLE：  SRAM 提交最後寫入 → 前往下個 triangle 或 HOLD
```

本輪沒有將下一個 triangle 的讀取移入這拍；目前的三個 index 五拍讀取與六個 screen 座標十八拍讀取維持原排程。

## 5. 省下多少 cycles？

相對於 x／y／z 五拍讀取版，一般非空輸入：

```text
本輪節省 = 2*nvertex + ntriangle
新總成本 = 11*nvertex + 25*ntriangle + sum(Nscan) + 1
```

`Nscan` 是 bbox 候選點數；本次沒有改變掃描範圍或 coverage 算術。只有頂點、零 triangle 的場景仍省 `2*nvertex`；`nvertex=0` 的防禦分支直接完成，不處理 triangle。

## 6. TB 如何跟上新時序？

- 頂點檢查以兩筆實際 SRAM 寫入提交作為完成依據，在下一個 falling edge 比對 x/y 記憶體、完整轉換結果、原 z，以及已推進或保持的 index/base。最後頂點直接進入 `HOLD` 時也會檢查。
- 移除依賴 `NEXT_VERTEX` 的監測條件。screen 結果改從 `screen_x/y_result` 與實際 SRAM 保存值核對。
- 在 bbox 後第一個 `PIXEL_SCAN` 或畫面外的 `NEXT_TRIANGLE` edge 擷取已登錄界限，隨即檢查第一個 pixel 或零掃描；不用等待已移除的 `PIXEL_INIT`。
- Frame 寫入仍依 SRAM 實際取用的 edge 核對，並檢查最後提交、`finish` 與穩定 `HOLD`。
- 自訂壓力工具的外部 Python bbox 檢查改接新的初始化觀察點；測資與 reference 算術相同。

## 7. 課程伺服器驗證

從 `1151_hw2/01_rtl` 執行：

```sh
for p in p1 p2 p3 p4; do
    vcs -f rtl.f +PATTERN="$p" -full64 -R -debug_access+all +v2k -sverilog +CHECK_VERTICES
done
sg_shell -tcl lint.tcl
```

本機使用 Icarus、C FP32 VPI 與自寫 DW 行為模型；它不能取代正式課程 VCS／DW、SpyGlass 與合成時序分析。

## 8. 本機公開測資實測

p1–p4 詳細模式皆通過原始作業 Frame golden 與完整轉換／讀取／coverage／寫入檢查；p2 一般模式也通過。

| Pattern | 上一版 cycles | 本次 cycles | 再省 |
|---|---:|---:|---:|
| p1 | 64,862 | 62,590 | 2,272 |
| p2 | 1,361,305 | 1,278,227 | 83,078 |
| p3 | 1,333,354 | 1,250,276 | 83,078 |
| p4 | 1,340,253 | 1,257,175 | 83,078 |

每個 pattern 恰好省 `2*nvertex + ntriangle`。結果與來源 hashes 見 [public results](../02_verify/build/state_handoff_public/results.json)。新版尚未執行正式課程 VCS／DW、SpyGlass 或合成時序分析。

另外，111 個 directed／random／數量上限案例全部通過，包含 65,535 vertices、65,535 triangles、零 triangle 與零尺寸。逐例核對後，節省量都符合 `2*nvertex + 實際處理的 triangle 數量`，候選點數與寫入數也與上一版相同；RTL／TB hashes 與測試時一致，SRAM／FP helper 模組未變。

已知 `p140_fp32_bbox_precision` 數值診斷沿用排除：精確幾何覆蓋 0 點，逐步 FP32 全畫面 reference 因捨入得到 7 點；官方 golden 未知。本次未改動它的輸入、reference 或 coverage 算術。完整記錄見 [stress results](../02_verify/build/state_handoff/results.json) 與 [cycle／hash verification](../02_verify/build/state_handoff/verification.json)。
