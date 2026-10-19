# 三角形 index 讀取：從 9 拍縮短為 5 拍

目前已在 [core.v](core.v) 實作五拍讀取。這次調整 Index SRAM 的 i／j／k 讀取排程；後面的六個 screen 座標仍各走 `READ_TRI_ADDR → READ_TRI_WAIT → READ_TRI_CAPTURE`。

## 1. 我們要讀的是什麼？

每個三角形在 Index SRAM 占三個 word。`triangle_base` 是目前三角形的起始地址：

| Index SRAM 地址 | 內容 | Core 保存位置 |
|---|---|---|
| `triangle_base` | 第一個頂點的編號 i | `tri_i` |
| `triangle_base + 1` | 第二個頂點的編號 j | `tri_j` |
| `triangle_base + 2` | 第三個頂點的編號 k | `tri_k` |

i／j／k 是讀回來的頂點編號。表格中的「送 i 地址」，指的是把 `addri` 設成 `triangle_base`。

## 2. 為什麼送地址後，不能下一拍就擷取？

Core 的地址與同步 SRAM 的讀取輸出都在上升緣使用 nonblocking assignment（`<=`）更新：

```verilog
// Core：送出目前三角形的第一個 index 地址。
addri <= triangle_base;

// SRAM：示意讀取分支；兩者位於不同的 always block。
rdatai <= mem[addri];
```

同一個上升緣，兩邊右式都使用更新前的值：

1. **① Core 送地址：** 上升緣後 `addri` 才變成 i 地址；SRAM 這個上升緣看到的仍是舊地址。
2. **② SRAM 讀 i：** 上升緣後 `rdatai` 才變成 i 的內容；Core 在這個上升緣看到的仍是舊 `rdatai`。
3. **③ Core 收 i：** 此時才可以用 `tri_i <= rdatai` 保存正確內容。

必要的資料延遲仍然存在。優化的方式，是在等待前一筆資料時，同時送出下一筆地址。

## 3. 優化前：每筆分開處理，共 9 拍

| 上升緣 | State | Core 更新 `addri` | Core 接收資料 |
|---|---|---|---|
| ① | `READ_I_ADDR` | `triangle_base` | — |
| ② | `READ_I_WAIT` | — | — |
| ③ | `READ_I_CAPTURE` | — | i → `tri_i` |
| ④ | `READ_J_ADDR` | `triangle_base + 1` | — |
| ⑤ | `READ_J_WAIT` | — | — |
| ⑥ | `READ_J_CAPTURE` | — | j → `tri_j` |
| ⑦ | `READ_K_ADDR` | `triangle_base + 2` | — |
| ⑧ | `READ_K_WAIT` | — | — |
| ⑨ | `READ_K_CAPTURE` | — | k → `tri_k` |

這個版本收完 i 才送 j，收完 j 才送 k，三筆讀取沒有重疊。

## 4. 優化後：連續送地址，共 5 拍

| 上升緣 | State | Core 更新 `addri` | SRAM 此上升緣讀取的地址 | Core 接收資料 |
|---|---|---|---|---|
| ① | `READ_I_ADDR` | `triangle_base` | 舊地址 | — |
| ② | `READ_I_WAIT` | `triangle_base + 1` | i 地址 | — |
| ③ | `READ_I_CAPTURE` | `triangle_base + 2` | j 地址 | i → `tri_i` |
| ④ | `READ_J_CAPTURE` | — | k 地址 | j → `tri_j` |
| ⑤ | `READ_K_CAPTURE` | — | k 地址，重複讀取 | k → `tri_k` |

表中的「—」表示 Core 沒有更新該項目。SRAM 在 `wei=0` 時仍每拍讀取，因此地址保持不變時會重複讀取；Core 只擷取需要的三筆回應。

最重要的是②與③：

- **② `READ_I_WAIT`：** SRAM 正在讀 i，Core 同時送 j 地址。這個 state 保留原名，但現在有安排下一筆讀取的工作。
- **③ `READ_I_CAPTURE`：** Core 收 i，同時送 k 地址。當下的 `rdatai` 來自②的 SRAM 讀取，與剛送出的 k 地址是不同筆資料。

每筆資料的延遲都維持相同，只是三筆讀取交錯進行：

```text
i：①送地址 → ② SRAM 讀取 → ③ Core 擷取
j：②送地址 → ③ SRAM 讀取 → ④ Core 擷取
k：③送地址 → ④ SRAM 讀取 → ⑤ Core 擷取
```

### 對應的資料更新

以下是 `core.v` 中相關的 clocked datapath；正常操作下 `wei` 維持為 0：

```verilog
READ_I_ADDR: begin
    addri <= triangle_base;
    wei   <= 1'b0;
end
READ_I_WAIT: begin
    addri <= triangle_base + 20'd1;
end
READ_I_CAPTURE: begin
    tri_i <= rdatai;
    addri <= triangle_base + 20'd2;
end
READ_J_CAPTURE: begin
    tri_j <= rdatai;
end
READ_K_CAPTURE: begin
    tri_k <= rdatai;
end
```

### 對應的 state 路徑

```text
READ_I_ADDR
    ↓
READ_I_WAIT
    ↓
READ_I_CAPTURE
    ↓
READ_J_CAPTURE
    ↓
READ_K_CAPTURE
    ↓
READ_TRI_ADDR：開始讀六個 screen 座標
```

`READ_J_ADDR`、`READ_J_WAIT`、`READ_K_ADDR`、`READ_K_WAIT` 已移除；保留其他 state 原本的數值編碼。`READ_K_CAPTURE` 仍會將 `tri_coord_count` 準備成 0，因此後面的座標讀取仍從 `tri_ix` 開始。

## 5. 省下多少 cycles？

每個三角形的 index 讀取從 9 拍變成 5 拍，省下 **4 拍**。

| 工作 | 優化前 | 本次優化後 |
|---|---:|---:|
| 三個 index | 9 | 5 |
| 六個 screen 座標 | 18 | 18 |
| BBOX_CAPTURE／PIXEL_INIT／NEXT_TRIANGLE | 3 | 3 |
| Pixel 掃描 | `Nscan` | `Nscan` |
| 每個三角形合計 | `30 + Nscan` | **`26 + Nscan`** |

預期總節省為 `4 × ntriangle`。例如 p2 有 32,110 個三角形，可省 128,440 cycles。這次尚未包含六個座標從 18 拍縮成 8 拍的後續優化。

## 6. 驗證時要檢查什麼？

[test.v](test.v) 已將「送出的地址」與「讀回的資料」分開檢查：

- 在 SRAM 消費地址的②／③／④，確認地址依序為 `triangle_base + 0／1／2`。
- 在 Core 擷取資料的③／④／⑤，確認 `rdatai` 依序等於原始輸入的 i／j／k。
- 保留後續三角形組裝、coverage、Frame 寫入、finish 與完整 Frame golden 比對。

這樣能檢查新的讀取排程，同時確認每個三角形仍使用正確的頂點編號。

### 公開測資的本機實測

下表記錄「index 已優化、原始 vertex 尚未優化」時的結果。後續原始 x／y／z 的五拍讀取與新 cycles 見 [optimize_read_xyz.md](optimize_read_xyz.md)。

使用 Icarus、C FP32 VPI 與自寫 DW 行為替身，p1–p4 的詳細模式皆通過原始作業 Frame golden 比對，以及 index 地址／資料、頂點、coverage 與寫入時序檢查：

| Pattern | 優化前 cycles | 優化後 cycles | 節省 |
|---|---:|---:|---:|
| p1 | 71,166 | 67,646 | 3,520 |
| p2 | 1,591,681 | 1,463,241 | 128,440 |
| p3 | 1,563,730 | 1,435,290 | 128,440 |
| p4 | 1,570,629 | 1,442,189 | 128,440 |

每個 pattern 的節省都等於 `4 × ntriangle`。本機結果保存在 [public results](../02_verify/build/ijk_read5_public/results.json)；這些是本機行為模型結果，新版仍需在課程伺服器執行正式 VCS／DW 與 SpyGlass。

另外，p2 一般模式及 111 個一般／邊界／數量上限 stress 案例也全部 PASS；111 個案例的 cycles 差額均符合 `4 × 實際處理的三角形數量`。這次回歸排除已知的 p140 FP32 reference 數值診斷，沒有改動該測資或 reference。記錄見 [stress results](../02_verify/build/ijk_read5/results.json) 與 [cycle/hash verification](../02_verify/build/ijk_read5/verification.json)。

在伺服器的 `01_rtl` 目錄，可執行：

```sh
for p in p1 p2 p3 p4; do
    vcs -f rtl.f +PATTERN="$p" -full64 -R -debug_access+all +v2k -sverilog +CHECK_VERTICES
done
```
