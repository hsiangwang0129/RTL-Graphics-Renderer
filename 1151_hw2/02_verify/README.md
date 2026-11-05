# 自訂 hidden-style RTL 驗證

這是額外的測試工具，不是助教的 hidden patterns，也不是繳交 RTL 的一部分。作業依據仍是 PDF 與 [助教答覆整理](../../hw2_requirements.md)。

## TXT 模型測試

`../../hw2_models/` 的 `*_v.txt` 是 XYZ 頂點，`*_e.txt` 是三角形 index；附件沒有另外提供矩陣、影像尺寸或 golden。`models_bench.py` 將文字頂點轉成 FP32，並先逐字比對公開輸入：teapot 對應 p1，hutao 對應 p2–p4。只有頂點與 index 全部相符，才沿用該 pattern 的公開矩陣與 golden。

```sh
cd 1151_hw2/02_verify
python3 models_bench.py --backend local
```

在有課程 VCS / DW 的 server 可改用 `--backend vcs`。產生的輸入、TB、編譯與逐場景 log，以及含 RTL 雜湊的 `results.json` 都在 `build/models_from_txt_v1/`。這個流程不修改原始模型、RTL、公開測資或繳交包；使用本專案的詳細 TB 檢查轉換、SRAM、coverage、cache 與完整 Frame golden。這些模型與公開輸入相同，不是新增的官方 hidden testcase。

2026-10-20 本機實測 **4/4 PASS**，完整結果與限制見 [MODELS_RESULTS.md](MODELS_RESULTS.md)。

`stress.py` 產生原始 vertex/index/matrix 輸入和獨立預期結果，再執行實際的 `core.v`、`fp_dot4.v`、`fp_edge.v` 與同步 SRAM，從 reset、matrix valid 一直跑到 finish。沒有 force DUT 訊號，沒有跳過頂點轉換，也沒有直接預載 screen 座標到 DUT。

## 目前結論

最新 screen-coordinate cache 版本：預設 65,536 格，公開測試 5/5、完整壓力案例 111/111、16 格 cache 的隨機淘汰案例 64/64，以及 7 種容量共 164,607 次獨立 LRU 請求均 PASS。[容量研究與瓶頸報告](../01_rtl/optimize_screen_cache.md)、[本次驗證摘要](build/lru_verification.json)。以下原始案例與 p140 數值診斷的界線仍適用。

新增工具：`lru_bench.py` 實際編譯不同容量，執行公開 Frame golden 並比對獨立 LRU hit/miss 與 cycles；`check_lru.py` 檢查 cache 單元、非二次方容量、任意初始 directory/tag 與 reset；`summarize_lru.py` 核對本次已保存的 baseline／sweep／最終回歸紀錄。`stress.py --cache-entries 16 --case '^random_'` 可用較小容量測到整機替換路徑。

2026-10-19 本機已完成 **111 個一般／邊界案例，全部 PASS**。另外特別搜尋得到 `fp32_bbox_precision`，在本機確認 **FP32 全畫面 reference 與目前 bbox 排除產生 7 個 pixel 的差異**。所以不能把本套件描述為「已證明所有 hidden 都會 PASS」。詳見 [RESULTS.md](RESULTS.md)。

預設會保留並執行這個數值診斷案例，不會為了得到全 PASS 而調整它的 golden。目前完整套件應有 112 個案例（64 個 random，加上 `--large`），其中該診斷案例會回報 FAIL。

## ADFP：使用正式 VCS / DW

將 `02_verify` 與目前的 `01_rtl` 一起放到伺服器，保持兩者的相對位置。Python 3 只使用標準函式庫，不需安裝 NumPy。

```sh
cd 1151_hw2/02_verify
python3 stress.py --backend vcs --large
```

工具從課程路徑 `/usr/cad/synopsys/synthesis/cur/dw/sim_ver` 載入 DW，沒有複製或下載 vendor IP。`build/compile.log` 保存編譯訊息；每個場景有自己的 `.log`；`build/results.json` 保存 seed、RTL SHA-256、逐案例結果、cycles 與執行時間。遇到失敗會繼續測其餘場景，最後以非零 exit status 回報。

只重現發現的數值差異：

```sh
python3 stress.py --backend vcs --random-cases 0 --case '^fp32_bbox_precision$' --build build/precision
```

再以只檢查最終 Frame 的方式確認 pixel 差異：

```sh
python3 stress.py --backend vcs --random-cases 0 --case '^fp32_bbox_precision$' --frame-only --build build/precision_frame
```

若要觀察正式 DW 算出的主面積與三條 edge，可在上面第一次編譯後執行：

```sh
./build/precision/simv +SCENE="$PWD/build/precision/scenes/p140_fp32_bbox_precision" +CHECK_VERTICES +TRACE_NUMERICS
```

若 bbox 排除和本機一致，預期診斷會指出 `expected=7 actual=0`。這是相對於本套件的逐步 FP32 reference；**不是已取得助教對此輸入的官方 golden**。若 VCS 結果不同，應先核對 trace、DW 行為與捨入，不能直接更改 golden。

## 本機：Icarus / 自寫 DW 行為替身

```sh
python3 stress.py --backend local --large
```

需有 `iverilog`、`vvp`、`iverilog-vpi` 與 C compiler。VPI 算術以 native C `float` 完成每一步 FP32 運算；`local_dw_models.v` 是本專案自寫的測試替身，**不是 Synopsys 模型**，也不完整實作 DW status、所有 rounding modes、特殊數值或任意參數。它只涵蓋本 RTL 在這些有限正常數值案例中使用的組合。

本機的 TB 副本會把 Icarus 不支援的 `shortreal` helpers 改接 VPI。Python 另外產生的外部 screen、bbox、每三角形覆蓋數與 Frame golden，仍會獨立檢查結果。原始 `01_rtl/test.v` 與 RTL 不會被工具修改。

## Reference 如何避免沿用 DUT 的錯誤？

1. 用 Python `struct` 在每個算術步驟後轉回 binary32，計算 view、projection、perspective divide 與 screen x/y。相加樹採目前公開記錄的 `(p0+p1)+(p2+p3)`；這是 reference 的選擇，不是聲稱助教限定相同運算順序。
2. **不使用 DUT bbox，也不使用 Python bbox 限制 coverage reference。** 每個非零主面積三角形都測試整個 viewport 的 pixel 中心。
3. 每個三角形各自計算完整畫面應 covered 的數量，與實際寫入數比對；因此前面三角形把畫面蓋滿，也無法掩蓋後面三角形漏點。
4. 另外依 Python screen 座標計算 bbox 排除與整數界限，逐一比對 DUT，不只是檢查 DUT 自己產生的掃描範圍有沒有走完。
5. 六種排列、共邊、精確退化等指定案例，再以整數外積的精確幾何 oracle 交叉檢查 FP32 oracle。數值診斷同時保留「精確幾何 0」與「逐步 FP32 7」兩種結果。
6. 沿用詳細 TB 的逐拍檢查：SRAM 讀取、三角形資料、中心座標、edge、寫入延遲、最終寫入收尾、finish、所有頂點與 index 保存，以及完整 65,536-word Frame。
7. 在未使用的記憶體位置設 canary，檢查越界寫入；在 valid 以前延遲並放入無效 matrix 資料，檢查沒有提早處理；reset 長度與 valid 前的額外等待由固定 seed 決定。valid 仍只有一段連續的 32 筆，沒有自行假設規格允許中途停頓。

獨立算術不等於官方 reference：compiler 的 association、DW 的特殊數值行為，以及新測資的正式 golden 都仍有界線。這也是數值診斷需要正式工具與作業解讀確認的原因。

## 案例內容與參數

| 類別 | 涵蓋內容 |
|---|---|
| 精確邊界 | 6 種頂點排列、中心恰在邊／頂點、共邊與重疊 |
| 細三角形 | 邊界前後一個 FP32 ULP、極薄但非零面積 |
| 退化 | 水平／垂直／斜向共線、重複頂點、單點 |
| 畫面外 | 四側排除、跨畫面、角落覆蓋、大有限座標 |
| 尺寸 | 1×1、1×255、255×1、奇數長寬、254／255 與最後有效 pixel |
| 隨機 | 固定 seed、3D 旋轉與平移、共享／重複 index、雙繞向、深度約 0.11–99 |
| 數量上限 | 65,535 頂點、最高合法頂點 index 65,534、65,535 三角形、超過 16-bit 的 SRAM 地址 |
| 協定 | reset、valid 前等待、未使用頂點也轉換、最後寫入與穩定 finish |
| 防禦性延伸 | 空輸入、零三角形、零尺寸；不把這些當作助教已保證 hidden 一定包含的情境 |
| 數值診斷 | `fp32_bbox_precision`：精確幾何與逐步 FP32 側別判斷的差異 |

非空案例使用固定 FoV／near／far 的 projection，random view 是 rigid camera transform。Python 檢查輸入經 view 轉換後 z 在 near/far 之間、perspective divide 的 w 非零，運算結果有限；沒有自行將非法 index、w=0 或 NaN 當成合法 hidden 功能要求。

只產生測資、不執行 simulator：

```sh
python3 stress.py --backend generate --large
```

換 seed、增加隨機場景，或只測上限：

```sh
python3 stress.py --backend vcs --seed 20261020 --random-cases 128 --build build/seed20261020
python3 stress.py --backend vcs --large --random-cases 0 --case '^max_' --build build/max_counts
```

`--timeout` 是每個 simulator process 的 wall-clock 秒數，預設 180；TB 另有作業規定的 100,000,000 rendering-cycle 上限。`--frame-only` 只跑外部 final golden，適合把最終功能差異與內部階段監測分開重現。生成的 TB 和測資都在 `build/`，不加入 `01_rtl/rtl.f` 或 lint 清單。

案例從 `p100` 開始編號，名稱同時保留場景描述；例如目前的數值診斷是 `p140_fp32_bbox_precision`。`--case` 同時比對完整名稱與不含編號的場景名稱，原本的精簡重跑指令仍可使用。這些 p100 起的編號是自訂測試 ID，與助教 p1–p7 無關。
