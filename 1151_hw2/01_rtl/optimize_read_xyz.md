# 原始 vertex 讀取：x／y／z 從 9 拍縮短為 5 拍

這次使用與 [i／j／k 連續讀取](optimize_read_ijk.md) 相同的排程，讓原始頂點的三個座標重疊讀取。每個 vertex 的總處理時間從 **17 拍降為 13 拍**。

本文件保留「剛完成 x／y／z 五拍讀取」時的成本與驗證結果。後續已合併交接 state，現在每個 vertex 共 **11 拍**、每個 triangle 共 **`25 + Nscan` 拍**；五拍讀取本身相同，新的寫回／bbox 時序見 [optimize_handoff_states.md](optimize_handoff_states.md)。

## 1. 讀取的資料與地址

`vertex_base = 3 × vertex_idx`，指向目前頂點在 Vertex SRAM 的起始 word：

| 地址 | 原始內容 | Core 保存位置 |
|---|---|---|
| `vertex_base` | x | `vertex_x` |
| `vertex_base + 1` | y | `vertex_y` |
| `vertex_base + 2` | z | `vertex_z` |

這裡讀的是 view transform 前的原始 3D 座標。三角形組裝時讀取的 `tri_ix／iy／jx／jy／kx／ky` 是另一個階段，仍使用原本的六筆座標讀取流程。

## 2. 為什麼需要三個上升緣？

Core 的 `addrv` 與 SRAM 的 `rdatav` 都在上升緣使用 `<=` 更新。同一個上升緣取用的都是更新前的值：

```text
① Core 更新 x 地址
② SRAM 讀取 x，上升緣後更新 rdatav
③ Core 才能把 x 存入 vertex_x
```

這次保留必要的資料延遲，在②同時送 y、③同時送 z，讓不同筆讀取重疊。

## 3. 優化前：9 拍

| 上升緣 | State | Core 更新 `addrv` | Core 接收資料 |
|---|---|---|---|
| ① | `READ_X_ADDR` | `vertex_base` | — |
| ② | `READ_X_WAIT` | — | — |
| ③ | `READ_X_CAPTURE` | — | x → `vertex_x` |
| ④ | `READ_Y_ADDR` | `vertex_base + 1` | — |
| ⑤ | `READ_Y_WAIT` | — | — |
| ⑥ | `READ_Y_CAPTURE` | — | y → `vertex_y` |
| ⑦ | `READ_Z_ADDR` | `vertex_base + 2` | — |
| ⑧ | `READ_Z_WAIT` | — | — |
| ⑨ | `READ_Z_CAPTURE` | — | z → `vertex_z` |

## 4. 優化後：5 拍

| 上升緣 | State | Core 更新 `addrv` | SRAM 此上升緣讀取的地址 | Core 接收資料 |
|---|---|---|---|---|
| ① | `READ_X_ADDR` | `vertex_base` | 舊地址 | — |
| ② | `READ_X_WAIT` | `vertex_base + 1` | x 地址 | — |
| ③ | `READ_X_CAPTURE` | `vertex_base + 2` | y 地址 | x → `vertex_x` |
| ④ | `READ_Y_CAPTURE` | — | z 地址 | y → `vertex_y` |
| ⑤ | `READ_Z_CAPTURE` | — | z 地址，重複讀取 | z → `vertex_z` |

「—」代表 Core 沒有更新該項目；`wev=0` 時 SRAM 仍每拍讀取，所以⑤會再次讀 z，但 Core 只保存需要的回應。

`READ_X_WAIT` 現在負責送 y；`READ_X_CAPTURE` 同時保存 x、送 z。當下的 `rdatav` 來自較早的請求，與剛更新的 `addrv` 可以指向不同資料。

```text
READ_X_ADDR
    ↓
READ_X_WAIT
    ↓
READ_X_CAPTURE
    ↓
READ_Y_CAPTURE
    ↓
READ_Z_CAPTURE
    ↓
VIEW_CAPTURE
```

`READ_Y_ADDR／WAIT` 與 `READ_Z_ADDR／WAIT` 已移除，其餘 state 數值保留。第五拍更新 `vertex_z` 後，view 組合電路會依完整 x／y／z 計算；下一拍 `VIEW_CAPTURE` 才保存結果，因此不會使用前一個頂點的 z。

## 5. 每個 vertex 從 17 拍變成 13 拍

| 工作 | 優化前 | 本次優化後 |
|---|---:|---:|
| 原始 x／y／z 讀取 | 9 | 5 |
| View／Projection／NDC／Screen capture | 4 | 4 |
| WRITE_X／WRITE_Y／WRITE_DONE／NEXT_VERTEX | 4 | 4 |
| 合計 | 17 | **13** |

本次預期再省 `4 × nvertex` 拍，包括沒有被任何三角形引用的頂點；所有頂點仍會完成轉換。

加上前一階段完成的 index 五拍讀取，一般非空輸入依目前 TB 的計數方式為：

```text
總 cycles = 13 × nvertex + 26 × ntriangle + 所有 bbox 的 Nscan 總和 + 1
```

例如 p2 有 25,484 個 vertex，預期從 index 優化後的 1,463,241 再省 101,936，得到 **1,361,305 cycles**。這個數字尚未包含六個 triangle screen 座標的連續讀取優化。

## 6. 驗證重點

[test.v](test.v) 的 `check_vertex_read` 逐拍確認：

- 地址依序為 `3 × vertex_idx + 0／1／2`，而且讀取期間 `wev=0`。
- x／y／z 回應分別等於原始輸入快照，避免收到前一筆資料或混到下一個頂點。
- 每個頂點開始讀取時，前一個頂點的兩筆 screen 寫入已經完成。

既有檢查也會確認完整 view／projection／NDC／screen 結果、SRAM 寫回、三角形 coverage、finish 與作業 Frame golden。

課程伺服器的正式驗證指令，從 `01_rtl` 執行：

```sh
for p in p1 p2 p3 p4; do
    vcs -f rtl.f +PATTERN="$p" -full64 -R -debug_access+all +v2k -sverilog +CHECK_VERTICES
done
sg_shell -tcl lint.tcl
```

## 7. 本機實測結果

以下使用 Icarus、C FP32 VPI 與自寫 DW 行為替身；p1–p4 的詳細模式均通過原始作業 Frame golden 與完整階段檢查：

| Pattern | 上一版：index 已優化 | 本次：vertex 也優化 | 本次再省 |
|---|---:|---:|---:|
| p1 | 67,646 | 64,862 | 2,784 |
| p2 | 1,463,241 | 1,361,305 | 101,936 |
| p3 | 1,435,290 | 1,333,354 | 101,936 |
| p4 | 1,442,189 | 1,340,253 | 101,936 |

p2 一般模式也通過相同的 Frame golden 比對，cycles 與詳細模式相同。每個 pattern 都恰好再省 `4 × nvertex`。記錄與來源 hashes 見 [public results](../02_verify/build/xyz_read5_public/results.json)。

另外，111 個既有 directed／random／數量上限案例全部通過，包含 65,535 個 vertex 與 65,535 個 triangle；逐一核對後，每個案例都恰好比上一版再省 `4 × nvertex` 拍。已知的 `p140_fp32_bbox_precision` 數值診斷未納入本次回歸：其精確幾何覆蓋為 0，但逐步 FP32 reference 因捨入得到 7 點；本次未改動該案例或 coverage 算術。

本機結果與目前 RTL／TB 的 SHA-256 已核對一致，SRAM 與 FP helper 模組也與上一版相同。詳見 [stress results](../02_verify/build/xyz_read5/results.json) 與 [cycle／hash verification](../02_verify/build/xyz_read5/verification.json)。

本機行為模型不等於正式 DW；新版尚未在課程伺服器執行 VCS／DW、SpyGlass 或合成時序分析。
