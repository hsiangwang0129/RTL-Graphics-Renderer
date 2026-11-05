# Cycle count 優化分析（原版成本）

進度更新：三個 index 與原始 vertex x／y／z 的讀取都已從 9 拍改成 5 拍，分別每個三角形省 4 拍、每個頂點省 4 拍。詳見 [optimize_read_ijk.md](optimize_read_ijk.md) 與 [optimize_read_xyz.md](optimize_read_xyz.md)。三角形 screen x/y 已加入四拍成對讀取與可調容量的精確 LRU cache；尚未做下一個 triangle 的預取。

交接合併也已完成：`SCREEN_CAPTURE` 直接送出 x 寫入、`WRITE_DONE` 同拍推進 vertex、`BBOX_CAPTURE` 同拍載入第一個 pixel。每個 vertex 再省 2 拍、每個 triangle 再省 1 拍；詳見 [optimize_handoff_states.md](optimize_handoff_states.md)。`NEXT_TRIANGLE` 仍保留最後 Frame 寫入的提交拍。

目前每個 vertex 為 **11 拍**，每個 triangle 為 **`10 + 3*M + Nscan` 拍**，M 為該三角形的 cache miss 次數。一般非空輸入的 TB 計數：`11*nvertex + 10*ntriangle + 3*總miss + ΣNscan + 1`。預設 cache 65,536 格，所有合法頂點都能保留；選擇依據與工具／數值結果見 [optimize_screen_cache.md](optimize_screen_cache.md)。下文保留原始數據與完整規劃，各節的 state 名稱與成本以原版為準。

本次 cache／screen x/y 成對讀取的實測，以前一版「交接 state 合併版」為基準：

| Pattern | 加入前 cycles | 加入後 cycles | 減少 cycles | 減少比例 |
|---|---:|---:|---:|---:|
| p1 | 62,590 | 51,478 | 11,112 | 17.75% |
| p2 | 1,278,227 | 873,029 | 405,198 | 31.70% |
| p3 | 1,250,276 | 845,078 | 405,198 | 32.41% |
| p4 | 1,257,175 | 851,977 | 405,198 | 32.23% |
| 總和 | 3,848,268 | 2,621,562 | 1,226,706 | 31.88% |

其中 **583,260 拍**來自 x/y 成對讀取，**643,446 拍**來自 cache 命中。公開 Frame golden 全部通過；數據為本機 Icarus＋FP32/DW 行為模型結果。完整計數範圍、hit/miss 與來源見 [cache 報告第 6 節](optimize_screen_cache.md#6-收益要分開計算)，省拍程式碼導讀見 [第 9 節](optimize_screen_cache.md#9-哪些程式碼讓-cache-減少-cycles)。

**目前有不少可以縮短的 state 流程，其中最明顯的是 SRAM 讀取。** 不過要看「每筆資料花幾拍」，單純減少 state 名稱不會自動變快。

例如 `PIXEL_SCAN` 只有一個 state，卻可能停留數萬拍；把 `ADDR／WAIT／CAPTURE` 改成一個 state 加 counter，如果仍等三拍，cycle count 就相同。

以下為優化前的分析紀錄；各項是否已實作，請以上方進度與對應的優化文件為準。

**先拆解現在的成本。**

依目前 [FSM](/Users/shawn/Desktop/CVSD/HW/CVSD_H2_private/1151_hw2/01_rtl/core.v:938)，每個 vertex：

| 工作 | cycles |
|---|---:|
| 讀 x、y、z，各三拍 | 9 |
| View、Projection、NDC、Screen，各一拍 | 4 |
| WRITE_X、WRITE_Y、WRITE_DONE、NEXT_VERTEX | 4 |
| 合計 | **17** |

每個 triangle：

| 工作 | cycles |
|---|---:|
| 讀 i、j、k，各三拍 | 9 |
| 讀六個 screen 座標，各三拍 | 18 |
| BBOX_CAPTURE、PIXEL_INIT、NEXT_TRIANGLE | 3 |
| 掃描 bbox | **每個候選 pixel 一拍** |
| 合計 | **30 + Nscan** |

注意，`Nscan` 是 bbox 裡檢查的點數，包含最後沒有 covered 的點。

依目前 TB 從矩陣輸入結束後計數，一般非空輸入符合：

```text
總 cycles = 17 × vertex 數
          + 30 × triangle 數
          + 所有 bbox 的候選 pixel 數
          + 1
```

公開 p1–p4 的既有 cycles 都符合這個公式。

**以 p2 看，最大的瓶頸其實已經很清楚。**

| 成本 | cycles | 占比 |
|---|---:|---:|
| Vertex 全流程 | 433,228 | 27.2% |
| Triangle 讀 index、座標 | 866,970 | **54.5%** |
| Triangle 其他固定流程 | 96,330 | 6.1% |
| Pixel 掃描 | 195,152 | **12.3%** |
| 合計，含交接一拍 | **1,591,681** | |

所以我會依下面的順序優化。

**1. 最優先：三角形 SRAM 連續讀取。收益大，而且能保留所有浮點運算。**

目前 [三角形讀取流程](/Users/shawn/Desktop/CVSD/HW/CVSD_H2_private/1151_hw2/01_rtl/core.v:977) 是：

```text
送 i 地址 → 等待 → 收 i
送 j 地址 → 等待 → 收 j
送 k 地址 → 等待 → 收 k
```

同步 SRAM 可以連續接受地址。等待 i 回來的同時，就能送 j、k：

| 上升緣 | Core 更新地址 | Core 接收資料 |
|---|---|---|
| ① | i | — |
| ② | j | — |
| ③ | k | i |
| ④ | — | j |
| ⑤ | — | k |

這個表已考慮目前「地址也是 register 輸出」的延遲。

採用這種排程，先保持兩組讀取不重疊：

```text
三個 index：9 → 5 拍
六個座標：18 → 8 拍
合計：27 → 13 拍
```

**每個 triangle 可省 14 拍。p2 有 32,110 個 triangle，預估省 449,540 cycles，約占原本總量 28.2%。**

重點是重排地址與接收時序，不能直接刪掉所有 `WAIT`，否則會收到舊資料。

**2. 第二優先：Vertex 的 x／y／z 也改成連續讀取。**

[目前的頂點讀取](/Users/shawn/Desktop/CVSD/HW/CVSD_H2_private/1151_hw2/01_rtl/core.v:951) 同樣各走三拍，因此也能：

```text
讀 x、y、z：9 → 5 拍
每個 vertex：17 → 13 拍
```

p2 有 25,484 個 vertex，預估再省 **101,936 cycles**。

只做前兩項，保留其餘流程，p2 的公式估算會是：

```text
1,591,681 → 約 1,040,205 cycles
```

**約減少 34.6%。這是排程推估，尚未修改、模擬驗證。**

**3. 接著整理交接 state：收益較小，但修改範圍比較集中。**

幾個明顯位置：

| 位置 | 可改善方式 | 可能收益 |
|---|---|---|
| `BBOX_CAPTURE → PIXEL_INIT` | 捕捉 bbox 時，同時設定第一個 pixel | 每 triangle 省 1 拍 |
| `WRITE_DONE → NEXT_VERTEX` | 最後寫入提交時，同時更新 vertex index | 每 vertex 省 1 拍 |
| `SCREEN_CAPTURE → WRITE_X` | 直接把 screen 計算結果送入寫入輸出 register | 每 vertex 省 1 拍 |

這裡有兩個重要細節：

- 同拍設定 pixel 時，要使用 `bbox_x_start_result`，不能讀剛用 `<=` 更新的 `bbox_x_start`，那仍是舊值。
- `NEXT_TRIANGLE` 目前負責讓最後一筆 Frame 寫入提交。可以讓這拍同時預取下一個 triangle，但最後一個 triangle 仍須完成寫入後才能 `finish`。

因此這些 state 有可合併空間，但要保留原本承擔的工作。

**4. 再進一步：快取 screen 座標，並預取下一個三角形。**

實作更新：screen-coordinate cache 已完成，容量可調，預設 65,536；hit 為 1 拍、miss 為 4 拍。查詢使用頂點編號到 slot 的表，替換使用精確 LRU，詳細容量實驗與瓶頸見 [optimize_screen_cache.md](optimize_screen_cache.md)。以下 16 格／50.4% 是早期離線探勘數據；預取尚未實作。

目前相鄰 triangle 共用頂點時，仍會重新從 Vertex SRAM 讀取 x／y。

我另外用公開 index 資料做了離線分析：假設使用 **16 個頂點容量的 LRU cache**，p2–p4 的頂點存取命中率約 **50.4%**。這表示快取有值得研究的空間；實際省多少 cycles，還取決於查找、miss 處理與讀取排程。

也可以在目前 triangle 掃描時，用 Index SRAM／Vertex SRAM 預取下一個 triangle。這需要兩組三角形暫存器，避免把正在畫的座標覆寫。

這兩項潛力大，但控制複雜度比連續讀取高，適合第二階段處理。

**5. Vertex pipeline：改善整體吞吐量，但屬於架構調整。**

現在是一個 vertex 完整做完 17 拍，才開始下一個。

理想上可以重疊：

```text
vertex A：寫回
vertex B：座標轉換
vertex C：讀取
```

不過原始座標讀取與 screen 座標寫回共用同一組單埠 Vertex SRAM，需要安排衝突與資料緩衝。只增加運算單元，無法解決這個記憶體限制。

**6. Pixel 掃描優化：目前先放後面。**

目前三條 edge 已平行計算，**每拍就能檢查一個 pixel，covered 時也沒有額外寫入 state**。

可考慮多 pixel 平行、逐列縮小掃描範圍等方法，但：

- Frame SRAM 每拍只能寫一筆，多個 covered pixel 需要排隊。
- p2 的掃描只占 12.3%，現階段可改善的總量有限。
- 改用增量外積、不同精度或不同算術排列，會重新引入邊界捨入問題。

p1 的掃描占比較高，約 46.3%；等固定讀取成本下降後，再評估這部分比較合理。評分看 p1–p7 總和，hidden 的工作量目前未知。

另外，零面積三角形可以提早跳過整個 bbox 掃描，且沿用既有主面積判斷即可。不過我檢查公開 p1–p4，沒有主面積算成零的 triangle，所以這項對目前公開 cycles 沒有收益。

**我建議第一個實作目標是：先把 i／j／k 讀取從 9 拍改成 5 拍，確認完整 Frame golden 不變，再處理六個座標與 vertex 讀取。** 這樣每一步的省拍數都能清楚核對，也能保留目前已通過的浮點計算方式。
