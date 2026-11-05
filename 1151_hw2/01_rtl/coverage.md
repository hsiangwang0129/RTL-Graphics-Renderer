# Coverage workflow：從三角形到 Frame SRAM

本文件依目前的 [core.v](core.v) 與 [fp_edge.v](fp_edge.v)，整理我們討論過的 coverage 流程。這裡的 coverage 指「三角形是否覆蓋某個 pixel」，不是測試的程式碼覆蓋率。

作業要求以 PDF 與助教答覆為準，來源與澄清見 [hw2_requirements.md](../../hw2_requirements.md)。其中 pixel 中心取樣、兩種頂點繞向、邊界 inclusive，以及零面積不覆蓋任何 pixel 都是功能要求；bbox、FSM 拆分、DW 元件數量和 SRAM 中間資料配置則是目前的實作選擇。

目前已實作所有頂點轉換、所有三角形 coverage、Frame 寫入，以及完成後拉高 `finish`。驗證方法與限制見 [testbench.md](testbench.md)。

## 1. 先分清楚：state 推進與組合電路計算

整體可以分成兩條互相配合的流程：

- **state／暫存器**：在 rising edge 更新，決定目前處理哪個三角形、哪個 pixel，以及何時保存或寫出結果。
- **組合資料路徑**：輸入改變後，經過傳播延遲，輸出跟著改變。中心座標、外積與符號比較沒有各自占用一個 state。

| 訊號 | 目前的角色 | 何時更新／使用 |
|---|---|---|
| `tri_ix/iy`、`tri_jx/jy`、`tri_kx/ky` | 暫存器，保存三角形的螢幕座標 | `READ_TRI_CAPTURE` 讀入，掃描期間保持 |
| `bbox_*_result` | 組合計算結果 | 跟隨三角形座標與畫面尺寸變化 |
| `bbox_x_start/end`、`bbox_y_start/end` | 暫存器，保存整數掃描界限 | `BBOX_CAPTURE` 保存 |
| `pixel_x/y` | 暫存器，目前候選 pixel 的整數編號 | `BBOX_CAPTURE` 用 `_result` 載入起點，`PIXEL_SCAN` 推進 |
| `pixel_x/y_fp`、`pixel_center_x/y` | 組合訊號 | 跟隨 `pixel_x/y` 變化 |
| `tri_area2`、`edge_value` | 組合訊號 | 跟隨頂點或中心座標變化 |
| `pixel_covered` | 組合判斷結果，包含 state 條件 | 只有 `PIXEL_SCAN` 中可能為 1 |
| `addrf/wef/wdataf` | 暫存器，Frame SRAM 輸出 | `PIXEL_SCAN` 的 rising edge 決定下一筆寫入 |

因此，不是先進入一個「轉浮點 state」，下一拍才進入「加 0.5 state」，再花三拍分別測試三條邊。目前的資料路徑是：

```text
pixel_x / pixel_y（整數暫存器）
    ↓ DW_fp_i2flt
pixel_x_fp / pixel_y_fp
    ↓ DW_fp_add，加上 FP_HALF = 0.5
pixel_center_x / pixel_center_y
    ↓ 三個 fp_edge 平行運算
edge_value[0] / edge_value[1] / edge_value[2]
    ↓ 和 0 比較，再配合主三角形方向
pixel_covered
    ↓ PIXEL_SCAN 的 rising edge 採用
Frame 寫入訊號 + 下一個 pixel_x / pixel_y
```

這些組合元件一直連接著，即使不在 `PIXEL_SCAN`，輸入改變仍會使結果更新；state 決定何時採用結果。實體電路須在下一個取樣時脈前完成傳播，目前沒有在這條路徑中插入 pipeline 暫存器，是否符合實際時脈仍須由合成與時序分析確認。

`assign` 和這裡使用的組合 DW 模組不會因為程式碼前後順序而逐拍執行。例如 `i.x/j.x` 比較完成後，mux 的 `min_ij_x` 改變，就會繼續影響與 `k.x` 的比較，直到整條路徑穩定。**有資料相依性，不代表中間一定有暫存器。** 一個 module 也不一定全是組合電路；要看其內部實作，目前的 `fp_edge` 是組合電路。

## 2. 整體 state 流程

coverage 開始以前，目前實作先完成所有頂點的 view、projection、perspective divide 與 viewport 轉換，將 screen x/y 寫回 Vertex SRAM 的 `3*i`、`3*i+1`；`3*i+2` 的原 z 保留。這是內部資料安排，最後 grading 要檢查的是 Frame Memory。

原始 vertex 的 x／y／z 已使用五拍連續讀取；合併 screen 寫出與頂點交接後，每個頂點包含轉換與寫回共 11 拍。讀取排程見 [optimize_read_xyz.md](optimize_read_xyz.md)，交接時序見 [optimize_handoff_states.md](optimize_handoff_states.md)。

三角形組裝已加入可調容量的 screen-coordinate cache。預設 65,536 格，保留所有合法頂點；較小容量使用精確 LRU。每個頂點 hit 為 1 拍，miss 則以 4 拍連續取得 x/y 並填入 cache。容量、資料路徑與實測見 [optimize_screen_cache.md](optimize_screen_cache.md)。沒有預取下一個三角形，也沒有修改 FP coverage 算術。

```mermaid
flowchart TD
    V[所有頂點轉換與寫回完成] --> I[讀三個 index：i / j / k]
    I --> C[依序查三個頂點：hit 取 x/y，miss 讀 SRAM 並填入 cache]
    C --> B[BBOX_CAPTURE：保存 bbox、判斷 outside 並載入起點]
    B -->|bbox 在畫面外| N[NEXT_TRIANGLE]
    B -->|有候選範圍| S[PIXEL_SCAN：採用目前 pixel 的 coverage]
    S --> W{目前 pixel covered？}
    W -->|是| Q[送出 Frame 寫入]
    W -->|否| U[不寫入 Frame]
    Q --> E{已是最後一個候選 pixel？}
    U --> E
    E -->|否：推進 x 或換列| S
    E -->|是| N
    N -->|還有三角形| I
    N -->|全部完成，最後寫入已提交| H[HOLD：finish 維持 1]
```

圖中 coverage 與寫入選擇是同一個 `PIXEL_SCAN` 的工作，不是額外新增的 states。

## 3. 讀取目前三角形的 index 與座標

### 3.1 三個 index

`triangle_idx` 表示目前是第幾個三角形，從 0 開始；`triangle_base` 是它在 Index SRAM 的起始 word 地址，初值也是 0。

```text
Index[triangle_base + 0] → tri_i
Index[triangle_base + 1] → tri_j
Index[triangle_base + 2] → tri_k
```

三個 index 使用五拍連續讀取排程：

```text
READ_I_ADDR → READ_I_WAIT → READ_I_CAPTURE → READ_J_CAPTURE → READ_K_CAPTURE
```

前三拍依序送出 i／j／k 地址，後三拍依序擷取 i／j／k；第三拍同時收 i、送 k。SRAM 為同步讀取，而 DUT 地址輸出也是暫存器，因此每筆仍維持「送地址 → SRAM 讀取 → DUT 擷取」的延遲，只是不同筆讀取重疊。詳細的新舊時序表見 [optimize_read_ijk.md](optimize_read_ijk.md)。

### 3.2 六個 screen 座標

拿到三個 index 後，依序處理 i、j、k，每次一起取得 x/y：

```text
hit： READ_TRI_ADDR → 下一個頂點，或 BBOX_CAPTURE
miss：READ_TRI_ADDR → READ_TRI_WAIT → READ_TRI_CAPTURE → READ_TRI_Y_CAPTURE
```

| `tri_coord_count` | 頂點 | miss 的 x/y 地址 | 保存到 |
|---|---|---|---|
| 0 | i | `3*tri_i`、`3*tri_i+1` | `tri_ix/iy` |
| 2 | j | `3*tri_j`、`3*tri_j+1` | `tri_jx/jy` |
| 4 | k | `3*tri_k`、`3*tri_k+1` | `tri_kx/ky` |

`READ_K_CAPTURE` 將計數器準備為 0；每次取得一對座標後推進到 2、4，最後設為 5 表示完整取得六個座標。hit 同拍保存兩個座標；miss 在 WAIT 送出 y 地址、CAPTURE 保存 x 暫存值、Y_CAPTURE 保存完整座標並填入 cache。這個階段只需要二維 screen x/y。

Cache 由空開始，不在頂點轉換階段預填。查詢表依 16-bit 頂點編號找 slot，再檢查 slot 是否已配置、tag 是否吻合；stale 查詢表項目不會直接視為 hit。LRU 用雙向鏈結紀錄使用順序，hit／替換時只更新相鄰連結。

## 4. Bbox：縮小搜尋範圍

### 4.1 不是把三角形變成矩形

bbox 是包住三角形的軸向矩形：

```text
min_x = min(i.x, j.x, k.x)    max_x = max(i.x, j.x, k.x)
min_y = min(i.y, j.y, k.y)    max_y = max(i.y, j.y, k.y)
```

它只決定哪些 pixel 值得檢查。矩形內仍可能有很多點在三角形外，最後一律由三條 edge function 決定是否上色。三角形的原頂點座標不會因為 bbox 或畫面限制而改變。

以 x 為例，先比較 i.x 與 j.x，選出兩者的 min/max，再分別與 k.x 比較；y 完全相同。

| 命名 | 意思 |
|---|---|
| `tri_ix_lt_jx` | `tri_ix < tri_jx`；`lt` 是 less than |
| `min_ij_x` | i.x、j.x 之中的較小值 |
| `min_ij_x_lt_kx` | `min_ij_x < tri_kx` |
| `bbox_min_x_result` | 三個 x 的最小值，組合結果 |

### 4.2 先判斷完全在畫面外

對一般有限座標，目前採用的保守排除條件為：

```text
width == 0 或 height == 0
或 max_x < 0 或 min_x >= width
或 max_y < 0 或 min_y >= height
```

在 `BBOX_CAPTURE`，若組合結果 `bbox_outside_result` 為 1，直接前往 `NEXT_TRIANGLE`；否則載入起點並進入 `PIXEL_SCAN`。同拍保存的 `bbox_outside` 仍是舊值，不能用它決定這次跳轉。沒有被排除只代表「可能有 covered pixel」，不保證一定有。

這裡比較的是 **bbox 的浮點數界限** 與 **畫面邊界**。`width/height` 原本是整數，須先用 `DW_fp_i2flt` 轉成 `width_fp/height_fp`，才可交給浮點比較器；把整數補成 32 bit 並不會變成 FP32。

### 4.3 限制範圍，再轉整數編號

目前轉換順序如下：

1. 將 bbox 的轉換輸入限制在浮點數 `[0,width]`／`[0,height]`。
2. 用 `DW_fp_flt2i`、`rnd=3'b001` 向零取整。輸入已非負，因此等同 floor。
3. 將整數界限限制到 `width-1`／`height-1`，得到 inclusive 的 start/end。
4. 在 `BBOX_CAPTURE` 保存界限、原 FP bbox 與 outside flag；有效時，同時用 start 的組合結果初始化 pixel。

以 `width=160` 為例：

| bbox 的某個 x 界限 | 限制後的 FP32 | floor 後 | 有效整數編號上限 |
|---|---:|---:|---:|
| −12.3 | 0.0 | 0 | 0 |
| 25.7 | 25.7 | 25 | 25 |
| 500000.0 | 160.0 | 160 | 159 |

這個表只示範界限轉換；是否整個 bbox 在畫面外，另外由 outside 判斷處理。整數化是為了產生可遞增的 pixel 編號與記憶體地址，coverage 仍用原三角形的 FP32 座標。

`width=160` 代表有 160 欄，編號是 `0..159`；座標 `160.0` 是畫面右邊界，不存在第 160 號 pixel。y 同理。尺寸為 0 時有額外防護，避免 unsigned 的 `0-1` 變成 255；最大尺寸 255 的有效編號則為 `0..254`。

這是一個保守的候選範圍。例如最大 x=25.7 時可能掃到中心 x=25.5，也可能掃到其他不滿足三角形條件的點；多掃的候選點不會直接上色。

## 5. BBOX_CAPTURE 載入起點與逐列掃描

`BBOX_CAPTURE` 在 bbox 有效時，於同一個 rising edge 保存界限並載入：

```verilog
pixel_x <= bbox_x_start_result;
pixel_y <= bbox_y_start_result;
```

必須使用 `_result`；`bbox_x_start/y_start` 在這個 edge 的 `<=` 右側仍是上一個三角形的值。原本獨立的 `PIXEL_INIT` 已合併到這拍，因此每個三角形省 1 拍，包括完全在畫面外者。

接著進入 `PIXEL_SCAN`，第一個中心座標與 edge 有完整一拍可計算。逐列掃描就是先走完同一列的 x，再回到左端、把 y 加 1。例如界限為 x=`2..4`、y=`3..4`：

```text
(2,3) → (3,3) → (4,3)
                   ↓ 換列
(2,4) → (3,4) → (4,4) → NEXT_TRIANGLE
```

每個 `PIXEL_SCAN` rising edge 都先採用「目前座標」的 coverage，再決定下一個座標：

```text
若 pixel_x < bbox_x_end：
    pixel_x 加 1
否則若 pixel_y < bbox_y_end：
    pixel_x 回到 bbox_x_start，pixel_y 加 1
否則：
    目前就是最後一點，座標保持，轉往 NEXT_TRIANGLE
```

換列沒有額外的 bubble。最後一個候選 pixel 也會被檢查並依結果送出寫入，之後才結束這個三角形。

## 6. 為什麼中心座標要加 0.5？

整數 `(pixel_x,pixel_y)` 是 pixel 編號；幾何測試要用作業指定的中心取樣點：

```text
P = (pixel_x + 0.5, pixel_y + 0.5)
```

例如 pixel `(2,3)` 對應的小方格在 x 方向是 2 到 3、y 方向是 3 到 4，中心是 `(2.5,3.5)`。用 `(2,3)` 去測試，檢查到的是方格角落，可能得到不同結果。

目前用 `DW_fp_i2flt` 轉成 FP32，再用 `DW_fp_add` 加上 `FP_HALF = 32'h3F000000`。中心座標送給 edge function；Frame 地址仍使用原本的整數編號，兩者用途不同。

## 7. fp_edge：用外積判斷點在有向邊的哪一側

### 7.1 公式與硬體

對一條有方向的邊 A→B，以及第三個點 P：

```text
u = B - A = (bx-ax, by-ay)
v = P - A = (px-ax, py-ay)

E(A,B,P) = u.x*v.y - u.y*v.x
         = (bx-ax)*(py-ay) - (by-ay)*(px-ax)
```

這是二維向量外積的純量結果，也等於三角形 ABP 的「有向面積兩倍」。`abs(E)/2` 才是一般不帶正負號的面積；coverage 只需要正負號與是否為 0，所以不用除以 2。

[fp_edge.v](fp_edge.v) 的組合電路分為：

1. 四個 `DW_fp_sub`，算 `dx`、`dy`、`px_offset`、`py_offset`。
2. 兩個平行 `DW_fp_mult`，算 `dx*py_offset` 與 `dy*px_offset`。
3. 最後一個 `DW_fp_sub`，將兩個乘積相減。

兩顆乘法器只是外積的兩個乘積；**還要相減，才是完整外積**。若把邊反過來，外積符號也反過來，所以正負號必須連同有向邊理解。

### 7.2 四個 fp_edge 各做什麼？

| instance | 計算 | 輸出 | 用途 |
|---|---|---|---|
| `u_triangle_area` | `E(i,j,k)` | `tri_area2` | 主三角形的方向與是否零面積 |
| `u_edge_ij` | `E(i,j,P)` | `edge_value[0]` | P 相對於 i→j 的側別 |
| `u_edge_jk` | `E(j,k,P)` | `edge_value[1]` | P 相對於 j→k 的側別 |
| `u_edge_ki` | `E(k,i,P)` | `edge_value[2]` | P 相對於 k→i 的側別 |

`fp_edge` 的 `px/py` 是第三個點的通用 port 名稱。第一顆接 k 的座標；另外三顆接目前 pixel 中心 P。四顆是平行存在的硬體。

### 7.3 為什麼和主三角形同號就代表在內部？

核心是：**P 必須在每條有向邊的「三角形內側」，也就是與該邊對面的頂點同側。**

| 有向邊 | 內側由誰決定？ | 要比較的符號 |
|---|---|---|
| i→j | 頂點 k | `E(i,j,P)` 與 `E(i,j,k)` |
| j→k | 頂點 i | `E(j,k,P)` 與 `E(j,k,i)` |
| k→i | 頂點 j | `E(k,i,P)` 與 `E(k,i,j)` |

在精確幾何下，循環交換頂點不改變有向面積：

```text
E(i,j,k) = E(j,k,i) = E(k,i,j)
```

因此，主三角形的符號就能代表三條邊各自的內側符號。「三個都同號」是相對於三條**方向不同**的邊而言，不是說 P 要同時在所有邊的畫面上方或下方。

最後條件為：

```text
tri_area2 > 0：三個 edge_value 全部 >= 0
tri_area2 < 0：三個 edge_value 全部 <= 0
tri_area2 = 0：不覆蓋任何 pixel
```

等於 0 表示點落在邊所在的直線上，搭配其餘兩條條件決定是否位於邊界範圍內。作業採邊界 inclusive，因此允許等於 0，不另加 top-left 排除規則。

例如 i=`(0,0)`、j=`(4,0)`、k=`(0,4)`，主外積為 16：

| 測試點 P | `E(i,j,P)` | `E(j,k,P)` | `E(k,i,P)` | 結果 |
|---|---:|---:|---:|---|
| `(1,1)` | 4 | 8 | 4 | 全非負，在內部 |
| `(3,3)` | 12 | −8 | 12 | 第二條不成立，在外部 |

這裡用簡單幾何點示範；實際掃描時 P 一律是 pixel 中心。

非退化三角形的頂點可讓兩個 edge 為 0；在精確幾何下，三個全為 0 則表示三條邊無法圍出非零面積。RTL 以嚴格的主面積 `>0`／`<0` 作為入口，主面積算出 0 時兩條分支都不成立，故不寫任何 pixel。**目前沒有在掃描前提早跳過零面積三角形，仍會走完它的 bbox；被擋下的是 coverage 與寫入。** FP32 有捨入誤差，不能把精確幾何等式視為所有浮點計算必定逐 bit 成立的保證。

## 8. core.v 如何合併三條判斷？

### 8.1 DW_fp_cmp 與 0 比較

主三角形比較器接 `.a(tri_area2)`、`.b(32'd0)`；此處全 0 的 FP32 編碼就是 +0.0。

| output | 意義 | 目前用途 |
|---|---|---|
| `aeqb` | a 等於 b | edge 是否為 0；主面積不需要此輸出 |
| `altb` | a 小於 b | 是否為負 |
| `agtb` | a 大於 b | 是否為正 |
| `unordered` | 比較器回報無法排序 | coverage 排除旗標 |

未使用的 output 以空括號連接，不會因此增加計算步驟。特殊數值的實際行為仍須依所用 DW 模型與 `ieee_compliance(0)` 核對，這裡的 unordered 防護不代表已證明所有 NaN/Inf 情況。

### 8.2 為什麼有些用 array、有些用 bit vector？

```verilog
wire [31:0] edge_value [0:2];
wire [2:0] edge_eq_zero;
wire [2:0] edge_lt_zero;
wire [2:0] edge_gt_zero;
wire [2:0] edge_unordered;
```

- `edge_value` 是三個元素的 array，每個元素 32 bit；`edge_value[1]` 是第二條邊的完整 FP32。
- `edge_eq_zero` 是 3-bit vector；`edge_eq_zero[1]` 只有 1 bit，代表第二條邊是否等於 0。

`wire edge_eq_zero [0:2]` 也可表示三個 1-bit 元素，但目前選擇 vector，方便一次做位元 OR 與 reduction AND。這些 wire 是比較器的連線結果，不是時脈觸發的儲存位置。

`genvar edge_idx` 搭配 `generate for`，在 elaboration 時展開三個比較器，分別接到 `[0]`、`[1]`、`[2]`。它不會在執行時用三拍跑迴圈。

### 8.3 最終邏輯

```verilog
assign all_edges_nonnegative = &(edge_gt_zero | edge_eq_zero);
assign all_edges_nonpositive = &(edge_lt_zero | edge_eq_zero);
assign pixel_covered = (state == PIXEL_SCAN) && !bbox_outside &&
                       !tri_area_unordered && !(|edge_unordered) &&
                       ((tri_area_gt_zero && all_edges_nonnegative) ||
                        (tri_area_lt_zero && all_edges_nonpositive));
```

以第一行為例，括號內的 `|` 是逐 bit OR，對每條邊形成「大於 0 或等於 0」；前面的 `&` 是 reduction AND，要求三個 bit 全為 1。`|edge_unordered` 則是 reduction OR，只要任一邊回報 unordered，就禁止 coverage。

## 9. 每拍如何配合：計算目前 pixel，再推進下一點

以下假設 bbox 有效，並以 P0、P1 表示依掃描順序的候選 pixel。表中的 state 是 rising edge **之前**的 state。

| 時間／時脈邊緣 | state | DUT 的動作 | Frame SRAM 的動作 |
|---|---|---|---|
| t0 rising edge | `BBOX_CAPTURE` | 保存 bbox 並以 `_result` 載入 P0，進入 SCAN | 沒有本三角形的新寫入 |
| t0 到 t1 之間 | `PIXEL_SCAN` | 組合電路算 P0 中心、edge、coverage | 等待下一個 rising edge |
| t1 rising edge | `PIXEL_SCAN` | 採用 P0 結果；若 covered，登錄 P0 寫入；座標推進 P1 | 此時尚未採用剛登錄的 P0 寫入 |
| t1 到 t2 之間 | `PIXEL_SCAN` | 組合電路改算 P1 | P0 寫入訊號已穩定 |
| t2 rising edge | `PIXEL_SCAN` | 採用 P1 結果，登錄對應寫入，推進 P2 | 若前拍 P0 covered，提交 P0 寫入 |
| 最後一個 SCAN edge | `PIXEL_SCAN` | 採用最後候選點；若 covered，登錄最後寫入；進入 NEXT_TRIANGLE | 提交前一拍的寫入（若有） |
| 下一個 rising edge | `NEXT_TRIANGLE` | 推進三角形，或進入 HOLD 並拉高 finish | 提交最後候選點的寫入（若有） |

因為使用 nonblocking assignment，SCAN edge 讀到的是更新前的 `pixel_x/y` 與其 coverage；更新後的新座標會在接下來的一拍內傳播到組合電路。這就是目前可以**每拍檢查一個候選 pixel**的原因。

## 10. Covered pixel 如何寫入 Frame SRAM？

`PIXEL_SCAN` 只有在 `pixel_covered` 成立時送出：

```verilog
addrf  <= {4'd0, pixel_y, pixel_x};
wef    <= 1'b1;
wdataf <= 32'h000080FF;
```

一般運作時每拍先預設 `wef=0`，covered 分支再覆蓋成 1。沒有 covered 就不寫；不能把這個三角形沒蓋到的點寫成背景，否則會擦掉先前其他三角形的結果。助教確認 Frame Memory 由 TB 初始化為 `32'hFFFFFFFF`，所以目前不額外清除背景。

### 10.1 為什麼地址是串接？

作業規定 Frame stride 固定為 256：

```text
addr = pixel_y * 256 + pixel_x
     = (pixel_y << 8) + pixel_x
```

`pixel_x/y` 各 8 bit，所以串接後：

```text
{4'd0, pixel_y, pixel_x}
  [19:16] [15:8] [7:0]
     0       y      x
```

y 放在 bit 15..8 就是乘上 256，x 占低 8 bit；兩者不重疊，可以直接串接。例如 `(x,y)=(2,3)` 的地址是 `3*256+2=770`。**加 0.5 用於幾何測試，整數編號用於 SRAM 地址；stride 也不隨 width 改變。**

### 10.2 SRAM 不是在 DUT 登錄輸出的當拍就寫到新資料

目前 SRAM 的關鍵行為是：

```verilog
always @(posedge clk)
    if (we)
        mem[addr] <= wdata;
    else
        rdata <= mem[addr];
```

DUT 與 SRAM 都在 rising edge 取樣。DUT 此時以 nonblocking assignment 更新的地址、資料與 we，會由 SRAM 在**下一個 rising edge**使用，這也是讀取需要等待、最後寫入需要收尾一拍的原因。

## 11. 下一個三角形與 finish

掃完目前 bbox，或 bbox 完全在畫面外，都會進入 `NEXT_TRIANGLE`。

- 還有三角形：`triangle_idx += 1`、`triangle_base += 3`，回到 `READ_I_ADDR`。
- 已是最後一個：轉往 `HOLD`，不再增加 triangle 計數器。

`NEXT_TRIANGLE` 同時提供最後 Frame 寫入的提交時間。`finish` 在時脈區塊中由下式更新：

```verilog
finish <= (next_state == HOLD);
```

因此最後一次離開 `NEXT_TRIANGLE` 的 rising edge，SRAM 會提交前一拍登錄的最後寫入，`finish` 也在該 edge 的 nonblocking 更新後變為 1。即使最後候選點沒 covered，或最後一個三角形在畫面外，也會正常結束。進入 `HOLD` 後 `finish` 維持 1，各 SRAM 不再寫入。

特殊入口方面，`nvertex=0` 時目前 FSM 在矩陣備妥後直接進入 HOLD；有頂點但 `ntriangle=0` 時，仍先完成所有頂點轉換與寫回，再進入 HOLD。這些分支避免對空集合計算最後一筆索引。

## 12. 目前的 cycle 成本與驗證狀態

對一個三角形，目前固定開銷如下；不包含前面的矩陣輸入與頂點轉換：

| 工作 | cycles |
|---|---:|
| 三個 index，連續送地址與擷取 | 5 |
| 三個頂點的 cache lookup | 3 |
| 每個 miss 額外等待、擷取 x/y | `3 * M` |
| BBOX_CAPTURE，含起點初始化 | 1 |
| NEXT_TRIANGLE，含最後寫入收尾 | 1 |
| 候選 pixel 掃描 | 每個 1 拍 |
| 合計 | `10 + 3*M + Nscan` |

有效 bbox 的 `Nscan=(x_end-x_start+1)*(y_end-y_start+1)`；完全在畫面外則為 0。pixel 中心轉換、三條 edge 計算與符號判斷沒有額外 state 開銷。

`M` 是這個三角形的 miss 次數（0～3），因此全 hit 為 `10+Nscan` 拍、全 miss 為 `19+Nscan` 拍。停用 cache 時仍保留四拍 x/y 連續讀取，可獨立量測讀取排程與 cache 的收益。

頂點仍為 11 拍。對一般非空輸入，目前 TB 計數為 `11*nvertex + 10*ntriangle + 3*總miss + ΣNscan + 1`；相對交接合併版，節省 `6*ntriangle + 3*總hit`。`NEXT_TRIANGLE` 保留最後 Frame 寫入提交的工作。

既有本機驗證使用 C native FP32 VPI 搭配 DW 行為替身，執行完整 RTL 與 SRAM：公開 p1–p4 已逐一比對完整 65,536 個 Frame pixels；候選點、寫入、全三角形迭代與 finish 也有階段檢查，另有空場景、繞向、退化、邊界尺寸與最大三角形數等 directed tests。這些結果不等於已跑過正式 Synopsys DW 模型、hidden patterns、SpyGlass 或合成時序；細節與數據統一記錄於 [testbench.md](testbench.md)。

## 附錄：原本的效能規劃與後續優化方向

評分先比 correctness，同層再比 cycle count；performance 使用 p1–p7 cycles 總和。因此保留完整 golden 正確性，再逐項比較優化效果。

以公開 p2 為例：width=180、height=240、32,110 個三角形。

| 方法／工作 | 工作量 |
|---|---:|
| 每個三角形掃整張畫面 | 1,387,152,000 個候選 pixel，公式估算 |
| 目前保守 bbox 掃描 | 195,152 個候選 pixel，既有本機 RTL 執行觀察 |
| index 優化前：每三角形 27 拍讀 index 與座標 | 866,970 cycles，原版 FSM 成本 |
| index 五拍優化後：每三角形 23 拍讀 index 與座標 | 738,530 cycles，本次 FSM 成本 |

bbox、三條邊平行、每拍一個候選點、index 五拍讀取，以及 screen x/y 成對四拍讀取與 cache 均已實作。後續仍可評估：

1. **預取下一個三角形。** 目前三個頂點依序查 cache，miss 時 x/y 連續讀取。可在掃描目前三角形時，背景取得下一個的 index 與座標，需要兩組暫存器與額外控制。
2. **快取轉換後的頂點。** 相鄰三角形可能共用頂點，快取 screen x/y 可減少 Vertex SRAM 重讀；需評估大小、替換方式與讀取埠數。
3. **多 pixel 平行。** 每拍計算多個候選點可能縮短掃描，但 Frame SRAM 每拍只能寫一筆，必須安排緩衝與寫入排程，不能只增加 edge 單元就假設 cycles 等比例下降。
4. **覆蓋 bitmap。** 所有 covered pixel 顏色相同，可考慮記錄已覆蓋位置來避免重複寫入；bitmap 本身的存取與維護也有成本。最新 Q51 允許自行設計演算法並省略計算，仍需依合法輸入與已完成結果證明最終 Frame 不變，不能辨識特定 pattern 或硬編 golden。
5. **減少重複算術。** 可考慮預先保存邊差值、主面積方向，或增量更新 edge value；這可能節省硬體或縮短路徑，未必直接減少 cycles。尤其累加、fixed-point 或改變 FP32 運算順序可能改變邊界判斷，須重新逐像素比對。

目前 bbox 已大幅減少候選點，讀取的固定開銷因此相當顯著。後續可先評估 SRAM 排程，再決定是否投入更多平行 coverage 單元。
