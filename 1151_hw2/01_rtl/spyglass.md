# SpyGlass：RTL 靜態檢查筆記

本筆記整理 HW2 頂點處理階段的 lint 問題與修改，依據為實際報告、目前 RTL，以及截至 2026-10-18 使用者提供的[課程討論快照](</Users/shawn/.codex/attachments/8591adf7-a5e2-494a-addf-34e41d1680f6/Pasted text.txt>)。「可豁免」只引用助教已回答的範圍，不把同學的提問視為規定。

## 1. SpyGlass lint 是什麼？

中文可稱「RTL 靜態檢查／RTL 靜態分析」；英文為 **RTL lint checking / RTL static analysis**。

SpyGlass 解析、展開 RTL，分析模組連接、暫存器、組合邏輯與控制結構，再套用規則。編碼風格檢查只是其中一部分。

| 工具／檢查 | 用途 | 不能單靠它證明的事 |
|---|---|---|
| SpyGlass lint | 編碼規範、模組定義、reset、latch、訊號使用與可合成性相關檢查 | 演算法一定正確、實際時序一定符合要求 |
| VCS + TB | 驅動輸入，隨模擬時間執行並比較結果 | 所有輸入都正確、一定可合成、實體硬體一定達到測試頻率 |
| 合成與時序分析 | 推導硬體並分析面積、路徑與時序 | 不能取代功能驗證 |

助教在 **Q46／Q47** 明確說明：要求是設計可合成。不能只憑 ERROR／WARNING 標籤或訊息總數判定是否符合要求，仍須判讀原因與已確認的豁免範圍。

## 2. 本次主要訊息與實際修改

| 報告訊息 | 對象與原因 | 本次處理 |
|---|---|---|
| `STARC05-2.11.3.1` | `state` 的下一狀態判斷與狀態更新寫在同一時序區塊 | 新增 `next_state`，分離組合轉移邏輯、狀態暫存器與時序資料路徑 |
| `STARC05-2.11.3.1` | 工具也對 `matrix_count` 的計數控制提出相同訊息 | 新增 `next_matrix_count`，分離計算與保存 |
| `STARC-2.3.4.3` | `matrix_buf[0:31]` 沒有非同步 set／reset，32 筆各自列出 | 對全部矩陣暫存器加入非同步 reset |
| `STARC05-1.3.1.3` | 矩陣沒有 reset 值，`rstn` 的條件影響其寫入致能，工具指出 reset 用於其他控制 | 補齊矩陣 reset，避免這種 reset／enable 混用描述 |
| `InferLatch` | `finish`、`addri`、`wei`、`wdatai`、`addrf`、`wef`、`wdataf` 原本只有 reset 賦值 | 正常週期也指定目前的閒置值 |
| `ErrorAnalyzeBBox: fp_dot4` | 沒讀到自寫子模組定義 | 將 `fp_dot4.v` 加入 `read_file`，ADFP 也須上傳此檔案與新設定 |
| `ErrorAnalyzeBBox: DW_fp_*` | 沒有正確解析 DesignWare | 依 Q24 設定 `SPYGLASS_DC_PATH` 與 `dw yes` |

按筆數看，最大的重複來源是 **32 筆矩陣暫存器的 reset 訊息**，不代表有 32 種不同錯誤。同一問題也可能在兩個 lint goal 下各出現一次，不能直接當成不同問題相加。

上述紀錄的是「已做哪些修改」；是否清除對應訊息，必須以重跑後的新報告確認。

## 3. 為什麼新增 next_state？

Verilog 不需要 `fsm` 關鍵字。工具會從「保存狀態的暫存器」及「依狀態與條件選擇下一個值」辨識控制結構，變數不必叫 `state`。這次工具連 `matrix_count` 都提出相同結構規則訊息。

原本在同一個上升緣區塊中判斷下一站並更新 `state`。這種單段式 FSM **可以合成**，本次拆分是為了符合報告中的規則，不是 Verilog 禁止單段式寫法。

| 部分 | 目前寫法 | 意義 |
|---|---|---|
| 下一狀態邏輯 | `always @(*)`，用 `=` 指定 `next_state` | 組合邏輯：決定下一個上升緣應去哪裡 |
| 狀態暫存器 | `always @(posedge clk or negedge rstn)`，`state <= next_state` | 時序邏輯：保存目前狀態 |
| 資料路徑與 SRAM 輸出 | 另一個上升緣區塊 | 依目前狀態擷取座標、更新地址及讀寫控制 |

組合區塊先給 `next_state` 預設值，再描述各種轉移，確保完整賦值。狀態暫存器則是：

```verilog
always @(posedge clk or negedge rstn) begin
    if (!rstn)
        state <= WAIT_MATRIX;
    else
        state <= next_state;
end
```

`next_state` 雖宣告為 `reg`，但在完整賦值的組合區塊中描述，**不代表新增一級暫存器，也不會增加一個週期**。

```text
state 與條件 → 組合邏輯 → next_state → 上升緣保存至 state
    ↑                                              │
    └──────────────────────────────────────────────┘
```

### 修改前後的 workflow

| 時間 | 原本單段式 | 現在分離式 |
|---|---|---|
| 上升緣前 | `state = READ_X_ADDR` | `state = READ_X_ADDR`，已算出 `next_state = READ_X_WAIT` |
| 上升緣 N | 判斷並排定切換至 `READ_X_WAIT`，同時送出地址 | 狀態區塊擷取 `next_state`；資料路徑依舊的 `READ_X_ADDR` 送出地址 |
| 上升緣 N 後 | `state = READ_X_WAIT` | `state = READ_X_WAIT`，組合邏輯重新算出下一站 |
| 上升緣 N+1 後 | `state = READ_X_CAPTURE` | `state = READ_X_CAPTURE` |

各個 `always` 同時運作，不是按檔案順序各執行一個週期。上升緣內的 nonblocking assignment 使用更新前的值，所以拆分後仍可維持原本週期。

這類寫法讓狀態轉移、clock／reset 與資料更新更容易分別檢查。本次規則要求分離，不代表所有專案或工具都禁止單段式 FSM。

### matrix_count 也採同樣分工

`next_matrix_count` 在組合邏輯中決定保持、加一或歸零；上升緣才保存到 `matrix_count`。接收資料的另一個區塊在同一上升緣仍使用舊的 `matrix_count`，最後一筆依然寫進 `matrix_buf[31]`，不增加接收週期。

## 4. 矩陣 reset 與 reset-only 輸出

### matrix_buf 的修改

目前使用固定次數的 reset 迴圈：

```verilog
if (!rstn) begin
    matrix_done <= 1'b0;
    for (matrix_reset_idx = 0; matrix_reset_idx < 32;
         matrix_reset_idx = matrix_reset_idx + 1)
        matrix_buf[matrix_reset_idx] <= 32'd0;
end
```

固定迴圈合成時會展開成各個暫存器的 reset 描述，**不是花 32 個 clock 逐筆清除**。`rstn` 拉低時，所有矩陣暫存器一起清零。

先前依靠「使用前，32 筆資料都會收到」，功能上可以成立；此次加 reset 是為了處理目前報告的規則與結構訊息，不能推論所有 RTL 陣列都必須以相同方式 reset。

### InferLatch 的修改

`finish` 與尚未實作的 Index／Frame 輸出，原本整份設計中只有 reset 分支賦值。此次在正常週期也明確指定閒置值，避免 reset-only 儲存描述。

**一般時序區塊某個分支不更新暫存器，表示保持原值，不會因此自動形成 latch。** 不要為了消除 latch 訊息，就在每個狀態清零所有座標暫存器；那會破壞跨週期保存的資料。

目前 `finish` 仍保持 0，因為三角形與 Frame 繪製尚未完成。後續實作這些輸出時，要更新正常工作邏輯，不能為了讓 TB 結束就提前宣告影像完成。

## 5. 依助教回答保留的最小 lint.tcl

相較課程原始腳本，目前只新增兩行 DesignWare 設定，並把 `fp_dot4.v` 加入檔案列表：

```tcl
set env(SPYGLASS_DC_PATH) /usr/cad/synopsys/synthesis/cur
set_option dw yes
read_file -type verilog {core.v fp_dot4.v}
set_option top core
set_option enableSV yes
current_goal Group_Run -goal {lint/lint_rtl lint/lint_rtl_enhanced} -top core
run_goal
write_report spyglass_violations > sg_violations.rpt
exit -force
```

| 做法 | 助教依據 |
|---|---|
| 所有自寫 RTL 加入 `read_file` | Reminders 第 2 點；Q40 也確認可拆成多個檔案 |
| `SPYGLASS_DC_PATH`、`dw yes` | Q24 明確允許，用來處理 DW black box |
| 不提交 `lint.tcl` | Q37 明確回答不用繳交 |

Q22 也允許 `y`、`libext`、`ignorelibs yes`；目前為求最小更動，採 Q24 設定，沒有另外疊加。Q24 雖也允許設定 `mthresh 4096`，目前未因實際需要加入或調高此參數。

前一版自行增加的 `cd`、路徑變數、檔案檢查與載入訊息已移除。**執行前自行切到 `01_rtl`。** 原本兩個 lint goal 保持不變，沒有加入 waiver、全域忽略規則或假模組。

lint 讀取的是待合成設計；`test.v` 的 `shortreal` 參考計算及外部 SRAM 行為模型 `memory.v` 不屬於目前 core 的 lint 範圍。VCS 的 `rtl.f` 不會自動取代 `lint.tcl` 的 `read_file`。

## 6. 助教已回答的豁免範圍

「助教允許豁免」不等於本腳本已設定 waiver，報告仍可能顯示訊息。

| 訊息／情況 | 助教回答 | 判讀界線 |
|---|---|---|
| `rdataf` 未讀取，`W240` | Q1 可豁免 | 不能推廣為所有未使用輸入都可豁免 |
| DW black box，`ErrorAnalyzeBBox` | Q19 可豁免 | 自寫 `fp_dot4` 缺定義仍須修正；VCS 模擬仍需要 DW 模型 |
| DesignWare／library 警告 | Q30 可豁免 | 自己 RTL 的非可合成問題仍須處理 |
| DW 常數輸入的 `checkPinToSupply` | Q31 可豁免 | 確認實際來源是相同情況 |
| DW 實例名稱相關 `ELAB_3519` | Q32 可豁免，助教提到工具可能有 bug | 不需只為這則已確認的工具訊息反覆改實例名稱 |
| DW 未使用 status，`W528` | Q33 可豁免 | `ndc_z` 是自己的資料路徑暫存器，不能只因同為 W528 就套用此回答 |
| DW 未連接／未使用的輸出，含 status | Q38 可豁免 | 回答針對 DesignWare 輸出 |
| 大陣列與 `mthresh` 相關訊息 | Q6、Q18、Q37 允許所述情況豁免 | 不盲目提高限制導致記憶體耗盡，也不把所有不可合成訊息歸因於門檻 |
| `for` 展開超過 2048 次，`SYNTH_5230` | Q27 可豁免 | 針對次數門檻，不代表任意動態迴圈都可合成 |
| `lint_rtl_enhanced.spq` 的 W339 overload 被忽略 | Q45 可豁免 | 屬工具規則設定訊息，不靠修改演算法處理 |

Q46／Q47 並未逐條宣告所有 STARC 或 InferLatch 訊息都可豁免。本次 FSM 與 reset 重構是我們對報告採取的修正，不能描述成「助教要求所有 FSM 一律分開寫」或「助教要求所有訊息歸零」。

目前 `ntriangle`、`rdatai` 因三角形功能未完成而未使用；`ndc_z` 只供 TB 觀察，沒有後續硬體用途。這些仍應逐條追蹤，不加入假的運算或接線來假裝使用它們。

## 7. ADFP 執行與功能回歸

將最新 `core.v`、`fp_dot4.v`、`lint.tcl` 放在 ADFP 同一個 `01_rtl` 目錄，並在該目錄執行：

```bash
sg_shell -tcl lint.tcl
```

查看報告，確認檔頭的產生時間、工作目錄與版本對應本次執行：

```bash
less sg_violations.rpt
```

修改 RTL 後，也要使用最新 `test.v` 做功能回歸：

```bash
vcs -f rtl.f +PATTERN=p1 -full64 -R -debug_access+all +v2k -sverilog +CHECK_VERTICES
```

目前頂點階段預期看到：

```text
PASS: all vertex transformations and SRAM writeback
```

p1 應完成 696 個頂點、1,392 次寫入，最後 `vertex_idx=695`、`vertex_base=2085`。這只驗證頂點階段，還不是整份作業通過。

`+CHECK_VERTICES` 是目前的階段檢查模式。不加此參數時，TB 等待 `finish` 並比較 Frame Memory 與 golden；現階段繪圖未完成，不能期待該流程得到整張影像 PASS。

## 8. 目前驗證狀態與下一步

- FSM 重構後，本機語法檢查與隔離的 reset／控制逐週期比對通過，涵蓋 0、1、3、696 個頂點。隔離測試注入螢幕座標結果，不代表完整 DesignWare 浮點功能模擬通過。
- 精簡後的 `lint.tcl` 已檢查 Tcl 指令區塊完整；本機沒有 SpyGlass，需在 ADFP 產生新報告才能確認剩餘訊息。
- 分開記錄「lint 新報告」與「功能回歸」，不要把舊報告或重構前的 PASS 當成本次驗證結果。
- 本階段確認後，實作三角形索引讀取、取得三個頂點的螢幕座標，再進入 coverage test 與 Frame 寫入。
