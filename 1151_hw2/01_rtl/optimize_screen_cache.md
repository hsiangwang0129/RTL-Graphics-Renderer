# Screen 座標 cache：容量實驗與實作

本次預設採 **65,536 格**。若只看原始公開 index 順序，4,096 格已足夠；若以本作業的 correctness／cycle count 為優先，65,536 格能保留全部合法頂點，避免其他存取順序造成容量 miss。此結論針對目前「從空 cache 開始、依序處理 i/j/k」的架構，不代表整個 rendering 已達最低可能 cycles。

提交前 lint 更新：`screen_vertex_cache.v` 的 slot／count 比較已補上明確的零延伸，以修正 SpyGlass W362；`core.v` 另移除四個未使用的浮點 bbox 暫存器，以消除自寫 RTL 的 W528。詳見第 10、11 節。第 4～8 節的大規模實驗與 hashes 保留為這兩次修正前的歷史紀錄，新回歸結果另外保存。

最新作業依據見 [需求與助教答覆](../../hw2_requirements.md)。Q6／Q18／Q37 允許特定大陣列訊息豁免，Q46／Q47 仍要求可合成；Q50／Q51 的新增答覆允許其他精度與自行設計演算法。本次沒有變更 FP32 算術、沒有省略三角形、沒有預取下一個 triangle，也沒有在 valid 前預讀資料。

## 1. 已修改的硬體

- `core.v`：三角形的 i/j/k 依序查 cache，hit 同拍取得 x/y；miss 以四拍連續取得 x/y。
- `screen_vertex_cache.v`：可調容量、完全相聯的資料存放、精確 LRU 替換。
- `rtl.f`、`lint.tcl`：加入自寫 cache module。
- `test.v`：分別檢查 hit 資料、miss 的兩個 SRAM 地址與回應，保留所有 transform、coverage、Frame golden 與最後寫入檢查。

Core 的外部 ports 相同，增加 elaboration-time parameters：

```verilog
parameter SCREEN_CACHE_ENTRIES = 65536;
parameter SCREEN_CACHE_ENABLE  = 1;
```

容量支援 1～65,536，非二次方也可使用。`SCREEN_CACHE_ENABLE=0` 停用 cache，但保留四拍 x/y 連續讀取，供比較讀取排程本身的收益。測試工具的容量 `0` 代表這個 bypass 設定。

預設仍維護共用的 LRU 邏輯，但因容量足以容納所有合法頂點，不會需要淘汰。較小容量的替換行為則由獨立 LRU reference 驗證。

## 2. 一次頂點請求需要幾拍？

hit：在 `READ_TRI_ADDR` 的上升緣，直接將 cache 的 x/y 保存到對應 `tri_ix/iy`、`tri_jx/jy` 或 `tri_kx/ky`，共 **1 拍**。

miss：

| 上升緣執行的 state | Core 動作 | SRAM 動作 |
|---|---|---|
| `READ_TRI_ADDR` | 送出 x 地址 | 使用先前輸出，尚未回傳本次 x |
| `READ_TRI_WAIT` | 送出 y 地址 | 讀 x，更新 rdatav |
| `READ_TRI_CAPTURE` | 保存 x 到 tri_miss_x | 讀 y，更新 rdatav |
| `READ_TRI_Y_CAPTURE` | 保存完整 x/y，並填入 cache | y 回應已可由 Core 使用 |

共 **4 拍**。原版每個頂點 x/y 各三拍，共 6 拍。`tri_coord_count` 現在依序為 0、2、4，表示 i/j/k；最後設為 5，表示六個座標完整備妥。

SRAM 沒有 read-enable，we=0 時仍會重讀目前地址。這裡減少的是取得必要座標的讀取排程與等待拍數，不是聲稱其他週期 SRAM 完全沒有實體讀取動作。

## 3. 為何沒有每次比較數千個 tag？

第一版逐格搜尋 tag。它通過獨立 LRU 測試，但容量增加時搜尋成本也增加。最終版利用合法頂點編號的 16-bit 範圍，加入 `slot_by_vertex[0:65535]`：

```text
頂點編號 → 查詢可能的 cache slot
                    ↓
         slot 已配置，而且 tag 吻合？
              ↓是             ↓否
         取出 x/y             miss
```

這張表保存 slot 編號，不是所有頂點的 x/y；資料仍可放在任意 cache 格，滿了仍按 LRU 淘汰，因此沒有改成直接對映、也沒有引入 hash conflict miss。

LRU 使用 `older[]`／`newer[]` 雙向鏈結，以及最舊／最新的兩個端點。hit 時把該格移到最新位置；滿了就重用最舊的格。每次只更新相鄰連結，沒有每次遞增所有格子年齡的迴圈。

Reset 只清配置數與端點，陣列內容不清空。只有 `slot < used_count` 且 tag 相符才接受 hit；被淘汰頂點留下的 stale directory 會因 tag 不符而 miss。獨立單元測試額外填入任意初始 directory／tag，並在使用中 reset，確認不依賴未知值產生的模擬假象。

## 4. 實際 RTL 的容量比較

下表每個容量都實際執行 p2 RTL，完整比對官方公開 Frame golden；hit/miss 另與 Python OrderedDict 的精確 LRU 比對。p3/p4 的 index stream 相同，所以命中統計相同；表中的 cycles 是 p2，不能直接當成 p3/p4 cycles。

| 容量 | p2 命中率 | p2 cycles | 本 cache 宣告儲存量，約 |
|---:|---:|---:|---:|
| bypass | 0% | 1,085,567 | 0 |
| 16 | 50.3903% | 939,944 | 32.17 KiB |
| 64 | 61.5343% | 907,739 | 48.72 KiB |
| 256 | 68.7377% | 886,922 | 67.00 KiB |
| 1,024 | 73.0697% | 874,403 | 92.50 KiB |
| 2,048 | 73.4257% | 873,374 | 113.50 KiB |
| 2,916 | 73.5451% | 873,029 | 133.02 KiB |
| 4,096 | 73.5451% | 873,029 | 148.00 KiB |
| 8,192 | 73.5451% | 873,029 | 210.00 KiB |
| 16,384 | 73.5451% | 873,029 | 328.00 KiB |
| 65,536 | 73.5451% | 873,029 | 1,024.01 KiB |

儲存量包含 x/y、16-bit tag、LRU 連結、反向查詢表與控制暫存器，**不是合成後面積**。若 `W=max(1,ceil(log2(N)))`，宣告位元數為 `N*(80+2*W) + 65536*W + 3*W + 1`。因此這個最終架構即使只有 16 格，仍付出約 32 KiB 的反向查詢表成本，不能只報 x/y 的 128 B。

容量 sweep 共 19 次公開模擬（含 4,096／65,536 格的詳細模式），最終預設版本再完整執行 5 次。原始紀錄：

- [0～8,192 格實測](../02_verify/build/lru_indexed/results.json)
- [16,384／65,536 格實測](../02_verify/build/lru_large/results.json)
- [最終版本公開回歸](../02_verify/build/lru_final_public/results.json)

前兩組實驗與最終 source 的差異只有預設容量；每次編譯都明確 override 容量。驗證腳本逐檔比對 source snapshot，確認演算法與資料路徑相同。

## 5. 為什麼最後採 65,536，而不是 4,096？

原始 p2 有 96,330 次頂點請求、25,484 個不同頂點。從空 cache 開始，每個不同頂點第一次使用仍要讀 SRAM，所以最高命中率為：

```text
(96,330 - 25,484) / 96,330 = 73.5451%
```

離線求得原始 p1 的最小飽和容量為 10，p2/p3/p4 為 2,916。這說明原始公開順序的 locality 很好，不代表 hidden 也有相同順序。

我以 seed=20261019 打亂 p2 的整個三角形順序，保留每個三角形內的 i/j/k。以下為**離線 LRU 模型**，沒有把這個重排當成正式 hidden 測資，也沒有將它混稱為 RTL 實測：

| 容量 | 原始順序命中率 | 打亂三角形順序命中率 |
|---:|---:|---:|
| 16 | 50.39% | 0.07% |
| 256 | 68.74% | 1.05% |
| 1,024 | 73.07% | 3.97% |
| 4,096 | 73.55% | 15.33% |
| 8,192 | 73.55% | 29.89% |
| 16,384 | 73.55% | 56.15% |
| 65,536 | 73.55% | 73.55% |

依 16-bit nvertex 介面，最多 65,535 個頂點；65,536 格可保留全部，任何合法順序都沒有容量淘汰造成的 miss。對相同的空 cache、精確 LRU 與固定 hit/miss 拍數，增大容量不會增加 miss。這是選擇全容量的依據，不是聲稱知道 hidden 的最佳實測分數。

### 5.1 選型指標：總 cycles，不是平均降幅

依 [需求 Q25](../../hw2_requirements.md)，performance 比的是 p1～p7 的 cycles 總和。基準固定時，應最小化 `sum(C_new)`，等價於最大化 `sum(C_old-C_new)`；整體降幅是 `sum(C_old-C_new)/sum(C_old)`。不要把每個 pattern 的百分比直接取算術平均：那會讓很小的 pattern 和很大的 pattern 有相同權重，與評分目標不同。hit rate 是解釋原因的指標，不是最終評分。

容量之間的比較應以相同的四拍成對讀取版本為基準，避免把排程改善算成 cache 收益。以下沿用第 4 節的歷史 RTL 實測，不是本次重新執行模擬：

| 容量 | p2 cycles（RTL 實測） | p2 cache 單獨省拍，相對 bypass | p1～p4 總 cycles | 比滿容量多幾拍 | 宣告儲存量 |
|---:|---:|---:|---:|---:|---:|
| 1,024 | 874,403 | 211,164 | 2,625,684（推算） | 4,122 | 92.50 KiB |
| 2,048 | 873,374 | 212,193 | 2,622,597（推算） | 1,035 | 113.50 KiB |
| 2,916 | 873,029 | 212,538 | 2,621,562（推算） | 0 | 133.02 KiB |
| 4,096 | 873,029 | 212,538 | 2,621,562（RTL 實測） | 0 | 148.00 KiB |
| 65,536 | 873,029 | 212,538 | 2,621,562（RTL 實測） | 0 | 1,024.01 KiB |

推算依據：p1 的離線最小飽和容量為 10，因此表內容量皆維持 p1=51,478；p2/p3/p4 的 index stream 相同，容量縮小造成的額外 miss 相同，每個額外 miss 加 3 拍。1,024 格比滿容量每個大 pattern 多 458 misses，因此合計多 `458*3*3=4,122` 拍；2,048 格為 `115*3*3=1,035` 拍。這些總和不是各容量都重跑四個 pattern 的宣稱。

合理的決策分成兩種目標：

- **本作業以 cycles 為主、hidden 順序未知：維持 65,536 格。** 固定 hit/miss 拍數下，它對任何合法頂點順序都只剩 compulsory/cold miss；正確性、正式 lint 與可合成性仍是前置條件。這是對存取順序的保守策略，不是量到 hidden 分數，也不是最省面積的策略。
- **有面積／功耗／時序預算：先定資源上限，再在可行容量中最小化總 cycles。** 只針對目前公開 workload，4,096 是簡單的二次方飽和候選；2,916 是這些 stream 的最小飽和值，但不是跨 workload 的通用最佳容量。兩者 slot 位寬相同，非二次方容量不會自動增加 FSM 拍數。
- **需要更小的中間值：1,024 或 2,048 可列入候選。** 相對滿容量，公開總 cycles 分別僅增加約 0.1572%／0.0395%，仍保留約 99.3594%／99.8391% 的 cache 單獨省拍收益；但打亂 p2 三角形順序後，兩者離線命中率降至 3.97%／7.84%，不能只靠原始 public 就認定 hidden 也值得縮小。

因此目前不直接把 RTL 預設改小。若要做硬體折衷，應對候選容量使用相同工具／約束取得面積、critical path、功耗估計與 lint 結果，再比較代表性 workload 的總 cycles。若需求改為真實執行時間，還要比較 `cycles * clock_period`；只有 cycles 的數據無法證明哪個容量的實體電路最快。

離線順序敏感度原始資料見 [order analysis](../02_verify/build/lru_order_analysis.json)。打亂順序是 locality 壓力分析，不是官方 hidden，也不是完整 RTL Frame 驗證。

## 6. 收益要分開計算

相對交接合併版，單個三角形由 `25+Nscan` 變成 `10+3*M+Nscan`，M 是該三角形的 miss 次數。

一般非空輸入的總 cycles：

```text
11*nvertex + 10*ntriangle + 3*總miss + ΣNscan + 1
```

相對舊版節省 `6*ntriangle + 3*總hit`。以 p2 為例：

| 版本 | cycles | 相對前一列節省 |
|---|---:|---:|
| 交接合併版，x/y 各讀三拍 | 1,278,227 | — |
| x/y 四拍成對讀取，停用 cache | 1,085,567 | 192,660 |
| 啟用 65,536 格 cache | 873,029 | 212,538 |

合計少 **405,198 cycles，約 31.70%**。其中 192,660 來自讀取排程，212,538 才是命中後不再等 SRAM 回應的收益。

### p1～p4：加入 cache 前後的實測

比較基準是「已完成 index／vertex 連續讀取與交接 state 合併，但尚未加入 screen cache」的版本；不是最初未優化的 RTL。本次版本使用預設 65,536 格，從空 cache 開始。

| Pattern | 加入前：交接合併版 | 加入後：本次版本 | 減少 cycles | 減少比例 | Frame golden |
|---|---:|---:|---:|---:|---|
| p1 | 62,590 | 51,478 | 11,112 | 17.75% | PASS |
| p2 | 1,278,227 | 873,029 | 405,198 | 31.70% | PASS |
| p3 | 1,250,276 | 845,078 | 405,198 | 32.41% | PASS |
| p4 | 1,257,175 | 851,977 | 405,198 | 32.23% | PASS |
| 總和 | 3,848,268 | 2,621,562 | 1,226,706 | 31.88% | 4/4 PASS |

減少比例為 `(加入前 - 加入後) / 加入前`。cycles 沿用 TB 從矩陣輸入結束後到 finish 的計數，不含前面的 Frame 初始化與矩陣傳送；不是模擬程式的執行秒數。

這次同時改善 x/y 讀取排程，因此上述減少量不能全歸因於 cache。拆開如下：

| Pattern | Triangle 數 | Cache hit | Cache miss | 命中率 | 成對讀取省下 `6*T` | Cache 本身省下 `3*H` |
|---|---:|---:|---:|---:|---:|---:|
| p1 | 880 | 1,944 | 696 | 73.6364% | 5,280 | 5,832 |
| p2 | 32,110 | 70,846 | 25,484 | 73.5451% | 192,660 | 212,538 |
| p3 | 32,110 | 70,846 | 25,484 | 73.5451% | 192,660 | 212,538 |
| p4 | 32,110 | 70,846 | 25,484 | 73.5451% | 192,660 | 212,538 |
| 總和 | 97,210 | 214,482 | 77,148 | 73.5459% | 583,260 | 643,446 |

`T` 是 triangle 數，`H` 是 hit 次數。一次請求取得一個頂點的完整 x/y，所以每個 triangle 有三次請求，命中率是 `H / (3*T)`。原本一次請求 6 拍，現在 miss 4 拍、hit 1 拍：

```text
先改善排程：每次請求 6 → 4 拍，每個 triangle 省 3*2 = 6 拍
再加入 cache：每次 hit 由 4 → 1 拍，額外省 3 拍

總減少 cycles = 6*T + 3*H
             = 583,260 + 643,446
             = 1,226,706（p1～p4 合計）
```

分項數字依實測 hit/miss 與固定 state 成本計算，四個 pattern 都與前後實測差值吻合；p2 另有實際 bypass 模擬 1,085,567 cycles 交叉核對。p3/p4 的 index stream 相同，因此 hit/miss 與省下的拍數相同；總 cycles 仍因 pixel 掃描量不同而不同。

原始資料為 [加入前的公開驗證紀錄](../02_verify/build/state_handoff/verification.json) 與 [加入後的公開驗證紀錄](../02_verify/build/lru_final_public/results.json)。以上是本機 Icarus＋FP32/DW 行為模型結果，公開 Frame golden 全部通過；尚未以課程 VCS／DW 重跑。本次整理重新核對目前 RTL／TB 的 SHA-256 與加入後紀錄一致，沒有重新執行整套模擬。

## 7. 開大後實際遇到的瓶頸

1. **原始公開資料先碰到命中率上限。** 2,916 格後只剩 cold miss，容量再大也不能讓尚未讀入的頂點直接命中。最終版沒有在頂點轉換時預填 cache。
2. **逐格 tag 搜尋與逐格更新年齡會放大控制成本。** 最終版改用反向查詢表與雙向 LRU 連結，避免每次做數千次搜尋／更新。這用更多儲存換取較簡單的每次請求控制。
3. **編譯負擔與儲存量仍增加。** 本機 Icarus sweep，4,096 格編譯約 13.66 CPU 秒，65,536 格約 26.03 CPU 秒；另一輪最終編譯為 46.28 CPU 秒。p2 一般模式約 15.54／17.55 CPU 秒。這些是本機觀察值，同時有其他測試執行，不能當作正式工具時間保證，更不是電路 delay。
4. **主要剩餘 cycles 不全屬於 cache。** p2 的 873,029 拍包含：頂點轉換／寫回 280,324；index 讀取 160,550；三次 lookup 96,330；首次 miss 額外等待 76,452；bbox／最後寫入收尾 64,220；pixel 掃描 195,152；固定 1 拍。只加容量不會消除這些成本。
5. **沒有量到正式合成／實體時序的上限。** 本機沒有課程 VCS/DW、SpyGlass 或合成工具，不能宣稱 65,536 格已通過正式 lint／合成。Icarus 則已實際成功編譯、模擬此容量，包含數量上限案例。

**容量大會不會讓查找多幾拍？目前 RTL 不會自動多拍，但硬體可能更難跑快。** 查找是組合路徑 `lookup_tag → slot_by_vertex → tag/valid 比較與 x/y 選取 → Core 暫存器`；LRU 更新另有相依的 link 讀取與多個動態位置寫入。這不是逐格串行搜尋，卻也不是與容量無關的實體 delay。陣列變大可能增加 mux、解碼、線長、負載與儲存功耗；多位置寫入、組合讀取的陣列也不保證能直接推成單埠同步 SRAM，實際實作需由合成工具確認。宣告位元數不等於 cell 面積或實際功耗。

若為收斂時序而增加 pipeline／同步 RAM 讀取，就必須同步修改 Core 的查詢排程，此時 hit 不再保證 1 拍，現有 cycles 公式及容量排名都要重算。不能把「模擬固定 1 拍」解讀成「任何容量皆能在任意 clock 下 1 拍完成」。4,096 到 65,536 格的宣告儲存量約增加 6.92 倍，原始公開 cycles 卻完全不變；這正是開大並非所有工程目標都更好的實例。

滿容量時 LRU 已沒有淘汰的必要。若接著追求更少 cycles，可研究在頂點轉換時直接保存完整 screen 座標表，消除首次 miss；單純 x/y 表只需 512 KiB，少於目前共用 LRU 架構約 1 MiB。這是後續架構方向，本次尚未實作。

## 8. 驗證與重現

- 最終預設容量：公開 p1～p4 詳細模式＋p2 一般模式 **5/5 PASS**。
- 完整自訂壓力案例 **111/111 PASS**，含 65,535 vertices、65,535 triangles。
- cache=16 的隨機整機測試 **64/64 PASS**，其中 41 個場景確實有容量 miss，測到淘汰後重新讀取。
- 獨立 LRU unit：1、2、3、16、4,096、8,192、65,536 格，共 **164,607 次請求**，全部符合 Python OrderedDict hit/data reference；包含 reset 與任意初始 directory/tag。
- 全部 175 個整機壓力場景的 hit/miss 獨立比對、cycle 差值公式、候選點數與寫入數比較均通過。
- 既有 `p140_fp32_bbox_precision` 數值診斷未納入 111 個案例；其 FP32 reference 與精確幾何／bbox 的差異沒有因 cache 而解決，也沒有取得官方 hidden golden。

[完整驗證摘要與 source hashes](../02_verify/build/lru_verification.json)。所有 FP helper 與 SRAM 模型維持原檔案。

本機執行：

```sh
cd 1151_hw2/02_verify
python3 lru_bench.py --backend local
python3 check_lru.py --sizes 1,2,3,16,4096,8192,65536
python3 stress.py --backend local --large --case '^(?!.*fp32_bbox_precision).*$' --build build/lru_final_stress
python3 stress.py --backend local --cache-entries 16 --case '^random_' --build build/lru_eviction_stress
```

`summarize_lru.py` 核對此次保存的各組 build 目錄，產生 `build/lru_verification.json`；它需要先前交接版 baseline 與容量 sweep 的原始紀錄，不能只靠一個新建空目錄重現全部歷史比較。

ADFP 正式環境：

```sh
cd 1151_hw2/01_rtl
vcs -f rtl.f +PATTERN=p2 -full64 -R -debug_access+all +v2k -sverilog +CHECK_VERTICES -l p2_cache.log
sg_shell -tcl lint.tcl
```

完整正式容量比較可在 `02_verify` 執行 `python3 lru_bench.py --backend vcs`。新增 `screen_vertex_cache.v` 須隨 RTL 繳交，且保留在 rtl.f／lint.tcl 的來源清單中。

## 9. 哪些程式碼讓 cache 減少 cycles？

關鍵是「命中後改走一拍的路徑」。只新增儲存陣列，若 FSM 仍照常等 SRAM，cycles 不會下降。以下行號以本次整理時的版本為準。

### 全流程與 LRU 本體

Cache 本體是 [screen_vertex_cache.v](screen_vertex_cache.v)，Core 的實例為 `g_screen_cache.u_cache`。它保存 screen x/y，不是原始 x/y/z、index 或 Frame pixel。

```text
reset：used_count=0，LRU 端點歸零，尚無有效 cache entry
    ↓
Core 收矩陣 → 所有 vertex 轉換 → screen x/y 寫回 Vertex SRAM
    ↓                              （此階段不預填 cache）
五拍讀 triangle i/j/k → tri_coord_count=0，先選 i
    ↓
READ_TRI_ADDR：vertex ID → directory slot → 配置範圍與 tag 檢查
    ├─ hit：同拍收 x/y，LRU 將此 slot 移到 MRU
    └─ miss：四拍讀 SRAM x/y，最後一拍同時收座標與 fill
                        有空格：使用 used_count 指向的新 slot
                        無空格：覆用 lru_head（最久未使用）
                        更新 tag、directory、x/y，並把 slot 接到 MRU
    ↓
counter 0 → 2 → 4：依序處理 i/j/k；最後設為 5
    ↓
BBOX_CAPTURE → PIXEL_SCAN（畫面外則跳過）→ NEXT_TRIANGLE
    ↓
提交最後 Frame 寫入 → 下一 triangle 或 HOLD/finish
```

`lru_head` 是最舊端、`mru_tail` 是最新端，`older/newer` 是雙向連結。hit 或 fill 更新最近使用次序，已在 MRU 的 slot 不必搬動；滿格 miss 才需要淘汰。舊頂點在 directory 留下的 slot 不必清除，因為該 slot 的 tag 已換成新頂點，舊頂點再查時會 tag mismatch 而 miss。cache 跨 triangle 保留，reset 才失效；正確性也依賴此架構在繪圖期間不再改動 screen x/y。

### ① 查詢目前要用的頂點，並連接填入時機

見 [core.v：cache 接線](core.v#L138)（第 138～151 行）：

```verilog
wire [31:0] tri_vertex_id = (tri_coord_count == 3'd0) ? tri_i :
    (tri_coord_count == 3'd2) ? tri_j : tri_k;

// u_cache 的部分接線
.lookup_en(state == READ_TRI_ADDR),
.lookup_tag(tri_vertex_id[15:0]),
.hit(tri_cache_hit), .x(tri_cache_x), .y(tri_cache_y),
.fill_en(state == READ_TRI_Y_CAPTURE),
.fill_x(tri_miss_x), .fill_y(rdatav)
```

`tri_coord_count=0/2/4` 分別選 i/j/k。cache 查的是頂點編號，保存的是該頂點已轉換好的 screen x/y；不同 triangle 用到同一頂點時可以重用。

### ② Cache 判斷命中，直接輸出 x/y

見 [screen_vertex_cache.v：查詢](screen_vertex_cache.v#L39)（第 39～47 行）：

```verilog
always @(*) begin
    hit = 1'b0;
    hit_slot = slot_by_vertex[lookup_tag];
    if (lookup_en && ({1'b0, hit_slot} < used_count) && (tags[hit_slot] == lookup_tag))
        hit = 1'b1;
end

assign x = hit ? xs[hit_slot] : 32'd0;
assign y = hit ? ys[hit_slot] : 32'd0;
```

先由頂點編號查 slot，再確認此格已配置且 tag 相符。命中時 x/y 經組合邏輯輸出，不必等待外部 SRAM 的讀取回應。

### ③ FSM 在 hit 時跳過三個等待／接收 state

見 [core.v：READ_TRI_ADDR 的轉移](core.v#L990)（第 990～1005 行）：

```verilog
READ_TRI_ADDR: begin
    if (!tri_cache_hit)
        next_state = READ_TRI_WAIT;
    else if (tri_coord_count == 3'd4)
        next_state = BBOX_CAPTURE;
    else
        next_state = READ_TRI_ADDR;
end
```

```text
miss：READ_TRI_ADDR → READ_TRI_WAIT → READ_TRI_CAPTURE → READ_TRI_Y_CAPTURE
      共 4 拍，接著讀下一個頂點或進 BBOX_CAPTURE

hit ：READ_TRI_ADDR
      共 1 拍，接著讀下一個頂點或進 BBOX_CAPTURE
```

**這個分支就是每次 hit 省下 3 拍的核心。** i/j 命中時雖然 state 名稱仍為 `READ_TRI_ADDR`，處理的頂點已經換成下一個。

### ④ 同一拍收下兩個座標，並推進到下一個頂點

見 [core.v：命中資料接收](core.v#L1179)（第 1179～1190 行）：

```verilog
if (tri_cache_hit) begin
    case (tri_coord_count)
        3'd0: begin tri_ix <= tri_cache_x; tri_iy <= tri_cache_y; end
        3'd2: begin tri_jx <= tri_cache_x; tri_jy <= tri_cache_y; end
        3'd4: begin tri_kx <= tri_cache_x; tri_ky <= tri_cache_y; end
        default: begin end
    endcase
end else begin
    addrv <= 3*tri_vertex_id;
end
```

見 [core.v：頂點選擇 counter](core.v#L911)（第 911～924 行）：hit 或 miss 的 x/y 已收齊時，counter 從 `0 → 2 → 4 → 5`。因此 hit 那拍同時保存 x/y、更新 counter；下一拍就能查下一個頂點。最後一個頂點完成才進 bbox 計算。

### ⑤ Miss 時保存座標，供後續重用

見 [core.v：SRAM 回應接收](core.v#L1192)（第 1192～1207 行）與 [screen_vertex_cache.v：填入](screen_vertex_cache.v#L70)（第 70～76 行）：

```verilog
// core.v
READ_TRI_WAIT:    addrv <= 3*tri_vertex_id + 20'd1;
READ_TRI_CAPTURE: tri_miss_x <= rdatav;
// READ_TRI_Y_CAPTURE：把 tri_miss_x / rdatav 收進三角形座標；同拍 fill_en=1

// screen_vertex_cache.v
if (fill_en) begin
    tags[fill_slot] <= lookup_tag;
    slot_by_vertex[lookup_tag] <= fill_slot;
    xs[fill_slot] <= fill_x;
    ys[fill_slot] <= fill_y;
end
```

填入和 y 的接收發生在同一個上升緣，沒有新增專門的 fill state。下一個頂點若編號相同，也能立即 hit。

`READ_TRI_WAIT` 同時送出 y 地址，則是本次另外一項「6 → 4 拍」的讀取排程改善。LRU 的 `older/newer` 與端點更新負責容量不足時選擇淘汰對象；真正讓 Core 每次命中少等三拍的是上面的 FSM 分支、同拍接收與 counter 更新。

## 10. 提交前 SpyGlass 訊息與 W362 修正

使用者提供的 SpyGlass 截圖包含一項需要修正的位寬比較：`hit_slot` 在預設容量是 16-bit，`used_count` 是 17-bit。現在將左側明確補零到相同位寬：

```verilog
// 原本
hit_slot < used_count
// 修正
{1'b0, hit_slot} < used_count
```

兩者都是 unsigned，原本 Verilog 的比較會自動補零；本次改成明確寫出相同的擴展，保持命中條件與 cycle 排程不變。不能把 `used_count` 縮成 16-bit，或只取它的低 16-bit 比較：全容量單元測試會填滿 65,536 格，計數器必須能表示 65,536。工作目錄與 `submit/1151_hw2/01_rtl/` 的 cache 檔案均已同步此修正，既有壓縮檔不會自動更新。

| 截圖訊息 | 判讀與處理 |
|---|---|
| `W362`：`hit_slot` 16-bit／`used_count` 17-bit | 已修改 RTL 明確補零；需在伺服器重跑 SpyGlass，確認此項消失。 |
| `SYNTH_5273`：`tags` 共 1,048,576 bits，超過 mthresh=4096 | 符合 Q18／Q37 的大陣列門檻豁免。 |
| `ErrorAnalyzeBBox` 明列因 `SYNTH_5273` 而無法合成 | 符合 Q18 所述由大陣列門檻引起的連帶訊息豁免；不是一律忽略所有不可合成訊息。 |
| `W123`：directory、tag、LRU 連結陣列太大 | 符合 Q18 的大陣列豁免。 |
| `CMD_overloadrule01`：W339 overload specification ignored | 符合 Q45 的豁免。 |
| `W240`：`rdataf` 未讀取 | 符合 Q1 的豁免。 |
| DW 未連接輸出 `W287b`／DW status 未使用 `W528` | 符合 Q33／Q38 的豁免。 |
| 泛稱請參閱 `SignalUsageReport.rpt` 的 `W240`／`W241` | 後續截圖已提供部分訊號明細，見第 11 節；仍不能僅依規則編號全部豁免。 |

助教原文見 [最新討論快照](</Users/shawn/.codex/attachments/8602b7c2-372b-4d0b-bb51-49dade203e33/Pasted text.txt>)；逐題索引見 [需求與助教答覆](../../hw2_requirements.md)。本次沒有提高 mthresh、沒有加入 waiver，也沒有修改報告內容。

修正後本機驗證通過：7 種容量（1、2、3、16、4,096、8,192、65,536），共 164,607 次請求；公開 p1～p4 詳細模式與 p2 一般模式共 5/5 PASS。四個 pattern 的 cycles、hit/miss 均與修正前相同。紀錄分別存於 [LRU 單元測試](../02_verify/build/lru_width_fix_unit/results.json)、[公開回歸](../02_verify/build/lru_width_fix_public/results.json) 與 [修正核對摘要](../02_verify/build/lru_width_fix_verification.json)。

本機沒有 SpyGlass，以上分類不代表已完成正式 lint 驗收；提交前須用更新後檔案重跑 `sg_shell -tcl lint.tcl`，並將新產生的 report 放入 ADFP 提交版本。

## 11. SignalUsageReport 明細與未使用 bbox 暫存器

使用者於 2026-10-20 提供的後續截圖確認以下訊息：

| 訊號與訊息 | 判斷 |
|---|---|
| `rdataf[31:0]`，W240 not read | Q1 明確允許豁免。 |
| `bbox_max_x_int_status`，W528 set but not used | 是 `DW_fp_flt2i` 的 status 輸出，符合 Q33／Q38。 |
| `SPY_DW_WORK` 內 DW multiplier／adder 的 `dec`，W241 not set | 與另一則 Q51（蕭以勝）的提問相符，助教確認 DW 內部 warning 可豁免。W241 泛指訊號未設定，不限於 output port。 |
| `bbox_max_x`，W528 set but not used | 是自寫 RTL 的多餘暫存器，未套用 DW status 豁免；已移除。 |

檢查完整 RTL、詳細 TB 與 stress hook 後確認，`bbox_min_x`、`bbox_max_x`、`bbox_min_y`、`bbox_max_y` 四個 32-bit 暫存器都僅有宣告、reset 和 `BBOX_CAPTURE` 寫入，沒有任何讀取者，因此一併移除這些宣告及賦值。實際 bbox 比較、clamp 和整數轉換均直接使用 `bbox_*_result`；四個整數掃描邊界暫存器、FSM 與 pixel 排程不變。此修改已同步到 `submit/1151_hw2/01_rtl/core.v`。

助教對 DW `dec` 的原文見 [Q51 問答](</Users/shawn/.codex/attachments/8602b7c2-372b-4d0b-bb51-49dade203e33/Pasted text.txt:1250>)，自寫 wrapper 的 DW status 輸出見 [Q33](</Users/shawn/.codex/attachments/8602b7c2-372b-4d0b-bb51-49dade203e33/Pasted text.txt:824>)。這些判斷只涵蓋截圖中已讀到的訊息，不代表整份 SpyGlass 報告均已確認。

本次本機公開回歸 p1～p4 詳細模式與 p2 一般模式共 5/5 PASS；cycles 分別維持 p1=51,478、p2=873,029、p3=845,078、p4=851,977，hit/miss 也與清理前相同。結果另外存於 [lint 清理後紀錄](../02_verify/build/lru_lint_cleanup_public/results.json) 與 [核對摘要](../02_verify/build/lru_lint_cleanup_verification.json)。提交前需將新版 `core.v` 與上一輪已修正位寬的 `screen_vertex_cache.v` 一起同步至伺服器，重新執行 lint，更新 ADFP 版 report 並重新打包。
