# CVSD HW2：三角形 Rendering RTL

Verilog 實作頂點座標轉換、三角形 coverage 與 Frame SRAM 寫入。作業介面與功能以 PDF／助教答覆為準，整理見 [hw2_requirements.md](hw2_requirements.md)；自訂 reference 與本機模擬不能取代官方 golden 或正式工具驗證。

## 目前功能

- 接收 32 筆 row-major 矩陣資料：先 View matrix，再 Projection matrix。
- 依序讀取所有頂點的 FP32 x/y/z，執行 View、Projection、perspective divide 與 screen 轉換；screen x/y 寫回 Vertex SRAM，原始 z 保留。
- 依序讀取每個 triangle 的 i/j/k，透過 screen-coordinate cache 或 Vertex SRAM 取得三個頂點的 screen x/y。
- 計算並限制 bbox 掃描範圍，以 pixel 中心 `(x+0.5,y+0.5)` 進行三條平行 edge tests；支援兩種繞向、inclusive 邊界，零主面積不寫入 pixel。
- 每拍檢查一個 bbox 候選 pixel；covered 時送出 `32'h000080FF`，Frame 地址固定為 `256*y+x`。不寫未覆蓋點，以保留其他三角形的結果。
- 保留最後 SRAM 寫入的提交時間，完成後拉高 `finish` 並停在 `HOLD`。另有零頂點、零三角形及零尺寸的防禦分支。

目前沒有下一個 triangle 的預取、vertex pipeline 或多 pixel 平行掃描。

## 資料與執行流程

三組記憶體的地址單位都是 32-bit word；i/j/k 是整數頂點編號，不是直接的座標地址。

| 記憶體 | 格式 |
|---|---|
| Vertex SRAM | 頂點 v 的 x/y/z 位於 `3*v`、`3*v+1`、`3*v+2`；轉換後前兩筆改存 screen x/y |
| Index SRAM | triangle t 的 i/j/k 位於 `3*t`、`3*t+1`、`3*t+2` |
| Frame SRAM | pixel `(x,y)` 位於 `256*y+x`，TB 初始化背景為 `32'hFFFFFFFF` |

```text
reset → 收矩陣 → 所有頂點轉換與寫回
→ 讀 triangle i/j/k → 依序查三個頂點的 screen cache
→ bbox → pixel scan／coverage → 最後寫入提交
→ 下一個 triangle，或 HOLD／finish
```

## SRAM 與 Cache 優化

原始 vertex x/y/z 與 triangle i/j/k 都採五拍連續讀取，取代逐筆三拍、合計九拍的排程。screen 寫出、vertex 交接及 bbox 起點初始化也已合併。

| 項目 | 目前成本 |
|---|---:|
| 一個 vertex 的讀取、轉換、寫回 | 11 拍 |
| 一次 screen x/y cache hit | 1 拍 |
| 一次 screen x/y miss，含 SRAM 讀取與填入 | 4 拍 |
| 一個 triangle | `10 + 3*M + Nscan` 拍 |

`M` 是該 triangle 的 miss 數，`Nscan` 是 bbox 候選點數。一般非空輸入的 TB 計數為 `11*nvertex + 10*ntriangle + 3*總miss + ΣNscan + 1`，從矩陣輸入結束後計到完成，不含先前初始化與矩陣傳送。

Core 的編譯時參數：`SCREEN_CACHE_ENTRIES=65536`、`SCREEN_CACHE_ENABLE=1`。容量支援 1～65,536；停用 cache 仍保留四拍成對讀取。以下容量測試工具用 `--sizes 0` 表示停用，不是宣告零格陣列。

Cache 本體在 [screen_vertex_cache.v](1151_hw2/01_rtl/screen_vertex_cache.v)，由 [core.v](1151_hw2/01_rtl/core.v) 實例化。`slot_by_vertex` 依頂點編號直接查 slot，再核對配置範圍及 tag；不是 hash。座標存於 `xs/ys`，`older/newer` 雙向連結維護精確 LRU，滿格時覆用最舊 slot。cache 從空開始，不在頂點轉換時預填。

公開 p2～p4 在 2,916 格已只剩 cold miss；預設 65,536 格則避免未知存取順序造成容量淘汰。較大容量沒有自動增加 FSM 拍數，但儲存量、面積、功耗與時序可能更昂貴，仍需正式合成評估。完整數據見 [容量實驗與決策](1151_hw2/01_rtl/optimize_screen_cache.md)。

## 本機執行

需要 Python 3、Icarus Verilog（`iverilog`、`vvp`、`iverilog-vpi`）與 C compiler。Python 驗證工具使用標準函式庫，不需 NumPy；macOS 若已安裝 Homebrew，可用 `brew install icarus-verilog` 安裝 Icarus，C compiler 需可正常使用。

以下先從 repository 根目錄切到驗證目錄，後續本機指令皆在該目錄執行：

```sh
cd 1151_hw2/02_verify
python3 lru_bench.py --backend local --sizes 65536 --final-size 65536 --build build/readme_public
```

這會編譯目前 RTL，執行 p1～p4 詳細模式及 p2 一般模式，共 5 次公開測試；比對官方公開 Frame golden、獨立 LRU hit/miss 與預期 cycles。工具自動建置 C FP32 VPI、自寫 DW 行為替身及 Icarus 相容 TB 副本，不修改原始 RTL／TB。

不要直接將課程 [rtl.f](1151_hw2/01_rtl/rtl.f) 交給本機 Icarus：它引用伺服器的 Synopsys DW library，且詳細 TB 使用的 shortreal helpers 需透過上述工具轉接。

### 壓力與邊界驗證

排除已知數值診斷，執行 directed、64 個固定 seed random 與數量上限案例：

```sh
python3 stress.py --backend local --large --case '^(?!.*fp32_bbox_precision).*$' --build build/readme_stress
```

小容量整機淘汰測試，以及獨立 LRU 單元測試：

```sh
python3 stress.py --backend local --cache-entries 16 --case '^random_' --build build/readme_eviction
python3 check_lru.py --sizes 1,2,3,16,4096,8192,65536 --build build/readme_lru_unit
```

容量 sweep：每個容量跑 p2 一般模式，`--final-size` 指定的容量另外跑 p1～p4 詳細模式：

```sh
python3 lru_bench.py --backend local --sizes 0,16,64,256,1024,2048,2916,4096,8192,16384,65536 --final-size 65536 --build build/readme_capacity
```

TXT 模型測試：先將 [hw2_models](hw2_models/README.txt) 的頂點／index 與公開輸入逐字核對，相符後才沿用公開矩陣與 golden；不是新增官方 hidden 測資：

```sh
python3 models_bench.py --backend local --build build/readme_models
```

### 已知數值診斷

`fp32_bbox_precision` 的逐步 FP32 全畫面 reference 得到 7 個 covered pixels，精確幾何為 0，目前 RTL bbox 排除後也為 0；尚無該輸入的官方 golden。這是未解決的數值界線，不能宣稱 hidden 已全部驗證。可單獨重現：

```sh
python3 stress.py --backend local --random-cases 0 --case '^fp32_bbox_precision$' --build build/readme_precision
```

此案例預期回報 FAIL／非零退出碼。未指定排除條件的完整 `stress.py --large` 也會執行它；不要將診斷失敗誤當作工具安裝失敗。更多 trace 與 frame-only 用法見 [驗證工具說明](1151_hw2/02_verify/README.md)。

## 課程伺服器執行

需要課程 VCS、Synopsys DW 與 SpyGlass 環境。從 repository 根目錄執行：

```sh
cd 1151_hw2/01_rtl
for p in p1 p2 p3 p4; do
	vcs -f rtl.f +PATTERN="$p" -full64 -R -debug_access+all +v2k -sverilog -l "${p}_golden.log" || break
done
```

以上為一般 Frame golden 模式；使用本專案 TB 時可在 VCS 指令加 `+CHECK_VERTICES`，開啟完整階段檢查。接著執行 lint：

```sh
sg_shell -tcl lint.tcl
```

額外壓力測試可從 `01_rtl` 切到驗證目錄，保留正式 DW backend：

```sh
cd ../02_verify
python3 stress.py --backend vcs --large --case '^(?!.*fp32_bbox_precision).*$' --build build/readme_vcs_stress
```

`lru_bench.py` 與 `models_bench.py` 也支援 `--backend vcs`；`check_lru.py` 是 Icarus 單元測試工具，沒有 VCS backend。

## 如何判讀驗證結果

- 一般 TB：等待 `finish`，比對完整 65,536-word Frame 與公開 golden；逾時或不符會失敗。
- `+CHECK_VERTICES`：另檢查所有頂點轉換、SRAM 讀寫時序、index、cache hit/miss 資料、bbox、掃描順序、pixel 中心、edge／coverage、最後寫入及穩定 `HOLD`。
- 壓力工具：另以 Python 外部 reference 檢查全 viewport、每個 triangle 的覆蓋量及記憶體 canary，不只依賴 DUT 自己的 bbox。
- 各次執行的 `--build` 目錄保存生成測資／TB、編譯與模擬 logs、`results.json`；JSON 含結果與來源 SHA-256。請檢查退出碼及逐筆結果，不能只看到檔案產生就當作 PASS。
- 本機使用 native C FP32 與自寫 DW 替身，不完整涵蓋所有 DW rounding／status／特殊數值；不等於正式 DW、SpyGlass、合成或 STA 通過。

### 已保存的本機結果

以下是既有紀錄，不代表每次閱讀或更新本文件都重新跑過驗證：

| Pattern | 交接合併版 cycles | 加入 cache／成對讀取後 | 減少 |
|---|---:|---:|---:|
| p1 | 62,590 | 51,478 | 11,112 |
| p2 | 1,278,227 | 873,029 | 405,198 |
| p3 | 1,250,276 | 845,078 | 405,198 |
| p4 | 1,257,175 | 851,977 | 405,198 |
| 合計 | 3,848,268 | 2,621,562 | 1,226,706（31.88%） |

收益包含成對讀取與 cache，不能全部歸因於 cache。cache 版本既有壓力回歸為 111/111（排除上述數值診斷），16 格 random 為 64/64，7 種容量單元測試共 164,607 次請求通過；TXT 模型公開對照為 4/4。較新的 lint 清理後公開回歸仍為 5/5，cycles 不變。來源及版本界線見 [cache 報告](1151_hw2/01_rtl/optimize_screen_cache.md) 與 [TXT 模型結果](1151_hw2/02_verify/MODELS_RESULTS.md)。

## 檔案導覽與繳交

| 路徑 | 用途 |
|---|---|
| [01_rtl](1151_hw2/01_rtl/core.v) | Core、FP helpers、cache、TB、memory 與編譯／lint 清單 |
| [coverage.md](1151_hw2/01_rtl/coverage.md) | bbox、edge coverage、Frame 寫入及 finish 時序 |
| [optimize_cycle_count.md](1151_hw2/01_rtl/optimize_cycle_count.md) | 最新進度摘要與歷史優化分析 |
| [testbench.md](1151_hw2/01_rtl/testbench.md) | TB 檢查項目與各版本驗證紀錄 |
| [02_verify/README.md](1151_hw2/02_verify/README.md) | 壓力測試、reference、數值診斷及進階參數 |
| [submit/ADFP_README.md](submit/ADFP_README.md) | 已有繳交包與 ADFP 打包步驟 |

正式繳交需包含 `core.v`、`fp_dot4.v`、`fp_edge.v`、`screen_vertex_cache.v` 與 `rtl.f`；助教提供 TB／memory。ADFP 版另需適用的 SpyGlass report，實際規範以公告與助教答覆為準。修改工作目錄不會自動更新 submit 副本、壓縮檔或舊 report，打包前須核對來源版本；本機 PASS 不代表已上傳或提交。